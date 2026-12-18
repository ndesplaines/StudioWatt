#!/bin/bash
# Builds build/StudioWatt.app with swiftc – no Xcode project required (Command Line Tools suffice).
#   ./scripts/build.sh              build for this Mac's architecture
#   ./scripts/build.sh --universal  build arm64 + x86_64 (release builds)
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BUILD="$ROOT/build"
APP="$BUILD/StudioWatt.app"
mkdir -p "$BUILD"

ARCHS=("$(uname -m)")
if [[ "${1:-}" == "--universal" ]]; then ARCHS=(arm64 x86_64); fi

source "$ROOT/scripts/toolchain.sh"

SOURCES=()
while IFS= read -r f; do SOURCES+=("$f"); done < <(find "$ROOT/Sources" -name '*.swift' | sort)

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

BINARIES=()
for arch in "${ARCHS[@]}"; do
  echo "• Compiling for ${arch}…"
  out="$BUILD/StudioWatt-$arch"
  "$SWIFTC" "${SWIFT_FLAGS[@]}" -O -target "$arch-apple-macos14.0" -module-name StudioWatt \
    "${SOURCES[@]}" -framework AppKit -framework SwiftUI -framework IOKit -o "$out"
  BINARIES+=("$out")
done

if [[ ${#BINARIES[@]} -gt 1 ]]; then
  lipo -create "${BINARIES[@]}" -output "$APP/Contents/MacOS/StudioWatt"
else
  cp "${BINARIES[0]}" "$APP/Contents/MacOS/StudioWatt"
fi

cp "$ROOT/Resources/Info.plist" "$APP/Contents/Info.plist"
codesign --force --sign - --timestamp=none "$APP" >/dev/null
echo "✓ Built $APP ($(lipo -archs "$APP/Contents/MacOS/StudioWatt"))"
