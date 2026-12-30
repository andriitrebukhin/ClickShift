<p align="center">
  <img src="Resources/AppIcon.png" width="128" alt="ClickShift icon">
</p>

<h1 align="center">ClickShift</h1>

<p align="center">
  Shift gears in MyWhoosh with a Zwift Click, or use it as a keyboard on your Mac.<br>
  A small, native macOS menu-bar app with no extra dependencies.
</p>

<p align="center">
  <a href="https://github.com/andriitrebukhin/ClickShift/actions/workflows/ci.yml"><img src="https://github.com/andriitrebukhin/ClickShift/actions/workflows/ci.yml/badge.svg" alt="CI"></a>
  <a href="https://github.com/andriitrebukhin/ClickShift/releases"><img src="https://img.shields.io/github/downloads/andriitrebukhin/ClickShift/total?label=downloads" alt="Downloads"></a>
</p>

---

ClickShift connects to a Zwift Click controller over Bluetooth LE and sends its buttons to your trainer app. **MyWhoosh** can receive shifts and steering directly over your local network. ClickShift can also turn the buttons into key presses, which work with any app that takes keyboard input.

> **Not affiliated with Zwift.** "Zwift" and "Zwift Click" are trademarks of Zwift, Inc. They're used here only to say which hardware this app works with.

## Features

