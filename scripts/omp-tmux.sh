#!/usr/bin/env bash
# DESCRIPTION: Record which tmux panes hold which OMP session, and auto-resume them after tmux-resurrect restores a layout.
#
# tmux-resurrect restores windows and panes, but not the programs typed into
# them: the agent panes are plain shells with `omp` started inside, so the
# snapshot has no command to replay (@resurrect-processes stays off). Two
# resurrect hooks, set in nixos/home-cli.nix, make OMP come back on its own:
#
#   record  @resurrect-hook-post-save-all     every 2 min via continuum: write
#           "target<TAB>title<TAB>session-file" for each agent pane to
#           ~/.local/state/omp-tmux/panes.tsv
#   resume  @resurrect-hook-post-restore-all  after a restore: send
#           `omp --resume <file>` into each restored pane
#
# Session identification, best first:
#   1. the session `.jsonl` the omp process on the pane tty holds open (exact;
#      follows chats switched inside the TUI, which leave the cmdline stale)
#   2. `--resume <path>`, `--resume <id-prefix>` or `--session-id <uuid>` from the
#      omp process cmdline (the chat omp was started with)
#   3. pane title contains the session's title record (fallback; newest mtime
#      wins, and a session file is claimed by at most one pane)
set -u

SESSIONS="${OMP_SESSIONS_DIR:-$HOME/.omp/agent/sessions}"
STATE_DIR="${XDG_STATE_HOME:-$HOME/.local/state}/omp-tmux"
STATE_FILE="${OMP_TMUX_STATE:-$STATE_DIR/panes.tsv}"
LOG_FILE="${OMP_TMUX_LOG:-$STATE_DIR/hook.log}"
SNAPSHOT="${OMP_TMUX_SNAPSHOT:-$HOME/.tmux/resurrect/last}"
TMUX_BIN="${OMP_TMUX_BIN:-tmux}"
DRY="${OMP_TMUX_DRY:-}"

export PATH="$HOME/.nix-profile/bin:/etc/profiles/per-user/$USER/bin:/run/current-system/sw/bin:$PATH"

IDX=""
MATCH=""
declare -A PANE_CMD=()
declare -A SNAP_TITLE=()

log() { printf '%s [%s] %s\n' "$(date '+%F %T')" "$$" "$*" >> "$LOG_FILE"; }

# omp runs on the pane tty as `<store>/bin/omp`, the wrapper
# `/run/current-system/sw/bin/omp`, or (older builds) `<store>/bin/.omp-wrapped`.
find_omp() {
	local tty="$1" args
	while read -r _ args; do
		case "$args" in
			*"/bin/omp "* | *"/bin/omp" | *".omp-wrapped"*) printf '%s\n' "$args"; return 0 ;;
		esac
	done < <(ps -ww -t "$tty" -o pid=,args= 2>/dev/null)
	return 0
}

