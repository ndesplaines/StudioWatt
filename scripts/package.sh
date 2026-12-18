#!/bin/bash
# Builds a universal app and zips it for a GitHub release: build/StudioWatt-<version>.zip
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
"$ROOT/scripts/build.sh" --universal
VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$ROOT/Resources/Info.plist")"
ZIP="$ROOT/build/StudioWatt-$VERSION.zip"
rm -f "$ZIP"
ditto -c -k --keepParent "$ROOT/build/StudioWatt.app" "$ZIP"
shasum -a 256 "$ZIP" | tee "$ZIP.sha256"
echo "✓ Packaged $ZIP"
