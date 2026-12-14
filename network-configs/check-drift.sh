#!/usr/bin/env bash
# Alert-only drift check for the committed RouterOS exports.
#
# Compares a live router export against the committed network-configs/router.rsc
# and shouts if they differ. It deliberately NEVER overwrites or commits the
# baseline: an unexpected live configuration should be looked at by a human,
# and the baseline should only move when someone deliberately refreshes it with
# the exports documented in README.md.
#
# The first line of every export is a timestamp that changes on each run, so it
# is stripped before comparing.
#
# Usage:      ./check-drift.sh            # check, notify on drift, exit 1 on drift
#             ./check-drift.sh --quiet    # only print and exit; no ntfy
#
# Suggested timer (monthly, user scope, survives until reboot):
#   systemd-run --user --on-calendar=monthly --unit=agent-router-drift \
#     /home/john/repos/dotfiles/network-configs/check-drift.sh
# For a durable schedule put the same command in the NixOS configuration as a
# systemd.timers entry instead; nothing here depends on a timer existing.

set -uo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
baseline="$here/router.rsc"
live="$(mktemp /tmp/router-drift-XXXXXX.rsc)"
trap 'rm -f "$live"' EXIT

quiet=0
[[ "${1:-}" == "--quiet" ]] && quiet=1

notify() {
    local body="$1"
    [[ $quiet -eq 1 ]] && return 0
    local url
    url="$(. /run/agenix/ntfy-topic-url 2>/dev/null && printf '%s' "${NTFY_TOPIC_URL:-}")"
    [[ -n "$url" ]] || url="$(grep -oE 'https://[A-Za-z0-9._~/-]+' /run/agenix/ntfy-topic-url 2>/dev/null | head -1)"
    if [[ -z "$url" ]]; then
        echo "WARN: no ntfy topic URL available; skipping drift notification" >&2
        return 0
    fi
    curl -sS -m 15 -H "Priority: default" -H "Tags: mikrotik,warning" \
        -H "Title: RouterOS config drift" -d "$body" "$url" >/dev/null 2>&1 \
        || echo "WARN: notification delivery failed" >&2
}

if ! command -v mikrotik-connect >/dev/null 2>&1; then
    echo "ERROR: mikrotik-connect not found on PATH" >&2
    exit 2
fi

if [[ ! -r "$baseline" ]]; then
    echo "ERROR: baseline not readable: $baseline" >&2
    exit 2
fi

if ! mikrotik-connect r '/export' > "$live" 2>/dev/null; then
    echo "ERROR: router export failed; not comparing" >&2
    exit 2
fi

if [[ ! -s "$live" ]] || ! grep -q 'RouterOS' "$live"; then
    echo "ERROR: router export looks empty or malformed; not comparing" >&2
    exit 2
fi

# Compare everything except the export timestamp on line 1. Line endings are
# normalised first: mikrotik-connect allocates a pty, so RouterOS returns CRLF
# on this path while the committed baseline (exported without a pty) is LF.
# Without the tr, every line differs and the check cries wolf on a clean router.
#
# RouterOS does not export address-list entries in a stable order either: the
# same router alternated the position of two reolink-update entries across
# consecutive exports on 2026-12-13 and 2026-12-14, which is a set with one
# ordering, not drift. So each export is normalised into one logical line per
# statement (RouterOS wraps long commands with a trailing backslash) and the
# lines inside each `/section` block are sorted. A real change in any value
# still shows in the diff; only the ordering within a section is ignored.
normalise() {
    tr -d '\r' < "$1" | tail -n +2 | awk '
        /\\$/ { buf = buf substr($0, 1, length($0) - 1); next }
        { print buf $0; buf = "" }
        END { if (buf != "") print buf }
    ' | awk '
        /^\// { sec++ ; print sec "\t" $0; next }
        { print sec "\t" $0 }
    ' | sort -t $'\t' -k1,1n -k2 | cut -f2-
}
diff_out="$(diff <(normalise "$baseline") <(normalise "$live"))"
if [[ -z "$diff_out" ]]; then
    echo "OK: no drift between $baseline and the live router config"
    exit 0
fi

echo "DRIFT DETECTED: live router config differs from $baseline"
echo "$diff_out"
notify "DRIFT DETECTED between the committed router.rsc and the live config. Review the diff before refreshing the baseline; nothing was changed or committed. First lines: $(echo "$diff_out" | head -5 | tr '\n' ' ' | cut -c1-300)"
exit 1
