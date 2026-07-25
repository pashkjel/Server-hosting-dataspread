#!/usr/bin/env bash
# Shared helpers: locating the repo, config parsing, formatting, threshold filtering.
# Sourced by bin/*.sh — not meant to be executed directly.

# Resolve the repo root regardless of where a script is invoked from (e.g. by
# a systemd unit pointing at an absolute path, or run directly from a checkout).
common_repo_root() {
    local src="${BASH_SOURCE[0]}"
    while [ -h "$src" ]; do
        local dir
        dir="$(cd -P "$(dirname "$src")" >/dev/null 2>&1 && pwd)"
        src="$(readlink "$src")"
        [[ $src != /* ]] && src="$dir/$src"
    done
    cd -P "$(dirname "$src")/.." >/dev/null 2>&1 && pwd
}

REPO_ROOT="$(common_repo_root)"
CONFIG_DIR="$REPO_ROOT/config"
DASHBOARD_CONF="$CONFIG_DIR/dashboard.conf"
SERVICES_CONF="$CONFIG_DIR/services.conf"

# Defaults, overridden by sourcing dashboard.conf if present.
CPU_THRESHOLD_PCT=1.0
MEM_THRESHOLD_PCT=0.5
MAX_UNREGISTERED_ROWS=10
HISTORY_DISPLAY_COUNT=5
HISTORY_LOG=/var/log/hosting-dashboard/history.log
CACHE_DIR=/var/lib/hosting-dashboard/cache
WWW_DIR=/var/www/hosting-dashboard
HTTP_PORT=8088

common_load_dashboard_conf() {
    if [ -f "$DASHBOARD_CONF" ]; then
        # KEY=VALUE only file, safe to source.
        # shellcheck source=/dev/null
        source "$DASHBOARD_CONF"
    fi
}

# Emits one line per configured service: name|detect_type|detect_value|start_cmd|stop_cmd|log_path
# Skips comments and blank lines. Does NOT source the file (fields hold command
# text meant to be printed, not executed as config).
common_read_services() {
    [ -f "$SERVICES_CONF" ] || return 0
    while IFS='|' read -r name detect_type detect_value start_cmd stop_cmd log_path; do
        [ -z "$name" ] && continue
        [[ "$name" == \#* ]] && continue
        printf '%s|%s|%s|%s|%s|%s\n' "$name" "$detect_type" "$detect_value" "$start_cmd" "$stop_cmd" "$log_path"
    done < "$SERVICES_CONF"
}

# Numeric comparison helper (bash has no native float compare).
common_ge() {
    awk -v a="$1" -v b="$2" 'BEGIN { exit !(a >= b) }'
}

common_human_mem_kb() {
    local kb="$1"
    awk -v kb="$kb" 'BEGIN {
        if (kb >= 1048576) printf "%.1fG", kb/1048576;
        else if (kb >= 1024) printf "%.0fM", kb/1024;
        else printf "%dK", kb;
    }'
}

common_ensure_runtime_dirs() {
    mkdir -p "$(dirname "$HISTORY_LOG")" "$CACHE_DIR" "$WWW_DIR" 2>/dev/null || true
}

# Escapes a string for safe interpolation into HTML — process names, log
# lines, and command-line args are attacker-influenceable (anyone who can
# start a process on this box, or make it into a log file, controls what
# ends up here), so every dynamic value in render-html.sh must pass through
# this before being written into the page.
common_html_escape() {
    # NOTE: bash 5.2+ treats an unescaped & in the replacement of ${var//pat/rep}
    # as "the matched text" (like sed's &) — every literal & below MUST be \&,
    # or e.g. &lt; silently becomes <lt; instead of &lt;.
    local s="$1"
    s="${s//&/\&amp;}"
    s="${s//</\&lt;}"
    s="${s//>/\&gt;}"
    s="${s//\"/\&quot;}"
    s="${s//\'/\&#39;}"
    printf '%s' "$s"
}
