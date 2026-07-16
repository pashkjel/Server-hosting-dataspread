# Configuration reference

Two files, both under `config/`. Both are gitignored once created by
`install.sh` (copied from the `.example` templates) since they're specific to
your server.

## `config/services.conf`

Pipe-delimited, one line per service:

```
name|detect_type|detect_value|start_cmd|stop_cmd|log_path
```

| Field | Meaning |
|---|---|
| `name` | Display name on the dashboard. |
| `detect_type` | `systemd`, `docker`, or `process`. |
| `detect_value` | `systemd` → exact unit name. `docker` → exact container name. `process` → extended-regex matched against the full command line. |
| `start_cmd` / `stop_cmd` | Printed in the "Start/Stop Reference" section as text — never executed by the dashboard itself. |
| `log_path` | Optional. Tailed (last 3 lines) for the "Recent Logs" section. Leave blank to fall back to `journalctl -u <unit>` for systemd services, or omit the section entirely for others. |

This file is never `source`d as shell — fields are display-only text, so a
stray `$(...)` or backtick in a command string is inert.

Services listed here always appear on the dashboard, even when not currently
running (shown as `[DOWN]`) — resource-usage thresholds only apply to
*unregistered* processes discovered by the generic scan.

## `config/dashboard.conf`

Plain `KEY=VALUE`, safe to `source` directly:

| Key | Meaning |
|---|---|
| `CPU_THRESHOLD_PCT` / `MEM_THRESHOLD_PCT` | An unregistered process shows up in "Other Notable Processes" if it clears *either* threshold. |
| `MAX_UNREGISTERED_ROWS` | Cap on unregistered rows shown, applied after sorting by usage descending. |
| `HISTORY_DISPLAY_COUNT` | How many recent start/stop events to show. |
| `HISTORY_LOG` / `CACHE_DIR` | Runtime state paths, created by `install.sh`. |

## Notes on accuracy

- Per-process CPU/MEM% comes from a single `ps` sample (kernel-computed,
  decaying average over the process lifetime), not a two-sample delta — this
  keeps the dashboard fast (<1s) since it renders on every login, at the cost
  of being an average rather than an instantaneous reading. Cross-check
  against `top`/`docker stats` if a number looks surprising.
- History resolution (login-snapshot diff) is bounded by how often you log
  in — a service that starts and stops between two logins won't be captured.
  For exact timestamps on a specific systemd-managed service, opt in with
  `sudo systemd-hooks/install-history-hook.sh <unit-name>`.
