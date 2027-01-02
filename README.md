# Firewalker for iPhone

This app controls a Line 6 HX Stomp XL guitar pedal from an iPhone or iPad. It does not talk to the pedal directly. In
between is a Raspberry Pi, a small computer that runs a program called
[Firewalker](https://github.com/cmeisinger/firewalker).

    HX Stomp XL --USB-- Raspberry Pi with Firewalker --Wi-Fi-- this app

With the app you can change presets and snapshots, switch blocks, turn knobs, tune, and play along with tracks. It has
the same pages that Firewalker shows in a browser. Away from the Pi, it opens a [copy of your
presets](#away-from-the-pi), which you can look through and change.

The app is not in the App Store. You need a Mac to install it, and with a free Apple ID you have to
[install it again every week](#every-7-days).

- **Get started:** [before you start](#before-you-start), [what you need](#what-you-need),
  [install it](#put-it-on-your-phone), [the first time you open it](#the-first-time-you-open-it)
- **Use it:** [with the pedal](#use-it-with-the-pedal), [away from the Pi](#away-from-the-pi),
  [every 7 days](#every-7-days)
- **Get help:** [when something does not work](#when-something-does-not-work),
  [what works, and what does not yet](#what-works-and-what-does-not-yet)
- **Work on the code:** [how it fits together](#how-it-fits-together), [building](#building-and-changing-it),
  [tests](#tests)

## Before you start

- **Make a full backup with HX Edit first.** HX Edit is Line 6's own program for the pedal.
- **Use the app at your own risk.** What you change in the app changes the real pedal. A mistake in the app or in
  Firewalker can lose sounds, or lock the pedal up until you pull its power. There is no warranty of any kind.
- **Some things were never tried on a real pedal from this app:** saving, deleting, importing and restoring presets, and
  building new ones. [What works](#what-works-and-what-does-not-yet) has the details.
- **Turn your amp, speakers or headphones down.** The volume can jump when you change presets, blocks or knobs.
- **On stage, have another way to go on playing.**
- **Use it only on a network you trust.** If the address of your Pi does not begin with `https`, nothing that the app
  and the Pi send each other is encrypted. Others on the same network may be able to read it, and that includes the
  passcode.
- **Turn the passcode on if others use your network.** It is off at first. Every device on the network can then change
  your pedal. To turn it on, take out `--no-passcode` in the file `/etc/firewalker.conf` on the Pi. [Firewalker's guide
  to the Pi](https://github.com/cmeisinger/firewalker/blob/main/docs/raspberry-pi.md) says how.

## What you need

- **A Raspberry Pi that already runs Firewalker 1.5.0 or later.** If you do not have that yet, start with [Firewalker's
  own README](https://github.com/cmeisinger/firewalker#readme), and read its advice on backups.
- **An iPhone or iPad** with iOS or iPadOS 17 or later.
- **A cable** that connects it to the Mac.
- **A Mac with [Xcode](https://apps.apple.com/app/xcode/id497799835),** Apple's free program for building apps. You need
  version 16 or later, and it has to be recent enough for the iOS on your phone. It is a large download.
- **An Apple ID.** A free one is enough.

## Put it on your phone

Your Mac builds the app and copies it to your phone. The steps are the same for an iPad. Some of them use Terminal, a
program on every Mac in which you type commands. Type or paste one line at a time, and press Return after each.

1. **Open Xcode** once, and let it finish setting itself up.
2. **Add your Apple ID.** In Xcode, go to **Xcode, Settings, Accounts**. Your Apple ID is in the list afterwards.
3. **Accept Xcode's license,** if you have not yet. Open Terminal and type:

       sudo xcodebuild -license

   It asks for your Mac's password. Nothing shows while you type it. Then it shows the license, and asks you to agree.
4. **Connect the phone to the Mac** by cable, and unlock it. Tap **Trust** when the phone asks.
5. **Switch on Developer Mode on the phone.** It lets the phone open apps that you built yourself. It is in the phone's
   **Settings**, under **Privacy & Security**, at the very bottom. The phone restarts, and then asks you to confirm. If
   Developer Mode is not there, leave the phone connected, open Xcode, and look again.
6. **Unplug every iPhone and iPad that should not get the app.** The next steps install it on all that are connected.
7. **Download the app's code.** In Terminal, type:

       git clone https://github.com/cmeisinger/firewalker-iphone.git

   You now have a folder named `firewalker-iphone`.
8. **Go to that folder:**

       cd firewalker-iphone

9. **Build and install the app:**

       ./install.sh

   The first time takes a few minutes. At the end, Terminal says "Firewalker is on", followed by a long number that
   stands for your phone. The app is on your phone now.

**If Xcode opens in step 9 instead,** your Mac cannot sign apps with your Apple ID yet. iOS only opens apps that are
signed. You do this only once:

1. In the Xcode window that opened, click **Firewalker** at the top left.
2. Click **Signing & Capabilities**.
3. Choose your name as the **Team**.
4. Go back to Terminal, and run `./install.sh` again.

## The first time you open it

1. **Open the app.** iOS says "Untrusted Developer" at first.
2. **Trust your Apple ID.** Make sure that the phone is online. In the phone's **Settings**, go to **General, VPN &
   Device Management**. Tap your Apple ID there, and trust it. Then open the app again.
3. **Allow the local network** when iOS asks. Without that, the app cannot reach the Pi.
4. **Wait a moment.** The app looks for the Pi at `firewalker.local`, and at the address the Pi has on its own Wi-Fi.
   When it finds one, it asks "Is this your Pi?". Tap **Connect** if it is. The next time, the app opens that Pi by
   itself.
5. **If the app does not find the Pi,** type its address, and tap **Connect**. It is the address at which you open
   Firewalker in a browser, such as `my-pi.local` or `192.168.1.20`. You have to do this once if your Pi has another
   name. The app remembers the address.
6. **Read the page "Before you play",** and tap **I understand**.
7. **Enter the passcode** if your Pi asks for one. It is in the file `passcode.txt` on the Pi. You enter it only once,
   as the phone keeps a key that the Pi gives in return.

If the pedal is connected, the app then goes on to the Live page. If it stays on the start page, tap **Play**. It stays
there if you have changes that are not on the pedal yet, or if something else needs a look.

## Use it with the pedal

**What you change here changes the real pedal.** You hear it at once.

The bar at the bottom leads to the pages. When you turn an iPhone on its side, the bar is at the right.

- **The flame** opens the start page. It shows whether the pedal is connected. To use another Pi, tap the line with the
  Pi's address and **Change**.
- **Live** is the preset that plays. **Play** has large buttons for snapshots and for the next preset. **Edit** has the
  blocks and their knobs.
- **Presets** is the list of all presets.
- **Tuner** and **Ideas** are for tuning and for what you record.
- **More** has all the rest, such as tracks, set lists, backups and settings. Under **Lower bar** you choose which pages
  the bar has.

**To keep a change, save it.** On the Live page, tap **Edit**, then **Save…**. The app shows what changed. The button
there, such as **Save to 01A**, replaces the preset in that slot. The old version is copied to your Pi first. Saving
from the app was not yet tried on a real pedal.

**To keep the screen on,** open **More, Look and screen**. **Keep the screen on** works on Live, Tracks and Tuner, while
the pedal is there.

**To keep others who hold your phone away from the pedal,** tap **Settings and privacy** on the start page, and switch
on **Ask for Face ID**. The app then asks before it opens, and again after 5 minutes in another app. On a device without
Face ID, it asks for Touch ID or the device's passcode.

## Away from the Pi

The phone keeps a copy of your presets, so you can work on them without the Pi, even in airplane mode. You hear nothing
there, as the sound comes from the pedal.

The app makes the copy by itself each time it connects to the Pi. Give it a minute the first time.

1. **Open the app.** It looks for the Pi.
2. **Tap Open offline copy.** Below the button is the day that your presets are from.
3. **Look through your presets, change them, or build new ones.** The line at the top says that you are offline.
4. **Tap Save here…** to keep a change, and then **Save on this phone**. The list of presets marks it with **Changed
   here**.
5. **Tap Leave** at the top when you are done. The app looks for the Pi again. If the pedal is there already, the button
   says **Go to pedal**.

If your Pi is there, **Work offline** on the start page opens the same copy.

Good to know:

- **Your changes stay on this phone** until you [send them to the pedal](#send-your-changes-to-the-pedal). **Do not
  delete the app before that,** or they are lost.
- **To undo all changes to a preset,** open the list of presets, tap **Edit**, then **Put back…**, and choose the
  preset.
- **The copy can be older than your pedal.** It comes from the newest backup on the Pi. The Pi makes one each day, when
  the pedal is left alone for a while. What you changed on the pedal since then is not in the copy.
- **Some things need the pedal:** moving presets to other slots, turning knobs that snapshots change, and changing
  favorites and notes.
- **Before the Pi has made its first backup,** you see example presets. What you change in those is not kept.

### Send your changes to the pedal

**This is off until you switch it on at the Pi.** There are two settings, which you add to the way Firewalker starts:

| Setting | What it allows |
|---|---|
| `--try-offline-edits` | Sending changes that you made offline, such as knobs that you turned |
| `--try-offline-blocks`, in addition | Sending new presets, and presets with blocks that you added, changed for others, moved or removed |

[Firewalker's manual](https://github.com/cmeisinger/firewalker/blob/main/docs/manual.md#sending-offline-changes) says
how. As long as it is off, the start page does not mention your changes. They are still on the phone.

Before you send:

- **Turn your amp down.** To send a preset with other blocks, the pedal builds it, and you can hear that. From the app,
  this was tried only with a pretend pedal, a program that acts like the real one.
- **Save what you are playing.**
- **Have an empty slot on the pedal** if you send such presets. The pedal needs one to build them.

Then:

1. **Connect to the Pi,** with the pedal plugged in and switched on. The start page says that you have changes.
2. **Tap Review and send.** If that question is gone, tap **Send changes to the pedal…**. You see a list with each value
   before and now. Nothing is sent yet.
3. **Check the ticks.** Only presets with a tick are sent. A preset that you deleted offline has none at first. Tick it
   only if you want it gone from the pedal.
4. **Tap the button at the bottom,** such as **Send 2 presets**. The Pi first makes a backup of what is replaced.
5. **Leave the pedal alone** until the app says that it is done.
6. **Answer the questions, if there are any.** If a preset has changed on the pedal since, the app asks which one to
   keep. An answer sends that preset at once.

Some changes cannot be sent yet, such as those to footswitches. The list says so, and they stay on the phone.

## Every 7 days

With a free Apple ID, the app stops opening after 7 days. Apple sets this limit. The start page shows the date, and
reminds you during the last two days. **Plan ahead before a gig:** once the 7 days are over, only the Mac can bring the
app back. Firewalker still works in Safari.

**Do not delete the app first.** Deleting it loses the offline copy and the changes that you have not sent. Installing
over it should keep them, but nobody has tried that yet after the 7 days were over. So
[send your changes](#send-your-changes-to-the-pedal) before that, if you can.

1. **Connect the phone to the Mac** by cable, and unlock it.
2. **Open Terminal, and go to the app's folder:**

       cd firewalker-iphone

   If you moved the folder, go to where it is now.
3. **To get a newer version of the app as well,** type this. Otherwise, skip it:

       git pull

4. **Install the app again:**

       ./install.sh

5. **Check the date on the phone's start page.** If it has not changed, Xcode has used the old permission again. It can
   do that while the old one is still valid. Run `./install.sh` again closer to that date.

## When something does not work

**While you install it, on the Mac**

| What you see | What to do |
|---|---|
| "This needs Xcode" | Open Xcode once, and accept its license as in step 3 of [installing](#put-it-on-your-phone). Then run the `xcode-select` line that Terminal shows |
| "No iPhone or iPad was found" | Connect it by cable, unlock it, and tap **Trust** |
| Developer Mode is not in the phone's Settings | Connect the phone to the Mac while Xcode is open, and look again |
| Xcode opens every time | Choosing a Team did not help. Run `TEAM=ABCDE12345 ./install.sh`, with the 10 letters and numbers of your own team in place of `ABCDE12345` |
| Xcode says that the app identifier is not available | Somebody else's Apple ID has registered it. Under **Signing & Capabilities**, change **Bundle Identifier** to one of your own, such as `com.example.my-firewalker`. Then run `./install.sh` again |
| One of several devices fails | The script stops at the first problem, so later devices get nothing. Unplug that device, and run it again |
| `git pull` says that your local changes would be overwritten | Choosing a Team in Xcode changed a file. Run `git checkout Firewalker.xcodeproj`, and then `git pull` again. If you had changed the **Bundle Identifier**, set the same one again before you install |

**On the phone**

| What you see | What to do |
|---|---|
| "Untrusted Developer" | See [the first time you open it](#the-first-time-you-open-it). The phone has to be online |
| The app does not open any more | The 7 days are over. [Install it again](#every-7-days), and do not delete it first |
| "Your Pi does not answer" | Check that the Pi is on, and that the phone is on the same Wi-Fi. In the phone's Settings, under **Apps, Firewalker**, **Local Network** has to be on. Then open the same address in Safari. If that works, type it into the app |
| "Your Pi needs Line 6's files" | Open the Pi's address in a browser on the computer that has HX Edit. The app goes on by itself afterwards |
| You do not have the passcode, or it is the wrong Pi | Tap **Go back** below the passcode. There you can type another address, or open the offline copy |
| "Is this your Pi?", and you did not expect that | Something else answers than the last time. Tap **No** unless you know why, such as a new address |
| Offline changes are gone | Tap **Change** on the start page, then **Settings and privacy**. Under **Earlier offline changes** you can bring them back |
| You are on a network with strangers, such as at a venue | If the address of your Pi begins with `http`, the app cannot tell your Pi from something else that answers there. Use an address with `https`, or the Pi's own Wi-Fi with a password |

For anything about the pedal, the sound or the Pi, see
[Firewalker's manual](https://github.com/cmeisinger/firewalker/blob/main/docs/manual.md). For the app, ask at
[its issues page](https://github.com/cmeisinger/firewalker-iphone/issues). Everybody can read what you write there.

## What works, and what does not yet

The pretend pedal in this table is a program that acts like the real one, for tests.

| | State |
|---|---|
| Presets, snapshots and blocks, live | Used on an iPhone 16e, with a real Pi and pedal |
| The tuner, the phone on its side, coming back after a lock | Used on the same iPhone |
| Your presets away from the Pi | Used on the same iPhone, with a copy from the real Pi |
| Changing and building presets away from the Pi | Works. Building a preset in airplane mode was tried on a real iPhone |
| Sending changed values to the pedal | Used on the same iPhone, with a real pedal |
| Saving, deleting, importing and restoring presets from the app | Works with the pretend pedal. Not yet tried from the app on a real one |
| Sending new presets, and those with blocks that were added, changed for others, moved or removed | From the app, tried only with the pretend pedal. Firewalker has done it on a real pedal, with a test program |
| iPad | Tested in a simulator only, and not with the last changes before 1.5.0. Split screen has not been tried |
| Finding a Pi with another name by itself | Not yet. Type its address once |

## Why not just use Safari?

Safari works, and you do not have to install anything. The app adds a few things:

- It looks for the Pi when it opens, and remembers where it was.
- It keeps a copy of your presets, which opens without the Pi, even in airplane mode.
- It can keep the screen on while you play. A browser allows that only at an `https` address, which most Pis lack.
- It fills the whole screen, with no address bar.

## How it fits together

From here on, this page is for people who work on the code.

The app is written in Swift and SwiftUI, without other libraries and without a web view. It draws all of its pages
itself. It asks Firewalker on the Pi for everything that they show, through [its
API](https://github.com/cmeisinger/firewalker/blob/main/docs/api.md).

| File | Job |
|---|---|
| `App/AppDelegate.swift` | Starts the app, and switches between the search, the pages and Offline |
| `App/Finder.swift`, `App/ConnectView.swift` | Look for the Pi, and ask for its address |
| `App/PiAddress.swift` | Makes an address out of what people type |
| `App/PiController.swift`, `App/StartView.swift`, `App/Bar.swift` | The app with one Pi: which page is on, the start page, and the bar at the bottom |
| `App/PiFiles.swift` | Gets a file to keep from the Pi, and sees to it that nothing leads to another computer |
| `App/LiveView.swift`, `App/LiveModel.swift` | The Live page and its rules |
| `App/KnobPanel.swift`, `App/KnobRow.swift`, `App/AssignView.swift` | The knobs of a block, and what footswitches and pedals move |
| `App/GearList.swift`, `App/Gear.swift`, `App/PiPicture.swift` | Choosing an amp or effect, and its picture |
| `App/Versions.swift`, `App/SavedVersion.swift`, `App/SaveSheet.swift` | Earlier versions, tries, copies and notes, and the question before saving |
| `App/Playing.swift` | The preset that plays, as the Pi sends it |
| `App/Question.swift`, `App/Trouble.swift` | The questions that the app asks, and the warning if something on the Pi needs a look |
| `App/MoreView.swift`, `App/Chosen.swift` | The list under More, what shows above the bar, and what somebody chose on this phone |
| `App/BackupPages.swift`, `App/FilePages.swift`, `App/PedalPages.swift`, `App/PiPages.swift`, `App/GearPages.swift` | The pages under More |
| `App/Songs.swift`, `App/PlayerCard.swift`, `App/TracksView.swift`, `App/IdeasView.swift`, `App/IdeaCopies.swift` | Tracks and ideas, the player for both, and the copies of ideas |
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
notes](docs/handover.md#what-to-do-next) have the whole list.

## License

[Apache License 2.0](LICENSE). [NOTICE](NOTICE) has the trademarks, and what comes from your Pi.

This project is not made, endorsed or supported by Line 6 or Yamaha Guitar Group.

Line 6®, Helix® and HX® are trademarks or registered trademarks of Yamaha Guitar Group, Inc. in the U.S. and/or other
jurisdictions. Raspberry Pi is a trademark of Raspberry Pi Ltd. All other names of products and makers belong to their
owners too. They are used only to say what a model is based on. None of these owners has anything to do with this
project.

No Line 6 files are in this repository, or in the app as you install it. Once the app connects to your Pi, it keeps an
offline copy on your phone of what your Pi has. That includes names and settings that come from Line 6's files there,
but not Line 6's pictures: without the Pi, gear that has no other picture shows a plain one. HX Edit's license applies
to those names and settings, so do not pass them on. Photos of gear keep their own licenses, which the app shows.

[PRIVACY.md](PRIVACY.md) says what the app keeps and sends. Its maker gets nothing.
