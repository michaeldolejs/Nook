#!/usr/bin/env python3
"""Connects Claude Code and Codex to Nook. Backs up both config files first.

Claude: adds alert and clear hooks to ~/.claude/settings.json.
Codex:  wraps the existing `notify` command in ~/.codex/config.toml so both run.
"""
import json, os, re, shutil, time

home = os.path.expanduser("~")
nook = f"{home}/Applications/Nook.app/Contents/MacOS/Nook"
wrapper = os.path.join(os.path.dirname(os.path.abspath(__file__)), "codex-notify.sh")
stamp = time.strftime("%Y%m%d-%H%M%S")

# The projects folder in Dropbox was renamed; other tools in the same folder
# (the limit-meter status line, for one) keep working once paths follow it.
RENAMED = {"___VIBE-PROJECTS": "___CODING-PROJECTS"}
for path in (f"{home}/.claude/settings.json", f"{home}/.codex/config.toml"):
    if not os.path.exists(path):
        continue
    text = open(path).read()
    fixed = text
    for old, new in RENAMED.items():
        fixed = fixed.replace(old, new)
    if fixed != text:
        shutil.copy(path, f"{path}.bak-{stamp}")
        open(path, "w").write(fixed)
        print("Paths updated in", path)

# Claude Code
path = f"{home}/.claude/settings.json"
settings = json.load(open(path))
# The first three raise the alert (permission prompts, questions, plans, idle
# waiting); the last two mean Claude is moving again and clear it.
alert, clear = f'"{nook}" --hook claude', f'"{nook}" --clear claude'
wanted = [
    ("Notification", None, alert),
    ("PermissionRequest", None, alert),
    ("PreToolUse", "AskUserQuestion|ExitPlanMode", alert),
    ("Stop", None, f'"{nook}" --done claude'),
    ("UserPromptSubmit", None, clear),
    ("PostToolUse", None, clear),
]
hooks = settings.setdefault("hooks", {})
missing = [
    (event, matcher, command) for event, matcher, command in wanted
    if not any(command == h.get("command") for e in hooks.get(event, []) for h in e.get("hooks", []))
]
if not missing:
    print("Claude: already connected")
else:
    shutil.copy(path, f"{path}.bak-{stamp}")
    for event, matcher, command in missing:
        entry = {"hooks": [{"type": "command", "command": command}]}
        if matcher:
            entry = {"matcher": matcher, **entry}
        hooks.setdefault(event, []).append(entry)
    json.dump(settings, open(path, "w"), indent=2, ensure_ascii=False)
    print("Claude: hooks added:", ", ".join(event for event, _, _ in missing))

# Codex
path = f"{home}/.codex/config.toml"
if os.path.exists(path):
    text = open(path).read()
    match = re.search(r"^notify\s*=\s*\[(.*?)\]\s*$", text, re.M | re.S)
    if match and "codex-notify.sh" in match.group(1):
        # The project folder may have moved (Notch → Nook): point every copy of
        # the wrapper path, plain or JSON-escaped inside another tool's
        # argument, at this folder.
        old = match.group(1)
        new, pos = old, 0
        while (end := new.find("codex-notify.sh", pos)) >= 0:
            end += len("codex-notify.sh")
            start = new.rfind('"', 0, end) + 1
            found = new[start:end]
            escaped = "\\/" in found
            target = wrapper.replace("/", "\\\\/") if escaped else wrapper
            new = new[:start] + target + new[end:]
            pos = start + len(target)
        if new != old:
            shutil.copy(path, f"{path}.bak-{stamp}")
            open(path, "w").write(text[:match.start(1)] + new + text[match.end(1):])
            print("Codex: wrapper path updated")
        else:
            print("Codex: already connected")
    else:
        shutil.copy(path, f"{path}.bak-{stamp}")
        previous = match.group(1).strip() if match else ""
        line = f'notify = [ {json.dumps(wrapper)}{", " + previous if previous else ""} ]'
        text = text[:match.start()] + line + text[match.end():] if match else line + "\n" + text
        open(path, "w").write(text)
        print("Codex: notify wrapped")
