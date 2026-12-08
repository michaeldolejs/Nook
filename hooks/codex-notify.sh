#!/bin/zsh
# Codex allows a single `notify` program. This wrapper tells Nook first and then
# runs whatever command was configured before, passed in as the leading arguments:
#   codex-notify.sh <previous program> <its args…> -- <codex json>
#
# The ChatGPT app's own banners are meant to be switched off in System Settings.
# While Nook is running it shows the alert; when Nook is not running, this script
# posts a regular macOS notification instead, so nothing gets lost.
NOOK="$HOME/Applications/Nook.app/Contents/MacOS/Nook"
json="${@[-1]}"

if pgrep -xq Nook && [[ -x "$NOOK" ]]; then
    "$NOOK" --hook codex "$json" &
else
    text=$(/usr/bin/python3 -c '
import json, sys
try: d = json.loads(sys.argv[1])
except Exception: d = {}
t = d.get("type", "")
m = {"approval-requested": "Needs your approval",
     "plan-mode-prompt": "Plan ready for review",
     "async-question": "Has a question for you"}.get(t)
if t == "agent-turn-complete":
    m = (d.get("last-assistant-message") or "Done").strip().splitlines()[0][:160]
print(m or "Needs you")
' "$json" 2>/dev/null)
    text=${text//\\/\\\\}
    text=${text//\"/\\\"}
    osascript -e "display notification \"${text:-Needs you}\" with title \"Codex\"" &>/dev/null &
fi

previous=("${@[1,-2]}")
(( ${#previous} )) && exec "${previous[@]}" "$json"
exit 0
