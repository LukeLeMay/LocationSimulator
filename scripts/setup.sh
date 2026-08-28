#!/usr/bin/env bash
# One-command setup. Checks prerequisites, generates the Xcode projects, builds all three
# pieces, and installs them.
#
#   scripts/setup.sh
#
# Every failure below is meant to name the actual problem and the actual fix. If you hit one
# that does not, that is a bug worth reporting.
set -uo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$REPO_ROOT"

BOLD=$'\033[1m'; DIM=$'\033[2m'; RED=$'\033[31m'; GREEN=$'\033[32m'; YELLOW=$'\033[33m'; RESET=$'\033[0m'

step()  { printf "\n%s==>%s %s%s\n" "$BOLD" "$RESET" "$1" "$RESET"; }
ok()    { printf "    %s✓%s %s\n" "$GREEN" "$RESET" "$1"; }
warn()  { printf "    %s!%s %s\n" "$YELLOW" "$RESET" "$1"; }
fail()  {
  printf "\n%serror:%s %s\n" "$RED" "$RESET" "$1" >&2
  shift
  for line in "$@"; do printf "       %s\n" "$line" >&2; done
  exit 1
}

# ---------------------------------------------------------------- 1. prerequisites
step "Checking prerequisites"

DEVELOPER_DIR="$(xcode-select -p 2>/dev/null || true)"
if [[ -z "$DEVELOPER_DIR" ]]; then
  fail "Xcode's command line tools are not configured." \
       "Install Xcode from the App Store, then run:" \
       "  sudo xcode-select -s /Applications/Xcode.app/Contents/Developer"
fi
if [[ "$DEVELOPER_DIR" != *"Xcode.app"* ]]; then
  # Two very different problems produce this, and they need different fixes. Installing
  # Homebrew pulls in the Command Line Tools, which then win even when Xcode is present —
  # so "not selected" is at least as likely as "not installed".
  FOUND_XCODE="$(ls -d /Applications/Xcode*.app 2>/dev/null | head -1)"
  if [[ -n "$FOUND_XCODE" ]]; then
    fail "Xcode is installed at $FOUND_XCODE, but xcode-select points at the Command Line Tools." \
         "" \
         "Point it at Xcode (this asks for your Mac password):" \
         "  sudo xcode-select -s $FOUND_XCODE/Contents/Developer" \
         "" \
         "Then open Xcode once to accept its licence and run this again."
  else
    fail "Full Xcode is not installed — xcode-select points at the Command Line Tools." \
         "" \
         "This project builds an XCUITest bundle, which the Command Line Tools package" \
         "does not include. Install Xcode from the App Store (about 15 GB), open it once" \
         "to accept the licence, then run this again." \
         "" \
         "If Xcode is installed somewhere other than /Applications, point at it with:" \
         "  sudo xcode-select -s /path/to/Xcode.app/Contents/Developer"
  fi
fi
ok "Xcode at $DEVELOPER_DIR"

XCODE_VERSION="$(xcodebuild -version 2>/dev/null | head -1)"
[[ -n "$XCODE_VERSION" ]] || fail "xcodebuild is not working." \
  "Open Xcode once and accept its licence, or run: sudo xcodebuild -license accept"

# Xcode 15 is the real floor: the apps use @Observable and the SwiftUI MapKit types
# (MapCameraPosition, MapReader), all of which need the Swift 5.9 / iOS 17 SDK toolchain.
# Without this check an older Xcode produces a wall of unrelated-looking Swift errors.
XCODE_MAJOR="$(printf '%s' "$XCODE_VERSION" | sed -nE 's/^Xcode ([0-9]+).*/\1/p')"
if [[ -n "$XCODE_MAJOR" ]] && (( XCODE_MAJOR < 15 )); then
  fail "$XCODE_VERSION is too old — this project needs Xcode 15 or newer." \
       "It uses @Observable and SwiftUI's MapKit types, which require the" \
       "Swift 5.9 / iOS 17 SDK toolchain. Update Xcode from the App Store."
fi
ok "$XCODE_VERSION"

