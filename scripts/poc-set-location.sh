#!/usr/bin/env bash
# Phase 1 proof of concept: apply / clear a simulated location on a connected
# physical iPhone using Apple's XCUIDevice.location API.
#
#   scripts/poc-set-location.sh build
#   scripts/poc-set-location.sh set   --lat 35.9606 --lon -83.9207 [--hold 60] [--clear-on-exit]
#   scripts/poc-set-location.sh reset
#   scripts/poc-set-location.sh route --waypoints "35.96,-83.92;36.16,-86.78" [--step 3]
#
# The location exists only while the xcodebuild test session is running. Ctrl-C ends
# the session (and, per Phase 1 findings, the simulation with it).
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
AGENT_DIR="$REPO_ROOT/device-agent"
PROJECT="$AGENT_DIR/LocationAgent.xcodeproj"
SCHEME="LocationAgent"
DERIVED="$REPO_ROOT/build/DerivedData"
SUITE="LocationAgentUITests/LocationPoCTests"

die() { echo "error: $*" >&2; exit 1; }

# --- device discovery -------------------------------------------------------
# xctrace groups connected devices under "== Devices ==" and unreachable ones under
# "== Devices Offline ==". The host Mac also appears in the first group, but only iOS
# devices carry an OS version in parentheses, which is what the awk filter keys on.
discover_device() {
  if [[ -n "${LOCSIM_DEVICE_UDID:-}" ]]; then
    echo "$LOCSIM_DEVICE_UDID"
    return
  fi
  # POSIX awk selects the online section; sed extracts the UDID from lines that carry
  # both an OS version and a UDID in parentheses (the host Mac has only the latter).
  xcrun xctrace list devices 2>/dev/null \
    | awk '/^== /{ section = $0; next } section == "== Devices =="' \
    | sed -nE 's/.*\([0-9]+\.[0-9]+(\.[0-9]+)?\) \(([0-9A-Fa-f-]+)\).*/\2/p' \
    | head -1
}

require_device() {
  local udid
  udid="$(discover_device)"
  if [[ -z "$udid" ]]; then
    echo "error: no connected iPhone found." >&2
    echo >&2
    echo "Checklist:" >&2
    echo "  * Connect the iPhone by USB and unlock it." >&2
    echo "  * Tap Trust This Computer on the iPhone if prompted." >&2
    echo "  * Enable Settings > Privacy & Security > Developer Mode, then restart the iPhone." >&2
    echo "  * Confirm with: xcrun xctrace list devices" >&2
    echo "  * Or set LOCSIM_DEVICE_UDID=<udid> to choose explicitly." >&2
    exit 1
  fi
  echo "$udid"
}

run_test() {
  local test_name="$1"; shift
  local udid; udid="$(require_device)"
  echo "==> Device: $udid"
  echo "==> Test:   $test_name"

  [[ -d "$PROJECT" ]] || die "$PROJECT not found. Run scripts/bootstrap.sh first."

  # -test-timeouts-enabled NO: the agent deliberately idles to hold the session open,
  # which would otherwise trip XCTest's default 600s per-test allowance.
  env "$@" xcodebuild test-without-building \
    -project "$PROJECT" \
    -scheme "$SCHEME" \
    -destination "platform=iOS,id=$udid" \
    -derivedDataPath "$DERIVED" \
    -only-testing:"$SUITE/$test_name" \
    -test-timeouts-enabled NO \
    -allowProvisioningUpdates
}

cmd_build() {
  local udid; udid="$(require_device)"
  [[ -d "$PROJECT" ]] || die "$PROJECT not found. Run scripts/bootstrap.sh first."
  echo "==> Building for testing against $udid"
  xcodebuild build-for-testing \
    -project "$PROJECT" \
    -scheme "$SCHEME" \
    -destination "platform=iOS,id=$udid" \
    -derivedDataPath "$DERIVED" \
    -allowProvisioningUpdates
}

# --- argument parsing -------------------------------------------------------
LAT=""; LON=""; HOLD=""; STEP=""; WAYPOINTS=""; CLEAR_ON_EXIT=0
COMMAND="${1:-}"; shift || true

while [[ $# -gt 0 ]]; do
  case "$1" in
    --lat) LAT="$2"; shift 2 ;;
    --lon) LON="$2"; shift 2 ;;
    --hold) HOLD="$2"; shift 2 ;;
    --step) STEP="$2"; shift 2 ;;
    --waypoints) WAYPOINTS="$2"; shift 2 ;;
    --clear-on-exit) CLEAR_ON_EXIT=1; shift ;;
    *) die "unknown option: $1" ;;
  esac
done

case "$COMMAND" in
  build)
    cmd_build
    ;;
  set)
    [[ -n "$LAT" && -n "$LON" ]] || die "set requires --lat and --lon"
    run_test testApplyLocationAndHold \
      "TEST_RUNNER_LOCSIM_LAT=$LAT" \
      "TEST_RUNNER_LOCSIM_LON=$LON" \
      "TEST_RUNNER_LOCSIM_HOLD_SECONDS=${HOLD:-60}" \
      "TEST_RUNNER_LOCSIM_CLEAR_ON_EXIT=$CLEAR_ON_EXIT"
    ;;
  reset)
    run_test testClearSimulatedLocation \
      "TEST_RUNNER_LOCSIM_HOLD_SECONDS=${HOLD:-10}"
    ;;
  route)
    [[ -n "$WAYPOINTS" ]] || die "route requires --waypoints \"lat,lon;lat,lon\""
    run_test testMoveThroughWaypoints \
      "TEST_RUNNER_LOCSIM_WAYPOINTS=$WAYPOINTS" \
      "TEST_RUNNER_LOCSIM_STEP_SECONDS=${STEP:-3}"
    ;;
  *)
    sed -n '2,12p' "$0" | sed 's/^# \{0,1\}//'
    exit 1
    ;;
esac
