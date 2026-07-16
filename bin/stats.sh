#!/usr/bin/env bash
# System-wide stats for the "other stats" section: load average, memory, disk.
# Emits simple KEY=VALUE lines to stdout.
set -uo pipefail

SCRIPT_DIR="$(cd -P "$(dirname "${BASH_SOURCE[0]}")" >/dev/null 2>&1 && pwd)"
# shellcheck source=../lib/common.sh
source "$SCRIPT_DIR/../lib/common.sh"

if [ -r /proc/loadavg ]; then
    read -r l1 l5 l15 _ < /proc/loadavg
    echo "LOAD_1=$l1"
    echo "LOAD_5=$l5"
    echo "LOAD_15=$l15"
fi

if command -v free >/dev/null 2>&1; then
    read -r _ mem_total mem_used mem_free _ _ mem_avail < <(free -k | awk '/^Mem:/ {print}')
    echo "MEM_TOTAL=$(common_human_mem_kb "$mem_total")"
    echo "MEM_USED=$(common_human_mem_kb "$mem_used")"
    echo "MEM_AVAILABLE=$(common_human_mem_kb "${mem_avail:-$mem_free}")"
fi

if command -v df >/dev/null 2>&1; then
    df -h / 2>/dev/null | awk 'NR==2 {print "DISK_USED="$3; print "DISK_TOTAL="$2; print "DISK_PCT="$5}'
fi

echo "UPTIME=$(uptime -p 2>/dev/null || echo unknown)"
