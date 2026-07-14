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

AVAILABLE_IDS=$(xcrun simctl list devices available \
  | grep -E 'iPhone' \
  | grep -oE '[0-9A-Fa-f-]{36}')

if [ -z "$AVAILABLE_IDS" ]; then
  echo "error: no available iPhone simulator found (xcrun simctl list devices available)" >&2
  exit 1
fi

# Prefer an iPhone with NO watch pairing (BAK-238): Pulse.app now embeds the
# PulseWatch companion, so installing onto a watch-paired iPhone also boots the
# paired watch simulator. On the shared runner that boot storm killed the
# XCUITest automation session every ~20 s until the watch simulator settled
# (~8 min of periodic "Restarting after unexpected exit" in the 2026-07-13
# run). Fall back to the first available iPhone when every device is paired.
PAIRED_IDS=$(xcrun simctl list pairs 2>/dev/null | grep -oE '[0-9A-Fa-f-]{36}' || true)

DEVICE_ID=""
for id in $AVAILABLE_IDS; do
  if ! grep -qiF "$id" <<<"$PAIRED_IDS"; then
    DEVICE_ID="$id"
    break
  fi
done
if [ -z "$DEVICE_ID" ]; then
  echo "warning: every available iPhone simulator has a watch pairing — using the first one" >&2
  DEVICE_ID=$(head -n1 <<<"$AVAILABLE_IDS")
fi

echo "Using simulator: $DEVICE_ID" >&2
xcrun simctl boot "$DEVICE_ID" >/dev/null 2>&1 || true
xcrun simctl bootstatus "$DEVICE_ID" -b >/dev/null 2>&1 || true

echo "$DEVICE_ID"
