#!/usr/bin/env bash
# Regenerates the static dashboard page at $WWW_DIR/index.html. Invoked
# periodically by the hosting-dashboard-refresh.timer systemd unit (see
# web/), or run directly for dry-run testing/preview.
#
# All dynamic text (process names, log lines, command-line args) is
# HTML-escaped via common_html_escape before being written into the page —
# these values come from whatever happens to be running on the box, not from
# a trusted source.
set -uo pipefail

SCRIPT_DIR="$(cd -P "$(dirname "${BASH_SOURCE[0]}")" >/dev/null 2>&1 && pwd)"
# shellcheck source=../lib/common.sh
source "$SCRIPT_DIR/../lib/common.sh"
common_load_dashboard_conf
common_ensure_runtime_dirs

SNAPSHOT="$(mktemp)"
trap 'rm -f "$SNAPSHOT" "$SNAPSHOT.err"' EXIT
"$SCRIPT_DIR/discover.sh" > "$SNAPSHOT" 2>"$SNAPSHOT.err"

# History diff is best-effort — never let a logging failure break the page.
"$SCRIPT_DIR/history-diff.sh" "$SNAPSHOT" 2>/dev/null || true

OUT="$WWW_DIR/index.html.tmp"
FINAL="$WWW_DIR/index.html"

e() { common_html_escape "$1"; }

{
cat <<'HTML'
<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<meta http-equiv="refresh" content="30">
<title>Server Dashboard</title>
<style>
  :root { color-scheme: light dark; }
  body { font-family: -apple-system, system-ui, sans-serif; max-width: 760px; margin: 0 auto; padding: 1rem;
         background: #fff; color: #111; }
  @media (prefers-color-scheme: dark) { body { background: #14161a; color: #e6e6e6; } }
  h1 { font-size: 1.2rem; }
  h2 { font-size: 0.95rem; text-transform: uppercase; letter-spacing: .04em; opacity: .7;
       margin-top: 1.6rem; border-bottom: 1px solid currentColor; padding-bottom: .25rem; }
  table { width: 100%; border-collapse: collapse; font-size: 0.9rem; }
  td, th { text-align: left; padding: .3rem .4rem; vertical-align: top; }
  tr:nth-child(even) { background: rgba(127,127,127,0.08); }
  .up { color: #1a9e4b; font-weight: 600; }
  .down { color: #c0392b; font-weight: 600; }
  .muted { opacity: .6; }
  .mono { font-family: ui-monospace, "SF Mono", Consolas, monospace; font-size: 0.82rem; white-space: pre-wrap; }
  .stamp { opacity: .6; font-size: 0.8rem; }
</style>
</head>
<body>
HTML
echo "<h1>Server Dashboard — $(e "$(hostname)")</h1>"
echo "<p class=\"stamp\">Updated $(e "$(date -Is)")</p>"

echo "<h2>Your Services</h2><table>"
sort -t'|' -k4,4nr -k5,5nr "$SNAPSHOT" 2>/dev/null | awk -F'|' '$1 ~ /^registered-/' | \
    while IFS='|' read -r source name identifier cpu mem mem_abs status; do
        mem_h="$mem_abs"
        [ "$source" != "registered-docker" ] && mem_h="$(common_human_mem_kb "$mem_abs")"
        if [ "$status" = "RUNNING" ]; then
            printf '<tr><td class="up">UP</td><td>%s</td><td>cpu %s%%</td><td>mem %s%% (%s)</td></tr>\n' \
                "$(e "$name")" "$(e "$cpu")" "$(e "$mem")" "$(e "$mem_h")"
        else
            printf '<tr><td class="down">DOWN</td><td>%s</td><td class="muted" colspan="2">not running</td></tr>\n' \
                "$(e "$name")"
        fi
    done
echo "</table>"

echo "<h2>Other Notable Processes</h2><table>"
UNREG_FILE="$(mktemp)"
sort -t'|' -k4,4nr -k5,5nr "$SNAPSHOT" 2>/dev/null | awk -F'|' '$1 == "unregistered-process"' > "$UNREG_FILE"
if [ -s "$UNREG_FILE" ]; then
    head -n "$MAX_UNREGISTERED_ROWS" "$UNREG_FILE" | \
        while IFS='|' read -r source name identifier cpu mem mem_abs status; do
            printf '<tr><td>%s</td><td>cpu %s%%</td><td>mem %s%% (%s)</td></tr>\n' \
                "$(e "$name")" "$(e "$cpu")" "$(e "$mem")" "$(e "$(common_human_mem_kb "$mem_abs")")"
        done
else
    echo '<tr><td class="muted">nothing above the configured usage threshold</td></tr>'
fi
rm -f "$UNREG_FILE"
echo "</table>"

echo "<h2>Recent Logs</h2>"
while IFS='|' read -r name detect_type detect_value start_cmd stop_cmd log_path; do
    echo "<p><strong>$(e "$name")</strong></p><div class=\"mono\">"
    if [ -n "$log_path" ] && [ -r "$log_path" ]; then
        tail -n 3 "$log_path" 2>/dev/null | while IFS= read -r line; do e "$line"; echo; done
    elif [ -n "$log_path" ]; then
        echo "(configured log path not readable: $(e "$log_path"))"
    elif [ "$detect_type" = "systemd" ] && command -v journalctl >/dev/null 2>&1; then
        jout="$(journalctl -u "$detect_value" -n 3 --no-pager -q 2>/dev/null)"
        if [ -n "$jout" ]; then
            echo "$jout" | while IFS= read -r line; do e "$line"; echo; done
        else
            echo "(no matching journal entries)"
        fi
    else
        echo "(no log configured)"
    fi
    echo "</div>"
done < <(common_read_services)

echo "<h2>Start/Stop Reference</h2><table>"
while IFS='|' read -r name detect_type detect_value start_cmd stop_cmd log_path; do
    printf '<tr><td>%s</td><td class="mono">start: %s</td><td class="mono">stop: %s</td></tr>\n' \
        "$(e "$name")" "$(e "$start_cmd")" "$(e "$stop_cmd")"
done < <(common_read_services)
echo "</table>"

echo "<h2>Run History (last $HISTORY_DISPLAY_COUNT)</h2><table>"
if [ -f "$HISTORY_LOG" ]; then
    tail -n "$HISTORY_DISPLAY_COUNT" "$HISTORY_LOG" | \
        while IFS='|' read -r ts event name detail; do
            printf '<tr><td class="mono">%s</td><td>%s</td><td>%s</td></tr>\n' \
                "$(e "$ts")" "$(e "$event")" "$(e "$name")"
        done
else
    echo '<tr><td class="muted">no history yet</td></tr>'
fi
echo "</table>"

echo "<h2>System</h2><table>"
"$SCRIPT_DIR/stats.sh" 2>/dev/null | while IFS='=' read -r key val; do
    printf '<tr><td>%s</td><td>%s</td></tr>\n' "$(e "$key")" "$(e "$val")"
done
echo "</table>"

echo "</body></html>"
} > "$OUT"

mv "$OUT" "$FINAL"
