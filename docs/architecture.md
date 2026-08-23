# Architecture & Phase 0 Findings

**Status:** Phases 0–2 complete and verified on hardware. **Phase 1 verified on physical hardware** — iPhone 15 Pro Max (`iPhone16,2`) running iOS 26.6.1, driven from Xcode 26.4. See [Section 6](#6-phase-1-results-physical-device).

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

## 6. Phase 1 results (physical device)

Run against iPhone 15 Pro Max, iOS 26.6.1, Xcode 26.4. Every claim below is from an observed run,
not from documentation.

### Confirmed

| # | Question | Result |
|---|---|---|
| 1 | Does `XCUIDevice.location` apply a fix to a physical iPhone? | **Yes.** |
| 2 | Does it reach an ordinary app's `CLLocationManager`? | **Yes** — the probe app, a separate process from the test runner, reported `35.9606, -83.9207` with `isSimulatedBySoftware = true`. |
| 3 | Does the fix survive the session ending? | **No** — see below. This is the single most important finding. |
| 4 | Can the coordinate change repeatedly in one session? | **Yes** — Knoxville → Nashville → Denver in one session, each independently verified. |
| 5 | Is `= nil` accepted on device? | **Yes.** |
| 6 | Is the simulation device-wide, or only the app under test? | **Device-wide.** Apple Maps — an unrelated system app, not the UI test's target — showed the simulated position. |
| 7 | Does the runner keep executing when another app is foregrounded? | **Yes** — 30 beats over 60 s, on schedule, with the probe app foregrounded from beat 4 onward. |

### Finding 3 in detail: simulation is torn down with the session

A session was deliberately exited *without* clearing. The probe app was then launched with **no
XCUITest session attached at all**, using `devicectl device process launch --console`, and its
Core Location output read directly:

```
PROBE FIX lat=35.9606          lon=-83.9207          simulated=true
PROBE FIX lat=35.92284011      lon=-83.9292221       simulated=false
PROBE FIX lat=35.93445184…     lon=-83.92886051…     simulated=false
```

The first line is Core Location's **cached last-known location** left over from the session. Within
roughly a second, real GPS fixes replace it and `isSimulatedBySoftware` returns to `false`.

Launching outside a test session is what makes this trustworthy: attaching a new XCUITest session
to check would have risked resetting the very state being measured.

**Consequences for the design:**

* Reverting is **automatic and fail-safe**. If the helper crashes, the Mac sleeps, or the cable is
  pulled, the phone returns to its real location on its own. There is no way to strand the device
  in a simulated state.
* "Return to Real Location" is therefore implemented as **ending the session**, not as sending a
  clear command. Explicit `= nil` is retained as a belt-and-braces path and works, but it is not
  what makes reset reliable.
* The helper **must** hold a long-running session for simulation to persist. This is not a design
  preference; it is the only thing that works.
* Expect a brief window (~1 s) after reset where a consumer of `CLLocationManager` may still see
  the stale simulated coordinate from its cache. The UI should not report "back to real location"
  faster than the device actually gets there.

### Also observed

* **First device build can fail with a provisioning race.** `-allowProvisioningUpdates` resolved a
  profile for the UI-test runner and then failed with `Build input file cannot be found: …
  .mobileprovision`. Re-running the same command succeeded — the profile downloads in between.
  Documented in [troubleshooting.md](troubleshooting.md).
* **A benign `devicectl` warning** — `Failed to load provisioning paramter list … No provider was
  found.` — prints on every invocation and affects nothing.

### Finding 6 in detail: the simulation is device-wide

With a session held open, Apple Maps showed the simulated position. Apple Maps is not the UI
test's target application, so the fix is not scoped to the app under test — it replaces the
device's location for Core Location consumers generally, exactly as Xcode's *Debug ▸ Simulate
Location* does.

This settles what the product is: a location simulator for the phone, not a per-app test fixture.
It also raises the stakes on honest reporting — the UI must never claim a location is applied
unless the device confirmed it, and must never hide `isSimulatedBySoftware`.

### Finding 7 in detail: strategy B is viable

`testBackgroundLongevity` re-applies a location every 2 s and logs a heartbeat. Mid-run, the probe
app was foregrounded with `devicectl device process launch --terminate-existing`, pushing the
XCUITest runner into the background:

```
BEAT  4/30 at t+6s   ← probe app took the foreground here
…
BEAT 30/30 at t+58s  — still executing
Survived 30 beats over 60s.
```

26 consecutive beats ran while backgrounded, each landing on its 2-second interval. The runner is
not suspended under normal app-switching, which matches how Appium's WebDriverAgent behaves.

**Strategy B is therefore adopted**: one long-lived session that the Mac feeds new coordinates
into, rather than a session restart per change. Location changes cost a poll interval (sub-second)
instead of a 10–20 s rebuild cycle, and Phase 5 route playback becomes a loop rather than a
sequence of restarts.

Strategy A remains the documented fallback and is what `scripts/poc-set-location.sh` still does.

### Signing

The developer account is **paid**, confirmed from the issued profiles rather than assumed:

```
iOS Team Provisioning Profile: *                     expires 2027-08-23
iOS Team Store Provisioning Profile: com.…           expires 2027-07-08
```

Roughly one-year validity, plus wildcard and Store profiles, which a free Apple ID never
receives. **The 7-day free-provisioning expiry does not apply to this setup**, and onboarding
should not warn about it.

### Still open (do not block Phase 2, but must be measured before Phase 4)

1. **Wireless debugging.** Whether `xcodebuild test-without-building` sustains a long session over
   a network-paired device, and how latency compares to USB.
2. **Long-session stability.** 60 s of backgrounded execution is proven; hours are not. Watch for
   session drops during Phase 2 and add automatic session restart if they occur.

---

## 7. Phase 1 artifacts

* `device-agent/LocationProbe/` — a deliberately tiny app that displays exactly what Core Location
  reports, including `isSimulatedBySoftware`. It hides nothing.
* `device-agent/LocationAgentUITests/LocationPoCTests.swift` — applies a coordinate, then **reads
  it back out of the probe app's UI and asserts on it**. A test that only assigned the property
  would prove nothing; this one proves delivery.
* `scripts/poc-set-location.sh` — `build` / `set` / `reset` / `route`, with device auto-discovery.
* `scripts/bootstrap.sh` — discovers the team ID and generates the project. No identifiers are
  committed.


---

## 8. Phase 2 results: the Mac helper

The helper is a menu-bar macOS app that owns the device session and serves a local HTTP API.
Verified end to end against the physical iPhone.

### The transport had to change

The design in Section 4 had the on-device agent poll the helper over HTTP. **That does not work,
and the failure is worth recording** because it is not obvious from documentation:

```
LOCSIM: AGENT READY at http://10.0.0.251:57842
LOCSIM: POLL FAILED (1): The Internet connection appears to be offline.
```

The same helper answered `200` on every interface when curled from the Mac — loopback, LAN, and
the USB link — so the server was fine. The cause is iOS's **Local Network permission**: it is
per-app and requires a prompt, and an XCTest runner app cannot reliably present one. iOS reports
the denial as `NSURLErrorNotConnectedToInternet`, which reads as "no network" and sends you
looking in the wrong place. Two red herrings were ruled out along the way — the phone's Wi-Fi was
not on this LAN at all (it reaches the Mac over the USB link at `169.254.x`), and the permission
prompt genuinely never appears, so no amount of dismissing it helps.

**The agent channel now avoids the network entirely:**

| Direction | Transport | Why |
|---|---|---|
| Mac → agent | `devicectl device copy to --domain-type appDataContainer` | Writes a small JSON command into the runner app's own Documents directory. Needs no permission on the device. |
| agent → Mac | a line on stdout | The helper already reads `xcodebuild`'s output, so this costs nothing. |
| control app ↔ Mac | HTTP + Bonjour | Unchanged — an ordinary foreground app *can* get local-network permission. |

Splitting the two channels this way matches the constraint rather than fighting it, and it means
the iPhone app keeps the clean HTTP protocol from Section 4.

### Measured behaviour

| | |
|---|---|
| Location change, warm session | **0.39–0.62 s**, confirmed by the device |
| Session cold start (install + launch agent) | 30 s to >2 min |
| Reset → real GPS restored | confirmed, `isSimulatedBySoftware = false` |
| Invalid coordinate | rejected at the protocol boundary with a readable reason |
| Unauthenticated request | `401` |

Cold start is far too slow to sit behind a button tap, so the helper **pre-warms the session at
launch** instead of starting it on the first request. Starting a session simulates nothing on its
own — the agent applies a location only when one is actually requested — so this costs nothing but
makes the first tap as fast as every later one.

### Honesty guarantees, enforced in code

* `POST /location` returns `success: true` only after the agent has acknowledged the specific
  sequence number. A requested location is never reported as an applied one.
* `GET /status` reports `simulatedLocation` only while a session is live *and* the newest
  instruction is confirmed.
* Ending the session — deliberately, by crash, or by unplugging — returns the phone to real GPS
  on its own. Reset is implemented as ending the session, not as a command that might not land.

### Still open

1. **Wireless debugging** — untested. The phone currently reaches the Mac over USB.
2. **Long-session stability** — 60 s of backgrounded execution is proven; hours are not. If
   sessions drop, add automatic restart.
