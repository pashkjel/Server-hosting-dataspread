#!/usr/bin/env bash
# Diffs the current discover.sh snapshot against the cached snapshot from the
# last login and appends START/STOP transitions to the history log. This is
# the primary history mechanism — zero systemd edits required. Resolution is
# bounded by time between logins (a service that starts and stops between two
# logins won't be captured); acceptable for a personal, interactively-used
# server. See systemd-hooks/ for an opt-in, precise-timestamp alternative.
set -uo pipefail

SCRIPT_DIR="$(cd -P "$(dirname "${BASH_SOURCE[0]}")" >/dev/null 2>&1 && pwd)"
# shellcheck source=../lib/common.sh
source "$SCRIPT_DIR/../lib/common.sh"
common_load_dashboard_conf
common_ensure_runtime_dirs

CACHE_FILE="$CACHE_DIR/last-state.tsv"

declare -A old_status
if [ -f "$CACHE_FILE" ]; then
    while IFS='|' read -r name status; do
        [ -z "$name" ] && continue
        old_status["$name"]="$status"
    done < "$CACHE_FILE"
fi

CURRENT_SNAPSHOT="$1"  # path to a file with discover.sh output (caller-provided, avoids re-running discovery)
: > "$CACHE_FILE.new"

while IFS='|' read -r source name identifier cpu mem mem_abs status; do
    case "$source" in
        registered-systemd|registered-docker|registered-process|registered-idle) ;;
        *) continue ;;
    esac
    echo "$name|$status" >> "$CACHE_FILE.new"

    prev="${old_status[$name]:-}"
    if [ "$prev" != "RUNNING" ] && [ "$status" = "RUNNING" ]; then
        "$SCRIPT_DIR/history-log.sh" start "$name" "$identifier"
    elif [ "$prev" = "RUNNING" ] && [ "$status" != "RUNNING" ]; then
        "$SCRIPT_DIR/history-log.sh" stop "$name" "$identifier"
    fi
done < "$CURRENT_SNAPSHOT"

mv "$CACHE_FILE.new" "$CACHE_FILE"
