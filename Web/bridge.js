/* What Firewalker's screens need from the app and would get from a browser on the Pi's own address.

   It runs before the screens do. `firewalkerApp` was set by the app: which Pi this is, and what to say about the app. */
"use strict";

(() => {
  const tell = (message) => webkit.messageHandlers.firewalker.postMessage(message);
  const { address, isOffline } = window.firewalkerApp;
  tell({ type: "start" }); // whatever was open belongs to a page that is gone

  /* The live link. A page from inside the app cannot open one to the Pi, so the app does. */

  const links = new Map();
  let last = Math.floor(Math.random() * 1e9);

  window.WebSocket = class LiveLink {
    static CONNECTING = 0;
    static OPEN = 1;
    static CLOSING = 2;
    static CLOSED = 3;
    onopen = null;
    onmessage = null;
    onclose = null;
    onerror = null;
    readyState = LiveLink.CONNECTING;
    #id = last += 1;

    constructor(url) {
      links.set(this.#id, this);
      tell({ type: "open", id: this.#id, path: new URL(url).pathname });
    }

    send(data) {
      if (this.readyState === LiveLink.OPEN) tell({ type: "send", id: this.#id, data });
    }

    close() {
      if (this.readyState >= LiveLink.CLOSING) return;
      this.readyState = LiveLink.CLOSING;
      tell({ type: "close", id: this.#id });
    }
  };

  /** The app calls this with news about a link. */
  window.firewalkerLink = (id, news, data) => {
    const link = links.get(id);
    if (!link) return;
    if (news === "open") {
      if (link.readyState !== WebSocket.CONNECTING) return;
      link.readyState = WebSocket.OPEN;
      link.onopen?.({});
    } else if (news === "message") {
      if (link.readyState === WebSocket.OPEN) link.onmessage?.({ data });
    } else {
      links.delete(id);
      link.readyState = WebSocket.CLOSED;
      link.onclose?.({});
    }
  };

  /* A part of a file does not reach the app as it is, but its bytes do. */

  const plainFetch = window.fetch.bind(window);
  window.fetch = async (what, options) => {
    if (!(options?.body instanceof Blob)) return plainFetch(what, options);
    return plainFetch(what, { ...options, body: await options.body.arrayBuffer() });
  };

  /* Keeping the screen on. As in a browser, it ends when the app is out of sight. */

  let lock = null;
  const letGo = () => {
    if (!lock) return;
    lock.released = true;
    lock = null;
    tell({ type: "awake", on: false });
  };
  Object.defineProperty(navigator, "wakeLock", {
    value: {
      async request() {
        letGo();
        const mine = { released: false, async release() { if (lock === mine) letGo(); } };
        lock = mine;
        tell({ type: "awake", on: true });
        return mine;
      },
    },
  });
  document.addEventListener("visibilitychange", () => { if (document.hidden) letGo(); });

  /* What is changed in the page's offline mode. Firewalker's `offline.js` says what it is, and the app only keeps it. */

  /* The page forgets what was sent once a backup has it, which is before the app's copy has it. Until then it gets that
     again, so that Offline does not show the old preset. */
  const { edits, sent } = window.firewalkerApp;
  const isBoth = sent && (!edits || edits.format === sent.format);

  window.firewalkerApp.offline = {
    edits: isBoth ? { ...sent, ...edits, slots: { ...sent.slots, ...edits?.slots } } : edits,
    async keep(edits) { await webkit.messageHandlers.firewalkerEdits.postMessage(JSON.stringify(edits)); },
  };

  /* With the copy that the app keeps, the page goes right to its own offline mode, once it has all for it. Leaving that
     leads to the app's search for the Pi, as the start page could not reach it. */

  if (isOffline) {
    document.addEventListener("DOMContentLoaded", () => {
      const goOffline = document.getElementById("go-offline");
      const go = () => { if (!goOffline.disabled) { ready.disconnect(); goOffline.click(); } };
      const ready = new MutationObserver(go);
      ready.observe(goOffline, { attributes: true, attributeFilter: ["disabled"] });
      go();
    });
    // The page's own work comes first, as it hands over the last change then.
    document.addEventListener("click", (event) => {
      if (event.target.closest?.("#leave-offline, #to-start")) tell({ type: "leave" });
    });
  }

  /* The app draws the start page itself, over the page's own. That one goes on working behind it: the app hears what it
     says, and its buttons do what somebody taps in the app. */

  const START_BUTTONS = {
    continue: "proceed", switch: "switch-usb", offline: "go-offline", send: "open-sending",
  };
  /** The app calls this with what somebody tapped, and with which answer if it was one. */
  window.firewalkerStart = (action, at) => {
    if (action === "answer") document.querySelectorAll("#ask-sending[open] button")[at]?.click();
    if (Object.hasOwn(START_BUTTONS, action)) document.getElementById(START_BUTTONS[action])?.click();
  };

  /** One preset in the list. It throws if there is something in it that the app does not know. */
  const rowNow = (row, at) => {
    const label = row.querySelector(":scope > label");
    const tick = label?.querySelector("input");
    const text = (element) => element?.textContent ?? "";
    const parts = [...row.children].flatMap((part) => {
      if (part === label || part.matches("strong")) return [];
      if (part.matches("p")) return [{ note: text(part) }];
      if (part.matches("button.more-changes")) return [{ more: text(part) }];
      if (part.matches("ul.changes")) {
        const items = [...part.children];
        return [{ changes: items.map((item) => ({
          what: text(item.querySelector("b")), how: [...item.querySelectorAll("span")].map(text),
        })) }];
      }
      if (part.matches("div.sending-answers")) {
        return [{ answers: [...part.children].map((button) => ({ words: text(button), canTap: !button.disabled })) }];
      }
      throw new Error("unknown");
    });
    return {
      id: row.dataset.slot ?? `sent-${at}`, title: text(row.querySelector("strong")),
      what: text(label?.querySelector("small")), isTicked: Boolean(tick?.checked),
      canTick: Boolean(tick && !tick.disabled), isSent: !tick, parts,
    };
  };

  /** The list as it is now. `null` if it is closed, or not as the app knows it. Then the page's own shows. */
  const sendingNow = () => {
    const [dialog, words, list, send, close] = ["sending", "sending-text", "sending-list", "send-edits", "close-sending"]
      .map((id) => document.getElementById(id));
    if (!dialog?.open) return null;
    try {
      return {
        text: words.textContent, rows: [...list.children].map(rowNow),
        sendWords: send.textContent, canSend: !send.disabled, canClose: !close.disabled,
      };
    } catch {
      return null;
    }
  };

  /** The form for the passcode. `null` if there is none, or not as the app knows it. What is typed is not told. */
  const passcodeNow = () => {
    const form = document.getElementById("sign-in");
    const [text, problem] = form?.querySelectorAll(":scope > p") ?? [];
    const button = form?.querySelector("button:not([type])");
    if (!problem || !button || !form.querySelector("input")) return null;
    return { text: text.textContent, problem: problem.textContent, isBusy: button.disabled };
  };

  /** The app calls this with the passcode that somebody typed. */
  window.firewalkerPasscode = (typed) => {
    if (!passcodeNow() || passcodeNow().isBusy) return;
    const form = document.getElementById("sign-in");
    form.querySelector("input").value = typed;
    form.requestSubmit();
  };

  /** A question of the page, for the app to ask. */
  const questionOf = (dialog) => ({
    title: dialog.querySelector("h2").textContent, text: dialog.querySelector("p").textContent,
    answers: [...dialog.querySelectorAll("button:not([hidden])")].map((button) => ({
      words: button.textContent, isDangerous: button.matches(".danger"),
    })),
  });

  /** The questions that the app asks for the page's list of presets. */
  const PRESET_QUESTIONS = ["delete", "move"];

  /** The list of presets as it is now. `null` if another page shows, or something lies over it that the app does not draw. */
  const presetsNow = () => {
    const get = (id) => document.getElementById(id);
    if (!get("presets") || get("presets").hidden || get("app").hidden || !get("menu").hidden) return null;
    const open = [...document.querySelectorAll("dialog[open]")];
    if (open.some(({ id }) => !PRESET_QUESTIONS.includes(id))) return null;
    const words = (id) => (get(id).hidden ? "" : get(id).textContent.trim());
    const isPressed = (button) => button?.ariaPressed === "true";
    const preset = (tile) => {
      const [button, star] = [tile.querySelector("[data-index]"), tile.querySelector(".star")];
      const [label, name] = [button.querySelector(".label").textContent, button.querySelector(".title").textContent];
      return {
        id: Number(button.dataset.index), label, name, spoken: button.ariaLabel ?? `${label} ${name}`,
        canTap: !button.disabled, isPlaying: button.ariaCurrent === "true", isPicked: isPressed(button),
        isChangedHere: Boolean(button.querySelector(".here")), isStarred: isPressed(star),
        canStar: Boolean(star && !star.disabled),
      };
    };
    try {
      const question = open[0] && questionOf(open[0]);
      return {
        mode: !get("deleting").hidden ? "delete" : !get("moving-preset").hidden ? "move" : "play",
        banks: [...get("preset-list").children].map((bank) => [...bank.children].map(preset)),
        notes: ["moving-preset", "move-status", "deleting"].map(words).filter(Boolean),
        find: get("search").value, isOnlyFavorites: isPressed(get("show-favorites")),
        canMove: !get("choose-moved").hidden, canDelete: !get("choose-deleted").hidden,
        empty: words("no-match"), unused: words("toggle-new"),
        offline: get("offline").hidden ? "" : get("offline-text").textContent, question,
      };
    } catch {
      return null;
    }
  };

  /** The app calls this with what somebody tapped in the list of presets. `seen` is what it said, or what was typed. If it
   *  says something else by now, nothing happens. */
  window.firewalkerPresets = (action, at, seen) => {
    const now = presetsNow();
    if (!now) return;
    const get = (id) => document.getElementById(id);
    const shown = now.banks.flat().find(({ id }) => id === at);
    const button = shown?.spoken === seen ? get("preset-list").querySelector(`[data-index="${at}"]`) : null;
    const question = now.question?.title === seen ? document.querySelector("dialog[open]") : null;
    const targets = {
      preset: () => button, star: () => button?.parentElement.querySelector(".star"),
      showAll: () => get("show-all"), showFavorites: () => get("show-favorites"),
      move: () => get("choose-moved"), delete: () => get("choose-deleted"), unused: () => get("toggle-new"),
      answer: () => question?.querySelectorAll("button:not([hidden])")[at],
      toStart: () => get("to-start"), menu: () => get("open-menu"),
      find: () => {
        get("search").value = seen;
        get("search").dispatchEvent(new Event("input"));
      },
    };
    if (Object.hasOwn(targets, action) && (action === "answer" || !now.question)) targets[action]()?.click();
  };

  const followPages = () => {
    const get = (id) => document.getElementById(id);
    const start = get("start");
    const words = (id) => (get(id) && !get(id).hidden ? get(id).textContent.trim() : "");
    const isReady = (id) => Boolean(get(id) && !get(id).hidden && !get(id).disabled);
    const dialogs = [...document.querySelectorAll("dialog")];
    let told = "";
    let listed = "";
    let number = 0; // of the list that the app was told of last

    let form = null; // for the passcode. It comes and goes.

    const tellPages = () => {
      if (get("sign-in") !== form) {
        form = get("sign-in");
        if (form) changes.observe(form, all);
      }
      // Whether to look at the offline changes. For a moment the page takes no answer.
      const asked = get("ask-sending")?.open ? get("ask-sending") : null;
      const startNow = {
        // A question or a list of the page's own comes before the app's start page, and so does the passcode.
        isShown: !isOffline && !start.hidden && !get("sign-in") && !dialogs.some((dialog) => dialog.open && dialog !== asked),
        question: asked && !asked.querySelector(":disabled") ? questionOf(asked) : null,
        isPedalThere: start.dataset.usb === "ready",
        usb: words("usb"), switchWords: words("switch-usb"), canSwitch: isReady("switch-usb"),
        canContinue: isReady("proceed"), canGoOffline: isReady("go-offline"), offline: words("offline-shows"),
        sending: words("open-sending"), canSend: isReady("open-sending"),
        version: words("version"), build: words("build"), uptime: words("uptime"), message: words("message"),
      };
      const list = sendingNow();
      const listNow = JSON.stringify(list);
      if (listNow !== listed) number += 1;
      listed = listNow;
      const presets = presetsNow();
      const passcode = passcodeNow();
      const text = JSON.stringify([startNow, listNow, presets, passcode]);
      if (text === told) return;
      told = text;
      tell({ type: "pages", start: startNow, sending: list && { number: number, ...list }, presets, passcode });
    };

    /** The app calls this with what somebody tapped in the list, and the number of the list that they saw. If it is another
     *  one by now, the tap could mean something else, so nothing happens. */
    window.firewalkerSending = (seen, action, id, at) => {
      tellPages();
      if (seen !== number || !get("sending").open) return;
      const row = [...get("sending-list").children].find((one) => one.dataset.slot === id);
      const targets = {
        close: () => get("close-sending"), sendAll: () => get("send-edits"), tick: () => row?.querySelector("input"),
        more: () => row?.querySelector("button.more-changes"),
        answer: () => row?.querySelector(".sending-answers")?.children[at],
      };
      if (Object.hasOwn(targets, action)) targets[action]()?.click();
      tellPages(); // a tick is no change that an observer sees
    };

    const changes = new MutationObserver(tellPages);
    const all = { attributes: true, childList: true, characterData: true, subtree: true };
    for (const id of ["start", "message", "sending", "presets", "offline", "ask-sending", ...PRESET_QUESTIONS]) if (get(id)) changes.observe(get(id), all);
    for (const dialog of dialogs) {
      if (!["sending", "ask-sending", ...PRESET_QUESTIONS].includes(dialog.id)) changes.observe(dialog, { attributeFilter: ["open"] });
    }
    for (const id of ["app", "menu"]) if (get(id)) changes.observe(get(id), { attributeFilter: ["hidden"] });
    changes.observe(document.body, { childList: true });
    tellPages();
  };

  document.addEventListener("DOMContentLoaded", () => {
    // The page that asks for Line 6's files has none. Offline goes right on to the presets.
    if (document.getElementById("start")) followPages();

    // Without the passcode there is no start page. Somebody at the wrong Pi, or without the code, has to get out too.
    const letOut = () => {
      const form = document.getElementById("sign-in");
      if (!form || document.getElementById("leave-sign-in")) return;
      const button = document.createElement("button");
      Object.assign(button, {
        id: "leave-sign-in", type: "button", textContent: `${address} · Go back`, ariaLabel: `This is ${address}. Go back`,
      });
      button.style.cssText = "min-height: 44px; padding: 0 16px; background: none; color: var(--muted); font-size: 15px";
      button.onclick = () => tell({ type: "choose" });
      form.append(button);
    };
    new MutationObserver(letOut).observe(document.body, { childList: true });
    letOut();
    // The Wi-Fi page shows the address of the page, which here is not the Pi's.
    const own = document.getElementById("own-address");
    const correct = () => { if (own.textContent === location.origin) own.textContent = address; };
    if (own) new MutationObserver(correct).observe(own, { childList: true, characterData: true, subtree: true });
  });
})();
