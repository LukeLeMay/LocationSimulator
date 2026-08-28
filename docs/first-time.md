# First-time setup

A complete walkthrough from a Mac that has never seen this project. Follow it in order — a
couple of the steps genuinely depend on the ones before them.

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
| An **Apple ID** | Free works; paid avoids a weekly chore. See [step 2](#2-sign-in-to-xcode) |

**If you do not have a Mac, stop here.** This cannot work without one, and no version of it
can be distributed as an app you simply install. The mechanism is `XCUIDevice.location`, an
Xcode testing API that only runs inside a live test session started from a Mac over a cable.
That restriction is deliberate on Apple's part, and it is the reason this is a developer tool
rather than a location spoofer.

---

## 1. Install Xcode

From the Mac App Store. It is a large download; start it and go do something else.

When it finishes, **open it once** and accept the licence agreement. Nothing below works until
you have.

## 2. Sign in to Xcode

**Xcode ▸ Settings ▸ Accounts ▸ +** and add your Apple ID.

A **free** Apple ID works, with one catch: it issues 7-day certificates, so you re-run one
command each week to keep things working. A **paid** Apple Developer account ($99/year) issues
year-long ones. Either is fine — setup tells you which you have and when your builds expire.

## 3. Install the project's one dependency

If you do not have Homebrew, get it from [brew.sh](https://brew.sh), then:

```bash
brew install xcodegen
```

This generates the Xcode projects from the specs in the repository, so no `.xcodeproj` files
need to be committed.

## 4. Connect your iPhone

Plug it in with a cable and **unlock it**. Tap **Trust This Computer** on the phone, then enter
your passcode.

## 5. Enable Developer Mode

**On the iPhone: Settings ▸ Privacy & Security ▸ Developer Mode ▸ On.** The phone restarts;
confirm **Turn On** after it comes back.

> **Do not skip step 4.** Developer Mode does not appear in that menu until the phone has been
> connected to a Mac running Xcode at least once. If you cannot find it, plug the phone in,
> wait a moment, and look again.

## 6. Clone and set up

This repository is private, so Git needs a credential first. **GitHub does not accept your
account password** for Git operations — it stopped supporting that in 2021, and entering it
gives you:

```
remote: Invalid username or token. Password authentication is not supported for Git operations.
```

The simplest fix, using a tool you may want anyway:

```bash
brew install gh && gh auth login
```

Choose **GitHub.com**, then **HTTPS**, answer **Yes** to authenticating Git operations, and
**Login with a web browser**. That configures Git's credential helper once and for good.

Prefer not to install it? Create a token at **github.com/settings/tokens** (Tokens classic ▸
Generate new token ▸ tick the **repo** scope) and paste the token *as the password* when Git
asks. Or clone over SSH if you already have keys set up:
`git clone git@github.com:Contemptt1/LocationSimulator.git`

Then:

```bash
git clone https://github.com/Contemptt1/LocationSimulator.git
```

```bash
cd LocationSimulator && ./scripts/setup.sh
```

This checks your toolchain, finds your phone, generates the projects, builds all three pieces,
and installs the app. It takes a few minutes.

If anything is missing it stops and tells you exactly what and how to fix it. Fix it, run it
again — it is safe to re-run as often as you like.

> **If you belong to more than one Apple Developer team** (say a personal one and a work one),
> setup stops and lists them rather than guessing, because guessing would sign with the wrong
> team. Pick one:
>
> ```bash
> LOCSIM_TEAM_ID=XXXXXXXXXX ./scripts/setup.sh
> ```

## 7. Trust the certificate on your iPhone

The first developer-signed app your phone sees may refuse to open until you approve the
certificate.

**Settings ▸ General ▸ VPN & Device Management ▸** *your Apple ID* **▸ Trust**

If the app opens fine, skip this.

## 8. Start the Mac helper

```bash
./scripts/run.sh
```

A **location arrow appears in your menu bar**. There is no window and no Dock icon — that arrow
is the whole interface.

## 9. Pair the phone with the Mac — once, ever

1. Open **Location Simulator** on the iPhone
2. Tap **Allow** when it asks for Local Network access — it cannot find your Mac without this
3. On the Mac, click the menu bar arrow, then **Show** under *Pairing code*
4. Type that code into the app

## 10. Use it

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

**Nothing can strand your phone** on a fake location. The simulation only exists while the Mac's
session is alive, so quitting the helper, unplugging the cable, closing your laptop, or a crash
all return the phone to real GPS within about a second.

**Every simulated fix is flagged.** Core Location reports `isSimulatedBySoftware = true` for all
of them, and this project makes no attempt to hide that. Apps that check will know.

**On a free Apple ID, re-run `./scripts/setup.sh`** when the app stops launching — roughly
weekly. That is the certificate expiring, not something breaking.

Stuck? [docs/troubleshooting.md](troubleshooting.md) lists each failure with its actual cause
and fix.
