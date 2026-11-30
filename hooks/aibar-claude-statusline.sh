#!/bin/bash
# Relays Claude Code's statusLine JSON payload to AIBar and prints a compact
# status line for Claude Code's own footer.
set -u

PAYLOAD="$(/bin/cat)"
[ -z "$PAYLOAD" ] && exit 0

printf '%s' "$PAYLOAD" | "$(dirname "$0")/aibar-relay.sh" claude statusline

/usr/bin/python3 -c '
import json, sys
try:
    d = json.load(sys.stdin)
except Exception:
    sys.exit(0)
parts = []
m = (d.get("model") or {}).get("display_name")
if m:
    parts.append(m)
ctx = (d.get("context_window") or {}).get("used_percentage")
if ctx is not None:
    parts.append(f"ctx {round(ctx)}%")
rl = d.get("rate_limits") or {}
for key, label in (("five_hour", "5h"), ("seven_day", "7d")):
    used = (rl.get(key) or {}).get("used_percentage")
    if used is not None:
        parts.append(f"{label} {max(0, round(100 - used))}%")
if parts:
    print(" · ".join(parts))
' <<< "$PAYLOAD" 2>/dev/null || true

exit 0
