#!/bin/bash
# Builds, installs to ~/Applications, and starts StudioWatt at every login via a LaunchAgent.
#   ./scripts/install.sh              build from source and install
#   ./scripts/install.sh path/to/StudioWatt.app   install a prebuilt (release) app
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
LABEL="io.github.ndesplaines.studiowatt"
DEST="$HOME/Applications/StudioWatt.app"
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"

if [[ -n "${1:-}" ]]; then
  SRC_APP="$1"
else
  "$ROOT/scripts/build.sh"
  SRC_APP="$ROOT/build/StudioWatt.app"
fi

# Stop any running instance before replacing the bundle.
launchctl bootout "gui/$(id -u)/$LABEL" 2>/dev/null || true
pkill -x StudioWatt 2>/dev/null || true
sleep 1

mkdir -p "$HOME/Applications" "$HOME/Library/LaunchAgents"
rm -rf "$DEST"
cp -R "$SRC_APP" "$DEST"
xattr -dr com.apple.quarantine "$DEST" 2>/dev/null || true

cat > "$PLIST" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>$LABEL</string>
  <key>ProgramArguments</key>
  <array><string>$DEST/Contents/MacOS/StudioWatt</string></array>
  <key>RunAtLoad</key><true/>
  <key>KeepAlive</key><dict><key>SuccessfulExit</key><false/></dict>
  <key>ProcessType</key><string>Interactive</string>
  <key>AbandonProcessGroup</key><true/>
  <key>LimitLoadToSessionType</key><string>Aqua</string>
</dict>
</plist>
EOF

launchctl bootstrap "gui/$(id -u)" "$PLIST"
echo "✓ StudioWatt installed to $DEST and set to launch at login"