# The helper itself targets macOS 14, so an older host can build it but never run it.
MACOS_MAJOR="$(sw_vers -productVersion 2>/dev/null | cut -d. -f1)"
if [[ -n "$MACOS_MAJOR" ]] && (( MACOS_MAJOR < 14 )); then
  fail "macOS $(sw_vers -productVersion) is too old — the helper needs macOS 14 or newer." \
       "Everything else would build, but the menu bar helper would refuse to launch."
fi
ok "macOS $(sw_vers -productVersion)"

if ! command -v xcodegen >/dev/null 2>&1; then
  fail "xcodegen is not installed." \
       "It generates the Xcode projects from the checked-in specs. Install it with:" \
       "  brew install xcodegen"
fi
ok "xcodegen $(xcodegen --version 2>/dev/null | sed 's/Version: //')"

if ! security find-identity -v -p codesigning 2>/dev/null | grep -qE '"(Apple Development|iPhone Developer)'; then
  fail "No Apple Development signing identity was found." \
       "Open Xcode > Settings > Accounts, add your Apple ID, then run this again." \
       "A free Apple ID works, but its builds expire after 7 days and need reinstalling."
fi
ok "Signing identity present"

# ---------------------------------------------------------------- 2. device
step "Looking for a connected iPhone"

DEVICE_JSON="$(mktemp -t locsim-devices)"
trap 'rm -f "$DEVICE_JSON"' EXIT
xcrun devicectl list devices --json-output "$DEVICE_JSON" --quiet >/dev/null 2>&1 || true

# devicectl's JSON is its only supported machine-readable output; parse that rather than
# scraping the human-readable table, which Apple explicitly does not keep stable.
DEVICE_INFO="$(python3 - "$DEVICE_JSON" <<'PY'
import json, sys
try:
    devices = json.load(open(sys.argv[1]))["result"]["devices"]
except Exception:
    sys.exit(0)

for d in devices:
    hardware = d.get("hardwareProperties", {})
    props    = d.get("deviceProperties", {})
    conn     = d.get("connectionProperties", {})
    if hardware.get("platform") != "iOS" or hardware.get("reality") != "physical":
        continue
    print("\t".join([
        hardware.get("udid", ""),
        props.get("name", "iPhone"),
        props.get("osVersionNumber", "?"),
        "yes" if props.get("developerModeStatus") == "enabled" else "no",
        "yes" if conn.get("pairingState") == "paired" else "no",
        "yes" if conn.get("tunnelState") == "connected" else "no",
    ]))
    break
PY
)"

[[ -n "$DEVICE_INFO" ]] || fail "No iPhone is paired with this Mac." \
  "Connect your iPhone by USB, unlock it, and tap Trust This Computer when asked." \
  "Then run this again."

IFS=$'\t' read -r UDID NAME OS_VERSION DEV_MODE PAIRED REACHABLE <<< "$DEVICE_INFO"
ok "$NAME — iOS $OS_VERSION"

[[ "$PAIRED" == "yes" ]] || fail "$NAME is not paired with this Mac." \
  "Connect it by USB, unlock it, and tap Trust This Computer, then enter your passcode."

[[ "$REACHABLE" == "yes" ]] || fail "$NAME is known to this Mac but not reachable right now." \
  "Reconnect the cable and unlock the screen, then run this again."

[[ "$DEV_MODE" == "yes" ]] || fail "Developer Mode is disabled on $NAME." \
  "On the iPhone: Settings > Privacy & Security > Developer Mode > On." \
  "The phone restarts; confirm Turn On after it comes back, then run this again." \
  "" \
  "If you do not see Developer Mode in that menu, it appears only after the phone" \
  "has been connected to a Mac running Xcode at least once."
ok "Developer Mode enabled"

# ---------------------------------------------------------------- 3. projects
step "Generating Xcode projects"
./scripts/bootstrap.sh >/dev/null || fail "Project generation failed." "Run scripts/bootstrap.sh directly to see why."
ok "Projects generated"

