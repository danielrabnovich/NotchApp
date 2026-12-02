#!/bin/bash
# Runs the UI tests (the app driven by a simulated finger) on an iPhone simulator.
#   scripts/uitest.sh [simulator-udid] [screenshot-dir]
# Without a udid it uses the first available iPhone. Screenshots are saved only with a dir.
set -euo pipefail
cd "$(dirname "$0")/.."

SIM=${1:-$(xcrun simctl list devices available | grep -m1 -oE 'iPhone[^(]*\(([0-9A-F-]{36})\)' | grep -oE '[0-9A-F-]{36}')}
[ -n "${2:-}" ] && mkdir -p "$2" && export TEST_RUNNER_SHOTS="$2"

xcodegen generate -q
xcodebuild test -project NotchApp.xcodeproj -scheme "NotchApp Local" -destination "id=$SIM" \
  -derivedDataPath build/dd 2>&1 | grep -E "Test Case|error:|failed|passed|TEST (SUCCEEDED|FAILED)" || true
