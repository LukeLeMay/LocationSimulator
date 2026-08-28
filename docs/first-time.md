# First-time setup

A complete walkthrough from a Mac that has never seen this project.

**Follow it in order.** Several steps exist specifically because doing them out of order breaks
the next one — those are flagged where they matter.

Budget about **45 minutes**, nearly all of it waiting for Xcode to download.

---

## Before you start: is this for you?

You need **all** of these. There is no way around any of them:

| | |
|---|---|
| A **Mac** running macOS 14 or newer | The location is applied by a Mac tool driving your phone |
| **Xcode 15 or newer** | ~15 GB. Not "Command Line Tools" — the full app |
| An **iPhone** running iOS 17 or newer | |
| A **cable** | Your phone talks to the Mac over it |
| An **Apple ID** | Free works; paid avoids a weekly chore — see [step 4](#4-sign-in-to-xcode) |

**If you do not have a Mac, stop here.** This cannot work without one, and no version of it can
be distributed as an app you simply install. The location is applied by `XCUIDevice.location`, an
Xcode testing API that only runs inside a live test session started from a Mac over a cable.
That restriction is Apple's and it is deliberate — it is the reason this is a developer tool
rather than a location spoofer.

---

## 1. Install Xcode

From the Mac App Store. It is a large download; start it and go do something else.

When it finishes, **open it once** and accept the licence agreement. Nothing below works until
you have — builds fail with a licence error that looks like a broken install.

## 2. Install Homebrew and xcodegen

If you do not have [Homebrew](https://brew.sh):

```bash
/bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"
```

**Read what it prints when it finishes.** On Apple Silicon, Homebrew installs to `/opt/homebrew`,
which is not on your `PATH` until you add it — so `brew` is "command not found" until you do. The
installer prints two or three lines under *Next steps* with your own username already filled in.
Run them. They look like this:

```bash
echo >> ~/.zprofile
echo 'eval "$(/opt/homebrew/bin/brew shellenv zsh)"' >> ~/.zprofile
eval "$(/opt/homebrew/bin/brew shellenv zsh)"
```

Confirm it worked, then install the one dependency:

```bash
brew --version && brew install xcodegen
```

`xcodegen` generates the Xcode projects from specs in the repository, so no `.xcodeproj` files
need to be committed.

## 3. Point xcode-select at Xcode

> **Do not skip this, even if you installed Xcode first.** Homebrew installs Apple's Command
> Line Tools as a side effect, and they then take precedence over Xcode. This is the single most
> common way this setup fails.

Check what is selected:

```bash
xcode-select -p
```

If it prints something inside `Xcode.app`, you are fine — move on.

If it prints `/Library/Developer/CommandLineTools`, fix it (this asks for your Mac password):

```bash
sudo xcode-select -s /Applications/Xcode.app/Contents/Developer
```

The Command Line Tools package does not include the iOS platform or the XCTest frameworks this
project builds against, which is why the full app is required.

## 4. Sign in to Xcode

**Xcode ▸ Settings ▸ Accounts ▸ +** and add your Apple ID.

A **free** Apple ID works, with one catch: it issues 7-day certificates, so you re-run one
command each week to keep things working. A **paid** Apple Developer account ($99/year) issues
year-long ones. Either is fine — setup tells you which you have and when your builds expire.

> Belong to more than one Apple Developer team, say a personal one and a work one? Setup will
> stop and list them rather than guess, because guessing would sign with the wrong team or
> collide with identifiers registered to your employer. Pick one when you get there:
> `LOCSIM_TEAM_ID=XXXXXXXXXX ./scripts/setup.sh`

## 5. Authenticate with GitHub, then clone

This repository is private, so Git needs a credential. **Your GitHub account password will not
work** — GitHub stopped accepting it for Git in 2021, and entering it gives you:

```
remote: Invalid username or token. Password authentication is not supported for Git operations.
```

Simplest fix:

```bash
brew install gh && gh auth login
```

Choose **GitHub.com**, then **HTTPS**, answer **Yes** to authenticating Git operations, and
**Login with a web browser**. That configures Git's credential helper once and for good.

<details>
<summary>Alternatives, if you would rather not install <code>gh</code></summary>

**Personal access token** — create one at **github.com/settings/tokens** (Tokens classic ▸
Generate new token ▸ tick the **repo** scope) and paste the token *as the password* when Git
asks. Your username stays the same.

**SSH**, if you already have keys set up:
`git clone git@github.com:Contemptt1/LocationSimulator.git`
</details>

Make sure you have **accepted the repository invitation** — check your email or
[github.com/notifications](https://github.com/notifications). A pending invite looks exactly
like the repository not existing.

Then:

```bash
git clone https://github.com/Contemptt1/LocationSimulator.git
```

## 6. Connect your iPhone

Plug it in with a cable and **unlock it**. Tap **Trust This Computer** on the phone, then enter
your passcode.

## 7. Enable Developer Mode

**On the iPhone: Settings ▸ Privacy & Security ▸ Developer Mode ▸ On.** The phone restarts;
confirm **Turn On** after it comes back.

> **Step 6 has to come first.** Developer Mode does not appear in that menu until the phone has
> been connected to a Mac running Xcode at least once. If you cannot find it, plug the phone in,
> wait a moment, and look again — your phone is not broken.

## 8. Run setup

```bash
cd LocationSimulator && ./scripts/setup.sh
```

This checks your toolchain, finds your phone, generates the projects, builds all three pieces,
and installs the app. It takes a few minutes.

If anything is missing it stops and names the specific problem and fix. Fix it and run again —
it is safe to re-run as often as you like.

It finishes by telling you **how long your builds are valid**. Note that date; see
[Living with it](#living-with-it).

## 9. Trust the certificate on your iPhone

The first developer-signed app your phone sees may refuse to open until you approve the
certificate that signed it.

**Settings ▸ General ▸ VPN & Device Management ▸** *your Apple ID* **▸ Trust**

If the app opens fine, skip this.

## 10. Start the Mac helper

```bash
./scripts/run.sh
```

A **location arrow appears in your menu bar**. There is no window and no Dock icon — that arrow
is the entire interface. Click it for device status, the pairing code, and recent activity.

## 11. Pair the phone with the Mac — once, ever

1. Open **Location Simulator** on the iPhone
2. Tap **Allow** when it asks for Local Network access — it cannot find your Mac without this
3. On the Mac, click the menu bar arrow, then **Show** under *Pairing code*
4. Type that code into the app

The badge should change to **Mac Connected**.

## 12. Use it

Search for a place, or press and hold on the map to drop a pin, then tap **Set Location**.

The badge says **Location Applied** only after your phone confirms it actually happened. If the
phone does not answer, you get a real error rather than a false success.

**Return to Real Location** stops the simulation. So does quitting the helper:

```bash
./scripts/run.sh stop
```

---

## Living with it

**Keep the phone plugged in and unlocked** while you use it. The connection runs over the cable.

**The Mac has to stay awake.** The simulated location exists only while the Mac's session is
alive, so anything that sleeps the Mac ends it — and your phone returns to real GPS about a
second later. Closing the lid sleeps the Mac, and macOS offers no way to prevent that. Two things
do work:

* **Clamshell mode** — lid closed, but connected to power *and* an external display. macOS keeps
  the Mac fully awake, and the session survives.
* **Lid open**, with idle sleep held off:

  ```bash
  caffeinate -dis
  ```

  Leave that running in a terminal; Ctrl-C when you are done.

Check how long your Mac waits before sleeping — a short timer will end sessions while you are
simply away from the keyboard:

```bash
pmset -g custom | grep -A6 "AC Power" | grep " sleep"
```

**Nothing can strand your phone** on a fake location. The simulation exists only while the Mac's
session is alive, so quitting the helper, unplugging the cable, closing your laptop, or a crash
all return the phone to real GPS within about a second.

**Every simulated fix is flagged.** Core Location reports `isSimulatedBySoftware = true` for all
of them, and this project makes no attempt to hide it. Anything that checks will know.

**On a free Apple ID, re-run `./scripts/setup.sh`** when the app stops launching — roughly
weekly. That is the certificate expiring, not something breaking.

**Daily use is two things:** `./scripts/run.sh`, then open the app. The pairing is permanent.

Stuck? [troubleshooting.md](troubleshooting.md) lists each known failure with its actual cause
and fix.
