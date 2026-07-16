#!/usr/bin/env bash
# Installed (symlinked) into /etc/profile.d/ by install.sh when
# /etc/update-motd.d/ isn't available on this distro. Runs as the logging-in
# user (not root) — journalctl/docker access depends on that user's group
# membership; install.sh warns if it looks insufficient.
case "$-" in
    *i*) "__REPO_ROOT__/bin/render-motd.sh" ;;
esac
