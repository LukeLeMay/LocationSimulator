# Location Simulator

A personal developer utility for applying a **simulated location to your own physical iPhone**,
chosen from a map on the phone itself and applied by a helper running on your Mac.

It uses Apple's public, documented `XCUIDevice.location` XCTest API. It does not jailbreak the
device, use undocumented services, or hide that the location is simulated — Core Location
continues to report `isSimulatedBySoftware = true`, and the included probe app displays that flag.

## Status

| Phase | Scope | State |
|---|---|---|
| 0 | Verify the supported mechanism, write the decision doc | ✅ Done — [docs/architecture.md](docs/architecture.md) |
| 1 | Mac-side proof of concept | ✅ Done — verified on a physical iPhone (iOS 26.6.1) |
| 2 | Mac helper service (Bonjour, auth, device management) | ✅ Done — verified end to end |
| 3 | iPhone control app (map, search, saved locations) | ✅ Done — installed and connecting |
| 4 | Polish, onboarding, launch-at-login | Not planned — personal single-user tool |
| 5 | Route simulation | Not built — the architecture supports it if wanted later |

## Repository layout

```
LocationSimulator/
├── device-agent/     XCUITest agent + probe app — the only code that touches the device
│   ├── project.yml               XcodeGen spec (the .xcodeproj is generated, not committed)
│   ├── LocationProbe/            Tiny app that displays what Core Location reports
│   └── LocationAgentUITests/     Where XCUIDevice.location is actually set
├── ios/              LocationSimulator control app — map, search, saved places
├── mac/              LocationSimulatorHelper menu-bar app — owns the device session
├── shared/           Types shared between the app and the helper
├── scripts/          bootstrap + proof-of-concept driver
└── docs/             architecture · setup · troubleshooting
```

## Quick start (Phase 1)

```bash
./scripts/bootstrap.sh
```

Connect and unlock your iPhone, then:

```bash
./scripts/poc-set-location.sh build
```

```bash
./scripts/poc-set-location.sh set --lat 35.9606 --lon -83.9207 --hold 120
```

The session holds the location for as long as it runs. Press Ctrl-C to end it, or:

```bash
./scripts/poc-set-location.sh reset
```

See [docs/setup.md](docs/setup.md) for first-run requirements and
[docs/troubleshooting.md](docs/troubleshooting.md) when something fails.

## Daily use

Start the helper (menu bar, no Dock icon):

```bash
open build/HelperDD/Build/Products/Debug/LocationSimulatorHelper.app
```

Then open Location Simulator on the iPhone, pick a place, and tap **Set Location**. Keep the
iPhone connected by cable and unlocked while using it.

To stop: click the menu bar icon and choose **Quit**, or `pkill -x LocationSimulatorHelper`.
Either one ends the device session, which is what returns the phone to real GPS.

The simulation exists only while the helper's device session is alive, so unplugging the cable or
a crash also returns the phone to real GPS within about a second. The one case that needs help is
`kill -9`, which no process can intercept — it can leave the session running. The helper detects
and clears such leftovers the next time it starts.

## Requirements

* macOS with full Xcode installed and an Apple ID signed in
* An iPhone running iOS 16.4 or later, paired and trusting this Mac
* Developer Mode enabled on the iPhone
* `xcodegen` (`brew install xcodegen`)

Machine-specific values (your team ID, bundle prefix, device UDID) are auto-detected into
`device-agent/Config/Local.xcconfig`, which is gitignored. Nothing identifying is committed.
