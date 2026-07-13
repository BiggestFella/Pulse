#!/usr/bin/env bash
#
# select-simulator.sh (BAK-227): single source of truth for simulator selection,
# shared by .github/workflows/ci.yml and .agent-loop/checks.yml so both always
# test on the same device. Picks whatever iPhone simulator the machine actually
# has (never pins a model/OS that drifts between images), pre-boots it so the
# first XCUITest launch isn't paying for a cold boot, and prints the UDID —
# and only the UDID — on stdout:
#
#   xcodebuild ... -destination "platform=iOS Simulator,id=$(scripts/select-simulator.sh)"
#
set -euo pipefail

DEVICE_ID=$(xcrun simctl list devices available \
  | grep -E 'iPhone' | head -1 \
  | grep -oE '[0-9A-Fa-f-]{36}')

if [ -z "$DEVICE_ID" ]; then
  echo "error: no available iPhone simulator found (xcrun simctl list devices available)" >&2
  exit 1
fi

echo "Using simulator: $DEVICE_ID" >&2
xcrun simctl boot "$DEVICE_ID" >/dev/null 2>&1 || true
xcrun simctl bootstatus "$DEVICE_ID" -b >/dev/null 2>&1 || true

echo "$DEVICE_ID"
