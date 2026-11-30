#!/bin/bash
# AIBar installer:
#   1. copies AIBar.app to ~/Applications
#   2. installs hook & statusLine relay scripts to ~/.aibar/hooks
#   3. registers Claude Code hooks in ~/.claude/settings.json (merged safely)
#   4. registers Antigravity CLI hooks in ~/.gemini/config/hooks.json (merged safely)
#   5. registers Antigravity CLI statusLine in ~/.gemini/antigravity-cli/settings.json (non-destructive)
#   6. writes a starter ~/.aibar/config.json if none exists
set -euo pipefail
cd "$(dirname "$0")"

APP_SRC="build/AIBar.app"
APP_DEST="$HOME/Applications/AIBar.app"
AIBAR_DIR="$HOME/.aibar"
HOOKS_DIR="$AIBAR_DIR/hooks"

CLAUDE_SETTINGS="$HOME/.claude/settings.json"
AGY_HOOKS="$HOME/.gemini/config/hooks.json"
AGY_SETTINGS="$HOME/.gemini/antigravity-cli/settings.json"

if [ ! -d "$APP_SRC" ]; then
  echo "No build found — run 'make' first." >&2
  exit 1
fi

echo "Installing app to $APP_DEST"
mkdir -p "$HOME/Applications" "$HOOKS_DIR" "$HOME/.claude" "$HOME/.gemini/config" "$HOME/.gemini/antigravity-cli"
pkill -x AIBar 2>/dev/null && sleep 1 || true
rm -rf "$APP_DEST"
cp -R "$APP_SRC" "$APP_DEST"

echo "Installing relay scripts to $HOOKS_DIR"
cp hooks/aibar-relay.sh hooks/aibar-claude-relay.sh hooks/aibar-claude-statusline.sh hooks/aibar-agy-relay.sh hooks/aibar-agy-statusline.sh "$HOOKS_DIR/"
chmod +x "$HOOKS_DIR"/*.sh

if [ ! -f "$AIBAR_DIR/config.json" ]; then
  echo "Writing starter config to $AIBAR_DIR/config.json"
  cat > "$AIBAR_DIR/config.json" <<'EOF'
{
  "showUsage": true,
  "showEscKey": false,
  "showCloseBox": false,
  "claude": {
    "skills": ["/code-review", "/simplify", "/init"],
    "offerSkipPermissions": false
  },
  "antigravity": {
    "skills": ["/plan", "/compact", "/diff", "/usage"],
    "offerSkipPermissions": false
  }
}
EOF
fi

echo "Registering Claude Code hooks and statusLine in $CLAUDE_SETTINGS"
python3 - "$CLAUDE_SETTINGS" "$HOOKS_DIR/aibar-claude-relay.sh" "$HOOKS_DIR/aibar-claude-statusline.sh" <<'PYEOF'
import json, os, sys

settings_path, relay, statusline_cmd = sys.argv[1], sys.argv[2], sys.argv[3]
settings = {}
if os.path.exists(settings_path):
    with open(settings_path) as f:
        settings = json.load(f)

hooks = settings.setdefault("hooks", {})
relay_hook = {"type": "command", "command": relay}

for event in ["SessionStart", "SessionEnd", "Notification", "Stop", "UserPromptSubmit"]:
    entries = hooks.setdefault(event, [])
    already = any(
        h.get("command") == relay
        for entry in entries
        for h in entry.get("hooks", [])
    )
    if not already:
        entries.append({"hooks": [relay_hook]})

existing_sl = settings.get("statusLine")
if existing_sl is None or (isinstance(existing_sl, dict) and existing_sl.get("command") in (None, "", statusline_cmd)):
    settings["statusLine"] = {"type": "command", "command": statusline_cmd}

with open(settings_path, "w") as f:
    json.dump(settings, f, indent=2)
    f.write("\n")
print("  Claude Code hooks & statusLine registered")
PYEOF

echo "Registering Antigravity CLI hooks in $AGY_HOOKS"
python3 - "$AGY_HOOKS" "$HOOKS_DIR/aibar-agy-relay.sh" <<'PYEOF'
import json, os, sys

hooks_path, relay = sys.argv[1], sys.argv[2]
hooks = {}
if os.path.exists(hooks_path):
    with open(hooks_path) as f:
        hooks = json.load(f)

handler = {"type": "command", "command": relay, "timeout": 5}
hooks["aibar"] = {
    "enabled": True,
    "SessionStart": [handler],
    "PostToolUse": [{"matcher": "*", "hooks": [handler]}],
    "PreInvocation": [handler],
    "PostInvocation": [handler],
    "Stop": [handler],
}

with open(hooks_path, "w") as f:
    json.dump(hooks, f, indent=2)
    f.write("\n")
print("  Antigravity CLI hooks registered")
PYEOF

echo "Configuring Antigravity CLI statusLine in $AGY_SETTINGS"
python3 - "$AGY_SETTINGS" "$HOOKS_DIR/aibar-agy-statusline.sh" <<'PYEOF'
import json, os, sys

settings_path, cmd = sys.argv[1], sys.argv[2]
settings = {}
if os.path.exists(settings_path):
    with open(settings_path) as f:
        settings = json.load(f)

existing = settings.get("statusLine")
if existing is None or (isinstance(existing, dict) and existing.get("command") in (None, "", cmd)):
    settings["statusLine"] = {
        "type": "command",
        "command": cmd,
        "stack_with_default": True,
    }
    with open(settings_path, "w") as f:
        json.dump(settings, f, indent=2)
        f.write("\n")
    print("  Antigravity CLI statusLine configured (stack_with_default=true)")
else:
    print("  Skipped statusLine: custom statusLine already exists in settings.json")
PYEOF

echo
echo "Done! Launching AIBar…"
open "$APP_DEST"
echo
echo "First-run checklist:"
echo "  • macOS will ask for Accessibility access (needed to press keys"
echo "    in your terminal) — approve it in System Settings."
echo "  • Start a 'claude' or 'agy' session in your terminal; the Touch Bar"
echo "    switches to AIBar mode automatically."
