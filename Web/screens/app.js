/* What every page uses: small helpers, asking the server, what the app keeps, and movement.

   The phone app is all of the files here, put together by build.rs in the order of order.txt.
   The server sends the whole state of the pedal on every change, and the page is drawn from
   that. What somebody does is sent as a command, and shows once the pedal has done it.
   docs/style-code.md has the conventions. */
"use strict";

/** Longest gap between knob messages while a finger is moving, in milliseconds, as are all times here. */
const SEND_EVERY = 40;
/** So much silence means that the server is gone. */
const SILENCE = 10000;
/** After this long it is said. The server is heard every second, or when something changes. */
const QUIET = 2000;
/** How long after letting go a knob ignores news about itself, which may
 *  still describe where it was mid-drag. */
const SETTLE = 400;

/** How far a finger goes, in pixels, before it turns a knob. Less may be the start of scrolling. */
const TURNS_FROM = 8;
/** After this long, a finger on a knob was not scrolling, also if the phone takes it away. */
const MEANT = 500;

/** How far a finger goes from one end of a knob to the other, in pixels. */
const KNOB_TURN = 240;

/** What each category of block is called on screen. */
const KINDS = {
  dynamics: "Dynamics", drive: "Drive", amp: "Amp", preamp: "Preamp", cab: "Cab", eq: "EQ",
  modulation: "Mod", delay: "Delay", reverb: "Reverb", wah: "Wah", pitch: "Pitch", filter: "Filter",
  ir: "IR", volume: "Volume", send: "Send", looper: "Looper", other: "Other",
};

let presets = [];
let state = null;
const open = new Set(); // ids of the blocks whose controls are showing
let openIn = null; // the preset those are in: another one starts all closed
let pieces = new Map(); // preset load, block id and name -> card
let piecesIn = null; // the preset they are for
let awaited = null; // finds a block just added, to open it once it is there
let look = "cards"; // how the Live page looks: "cards", "board" or "stage"
let picked = null; // the block on the board whose knobs show
let isEditing = false; // the cards are showing instead of the stage
let moving = null; // the block that is being given another place, and the preset load it is in

/* ---------- Helpers ---------- */

const $ = (id) => document.getElementById(id);
const clamp = (v, low, high) => Math.min(high, Math.max(low, v));
const plural = (count, thing) => `${count} ${thing}${count === 1 ? "" : "s"}`;
const when = (seconds) =>
  new Date(seconds * 1000).toLocaleString([], { dateStyle: "medium", timeStyle: "short" });

/** Make an element, with these properties and children. */
function element(tag, properties = {}, ...children) {
  const node = Object.assign(document.createElement(tag), properties);
  node.append(...children);
  return node;
}

/** Write something only when it changes, for anyone having it read out. */
function write(id, words) {
  if ($(id).textContent !== words) $(id).textContent = words;
}

/** Things by what `key` says of them, in the order they come. Map.groupBy needs a newer iPad than some have. */
function groupBy(things, key) {
  const groups = new Map();
  for (const thing of things) groups.set(key(thing), [...(groups.get(key(thing)) ?? []), thing]);
  return groups;
}

// Without it the server does not read the pedal. No other website can send it.
const OWN_MARK = { headers: { "X-Firewalker": "1" } };

/** What the server has at this address. `null` if it has nothing, or cannot be reached. */
async function ask(address) {
  try {
    const response = await fetch(address, OWN_MARK);
    return response.ok ? await response.json() : null;
  } catch {
    return null;
  }
}

/** Keep a choice on this phone. Private browsing can refuse, and then it lasts until the app is closed. */
function remember(key, value) {
  try { localStorage.setItem(key, value); } catch { /* as above */ }
}

/** What was kept, or `null`. */
function recall(key) {
  try { return localStorage.getItem(key); } catch { return null; }
}

/* ---------- Movement ---------- */

/* Most of it is in app.css. This is for what only the app knows: which way, and how tall. */

/** As --smooth and --settle in app.css. */
const GLIDE = { duration: 260, easing: "cubic-bezier(.2, .8, .2, 1)" };

/** The phone's own setting for less movement. It comes before the app's. */
const lessMovement = matchMedia("(prefers-reduced-motion: reduce)");
const isCalm = () => lessMovement.matches || document.documentElement.dataset.movement === "off";

/** Switch transitions on or off, as far as the phone allows. */
function useMovement(wanted) {
  document.documentElement.dataset.movement = wanted ? "on" : "off";
  $("movement").ariaChecked = String(!isCalm());
  $("movement").disabled = lessMovement.matches;
  $("movement-state").textContent = isCalm() ? "Off" : "On";
  $("movement-summary").textContent = lessMovement.matches
    ? "Your phone is set to reduce motion." : "Pages, cards and questions glide into place.";
}
const wantsMovement = () => recall("transitions") !== "no";
$("movement").onclick = () => {
  const wanted = isCalm();
  useMovement(wanted);
  remember("transitions", wanted ? "yes" : "no");
};
lessMovement.onchange = () => useMovement(wantsMovement());
useMovement(wantsMovement());

/** Bring in what has just been drawn, from the right if it is further `on` and else from the left. */
function slideIn(ids, on) {
  if (isCalm()) return;
  for (const id of ids) $(id).animate({ opacity: [0, 1], translate: [`${on ? 28 : -28}px 0`, "0 0"] }, GLIDE);
}

/** Do something that changes how tall a card is, and let it grow or shrink to that. */
function resize(node, work) {
  const before = node.offsetHeight;
  work();
  if (isCalm()) return;
  const heights = [`${before}px`, `${node.offsetHeight}px`];
  node.animate({ height: heights, overflow: ["clip", "clip"] }, GLIDE);
}

/** Do something that changes the whole page, and fade from the old to the new where the browser can. */
function blend(work) {
  if (isCalm() || !document.startViewTransition) work();
  // It gives up the fade, not the work, if the app is not in sight.
  else document.startViewTransition(work).ready.catch(() => {});
}
/* Keeping the screen on, the live connection to the server, and what the start page says about it. */

/* ---------- The screen ---------- */

let awake = null; // what keeps the screen on, while it does
let isAsking = false;
const wantsAwake = () => recall("stay-awake") !== "no";

const PLAYED_ON = ["sound", "tracks", "tuner"]; // the pages for both hands on the guitar

/** Keep the screen on while somebody plays: on one of those pages, with the pedal there. Also while songs or
 *  offline changes go to the server, as a phone that sleeps stops that. */
async function keepAwake() {
  // Offline changes are sent from the start page.
  const isBusy = () => isSending || (started && (PLAYED_ON.includes(pageNow()) || isAdding));
  const isWanted = () => wantsAwake() && isBusy() && isConnected() && !offline && !document.hidden;
  if (!isWanted()) {
    awake?.release();
    awake = null;
    return;
  }
  // Phones only have this on an encrypted connection. They let go of it whenever the app is out of sight.
  if (!navigator.wakeLock || isAsking || (awake && !awake.released)) return;
  isAsking = true;
  try {
    awake = await navigator.wakeLock.request("screen");
  } catch { /* such as with a low battery. The next news from the pedal tries again. */ }
  isAsking = false;
  if (!isWanted()) keepAwake();
}

/** Show whether the screen stays on. */
function drawAwake() {
  const isOn = Boolean(navigator.wakeLock) && wantsAwake();
  $("stay-awake").ariaChecked = String(isOn);
  $("stay-awake").disabled = !navigator.wakeLock;
  $("awake-state").textContent = isOn ? "On" : "Off";
  $("awake-summary").textContent = navigator.wakeLock
    ? "While the Live page, the tracks or the tuner are open and the pedal is connected."
    : "Only works at an address that starts with https.";
}
$("stay-awake").onclick = () => {
  remember("stay-awake", wantsAwake() ? "no" : "yes");
  drawAwake();
};
drawAwake();

/* ---------- Connection ---------- */

let socket = null;
let lastHeard = 0;
let retry = 0;
let retryTimer = 0;

/** Open the live connection, in place of the one there was. */
function connect() {
  clearTimeout(retryTimer);
  if (socket) {
    socket.onclose = socket.onmessage = socket.onopen = null;
    socket.close();
    forgetAnswers();
  }
  const scheme = location.protocol === "https:" ? "wss" : "ws";
  socket = new WebSocket(`${scheme}://${location.host}/live`);
  lastHeard = Date.now();
  // The server may have been away, for an update or a restart.
  socket.onopen = () => {
    checkBuild();
    showUptime();
    askForDamage();
    askWhetherTaken();
    if (!placeholder) loadPlaceholder(); // the server was away when the page was opened
  };
  socket.onmessage = (event) => {
    lastHeard = Date.now();
    if (isLate()) drawConnection(); // first, as what follows may send something
    receive(JSON.parse(event.data));
  };
  socket.onclose = () => {
    forgetAnswers();
    setOnline(false);
    // A refusal looks the same as being out of reach, so ask which it was.
    // Without Line 6's files, the server has a page that asks for them in place of the app, and none of this.
    fetch("/models").then(({ status }) => ({ 401: askPasscode, 404: refresh })[status]?.(), () => {});
    retryTimer = setTimeout(connect, Math.min(500 * 2 ** retry++, 5000));
  };
}

/** A phone that just woke up needs a moment. Longer than this is a lost connection. */
const PATIENCE = 3000;
// The last of each from the server.
const heard = { presets: null, favorites: null, notes: null, setlists: null, tracks: null, player: null,
  ideas: null, recorder: null, state: null };
let isOnline = false;
let lostTimer = 0;
const WAY_BACK_LASTS = 15 * 60 * 1000;
let wayBack = recallWayBack(); // what to do if the phone loses the app while the Pi changes its Wi-Fi

/** Keep that, also if somebody loads the app again meanwhile. */
function keepWayBack(words) {
  wayBack = words;
  remember("way-back", words ? JSON.stringify({ words, since: Date.now() }) : "");
}
/** What was kept, unless it is so old that it is about another time. */
function recallWayBack() {
  const kept = recall("way-back");
  if (!kept) return null;
  try {
    const { words, since } = JSON.parse(kept);
    return Math.abs(Date.now() - since) < WAY_BACK_LASTS ? words : null;
  } catch {
    return null; // whatever stands there must not keep the app from starting
  }
}

/** Note whether the server is there. A short absence is not worth interrupting anyone for. */
function setOnline(online) {
  if (online && !isOnline) keepWayBack(null);
  isOnline = online;
  if (online) stopWaiting();
  else if (!lostTimer) {
    lostTimer = setTimeout(() => {
      stopWaiting();
      if (!document.hidden) checkConnection();
    }, PATIENCE);
  }
  drawConnection();
}

/** The server is back, or has been given up on. */
function stopWaiting() {
  clearTimeout(lostTimer);
  lostTimer = 0;
}

const isConnected = () => isOnline && !heard.state.problem;

/** Nothing on the other pages is true any more once the pedal is gone. */
function checkConnection() {
  if (!started || offline || isConnected()) return;
  // Somebody who had the pedal let go of wants the start page.
  left = isOnline && heard.state.released ? null : placeNow();
  toStart();
}

/** Whether the page says that the server is not heard. What is sent now could be carried out much later. */
const isLate = () => !$("link").hidden;

/** Show whether what is on screen is live, out of date, or a placeholder. */
function drawConnection() {
  const isQuiet = Date.now() - lastHeard > QUIET;
  $("link").hidden = (isOnline && !isQuiet) || !started || Boolean(offline); // the start page says so itself
  write("link", isOnline ? "Waiting for the server…" : "Reconnecting to the server…");
  holdPage();
  $("offline").hidden = !offline;
  write("offline-text", offlineInWords());
  drawStart();
  keepAwake();
  tune();
}

/* ---------- Start page ---------- */

let started = false; // each time the app is opened, the pedal comes first

/** The start page: is the pedal there? */
function drawStart() {
  if (started) return;
  const ready = isConnected();
  $("start").dataset.usb = ready ? "ready" : isOnline && heard.state.released ? "released" : "waiting";
  $("proceed").disabled = !ready;
  // Always there, so that the buttons below stay where a finger is about to land.
  $("switch-usb").disabled = !isOnline;
  write("switch-usb", ready ? "Disconnect" : "Reconnect");
  write("usb", connectionInWords(heard.state));
  drawOpenSending();
}

/** What the start page says, from what the pedal last said, if anything. */
function connectionInWords(pedal) {
  if (!isOnline && wayBack) return wayBack;
  if (!isOnline) return pedal ? "Lost the server. Reconnecting…" : "Connecting to the server…";
  if (pedal.problem) return pedal.problem;
  return pedal.simulated ? "Simulated pedal. No USB needed." : `Connected to the ${pedal.device}.`;
}

/** Such as `3 days, 4 hours`: the two largest units that say something. */
function lengthInWords(seconds) {
  const minutes = Math.floor(seconds / 60);
  const hours = Math.floor(minutes / 60);
  const parts = [["day", Math.floor(hours / 24)], ["hour", hours % 24], ["minute", minutes % 60]];
  const first = parts.findIndex(([, count]) => count > 0);
  if (first < 0) return "less than a minute";
  return parts.slice(first, first + 2).filter(([, count]) => count > 0)
    .map(([unit, count]) => `${count} ${unit}${count === 1 ? "" : "s"}`).join(", ");
}

/** Say on the start page how long the computer with the pedal has been on, if it knows. */
async function showUptime() {
  const seconds = await ask("/uptime");
  $("uptime").hidden = seconds === null;
  if (seconds !== null) write("uptime", `System up for ${lengthInWords(seconds)}`);
}

/** Leave the start page for the one the address names. */
function toApp() {
  started = true;
  place = left = null;
  $("start").hidden = true;
  $("app").hidden = $("bottom-bar").hidden = false;
  drawConnection();
  showPage();
}
$("proceed").onclick = toApp;
$("switch-usb").onclick = () => send({ type: "set_connected", connected: !isConnected() });

/** Back to the start page, with nothing left open or half done. */
function toStart() {
  started = false;
  shownPage = null;
  stopCarrying();
  showMenu(false);
  for (const dialog of document.querySelectorAll("dialog[open]")) dialog.close();
  $("app").hidden = $("bottom-bar").hidden = true;
  $("start").hidden = Boolean($("sign-in"));
  drawConnection();
  showUptime();
  scrollTo(0, 0);
}
/* A new version of the app, the passcode, and news from the server and commands to it. */

let build = null; // what the server ran when this page was loaded
let left = null; // where the app was when the connection was lost
let refreshTimer = 0;

/** How long after leaving it somebody still wants to be back in the same place, in milliseconds. */
const STILL_THERE = 60_000;

/** Where somebody is, to bring them back there. */
const placeNow = () => ({
  page: pageNow(), scrolled: scrollY, at: Date.now(), cards: [...open], openIn, isEditing,
});

/** Load the app again if the server has another version now, as the old one may not fit it. */
async function checkBuild() {
  const now = await fetch("/build").then((response) => (response.ok ? response.text() : null), () => null);
  if (!now) return;
  build ??= now;
  write("build", build);
  if (now !== build) refresh();
}

/** Whether loading the app again would take something out of somebody's hands. */
// An unanswered question about offline changes is asked again, and then sends to the server that there is now.
const isAtWork = () => Boolean(offline || carried || saving || looking || isAdding || pageNow() === "remote"
  || document.querySelector("dialog[open]:not(#ask-sending), .slider.moving, input:focus"));

/** Load the app again, as soon as nobody minds, and remember where it was. */
function refresh() {
  clearTimeout(refreshTimer);
  if (isAtWork()) {
    refreshTimer = setTimeout(refresh, 1000);
    return;
  }
  const place = started ? placeNow() : left;
  try { sessionStorage.setItem("place", JSON.stringify(place)); } catch { /* then it begins at the start */ }
  location.reload();
}

/** Where the app was before it loaded itself again. It is only told once, so that nothing can go round in circles. */
function takePlace() {
  try {
    const place = JSON.parse(sessionStorage.getItem("place"));
    sessionStorage.removeItem("place");
    return place;
  } catch {
    return null;
  }
}
let place = takePlace();

/** Go back there once the pedal is, too, or to where the app was before a short loss of the connection. */
function goBack() {
  const isUpdated = Boolean(place);
  if (!(place ?? left) || offline || !isConnected()) return;
  const { page, scrolled, at, cards, openIn: preset, isEditing: wasEditing } = place ?? left;
  place = left = null;
  if (started || Date.now() - at > STILL_THERE) {
    drawStart(); // it stays there, and may have something to ask
    return;
  }
  history.replaceState(null, "", `#${page}`);
  if (preset === state.preset) for (const id of cards) open.add(id);
  isEditing = wasEditing;
  draw();
  toApp();
  scrollTo(0, scrolled);
  // A finger may be on its way to a button of the start page.
  document.body.inert = true;
  setTimeout(() => { document.body.inert = false; }, 500);
  if (isUpdated) say("The app was updated.", true);
}
checkBuild();

/** Show a form for the passcode where the start page was. */
function askPasscode() {
  if ($("sign-in") || offline) return;
  const input = element("input", {
    inputMode: "numeric", autocomplete: "off", maxLength: 20, ariaLabel: "Passcode",
  });
  const problem = element("p", { role: "status" });
  const button = element("button", { textContent: "Connect" });
  const form = element("form", { id: "sign-in", className: "sign-in" },
    element("h1", { textContent: "Passcode" }),
    element("p", { textContent: "It is in the file passcode.txt on the server." }),
    input, button, problem);
  form.onsubmit = async (event) => {
    event.preventDefault();
    button.disabled = true;
    try {
      const response = await fetch("/passcode", { method: "POST", body: input.value });
      if (response.ok) {
        form.remove();
        retry = 0;
        connect();
        loadModels();
        loadPhotos();
        loadPlaceholder();
        return;
      }
      problem.textContent = "That is not the passcode.";
      input.select();
    } catch {
      problem.textContent = "The server did not answer. Try again.";
    }
    button.disabled = false;
  };
  document.body.append(form);
  toStart(); // with this in its place
}

/**
 * Whether nothing can be sent for now, as the server is silent, and say so. What was asked before may still be
 * answered. So whoever notes what it waits for asks this first, and leaves those notes alone.
 */
function isHeld() {
  if (offline || socket?.readyState !== WebSocket.OPEN || !isLate()) return false;
  say("The server is not answering right now, so this was not done. Try again.");
  placeMessage();
  return true;
}

/** What is still wanted if the server only hears it later. */
const LATE_IS_FINE = ["stop_recording", "pause_track"];

/**
 * Pass a command on to the pedal, or to the pretend one while offline. Says whether it could, also to people.
 * `again` brings the question back that somebody typed it in, if it is refused or cannot be sent.
 */
function send(command, again = null) {
  const isLookup = command.type.startsWith("read_"); // for what the app only looks up
  if (!isLookup && !LATE_IS_FINE.includes(command.type) && isHeld()) {
    if (state) draw();
    again?.();
    placeMessage(); // on top of the question
    return false;
  }
  named = again;
  if (offline) return pretend(command);
  if (socket?.readyState === WebSocket.OPEN) {
    if (command.discard && state.edited && state.backups) {
      dropping = { epoch: state.epoch, count: state.backups.dropped };
    }
    socket.send(JSON.stringify(command));
    return true;
  }
  forgetAnswers();
  if (state) draw();
  if (!isLookup) say("There is no connection right now, so nothing was changed. Try again.");
  nameAgain();
  placeMessage(); // on top of the question
  return false;
}

/** Stop waiting for what the server has not answered: with another connection, it never will. */
function forgetAnswers() {
  saving = bringing = leaving = false;
  noted = null;
  goOn = savedAs = dropping = null;
  stepping = awaited = toShow = requested = toPlay = steps = swapping = wantedVersion = surprise = null;
  newList = null;
  // The pedal may have been asked before the line was lost, so the song can still come.
  if (songNext) songNext.isUnsure = true;
}

/** Send an edit to the preset that is on screen now. */
function edit(command) {
  send({ ...command, epoch: state.epoch });
}

setInterval(() => {
  const silence = document.hidden ? 0 : Date.now() - lastHeard;
  if (silence > SILENCE) {
    setOnline(false);
    connect();
  } else if ($("link").hidden === (silence > QUIET)) drawConnection();
}, 500);

// iOS suspends the page when the phone locks, and the socket rarely survives.
document.addEventListener("visibilitychange", () => {
  keepAwake();
  tune();
  const isDead = socket?.readyState !== WebSocket.OPEN || Date.now() - lastHeard > SILENCE;
  if (!document.hidden && isDead) {
    retry = 0;
    stopWaiting(); // the time asleep does not count
    setOnline(false);
    connect();
  } else if (!document.hidden) {
    lastHeard = Date.now(); // nor does it here, and the server gets a moment to be heard again
  }
});

/** Take in what the server says. While offline it is only kept for later. */
function receive(message) {
  if (message.type === "tick") keepAwake(); // in case the phone refused before
  if (message.type in heard) heard[message.type] = message;
  if (message.type === "state") {
    retry = 0;
    $("sign-in")?.remove();
    $("start").hidden = started;
    setOnline(true);
    checkConnection();
  }
  if (!offline) show(message);
  if (message.type === "state") followBackups(message.backups?.latest);
  if (message.type === "state") goBack();
}

/** Draw what a message brings, from the server or the pretend pedal. */
function show(message) {
  switch (message.type) {
    case "presets":
      presets = message.presets;
      named = null;
      if (state) {
        drawName();
        drawStage();
        if ($("save-as").open) fillSaveAs();
        drawTracks(); // some say which preset they are for
        drawSetlists();
      }
      if (onPresets()) drawPresetList();
      break;
    case "favorites":
      favorites = new Set(message.presets);
      if (state) drawStage();
      if (onPresets()) drawPresetList();
      break;
    case "notes":
      notes = message.notes;
      named = null; // it was taken, so no later problem is about it
      if (state) drawNote();
      break;
    case "kept_blocks":
      takeKept(message.blocks);
      break;
    case "setlists":
      takeSetlists(message.setlists);
      break;
    case "tracks":
      tracks = message;
      drawTracks();
      break;
    case "player":
      player = { ...message, since: performance.now() };
      drawTracks();
      drawIdeas();
      break;
    case "ideas":
      ({ ideas } = message);
      drawTracks(); // the Live page names the one that is on
      drawIdeas();
      break;
    case "recorder":
      takeRecorder(message);
      break;
    case "state": {
      const wasNumbered = isNumbered();
      state = message;
      draw();
      askAfterAll();
      goOnStepping();
      playAwaited();
      arriveAtSong();
      if (isNumbered() !== wasNumbered) {
        if (onPresets()) drawPresetList();
        drawSetlists();
      }
      break;
    }
    case "error":
      saving = false;
      goOn = stepping = savedAs = wantedVersion = dropping = waitingFor = surprise = null;
      bringing = leaving = false;
      noted = null;
      awaited = toShow = toPlay = askedAt = steps = songNext = newList = null;
      write("add-song-status", "");
      if (carried?.dropped) stopCarrying();
      nameAgain();
      say(swapping ? notSwapped(message.message) : message.message);
      if (state) draw(); // put back anything shown ahead of the pedal
      break;
  }
}
/* Browsing without the pedal, with a copy of its presets that takes changes. edits.js keeps them, where it can. */

// Both are fetched at the start, as the server may be gone when they are needed.
let placeholder = null;
let isFetching = false; // the placeholder, so that it is not done twice
let own = null; // the presets of the newest backup, if there is one
let latestBackup; // when the server last said the newest one was made
let offline = null; // the pretend pedal, while there is one

/** Fetch all that is needed offline, with its pictures. */
async function loadPlaceholder() {
  if (isFetching) return;
  isFetching = true;
  placeholder = await ask("/placeholder");
  isFetching = false;
  if (!placeholder) return;
  await Promise.all([loadOwn(), loadNewBlocks()]);
  if (!own) loadPictures(placeholder);
  $("go-offline").disabled = false;
}

/** Fetch the presets of the newest backup. Without an answer, those from before are still the last known. */
async function loadOwn() {
  own = await ask("/own-presets") ?? own;
  if (own) {
    loadPictures(own);
    addFingerprints();
    forgetSent();
  }
  tellOffline();
}

/** Say on the start page what Offline has. */
function tellOffline() {
  write("offline-shows", own
    ? `Offline shows your presets as they were backed up on ${dayOf(own.taken)}.${editedInWords()}`
    : "Offline shows placeholder presets, to look around without the pedal.");
  drawOpenSending();
}

/** Fetch them again if there is a newer backup. */
function followBackups(latest = null) {
  if (latest && latestBackup !== undefined && latest !== latestBackup) loadOwn();
  latestBackup = latest;
}

/** Such as `Dec 28, 2026`. */
const dayOf = (seconds) => new Date(seconds * 1000).toLocaleDateString([], { dateStyle: "medium" });

/** Fetch the pictures of all their blocks, for when the server is gone. */
function loadPictures({ stored }) {
  const files = stored.flatMap((p) => p.blocks).flatMap(({ picture, drawing }) => [picture, drawing]);
  for (const file of new Set(files.filter(Boolean))) new Image().src = addressOf(file);
}

/** Show another pedal, or the same one after another. */
function swap(...messages) {
  openIn = awaited = null;
  for (const message of messages) show(message);
}

$("go-offline").onclick = () => {
  // What is changed now would count as sent, though the pedal gets what was there before.
  if (isSending) {
    $("sending").showModal();
    return;
  }
  const { stored, presets: listed } = own ?? placeholder;
  offline = { stored: structuredClone(stored), epoch: 0, isOwn: Boolean(own), from: own?.taken };
  if (keepsEdits()) bringEdits();
  else play(0);
  const { starred, noted: written } = ownMarks(listed);
  const now = listed.map((entry) => (keepsEdits() && entry.index in kept.slots ? entryNow(entry) : entry));
  swap({ type: "presets", presets: now }, { type: "favorites", presets: starred },
    { type: "notes", notes: written }, offlineState());
  drawTracks();
  drawIdeas();
  toApp();
  if (!keepsEdits()) tellHidden();
};

/** The stars and notes of the listed presets, as far as each is still in the slot that it was backed up from. */
function ownMarks(listed) {
  if (!offline.isOwn) return { starred: [], noted: {} };
  const now = heard.presets?.presets ?? [];
  const isThere = (index) => !now[index] || now[index].name === listed[index]?.name;
  const written = Object.entries(heard.notes?.notes ?? {}).filter(([index]) => isThere(Number(index)));
  return { starred: (heard.favorites?.presets ?? []).filter(isThere), noted: Object.fromEntries(written) };
}

/** What the bar says about the presets offline. */
function offlineInWords() {
  if (keepsEdits() && takesEdits && isConnected() && pendingEdits().length) {
    return "Offline. Your pedal is here, but not your changes.";
  }
  if (keepsEdits()) return "Offline. Changes are not on your pedal.";
  if (isConnected()) return offline?.isOwn ? "Offline copy. Pedal connected." : "Offline. Your pedal is connected.";
  if (offline?.isOwn) return `Offline: your copy from ${dayOf(offline.from)}`;
  return keeper ? "Offline: placeholder presets. Changes are not kept." : "Offline: placeholder presets";
}

// The page leaves as much room as the bar takes, which depends on the phone's letters.
new ResizeObserver(() => {
  const height = $("offline").offsetHeight;
  if (height) document.body.style.setProperty("--offline-bar", `${height}px`);
}).observe($("offline"));

/** Go back to choose between the pedal and the placeholder. */
$("leave-offline").onclick = $("to-start").onclick = () => {
  soundFirst();
  if (!offline) {
    toStart();
    return;
  }
  keepNow();
  offline = null;
  hasAskedToSend = false;
  forgetSent();
  tellOffline();
  toStart();
  state = null;
  presets = [];
  swap(...Object.values(heard).filter(Boolean));
};

/** Load one of the pretend pedal's presets. */
function play(preset) {
  const playing = structuredClone(offline.stored[preset]);
  // Counts down, so that it is never mistaken for one the server counted.
  Object.assign(offline, {
    preset, playing, snapshot: playing.snapshot ?? 0, edited: false, epoch: offline.epoch - 1,
    before: [], after: [], turned: null,
    aside: null, replaced: [],
  });
}

/** One of the pretend pedal's presets, as the server would describe it. */
function describe(preset, snapshot) {
  const { tempo, snapshots, assignments, footswitches, blocks } = preset;
  const { enabled } = snapshots[snapshot];
  const isUsed = ({ number }) => assignments
    .some(({ controller }) => controller.kind === "footswitch" && controller.number === number);
  return {
    tempo, fork: forkIn(preset), snapshot, assignments, snapshots: snapshots.map((s) => s.name),
    footswitches: footswitches.filter(isUsed), blocks: blocks.map((block, i) => ({ ...block, enabled: enabled[i] })),
  };
}

/** Whether the pretend preset that is playing is not as it is stored. */
function isChangedOffline() {
  const both = [offline.playing, offline.stored[offline.preset]];
  // What an app kept can have its parts in another order.
  if (keepsEdits()) return !isSamePreset(...both);
  const [playing, stored] = both.map((p) => JSON.stringify(p));
  return playing !== stored;
}

/** The saved version offline, with what is different in the snapshots that do not play now. */
function savedOffline() {
  const { playing, stored, preset, snapshot } = offline;
  const saved = stored[preset];
  const ids = (blocks) => blocks.map((b) => `${b.id} ${b.name}`).join();
  const isAlike = ids(playing.blocks) === ids(saved.blocks);
  const elsewhere = playing.snapshots.flatMap(({ enabled }, index) => {
    if (index === snapshot || !isAlike) return [];
    const switched = playing.blocks.flatMap(({ id, part_of: owner }, i) =>
      (owner === null && enabled[i] !== saved.snapshots[index].enabled[i] ? [[id, enabled[i]]] : []));
    return switched.length ? [{ snapshot: index, switched, has_more: false }] : [];
  });
  return { ...describe(saved, snapshot), elsewhere };
}

/** The pretend pedal, as the server would describe it. */
function offlineState() {
  const { playing, preset, snapshot, edited, epoch } = offline;
  return {
    ...placeholder.state, type: "state", preset, edited, epoch, ...describe(playing, snapshot),
    spots: freePlaces(playing),
    comparing: Boolean(offline.aside), can_undo: offline.before.length > 0, can_redo: offline.after.length > 0,
  };
}

/** What the list says of a slot, with what it holds now. */
function entryNow(entry) {
  const { name, blocks, is_damaged } = offline.stored[entry.index];
  return { ...entry, name, unused: name.trim() === "New Preset" && !blocks.length && !is_damaged };
}

/** List what the slots hold now. */
const listOffline = () => show({ type: "presets", presets: presets.map(entryNow) });

/** What the pedal does for each command, done to the copy. */
const PRETEND = {
  set_favorite({ index, starred }) {
    const others = [...favorites].filter((other) => other !== index);
    show({ type: "favorites", presets: starred ? [...others, index] : others });
  },
  set_note({ index, note }) {
    const { [index]: _, ...others } = notes;
    show({ type: "notes", notes: note ? { ...others, [index]: note } : others });
  },
  rename({ name }) {
    for (const version of [offline.stored[offline.preset], offline.playing, offline.aside]) {
      if (version) version.name = name;
    }
    listOffline();
  },
  rename_snapshot({ index, name }) {
    offline.playing.snapshots[index].name = name;
    offline.edited = true;
  },
  copy_snapshot({ from, to }) {
    const { snapshots } = offline.playing;
    snapshots[to].enabled = [...snapshots[from].enabled];
    offline.edited = true;
  },
  delete_preset({ index }) {
    // What an empty slot has is only known from another one.
    const blank = presets.find(isNew);
    if (!blank) return say("Nothing was deleted. Offline, this needs another slot that is empty.");
    offline.stored[index] = structuredClone(offline.stored[blank.index]);
    noteOrigin(index);
    listOffline();
    if (index === offline.preset) play(index);
  },
  move_preset(going) {
    const places = presets.map((p) => p.index);
    const before = [...offline.stored];
    for (const index of places) offline.stored[nowIn(going, index)] = before[index];
    const starred = [...favorites].map((index) => nowIn(going, index));
    listOffline();
    show({ type: "favorites", presets: starred });
    show({ type: "notes", notes: Object.fromEntries(
      Object.entries(notes).map(([index, note]) => [nowIn(going, Number(index)), note]),
    ) });
    const playing = nowIn(going, offline.preset);
    if (playing !== offline.preset) play(playing);
  },
  copy_preset({ from, to }) {
    offline.stored[to] = structuredClone(offline.stored[from]);
    noteOrigin(to, from);
    listOffline();
  },
  put_back({ index }) {
    offline.stored[index] = structuredClone(offline.bases[index].base);
    noteOrigin(index);
    listOffline();
    if (index === offline.preset) play(index);
  },
  compare({ saved }) {
    const { name } = offline.playing;
    const next = saved ? structuredClone(offline.stored[offline.preset]) : offline.aside;
    offline.aside = saved ? offline.playing : null;
    offline.playing = Object.assign(next, { name });
    offline.epoch--;
  },
  undo() { stepOffline(offline.before, offline.after); },
  redo() { stepOffline(offline.after, offline.before); },
  select_preset({ index }) {
    play(index);
    if (offline.playing.is_damaged) say("This preset looks empty here, as its copy in the backup cannot be read.");
  },
  select_snapshot({ index }) { offline.snapshot = index; },
  save_as({ to, name }) {
    const { snapshot } = offline;
    offline.stored[to] = structuredClone({ ...offline.playing, name });
    noteOrigin(to, offline.preset);
    listOffline();
    play(to);
    offline.snapshot = snapshot;
  },
  save() {
    offline.stored[offline.preset] = structuredClone(offline.playing);
    offline.edited = false;
    listOffline();
  },
  set_tempo({ bpm }) {
    offline.playing.tempo = bpm;
    offline.edited = true;
  },
  set_enabled({ block, enabled }) {
    const switches = offline.playing.snapshots[offline.snapshot].enabled;
    offline.playing.blocks.forEach((b, i) => { if (isPartOf(b, block)) switches[i] = enabled; });
    offline.edited = true;
  },
  set_param({ block, param, value }) {
    const turned = offline.playing.blocks[placeOf(block)];
    const knob = turned.params.find((p) => p.id === param);
    Object.assign(knob, { value, text: writtenHere(turned, knob, value) });
    offline.edited = true;
  },
  assign_switch({ block, number }) {
    assignOffline({ block, param: null, controller: number && { kind: "footswitch", number } }, "footswitch");
  },
  assign_midi({ block, cc }) {
    assignOffline({ block, param: null, controller: cc && { kind: "midi", number: cc } }, "midi");
  },
  assign_control({ block, param, controller }) {
    const moved = offline.playing.blocks[placeOf(block)];
    const knob = moved.params.find((p) => p.id === param);
    const before = offline.playing.assignments.find((a) => a.block === block && a.param === param);
    const travel = controller?.kind === "snapshots" ? null : before?.travel ?? { min: knob.min, max: knob.max };
    if (travel) writeEnds(travel, moved, knob);
    assignOffline({ block, param, controller, travel });
  },
  set_travel({ block, param, end, value }) {
    const { travel } = offline.playing.assignments.find((a) => a.block === block && a.param === param);
    Object.assign(travel, { [end]: value, [`${end}_text`]: null });
    const moved = offline.playing.blocks[placeOf(block)];
    writeEnds(travel, moved, moved.params.find((p) => p.id === param));
    offline.edited = true;
  },
  set_footswitch({ footswitch }) {
    offline.playing.footswitches[footswitch.number - 1] = footswitch;
    offline.edited = true;
  },
  move_block({ block, to }) {
    moveOffline(block, to);
    offline.edited = true;
    offline.epoch--;
  },
  remove_block({ block }) {
    takeOut((b) => isPartOf(b, block));
    offline.replaced = [];
    offline.edited = true;
  },
  add_block(command) {
    addOffline(command);
    offline.edited = true;
    offline.epoch--;
    tellOfPower();
  },
  change_block(command) {
    if (isBackAtFirst(command)) {
      const { snapshot } = offline;
      stepOffline(offline.before, offline.after);
      offline.snapshot = snapshot; // nobody asked for another one
      return;
    }
    changeOffline(command);
    offline.edited = true;
    offline.epoch--;
    tellOfPower();
  },
};

/** What does not change the sound that is playing, so it is not undone. */
const NO_CHANGE = ["set_favorite", "set_note", "rename", "delete_preset", "move_preset", "copy_preset", "put_back",
  "select_preset", "select_snapshot", "compare", "undo", "redo", "save", "save_as"];
/** Those that need the version with the changes to be the one that is playing. */
const FOR_EDITED = ["undo", "redo", "save", "save_as"];
/** What sends many values for one change, and for how long it is still the same one. */
const TURNED = ["set_param", "set_travel", "set_tempo"];
const SAME_CHANGE = 1000;

/** Keep the pretend preset as it is before a change, unless this is more of the last one. */
function keepOffline({ type, block, param, end, step }) {
  if (NO_CHANGE.includes(type)) {
    if (type === "save") offline.turned = null;
    return;
  }
  const what = step || TURNED.includes(type) ? [type, block, param, end].join() : null;
  // One amp after another, to hear which is best, may take a while.
  const isInTime = step || Date.now() - offline.turned?.at < SAME_CHANGE;
  const isMore = Boolean(what) && what === offline.turned?.what && isInTime;
  Object.assign(offline, { turned: { what, at: Date.now() }, isMore });
  if (isMore) return;
  offline.before.push(structuredClone({ playing: offline.playing, snapshot: offline.snapshot }));
  offline.after = [];
}

/** Go one change back or forth. A new name is stored at once, and is no part of this. */
function stepOffline(from, to) {
  const { playing, snapshot } = from.pop();
  to.push({ playing: offline.playing, snapshot: offline.snapshot });
  playing.name = offline.playing.name;
  Object.assign(offline, { playing, snapshot, epoch: offline.epoch - 1, turned: null });
  offline.edited = isChangedOffline();
}

/** Do what the pedal would, to the copy, and say whether that was possible. Nothing here reaches the server. */
function pretend(command) {
  const problem = whyNotHere(command);
  if (problem) {
    show({ type: "error", message: problem });
    return false;
  }
  if (offline.aside && (FOR_EDITED.includes(command.type) || !NO_CHANGE.includes(command.type))) {
    show({ type: "error", message: "This is the saved version. Go back to your changes first." });
    return false;
  }
  const playedBefore = offline.preset;
  keepOffline(command);
  PRETEND[command.type](command);
  // What was changed back is no change.
  if (!NO_CHANGE.includes(command.type)) offline.edited &&= isChangedOffline();
  if (keepsEdits()) keepEdits(command, playedBefore);
  show(offlineState());
  return true;
}

/** Where a block is among those of the pretend pedal. */
const placeOf = (id) => offline.playing.blocks.findIndex((b) => b.id === id);

/** Whether a block is this one, or the cab that goes with it. */
const isPartOf = (block, id) => block.id === id || block.part_of === id;

/** Assign something in place of what was, or of what was of the same kind. */
function assignOffline(assignment, kind) {
  const { playing } = offline;
  const isOld = (a) => a.block === assignment.block && a.param === assignment.param
    && (!kind || a.controller.kind === kind);
  playing.assignments = playing.assignments.filter((a) => !isOld(a));
  if (assignment.controller) playing.assignments.push(assignment);
  offline.edited = true;
}

/** The blocks between move up by one place, past those where the other path has a block. Where a path parts or joins on
 *  the way, they would get in or out of it, so then the two change places. A cab goes along with its amp. */
function moveOffline(id, toId) {
  const { blocks } = offline.playing;
  const whole = blocks.filter((b) => b.part_of === null);
  const moving = blocks[placeOf(id)];
  const from = { lane: moving.lane, position: moving.position };
  const { lane, position } = [...whole, ...freePlaces(offline.playing)].find((place) => place.id === toId);
  offline.replaced = [];
  const isAcross = (at) => whole.some((b) => b.lane !== from.lane && b.position === at);
  const apart = Math.sign(position - from.position) * (offline.isOwn ? APART : 1);
  const steps = [];
  for (let at = from.position; at !== position; at += apart) if (!isAcross(at)) steps.push(at);
  steps.push(position);
  const isOneStretch = stretchesOf(offline.playing).some(([path, start, end]) =>
    [from, { lane, position }].every((at) => at.lane === path && at.position >= start && at.position < end));
  const going = whole.map((block) => {
    if (block === moving) return { lane, position };
    if (!isOneStretch) return block.id === toId ? from : block;
    const step = block.lane === lane ? steps.indexOf(block.position) : -1;
    return step > 0 ? { lane, position: steps[step - 1] } : block;
  }).map((to) => ({ lane: to.lane, position: to.position }));
  whole.forEach((block, i) => {
    for (const cab of blocks.filter((b) => b.part_of === block.id)) {
      Object.assign(cab, { lane: going[i].lane, position: going[i].position + cab.position - block.position });
    }
    Object.assign(block, going[i]);
  });
}
/* Edits made offline that stay on the phone. Only an app around the page has a place for them. A browser keeps none.

   Such an app defines `firewalkerApp.offline` before the page loads, with the `edits` it has and a way to `keep` them.
   docs/developing.md has the format. */

const EDITS_FORMAT = 1;
/** How often a knob that is being turned is kept, in milliseconds. */
const KEEP_EVERY = 500;

const keeper = window.firewalkerApp?.offline ?? null;
// As the app has them, or will soon.
const kept = structuredClone(keeper?.edits ?? { format: EDITS_FORMAT, slots: {} });
let keepTimer = 0;

/** Whether the edits of a newer version of the page are there, which this one must leave alone. */
const isKeptByNewer = () => kept.format !== EDITS_FORMAT;
/** Whether what is changed offline now stays. Placeholder presets are nobody's, so their changes do not. */
const keepsEdits = () => Boolean(keeper && offline?.isOwn && !isKeptByNewer());
/** Whether an edit has something that is not on the pedal yet. What was sent stays until a backup has it. */
const isPending = (edit) => Boolean(edit && (!edit.sent || edit.playing));
/** Whether the preset in this slot has changes that are only on this phone. */
const isEditedHere = (index) => keepsEdits() && isPending(kept.slots[index]);
/** What the pedal can show in a name. */
const isShowable = (name) => /^[ -~]*$/.test(name);
const UNSHOWABLE = "The pedal can only show plain letters, numbers and signs.";

/** How many presets have edits, as the start page says it. */
function editedInWords() {
  const count = isKeptByNewer() ? 0 : Object.values(kept.slots).filter(isPending).length;
  return count ? ` ${plural(count, "preset")} ${count === 1 ? "has" : "have"} changes that are only on this phone. Tap`
    + " Offline to see them." : "";
}

/** Say why the edits that the app has do not show. */
function tellHidden() {
  if (isKeptByNewer()) {
    say("The changes on this phone were made with a newer version of Firewalker, so they do not show here. They are "
      + "still kept, but what you change now is not.");
  } else if (Object.keys(kept.slots).length) {
    say("Your changes are still on this phone, but the backup they belong to could not be loaded. Connect to your "
      + "server once to see them. If it has no backup, make one there.");
  }
}

/** What tells whether a slot of the pedal still has what the newest backup has for it. `null` if nobody knows, and
 *  `undefined` if the server is too old to say. */
const fingerprintOf = (index) => own.fingerprints?.[index];

/** Give edits from before there were fingerprints the one of what they began from, while the newest backup has that. */
function addFingerprints() {
  if (!keeper || isKeptByNewer()) return;
  const without = Object.entries(kept.slots).filter(([index, { taken, fingerprint, base }]) =>
    fingerprint === undefined && taken === own.taken && fingerprintOf(index) !== undefined
      && isSamePreset(base, own.stored[index]));
  for (const [index, edit] of without) {
    edit.fingerprint = fingerprintOf(index);
    if (offline?.bases) offline.bases[index].fingerprint = edit.fingerprint; // the next change is put together from it
  }
  if (without.length) handOver(Boolean(keepTimer)); // a knob that was just turned may go along
}

/** Put the edits over the copy of the backup, and play the preset that was being changed. */
function bringEdits() {
  // A newer backup does not touch an edit. What it began from comes along with it.
  offline.bases = own.stored.map((base, index) =>
    ({ taken: own.taken, fingerprint: fingerprintOf(index), base, copied_from: null }));
  const edited = Object.entries(kept.slots).filter(([index]) => offline.stored[index]);
  for (const [index, { stored, playing: _, snapshot: __, id: ___, ...from }] of edited) {
    offline.bases[index] = from;
    offline.stored[index] = structuredClone(stored);
    writeKnobs(offline.stored[index]);
  }
  const [index, last] = edited.find(([, { playing }]) => playing) ?? [0];
  play(Number(index));
  if (!last) return;
  Object.assign(offline, { playing: structuredClone(last.playing), snapshot: last.snapshot, edited: true });
  writeKnobs(offline.playing);
}

/** Whether two presets are the same. The order of their parts does not matter, as an app may not keep it, nor that of
 *  the assignments. Nor does how a value is written, as only the server knows that. Its snapshots say whether a block
 *  is on. */
function isSamePreset(...both) {
  const whatItIs = ({ block, param, controller }) =>
    JSON.stringify([block, param, controller.kind, controller.number]);
  const inOrder = (key, value) => {
    if (key.endsWith("text") || (key === "enabled" && !Array.isArray(value))) return undefined;
    if (key === "assignments") return value.toSorted((a, b) => (whatItIs(a) < whatItIs(b) ? -1 : 1));
    const isPlain = value && typeof value === "object" && !Array.isArray(value);
    return isPlain ? Object.fromEntries(Object.entries(value).sort(([a], [b]) => (a < b ? -1 : 1))) : value;
  };
  const [one, other] = both.map((p) => JSON.stringify(p, inOrder));
  return one === other;
}

/** What there is to keep of a slot. Nothing if it is as it was in the backup. */
function editOf(index) {
  const stored = offline.stored[index];
  const edit = { ...offline.bases[index], stored };
  const playing = index === offline.preset && (offline.aside ?? offline.playing);
  if (playing && !isSamePreset(playing, stored)) Object.assign(edit, { playing, snapshot: offline.snapshot });
  const isOther = !isSamePreset(stored, edit.base);
  if (isOther) delete edit.sent;
  // The same version keeps the name that it was sent by.
  const before = kept.slots[index];
  if (before?.id && isSamePreset(before.stored, stored)) edit.id = before.id;
  return edit.playing || isOther || edit.sent ? edit : undefined;
}

/** The slots that a command stores something in, besides the one that plays. */
const STORED_IN = {
  delete_preset: ({ index }) => index, put_back: ({ index }) => index, copy_preset: ({ to }) => to,
  save_as: ({ to }) => to,
};

/** Note which preset a slot has a copy of from now on, or that it has none. */
function noteOrigin(to, from = null) {
  if (!offline.bases) return;
  const { copied_from: origin, fingerprint } = offline.bases[from] ?? { copied_from: null };
  // It is missing with edits from before this was noted. Nobody knows what a copy of those is made from either.
  offline.bases[to].copied_from = origin === null ? fingerprint ?? (from === null ? null : undefined) : origin;
}

/** Keep what a command changed. Another preset may have played before it. */
function keepEdits(command, playedBefore) {
  const places = [playedBefore, offline.preset, STORED_IN[command.type]?.(command)];
  const marked = Object.keys(kept.slots).join();
  let isNews = false;
  for (const index of new Set(places.filter((place) => place !== undefined))) {
    const now = JSON.stringify(editOf(index));
    if (now === JSON.stringify(kept.slots[index])) continue;
    isNews = true;
    if (now) kept.slots[index] = JSON.parse(now); // a copy, as the next command changes the other one
    else delete kept.slots[index];
  }
  if (!isNews) return;
  if (Object.keys(kept.slots).join() !== marked) drawPresetList();
  if (TURNED.includes(command.type)) keepTimer ||= setTimeout(() => handOver(), KEEP_EVERY);
  else handOver();
}

/** Give the app all of the edits. After a mistake the next change brings them again. It is only told if somebody
 *  changed something. */
async function handOver(isChange = true) {
  clearTimeout(keepTimer);
  keepTimer = 0;
  try {
    await keeper.keep(structuredClone(kept));
  } catch {
    if (!isChange) return;
    say("Your phone could not keep this change. It tries again with your next one. If you close the app before that, "
      + "the change is lost.");
  }
}

/** Give the app what still waits, before the page is gone. */
function keepNow() {
  if (keepTimer) handOver();
}
addEventListener("pagehide", keepNow);
document.addEventListener("visibilitychange", () => { if (document.hidden) keepNow(); });

/** Whether snapshots move a knob. The copy only has one value for it, so it cannot be turned here. */
const isForSnapshots = (block, param) => keepsEdits() && state.assignments
  .some((a) => a.block === block && a.param === param && a.controller.kind === "snapshots");

/** Why something cannot be done to edits that stay, if so. */
function whyNotHere({ type, block, param, controller, from, model, cab, name }) {
  if (!keepsEdits()) return null;
  if (name && !isShowable(name)) return UNSHOWABLE;
  if ([model, cab].some((number) => number != null && !newBlocks?.[number])) {
    return "This phone does not know that block yet. Close the app, and open it again while your server is on.";
  }
  const isOfPlaying = !NO_CHANGE.includes(type) || type === "rename" || type === "save_as";
  if (isOfPlaying && offline.playing.is_damaged || type === "copy_preset" && offline.stored[from].is_damaged) {
    return "The copy of this preset in the backup cannot be read, so it cannot be changed or copied here.";
  }
  if (type === "move_preset") return "Presets cannot be moved to other slots offline.";
  if (type === "set_favorite" || type === "set_note") {
    return "Your server keeps favorites and notes, so they cannot be changed offline.";
  }
  if (type === "copy_snapshot" && state.assignments.some((a) => a.controller.kind === "snapshots")) {
    return "Snapshots change knobs in this preset, and the copy on this phone does not have all of their values. Copy "
      + "the snapshot with the pedal connected.";
  }
  const isTheirs = param !== undefined && (isForSnapshots(block, param) || controller?.kind === "snapshots");
  return isTheirs ? "Knobs that snapshots change need the pedal." : null;
}

/** Say that the preset on the Live page is not as the backup has it. What is not saved yet says more. The button does
 *  not come and go, as that would move what is under a finger. */
function drawEditedHere() {
  const isEdited = isEditedHere(state.preset);
  $("edited-here").hidden = !isEdited || state.edited;
  $("open-put-back").hidden = !keepsEdits();
  $("open-put-back").disabled = !isEdited;
  if (state.epoch !== puttingBack) $("put-back").close();
}

let puttingBack = null; // the preset load that the question is about

/** Ask before a preset is as in the backup again. */
$("open-put-back").onclick = () => {
  const { preset: index, epoch } = state;
  const { taken, base } = offline.bases[index];
  puttingBack = epoch;
  $("put-back-title").textContent = `Put ${asOnPedal(presets[index].label)} back as it was?`;
  const isNewHere = !base.blocks.length && !base.is_damaged;
  $("put-back-text").textContent = isNewHere
    ? `The slot was empty on ${dayOf(taken)}. “${presets[index].name}” is only on this phone, and will be lost.`
    : `This brings back “${base.name}”, as it was backed up on ${dayOf(taken)}. Everything you changed in this slot`
      + " will be lost, also what you saved.";
  $("confirm-put-back").onclick = () => {
    $("put-back").close();
    send({ type: "put_back", index });
  };
  $("put-back").showModal();
};
$("cancel-put-back").onclick = () => $("put-back").close();
/* Sending what was changed offline to the pedal, once somebody asks for it. The server checks each slot first, and
   asks before it replaces something that nobody here has seen. docs/api-offline.md has what is sent and answered. */

/** How long the server can take for one preset, in milliseconds. A real pedal needed about three seconds. */
const SEND_PATIENCE = 45000;

/** How long the list waits for the words of values, in milliseconds. */
const WORDS_PATIENCE = 5000;
const FEW_CHANGES = 3; // as many as are shown before a tap
/** How long a new question cannot be answered, in milliseconds: it comes to where something else was tapped. */
const AFTER_ANSWER = 500;
/** When sending one preset takes so long that it could look as if the app hangs, in milliseconds. */
const SLOW = 5000;

let takesEdits = null; // whether this server puts offline edits on the pedal, once it has said so
let hasAskedToSend = false; // since the app was opened, or came back from Offline
let isSending = false;
let progress = ""; // which preset is being sent
let needsBackup = false; // as something was sent, and the copy on this phone is older
const leftOut = new Set(); // the slots that nobody wants to send now
const unfolded = new Set(); // the slots that show all their changes
const asWritten = new Map(); // how the pedal writes the knobs that were turned offline
const outcomes = new Map(); // what became of each slot's edit since the list was opened

/** Ask the server whether it takes offline edits at all. An app can be opened long before the server is there, so this
    is asked with each connection, and no answer is not a no. */
async function askWhetherTaken() {
  if (!keeper) return;
  try {
    const response = await fetch("/offline-edits", OWN_MARK);
    if (response.ok) takesEdits = (await response.json()).takes === true;
    else if (response.status === 404) takesEdits = false; // it is too old
  } catch { /* as above */ }
  drawConnection();
}

/** The edits that are not on the pedal yet, by their slot. */
const pendingEdits = () => (isKeptByNewer() ? []
  : Object.entries(kept.slots).filter(([, edit]) => isPending(edit)).map(([index, edit]) => [Number(index), edit]));

/** The button on the start page. It is there from the start if it can be of use, so that nothing moves later. */
function drawOpenSending() {
  const canSend = Boolean(takesEdits && !offline && isConnected() && !heard.state.read_only);
  const isUseless = !keeper || takesEdits === false || heard.state?.read_only || !pendingEdits().length;
  $("open-sending").hidden = Boolean(isUseless);
  $("open-sending").disabled = !canSend;
  if ($("sending").open) drawSending();
  askToSend(canSend && !isUseless);
}

/** Ask once about what was changed offline, on the start page and when it can be sent. */
function askToSend(canSend) {
  const question = $("ask-sending");
  if (question.open && !canSend) {
    question.close();
    hasAskedToSend = false; // nobody answered
  }
  // Somebody who was on another page is taken back there, to play.
  const isElsewhere = started || left || place || $("start").hidden || document.querySelector("dialog[open]");
  // What cannot be sent would be asked about every time, and nobody could do anything about it.
  const isInVain = pendingEdits().every(([, edit]) => whyUnsendable(edit));
  // Without the presets, nobody can say that of a copy. Once they are there, this is called again.
  if (!canSend || !own || hasAskedToSend || isSending || isElsewhere || isInVain) return;
  hasAskedToSend = true;
  write("ask-sending-title", `You changed ${plural(pendingEdits().length, "preset")} offline`);
  $("review-edits").disabled = true;
  setTimeout(() => { $("review-edits").disabled = false; }, AFTER_ANSWER);
  question.showModal();
}
$("send-later").onclick = () => $("ask-sending").close();

/** Whether an edit only empties its slot. */
const isDeletion = ({ stored }) => !stored.blocks.length && !stored.is_damaged && stored.name.trim() === "New Preset";

/** The preset that an edit was made from. `undefined` if it is a copy of one that the phone does not have any more. */
function originalOf({ copied_from: from, base }) {
  return from ? own?.stored[own.fingerprints?.indexOf(from)] : base;
}

/** Whether two presets have the same blocks in the same places. */
function hasSameBlocks(...both) {
  const [one, other] = both.map(({ blocks, fork }) => JSON.stringify([
    blocks.map((b) => [b.id, b.part_of, b.model, b.lane, b.position]), fork?.split, fork?.join,
  ]));
  return one === other;
}

/** Why there is no use in sending an edit, as far as the phone can tell. `null` if it can be tried. */
function whyUnsendable(edit) {
  const { stored, base } = edit;
  if (isSamePreset(stored, base)) return "You have not saved these changes yet. Save them in Offline first.";
  const original = originalOf(edit);
  if (!isDeletion(edit) && original && !hasSameBlocks(original, stored)) {
    return "Presets with added, replaced, moved or removed blocks cannot be sent yet. This one stays on this phone.";
  }
  // An older version of the page did not note it. A copy can look the same, and differ in what snapshots do.
  if (edit.copied_from === undefined && base.blocks.length && stored.name !== base.name && !isDeletion(edit)) {
    return "It may be a copy of another preset, so it cannot be sent. It stays on this phone.";
  }
  const names = [stored.name, ...stored.snapshots.map((s) => s.name)];
  return names.every(isShowable) ? null
    : `${UNSHOWABLE} Change the name of the preset or its snapshot in Offline first.`;
}

/** A name for one value of a knob. */
const valueKey = ({ model }, { id, value }) => JSON.stringify([model, id, value]);

/** The knobs of a block, with what the server said about those that were turned without it. */
const withWords = (block) => ({
  ...block, params: block.params.map((p) => ({ ...p, text: p.text ?? asWritten.get(valueKey(block, p)) ?? null })),
});

/** Ask how the pedal writes what was turned offline. Without an answer, the list only says up or down. */
async function learnWords() {
  const shown = pendingEdits().flatMap(([, edit]) => [comparedWith(edit), edit.stored]).filter(Boolean);
  const unknown = shown.flatMap(({ blocks }) => blocks.flatMap((block) => block.params
    .filter((p) => !p.text && !p.options.length && block.model).map((p) => valueKey(block, p))));
  const wanted = [...new Set(unknown)].filter((key) => !asWritten.has(key));
  if (!wanted.length) return;
  try {
    const response = await fetch("/offline-edits/values", {
      method: "POST", headers: { ...OWN_MARK.headers, "Content-Type": "application/json" },
      body: `[${wanted.join()}]`, signal: AbortSignal.timeout(WORDS_PATIENCE),
    });
    const texts = response.ok ? await response.json() : [];
    texts.forEach((text, i) => { if (text) asWritten.set(wanted[i], text); });
  } catch { /* as above */ }
}

/** What an edit is, if it is more than changes to the preset in its slot. */
function editInWords(edit) {
  const { stored, base } = edit;
  if (isDeletion(edit)) return `Deletes “${base.name}” from the pedal. Tick it if you want that.`;
  const from = comparedWith(edit);
  if (edit.copied_from) {
    const copy = from ? `A copy of “${from.name}”` : "A copy of another preset";
    return base.blocks.length || base.is_damaged ? `${copy}. It replaces “${base.name}”.` : copy;
  }
  return base.blocks.length || isSamePreset(stored, base) ? "" : "New in an empty slot";
}

/** The preset that the values of an edit are compared with. `undefined` if there is none that says much. */
function comparedWith(edit) {
  const original = originalOf(edit);
  return !isDeletion(edit) && original?.blocks.length ? original : undefined;
}

/** In which snapshots a block was switched: "on → off in snapshot 2", without them if it was in all. */
function switchesInWords(before, now) {
  return [true, false].flatMap((isOn) => {
    const places = now.flatMap((is, i) => (is === isOn && before[i] !== is ? [i + 1] : []));
    if (!places.length) return [];
    const words = isOn ? "off → on" : "on → off";
    const all = places.length > 1 ? `s ${places.slice(0, -1).join(", ")} and ${places.at(-1)}` : ` ${places[0]}`;
    return [places.length === now.length ? words : `${words} in snapshot${all}`];
  });
}

/** What is different between two stored presets, one by one: of what, how, and in which block, if it is one. */
function changesOffline(before, now) {
  const inSnapshots = ({ blocks, snapshots }, block) => snapshots.map((s) => s.enabled[blocks.indexOf(block)]);
  // The same gear can have another name in another backup.
  const pairs = hasSameBlocks(before, now) ? now.blocks.map((block, i) => [before.blocks[i], block])
    : pairUp(before.blocks, now.blocks);
  const blocks = pairs.flatMap(([old, block]) => {
    const isStaying = old && block;
    // A cab goes on and off with its amp.
    const canSwitch = isStaying && block.part_of === null;
    const switches = canSwitch ? switchesInWords(inSnapshots(before, old), inSnapshots(now, block)) : [];
    // Which snapshot is on says nothing about what was switched, so that is not compared here.
    const others = isStaying && old.model !== block.model ? ["another model with the same name"]
      : isStaying ? blockChanges({ ...withWords(old), enabled: block.enabled }, withWords(block), () => false)
        : blockChanges(old, block);
    return [...switches, ...others].map((how) => [title(block ?? old), how, block ?? old]);
  });
  // What is assigned to a block that was added or removed comes and goes with it.
  const assigned = ({ assignments, footswitches }, side) => {
    const placeOfPair = ({ block }) => pairs.findIndex((pair) => pair[0] && pair[1] && pair[side].id === block);
    const staying = assignments.map((one) => ({ ...one, block: placeOfPair(one) })).filter((one) => one.block >= 0);
    return { footswitches, assignments: staying };
  };
  const places = ({ fork }, side) => JSON.stringify([fork?.split, fork?.join,
    pairs.map((pair) => [pair[side].lane, pair[side].position])]);
  const isMoved = pairs.every(([old, block]) => old && block) && places(before, 0) !== places(now, 1);
  const tempos = [before, now].map(({ tempo }) => Number(tempo.toFixed(1)));
  const changes = [
    ...before.name === now.name ? [] : [["Name", `${before.name} → ${now.name}`]],
    ...before.tempo === now.tempo ? []
      : [["Tempo", tempos[0] === tempos[1] ? "slightly different" : tempos.join(" → ")]],
    ...blocks,
    ...isMoved ? [["Blocks", "in other places"]] : [],
    ...isSamePreset(assigned(before, 0), assigned(now, 1)) ? [] : [["Footswitches and pedals", "do something else"]],
    ...now.snapshots.flatMap(({ name }, i) => (name === before.snapshots[i].name ? []
      : [[`Snapshot ${i + 1}`, `${before.snapshots[i].name} → ${name}`]])),
  ];
  return changes.length || isSamePreset(before, now) ? changes : [["Some settings", "changed"]];
}

/** Such changes as a list, with the name of a block only once. */
function listByBlock(changes) {
  const items = [];
  let last;
  for (const [what, how, block] of changes) {
    if (!block || block !== last) items.push(element("li", {}, element("b", { textContent: what })));
    items.at(-1).append(element("span", { textContent: how }));
    last = block;
  }
  return items;
}

/** The list of what is different in one preset. A long one shows the rest after a tap. */
function changesOf(index, edit) {
  const from = comparedWith(edit);
  // A copy always has a slot of its own, and mostly a name of its own, too.
  const before = edit.copied_from ? { ...from, name: edit.stored.name } : from;
  const changes = from ? changesOffline(before, edit.stored) : [];
  if (!changes.length) return [];
  const isWhole = unfolded.has(index) || changes.length <= FEW_CHANGES + 1;
  const list = element("ul", { className: "changes", ariaLabel: "What changed" },
    ...listByBlock(isWhole ? changes : changes.slice(0, FEW_CHANGES)));
  // The pedal has something else by now, so its values are not those on the left.
  const isOlder = outcomes.get(index)?.isOlder && !edit.copied_from;
  const hint = element("p", { textContent: "Compared with the version you started from:" });
  const parts = isOlder ? [hint, list] : [list];
  if (isWhole) return parts;
  const more = element("button", {
    type: "button", className: "more-changes", textContent: `Show ${changes.length - FEW_CHANGES} more changes`,
    onclick() {
      unfolded.add(index);
      drawSending();
    },
  });
  return [...parts, more];
}

/** The first slot that nobody uses, on the pedal or on this phone. */
const firstBlank = () => presets.find((preset) => isNew(preset) && !(preset.index in kept.slots));

/** What can be answered to a question of the server: what the button says, and what is sent with it. */
function answersTo({ why, now, agreed }, index, edit) {
  const isGone = isDeletion(edit);
  if (why === "playing") return [[isGone ? "Delete it now" : "Send it now", { ...agreed, even_playing: true }]];
  const replaced = { ...agreed, replace: now.fingerprint, slot: undefined, only_if_blank: undefined };
  const there = now.is_blank ? `Put it in ${asOnPedal(presets[index].label)}` : "Replace the one on the pedal";
  const answers = why === "taken" ? [] : [[isGone ? `Delete “${now.name}”` : there, replaced]];
  const blank = firstBlank();
  // Without knowing what it was made from, the server could not put it in another slot.
  if (blank && !isGone && why !== "unknown" && !now.is_blank) {
    const both = { ...agreed, slot: blank.index, only_if_blank: true, replace: undefined };
    answers.push([`Keep both, put mine in ${asOnPedal(blank.label)}`, both]);
  }
  return answers;
}

/** What a question of the server means for the preset in this slot. */
function questionInWords({ why, now, words }, index, edit) {
  if (why === "playing" || why === "taken") return asOnPedal(words);
  const moved = presets[now.moved_to];
  const isIn = moved ? ` The version you started from is in ${asOnPedal(moved.label)} now.` : "";
  if (now.is_blank) return `${asOnPedal(presets[index].label)} on the pedal is empty now.${isIn}`;
  const verb = isDeletion(edit) ? "delete" : "replace";
  return `${asOnPedal(words)} It has “${now.name}” now.${isIn} If you ${verb} that, it is backed up first.`;
}

/** One preset in the list: a tick, what was changed, and what became of it. */
function sendingRow([index, edit]) {
  const label = asOnPedal(presets[index].label);
  const name = isDeletion(edit) ? edit.base.name : edit.stored.name;
  const outcome = outcomes.get(index);
  const problem = whyUnsendable(edit);
  const tick = element("input", {
    type: "checkbox", checked: !problem && !leftOut.has(index),
    disabled: Boolean(problem || outcome?.why) || isSending,
    ariaLabel: `Send ${label} ${name}`,
    onchange() {
      if (tick.checked) leftOut.delete(index);
      else leftOut.add(index);
      drawSendButton();
    },
  });
  const what = editInWords(edit);
  const row = element("div", { className: "sending-row", tabIndex: -1 },
    element("label", {}, tick, element("span", {}, element("strong", { textContent: `${label} ${name}` }),
      ...what ? [element("small", { textContent: what })] : [])));
  row.dataset.slot = index;
  const isPartlySaved = edit.playing && !problem
    && "Only what you saved is sent. Your newer changes stay on this phone.";
  for (const words of [problem, isPartlySaved, outcome?.why ? questionInWords(outcome, index, edit) : outcome?.words]) {
    if (words) row.append(element("p", { textContent: words }));
  }
  const changes = changesOf(index, edit);
  if (!outcome?.why) {
    row.append(...changes);
    return row;
  }
  const buttons = answersTo(outcome, index, edit).map(([textContent, agreed]) => element("button", {
    type: "button", textContent, disabled: isSending, onclick: () => sendAll([[index, agreed]]),
  }));
  const notNow = element("button", {
    type: "button", textContent: "Not now", disabled: isSending,
    onclick() {
      outcomes.set(index, { words: "Not sent. It stays on this phone.", isOlder: outcome.isOlder });
      leftOut.add(index);
      drawSending();
      backUpSent();
    },
  });
  // However long the list is, the answers are in sight.
  row.append(element("div", { className: "sending-answers" }, notNow, ...buttons), ...changes);
  return row;
}

/** One preset that is on the pedal now. */
const sentRow = ([index, { name, words }]) => element("div", { className: "sending-row" },
  element("strong", { textContent: `${asOnPedal(presets[index].label)} ${name}` }),
  element("p", { className: "is-sent", textContent: asOnPedal(words) }));

/** The slots that the button sends now. What waits for an answer is not among them. */
const chosenEdits = () => pendingEdits().filter(([index, edit]) =>
  !leftOut.has(index) && !outcomes.get(index)?.why && !whyUnsendable(edit)).map(([index]) => index);

/** The button says how many it sends, and how many of them are gone then. */
function drawSendButton() {
  const chosen = chosenEdits();
  const gone = chosen.filter((index) => isDeletion(kept.slots[index])).length;
  const sent = chosen.length - gone;
  $("close-sending").disabled = isSending;
  $("send-edits").disabled = isSending || !chosen.length || !isConnected() || heard.state.read_only;
  const words = [
    sent > 0 && `send ${plural(sent, "preset")}`, gone > 0 && `delete ${sent ? gone : plural(gone, "preset")}`,
  ].filter(Boolean).join(", ") || "send";
  write("send-edits", isSending ? "Sending…" : words[0].toUpperCase() + words.slice(1));
}

/** The list of what is only on this phone, and of what was sent since it was opened. */
function drawSending() {
  const focused = document.activeElement?.closest?.(".sending-row")?.dataset.slot;
  const isOpen = ([index]) => Boolean(outcomes.get(index)?.why);
  // What needs an answer comes first, and what is done last.
  const pending = pendingEdits().sort((one, other) => isOpen(other) - isOpen(one));
  const open = pending.filter(isOpen).length;
  const sent = [...outcomes].filter(([, outcome]) => outcome.isSent);
  $("sending-list").replaceChildren(...pending.map(sendingRow), ...sent.map(sentRow));
  const isLost = !isConnected() && "The pedal is not connected right now.";
  const needsAnswer = open
    && `${plural(open, "preset")} ${open === 1 ? "needs" : "need"} an answer from you.`;
  const isPartlyDone = sent.length > 0 && `${plural(sent.length, "preset")} ${sent.length === 1 ? "is" : "are"} done.`
    + " The others are still only on this phone.";
  const isAllDone = !pending.length && "All your changes are on the pedal.";
  write("sending-text", progress || isLost || isAllDone || needsAnswer || isPartlyDone
    || "Each preset you send replaces the one in its slot on the pedal. The old one is backed up first.");
  if (focused && !$("sending").contains(document.activeElement)) {
    ($("sending-list").querySelector(`[data-slot="${focused}"]`) ?? $("close-sending")).focus();
  }
  drawSendButton();
}

/** What the server says to one edit. It is the same as to wait if there is no answer. */
async function offer(edit, index, agreed) {
  const { id, fingerprint, base, copied_from, stored } = edit;
  const body = {
    id, what: isDeletion(edit) ? "delete" : "change", fingerprint: fingerprint ?? null,
    base, copied_from: copied_from ?? undefined, stored, ...agreed, slot: agreed.slot ?? index,
  };
  try {
    const headers = { ...OWN_MARK.headers, "Content-Type": "application/json" };
    const response = await fetch("/offline-edits", {
      method: "POST", headers, body: JSON.stringify(body), signal: AbortSignal.timeout(SEND_PATIENCE),
    });
    const said = response.ok && await response.json();
    if (said?.answer) return said;
    // It would be the same the next time, and hold up those after it.
    if ([400, 413, 422].includes(response.status)) {
      return { answer: "refused", words: "The server cannot read this one. It stays on this phone." };
    }
  } catch { /* as below */ }
  return { answer: "wait", words: "The server did not answer. Send it again to see whether it arrived." };
}

/** Send one edit, and keep what became of it. Says whether the next one can follow. */
async function sendEdit(index, agreed = {}) {
  const edit = kept.slots[index];
  if (!edit.id) {
    // The same again has to have the same name, also after the app was closed halfway.
    edit.id = `${Date.now().toString(36)}-${Math.random().toString(36).slice(2)}`;
    await handOver();
  }
  const there = outcomes.get(index)?.now;
  const said = await offer(edit, index, agreed);
  if (said.answer === "done") {
    const slot = agreed.slot ?? index;
    const wasEmpty = agreed.only_if_blank || (there ? there.is_blank : !edit.base.blocks.length);
    // The server keeps no earlier version of a sound that stays.
    const [before, after] = [edit.base, edit.stored].map((preset) => ({ ...preset, name: "" }));
    const isOnlyName = !there && isSamePreset(before, after);
    const words = wasEmpty || isOnlyName ? said.words : `${said.words} The old one is under Earlier versions.`;
    outcomes.delete(index);
    outcomes.set(slot, { isSent: true, name: isDeletion(edit) ? edit.base.name : edit.stored.name, words });
    markSent(index, slot, said);
    needsBackup = true;
    await handOver();
    return true;
  }
  const { why, now, words } = said;
  if (said.answer === "refused") leftOut.add(index);
  // To try again is to send the same with the same yes. Otherwise "Keep both" could make a second copy.
  const isAsking = said.answer === "ask";
  const isOlder = ["changed", "unknown"].includes(why) || outcomes.get(index)?.isOlder;
  outcomes.set(index, isAsking ? { why, now, words, agreed, isOlder }
    : { words: asOnPedal(words), now: there, agreed, isOlder });
  return said.answer !== "wait";
}

/** The slot has what was saved offline. It stays on the phone until a backup has it too, as Offline shows that one. */
function markSent(index, slot, { fingerprint, at }) {
  const { stored, playing, snapshot } = kept.slots[index];
  delete kept.slots[index];
  kept.slots[slot] = {
    taken: at, fingerprint, base: stored, copied_from: null, sent: { fingerprint, at, before: latestBackup ?? null },
    stored: structuredClone(stored), ...(playing && { playing, snapshot }),
  };
}

/** Forget what was sent, once the copy on this phone comes from a backup that was made after it. */
function forgetSent() {
  if (!keeper || !own || offline || isKeptByNewer()) return;
  const isInCopy = ([index, { sent }]) => sent && (fingerprintOf(index) === sent.fingerprint
    || (own.taken > sent.at && own.taken !== sent.before));
  const inCopy = Object.entries(kept.slots).filter(isInCopy);
  for (const [index, edit] of inCopy) {
    if (edit.playing) delete edit.sent;
    else delete kept.slots[index];
  }
  if (inCopy.length) handOver(false);
}

/** Send these one after another, each with what somebody agreed to. */
async function sendAll(edits) {
  if (isSending || isHeld()) return;
  isSending = true;
  keepAwake();
  let slow;
  try {
    for (const [at, [index, agreed]] of edits.entries()) {
      const which = edits.length > 1 ? `, ${at + 1} of ${edits.length}` : "";
      progress = `Sending ${asOnPedal(presets[index].label)}${which}…`;
      drawSending();
      slow = setTimeout(() => {
        progress += " This can take up to a minute. Your changes are safe on this phone.";
        drawSending();
      }, SLOW);
      const goesOn = await sendEdit(index, agreed);
      clearTimeout(slow);
      progress = "";
      if (!goesOn && at < edits.length - 1) outcomes.get(index).words += " The ones after it were not sent.";
      drawSending();
      if (!goesOn) break;
    }
    if (edits.some(([, agreed]) => agreed)) await new Promise((done) => { setTimeout(done, AFTER_ANSWER); });
  } finally {
    // The list cannot be closed meanwhile, so nothing may leave it like that.
    clearTimeout(slow);
    progress = "";
    isSending = false;
    keepAwake();
    drawSending();
    // Questions come first, and that may be above what shows.
    if (hasQuestion()) $("sending-list").scrollTop = 0;
  }
  backUpSent();
}

/** Whether the server wants to know something about any of them. */
const hasQuestion = () => [...outcomes.values()].some(({ why }) => why);

/** Have what was sent backed up, so that the copy on this phone is as new. Not while a question is open, as nothing can
 *  be sent during a backup. */
function backUpSent() {
  const isAsking = $("sending").open && hasQuestion();
  if (!needsBackup || isSending || isAsking || offline || !isConnected()) return;
  needsBackup = !send({ type: "back_up" });
}

$("open-sending").onclick = $("review-edits").onclick = async () => {
  $("ask-sending").close();
  outcomes.clear();
  leftOut.clear();
  unfolded.clear();
  // Somebody may have been trying things out, so what is gone for good needs a tap of its own.
  for (const [index, edit] of pendingEdits()) if (isDeletion(edit)) leftOut.add(index);
  drawSending();
  $("sending").showModal();
  const before = asWritten.size;
  await learnWords();
  // A tap while it is drawn again could miss what it was for.
  if ($("sending").open && asWritten.size > before) drawSending();
};
$("send-edits").onclick = () => sendAll(chosenEdits().map((index) => [index, outcomes.get(index)?.agreed]));
$("close-sending").onclick = () => $("sending").close();
// Until all is through, nothing may be changed in Offline.
$("sending").oncancel = (event) => { if (isSending) event.preventDefault(); };
$("sending").onclose = () => {
  backUpSent();
  tellOffline();
};
/* Adding blocks offline, or changing them for others, the way the pedal does it. Only where edits stay on the phone. */

let newBlocks = null; // what the server says each block is like when it was just added, by the pedal's numbers
const ways = new Map(); // how the pedal writes the knobs of each model, by its id, and the range that this is for
let isToldOfPower = false; // once is enough

const COLUMNS = 8; // how many places a path has
const MOST_BLOCKS = 8; // in one preset, with an amp and its cab as one
const APART = 2; // what the positions of two places differ by in a backup
const ITS_CAB = 1000; // what the id of a cab is more than that of its amp

/** Fetch what blocks are like, once. An older server does not know, and a copy may not have it. */
async function loadNewBlocks() {
  if (!keeper || newBlocks) return;
  const found = await ask("/new-blocks");
  newBlocks = found?.format === 1 ? found.blocks : null;
  // A server that is a little older says nothing of it.
  for (const { block, ways: places = [] } of Object.values(newBlocks ?? {})) {
    ways.set(block.model, new Map(block.params.map(({ id, min, max }, i) =>
      [id, { min, max, ...found.ways?.[places[i]] }])));
  }
}

/** A number with so many decimals. What is exactly between two goes to the even one, as on the server. */
function withDecimals(value, decimals) {
  const scaled = value * 10 ** decimals;
  const isBetween = scaled % 1 === 0.5 && Math.floor(scaled) % 2 === 0;
  return (isBetween ? Math.floor(scaled) / 10 ** decimals : value).toFixed(decimals);
}

/** A number with up to two decimals, or none if they say nothing. */
const shortened = (value) => (value < 0 ? "-" : "") + Number(withDecimals(Math.abs(value), 2));

/** A number in a pattern such as `%+.1f dB` or `%03d`. */
function inPattern(pattern, value) {
  const found = /%(?:%|(\+?)(0?)(\d*)(?:\.(\d+))?([fd]))/g;
  return pattern.replace(found, (all, plus, zero, width, decimals, kind) => {
    if (!kind) return "%";
    const size = Math.abs(value);
    const digits = kind === "d" ? String(Math.round(size)) : withDecimals(size, Number(decimals ?? 0));
    const sign = value < 0 && !(kind === "d" && digits === "0") ? "-" : plus;
    const room = Number(width) - sign.length;
    return zero ? sign + digits.padStart(room, "0") : (sign + digits).padStart(Number(width));
  });
}

/** A value as the pedal writes it, without asking the server. `null` if the page does not know how. The server counts
    with fewer digits than a browser, so this does, too. */
function writtenHere({ model }, { id, min, max, options }, value) {
  const way = ways.get(model)?.get(id);
  // The placeholder presets have knobs of their own, from 0 to 10.
  if (options.length || way?.min !== min || way.max !== max) return null;
  if (way.words) return way.words[Math.round(value - way.first)] ?? null;
  if (!way.pieces) return null;
  const { fround } = Math;
  const number = fround(fround(fround(value) * fround(way.factor)) + way.plus);
  const isIn = ({ from = -Infinity, below = Infinity }) => number >= fround(from) && number < fround(below);
  const { factor = 1, pattern } = way.pieces.find(isIn) ?? {};
  const shown = fround(number * fround(factor));
  return pattern === undefined ? shortened(shown) : inPattern(pattern, shown);
}

/** Write from where to where something moves a knob, as far as it is not written yet. */
function writeEnds(travel, block, param) {
  travel.min_text ??= writtenHere(block, param, travel.min);
  travel.max_text ??= writtenHere(block, param, travel.max);
}

/** Write all values of a preset that was kept when the page did not know how yet. */
function writeKnobs({ blocks, assignments }) {
  for (const block of blocks) for (const param of block.params) param.text ??= writtenHere(block, param, param.value);
  for (const { block: id, param: knob, travel } of assignments.filter((a) => a.travel)) {
    const block = blocks.find((b) => b.id === id);
    const param = block?.params.find((p) => p.id === knob);
    if (param) writeEnds(travel, block, param);
  }
}

/** Whether blocks can be added and changed offline. */
const canBuild = () => Boolean(newBlocks) && keepsEdits() && !offline.playing.is_damaged;

/** The middle of each run of free places, which leaves room for more on both sides. */
function middles(places, isFree) {
  const runs = [[]];
  for (const place of places) {
    if (isFree(place)) runs.at(-1).push(place);
    else runs.push([]);
  }
  return runs.filter((run) => run.length).map((run) => run[Math.floor((run.length - 1) / 2)]);
}

/** Where the two paths part and meet again, if there is anything on the second. */
const forkIn = ({ blocks, fork }) => (blocks.some((b) => b.lane > 0) ? fork : null);

/** Runs of places with no path parting or joining in between: the path, the first place, and the one after the last. */
function stretchesOf(preset) {
  const end = COLUMNS * APART;
  const fork = forkIn(preset);
  if (!fork) return [[0, 0, end]];
  const { split, join } = fork;
  return [[0, 0, split], [0, split, join], [1, split, join], [0, join, end]];
}

/** Where a block can be added. Where a second path begins or ends, a gap is two, as its sides sound different. */
function freePlaces(preset) {
  const { blocks } = preset;
  const whole = blocks.filter((b) => b.part_of === null);
  if (!canBuild() || whole.length >= MOST_BLOCKS) return [];
  const ids = new Set(blocks.map((b) => b.id));
  return stretchesOf(preset).flatMap(([lane, from, to]) => {
    const columns = Array.from({ length: (to - from) / APART }, (_, i) => from + i * APART);
    const isTaken = (position, inLane) => whole.some((b) => b.position === position && (b.lane === lane) === inLane);
    // A column has room for one block, on either path.
    const open = columns.filter((position) => !isTaken(position, false));
    return middles(open, (position) => !isTaken(position, true)).map((position) => {
      let id = 1;
      while (ids.has(id) || ids.has(id + ITS_CAB)) id++;
      ids.add(id);
      return { id, lane, position };
    });
  });
}

/** A new block of this number, and what the pedal gives it. */
function newBlock(number, place) {
  const { block, is_on: isOn, assignments } = structuredClone(newBlocks[number]);
  Object.assign(block, place, { enabled: isOn });
  return { block, isOn, assignments: assignments.map((a) => ({ ...a, block: block.id })) };
}

/** The cab of this number for an amp. */
const newCab = (number, { id, lane, position }) =>
  newBlock(number, { id: id + ITS_CAB, part_of: id, lane, position: position + 1 }).block;

/** Put blocks after those that are there, or `at` a place among them, each on or off as `isOn` says for a snapshot. */
function putIn(added, isOn, at = offline.playing.blocks.length) {
  offline.playing.blocks.splice(at, 0, ...added);
  for (const { enabled } of offline.playing.snapshots) enabled.splice(at, 0, ...added.map(() => isOn(enabled)));
}

/** Take out the blocks that go, and what was assigned to them. */
function takeOut(goes) {
  const { playing } = offline;
  const staying = playing.blocks.map((b) => !goes(b));
  for (const snapshot of playing.snapshots) snapshot.enabled = snapshot.enabled.filter((_, i) => staying[i]);
  playing.blocks = playing.blocks.filter((_, i) => staying[i]);
  playing.assignments = playing.assignments.filter((a) => playing.blocks.some((b) => b.id === a.block));
}

/** Add a block in a free place. `first` is the block to put it before, if that is wanted. */
function addOffline({ spot, before: first, model, cab }) {
  const place = freePlaces(offline.playing).find((free) => free.id === spot);
  const { block, isOn, assignments } = newBlock(model, { ...place, part_of: null });
  putIn([block, ...cab === null ? [] : [newCab(cab, block)]], () => isOn);
  offline.playing.assignments.push(...assignments);
  if (first !== undefined) moveOffline(spot, first);
}

/** Turn knobs to where those of the same name were. Only where they go from and to the same values. */
function turnLike(block, before, isWanted = () => true) {
  const rangeOf = ({ name, min, max, options }) => JSON.stringify([name, min, max, options]);
  for (const param of block.params.filter(isWanted)) {
    const old = before.find((p) => rangeOf(p) === rangeOf(param));
    if (old && old.value !== param.value) {
      Object.assign(param, { value: old.value, text: writtenHere(block, param, old.value) });
    }
  }
}

/** Put another model in the place of a block. What switches it stays, as do its knobs if they are to be kept. */
function changeOffline({ block: id, model, cab, keep, step }) {
  const { playing, snapshot, replaced } = offline;
  const partsNow = () => playing.blocks.filter((b) => isPartOf(b, id));
  const was = partsNow();
  const at = placeOf(id);
  const { lane, position } = was[0];
  const { block } = newBlock(model, { id, part_of: null, lane, position });
  const parts = [block, ...cab === null ? [] : [newCab(cab, block)]];
  const isSame = (one, other) => one.length === other.length
    && one[0].id === other[0].id && one[0].name === other[0].name;
  // With the arrows, an amp that was here already comes back as it was left, and one that is off stays off.
  const left = step && replaced.find((r) => isSame(r, parts));
  // While one is tried after another, only the one that somebody began with.
  if (!offline.isMore) offline.replaced = [...replaced.filter((r) => !isSame(r, was)), structuredClone(was)];
  if (left) {
    for (const part of parts) turnLike(part, left.find((p) => p.name === part.name)?.params ?? []);
  } else if (keep) {
    // With the arrows from where somebody began, as not every amp on the way has all of the knobs.
    const from = step ? offline.before.at(-1).playing.blocks.find((b) => b.id === id) : was[0];
    turnLike(block, from.params, ({ name }) => name !== "Master"); // it can get loud
  }
  takeOut((b) => b.part_of === id);
  playing.blocks[at] = block;
  if (!step) playing.snapshots[snapshot].enabled[at] = true;
  playing.assignments = playing.assignments.filter((a) => a.block !== id || a.param === null);
  putIn(parts.slice(1), (enabled) => enabled[at], at + 1);
}

/** Whether the arrows are back at the amp they began with, so that all is as it was before them. */
function isBackAtFirst({ block: id, model, step }) {
  const began = step && offline.before.at(-1).playing.blocks.find((b) => b.id === id);
  return Boolean(began) && began.name === newBlocks[model].block.name;
}

/** What nobody knows before a preset is on the pedal. */
const POWER = "Your pedal may not have enough processing power for all blocks in this preset. This phone cannot tell.";

/** Whether there is at most one block, which every pedal has the power for. */
const isOneBlock = ({ blocks }) => blocks.filter((b) => b.part_of === null).length < 2;

/** Say once what nobody knows, as soon as there is more than one block. */
function tellOfPower() {
  if (isToldOfPower || isOneBlock(offline.playing)) return;
  isToldOfPower = true;
  say(POWER, true);
}

/** The same for the question before saving, if the preset has a block that it did not have before. */
function powerInWords() {
  const { playing, stored, preset } = offline;
  const before = stored[preset].blocks.map((b) => b.name);
  const hasMore = playing.blocks.some(({ name }) => {
    const at = before.indexOf(name);
    if (at >= 0) before.splice(at, 1);
    return at < 0;
  });
  return hasMore && !isOneBlock(playing) ? ` ${POWER}` : "";
}
/* What is said for a few seconds, and names and pictures of gear. */

let messageTimer = 0;

/** Say something for a few seconds. What went wrong, or is lost, has another color than what `isGood`. */
function say(text, isGood = false) {
  $("message").classList.toggle("good", isGood);
  placeMessage();
  write("message", asOnPedal(text)); // not read aloud again if it is still the same
  $("message").hidden = false;
  clearTimeout(messageTimer);
  messageTimer = setTimeout(() => { $("message").hidden = true; }, 5000);
}

$("message").onclick = () => { $("message").hidden = true; };

/** Have what is said in the sheet or question that is open, as anything outside is behind it. */
function placeMessage() {
  const place = [...document.querySelectorAll("dialog[open]")].at(-1) ?? document.body;
  if ($("message").parentNode !== place) place.append($("message"));
}
// This is not passed up from a dialog, so it has to be caught on the way down.
document.addEventListener("close", placeMessage, true);

/* ---------- Drawing ---------- */

/** Show everything as HX Edit does: Line 6's names and drawings, and no descriptions, as it has none. */
let asLine6 = recall("line6-names") === "yes";

/** Real gear first. Helix's own name goes underneath, to match the pedal's screen. */
const title = (model) => (asLine6 ? model.name : model.based_on ?? model.name);
const helixName = (model) => (model.based_on && !asLine6 ? `Helix: ${model.name}` : "");
const imageOf = (model) => (asLine6 ? model.drawing : model.picture);
const addressOf = (file) => `/pictures/${encodeURIComponent(file)}`;

/** A list, so that a model without a picture adds nothing. Its name is always next to it, so it needs
 *  no description. */
function picture(model) {
  // Line 6 has no drawings of microphones, and not every one has a photo.
  const src = imageOf(model) ? addressOf(imageOf(model)) : model.category === MICROPHONE && "/microphone.svg";
  return src ? [element("img", { className: "picture", alt: "", loading: "lazy", src })] : [];
}

/** Reuse a container's buttons, so a redraw never takes one from under a finger. */
function reuse(container, count) {
  while (container.children.length > count) container.lastChild.remove();
  while (container.children.length < count) container.append(element("button", { type: "button" }));
  return [...container.children];
}
/* The Live page: the preset, its snapshots, and its blocks as a row or a board. */

/** On its own, because a preset can be renamed while nothing else changes. */
function drawName() {
  drawNote();
  $("slot").textContent = asOnPedal(presets[state.preset]?.label ?? "");
  $("name").textContent = presets[state.preset]?.name;
}

/** Draw everything that depends on the state of the pedal. */
function draw() {
  $("viewing").hidden = !state.read_only;
  $("previous").hidden = $("next").hidden = state.read_only;
  document.body.classList.toggle("read-only", state.read_only);
  drawBackups();
  drawFiles();
  drawSettings();
  drawResponses();
  if (pageNow() === "firmware") drawFirmware();
  if (onPresets()) followPreset();
  if (state.preset === toShow) openPage("sound");
  drawMoving();
  const preset = presets[state.preset];
  if (state.problem || !preset) return;
  drawName();
  $("edited").hidden = !state.edited;
  write("edited", state.comparing ? " · Saved version" : " · Edited");
  $("simulator").hidden = !state.simulated || Boolean(offline);
  drawDamage();
  drawEditedHere();
  drawUnsaved();
  drawSave(preset);
  drawSteps();
  if (state.epoch !== renamingEpoch) $("rename").close();
  // The answer would be about somebody else's edits, or about none.
  if (state.epoch !== wantedEpoch || !state.edited) $("discard").close();
  if ($("discard").open) drawDiscard();
  if (state.epoch !== removingEpoch) $("remove").close();
  if (state.epoch !== toKeep.epoch) $("keep-block").close();
  if (deletingEpoch !== null && state.epoch !== deletingEpoch) $("delete").close();
  $("open-versions").hidden = !state.backups;
  $("open-copy").disabled = isNew(preset) && !state.blocks.length; // nothing to copy
  if (state.preset !== versionsOf) $("versions").close();
  drawVersions();
  drawTries();
  tellSurprise();
  if (state.preset !== copyOf) $("copy").close();
  tellOutcome();
  tellDropped();
  $("open-delete").disabled = isNew(preset) && !state.blocks.length; // empty already
  if (state.epoch !== asked.epoch || state.snapshot !== asked.snapshot) $("snapshot").close();
  if (state.epoch !== dividing.epoch) $("paths").close();
  drawSnapshots();

  const last = openIn;
  if (last !== state.preset) {
    openIn = state.preset;
    open.clear();
  }
  drawStage();
  drawChain();
  drawPieces();
  drawAssign();
  if (last !== null && last !== state.preset && !$("sound").hidden) {
    // The short way round, as the first comes after the last.
    const ahead = (state.preset - last + presets.length) % presets.length;
    slideIn(["name", "snapshots", "chain", "pieces"], ahead <= presets.length / 2);
  }
  const added = awaited?.();
  if (added) {
    reveal(added.id);
    awaited = null;
  }
  tempo.show(state.tempo);
}

let bringing = false; // changes from before were asked for, and do not play yet
let leaving = false; // they are to stay where they are, and the pedal has not heard of that yet

/** Offer what was not saved before the pedal was switched off. Other changes come first, or they would be lost. */
function drawUnsaved() {
  const { unsaved } = state;
  if (bringing && !unsaved) {
    bringing = false;
    say("Your changes are back. Save to keep them.", true);
  }
  if (leaving && !unsaved) {
    leaving = false;
    say("They are kept under Earlier versions of that preset.", true);
  }
  $("unsaved").hidden = !unsaved;
  if (!unsaved) return;
  const { index, name, taken } = unsaved;
  const place = asOnPedal(presets[index].label);
  const isElsewhere = index !== state.preset;
  const loads = isElsewhere ? ` Bringing them back loads ${place}.` : "";
  const where = isElsewhere ? `${place} ${name} has unsaved changes` : "Unsaved changes";
  // Saving those here would replace what the old ones belong to.
  const first = isElsewhere ? "save or undo" : "undo";
  const next = state.edited ? ` To bring them back, first ${first} what you just changed.`
    : loads;
  write("unsaved-text", `${where} from ${when(taken)}.${next}`);
  $("bring-back").disabled = state.edited;
}
/** Say which it is to be. Only the last answer counts. */
function decide(wanted) {
  if (isHeld()) return;
  const isSent = send({ type: "bring_back", wanted });
  bringing = isSent && wanted;
  leaving = isSent && !wanted;
}
$("leave-unsaved").onclick = () => decide(false);
$("bring-back").onclick = () => decide(true);

/** What somebody called a snapshot. The pedal calls each SNAPSHOT 1 and so on, which says no more than its number. */
const ownName = (name, index) => (name.toUpperCase() === `SNAPSHOT ${index + 1}` ? "" : name);

/** A button for each snapshot of the preset. */
function drawSnapshots() {
  reuse($("snapshots"), state.snapshots.length).forEach((button, index) => {
    const name = ownName(state.snapshots[index], index);
    button.replaceChildren(
      element("span", { className: "number", textContent: `S${index + 1}` }),
      ...name ? [element("span", { className: "own", textContent: name })] : [],
    );
    button.ariaPressed = String(index === state.snapshot);
    button.onclick = () => edit({ type: "select_snapshot", index });
    button.disabled = state.read_only;
  });
}

/** The blocks as the pedal counts them, without the cabs that share an amp's. */
const wholeBlocks = () => state.blocks.filter((b) => b.part_of === null);

/** An amp and its cab can share a block. The pedal shows that as one, so do we. */
const partsOf = (block) => state.blocks.filter((b) => b.part_of === block.id);

/** What a block is, saying of an amp whether its cab is included. */
function kindOf(block) {
  if (block.part_of !== null) return "Included cab";
  if (partsOf(block).length) return "Amp + Cab";
  return block.category === "amp" ? "Amp only" : KINDS[block.category];
}
/** These are easily taken for one another, so they always say which they are. */
const alike = (block) => ["amp", "preamp", "cab"].includes(block.category);

/** Stands for the place before the first block, which is none of the pedal's. */
const BEGIN = { id: "", lane: 0, position: -1 };

/** The row of blocks, with the free places between them. */
function drawChain() {
  const blocks = wholeBlocks();
  if (moving?.epoch !== state.epoch) moving = null;
  // Moved, or no longer possible. Either way the places are what the pedal says.
  if (carried && (carried.epoch !== state.epoch || state.read_only)) stopCarrying();
  const mover = moving && blocks.find((b) => b.id === moving.block);
  $("moving").hidden = !mover;
  write("moving-text", mover ? `Tap where ${title(mover)} should go.` : "");
  // Places come from the pedal. Without a list of models there is nothing to add.
  const free = state.read_only || !(mover || models.length) ? [] : state.spots;
  const fork = forkOf(blocks);
  // On a board pedals go from row to row, with one free place. Two paths need lines of their own.
  const wraps = look === "board" && !fork;
  const spots = wraps ? [...free].sort((a, b) => a.position - b.position).slice(-1) : free;
  $("chain").classList.toggle("wraps", wraps);
  const had = $("chain").contains(document.activeElement) ? document.activeElement.dataset.place : null;
  const hadBegin = Boolean($("chain").querySelector(".begin"));
  $("empty").hidden = blocks.length > 0;
  $("cannot-add").hidden = !keepsEdits() || Boolean(newBlocks);
  const canAdd = !(offline && !canBuild()) && !state.read_only && models.length > 0;
  $("full").hidden = !canAdd || !blocks.length || state.spots.length > 0;
  $("chain").hidden = blocks.length + spots.length === 0;
  // Close up empty columns, but keep parallel blocks lined up.
  const columns = [...new Set([...blocks, ...spots].map((b) => b.position))].sort((a, b) => a - b);
  // In the order they are met, for anyone moving through them by keyboard.
  const tiles = [...blocks, ...spots].sort((a, b) => a.lane - b.lane || a.position - b.position);
  // Room to add something at the start, where the pedal seldom has a free place: the others then move up.
  // It stays while a block is moved, or the keyboard would be on another one afterwards.
  const begins = models.length > 0 && !fork && spots.length > 0 && !spots.includes(tiles[0]);
  if (begins) {
    tiles.unshift(BEGIN);
    columns.unshift(BEGIN.position);
  }
  const widths = columns.map((c) => (blocks.some((b) => b.position === c) ? "108px" : "52px"));
  $("chain").style.gridTemplateColumns = wraps ? "" : widths.join(" ");
  $("chain").classList.toggle("forked", Boolean(fork));
  if (fork) {
    // Lines of the grid count from 1.
    const line = (position) => columns.filter((c) => c < position).length + 1;
    $("chain").style.setProperty("--split", line(fork.split));
    $("chain").style.setProperty("--join", line(fork.join));
  }
  $("open-paths").hidden = Boolean(offline) || state.read_only || !blocks.length;
  write("open-paths", fork ? "Change paths…" : "Split paths…");
  reuse($("chain"), tiles.length).forEach((button, i) => {
    const tile = tiles[i];
    button.dataset.place = tile.id;
    button.disabled = state.read_only && look !== "board";
    button.style.gridColumn = wraps ? "" : columns.indexOf(tile.position) + 1;
    button.style.gridRow = wraps ? "" : tile.lane + 1;
    if (tile === BEGIN) {
      drawBegin(button, tiles[1], spots, mover);
    } else if (spots.includes(tile)) {
      const before = tiles.slice(0, i).findLast((b) => b.lane === tile.lane && blocks.includes(b));
      drawSpot(button, tile, before, mover);
    } else {
      drawBlock(button, tile, mover);
    }
  });
  // All others move by one place then. The keyboard stays with the block it was on.
  if (had && begins !== hadBegin) $("chain").querySelector(`[data-place="${had}"]`)?.focus({ preventScroll: true });
}

/** The way to add something before the `first` block, or to put the `mover` there. */
function drawBegin(button, first, spots, mover) {
  button.ariaPressed = null; // it may have been a block before
  button.className = "block begin";
  if (button.dataset.shown !== "+") {
    button.dataset.shown = "+";
    button.textContent = "+";
  }
  if (mover) {
    button.ariaLabel = mover === first ? `Leave ${title(first)} at the start` : "Move it to the start";
    button.dataset.says = mover === first ? "Leave it at the start" : "Move it to the start";
    button.onclick = () => moveTo(first.id);
  } else {
    button.ariaLabel = "Add a block at the start";
    button.dataset.says = "Add at the start";
    button.onclick = () => openModels({ spot: spots.at(-1).id, before: first.id, epoch: state.epoch });
  }
}

/** A free place, after the block `before` it, if any. Something can be added there, or the `mover` put. */
function drawSpot(button, spot, before, mover) {
  button.ariaPressed = null; // it may have been a block before
  button.className = "block add";
  if (button.dataset.shown !== "+") {
    button.dataset.shown = "+";
    button.textContent = "+";
  }
  const where = before ? `after ${title(before)}` : "at the start";
  button.ariaLabel = mover ? `Move it to the free place ${where}` : `Add a block ${where}`;
  button.onclick = () => (mover ? moveTo(spot.id) : openModels({ spot: spot.id, epoch: state.epoch }));
}

/** A block, which a tap switches on or off, or gives its place to the `mover`. */
function drawBlock(button, block, mover) {
  const { id, enabled } = block;
  button.className = enabled ? "block" : "block off";
  button.classList.toggle("moving", mover === block);
  button.classList.toggle("lifted", carried?.from.nodes[0] === button && !carried.dropped);
  button.style.setProperty("--tint", `var(--${block.category})`);
  const kind = enabled ? kindOf(block) : alike(block) ? `${kindOf(block)}, off` : "Off";
  // News comes many times a second while a knob moves. Leave pictures be.
  const shown = `${title(block)}/${imageOf(block)}/${kind}`;
  if (button.dataset.shown !== shown) {
    button.dataset.shown = shown;
    button.replaceChildren(
      ...picture(block),
      element("span", { className: "title", textContent: title(block) }),
      element("span", { className: "kind", textContent: kind }),
      element("span", { className: "stomp" }),
    );
  }
  if (mover) {
    button.ariaPressed = null;
    button.ariaLabel = mover === block ? `Leave ${title(block)} where it is` : `Move it to where ${title(block)} is`;
    button.onclick = () => moveTo(id);
  } else {
    const isOnBoard = look === "board";
    button.ariaPressed = String(isOnBoard ? onBoard() === block : enabled);
    button.ariaLabel = null;
    button.onclick = (event) => {
      if (isOnBoard && !event.target.closest(".stomp")) pick(block);
      else if (!state.read_only) edit({ type: "set_enabled", block: id, enabled: !enabled });
    };
  }
}

/** Show the knobs of this block on the board. */
function pick({ id, name }) {
  picked = { id, name, epoch: state.epoch };
  drawChain();
  drawPieces();
}

/** The block on the board whose knobs show. The pedal may number it anew when something changes. */
function onBoard() {
  const blocks = inOrder();
  return blocks.find((b) => picked?.epoch === state.epoch && b.id === picked.id)
    ?? blocks.find((b) => b.name === picked?.name) ?? blocks[0];
}

/** Give a block another place, or leave it where it is. */
function moveTo(place) {
  const { block, epoch } = moving;
  moving = null;
  if (place !== block) {
    open.clear(); // the pedal numbers blocks by their place
    send({ type: "move_block", epoch, block, to: place });
  }
  draw();
}
$("cancel-move").onclick = () => moveTo(moving.block);
/* Pressing and holding something to carry it somewhere else: a block, a preset or a song. */

/* Press and hold a block to carry it somewhere else, along the row or up and down
   the cards, a preset to another slot in the list, or a song up and down its set list.
   A swipe still scrolls. */

const HOLD = 300; // how long to press before a block lifts
const STRAY = 10; // how far a finger can wander and still be holding
const AWAY = 80; // letting go this far above or below changes nothing
const EDGE = 44; // carrying a block this close to the end scrolls to the rest
const ANSWER = 4000; // the pedal has answered long before, or will not

let pressed = null; // a finger on a block or preset that has not lifted yet
let carried = null; // the block or preset that is on its way
let swallow = false; // letting go of what is carried is not a tap
let tapped = null; // the preset load a tap began in, as it is not meant for the next one

for (const strip of [$("chain"), $("pieces"), $("preset-list"), $("song-list")]) {
  strip.addEventListener("pointerdown", (event) => press(event, strip));
  // Or it would scroll away under the finger that carries something.
  strip.addEventListener("touchmove", (event) => { if (carried) event.preventDefault(); }, { passive: false });
  // Some browsers have their own uses for holding or dragging a picture.
  for (const own of ["contextmenu", "dragstart"]) {
    strip.addEventListener(own, (event) => { if (pressed || carried) event.preventDefault(); });
  }
  strip.addEventListener("click", (event) => {
    // From a keyboard, detail is 0.
    // A preset or song in a list is the same one, whatever is playing.
    const isLate = ![$("preset-list"), $("song-list")].includes(strip) && tapped !== state.epoch;
    if (event.detail && (swallow || isLate)) event.stopPropagation();
  }, true);
}

/** Note a finger or mouse button on a block or preset, which may turn out to lift it. */
function press(event, strip) {
  swallow = false;
  tapped = state?.epoch;
  // A card is held by its name. The rest of it has uses of its own.
  const held = event.target.closest(".block:not(.add, .begin), .toggle, [data-index], [data-song]");
  if (!held || carried || !event.isPrimary || event.button || state.read_only) return;
  const isAlone = strip === $("pieces") && look === "board"; // the only card there
  if (strip === $("preset-list") ? isDeleting || keepsEdits() : moving || isAlone) return;
  pressed = {
    strip, node: held.closest(".block, .piece, .slot-tile, .song"), epoch: state.epoch,
    pointer: event.pointerId, mouse: event.pointerType === "mouse", x: event.clientX, y: event.clientY,
  };
  if (!pressed.mouse) pressed.timer = setTimeout(lift, HOLD);
}

addEventListener("pointermove", (event) => {
  const { pointerId, clientX: x, clientY: y } = event;
  if (pressed?.pointer === pointerId && Math.hypot(x - pressed.x, y - pressed.y) >= STRAY) {
    // A mouse has no other use for this. A finger is scrolling.
    if (pressed.mouse) lift();
    else letGo();
  }
  if (carried?.pointer === pointerId) carry(x, y);
});
for (const end of ["pointerup", "pointercancel"]) {
  addEventListener(end, (event) => {
    letGo();
    if (carried?.pointer === event.pointerId) putDown(end === "pointerup");
  });
}
addEventListener("keydown", (event) => { if (carried && event.key === "Escape") putDown(false); });

/** It was not for lifting after all, or has done so. */
function letGo() {
  clearTimeout(pressed?.timer);
  pressed = null;
}

/** Take what is pressed off the page, to follow the finger. */
function lift() {
  const { strip, node, pointer, x, y, epoch } = pressed;
  letGo();
  if (!node.isConnected) { // the list was drawn again under the finger, and what is there now was not chosen
    swallow = true;
    return;
  }
  if (epoch !== state.epoch || state.read_only) return;
  const isSong = strip === $("song-list");
  const upright = isSong || strip === $("pieces");
  const listed = strip === $("preset-list");
  const wraps = strip.classList.contains("wraps");
  const tiles = listed ? slotsIn(strip) : isSong ? songsIn(strip) : placesIn(strip);
  const from = tiles.find((tile) => tile.nodes.includes(node));
  const box = node.getBoundingClientRect();
  const ghost = upright ? headsOf(from) : listed ? element("div", { className: "bank" }, node.cloneNode(true))
    : node.cloneNode(true);
  ghost.inert = true;
  ghost.classList.add("ghost");
  Object.assign(ghost.style, { width: `${from.width}px`, height: upright ? "" : `${box.height}px` });
  document.body.append(ghost);
  // An open card is taller than what is carried of it.
  const part = upright ? ghost.children[from.nodes.indexOf(node)] : ghost;
  const inX = x - box.x + (upright ? part.offsetLeft : 0);
  const inY = upright ? part.offsetTop + Math.min(y - box.y, part.offsetHeight) : y - box.y;
  carried = {
    strip, upright, listed, isSong, wraps, pointer, epoch, tiles, from, to: from, ghost, startX: x, startY: y, inX, inY,
  };
  swallow = true;
  strip.classList.add("carrying");
  for (const own of from.nodes) own.classList.add("lifted");
  carry(x, y);
  creep();
}

/** Every place in the row or the list of cards, as it is before anything makes room. */
function placesIn(strip) {
  const start = strip.getBoundingClientRect();
  const tiles = [];
  for (const child of strip.children) {
    if (child.classList.contains("begin")) continue; // nothing can be moved there
    if (child.classList.contains("included")) {
      tiles.at(-1).nodes.push(child); // a cab goes where its amp goes
      continue;
    }
    const { x, y, width, height } = child.getBoundingClientRect();
    const id = Number(child.dataset.place);
    const { lane } = [...state.blocks, ...state.spots].find((b) => b.id === id);
    tiles.push({
      id, lane, nodes: [child], free: child.classList.contains("add"),
      x: x - start.x + strip.scrollLeft, y: y - start.y, width, height,
    });
  }
  return tiles;
}

/** Every slot in the list of presets that is on screen. */
function slotsIn(list) {
  const start = list.getBoundingClientRect();
  return [...list.querySelectorAll(".slot-tile")].map((node) => {
    const { x, y, width, height } = node.getBoundingClientRect();
    const id = Number(node.firstChild.dataset.index);
    return { id, nodes: [node], x: x - start.x, y: y - start.y, width, height };
  });
}

/** Every song in the set list. */
function songsIn(list) {
  const start = list.getBoundingClientRect();
  return [...list.children].map((node) => {
    const { x, y, width, height } = node.getBoundingClientRect();
    return { id: Number(node.firstChild.dataset.song), nodes: [node], x: x - start.x, y: y - start.y, width, height };
  });
}

/** What is carried of a song, or of a card: its name and switch, and those of a cab that comes along. */
function headsOf(tile) {
  const { className } = tile.nodes[0].parentNode;
  const heads = element("div", { className }, ...tile.nodes.map((node) => node.cloneNode(true)));
  for (const extra of heads.querySelectorAll(".piece > [id], .actions > :not(.switch)")) extra.remove();
  return heads;
}

/** Follow the finger, and show where it would go. */
function carry(x, y) {
  if (carried.dropped) return;
  Object.assign(carried, { x, y });
  const { strip, upright, listed, wraps, tiles, from, ghost, startX, inX, inY } = carried;
  ghost.style.translate = `${(upright ? startX : x) - inX}px ${y - inY}px`; // cards only go up and down
  const row = strip.getBoundingClientRect();
  carried.away = y < row.top - AWAY || y > row.bottom + AWAY;
  // By the middle of the block, wherever it is being held.
  const middleX = x - inX + from.width / 2 - row.x + strip.scrollLeft;
  const middleY = y - inY + from.height / 2 - row.y;
  // The nearest path or row first, then the nearest place along it. Cards go by their
  // tops, as an open one is much taller than the others.
  const far = (tile) => (upright ? Math.abs(tile.y - (y - inY - row.y))
    : Math.abs(tile.y + tile.height / 2 - middleY) * 1000 + Math.abs(tile.x + tile.width / 2 - middleX));
  // On the bar that adds something there, while there is one
  const isAtStart = wraps && strip.querySelector(".begin") && y - row.y < tiles[0].y;
  const nearest = () => tiles.reduce((best, tile) => (far(tile) < far(best) ? tile : best));
  const to = carried.away ? from : isAtStart ? tiles[0] : nearest();
  if (to === carried.to) return;
  carried.to = to;
  if (listed) markTarget();
  else makeRoom();
}

/** Point out the slot a preset would go to. What happens to the one there is asked afterwards. */
function markTarget() {
  const { tiles, from, to } = carried;
  for (const tile of tiles) tile.nodes[0].classList.toggle("target", tile === to && to !== from);
}

/** Show the places as they would be: the same way as the pedal does it. */
function makeRoom() {
  const { strip, upright, wraps, tiles, from, to } = carried;
  if (upright) {
    restack();
    return;
  }
  if (wraps) {
    const order = [...tiles];
    order.splice(tiles.indexOf(to), 0, ...order.splice(tiles.indexOf(from), 1));
    order.forEach((tile, i) => {
      tile.nodes[0].style.translate = `${tiles[i].x - tile.x}px ${tiles[i].y - tile.y}px`;
    });
    return;
  }
  const step = from.width + parseFloat(getComputedStyle(strip).columnGap);
  const right = to.x > from.x;
  for (const tile of tiles) {
    let [x, y] = [0, 0];
    if (tile === from) {
      x = (right && to.lane === from.lane ? to.x + to.width - from.width : to.x) - from.x;
      y = to.y - from.y;
    } else if (to.lane !== from.lane) {
      if (tile === to && !to.free) [x, y] = [from.x - to.x, from.y - to.y]; // they change places
    } else if (tile.lane === from.lane && !(tile === to && to.free)) {
      if (right && tile.x > from.x && tile.x <= to.x) x = -step;
      if (!right && tile.x < from.x && tile.x >= to.x) x = step;
    }
    tile.nodes[0].style.translate = `${x}px ${y}px`;
  }
}

/** The same for the cards, which are not all as tall. */
function restack() {
  const { strip, tiles, from, to } = carried;
  const order = [...tiles];
  const [old, now] = [tiles.indexOf(from), tiles.indexOf(to)];
  if (from.lane === to.lane) order.splice(now, 0, ...order.splice(old, 1));
  else [order[old], order[now]] = [to, from]; // they change places
  const gap = parseFloat(getComputedStyle(strip).rowGap);
  let top = 0;
  for (const { nodes, y } of order) {
    for (const node of nodes) {
      node.style.translate = `0px ${top - y}px`;
    }
    top += nodes.reduce((sum, node) => sum + node.offsetHeight + gap, 0);
  }
}

/** Scroll the row, or the page, while something is held at the end of it. */
function creep() {
  if (!carried || carried.dropped) return;
  const { strip, upright, listed, wraps, x, y, startX, startY, away } = carried;
  const row = strip.getBoundingClientRect();
  const isDown = upright || listed || wraps;
  const top = listed ? Math.max($("presets-head").getBoundingClientRect().bottom, 0) : 0;
  const [at, start, first, last] = isDown ? [y, startY, top + EDGE, $("bottom-bar").getBoundingClientRect().top - EDGE]
    : [x, startX, Math.max(row.left, 0) + EDGE, Math.min(row.right, innerWidth) - EDGE];
  let past = Math.min(at - first, 0) + Math.max(at - last, 0);
  // The page goes on beyond them, but there is nowhere to go there.
  if (isDown && (past < 0 ? row.top > first : row.bottom < last)) past = 0;
  if (past && !away && Math.abs(at - start) > STRAY) {
    const by = clamp(past / 4, -12, 12);
    if (isDown) scrollBy(0, by);
    else strip.scrollLeft += by;
    carry(x, y);
  }
  requestAnimationFrame(creep);
}

/** Let go of what is carried. It goes back unless it is to `keep` its new place. */
function putDown(keep) {
  const { tiles, from, to, epoch, ghost, listed, isSong } = carried;
  if (!keep || to === from || listed || isHeld()) {
    stopCarrying();
    if (listed && keep && to !== from) askToMove(from.id, to.id);
    return;
  }
  // It stays where it was put until the pedal says where it is.
  carried.dropped = true;
  carried.timer = setTimeout(stopCarrying, ANSWER);
  ghost.remove();
  for (const node of from.nodes) node.classList.remove("lifted");
  if (isSong) send({ type: "move_song", setlist: shownList, song: from.id, to: tiles.indexOf(to) });
  else send({ type: "move_block", epoch, block: from.id, to: to.id });
}

/** Put everything back as the pedal last said. */
function stopCarrying() {
  letGo();
  if (!carried) return;
  const { strip, ghost, tiles, from, timer, dropped, isSong } = carried;
  carried = null;
  clearTimeout(timer);
  if (dropped && !isSong) open.clear(); // the pedal numbers blocks by their place
  ghost.remove();
  strip.classList.remove("carrying");
  for (const node of from.nodes) node.classList.remove("lifted");
  for (const node of tiles.flatMap((tile) => tile.nodes)) {
    node.style.translate = "";
    node.classList.remove("target");
  }
}
/* A card for each amp and effect of the preset, with its knobs. */

/** One card for each amp and effect, in the order the sound meets them. */
function drawPieces() {
  const shown = look === "board" ? [onBoard()].filter(Boolean)
    : wholeBlocks().sort((a, b) => a.lane - b.lane || a.position - b.position);
  const blocks = shown.flatMap((b) => [b, ...partsOf(b)]);
  for (const id of open) if (!blocks.some((b) => b.id === id)) open.delete(id);
  const heldAt = swapping && arrowsAt(swapping.block);
  settleSwap();
  // Built again only when the block is another one, never from under a finger.
  const kept = new Map(blocks.map((block) => {
    const key = `${state.epoch}/${block.id}/${block.name}`;
    return [key, pieces.get(key) ?? piece(block)];
  }));
  const focused = $("pieces").contains(document.activeElement) ? document.activeElement : null;
  const at = [...$("pieces").children].findIndex((node) => node.contains(focused));
  const isSamePreset = piecesIn === state.preset;
  piecesIn = state.preset;
  if ([...kept.keys()].join() !== [...pieces.keys()].join()) {
    $("pieces").replaceChildren(...[...kept.values()].map((p) => p.node));
  }
  pieces = kept;
  blocks.forEach((block, i) => [...pieces.values()][i].show(block));
  if (focused && isSamePreset && document.activeElement === document.body) keepPlace(focused, at);
  // The next amp's name may take a line more or less, and the arrows stay under the finger.
  const isAt = heldAt && arrowsAt(blocks.find((b) => b.id === heldAt.id));
  if (isAt) scrollBy({ top: isAt.top - heldAt.top, behavior: "instant" });
}

/** Give the keyboard its place among the cards back, or that of the card which is there now. */
function keepPlace(focused, at) {
  const cards = [...$("pieces").children];
  const { step } = focused.dataset;
  const arrow = step ? cards[at]?.querySelector(`[data-step="${step}"]`) : null;
  const next = focused.isConnected ? focused
    : arrow ?? cards[Math.min(at, cards.length - 1)]?.querySelector(":is(.toggle, .switch):not(:disabled)")
      ?? $("chain").querySelector(".add");
  next?.focus({ preventScroll: true });
  if (next?.matches(":focus-visible")) next.scrollIntoView({ block: "nearest" });
}

/** Make the card of a block. Its `show` keeps it up to date. */
function piece(block) {
  const { epoch } = state;
  const name = title(block);
  const body = element("div", { id: `piece-${block.id}` });
  const kind = element("span", { className: "tag", hidden: !alike(block) });
  const assignedInShort = element("span", { className: "helix" });
  const toggle = element("button", { type: "button", className: "toggle" },
    ...picture(block),
    element("span", { className: "titles" }, kind,
      element("span", { className: "piece-name", textContent: name }),
      element("span", { className: "helix", textContent: helixName(block) }),
      assignedInShort));
  toggle.setAttribute("aria-controls", body.id);
  const change = element("button", { type: "button", className: "option-row change" });
  change.setAttribute("aria-haspopup", "dialog");
  const assigned = element("span", { className: "what" });
  const assign = element("button", { type: "button", className: "option-row change" },
    element("span", {}, "Footswitches and pedals", assigned),
    element("span", { ariaHidden: "true", textContent: "›" }));
  assign.setAttribute("aria-haspopup", "dialog");
  assign.onclick = () => openAssign(block);
  const about = element("button", { type: "button", className: "option-row change" },
    element("span", {}, `About this ${block.category}`,
      element("span", {
        className: "what",
        // The stories and what the knobs do go with the real names.
        textContent: asLine6 ? "Its knobs, and which presets have it" : "What it is, and what each knob does",
      })),
    element("span", { ariaHidden: "true", textContent: "›" }));
  about.setAttribute("aria-haspopup", "dialog");
  about.onclick = () => showDetails(modelOf(block));
  const keep = element("button", { type: "button", className: "option-row change", hidden: !canBeKept(block) },
    element("span", {}, "Keep for other presets…",
      element("span", { className: "what", textContent: "With its knobs as they are now" })),
    element("span", { ariaHidden: "true", textContent: "›" }));
  keep.setAttribute("aria-haspopup", "dialog");
  keep.onclick = () => askToKeep(block);
  toggle.onclick = () => {
    if (!open.delete(block.id)) open.add(block.id);
    resize(node, drawPieces);
  };
  const { power, move, remove } = actions(block, name, epoch);
  // A cab that shares its amp's block is switched, moved and removed with the amp.
  const isWhole = block.part_of === null;
  const node = element("div", { className: isWhole ? "piece" : "piece included" },
    element("div", { className: "piece-head" }, element("h2", {}, toggle),
      ...isWhole ? [power] : []),
    body);
  // What is done now and then comes after the knobs, which a card is opened for.
  const foot = element("div", { className: "foot" }, move, remove);
  node.dataset.place = block.id;
  node.style.setProperty("--tint", `var(--${block.category})`);

  const stepper = ampStepper();
  const hasStepper = isWhole && isAmp(block);
  const more = moreKnobs(block, () => resize(node, drawPieces));
  let controls = null; // made when first opened
  const makeControls = (params) => {
    const isLocked = ({ id }) => isForSnapshots(block.id, id);
    controls = params.map((param) => control(param, state.read_only || isLocked(param),
      (value) => send({ type: "set_param", epoch, block: block.id, param: param.id, value })));
    params.forEach((param, i) => {
      const textContent = "Snapshots change this knob, so it needs the pedal.";
      if (!isLocked(param)) return;
      controls[i].node.classList.add("for-snapshots");
      controls[i].node.append(element("p", { className: "helix", textContent }));
    });
    // On top, where they stay under the finger however many knobs the next amp has.
    body.replaceChildren(...hasStepper ? [stepper.node] : [],
      ...speaker(block, controls), ...more.arrange(controls.map((c) => c.node)),
      change, assign, ...isAmp(block) && modelOf(block) ? [about] : [], keep, foot);
  };
  return {
    node,
    show(now) {
      const isOnBoard = look === "board"; // where the card of what is picked is always open
      const isOpen = isOnBoard || open.has(now.id);
      toggle.disabled = isOnBoard;
      toggle.ariaExpanded = isOnBoard ? null : String(isOpen);
      kind.textContent = kindOf(now);
      body.hidden = !isOpen;
      // An open card has a row for it.
      assignedInShort.hidden = isOpen || !assignedTo(now.id).length;
      assignedInShort.textContent = `Assigned: ${assignedInWords(now)}`;
      remove.hidden = !isOpen || state.read_only;
      foot.hidden = !isWhole || remove.hidden;
      move.hidden = remove.hidden || wholeBlocks().length + state.spots.length < 2;
      node.classList.toggle("off", !now.enabled);
      power.textContent = now.enabled ? "On" : "Off";
      power.ariaChecked = String(now.enabled);
      power.disabled = state.read_only;
      power.onclick = () => edit({ type: "set_enabled", block: now.id, enabled: !now.enabled });
      if (!isOpen) return;
      if (!controls) makeControls(now.params);
      assigned.textContent = assignedInWords(now);
      const others = isWhole ? othersLike(now) : [];
      more.show(now);
      stepper.show(now, () => openModels({ block: now, epoch }, others));
      change.hidden = !others.length || (hasStepper && !stepper.node.hidden); // which has a way to all of them
      if (!change.hidden && !change.hasChildNodes()) {
        const what = `${others[0].category}, ${others.length} to choose from`;
        change.append(
          element("span", {}, "Change to another", element("span", { className: "what", textContent: what })),
          element("span", { ariaHidden: "true", textContent: "›" }),
        );
        change.onclick = () => openModels({ block: now, epoch }, others);
      }
      now.params.forEach((param, i) => controls[i].show(param.value, param.text));
    },
  };
}

/** What an amp has that few people turn. The names are the same in all of them. */
const SELDOM = ["Sag", "Hum", "Ripple", "Bias", "Bias X"];
let showsSeldom = recall("more-knobs") === "yes"; // for every amp, as whoever wants them wants them always

/** A row that shows and hides what few people turn on this block, if it has that. `redraw` is for a tap on it. */
function moreKnobs({ id, category, params }, redraw) {
  const seldom = ["amp", "preamp"].includes(category) ? params.filter((p) => SELDOM.includes(p.name)) : [];
  const names = element("span", { className: "what" });
  const title = element("span");
  const row = element("button", { type: "button", className: "option-row change more-knobs" },
    element("span", {}, title, names),
    element("span", { ariaHidden: "true", textContent: "›" }));
  row.onclick = () => {
    showsSeldom = !showsSeldom;
    remember("more-knobs", showsSeldom ? "yes" : "no");
    redraw();
  };
  const group = element("div", { id: `seldom-${id}`, className: "seldom" });
  row.setAttribute("aria-controls", group.id);
  return {
    /** The controls in their order, with those behind the row. */
    arrange(nodes) {
      if (seldom.length < 2) return nodes;
      const isSeldom = (_, i) => seldom.includes(params[i]);
      group.replaceChildren(...nodes.filter(isSeldom));
      return [...nodes.filter((node, i) => !isSeldom(node, i)), row, group];
    },
    show(block) {
      group.hidden = !showsSeldom;
      row.ariaExpanded = String(showsSeldom);
      title.textContent = showsSeldom ? "Fewer knobs" : `${seldom.length} more knobs`;
      // What a pedal moves is not hidden without a word.
      names.textContent = seldom.map((param) => {
        const mover = assignedTo(block.id).find((a) => a.param === param.id);
        return mover ? `${param.name} (${moverInShort(mover.controller)})` : param.name;
      }).join(", ");
    },
  };
}
/* What footswitches, pedals and MIDI do to a block. */

/** HX Edit's colors for a footswitch, in its order. The first is that of what it does. */
const LIGHTS = ["Same as block", "White", "Red", "Dark orange", "Light orange", "Yellow", "Green", "Turquoise",
  "Blue", "Violet", "Pink", "Off"];
/** What can move a control, sorted by name. */
const MOVERS = [
  ...[1, 2].map((number) => ({ kind: "pedal", number })),
  ...[1, 2, 3, 4, 5, 6, 7, 8].map((number) => ({ kind: "footswitch", number })),
  { kind: "midi", number: 4 }, // as HX Edit begins with
  { kind: "snapshots" },
];
const MIDI_NUMBERS = Array.from({ length: 127 }, (_, i) => ({ value: i + 1, textContent: `CC ${i + 1}` }));

let assigning = null; // the block whose footswitches and pedals show, and the rows for them

/** What something that moves a control or switches a block is called. */
const moverName = ({ kind, number }) => ({
  pedal: `Expression pedal ${number}`, footswitch: `Footswitch ${number}`, midi: "MIDI", snapshots: "Snapshots",
})[kind];
/** The same in short, as on the pedal. */
const moverInShort = ({ kind, number }) => ({
  pedal: `EXP ${number}`, footswitch: `FS${number}`, midi: `CC ${number}`, snapshots: "Snapshots",
})[kind];
/** Its value in a menu. All MIDI controls are one choice there. */
const moverKey = (mover) => (["midi", "snapshots"].includes(mover.kind) ? mover.kind : `${mover.kind}-${mover.number}`);

const assignedTo = (id) => state.assignments.filter((a) => a.block === id);

/** What is assigned to a block, for its card. */
function assignedInWords(block) {
  const movers = new Set(assignedTo(block.id).map((a) => moverInShort(a.controller)));
  return [...movers].join(", ") || "Nothing assigned";
}

/** A menu with a name next to it. The first of its options is for none, if there is one. */
function namedMenu(name, options, change) {
  const select = element("select", { ariaLabel: name, disabled: state.read_only },
    ...options.map((option) => element("option", option)));
  select.onchange = () => change(select.value);
  return { select, node: element("div", { className: "param" }, element("span", { textContent: name }), select) };
}

/** Show what switches a block, and moves its controls. */
function openAssign(block) {
  const { epoch } = state;
  const { id } = block;
  const command = (type, more) => send({ type, epoch, block: id, ...more });
  const footswitch = namedMenu("Footswitch", [
    { value: "", textContent: "None" },
    ...[1, 2, 3, 4, 5, 6, 7, 8].map((value) => ({ value, textContent: `Footswitch ${value}` })),
  ], (value) => command("assign_switch", { number: Number(value) || null }));
  const midi = namedMenu("MIDI", [{ value: "", textContent: "None" }, ...MIDI_NUMBERS],
    (value) => command("assign_midi", { cc: Number(value) || null }));
  $("assign-title").textContent = title(block);
  $("bypass").hidden = block.part_of !== null; // a cab goes on and off with its amp
  $("bypass-rows").replaceChildren(footswitch.node, midi.node);
  const rows = block.params.map((param) => controlRow(param, isForSnapshots(id, param.id), command));
  $("control-rows").replaceChildren(...rows.map((row) => row.node));
  $("footswitch-list").replaceChildren();
  assigning = { id, epoch, footswitch, midi, rows, switches: new Map() };
  drawAssign();
  $("assign").showModal();
}

/** A row for one of a block's controls: what moves it, and from where to where. */
function controlRow(param, isLocked, command) {
  const change = (controller) => command("assign_control", { param: param.id, controller });
  const { select, node } = namedMenu(param.name, [
    { value: "", textContent: "None" },
    ...MOVERS.filter((mover) => isLocked || mover.kind !== "snapshots" || !keepsEdits())
      .map((mover) => ({ value: moverKey(mover), textContent: moverName(mover) })),
  ], (value) => change(MOVERS.find((mover) => moverKey(mover) === value) ?? null));
  select.disabled ||= isLocked;
  const cc = namedMenu(`MIDI number for ${param.name}`, MIDI_NUMBERS,
    (value) => change({ kind: "midi", number: Number(value) }));
  const ends = [["min", "From"], ["max", "To"]].map(([end, word]) => ({
    end,
    control: control({ ...param, name: `${param.name}: ${word.toLowerCase()}`, text: null }, state.read_only,
      (value) => command("set_travel", { param: param.id, end, value })),
  }));
  const help = element("p", { className: "helix", textContent: "Each knob or switch on MIDI gear sends a number, "
    + "called CC. Take the number of the one that should move this." });
  const more = element("div", { className: "travel" }, cc.node, ...ends.map((e) => e.control.node), help);
  return {
    node: element("div", {}, node, more),
    show(assignment) {
      const { controller, travel } = assignment ?? {};
      select.value = controller ? moverKey(controller) : "";
      more.hidden = !travel;
      cc.node.hidden = help.hidden = controller?.kind !== "midi";
      if (!cc.node.hidden) cc.select.value = controller.number;
      if (travel) for (const { end, control: { show: showEnd } } of ends) showEnd(travel[end], travel[`${end}_text`]);
    },
    param: param.id,
  };
}

/** How a footswitch behaves: its name, its light, and whether it has to be held. */
function footswitchCard({ number }, epoch) {
  const name = element("input", {
    className: "search", maxLength: 16, ariaLabel: `Name of footswitch ${number}`, placeholder: "Same as block",
    autocomplete: "off", spellcheck: false, disabled: state.read_only, enterKeyHint: "done",
  });
  let now = null; // as the pedal has it
  const set = (more) => send({ type: "set_footswitch", epoch, footswitch: { ...now, ...more } });
  name.onchange = () => set({ name: straight(name.value) || null });
  const names = byName(LIGHTS);
  const first = names.findIndex((option) => option.value === 0);
  const light = namedMenu("LED color", [...names.splice(first, 1), ...names], (value) => set({ color: Number(value) }));
  const type = choices({ name: "When pressed", options: ["Switches", "Works while held"] }, state.read_only,
    (value) => set({ momentary: value === 1 }));
  return {
    node: element("div", { className: "assign-rows" }, element("h4", { textContent: `Footswitch ${number}` }),
      element("div", { className: "param" }, element("span", { textContent: "Name" }), name), light.node, type.node,
      element("p", { className: "helix", textContent: "Switches: one press for on, the next for off. "
        + "Works while held: only as long as your foot is on it." })),
    show(footswitch) {
      now = footswitch;
      if (document.activeElement !== name) name.value = now.name ?? "";
      light.select.value = now.color;
      type.show(Number(now.momentary));
    },
  };
}

/** Bring what is assigned up to date, while it shows. */
function drawAssign() {
  if (!assigning) return;
  const { id, epoch, footswitch, midi, rows, switches } = assigning;
  if (state.epoch !== epoch) {
    $("assign").close();
    return;
  }
  const assigned = assignedTo(id);
  const switching = (kind) => assigned.find((a) => a.param === null && a.controller.kind === kind)?.controller;
  footswitch.select.value = switching("footswitch")?.number ?? "";
  midi.select.value = switching("midi")?.number ?? "";
  const pedal = switching("pedal");
  $("bypass-pedal").hidden = !pedal;
  $("bypass-pedal").textContent = pedal ? `${moverName(pedal)} switches it too. Change that on the pedal itself.` : "";
  for (const row of rows) row.show(assigned.find((a) => a.param === row.param));

  const used = new Set(assigned.filter((a) => a.controller.kind === "footswitch").map((a) => a.controller.number));
  const shown = state.footswitches.filter((f) => used.has(f.number));
  $("footswitches").hidden = !shown.length;
  for (const [number, { node }] of switches) {
    if (used.has(number)) continue;
    node.remove();
    switches.delete(number);
  }
  for (const now of shown) {
    if (!switches.has(now.number)) {
      switches.set(now.number, footswitchCard(now, epoch));
      $("footswitch-list").append(switches.get(now.number).node);
    }
    switches.get(now.number).show(now);
  }
}

$("close-assign").onclick = () => $("assign").close();
$("assign").onclose = () => { assigning = null; };

/** The buttons on a card, for the preset load it was made in. */
function actions(block, name, epoch) {
  const power = element("button", { type: "button", className: "switch", role: "switch", ariaLabel: `${name} on` });
  const move = element("button", { type: "button", textContent: "Move", ariaLabel: `Move ${name}` });
  move.onclick = () => {
    moving = { block: block.id, epoch };
    drawChain();
    $("moving").scrollIntoView({ block: "center" });
    document.querySelector("#chain .moving").scrollIntoView({ block: "nearest", inline: "center" });
  };
  const remove = element("button", {
    type: "button", className: "remove", textContent: "Remove", ariaLabel: `Remove ${name}`,
  });
  remove.setAttribute("aria-haspopup", "dialog");
  remove.onclick = () => {
    removingEpoch = epoch;
    $("remove-title").textContent = `Remove ${name}?`;
    $("confirm-remove").onclick = () => {
      $("remove").close();
      send({ type: "remove_block", epoch, block: block.id });
    };
    $("remove").showModal();
  };
  return { power, move, remove };
}

/** Open a card and bring it into view. */
function reveal(id) {
  open.add(id);
  if (look === "board") pick(state.blocks.find((b) => b.id === id));
  drawPieces();
  const card = $(`piece-${id}`)?.parentElement;
  card?.scrollIntoView({ block: "start" });
  // A keyboard goes on from there, too.
  card?.querySelector(":is(.toggle, .switch):not(:disabled)")?.focus({ preventScroll: true });
}
/* The knobs, switches and menus of a block. */

/* Each of these makes a control that calls `change` with a new value. Its `show`
   takes the value the pedal has now. */

/** The control that suits a parameter. */
function control(param, locked, change) {
  if (!param.options.length) return slider(param, locked, change);
  return param.options.length > 4 ? menu(param, locked, change) : choices(param, locked, change);
}

/** For sorting names, with 7 before 57. */
const alphabetically = (a, b) => a.localeCompare(b, undefined, { numeric: true });

/** What to choose from in a menu, by name. Its value is its place in the list the pedal has. */
const byName = (names) => names.map((textContent, value) => ({ value, textContent }))
  .sort((a, b) => alphabetically(a.textContent, b.textContent));

/** Controls whose options are names. The options of others, such as note lengths, are steps from low to high. */
const HAS_NAMES = /^(Mic|Pattern|Fdbk Type)$|(Shape|Scale)$/;

/** For a long list of options. */
function menu(param, locked, change) {
  const options = HAS_NAMES.test(param.name)
    ? byName(param.options)
    : param.options.map((textContent, value) => ({ value, textContent }));
  const select = element("select", { ariaLabel: param.name, disabled: locked },
    ...options.map((option) => element("option", option)));
  select.onchange = () => change(Number(select.value));
  return {
    node: element("div", { className: "param" }, element("span", { textContent: param.name }), select),
    show(value) { select.value = value; },
  };
}

/** For a few options, all in sight. */
function choices(param, locked, change) {
  const buttons = param.options.map((option, value) =>
    element("button", { type: "button", textContent: option, disabled: locked, onclick: () => change(value) }));
  const row = element("div", { className: "choices", role: "group", ariaLabel: param.name }, ...buttons);
  return {
    node: element("div", { className: "param" }, element("span", { textContent: param.name }), row),
    show(value) {
      buttons.forEach((button, i) => { button.ariaPressed = String(i === value); });
    },
  };
}

/** A value of a control as the pedal would write it. */
function inWords({ step, unit, words }, value) {
  if (words) return words(value);
  return `${value.toFixed(Number.isInteger(step) ? 0 : 1)}${unit === "%" ? "%" : unit && ` ${unit}`}`;
}

/** Moves relative to where the finger lands, so a touch never makes the sound jump. Besides its own bar,
    `grab` lets something else be dragged for it, and `follow` tells where it is, from 0 to 1. A `patient` one
    only sends a value on which the finger rests. */
function slider(param, locked, change) {
  const { min, max, step, unit } = param;
  // Hearing is logarithmic, so frequencies are too.
  const log = unit === "Hz" && min > 0;
  const toPlace = (v) => (log ? Math.log(v / min) / Math.log(max / min) : (v - min) / (max - min));
  const toValue = (p) => (log ? min * (max / min) ** p : min + p * (max - min));
  const snap = (v) => Number(clamp(Math.round(v / step) * step, min, max).toFixed(4));

  const output = element("output");
  const track = element("div", {
    className: locked ? "slider locked" : "slider", tabIndex: 0,
    role: "slider", ariaLabel: param.name, ariaDisabled: String(locked),
  }, element("div", { className: "bar" }, element("div", { className: "fill" })));
  track.ariaValueMin = String(min);
  track.ariaValueMax = String(max);

  let value = param.value;
  let drag = null;
  let busyUntil = 0;
  let settleTimer = 0;
  let latest = param.value; // what the pedal last said
  let text = param.text; // how it wrote that, if it did
  let tell = () => {}; // whoever follows it

  function paint(v) {
    value = v;
    label();
    track.style.setProperty("--at", toPlace(v));
    track.ariaValueNow = String(v);
    tell(toPlace(v));
  }
  function label() {
    output.textContent = track.ariaValueText = text ?? inWords(param, value);
  }

  let sentAt = 0;
  let sendTimer = 0;
  /** Send where it is now. */
  function transmit() {
    clearTimeout(sendTimer);
    sendTimer = 0;
    sentAt = Date.now();
    change(value);
  }
  /** Go to a value, and send it soon. */
  function move(v) {
    if (v === value) return;
    paint(v);
    hold();
    if (param.patient) {
      clearTimeout(sendTimer);
      sendTimer = setTimeout(transmit, SETTLE);
    } else if (!sendTimer) sendTimer = setTimeout(transmit, Math.max(0, SEND_EVERY - (Date.now() - sentAt)));
  }
  /** Leave news alone for a moment, then show what the pedal made of it. */
  function hold() {
    busyUntil = Date.now() + SETTLE;
    clearTimeout(settleTimer);
    settleTimer = setTimeout(() => { if (!drag) paint(latest); }, SETTLE + 20);
  }

  /** Take up the drag from here. */
  function turn(node, x) {
    Object.assign(drag, { x, isTurning: true, since: Date.now() });
    node.classList.add("moving");
  }
  /** The finger was scrolling after all, so all is as it was before. */
  function takeBack({ value: before, sentAt: sentBefore }) {
    clearTimeout(sendTimer);
    sendTimer = 0;
    paint(before);
    if (sentAt !== sentBefore) transmit();
  }

  /** Let `node` be dragged. `reach` says how far it is from one end to the other. */
  function grab(node, reach) {
    node.addEventListener("pointerdown", (event) => {
      if (drag || event.button !== 0 || locked || state?.read_only) return;
      const { pointerId: pointer, clientX: startX, clientY: startY } = event;
      drag = { pointer, startX, startY, from: toPlace(value), value, sentAt };
      node.setPointerCapture(event.pointerId);
      if (event.pointerType === "mouse") turn(node, event.clientX); // it does not scroll this way
    });
    node.addEventListener("pointermove", (event) => {
      if (event.pointerId !== drag?.pointer) return;
      if (!drag.isTurning) {
        const [across, down] = [event.clientX - drag.startX, event.clientY - drag.startY].map(Math.abs);
        if (across < TURNS_FROM || across <= down) return;
        turn(node, event.clientX);
      }
      const place = drag.from + (event.clientX - drag.x) / reach();
      move(snap(toValue(clamp(place, 0, 1))));
    });
    for (const end of ["pointerup", "pointercancel"]) {
      node.addEventListener(end, (event) => {
        if (event.pointerId !== drag?.pointer) return;
        const last = drag;
        drag = null;
        node.classList.remove("moving");
        if (end === "pointercancel" && value !== last.value && Date.now() - last.since < MEANT) takeBack(last);
        else if (sendTimer) transmit();
        hold();
      });
    }
  }
  // A knob on the board is small, so a finger goes further than its edge.
  grab(track, () => Math.max(track.clientWidth, KNOB_TURN));
  track.addEventListener("keydown", (event) => {
    if (locked || state?.read_only) return;
    const steps = {
      ArrowRight: 1, ArrowUp: 1, ArrowLeft: -1, ArrowDown: -1, PageUp: 10, PageDown: -10,
    }[event.key];
    if (event.key === "Home") move(min);
    else if (event.key === "End") move(max);
    else if (steps) move(snap(value + steps * step));
    else return;
    event.preventDefault();
  });

  paint(value);
  return {
    node: element("div", { className: "param" },
      element("div", { className: "param-head" }, element("span", { textContent: param.name }), output),
      track),
    grab,
    follow(listener) {
      tell = listener;
      tell(toPlace(value));
    },
    show(v, written) {
      latest = v;
      text = written;
      label(); // even mid-drag: only the pedal's side knows how to word it
      if (!drag && Date.now() >= busyUntil) paint(v);
    },
  };
}

const MIC_REACH = 165 / 400; // from the middle of the speaker to its rim, in widths of the picture

/** The speaker of a cab with its mic, which can be dragged for the knob that places it. Nothing for older cabs,
    which do not say where the mic is. */
function speaker(block, controls) {
  const place = block.category === "cab" ? controls[block.params.findIndex((p) => p.name === "Position")] : null;
  if (!place) return [];
  const node = element("div", { className: "speaker" }, $("speaker").content.cloneNode(true));
  node.classList.toggle("locked", state.read_only);
  place.grab(node.querySelector(".mic"), () => node.clientWidth * MIC_REACH);
  place.follow((at) => node.style.setProperty("--at", at));
  return [node];
}

const tempo = slider(
  { name: "Tempo", value: 120, min: 40, max: 240, step: 1, unit: "BPM", options: [] },
  false,
  (bpm) => edit({ type: "set_tempo", bpm }),
);
$("tempo").append(tempo.node);
/* Going to another preset, and what happens to changes that are not saved. */

let wanted = null; // what to do if the edits may go
let wantedEpoch = null; // the preset load whose edits those are
let comparedIn = null; // the snapshot in which it is listed what those are, if it is
let listings = 0; // how often that list was asked for or closed, as an answer only counts for the last time
let removingEpoch = null; // the one with the block that is asked about
let toShow = null; // the preset tapped in the list, until the pedal has loaded it
let requested = null; // the preset that the pedal was asked for, until it plays or that was refused
let toPlay = null; // the track to start, once the pedal has loaded the preset for it
let steps = null; // where taps on Next and Previous lead, until the pedal is there

/** Where changes go that somebody drops. */
const keptIn = () => ` under Earlier versions of ${asOnPedal(presets[state.preset].label)}`;

/** What happens to unsaved changes that go when somebody says yes, as one more sentence. */
const droppedInWords = () => ` Your unsaved changes to the preset that is playing ${state.backups
  ? `will only be kept${keptIn()}` : "will be lost"}.`;

let dropping = null; // the preset load whose changes were dropped, and how many the server had kept by then

/** Say so if the server could not keep what was dropped. Whoever dropped it was told otherwise. */
function tellDropped() {
  if (!dropping || (state.epoch === dropping.epoch && state.edited && !state.problem)) return;
  const isKept = state.backups?.dropped !== dropping.count;
  dropping = null;
  if (!isKept && !state.problem) say("Your unsaved changes could not be kept. The server's disk may be full.");
}

/**
 * Load a preset, and `look` at it on the Live page once it is there, start the `track` with this ID, or have the `song`
 * of a set list on. Says whether the pedal was asked already.
 */
function load(index, look = false, track = null, song = null) {
  if (isHeld()) return false;
  steps = toPlay = null; // a song that the pedal was asked for still comes, whatever is answered below
  const go = (more) => {
    toShow = look ? index : null;
    const { preset: from, epoch } = state;
    const since = Date.now();
    requested = more?.discard ? null : { index, look, track, song, from, epoch, since };
    toPlay = track && { index, track, from, epoch, since };
    songNext = song && { ...song, preset: index, epoch, since };
    const isSent = send({ type: "select_preset", index, ...more });
    if (!isSent) songNext = null;
    return isSent;
  };
  if (state.edited) {
    wanted = go;
    wantedEpoch = state.epoch;
    const { label, name } = presets[index];
    $("discard-text").textContent = `“${presets[state.preset].name}” has changes that are not saved. `
      + `If you load ${asOnPedal(label)} ${name} without saving,`
      + ` they are ${state.backups ? `kept${keptIn()}` : "lost"}.`;
    // With the list open, a small screen has no room for the words above, so the buttons say which one comes next.
    $("save-first").textContent = `Save, then load ${asOnPedal(label)}`;
    $("lose").textContent = `Load ${asOnPedal(label)} without saving`;
    // Only the version that is playing can be saved, or compared.
    $("save-first").disabled = $("show-changes").hidden = state.comparing;
    hideChanges();
    $("discard").showModal();
    return false;
  }
  return go();
}

/**
 * Ask about changes that the server only heard of when this phone had already asked for another preset, such as a knob
 * that was turned on the pedal just before. Nothing was loaded then.
 */
function askAfterAll() {
  if (!requested) return;
  const { index, look, track, song, from, epoch, since } = requested;
  const isOver = state.problem || Date.now() - since > ANSWER;
  if (!isOver && !state.edited && state.epoch === epoch) return;
  requested = null;
  if (isOver || !state.edited || state.preset !== from) return;
  $("message").hidden = true; // the question says it too
  load(index, look, track, song);
}

/** Start the track that waits for its preset, now that the pedal has loaded that one. */
function playAwaited() {
  if (!toPlay) return;
  const { index, track, from, epoch, since } = toPlay;
  const isOver = state.problem || Date.now() - since > ANSWER;
  // A busy pedal says at first that it loads, and only then which one.
  if (!isOver && (state.epoch === epoch || state.preset === from)) return;
  toPlay = null;
  // If it is another one, somebody else has chosen it.
  if (!isOver && state.preset === index) send({ type: "play_track", id: track });
}

/**
 * Go to the next preset or the one before. The pedal takes a moment to load one, so a tap in the
 * meantime goes on from where the taps before it lead, and not from what is still playing.
 */
function stepPreset(by) {
  if (steps && Date.now() - steps.since > ANSWER) steps = null;
  const to = ((steps?.to ?? state.preset) + by + presets.length) % presets.length;
  if (steps) steps.to = to;
  else stepTo(to);
}

/** Have the pedal load this one, and remember that it was asked. */
function stepTo(to) {
  const { epoch, preset } = state;
  // Offline, the pretend pedal is there already.
  if (load(to) && state.epoch === epoch) steps = { from: preset, asked: to, to, epoch, since: Date.now() };
}

/** Once the pedal has loaded a preset, go where the taps since then lead, past those in between. */
function goOnStepping() {
  if (!steps) return;
  const { from, asked, to, epoch, since } = steps;
  const isLate = Date.now() - since > ANSWER;
  // A busy pedal says at first that it loads, and only then which one.
  if (!state.problem && !isLate && (state.epoch === epoch || state.preset === from)) return;
  steps = null;
  // If it is another one, somebody else has chosen it. And nothing old counts once the pedal is back.
  if (state.preset === asked && to !== asked && !state.problem && !isLate) stepTo(to);
}

$("previous").onclick = () => stepPreset(-1);
$("next").onclick = () => stepPreset(1);

/** Close the list of what is not saved. */
function hideChanges() {
  comparedIn = null;
  listings += 1;
  $("discard-changes").hidden = $("discard-note").hidden = true;
  $("show-changes").textContent = "Show what changed";
  $("show-changes").setAttribute("aria-expanded", "false");
}

/** Keep that list up to date, as somebody can still turn a knob. It is only about the snapshot it was opened in. */
function drawDiscard() {
  if (comparedIn === null) return;
  if (state.comparing || state.snapshot !== comparedIn) hideChanges();
  else drawChanges("discard");
}

$("show-changes").onclick = async () => {
  if (comparedIn !== null) {
    hideChanges();
    return;
  }
  const { snapshot } = state;
  listings += 1;
  const listing = listings;
  const saved = await readSaved();
  // The question can be about something else by now, or closed.
  if (listing !== listings || !$("discard").open || state.comparing || state.snapshot !== snapshot) return;
  savedVersion = saved ?? null;
  listedChanges = "";
  comparedIn = snapshot;
  drawChanges("discard");
  $("discard-changes").style.height = "";
  $("discard-changes").hidden = $("discard-note").hidden = false;
  // From here on it keeps its height and scrolls, so that no news moves the buttons under a finger.
  $("discard-changes").style.height = `${$("discard-changes").offsetHeight}px`;
  $("show-changes").textContent = "Hide what changed";
  $("show-changes").setAttribute("aria-expanded", "true");
};

$("keep").onclick = () => $("discard").close();
$("lose").onclick = () => {
  if (isHeld()) return;
  $("discard").close();
  wanted({ discard: true });
};
$("save-first").onclick = () => {
  if (isHeld()) return;
  $("discard").close();
  saving = true;
  goOn = wanted;
  send({ type: "save", epoch: wantedEpoch });
  draw();
};

$("cancel-remove").onclick = () => $("remove").close();
/* The Live page in large letters, for playing. */

const REST = 2500; // after this long without a tap, the next one starts a new tempo
const TAPS = 5; // how many count
let taps = []; // when the tempo was tapped

/** What is only there to play with: big steps, favorites and the tempo to tap. */
function drawStage() {
  const isStage = look === "stage";
  const isPlaying = isStage && !isEditing;
  $("live").classList.toggle("playing", isPlaying);
  $("live").classList.toggle("has-stage", isStage);
  $("steps").hidden = !isPlaying || state.read_only || Boolean(setOnLive()); // that has its own
  $("quick").hidden = !isPlaying || state.read_only;
  drawSet();
  if (!isStage) return;
  $("switch-stage").textContent = isPlaying ? "Edit sound" : "Back to stage";
  $("tap-tempo").hidden = !isPlaying || state.read_only;
  write("tap-tempo", `Tap ${Math.round(state.tempo)}`);
  $("tap-tempo").ariaLabel = `Tempo ${Math.round(state.tempo)}. Tap in time for another.`;
  for (const [id, by, words] of [["step-back", -1, "Previous"], ["step-on", 1, "Next"]]) {
    const { name } = presets[(state.preset + by + presets.length) % presets.length] ?? {};
    write(id, `${words}: ${name}`);
  }
  const starred = presets.filter((p) => favorites.has(p.index));
  $("quick-none").hidden = starred.length > 0 || keepsEdits();
  reuse($("quick-list"), starred.length).forEach((button, i) => {
    const { index, label, name } = starred[i];
    const words = `${asOnPedal(label)} ${name}`;
    if (button.textContent !== words) button.textContent = words;
    button.ariaCurrent = index === state.preset ? "true" : null;
    button.onclick = () => { if (index !== state.preset) load(index); };
  });
}

/** Go between playing and editing. */
$("switch-stage").onclick = () => {
  isEditing = !isEditing;
  draw();
  scrollTo(0, 0);
};
$("step-back").onclick = () => stepPreset(-1);
$("step-on").onclick = () => stepPreset(1);

/** The tempo is the average of the last few taps. A single one changes nothing. */
$("tap-tempo").onclick = () => {
  const now = performance.now();
  if (now - taps.at(-1) > REST) taps = [];
  taps = [...taps, now].slice(-TAPS);
  if (taps.length < 2) return;
  const beat = (now - taps[0]) / (taps.length - 1);
  edit({ type: "set_tempo", bpm: clamp(Math.round(60000 / beat), 40, 240) });
};
/* The Tuner page. */

const NOTES = ["C", "D♭", "D", "E♭", "E", "F", "G♭", "G", "A♭", "A", "B♭", "B"];
const IN_TUNE = 3; // hundredths of the way to the next note. Few people hear less.
const STILL_IN_TUNE = 5; // a string moves a little while it rings, and that should not flicker
const LINGER = 1000; // how long a note stays after the string is quiet
const NO_NOTE = "Play one string.";
const TRY_AGAIN = 3000; // such as after the pedal was switched on
const NO_NEWS = 5000; // the server says something many times a second, so by then it is gone

const NEAR = 10; // so close to a note, the small boxes that show it more exactly light up too
const FAR = 30; // from here on it is red
const FINE = 6; // as far as the small boxes go
const WIDEST = 128; // the stripes of the first ring, in pixels. Those of the others are a half and a quarter as wide
const BEHIND = 120; // the strobe shows what was so many ms ago, as news does not come evenly
const SHARP = 1.5; // so many stripes a second are still seen sharply. Faster ones blur, as they do for the eye
const BLURRED = 3; // and from here on they would flicker, so there is only a trace of them
const TRACE = 0.1;
const NEWS_GAP = 500; // without news for so long, the strobe rests

let hearing = null; // the connection that says what the server hears, while the page is open
let rightNote = null; // the note that is in tune now, with its octave
let quietTimer = 0;
let againTimer = 0;
let newsTimer = 0;
let rings = []; // what the strobe is about to show, oldest first
let ringsLate = 0; // how much later than the sound itself the news of it comes at best, by this phone's clock
let stripesFrame = 0;

/** The note that is nearest to so many waves per second, and how far off it is, in hundredths. */
function nearestNote(hz) {
  const exact = 69 + 12 * Math.log2(hz / 440);
  const nearest = Math.round(exact);
  return { name: NOTES[nearest % 12], octave: Math.floor(nearest / 12) - 1, off: (exact - nearest) * 100 };
}

/** Take in how far the string is ahead of its note, for each ring of the strobe. */
function takeRings(news) {
  if (!news) rings = [];
  if (!news || $("tuner").dataset.view !== "strobe") return;
  const last = rings.at(-1);
  if (news.note === last?.note && news.ms === last.ms) return; // such as when only the muting has changed
  // With another note, or another connection, it begins anew.
  if (last && (news.note !== last.note || news.ms < last.ms)) rings = [];
  const late = performance.now() - news.ms;
  // A little is added each time, so that it finds its way back after some of the sound was lost.
  ringsLate = rings.length ? Math.min(late, ringsLate + 0.5) : late;
  rings.push(news);
  stripesFrame ||= requestAnimationFrame(drawRings);
}

/** Show the stripes as they were a moment ago, for as long as there is news. */
function drawRings(now) {
  const at = now - ringsLate - BEHIND;
  while (rings.length > 2 && rings[1].ms <= at) rings.shift();
  const [before, after] = rings;
  if (after) {
    const seconds = (after.ms - before.ms) / 1000;
    const part = clamp((at - before.ms) / 1000 / seconds, 0, 1);
    for (const [i, ring] of [...$("stripes").children].entries()) {
      const gained = before.gained[i] + (after.gained[i] - before.gained[i]) * part;
      const speed = Math.abs(after.gained[i] - before.gained[i]) / seconds;
      ring.style.setProperty("--at", gained - Math.floor(gained));
      ring.style.setProperty("--sharp", clamp((BLURRED - speed) / (BLURRED - SHARP), TRACE, 1));
      ring.style.setProperty("--bright", after.bright[i]);
    }
  }
  const isOver = !rings.length || at > rings.at(-1).ms + NEWS_GAP;
  if (isOver) {
    rings = [];
    for (const ring of $("stripes").children) ring.removeAttribute("style");
  }
  stripesFrame = isOver ? 0 : requestAnimationFrame(drawRings);
}

/** How far off the note is, for each of the views. */
function drawOff(off) {
  const tuner = $("tuner");
  tuner.style.setProperty("--off", clamp(off / 50, -1, 1));
  tuner.style.setProperty("--fine", clamp(off / FINE, -1, 1));
  const distance = Math.abs(off);
  tuner.dataset.distance = distance < NEAR ? "near" : distance < FAR ? "off" : "far";
}

/** Show a note, or none, and say something about it. */
function drawPitch(note, words) {
  clearTimeout(quietTimer);
  quietTimer = 0;
  $("tuner-note").replaceChildren(...note
    ? [note.name[0], element("span", { textContent: note.name.slice(1) }), element("sub", { textContent: note.octave })]
    : ["–"]);
  if (!note) rightNote = null;
  drawOff(note ? note.off : 0);
  const is = { unheard: !note, right: Boolean(rightNote), low: note?.off < 0, high: note?.off > 0 };
  for (const [name, isSo] of Object.entries(is)) $("tuner").classList.toggle(name, Boolean(isSo));
  write("tuner-words", words);
}

/** Show the tuner in one of its views. The phone remembers which. */
function chooseTunerView(wanted) {
  const buttons = [...$("tuner-views").children];
  const view = buttons.some((button) => button.dataset.view === wanted) ? wanted : "needle";
  $("tuner").dataset.view = view;
  for (const button of buttons) button.ariaPressed = String(button.dataset.view === view);
}
$("tuner-views").onclick = ({ target }) => {
  const { view } = target.dataset;
  if (!view) return;
  remember("tuner-view", view);
  chooseTunerView(view);
};
chooseTunerView(recall("tuner-view"));

const MUTE_NOTES = {
  off: "This page is not muting the pedal. Damp the strings before you mute, or it can crackle.",
  on: "Your sound comes back when you leave this page.",
  silent: "The pedal is silent already, so there is nothing to mute. Its own tuner may be open.",
  failed: "The pedal did not go silent, so you are still heard. Its own tuner may be set to let the sound through.",
};

/** Show whether the pedal is muted. Without a connection it is not. */
function drawMute(mute) {
  const isOn = mute === "on";
  $("mute").ariaChecked = String(isOn);
  $("mute").disabled = !hearing || Boolean(state?.read_only);
  write("mute-state", isOn ? "On" : "Off");
  write("mute-note", offline ? "" : MUTE_NOTES[mute]);
}

/** Ask for the pedal to be muted, or heard again. */
const askMute = (mute) => { if (hearing?.readyState === WebSocket.OPEN) hearing.send(JSON.stringify({ mute })); };
$("mute").onclick = () => {
  const isWanted = $("mute").ariaChecked !== "true";
  remember("mute-tuner", isWanted ? "yes" : "no");
  askMute(isWanted);
};

/** Take in what the server hears. */
function takePitch({ hz, strobe, problem, mute = "off" }) {
  drawMute(mute);
  takeRings(strobe);
  if (problem) drawPitch(null, problem);
  else if (hz === null) quietTimer ||= setTimeout(() => drawPitch(null, NO_NOTE), LINGER);
  else {
    const note = nearestNote(hz);
    const whole = note.name + note.octave;
    rightNote = Math.abs(note.off) <= (rightNote === whole ? STILL_IN_TUNE : IN_TUNE) ? whole : null;
    drawPitch(note, `${note.name}: ${rightNote ? "in tune" : note.off < 0 ? "too low" : "too high"}`);
  }
}

/** Forget the connection, whatever it still says. */
function stopHearing() {
  clearTimeout(newsTimer);
  if (hearing) hearing.onopen = hearing.onclose = hearing.onmessage = null;
  hearing?.close();
  hearing = null;
  drawMute("off");
}

/** Have the server listen to the string while the page is in sight, and stop it otherwise. */
function tune() {
  clearTimeout(againTimer);
  if (!started || pageNow() !== "tuner" || offline || document.hidden) {
    stopHearing();
    drawPitch(null, offline ? "The tuner needs your pedal, so it does not work offline." : NO_NOTE);
    return;
  }
  if (hearing) return;
  const scheme = location.protocol === "https:" ? "wss" : "ws";
  hearing = new WebSocket(`${scheme}://${location.host}/tuner`);
  drawMute("off");
  let isTold = false;
  const isGone = () => {
    stopHearing();
    if (!isTold) drawPitch(null, "The server does not answer.");
    againTimer = setTimeout(tune, TRY_AGAIN);
  };
  const waitForNews = () => {
    clearTimeout(newsTimer);
    newsTimer = setTimeout(isGone, NO_NEWS);
  };
  waitForNews();
  // Whoever muted it the last time wants that again.
  hearing.onopen = () => { if (recall("mute-tuner") === "yes" && !state?.read_only) askMute(true); };
  hearing.onmessage = ({ data }) => {
    waitForNews();
    const heard = JSON.parse(data);
    isTold = Boolean(heard.problem);
    takePitch(heard);
  };
  hearing.onclose = isGone;
}
/* Saving a preset or putting it in another slot, what changed since then, and going back and forth. */

/* ---------- Saving ---------- */

/** Pairs of a saved block and the same one now. One of them is missing if it was removed or added. */
function pairUp(before, now) {
  const isSame = (a, b) => a.name === b.name && a.category === b.category;
  const left = [...before];
  const take = (wanted) => {
    const at = left.findIndex(wanted);
    return at < 0 ? undefined : left.splice(at, 1)[0];
  };
  // The pedal numbers blocks by place, so one that was moved has another number.
  const inPlace = now.map((block) => take((old) => old.id === block.id && isSame(old, block)));
  const pairs = now.map((block, i) => [inPlace[i] ?? take((old) => isSame(old, block)), block]);
  return [...pairs, ...left.map((old) => [old, undefined])];
}

/** What is different about one block, in words. */
function blockChanges(old, block, isMovedBySnapshot) {
  if (!old) return ["added"];
  if (!block) return ["removed"];
  const written = (param) => param.options[param.value] ?? param.text ?? inWords(param, param.value);
  const params = block.params.flatMap((param) => {
    const before = old.params.find((p) => p.id === param.id);
    if (!before || isMovedBySnapshot(param) || before.value === param.value) return [];
    const both = [before, param];
    // The words of one and the mere number of the other do not fit together: 3.5 and 0.8 can mean 3.5 and 8.0.
    if (!param.options.length && both.filter(({ text }) => text).length === 1) {
      return [`${param.name} turned ${param.value > before.value ? "up" : "down"}`];
    }
    const [from, to] = both.map(written);
    return from === to ? [`${param.name} slightly different`] : [`${param.name} ${from} → ${to}`];
  });
  return [...block.enabled === old.enabled ? [] : [block.enabled ? "on" : "off"], ...params];
}

/** What is different in a snapshot that does not play now. */
function changesElsewhere({ snapshot, switched, has_more: hasMore }, now = state) {
  const blocks = switched.flatMap(([id, isOn]) => {
    const block = now.blocks.find((b) => b.id === id);
    return block ? [`${title(block)} ${isOn ? "on" : "off"}`] : [];
  });
  const isUnnamed = hasMore || !blocks.length;
  return [`In snapshot ${snapshot + 1}`, [...blocks, ...isUnnamed ? ["some settings changed"] : []].join(", ")];
}

/** What is different from the saved version, or between any two: of what, and how. */
function changesSince(saved, now = state) {
  const isSame = (a, b) => JSON.stringify(a) === JSON.stringify(b);
  const pairs = pairUp(saved.blocks, now.blocks);
  const staying = pairs.filter(([old, block]) => old && block);
  // In the order they are in now, their places before have to go up too. Moving one makes others make room.
  const order = (side) => staying.map((pair) => pair[side])
    .sort((a, b) => a.lane - b.lane || a.position - b.position)
    .map((block) => staying.findIndex((pair) => pair[side] === block));
  const lanes = (side) => staying.map((pair) => pair[side].lane);
  // Which snapshot is playing says nothing about what was changed.
  const isMovedBySnapshot = (block) => (param) => saved.snapshot !== now.snapshot && now.assignments
    .some((a) => a.block === block.id && a.param === param.id && a.controller.kind === "snapshots");
  // How a value is written is no change, and offline not everything is.
  const withoutWords = (key, value) => (key.endsWith("_text") ? undefined : value);
  const assigned = ({ assignments }, side) => assignments.flatMap((assignment) => {
    const at = staying.findIndex((pair) => pair[side].id === assignment.block);
    return at < 0 ? [] : [JSON.stringify({ ...assignment, block: at }, withoutWords)];
  }).sort();
  // How many come before the paths part and meet. Their places also change when a block is added.
  const divided = ({ fork }, side) => [fork.split, fork.join]
    .map((end) => staying.filter((pair) => pair[side].lane === 0 && pair[side].position < end).length);
  const isDividedAnew = saved.fork && now.fork && !isSame(divided(saved, 0), divided(now, 1));
  const [wasSplit, isSplit] = [saved, now].map(({ blocks }) => blocks.some((block) => block.lane > 0));
  let places = "in other places";
  if (wasSplit !== isSplit) places = isSplit ? "now on two paths" : "now on one path";
  const isMoved = !isSame(order(0), order(1)) || !isSame(lanes(0), lanes(1)) || isDividedAnew;
  const tempos = [saved, now].map((s) => Number(s.tempo.toFixed(1)));
  return [
    ...saved.tempo === now.tempo ? [] : [["Tempo", tempos.join(" → ")]],
    ...pairs.map(([old, block]) =>
      [title(block ?? old), blockChanges(old, block, isMovedBySnapshot(block)).join(", ")]).filter(([, how]) => how),
    ...isMoved || wasSplit !== isSplit ? [["Blocks", places]] : [],
    ...isSame(assigned(saved, 0), assigned(now, 1)) && isSame(saved.footswitches, now.footswitches)
      ? [] : [["Footswitches and pedals", "do something else"]],
    ...now.snapshots.flatMap((name, i) =>
      (name === saved.snapshots[i] ? [] : [[`Snapshot ${i + 1}`, `${saved.snapshots[i]} → ${name}`]])),
    ...saved.elsewhere.filter(({ snapshot }) => snapshot !== now.snapshot)
      .map((found) => changesElsewhere(found, now)),
  ];
}

/** What the list leaves out, as somebody could take it for all there is. */
function comparedInWords(count) {
  const isRecalled = savedVersion.snapshot !== state.snapshot
    && state.assignments.some(({ controller }) => controller.kind === "snapshots");
  if (isRecalled) return "Knobs that snapshots change are not compared here, but they are saved too.";
  if (count) return "";
  return "No difference was found that can be shown here. There may still be one, such as in another snapshot.";
}

/** How long to wait for the saved version, in milliseconds, before asking without it. */
const LONGEST_LOOK = 1500;

let savedVersion = null; // what the question compares with, or `null` if it could not be read
let listedChanges = ""; // what is on screen of that

/** The saved version, or `undefined` if it cannot be read in time. */
function readSaved() {
  if (offline) return savedOffline();
  return Promise.race([ask("/saved"), new Promise((resolve) => { setTimeout(resolve, LONGEST_LOOK); })]);
}

/** Such changes, as a list. */
const listOf = (changes) => changes.map(([what, how]) => element("li", {},
  element("b", { textContent: what }), element("span", { textContent: how })));

/** List what is not saved in a question, `save` or `discard`, if the saved version is known. */
function drawChanges(question) {
  const changes = savedVersion ? changesSince(savedVersion) : [];
  if (JSON.stringify(changes) === listedChanges) return;
  listedChanges = JSON.stringify(changes);
  $(`${question}-changes`).replaceChildren(...listOf(changes));
  $(`${question}-note`).textContent = savedVersion ? comparedInWords(changes.length)
    : "What changed cannot be shown right now. You can still save.";
}

let looking = false; // at the saved version, before the question is asked
let saving = false;
let savingEpoch = 0; // the preset load the question was asked about
let goOn = null; // loads another preset once this one is saved
let isSaver = false; // whether the save was asked for here, and the keyboard's place went with the button
let savingIn = 0; // the snapshot it was asked in, as the list is only about that one

/** The Save button, and the question it asks, which is only good for one preset load. */
function drawSave(preset) {
  const isSaved = !state.edited;
  if (isSaved || state.epoch !== savingEpoch) $("save").close();
  if (isSaved || state.epoch !== (goOn ? wantedEpoch : savingEpoch)) {
    saving = false;
    const next = goOn;
    goOn = null;
    // If another one is playing by now, somebody has decided otherwise.
    if (isSaved && next && state.epoch === wantedEpoch) next();
  }
  if (state.snapshot !== savingIn) $("save").close();
  drawSaveAs();
  // Somebody can still turn a knob, on the pedal or on another phone.
  if ($("save").open) drawChanges("save");
  $("open-save").hidden = state.read_only || !state.edited || state.comparing;
  $("open-save").disabled = saving || looking;
  $("open-save").textContent = saving ? "Saving…" : "Save…"; // where to is asked next
  if (!isSaver || saving) return;
  isSaver = false;
  if (document.activeElement !== document.body) return;
  const { hidden, disabled } = $("open-save");
  $(hidden || disabled ? "open-presets" : "open-save").focus({ preventScroll: true });
}

/** The question comes with its list. If that came later, the buttons would move away from a finger. */
$("open-save").onclick = async () => {
  const { epoch } = state;
  looking = $("open-save").disabled = true;
  const saved = await readSaved();
  looking = $("open-save").disabled = false;
  if (!offline && !isConnected()) {
    say("The connection was lost. Nothing was saved.");
    return;
  }
  // Something else happened meanwhile, such as the question about going to another preset.
  if (epoch !== state.epoch || !state.edited || pageNow() !== "sound" || $("discard").open) return;
  const preset = presets[state.preset];
  savingEpoch = epoch;
  savingIn = state.snapshot;
  const label = asOnPedal(preset.label);
  $("confirm-save").textContent = `Save to ${label}`;
  $("save-text").textContent = `Saving to ${label} replaces the stored “${preset.name}”.`
    + (keepsEdits() ? ` Your changes are saved only on this phone, not on the pedal.${powerInWords()}`
      : state.simulated ? "" : " The old version is copied to the server first.");
  savedVersion = saved ?? null;
  listedChanges = "";
  $("save-changes").style.height = "";
  drawChanges("save");
  $("save").showModal();
  // From here on it keeps its height and scrolls, so that no news moves the buttons under a finger.
  $("save-changes").style.height = `${$("save-changes").offsetHeight}px`;
};
$("cancel-save").onclick = () => $("save").close();
$("confirm-save").onclick = () => {
  if (isHeld()) return;
  $("save").close();
  saving = isSaver = true;
  send({ type: "save", epoch: savingEpoch });
  draw();
};

/* ---------- Saving as a new preset ---------- */

let savedAs = null; // the slot and name that were sent, until that preset is playing

/** Fill a menu with the unused slots but this one, as nothing is ever replaced. False if there are none. */
function listUnused(select, but) {
  const unused = presets.filter((p) => isNew(p) && p.index !== but);
  select.replaceChildren(...unused.map((p) =>
    element("option", { value: p.index, textContent: asOnPedal(p.label) })));
  // The next one after it is the easiest to find with a foot.
  select.value = (unused.find((p) => p.index > but) ?? unused[0])?.index;
  return unused.length > 0;
}

/** Ask for a name and an unused slot, instead of saving over the preset. */
$("open-save-as").onclick = () => {
  $("save").close();
  const { name } = presets[state.preset];
  $("save-as-slot").replaceChildren();
  fillSaveAs();
  $("save-as-name").value = name.trim() === "New Preset" ? "" : name;
  $("save-as").showModal();
  if (!$("save-as-fields").hidden) $("save-as-name").select();
};

/** List the slots that are unused now. The one that was chosen stays chosen, if it still is. */
function fillSaveAs() {
  const slot = $("save-as-slot");
  const chosen = slot.value;
  const preset = presets[state.preset];
  const hasRoom = listUnused(slot, preset.index);
  if ([...slot.options].some((option) => option.value === chosen)) slot.value = chosen;
  $("save-as-fields").hidden = $("confirm-save-as").hidden = !hasRoom;
  $("save-as-text").textContent = hasRoom
    ? `Your changes go to a slot that nobody uses. ${asOnPedal(preset.label)} stays as it was last saved.`
    : "Every slot has a preset. Delete one that you do not need first.";
  nameSaveAs();
}

/** The button says where it goes. */
function nameSaveAs() {
  $("confirm-save-as").textContent = `Save to ${$("save-as-slot").selectedOptions[0]?.textContent}`;
}
$("save-as-slot").onchange = nameSaveAs;
$("cancel-save-as").onclick = () => $("save-as").close();
$("save-as-form").onsubmit = (event) => {
  event.preventDefault();
  if (isHeld()) return;
  $("save-as").close();
  const to = Number($("save-as-slot").value);
  const name = straight($("save-as-name").value);
  savedAs = { to, name };
  saving = isSaver = send({ type: "save_as", epoch: savingEpoch, to, name }, () => {
    if (state.epoch === savingEpoch && state.edited) $("save-as").showModal();
  });
  draw();
};

/** The question is only good for what it was asked about. Once it is done, say where it went. */
function drawSaveAs() {
  if (!state.edited || state.comparing || state.epoch !== savingEpoch) $("save-as").close();
  if (state.preset !== savedAs?.to) return;
  say(`${savedAs.name} is in ${presets[savedAs.to].label} now, and playing.`, true);
  savedAs = null;
}

/* ---------- Undoing and comparing ---------- */

let stepper = null; // the button that was used for that, if it had the focus
let stepping = null; // the preset load that is being changed back, until the pedal has done it

/** The buttons to take a change back, to make it again and to hear the saved version, beside the one to save. */
function drawSteps() {
  const { comparing } = state;
  const isThere = !state.read_only && !comparing && (state.can_undo || state.can_redo);
  const isBusy = stepping === state.epoch;
  $("undo").hidden = $("redo").hidden = !isThere;
  $("undo").disabled = isBusy || !state.can_undo;
  $("redo").disabled = isBusy || !state.can_redo;
  $("compare").hidden = state.read_only || !state.edited;
  $("compare").disabled = isBusy;
  const name = comparing ? "Back to your changes" : "A/B";
  if ($("compare").dataset.shown !== name) {
    $("compare").dataset.shown = name;
    $("compare").replaceChildren(name, ...comparing ? [] : [element("small", { textContent: "Hear saved" })]);
  }
  $("compare").ariaLabel = comparing ? null : "Play the saved version";
  $("compare").ariaPressed = String(Boolean(comparing));
  $("afloat").hidden = !isThere && $("compare").hidden;
  if (isBusy || !stepper) return;
  // Switching the button off took the keyboard's place away. Give it back, or to the next one that can be used.
  const next = [stepper, ...$("afloat").children].find((button) => !button.hidden && !button.disabled);
  if ([document.body, stepper].includes(document.activeElement)) next?.focus({ preventScroll: true });
  stepper = null;
}

/** Take a change back, make it again, or play the other version. Until that is done, once is enough. */
function step(type, more) {
  if (isHeld()) return;
  stepper = $("afloat").contains(document.activeElement) ? document.activeElement : null;
  stepping = state.epoch;
  drawSteps();
  edit({ type, ...more });
}
$("compare").onclick = () => step("compare", { saved: !state.comparing });
$("undo").onclick = () => step("undo");
$("redo").onclick = () => step("redo");
/* The note of a preset, its name, and its snapshots. */

/* ---------- Renaming ---------- */

/** A name as typed. A phone's keyboard curls quotes, and the pedal cannot show that. */
const straight = (name) => name.replace(/[‘’]/g, "'").replace(/[“”]/g, '"').trim();

let notes = {}; // by place in the list
let noting = 0; // the slot of the preset that is written about
let draft = null; // words that were typed and not kept yet, as the connection may be lost while somebody writes
let noted = null; // the preset whose note was just kept here, until that shows

/** What was written down about the preset that is playing, or a way to do so. */
function drawNote() {
  const note = notes[state.preset] ?? "";
  if (draft && draft.text.trim() === (notes[draft.index] ?? "")) draft = null; // it was kept
  if (noted !== state.preset) noted = null; // too late to go there
  const isNew = noted !== null && note !== $("open-note").textContent;
  $("open-note").textContent = note;
  $("open-note").hidden = !note;
  $("add-note").hidden = Boolean(note) || keepsEdits();
  $("open-note").disabled = keepsEdits(); // the server has them
  if (!isNew) return;
  // It is written at the bottom of the page and shown at the top, so go where it is, or where it was.
  noted = null;
  const button = note ? $("open-note") : $("add-note");
  button.scrollIntoView({ block: "center" });
  button.focus({ preventScroll: true });
}

$("open-note").onclick = $("add-note").onclick = () => {
  const { index, label, name } = presets[state.preset];
  noting = index;
  $("note-title").textContent = `Note for ${asOnPedal(label)} ${name}`;
  const isLeft = draft !== null && draft.index === index && draft.name === name;
  $("note-text").value = isLeft ? draft.text : notes[index] ?? "";
  $("note-draft").hidden = !isLeft;
  $("note").showModal();
};
$("note-text").oninput = () => {
  const { index, name } = presets.find((preset) => preset.index === noting);
  draft = { index, name, text: $("note-text").value };
};
$("cancel-note").onclick = () => {
  draft = null;
  $("note").close();
};
$("note-form").onsubmit = (event) => {
  event.preventDefault();
  if (isHeld()) return;
  $("note").close();
  const note = $("note-text").value.trim();
  if (note === (notes[noting] ?? "")) {
    draft = null;
    return;
  }
  noted = noting;
  send({ type: "set_note", index: noting, note }, () => $("note").showModal());
};

let named = null; // brings back the question that was answered last, in case that is refused

/** Let a name that was refused be corrected instead of typed again. */
function nameAgain() {
  named?.();
  named = null;
}

let renamingEpoch = 0; // the preset load the question was asked about

$("open-rename").onclick = () => {
  const { label, name } = presets[state.preset];
  renamingEpoch = state.epoch;
  $("rename-title").textContent = `Rename ${asOnPedal(label)}`;
  $("rename-text").hidden = !state.edited;
  $("new-name").value = name;
  $("rename").showModal();
  $("new-name").select();
};
$("cancel-rename").onclick = () => $("rename").close();
$("rename-form").onsubmit = (event) => {
  event.preventDefault();
  $("rename").close();
  const name = straight($("new-name").value);
  if (name === presets[state.preset].name) return;
  send({ type: "rename", epoch: renamingEpoch, name }, () => {
    if (state.epoch === renamingEpoch) $("rename").showModal();
  });
};

/* ---------- Changing a snapshot ---------- */

let asked = {}; // the snapshot in the question, and the preset load it is of

$("open-snapshot").onclick = () => {
  const { epoch, snapshot, snapshots } = state;
  asked = { epoch, snapshot };
  $("snapshot-title").textContent = `Snapshot ${snapshot + 1}: ${snapshots[snapshot]}`;
  $("snapshot-name").value = snapshots[snapshot];
  $("snapshot-copies").replaceChildren(...snapshots.flatMap((name, to) => {
    if (to === snapshot) return [];
    const textContent = name || `Snapshot ${to + 1}`;
    const onclick = () => {
      $("snapshot").close();
      if (send({ type: "copy_snapshot", epoch, from: snapshot, to })) say(`Copying to ${textContent}`, true);
    };
    return [element("button", { type: "button", textContent, onclick })];
  }));
  $("snapshot").showModal();
};
$("close-snapshot").onclick = () => $("snapshot").close();
$("snapshot-form").onsubmit = (event) => {
  event.preventDefault();
  $("snapshot").close();
  const name = straight($("snapshot-name").value);
  const { epoch, snapshot: index } = asked;
  if (name === state.snapshots[index]) return;
  send({ type: "rename_snapshot", epoch, index, name }, () => {
    if (state.epoch === epoch && state.snapshot === index) $("snapshot").showModal();
  });
};
/* Dividing a preset over two signal paths. */

let dividing = {}; // what the dialog shows, and the preset load it is for

/** Where the paths part and meet, while there is something on the second one. */
const forkOf = (blocks) => (blocks.some((b) => b.lane > 0) ? state.fork : null);

/** The blocks in the order the sound meets them. Side by side, the first path goes first. */
function inOrder() {
  const blocks = wholeBlocks();
  const fork = forkOf(blocks);
  const part = ({ position }) => (!fork || position < fork.split ? 0 : position < fork.join ? 1 : 2);
  return blocks.sort((a, b) => part(a) - part(b) || a.lane - b.lane || a.position - b.position);
}

$("open-paths").onclick = () => {
  const blocks = inOrder();
  const fork = forkOf(blocks);
  const main = blocks.filter((b) => b.lane === 0);
  // The ends go by the block they come after, so that they stay there when others change paths.
  const lastBefore = (position) => main.findLast((b) => b.position < position)?.id ?? null;
  dividing = {
    epoch: state.epoch, blocks, second: new Set(blocks.filter((b) => b.lane > 0).map((b) => b.id)),
    split: fork && lastBefore(fork.split), join: fork && lastBefore(fork.join),
  };
  drawPaths();
  $("paths").showModal();
};
$("cancel-paths").onclick = () => $("paths").close();

/** The blocks that stay on the first path. */
const onFirst = () => dividing.blocks.filter((b) => !dividing.second.has(b.id));

/** How many blocks of the first path come before the one `after` which something is, and with it. */
const countTo = (after) => onFirst().findIndex((b) => b.id === after) + 1;

/** Give a block the other path. */
function changePath({ id }) {
  const { second } = dividing;
  if (!second.delete(id)) {
    const main = onFirst();
    const at = main.findIndex((b) => b.id === id);
    const before = (steps) => main[at - steps]?.id ?? null;
    if (second.size) {
      for (const end of ["split", "join"]) if (dividing[end] === id) dividing[end] = before(1);
    } else {
      // Beside the block before it, or for the first one, the block after it.
      dividing.split = before(2);
      dividing.join = before(1) ?? main[at + 1]?.id;
    }
    second.add(id);
  }
  drawPaths();
}

/** Show which block is on which path, and where the two part and meet. */
function drawPaths() {
  const { blocks, second } = dividing;
  const main = onFirst();
  if (countTo(dividing.join) < countTo(dividing.split)) dividing.join = dividing.split;
  reuse($("paths-blocks"), blocks.length).forEach((button, i) => {
    const isSecond = second.has(blocks[i].id);
    button.className = "on-path";
    button.ariaPressed = String(isSecond);
    button.replaceChildren(element("span", { textContent: title(blocks[i]) }),
      element("span", { className: "what", textContent: isSecond ? "Path 2" : "Path 1" }));
    button.onclick = () => changePath(blocks[i]);
  });
  $("paths-ends").hidden = !second.size;
  const places = [{ value: "", textContent: "At the start" },
    ...main.map((b) => ({ value: b.id, textContent: `After ${title(b)}` }))];
  for (const [end, first] of [["split", 0], ["join", countTo(dividing.split)]]) {
    const select = $(`paths-${end}`);
    select.replaceChildren(...places.slice(first).map((place) => element("option", place)));
    select.value = dividing[end] ?? "";
    select.onchange = () => {
      dividing[end] = select.value === "" ? null : Number(select.value);
      drawPaths();
    };
  }
  const beside = main.slice(countTo(dividing.split), countTo(dividing.join));
  const names = beside.map(title).join(", ") || "Nothing, so the sound goes on as it is";
  const others = blocks.filter((b) => second.has(b.id)).map(title).join(", ");
  $("paths-text").textContent = second.size
    ? `Side by side: ${names}, and on path 2: ${others}.` : "Everything is on one path.";
}

$("paths-form").onsubmit = (event) => {
  event.preventDefault();
  const { epoch, second, split, join } = dividing;
  const paths = second.size ? { second: [...second], split: countTo(split), join: countTo(join) }
    : { second: [], split: 0, join: 0 };
  $("paths").close();
  open.clear(); // the pedal numbers blocks by their place
  send({ type: "set_paths", epoch, paths });
};
/* The Backups page, and restoring from one. */

let listedVersion = null; // of the list on screen

/** How backing up and restoring are going, in words. */
function backupsInWords({ running, restoring, latest, checked, stopped, problem, restored }) {
  if (running !== null) return `Copying and checking… ${running}%`;
  if (restoring !== null) return `Writing to the pedal… ${restoring}%. Leave it alone until this is done.`;
  const last = latest ? `Last backed up ${when(latest)}.` : "Nothing has been backed up yet.";
  const same = checked > latest && `Nothing was new ${when(checked)}.`;
  const why = stopped && `There has been no new one for days. ${stopped} Tap Full system backup to make one now.`;
  return asOnPedal([problem, restored, last, same, why].filter(Boolean).join(" "));
}

/** How it is going, and which buttons can be used meanwhile. */
function drawBackups() {
  const { backups } = state;
  $("back-up").hidden = !backups;
  if (!backups) {
    drawStopped();
    $("backup-status").textContent = $("backup-summary").textContent = "Backups need a real pedal.";
    return;
  }
  drawStopped();
  const { running, restoring, version } = backups;
  const words = backupsInWords(backups);
  write("backup-status", words);
  write("backup-summary", words);
  const isBusy = running !== null || restoring !== null;
  $("backup-progress").hidden = !isBusy;
  $("backup-progress").value = running ?? restoring ?? 0;
  for (const button of $("back-up").children) button.disabled = isBusy;
  for (const button of $("backup").querySelectorAll("[data-restore]")) button.disabled = isBusy || state.read_only;
  if (pageNow() === "backups" && listedVersion !== version) loadBackups();
}

let isRemoteStopped = false; // copying to S3 has failed for a day or more
let remoteLookedAt = 0; // when that was asked last

/** Say on the Live page that nothing is backed up any more, as few people look under Settings. */
function drawStopped() {
  if (!offline && Date.now() - remoteLookedAt > 3600000) lookAtRemote();
  const isLocal = Boolean(state.backups?.stopped);
  const isRemote = isRemoteStopped && !offline;
  $("backups-stopped").hidden = !isLocal && !isRemote;
  write("backups-stopped", `${isLocal ? "Backups have" : "Copying to S3 has"} stopped. See why`);
  $("backups-stopped").onclick = () => openPage(isLocal ? "backups" : "remote");
}

/** Ask whether copying to S3 has stopped, once an hour. */
async function lookAtRemote() {
  remoteLookedAt = Date.now();
  isRemoteStopped = Boolean((await ask("/remote"))?.stopped);
  if (state) drawStopped();
}

$("back-up-presets").onclick = () => send({ type: "back_up" });
$("back-up-all").onclick = () => send({ type: "back_up", full: true });

/** What a backup has besides presets, in words. */
const extras = ({ settings, responses, favorites }) => [
  ...settings ? [plural(settings, "global setting")] : [],
  ...responses.length ? [plural(responses.length, "impulse response")] : [],
  ...favorites.length ? [plural(favorites.length, "favorite block")] : [],
];

/** What is in a backup, for the list. */
function contents(backup) {
  const { full, replaced, slots, automatic } = backup;
  if (!replaced && !slots.length) return `Impulse responses (${backup.responses.length})`;
  if (!replaced && !full) return `All presets (${backup.presets})`;
  if (full) {
    const all = [plural(backup.presets, "preset"), ...extras(backup)].join(", ");
    return `${automatic ? "Automatic" : "Full system"}: ${all}`;
  }
  const places = slots.length > 6 ? [plural(slots.length, "slot")] : slots.map(asOnPedal);
  return `Replaced or deleted: ${[...places, ...extras(backup)].join(", ")}`;
}

/** Fetch the list of backups and show it. */
async function loadBackups() {
  if (!state?.backups) return;
  listedVersion = state.backups.version;
  loadMost();
  const list = await ask("/backups");
  if (!list) {
    const words = "The list could not be loaded. Open this page again.";
    $("backup-list").replaceChildren(element("p", { textContent: words }));
    return;
  }
  $("backup-list").replaceChildren(...list.map((backup) =>
    element("button", { type: "button", onclick: () => openBackup(backup) },
      element("span", { textContent: when(backup.taken) }),
      element("span", { className: "what", textContent: contents(backup) }))));
}

let mostKept = null; // how many backups are kept at most, or null for all of them

/** Show how many backups are kept, and whether S3 lets the old ones go. */
async function loadMost() {
  const [kept, remote] = await Promise.all([ask("/most-backups"), ask("/remote")]);
  $("keep-most").hidden = !kept || !state?.backups;
  if (!kept) return;
  mostKept = kept.most;
  // One chosen in another way is shown too.
  const isListed = [...$("most-backups").options].some(({ value }) => value === String(mostKept ?? ""));
  if (!isListed) {
    $("most-backups").append(element("option", { value: mostKept, textContent: `${mostKept} backups` }));
  }
  $("most-backups").value = mostKept ?? "";
  $("keep-most-problem").hidden = !remote?.may_not_delete;
  write("keep-most-problem", "The old ones stay on S3, because the server's key may not delete there. It needs"
    + " permission to delete (s3:DeleteObject).");
}

/** Keep so many from now on. */
async function keepMost(most) {
  try {
    const answer = await fetch("/most-backups", {
      method: "POST", headers: { "Content-Type": "application/json" }, body: JSON.stringify({ most }),
    });
    if (!answer.ok) say((await answer.json()).problem);
  } catch {
    say("The server did not answer. Try again.");
  }
  loadMost();
}

/** Ask before old backups go, as nobody can bring them back. */
async function chooseMost() {
  const most = Number($("most-backups").value) || null;
  $("most-backups").value = mostKept ?? ""; // until somebody said yes
  if (!most) return keepMost(null);
  // Another phone can have chosen something else since this page was opened.
  const [now, count, remote] = await Promise.all([ask("/most-backups"), ask(`/most-backups/${most}`), ask("/remote")]);
  if (!now || !count || !remote) return say("The server did not answer. Try again.");
  const { going, until } = count;
  // Without a zone in it, a phone elsewhere shows the server's day, as the folder has it.
  const day = until && new Date(until).toLocaleDateString([], { dateStyle: "medium" });
  const isOnS3 = remote.enabled;
  // Keeping more than before deletes nothing, on S3 either.
  const isMore = now.most !== null && most >= now.most;
  if (!going && (!isOnS3 || isMore)) return keepMost(most);
  $("fewer-backups-title").textContent = `Keep only ${most} backups?`;
  $("fewer-backups-text").textContent = [
    going ? `This deletes ${going === 1 ? "an old backup" : `${going} old backups`} from the server, up to ${day}.`
      : "Nothing is deleted from the server now.",
    isOnS3 && `On S3 only ${most} stay, too.`,
    "From then on, each new backup pushes out an old one, also one you made yourself. Earlier versions of a preset that"
      + " were only in it go too. This cannot be undone.",
  ].filter(Boolean).join(" ");
  $("confirm-fewer").textContent = going ? `Delete ${going}` : `Keep ${most}`;
  $("confirm-fewer").onclick = () => {
    $("fewer-backups").close();
    keepMost(most);
  };
  $("fewer-backups").showModal();
}
$("most-backups").onchange = chooseMost;
$("cancel-fewer").onclick = () => $("fewer-backups").close();

let opened = null; // the backup being looked at

/** Show what is in a backup, to put back some or all of it. */
async function openBackup(backup) {
  opened = backup;
  $("backup-title").textContent = when(backup.taken);
  $("restore-all").hidden = true;
  $("backup-presets").replaceChildren();
  $("backup-parts").replaceChildren();
  $("backup").showModal();
  $("close-backup").focus({ preventScroll: true });
  const stored = await ask(`/backups/${encodeURIComponent(backup.id)}`);
  if (opened !== backup) return; // another one was opened meanwhile
  if (!stored) {
    const words = "It could not be loaded. Try again.";
    $("backup-presets").replaceChildren(element("p", { className: "empty", textContent: words }));
    return;
  }
  const parts = partsIn(backup, stored);
  drawRestoreAll(parts, stored.length);
  // A list of one thing would only repeat the button above it.
  const isMixed = parts.some(({ part }) => part !== "presets");
  $("backup-parts").replaceChildren(...isMixed ? parts.map(partRow) : []);
  drawStored(backup, stored);
  drawBackups(); // for buttons that cannot be used now
}

/** What can be put back from a backup: each part, and what to say before doing so. */
function partsIn(backup, stored) {
  const { settings, responses, favorites: saved, replaced, taken } = backup;
  const empty = stored.filter((p) => !p.file).length;
  const kept = "Ones added since then stay.";
  return [
    {
      part: "presets", count: stored.length, thing: "preset slot",
      question: replaced ? `Put back ${plural(stored.length, "preset")}?` : "Restore every preset?",
      consequences: `This puts ${plural(stored.length, "slot")} back as in the backup from ${when(taken)}.`
        + (empty ? ` Slots that were empty then are emptied: ${plural(empty, "slot")}.` : "")
        + " Slots that are already the same are left alone. Each one that is not takes about a second.",
    },
    {
      part: "settings", count: settings, thing: "global setting",
      consequences: "This puts the pedal's global settings back as they were, such as what its jacks and"
        + " footswitches do.",
    },
    {
      part: "responses", count: responses.length, thing: "impulse response", names: responses,
      consequences: `This puts each impulse response back in the slot it was in. ${kept}`,
    },
    {
      part: "favorites", count: saved.length, thing: "favorite block", names: saved,
      consequences: `This adds favorite blocks that are missing or changed. ${kept}`,
    },
  ].filter(({ count }) => count);
}

/** The button for everything in the backup. */
function drawRestoreAll(parts, slots) {
  const button = $("restore-all");
  const isSeveral = parts.length > 1;
  button.hidden = state.read_only || !parts.length;
  button.textContent = isSeveral || slots === 1 ? "Restore all of it" : `Restore all ${slots}`;
  button.dataset.restore = "all";
  button.onclick = () => {
    if (isSeveral || !slots) {
      const consequences = parts.map((p) => p.consequences).join(" ");
      confirmRestore("Restore all of it?", consequences, { parts: parts.map(({ part }) => part) });
    } else {
      confirmRestore(parts[0].question, parts[0].consequences);
    }
  };
}

/** One part of a backup, with a button for just that. */
function partRow({ part, count, thing, names = [], question, consequences }) {
  const name = plural(count, thing);
  const button = element("button", {
    type: "button", textContent: "Restore", ariaLabel: `Restore ${name}`, hidden: state.read_only,
    onclick: () => confirmRestore(question ?? `Restore ${name}?`, consequences, { parts: [part] }),
  });
  button.dataset.restore = part;
  return element("div", { className: "stored" },
    element("div", {}, element("div", { textContent: name }),
      ...names.length ? [element("div", { className: "now", textContent: names.join(", ") })] : []),
    button);
}

/** The presets in a backup, each with a button to put back just that one. */
function drawStored(backup, stored) {
  const now = (index) => presets.find((p) => p.index === index);
  // Unused slots that still are would only get in the way.
  const isUnused = (p) => !p.file || (!p.has_sound && isNew(now(p.index)));
  const listed = stored.filter((p) => backup.replaced || !isUnused(p));
  const left = stored.length - listed.length;
  const note = `Not listed: ${plural(left, "unused slot")}. Restoring everything includes them.`;
  $("backup-presets").replaceChildren(...listed.map((p) => storedRow(p, now(p.index)?.name)),
    ...left ? [element("p", { className: "empty", textContent: note })] : []);
}

/** One preset in a backup. `now` is what its slot is called on the pedal. */
function storedRow(preset, now) {
  const { index } = preset;
  const label = asOnPedal(preset.label);
  const name = preset.file ? preset.name : "Empty";
  const consequences = preset.file ? `This puts “${name}” in ${label}, in place of “${now}”.`
    : `This empties ${label}, which now has “${now}”.`;
  const button = element("button", {
    type: "button", textContent: "Restore", ariaLabel: `Restore ${label} ${name}`, hidden: state.read_only,
    onclick: () => confirmRestore(`Restore ${label}?`, consequences, { index }),
  });
  button.dataset.restore = index;
  const isRenamed = now !== undefined && now !== preset.name;
  return element("div", { className: "stored" },
    element("div", {},
      element("div", { className: "label", textContent: label }),
      element("div", { textContent: name }),
      ...isRenamed ? [element("div", { className: "now", textContent: `Now: ${now}` })] : []),
    button);
}

$("close-backup").onclick = () => $("backup").close();

/**
 * Ask before putting back one slot, or all of these parts if there is no index. `hear` plays it instead, if it can.
 * `changes` is what it changes.
 */
function confirmRestore(question, consequences,
  { index = null, parts = ["presets"], id = opened.id, hear = null, changes = [] } = {}) {
  const loses = state.edited && parts.includes("presets") && (index === null || index === state.preset);
  $("restore-title").textContent = question;
  $("restore-text").textContent = `${consequences} What is replaced is copied to the server first, so you can`
    + " put it back from here."
    + (loses ? droppedInWords() : "");
  $("restore-changes").replaceChildren(...listOf(changes));
  $("restore-changes").hidden = !changes.length;
  $("hear-version").hidden = $("hear-text").hidden = !hear;
  $("hear-version").disabled = state.comparing;
  $("hear-version").onclick = hear;
  $("hear-text").textContent = state.comparing ? "To hear it, go back to your changes first."
    : "“Hear it” plays it now and saves nothing. Undo goes back one step.";
  $("confirm-restore").textContent = hear ? "Put back" : "Restore";
  $("confirm-restore").onclick = () => {
    $("restore").close();
    const isVersion = $("versions").open;
    $("versions").close();
    $("backup").close();
    scrollTo(0, 0);
    const isSent = send({ type: "restore", backup: id, parts, index, discard: loses });
    if (isSent && isVersion) askedAt = state.backups.version;
  };
  if (!$("restore").open) $("restore").showModal();
}
$("cancel-restore").onclick = () => $("restore").close();
/* Says which of the server's own files were damaged, such as after a power cut. */

/** What each has, by the name of the file. */
const KEPT_IN = {
  "favorites.json": "your favorites",
  "notes.json": "your notes",
  "blocks.json": "your kept blocks",
  "setlists.json": "your set lists",
  "tracks.json": "the list of tracks",
  "ideas.json": "the list of ideas",
  "remote-storage.json": "the choices for Remote storage",
  "s3-keys.json": "the S3 key",
  "passcode.txt": "the passcode",
};
let damaged = []; // the names of those that nobody has seen yet

/** Ask for them. The server looks only when it starts, so once for each connection is enough. */
async function askForDamage() {
  damaged = await ask("/damaged") ?? [];
  if (state) drawDamage();
}

/** Say on the Live page what is missing since then, and what to do about it. */
function drawDamage() {
  $("damaged").hidden = offline || !damaged.length;
  if ($("damaged").hidden) return;
  const has = (name) => damaged.includes(name);
  const isKey = has("s3-keys.json");
  const isAboutS3 = isKey || has("remote-storage.json");
  const isList = ["favorites.json", "notes.json", "blocks.json", "setlists.json", "tracks.json"].some(has);
  const what = new Intl.ListFormat("en").format(damaged.map((name) => KEPT_IN[name]));
  const words = [`Firewalker could not read ${what} when it started. A power cut can cause that.`];
  if (has("remote-storage.json")) {
    words.push("Nothing is copied to S3 until you set up Remote storage again,"
      + ` with ${isKey ? "the key and " : ""}the same bucket and folder.`);
  } else if (isKey) words.push("Nothing is copied to S3 until you type in the key again under Remote storage.");
  if (isList) {
    words.push(isAboutS3 ? "After that, Restore from S3 on the same page brings back what was copied."
      : "If you copy to S3, tap Remote storage, then Restore from S3. Otherwise add what is missing again.");
  }
  if (has("ideas.json")) words.push("Your ideas are still there, but without their names and presets.");
  if (has("passcode.txt")) words.push("There is a new passcode, which every phone has to enter once.");
  write("damaged-text", words.join(" "));
  $("damaged-storage").hidden = !isAboutS3 && !isList;
  $("damaged-seen").classList.toggle("go", $("damaged-storage").hidden);
  $("damaged-seen").hidden = state.read_only;
}

$("damaged-storage").onclick = () => openPage("remote");
$("damaged-seen").onclick = async () => {
  const answer = await fetch("/damaged", { method: "POST" }).catch(() => null);
  if (!answer?.ok) return say("The server did not take that. Try again.");
  damaged = [];
  drawDamage();
};
/* Earlier versions of a preset, and copying it to another slot. */

/* ---------- Earlier versions ---------- */

let versionsOf = null; // the slot whose versions are listed
let wantedVersion = null; // the version that was asked for and does not play yet, and `then`, when it was like that
let wantedRow = null; // the row of the version that was tapped last, whose question opens once it is compared
let askedFor = null; // the version that the last question was about
const questions = new Map(); // what a tap on each listed version does, by its id
let drawnWith = {}; // whether there were unsaved changes when the versions were last drawn, and which backups
let askedAt = null; // the version of the backups when one was put back or copied from here

/** List how the preset in this slot once was, to put one of those back. */
$("open-versions").onclick = async () => {
  const { index, label } = presets[state.preset];
  versionsOf = index;
  wantedRow = askedFor = null;
  $("versions-title").textContent = `Earlier versions of ${asOnPedal(label)}`;
  $("versions-text").textContent = "Looking for them…";
  $("version-list").replaceChildren();
  $("versions").showModal();
  $("close-versions").focus({ preventScroll: true });
  await listVersions();
};
$("close-versions").onclick = () => $("versions").close();

/** Ask the server for the versions of that slot, and list them. */
async function listVersions() {
  const index = versionsOf;
  differences.clear(); // whoever taps meanwhile is not told what was so before
  const versions = await ask(`/versions/${index}`);
  if (!$("versions").open || versionsOf !== index) return;
  $("versions-text").textContent = versionsInWords(versions);
  comparer.disconnect();
  questions.clear();
  const giveBack = keepFocus($("version-list"));
  $("version-list").replaceChildren(...(versions ?? []).map((version) => versionRow(presets[index], version)));
  for (const row of $("version-list").children) comparer.observe(row);
  giveBack();
  drawVersions();
  askAgainAboutVersion();
}

/** A question that is open, or about to, would say what was so before the list was made anew. */
function askAgainAboutVersion() {
  if (wantedRow) questions.get(wantedRow.dataset.version)?.();
  else if ($("restore").open) {
    const question = questions.get(askedFor);
    if (question) question(true);
    else $("restore").close();
  }
}

const differences = new Map(); // what putting a version back would change, by its id, once somebody saw it

/** That of one version, from what the slot has now to how it was, or `null` if it cannot be told. */
function differenceOf(id) {
  if (!differences.has(id)) {
    const both = ask(`/versions/${versionsOf}/${encodeURIComponent(id)}`);
    differences.set(id, both.then((found) => {
      if (!found) differences.delete(id); // so that the next look asks again
      return found && changesSince(found.now, found.then);
    }));
  }
  return differences.get(id);
}

/** Versions that are the same are not listed, so there is something, such as a knob that snapshots change. */
const UNNAMED = "Changes that cannot be shown here";

/** The first of these changes, as a row has no room for all. */
function changesInShort(changes) {
  if (!changes) return "";
  if (!changes.length) return UNNAMED;
  const left = changes.length - 2;
  const first = changes.slice(0, 2).map(([what, how]) => `${what}: ${how}`).join("; ");
  return left > 0 ? `${first}; and ${left} more` : first;
}

/** Compares only what is on the screen, as each one makes the server ask the pedal. */
const comparer = new IntersectionObserver((seen) => {
  for (const { target: row, isIntersecting } of seen) {
    if (!isIntersecting) continue;
    comparer.unobserve(row);
    differenceOf(row.dataset.version).then((changes) => {
      row.querySelector(".how").textContent = changesInShort(changes);
    });
  }
});

/** Mark the version that is playing, and say so if somebody asked for it. */
function drawVersions() {
  for (const row of $("version-list").children) {
    row.querySelector(".playing").hidden = row.dataset.version !== state.version;
  }
  // Whoever saves or puts one back, here or on another phone, adds one and changes what the others are compared with.
  const { edited, backups } = state;
  const isOld = (drawnWith.edited && !edited) || drawnWith.backups !== backups?.version;
  drawnWith = { edited, backups: backups?.version };
  if (isOld && $("versions").open) listVersions();
  if (!wantedVersion || wantedVersion.id !== state.version) return;
  say(`This is ${wantedVersion.then}. Save keeps it. Undo goes back one step.`, true);
  wantedVersion = null;
  // What was playing may have joined them.
  if ($("versions").open) listVersions();
}

/** What the list of versions says about itself. */
function versionsInWords(versions) {
  if (!versions) return "They could not be loaded. Try again.";
  const kept = "The server keeps one when you save here, make a backup or let go of unsaved changes, but not when you"
    + " save on the pedal itself.";
  // A copy is made right before a save, so its time is that of the save which replaced it.
  const unsaved = versions.some((version) => version.unsaved) ? " One that was never saved is how it was at that time."
    : "";
  return versions.length
    ? `Tap one to hear it or put it back. Each is how the preset was just before that time.${unsaved} Below each is`
      + ` what would change if you put it back. ${kept}`
    : `There are none yet. ${kept}`;
}

/** One version, which a tap plays or puts back after a question. */
function versionRow({ index, label, name: now }, { id, taken, name, unsaved }) {
  const place = asOnPedal(label);
  const then = `${place} as it was ${unsaved ? "on" : "before"} ${when(taken)}`;
  const hear = () => {
    if (isHeld()) return;
    $("restore").close();
    wantedVersion = { id, then };
    edit({ type: "hear_version", backup: id });
  };
  const ask = async (isAgain = false) => {
    if (!isAgain) wantedRow = row;
    const late = new Promise((resolve) => { setTimeout(resolve, LONGEST_LOOK, null); });
    const changes = await Promise.race([differenceOf(id), late]);
    if (!$("versions").open || !row.isConnected) return;
    // Another one was tapped, or the question was answered meanwhile.
    if (isAgain ? !$("restore").open || askedFor !== id : wantedRow !== row) return;
    wantedRow = null;
    askedFor = id;
    confirmRestore(then, `“Put back” saves “${name}” in ${place}, in place of “${now}”.`,
      { index, id, hear, changes: changes?.length === 0 ? [[UNNAMED, ""]] : changes ?? [] });
  };
  const row = element("button", { type: "button", onclick: () => ask() },
  element("span", { textContent: when(taken) }),
  element("span", { className: "what", textContent: unsaved ? `${name} · Never saved` : name }),
  element("span", { className: "what how" }),
  element("span", { className: "playing", textContent: "Playing now", hidden: true }));
  row.dataset.version = id;
  questions.set(id, ask);
  return row;
}

/** Say how putting one back, or copying one, is going. */
function tellOutcome() {
  const { backups } = state;
  if (askedAt === null || !backups) return;
  if (backups.restoring !== null) say("Writing to the pedal… Leave it alone until this is done.", true);
  else if (backups.version !== askedAt) {
    askedAt = null;
    // A server that was started again knows nothing about it.
    const isGood = backups.problem === null && backups.restored !== null;
    say(backups.problem ?? backups.restored ?? "The server was restarted. Look whether it was done.", isGood);
  }
}

/* ---------- Copying a preset ---------- */

let copyOf = null; // the slot that is copied

/** Ask which unused slot gets a copy of the preset that is playing. */
$("open-copy").onclick = () => {
  const { index, label, name } = presets[state.preset];
  const hasRoom = listUnused($("copy-slot"), index);
  copyOf = index;
  $("copy-title").textContent = `Copy ${asOnPedal(label)} ${name}?`;
  $("copy-slot").hidden = $("confirm-copy").hidden = !hasRoom;
  const edits = state.edited ? " Your unsaved changes do not go along: it is copied as it was last saved." : "";
  $("copy-text").textContent = hasRoom ? "It stays here as well. Only slots called New Preset are listed,"
    + ` and one with a sound in it is never replaced.${edits}`
    : "Every slot has a preset. Delete one that you do not need first.";
  nameCopy();
  $("copy").showModal();
};

/** The button says where it goes. */
function nameCopy() {
  $("confirm-copy").textContent = `Copy to ${$("copy-slot").selectedOptions[0]?.textContent}`;
}
$("copy-slot").onchange = nameCopy;
$("cancel-copy").onclick = () => $("copy").close();
$("confirm-copy").onclick = () => {
  const to = Number($("copy-slot").value);
  const { name } = presets[copyOf];
  $("copy").close();
  if (!send({ type: "copy_preset", from: copyOf, to, name })) return;
  // Only a real pedal takes a while, and says when it is done.
  if (state.backups) askedAt = state.backups.version;
  else say(`${name} is in ${presets[to].label} now too.`, true);
};
/* Several tries of a sound, to switch between them and see how they differ. */

const MOST_TRIES = 6; // as the server has it

let comparedTries = null; // what the list on screen was made from

const keepTry = () => edit({ type: "keep_try" });

/** Playing one while the pedal is still busy with another would get lost. */
const hearTry = (number) => { if (stepping !== state.epoch) step("hear_try", { number }); };

/** The strip with the numbers, once there is a try, and the button for the first one. */
function drawTries() {
  const tries = offline || state.read_only ? [] : state.tries;
  $("keep-first").hidden = Boolean(offline || state.read_only || tries.length);
  $("keep-first").disabled = state.comparing;
  $("tries").hidden = !tries.length;
  reuse($("try-list"), tries.length).forEach((button, i) => {
    const number = tries[i];
    button.textContent = number;
    button.ariaLabel = `Try ${number}`;
    button.ariaPressed = String(number === state.trying && !state.comparing);
    button.disabled = state.comparing; // the saved version is only to be heard
    button.onclick = () => hearTry(number);
  });
  // What is a try already is not kept twice.
  $("keep-try").disabled = state.comparing || state.trying !== null || tries.length >= MOST_TRIES;
  if (!tries.length) $("compare-tries").close();
  if ($("compare-tries").open) listTries();
}
$("keep-first").onclick = $("keep-try").onclick = keepTry;
$("open-tries").onclick = () => {
  comparedTries = null;
  $("compare-tries").showModal();
  listTries();
  $("close-tries").focus({ preventScroll: true });
};
$("close-tries").onclick = () => $("compare-tries").close();

/** All of them, each with what is different from what is playing. */
function listTries() {
  const { tries, trying, epoch, comparing } = state;
  const from = JSON.stringify([tries, trying, epoch, comparing]);
  if (from === comparedTries) return;
  comparedTries = from;
  const giveBack = keepFocus($("tries-compared"));
  $("tries-compared").replaceChildren(...tries.map((number) => {
    const how = element("span", { className: "what", textContent: number === trying ? "Playing now" : "" });
    if (number !== trying) {
      ask(`/tries/${number}`).then((found) => {
        how.textContent = changesInShort(found && changesSince(found.now, found.then));
      });
    }
    return element("div", { className: "track-row" },
      element("button", { type: "button", disabled: comparing, onclick: () => hearTry(number) },
        element("span", { textContent: `Try ${number}` }), how),
      element("button", {
        type: "button", textContent: "×", ariaLabel: `Delete try ${number}`,
        onclick: () => edit({ type: "drop_try", number }),
      }));
  }));
  giveBack();
}
/* The Files page: presets and setlists to and from files. */

let isExporting = false;
let found = null; // the file that was chosen, as the server read it
let placing = null; // the place in the file of the preset to import, or `null` for all

/** Offer every slot in a menu, with this one chosen. */
function listSlots(select, chosen) {
  select.replaceChildren(...presets.map(({ index, label, name }) =>
    element("option", { value: index, textContent: `${asOnPedal(label)} ${name}` })));
  select.value = chosen;
}

/** Which of this can be used now, and how importing goes. */
function drawFiles() {
  const { backups } = state;
  const isBusy = Boolean(backups) && (backups.running !== null || backups.restoring !== null);
  $("export-choices").hidden = !backups;
  if (!backups) write("export-status", "Exporting needs a real pedal.");
  else if (!isExporting && $("export-status").textContent.endsWith("real pedal.")) write("export-status", "");
  for (const button of [$("export-one"), $("export-all")]) button.disabled = isBusy || isExporting;

  $("choose-file").hidden = !backups || state.read_only;
  $("import-found").hidden = !found || $("choose-file").hidden;
  $("import-progress").hidden = !isBusy;
  $("import-progress").value = backups?.running ?? backups?.restoring ?? 0;
  for (const button of $("files").querySelectorAll("[data-import]")) button.disabled = isBusy;
  write("import-status", importInWords(backups, isBusy));
}

/** How importing goes, in words. */
function importInWords(backups, isBusy) {
  if (!backups) return "Importing needs a real pedal.";
  if (state.read_only) return "This server only looks at the pedal, so nothing can be imported.";
  return isBusy ? backupsInWords(backups) : asOnPedal([backups.problem, backups.restored].filter(Boolean).join(" "));
}

/** Fetch what the server makes of something, or say why it cannot. `null` then. */
async function askForFile(address, options = OWN_MARK) {
  let answer;
  try {
    // A setlist starts with a space for each preset read, to show that it is on its way.
    answer = (await (await fetch(address, options)).text()).trimStart();
  } catch {
    say("The server did not answer. Try again.");
    return null;
  }
  try {
    const { problem } = JSON.parse(answer);
    if (!problem) return answer;
    say(problem);
  } catch {
    say("The server did not send all of it. Try again.");
  }
  return null;
}

/** Export something, and have the phone keep the file. */
async function exportAs(address, name, words) {
  isExporting = true;
  write("export-status", words);
  drawFiles();
  const file = await askForFile(address);
  isExporting = false;
  write("export-status", file ? `${name} is ready. Your browser keeps it with its downloads.` : "");
  drawFiles();
  if (!file) return;
  const href = URL.createObjectURL(new Blob([file], { type: "application/octet-stream" }));
  element("a", { href, download: name }).click();
  setTimeout(() => URL.revokeObjectURL(href), 60000); // Safari still reads it after the click
}

$("export-one").onclick = () => {
  const { index, label: stored, name } = presets[$("export-preset").value];
  const label = asOnPedal(stored);
  // Some signs in a preset's name cannot be in a file's.
  exportAs(`/presets/${index}`, `${label} ${name.replace(/[^\w '&()+-]/g, "_")}.hlx`, `Reading ${label}…`);
};
$("export-all").onclick = () =>
  exportAs("/setlist", "HX Stomp XL setlist.hls", "Reading every preset… This takes a few seconds.");

$("choose-file").onclick = () => $("import-file").click();
$("import-file").onchange = async () => {
  const [file] = $("import-file").files;
  if (!file) return;
  found = null;
  drawFiles();
  const answer = await askForFile("/files", { method: "POST", body: file });
  $("import-file").value = ""; // so that the same one can be chosen again
  if (!answer) return;
  found = JSON.parse(answer);
  drawFound(file.name);
  drawFiles();
};

/** What comes along from a file, in words. */
function foundInWords({ presets: inside }) {
  if (inside.every((p) => p.is_exact)) return "Everything comes back as it was exported.";
  return "This file was not made by this app, so the blocks, their settings and the tempo come in, but not"
    + " snapshots, footswitches or anything else assigned. Listen to each preset before you rely on it.";
}

/** Show what is in the file that was chosen. */
function drawFound(name) {
  const { is_setlist: isSetlist, presets: inside } = found;
  $("import-name").textContent = isSetlist ? `${name}: ${plural(inside.length, "slot")}` : name;
  $("import-note").textContent = foundInWords(found);
  $("import-all").hidden = !isSetlist;
  $("import-all").textContent = `Import all ${inside.length}`;
  $("import-list").replaceChildren(...inside.flatMap((p, at) => (p.is_empty ? [] : [foundRow(p, at)])));
}

/** One preset in the file, with a button to import just that. */
function foundRow({ name, blocks, notes }, at) {
  const chain = blocks.map(title).join(", ") || "No blocks";
  const button = element("button", {
    type: "button", textContent: "Import", ariaLabel: `Import ${name}`, onclick: () => askWhere(at),
  });
  button.dataset.import = at;
  return element("div", { className: "stored" },
    element("div", {},
      element("div", { textContent: name }),
      ...[chain, ...notes].map((words) => element("div", { className: "now", textContent: words }))),
    button);
}

/** Ask which slot a preset goes to: the first that nobody uses, unless told otherwise. */
function askWhere(at) {
  placing = at;
  $("place-title").textContent = `Import ${found.presets[at].name}?`;
  listSlots($("place-slot"), presets.find(isNew)?.index ?? state.preset);
  $("place-slot").hidden = false;
  tellWhere();
  $("place").showModal();
}

$("import-all").onclick = () => {
  placing = null;
  $("place-title").textContent = "Replace your presets with this setlist?";
  $("place-slot").hidden = true;
  tellWhere();
  $("place").showModal();
};

/** The slot that was chosen, or `null` for all of them. */
const slotChosen = () => (placing === null ? null : Number($("place-slot").value));

/** Whether importing loses unsaved changes. A preset that has to be put together is played for that. */
function losesEdits() {
  const coming = placing === null ? found.presets : [found.presets[placing]];
  const last = coming.length - 1;
  const isReplaced = placing === null ? state.preset <= last : slotChosen() === state.preset;
  return state.edited && (isReplaced || coming.some((p) => !p.is_exact));
}

/** Say what importing replaces and loses. */
function tellWhere() {
  const slot = slotChosen();
  const ends = [0, Math.min(found.presets.length, presets.length) - 1];
  const [first, last] = ends.map((index) => asOnPedal(presets[index].label));
  const consequences = slot === null
    ? `Every slot from ${first} to ${last} becomes as in the file. Slots that are empty there`
      + " are emptied."
    : `This replaces “${presets[slot].name}” in ${asOnPedal(presets[slot].label)}.`;
  $("place-text").textContent = `${consequences} What is replaced is copied to the server first, so you can put it`
    + ` back from Backups.${losesEdits() ? droppedInWords() : ""}`;
}
$("place-slot").onchange = tellWhere;
$("cancel-place").onclick = () => $("place").close();
$("confirm-place").onclick = () => {
  $("place").close();
  scrollTo(0, 0);
  send({ type: "import", file: found.id, preset: placing, slot: slotChosen(), discard: losesEdits() });
};
/* The pages for the pedal's own settings, and how slots are numbered. */

/* ---------- Device settings ---------- */

let settings = null; // what there is to set, once fetched

/** Look up how the pedal is set up. Its own menu may have been used meanwhile. */
async function openSettings() {
  if (!offline) send({ type: "read_settings" });
  settings ??= await ask("/settings");
  for (const page of ["settings", "preferences"]) {
    $(`${page}-list`).replaceChildren(...(settings ?? []).filter((s) => s.page === page).map(settingRow));
  }
  if (state) drawSettings();
}

/** A menu for one setting. */
function settingRow({ id, name, note, choices: named }) {
  const select = element("select", {
    className: "search",
    onchange: () => send({ type: "set_setting", setting: id, value: Number(select.value) }),
  }, ...byName(named).map((choice) => element("option", choice)));
  select.dataset.setting = id;
  return element("label", {}, name, element("span", { className: "what", textContent: note }), select);
}

/** Show where each setting stands. Those the pedal does not have are left out. */
function drawSettings() {
  const { settings: now, backups, read_only: isLocked } = state;
  const hasAny = Object.keys(now).length > 0;
  const isBusy = Boolean(backups) && backups.restoring !== null;
  for (const select of document.querySelectorAll("[data-setting]")) {
    const value = now[select.dataset.setting];
    select.closest("label").hidden = value === undefined;
    select.value = value;
    select.disabled = isLocked || isBusy;
  }
  let words = "These belong to the pedal, not to a preset. A change counts at once, for every preset.";
  if (offline) words = "The pedal keeps these. Connect to it to see them.";
  else if (!hasAny) words = "The pedal did not say how it is set up. Open this page again.";
  else if (!settings) words = "The settings could not be loaded. Open this page again.";
  else if (isLocked) words = "This server only looks at the pedal, so nothing can be changed here.";
  write("settings-status", words);
}

$("stereo-side").value = recall("stereo-side") ?? "left";
$("stereo-side").onchange = () => remember("stereo-side", $("stereo-side").value);

/* ---------- Slot labels ---------- */

/** The number that some people set the pedal to show instead of 01A. */
const isNumbered = () => state?.settings[27] === 1;

/** Words with preset slots called as the pedal's screen calls them now. */
const asOnPedal = (words) => (isNumbered() ? words.replace(/\b(\d\d)([A-D])\b/g, (_, bank, letter) =>
  String((bank - 1) * 4 + "ABCD".indexOf(letter)).padStart(3, "0")) : words);
/* The Impulse responses page. */

const RESPONSE_SLOTS = 128;
const LONGEST_RESPONSE_NAME = 35;

let coming = []; // sound files the server has made ready, each with its number there
let goal = null; // the slot whose IR is to be replaced by the file being chosen
let listedResponses = null; // what the list on screen was drawn from

/** What the pedal's screen calls a slot for an IR. */
const responseLabel = (slot) => `IR ${slot + 1}`;
const responseIn = (slot) => state.responses.find((r) => r.slot === slot);

/** The IRs on the pedal, and how writing them goes. */
function drawResponses() {
  const { responses, backups, read_only: isLocked } = state;
  const isBusy = Boolean(backups) && (backups.running !== null || backups.restoring !== null);
  $("choose-responses").hidden = isLocked || Boolean(offline);
  $("choose-responses").disabled = $("install-new").disabled = isBusy;
  $("responses-progress").hidden = !isBusy;
  $("responses-progress").value = backups?.running ?? backups?.restoring ?? 0;
  write("responses-status", responsesInWords(responses, backups, isBusy));
  if (isBusy) for (const id of ["response", "unload"]) $(id).close();
  const drawnFrom = JSON.stringify([responses, isBusy, isLocked]);
  if (drawnFrom === listedResponses) return;
  listedResponses = drawnFrom;
  const giveBack = keepFocus($("response-list"));
  $("response-list").replaceChildren(...responses.map((response) =>
    element("button", { type: "button", disabled: isBusy || isLocked, onclick: () => openResponse(response) },
      element("span", { textContent: response.name }),
      element("span", { className: "what", textContent: responseLabel(response.slot) }))));
  giveBack();
  if (coming.length) drawComing();
}

/** How many there are, and how writing them goes, in words. */
function responsesInWords(responses, backups, isBusy) {
  if (offline) return "The pedal keeps these. Connect to it to see them.";
  if (isBusy) return backupsInWords(backups);
  const count = `${responses.length} of ${RESPONSE_SLOTS} slots are used.`;
  return [backups?.problem, backups?.restored, count].filter(Boolean).join(" ");
}

/** Let somebody choose files, for one slot or for any. */
function chooseResponses(slot) {
  goal = slot;
  $("response-files").multiple = slot === null;
  $("response-files").click();
}
$("choose-responses").onclick = () => chooseResponses(null);

/** Have the server make each file ready, and ask where they go. */
$("response-files").onchange = async () => {
  const files = [...$("response-files").files];
  const slot = goal;
  const side = $("stereo-side").value;
  const ready = [];
  for (const file of files) {
    const answer = await askForFile(`/responses?side=${side}`, { method: "POST", body: file });
    if (answer) ready.push({ ...JSON.parse(answer), side, name: nameFrom(file.name) });
  }
  $("response-files").value = ""; // so that the same one can be chosen again
  if (!ready.length) return;
  const isFree = (place) => !responseIn(place);
  const free = Array.from({ length: RESPONSE_SLOTS }, (_, place) => place).filter(isFree);
  coming = ready.slice(0, RESPONSE_SLOTS).map((file, at) => ({ ...file, slot: slot ?? free[at] ?? at }));
  drawComing();
  $("new-responses").scrollIntoView({ block: "nearest" });
};

/** A name for an IR, from that of its file. The pedal only shows plain letters. */
const nameFrom = (file) =>
  file.replace(/\.\w+$/, "").replace(/[^ -~]/g, "").trim().slice(0, LONGEST_RESPONSE_NAME).trim() || "IR";

/** The files that were chosen, each with its name and slot to change. */
function drawComing() {
  $("new-responses").hidden = !coming.length;
  $("new-list").replaceChildren(...coming.map(comingRow));
  tellComing();
}

/** One file that was chosen. */
function comingRow(file) {
  const name = element("input", {
    className: "search", value: file.name, maxLength: LONGEST_RESPONSE_NAME, required: true, ariaLabel: "Name",
    autocomplete: "off", spellcheck: false, oninput: () => { file.name = name.value; },
  });
  const select = element("select", {
    className: "search", ariaLabel: `Slot for ${file.name}`,
    onchange: () => {
      file.slot = Number(select.value);
      tellComing();
    },
  }, ...Array.from({ length: RESPONSE_SLOTS }, (_, slot) => element("option", {
    value: slot, textContent: `${responseLabel(slot)} ${responseIn(slot)?.name ?? "(free)"}`,
  })));
  select.value = file.slot;
  const used = { left: "The left channel is", right: "The right channel is", mix: "A mix of both channels is" };
  const words = `This file is stereo. ${used[file.side]} used, as chosen under Presets and IRs.`;
  return element("div", { className: "new-response" }, name, select,
    ...file.is_stereo ? [element("div", { className: "now", textContent: words })] : []);
}

/** Say what is replaced, or why it cannot be done like this. */
function tellComing() {
  const slots = coming.map((file) => file.slot);
  const isTwice = new Set(slots).size < slots.length;
  const replaced = slots.map(responseIn).filter(Boolean).map((r) => r.name);
  let words = "Nothing on the pedal is replaced.";
  if (isTwice) words = "Two files cannot go in the same slot.";
  else if (replaced.length) {
    words = `This replaces ${replaced.join(", ")}, also in presets that use it. It is copied to the server first, so`
      + " you can put it back from Backups.";
  }
  $("new-text").textContent = words;
  $("install-new").setCustomValidity(isTwice ? words : "");
}

$("cancel-new").onclick = () => {
  coming = [];
  drawComing();
};
$("new-responses").onsubmit = (event) => {
  event.preventDefault();
  const files = coming.map(({ id, slot, name }) => ({ file: id, slot, name: straight(name) }));
  const chosen = coming;
  coming = [];
  drawComing();
  scrollTo(0, 0);
  send({ type: "install_responses", files }, () => {
    coming = chosen;
    drawComing();
  });
};

/** Offer what can be done with one of them. */
function openResponse({ slot, name }) {
  $("response-title").textContent = `${responseLabel(slot)}: ${name}`;
  $("response-name").value = name;
  $("response-form").onsubmit = (event) => {
    event.preventDefault();
    $("response").close();
    const now = straight($("response-name").value);
    if (now === name) return;
    send({ type: "rename_response", slot, was: name, name: now }, () => $("response").showModal());
  };
  $("replace-response").onclick = () => {
    $("response").close();
    chooseResponses(slot);
  };
  $("delete-response").onclick = () => {
    $("response").close();
    $("unload-title").textContent = `Delete ${name}?`;
    $("confirm-unload").onclick = () => {
      $("unload").close();
      send({ type: "delete_response", slot, name });
    };
    $("unload").showModal();
  };
  $("response").showModal();
}
$("close-response").onclick = () => $("response").close();
$("cancel-unload").onclick = () => $("unload").close();
/* The Firmware page. */

let newest = null; // the newest firmware there is, once looked up

/** Whether a version comes after another one, by the numbers that both have. */
function isLater(one, other) {
  const [ours, theirs] = [one, other].map((version) => version.split(".").map(Number));
  const place = theirs.findIndex((number, index) => index < ours.length && number !== ours[index]);
  return place >= 0 && ours[place] > theirs[place];
}

/** Which version the pedal has, and how the newest one compares. */
function drawFirmware() {
  const { firmware } = state;
  let words = "The pedal did not say which version it has.";
  if (offline) words = "Connect to the pedal to see which version it has.";
  else if (firmware) words = `Your pedal has version ${firmware}.`;
  write("firmware-now", words);
  $("firmware-steps").hidden = !newest || !firmware || !isLater(newest.version, firmware);
  if (!newest) return;
  const { version, released } = newest;
  const day = released && new Date(`${released}T12:00`).toLocaleDateString([], { dateStyle: "medium" });
  const about = day ? `${version}, released ${day}` : version;
  if (!firmware) write("firmware-newest", `The newest is ${about}.`);
  else if (isLater(version, firmware)) write("firmware-newest", `There is a newer one: ${about}.`);
  else write("firmware-newest", `That is up to date. The newest is ${about}.`);
}

$("check-firmware").onclick = async () => {
  $("check-firmware").disabled = true;
  write("firmware-newest", "Looking on Line 6’s website…");
  const answer = await askForFile("/firmware");
  $("check-firmware").disabled = false;
  write("firmware-newest", "");
  if (answer) newest = JSON.parse(answer);
  drawFirmware();
};
/* The Updates page: newer versions of this app, and whether the installed files are as they should be. */

let updatesTimer = 0;
let updatesAsked = 0; // counts the questions, as an earlier one can be answered last
let looked = 0; // how often the settings page has asked, while it is open
let installing = null; // the version that somebody just asked for, until the server says how it goes
let installingSince = 0;
let notBegun = null; // the one that the Pi did not begin to install
const TOO_LATE = 60_000; // The Pi begins within seconds
let checkedAt = 0; // when the last check was
let isChecking = false; // somebody waits for another one

/** Show which version this is, what is newer, and what the Pi is doing about it. */
async function openUpdates() {
  clearTimeout(updatesTimer);
  const turn = ++updatesAsked;
  const about = await ask("/update");
  if (turn !== updatesAsked || !["system", "updates"].includes(pageNow())) return;
  if (about) drawUpdates(about);
  // Soon after the settings are opened, the server has looked for a newer version.
  looked = pageNow() === "system" ? looked + 1 : 0;
  if (pageNow() === "updates" || (!about?.newest && looked < 3)) updatesTimer = setTimeout(openUpdates, 3000);
}

/** All that the server knows about versions. */
function drawUpdates({ version, build: commit, newest, can_install: canInstall, can_check: canCheck, work, check }) {
  write("version-now", `You have version ${version}, build ${commit}.`);
  const isNews = Boolean(newest?.is_newer);
  write("update-summary", isNews ? `Version ${newest.version} is available.`
    : "Newer versions of this app, and a check of its files.");
  if (work?.state && [installing, notBegun].includes(work.version)) installing = notBegun = null;
  else if (installing && Date.now() - installingSince > TOO_LATE) {
    notBegun = installing;
    installing = null;
  }
  const isWorking = Boolean(installing) || work?.state === "working";
  const going = installing ?? work?.version;
  if (isWorking) {
    write("update-status", `Installing version ${going}. That takes a minute or two. The app comes back by itself.`);
  } else if (notBegun) {
    write("update-status", `The Pi did not begin to install version ${notBegun}. Updates from the app may be switched`
      + " off on the Pi. Installing a version by hand switches them on again.");
  } else if (work?.words) write("update-status", work.words);
  else if (isNews) write("update-status", "");
  else if (work?.state === "done" && work.version === version) {
    write("update-status", `Version ${version} is installed.`);
  } else if (newest) write("update-status", "That is the newest version.");
  $("update-offer").hidden = !isNews || isWorking;
  $("look-for-update").disabled = isWorking;
  if (isNews) {
    write("offer-title", `Version ${newest.version}`);
    write("offer-notes", plain(newest.notes));
    $("install-update").hidden = !canInstall;
    $("install-update").onclick = () => askToInstall(newest.version, version);
  }
  $("offer-link").hidden = !newest;
  if (newest) {
    $("offer-page").href = newest.page;
    write("offer-page", `Read about version ${newest.version} on GitHub`);
  }
  $("installation").hidden = !canCheck;
  // One built between releases can be newer than the newest release, which then is no repair for it.
  const isRepair = canInstall && !isWorking && (isNews || newest?.version === version);
  // What was found before the last installation says nothing about these files.
  const isOld = work?.state === "done" && work.at > check?.at;
  drawCheck(isOld ? null : check, isRepair ? newest.version : null, version);
  if (isOld && !isChecking) {
    write("check-status", `Not checked since version ${work.version} was installed.`);
    $("check-list").replaceChildren();
  }
}

/** What is new, without the signs that make headings and links on GitHub. */
const plain = (notes) => notes.replace(/^#+\s*/gm, "").replace(/\*\*|`/g, "").replace(/\[([^\]]*)\]\([^)]*\)/g, "$1")
  .replace(/^[-*] /gm, "• ").trim();

/** What the last check of the files found, and the version that can be installed to repair it, if there is one. */
function drawCheck(check, repair, now) {
  const at = check?.at ?? 0;
  if (isChecking && at === checkedAt) return; // still at it
  isChecking = false;
  checkedAt = at;
  $("check-installation").disabled = false;
  $("repair").hidden = true;
  if (!check) return;
  const { version, files, changed, missing, unknown, rights, published } = check;
  const found = [
    ...changed.map((name) => `Changed: ${name}`), ...missing.map((name) => `Missing: ${name}`),
    ...unknown.map((name) => `Not from Firewalker: ${name}`),
    ...rights.map((name) => `Others could change it: ${name}`),
  ];
  const list = {
    same: " The list of checksums is the published one.",
    other: " The list of checksums is not the published one, as with a version built between releases.",
    none: " No list was published for this version to compare with.",
    unknown: " The published list of checksums could not be looked up.",
  }[published] ?? "";
  if (!version) write("check-status", "There is no list of what was installed. Install the app again, then check.");
  else if (!found.length) {
    write("check-status", `${when(check.at)}: all ${files} files are as they were installed.${list}`);
  } else {
    const what = found.length === 1 ? "1 thing is" : `${found.length} things are`;
    write("check-status", `${when(check.at)}: ${what} not as installed.${list}`);
  }
  const most = 20; // enough to see what is wrong
  const more = found.length > most ? [`And ${found.length - most} more`] : [];
  $("check-list").replaceChildren(...[...found.slice(0, most), ...more].map((text) => element("li", {}, text)));
  $("repair").hidden = !repair || !found.length;
  write("repair", repair === now ? `Install version ${repair} again` : `Repair by installing version ${repair}`);
  $("repair").onclick = () => askToInstall(repair, now);
}

/** Say what an update does, before it does it. */
function askToInstall(version, now) {
  $("confirm-update-title").textContent = version === now ? `Install version ${version} again?`
    : `Install version ${version}?`;
  $("confirm-update-text").textContent = "The app is gone for a minute or two, for everybody who uses it. Your presets"
    + ` and settings stay. If it does not start, ${version === now ? "it says so here" : `version ${now} comes back`}.`
    + (state?.edited ? " Your unsaved changes to the preset that is playing may be lost. Save them first." : "");
  $("yes-update").onclick = async () => {
    $("confirm-update").close();
    if (await tellUpdates({ to: "install", version })) {
      installing = version;
      installingSince = Date.now();
      notBegun = null;
      write("update-status", `Installing version ${version}…`);
      $("update-offer").hidden = true;
      $("repair").hidden = true;
    }
  };
  $("confirm-update").showModal();
}
$("no-update").onclick = () => $("confirm-update").close();

$("look-for-update").onclick = async () => {
  $("look-for-update").disabled = true;
  write("update-status", "Looking on GitHub…");
  const isDone = await tellUpdates({ to: "look" });
  $("look-for-update").disabled = false;
  write("update-status", "");
  if (isDone) openUpdates();
};

$("check-installation").onclick = async () => {
  if (!await tellUpdates({ to: "check" })) return;
  isChecking = true;
  $("check-installation").disabled = true;
  $("check-list").replaceChildren();
  write("check-status", "Checking…");
};

/** Ask the server for something. Says whether it does it. */
async function tellUpdates(wish) {
  const headers = { "Content-Type": "application/json" };
  try {
    const answer = await fetch("/update", { method: "POST", headers, body: JSON.stringify(wish) });
    if (answer.ok) return true;
    say((await answer.json()).problem);
  } catch {
    say("The server did not answer. Try again.");
  }
  return false;
}
/* The Tracks page, and the player on the Live page. */

const PART_OF_SONG = 1024 * 1024; // as much of it as the server takes at once, in bytes
const TRAINER = { from: 60, step: 5 }; // what the speed trainer begins with, in percent
const TRIES = 5; // for each part, as Wi-Fi can be gone for a moment

let tracks = { tracks: [], stereo: false, may_play: true }; // what the server keeps
let player = { id: null, playing: false, at: 0, tempo: null, problem: null, since: 0 }; // what is on there
let shownTrack = null; // the one that the player on the page was made for, with its sliders
let listedTracks = null; // what the list on screen was drawn from
let isAdding = false;
let lastPlayed = null; // the track that played last, which the Live page offers to play on
let isPutAway = false; // paused on its own page, so the Live page need not offer it
let clockTimer = 0;

const trackNow = () => tracks.tracks.find((track) => track.id === player.id);

/** Seconds as minutes and seconds. */
const clock = (seconds) => `${Math.floor(seconds / 60)}:${String(Math.floor(seconds % 60)).padStart(2, "0")}`;

/** Where the track is by now, in seconds. The server only says so once in a while. */
function trackPlace(track = trackNow()) {
  const gone = player.playing ? (performance.now() - player.since) / 1000 : 0;
  const at = player.at + gone * (player.tempo / 100);
  const [from, to] = track.loop ?? [0, Infinity];
  return player.at < to && at >= to ? from + ((at - from) % (to - from)) : Math.min(at, track.seconds);
}

/** Show the tracks, and the one that is on. */
function drawTracks() {
  drawLiveTrack();
  $("stereo").hidden = Boolean(offline);
  $("stereo").ariaChecked = String(tracks.stereo);
  write("stereo-state", tracks.stereo ? "On" : "Off");
  clearTimeout(clockTimer);
  if (pageNow() !== "tracks") return;
  const track = offline ? null : trackNow();
  for (const id of ["add-tracks", "track-list"]) $(id).hidden = Boolean(offline);
  write("tracks-note", tracksInWords());
  $("player").hidden = !track;
  if (track) drawPlayer(track);
  else shownTrack = null;
  drawTrackList();
}

/** What there is to say about them, if anything. */
function tracksInWords() {
  if (offline) return "The server plays these through your pedal, so they do not work offline.";
  if (!tracks.may_play) return "This server was started to look at the pedal, so it does not play tracks.";
  if (tracks.tracks.length) return "";
  return "Add songs from this device and play along. They come out of the pedal together with your guitar, and go on"
    + " when you change presets or lock your phone. Songs from streaming apps are locked, so those cannot be added.";
}

/** The track that is on, and how it goes. */
function drawPlayer(track) {
  if (shownTrack?.id !== track.id) shownTrack = makePlayer(track);
  write("track-name", track.name);
  shownTrack.place.show(trackPlace());
  shownTrack.volume.show(track.volume);
  shownTrack.tempo.show(track.tempo);
  write("play-track", player.playing ? "Pause" : "Play");
  $("play-track").disabled = !tracks.may_play;
  write("track-problem", player.problem ?? "");
  $("loop-now").hidden = !track.loop;
  if (track.loop) write("loop-text", `Loops from ${track.loop.map(clock).join(" to ")}`);
  drawTrainer(track);
  if (player.playing && !document.hidden) clockTimer = setTimeout(() => drawTracks(), 250);
}

/** The loop that gets faster, up to the tempo of the slider. */
function drawTrainer({ loop: part, trainer, tempo }) {
  $("trainer").hidden = !part;
  $("trainer-on").ariaChecked = String(Boolean(trainer));
  write("trainer-state", trainer ? "On" : "Off");
  $("trainer-choices").hidden = !trainer;
  if (!trainer) return;
  $("trainer-from").value = trainer.from;
  $("trainer-step").value = trainer.step;
  write("trainer-text", trainedInWords(trainer, tempo));
}

/** How far it got. */
function trainedInWords({ from }, tempo) {
  if (from >= tempo) return `To get faster, the loop has to begin below the tempo above, which is ${tempo}%.`;
  if (player.tempo >= tempo) return `Now at ${tempo}%, the tempo above.`;
  return `Now at ${player.tempo}%. It goes up to ${tempo}%, the tempo above.`;
}

/** Change how the loop gets faster. It begins again from there. */
function train(trainer) {
  send({ type: "train_track", id: player.id, trainer });
}
$("trainer-on").onclick = () => train(trackNow().trainer ? null : TRAINER);
for (const [name, least, most, step, sign] of [["from", 50, 115, 5, ""], ["step", 1, 10, 1, "+"]]) {
  const select = $(`trainer-${name}`);
  for (let value = least; value <= most; value += step) {
    select.append(element("option", { value, textContent: `${sign}${value}%` }));
  }
  select.onchange = () => train({ ...trackNow().trainer, [name]: Number(select.value) });
}

/** The slider to go elsewhere in a track or an idea. */
function placeSlider(song) {
  const { id, seconds } = song;
  return slider({
    name: "Position", value: trackPlace(song), min: 0, max: seconds, step: 1, patient: true,
    words: (at) => `${clock(at)} of ${clock(seconds)}`,
  }, false, (at) => send({ type: "seek_track", id, at }));
}

/** The sliders for a track. */
function makePlayer(track) {
  const { id, volume, tempo } = track;
  const place = placeSlider(track);
  const loud = slider({ name: "Track volume", value: volume, min: 0, max: 100, step: 1, unit: "%" }, false,
    (value) => send({ type: "set_track_volume", id, volume: value }));
  const speed = slider({ name: "Tempo", value: tempo, min: 50, max: 120, step: 5, unit: "%" }, false,
    (value) => send({ type: "set_track_tempo", id, tempo: value }));
  $("track-place").replaceChildren(place.node);
  $("track-volume").replaceChildren(loud.node);
  $("track-tempo").replaceChildren(speed.node);
  return { id, place, volume: loud, tempo: speed };
}

/** The preset that a track is for, if there is still one in that slot. */
function soundOf(track) {
  const preset = presets[track.preset];
  return preset && !isNew(preset) ? preset : null;
}

const presetInWords = ({ label, name }) => `${asOnPedal(label)} ${name}`;

/** All of them, by name. */
function drawTrackList() {
  const sounds = tracks.tracks.map(soundOf).map((sound) => sound && presetInWords(sound));
  const drawnFrom = JSON.stringify([tracks, sounds, player.id, player.playing]);
  if (drawnFrom === listedTracks) return;
  listedTracks = drawnFrom;
  const giveBack = keepFocus($("track-list"));
  const sorted = [...tracks.tracks].sort((a, b) => a.name.localeCompare(b.name, undefined, { numeric: true }));
  $("track-list").replaceChildren(...sorted.map((track) => {
    const isOn = track.id === player.id;
    const now = player.playing ? "Playing" : "Paused";
    const sound = soundOf(track);
    const more = sound ? ` · ${presetInWords(sound)}` : "";
    return element("div", { className: "track-row" },
      element("button", { type: "button", disabled: !tracks.may_play, onclick: () => toggleTrack(track.id) },
        element("span", { textContent: track.name }),
        element("span", {
          className: isOn ? "playing" : "what", textContent: (isOn ? now : clock(track.seconds)) + more,
        })),
      element("button", {
        type: "button", textContent: "…", ariaLabel: `Change or delete ${track.name}`, onclick: () => openTrack(track),
      }));
  }));
  giveBack();
}

/** Play a track or an idea, or pause it if it plays. A track's own preset comes first, but not on the Live page, where
 *  somebody has just chosen one. */
function toggleTrack(id) {
  const isPause = id === player.id && player.playing;
  const isHere = pageNow() === "tracks";
  isPutAway = isPause && (isHere || pageNow() === "ideas");
  if (isPause) {
    toPlay = null;
    send({ type: "pause_track" });
    return;
  }
  if (isHeld()) return;
  toPlay = null;
  // The server would say so too, but only after another preset was loaded in the middle of the recording.
  if (recorder?.is_on) {
    say("An idea is being recorded, so nothing else can play. Stop the recording first.");
    return;
  }
  const sound = isHere ? soundOf(tracks.tracks.find((track) => track.id === id)) : null;
  if (sound && sound.index !== state.preset) load(sound.index, false, id);
  else send({ type: ideas.some((idea) => idea.id === id) ? "play_idea" : "play_track", id });
}
$("play-track").onclick = () => toggleTrack(player.id);
$("restart-track").onclick = () => {
  const { id, loop: part } = trackNow();
  send({ type: "seek_track", id, at: part?.[0] ?? 0 });
};

/** Let somebody pause the track or idea without leaving the Live page, and play it on or again. */
function drawLiveTrack() {
  const idea = ideaNow();
  const track = offline ? null : trackNow() ?? idea;
  if (player.playing) lastPlayed = player.id;
  $("live-track").hidden = !track || !(player.playing || (track.id === lastPlayed && !isPutAway));
  if (!track) return;
  const words = `${player.playing ? "Pause" : "Play"} ${idea ? ideaName(idea) : track.name}`;
  write("live-track", player.problem ? `${words}\n${player.problem}` : words);
}
$("live-track").onclick = () => toggleTrack(player.id);

/** Repeat from here, or up to here. The other end stays where it was, if that is possible. */
function loop(isStart) {
  const { id, seconds, loop: part } = trackNow();
  const at = trackPlace();
  const [from, to] = part ?? [0, seconds];
  send({ type: "loop_track", id, part: isStart ? [at, to > at ? to : seconds] : [from < at ? from : 0, at] });
}
$("loop-from").onclick = () => loop(true);
$("loop-to").onclick = () => loop(false);
$("loop-off").onclick = () => {
  send({ type: "loop_track", id: player.id, part: null });
  $("loop-from").focus({ preventScroll: true }); // as this button goes
};
$("stereo").onclick = () => send({ type: "set_track_stereo", stereo: !tracks.stereo });

/** The presets to choose from in a menu, by slot. An unused slot is only there if it was `chosen`. */
const presetOptions = (chosen) => presets.filter((preset) => !isNew(preset) || preset.index === chosen)
  .map((preset) => element("option", { value: preset.index, textContent: presetInWords(preset) }));

/** Offer the presets that a track can be for, by slot. */
function listSounds(select, chosen) {
  select.replaceChildren(element("option", { value: "", textContent: "Whatever is on" }), ...presetOptions());
  select.value = chosen ?? "";
}

/** Offer what can be done with a track. */
function openTrack(track) {
  const { id, name } = track;
  const before = soundOf(track)?.index ?? null;
  listSounds($("track-sound"), before);
  $("track-title").textContent = name;
  $("track-new-name").value = name;
  $("track-form").onsubmit = (event) => {
    event.preventDefault();
    $("track").close();
    const now = $("track-new-name").value.trim();
    if (now && now !== name) send({ type: "rename_track", id, name: now });
    const { value } = $("track-sound");
    const preset = value ? Number(value) : null;
    if (preset !== before) send({ type: "set_track_preset", id, preset });
  };
  $("delete-track").onclick = () => {
    $("track").close();
    $("untrack-title").textContent = `Delete ${name}?`;
    $("confirm-untrack").onclick = () => {
      $("untrack").close();
      send({ type: "delete_track", id });
    };
    $("untrack").showModal();
  };
  $("track").showModal();
}
$("close-track").onclick = () => $("track").close();
$("cancel-untrack").onclick = () => $("untrack").close();

/** Ask the server something about a song that is on its way. An error says what went wrong. */
async function tellAboutSong(address, options) {
  for (let left = TRIES; ; left -= 1) {
    // Also nothing if it is not from this server, but from one in front of it while this one starts.
    const answer = await fetch(address, { method: "POST", ...options }).then((got) => got.json()).catch(() => null);
    if (answer?.problem) throw new Error(answer.problem);
    if (answer) return answer;
    if (left <= 1) throw new Error("The server did not answer. Try again.");
    await new Promise((done) => { setTimeout(done, 1000); });
  }
}

/** Send a song to the server, a part at a time. `tell` hears how much of it is there, from 0 to 1. */
async function addTrack(file, tell) {
  const { id } = await tellAboutSong("/tracks", {
    headers: { "Content-Type": "application/json" },
    body: JSON.stringify({ name: file.name.replace(/\.\w+$/, ""), size: file.size }),
  });
  for (let at = 0; ;) {
    tell(at / file.size);
    const answer = await tellAboutSong(`/tracks/${id}/${at}`, { body: file.slice(at, at + PART_OF_SONG) });
    if (answer.is_done) return;
    if (answer.is_checking) await new Promise((done) => { setTimeout(done, 1000); });
    at = answer.is_checking ? file.size : answer.at;
  }
}

$("choose-tracks").onclick = () => $("track-files").click();
$("track-files").onchange = async () => {
  const files = [...$("track-files").files];
  $("track-files").value = ""; // so that the same one can be chosen again
  if (!files.length) return;
  isAdding = true;
  $("choose-tracks").disabled = true;
  $("tracks-progress").hidden = false;
  const failed = [];
  for (const [at, file] of files.entries()) {
    const which = files.length > 1 ? ` (${at + 1} of ${files.length})` : "";
    write("tracks-status", `Adding ${file.name}${which}…`);
    try {
      await addTrack(file, (part) => { $("tracks-progress").value = (at + part) / files.length; });
    } catch ({ message }) {
      failed.push(`${file.name}: ${message}`);
    }
  }
  isAdding = false;
  $("choose-tracks").disabled = false;
  $("tracks-progress").hidden = true;
  const added = files.length - failed.length;
  write("tracks-status", [added && `${plural(added, "track")} added.`, ...failed].filter(Boolean).join(" "));
};
/* Ideas: the Record button on the Live page, and the page with what was recorded. */

let ideas = []; // what the server keeps
let recorder = null; // what it records now, once it has said so
let shownIdea = null; // the one that the player on the page was made for, with its slider
let listedIdeas = null; // what the list on screen was drawn from
let ideaTimer = 0;

const ideaNow = () => ideas.find((idea) => idea.id === player.id);

/** When an idea was played, to the second: several goes at the same riff can fit into a minute. */
const playedAt = ({ made }) => new Date(made * 1000).toLocaleString([], { dateStyle: "medium", timeStyle: "medium" });

/** What to call an idea: by when it was played, unless somebody gave it a name. */
const ideaName = (idea) => idea.name ?? playedAt(idea);

/** What else there is to say about it. */
const aboutIdea = (idea) => [idea.name && playedAt(idea), asOnPedal(idea.preset)].filter(Boolean).join(" · ");

/** Take in how the recording goes, and say when it is over. */
function takeRecorder(message) {
  const before = recorder;
  recorder = message;
  if (before?.is_on && !recorder.is_on) {
    if (recorder.problem) say(recorder.problem);
    else if (recorder.is_kept) say("Kept under Ideas in the menu.", true);
    else if (recorder.is_kept === false) say("Nothing was recorded.");
    else say("The recording stopped, as the server started again. Look under Ideas in the menu for what was kept.");
  }
  drawIdeas();
}

/** Draw the button that records, and the page if it is open. */
function drawIdeas() {
  drawRecord();
  clearTimeout(ideaTimer);
  if (pageNow() !== "ideas") return;
  const idea = offline ? null : ideaNow();
  $("idea-list").hidden = Boolean(offline);
  write("ideas-note", ideasInWords());
  write("ideas-status", offline ? "" : recorder?.problem ?? "");
  $("idea-player").hidden = !idea;
  if (idea) drawIdeaPlayer(idea);
  else shownIdea = null;
  drawIdeaList();
}

/** It records for everybody, so each phone can stop it. */
function drawRecord() {
  $("record").hidden = !recorder || Boolean(offline);
  if ($("record").hidden) return;
  $("record").classList.toggle("on", recorder.is_on);
  const isHeard = recorder.seconds !== null;
  write("record-text", recorder.is_on ? (isHeard ? `Stop ${clock(recorder.seconds)}` : "Starting…") : "Record");
}
$("record").onclick = () => {
  if (recorder.is_on) {
    send({ type: "stop_recording" });
    return;
  }
  const { label, name } = presets[state.preset];
  // With changes that are not saved, the preset alone would not sound like this later.
  send({ type: "record_idea", preset: `${label} ${name}${state.edited ? ", edited" : ""}` });
};

/** What there is to say about them. */
function ideasInWords() {
  if (offline) return "The server keeps your ideas and plays them through your pedal, so they do not work offline.";
  if (recorder?.is_on) return "Recording now. It shows up here once you stop it on the Live page.";
  if (!tracks.may_play) {
    return "This server was started to look at the pedal, so it does not play ideas. You can still record and download"
      + " them.";
  }
  if (ideas.length) return "Ideas are only on the server, with no other copy. Download the ones you want to keep.";
  return "Nothing is recorded yet. Tap Record on the Live page and play. The server keeps what you hear, and also the"
    + " guitar only, without any amp or effects.";
}

/** The idea that is on, and how far it is. */
function drawIdeaPlayer(idea) {
  if (shownIdea?.id !== idea.id) shownIdea = makeIdeaPlayer(idea);
  write("idea-name", ideaName(idea));
  shownIdea.place.show(trackPlace(idea));
  write("play-idea", player.playing ? "Pause" : "Play");
  write("idea-problem", player.problem ?? "");
  if (player.playing && !document.hidden) ideaTimer = setTimeout(drawIdeas, 250);
}

/** The slider for an idea. */
function makeIdeaPlayer(idea) {
  const { id } = idea;
  const place = placeSlider(idea);
  $("idea-place").replaceChildren(place.node);
  return { id, place };
}
$("play-idea").onclick = () => toggleTrack(player.id);
$("restart-idea").onclick = () => send({ type: "seek_track", id: player.id, at: 0 });

/** All of them, the newest first. */
function drawIdeaList() {
  const drawnFrom = JSON.stringify([ideas, tracks.may_play, player.id, player.playing, isNumbered()]);
  if (drawnFrom === listedIdeas) return;
  listedIdeas = drawnFrom;
  const giveBack = keepFocus($("idea-list"));
  $("idea-list").replaceChildren(...[...ideas].sort((a, b) => b.made - a.made).map((idea) => {
    const isOn = idea.id === player.id;
    const now = player.playing ? "Playing" : "Paused";
    const about = aboutIdea(idea);
    return element("div", { className: "track-row" },
      element("button", { type: "button", disabled: !tracks.may_play, onclick: () => toggleTrack(idea.id) },
        element("span", { textContent: ideaName(idea) }),
        element("span", {
          className: isOn ? "playing" : "what",
          textContent: (isOn ? now : clock(idea.seconds)) + (about && ` · ${about}`),
        })),
      element("button", {
        type: "button", textContent: "…", ariaLabel: `Rename, download or delete ${ideaName(idea)}`,
        onclick: () => openIdea(idea),
      }));
  }));
  giveBack();
}

/** Take the name that is typed in, if there is a new one, and close the question. Gives what the idea is called now. */
function nameIdea(idea) {
  $("idea").close();
  const now = $("idea-new-name").value.trim();
  if (now && now !== idea.name) send({ type: "rename_idea", id: idea.id, name: now });
  return now || ideaName(idea);
}

/** Have the phone keep one of the two sounds. It is too large to fetch it here first. */
function downloadIdea(idea, which, words) {
  // Some signs in a name cannot be in a file's.
  const name = `${nameIdea(idea)} ${words}`.replace(/[^\p{L}\p{N} '&()+-]/gu, "_");
  element("a", { href: `/ideas/${idea.id}/${which}`, download: `${name}.wav` }).click();
}

/** Offer what can be done with an idea. */
function openIdea(idea) {
  const { id, name } = idea;
  $("idea-title").textContent = ideaName(idea);
  $("idea-new-name").value = name ?? "";
  $("idea-new-name").placeholder = ideaName(idea);
  $("idea-form").onsubmit = (event) => {
    event.preventDefault();
    nameIdea(idea);
  };
  $("download-sound").onclick = () => downloadIdea(idea, "sound", "sound");
  $("download-guitar").onclick = () => downloadIdea(idea, "guitar", "guitar only");
  $("delete-idea").onclick = () => {
    $("idea").close();
    $("forget-idea-title").textContent = `Delete ${ideaName(idea)}?`;
    $("confirm-forget-idea").onclick = () => {
      $("forget-idea").close();
      send({ type: "delete_idea", id });
    };
    $("forget-idea").showModal();
  };
  $("idea").showModal();
}
$("close-idea").onclick = () => $("idea").close();
$("cancel-forget-idea").onclick = () => $("forget-idea").close();
/* The Set lists page and the page of one list, and playing through a list on the Live page. */

let setlists = []; // what the server has
let shownList = Number(recall("shown-set-list")) || null; // the one whose page was opened last
let songNow = recallSong(); // the song that is on, and the list it is played from
// The song whose preset the pedal was asked for, until it plays. `isUnsure` if the line was lost since.
let songNext = null;
let newList = null; // the name of the list that was asked for, to open it once it is there
let drawnList = null; // what the songs on screen were drawn from

/** What was on when the app was last open. */
function recallSong() {
  try {
    return JSON.parse(recall("song-now"));
  } catch {
    return null; // whatever stands there must not keep the app from starting
  }
}

/** Note which song is on. `null` stops playing from a list. */
function setSong(song) {
  songNow = song && { list: song.list, song: song.song };
  songNext = null;
  remember("song-now", JSON.stringify(songNow));
  drawSetlists();
}

const setlistOf = (id) => setlists.find((list) => list.id === id);

/** The list that is played from, and the place of a song in it. `null` if one of them is gone. */
function placeInSet({ list: id, song } = {}) {
  const list = setlistOf(id);
  const at = list ? list.songs.findIndex((one) => one.id === song) : -1;
  return at < 0 ? null : { list, at };
}

/** What a song is called: by its own name, or else by that of its preset. */
const songInWords = ({ name, preset }) => name || presets[preset]?.name;

/** Take the lists from the server. */
function takeSetlists(lists) {
  setlists = lists;
  named = null; // it was taken, so no later problem is about it
  const added = newList !== null && lists.find((list) => list.name === newList);
  drawSetlists();
  if (added) {
    newList = null;
    openList(added.id);
  }
}

/** Show them, wherever they are in sight. */
function drawSetlists() {
  if (carried?.strip === $("song-list") && carried.dropped) stopCarrying();
  if (state) drawStage(); // with the song that is on
  if (pageNow() === "setlists") drawListOfLists();
  if (pageNow() === "setlist") drawSongs();
}

/** Every set list, by name. */
function drawListOfLists() {
  const none = "No set lists yet. Make one, and add songs in the order you play them, each with its preset.";
  write("setlists-note", offline ? "Set lists do not work offline." : setlists.length ? "" : none);
  $("new-setlist").hidden = Boolean(offline);
  const giveBack = keepFocus($("setlist-list"));
  const sorted = offline ? [] : setlists.toSorted((a, b) => alphabetically(a.name, b.name));
  $("setlist-list").replaceChildren(...sorted.map(({ id, name, songs }) => {
    const isOn = placeInSet(songNow ?? undefined)?.list.id === id;
    const open = element("button", { type: "button", onclick: () => openList(id) },
      element("span", { textContent: name }),
      element("span", {
        className: isOn ? "playing" : "what", textContent: `${isOn ? "Playing · " : ""}${plural(songs.length, "song")}`,
      }));
    open.dataset.list = id;
    return open;
  }));
  giveBack();
}

/** Open the page of one. */
function openList(id) {
  shownList = id;
  remember("shown-set-list", id);
  openPage("setlist");
  drawSetlists();
}

/** The songs of the list that is open. */
function drawSongs() {
  const list = offline ? null : setlistOf(shownList);
  const on = placeInSet(songNow ?? undefined);
  const isOn = Boolean(list) && on?.list === list;
  write("setlist-title", list?.name ?? "Set list");
  for (const id of ["song-list", "add-songs", "change-setlist"]) $(id).hidden = !list;
  $("stop-set").hidden = !isOn;
  if (!list) {
    write("setlist-note", offline ? "Set lists do not work offline." : "This set list is no longer there.");
    return;
  }
  const note = "Tap a song to play from there. Press one for a moment to drag it to another place.";
  write("setlist-note", !list.songs.length ? "No songs yet. Add the first one." : state?.read_only ? "" : note);
  const drawnFrom = JSON.stringify([list, isOn && on.at, state?.read_only,
    list.songs.map(({ preset }) => presets[preset]?.name), isNumbered()]);
  if (drawnFrom === drawnList) return;
  drawnList = drawnFrom;
  if (carried?.strip === $("song-list")) stopCarrying(); // what it was carried over is replaced
  const giveBack = keepFocus($("song-list"));
  $("song-list").replaceChildren(...list.songs.map((song, at) => songRow(list, song, at, isOn && on.at === at)));
  giveBack();
}

/** One song in the list, with a button to change it. */
function songRow(list, song, at, isOn) {
  const preset = presets[song.preset];
  const sound = preset ? presetInWords(preset) : "";
  const play = element("button", {
    type: "button", disabled: Boolean(state?.read_only), onclick: () => playSong(list, song, true),
    ariaCurrent: isOn ? "true" : null,
  }, element("span", { textContent: `${at + 1}. ${songInWords(song)}` }),
  element("span", { className: isOn ? "playing" : "what", textContent: sound }));
  play.dataset.song = song.id;
  const more = element("button", {
    type: "button", textContent: "…", ariaLabel: `Change or remove ${songInWords(song)}`,
    onclick: () => openSong(list, song),
  });
  more.dataset.change = song.id;
  return element("div", { className: "track-row song" }, play, more);
}

/* ---------- Playing ---------- */

/** Whether the pedal is still on its way to another preset. */
const isUnderWay = () => Boolean(steps)
  || Boolean(songNext && !songNext.isUnsure && Date.now() - songNext.since < ANSWER);

/** Play a song from a list: load its preset, unless that is on, and `look` at it on the Live page. */
function playSong(list, song, look = false) {
  const next = { list: list.id, song: song.id };
  if (song.preset === state.preset && !isUnderWay()) {
    setSong(next);
    if (look) openPage("sound");
    return;
  }
  load(song.preset, look, null, next);
}

/** The song that was tapped is on once the pedal has its preset. Until then, and without it, the last one stays. */
function arriveAtSong() {
  if (!songNext) return;
  if (Date.now() - songNext.since > ANSWER) songNext = null; // whoever loads that preset now means something else
  else if (state.epoch !== songNext.epoch && state.preset === songNext.preset) setSong(songNext);
}

/** Go to the next song or the one before. Quick taps count from where those before them lead. */
function stepSong(by) {
  const now = placeInSet(songNext && isUnderWay() ? songNext : songNow);
  const song = now?.list.songs[now.at + by];
  if (song) playSong(now.list, song);
}
$("set-back").onclick = () => stepSong(-1);
$("set-on").onclick = () => stepSong(1);
$("open-set").onclick = () => openList(songNow.list);
$("stop-set").onclick = () => {
  setSong(null);
  $("add-songs").focus({ preventScroll: true }); // as this button goes
};

/** The set list that is played from, if any can be now. */
const setOnLive = () => (offline || state.read_only || !songNow ? null : placeInSet(songNow));

/** Say on the Live page which song is on, and which comes next. */
function drawSet() {
  const now = setOnLive();
  $("set-now").hidden = !now;
  if (!now) return;
  const { list: { songs, name }, at } = now;
  const [before, after] = [songs[at - 1], songs[at + 1]];
  write("set-song", `${at + 1} of ${songs.length}: ${songInWords(songs[at])}`);
  write("set-next", after ? `Next: ${songInWords(after)}` : `Last song of ${name}`);
  // At either end, an arrow can no longer be used. What the keyboard was on must not get lost with it.
  const isAtEnd = (!before && document.activeElement === $("set-back"))
    || (!after && document.activeElement === $("set-on"));
  $("set-back").disabled = !before;
  $("set-on").disabled = !after;
  if (isAtEnd) $("open-set").focus({ preventScroll: true });
  $("set-back").ariaLabel = before ? `Previous song: ${songInWords(before)}` : "Previous song";
  $("set-on").ariaLabel = after ? `Next song: ${songInWords(after)}` : "Next song";
}

/* ---------- Changing ---------- */

/** Ask what to call a new list, or one that is there. */
function askForName(list) {
  $("name-setlist-title").textContent = list ? `Rename ${list.name}` : "New set list";
  $("setlist-name").value = list?.name ?? "";
  $("confirm-name-setlist").textContent = list ? "Rename" : "Create";
  $("name-setlist-form").onsubmit = (event) => {
    event.preventDefault();
    if (isHeld()) return;
    $("name-setlist").close();
    const name = $("setlist-name").value.trim();
    if (name === list?.name) return;
    if (!list) newList = name;
    const again = () => $("name-setlist").showModal();
    send(list ? { type: "rename_setlist", id: list.id, name } : { type: "add_setlist", name }, again);
  };
  $("name-setlist").showModal();
}
$("new-setlist").onclick = () => askForName(null);
$("rename-setlist").onclick = () => askForName(setlistOf(shownList));
$("cancel-name-setlist").onclick = () => $("name-setlist").close();

/** Ask before something goes. */
function askToTakeOut(title, text, button, go) {
  $("take-out-title").textContent = title;
  $("take-out-text").textContent = text;
  $("confirm-take-out").textContent = button;
  $("confirm-take-out").onclick = () => {
    $("take-out").close();
    go();
  };
  $("take-out").showModal();
}
$("cancel-take-out").onclick = () => $("take-out").close();
$("delete-setlist").onclick = () => {
  const { id, name } = setlistOf(shownList);
  const text = "This deletes it on every phone. The presets in it stay as they are.";
  askToTakeOut(`Delete ${name}?`, text, "Delete", () => {
    if (send({ type: "delete_setlist", id })) openPage("setlists");
  });
};

/** Offer the presets for a song, by slot. */
function listForSong(select, chosen) {
  select.replaceChildren(...presetOptions(chosen));
  select.value = chosen;
}

$("add-songs").onclick = () => {
  listForSong($("new-song-preset"), state.preset);
  $("new-song-name").value = "";
  write("add-song-status", "");
  $("add-song").showModal();
};
$("close-add-song").onclick = () => $("add-song").close();
// It stays open, as a list has many songs.
$("add-song-form").onsubmit = (event) => {
  event.preventDefault();
  const [preset, name] = [Number($("new-song-preset").value), $("new-song-name").value.trim()];
  if (!send({ type: "add_song", setlist: shownList, name, preset })) return;
  write("add-song-status", `Added ${songInWords({ name, preset })}.`);
  $("new-song-name").value = "";
};

/** Offer what can be done with a song. */
function openSong(list, song) {
  const title = songInWords(song);
  const place = list.songs.indexOf(song);
  $("song-title").textContent = title;
  $("song-name").value = song.name;
  listForSong($("song-preset"), song.preset);
  $("song-place").replaceChildren(...list.songs.map((_, at) => element("option", { value: at, textContent: at + 1 })));
  $("song-place").value = place;
  const which = { setlist: list.id, song: song.id };
  $("song-form").onsubmit = (event) => {
    event.preventDefault();
    $("song").close();
    const [name, preset] = [$("song-name").value.trim(), Number($("song-preset").value)];
    // What was not changed here may have been elsewhere meanwhile, such as by moving the preset.
    const now = setlistOf(list.id)?.songs.find(({ id }) => id === song.id) ?? song;
    const wish = {
      name: name === song.name ? now.name : name, preset: preset === song.preset ? now.preset : preset,
    };
    if (wish.name !== now.name || wish.preset !== now.preset) send({ type: "change_song", ...which, ...wish });
    const to = Number($("song-place").value);
    if (to !== place) send({ type: "move_song", ...which, to });
  };
  $("remove-song").onclick = () => {
    $("song").close();
    const text = `This removes it from ${list.name} on every phone. Its preset stays as it is.`;
    askToTakeOut(`Remove ${title}?`, text, "Remove",
      () => send({ type: "remove_song", ...which }));
  };
  $("song").showModal();
}
$("close-song").onclick = () => $("song").close();
/* The Remote storage page, for copies in S3. */

let remoteTimer = null; // looks again while the page is open

/** How copying goes, in words. */
function remoteInWords(remote) {
  if (!remote.can_copy) return "This server has a pretend pedal, so it has nothing to copy.";
  if (remote.restoring) return "Restoring.";
  if (!remote.enabled) return "Off.";
  if (remote.copying && !remote.waiting) return "Looking for new files…";
  if (remote.copying) return `Copying. ${plural(remote.waiting, "file")} to go.`;
  if (remote.problem) return `${remote.problem} It tries again every few minutes.`;
  if (!remote.copied) return "On. There is nothing to copy yet.";
  const when = new Date(remote.last * 1000).toLocaleString([], { dateStyle: "medium", timeStyle: "short" });
  return `Up to date. ${plural(remote.copied, "file")} copied, the last on ${when}.`;
}

/** How bringing things back goes, or went. */
function restoredInWords({ restoring, waiting, restored, restore_problem: problem }) {
  if (restoring) return waiting ? `${plural(waiting, "file")} to go.` : "Looking for what is missing…";
  if (problem) return `${problem} What had arrived by then is here.`;
  if (restored === 0) return "Nothing was missing here.";
  return restored ? `Brought back ${plural(restored, "file")}. The backups are under Settings > Backups.` : "";
}

/** Which key the server gets in with. It never tells the secret. */
function keysInWords({ has_keys: hasKeys, key_id: id }) {
  if (id) return `Access key ID: ${id}.`;
  if (hasKeys) return "The server found a key on its own computer. One typed here goes first.";
  return "The server has no key yet.";
}

/** Show how it goes. What is typed into the form stays as it is. */
function drawRemote(remote) {
  write("remote-status", remoteInWords(remote));
  write("remote-restored", restoredInWords(remote));
  const { left_out: secret, unread } = remote;
  $("remote-left-out").hidden = !secret.length && !unread.length;
  write("remote-left-out", [
    secret.length && `Not copied, as there seems to be a password or a key in ${
      plural(secret.length, "file")}: ${secret.join(", ")}.`,
    unread.length && `Not copied, as the server cannot read ${
      plural(unread.length, "file")}: ${unread.join(", ")}.`,
    "All other files are copied as usual.",
  ].filter(Boolean).join(" "));
  $("copy-now").disabled = !remote.can_copy || !remote.enabled || remote.copying || remote.restoring;
  $("restore-remote").disabled = !remote.can_copy || !remote.bucket || !remote.has_keys || remote.restoring;
  const where = remote.endpoint ? `Files go to ${remote.endpoint}.` : "";
  write("remote-keys-now", `${keysInWords(remote)} ${where}`.trim());
  $("remove-keys").hidden = !remote.key_id;
  isRemoteStopped = remote.stopped;
  drawStopped();
  for (const part of ["key-id", "key-secret", "save-keys"]) $(part).disabled = !remote.can_copy;
}

/** Fill in the form, and keep looking how it goes. */
async function openRemote() {
  const remote = await ask("/remote");
  if (pageNow() !== "remote") return;
  if (!remote) return write("remote-status", "The server did not answer. Open this page again.");
  $("remote-enabled").value = remote.enabled ? "yes" : "no";
  $("restore-setup").hidden = !remote.has_setup;
  $("remote-bucket").value = remote.bucket && `arn:aws:s3:::${remote.bucket}`; // the server keeps only the name
  for (const part of ["region", "folder"]) $(`remote-${part}`).value = remote[part];
  drawRemote(remote);
  clearInterval(remoteTimer);
  remoteTimer = setInterval(lookAgain, 2000);
}

/** Say how it goes by now, until another page is opened. */
async function lookAgain() {
  if (pageNow() !== "remote") return clearInterval(remoteTimer);
  const remote = await ask("/remote");
  if (remote) drawRemote(remote);
}

/** Tell the server something about it, and show what it makes of that. Says whether it was taken. */
async function tellRemote(address, body) {
  try {
    const answer = await fetch(address, { method: "POST", headers: { "Content-Type": "application/json" }, body });
    const remote = await answer.json();
    // Not by whether it has a problem: that can also be from the last time it copied.
    if (answer.ok) drawRemote(remote);
    else say(remote.problem);
    return answer.ok;
  } catch {
    say("The server did not answer. Try again.");
    return false;
  }
}

$("copy-now").onclick = () => tellRemote("/remote/copy");
$("restore-remote").onclick = () => tellRemote("/remote/restore");
$("remote-form").onsubmit = async (event) => {
  event.preventDefault();
  const [bucket, region, folder] = ["bucket", "region", "folder"].map((part) => $(`remote-${part}`).value);
  const wanted = { enabled: $("remote-enabled").value === "yes", bucket, region, folder };
  $("save-remote").disabled = true;
  const [now, kept] = wanted.enabled ? await Promise.all([ask("/remote"), ask("/most-backups")]) : [];
  $("save-remote").disabled = false;
  if (wanted.enabled && !(now && kept)) return say("The server did not answer. Try again.");
  const isSamePlace = now?.enabled && now.bucket === bucket.replace("arn:aws:s3:::", "") && now.folder === folder;
  if (!kept?.most || isSamePlace) return saveRemote(wanted);
  // Copies from earlier can be there, and nobody can bring them back.
  $("fewer-copies-text").textContent = `Under Backups you chose to keep at most ${kept.most}. If this server`
    + " has more copies in this folder on S3, the oldest are deleted there soon after you save. This cannot be undone.";
  $("confirm-copies").onclick = () => {
    $("fewer-copies").close();
    saveRemote(wanted);
  };
  $("fewer-copies").showModal();
};
$("cancel-copies").onclick = () => $("fewer-copies").close();

/** Tell the server where to copy to, and whether. */
async function saveRemote(wanted) {
  $("save-remote").disabled = true;
  if (await tellRemote("/remote", JSON.stringify(wanted))) say("Saved.", true);
  $("save-remote").disabled = false;
}

$("keys-form").onsubmit = async (event) => {
  event.preventDefault();
  $("save-keys").disabled = true;
  const [id, secret] = ["key-id", "key-secret"].map((part) => $(part).value);
  const isSaved = await tellRemote("/remote/keys", JSON.stringify({ id, secret }));
  $("save-keys").disabled = false;
  if (!isSaved) return;
  $("keys-form").reset(); // it has no business staying on the phone
  say("Saved.", true);
};
$("remove-keys").onclick = () => $("forget").showModal();
$("cancel-forget").onclick = () => $("forget").close();
$("confirm-forget").onclick = () => {
  $("forget").close();
  tellRemote("/remote/keys", JSON.stringify({ id: "", secret: "" }));
};
/* The Wi-Fi page, for a Raspberry Pi. */

let wifiTimer = 0;

/** Show which network the server's Raspberry Pi is on, and what else there is. */
async function openWifi() {
  clearTimeout(wifiTimer);
  const wifi = await ask("/wifi");
  if (pageNow() !== "wifi") return;
  $("networks").hidden = $("wifi-note").hidden = !wifi?.own;
  $("near").hidden = true;
  if (!wifi) {
    wifiTimer = setTimeout(openWifi, 3000);
    return write("wifi-status", "The server does not answer. Trying again…");
  }
  if (!wifi.own) {
    return write("wifi-status", "This only works on a Raspberry Pi that has its own Wi-Fi. The manual says how.");
  }
  wifiTimer = setTimeout(openWifi, 3000); // the Pi needs some seconds for what it was asked
  if (wifi.busy) {
    if (!$("wifi-status").textContent) write("wifi-status", "The Pi is changing its Wi-Fi…");
    return;
  }
  if (wayBack) keepWayBack(null);
  const names = { home: wifi.home ?? "Home network", own: wifi.own };
  write("own-name", wifi.own);
  write("own-address", location.origin);
  for (const button of $("networks").children) {
    const { network } = button.dataset;
    write(`${network}-network`, names[network]);
    button.ariaPressed = network === wifi.now;
    button.onclick = () => { if (network !== wifi.now) askToChange(network, names); };
  }
  const now = wifi.now ? `The Pi is on ${names[wifi.now]}.` : "The Pi is not on a Wi-Fi network now.";
  write("wifi-status", wifi.no_home ? `${names.home} was not found. ${now}` : now);
  drawNear(wifi);
}

/** The networks that the Pi can hear, which it only looks for while on its own. */
function drawNear({ now, own, near, joined, address, failed }) {
  $("near").hidden = now !== "own";
  if (now !== "own") return;
  if (joined) {
    write("wifi-status", `The Pi has joined ${joined}.${address ? ` On that network, open http://${address}` : ""}`);
  }
  if (failed) write("wifi-status", `The Pi could not join ${failed}. Check the password, or go closer.`);
  $("leave-network").hidden = !joined;
  $("leave-network").onclick = () => askAboutWifi(`Leave ${joined}?`,
    `The Pi forgets its password. A phone on that network loses the app, and has to join ${own}.`,
    "Leave", () => tellWifi({ to: "leave" }, "The Pi is leaving it…", `The Pi left ${joined}. Join ${own} instead.`));
  write("leave-network", `Leave ${joined}`);
  const words = JSON.stringify([near, joined]);
  if ($("near-list").dataset.shown === words) return; // a finger may be on its way to one
  $("near-list").dataset.shown = words;
  $("near-list").replaceChildren(...near.map((network) => {
    const strength = network.signal >= 60 ? "Strong" : network.signal >= 35 ? "Fair" : "Weak";
    const lock = { open: "open", password: "needs a password", other: "needs more than a password" }[network.lock];
    const button = element("button", { className: "option-row", type: "button" },
      element("span", {}, network.name, " ",
        element("span", { className: "what" }, network.name === joined ? "Joined" : `${strength}, ${lock}`)));
    button.ariaPressed = network.name === joined;
    button.disabled = network.lock === "other" || network.name === joined;
    button.onclick = () => askToJoin(network, own);
    return button;
  }));
  if (!near.length) $("near-list").append(element("p", {}, "No network was found. Look again."));
}
$("look-near").onclick = () => tellWifi({ to: "look" }, "The Pi is looking for networks…");

/** Ask for the network's password, if it has one, and say what joining means. */
function askToJoin({ name, lock }, own) {
  $("join-title").textContent = `Join ${name}?`;
  $("join-password").value = "";
  $("join-password").hidden = $("join-password").disabled = $("show-password-row").hidden = lock === "open";
  $("show-password").checked = false;
  $("show-password").onchange();
  $("join-form").onsubmit = (event) => {
    event.preventDefault();
    const password = $("join-password").value;
    $("join").close();
    tellWifi({ to: "join", name, password }, `The Pi is joining ${name}. This can take a minute.`,
      `The Pi is joining ${name}. If this does not come back in a minute, join ${own} in this phone's Wi-Fi settings.`
        + " If the app then does not open, try http://10.73.71.1");
  };
  $("join").showModal();
}
$("join").onclose = () => { $("join-password").value = ""; }; // nobody else should find it there
$("show-password").onchange = () => { $("join-password").type = $("show-password").checked ? "text" : "password"; };
$("cancel-join").onclick = () => $("join").close();

/** Changing cuts this phone off, so say first how to get back. */
function askToChange(network, names) {
  const name = names[network];
  const change = `The Pi changes to ${name}. Join it in this phone's Wi-Fi settings.`;
  const back = network === "home" ? ` If the Pi does not find it, join ${names.own} again.`
    : " If the app then does not open, try http://10.73.71.1";
  askAboutWifi(`Switch to ${name}?`, `This phone loses the app. Join ${name} in its Wi-Fi settings, then open the app`
    + ` again at the same address.${network === "own"
      ? " It has no internet, so choose to stay on it if your phone asks."
      : " If the Pi does not find it, its own Wi-Fi comes back after about a minute."}`,
  "Switch", () => tellWifi({ to: network }, change + back, change + back));
}

/** Ask before the phone may lose the app. */
function askAboutWifi(title, text, yes, go) {
  $("change-wifi-title").textContent = title;
  $("change-wifi-text").textContent = text;
  $("confirm-wifi").textContent = yes;
  $("confirm-wifi").onclick = () => {
    $("change-wifi").close();
    go();
  };
  $("change-wifi").showModal();
}
$("stay-on-wifi").onclick = () => $("change-wifi").close();

/** Ask the server for something, and say what happens now until it has had time to. */
async function tellWifi(wish, words, back = null) {
  clearTimeout(wifiTimer);
  const headers = { "Content-Type": "application/json" };
  try {
    const answer = await fetch("/wifi", { method: "POST", headers, body: JSON.stringify(wish) });
    if (!answer.ok) say((await answer.json()).problem);
    else {
      write("wifi-status", words);
      keepWayBack(back);
    }
    scrollTo(0, 0); // where it says so
  } catch {
    say("The server did not answer. Try again.");
  } finally {
    wifiTimer = setTimeout(openWifi, 6000);
  }
}
/* The page about the computer that the server runs on: the processor and the memory, and all else if wanted. */

/** In the order the server says them. */
const USAGE = ["ago", "app_busy", "all_busy", "app_memory", "all_memory", "temperature"];
/** How far back the page can look: how long that is and how much time is in one sample, both in seconds. The server has
 *  the last hour with the day. From a week on, the highest of each value comes after all of them. */
const SPANS = {
  hour: { from: "day", length: 3600, step: 60, long: "1 hour" },
  day: { from: "day", length: 86_400, step: 60, long: "24 hours" },
  week: { from: "week", length: 604_800, step: 600, long: "7 days", each: "10 minutes" },
  month: { from: "month", length: 2_592_000, step: 3600, long: "30 days", each: "hour" },
};
/** Two samples more than so many steps apart have a time between them in which the app was not running. */
const GAP = 2.5;
const LOST_USAGE = "The server does not answer. Trying again…"; // what is there stays, and gets older
const LOOK_AGAIN = 5; // how often to ask for everything else, in seconds
const spans = [...$("spans").children];
let usageTimer = 0;
let usage = null; // the last answer of the server, when it came, and which of the spans it is for
let isUsageLost = false; // whether the server did not answer after that
let resourcesTimer = 0;
let showsAll = recall("all-resources") === "yes";
let span = "hour"; // the one that was chosen

/** Ask what was used, now and again when the next minute has been measured. */
async function openUsage() {
  clearTimeout(usageTimer);
  const { from } = SPANS[span];
  const told = await ask(`/usage/${from}`);
  if (pageNow() !== "usage" || from !== SPANS[span].from) return;
  clearTimeout(usageTimer); // of another one that was quicker
  if (told) usage = { ...told, came: Date.now(), span };
  isUsageLost = !told;
  drawUsage();
  if (told && !told.samples) return; // it never will
  usageTimer = setTimeout(openUsage, told?.now ? clamp(61 - told.now[0], 3, 61) * 1000 : 3000);
}

/** Show the last answer. Until there is one for what was chosen, that is the one before. */
function drawUsage() {
  for (const button of spans) button.ariaPressed = String(button.dataset.span === span);
  const isLinux = Boolean(usage?.samples);
  const { length, long } = SPANS[span];
  // An hour comes with its day, which can have more.
  const isEmpty = !usage?.samples?.some(([ago]) => ago <= length);
  $("trends").hidden = !isLinux;
  $("trend-list").hidden = $("temperature").hidden = isEmpty;
  $("all-resources").hidden = !isLinux;
  $("all-resources").ariaChecked = String(showsAll);
  write("all-resources-state", showsAll ? "On" : "Off");
  $("resources").hidden = !isLinux || !showsAll;
  write("usage-status", isUsageLost ? LOST_USAGE
    : !isLinux ? "This only works when the server is a Raspberry Pi or another computer with Linux."
      : isEmpty ? `Nothing was measured in the last ${long.replace(/^1 /, "")}. The app has just started. The first`
        + " values come in a minute." : "");
  if (isEmpty) return;
  const { cores } = usage;
  const { each } = SPANS[usage.span];
  const average = `The average of each ${each ?? "minute"}.`;
  write("usage-cores", cores === 1 ? `${average} 100% means that it was busy all the time.`
    : `${average} 100% means that all ${cores} cores were busy, and one of them is `
      + `${Math.round(100 / cores)}%.`);
  write("usage-memory", `How much of the ${inMegabytes(usage.memory)} was in use. Measured once a minute.`);
  write("usage-helpers", usage.with_helpers
    ? "The app includes the programs that it starts, such as the one that plays the tracks."
    : "The app is without the programs that it starts, such as the one that plays the tracks.");
  $("usage-highest").hidden = !each;
  write("usage-highest", each ? `The thin line is the highest minute in each ${each}.` : "");
  for (const trend of $("usage").querySelectorAll(".trend")) drawTrend(trend);
}

/** Draw one line, and say what it is now and what it was at most. It is gone if the computer does not tell. */
function drawTrend(trend) {
  const { of } = trend.dataset;
  const place = USAGE.indexOf(of);
  const { length, step, long, each } = SPANS[usage.span];
  const since = (Date.now() - usage.came) / 1000; // since the answer
  const known = usage.samples.filter((sample) => sample[place] !== null);
  trend.hidden = !known.length;
  if (!known.length) return;
  const inUnit = of === "temperature" ? toFahrenheit : (value) => value;
  const read = (at) => known.map((sample) => [sample[0] + since, inUnit(sample[at])]).filter(([ago]) => ago <= length);
  const samples = read(place);
  const highs = each ? read(place + USAGE.length - 1) : [];
  const say = { busy: inPercent, memory: inMegabytes }[of.split("_")[1]] ?? inDegrees;
  const part = (kind) => trend.querySelector(`.trend-${kind}`);
  const highest = Math.max(0, ...(each ? highs : samples).map(([, value]) => value));
  // There is no more memory than that, so it also shows how much is left.
  const top = of === "all_memory" ? Math.max(usage.memory, highest) : roundUp(highest);
  const { now } = usage;
  const isNow = now && now[0] + since < GAP * 60 && now[place] !== null;
  part("now").textContent = isNow ? say(inUnit(now[place])) : "not known";
  part("highest").textContent = `Highest: ${say(highest)}`;
  part("top").textContent = say(top);
  part("from").textContent = `${long} ago`;
  const [line, thin] = trend.querySelectorAll("path");
  line.setAttribute("d", lineThrough(samples, length, step, top));
  thin.setAttribute("d", lineThrough(highs, length, step, top));
}

/** What a path needs to go through these, 1000 wide and 100 high, with gaps where the app was not running. */
function lineThrough(samples, length, step, top) {
  const isEnd = (i) => i === samples.length - 1 || samples[i][0] - samples[i + 1][0] > GAP * step;
  const isStart = (i) => i === 0 || isEnd(i - 1);
  return samples.map(([ago, value], i) => {
    const point = `${Math.round(1000 - ago / length * 1000)} ${(100 - value / top * 100).toFixed(1)}`;
    // The last one of a piece twice, or a single one would not show.
    return `${isStart(i) ? "M" : "L"}${point}${isEnd(i) ? `L${point}` : ""}`;
  }).join("");
}

/** Ask for everything else, now and again while the page is open. */
async function openResources() {
  clearTimeout(resourcesTimer);
  const isWanted = () => showsAll && pageNow() === "usage";
  if (!isWanted()) return;
  const told = await ask("/resources");
  if (!isWanted()) return;
  clearTimeout(resourcesTimer);
  write("resources-status", told ? "" : LOST_USAGE);
  if (told) drawResources(told);
  resourcesTimer = setTimeout(openResources, LOOK_AGAIN * 1000);
}

/** Show what the computer tells, and leave out the rest. */
function drawResources({ cores, clock, lacks_power: lacksPower, memory, room, disk, network, up, app_up: appUp }) {
  const flow = (now, all) => `${inBytes(now)} a second, ${inBytes(all)} in all`;
  const facts = {
    cores: cores.map(inPercent).join(", "),
    clock: clock && `${clock.now.toLocaleString()} MHz`,
    limit: clock && `${clock.limit.toLocaleString()} of ${clock.highest.toLocaleString()} MHz`,
    power: lacksPower === null ? null : lacksPower ? "Too little" : "Enough",
    used: inMegabytes(memory.used),
    spare: inMegabytes(memory.spare),
    free: inMegabytes(memory.free),
    swap: memory.swap ? `${inMegabytes(memory.swap_used)} of ${inMegabytes(memory.swap)}` : null,
    taken: room && inBytes(room.used),
    left: room && inBytes(room.free),
    read: disk && flow(disk.in, disk.all_in),
    written: disk && flow(disk.out, disk.all_out),
    received: network && flow(network.in, network.all_in),
    sent: network && flow(network.out, network.all_out),
    up: up === null ? null : lengthInWords(up),
    app: lengthInWords(appUp),
  };
  for (const row of $("resources").querySelectorAll("[data-fact]")) {
    const words = facts[row.dataset.fact];
    row.hidden = !words;
    row.querySelector("dd").textContent = words ?? "";
  }
  for (const card of $("resources").querySelectorAll(".facts")) card.hidden = !card.querySelector("div:not([hidden])");
}

const inPercent = (value) => `${value.toLocaleString([], { maximumFractionDigits: value < 10 ? 1 : 0 })}%`;
const inMegabytes = (value) => `${value.toLocaleString([], { maximumFractionDigits: value < 100 ? 1 : 0 })} MB`;

const inDegrees = (value) => `${value.toLocaleString([], { maximumFractionDigits: 0 })} °F`;
/** The server measures and keeps degrees Celsius, as Linux tells them. */
const toFahrenheit = (celsius) => celsius * 1.8 + 32;

/** As the memory, 1024 of one are the next. */
function inBytes(value) {
  const units = ["bytes", "kB", "MB", "GB", "TB"];
  const power = Math.min(units.length - 1, Math.floor(Math.log2(Math.max(value, 1)) / 10));
  const amount = value / 1024 ** power;
  return `${amount.toLocaleString([], { maximumFractionDigits: amount < 100 && power ? 1 : 0 })} ${units[power]}`;
}

/** The next of 1, 2, 5, 10, 20, 50 and so on, for the top of a drawing. */
function roundUp(value) {
  const power = 10 ** Math.floor(Math.log10(Math.max(value, 1)));
  return [1, 2, 5, 10].map((step) => step * power).find((step) => step >= value);
}

for (const button of spans) {
  button.onclick = () => {
    span = button.dataset.span;
    if (usage && SPANS[usage.span].from === SPANS[span].from) usage.span = span;
    drawUsage();
    openUsage();
  };
}

$("all-resources").onclick = () => {
  showsAll = !showsAll;
  remember("all-resources", showsAll ? "yes" : "no");
  drawUsage();
  openResources();
};
/* Which page is showing, and going from one to another. */

const UNDER_SYSTEM = ["backups", "remote", "files", "settings", "preferences", "responses", "look", "colors",
  "firmware", "updates", "wifi", "usage"];
/** Where to find what had a page of its own, for old bookmarks. */
const MOVED = { "#export": "files", "#import": "files" };
const PAGES = ["sound", "presets", "tracks", "ideas", "tuner", "setlists", "setlist", "gear", "system",
  ...UNDER_SYSTEM];
const pageNow = () => MOVED[location.hash] ?? PAGES.find((page) => location.hash === `#${page}`) ?? "sound";
const onPresets = () => pageNow() === "presets";

/** Start on the Live page, whichever one the address remembers. Losing the
 *  connection does not do this, so that people come back to where they were. */
function soundFirst() {
  history.replaceState(null, "", "#sound");
}
soundFirst();

/** Nothing on the page can be used without a connection, or behind the menu. */
function holdPage() {
  $("app").inert = (!isOnline && !offline) || !$("menu").hidden;
  $("app").classList.toggle("late", isLate());
  $("offline").inert = !$("menu").hidden; // that is over it
}

/** Say how much of the screen the phone's keyboard covers, so that questions stay above it. Not while somebody has
 *  zoomed in, as what is out of sight then is so on purpose. */
function leaveRoom() {
  const { height, offsetTop, scale } = visualViewport;
  const isWhole = scale < 1.01;
  const above = isWhole ? Math.max(0, offsetTop) : 0;
  const below = isWhole ? Math.max(0, document.documentElement.clientHeight - height - offsetTop) : 0;
  document.documentElement.style.setProperty("--above", `${above}px`);
  document.documentElement.style.setProperty("--keyboard", `${below}px`);
}
for (const change of ["resize", "scroll"]) visualViewport.addEventListener(change, leaveRoom);

/** Open or close the menu. The bar can be used meanwhile. */
function showMenu(isOpen) {
  if ($("menu").hidden === !isOpen) return;
  $("menu").hidden = $("menu-back").hidden = !isOpen;
  $("open-menu").ariaExpanded = String(isOpen);
  holdPage();
  // Those who go by keyboard or by ear are in it at once. Whoever tapped sees no frame around the first one.
  const shown = [...$("menu").querySelectorAll("a")].filter((item) => item.checkVisibility());
  (shown.find((item) => item.ariaCurrent) ?? shown[0])?.focus({ focusVisible: false });
}

/** Close the menu and stay on the page. The keyboard is then where it was before. */
function leaveMenu() {
  if ($("menu").hidden) return;
  showMenu(false);
  $("open-menu").focus();
}
$("open-menu").onclick = () => ($("menu").hidden ? showMenu(true) : leaveMenu());
$("menu-back").onclick = leaveMenu;
addEventListener("keydown", ({ key }) => {
  if (key === "Escape" && !document.querySelector("dialog[open]")) leaveMenu(); // one thing at a time
});

/** Mark the page in the menu that this one belongs to. */
function drawMenu() {
  const page = pageNow();
  const above = page === "setlist" ? "setlists" : UNDER_SYSTEM.includes(page) ? "system" : page;
  for (const link of $("menu").children) link.ariaCurrent = link.hash === `#${above}` ? "page" : null;
}

let shownPage = null; // the last one, to know which way the next one lies

/** The address says which page is open, so going back works. */
function showPage() {
  const [last, now] = [shownPage, pageNow()].map((page) => PAGES.indexOf(page));
  $("app").dataset.way = last < 0 ? "in" : now < last ? "back" : "on";
  shownPage = pageNow();
  for (const page of PAGES) $(page).hidden = page !== pageNow();
  showMenu(false);
  drawMenu();
  if (onPresets()) {
    $("search").value = "";
    chooseDeleted(false);
    chooseMoved(false);
    moveAsked = null;
    drawMoving();
    drawPresetList();
    $("preset-list").querySelector("[aria-current]")?.scrollIntoView({ block: "center" });
  } else {
    toShow = null; // there already, or somewhere else on purpose
    scrollTo(0, 0);
  }
  if (pageNow() === "backups") loadBackups();
  if (pageNow() === "files") listSlots($("export-preset"), state?.preset);
  if (["settings", "preferences"].includes(pageNow())) openSettings();
  if (pageNow() === "firmware" && state) drawFirmware();
  if (["system", "updates"].includes(pageNow())) {
    looked = 0;
    openUpdates();
  }
  if (pageNow() === "wifi") {
    write("wifi-status", "");
    openWifi();
  }
  if (pageNow() === "usage") {
    write("usage-status", "");
    openUsage();
    openResources();
  }
  if (pageNow() === "tracks") drawTracks();
  else if (!isAdding) write("tracks-status", "");
  drawIdeas();
  drawSetlists();
  if (pageNow() === "remote") openRemote();
  else $("key-secret").value = ""; // nobody else should find it there
  if (pageNow() === "responses" && !offline) send({ type: "read_responses" });
  keepAwake();
  tune();
  const heading = $(shownPage).querySelector("h1"); // the Live page has a button in that place
  document.title = heading ? `${heading.textContent} – Firewalker` : "Firewalker";
  // What was tapped may be on the page that has gone. Those who go by keyboard or by ear then start at the top.
  if (last >= 0 && last !== now && !document.activeElement.closest("#bottom-bar")) {
    if (heading) heading.tabIndex = -1;
    (heading ?? $("open-presets")).focus({ preventScroll: true });
  }
}
addEventListener("hashchange", showPage); // going back, or an address typed in

/** Open a page. Setting `location.hash` or following a link would do, but Safari on
 *  an iPhone (seen with 27.2) then loads the whole app again, a moment later. */
function openPage(page) {
  if (page === pageNow()) {
    leaveMenu();
    return;
  }
  history.pushState(null, "", `#${page}`);
  showPage();
}

/** The same for every link to a page. One opened in a new tab is the browser's business. */
document.addEventListener("click", (event) => {
  const link = event.target.closest('a[href^="#"]');
  if (!link || event.ctrlKey || event.metaKey || event.shiftKey) return;
  event.preventDefault();
  openPage(link.hash.slice(1));
});
$("open-presets").onclick = () => openPage("presets");
/* The Presets page: finding, moving and deleting presets, and favorites. */

/** Whether nobody uses this slot. One called New Preset can still have a sound in it. */
const isNew = (preset) => Boolean(preset?.unused);

let showNew = recall("show-new-presets") === "yes";
let listedFor = null; // the preset that was playing when the list was drawn

let favorites = new Set(); // by place in the list
let onlyFavorites = recall("only-favorites") === "yes";

/** List every preset, or only the starred ones. */
function showOnly(which) {
  onlyFavorites = which;
  remember("only-favorites", which ? "yes" : "no");
  drawPresetList();
  scrollTo(0, 0);
}
$("show-all").onclick = () => showOnly(false);
$("show-favorites").onclick = () => showOnly(true);

$("toggle-new").onclick = () => {
  showNew = !showNew;
  remember("show-new-presets", showNew ? "yes" : "no");
  drawPresetList();
};

/** Another preset may be playing. The list only changes if one with a hidden name comes or goes. */
function followPreset() {
  const hasHiddenName = (index) => isNew(presets.find((p) => p.index === index));
  const isMoved = state.preset !== listedFor;
  if (isMoved && !showNew && (hasHiddenName(state.preset) || hasHiddenName(listedFor))) drawPresetList();
  else markPreset();
}

/** Remember which button of a list has the focus, before it is drawn again. The result gives it back: to the same
 *  button, or to what is in its place if that is gone. */
function keepFocus(list) {
  const before = [...list.querySelectorAll("button")];
  const { activeElement: focused } = document;
  const at = before.indexOf(focused);
  if (at < 0) return () => {};
  const own = ["star", "index", "song", "change", "list", "version"].find((key) => key in focused.dataset);
  return () => {
    const same = own && `[data-${own}="${focused.dataset[own]}"]`;
    const now = [...list.querySelectorAll("button")];
    ((same && list.querySelector(same)) || now[Math.min(at, now.length - 1)])?.focus({ preventScroll: true });
  };
}

/** The presets that match what is asked for, a bank to a row. */
function drawPresetList() {
  if (carried?.listed) stopCarrying(); // what it was carried over is replaced
  listedFor = state?.preset ?? null;
  const giveBack = keepFocus($("preset-list"));
  $("show-all").ariaPressed = String(!onlyFavorites);
  $("show-favorites").ariaPressed = String(onlyFavorites);
  const find = $("search").value.trim();
  const matching = presets.filter((p) => hasWords(`${asOnPedal(p.label)} ${p.name}`, find)
    && (!onlyFavorites || favorites.has(p.index)));
  // The one playing always shows, so the list never loses its place. So do favorites.
  // An empty slot is as good a place as any to move one to.
  const isKept = (p) => isMoving || !isNew(p) || p.index === listedFor || favorites.has(p.index)
    || isEditedHere(p.index);
  const canHide = matching.filter((p) => !isKept(p)).length;
  const found = matching.filter((p) => showNew || isKept(p));
  $("no-match").hidden = found.length > 0 || !presets.length;
  $("no-match").textContent = whyEmpty(canHide, find);
  $("toggle-new").hidden = !canHide;
  $("toggle-new").textContent = `${showNew ? "Hide" : "Show"} ${plural(canHide, "New Preset")}`;
  const banks = groupBy(found, (preset) => preset.label.slice(0, -1));
  // These leave gaps, so close them up instead of showing bank by bank.
  const groups = find || onlyFavorites ? [found] : [...banks.values()];
  $("preset-list").replaceChildren(...groups.filter((group) => group.length)
    .map((group) => element("div", { className: "bank" }, ...group.map(slotTile))));
  markPreset();
  giveBack();
}

let isDeleting = false; // tapping a preset in the list deletes it instead of loading it

/** Start or stop choosing presets to delete. */
function chooseDeleted(on) {
  isDeleting = on;
  $("deleting").hidden = !on;
  $("preset-list").classList.toggle("deleting", on);
  $("choose-deleted").textContent = on ? "Done" : "Delete…";
}
$("choose-deleted").onclick = () => {
  chooseMoved(false);
  chooseDeleted(!isDeleting);
  drawPresetList();
};

let deletingEpoch = null; // the preset load the question is about, if it is about what is playing

/** Ask before emptying a slot. */
function askToDelete({ index, label, name }) {
  const loses = state.edited && index === state.preset;
  $("delete-title").textContent = `Delete ${asOnPedal(label)} ${name}?`;
  const onServer = state.simulated
    ? "The pretend pedal has it again when the server restarts."
    : "This empties the slot on the pedal. A copy is kept on the server first, so you can put it back from Backups.";
  $("delete-text").textContent = (offline
    ? "This only changes the copy that you see offline, not your pedal." : onServer)
    + (isEditedHere(index) ? " Everything you changed in it on this phone will be lost."
      : loses ? droppedInWords() : "");
  $("confirm-delete").onclick = () => {
    $("delete").close();
    send({ type: "delete_preset", index, name, discard: loses });
  };
  $("delete").showModal();
}
$("cancel-delete").onclick = () => $("delete").close();
$("delete").onclose = () => { deletingEpoch = null; };
$("open-delete").onclick = () => {
  deletingEpoch = state.epoch;
  askToDelete(presets[state.preset]);
};

let isMoving = false; // tapping a preset in the list picks it to move, or the slot to move it to
let toMove = null; // the one that was picked
let moveAsked = null; // the version of the backups when a move was asked for here

/** Start or stop choosing a preset to move, for whoever cannot drag. */
function chooseMoved(on) {
  isMoving = on;
  pickToMove(null);
  $("moving-preset").hidden = !on;
  $("choose-moved").textContent = on ? "Done" : "Move…";
}
$("choose-moved").onclick = () => {
  chooseDeleted(false);
  chooseMoved(!isMoving);
  drawPresetList();
};

/** Note which preset is to be moved, and say what to tap next. */
function pickToMove(index) {
  toMove = index;
  $("moving-preset").textContent = index === null ? "Tap the preset to move."
    : `Tap the slot for ${presets[index].name}, or tap it again to choose another.`;
}

/** A tap while moving: the preset to move, and then where it goes. */
function tapToMove(index) {
  if (toMove === null || toMove === index) {
    pickToMove(toMove === null ? index : null);
    drawPresetList();
  } else {
    askToMove(toMove, index);
  }
}

/** Where the preset in this slot is after a move, as the server works it out. */
function nowIn({ from, to, swap }, index) {
  if (index === from) return to;
  if (swap) return index === to ? from : index;
  if (from < index && index <= to) return index - 1;
  return to <= index && index < from ? index + 1 : index;
}

/** Ask what happens to the presets that are in the way. */
function askToMove(from, to) {
  const { name } = presets[from];
  const label = (index) => asOnPedal(presets[index].label);
  const isNext = Math.abs(from - to) === 1;
  const loses = (swap) => state.edited && nowIn({ from, to, swap }, state.preset) !== state.preset;
  const go = (swap) => {
    if (isHeld()) return;
    $("move").close();
    moveAsked = state.backups?.version ?? null;
    pickToMove(null);
    if (isMoving) drawPresetList();
    send({ type: "move_preset", from, to, swap, name, discard: loses(swap) });
  };
  const way = from < to ? ["up", from + 1, to] : ["down", to, from - 1];
  const words = [isNext ? `It changes places with “${presets[to].name}”.`
    : `Make room: everything from ${label(way[1])} to ${label(way[2])} goes ${way[0]} one slot.`
      + ` Swap: only “${presets[to].name}” moves, to ${label(from)}.`];
  if (!state.simulated) {
    words.push("What is replaced is copied to the server first, so you can put it back from Backups.");
  }
  if (loses(true)) words.push(droppedInWords().trim());
  else if (loses(false)) words.push(`If you make room:${droppedInWords()}`);
  $("move-title").textContent = `Move ${label(from)} ${name} to ${label(to)}?`;
  $("move-text").textContent = words.join(" ");
  $("confirm-move").textContent = isNext ? "Move" : "Make room";
  $("confirm-move").onclick = () => go(false);
  $("confirm-swap").hidden = isNext;
  $("confirm-swap").onclick = () => go(true);
  $("move").showModal();
}
$("cancel-move-preset").onclick = () => $("move").close();

/** How far moving is, and how it went if it was asked for here. */
function drawMoving() {
  const backups = state?.backups;
  const isWriting = Number.isInteger(backups?.restoring);
  const isOver = moveAsked !== null && backups && backups.version !== moveAsked;
  $("move-status").hidden = !isWriting && !isOver;
  if (isWriting) write("move-status", backupsInWords(backups));
  else if (isOver) write("move-status", asOnPedal(backups.problem ?? backups.restored ?? ""));
}

/** What to say when no preset is listed. */
function whyEmpty(hidden, find) {
  if (hidden) return "Only New Presets match, and they are hidden.";
  if (!onlyFavorites) return "No presets match.";
  return find ? "No favorites match." : "No favorites yet. Tap All, then the star on a preset to add it here.";
}

/** One preset in the list, with its star. */
function slotTile(preset) {
  const { index, name } = preset;
  const label = asOnPedal(preset.label);
  const button = element("button", { type: "button" },
    element("span", { className: "label", textContent: label }),
    element("span", { className: "title", textContent: name }),
    ...isEditedHere(index) ? [element("span", { className: "here", textContent: "Changed here" })] : []);
  button.dataset.index = index;
  if (isDeleting) {
    button.ariaLabel = `Delete ${label} ${name}`;
    button.onclick = () => askToDelete(preset);
    return element("div", { className: "slot-tile" }, button);
  }
  if (isMoving) {
    button.ariaLabel = toMove === null || toMove === index ? `Move ${label} ${name}` : `To ${label} ${name}`;
    button.ariaPressed = String(toMove === index);
    button.onclick = () => tapToMove(index);
    return element("div", { className: "slot-tile" }, button);
  }
  button.onclick = () => {
    // If it is playing already, that also shows any edits.
    goTo(index);
  };
  const starred = favorites.has(index);
  const star = element("button", {
    type: "button", className: "star", textContent: starred ? "★" : "☆",
    ariaLabel: `Favorite ${label} ${name}`, ariaPressed: String(starred), disabled: keepsEdits(),
    onclick: () => send({ type: "set_favorite", index, starred: !starred }),
  });
  star.dataset.star = index;
  return element("div", { className: "slot-tile" }, button, star);
}

/** News comes many times a second, so this leaves the buttons in place. */
function markPreset() {
  if (!state) return;
  $("choose-deleted").hidden = state.read_only;
  $("choose-moved").hidden = state.read_only || keepsEdits();
  for (const button of $("preset-list").querySelectorAll("[data-index]")) {
    button.ariaCurrent = Number(button.dataset.index) === state.preset ? "true" : null;
    button.disabled = state.read_only || (isDeleting && isNew(presets[button.dataset.index]));
  }
}

$("search").oninput = () => {
  drawPresetList();
  scrollTo(0, 0);
};
/* The Gear page, and the details of an amp or effect. */

const WITH_CAB = "Amp+Cab";
const MICROPHONE = "Microphone";
let models = [];

/** Fetch every amp and effect. There are none without Line 6's data. */
async function loadModels() {
  const answer = await ask("/models");
  if (!answer) setTimeout(loadModels, 5000);
  models = answer ?? [];
  $("menu-gear").hidden = models.length === 0;
  // As on the pedal, amps with their cab are also a type of their own.
  fillTypes($("gear-type"), models, models.some((m) => m.cab) ? [WITH_CAB] : []);
  drawGear();
  if (state) draw(); // places to add a block need something to add
}
loadModels();

/** The words of a text without accents, apostrophes and capitals: `Ram's Head` is `rams` and `head`. */
const wordsOf = (text) => text.toLowerCase().normalize("NFD").replace(/[\u0300-\u036f'’]/g, "")
  .split(/[^\p{L}\p{N}]+/u).filter(Boolean);

/** Whether a text has every word, in any order. `ac30` is also in `AC-30`, and `ts-808` in `TS808`. */
function hasWords(text, search) {
  const words = wordsOf(text);
  const has = (part) => words.some((word, i) => word.includes(part) || words.slice(i).join("").startsWith(part));
  return wordsOf(search).every(has);
}

/** The models of one type (any, if empty) that have every word, by category and then by the name shown. */
function sorted(list, type, search) {
  const matching = list.filter((m) => (!type || m.category === type)
    && hasWords(`${m.based_on ?? ""} ${m.name} ${m.category}`, search));
  const byTitle = (a, b) => alphabetically(title(a), title(b));
  return [...groupBy(matching, (m) => m.category)].map(([category, group]) => [category, group.toSorted(byTitle)]);
}

/** Put options in a menu in alphabetical order, after one for `all` of them. */
function fillMenu(select, all, options) {
  const names = [...new Set(options)].sort(alphabetically);
  select.replaceChildren(element("option", { value: "", textContent: all }),
    ...names.map((name) => element("option", { value: name, textContent: name })));
}

const fillTypes = (select, list, more = []) =>
  fillMenu(select, "All types", [...list.map((m) => m.category), ...more]);

const heading = (category, group) => element("h3", { textContent: `${category} (${group.length})` });
const nothing = () => element("p", { className: "empty", textContent: "Nothing matches." });

/** Nothing for the rest: only these come in versions that look the same. */
function cabNote(m) {
  const tag = (textContent) => [element("div", { className: "tag", textContent })];
  if (m.cab) return tag(`Matching cab: ${asLine6 ? m.cab_name : m.cab}`);
  return m.category === "Preamp" ? tag("Preamp, no cab") : [];
}

/** The models of the type chosen on the Gear page. */
const ofGearType = () => {
  const type = $("gear-type").value;
  return models.filter((m) => !type || (type === WITH_CAB ? m.cab : m.category === type));
};

/** The second step: how Line 6 divides the chosen type, such as Mono, Stereo and Legacy. */
function fillSubtypes() {
  const subtypes = $("gear-type").value ? ofGearType().flatMap((m) => m.subtypes) : [];
  fillMenu($("gear-subtype"), "All subtypes", subtypes);
  $("gear-subtype").hidden = !subtypes.length;
}

/** All gear that matches what is asked for, by category and then by name. */
function drawGear() {
  if (!models.length) return;
  const type = $("gear-type").value;
  const subtype = $("gear-subtype").value;
  const listed = ofGearType().filter((m) => !subtype || m.subtypes.includes(subtype));
  const groups = sorted(listed, "", $("gear-search").value);
  $("gear-list").replaceChildren(...groups.map(([category, group]) => element("section", {},
    heading([type || category, subtype].filter(Boolean).join(": "), group),
    element("div", { className: "gear" }, ...group.map(gearTile)))));
  if (!groups.length) $("gear-list").append(nothing());
}

/** One amp or effect on the Gear page. */
function gearTile(m) {
  return element("button", { type: "button", onclick: () => showDetails(m) },
    ...picture(m),
    element("div", { textContent: title(m) }),
    element("div", { className: "helix", textContent: helixName(m) }),
    ...cabNote(m));
}

$("gear-search").oninput = $("gear-subtype").onchange = () => {
  drawGear();
  scrollTo(0, 0);
};
$("gear-type").onchange = () => {
  fillSubtypes();
  drawGear();
  scrollTo(0, 0);
};

let detailed = null; // the model being looked at

/** Show what an amp or effect is, and what there is to set on it. */
async function showDetails(m) {
  detailed = m;
  $("details-title").textContent = title(m);
  const about = [m.category, m.subtypes.join(", "), helixName(m)].filter(Boolean).join(" · ");
  const options = element("div", { className: "options" });
  const story = element("div", { className: "story" });
  const used = element("div", { className: "used" }, element("p", { textContent: "Looking…" }));
  $("details-body").replaceChildren(...picture(m),
    ...relativeNote(m), element("p", { textContent: about }), ...cabNote(m), story,
    ...m.category === MICROPHONE ? [] : [element("h3", { textContent: "In your presets" }), used],
    ...m.category === MICROPHONE
      ? [element("p", { textContent: "To use it, open a cab on the Live page and choose it under Mic." })]
      : [element("h3", { textContent: "Available options" }),
        element("p", { textContent: "The value on the right is where each one starts." }), options]);
  $("details").showModal();
  $("close-details").focus({ preventScroll: true });
  $("details-body").scrollTop = 0;
  const asking = ask(`/models/${encodeURIComponent(m.id)}`);
  if (m.category !== MICROPHONE) drawUsed(m, used);
  const details = await asking;
  if (detailed !== m) return; // another one was opened meanwhile
  // It is about the real gear, so it does not go with Line 6's names.
  if (details?.about && !asLine6) story.replaceChildren(...storyOf(details.about));
  if (!details) options.textContent = "The options could not be loaded. Try again.";
  else if (!details.options.length) options.textContent = "It has none.";
  else options.replaceChildren(...details.options.map(optionRow));
}

/** What the photo shows, if that is not quite this one, such as a close relative. */
function relativeNote(m) {
  const shown = photos.find(({ file, shows }) => shows && file === imageOf(m));
  return shown ? [element("p", { className: "note", textContent: `Photo: ${shown.shows}.` })] : [];
}

/** Which slots have it, and how many are not known yet. */
async function presetsWith(m) {
  if (!offline) return ask(`/models/${encodeURIComponent(m.id)}/presets`);
  const isIt = (block) => block.name === m.name && block.category === m.kind && block.based_on === m.based_on;
  const slots = presets.map((p) => p.index).filter((index) => offline.stored[index].blocks.some(isIt));
  return { slots, unknown: 0 };
}

/** List the presets that have it, to go to one of them. */
async function drawUsed(m, used) {
  const found = await presetsWith(m);
  if (detailed !== m || !$("details").open) return;
  const line = (textContent) => element("p", { textContent });
  if (!found) return used.replaceChildren(line("The presets could not be looked through. Try again."));
  const { slots, unknown } = found;
  const buttons = presets.filter((p) => slots.includes(p.index)).map((p) => element("button", {
    type: "button", textContent: `${asOnPedal(p.label)} ${p.name}`, onclick: () => goTo(p.index),
  }));
  const more = unknown ? [line(`Still looking through ${plural(unknown, "preset")}…`)] : [];
  used.replaceChildren(...buttons, ...buttons.length || unknown ? more : [line("None of them has it as it is saved.")]);
  if (unknown) setTimeout(() => { if (detailed === m && $("details").open) drawUsed(m, used); }, 1500);
}

/** Look at a preset on the Live page. */
function goTo(index) {
  $("details").close();
  if (index === state.preset) openPage("sound");
  else load(index, true);
}

/** What the real gear is like, and if somebody noted it down, who plays it and where to hear it. */
function storyOf({ about, users = [], videos = [] }) {
  const watch = (id) => element("p", {},
    outside(`https://www.youtube.com/watch?v=${encodeURIComponent(id)}`, "Watch a video on YouTube"));
  return [element("p", { className: "note", textContent: about }),
    ...users.length ? [element("p", {}, element("b", { textContent: "Notable users: " }), users.join(", "))] : [],
    ...videos.map(watch)];
}

/** One of the things to set on it. */
function optionRow({ name, note, default: start, range, choices: named }) {
  return element("div", { className: "option" },
    element("div", { className: "param-head" }, element("span", { textContent: name }),
      element("output", { textContent: start, ariaLabel: `Starts at ${start}` })),
    ...note && !asLine6 ? [element("p", { className: "note", textContent: note })] : [],
    element("p", { textContent: range ? `${range[0]} to ${range[1]}` : named.join(", ") }));
}

/** A link to another site. That site is not told where it was opened from. */
const outside = (href, textContent) =>
  element("a", { href, textContent, target: "_blank", rel: "noreferrer" });
$("close-details").onclick = () => $("details").close();
/* Adding a block to the preset, or changing one for another. */

let swapping = null; // the `block` that gets the model `to` with an arrow, until the pedal has done it
let refused = null; // the model `name` that the pedal would not take with an arrow, and the `place` it was for
let adding = null; // the free `spot` it goes to, or the `block` it is instead of, and the preset load that is in
let offered = []; // not everything in the list can be added
let shelf = null; // which amps the list has: Guitar, Bass or Mic, as the pedal divides them
let leftAt = null; // where the list was left, to go on there when the same block is changed again

/** What a block is in the list of gear. */
const modelOf = (block) => models.find((m) => m.name === block.name && m.kind === block.category);

/** What a block can be changed to: everything of its type. Nothing if it cannot be changed now. */
const othersLike = (block) => ((offline && !canBuild()) || state.read_only ? []
  : models.filter((m) => m.kind === block.category && m.choices.length));

/** The amps to step through: those that the list shows for this one, in the same order. */
function ampsLike(block) {
  const all = othersLike(block);
  const [kind] = modelOf(block)?.subtypes ?? [];
  const inOrder = (shelfOf, search) => {
    const like = all.filter((m) => !shelfOf || m.subtypes.includes(shelfOf));
    return { search, amps: sorted(like, "", search).flatMap(([, group]) => group) };
  };
  const left = leftAt?.place === placeInList(block) ? inOrder(leftAt.shelf, leftAt.search) : null;
  return left?.amps.some((m) => m.name === block.name) ? left : inOrder(kind, "");
}

/** The amp that many steps on. One that the pedal refused is passed over. */
function ampAfter(block, step) {
  const { amps } = ampsLike(block);
  const from = refused?.place === placeInList(block) ? refused.name : block.name;
  const at = amps.findIndex((m) => m.name === from);
  const next = amps[(at + step + amps.length) % amps.length];
  return next?.name === block.name ? amps[(at + 2 * step + 2 * amps.length) % amps.length] : next;
}

/** Arrows to hear one amp after another without opening the list, and a way to the list between them. */
function ampStepper() {
  const place = element("span", { className: "place" });
  const arrows = [[-1, "‹"], [1, "›"]].map(([step, textContent]) => {
    const arrow = element("button", { type: "button", textContent });
    arrow.dataset.step = step;
    return arrow;
  });
  const all = element("button", { type: "button", className: "all-amps" }, "Choose an amp…", place);
  all.setAttribute("aria-haspopup", "dialog");
  const node = element("div", { className: "stepper" }, arrows[0], all, arrows[1]);
  return {
    node,
    show(block, openAll) {
      all.onclick = openAll;
      const { amps, search } = ampsLike(block);
      const at = amps.findIndex((m) => m.name === block.name) + 1;
      node.hidden = !at || amps.length < 2;
      const isWaiting = Boolean(swapping || state.comparing); // the saved version is only to be heard
      if (node.hidden) return;
      const [kind] = modelOf(block).subtypes;
      place.textContent = swapping ? "Changing…"
        : `${at} of ${amps.length}${search ? ` for “${search}”` : ` ${kind.toLowerCase()} amps`}`;
      for (const arrow of arrows) {
        const step = Number(arrow.dataset.step);
        // Not `disabled`, which would take the keyboard's place away.
        arrow.ariaDisabled = String(isWaiting);
        arrow.ariaLabel = `${step < 0 ? "Previous" : "Next"} amp: ${title(ampAfter(block, step))}`;
        arrow.onclick = () => swapAmp(block, step);
      }
    },
  };
}

/** Where the arrows of this block are on the screen, if they show. */
function arrowsAt(block) {
  const node = block && document.querySelector(`#piece-${block.id} .stepper:not([hidden])`);
  return node ? { id: block.id, top: node.getBoundingClientRect().top } : null;
}

/** Put the amp that many steps on in place of this one. Taps before that is done do nothing. */
function swapAmp(block, step) {
  if (swapping || state.comparing || isHeld()) return;
  const to = ampAfter(block, step);
  const hasCab = partsOf(block).length > 0;
  // Every amp can be had with its cab and without.
  const { model, cab } = to.choices.find((choice) => (choice.cab !== null) === hasCab);
  swapping = { block, to, preset: state.preset, epoch: state.epoch };
  edit({ type: "change_block", block: block.id, model, cab, keep: $("keep-knobs").checked, step: true });
  if (swapping) drawPieces();
}

/** Look whether the amp that was asked for is there. The list then goes on from that one. */
function settleSwap() {
  if (!swapping || swapping.epoch === state.epoch) return;
  const { block, to, preset } = swapping;
  swapping = refused = null;
  const now = state.blocks.find((b) => b.id === block.id);
  if (state.preset !== preset || now?.name !== to.name || leftAt?.place !== placeInList(block)) return;
  leftAt.place = placeInList(now);
}

/** Say which amp was not put in. The next tap goes past it if that was up to the amp. */
function notSwapped(why) {
  const { block, to } = swapping;
  swapping = null;
  const isUpToIt = /^The pedal (has no processing power|refused)/.test(why);
  refused = isUpToIt ? { place: placeInList(block), name: to.name } : null;
  return `${title(to)} was not put in. ${why}`;
}

/** Whether the knobs stay as they are. Those of two effects seldom mean the same, but those of amps do. */
const canKeepKnobs = () => isAmp(adding.block) && $("keep-knobs").checked;
const isAmp = (block) => ["amp", "preamp"].includes(block?.category);

$("keep-knobs").checked = recall("keep-knobs") !== "no";
$("keep-knobs").onchange = () => {
  remember("keep-knobs", $("keep-knobs").checked ? "yes" : "no");
  drawModelList();
};

/** What can be added, and matches what is asked for. */
function drawModelList() {
  const onShelf = shelf ? offered.filter((m) => m.subtypes.includes(shelf)) : offered;
  const search = $("model-search").value;
  const groups = sorted(onShelf, $("model-type").value, search);
  for (const button of $("model-shelf").children) button.ariaPressed = String(button.textContent === shelf);
  const note = element("p", {
    className: "helix",
    textContent: canKeepKnobs()
      ? "Knobs that both have, such as Drive and Bass, stay where you set them. Master does not, as it can get loud."
      : "The new one starts with its own settings. Undo brings the old one back as it was.",
  });
  const own = keptRows(adding, $("model-type").value, search);
  const isDouble = groups.some(([, group]) => group.some((m) => m.choices.some(({ label }) => label === "Stereo")));
  const sides = element("p", { className: "helix", textContent: "Stereo keeps left and right apart. "
    + "Mono makes one signal of both, which changes nothing before an amp." });
  $("model-list").replaceChildren(...adding.block ? [note] : [], ...isDouble ? [sides] : [],
    ...own, ...groups.flatMap(([category, group]) => [
      // One of its kind is there in any case, so a short list is because of the search.
      shelf && search ? element("h3", { textContent: `${category} (${group.length} of ${onShelf.length})` })
        : heading(category, group),
      ...group.map(modelRow)]));
  if (!groups.length && !own.length) $("model-list").append(nothing(), ...elsewhere(search));
}

/** Say which other kinds of amp have what was searched for. */
function elsewhere(search) {
  if (!shelf) return [];
  const found = [...$("model-shelf").children].map((button) => button.textContent).map((other) => {
    const count = sorted(offered.filter((m) => m.subtypes.includes(other)), "", search)
      .reduce((sum, [, group]) => sum + group.length, 0);
    return count ? element("p", { className: "empty", textContent: `${other} has ${count}.` }) : null;
  });
  return found.filter(Boolean);
}

/** One model to add, with a button for each way to do so. */
function modelRow(m) {
  const isNow = adding.block?.name === m.name;
  const ways = m.choices.map((choice) => {
    const label = (m.choices.length > 1 && choice.label) || (adding.block ? "Choose" : "Add");
    return element("button", {
      type: "button", textContent: label, ariaLabel: `${label}: ${title(m)}`, onclick: () => add(choice, m.name),
    });
  });
  return element("div", { className: "model" },
    ...picture(m),
    element("div", {},
      element("div", { textContent: title(m) }),
      element("div", { className: "helix", textContent: helixName(m) }), ...cabNote(m),
      ...isNow ? [element("div", { className: "now", textContent: "In use now" })] : [],
      // The same one again would only lose its settings, unless there is another version of it.
      ...isNow && ways.length === 1 ? [] : [element("div", { className: "ways" }, ...ways)]));
}

/** Put a model in the place that was tapped, or where the block to change is, with its `knobs` where they were kept. */
function add({ model, cab }, name, { knobs = [], cab: paired = null } = {}) {
  if (isHeld()) return;
  const { spot, before, block, epoch } = adding;
  leaveModels(name);
  const had = state.blocks.length;
  awaited = () => state.blocks.find((b) => b.id === (block?.id ?? spot));
  if (before !== undefined) {
    open.clear(); // the pedal numbers blocks by their place, and all of them move up
    const inOrder = () => wholeBlocks().sort((a, b) => a.position - b.position);
    const namesOf = (blocks) => blocks.map((b) => b.name).join();
    const were = namesOf(inOrder());
    awaited = () => {
      if (state.blocks.length <= had) return null;
      const [first, ...others] = inOrder();
      if (namesOf(others) === were) return first;
      say("It could only be added at the end. Its card has Move, to try again.");
      return state.blocks.find((b) => b.id === spot);
    };
  }
  const keep = !knobs.length && canKeepKnobs();
  if (block) send({ type: "change_block", epoch, block: block.id, model, cab, keep, knobs, paired });
  else send({ type: "add_block", epoch, spot, before, model, cab, knobs, paired });
}

/** Show only the amps for guitar or for bass, starting with the kind that the block is. */
function fillShelves(block) {
  const shelves = isAmp(block) ? [...new Set(offered.flatMap((m) => m.subtypes))] : [];
  $("model-shelf").hidden = shelves.length < 2;
  shelf = $("model-shelf").hidden ? null : modelOf(block)?.subtypes[0];
  $("model-shelf").replaceChildren(...shelves.map((textContent) => element("button", {
    type: "button",
    textContent,
    onclick() {
      shelf = textContent;
      drawModelList();
      $("model-list").scrollTop = 0;
    },
  })));
}

/** What tells whether the list is opened for the same block again, and the same model is in it. */
const placeInList = ({ id, category, name }) => [state.preset, id, category, name].join();

/** Close the list, and remember where it was. The block has the model of this name from now on. */
function leaveModels(name = adding.block?.name) {
  leftAt = adding.block && {
    place: placeInList({ ...adding.block, name }),
    search: $("model-search").value,
    shelf,
    top: $("model-list").scrollTop,
  };
  $("models").close();
}

/** Choose one of these for a free place, or instead of a block. */
function openModels(place, list = models.filter((m) => m.choices.length)) {
  adding = place;
  offered = list;
  $("models-title").textContent = place.block ? `Change ${title(place.block)}`
    : place.before === undefined ? "Add a block" : "Add a block at the start";
  const back = place.block && leftAt?.place === placeInList(place.block) ? leftAt : null;
  $("model-search").value = back?.search ?? "";
  fillTypes($("model-type"), offered);
  fillShelves(place.block);
  shelf = back?.shelf ?? shelf;
  $("model-type").hidden = Boolean(place.block); // they are all of one type
  $("keep-knobs-row").hidden = !isAmp(place.block);
  $("models").showModal();
  $("close-models").focus({ preventScroll: true });
  drawModelList();
  $("model-list").scrollTop = back?.top ?? 0;
}
$("close-models").onclick = $("models").oncancel = () => leaveModels(); // Escape, while the list still knows its place
$("model-search").oninput = $("model-type").onchange = () => {
  drawModelList();
  $("model-list").scrollTop = 0;
};
/* Blocks that somebody kept with their knobs, to put them in any preset. */

let keptBlocks = []; // what the server has, in the order they were kept
let toKeep = { id: null, epoch: null }; // the block that is asked about, and the preset load it is in

/** What it has in it, as the pedal calls it. */
const gearOf = ({ gear, category }) => models.find((m) => m.name === gear && m.kind === category);

/** The kept ones that fit where a block is chosen for, and match the search. */
function keptFor(place, type, search) {
  if (offline) return [];
  const isLike = ({ category }) => !place.block || category === place.block.category;
  return keptBlocks.filter((kept) => isLike(kept) && (!type || gearOf(kept)?.category === type)
    && hasWords(`${kept.name} ${kept.gear} ${gearOf(kept)?.based_on ?? ""}`, search))
    .toSorted((a, b) => alphabetically(a.name, b.name));
}

/** One of them in the list, with a button for each way to use it and one to delete it. */
function keptRow(kept) {
  const m = gearOf(kept);
  // An amp comes back with a cab or without, as it was. Which side of an effect was in use cannot be seen.
  const all = m?.choices ?? [];
  const alike = all.filter((choice) => !isAmp(kept) || (choice.cab !== null) === Boolean(kept.cab));
  const ways = alike.length ? alike : all;
  const buttons = ways.map((choice) => {
    const label = ways.length > 1 ? choice.label : "Use";
    return element("button", {
      type: "button", textContent: label, ariaLabel: `${label}: ${kept.name}`,
      onclick: () => add(choice, m.name, kept),
    });
  });
  const forget = element("button", {
    type: "button", textContent: "Delete", ariaLabel: `Delete ${kept.name}`, onclick: () => askToForget(kept),
  });
  return element("div", { className: "model kept" },
    ...m ? picture(m) : [element("span")],
    element("div", {},
      element("div", { textContent: kept.name }),
      element("div", { className: "helix", textContent: m ? title(m) : `${kept.gear} is not on this pedal` }),
      element("div", { className: "ways" }, ...buttons, forget)));
}

/** All of them that fit, under a heading of their own. */
function keptRows(place, type, search) {
  const fitting = keptFor(place, type, search);
  if (!fitting.length) return [];
  return [element("h3", { textContent: `Kept blocks (${fitting.length})` }), ...fitting.map(keptRow)];
}

/** Whether it can be kept: it has to be something that the app can add again. */
const canBeKept = (block) => !offline && !state.read_only && block.part_of === null
  && Boolean(modelOf(block)?.choices.length);

/** Ask what to call it. */
function askToKeep(block) {
  toKeep = { id: block.id, epoch: state.epoch };
  $("keep-block-title").textContent = `Keep ${title(block)}?`;
  $("keep-block-name").value = title(block).slice(0, $("keep-block-name").maxLength);
  $("keep-block").showModal();
  $("keep-block-name").select();
}
$("cancel-keep-block").onclick = () => $("keep-block").close();
$("keep-block-form").onsubmit = (event) => {
  event.preventDefault();
  if (isHeld()) return;
  $("keep-block").close();
  const name = $("keep-block-name").value.trim();
  // As it is now, since somebody may have turned a knob while the question was open.
  const block = state.blocks.find(({ id }) => id === toKeep.id);
  const [cab] = partsOf(block);
  const knobsOf = (part, isOnCab) => (part?.params ?? [])
    .map(({ id, name: called, value }) => ({ id, name: called, value, on_cab: isOnCab }));
  const kept = {
    name, gear: block.name, category: block.category, cab: cab?.model ?? null,
    knobs: [...knobsOf(block, false), ...knobsOf(cab, true)],
  };
  waitingFor = name;
  send({ type: "keep_block", block: kept }, () => $("keep-block").showModal());
};

let waitingFor = null; // the name that was sent, until the server has it

/** Take the list from the server. */
function takeKept(blocks) {
  keptBlocks = blocks;
  if (waitingFor !== null && blocks.some(({ name }) => name === waitingFor)) {
    named = null; // it was taken, so no later problem is about it
    say(`${waitingFor} is kept. You will find it when you add or change a block.`, true);
    waitingFor = null;
  }
  if ($("models").open) drawModelList();
}

/** Ask before deleting one. */
function askToForget({ name }) {
  $("forget-block-title").textContent = `Delete ${name}?`;
  $("confirm-forget-block").onclick = () => {
    $("forget-block").close();
    send({ type: "forget_block", name });
  };
  $("forget-block").showModal();
}
$("cancel-forget-block").onclick = () => $("forget-block").close();
/* One tap for a sound that nobody would have thought of. */

let surprise = null; // the models that were asked for, and the preset load they are for, until they are there

const anyOf = (list) => list[Math.floor(Math.random() * list.length)];

/** Any other model of this kind than the one there is. An amp is for guitar or for bass, as the one before. */
function pickOther(kind, now) {
  const shelfOf = modelOf(now ?? {})?.subtypes[0] ?? "Guitar";
  return anyOf(models.filter((m) => m.kind === kind && m.choices.length && m.name !== now?.name
    && (kind !== "amp" || m.subtypes.includes(shelfOf))));
}

/** Which version of it: an amp with a cab where there would be none, a drive in mono, and a reverb in stereo. */
function versionFor({ kind, choices }, now) {
  if (kind !== "amp") {
    const label = kind === "reverb" ? "Stereo" : "Mono";
    return choices.find((choice) => choice.label === label) ?? choices[0];
  }
  const hasOther = state.blocks.some((b) => b.part_of === null && ["cab", "ir"].includes(b.category));
  const isWithCab = now ? partsOf(now).length > 0 : !hasOther;
  return choices.find((choice) => (choice.cab !== null) === isWithCab) ?? choices[0];
}

/** Put another amp, drive and reverb in, in place of the first of each, or where one belongs if there is none. */
$("surprise").onclick = () => {
  if (stepping === state.epoch || isHeld()) return; // a second tap, before the first is done
  const inOrder = wholeBlocks().sort((a, b) => a.lane - b.lane || a.position - b.position);
  const amp = inOrder.find((b) => b.category === "amp");
  const chosen = [];
  const parts = ["amp", "reverb", "drive"].flatMap((kind) => {
    const now = inOrder.find((b) => b.category === kind);
    const m = pickOther(kind, now);
    if (!m) return [];
    chosen.push(m);
    const { model, cab } = versionFor(m, now);
    // Everything but a reverb belongs near the front. A drive goes right before the amp.
    const before = kind === "reverb" ? null : (kind === "drive" && amp?.lane === 0 ? amp : inOrder[0])?.id ?? null;
    return [{ block: now?.id ?? null, before: now ? null : before, model, cab }];
  });
  // Adding one moves the others up, and the pedal numbers them by their place. So what is there is changed first.
  parts.sort((a, b) => (a.block === null) - (b.block === null));
  surprise = { epoch: state.epoch, chosen };
  step("put_in", { parts });
};

/** Say what there is now. The pedal may have refused one, if it has no power left for it. */
function tellSurprise() {
  $("surprise").hidden = Boolean(offline || state.read_only || !models.length);
  $("surprise").disabled = state.comparing || stepping === state.epoch;
  if (!surprise || surprise.epoch === state.epoch) return;
  const there = surprise.chosen.filter((m) => state.blocks.some((b) => b.name === m.name)).map(title);
  surprise = null;
  if (there.length) say(`Surprise: ${there.join(", ")}. Undo brings your sound back.`, true);
}
/* The Look page: colors, how the Live page looks, and whose names gear goes by. */

/* ---------- Colors ---------- */

const palettes = [...document.querySelectorAll("#palettes button")];

/** Show the app in one of the palettes. The colors themselves are in app.css. */
function usePalette(name) {
  document.documentElement.dataset.palette = name;
  for (const button of palettes) button.ariaPressed = String(button.dataset.palette === name);
  const chosen = palettes.find((button) => button.dataset.palette === name);
  $("palette-summary").textContent = chosen.querySelector(".palette-name").textContent;
  // The phone's own bar at the top takes this color.
  const ground = getComputedStyle(document.documentElement).getPropertyValue("--ground");
  document.querySelector("meta[name=theme-color]").content = ground;
}
for (const button of palettes) {
  const { palette } = button.dataset;
  button.onclick = () => {
    blend(() => usePalette(palette));
    remember("palette", palette);
  };
}
// Also for one that is no longer there. The first in the list is not the plainest.
usePalette(palettes.some(({ dataset }) => dataset.palette === recall("palette")) ? recall("palette") : "ember");

/* ---------- Look ---------- */

const looks = [...document.querySelectorAll("#looks button")];

/** Show the Live page in one of the looks. What each is like is in app.css. */
function useLook(name) {
  look = document.documentElement.dataset.look = name;
  isEditing = false;
  for (const button of looks) button.ariaPressed = String(button.dataset.look === name);
  const chosen = looks.find((button) => button.dataset.look === name);
  $("look-summary").textContent = chosen.querySelector(".look-name").textContent;
  if (state) draw();
}
for (const button of looks) {
  button.onclick = () => {
    blend(() => useLook(button.dataset.look));
    remember("look", button.dataset.look);
  };
}
useLook((looks.find(({ dataset }) => dataset.look === recall("look")) ?? looks[0]).dataset.look);

/* ---------- Whose names ---------- */

/** Which names are used, and so whether there are photos to credit. */
function drawNames() {
  $("names-real").ariaPressed = String(!asLine6);
  $("names-line6").ariaPressed = String(asLine6);
  $("open-credits").hidden = asLine6 || !photos.length;
}

/** Go by Line 6's names, or by those of the real gear. */
function nameAs(line6) {
  asLine6 = line6;
  remember("line6-names", line6 ? "yes" : "no");
  drawNames();
  pieces.clear(); // so that every card is made again
  draw();
  drawGear();
}
$("names-real").onclick = () => blend(() => nameAs(false));
$("names-line6").onclick = () => blend(() => nameAs(true));
/* Where photos come from, and what begins once all of the app is there. */

/* ---------- Photo credits ---------- */

let photos = [];

/** Fetch what the photos' licenses ask to be shown. */
async function loadPhotos() {
  photos = await ask("/photos") ?? [];
  drawNames();
}
loadPhotos();

$("open-credits").onclick = () => {
  $("credit-list").replaceChildren(...photos.map(creditRow));
  $("credits").showModal();
  $("close-credits").focus({ preventScroll: true });
  $("credit-list").scrollTop = 0;
};

/** A photo, who made it, and where it is from. */
function creditRow(photo) {
  const { file, gear, shows, source, author, license, license_url: terms, changes } = photo;
  return element("div", { className: "model" },
    element("img", { className: "picture", alt: "", loading: "lazy", src: addressOf(file) }),
    element("div", {},
      element("div", { textContent: gear.join(", ") }),
      element("p", {}, ...shows ? [`Shows: ${shows}. `] : [],
        outside(source, photo.title), ` by ${author}. `, terms ? outside(terms, license) : license,
        changes ? `. Changed: ${changes}.` : ".")));
}
$("close-credits").onclick = () => $("credits").close();

/* ---------- Start ---------- */

for (const button of document.querySelectorAll("[data-panel]")) {
  button.onclick = () => send({ type: "press_panel", action: button.dataset.panel });
}

loadPlaceholder();
connect();
write("version", "1.4.0");
