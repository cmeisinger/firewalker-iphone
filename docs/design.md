# How the app looks, and why

A UI designer reviewed the app on January 1, 2027, for beauty and ease of use. The owner wanted the suggestions built.
These are the rules that came out of it.

## Colors and sizes

They are in `App/Look.swift`, and are those of Firewalker's web page in its default colors, so that both look alike.
Somebody who picks other colors there still gets these in the app.

- Gold is for the one main button of a page, for links, and for the preset that plays.
- Red words are for what deletes. Green is for what is connected or done.
- Cards have corners of 16 points, and buttons and fields 12. Buttons are 52 high, also those that are not the main
  one: some change between both, and what is below must not move.
- On an iPad, a page with one column is in the middle. On its side, its title is at the left. The middle does not move
  with the keyboard, as a button would move from under a finger.

## Rules for the pages

- **Buttons do not move** when words above them change. So what can appear has its place from the start.
- **Live opens by itself,** once each time the app is opened, if the pedal is there, nothing is unsent and no note is
  urgent. Firewalker's web page waits for a tap there, so this is the app's own choice. Whoever did something on the
  start page stays there. `FIREWALKER_STAY` in `DEBUG` builds keeps it from happening, for tests.
- **Only one answer is the main one.** If a preset can replace another or go to an empty slot, the main one is the empty
  slot, as nothing is lost then. The designer had suggested that the answer that sends stands out, without saying which
  of these two.
- The list of presets has one column on an iPhone, so that long names fit, and a whole bank in a line on an iPad on its
  side.
- **The bar at the bottom** has the flame for the start page first, and More last. Between them are up to four pages,
  which people choose under **More, Lower bar**. At first these are Live, Presets, Tuner and Ideas, in that order. The
  owner asked for the bar on January 1, 2027, through Firewalker's session, and its web page has the same.

## On and off

Each block's button is gold for On and red for Off, whatever kind the block is: `Look.accent` and `Look.off`. The owner
asked for two colors on January 1, 2027, on all faces of the app, and Firewalker's web page has the same. The words
stay, as not everybody can tell the two apart. Kinds keep their colors on knobs and in the gear list. While a block is
moved, the others have no button.

## Offline

- **The same Live and list of presets.** What needs the pedal is not there, and the menu ends with "More with the pedal
  connected". Nothing sounds, so there is no Play view, and the preset that is open says **Open**, not **Playing**.
- **A strip at the top always says so,** in light blue `#7FB2F0`, which is for what is only on this phone: also the dot
  and the words "Changed here" and "Deleted here". Once the pedal is there, its button turns into "Go to pedal".
- Knobs that snapshots change have a lock, and the block says once why.
- Other pages say in one sentence what they need.

## The Live page

This is the designer's layout, as it was before the app was built. The sizes and the drawings show the idea, and the
code counts where they differ. Known differences:

- The bar has the flame and the pages that people chose. On an iPhone on its side it is 72 wide.
- On an iPhone on its side, the previous and next preset are in a row below the snapshots. Beside them, a tap a little
  too far would load another preset.
- On an iPad too, **Play** and **Edit** are in a switch at the top. In Play, the snapshots are 2 x 2.
- Offline there is no Play, as nothing sounds.

Rules for all three: Live has two views, **Play** and **Edit**, in a switch at the top; the last one used stays. Play
has nothing that can lose work. Snapshot, preset and block color never carry meaning alone: names are always there. A
tap shows at once as pressed and becomes solid only when the pedal confirms. A lost connection dims everything and says
so where the preset name is. *Choice:* two views, not the web's three looks. Pedalboard's idea, pedal with its own
footswitch, becomes the block card of Edit.

### iPhone upright

