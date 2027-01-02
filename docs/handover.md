# Where the app stands, and how to go on

Everything that is known about this app, for whoever picks it up with no other context, a person or a new Claude
session. Written on December 31, 2026. Update it when something here stops being true.

## The goal

An iPhone and iPad app for [Firewalker](https://github.com/cmeisinger/firewalker), a Rust service on a Raspberry Pi that controls
a Line 6 HX Stomp XL.

- **Near the Pi:** control the pedal live.
- **Away from it:** edit pedals, amps and presets in a copy on the phone, and sync the changes when the Pi can be
  reached again.

## Where it stands

**Step 1, the live app, is done.** The owner used it on an iPhone with the real Pi and pedal on December 31, 2026. Step 2,
the offline copy, is done too. So is step 3, offline editing. Next is sync.

| What | State |
|---|---|
| Step 1, the live app | Done, and merged with [pull request 1](https://github.com/cmeisinger/firewalker-iphone/pull/1) |
| Does it compile? | Yes, for the simulator, with Xcode 26.6 on GitHub and 27.3 on the owner's Mac |
| Do the tests pass? | On the owner's Mac yes, all of them, on a simulated iPhone 17 and iPad (A16) with iOS 27.3, on December 31, 2026. GitHub runs them for every pull request that changes more than text |
| iPad | The owner wants the app to work there as well as on an iPhone. The screens fit, upright and on its side. Not tried on an iPad: saving a preset as a file, and a split screen |
| `install.sh` | Put the app on the owner's iPhone. With a free Apple ID, iOS opens it for 7 days |
| On a real iPhone, with a real Pi | It connected on December 31, 2026. The owner says that these work: snapshots, presets and blocks on the real pedal, coming back after a lock, the phone on its side, and the tuner with the sound back afterwards. On January 1, 2027, the owner also tried connecting, Face ID, and downloading an idea there, and says that all was good. Not tried: saving or deleting presets from the app, and a real iPad |
| Step 2, the offline copy | The owner approved its [plan](#step-2-the-offline-copy) on December 31, 2026. Done. Tested on a simulated iPhone and iPad. On December 31, 2026, the owner's own presets, copied from the real Pi, opened on the iPhone without it, and matched |
| Step 3, offline editing | The owner approved its [plan](#step-3-offline-editing) on December 31, 2026. Keeping changes is built on both sides, and tested together on a simulated iPhone and iPad. Adding blocks offline too. Firewalker has both on `main` since `9bb9208`. Done: the owner built a preset in airplane mode on the real iPhone, closed the app, and found it again |
| Steps 4 and 5, sync | A [plan](#the-plan-for-sync) for both sides, which the owner approved on January 1, 2027, for the pretend pedal. Parts 1, 3 and 4 are built, and work together on a simulated iPhone and iPad. The trial on the real pedal passed on January 1, 2027, as Firewalker's session says. The first try on the real iPhone sent nothing, as [a redirect](#sending-to-a-pi-with-https) swallowed it. That is solved |
| Changes in Firewalker's server | Fingerprints, the safe store and the page that sends are in Firewalker's `main`. The screens in this app are from version 1.4.0, commit `b2c1e9b`, which asks about offline changes once the pedal is there, and whose sending list shows each change with its old and new value. The [test server](#a-pretend-pedal-for-sync) is merged in Firewalker's repository, and is not part of that app |
| `main` | The default branch, with the app |
| The owner's Mac | Has Xcode 27.3 and Rust, and `tools/test.sh` runs |

### The tests that failed

All of it was in the tests, not in the app:

- After `finish()`, a page lives on until it has handed over its last edit. Nothing else it asks for may count then: a live
  link on the closed session ended the app.
- `testPlayingLive` is `async`, so it ran off the main thread, and Xcode refuses to launch an app from there. It is on the
  main actor now. After that it looked for the snapshots as buttons. They stay pressed, so iOS takes them for switches.
- `testAnotherPi` failed in some runs, as the app got no answer at the typed address in the 20 seconds that the test
  waited. It was the first test on a device that was still starting. A slow computer is the likely cause, not a proven
  one. `tools/test.sh` now waits for the device first, and the test waits longer. On GitHub it also tapped Change the
  moment the page came up, and missed, as the page still moved. It waits for the pedal's status first now.
- `testThePasscodeIsAskedForOnce` failed when it ran again on the same simulator, as the app still had the key. Each run
  now has servers with a new passcode.

`tools/test.sh` tests on an iPhone and an iPad side by side, and prints why a test failed. On GitHub each has a job of its
own. Screenshots and a recording are in the run's artifacts for 7 days. Open the `.xcresult` in Xcode.

### What to do next

1. Part 5 of the [plan for sync](#the-plan-for-sync), which is Firewalker's: new presets, and added or changed blocks. The
   owner had sending switched on before that. The app's first release waits for it, and for all
   the other screens: on January 1, 2027, the owner wanted everything in one big release. Before that, the app, the server,
   the web page and the tests of both projects are to be made faster and leaner. Measure first, change what the numbers show,
   and compare afterwards. Firewalker's session does its side.
2. Try the app on a real iPad.
3. See on the real iPhone whether it locks itself while it sends for long, and what the list says
   when it is opened again. On a simulator, leaving the app while it sends did no harm.
4. The [native screens](#native-screens-for-the-app-store), part by part.
5. Let people choose what is in the lower bar, as the owner wants it here and on the web page: up to four of Live, Presets,
   Tracks, Tuner, Ideas, Set lists, Gear and Settings, in that order, on a page "Lower bar" in Settings. The flame and More
   always stay. The app keeps the choice itself, and hides the web page's own row, `#open-shortcuts`.
   The page always says: "Choose up to four pages to open with one tap. With four on, switch one off to choose another. All
   pages stay under More." Below the list: "This is for this phone only." With four on, the other rows are gray, and a tap on
   one says: "Four are on. Switch one off first." Gear still counts as chosen while it is not there. If somebody then adds a
   page and there would be more than four, Gear goes.
6. Run `./install.sh` again before the 7 days are over. Installing again earlier did not move the date: Xcode used the
   provisioning profile that it had. When it makes a new one is not known yet, so look at the date after installing.

## Decisions

The owner's:

- **Reuse Firewalker's screens** in a native Swift app. They already fit phones, and every later Firewalker feature would
  otherwise be built twice. Since January 1, 2027, three of them are an exception: the start page, the preset list and the
  sending list [become native](#native-screens-for-the-app-store).
- **The app is to go into the App Store.** Decided on January 1, 2027. Nothing is submitted without the owner's yes.
- **Until then, install with free signing, from the Mac.** iOS stops opening the app after 7 days,
  and `./install.sh` puts it on again. Installing over the old app should keep unsent edits. Deleting the app loses them.
- **Server changes belong to Firewalker's own repository**, its own Claude session and its pull requests, and each needs
  the owner's go-ahead. The owner has turned down a general API before.

Made during the work, and easy to change:

- **The screens come from the Pi.** The copy in `Web/screens/` is only for when the Pi cannot give them. Screens and server
  are released together, and their messages have no version. The screens of commit `e771e1b` were tried with a 1.2.2 server
  and failed: `Cannot read properties of undefined (reading 'length')`.
- **Presets sync with one tap**, not by themselves, as writing one can change the sound in the middle of a song. The owner
  approved that with the [plan for sync](#the-plan-for-sync).
- iOS 17 or later, UIKit, Swift 5 mode, bundle id `com.cmeisinger.firewalker`.

## Rules that must hold

- **Anything that writes to the real pedal needs the owner's yes for that run.** Build and test with the pretend pedal,
  `firewalker --simulate`.
- **Never put Line 6's files in the app or this repository.** Users supply their own, on the Pi.
- Leave the gear photos out until their licenses are checked. Firewalker's `docs/photo-credits.md` lists them.
- Never change a file in `Web/screens/` here. See the [README](../README.md#how-it-fits-together).
- This repository is public. Keep personal details, addresses, passcodes and `team.txt` out of it.

## How the live app works

The README has the [list of files](../README.md#how-it-fits-together). What is not obvious from them:

- **Page address.** The web view opens `firewalker://pi/`. `Screens.swift` answers each request by asking the Pi with
  `URLSession`. If the Pi does not give `/`, all files of that page come from the copy in the app.
- **No `Origin`.** The server refuses an `Origin` that does not match its host, and a page on a custom scheme never
  matches. Native requests send none, so everything goes through Swift: `bridge.js` replaces `WebSocket` with a link that
  `LiveLinks.swift` holds.
- **Other work of `bridge.js`.** It turns `Blob` bodies of `fetch` into bytes, keeps the screen on through the idle timer,
  tells the app what its own start page and sending list have to show, and corrects the address that the page shows as its
  own. An urgent note about the 7 days is near the top there, as a small iPhone does not show the page's end. Under the form for
  the passcode it puts **Go back**, as nobody without the code could leave that page otherwise.
- **Passcode.** The app sends `POST /passcode` with the code as plain text. It takes the key from `Set-Cookie`, keeps it in
  the keychain for that address only, and sends it as a `Cookie` header, also with the live link.
- **Very large text.** The search puts its message below the buttons then. Above them it has room for the longest message,
  so that the buttons never move.
- **Finding the Pi.** The app asks the last address, `firewalker.local` and `10.73.71.1` (the Pi's own Wi-Fi), all at once.
  The server announces no Bonjour service to search for. `GET /build` gives only the commit as plain text, or
  `unknown`, and never the name. The app takes an answer of that form as Firewalker, which is a weak sign.
  `GET /models` gives 404 when Line 6's files are missing, and 401 when a passcode is needed. Which of the two comes when
  both are true is not known.
- **Plain HTTP.** `Info.plist` allows it everywhere (`NSAllowsArbitraryLoads`), as a Pi can be at any address. It also
  has the text for iOS's local network question.
- **The project file** uses folders that follow the disk (`objectVersion` 77, Xcode 16 or later). New files in `App/`,
  `Tests/` and `UITests/` are found without changing it.
- `DEBUG` builds take the Pi's address from `FIREWALKER_ADDRESS`. The tests use that.

iOS code cannot be built on Linux. Use a Mac, or the GitHub workflow, which runs for each push to a pull request.

## What Firewalker's server does

From its own session, which read `main` at `e771e1b`, and checked this section against the same commit again on December
31, 2026. All of it comes from reading the code. "Not tried" means that nobody did it on a real pedal.

### Reading presets

- `GET /setlist` reads all 128 slots from the pedal, one after another, and `GET /presets/{index}` reads one. Without an
  `x-firewalker` header, both give 403. Without Line 6's files, both give 409.
- `/presets/{index}` has the name in `data.meta.name`, and the pedal's exact bytes in `data.firewalker`, in base64. A
  fingerprint can be made from those. An empty slot gives 409.
- `/setlist` has another form. Its `encoded_data` is base64 of zlib of a JSON text. In that text, a slot has its name in
  `presets[i].meta.name` and its bytes in `presets[i].firewalker`, with no `data` around them. An empty slot is `{}`.
- `/setlist` sends spaces while it reads. If it fails while reading, it still gives 200, with `{"problem": ...}` as the
  body. One preset that the server cannot read makes all of it fail.
- **Never take a short `/setlist` as deleted presets.** If the server has not reached a pedal since it started, the code
  looks to give a valid file with no presets and no `problem`. Accept only a list with all 128 slots. Not tried.
- `look_inside` keeps only the gear. It reads every slot after connecting and after a restore, import or move, and
  otherwise only the slots that may have changed. A cheap list of fingerprints would be new.
- `/own-presets` comes from the newest backup, not from the pedal as it is now. It has each snapshot's name and which
  blocks are on, and one set of knob values. It does not have the knob values per snapshot. They are in the raw bytes, but
  the server does not decode them for the app.
- `Param` in `src/device.rs` has numbers (value, min, max, step, unit, options) for blocks that are in a preset.
  `/models/{id}` has only words. Numbers and defaults for other gear would be new.

### Writing presets

- Import is `POST /files`, and then the import command on `/live`. It copies the old preset, checks that the slot did not
  change since that copy, writes, and reads back. Unsaved changes stop it, unless it is told to discard them, but only if
  the preset that plays is a target or a preset has to be rebuilt.
- The check after writing compares the current knob values, not the bytes. It can miss wrong knob values in the other
  snapshots.
- **Do not use import for sync as it is.** It does not know which version an edit started from, so it can overwrite a newer
  save. It also has no id that makes sending twice harmless. Only when the slot still holds the same bytes and name does
  sending again write nothing.
- Import uses the exact bytes only if the readable part of the file still matches them and every value is in range.
  Otherwise it rebuilds the preset from the readable part.
- `building.rs` builds a preset step by step, without snapshots, assignments or footswitches. The new preset plays while it
  is built.
- Restore writes a whole preset into a slot without loading it (`write` in `src/pedal/restoring.rs`). If that slot is the
  one that plays, the server loads it again afterwards, and that can be heard.
- Changing a knob inside the stored bytes and storing them is probably possible, and is the way the server's session
  recommends. **Not tried**, and the write itself may not be silent. Do it on the server, with its range check: some
  pedals take a value that is out of range and then go silent. A knob that snapshots control has one value per snapshot,
  so changing only the block's value is not enough.
- A save on the pedal does not always make the server read that slot again. Read the slot fresh right before comparing.

### The live connection

- `/live` sends a tick every second. The web page gives up after about 3 seconds of silence, and tries again after 0.5
  seconds, doubling up to 5.
- Each new connection gets the full state. So connect again when the app comes back to the front.
- Commands have at most 32 KB. Most edits carry the `epoch` of the latest state, so never queue them to replay them later.
- The server checks `Origin` on `/live`, `/tuner`, `/passcode` and the requests that change something, not on plain reads.
- Closing `/tuner` turns the sound back on, also if another phone still has it open. The server also ends it after about 4
  seconds without anything from the phone, so the app must answer its pings.
- The server answers only to an IP address, a name without dots, a `.local` name, or the name given with `--name`.
- The passcode is optional, and its cookie lasts a year. If none is set, `POST /passcode` gives 204 and no cookie. A wrong
  one gives 401, and a guess while another one waits gives 429. Many Pis use plain HTTP, but HTTPS has to work too.

## The plan

Each step ends with something that can be used on the phone.

1. **Live app.** Done when a session can be played with it instead of Safari.
2. **Offline copy.** The phone keeps the presets and the gear list. Done when the app opens in airplane mode with the real
   presets.
3. **Offline editing.** Edits survive closing the app. Done when a new preset can be built from nothing in airplane mode.
4. **Sync with the pretend pedal.** Each row of the table [below](#sync) has a test, and so has a connection lost halfway.
   This needs the [test server](#a-pretend-pedal-for-sync) first, as `--simulate` can neither export nor import presets.
5. **Sync with the real pedal.** First only into blank slots, after a full backup and with the owner's go-ahead. Then real
   presets.

### Step 2, the offline copy

Firewalker's screens have an offline mode already, which shows the presets of the newest backup. It asks for all it needs
while the Pi is there, and works for as long as the page stays open. The app keeps the answers, so that the page can be
opened later.

- `OfflineCopy.swift` keeps the screens, `/placeholder`, `/own-presets`, `/models` with the details of each, `/photos`,
  `/settings` and the pictures, in `Application Support/Offline`. It stays out of the phone's backups.
- It is made 3 seconds after each live link opens. First it asks for `/build`, `/own-presets`, `/models` and
  `/new-blocks`, and stops if they are as before. A new copy replaces the old one only when it is whole, and from one build of Firewalker.
- **The presets are those of the newest backup,** not of the pedal as it is now. The owner agreed to that. Reading a backup
  does not touch the pedal. The Pi makes one each day, when the pedal was left alone for a while.
- **Firewalker 1.2.2 has no `/own-presets`.** With it, the copy has only placeholder presets. 1.3.0 has it.
- The search for the Pi shows **Open offline copy**, with the day of the backup. `Screens` then answers from the copy only,
  and no live link is opened. `bridge.js` taps the page's own **Offline** button as soon as the page has all for it.
  **Start page** leads back to the search, which goes on to the Pi if it is there.
- `testCopyOpensWithoutThePi` does all of that with Firewalker's `pretend_xl`, which has presets and can back them up.
- Stars and notes are not in the copy, as they come over the live link. Showing them probably needs a change in Firewalker.
- Changes that are made there stay on the phone since step 3.

### Step 3, offline editing

Firewalker's offline mode can already change knobs, blocks, snapshots, assignments and names, and save, copy and delete
presets, with undo. It forgets all of that, and it cannot add an amp or effect. The owner approved this plan, and both
changes in Firewalker:

1. **Keep the changes.** Firewalker's offline screens hand them to the app and take them back later. The app stores each
   edited preset after every change, together with the version it began from, as sync will need that one. A newer backup
   must not overwrite an edited preset. Edited presets are marked, and can go back to the version from the pedal.
2. **Add blocks.** Firewalker's gear list gives ranges and starting values as numbers, and its offline mode can add and
   change blocks.

- **The hook.** `bridge.js` sets `firewalkerApp.offline`, with the `edits` that were kept last, and `keep(edits)`, which takes
  all of them each time and is fulfilled once they are on disk. `OfflineEdits.swift` stores the text as it is in
  `Application Support/Edits`, and puts aside what it cannot read. Firewalker's `web/app/offline.js` decides what is in it.
- **Format 1,** as agreed with Firewalker's session: `{format: 1, slots: {index: {taken, fingerprint?, base, stored, playing?, snapshot?}}}`.
  `base` is the preset as the backup of `taken` had it, and stays untouched, as sync compares with it.
- **Each page has to begin with the newest edits.** One that began with older ones would keep those. So the scripts are made
  anew before each load, also when the page loads itself again. `testThePageGetsWhatWasKeptLast` checks that.
- **For sync:** the `id` of a block that was added offline is unique within its preset only, and `lane` and `position` say
  where it is. `text`, `min_text` and `max_text` are null after an offline change. Damaged presets cannot be changed.
- **New blocks** come from `GET /new-blocks`, which Firewalker has since `9bb9208`: for each number in the `choices` of
  `/models` a whole block with its starting values. The app copies it if it is there.
- **The last change before leaving.** Firewalker's page waits up to half a second with a knob that is being turned, and hands
  the rest over when it is left or gets `pagehide`. So the bridge lets the page's own **Start page** run first, and the app
  sends `pagehide` before it closes a page, as iOS does not.
- There is one set of edits, whichever Pi they are from, as there is one copy. Somebody with two pedals would mix them up.
- The first part is useful without the second, so it is built and released first.
- Presets cannot be moved to other slots offline. Knobs that snapshots control are locked there, as `/own-presets` has only
  one value for them.
- The phone cannot tell whether a preset is too much for the pedal.
- Nothing reaches the pedal in this step. All tests use pretend pedals.
- The owner has built a new preset in airplane mode, closed the app, and found it again. So this step is done.

### What works where, when all is done

| Feature | With the Pi | Away from it |
|---|---|---|
| Knobs, blocks on and off, tempo, snapshots | Live | Edited in the copy, then synced |
| Add, change, move or remove amps and effects | Live | Edited in the copy, then synced |
| Footswitch, expression pedal and MIDI assignments | Live | Edited in the copy, then synced |
| New, copied, renamed and deleted presets | Live | Queued, then synced |
| Moving presets to other slots | Live | Not in the first version |
| Stars, notes, kept blocks and set lists | Shared by all phones | Edited, then synced |
| Browsing gear, with notes and photos | Yes | Yes, from the copy |
| Hearing a change | Yes | No, there is no sound without the pedal |
| Tuner, tracks, backups, impulse responses, pedal settings | Yes | No |

The phone has to reach the Pi once before offline editing works, as the gear list comes from Line 6's files there.
Firewalker's screens have a small offline mode already. It edits a copy of the newest backup, and forgets all changes when
it closes. The plan is to build on that.

### Sync

The phone sends each edited preset as a whole, with a fingerprint of the version that the edit started from. The server
reads the slot fresh, compares, copies the old preset, writes, and reads back. An edit leaves the phone's queue only after
that. The old version stays under **Earlier versions**. An id for each edit makes sending twice harmless.

| What the server finds | What happens |
|---|---|
| The slot is as it was | The phone's version is written |
| The preset is as it was, but in another slot | The phone's version follows it there |
| The preset was changed on the pedal too | The app shows both, and the user keeps theirs, the pedal's or both. "Both" puts the phone's in a blank slot |
| It was deleted on the phone, but changed on the pedal | It stays, and the app asks |
| The slot for a new preset is taken | It goes in the next blank slot, and the app says which |
| No blank slot is left | It waits on the phone |
| The pedal is off or has unsaved changes | Sync waits, and nothing is written |

Sync starts when the app is opened, as iOS does not reliably wake an app when the phone comes home. Stars, notes, kept
blocks and set lists never touch the pedal, so they sync without a tap.

### The plan for sync

**The owner approved this on January 1, 2027, for the pretend pedal, and then said yes to one trial on the real one.** Each
other run that writes to the real pedal needs a yes of its own. Written with Firewalker's session. What it says about the
server comes from that session's reading of the code.

What the owner sees:

1. Back at the Pi, the app lists the presets that were changed on the phone. Nothing is sent by itself. One tap sends them.
2. Each one is stored and checked, or the list says why not. What was not stored stays on the phone.
3. If a slot is not as it was when the phone copied it, the app asks: the phone's version, the pedal's, or both. "Both"
   puts the phone's in a blank slot.
4. Deleting a preset always gets a question of its own, with the preset's name.

What keeps the presets safe:

- The server reads the slot right before writing, and compares its fingerprint with the one that the edit began from. If
  the edit has none, it asks.
- It copies the old preset into a backup first, and reads the new one back. It compares the bytes, and every snapshot. If
  in doubt, it puts the old bytes back and says so.
- It changes only what differs in the slot's own bytes. What the phone cannot show stays as it was.
- It waits while the pedal has unsaved changes, and during a backup, a restore, a track or a recording.
- The phone forgets an edit only after the server's answer. Sending it again is harmless, as each has an id, and a slot
  that already has what was sent counts as done.
- What is not saved offline yet stays on the phone.

| Part | Where | Lines, a guess |
|---|---|---|
| 1. Safe store: knobs, switches, tempo, names, snapshot names, and copies of a preset | Firewalker's server | 700 to 1000 |
| 2. **Trial on the real pedal,** in a blank slot after a full backup. Does a pedal take changed bytes, and silently? | The owner's pedal | |
| 3. The list, the button and the questions | Firewalker's page | 400 to 600 |
| 4. A test for each row of the table above, and for a connection lost halfway, on a simulated iPhone and iPad | This app | 200 to 400 |
| 5. New presets, and added, changed or removed blocks | Firewalker's server | 500 or more, and the least certain |

- **The trial passed** on January 1, 2027, as Firewalker's session reports. It ran in two blank slots: only what was changed
  was different, also in a snapshot that did not play. The questions, keeping both, a copy, a deletion and a refusal were
  right, and all 128 slots were as before at the end. Sending one edit took about 3 seconds, and a question about 1. Not
  tried: somebody using the pedal while an edit is written. The owner has sent from the real iPhone since.
- Parts 1, 3 and 4 are released together. The app gives the page the edits also when it is connected, and `keep` is
  fulfilled only once the file is written.
- **The offline copy has to follow.** Without that, Offline would show the old preset again once its edit is gone. So after
  the last edit, the page asks for a backup. It forgets a stored edit only once `/own-presets` has the new fingerprint,
  and calls `keep` after that. Until then the edit has a `sent` field, which goes as soon as
  `stored` changes. The app does not count such an edit on its start page, unless it has `playing`, and makes a new copy
  after each `keep` while it is connected. What was sent and is gone from the edits is held in `sent.json` until a copy made
  after that is complete. The page gets it along with the edits, as the app can be closed before the copy is done.
- **The request,** as agreed with Firewalker's session: `POST /offline-edits` with one edit at a time. `answer` is `done`,
  `ask`, `wait`, `refused` or `failed`, and `words` says it for people. Without an answer, the same is sent again with the
  same `id`. The page gives up after 45 seconds, and the app itself only later. It was tried from here over HTTP with every scene of the controls, and never changed another slot.
- **A Pi takes edits only if it is started with `--try-offline-edits`.** The owner's is, since January 1, 2027. The pretend
  XL always takes them.
- **Changed copies can be sent too.** An edit that was copied from another slot has `copied_from`, the fingerprint of the
  original, and an `id` for its version. The app keeps both as they are.
- **The tests here** are the three in `UITests/LiveTests.swift` whose names begin with `testSending`. They cover the questions
  and their answers, a copy, a deletion, an unplugged pedal, and a connection that is lost after writing. Not covered there:
  a preset that moved to another slot, a pedal without a blank slot, and edits that the server refuses. Those were tried
  over HTTP. After each answer a test looks at all 128 slots, through the second port of `pretend_xl`.
- **Without part 5, a preset with an added block stays on the phone,** such as the one that the owner built in airplane
  mode. The server can only build those step by step, which plays them, so that needs a question first. It cannot give
  them assignments or snapshots yet.
- The first version also refuses, each with its reason: changed assignments and footswitches, knobs that snapshots move,
  switches in a snapshot that never played, moved blocks, split paths, and damaged presets.

The owner decided with the plan:

1. One tap sends everything.
2. If a changed preset is the one that is playing, it has to be loaded again, which can be heard. The app asks first.
3. The release waits for part 5 if the trial goes well, as adding blocks is what the owner does offline. Asked again on
   January 1, 2027, after Firewalker 1.4.0 was out without it, the owner said the same: nothing of this app is published
   until block changes can be sent.

### Sending to a Pi with https

The owner's Pi has a web server before Firewalker, which answers `http` with 302 and the `https` address. iOS follows that
with a GET, also after a POST. So the page asked, listened and played as usual, but what it sent became a question, and it
said that the server did not answer. Nothing was written. The test servers have no redirect, so no test had shown it.
Unit tests cover the repair now. The whole way was tried once by hand, with such a server and a simulated iPhone.

- While it connects, the app now takes the `https` address if the Pi sends it there under the same name, and keeps that.
- A POST that is redirected goes to the same name with `https` once more, whole. Anywhere else it is not sent.
- A key for a passcode belongs to one address, so the passcode may have to be typed once more.

### What the server would need

This list is older than the plan above, which counts where they differ. Point 1 is built, in another form:
`/own-presets` has the fingerprints of the newest backup. Point 2 is `/new-blocks`.

1. **Fingerprints of all presets**, cheap to ask for. The presets themselves can already be read with `GET /setlist`.
2. **The gear list with numbers:** ranges and starting values for gear that is not in a preset yet.
3. **Knob values per snapshot**, decoded for the app.
4. **A safe way to store an edited preset**, with the fingerprint it started from and an id against sending twice. For
   presets that are on the pedal already, change the stored bytes instead of building step by step. New presets still have
   to be built, and `building.rs` lacks snapshots and assignments. The check after writing has to cover the knob values of
   every snapshot.

### A pretend pedal for sync

**Part A is built. B is in Firewalker's `main` since `a2aec80`. So is C, as part of the [plan for
sync](#the-plan-for-sync), which is approved.** The owner approved A in Firewalker's own session on December 31,
2026, and it is in Firewalker's `main` since `4f4d9cd`. That session made this plan by reading `e771e1b`, and the main
claims were checked against the code from here.

Start it in a clone of Firewalker with `cargo run --locked --example pretend_xl`, or with `-- 9000 9001` for other ports.
The second one is for its controls, which Firewalker's `docs/developing.md` describes. It is at `http://127.0.0.1:8089`, for the same computer only and without a passcode, so a simulator can use it and a real
iPhone cannot. Wait until `GET /presets/0` gives 200, as the pedal is found later than the page. It has presets in 01A to
01D and 03B, and forgets every change when it stops. It was tried on the owner's Mac: `/setlist` gives 128 slots, five of
them filled. The app was not tried with it. Keep `--simulate` for the tuner, tracks, Wi-Fi and updates.

With `--simulate`, `/presets/{index}` gives 409, `/setlist` gives a `problem`, and import is refused. Leave that as it is.
Firewalker's tests have a better one in `tests/fake/mod.rs`: a pretend HX Stomp XL at the end of a pretend USB cable. The
real driver code runs against it, with import and export, sample presets that are public already, and the practice set in
`sample-data` in place of Line 6's files. Part A starts it for other programs. Only Rust tests can steer it so far.

| Part, in `firewalker` | What it adds | Lines, a guess | When |
|---|---|---|---|
| A. Test server | A separate program that serves the pretend XL on 127.0.0.1 | | Done |
| B. Controls | Scenes such as a slot changed on the pedal, no blank slot, a pulled cable, a phone cut off, a restart | | Done |
| C. Safe store | Point 4 above | 500 to 800 | After A and B, and before the phone syncs |

- A and B must never be in the app that runs on the Pi. C is the only part that changes that app, and needs its own plan.
- Do not build the phone's sync on today's import. It has no base and no id, so the work would be lost.
- **Time on GitHub.** In seven of eight runs on December 31, 2026, 8 to 10 minutes went by before the first test, mostly
  for the simulator's first start. So `tools/test.sh` starts it before it builds, and prints how long each part took.
  Pull requests that change only text skip the simulators. The two offline tests share one copy, so their names keep them
  next to each other.
- `tools/test.sh` builds the server from the commit in `Web/screens/from.json`. That is `b2c1e9b` now, version 1.4.0, which
  has the test server, and the tests of the offline copy use it.
- C can share much of `src/pedal/restoring.rs`. Its stricter check needs new work: `elsewhere` in `src/edits.rs` compares
  other snapshots, but skips those that never played and, for knobs, the one that played when the preset was saved.
- C should answer with the fingerprint of what it read back, not of what was sent, as a real pedal may rewrite parts.
- The pretend XL cannot prove that a write is silent, what a real pedal does with edited presets or values out of range,
  or where a real one keeps the knobs that snapshots move. The trial on the real pedal covered some of that.

## Native screens for the App Store

**The owner approved this plan on January 1, 2027, and wants as much of it built as can be, before a lawyer has answered the
questions about a release.** Nothing is submitted without the owner's yes.

Done so far, for any release:

- **Line 6's pictures stay on the Pi.** They are the files that the server names as `drawing`. The offline copy leaves them
  out, also where one stands in as the `picture` of gear without a photo, and `App/no-picture.svg` shows there. Photos are
  only kept if `/photos` came along, which has their credits. `OfflineCopy.format` went up, so that copies with those pictures
  are made anew with the next connection. The live screens hold pictures in memory only.
- **A notice before the first connection,** in `NoticeView.swift`. `NoticeView.version` goes up if everybody has to read it
  again. In `DEBUG` builds, `FIREWALKER_NOTICE` shows or skips it.
- **A lock,** in `Lock.swift`, which the owner asked for. It is off until somebody switches it on. Nothing looks for the Pi
  before it opens. `FIREWALKER_LOCK` makes up the answer of iOS in `DEBUG` builds. iOS's own question was tried by hand on a
  simulator, with a wrong and a right face.
- **A page Settings and privacy,** from the search and from the start page, with the lock, privacy, notices, license
  and a way to ask. What it shows are copies of `PRIVACY.md`, `NOTICE` and `LICENSE` in `App/`, and a unit test compares them.
- **`PrivacyInfo.xcprivacy`** says that nothing is collected, and why `UserDefaults` is used. Keep it and `PRIVACY.md` true.

Done of the parts below: 3, except that the search and the passcode are pages of their own, 4 and 5.

- `ScreensController` lays `PagesView` over the web page while one of the app's own pages is on. `followPages` in `bridge.js`
  reads the web page's elements by their ids, and presses its buttons. Firewalker's session keeps those ids as they are, and
  says so before one changes.
- **What the app does not know stays the web page's.** One of its dialogs over the start page or the list of presets shows as
  before.
- An answer in the sending list only counts if it is still among those of its preset, so it cannot reach another question.
- **The question on connecting.** Once the pedal is there and something was changed offline, the app asks about it on the start
  page, once per opening. `bridge.js` keeps the page from asking, too. Two
  tests cut the connection: one opens the app while the Pi is away, one loses it while the question shows.
- In the preset list, a tap goes along with the words that were on the button. If that slot says something else by now,
  nothing happens. Presets cannot be
  dragged there, as on the page. **Move presets** under **Edit** does the same.

**On the owner's iPhone,** with their Pi and pedal, the start page, the preset list, a knob turned offline and the question on
connecting worked on January 1, 2027. The owner also sent a change with the new list, and says that it is on the pedal.

Two of Apple's [review guidelines](https://developer.apple.com/app-store/review/guidelines/), as read that day, shape it. 4.2
wants more than a repackaged website. 2.5.2 forbids to load code that changes what the app does, and today the app loads its
screens from the Pi. That both apply to this app in that way is a reading of ours, not Apple's word.

At first the app only drew the new screens, and Firewalker's page behind them did the work. Since then the owner decided on
[direct calls](#direct-calls-to-the-pi).

| Part | What it is | Who |
|---|---|---|
| 1. Built-in screens | The app always uses its own copy of the screens, also for the offline copy. If the Pi's version does not fit, it says which one to update | Both |
| 2. Connection to the page | An agreed way to read the page's state, and to tell it what somebody tapped | Both |
| 3. Start page | Finding the Pi, the passcode, the pedal's state, Continue and Offline on one page. Changes that are not sent are at the top | This app |
| 4. Sending list | Old and new values, ticks, progress, and every question that the page asks now | This app |
| 5. Preset list | Banks, search, favorites, moving and deleting, with the same warnings | This app |
| 6. Demo | Made-up presets, so that Apple can try the app without a Pi. Nothing of Line 6's is in it | Both |

- Each part is a pull request of its own, and the app works after each.
- Each is tested on a simulated iPhone and iPad with the pretend pedal, also with large text and VoiceOver. The
  owner has tried the new sending list on the real pedal.
- To publish, the app also needs Apple's paid membership, a privacy policy, screenshots and probably a video.

How the pages look, and the designer's layout for the Live page, is in [design.md](design.md).

### Who answers in the Pi's place

Anybody in the same network could answer at `firewalker.local`, and the page that the app shows comes from whoever does.
These rules keep that from doing harm. `Tests/SafetyTests.swift` and `Tests/OfflineEditsTests.swift` check them.

- Only the address that somebody chose the last time opens by itself. Any other one is asked about by name, and so is the
  same name without `https`, if it had that before.
- Changes made offline belong to one Pi. At another address the app asks whether it is the same pedal. If not, they wait in
  `Edits/Parked` until the app is back at theirs.
- The page can replace the changes, but not lose them: the app keeps earlier versions in `Edits/Earlier`, one each time it
  opens a Pi or the copy, and one before a change that was not sent goes away. Each stays for at least 30 days. Above 200 of a
  kind no new one comes, rather than an old one going, so a page cannot push them out. **Settings and
  privacy** on the page that looks for the Pi brings them back.
- A file with changes that is damaged is put aside, and the app says so. One that cannot be read right now is left alone.
- The page may only load from its Pi. Firewalker's own rule for that has `ws:`, which allows `http:` to any address too, so
  the app adds a stricter one. Scripts inside of a page do not run, only those from files.
- A Pi's key goes to its own address, and to the same name with `https`. An answer that leads elsewhere is not followed.
- iOS cannot download from an address like `firewalker://pi/`, so `Screens.file` gets the sounds of ideas from the Pi. Presets
  and setlists are made by the page itself, and go the usual way.
- An answer may have 200 MB at most, and an offline copy 300 MB.
- With the lock on, the app is covered as soon as it is not in front, so that the list of open apps shows nothing of it.
- There is one offline copy, of the Pi that the app was at last. Going to another pedal replaces it. Nothing is lost by that,
  as a copy only has what its Pi has.
- Tests never look for a Pi in the network: with `FIREWALKER_ADDRESS`, only that address is asked.
- Whoever says yes to deleting or moving says it to the words they read. If something else would be lost by then, the
  question goes away.

### Direct calls to the Pi

**The owner decided on January 1, 2027,** that the app uses the Pi's interface directly, without Firewalker's pages. They
move over in this order, and the app works after each step. What has not moved yet is still the web page's.

| Step | State |
|---|---|
| Start page and passcode | Built. `PiLink.swift` is the connection, with the page's rules for a silent Pi and for trying again |
| Preset list | Built, with the Pi there. `PresetBook.swift` has the rules and the questions, without a connection, so that unit tests can check them. Playing a preset goes through `LiveModel`, which asks about unsaved changes first |
| Sending list, and the question on connecting | Built. `SendingBook.swift` has the rules, `StoredPreset.swift` compares two presets, and `Sender.swift` talks to the Pi |
| Live page | Built, with the bar for the start page, Live, Presets, Tuner, Ideas and More: `LiveView.swift`, with the rules in `LiveModel.swift`. So are adding, changing, keeping, moving and removing blocks, and the two paths: `GearList.swift`, with the rules in `Gear.swift`. Footswitches, pedals and MIDI are in `AssignView.swift`, and tries, earlier versions and copies in `Versions.swift`. Nothing opens the web page's Live page any more. It has the most rules. A knob may send one value every 40 ms at most, for all knobs together, and always the last one. Never try on a real pedal how much it takes |
| Offline editing, the offline preset list and all others | Last. Then the web page goes |

- Until then there are two connections to the Pi, the page's and the app's. An error only comes to the one that sent the
  command.
- A command that cannot be sent is refused and not kept for later. After a lost connection nothing is sent again by itself.
- The page reads the offline edits once, and replaces all of them each time it keeps some. So only one of the two may hold
  them. Before the list opens, the page hands over its last change, and from then on the app keeps nothing that the page sends.
  After the list closes, the page begins anew if something was sent.
- Firewalker is to take added, changed, moved and removed blocks later, and says so with `blocks` at `/offline-edits`. The
  app can already answer its question `building`, but still says that such presets cannot be sent: `whyNot` in
  `SendingBook.swift`.
  What it will need, as Firewalker's session described it on January 1, 2027, before it was merged: API version 3, only if
  `blocks` is true, 90 seconds of patience, one question about `building` for all presets, `only_check` to say beforehand
  what cannot be sent, and the `number` of each block kept in `stored`. On the owner's Pi, `blocks` stays false until a trial
  on the real pedal, which needs the owner's yes.
  Each `only_check` reads several slots from the pedal, and was not timed on a real one. So ask only for presets with other
  blocks, one at a time, and stop once the list is closed or Send is tapped.
  If it answers `wait`, that holds for all presets that need building: say it once above the list, and stop checking.
  The server also refuses changed assignments and footswitches, knobs out of range, and names and tempos that it cannot keep.
  Firewalker's security review looks at the app once this is in, and before a release: tell that session the commit.
- Firewalker's session has built a version number at `/api`, and a `request` number in each command that comes back with
  `accepted` or `error`. It was not merged on January 1, 2027. An older server refuses a command with that number, so ask
  `/api` first, and leave it out after a 404. The app does not use either yet.
- Not moved with the start page: whether Continue and Offline can be tapped, and the version.

## Open points

- Can stored bytes be changed on a real pedal without a sound? The trial did not report on that.
- Should the app find a Pi with another name by itself? The server would have to announce itself in the network, which is a
  change there. Until then its name has to be typed once, and the app keeps it.
- If the app's 7 days end away from the Mac, it cannot be opened until it is installed again. A paid Apple membership would
  avoid that.
- The App Store may refuse the app also with the [native screens](#native-screens-for-the-app-store), as the Live page stays
  a web screen.
- May the app name Line 6 and its products in the store, and rely on files that people take from HX Edit? That is for a
  lawyer, before anything is submitted.
