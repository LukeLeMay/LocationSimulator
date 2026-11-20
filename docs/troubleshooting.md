# Troubleshooting

Each entry pairs the raw failure with what it actually means and the exact fix.

---

### `error: no connected iPhone found.`

The script found no device under `== Devices ==` in `xcrun xctrace list devices`.

If your phone shows under `== Devices Offline ==`, the Mac remembers the pairing but cannot reach
the phone right now. Reconnect the cable, unlock the phone, and confirm it reappears online. If you
have more than one device attached, choose explicitly:

```bash
LOCSIM_DEVICE_UDID=00008130-XXXXXXXXXXXXXXXX ./scripts/poc-set-location.sh set --lat 39.7392 --lon -104.9903
```

---

### `Unable to run app ... This app could not be installed at this time` / device rejects the build

Almost always Developer Mode.

**Settings ▸ Privacy & Security ▸ Developer Mode ▸ On**, then restart the iPhone and confirm
**Turn On** after it reboots. If the row is absent entirely, connect the phone to this Mac and run
`./scripts/poc-set-location.sh build` once — the row appears after Xcode has talked to the device.

---

### `Build input file cannot be found: '...mobileprovision'` on the first device build

A race in `-allowProvisioningUpdates`: Xcode resolved a provisioning profile for the UI-test runner
before it had finished downloading it. Seen on the very first device build of a new bundle
identifier.

**Run the exact same command again.** The profile is present by then and the build succeeds.

---

### It worked yesterday, and now Set Location says the iPhone never confirmed

The app reports `Not applied` and the helper has been running fine. Nothing is wrong with the
cable or the connection: the Mac only gets as far as that message *after* successfully writing the
location into the agent's container on the phone, which requires the phone to be connected,
unlocked and the agent installed.

What is missing is the agent app *running*. The common cause is an expired development
provisioning profile — a free Apple ID issues 7-day ones, and when one lapses the app stays
installed but iOS refuses to launch it. Working one evening and failing the next morning is
exactly that boundary.

```bash
./scripts/setup.sh
./scripts/run.sh
```

Setup re-signs and reinstalls the agent. Click the location arrow in the menu bar to confirm the
diagnosis first if you like — an expired profile usually shows as
`The device session ended unexpectedly (exit 65)`.

Two other things turn the agent off the same way, and the same re-run fixes both: an iOS update
can reset **Developer Mode** (Settings ▸ Privacy & Security ▸ Developer Mode), and it can drop the
certificate's trust (Settings ▸ General ▸ VPN & Device Management ▸ *your Apple ID* ▸ Trust).

---

### `Untrusted Developer` on the iPhone

The build installed but iOS will not launch a certificate it has not been told to trust.

**Settings ▸ General ▸ VPN & Device Management ▸** *your Apple ID* **▸ Trust**.

---

### `Failed to register bundle identifier` / `No profiles for '...' were found`

The bundle identifier is already registered to a different Apple account, or your Apple ID is not
signed in to Xcode.

Sign in at Xcode ▸ Settings ▸ Accounts. If the identifier is the problem, edit
`device-agent/Config/Local.xcconfig` and change `BUNDLE_ID_PREFIX` to something unique to you, then
re-run `./scripts/bootstrap.sh`.

---

### The test times out after ~10 minutes

XCTest's default per-test allowance is 600 seconds. The scripts already pass
`-test-timeouts-enabled NO`; if you are invoking `xcodebuild` by hand, add it.

---

### The location reverts as soon as the command finishes

**This is the design, not a bug.** `XCUIDevice.location` exists only inside a live XCUITest
session. When `xcodebuild` exits, the session ends. Keep the command running — `--hold` controls
how long — or wait for the Phase 2 helper, which supervises a long-lived session for you.

---

### The probe app shows a location, but it is the real one

Check the flag under the coordinates. If it reads **Real device location**, the simulated fix did
not take effect; if it reads **Simulated by software**, it did.

If the test reported `VERIFIED` but another app still shows your real position, that is open
question 2 in [architecture.md](architecture.md) — the scope of the simulation — and is worth
recording rather than working around.

---

### The probe app never shows any coordinates

Core Location permission was denied. Delete the Location Probe app from the phone and re-run, or
grant it at **Settings ▸ Privacy & Security ▸ Location Services ▸ Location Probe ▸ While Using the
App**.

---

### `xcode-select points at "/Library/Developer/CommandLineTools"`

Installing Homebrew pulls in the Command Line Tools, and they take precedence over Xcode even
when Xcode is installed. Check which situation you are in:

```bash
ls -d /Applications/Xcode*.app 2>/dev/null || echo "Xcode is NOT installed"
```

If it prints a path, Xcode is there and only needs selecting:

```bash
sudo xcode-select -s /Applications/Xcode.app/Contents/Developer
```

Then open Xcode once to accept its licence. If it says Xcode is not installed, get it from the
App Store first — the Command Line Tools package does not include the iOS platform or the XCTest
frameworks this project builds against.

---

### `Password authentication is not supported for Git operations`

Cloning a private repository with your GitHub account password. GitHub removed support for that
in 2021 — the password is not the credential Git wants.

```bash
brew install gh && gh auth login
```

Pick **GitHub.com ▸ HTTPS ▸ Yes** (authenticate Git operations) **▸ Login with a web browser**.
Then clone again.

Alternatively, generate a token at **github.com/settings/tokens** with the **repo** scope and use
that in place of the password.

---

### `brew: command not found` right after installing Homebrew

On Apple Silicon, Homebrew installs to `/opt/homebrew`, which is not on your `PATH` until you add
it. The installer prints the commands to do that under *Next steps* — they are easy to scroll
past. Run them:

```bash
echo >> ~/.zprofile
echo 'eval "$(/opt/homebrew/bin/brew shellenv zsh)"' >> ~/.zprofile
eval "$(/opt/homebrew/bin/brew shellenv zsh)"
```

Then `brew --version` should work.

**Immediately afterwards, re-check `xcode-select -p`.** Installing Homebrew also installs Apple's
Command Line Tools, which take precedence over Xcode — this is the most common cause of the next
failure people hit.

---

### `xcodegen: command not found`

```bash
brew install xcodegen
```

---

### `Failed to load provisioning paramter list ... No provider was found.`

Harmless. `devicectl` prints this on every invocation on some installs; it does not affect the
commands this project uses. [sic] — the typo is Apple's.
