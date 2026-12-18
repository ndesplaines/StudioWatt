#!/bin/bash
# Compiles all app sources (except the app entry point) with Tests/main.swift and runs the
# self-test harness. XCTest is not required, so this works with Command Line Tools only.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BUILD="$ROOT/build"
mkdir -p "$BUILD"
source "$ROOT/scripts/toolchain.sh"

SOURCES=()
while IFS= read -r f; do SOURCES+=("$f"); done < <(find "$ROOT/Sources" -name '*.swift' ! -name 'main.swift' | sort)

echo "• Compiling tests…"
"$SWIFTC" "${SWIFT_FLAGS[@]}" -Onone -target "$(uname -m)-apple-macos14.0" -module-name StudioWattTests \
  "${SOURCES[@]}" "$ROOT/Tests/main.swift" -framework AppKit -framework SwiftUI -framework IOKit \
  -o "$BUILD/StudioWattTests"

DATA_DIR="$(mktemp -d)"
trap 'rm -rf "$DATA_DIR"' EXIT
STUDIOWATT_DATA_DIR="$DATA_DIR" "$BUILD/StudioWattTests" "$ROOT/Tests/Fixtures"
