# Server-hosting-dataspread

A lightweight web dashboard for a personal Linux server: open it in your
phone's browser over Tailscale and immediately see what's hosted, whether
it's up, resource usage, recent logs, and start/stop run history. A static
HTML page, regenerated on a timer and served locally — no app framework, no
database, just plain bash, a systemd timer, and Python's built-in
`http.server`. Reach it from your phone via `tailscale serve`, which gives
it HTTPS on your tailnet with no port-forwarding.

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
  refresh's snapshot against the last one.
- **System** — load average, memory, disk usage, uptime.

## Setup

```
sudo ./install.sh
```

This detects your init system, Docker availability, and privilege level,
creates `config/dashboard.conf` and `config/services.conf` from the bundled
examples if they don't already exist, and — if run as root with systemd
present — installs and starts:

- `hosting-dashboard-web.service` — serves `$WWW_DIR/index.html` on
  `127.0.0.1:$HTTP_PORT` (loopback only; it's not exposed to the network by
  itself).
- `hosting-dashboard-refresh.timer` — regenerates the page every 60s.

Safe to re-run — it never overwrites your config or duplicates a unit it
already installed.

After installing:

1. Edit `config/services.conf` to describe your actual services (see
   `config/services.conf.example` for the format, and
   [`docs/CONFIG.md`](docs/CONFIG.md) for the full reference). Placeholder
   entries are included for a raw-process game server and a systemd-managed
   Cloudflare tunnel — adjust or remove them.
2. Preview without waiting for the timer:
   ```
   bin/discover.sh        # raw discovery output
   bin/render-html.sh     # regenerates $WWW_DIR/index.html
   ```
3. Expose it on your tailnet:
   ```
   sudo tailscale serve --bg --https=443 http://127.0.0.1:8088
   ```
   (adjust the port if you changed `HTTP_PORT`; flags vary by Tailscale
   version — check `tailscale serve --help`). Then open
   `https://<your-server-tailscale-name>/` from your phone.

## How discovery works

`bin/discover.sh` runs three passes — systemd units, Docker containers (if
Docker is present and usable), and a generic `ps` scan for anything else
(e.g. a game server launched by hand in `screen`/`tmux`) — and merges them
against your `services.conf` registry. Unregistered processes are only kept
if they clear the usage thresholds in `dashboard.conf`; registered services
always show, running or not.

## Optional: precise start/stop timestamps

The default history mechanism (`bin/history-diff.sh`) compares each
refresh's snapshot to the last one, so resolution is bounded by the refresh
interval (60s by default). For a specific systemd-managed service, you can
opt into exact timestamps via a non-destructive `systemctl` override:

```
sudo systemd-hooks/install-history-hook.sh <unit-name>
```

This is never run automatically — it's an explicit, per-service opt-in that
doesn't touch your existing unit files.

## Repo layout

```
bin/            discovery, stats, HTML rendering, and history scripts
lib/common.sh   shared config parsing / formatting / HTML-escaping helpers
config/         *.conf.example templates (real .conf files are gitignored)
web/            systemd unit templates for serving + periodically refreshing the page
systemd-hooks/  optional opt-in precise-history override
docs/           configuration reference
```
