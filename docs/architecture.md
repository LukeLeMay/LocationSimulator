# Architecture & Phase 0 Findings

**Status:** Phase 0 complete. Phase 1 verified on Simulator; **physical-device run still pending** (the iPhone was offline during this session — see [Open Questions](#open-questions-must-be-answered-on-the-physical-device)).

This document records what was actually checked against the installed toolchain and Apple's
documentation, not what is assumed to exist. Every command below was run on this machine.

---

## 1. Environment inventory

| Component | Value | How it was determined |
|---|---|---|
| macOS | 26.4.1 (25E253) | `sw_vers` |
| Xcode | 26.4 (17E192) | `xcodebuild -version` |
| Swift | 6.3 | `swift --version` |
| Host arch | arm64 | `uname -m` |
| Target device | iPhone 15 Pro Max (`iPhone16,2`), iOS 26.6.1 | `xcrun xctrace list devices` |
| Device pairing | Paired; **offline at time of writing** | `xcrun devicectl list devices`, `xcrun xctrace list devices` |
| Device support | DDIs present through `iPhone16,2 26.6 (23G71)` | `~/Library/Developer/Xcode/iOS DeviceSupport/` |
| XcodeGen | 2.45.3 | `xcodegen --version` |

The presence of an iOS 26.6 device-support bundle means Xcode has already successfully
attached to this phone at its current OS version, so no toolchain upgrade is expected.

---

## 2. Mechanisms evaluated

### 2.1 `xcrun devicectl` — **no location support**

`devicectl` is Xcode 26.4's supported CLI for physical devices. Its full subcommand surface was
enumerated directly:

```
devicectl device  → copy, info, install, notification, orientation, process,
                    reboot, sysdiagnose, uninstall
devicectl manage  → ddis, loggingProfile, pair, unpair
devicectl list    → devices, preferredDDI
```

There is **no `location` subcommand**, and no location-related option under any of the above.
Notably `orientation` *is* exposed, which shows Apple is willing to expose device-state control
here — location simply is not among it. **Rejected: the capability does not exist.**

### 2.2 `xcrun simctl location` — **simulators only**

`simctl location` is fully featured (`set`, `clear`, `run <scenario>`, and `start` with
interpolated waypoints, speed, and update interval). But `simctl` operates exclusively on
Simulator devices; its `<device>` argument is a Simulator UDID. It cannot address a physical
iPhone. **Rejected: wrong device class.**

Its `start --speed --distance` semantics are still a useful design reference for Phase 5 route
simulation, which is why the waypoint model below mirrors it.

### 2.3 Xcode GUI — *Debug ▸ Simulate Location* and scheme GPX

Both work on physical devices, but both require an active Xcode debug session driven by the
Xcode UI. There is no supported command or IPC surface for another local application to trigger
them. A scheme's `LocationScenarioReference` fixes a location at launch and cannot be changed at
runtime without relaunching. **Rejected: not automatable through a supported interface.**

### 2.4 Third-party lockdown services (`idevicesetlocation`, `com.apple.dt.simulatelocation`)

These drive an undocumented developer-disk-image service directly. They are outside Apple's
supported surface, break across iOS releases, and the project brief rules them out.
**Rejected: undocumented.**

### 2.5 `XCUIDevice.location` (XCTest) — **selected**

Verified present in the installed SDK at:

```
Xcode.app/Contents/Developer/Platforms/iPhoneOS.platform/Developer/
  Library/Frameworks/XCUIAutomation.framework/Headers/XCUIDevice.h
```

The declaration:

```objc
/*! The location currently being simulated by the device, if any. */
@property (nonatomic, strong, nullable) XCUILocation *location
    API_AVAILABLE(macos(13.3), ios(16.4), tvos(16.4), watchos(9.4));
```

and `XCUILocation.h`:

```objc
/*! Represents a device's simulated location by wrapping a CLLocation object */
- (instancetype)initWithLocation:(CLLocation *)location;
```

Apple's *Simulating location in tests* documentation confirms the intended usage and, critically,
that this is the mechanism which reaches an app running as a **separate process** during UI
automation — test-plan simulated locations do not.

Because the property is **nullable** and documented as "the location currently being simulated…
if any", assigning `nil` is the supported way to stop simulation.

**Selected.** It is a public, documented, versioned Apple API; it works on physical devices; it
is settable repeatedly; and it is drivable from the command line via `xcodebuild`.

---

## 3. Consequences of choosing XCTest

This choice carries one dominant constraint that shapes the entire system:

> **A simulated location exists only inside a live XCUITest session.**

`XCUIDevice` is an XCTest-only class. There is no way to set it outside a running test process.
Therefore the Mac helper cannot "set a location and walk away" — it must **own a long-running
test session** for as long as simulation should remain in effect.

Two supporting facts make this workable, both verified on this machine:

* **`TEST_RUNNER_<VAR>` env passthrough.** Documented in `man xcodebuild`: a variable prefixed
  `TEST_RUNNER_` is passed into the UI-test runner's environment with the prefix stripped. This is
  the supported channel for getting coordinates from the Mac into the test process.
* **`-test-timeouts-enabled NO`.** A documented `xcodebuild` flag that disables XCTest's default
  600-second per-test allowance, letting a session idle indefinitely.

---

## 4. Selected architecture

```
┌─────────────────────── iPhone ───────────────────────┐
│                                                      │
│  LocationSimulator (control app, normal iOS app)     │
│    map · search · saved locations · Set / Reset      │
│                        │                             │
│                        │ ① HTTP + bearer token       │
│                        │    over local network       │
│                        ▼                             │
└────────────────────────┼─────────────────────────────┘
                         │  (Bonjour: _locsim._tcp)
┌────────────────────────┼──── Mac ─────────────────────┐
│  LocationSimulatorHelper (menu-bar app)               │
│    · owns desired-location state                      │
│    · advertises via Bonjour, authenticates requests   │
│    · supervises the xcodebuild session ──┐            │
└──────────────────────────────────────────┼────────────┘
                                           │ ② xcodebuild
                                           │    test-without-building
┌──────────────────────── iPhone ──────────▼────────────┐
│  LocationAgent (XCUITest runner, installed by Xcode)  │
│    · ③ polls the Mac helper for the desired location  │
│    · ④ XCUIDevice.shared.location = XCUILocation(…)   │
└───────────────────────────────────────────────────────┘
                         │
                         ▼
          Core Location delivers the fix to apps,
          flagged isSimulatedBySoftware = true
```

Both the control app and the test agent live on the same iPhone, and both talk to the Mac. The
Mac is the single source of truth for the desired location; the on-device agent is a thin
applicator. This keeps device-control logic entirely on the Mac side and keeps the control app a
plain networked SwiftUI client.

### Why the agent polls rather than being restarted per request

Two update strategies were considered:

| | **A. Restart the session per change** | **B. Long-lived agent that polls** |
|---|---|---|
| Latency per change | ~10–20 s (build/install/launch) | sub-second |
| Continuity | location drops between sessions | continuous |
| Phase 5 routes | impractical | natural |
| Risk | none — proven | runner must stay alive while backgrounded |

**B is the target design**, with **A as a proven fallback** (the Phase 1 PoC implements A and
works today). B's one risk — whether the XCUITest runner keeps executing while the control app is
in the foreground — is the main thing to confirm in Phase 2. Prior art suggests it does: Appium's
WebDriverAgent is a UI-test runner that serves network requests for hours while other apps hold
the foreground.

### Protocol (control app ↔ Mac helper)

Transport is HTTP over the local network, discovered by Bonjour (`_locsim._tcp`) and
authenticated with a token generated by the helper and paired once with the phone. HTTP was
chosen over raw `Network.framework` peer-to-peer because the *agent* side must also talk to the
Mac from inside a test process, where a plain `URLSession` request is by far the simplest thing
that can work.

```
POST /location            { "latitude": 35.9606, "longitude": -83.9207 }
  → { "success": true, "status": "Location applied" }

POST /location/reset      {}
  → { "success": true, "status": "Simulation stopped" }

GET  /status
  → { "deviceConnected": true, "developerModeEnabled": true,
      "sessionActive": true, "simulatedLocation": { … } | null }
```

`success` is reported **only after the on-device agent confirms it applied the coordinate** — the
helper must never claim the phone's location changed on the strength of an accepted HTTP request
alone.

---

## 5. Requirements and limitations

**Requirements**

* Xcode installed on the Mac (full Xcode, not just Command Line Tools) with a signed-in Apple ID.
* The iPhone paired with the Mac and trusting it.
* **Developer Mode enabled** on the iPhone (Settings ▸ Privacy & Security ▸ Developer Mode),
  required on iOS 16 and later for any developer-signed build to run.
* The agent app is code-signed with a development certificate. On a free Apple ID, provisioning
  profiles expire after 7 days and the agent must be reinstalled.
* iOS 16.4+ for `XCUIDevice.location`. The target device runs 26.6.1.

**Limitations**

* Simulation lives and dies with the test session. Killing the helper, unplugging mid-session, or
  a crashed `xcodebuild` ends simulation.
* The XCUITest runner app appears on the device while a session is active. This is expected and
  is not concealed.
* Core Location reports `isSimulatedBySoftware = true` for every simulated fix. The probe app
  displays this flag deliberately; nothing in this project attempts to hide or defeat it.
* Xcode itself does **not** need to be running — `xcodebuild` is sufficient — but Xcode must be
  *installed*, and `xcode-select` must point at it.
* USB vs. wireless: `xcodebuild` accepts any destination `xctrace`/`devicectl` reports, including
  wirelessly-paired devices. Wireless is expected to work after a one-time USB pairing, but this
  is listed as an open question until measured on hardware.

---

## 6. Open questions (must be answered on the physical device)

These could not be settled from documentation and are the purpose of the Phase 1 hardware run:

1. **Does the fix survive the session ending?** Run `poc-set-location.sh set` *without*
   `--clear-on-exit`, let it exit, and observe whether the location reverts. This determines
   whether reset is a no-op or genuinely required.
2. **Is it device-wide or only the app under test?** With a session held open, check Apple Maps
   and Weather alongside the probe app.
3. **Does wireless debugging work** for `xcodebuild test-without-building`, and how does latency
   compare to USB?
4. **Does the runner keep executing when backgrounded** while the control app is foreground?
   This decides strategy A vs. B above.
5. **Free-provisioning expiry cadence** in practice, for the onboarding copy.

Phase 1's answers get appended to this document before Phase 2 begins.

---

## 7. What Phase 1 has verified so far (Simulator)

Run against `iPhone 17 Pro Simulator (26.4)` because the physical device was offline:

* `TEST_RUNNER_*` coordinates reach the test process. ✅
* `XCUIDevice.shared.location = XCUILocation(…)` is accepted. ✅
* A **separate app process** (`LocationProbe`) receives the coordinate through its own
  `CLLocationManager`, read back through the UI and asserted by the test. ✅
* `XCUIDevice.shared.location = nil` is accepted as the stop path. ✅
* **Repeated changes inside one session work**: Knoxville → Nashville → Denver, each independently
  verified. This is the evidence that Phase 5 route simulation needs no new mechanism. ✅
* A session holds open past the default 600 s allowance with `-test-timeouts-enabled NO`. ✅

Simulator success does not prove device behavior; it proves the harness, the plumbing, and the
API contract. The device run is what closes Phase 1.
