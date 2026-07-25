#!/usr/bin/env bash
# Enumerate what's actually running on this box and merge it with the
# services.conf registry. Emits one record per line to stdout:
#
#   SOURCE|NAME|IDENTIFIER|CPU_PCT|MEM_PCT|MEM_ABS|STATUS
#
# SOURCE is one of: registered-systemd, registered-docker, registered-process,
#                    registered-idle, unregistered-process
#
# MEM_ABS is in raw KB for every source except registered-docker, where Docker
# already reports a human-formatted string (e.g. "45.2MiB") — render-motd.sh
# only runs the KB->human conversion for non-docker sources.
#
# Runnable standalone (no install needed) for dry-run testing:
#   bin/discover.sh
set -uo pipefail

SCRIPT_DIR="$(cd -P "$(dirname "${BASH_SOURCE[0]}")" >/dev/null 2>&1 && pwd)"
# shellcheck source=../lib/common.sh
source "$SCRIPT_DIR/../lib/common.sh"
common_load_dashboard_conf

WORKDIR="$(mktemp -d)"
trap 'rm -rf "$WORKDIR"' EXIT
CLAIMED_PIDS="$WORKDIR/claimed_pids"
MATCHED_NAMES="$WORKDIR/matched_names"
touch "$CLAIMED_PIDS" "$MATCHED_NAMES"

pids_stats() {
    # Sum CPU%/MEM%/RSS across a space-separated PID list. Prints "cpu mem rss_kb".
    local pids="$1"
    [ -z "$pids" ] && { echo "0 0 0"; return; }
    # shellcheck disable=SC2086
    ps -o pcpu=,pmem=,rss= -p $(echo "$pids" | tr ' ' ',') 2>/dev/null | \
        awk '{cpu+=$1; mem+=$2; rss+=$3} END {printf "%.1f %.1f %d", cpu+0, mem+0, rss+0}'
}

unit_pids() {
    # Best-effort PID enumeration for a systemd unit: cgroup procs file first
    # (catches forked workers), falling back to MainPID alone.
    local unit="$1"
    local cgroup_path
    cgroup_path=$(systemctl show "$unit" --property=ControlGroup --value 2>/dev/null)
    if [ -n "$cgroup_path" ] && [ -f "/sys/fs/cgroup${cgroup_path}/cgroup.procs" ]; then
        tr '\n' ' ' < "/sys/fs/cgroup${cgroup_path}/cgroup.procs" 2>/dev/null
        return
    fi
    systemctl show "$unit" --property=MainPID --value 2>/dev/null | grep -v '^0$'
}

# --- Pass 1: systemd -------------------------------------------------------
if command -v systemctl >/dev/null 2>&1; then
    running_units="$(systemctl list-units --type=service --state=running --no-legend --no-pager 2>/dev/null | awk '{print $1}')"
    while IFS='|' read -r name detect_type detect_value start_cmd stop_cmd log_path; do
        [ "$detect_type" = "systemd" ] || continue
        if echo "$running_units" | grep -qx "$detect_value"; then
            echo "$name" >> "$MATCHED_NAMES"
            pids="$(unit_pids "$detect_value")"
            for p in $pids; do echo "$p" >> "$CLAIMED_PIDS"; done
            read -r cpu mem rss <<< "$(pids_stats "$pids")"
            echo "registered-systemd|$name|$detect_value|$cpu|$mem|$rss|RUNNING"
        fi
    done < <(common_read_services)
fi

