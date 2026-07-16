# Server-hosting-dataspread

A lightweight login dashboard for a personal Linux server: SSH in (including
over Tailscale from your phone) and immediately see what's hosted, whether
it's up, resource usage, recent logs, and start/stop run history — as a
static summary printed at login, like a fancy MOTD. No web UI, no daemon, no
database — plain bash and standard Linux tools.

## What it shows

- **Your Services** — everything you've registered in `config/services.conf`
  (systemd units, Docker containers, or raw processes), always listed even
  when stopped, sorted by resource usage.
- **Other Notable Processes** — anything else running above a configurable
  CPU/RAM threshold, so you catch things you forgot were running without
  drowning in clutter from every small background process.
- **Recent Logs** — last few log lines per registered service.
- **Start/Stop Reference** — the command to start or stop each service
  (printed as text; nothing here executes automatically).
- **Run History** — recent start/stop events, tracked by diffing each
  login's snapshot against the last one.
- **System** — load average, memory, disk usage, uptime.

## Setup

```
./install.sh
```

This detects your init system, Docker availability, and privilege level,
then installs the login hook (preferring `/etc/update-motd.d/`, falling back
to `/etc/profile.d/`, then `~/.bashrc` if not run as root), and creates
`config/dashboard.conf` and `config/services.conf` from the bundled examples
if they don't already exist. Safe to re-run — it never overwrites your
config or duplicates the login hook.

After installing:

1. Edit `config/services.conf` to describe your actual services (see
   `config/services.conf.example` for the format, and
   [`docs/CONFIG.md`](docs/CONFIG.md) for the full reference). Placeholder
   entries are included for a raw-process game server and a systemd-managed
   Cloudflare tunnel — adjust or remove them.
2. Preview without needing to log out first:
   ```
   bin/discover.sh        # raw discovery output
   bin/render-motd.sh     # the full formatted dashboard
   ```
3. Open a fresh SSH session and confirm it renders automatically.

## How discovery works

`bin/discover.sh` runs three passes — systemd units, Docker containers (if
Docker is present and usable), and a generic `ps` scan for anything else
(e.g. a game server launched by hand in `screen`/`tmux`) — and merges them
against your `services.conf` registry. Unregistered processes are only kept
if they clear the usage thresholds in `dashboard.conf`; registered services
always show, running or not.

## Optional: precise start/stop timestamps

The default history mechanism (`bin/history-diff.sh`) compares each login's
snapshot to the last one, so resolution is bounded by how often you log in.
For a specific systemd-managed service, you can opt into exact timestamps
via a non-destructive `systemctl` override:

```
sudo systemd-hooks/install-history-hook.sh <unit-name>
```

This is never run automatically — it's an explicit, per-service opt-in that
doesn't touch your existing unit files.

## Repo layout

```
bin/            discovery, stats, rendering, and history scripts
lib/common.sh   shared config parsing / formatting helpers
config/         *.conf.example templates (real .conf files are gitignored)
motd.d/         wrapper installed into /etc/update-motd.d/
profile.d/      fallback wrapper installed into /etc/profile.d/
systemd-hooks/  optional opt-in precise-history override
docs/           configuration reference
```
