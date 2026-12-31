#!/usr/bin/env bash
# Fleet deploy: build every NixOS host's system closure from this checkout once,
# then `tofu apply` tofu/fleet-deploy, which pushes and activates the closures
# that changed (scripts/deploy-host.sh, one host at a time per k3s cluster).
# Never reboots. Run by .github/workflows/fleet-deploy.yml, or by hand from a
# clean checkout of master (see the bootstrap notes in the PR).
#   DRY_RUN=1   evaluate, build and plan only: no apply, no ntfy
#   ONLY="a b"  only these hosts (plus their AFTER predecessors, which tofu's
#               -target applies anyway); leaving out office skips the canary
#   WEEKLY=1    send the ntfy report even when nothing needs attention
#   HOST_TIMEOUT=1800  per-host cap on the closure copy
# Uses only bash builtins + git/nix/ssh/jq/tofu/flock/timeout/curl: an
# interactive PATH may put ripgrep first as `grep`, so the script never calls
# grep/sed locally.
set -uo pipefail

cd "$(git rev-parse --show-toplevel)" || exit 1

FLEET_STATE_DIR=${FLEET_STATE_DIR:-${XDG_STATE_HOME:-$HOME/.local/state}/fleet-deploy}
DRY_RUN=${DRY_RUN:-0}
ONLY=${ONLY:-}
WEEKLY=${WEEKLY:-0}
INVENTORY=tofu/fleet-deploy/hosts.json
LOG=$FLEET_STATE_DIR/run.log
ROWS=$FLEET_STATE_DIR/rows.md
TFVARS=$FLEET_STATE_DIR/closures.tfvars.json
export FLAKE=$PWD
export REPORT=$ROWS            # deploy-host.sh appends its row here; sorted into last-run.md at the end
export HOST_TIMEOUT=${HOST_TIMEOUT:-1800}
export TF_DATA_DIR=$FLEET_STATE_DIR/tf-data
[ -n "${FLEET_SSH_IDENTITY:-}" ] && export FLEET_SSH_IDENTITY
[ -n "${FLEET_KNOWN_HOSTS:-}" ] && export FLEET_KNOWN_HOSTS

SSH_OPTS=(-o BatchMode=yes -o ConnectTimeout=10 -o StrictHostKeyChecking=yes
          -o ServerAliveInterval=30 -o ServerAliveCountMax=10)
[ -n "${FLEET_SSH_IDENTITY:-}" ] && SSH_OPTS+=(-i "$FLEET_SSH_IDENTITY" -o IdentitiesOnly=yes)
[ -n "${FLEET_KNOWN_HOSTS:-}" ] && SSH_OPTS+=(-o UserKnownHostsFile="$FLEET_KNOWN_HOSTS")

mkdir -p "$FLEET_STATE_DIR"
exec 9>"$FLEET_STATE_DIR/lock"
flock -n 9 || { echo "fleet-deploy already running" >&2; exit 0; }
REV=$(git rev-parse HEAD)
# Queued push runs all check out the newest master, so after the first one the
# rest find their commit already deployed. deployed-rev exists only after a full
# run (no ONLY, no DRY_RUN) that needed no attention.
if [ "${SKIP_DEPLOYED:-0}" = 1 ] && [ -f "$FLEET_STATE_DIR/deployed-rev" ] \
   && [ "$(<"$FLEET_STATE_DIR/deployed-rev")" = "$REV" ]; then
  echo "${REV:0:12} is already deployed; nothing to do" >&2; exit 0
fi
[ -f "$LOG" ] && mv -f "$LOG" "$LOG.1"
: > "$ROWS"
rm -f "$FLEET_STATE_DIR/plan.txt"
STARTED=$(date -Is)

