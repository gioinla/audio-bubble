#!/bin/zsh
# Build only. Installation is a separate, reversible step so the running meter stays available.
set -euo pipefail
cd "$(dirname "$0")"
APP="${BUILD_DIR:-dist}/Audio Bubble.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
# Swift top-level entry code must be named main.swift in a multi-file build.
STAGING=$(mktemp -d "${TMPDIR:-/tmp}/audiobubble-build.XXXXXX")
trap 'rm -rf "$STAGING"' EXIT
cp AudioBubble.swift "$STAGING/main.swift"
swiftc -O -warnings-as-errors -swift-version 5 "$STAGING/main.swift" MeterRecovery.swift MeterDSP.swift AudioDevices.swift InputQueueCapture.swift PanelPlacement.swift \
  -o "$APP/Contents/MacOS/AudioBubble" -target "${ARCH:-arm64}-apple-macos14.0" \
  -framework AudioToolbox -framework CoreAudio -framework AVFoundation -framework ServiceManagement
cp Info.plist "$APP/Contents/Info.plist"
cp LICENSE THIRD_PARTY_NOTICES.md PRIVACY.md "$APP/Contents/Resources/"
codesign --force --sign - "$APP"
codesign --verify --strict "$APP"
echo "Built $APP (not installed)"
