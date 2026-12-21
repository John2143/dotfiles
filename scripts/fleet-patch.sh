#!/usr/bin/env bash
# Fleet patch: optionally bump nixpkgs, switch every NixOS host to the pushed
# commit, report. Never reboots, never drains. Run by fleet-patch.service, or by
# hand as john (see docs/fleet-patching.md).
#   DRY_RUN=1   bump + evaluate + probe only: no commit, push, switch or ntfy
#   BUMP=0      skip the nixpkgs bump; deploy origin/master as-is
#   ONLY="a b"  only these hosts (ring order kept; leaving out office skips the canary)
# Hosts with nixos/modules/deadman.nix: LOCKED hosts are skipped; a switch is judged
# only after the host's own guard confirms it or rolls it back.
# Uses only bash builtins + git/nix/ssh/curl/flock/timeout: an interactive PATH may
# put ripgrep first as `grep`, so the script never calls grep/sed locally.
set -uo pipefail

STATE=${FLEET_STATE:-/home/john/.local/state/fleet-patch}
CLONE=${FLEET_CLONE:-$STATE/dotfiles}
ORIGIN=${FLEET_ORIGIN:-ssh://git@git.2143.me/John2143/dotfiles.git}
# Forgejo (git.2143.me) is canonical; GitHub is a push mirror that can lag.
FLAKE_BASE=tarball+https://git.2143.me/John2143/dotfiles/archive
LOG=$STATE/run.log
REPORT=$STATE/last-run.md
ATTENTION=$STATE/ATTENTION
DRY_RUN=${DRY_RUN:-0}
BUMP=${BUMP:-1}
ONLY=${ONLY:-}
HOST_TIMEOUT=${HOST_TIMEOUT:-1800}   # per-host switch cap; aarch64 source builds can exceed it
KUBE_HOST=closet   # john's kubeconfig works there; a name, not an IP, so DHCP moves don't break it
SUDO=/run/wrappers/bin/sudo
REBUILD=/run/current-system/sw/bin/nixos-rebuild
SSH_OPTS=(-o BatchMode=yes -o ConnectTimeout=10 -o StrictHostKeyChecking=yes
          -o ServerAliveInterval=30 -o ServerAliveCountMax=10)
# CI runs from a runner that has no ~/.ssh: pass the key and the pinned host keys in.
[ -n "${FLEET_SSH_IDENTITY:-}" ] && SSH_OPTS+=(-i "$FLEET_SSH_IDENTITY" -o IdentitiesOnly=yes)
[ -n "${FLEET_KNOWN_HOSTS:-}" ] && SSH_OPTS+=(-o UserKnownHostsFile="$FLEET_KNOWN_HOSTS")
SSH=(ssh "${SSH_OPTS[@]}")

# Ring order, control planes last. name:max-jobs:address
# The address is a HOSTNAME, never an IP: these boxes are on DHCP and their
# leases move (secu went .140 -> .80 when its Wi-Fi adapter was swapped), so a
# hardcoded IP silently reports a healthy host as OFFLINE and skips it.
# MagicDNS covers the fleet; steam has no tailnet node so it uses the router's
# DHCP DNS name, and vpin's tailnet identity is forced to its exit-node name by
# services.tailscale.extraUpFlags in flake.nix.
HOSTS=(
  office:auto:${FLEET_OFFICE_ADDR:-local}
  big:auto:big
  github:auto:github
  steam:1:steam.local
  pite:1:pite
  mirror:1:mirror
  vpin:1:mullvad-us-vpin-deccam
  secu:auto:secu
  aman:auto:aman
  term:auto:term
  arch:auto:arch
  closet:auto:closet
  nas:auto:nas
)
CONTROL_PLANE=" arch closet nas "
# Not NixOS: probed and reported, never changed. name:user@address
# These two are IPs on purpose: neither has a tailnet node nor a DHCP DNS name.
if [ "${FLEET_SKIP_EXTERNAL:-0}" = 1 ]; then EXTERNAL=(); else
  EXTERNAL=(bigp:root@192.168.5.19 unifi-os:john@192.168.5.30)
fi

mkdir -p "$STATE"
exec 9>"$STATE/lock"
flock -n 9 || { echo "fleet-patch already running" >&2; exit 0; }
[ -f "$LOG" ] && mv -f "$LOG" "$LOG.1"
rm -f "$ATTENTION"
printf '# fleet patch %s\n\n' "$(date -Is)" > "$REPORT"

log()       { printf '%s %s\n' "$(date -Is)" "$*" | tee -a "$LOG" >&2; }
fail()      { : > "$ATTENTION"; log "FAILED: $*"; }
row()       { printf '| %s | %s | %s | %s |\n' "$1" "$2" "$3" "$4" >> "$REPORT"; }
selected()  { [ -z "$ONLY" ] || [[ " $ONLY " == *" $1 "* ]]; }
is_cp()     { [[ "$CONTROL_PLANE" == *" $1 "* ]]; }
label()     { local b=${1##*/}; echo "${b#*-}"; }              # store path -> name without hash
kname()     { local d=${1%/*}; d=${d##*/}; echo "${d#*-}"; }   # …/<hash>-linux-6.18.59/bzImage -> linux-6.18.59
count()     { local n=0 l; while IFS= read -r l; do [[ $l == *"$1"* ]] && n=$((n + 1)); done < "$REPORT"; echo "$n"; }
on_host()   { if [ "$1" = local ]; then bash -c "$2"; else "${SSH[@]}" "john@$1" "$2"; fi; }
on_host_t() { local t=$1; shift; if [ "$1" = local ]; then timeout "$t" bash -c "$2"; else timeout "$t" "${SSH[@]}" "john@$1" "$2"; fi; }
reachable() { [ "$1" = local ] || timeout 6 bash -c "exec 3<>/dev/tcp/$1/22" 2>/dev/null; }

notify() {
  [ "$DRY_RUN" = 1 ] && return 0
  local f=${FLEET_NTFY_FILE:-/run/agenix/ntfy-topic-url} prio=default tags=white_check_mark title
  [ -r "$f" ] || { log "no $f; no notification sent"; return 0; }
  set -a; . "$f"; set +a
  [ -e "$ATTENTION" ] && { prio=high; tags=warning; }
  title="fleet-patch: $(count '| ok |') ok, $(count 'REBOOT NEEDED') need reboot, $(count '| FAILED') failed, $(count '| TIMEOUT') timed out, $(count '| STALE') stale, $(count '| LOCKED') locked, $(count '| ROLLED BACK') rolled back"
  curl -fsS -m 20 -H "Title: $title" -H "Priority: $prio" -H "Tags: $tags" \
    --data-binary @"$REPORT" "${NTFY_TOPIC_URL:?}" >/dev/null || log "ntfy post failed"
}
trap notify EXIT

# --- 1. fresh clone of origin/master (never your working tree) --------------
if [ ! -d "$CLONE/.git" ]; then
  git clone -q "$ORIGIN" "$CLONE" >>"$LOG" 2>&1 || { fail "git clone failed"; exit 1; }
fi
cd "$CLONE" || exit 1
git rebase --abort >/dev/null 2>&1
if ! { git fetch -q origin master && git checkout -q -f -B master origin/master && git clean -qfdx; } >>"$LOG" 2>&1; then
  fail "could not reset the job clone to origin/master"; exit 1
fi

# --- 2. bump inputs; a failed bump never blocks deploying master -------------
# nixpkgs, nixpkgs-stable and nixpkgs-master. omp comes from nixpkgs-master
# (`pkgs-master.omp`), so this weekly bump is what moves it on office, arch and macbook.
bumped=no
if [ "$BUMP" = 1 ]; then
  if ! nix flake update nixpkgs nixpkgs-stable nixpkgs-master >>"$LOG" 2>&1; then
    git checkout -q -- flake.lock
    fail "nix flake update failed; deploying origin/master unbumped"
  elif git diff --quiet -- flake.lock; then
    log "inputs already current"
  else
    gate=ok
    for entry in "${HOSTS[@]}"; do
      h=${entry%%:*}
      nix eval --raw ".#nixosConfigurations.$h.config.system.build.toplevel.drvPath" >>"$LOG" 2>&1 \
        || { gate=bad; fail "bumped lock does not evaluate for $h; bump discarded"; break; }
    done
    if [ "$gate" = bad ]; then
      git checkout -q -- flake.lock
    elif [ "$DRY_RUN" = 1 ]; then
      bumped="would bump (dry run)"
      git checkout -q -- flake.lock
    elif git commit -q -m "chore(fleet): weekly input bump $(date +%Y-%m-%d)" -- flake.lock >>"$LOG" 2>&1 \
         && { git push -q origin master >>"$LOG" 2>&1 \
              || { git pull -q --rebase origin master >>"$LOG" 2>&1 && git push -q origin master >>"$LOG" 2>&1; }; }; then
      bumped=yes
    else
      git rebase --abort >/dev/null 2>&1
      git reset -q --hard origin/master
      fail "could not commit/push the bump; deploying origin/master unbumped"
    fi
  fi
fi

# --- 3. switch every host to the pushed commit, in ring order ---------------
REV=$(git rev-parse HEAD)
FLAKE=$FLAKE_BASE/$REV.tar.gz
printf 'commit `%s` (nixpkgs bumped: %s)\n\n| host | result | kernel running | kernel after reboot |\n|---|---|---|---|\n' \
  "${REV:0:12}" "$bumped" >> "$REPORT"
cp_hold=0
for entry in "${HOSTS[@]}"; do
  IFS=: read -r name jobs addr <<<"$entry"
  selected "$name" || continue
  if is_cp "$name" && [ "$cp_hold" = 1 ]; then row "$name" "HELD (earlier control plane failed)" – –; continue; fi
  if ! want=$(nix eval --raw "$FLAKE#nixosConfigurations.$name.config.system.build.toplevel.outPath" 2>>"$LOG"); then
    row "$name" "FAILED (eval)" – –; fail "$name does not evaluate at $REV"
    [ "$name" = office ] && { log "canary failed; stopping"; exit 1; }
    continue
  fi
  if ! reachable "$addr"; then row "$name" OFFLINE – –; log "$name offline"; continue; fi
  # deadman (nixos/modules/deadman.nix): a locked host returned itself to an older
  # generation after a failed boot or switch. Never move it until an operator
  # runs `sudo deadman unlock` on it.
  lockmsg=$(on_host "$addr" "cat /var/lib/deadman/locked" 2>"$STATE/ssh-err"); rc=$?
  if [ "$rc" = 255 ]; then
    err=$(<"$STATE/ssh-err"); log "$name ssh: ${err//$'\n'/ }"
    row "$name" "FAILED (ssh)" – –; fail "$name: ssh failed"; continue
  fi
  if [ "$rc" = 0 ]; then row "$name" "LOCKED (deadman: ${lockmsg%%$'\n'*})" – –; fail "$name is deadman-locked; skipped"; continue; fi
  # GPU hosts: if the loaded nvidia module differs from the target driver, stage with
  # `boot` instead of `switch` (new NVIDIA userspace on an old module breaks NVML).
  # ssh exits 255 on connection failure; `cat` exits 1 when no nvidia module is loaded.
  mode=switch nvnote=
  loaded=$(on_host "$addr" "cat /sys/module/nvidia/version" 2>"$STATE/ssh-err"); rc=$?
  if [ "$rc" = 255 ]; then
    err=$(<"$STATE/ssh-err"); log "$name ssh: ${err//$'\n'/ }"
    row "$name" "FAILED (ssh)" – –; fail "$name: ssh failed"; continue
  fi
  [ "$rc" = 0 ] || loaded=
  if [ -n "$loaded" ]; then
    if ! wantnv=$(nix eval --raw "$FLAKE#nixosConfigurations.$name.config.hardware.nvidia.package.version" 2>>"$LOG"); then
      row "$name" "FAILED (eval nvidia)" – –; fail "$name: cannot evaluate its nvidia driver version"; continue
    fi
    [ "$wantnv" != "$loaded" ] && { mode=boot; nvnote="nvidia $loaded → $wantnv"; }
  fi
  # A host running this job must never restart its own runner mid-run: stage it.
  case " ${FLEET_STAGE_HOSTS:-} " in
    *" $name "*) mode=boot; nvnote="${nvnote:-host runs the CI job}";;
  esac
  if [ "$DRY_RUN" = 1 ]; then
    if cur=$(on_host "$addr" "readlink -f /run/current-system" 2>>"$LOG"); then
      row "$name" "DRY RUN $mode${nvnote:+ ($nvnote)}: $(label "$cur") → $(label "$want")" – –
    else
      row "$name" "FAILED (ssh)" – –; fail "$name: ssh failed"
    fi
    continue
  fi
  log "$mode $name${nvnote:+ ($nvnote)}"
  # Bounded: an aarch64 source build on a Pi can run for hours (see
  # docs/fleet-patching.md). Stop waiting, say so, and move on. The remote
  # build keeps going, so a later `ONLY=<host>` usually finds it cached.
  on_host_t "$HOST_TIMEOUT" "$addr" "$SUDO -n $REBUILD $mode --flake '$FLAKE#$name' --max-jobs $jobs" >>"$LOG" 2>&1
  rc=$?
  if [ "$rc" = 124 ]; then
    row "$name" "TIMEOUT ($mode, ${HOST_TIMEOUT}s)" – –
    : > "$ATTENTION"
    log "$name still building after ${HOST_TIMEOUT}s; not failed, rerun ONLY=\"$name\" later"
    is_cp "$name" && { cp_hold=1; fail "holding the remaining control planes"; }
    continue
  fi
  if [ "$rc" != 0 ]; then
    row "$name" "FAILED ($mode)" – –; fail "$name $mode failed"
    [ "$name" = office ] && { log "canary failed; stopping"; exit 1; }
    is_cp "$name" && { cp_hold=1; fail "holding the remaining control planes"; }
    continue
  fi
  # The host's deadman guard confirms or rolls back this switch by itself; judge
  # the host only after its verdict. Hosts without the module return at once.
  if [ "$mode" = switch ]; then
    for ((i = 0; i < 80; i++)); do
      on_host "$addr" "systemctl is-active --quiet deadman-switch-confirm.service" 2>/dev/null || break
      sleep 15
    done
    if lockmsg=$(on_host "$addr" "cat /var/lib/deadman/locked" 2>/dev/null); then
      row "$name" "ROLLED BACK (deadman: ${lockmsg%%$'\n'*})" – –
      fail "$name failed its post-switch health check; rolled back and locked"
      is_cp "$name" && { cp_hold=1; fail "holding the remaining control planes"; }
      continue
    fi
  fi
  sys=/run/current-system; [ "$mode" = boot ] && sys=/nix/var/nix/profiles/system
  mapfile -t p < <(on_host "$addr" "readlink -f $sys $sys/kernel /run/booted-system/kernel" 2>>"$LOG")
  if [ "${#p[@]}" -ne 3 ]; then row "$name" "FAILED (probe)" – –; fail "$name post-$mode probe failed"; continue; fi
  if [ "${p[0]}" != "$want" ]; then res=STALE; fail "$name has $(label "${p[0]}") at $sys, expected $(label "$want")"
  elif [ "$mode" = boot ]; then res="STAGED ($nvnote): REBOOT NEEDED"
  elif [ "${p[1]}" != "${p[2]}" ]; then res="REBOOT NEEDED"
  else res=ok; fi
  row "$name" "$res" "$(kname "${p[2]}")" "$(kname "${p[1]}")"
  log "$name -> $res"
  if is_cp "$name"; then
    sleep 30; settled=0
    for ((i = 0; i < 10; i++)); do
      if "${SSH[@]}" "john@$KUBE_HOST" "kubectl wait --for=condition=Ready node/arch node/closet node/nas --timeout=60s" >>"$LOG" 2>&1; then
        settled=1; break
      fi
      sleep 30
    done
    [ "$settled" = 1 ] || { cp_hold=1; fail "control planes not Ready after $name; holding the rest"; }
  fi
done

# --- 4. hosts this job does not manage: kernel + pending updates ------------
printf '\n### Not managed by this job\n\n| host | kernel running | newest installed | upgradable packages |\n|---|---|---|---|\n' >> "$REPORT"
for entry in "${EXTERNAL[@]}"; do
  name=${entry%%:*}; target=${entry#*:}
  mapfile -t e < <("${SSH[@]}" "$target" 'uname -r; ls /boot | sed -n "s/^vmlinuz-//p" | sort -V | tail -n 1; apt list --upgradable 2>/dev/null | grep -c upgradable' 2>>"$LOG")
  if [ "${#e[@]}" -eq 3 ]; then
    k=${e[0]}; [ "${e[0]}" != "${e[1]}" ] && k="${e[0]} (REBOOT NEEDED)"
    row "$name" "$k" "${e[1]}" "${e[2]}"
  else
    row "$name" UNREACHABLE – –
  fi
done

printf '\nReboot procedure: ~/dotfiles/docs/fleet-patching.md\n' >> "$REPORT"
log "done; report at $REPORT"
[ -e "$ATTENTION" ] && exit 1
exit 0
