#!/bin/zsh
# Builds Nook.app into ~/Applications. The build cache lives outside Dropbox.
set -e
cd "$(dirname "$0")"
SCRATCH="$HOME/Library/Caches/NookBuild"
APP="$HOME/Applications/Nook.app"

swift build -c release --scratch-path "$SCRATCH"

pkill -x Nook 2>/dev/null || true
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$SCRATCH/release/Nook" "$APP/Contents/MacOS/Nook"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>Nook</string>
  <key>CFBundleDisplayName</key><string>Nook</string>
  <key>CFBundleIdentifier</key><string>local.nook.app</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundleExecutable</key><string>Nook</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>0.1</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSUIElement</key><true/>
  <key>NookLogDirectory</key><string>__LOGDIR__</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSAppleEventsUsageDescription</key><string>Nook reads what is playing in Spotify and Music and controls playback.</string>
</dict>
</plist>
PLIST
# Logs go into the project folder so they sync between Macs.
/usr/libexec/PlistBuddy -c "Set :NookLogDirectory $PWD/logs" "$APP/Contents/Info.plist"
codesign --force --sign - "$APP"
echo "Done: $APP"
# An "if", so a plain build still ends with success (launch.sh checks it).
if [[ "$1" == "run" ]]; then open "$APP"; fi
