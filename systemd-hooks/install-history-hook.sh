#!/usr/bin/env bash
# Opt-in, per-service precise history tracking via a systemd override drop-in.
# Never run automatically by install.sh — invoke explicitly per unit:
#
#   sudo systemd-hooks/install-history-hook.sh <unit-name> [dashboard-name]
#
# Idempotent: re-running with the same arguments is a no-op if the override
# already has matching content. Does not touch the original unit file.
set -euo pipefail

SCRIPT_DIR="$(cd -P "$(dirname "${BASH_SOURCE[0]}")" >/dev/null 2>&1 && pwd)"
REPO_ROOT="$(cd -P "$SCRIPT_DIR/.." >/dev/null 2>&1 && pwd)"

unit="${1:-}"
name="${2:-$unit}"

if [ -z "$unit" ]; then
    echo "Usage: $0 <unit-name> [dashboard-name]" >&2
    exit 1
fi

if [ "$(id -u)" -ne 0 ]; then
    echo "This must be run as root (it writes to /etc/systemd/system/)." >&2
    exit 1
fi

override_dir="/etc/systemd/system/${unit}.d"
override_file="$override_dir/hosting-history.conf"

rendered="$(sed -e "s#__REPO_ROOT__#$REPO_ROOT#g" -e "s#__NAME__#$name#g" \
    "$SCRIPT_DIR/hosting-history.conf.template")"

if [ -f "$override_file" ] && [ "$(cat "$override_file")" = "$rendered" ]; then
    echo "Override already installed and up to date: $override_file"
    exit 0
fi

mkdir -p "$override_dir"
printf '%s\n' "$rendered" > "$override_file"
systemctl daemon-reload
echo "Installed history hook for $unit -> $override_file"
echo "Restart the unit for the hook to take effect: systemctl restart $unit"
