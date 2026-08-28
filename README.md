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

## Setup

**Setting this up on a new Mac? Start with [docs/first-time.md](docs/first-time.md).** It walks
through all twelve steps in the order that works — including the two that break if you do them
the other way round (Homebrew quietly takes `xcode-select` away from Xcode, and Developer Mode
stays hidden until the phone has met a Mac running Xcode).

If Xcode, `xcodegen`, and Developer Mode are already in place: connect your iPhone by USB,
unlock it, and run:

```bash
./scripts/setup.sh
```

That checks your toolchain, generates the Xcode projects, builds all three pieces, and installs
the app on the phone. It names the exact fix for anything missing rather than failing generically.

Then start the helper:

```bash
./scripts/run.sh
```

Four steps remain that **must** be done by hand, because iOS requires a person for each:

1. Open **Location Simulator** on the iPhone
2. Tap **Allow** for Local Network access
3. Click the menu bar arrow on the Mac, then **Show** under *Pairing code*
4. Type that code into the app

Once only. `./scripts/run.sh stop` shuts everything down and returns the phone to real GPS.

See [docs/setup.md](docs/setup.md) for the manual walkthrough and
[docs/troubleshooting.md](docs/troubleshooting.md) when something fails.

### Command-line only

The proof-of-concept driver still works without the apps:

```bash
./scripts/poc-set-location.sh set --lat 35.9606 --lon -83.9207 --hold 120
```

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

* **macOS 14 or newer**, with **full Xcode 15 or newer** (not just Command Line Tools) and an
  Apple ID signed in
* An iPhone running **iOS 17 or newer**, paired and trusting this Mac
* Developer Mode enabled on the iPhone
* `xcodegen` (`brew install xcodegen`)
* A **cable**. The iPhone talks to the Mac over the link the cable provides.

`setup.sh` checks all of these and names the specific fix for whichever is missing.

### If you belong to more than one Apple Developer team

Setup stops and lists them rather than guessing, since picking wrong would sign with the wrong
team or collide with bundle identifiers already registered to an employer. Choose one:

```bash
LOCSIM_TEAM_ID=XXXXXXXXXX ./scripts/setup.sh
```

### Free Apple ID

A free Apple ID works, but its provisioning profiles last **7 days** rather than a year. Setup
reports how long your builds are valid; when they expire, re-run `./scripts/setup.sh`.

This path is untested — it has only been run against a paid account — so if you hit something
odd on a free one, that is the likeliest reason.

### What this cannot be

There is no way to distribute this as an app someone just installs. The location is applied by
`XCUIDevice.location`, an XCTest API that only works inside a live UI-test session started by
`xcodebuild` over a cable. TestFlight and the App Store can carry the iPhone app, but the app
alone does nothing — anyone using this needs a Mac with Xcode.

Machine-specific values (your team ID, bundle prefix, device UDID) are auto-detected into
`device-agent/Config/Local.xcconfig`, which is gitignored. Nothing identifying is committed.

## License

MIT — see [LICENSE](LICENSE).

This is a developer utility built on Apple's public `XCUIDevice.location` API. It requires
Developer Mode, a cable, and Xcode, and Core Location continues to report every simulated fix as
`isSimulatedBySoftware`. It does not conceal simulation and is not intended to defeat anything
that checks for it.
