#!/bin/zsh
# One-click start used by "Spustit Nook.app": builds Nook when the installed copy
# is missing or older than the sources, connects the agent hooks, then opens it.
set -e
cd "$(dirname "$0")/.."
APP="$HOME/Applications/Nook.app"
BIN="$APP/Contents/MacOS/Nook"

needs_build=0
if [[ ! -x "$BIN" ]]; then
  needs_build=1
elif [[ -n "$(find Sources Resources Package.swift build.sh -newer "$BIN" -type f 2>/dev/null | head -1)" ]]; then
  needs_build=1
fi

if (( needs_build )); then
  if ! xcrun --find swift >/dev/null 2>&1; then
    xcode-select --install >/dev/null 2>&1 || true
    echo "This Mac needs Apple's Command Line Tools. Install them from the dialog that just opened, then start Nook again." >&2
    exit 1
  fi
  # Automatic rebuilds (NOOK_QUIET, see AutoUpdater) happen without a notice.
  [[ -z "$NOOK_QUIET" ]] && osascript -e 'display notification "Building Nook, this takes about half a minute." with title "Nook"'
  # The log lands in the project folder too, so it syncs to the other Mac.
  mkdir -p logs
  LOG="logs/build-$(scutil --get LocalHostName 2>/dev/null || hostname -s).log"
  { sw_vers; swift --version; echo; ./build.sh; } > "$LOG" 2>&1 || {
    echo "Build failed. The log is in the Nook folder: $LOG" >&2
    exit 1
  }
fi

python3 hooks/install.py > /dev/null 2>&1 || true
open "$APP"
