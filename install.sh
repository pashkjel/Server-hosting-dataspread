#!/usr/bin/env bash
# Idempotent setup: detects environment, provisions runtime state dirs and
# default config, and wires the dashboard into the login flow. Safe to re-run
# — never overwrites existing config, never duplicates the MOTD hook, never
# touches existing systemd unit files.
set -uo pipefail

SCRIPT_DIR="$(cd -P "$(dirname "${BASH_SOURCE[0]}")" >/dev/null 2>&1 && pwd)"
REPO_ROOT="$SCRIPT_DIR"
BEGIN_MARKER="# BEGIN hosting-dashboard-motd"
END_MARKER="# END hosting-dashboard-motd"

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
    mkdir -p /var/log/hosting-dashboard /var/lib/hosting-dashboard/cache
    echo "[state] created /var/log/hosting-dashboard and /var/lib/hosting-dashboard/cache"
else
    echo "[state] not root — skipping /var/log and /var/lib setup."
    echo "        Re-run with sudo for full functionality, or the dashboard will"
    echo "        fall back to whatever HISTORY_LOG/CACHE_DIR paths you set in"
    echo "        config/dashboard.conf (must be writable by your user)."
fi
echo

# --- 4. Install the MOTD hook, in preference order --------------------------
install_update_motd_d() {
    local target="/etc/update-motd.d/99-hosting-dashboard"
    local rendered
    rendered="$(sed "s#__REPO_ROOT__#$REPO_ROOT#g" "$REPO_ROOT/motd.d/99-hosting-dashboard")"
    if [ -f "$target" ] && [ "$(cat "$target")" = "$rendered" ]; then
        echo "[motd] already installed and up to date at $target"
        return 0
    fi
    if [ -e "$target" ]; then
        echo "[motd] $target already exists with different content — leaving it alone."
        echo "       Remove it manually first if you want this installer to manage it."
        return 1
    fi
    chmod +x "$REPO_ROOT/bin/render-motd.sh"
    printf '%s\n' "$rendered" > "$target"
    chmod +x "$target"
    echo "[motd] installed via /etc/update-motd.d/99-hosting-dashboard"
    return 0
}

install_profile_d() {
    local target="/etc/profile.d/hosting-dashboard.sh"
    if [ -e "$target" ]; then
        echo "[motd] $target already exists — leaving it untouched"
        return 0
    fi
    sed "s#__REPO_ROOT__#$REPO_ROOT#g" "$REPO_ROOT/profile.d/hosting-dashboard.sh" > "$target"
    chmod +x "$target" "$REPO_ROOT/bin/render-motd.sh"
    echo "[motd] installed via /etc/profile.d/hosting-dashboard.sh"
    return 0
}

install_bashrc_fallback() {
    local rc="$HOME/.bashrc"
    chmod +x "$REPO_ROOT/bin/render-motd.sh"
    if grep -qF "$BEGIN_MARKER" "$rc" 2>/dev/null; then
        echo "[motd] already appended to $rc"
        return 0
    fi
    {
        echo "$BEGIN_MARKER"
        echo "case \"\$-\" in *i*) \"$REPO_ROOT/bin/render-motd.sh\" ;; esac"
        echo "$END_MARKER"
    } >> "$rc"
    echo "[motd] appended to $rc (idempotency-marked, safe to re-run)"
}

if [ "$IS_ROOT" -eq 1 ] && [ -d /etc/update-motd.d ]; then
    install_update_motd_d
elif [ "$IS_ROOT" -eq 1 ]; then
    install_profile_d
    echo "  note: this distro has no /etc/update-motd.d/; installed via profile.d instead."
else
    echo "[motd] not root — falling back to ~/.bashrc for your own login shell only."
    install_bashrc_fallback
fi
echo

# --- 5. Summary / next steps -------------------------------------------------
cat <<EOF
Done.

Next steps:
  1. Edit config/services.conf to describe your actual services
     (game server, Cloudflare tunnel, etc.) — placeholders are in there now.
  2. Preview without logging out: $REPO_ROOT/bin/discover.sh
                                   $REPO_ROOT/bin/render-motd.sh
  3. Optional — for exact start/stop timestamps on a systemd-managed service
     instead of login-interval resolution:
       sudo $REPO_ROOT/systemd-hooks/install-history-hook.sh <unit-name>
  4. Open a fresh SSH session to see it render automatically.
EOF
