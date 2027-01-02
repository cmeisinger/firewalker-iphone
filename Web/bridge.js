/* What Firewalker's screens need from the app and would get from a browser on the Pi's own address.

   It runs before the screens do. `firewalkerApp` was set by the app: which Pi this is, and what to say about the app. */
"use strict";

(() => {
  const tell = (message) => webkit.messageHandlers.firewalker.postMessage(message);
  const { address } = window.firewalkerApp;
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

  /* iOS cannot fetch a file to keep from an address like this page's, so the app gets it from the Pi. Files that the page
     makes itself, with a `blob:` address, go the usual way. */

  const plainClick = HTMLAnchorElement.prototype.click;
  HTMLAnchorElement.prototype.click = function click() {
    const url = this.download && new URL(this.href);
    if (!url || url.protocol !== location.protocol) return plainClick.call(this);
    tell({ type: "download", path: url.pathname, name: this.download });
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

  /* The app draws the start page itself, over the page's own. That one goes on working behind it: the app hears what it
     says, and its buttons do what somebody taps in the app. */

  const START_BUTTONS = { continue: "proceed" };
  /** The app calls this with what somebody tapped. */
  window.firewalkerStart = (action) => {
    if (Object.hasOwn(START_BUTTONS, action)) document.getElementById(START_BUTTONS[action])?.click();
  };

  /* Live, the list of presets and the bar at the bottom are the app's own. The rest is still this page's, above that bar. */

  /** Which page is on, once somebody is past the start page. */
  const insideNow = () => {
    const get = (id) => document.getElementById(id);
    if (get("app")?.hidden !== false) return null;
    // These are the page's own, and not in `window`.
    return { page: pageNow(), isMenuOpen: !get("menu").hidden };
  };

  /** The app calls this to go to another page. */
  window.firewalkerOpen = (page) => {
    if (!insideNow()) return;
    if (page === "start") document.getElementById("to-start").click();
    else if (page === "menu") showMenu(document.getElementById("menu").hidden);
    else openPage(page);
  };

  /** The app calls this to say whether its own bar shows. */
  window.firewalkerBar = (isShown) => {
    // The page's rules take no style sheet from here, but they do take this.
    const bar = document.getElementById("bottom-bar");
    if (bar) bar.style.display = isShown ? "none" : "";
    // The menu has only what the bar does not.
    for (const page of ["sound", "presets", "tuner", "ideas"]) {
      const link = document.getElementById(`menu-${page}`);
      if (link) link.style.display = isShown ? "none" : "";
    }
  };

  const followPages = () => {
    const get = (id) => document.getElementById(id);
    const start = get("start");
    const words = (id) => (get(id) && !get(id).hidden ? get(id).textContent.trim() : "");
    const isReady = (id) => Boolean(get(id) && !get(id).hidden && !get(id).disabled);
    const dialogs = [...document.querySelectorAll("dialog")];
    let told = "";
    // The app sends the offline changes itself, and asks about them.
    window.askToSend = () => {};

    const tellPages = () => {
      const startNow = {
        // A question or a list of the page's own comes before the app's start page, and so does the passcode.
        isShown: !start.hidden && !get("sign-in") && !dialogs.some((dialog) => dialog.open),
        wantsPasscode: Boolean(get("sign-in")), usb: words("usb"),
        canContinue: isReady("proceed"),
        version: words("version"), message: words("message"),
        asLine6: typeof asLine6 !== "undefined" && asLine6, // the page's own
      };
      const inside = insideNow();
      const text = JSON.stringify([startNow, inside]);
      if (text === told) return;
      told = text;
      tell({ type: "pages", start: startNow, inside });
    };

    const changes = new MutationObserver(tellPages);
    const all = { attributes: true, childList: true, characterData: true, subtree: true };
    for (const id of ["start", "message"]) if (get(id)) changes.observe(get(id), all);
    for (const dialog of dialogs) changes.observe(dialog, { attributeFilter: ["open"] });
    for (const id of ["app", "menu"]) if (get(id)) changes.observe(get(id), { attributeFilter: ["hidden"] });
    for (const page of document.querySelectorAll("#app > .page")) changes.observe(page, { attributeFilter: ["hidden"] });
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