# ---------------------------------------------------------------- 4. builds
build_or_fail() {
  local label="$1"; shift
  local log; log="$(mktemp -t locsim-build)"
  if "$@" >"$log" 2>&1; then
    rm -f "$log"; return 0
  fi
  # The very first device build of a new bundle identifier can lose a race with Xcode
  # downloading the provisioning profile it just created. Retrying is the documented fix.
  if grep -q "mobileprovision" "$log"; then
    warn "Provisioning profile was still downloading; retrying once…"
    if "$@" >"$log" 2>&1; then rm -f "$log"; return 0; fi
  fi
  printf "\n%serror:%s %s failed.\n" "$RED" "$RESET" "$label" >&2
  grep -E "error:" "$log" | head -8 >&2
  printf "\n       Full log: %s\n" "$log" >&2
  exit 1
}

step "Building the on-device agent  ${DIM}(this is the slow one)${RESET}"
build_or_fail "Agent build" xcodebuild build-for-testing \
  -project device-agent/LocationAgent.xcodeproj -scheme LocationAgent \
  -destination "platform=iOS,id=$UDID" -derivedDataPath build/DerivedData \
  -allowProvisioningUpdates
ok "Agent built"

step "Building the Mac helper"
build_or_fail "Helper build" xcodebuild build \
  -project mac/LocationSimulatorHelper/LocationSimulatorHelper.xcodeproj \
  -scheme LocationSimulatorHelper -derivedDataPath build/HelperDD -destination "platform=macOS"
ok "Helper built"

step "Building and installing the iPhone app"
build_or_fail "iPhone app build" xcodebuild build \
  -project ios/LocationSimulator/LocationSimulator.xcodeproj -scheme LocationSimulator \
  -destination "platform=iOS,id=$UDID" -derivedDataPath build/AppDD -allowProvisioningUpdates
ok "App built"

APP_PATH="build/AppDD/Build/Products/Debug-iphoneos/LocationSimulator.app"
if xcrun devicectl device install app --device "$UDID" "$APP_PATH" >/dev/null 2>&1; then
  ok "App installed on $NAME"
else
  warn "The app built but could not be installed automatically."
  warn "Open Xcode and run the LocationSimulator scheme once on the device."
fi

# ---------------------------------------------------------------- 5. expiry
# Development provisioning profiles expire, and how soon is the clearest signal of which
# kind of Apple account this is: a free one issues 7-day profiles, a paid one about a year.
# Saying so now saves a confusing "it stopped working" a week from today.
PROFILE="$APP_PATH/embedded.mobileprovision"
if [[ -f "$PROFILE" ]] && security cms -D -i "$PROFILE" > /tmp/locsim-profile.plist 2>/dev/null; then
  EXPIRY_RAW="$(/usr/libexec/PlistBuddy -c 'Print :ExpirationDate' /tmp/locsim-profile.plist 2>/dev/null)"
  if [[ -n "$EXPIRY_RAW" ]]; then
    EXPIRY_EPOCH="$(date -j -f "%a %b %d %T %Z %Y" "$EXPIRY_RAW" "+%s" 2>/dev/null || echo "")"
    if [[ -n "$EXPIRY_EPOCH" ]]; then
      DAYS_LEFT=$(( (EXPIRY_EPOCH - $(date +%s)) / 86400 ))
      if (( DAYS_LEFT <= 14 )); then
        warn "These builds expire in $DAYS_LEFT days — that is a free Apple ID's 7-day cadence."
        warn "Re-run scripts/setup.sh when the app stops launching. A paid account lasts a year."
      else
        ok "Builds valid for $DAYS_LEFT days"
      fi
    fi
  fi
  rm -f /tmp/locsim-profile.plist
fi

# ---------------------------------------------------------------- 6. done
cat <<EOF

${GREEN}${BOLD}Setup complete.${RESET}

${BOLD}Start the helper:${RESET}
    scripts/run.sh

${BOLD}Then on your iPhone${RESET} — four taps you have to do by hand, because iOS
requires a person for each of them:

    1. Open ${BOLD}Location Simulator${RESET}
    2. Tap ${BOLD}Allow${RESET} when it asks for Local Network access
    3. In the Mac menu bar, click the location arrow, then ${BOLD}Show${RESET} under Pairing code
    4. Type that code into the iPhone app

That is once, ever. After it, search a place and tap ${BOLD}Set Location${RESET}.

${DIM}Keep the iPhone connected by cable and unlocked while you use it.${RESET}
EOF
