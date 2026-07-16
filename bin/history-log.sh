#!/usr/bin/env bash
# Append a start/stop event to the history log. Used directly by the optional
# systemd ExecStartPre/ExecStopPost hooks (see systemd-hooks/), and callable
# by hand for manual annotation.
#
# Usage: history-log.sh start|stop <name> [detail]
set -uo pipefail

SCRIPT_DIR="$(cd -P "$(dirname "${BASH_SOURCE[0]}")" >/dev/null 2>&1 && pwd)"
# shellcheck source=../lib/common.sh
source "$SCRIPT_DIR/../lib/common.sh"
common_load_dashboard_conf
common_ensure_runtime_dirs

action="${1:-}"
name="${2:-}"
detail="${3:-}"

if [ -z "$action" ] || [ -z "$name" ]; then
    echo "Usage: $0 start|stop <name> [detail]" >&2
    exit 1
fi

case "$action" in
    start) event="START" ;;
    stop)  event="STOP" ;;
    *) echo "Unknown action: $action (expected start|stop)" >&2; exit 1 ;;
esac

timestamp="$(date -Is)"
printf '%s|%s|%s|%s\n' "$timestamp" "$event" "$name" "$detail" >> "$HISTORY_LOG"
