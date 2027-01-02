#!/usr/bin/env bash
# Push one prebuilt NixOS system closure to one host and activate it, safely.
# Called by tofu (tofu/fleet-deploy/main.tf) once per host whose closure changed;
# scripts/fleet-deploy.sh drives tofu. Appends one report row to $REPORT and
# exits 1 on any failure class, which taints the tofu resource (retried next run)
# and holds the hosts that depend on it.
#
# Env from hosts.json: HOST ADDR SSH_USER STORE_PATH STAGE READY MONGO_PROBE
# Env from the wrapper: FLAKE REPORT [HOST_TIMEOUT] [FLEET_SSH_IDENTITY] [FLEET_KNOWN_HOSTS]
# Test-only: FLEET_K3S_OVERRIDE (gate check), FLEET_TEST_ROLLBACK=1 (rollback drill)
#
# Remote login shells are fish on the home hosts: every remote command is sent as
# a script on stdin to /run/current-system/sw/bin/bash -s, never as a string for
# the login shell to parse.
# Uses only bash builtins + nix/ssh/timeout/date: an interactive PATH may put
# ripgrep first as `grep`, so the script never calls grep/sed locally.
set -uo pipefail

: "${HOST:?}" "${ADDR:?}" "${SSH_USER:?}" "${FLAKE:?}" "${REPORT:?}"
STORE_PATH=${STORE_PATH:-}
STAGE=${STAGE:-0}
READY=${READY:-}
MONGO_PROBE=${MONGO_PROBE:-}
HOST_TIMEOUT=${HOST_TIMEOUT:-1800}

SSH_OPTS=(-o BatchMode=yes -o ConnectTimeout=10 -o StrictHostKeyChecking=yes
          -o ServerAliveInterval=30 -o ServerAliveCountMax=10)
# CI runs from a runner that has no ~/.ssh: pass the key and the pinned host keys in.
[ -n "${FLEET_SSH_IDENTITY:-}" ] && SSH_OPTS+=(-i "$FLEET_SSH_IDENTITY" -o IdentitiesOnly=yes)
[ -n "${FLEET_KNOWN_HOSTS:-}" ] && SSH_OPTS+=(-o UserKnownHostsFile="$FLEET_KNOWN_HOSTS")
export NIX_SSHOPTS="${SSH_OPTS[*]}"

if [ "$SSH_USER" = root ]; then
  SUDO=""
  STORE_URL="ssh-ng://root@$ADDR"
else
  # john is not a trusted nix user; the daemon run under sudo is, so unsigned
  # paths copy without a signature check.
  SUDO="/run/wrappers/bin/sudo -n"
  STORE_URL="ssh-ng://$SSH_USER@$ADDR?remote-program=/run/wrappers/bin/sudo%20-n%20/run/current-system/sw/bin/nix-daemon"
fi
K=${FLEET_K3S_OVERRIDE:-/run/current-system/sw/bin/k3s}

