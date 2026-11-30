#!/bin/bash
# Shared relay helper for AIBar hooks and statusLine commands.
# Usage: aibar-relay.sh <provider> <source> [--json-stdout]
set -u

PROVIDER="${1:-claude}"
SOURCE="${2:-hook}"
JSON_STDOUT="${3:-}"
SOCKET="$HOME/.aibar/aibar.sock"

resolve_agent_pid() {
  local p="$PPID"
  local comm
  comm=$(/bin/ps -o comm= -p "$p" 2>/dev/null || true)
  case "$comm" in
    sh|/bin/sh|bash|/bin/bash|zsh|/bin/zsh)
      local gp
      gp=$(/bin/ps -o ppid= -p "$p" 2>/dev/null | /usr/bin/tr -d ' ')
      if [ -n "$gp" ] && [ "$gp" -gt 1 ] 2>/dev/null; then
        echo "$gp"
        return
      fi
      ;;
  esac
  echo "$p"
}

if [ -S "$SOCKET" ]; then
  PAYLOAD="$(/bin/cat)"
  [ -z "$PAYLOAD" ] && PAYLOAD="{}"
  AGENT_PID="$(resolve_agent_pid)"
  AGENT_TTY=$(/bin/ps -o tty= -p "$AGENT_PID" 2>/dev/null | /usr/bin/tr -d ' \n' || true)
  AGENT_COMM=$(/bin/ps -o comm= -p "$AGENT_PID" 2>/dev/null | /usr/bin/tr -d '\r\n' || true)
  AGENT_PROC="${AGENT_COMM##*/}"
  AGENT_PROC=$(printf '%s' "$AGENT_PROC" | /usr/bin/tr -dc '[:alnum:]._-')
  printf '{"provider":"%s","source":"%s","pid":%s,"tty":"%s","processName":"%s","payload":%s}\n' \
    "$PROVIDER" "$SOURCE" "$AGENT_PID" "$AGENT_TTY" "$AGENT_PROC" "$PAYLOAD" \
    | /usr/bin/nc -U -w 1 "$SOCKET" >/dev/null 2>&1 || true
else
  /bin/cat >/dev/null
fi

if [ "$JSON_STDOUT" = "--json-stdout" ]; then
  printf '{}\n'
fi

exit 0
