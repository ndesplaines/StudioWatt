#!/bin/bash
# Sourced by build.sh / test.sh. Exports SWIFTC and SWIFT_FLAGS.
#
# Works around a Command Line Tools packaging bug where both module.modulemap and
# bridging.modulemap in usr/include/swift define `SwiftBridging`, which breaks every Swift
# build ("redefinition of module 'SwiftBridging'"). A VFS overlay hides the duplicate for
# this build only – nothing on the system is modified.

SDK="$(xcrun --sdk macosx --show-sdk-path)"
SWIFTC="$(xcrun -f swiftc)"
SWIFT_FLAGS=(-swift-version 5 -sdk "$SDK")

_build_dir="${BUILD:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/build}"
mkdir -p "$_build_dir"
_inc="$(cd "$(dirname "$SWIFTC")/../include/swift" 2>/dev/null && pwd -P || true)"
if [[ -n "$_inc" && -f "$_inc/module.modulemap" && -f "$_inc/bridging.modulemap" ]] \
   && grep -q "module SwiftBridging" "$_inc/module.modulemap" \
   && grep -q "module SwiftBridging" "$_inc/bridging.modulemap"; then
  : > "$_build_dir/empty.modulemap"
  cat > "$_build_dir/vfs-overlay.yaml" <<EOF
{ "version": 0, "case-sensitive": "false",
  "roots": [ { "type": "directory", "name": "$_inc",
    "contents": [ { "type": "file", "name": "module.modulemap",
                    "external-contents": "$_build_dir/empty.modulemap" } ] } ] }
EOF
  SWIFT_FLAGS+=(-vfsoverlay "$_build_dir/vfs-overlay.yaml")
  echo "• Applying Command Line Tools SwiftBridging module-map workaround"
fi