log()   { printf '%s %s: %s\n' "$(date -Is)" "$HOST" "$*" >&2; }
on()    { ssh "${SSH_OPTS[@]}" "$SSH_USER@$ADDR" /run/current-system/sw/bin/bash -s <<<"$1"; }
row()   { printf '| %s | %s | %s | %s |\n' "$1" "$2" "$3" "$4" >> "$REPORT"; }
label() { local b=${1##*/}; echo "${b#*-}"; }              # store path -> name without hash
kname() { local d=${1%/*}; d=${d##*/}; echo "${d#*-}"; }   # …/<hash>-linux-6.18.59/bzImage -> linux-6.18.59
# Write the host's row and exit: 1 for the failure classes, else 0.
finish() {
  row "$HOST" "$1" "${2:-–}" "${3:-–}"
  log "-> $1"
  case "$1" in FAILED*|TIMEOUT*|STALE*|LOCKED*|"ROLLED BACK"*) exit 1 ;; esac
  exit 0
}

[ -n "$STORE_PATH" ] || finish "FAILED (no closure for $HOST)"
note=""
addnote() { note="${note:+$note; }$1"; }

# --- 1. deadman lock ---------------------------------------------------------
# A locked host returned itself to an older generation after a failed boot or
# switch. Never move it until an operator runs `sudo deadman unlock` on it.
# Only the remote side is silenced: ssh's own error must reach run.log.
lockmsg=$(on "cat /var/lib/deadman/locked 2>/dev/null"); rc=$?
[ "$rc" = 255 ] && finish "FAILED (ssh)"
[ "$rc" = 0 ] && finish "LOCKED (deadman: ${lockmsg%%$'\n'*})"
DEADMAN=0
on "test -x /run/current-system/sw/bin/deadman" 2>/dev/null && DEADMAN=1

# --- 2. mode ---------------------------------------------------------------
mode=switch
# A host running this job must never restart its own runner mid-run: stage it.
[ "$STAGE" = 1 ] && { mode=boot; addnote "host runs the CI job"; }
# GPU hosts: if the loaded nvidia module differs from the target driver, stage with
# `boot` instead of `switch` (new NVIDIA userspace on an old module breaks NVML).
# ssh exits 255 on connection failure; `cat` exits 1 when no nvidia module is loaded.
loaded=$(on "cat /sys/module/nvidia/version 2>/dev/null"); rc=$?
[ "$rc" = 255 ] && finish "FAILED (ssh)"
[ "$rc" = 0 ] || loaded=
if [ -n "$loaded" ]; then
  if ! wantnv=$(nix eval --raw "$FLAKE#nixosConfigurations.$HOST.config.hardware.nvidia.package.version"); then
    finish "FAILED (eval nvidia)"
  fi
  [ "$wantnv" != "$loaded" ] && { mode=boot; addnote "nvidia $loaded → $wantnv"; }
fi

# --- 3. already current? -------------------------------------------------------
mapfile -t p < <(on "readlink -f /nix/var/nix/profiles/system /run/current-system")
[ "${#p[@]}" -eq 2 ] || finish "FAILED (ssh)"
PREV=${p[1]}
ROLLBACK="$PREV/sw/bin/nix-env -p /nix/var/nix/profiles/system --set $PREV && $PREV/bin/switch-to-configuration switch"
armed=0

# Switch back to the generation that ran before this deploy, then exit with a row.
rollback() {
  local reason=$1 rc now
  log "rolling back to $(label "$PREV"): $reason"
  on "$SUDO systemctl stop fleet-deploy-rollback.timer 2>/dev/null; $SUDO /run/current-system/sw/bin/systemd-run --wait --collect --quiet --service-type=exec --unit=fleet-deploy-rollback-now $PREV/sw/bin/bash -c '$ROLLBACK'"
  rc=$?
  log "rollback rc=$rc"
  now=$(on "readlink -f /run/current-system" 2>/dev/null)
  if [ "$now" = "$PREV" ]; then finish "ROLLED BACK ($reason)"; fi
  finish "FAILED ($reason; rollback failed)"
}

# Node Ready + /readyz. Prints the names that are not Ready, or the readyz text;
# returns 0 only when the whole cluster is healthy.
cluster_check() {
  local out line last bad="" n=0
  out=$(on "$SUDO $K kubectl get nodes --no-headers -o custom-columns=N:.metadata.name,R:'.status.conditions[?(@.type==\"Ready\")].status'; echo readyz=\$($SUDO $K kubectl get --raw=/readyz 2>&1)" 2>&1)
  [ "$?" = 255 ] && { echo "ssh failed"; return 1; }
  mapfile -t lines <<<"$out"
  last=${lines[${#lines[@]}-1]}
  for line in "${lines[@]:0:${#lines[@]}-1}"; do
    [ -n "$line" ] || continue
    n=$((n + 1))
    [[ "$line" == *True ]] || bad+="${line%% *} "
  done
  [ "$n" -gt 0 ] || bad+="no nodes listed "
  [ "$last" = readyz=ok ] || bad+="$last"
  [ -z "$bad" ] && return 0
  echo "${bad% }"; return 1
}
# Job pods are left out: they are meant to end, and a failed one stays not Ready
# until its Job is cleaned up (2026-12-27: a failed argocd/github-mirror run
# rolled back a healthy arch).
pods_on_node() {
  local out pod st
  out=$(on "$SUDO $K kubectl get pods -A --field-selector spec.nodeName=$HOST,status.phase!=Succeeded -o jsonpath='{range .items[*]}{.metadata.ownerReferences[0].kind}/{.metadata.namespace}/{.metadata.name} {.status.conditions[?(@.type==\"Ready\")].status}{\"\\n\"}{end}'") || return
  while read -r pod st; do
    [ -n "$pod" ] && [[ "$pod" != Job/* ]] && printf '%s %s\n' "${pod#*/}" "$st"
  done <<<"$out"
  return 0
}

skip=0
if [ "$mode" = boot ] && [ "${p[0]}" = "$STORE_PATH" ]; then skip=1; fi
if [ "$mode" = switch ] && [ "${p[0]}" = "$STORE_PATH" ] && [ "${p[1]}" = "$STORE_PATH" ]; then skip=1; fi

if [ "$skip" = 0 ]; then
  # --- 4. disk and copy ------------------------------------------------------
  avail=$(on "df --output=avail -BG /nix/store | tail -n 1"); rc=$?
  [ "$rc" = 255 ] && finish "FAILED (ssh)"
  avail=${avail//[[:space:]]/}; avail=${avail%G}
  [[ "$avail" =~ ^[0-9]+$ ]] || finish "FAILED (disk: cannot read free space on /nix)"
  [ "$avail" -lt 5 ] && finish "FAILED (disk: ${avail}G free on /nix)"
  log "copy $(label "$STORE_PATH") (${avail}G free)"
  # A trusted remote daemon still checks signatures when the client asks it to,
  # which `nix copy` does by default; locally built paths are unsigned.
  timeout "$HOST_TIMEOUT" nix copy --no-check-sigs --substitute-on-destination --to "$STORE_URL" "$STORE_PATH"; rc=$?
  [ "$rc" = 124 ] && finish "TIMEOUT (copy)"
  [ "$rc" = 0 ] || finish "FAILED (copy)"

  # --- 4a. cluster gate: never switch a k3s server into a degraded cluster ----
  # Retried like the check after the switch: pite and big switch in parallel with
  # this chain, and a k3s restart there leaves a node NotReady for a moment
  # (2027-01-02: pite was back 17 s after the single check had failed closet).
  BEFORE=""
  if [ "$READY" = k3s ] && [ "$mode" = switch ]; then
    healthy=0 why=""
    for ((i = 0; i < 10; i++)); do
      [ "$i" -gt 0 ] && sleep 30
      if why=$(cluster_check); then healthy=1; break; fi
      log "cluster unhealthy before switch (check $((i + 1))/10): $why"
    done
    [ "$healthy" = 1 ] || finish "FAILED (cluster unhealthy before switch: $why)"
    BEFORE=$(pods_on_node 2>/dev/null) || log "warning: could not list pods on $HOST before the switch"
  fi

  # --- 5. arm the self-rollback, then activate ----------------------------------
  if [ "$mode" = switch ] && [ "$DEADMAN" = 0 ]; then
    # Transient units live in /run/systemd/transient, which switch-to-configuration
    # does not manage, so the timer survives the switch it guards.
    if ! on "$SUDO /run/current-system/sw/bin/systemd-run --quiet --collect --unit=fleet-deploy-rollback --on-active=30min $PREV/sw/bin/bash -c '$ROLLBACK'"; then
      finish "FAILED (could not arm rollback)"
    fi
    armed=1
    deadline=$(date -u -d '+30 min' '+%H:%M UTC')
    log "rollback timer armed (fires by $deadline)"
  fi
  log "$mode $(label "$PREV") → $(label "$STORE_PATH")${note:+ ($note)}"
  # systemd-run keeps the activation alive if ssh drops; the fixed unit name
  # refuses a second concurrent activation.
  timeout 600 ssh "${SSH_OPTS[@]}" "$SSH_USER@$ADDR" /run/current-system/sw/bin/bash -s <<<"$SUDO /run/current-system/sw/bin/systemd-run --wait --collect --quiet --service-type=exec --unit=fleet-deploy-activate /run/current-system/sw/bin/bash -c '/run/current-system/sw/bin/nix-env -p /nix/var/nix/profiles/system --set $STORE_PATH && $STORE_PATH/bin/switch-to-configuration $mode'"
  rc=$?
  log "activation rc=$rc"

  if [ "$rc" = 255 ] || [ "$rc" = 124 ]; then
    # --- 5a. ssh lost during or after the switch ------------------------------
    back=0
    for ((i = 0; i < 6; i++)); do
      on true 2>/dev/null && { back=1; break; }
      sleep 20
    done
    if [ "$back" = 0 ]; then
      [ "$armed" = 1 ] && finish "FAILED (ssh lost after $mode; host rolls back itself by $deadline)"
      [ "$mode" = switch ] && [ "$DEADMAN" = 1 ] && finish "FAILED (ssh lost after switch; deadman rolls back)"
      finish "FAILED (ssh lost during $mode)"
    fi
    log "ssh back; waiting for fleet-deploy-activate to finish"
    timeout 900 ssh "${SSH_OPTS[@]}" "$SSH_USER@$ADDR" /run/current-system/sw/bin/bash -s <<<"while systemctl is-active --quiet fleet-deploy-activate.service; do sleep 5; done"
    if [ "$mode" = switch ]; then
      now=$(on "readlink -f /run/current-system" 2>/dev/null)
      [ "$DEADMAN" = 0 ] && [ "$now" != "$STORE_PATH" ] && rollback "activation incomplete after ssh loss"
    else
      now=$(on "readlink -f /nix/var/nix/profiles/system" 2>/dev/null)
      [ "$now" = "$STORE_PATH" ] || finish "FAILED (boot did not complete after ssh loss)"
    fi
  elif [ "$rc" != 0 ]; then
    # A switch that leaves failed units counts as failed; rolling back is the
    # no-downtime choice.
    [ "$mode" = switch ] && rollback "switch rc=$rc"
    finish "FAILED (boot rc=$rc)"
  fi

  if [ "$armed" = 1 ]; then
    if on "systemctl is-active --quiet fleet-deploy-rollback.timer"; then
      log "rollback timer still active after activation"
    else
      log "warning: fleet-deploy-rollback.timer is not active after activation"
      addnote "rollback timer lost"
    fi
  fi
  [ "${FLEET_TEST_ROLLBACK:-0}" = 1 ] && [ "$mode" = switch ] && rollback test

  if [ "$mode" = switch ]; then
    # --- 6. deadman verdict ----------------------------------------------------
    if [ "$DEADMAN" = 1 ]; then
      for ((i = 0; i < 80; i++)); do
        on "systemctl is-active --quiet deadman-switch-confirm.service" 2>/dev/null || break
        sleep 15
      done
      if lockmsg=$(on "cat /var/lib/deadman/locked" 2>/dev/null); then
        finish "ROLLED BACK (deadman: ${lockmsg%%$'\n'*})"
      fi
      now=$(on "readlink -f /run/current-system" 2>/dev/null)
      [ "$now" = "$STORE_PATH" ] || rollback "activation incomplete (current is $(label "$now"))"
    fi

    # --- 7. firewall: one nixos-fw jump, no nixos-drop jump, per family --------
    # 2026-12-20 plat-bos: a reload left nixos-fw twice in INPUT and a stale chain
    # refused the wg-home Mongo ports. 2026-12-13 office (#62): a reload left
    # IPv4 with nixos-drop and no nixos-fw. Check both edges of the invariant.
    fwcount() {
      local n=0 l
      while IFS= read -r l; do [ "$l" = "-A INPUT -j $2" ] && n=$((n + 1)); done \
        < <(on "$SUDO /run/current-system/sw/bin/$1 -S INPUT" 2>/dev/null)
      echo "$n"
    }
    if on "systemctl is-active --quiet firewall.service" 2>/dev/null; then
      v4=$(fwcount iptables nixos-fw); v4d=$(fwcount iptables nixos-drop)
      v6=$(fwcount ip6tables nixos-fw); v6d=$(fwcount ip6tables nixos-drop)
      if [ "$v4" != 1 ] || [ "$v4d" != 0 ] || [ "$v6" != 1 ] || [ "$v6d" != 0 ]; then
        log "firewall: v4=$v4(drop=$v4d) v6=$v6(drop=$v6d); restarting firewall.service"
        on "$SUDO systemctl restart firewall.service"
        v4=$(fwcount iptables nixos-fw); v4d=$(fwcount iptables nixos-drop)
        v6=$(fwcount ip6tables nixos-fw); v6d=$(fwcount ip6tables nixos-drop)
        if [ "$v4" != 1 ] || [ "$v4d" != 0 ] || [ "$v6" != 1 ] || [ "$v6d" != 0 ]; then
          rollback "firewall: v4=$v4(drop=$v4d) v6=$v6(drop=$v6d)"
        fi
        addnote "firewall reloaded"
      fi
    fi

    # --- 8. readiness ---------------------------------------------------------
    if [ "$READY" = k3s ]; then
      healthy=0 why=""
      for ((i = 0; i < 10; i++)); do
        [ "$i" -gt 0 ] && sleep 30
        if ! why=$(cluster_check); then continue; fi
        after=$(pods_on_node 2>/dev/null) || { why="cannot list pods"; continue; }
        declare -A now_ready=()
        while read -r pod st; do [ -n "$pod" ] && now_ready[$pod]=$st; done <<<"$after"
        bad=""
        while read -r pod st; do
          [ "$st" = True ] || continue
          [ -n "${now_ready[$pod]+x}" ] || continue          # gone from the node: fine
          [ "${now_ready[$pod]}" = True ] || bad+="$pod "
        done <<<"$BEFORE"
        unset now_ready
        if [ -z "$bad" ]; then healthy=1; break; fi
        why="pods not Ready: ${bad% }"
      done
      [ "$healthy" = 1 ] || rollback "k3s not healthy after switch: $why"
    fi
    if [ -n "$MONGO_PROBE" ]; then
      closed=""
      # One ssh to pite can time out while a platform node's k3s restarts (seen on
      # plat-nyc, 2026-12-21), so ssh failures are retried like closed ports.
      for ((i = 0; i < 6; i++)); do
        [ "$i" -gt 0 ] && sleep 10
        closed=$(ssh "${SSH_OPTS[@]}" john@pite /run/current-system/sw/bin/bash -s <<<"for a in $MONGO_PROBE; do for p in 30017 30018 30019; do timeout 4 bash -c \"exec 3<>/dev/tcp/\$a/\$p\" 2>/dev/null || echo \"closed \$a:\$p\"; done; done")
        rc=$?
        if [ "$rc" = 255 ]; then closed="ssh to pite failed"; continue; fi
        [ -z "$closed" ] && break
      done
      # Unverifiable is not the same as closed: leave the decision to the armed
      # timer instead of rolling back a host whose ports may be fine.
      if [ "$closed" = "ssh to pite failed" ] && [ "$HOST" != pite ]; then
        finish "FAILED (mongo probe: pite unreachable${deadline:+; host rolls back itself by $deadline})"
      fi
      [ -z "$closed" ] || rollback "mongo ports closed from pite: ${closed//$'\n'/, }"
    fi
    if [ "$armed" = 1 ]; then
      on "$SUDO systemctl stop fleet-deploy-rollback.timer" \
        || on "$SUDO systemctl stop fleet-deploy-rollback.timer" \
        || finish "FAILED (could not disarm the rollback timer; host rolls back by $deadline)"
      log "rollback timer disarmed"
    fi
  fi
else
  log "already at $(label "$STORE_PATH") ($mode); no copy or activation"
fi

# --- 9. probe ----------------------------------------------------------------
sys=/run/current-system; [ "$mode" = boot ] && sys=/nix/var/nix/profiles/system
mapfile -t p < <(on "readlink -f $sys $sys/kernel /run/booted-system/kernel")
[ "${#p[@]}" -eq 3 ] || finish "FAILED (probe)"
k1=$(kname "${p[2]}") k2=$(kname "${p[1]}")
if [ "${p[0]}" != "$STORE_PATH" ]; then finish "STALE (has $(label "${p[0]}") at $sys)" "$k1" "$k2"
elif [ "$mode" = boot ]; then finish "STAGED ($note): REBOOT NEEDED" "$k1" "$k2"
elif [ "${p[1]}" != "${p[2]}" ]; then finish "REBOOT NEEDED${note:+ ($note)}" "$k1" "$k2"
fi
finish "ok${note:+ ($note)}" "$k1" "$k2"
