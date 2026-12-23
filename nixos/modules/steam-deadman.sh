#!/usr/bin/env bash
# steam-deadman: reboot the steam VM when the lobby watcher stops completing
# polls. Run every minute by steam-deadman.timer.
#
# Healthy watchers log `event="poll"` to their state log every 15 s. The log
# also grows while SteamAPI init retries fail, so check the last poll timestamp,
# not file mtime. A persistent failure marker prevents a log-rotation/copytruncate
# race from rebooting immediately, and STATE_DIR/reboots caps reboots across boots.
#
# Must run without errexit: a log with no poll line makes the grep below fail,
# and that is a case this script has to act on.
set -uo pipefail

LOG=${LOBBY_WATCHER_LOG:-/home/steam/.local/state/lobby-watcher.log}
RUN_DIR=${STEAM_DEADMAN_RUN_DIR:-/run/steam-deadman}
STATE_DIR=${STEAM_DEADMAN_STATE_DIR:-/var/lib/steam-deadman}
FAIL_FILE="$RUN_DIR/unhealthy-since"
REBOOT_LOG="$STATE_DIR/reboots"

STALE_SECS=300
GRACE_SECS=180
MIN_UPTIME_SECS=900
MAX_REBOOTS_PER_DAY=3
TAIL_LINES=5000

now=$(date +%s)
uptime_secs=$(cut -d. -f1 /proc/uptime)
if [ "$uptime_secs" -lt "$MIN_UPTIME_SECS" ]; then
  exit 0
fi

last_poll=$(tail -n "$TAIL_LINES" "$LOG" 2>/dev/null | grep -aF 'event="poll"' | tail -n 1 | awk '{print $1}')
last_epoch=
if [ -n "$last_poll" ]; then
  last_epoch=$(date -d "$last_poll" +%s 2>/dev/null) || last_epoch=
fi
if [ -n "$last_epoch" ] && [ "$((now - last_epoch))" -le "$STALE_SECS" ]; then
  rm -f "$FAIL_FILE"
  exit 0
fi

mkdir -p "$RUN_DIR" "$STATE_DIR"
if [ ! -f "$FAIL_FILE" ]; then
  echo "$now" > "$FAIL_FILE"
fi
since=$(cat "$FAIL_FILE" 2>/dev/null)
case "$since" in ''|*[!0-9]*) since=$now ;; esac
elapsed=$((now - since))
if [ "$elapsed" -lt "$GRACE_SECS" ]; then
  exit 0
fi

touch "$REBOOT_LOG"
awk -v now="$now" '$1 ~ /^[0-9]+$/ && now - $1 < 86400' "$REBOOT_LOG" > "$REBOOT_LOG.tmp"
mv "$REBOOT_LOG.tmp" "$REBOOT_LOG"
recent=$(awk 'END {print NR}' "$REBOOT_LOG")
if [ "$recent" -ge "$MAX_REBOOTS_PER_DAY" ]; then
  echo "steam-deadman: watcher unhealthy for ${elapsed}s but reboot cap reached ($recent in 24h)" >&2
  exit 0
fi
echo "$now" >> "$REBOOT_LOG"
echo "steam-deadman: no lobby poll for more than ${STALE_SECS}s (unhealthy ${elapsed}s); rebooting" >&2
sync
systemctl reboot
exit 0
