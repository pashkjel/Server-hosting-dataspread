#!/usr/bin/env bash
# Entrypoint called by the MOTD hook (or run directly for dry-run testing).
# Ties discover.sh + stats.sh + history-diff.sh together into a static text
# summary printed on login.
set -uo pipefail

SCRIPT_DIR="$(cd -P "$(dirname "${BASH_SOURCE[0]}")" >/dev/null 2>&1 && pwd)"
# shellcheck source=../lib/common.sh
source "$SCRIPT_DIR/../lib/common.sh"
common_load_dashboard_conf
common_ensure_runtime_dirs

SNAPSHOT="$(mktemp)"
WORKDIR_UNREG="$(mktemp)"
trap 'rm -f "$SNAPSHOT" "$SNAPSHOT.err" "$WORKDIR_UNREG"' EXIT
"$SCRIPT_DIR/discover.sh" > "$SNAPSHOT" 2>"$SNAPSHOT.err"

# History diff is best-effort — never let a logging failure break the MOTD.
"$SCRIPT_DIR/history-diff.sh" "$SNAPSHOT" 2>/dev/null || true

service_row() {
    local source="$1" name="$2" identifier="$3" cpu="$4" mem="$5" mem_abs="$6" status="$7"
    local mem_h="$mem_abs"
    [ "$source" != "registered-docker" ] && mem_h="$(common_human_mem_kb "$mem_abs")"
    if [ "$status" = "RUNNING" ]; then
        printf '  [UP]   %-20s cpu %5s%%  mem %5s%% (%s)\n' "$name" "$cpu" "$mem" "$mem_h"
    else
        printf '  [DOWN] %-20s (not running)\n' "$name"
    fi
}

echo "================================================================"
echo " Server Dashboard — $(hostname)  $(date -Is)"
echo "================================================================"
echo

echo "-- Your Services ------------------------------------------------"
sort -t'|' -k4,4nr -k5,5nr "$SNAPSHOT" 2>/dev/null | \
    awk -F'|' '$1 ~ /^registered-/' | \
    while IFS='|' read -r source name identifier cpu mem mem_abs status; do
        service_row "$source" "$name" "$identifier" "$cpu" "$mem" "$mem_abs" "$status"
    done
echo

echo "-- Other Notable Processes ----------------------------------------"
UNREG_FILE="$WORKDIR_UNREG"
sort -t'|' -k4,4nr -k5,5nr "$SNAPSHOT" 2>/dev/null | awk -F'|' '$1 == "unregistered-process"' > "$UNREG_FILE"
if [ -s "$UNREG_FILE" ]; then
    head -n "$MAX_UNREGISTERED_ROWS" "$UNREG_FILE" | \
        while IFS='|' read -r source name identifier cpu mem mem_abs status; do
            printf '  %-24s cpu %5s%%  mem %5s%% (%s)\n' "$name" "$cpu" "$mem" "$(common_human_mem_kb "$mem_abs")"
        done
else
    echo "  (nothing above the configured usage threshold)"
fi
echo

echo "-- Recent Logs ------------------------------------------------"
while IFS='|' read -r name detect_type detect_value start_cmd stop_cmd log_path; do
    echo "  $name:"
    if [ -n "$log_path" ] && [ -r "$log_path" ]; then
        tail -n 3 "$log_path" 2>/dev/null | sed 's/^/    /'
    elif [ -n "$log_path" ]; then
        echo "    (configured log path not readable: $log_path)"
    elif [ "$detect_type" = "systemd" ] && command -v journalctl >/dev/null 2>&1; then
        jout="$(journalctl -u "$detect_value" -n 3 --no-pager -q 2>/dev/null)"
        if [ -n "$jout" ]; then
            echo "$jout" | sed 's/^/    /'
        else
            echo "    (no matching journal entries)"
        fi
    else
        echo "    (no log configured)"
    fi
done < <(common_read_services)
echo

echo "-- Start/Stop Reference -----------------------------------------"
while IFS='|' read -r name detect_type detect_value start_cmd stop_cmd log_path; do
    printf '  %-20s start: %-40s stop: %s\n' "$name" "$start_cmd" "$stop_cmd"
done < <(common_read_services)
echo

echo "-- Run History (last $HISTORY_DISPLAY_COUNT) -----------------------------------"
if [ -f "$HISTORY_LOG" ]; then
    tail -n "$HISTORY_DISPLAY_COUNT" "$HISTORY_LOG" | \
        awk -F'|' '{printf "  %s  %-6s %-20s %s\n", $1, $2, $3, $4}'
else
    echo "  (no history yet)"
fi
echo

echo "-- System -------------------------------------------------------"
"$SCRIPT_DIR/stats.sh" 2>/dev/null | while IFS='=' read -r key val; do
    printf '  %-14s %s\n' "$key:" "$val"
done
echo "================================================================"