Play, from the top: slot and name (34 bold, up to 2 lines, tap opens presets); four snapshots in 2 x 2, each at least
120 high, name at 24 bold with S1 at 15 above it; then previous and next preset, 72 high, with their names; tempo as a
small "120, tap" button at top right. The space that stays free goes to the snapshots. Edit: snapshots shrink to one row
of 56; blocks are a list in signal order, 72 high, with photo 48, name 19, and a 64 x 48 switch at the right; a tap
opens the knobs as a sheet of half height. Undo, A/B, Save sit just above the bar.

    +--------------------------+     +--------------------------+
    | [Play|Edit]     120 tap  |     | [Play|Edit]     120 tap  |
    | 01A · Edited             |     | 01A  Glass Morning     > |
    | Glass Morning            |     | [S1 ][ S2 ][ S3 ][ S4 ]  |
    | +----------+ +---------+ |     | [img] Dyna Comp    (ON ) |
    | | S1       | | S2      | |     | [img] Tube Screamer(off) |
    | | VERSE    | | Chorus  | |     | [img] Bassman      (ON ) |
    | +----------+ +---------+ |     | [img] Deluxe cab   (ON ) |
    | | S3       | | S4      | |     | [img] CE-1         (off) |
    | | Solo     | | Dry     | |     |  + Add a block           |
    | +----------+ +---------+ |     | [undo][A/B][   Save   ]  |
    | [< Bypassed][Next: Lead>]|     |                          |
    | Live Presets Tuner  More |     | Live Presets Tuner  More |
    +--------------------------+     +--------------------------+

### iPhone on its side

For a phone on a music stand. No scrolling in Play: name in one line (28), four snapshots in one row that take all the
height left (at least 150), previous and next as 64 wide columns at both edges. The bar becomes a 64 wide column of
icons at the right. Edit: blocks in one row of cards, 120 wide, with the switch at the bottom of each card; knobs open
in a panel over the right half.

    +---------------------------------------------------+------+
    | 01A Glass Morning            120 tap  [Play|Edit] | Live |
    | +--+ +---------+ +---------+ +--------+ +---+ +--+| Pres |
    | |  | | S1      | | S2      | | S3     | |S4 | |  || Tune |
    | | <| | VERSE   | | Chorus  | | Solo   | |Dry| | >|| More |
    | +--+ +---------+ +---------+ +--------+ +---+ +--+|      |
    +---------------------------------------------------+------+

### iPad

No need to choose between playing and editing. On its side: presets at the left (300 wide, the list of presets in one
column); right of it name (44 bold), snapshots in one row 120 high, the signal path as block cards 148 wide that wrap to
a second line, and the chosen block's knobs below, two or three columns, always open. Upright: no preset column, name
opens it from the left; snapshots 2 x 2 at 140 high; then blocks; then knobs. A "Play" button hides everything except
name, snapshots and next/previous, for reading from two meters.

    +-----------+--------------------------------------------+
    | Presets   | 01A · Edited                 120 tap [Play]|
    | [find   ] | Glass Morning         [undo][A/B][ Save ]  |
    | 01A Glass | [ S1 VERSE ][ S2 Chorus ][ S3 Solo ][S4 Dry]|
    |   Playing | [Dyna ]>[TS808]>[Bass ]>[Cab  ]>[CE-1 ] +  |
    | 01B Lead  | [ ON  ] [ off ] [ ON  ] [ ON  ] [ off ]    |
    | 01C Clean |--------------------------------------------|
    | 01D Big   | Fender Bassman            Change  Move ... |
    |           | Drive ====---  Bass ===----  Mid ====---   |
    +-----------+--------------------------------------------+
    |       Live          Presets         Tuner        More  |
    +--------------------------------------------------------+

### Tuner

One tap from the bar on every device. Full screen, note at least 160 on iPhone, 280 on iPad; the needle fills the width;
the whole background edge turns green when in tune, and "a little low" / "a little high" stands in words. "Mute while
tuning" is one large switch at the bottom, with the warning to damp the strings beside it. Needle, Strobe, Like the
pedal go into a small menu. Closing returns to where the player was, with sound on.

    +--------------------------+
    | Done              Style v|
    |            E             |
    |        a little low      |
    | -----------|--||---------|
    | [ Mute while tuning  off]|
    +--------------------------+
