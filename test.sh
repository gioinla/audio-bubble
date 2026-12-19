#!/bin/zsh
set -euo pipefail
cd "$(dirname "$0")"
TEST_DIR=$(mktemp -d "${TMPDIR:-/tmp}/audiobubble-tests.XXXXXX")
trap 'rm -rf "$TEST_DIR"' EXIT
swiftc -warnings-as-errors -swift-version 5 tests/main.swift MeterRecovery.swift MeterDSP.swift AudioDevices.swift InputQueueCapture.swift PanelPlacement.swift \
    -o "$TEST_DIR/tests" -framework AudioToolbox -framework CoreAudio -framework AVFoundation
"$TEST_DIR/tests"