- **Native and light:** Swift, SwiftUI and CoreBluetooth. Lives in the menu bar.
- **Two outputs:** [OpenBikeControl](https://github.com/OpenBikeControl/openbikecontrol-protocol) over your local network for MyWhoosh and other apps that support it (the default), or key presses for the app in focus. Over the network, shifting and steering need no Accessibility permission and work when the trainer app isn't in focus.
- **Per-button key mapping:** buttons behave like keyboard keys. The key goes down when you press and up when you let go. If you keep holding, it repeats every 350 ms.
- **Modifiers and hold-to-talk:** add ⌘ ⌥ ⌃ ⇧ fn (left or right side) to any button, for combos like ⇧⌘K, or with no key to hold just the modifier for as long as you hold the button, e.g. push-to-talk.
- **See which button is which:** the matching row lights up while you press a button.
- **Reconnects on its own:** if the controller drops, ClickShift reconnects to it as soon as it's back in range.
- **Battery level** for each controller.
- **Update notices:** checks GitHub once a day and tells you in the menu when a new version is out.
- **Private:** no accounts, no telemetry. The update check is the only internet request, and you can turn it off. The network output stays on your local network.

## Supported controllers

| Controller | Status | Buttons |
|---|---|---|
| Zwift Click (v1) | ✅ | `+`, `−` |
| Zwift Click v2 | ✅ | `+`, `−`, D-pad (↑ ↓ ← →), A, B, Y, Z |

On Click v2, ClickShift connects to the left unit, which passes on the right unit's buttons. The right-side shift buttons, power-up button and paddle act as `+`. The left-side ones act as `−`.

## Download

Get the latest `ClickShift.dmg` from the [**website**](https://andriitrebukhin.github.io/ClickShift/) or the [**Releases**](https://github.com/andriitrebukhin/ClickShift/releases/latest) page. Open it and drag **ClickShift** onto the **Applications** folder.

The app isn't notarized by Apple, so macOS blocks it the first time you open it:

1. Open ClickShift from Applications, then close the warning.
2. Go to *System Settings › Privacy & Security*, scroll down, and click **Open Anyway** next to the ClickShift message.
3. Confirm with **Open**. You only need to do this once.

To check that the download isn't corrupted, also download the `.sha256` file next to it and run:

```sh
shasum -a 256 -c ClickShift-<version>.dmg.sha256
```

Then follow [First run](#first-run).

## Requirements

- macOS 13 Ventura or later. The download needs a Mac with Apple silicon (M1 or newer).
- A Mac with Bluetooth LE
- To build from source: Xcode **or** just the Command Line Tools (`xcode-select --install`)

## Build from source

```sh
git clone https://github.com/andriitrebukhin/ClickShift.git
cd ClickShift
./build.sh
open build/ClickShift.app
```

`build.sh` compiles a release build with Swift Package Manager and puts it together as `build/ClickShift.app`. It also creates `build/ClickShift.dmg`, ready to attach to a GitHub release. To keep the app, move it to `/Applications`.

Run the tests with:

```sh
swift test
```

### Making a release

```sh
./release.sh 0.2.0             # build/release/ClickShift-0.2.0.dmg + .dmg.sha256
./release.sh 0.2.0 --publish   # also commits the version bump, tags v0.2.0, pushes,
                               # and creates the GitHub release with both files
```

Publishing needs the [GitHub CLI](https://cli.github.com) signed in with push access to the repo, and the signing certificate below.

### Signing certificate

macOS ties the Accessibility permission to the app's signature. ClickShift releases are signed with one self-signed certificate, so the permission can carry over from one version to the next. The certificate is free and doesn't replace Apple notarization. Without it, `build.sh` signs ad-hoc and everything else works the same.

The maintainer creates it once:

```sh
./signing.sh create
```

This adds the certificate to the login keychain, saves a password-protected backup as `~/ClickShift-signing.p12`, and writes its public fingerprint to `signing-cert.sha1`. Commit the fingerprint. **Never commit the backup:** anyone who has it and its password can sign an app that macOS treats as ClickShift. If the certificate is lost, every user has to grant Accessibility again.

The first time `build.sh` signs with it, macOS asks to use the key. Enter your Mac password and choose **Always Allow**.

To sign on another Mac, import the backup there:

```sh
security import ClickShift-signing.p12 -k ~/Library/Keychains/login.keychain-db -T /usr/bin/codesign
```

## First run

1. **Bluetooth:** allow access when macOS asks.
2. **Local network:** allow access when macOS asks. ClickShift uses it to send shifts and steering to the trainer app (see [Network output](#network-output-openbikecontrol)).
3. **Accessibility:** needed for Keyboard output, and in Network output for the buttons that press keys. Click **Grant…** in the ClickShift menu. Then turn ClickShift on in
   *System Settings › Privacy & Security › Accessibility*. macOS needs this before an app can send key presses to other apps.
4. **Wake the controller:** press any button on the Click. ClickShift finds it and connects automatically.

> **If you build ClickShift yourself** without the [signing certificate](#signing-certificate), remove it from the Accessibility list and add it again after every rebuild.
> An ad-hoc signed app gets a new signature each time you build it, and macOS ties the permission to that signature.

## Usage

Click the bicycle icon in the menu bar to open ClickShift. There you can:

- **Change a key:** pick it next to the button. Pick **—** to turn a button off.
- **Pause all buttons:** use the **Enabled** switch.
- **Restore the bindings below:** use **Reset to defaults**.

Set **Output** to **Network** or **Keyboard**. Key presses go to the app in focus, so keep the app you want to control active.

### Network output (OpenBikeControl)

This is the default on a new install. ClickShift sends shifts and steering straight to a trainer app on the same network. The app can run on this Mac or on another device. If you updated from version 0.1.1 or earlier, ClickShift stays on Keyboard until you switch.

1. In the ClickShift menu, check that **Output** is set to **Network**. Allow local network access when macOS asks.
2. In MyWhoosh, open the device connection screen, choose the controller entry and pick **ClickShift**.
3. ClickShift shows **Trainer app connected**. Shift with `+` and `−`.

| Button | Sent as |
|---|---|
| `+` / `−` | Shift up / Shift down, over the network |
| D-pad ← → | Steer left / Steer right, over the network. Hold to steer. |
| D-pad ↑ ↓, A, B, Y, Z | The key you pick, as in Keyboard mode |

The buttons in the last row need the Accessibility permission and the trainer app in focus on this Mac. They press keys because MyWhoosh doesn't seem to act on the matching network buttons.

Other apps that list OpenBikeControl network support should work the same way. Only MyWhoosh's setup is described here.

### Updates

ClickShift asks GitHub once a day for the latest release. If there's a newer one, the menu shows a **Download…** button that opens the release page. ClickShift never downloads or installs anything itself. The request contains no information about you or your controller, but GitHub sees your IP address, as with any website.

To update, quit ClickShift, drag the new version onto **Applications** and replace the old one. Then allow it again under *Privacy & Security*, as on first install.

**Updating from 0.1.1 or earlier:** also remove ClickShift from the *Accessibility* list and add it again. Newer versions share one signature, so the permission should carry over after that.

To turn this off, clear **Check for updates daily**. **Check now** still works.

### Default bindings (MyWhoosh layout)

| Button | Key | In MyWhoosh |
|---|---|---|
| `+` | `K` | Shift up (harder) |
| `−` | `I` | Shift down (easier) |
| D-pad ↑ ↓ ← → | `↑` `↓` `←` `→` | Arrow keys (← / → steer) |
| A, B, Y, Z | `1`, `U`, `2`, `3` | — |

`K`, `I` and the arrow keys are MyWhoosh's keyboard controls. A, B, Y and Z send `1`, `U`, `2` and `3`.

## Troubleshooting

| Problem | What to try |
|---|---|
| Controller isn't found | Press a button to wake it. Close Zwift, Zwift Companion or any other app that might be connected to it, because a Click accepts only one connection. Update its firmware in Zwift Companion. |
| The log shows button presses but the app doesn't react | Check the Accessibility permission (see *First run*) and that the app you're controlling is in focus. |
| Click v2 stops responding after about a minute | Known Click v2 behaviour when it hasn't been paired with Zwift that day. Open the Zwift app, connect the Click there once, then quit Zwift and reconnect with ClickShift. If this started after updating past 0.1.1, try the old handshake: run `defaults write io.github.andriitrebukhin.clickshift legacyHandshake -bool true` and restart ClickShift. |
| Trainer app doesn't list ClickShift in Network mode | Check that both are on the same network and that ClickShift is on in *System Settings › Privacy & Security › Local Network*. |
| "Bluetooth permission denied" | *System Settings › Privacy & Security › Bluetooth*: turn on ClickShift. |

The latest 100 log lines are saved to `~/Library/Logs/ClickShift.log`, including each disconnect and how long the connection lasted. Please attach this file when you report an issue. It contains button events and connection status only.

<div align="center">

  ### ❤️ Support ClickShift

  Enjoying ClickShift? Consider buying me a coffee! ☕

  Your support helps me maintain the project and build new features.

  <br/>

  <a href="https://github.com/sponsors/andriitrebukhin">
    <img src="https://img.shields.io/badge/♥_Sponsor-ClickShift-DB61A2?style=for-the-badge&logo=githubsponsors&logoColor=white" alt="Sponsor ClickShift"/>
  </a>

</div>

## License

[MIT](LICENSE)