log()      { printf '%s %s\n' "$(date -Is)" "$*" | tee -a "$LOG" >&2; }
row()      { printf '| %s | %s | %s | %s |\n' "$1" "$2" "$3" "$4" >> "$ROWS"; }
selected() { [ -z "$ONLY" ] || [[ " $ONLY " == *" $1 "* ]]; }
label()    { local b=${1##*/}; echo "${b#*-}"; }              # store path -> name without hash
kname()    { local d=${1%/*}; d=${d##*/}; echo "${d#*-}"; }   # …/<hash>-linux-6.18.59/bzImage -> linux-6.18.59
reachable() { timeout 6 bash -c "exec 3<>/dev/tcp/$1/22" 2>/dev/null; }
on()       { ssh "${SSH_OPTS[@]}" "${SSHU[$1]}@${ADDR[$1]}" /run/current-system/sw/bin/bash -s <<<"$2"; }
has_row()  { local l; while IFS= read -r l; do [[ $l == "| $1 |"* ]] && return 0; done < "$ROWS"; return 1; }
count()    { local n=0 l; while IFS= read -r l; do [[ $l == *"$1"* ]] && n=$((n + 1)); done < "$REPORT_MD"; echo "$n"; }

# --- inventory -----------------------------------------------------------------
declare -A AFTER ADDR SSHU TF WANT DRV EXCLUDED
HOSTS=()
while IFS='|' read -r h after addr user tf; do
  HOSTS+=("$h"); AFTER[$h]=$after; ADDR[$h]=$addr; SSHU[$h]=$user; TF[$h]=$tf
done < <(jq -r 'to_entries[] | [.key, .value.AFTER, .value.ADDR, .value.SSH_USER, .value.TF] | join("|")' "$INVENTORY")
[ "${#HOSTS[@]}" -gt 0 ] || { echo "cannot read $INVENTORY" >&2; exit 1; }

# -target also applies a target's predecessors; select them so tofu sees their
# real closures instead of planning them to "".
if [ -n "$ONLY" ]; then
  for h in $ONLY; do
    [ -n "${ADDR[$h]+x}" ] || { echo "unknown host in ONLY: $h" >&2; exit 1; }
    a=${AFTER[$h]}
    while [ -n "$a" ]; do
      selected "$a" || { ONLY="$ONLY $a"; log "ONLY: adding $a (predecessor of $h)"; }
      a=${AFTER[$a]}
    done
  done
fi
SEL=()
for h in "${HOSTS[@]}"; do selected "$h" && SEL+=("$h"); done

exclude() { EXCLUDED[$1]=1; }
excluded() { [ -n "${EXCLUDED[$1]+x}" ]; }

# --- report + notify, on every exit -------------------------------------------
REPORT_MD=$FLEET_STATE_DIR/last-run.md
attention=0
finalize() {
  local h l
  {
    printf '# fleet deploy %s\n\ncommit %s\n\n' "$STARTED" "\`${REV:0:12}\`"
    printf '| host | result | kernel running | kernel after reboot |\n|---|---|---|---|\n'
    for h in "${HOSTS[@]}"; do
      while IFS= read -r l; do [[ $l == "| $h |"* ]] && printf '%s\n' "$l"; done < "$ROWS"
    done
  } > "$REPORT_MD"
  while IFS= read -r l; do
    case "$l" in
      "| "*" | FAILED"*|"| "*" | TIMEOUT"*|"| "*" | STALE"*|"| "*" | LOCKED"*|"| "*" | ROLLED BACK"*|"| "*" | NOT APPLIED"*) attention=1 ;;
    esac
  done < "$ROWS"
  [ "$DRY_RUN" = 1 ] && return 0
  [ -n "${FLEET_NTFY_FILE:-}" ] || return 0
  [ "$attention" = 1 ] || [ "$WEEKLY" = 1 ] || return 0
  notify
}
notify() {
  local f=$FLEET_NTFY_FILE prio=default tags=white_check_mark title
  [ -r "$f" ] || { log "no $f; no notification sent"; return 0; }
  set -a
  # shellcheck disable=SC1090 # the ntfy env file from OpenBao
  . "$f"
  set +a
  [ "$attention" = 1 ] && { prio=high; tags=warning; }
  title="fleet-deploy: $(count '| ok') ok, $(count 'REBOOT NEEDED') need reboot, $(count '| FAILED') failed, $(count '| TIMEOUT') timed out, $(count '| STALE') stale, $(count '| LOCKED') locked, $(count '| ROLLED BACK') rolled back, $(count '| NOT APPLIED') not applied, $(count '| OFFLINE') offline"
  curl -fsS -m 20 -H "Title: $title" -H "Priority: $prio" -H "Tags: $tags" \
    --data-binary @"$REPORT_MD" "${NTFY_TOPIC_URL:?}" >/dev/null || log "ntfy post failed"
}
trap finalize EXIT

log "fleet deploy of ${REV:0:12}: ${SEL[*]}"

# --- 1. evaluate ---------------------------------------------------------------
# One nix eval per host, four at a time (each is one core and 1-3 GB). The attributes must not be
# called outPath/drvPath: nix prints a set with an outPath as a plain string.
evaldir=$FLEET_STATE_DIR/eval
rm -rf "$evaldir" && mkdir -p "$evaldir"
eval_host() { # host
  nix eval --json ".#nixosConfigurations.$1.config.system.build.toplevel" \
    --apply 't: { out = t.outPath; drv = t.drvPath; }' \
    > "$evaldir/$1.json" 2> "$evaldir/$1.err" || rm -f "$evaldir/$1.json"
}
running=0
for h in "${SEL[@]}"; do
  if [ "$running" -ge 4 ]; then wait -n; running=$((running - 1)); fi
  eval_host "$h" & running=$((running + 1))
done
wait
for h in "${SEL[@]}"; do
  cat "$evaldir/$h.err" >> "$LOG"
  if [ -s "$evaldir/$h.json" ]; then
    WANT[$h]=$(jq -r .out "$evaldir/$h.json"); DRV[$h]=$(jq -r .drv "$evaldir/$h.json")
  else
    row "$h" "FAILED (eval)" – –; exclude "$h"; log "FAILED: $h does not evaluate"
    [ "$h" = office ] && { log "canary failed; stopping"; exit 1; }
  fi
done

# --- 2. build, once, for every evaluated host ------------------------------------
drvs=()
for h in "${SEL[@]}"; do excluded "$h" || drvs+=("${DRV[$h]}^*"); done
if [ "${#drvs[@]}" -gt 0 ]; then
  log "building ${#drvs[@]} closures"
  # Out-links are GC roots: the runner's auto-GC (min-free) deleted unrooted
  # closures between this build and their copy (2026-12-21). They live until the
  # next run replaces them.
  rm -rf "$FLEET_STATE_DIR/gcroots" && mkdir -p "$FLEET_STATE_DIR/gcroots"
  nix build --keep-going --out-link "$FLEET_STATE_DIR/gcroots/system" "${drvs[@]}" >>"$LOG" 2>&1
fi
for h in "${SEL[@]}"; do
  excluded "$h" && continue
  if ! nix path-info "${WANT[$h]}" >/dev/null 2>>"$LOG"; then
    row "$h" "FAILED (build)" – –; exclude "$h"; log "FAILED: $h does not build"
    [ "$h" = office ] && { log "canary failed; stopping"; exit 1; }
  fi
done

# --- 3. closures for tofu ---------------------------------------------------------
args=()
for h in "${SEL[@]}"; do excluded "$h" || args+=(--arg "$h" "${WANT[$h]}"); done
jq -n '{closures: $ARGS.named}' "${args[@]}" > "$TFVARS" || { log "cannot write $TFVARS"; exit 1; }

# --- 4. reachability ----------------------------------------------------------
for h in "${SEL[@]}"; do
  excluded "$h" && continue
  reachable "${ADDR[$h]}" || { row "$h" OFFLINE – –; exclude "$h"; log "$h offline"; }
done

# --- 5. hold everything downstream of a host that will not deploy ---------------
changed=1
while [ "$changed" = 1 ]; do
  changed=0
  for h in "${SEL[@]}"; do
    a=${AFTER[$h]}
    if [ -n "$a" ] && excluded "$a" && ! has_row "$h"; then
      row "$h" "HELD ($a not deployed)" – –; exclude "$h"; changed=1; log "$h held: $a not deployed"
    fi
  done
done

# --- 6. tofu init ---------------------------------------------------------------
if command -v tofu >/dev/null; then TOFU=(tofu); else TOFU=(nix shell nixpkgs#opentofu -c tofu); fi
TF_DIR=tofu/fleet-deploy
if ! "${TOFU[@]}" -chdir="$TF_DIR" init -input=false -no-color -reconfigure \
     -backend-config=path="$FLEET_STATE_DIR/fleet-deploy.tfstate" >>"$LOG" 2>&1; then
  log "FAILED: tofu init"; row tofu "FAILED (init)" – –; exit 1
fi

# --- 7. shared arguments ---------------------------------------------------------
base=(-input=false -no-color -parallelism=6 -var-file="$TFVARS")
common=("${base[@]}")
targets=0
for h in "${SEL[@]}"; do
  if [ -z "$ONLY" ]; then
    excluded "$h" && common+=(-exclude="${TF[$h]}")
  else
    excluded "$h" || { common+=(-target="${TF[$h]}"); targets=$((targets + 1)); }
  fi
done
if [ -n "$ONLY" ] && [ "$targets" = 0 ]; then
  log "nothing to deploy"; exit 0
fi

# --- 8. dry run -----------------------------------------------------------------
if [ "$DRY_RUN" = 1 ]; then
  "${TOFU[@]}" -chdir="$TF_DIR" plan "${common[@]}" > "$FLEET_STATE_DIR/plan.txt" 2>&1 \
    || log "tofu plan failed; see plan.txt"
  for h in "${SEL[@]}"; do
    excluded "$h" && continue
    if cur=$(on "$h" "readlink -f /nix/var/nix/profiles/system" 2>>"$LOG"); then
      if [ "$cur" = "${WANT[$h]}" ]; then row "$h" "DRY RUN: unchanged" – –
      else row "$h" "DRY RUN: $(label "$cur") (${cur:11:8}) → $(label "${WANT[$h]}") (${WANT[$h]:11:8})" – –; fi
    else
      row "$h" "FAILED (ssh)" – –
    fi
  done
  exit 0
fi

# --- 9. canary --------------------------------------------------------------------
if selected office && ! excluded office; then
  log "canary: office"
  if ! "${TOFU[@]}" -chdir="$TF_DIR" apply -auto-approve "${base[@]}" -target=terraform_data.office >>"$LOG" 2>&1; then
    has_row office || row office "FAILED (tofu apply)" – –
    log "canary failed; stopping"; exit 1
  fi
fi

# --- 10. full apply -----------------------------------------------------------------
log "tofu apply"
"${TOFU[@]}" -chdir="$TF_DIR" apply -auto-approve "${common[@]}" >>"$LOG" 2>&1
apply_rc=$?
log "tofu apply rc=$apply_rc"

# --- 11. rows for hosts tofu did not deploy --------------------------------------
for h in "${SEL[@]}"; do
  excluded "$h" && continue
  has_row "$h" && continue
  mapfile -t p < <(on "$h" "readlink -f /nix/var/nix/profiles/system /run/current-system /nix/var/nix/profiles/system/kernel /run/booted-system/kernel" 2>>"$LOG")
  if [ "${#p[@]}" -ne 4 ]; then row "$h" "FAILED (probe)" – –; continue; fi
  k1=$(kname "${p[3]}") k2=$(kname "${p[2]}")
  if [ "${p[0]}" = "${WANT[$h]}" ]; then
    if [ "${p[1]}" = "${p[0]}" ]; then row "$h" "ok (unchanged)" "$k1" "$k2"
    else row "$h" "STAGED: REBOOT NEEDED" "$k1" "$k2"; fi
  elif [ "$apply_rc" = 0 ]; then
    row "$h" "DRIFT (profile $(label "${p[0]}"))" "$k1" "$k2"
  else
    row "$h" "NOT APPLIED" "$k1" "$k2"
  fi
done

# --- 12. outcome ---------------------------------------------------------------------
finalize; trap - EXIT
log "done; report at $REPORT_MD"
if [ "$attention" = 1 ]; then rm -f "$FLEET_STATE_DIR/deployed-rev"; exit 1; fi
[ -n "$ONLY" ] || printf '%s\n' "$REV" > "$FLEET_STATE_DIR/deployed-rev"
exit 0