# The session file an omp process on the pane tty holds open. The bash wrapper
# holds none; its omp child does. Subagent transcripts sit one directory deeper
# (`<project>/<session>/<agent>.jsonl`) and are not the pane's chat.
session_from_fds() {
	local tty="$1" pid args fd f rel
	while read -r pid args; do
		case "$args" in
			*"/bin/omp "* | *"/bin/omp" | *".omp-wrapped"*) ;;
			*) continue ;;
		esac
		for fd in "/proc/$pid/fd/"*; do
			f=$(readlink -- "$fd" 2>/dev/null) || continue
			case "$f" in "$SESSIONS"/*/*.jsonl) ;; *) continue ;; esac
			rel="${f#"$SESSIONS"/}"
			case "$rel" in */*/*) continue ;; esac
			printf '%s\n' "$f"
			return 0
		done
	done < <(ps -ww -t "$tty" -o pid=,args= 2>/dev/null)
	return 0
}

# A session reference is either a path or an id (prefix); files are
# `<timestamp>_<uuid>.jsonl`.
resolve_ref() {
	local v="$1"
	[ -n "$v" ] || return 0
	case "$v" in
		*/* | *.jsonl) [ -f "$v" ] && { printf '%s\n' "$v"; return 0; } ;;
	esac
	local -a m=()
	shopt -s nullglob
	m=("$SESSIONS"/*/*_"$v"*.jsonl)
	shopt -u nullglob
	[ ${#m[@]} -gt 0 ] || return 0
	[ ${#m[@]} -eq 1 ] && { printf '%s\n' "${m[0]}"; return 0; }
	# shellcheck disable=SC2012 # names cannot hold newlines here; only the newest matters
	ls -t -- "${m[@]}" 2>/dev/null | head -n1
}

# Session files that carry a title, newest first: "<file><TAB><title>". The
# title lives on the first line: either a `title` record or the `session`
# record (older sessions have no separate title record). There are ~10k
# session files, so walk them in one python process.
build_title_index() {
	IDX=$(mktemp) || return 1
	if command -v python3 >/dev/null 2>&1; then
		python3 - "$SESSIONS" > "$IDX" <<'PY'
import json, os, sys
rows = []
for d, _, names in os.walk(sys.argv[1]):
    for n in names:
        if not n.endswith(".jsonl"):
            continue
        f = os.path.join(d, n)
        try:
            with open(f, "rb") as fh:
                first = fh.readline()
            obj = json.loads(first)
            t = obj.get("title") if isinstance(obj, dict) else None
            if not isinstance(t, str) or not t:
                continue
            st = os.stat(f)
        except (OSError, ValueError):
            continue
        rows.append((st.st_mtime, f, t))
for _, f, t in sorted(rows, reverse=True):
    print(f"{f}\t{t}")
PY
	else
		local f first
		while IFS=$'\t' read -r _ f; do
			IFS= read -r first < "$f" 2>/dev/null || continue
			if [[ "$first" =~ \"title\":\"([^\"]*)\" ]]; then
				printf '%s\t%s\n' "$f" "${BASH_REMATCH[1]}" >> "$IDX"
			fi
		done < <(find "$SESSIONS" -name '*.jsonl' -printf '%T@\t%p\n' 2>/dev/null | sort -nr)
	fi
}

# Best unclaimed session whose title is contained in the pane title -> MATCH.
title_match() {
	local pane_title="$1" claimed="$2" f t
	MATCH=""
	[ -n "$IDX" ] || build_title_index
	while IFS=$'\t' read -r f t; do
		[ -n "$t" ] || continue
		case "$pane_title" in *"$t"*) ;; *) continue ;; esac
		if [ -n "$claimed" ] && grep -qxF -- "$f" "$claimed"; then continue; fi
		MATCH="$f"
		return 0
	done < "${IDX:-/dev/null}"
}

record() {
	mkdir -p "$STATE_DIR" "$(dirname "$STATE_FILE")"
	local claimed tmp target title tty args i file
	IDX=""
	claimed=$(mktemp) || return 1
	tmp=$(mktemp "$(dirname "$STATE_FILE")/panes.XXXXXX") || return 1
	trap 'rm -f -- "$claimed" "$tmp" "${IDX:-}"' RETURN

	while IFS=$'\t' read -r target title tty; do
		[ -n "$target" ] || continue
		[ -n "$tty" ] || continue
		args=$(find_omp "$tty")
		[ -n "$args" ] || continue

		file=$(session_from_fds "$tty")
		local -a toks=()
		read -ra toks <<< "$args"
		for ((i = 0; i < ${#toks[@]}; i++)); do
			case "${toks[i]}" in
				--resume=*) [ -n "$file" ] || file=$(resolve_ref "${toks[i]#--resume=}") ;;
				--resume | -r) [ -n "$file" ] || file=$(resolve_ref "${toks[i + 1]:-}") ;;
				--session-id=*) [ -n "$file" ] || file=$(resolve_ref "${toks[i]#--session-id=}") ;;
				--session-id) [ -n "$file" ] || file=$(resolve_ref "${toks[i + 1]:-}") ;;
			esac
		done

		if [ -z "$file" ]; then
			title_match "$title" "$claimed"
			file="$MATCH"
		fi

		[ -n "$file" ] && printf '%s\n' "$file" >> "$claimed"
		printf '%s\t%s\t%s\n' "$target" "$title" "$file" >> "$tmp"
	done < <("$TMUX_BIN" list-panes -a -F '#{session_name}:#{window_index}.#{pane_index}	#{pane_title}	#{pane_tty}')

	mv -- "$tmp" "$STATE_FILE"
	log "record: $(wc -l < "$STATE_FILE") agent panes -> $STATE_FILE"
}

read_panes() {
	PANE_CMD=()
	local t c
	while IFS=$'\t' read -r t c; do
		[ -n "$t" ] || continue
		PANE_CMD["$t"]="$c"
	done < <("$TMUX_BIN" list-panes -a -F '#{session_name}:#{window_index}.#{pane_index}	#{pane_current_command}')
}

# Snapshot pane titles, keyed by target, to check the restored layout is the one
# the state file was recorded against. The live pane title is useless here: the
# restored shell's prompt overwrites it as soon as the shell starts. A spinner
# frame in the "π" prefixed title ticks between the save and the hook, so
# compare after dropping the "π <glyph> " prefix.
load_snapshot() {
	SNAP_TITLE=()
	[ -r "$SNAPSHOT" ] || return 0
	local kind s w _wact _flags pi title _rest
	while IFS=$'\t' read -r kind s w _wact _flags pi title _rest; do
		[ "$kind" = pane ] || continue
		SNAP_TITLE["$s:$w.$pi"]="$title"
	done < "$SNAPSHOT"
}

norm_title() { printf '%s' "$1" | sed 's/^[^ ]* [^ ]* //'; }

resume() {
	[ -f "$STATE_FILE" ] || { log "resume: no state file"; return 0; }
	local -a lines=()
	mapfile -t lines < "$STATE_FILE"
	[ ${#lines[@]} -gt 0 ] || return 0
	IDX=""
	trap 'rm -f -- "${IDX:-}"' RETURN

	# Restored panes are shells; wait for them to finish starting.
	local deadline=$((SECONDS + 20)) busy line target title file cmd
	while [ $SECONDS -lt $deadline ]; do
		read_panes
		busy=0
		for line in "${lines[@]}"; do
			IFS=$'\t' read -r target title file <<< "$line"
			[ -n "$target" ] || continue
			cmd=${PANE_CMD[$target]:-}
			case "$cmd" in fish | bash | sh | zsh) ;; *) busy=$((busy + 1)) ;; esac
		done
		[ "$busy" -eq 0 ] && break
		sleep 0.5
	done
	sleep 1
	read_panes
	load_snapshot

	local sent=0 skipped=0 snap
	for line in "${lines[@]}"; do
		IFS=$'\t' read -r target title file <<< "$line"
		[ -n "$target" ] || continue
		cmd=${PANE_CMD[$target]:-}
		[ -n "$cmd" ] || { log "resume: skip $target (pane missing)"; skipped=$((skipped + 1)); continue; }
		case "$cmd" in
			fish | bash | sh | zsh) ;;
			*) log "resume: skip $target (not a shell: $cmd)"; skipped=$((skipped + 1)); continue ;;
		esac
		snap=${SNAP_TITLE[$target]:-}
		if [ -n "$snap" ] && [ -n "$title" ] && [ "$(norm_title "$snap")" != "$(norm_title "$title")" ]; then
			log "resume: skip $target (snapshot title differs: [$snap] != [$title])"
			skipped=$((skipped + 1))
			continue
		fi
		if [ -z "$file" ] || [ ! -f "$file" ]; then
			title_match "$title" ""
			file="$MATCH"
		fi
		if [ -z "$file" ] || [ ! -f "$file" ]; then
			log "resume: skip $target (no session file)"
			skipped=$((skipped + 1))
			continue
		fi
		if [ -n "$DRY" ]; then
			printf 'DRY %s: omp --resume %s\n' "$target" "$file"
		else
			"$TMUX_BIN" send-keys -t "$target" "omp --resume '$file'" Enter
		fi
		log "resume: $target <- $file"
		sent=$((sent + 1))
		sleep 0.2
	done
	log "resume: done sent=$sent skipped=$skipped"
}

case "${1:-}" in
	record) record ;;
	resume) resume ;;
	*) echo "usage: $0 record|resume" >&2; exit 2 ;;
esac
