# Privacy

*For Firewalker for iPhone and iPad. Last changed on January 1, 2027.*

**The maker of this app gets nothing from it.** It has no account, no ads, no analytics and no tracking, and sends nothing
to its maker.

## What stays on your device

- The address of your Raspberry Pi.
- If your Pi has a passcode: a key that the Pi gives the app in exchange for it. It is in the device's keychain. The
  passcode itself is not kept.
- A copy of your presets, with your favorites and notes, and of what your Pi knows about the gear in them, to open without the
  Pi.
- What you changed offline, until it is on the pedal. Earlier versions of it stay for at least 30 days, so that you can bring
  them back.
- How you set up the app's screens, such as their colors, and whether the app asks for Face ID. iOS does that. The app only
  hears whether it was you, and never gets a picture of your face.

What you changed offline can be part of the backups that you make of your device, such as in iCloud. The copy of your presets
is left out of them.

## What is sent, and where

The app talks to the Raspberry Pi whose address you gave it, or that it found in your network. What you do in the app goes
there: changes to presets, files that you choose, and what you type, such as the passcode.

If that address does not begin with `https`, nothing of this is encrypted. Others in the same network may be able to read it.

The Pi is yours, and runs its own program, [Firewalker](https://github.com/cmeisinger/firewalker). That can ask the internet
for newer versions, and can keep backups in a storage service, if you set that up. This app has no part in that.

Links to websites open in your browser.

## Apple

If you agreed to share crash reports and usage with app developers in your device's settings, Apple may pass some of it on to
the maker, for apps from the App Store. You can switch that off there.

## How to delete it

Delete the app. That also deletes its copy of your presets, and changes that you did not send yet. iOS may keep the key for
the Pi in the keychain. It is of no use without your Pi.

## Questions

Ask at [github.com/cmeisinger/firewalker-iphone/issues](https://github.com/cmeisinger/firewalker-iphone/issues). Anybody can
read what is written there, so leave out what is private.
