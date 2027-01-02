# Privacy

*For Firewalker for iPhone and iPad. Last changed on January 2, 2027.*

**The maker of this app gets nothing from it.** The app has no account, no ads, no analytics and no tracking. It sends
nothing to its maker.

## What stays on your device

- **The address of your Raspberry Pi.**
- **A key for your Pi,** if your Pi has a passcode. The Pi gives the app this key in exchange for the passcode. The key
  is in the keychain, where your device keeps passwords. The app does not keep the passcode itself.
- **A copy of your presets,** to open without the Pi. It has your favorites and notes, and your Pi's list of all amps and
  effects.
- **What you changed offline,** until it is on the pedal. Earlier versions of it stay for 30 days or longer, so that you
  can bring them back. Some go sooner if there are more than 200 of them, or if they take up more than 200 MB.
- **How you set up the app's screens,** such as the look of the tuner.
- **Whether the app asks for Face ID.** iOS does the asking. The app only hears whether it was you. It never gets a
  picture of your face.

If you back up your device, such as in iCloud, the backup can include what you changed offline. The copy of your presets
is left out of it.

## What is sent, and where

The app talks to your Raspberry Pi. That is the one whose address you gave it, or that it found in your network. What
you do in the app goes there: changes to presets, files that you choose, and what you type, such as the passcode.

If the address of your Pi does not begin with `https`, nothing of this is encrypted. Others in the same network may be
able to read it.

The Pi is yours, and runs its own program, [Firewalker](https://github.com/cmeisinger/firewalker). That program can ask
the internet for newer versions. It can also keep backups in a storage service, if you set that up. This app has no part
in that.

Links to websites open in your browser.

## Apple

In your device's settings, you can agree to share crash reports and usage with app developers. If you did, Apple may
pass some of it on to the maker, for apps from the App Store. You can switch that off in the same place.

## How to delete it

Delete the app. That also deletes its copy of your presets, and **the changes that you did not send yet**.

iOS may keep the key for the Pi in the keychain. It is of no use without your Pi.

## Questions

Ask at [github.com/cmeisinger/firewalker-iphone/issues](https://github.com/cmeisinger/firewalker-iphone/issues). Anybody
can read what is written there, so leave out what is private.
