# AIBar ✦

**Claude Code & Antigravity CLI on your MacBook's Touch Bar.**

Forked from [ClaudeBar](https://github.com/TouchMyBar/claudebar) and expanded into a multi-provider Touch Bar companion for **Claude Code (`claude`)** and **Antigravity CLI (`agy`)**.

When an AI CLI session is active in a frontmost terminal or supported IDE, the Touch Bar switches into *AIBar mode*:

```text
Claude:
┌────┬─────────────────────────────────────────────┬─────────────────────────┐
│ ✳  │ ▲ 41.2k ▼ 2.3k · 8.10% · 5h 82.34% · 7d 94.56% │ /code-review /simplify │
└────┴─────────────────────────────────────────────┴─────────────────────────┘

Antigravity:
┌────┬─────────────────────────────────────────────┬─────────────────────────┐
│ ✦  │ ▲ 88.2k ▼ 61.1k · 14.24% · 5h 75.12% · 7d 93.78% │ /plan /compact /diff │
└────┴─────────────────────────────────────────────┴─────────────────────────┘
```

And when an agent asks for confirmation, the bar switches to contextual approval buttons:

```text
Claude:
┌────┬──────────────────────────────┬────────────────────────────────┐
│ ✳  │ Claude needs your permission │ Allow Once │ Always Allow │ ✕ │
└────┴──────────────────────────────┴────────────────────────────────┘

Antigravity:
┌────┬──────────────────────────────┬───────────────────────┐
│ ✦  │ Antigravity: allow run_command? │ Approve │ Reject   │
└────┴──────────────────────────────┴───────────────────────┘
```

When the session ends (or you switch away from your terminal), the Touch Bar returns to normal.

## Features

- **Dual-provider support** — automatically switches between **Claude Code** (coral starburst `✳`) and **Antigravity CLI** (electric blue sparkle `✦`), including automatic tab/window matching when both CLIs run side by side.
- **One-tap permission prompts**:
  - Claude Code: `Allow Once` (`1`), `Always Allow` (`2`), `Reject` (`Esc`).
  - Antigravity CLI: `Approve` (`y`), `Reject` (`n`).
- **Per-provider skill shortcuts** — configure separate slash-command buttons for `claude` and `antigravity` in `~/.aibar/config.json`.
- **Live token, context & quota usage** — reads Claude Code (`statusLine` + transcripts) and Antigravity (`statusLine` `quota` & `context_window` + transcripts) to show tokens, context `%`, and remaining quota (`5h` / `7d` / model buckets) directly on the bar without typing `/usage`.
- **Optional `⚡ skip perms`** — disabled by default; set `"offerSkipPermissions": true` per provider to type `claude --dangerously-skip-permissions` or `agy --dangerously-skip-permissions` (without pressing Return).
- **Clean bar by default** — hides the redundant `esc` and system `✕` buttons on Touch Bar Macs with a physical Esc key (enable `showEscKey` / `showCloseBox` in `config.json` if needed).
- **Process-liveness cleanup** — automatically cleans up exited Antigravity CLI sessions even without a `SessionEnd` hook.

## Requirements

- A MacBook Pro with a Touch Bar, macOS 13+
- [Claude Code](https://docs.anthropic.com/en/docs/claude-code) and/or [Antigravity CLI](https://antigravity.google) (`agy`)
- Swift 6 / Xcode Command Line Tools (`xcode-select --install`)

## Build, Test & Install

```sh
git clone https://github.com/riyanbagusb/aibar
cd aibar
make test
make install
```

The installer:
1. Builds `AIBar.app` and copies it to `~/Applications/AIBar.app`
2. Installs relay scripts into `~/.aibar/hooks/`
3. Merges Claude Code hooks into `~/.claude/settings.json`
4. Merges Antigravity CLI hooks into `~/.gemini/config/hooks.json`
5. Configures Antigravity CLI `statusLine` (`stack_with_default: true`) in `~/.gemini/antigravity-cli/settings.json` (only if you do not already have a custom `statusLine`)
6. Creates `~/.aibar/config.json` if missing

On first launch, approve **Accessibility** access in **System Settings → Privacy & Security → Accessibility** so AIBar can send keystrokes to your terminal.

## How It Works

```text
claude ──hooks──────────────────────▶ aibar-claude-relay.sh ──┐
agy    ──hooks (stdout: {})─────────▶ aibar-agy-relay.sh    ──┼──▶ ~/.aibar/aibar.sock ──▶ AIBar.app
agy    ──statusLine (stack_default)─▶ aibar-agy-statusline.sh─┘                                │
                                                                          NSTouchBar ◀─────────┤
                                                                          CGEvent    ─────────▶ terminal
```

## Configuration

`~/.aibar/config.json` — all keys are optional:

```json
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
  },
  "terminalBundleIDs": [
    "com.apple.Terminal",
    "com.googlecode.iterm2",
    "dev.warp.Warp-Stable",
    "com.mitchellh.ghostty",
    "com.microsoft.VSCode"
  ]
}
```

Restart AIBar after editing the config (`✦` menu bar icon → **Quit AIBar**, then reopen).

## Uninstall

```sh
rm -rf ~/Applications/AIBar.app ~/.aibar
```

Then remove the `aibar` entries from `~/.claude/settings.json`, `~/.gemini/config/hooks.json`, and `statusLine` in `~/.gemini/antigravity-cli/settings.json`.

## License

MIT — see [LICENSE](LICENSE).
