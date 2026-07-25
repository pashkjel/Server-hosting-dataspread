#!/usr/bin/env bash
# Idempotent setup: detects environment, provisions runtime state dirs and
# default config, and installs the systemd service + timer that serve and
# periodically refresh the dashboard web page. Safe to re-run — never
# overwrites existing config, never clobbers unrelated files, never touches
# existing systemd unit files outside the ones this installer owns.
#
# Installing the web service requires root + systemd. Without both, this
# script still sets up config/state and tells you how to run things by hand.
set -uo pipefail

SCRIPT_DIR="$(cd -P "$(dirname "${BASH_SOURCE[0]}")" >/dev/null 2>&1 && pwd)"
REPO_ROOT="$SCRIPT_DIR"

echo "Hosting dashboard install — repo root: $REPO_ROOT"
echo

# --- 1. Config files: copy .example -> real, only if absent ----------------
for base in dashboard services; do
    example="$REPO_ROOT/config/${base}.conf.example"
    real="$REPO_ROOT/config/${base}.conf"
    if [ -f "$real" ]; then
        echo "[config] $real already exists — leaving it untouched"
    else
        cp "$example" "$real"
        echo "[config] created $real from example — edit this to match your services"
    fi
done
echo

# Pull WWW_DIR / HTTP_PORT out of the (now-existing) real config so install
# honors any customization instead of hardcoding lib/common.sh's defaults.
WWW_DIR="/var/www/hosting-dashboard"
HTTP_PORT="8088"
if [ -f "$REPO_ROOT/config/dashboard.conf" ]; then
    # shellcheck source=/dev/null
    source "$REPO_ROOT/config/dashboard.conf"
fi

# --- 2. Detect privileges / init system / docker ----------------------------
IS_ROOT=0
[ "$(id -u)" -eq 0 ] && IS_ROOT=1

HAS_SYSTEMD=0
command -v systemctl >/dev/null 2>&1 && HAS_SYSTEMD=1

DOCKER_STATE="absent"
if command -v docker >/dev/null 2>&1; then
    if docker info >/dev/null 2>&1; then
        DOCKER_STATE="usable"
    else
        DOCKER_STATE="present-but-unusable"
    fi
fi

echo "[detect] root: $([ "$IS_ROOT" -eq 1 ] && echo yes || echo no)"
echo "[detect] systemd: $([ "$HAS_SYSTEMD" -eq 1 ] && echo yes || echo no)"
echo "[detect] docker: $DOCKER_STATE"
case "$DOCKER_STATE" in
    present-but-unusable)
        echo "  -> docker is installed but not usable by this user/context."
        echo "     If you expect docker discovery to work, check the daemon is running"
        echo "     and that this user is in the 'docker' group."
        ;;
esac
echo

# --- 3. Runtime state dirs ---------------------------------------------------
if [ "$IS_ROOT" -eq 1 ]; then
    mkdir -p /var/log/hosting-dashboard /var/lib/hosting-dashboard/cache "$WWW_DIR"
    echo "[state] created /var/log/hosting-dashboard, /var/lib/hosting-dashboard/cache, $WWW_DIR"
else
    echo "[state] not root — skipping /var/log, /var/lib, and $WWW_DIR setup."
    echo "        Re-run with sudo for full functionality, or point HISTORY_LOG/"
    echo "        CACHE_DIR/WWW_DIR in config/dashboard.conf at paths your user can write."
fi
echo

# --- 4. Install the systemd units that serve + refresh the page -------------
render_unit() {
    # $1 = template path, prints rendered content on stdout.
    sed -e "s#__REPO_ROOT__#$REPO_ROOT#g" \
        -e "s#__WWW_DIR__#$WWW_DIR#g" \
        -e "s#__PORT__#$HTTP_PORT#g" \
        -e "s#__RUN_AS_USER__#$RUN_AS_USER#g" \
        "$1"
}

install_unit() {
    # $1 = template path, $2 = target path under /etc/systemd/system/.
    local rendered target
    rendered="$(render_unit "$1")"
    target="$2"
    if [ -f "$target" ] && [ "$(cat "$target")" = "$rendered" ]; then
        echo "[web] $target already up to date"
        return 0
    fi
    if [ -e "$target" ]; then
        echo "[web] $target exists with different content — leaving it alone."
        echo "      Remove it manually first if you want this installer to manage it."
        return 1
    fi
    printf '%s\n' "$rendered" > "$target"
    echo "[web] installed $target"
}

if [ "$IS_ROOT" -eq 1 ] && [ "$HAS_SYSTEMD" -eq 1 ]; then
    # Run the static file server as an unprivileged user rather than root.
    # Prefer whoever invoked sudo; fall back to nobody if that's unavailable.
    RUN_AS_USER="${SUDO_USER:-nobody}"

    chmod +x "$REPO_ROOT/bin/render-html.sh"
    install_unit "$REPO_ROOT/web/hosting-dashboard-web.service.template" \
        /etc/systemd/system/hosting-dashboard-web.service
    install_unit "$REPO_ROOT/web/hosting-dashboard-refresh.service.template" \
        /etc/systemd/system/hosting-dashboard-refresh.service
    install_unit "$REPO_ROOT/web/hosting-dashboard-refresh.timer.template" \
        /etc/systemd/system/hosting-dashboard-refresh.timer

    systemctl daemon-reload
    systemctl enable --now hosting-dashboard-web.service hosting-dashboard-refresh.timer

    # Generate the page immediately rather than waiting for the first timer tick.
    "$REPO_ROOT/bin/render-html.sh" || echo "[web] initial render-html.sh run failed — check config/services.conf"

    echo "[web] serving $WWW_DIR on 127.0.0.1:$HTTP_PORT (loopback only, refreshed every 60s)"
elif [ "$IS_ROOT" -eq 1 ]; then
    echo "[web] no systemd found — can't auto-install the service/timer."
    echo "      Run bin/render-html.sh by hand (or via cron) and serve $WWW_DIR yourself,"
    echo "      e.g.: python3 -m http.server $HTTP_PORT --bind 127.0.0.1 --directory $WWW_DIR"
else
    echo "[web] not root — can't install systemd units or write to $WWW_DIR."
    echo "      Re-run with sudo for the automated setup, or point WWW_DIR at a directory"
    echo "      you own and serve/refresh it yourself."
fi
echo

# --- 5. Summary / next steps -------------------------------------------------
cat <<EOF
Done.

Next steps:
  1. Edit config/services.conf to describe your actual services
     (game server, Cloudflare tunnel, etc.) — placeholders are in there now.
  2. Preview without waiting for the timer: $REPO_ROOT/bin/discover.sh
                                             $REPO_ROOT/bin/render-html.sh
  3. Expose it on your tailnet (HTTPS, tailnet-only access, no port-forwarding):
       sudo tailscale serve --bg --https=443 http://127.0.0.1:$HTTP_PORT
     (flags vary by Tailscale version — check \`tailscale serve --help\`.)
     Then open https://<your-server-tailscale-name>/ from your phone.
  4. Optional — for exact start/stop timestamps on a systemd-managed service
     instead of refresh-interval resolution:
       sudo $REPO_ROOT/systemd-hooks/install-history-hook.sh <unit-name>
EOF
