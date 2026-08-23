# Setup

Everything here is a one-time step unless noted. Paths are accurate for iOS 16.4+ and Xcode 26.

## 1. Install Xcode (not just Command Line Tools)

The Command Line Tools package alone is not sufficient — `xcodebuild` needs the iOS platform and
the XCTest frameworks that ship inside Xcode.

Check what `xcode-select` points at:

```bash
xcode-select -p
```

It must print a path inside `Xcode.app` (e.g. `/Applications/Xcode.app/Contents/Developer`). If it
prints `/Library/Developer/CommandLineTools`, repoint it:

```bash
sudo xcode-select -s /Applications/Xcode.app/Contents/Developer
```

## 2. Sign in with your Apple ID

Xcode ▸ Settings ▸ Accounts ▸ **+** ▸ Apple ID. A free Apple ID works, with the caveat that its
provisioning profiles expire after 7 days and the agent needs reinstalling after that.

Confirm a signing identity exists:

```bash
security find-identity -v -p codesigning
```

## 3. Connect and trust the iPhone

Connect by USB and unlock the phone. Tap **Trust** on the "Trust This Computer?" prompt, then
enter your passcode.

## 4. Enable Developer Mode on the iPhone

Required on iOS 16 and later before any development-signed build can run.

**Settings ▸ Privacy & Security ▸ Developer Mode ▸ On**, then restart the iPhone when prompted and
confirm **Turn On** after it reboots.

If *Developer Mode* is not visible in that menu, it appears only after the phone has been
connected to a Mac running Xcode at least once. Connect it, run step 5, then look again.

## 5. Confirm the Mac can see the device

```bash
xcrun xctrace list devices
```

Your iPhone should appear under `== Devices ==` with its OS version and UDID. If it appears under
`== Devices Offline ==`, the Mac knows the phone but cannot currently reach it — reconnect the
cable, unlock the phone, and re-check.

## 6. Generate the Xcode project

```bash
./scripts/bootstrap.sh
```

This discovers your team ID from the keychain, writes the gitignored
`device-agent/Config/Local.xcconfig`, and runs XcodeGen. Re-run it any time `project.yml` changes.

## 7. Build the agent onto the device

```bash
./scripts/poc-set-location.sh build
```

The first build registers the app and test bundle with your team and may take a minute.

### Trusting the developer certificate

With a free Apple ID, the first launch fails until the certificate is trusted on the phone:

**Settings ▸ General ▸ VPN & Device Management ▸** *your Apple ID* **▸ Trust**.

## 8. Apply a location

```bash
./scripts/poc-set-location.sh set --lat 35.9606 --lon -83.9207 --hold 120
```

The Location Probe app launches on the phone and shows the coordinates Core Location reports,
along with whether the fix is flagged as simulated. **The simulated location lasts only while this
command is running.**

## 9. Return to the real location

```bash
./scripts/poc-set-location.sh reset
```

## Optional: wireless debugging

Once paired over USB, Xcode ▸ Window ▸ Devices and Simulators ▸ select the iPhone ▸ **Connect via
network**. The phone must be on the same network as the Mac. Whether this is reliable enough for
held sessions is still being measured — see the open questions in
[architecture.md](architecture.md).
