/* What Firewalker's screens need from the app and would get from a browser on the Pi's own address.

   It runs before the screens do. `firewalkerApp` was set by the app: which Pi this is, and what to say about the app. */
"use strict";

(() => {
  const tell = (message) => webkit.messageHandlers.firewalker.postMessage(message);
  const { address, notes, isUrgent, isOffline } = window.firewalkerApp;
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

  /* On the start page: which Pi this is, and a way to choose another. It is above the rest, as a small phone does not
     show the page's end. So is what cannot wait. */

  document.addEventListener("DOMContentLoaded", () => {
    const start = document.getElementById("start");
    const wayOut = (id, text, label, type = "choose") => {
      const button = document.createElement("button");
      Object.assign(button, { id, type: "button", textContent: text, ariaLabel: label });
      button.style.cssText = "min-height: 44px; padding: 0 16px; background: none; color: var(--muted); font-size: 15px";
      button.onclick = () => tell({ type });
      return button;
    };
    const usb = start.querySelector(".usb");
    const add = (node, isFirst) => (isFirst && usb ? usb.before(node) : start.append(node));
    add(wayOut("choose-pi", `${address} · Change`, `Connected to ${address}. Change`), true);
    for (const note of notes) {
      const line = document.createElement("p");
      Object.assign(line, { className: "build", textContent: note });
      if (isUrgent) line.style.color = "var(--text)";
      add(line, isUrgent);
    }
    add(wayOut("about-app", "About this app", "About this app", "about"));
    const small = new CSSStyleSheet();
    small.replaceSync(`@media (max-height: 700px) {
      .start > img { width: 96px; height: 96px; }
      .start .usb { margin-top: 8px; }
    }`);
    document.adoptedStyleSheets = [...document.adoptedStyleSheets, small];

    // Without the passcode there is no start page. Somebody at the wrong Pi, or without the code, has to get out too.
    const letOut = () => {
      const form = document.getElementById("sign-in");
      if (!form || document.getElementById("leave-sign-in")) return;
      form.append(wayOut("leave-sign-in", `${address} · Go back`, `This is ${address}. Go back`));
    };
    new MutationObserver(letOut).observe(document.body, { childList: true });
    letOut();
    // The Wi-Fi page shows the address of the page, which here is not the Pi's.
    const own = document.getElementById("own-address");
    const correct = () => { if (own.textContent === location.origin) own.textContent = address; };
    if (own) new MutationObserver(correct).observe(own, { childList: true, characterData: true, subtree: true });
  });
})();
