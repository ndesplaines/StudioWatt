#!/bin/bash
# Stops StudioWatt and removes the app + LaunchAgent. Recorded energy data is KEPT in
# ~/Library/Application Support/StudioWatt (tax records); delete it manually if desired.
set -uo pipefail

LABEL="io.github.ndesplaines.studiowatt"
launchctl bootout "gui/$(id -u)/$LABEL" 2>/dev/null
pkill -x StudioWatt 2>/dev/null
rm -f "$HOME/Library/LaunchAgents/$LABEL.plist"
rm -rf "$HOME/Applications/StudioWatt.app"
echo "✓ StudioWatt removed. Data retained at: $HOME/Library/Application Support/StudioWatt"