# --- Pass 2: docker ---------------------------------------------------------
if command -v docker >/dev/null 2>&1; then
    if docker info >/dev/null 2>&1; then
        docker_stats="$(docker stats --no-stream --format '{{.Name}}|{{.CPUPerc}}|{{.MemPerc}}|{{.MemUsage}}' 2>/dev/null)"
        while IFS='|' read -r name detect_type detect_value start_cmd stop_cmd log_path; do
            [ "$detect_type" = "docker" ] || continue
            line="$(echo "$docker_stats" | grep -F "$detect_value|" | head -n1)"
            if [ -n "$line" ]; then
                echo "$name" >> "$MATCHED_NAMES"
                cpu="$(echo "$line" | cut -d'|' -f2 | tr -d '%')"
                mem="$(echo "$line" | cut -d'|' -f3 | tr -d '%')"
                mem_usage="$(echo "$line" | cut -d'|' -f4 | cut -d'/' -f1 | xargs)"
                echo "registered-docker|$name|$detect_value|${cpu:-0}|${mem:-0}|$mem_usage|RUNNING"
            fi
        done < <(common_read_services)
    else
        echo "# docker: installed but not usable (permission denied or daemon down) — skipping docker discovery" >&2
    fi
fi

# --- Pass 3: generic process scan (also catches raw process-registered services) ---
# Two steps: first claim every PID matching a registered `process` pattern
# and aggregate them into ONE record per service name (a wrapper script plus
# its child process should count as one service, not two rows) — then treat
# whatever's left over as candidate unregistered processes.
PS_SNAPSHOT="$WORKDIR/ps_snapshot"
ps -eo pid=,pcpu=,pmem=,rss=,comm=,args= --sort=-pcpu 2>/dev/null | \
    awk '{ if ($5 !~ /^\[.*\]$/) print }' > "$PS_SNAPSHOT"

while IFS='|' read -r name detect_type detect_value start_cmd stop_cmd log_path; do
    [ "$detect_type" = "process" ] || continue
    pids=""
    while IFS= read -r line; do
        pid="$(echo "$line" | awk '{print $1}')"
        grep -qx "$pid" "$CLAIMED_PIDS" 2>/dev/null && continue
        args="$(echo "$line" | cut -d' ' -f6-)"
        echo "$args" | grep -qE "$detect_value" && pids="$pids $pid"
    done < "$PS_SNAPSHOT"
    pids="$(echo "$pids" | xargs)"
    [ -z "$pids" ] && continue
    echo "$name" >> "$MATCHED_NAMES"
    for p in $pids; do echo "$p" >> "$CLAIMED_PIDS"; done
    read -r cpu mem rss <<< "$(pids_stats "$pids")"
    echo "registered-process|$name|pids=${pids// /,}|$cpu|$mem|$rss|RUNNING"
done < <(common_read_services)

while IFS= read -r line; do
    pid="$(echo "$line" | awk '{print $1}')"
    cpu="$(echo "$line" | awk '{print $2}')"
    mem="$(echo "$line" | awk '{print $3}')"
    rss="$(echo "$line" | awk '{print $4}')"
    comm="$(echo "$line" | awk '{print $5}')"

    grep -qx "$pid" "$CLAIMED_PIDS" 2>/dev/null && continue
    # Skip this script's own short-lived helper invocations (ps/awk/grep/...)
    # — a process that's existed for a few milliseconds can read as near-100%
    # CPU purely from having a tiny lifetime denominator, which is noise, not
    # a real "notable process."
    case "$comm" in
        ps|awk|grep|sed|cut|sort|head|tail|xargs|tr|mktemp|dirname|readlink|cat) continue ;;
    esac
    if common_ge "$cpu" "$CPU_THRESHOLD_PCT" || common_ge "$mem" "$MEM_THRESHOLD_PCT"; then
        echo "unregistered-process|$comm|pid=$pid|$cpu|$mem|$rss|RUNNING"
    fi
done < "$PS_SNAPSHOT"

# --- Registered-idle: known services never seen running above -------------
while IFS='|' read -r name detect_type detect_value start_cmd stop_cmd log_path; do
    grep -qx "$name" "$MATCHED_NAMES" 2>/dev/null && continue
    echo "registered-idle|$name|$detect_value|0|0|0|STOPPED"
done < <(common_read_services)
