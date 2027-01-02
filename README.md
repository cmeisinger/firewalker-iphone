# Firewalker for iPhone

An iPhone and iPad app for [Firewalker](https://github.com/cmeisinger/firewalker), which lets you control a Line 6 HX
Stomp XL through a Raspberry Pi.

    HX Stomp XL --USB-- Raspberry Pi with Firewalker --Wi-Fi-- this app

The app has the same pages that Firewalker shows in a browser: presets, snapshots, blocks and knobs, the tuner,
tracks, set lists and settings. Away from the Pi, it opens a [copy of your presets](#away-from-the-pi), to look
through and to work on.

- **Use the app:** [before you start](#before-you-start), [what you need](#what-you-need),
  [installing](#put-it-on-your-phone), [the first time you open it](#the-first-time-you-open-it),
  [away from the Pi](#away-from-the-pi), [every 7 days](#every-7-days), [trouble](#when-something-does-not-work),
  [what works](#what-works-and-what-does-not-yet)
- **Work on it:** [how it fits together](#how-it-fits-together), [building](#building-and-changing-it), [tests](#tests)

## Why not just use Safari?

Safari works, and needs no installing. The app adds a few things:

- It looks for the Pi when it opens, and remembers where it was.
- It keeps a copy of your presets, which opens without the Pi, even in airplane mode.
- It can keep the screen on while you play. A browser allows that only at an `https` address, which most Pis lack.
- It fills the whole screen, with no address bar.

The price is that you need a Mac to install it, and with a free Apple ID you have to
[install it again every week](#every-7-days).

## Before you start

- **Use it at your own risk.** What you change in the app changes the real pedal, as it does in the browser. A mistake
  in the app or in Firewalker can lose sounds, or lock the pedal up until its power is pulled. There is no warranty of
  any kind.
- **Make a full backup with HX Edit first.**
- **Use it only on a network you trust.** Unless your Pi has an `https` address, what it and the app send each other
  is not encrypted, and that includes the passcode. Others on the same network may be able to read it.
- **Turn the passcode on if others use your network.** It is off at first, and then every device on the network can
  change your pedal. [Firewalker's guide to the
  Pi](https://github.com/cmeisinger/firewalker/blob/main/docs/raspberry-pi.md) says how: take out `--no-passcode` in
  `/etc/firewalker.conf`.

## What you need

- A Raspberry Pi with Firewalker 1.5.0 or later already running. If you do not have that yet, start with
  [Firewalker's own README](https://github.com/cmeisinger/firewalker#readme), and read its advice on backups.
- An iPhone or iPad with iOS or iPadOS 17 or later, and a cable to connect it to the Mac.
- A Mac with [Xcode](https://apps.apple.com/app/xcode/id497799835), Apple's free program for building apps. It has to be
  version 16 or later, and recent enough for the iOS on your phone. It is a large download.
- An Apple ID. A free one is enough.

## Put it on your phone

The app is not in the App Store. Your Mac builds it and copies it to your phone. The steps are the same for an iPad.

1. **Prepare Xcode.** Open it once and let it finish setting itself up. Under **Xcode, Settings, Accounts**, add your
   Apple ID.
2. **Accept Xcode's license,** if you have not yet. Open the Terminal app on the Mac, type this line, and press Return:

       sudo xcodebuild -license

   It asks for your Mac's password, and shows nothing while you type it.
3. **Connect the phone** to the Mac by cable, unlock it, and tap **Trust**.
4. **Switch on Developer Mode** on the phone: **Settings, Privacy & Security**, at the very bottom. The phone restarts,
   and then asks you to confirm.
5. **Get the app and install it.** In Terminal, one line at a time:

       git clone https://github.com/cmeisinger/firewalker-iphone.git
       cd firewalker-iphone
       ./install.sh

The first build takes a few minutes. The script installs the app on **every** iPhone and iPad that is connected, so
unplug any that should not have it.

**If the script stops and opens Xcode,** your Mac has no signing certificate for your Apple ID yet. In the window that
opened, click **Firewalker** at the top left, then **Signing & Capabilities**, and choose your name as the **Team**. Run
`./install.sh` again. You do this only once: after the first install, the script remembers your team.

## The first time you open it

1. **Trust your Apple ID.** iOS says "Untrusted Developer" at first. Make sure that the phone is online, then go to
   **Settings, General, VPN & Device Management**, tap it there, and trust it. Open the app again.
2. **Allow the local network** when iOS asks. Without that, the app cannot reach the Pi.
3. **Wait a moment** while the app looks for the Pi at `firewalker.local`, and at the address the Pi has on its own
   Wi-Fi. It asks whether what it found is your Pi. After that it opens it by itself.
4. **If it does not find the Pi,** type the address that you open Firewalker at in a browser, such as `my-pi.local` or
   `192.168.1.20`, and tap **Connect**. This is normal if your Pi has another name. The app remembers the address.
5. **Enter the passcode** if your Pi asks for one. It is in the file `passcode.txt` on the Pi. The phone keeps the key
   that the Pi gives in return, so you enter the passcode only once.

If the pedal is connected and you have no unsent changes, the app goes right on to the Live page. **Start** at the bottom left
of the presets, or the flame on other pages, leads back to the start page. There you tap **Play** to go on. The line with the
Pi's address and **Change** lets you choose another Pi.

To keep others who hold your phone away from the pedal, tap **Settings and privacy** on the start page, and switch on
**Ask for Face ID**. The app then asks before it opens, and after 5 minutes in another app. On a device without Face ID it
asks for Touch ID or the passcode.

## Away from the Pi

Each time the app connects, it brings its copy up to date in the background. Give it a minute the first time. After
that, the screen that looks for the Pi has a button, **Open offline copy**, with the day that the copy is from.

- You see your presets, their snapshots and knobs, and the list of amps and effects.
- The presets come from the newest backup on the Pi, which makes one each day when the pedal is left alone for a while.
  What you changed on the pedal since then is not in the copy.
- You can change presets, and build new ones. **Changes stay on this phone** until you [send them to the
  pedal](#send-your-changes-to-the-pedal), or undo them with **Back to the backup…**. The list marks them with
  **Changed here**.
- Moving presets, and knobs that snapshots change, have to wait for the pedal.
- Favorites and notes cannot be changed there, and are not in the copy yet.
- To go back to the pedal, tap **Start page**. The app looks for the Pi again.

Before the Pi has made its first backup, you see example presets.

### Send your changes to the pedal

Back at the Pi, the start page says how many presets you changed. **Review and send** shows each value before and now.
Nothing is sent before you tap the button there, such as **Send 2 presets**. If a preset has changed on the pedal since,
the app asks which one to keep. What is replaced is copied into a backup on the Pi first.

- **It is off until you switch it on at the Pi,** with `--try-offline-edits`. [Firewalker's
  manual](https://github.com/cmeisinger/firewalker/blob/main/docs/manual.md#sending-offline-changes) says how.
- **New presets, and those with blocks that you added, changed for others, moved or removed,** need a second switch there:
  `--try-offline-blocks`. The pedal builds them in a blank slot, so it needs one. You can hear that, so turn your amp
  down, and save what you are playing first.
- **Leave the pedal alone** until the app says that it is done.

## Every 7 days

With a free Apple ID, iOS stops opening the app 7 days after it was signed. The start page shows the date, and reminds
you during the last two days.

To renew it, connect the phone to the Mac, open Terminal in the `firewalker-iphone` folder, and run:

    ./install.sh

Then check the date on the start page. If it has not changed, Xcode has used the old permission again, as it can while
that is still valid. Run the script again closer to that date.

**Do not delete the app first.** Installing over it keeps the address of your Pi and the offline copy, and deleting it
does not. To get a newer version of the app as well, run `git pull` before `./install.sh`.

Plan ahead before a gig: once the 7 days are over, only the Mac can bring the app back. Safari still works.

## When something does not work

| What you see | What to do |
|---|---|
| "This needs Xcode" | Open Xcode once, and accept its license as in step 2 above. Then run the `xcode-select` line that the script prints |
| "No iPhone or iPad was found" | Connect it by cable, unlock it, and tap **Trust** |
| Developer Mode is not in the phone's Settings | Connect the phone to the Mac while Xcode is open, and look again |
| The script opens Xcode every time | Choosing a Team did not help. Run `TEAM=ABCDE12345 ./install.sh`, with the 10 letters and numbers of your own team |
| Xcode says that the app identifier is not available | Somebody else's Apple ID has registered it. Under **Signing & Capabilities**, change **Bundle Identifier** to one of your own, such as `com.example.my-firewalker`, and run the script again |
| One of several devices fails | The script stops at the first problem, so later devices get nothing. Unplug that device, and run it again |
| The app asks whether this is your Pi, and you did not expect that | Something else answers than the last time. Tap **No** unless you know why, such as a new address |
| Offline changes are gone | Tap **Change** on the start page, then **Settings and privacy**. Under **Earlier offline changes** you can bring them back |
| You use the app where others are in the same network, such as at a venue | With an address that begins with `http`, the app cannot tell your Pi from something else that answers there. Only an address with `https` solves that, or the Pi's own Wi-Fi with a password |
| You do not have the passcode, or it is the wrong Pi | Tap **Go back** under the passcode. There you can type another address, or open the offline copy |
| "Untrusted Developer" | See [the first time you open it](#the-first-time-you-open-it). The phone has to be online |
| The app does not open any more | The 7 days are over. Run `./install.sh` again |
| "Your Pi does not answer" | Check that the Pi is on, and that the phone is on the same Wi-Fi. In the phone's Settings, under **Apps, Firewalker**, **Local Network** has to be on. Open the same address in Safari: if that works, type it into the app |
| The app says that the Pi needs Line 6's files | Open the Pi's address in a browser on the computer that has HX Edit. The app goes on by itself afterwards |

For anything about the pedal, the sound or the Pi, see
[Firewalker's manual](https://github.com/cmeisinger/firewalker/blob/main/docs/manual.md).

## What works, and what does not yet

| | State |
|---|---|
| Presets, snapshots and blocks, live | Used on an iPhone 16e, with a real Pi and pedal |
| The tuner, the phone on its side, coming back after a lock | Used on the same iPhone |
| Saving, deleting, importing and restoring presets from the app | Works with the pretend pedal. Not yet tried from the app on a real one |
| iPad | Tested in a simulator only, and not with the last changes before 1.5.0. Split screen has not been tried |
| Finding a Pi with another name by itself | Not yet. Type its address once |
| Your presets away from the Pi | Used on the same iPhone, with a copy from the real Pi |
| Changing and building presets away from the Pi | Works. Building a preset in airplane mode was tried on a real iPhone |
| Sending changed values to the pedal | Used on the same iPhone, with a real pedal |
| Sending new presets, and those with blocks that were added, changed for others, moved or removed | Firewalker has done it on a real pedal, with a test program. From the app, it was tried only with the pretend pedal |

The **Work offline** button on the start page opens the same presets, those of the newest backup, while your Pi is there.
What you change there stays on the phone until you send it. **Leave** at the top leads back.

What you change while the app is connected changes the real pedal. See [before you start](#before-you-start).

## How it fits together

The app is written in Swift and SwiftUI, without other libraries and without a web view. It draws all of its pages itself, and
asks Firewalker on the Pi for everything that they show, through [its API](https://github.com/cmeisinger/firewalker/blob/main/docs/api.md).

| File | Job |
|---|---|
| `App/AppDelegate.swift` | Starts the app, and switches between the search, the pages and Offline |
| `App/Finder.swift`, `App/ConnectView.swift` | Look for the Pi, and ask for its address |
| `App/PiAddress.swift` | Makes an address out of what people type |
| `App/PiController.swift`, `App/StartView.swift`, `App/Bar.swift` | The app with one Pi: which page is on, the start page, and the bar at the bottom |
| `App/PiFiles.swift` | Gets a file to keep from the Pi, and sees to it that nothing leads to another computer |
| `App/LiveView.swift`, `App/LiveModel.swift` | The Live page and its rules |
| `App/MoreView.swift`, `App/Chosen.swift` | The list under More, what shows above the bar, and what somebody chose on this phone |
| `App/BackupPages.swift`, `App/FilePages.swift`, `App/PedalPages.swift`, `App/PiPages.swift`, `App/GearPages.swift` | The pages under More |
| `App/Songs.swift`, `App/PlayerCard.swift`, `App/TracksView.swift`, `App/IdeasView.swift` | Tracks and ideas, and the player for both |
| `App/Setlists.swift`, `App/SetlistViews.swift` | Set lists, and which song is on |
| `App/Tuner.swift`, `App/TunerView.swift` | The tuner |
| `App/OfflineCopy.swift` | Makes and keeps the copy for when the Pi is not there |
| `App/OfflineEdits.swift` | Keeps the presets that are changed offline |
| `App/OfflineView.swift`, `App/OfflineLink.swift` | The app without the Pi: the same pages, with the phone in its place |
| `App/OfflinePedal.swift`, `App/OfflinePreset.swift`, `App/NewBlocks.swift` | What the pedal would do with a change, for a preset of the copy |
| `App/LiveLinks.swift` | Holds the live links to the Pi, for the pedal and the tuner |
| `App/SendingView.swift`, `App/PresetsView.swift`, `App/PasscodeView.swift` | The list of offline changes, the list of presets, and the passcode |
| `App/PiLink.swift`, `App/PiAsking.swift` | The connection to the Pi: what it says, and what it is told |
| `App/PresetBook.swift` | What the list of presets shows and asks, and what it has the Pi do |
| `App/SendingBook.swift`, `App/StoredPreset.swift`, `App/Sender.swift` | What the list of offline changes shows and asks, how two presets differ, and sending them to the Pi |
| `App/Look.swift` | The colors, buttons and cards that all of the app's own pages share. [design.md](docs/design.md) has the rules |
| `App/NoticeView.swift`, `App/AboutView.swift` | What to take care of, before the first connection, and the page with privacy and licenses |
| `App/Lock.swift` | Asks for Face ID before the app opens, if that is switched on |
| `App/Keys.swift` | Keeps the key that the Pi gives for its passcode, in the keychain |
| `App/Validity.swift` | Reads until when iOS opens this copy of the app |
| `App/PRIVACY.txt`, `NOTICE.txt`, `LICENSE.txt` | Copies of the files in the main folder, which the app shows. A test compares them |
| `App/PrivacyInfo.xcprivacy` | Tells Apple what the app keeps and why |
| `tools/firewalker-commit` | The commit of Firewalker that the tests run against |

[Where the app stands](docs/handover.md) explains the decisions behind this, and what the Pi's server does.

## Building and changing it

Open `Firewalker.xcodeproj` in Xcode 16 or later, and run the **Firewalker** scheme in a simulator. That needs no Apple
ID. New files in `App/`, `Tests/` and `UITests/` are picked up without changing the project. Debug builds take the Pi's
address from the environment variable `FIREWALKER_ADDRESS`, if it is set.

- **Use the pretend pedal,** not a real one, while you work: `firewalker --simulate`.
- **Do not commit your team ID.** Choosing a Team in Xcode writes it into `Firewalker.xcodeproj/project.pbxproj`. Take
  that change out before you commit. `install.sh` does not need it: it uses `TEAM=`, then `team.txt`, which Git
  ignores, then the certificate in your keychain.
- **Never add Line 6's files** to the app or the repository.

## Tests

You need Xcode with iPhone and iPad simulators, [Rust](https://rustup.rs), and a clone of Firewalker beside this one:

    tools/test.sh ../firewalker

This builds Firewalker's server, starts it with its pretend pedal, and uses the app on a simulated iPhone. Add `iPad` to
test on that instead, which is not done by itself for now. The results are in `build/`.

GitHub runs the same tests for every pull request that changes more than text.

## What comes next

Trying the app on a real iPad, and building new presets from it on a real pedal. [The handover
notes](docs/handover.md#what-to-do-next) have the list.

## License

[Apache License 2.0](LICENSE). [NOTICE](NOTICE) says what is copied from Firewalker.

This project is not made, endorsed or supported by Line 6 or Yamaha Guitar Group.

Line 6®, Helix® and HX® are trademarks or registered trademarks of Yamaha Guitar Group, Inc. in the U.S. and/or other
jurisdictions. Raspberry Pi is a trademark of Raspberry Pi Ltd. All other names of products and makers belong to their
owners too. They are used only to say what a model is based on. None of these owners has anything to do with this
project.

No Line 6 files are in this repository, or in the app as you install it. Once the app connects to your Pi, its offline
copy keeps what your Pi has on your phone. That includes names and settings that come from Line 6's files there, but not
Line 6's pictures: without the Pi, gear that has no other picture shows a plain one.

[PRIVACY.md](PRIVACY.md) says what the app keeps and sends. Its maker gets nothing.
