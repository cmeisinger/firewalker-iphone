# Firewalker for iPhone

The iPhone and iPad app for [Firewalker](https://github.com/cmeisinger/firewalker), which controls an HX Stomp XL through a
Raspberry Pi. It finds the Pi in your network, remembers its passcode, and shows Firewalker's own screens.

This is the first step of [several](#what-comes-next): it works while the phone can reach the Pi, and not yet elsewhere.

## Put it on your phone

You need a Mac with Xcode, and an iPhone or iPad with iOS 17 or later.

1. Open Xcode once. In its settings, under Accounts, sign in with your Apple ID. A free one is enough.
2. Connect the iPhone or iPad by cable, and tap **Trust** on it. In its Settings, under Privacy & Security, switch on
   **Developer Mode**. With both connected, the app goes on both.
3. In a terminal:

       git clone https://github.com/cmeisinger/firewalker-iphone.git
       cd firewalker-iphone
       ./install.sh

4. The first time, allow your own Apple ID on the phone: Settings, General, VPN & Device Management.

With a free Apple ID, iOS stops opening the app after 7 days. The start page says when. Run `./install.sh` again before
that. Do not delete the app first: what it keeps would be gone.

## How it fits together

| File | Job |
|---|---|
| `Web/screens/` | A copy of Firewalker's screens, unchanged, for when the Pi cannot give its own. `from.json` says which commit they are from |
| `Web/bridge.js` | What the screens need from the app: the live link, keeping the screen on, choosing another Pi |
| `App/Screens.swift` | Gets the screens and all they ask for from the Pi. They always fit the version that runs there |
| `App/LiveLinks.swift` | The live links to the Pi, for the pedal and the tuner |
| `App/ScreensController.swift` | Shows the screens |
| `App/Finder.swift`, `App/ConnectView.swift` | Look for the Pi, and ask for its address |
| `App/OfflineCopy.swift` | Keeps a copy of the screens, the presets of the newest backup and the gear, to look at later without the Pi |
| `App/Keys.swift` | Keeps the key that the Pi gives for its passcode, in the phone's keychain |
| `App/Validity.swift` | Until when iOS opens this copy of the app |

Never change a file in `Web/screens/` here. Change it in Firewalker, then take the new version, from a clone beside this
one:

    python3 tools/update-screens.py ../firewalker

## Tests

    tools/test.sh ../firewalker

starts Firewalker's own server with its pretend pedal, and uses the app on a simulated iPhone and iPad, side by side. Add
`iPhone` or `iPad` to test on one of them. It needs Xcode and [Rust](https://rustup.rs). GitHub does the same for every
pull request.

## What comes next

Looking through your presets away from the Pi, changing them there, and sending the changes to the pedal later.
[Where the app stands](docs/handover.md) has the plan, the decisions so far, and what is still open.

## License

[Apache License 2.0](LICENSE). [NOTICE](NOTICE) says what it does not cover.
