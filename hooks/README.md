# Nook hooks for Claude and Codex

Nook shows an alert in the notch when an agent needs you. The agents report in
through the Nook binary itself:

    ~/Applications/Nook.app/Contents/MacOS/Nook --hook claude        # JSON on stdin
    ~/Applications/Nook.app/Contents/MacOS/Nook --hook codex '{…}'   # JSON as argument
    ~/Applications/Nook.app/Contents/MacOS/Nook --notify claude "Any text"
    ~/Applications/Nook.app/Contents/MacOS/Nook --clear claude       # resolved

`python3 hooks/install.py` wires both up and backs up the config files first:

- **Claude Code**: adds hooks to `~/.claude/settings.json`. `Notification`,
  `PermissionRequest` and `PreToolUse` (for questions and plans) raise the
  alert; `UserPromptSubmit` and `PostToolUse` clear it once Claude moves again.
  Claude reads hooks when a session starts, so sessions that were already
  running keep working without them until restarted.
- **Codex**: `~/.codex/config.toml` allows one `notify` program, so the existing
  one is kept and wrapped by `hooks/codex-notify.sh`, which calls Nook and then
  the original command. Codex only reports "turn finished", so its alert
  clears when you switch to the Codex app, click the alert or dismiss it.

Run it once on each Mac. The Codex wrapper path points into this folder, so the
folder has to stay where it is.
