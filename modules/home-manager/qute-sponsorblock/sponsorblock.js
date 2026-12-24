// ==UserScript==
// @name         frogix SponsorBlock
// @version      1.0.0
// @description  Skip SponsorBlock segments, with an undoable notice and seekbar markers
// @match        *://*.youtube.com/*
// @match        *://*.youtube-nocookie.com/*
// @exclude      *://*.youtube.com/subscribe_embed?*
// ==/UserScript==

// Runs in the page's main world (qutebrowser's default) because the player's
// getVideoData() is only reachable there. YouTube enforces Trusted Types, so
// the UI is built from DOM calls and a constructed stylesheet, never innerHTML.
(() => {
  "use strict";
  if (window.__frogixSponsorBlock) return;
  window.__frogixSponsorBlock = true;

  // qutebrowser runs userscripts inside `with (windowProxy)`, so a bare call
  // passes that proxy as `this`. Native functions are bound to avoid this, but
  // the wrappers qute-ublock's scriptlets install are not, and forwarding the
  // proxy to the native function throws "Illegal invocation".
  const { fetch, setTimeout, clearTimeout } = unsafeWindow;

  // Filled in by qutebrowser.nix from frogix.qutebrowser.sponsorblock.
  const SKIP = new Set(JSON.parse('@skipCategories@'));

  // Colours are the ones the official extension uses.
  const CATEGORIES = {
    sponsor: ["sponsor", "#00d400"],
    selfpromo: ["self-promotion", "#ffff00"],
    interaction: ["interaction reminder", "#cc00ff"],
    intro: ["intro", "#00ffff"],
    outro: ["outro", "#0202ed"],
    preview: ["preview", "#008fd6"],
    hook: ["hook", "#395699"],
    music_offtopic: ["non-music section", "#ff9900"],
    filler: ["filler", "#7300ff"],
  };
  // Filler is tagged so liberally that it swamps the seekbar; only ask for it
  // when it is actually being skipped.
  const WANTED = Object.keys(CATEGORIES).filter(
    (c) => c !== "filler" || SKIP.has(c),
  );

  const API = "https://sponsor.ajay.app/api/skipSegments/";
  const ATTEMPTS = 3;
  const RETRY_MS = 5000;

  let videoID = null;
  let segments = [];
  let ignored = new Set(); // segments the user undid, until the video changes
  let wakeup = 0;

  const player = () => document.getElementById("movie_player");
  const label = (s) => CATEGORIES[s.category][0];
  const sleep = (ms) => new Promise((done) => setTimeout(done, ms));

  const formatTime = (seconds) => {
    const s = Math.max(1, Math.round(seconds));
    return s < 60 ? `${s}s` : `${Math.floor(s / 60)}m ${s % 60}s`;
  };

  // ---- API ---------------------------------------------------------------

  // Only a 4-character hash prefix is sent, so the server never learns which
  // video is being watched; the matching entry is picked out locally.
  const fetchSegments = async (id) => {
    const digest = await crypto.subtle.digest(
      "SHA-256",
      new TextEncoder().encode(id),
    );
    const prefix = [...new Uint8Array(digest).slice(0, 2)]
      .map((b) => b.toString(16).padStart(2, "0"))
      .join("");
    const query = new URLSearchParams({
      categories: JSON.stringify(WANTED),
      actionTypes: '["skip"]',
    });
    const response = await fetch(`${API}${prefix}?${query}`);
    if (response.status === 404) return []; // nothing submitted, not an error
    if (!response.ok) throw new Error(`HTTP ${response.status}`);
    const entry = (await response.json()).find((v) => v.videoID === id);
    return (entry?.segments ?? [])
      .filter((s) => s.actionType === "skip" && s.category in CATEGORIES)
      .map((s) => ({
        category: s.category,
        start: s.segment[0],
        end: s.segment[1],
      }))
      .sort((a, b) => a.start - b.start);
  };

  const load = async (id) => {
    videoID = id;
    segments = [];
    ignored = new Set();
    clearTimeout(wakeup);
    hideToast();
    drawMarkers();

    for (let attempt = 1; attempt <= ATTEMPTS; attempt++) {
      try {
        const found = await fetchSegments(id);
        if (videoID !== id) return;
        segments = found;
        break;
      } catch (error) {
        if (videoID !== id) return;
        console.warn(`SponsorBlock: attempt ${attempt} failed: ${error}`);
        if (attempt === ATTEMPTS) {
          toast("SponsorBlock unavailable, nothing will be skipped", "#ff5555");
          return;
        }
        await sleep(RETRY_MS);
        if (videoID !== id) return;
      }
    }

    const count = segments.filter((s) => SKIP.has(s.category)).length;
    if (count) {
      toast(`${count} segment${count > 1 ? "s" : ""} will be skipped`);
    }
    tick();
  };

  // ---- UI ----------------------------------------------------------------

  const sheet = new CSSStyleSheet();
  sheet.replaceSync(`
    #frogix-sb-toast {
      position: absolute; right: 16px; bottom: 84px; z-index: 70;
      display: flex; align-items: center; gap: 10px;
      padding: 8px 12px; border-radius: 8px;
      border-left: 4px solid var(--sb-color);
      background: rgba(15, 15, 15, .9); color: #fff;
      font: 500 14px/20px Roboto, Arial, sans-serif;
      opacity: 0; visibility: hidden; transition: opacity .15s, visibility .15s;
    }
    #frogix-sb-toast.shown { opacity: 1; visibility: visible; }
    #frogix-sb-toast button {
      padding: 2px 10px; border: 0; border-radius: 12px; cursor: pointer;
      background: rgba(255, 255, 255, .2); color: inherit; font: inherit;
    }
    #frogix-sb-toast button:hover { background: rgba(255, 255, 255, .35); }
    #frogix-sb-markers {
      position: absolute; inset: 0; z-index: 45; pointer-events: none;
    }
    #frogix-sb-markers > div {
      position: absolute; top: 0; height: 100%; min-width: 2px; opacity: .8;
    }
  `);
  document.adoptedStyleSheets = [...document.adoptedStyleSheets, sheet];

  const toastBox = document.createElement("div");
  toastBox.id = "frogix-sb-toast";
  toastBox.setAttribute("role", "status");
  // Keep clicks and double-clicks from reaching the player (pause/fullscreen).
  for (const type of ["click", "dblclick", "mousedown"]) {
    toastBox.addEventListener(type, (event) => event.stopPropagation());
  }
  let toastTimer = 0;

  const hideToast = () => {
    clearTimeout(toastTimer);
    toastBox.classList.remove("shown");
  };

  const toast = (text, color = "#fff", action = null) => {
    const parent = player(); // inside the player so it survives fullscreen
    if (!parent) return;
    if (toastBox.parentNode !== parent) parent.append(toastBox);

    const message = document.createElement("span");
    message.textContent = text;
    toastBox.replaceChildren(message);
    if (action) {
      const button = document.createElement("button");
      button.textContent = action.label;
      button.addEventListener("click", action.run);
      toastBox.append(button);
    }
    toastBox.style.setProperty("--sb-color", color);
    toastBox.classList.add("shown");
    clearTimeout(toastTimer);
    toastTimer = setTimeout(hideToast, action ? 6000 : 3000);
  };

  const markers = document.createElement("div");
  markers.id = "frogix-sb-markers";
  let drawn = "";

  const drawMarkers = (duration = 0) => {
    const bar = player()?.querySelector(".ytp-progress-bar");
    if (!bar) return;
    const key = `${videoID} ${segments.length} ${duration}`;
    if (key === drawn && markers.parentNode === bar) return;
    drawn = key;
    if (markers.parentNode !== bar) bar.append(markers);
    markers.replaceChildren(
      ...(duration > 0 ? segments : []).map((s) => {
        const mark = document.createElement("div");
        const end = Math.min(s.end, duration);
        mark.style.left = `${(s.start / duration) * 100}%`;
        mark.style.width = `${(Math.max(0, end - s.start) / duration) * 100}%`;
        mark.style.background = CATEGORIES[s.category][1];
        return mark;
      }),
    );
  };

  // ---- Skipping ----------------------------------------------------------

  const skip = (video, first) => {
    const from = video.currentTime;
    // Take overlapping and back-to-back segments in one jump and one notice.
    const group = [first];
    let end = first.end;
    for (const s of segments) {
      if (s === first || !SKIP.has(s.category) || ignored.has(s)) continue;
      if (s.start <= end + 0.1 && s.end > end) {
        group.push(s);
        end = s.end;
      }
    }
    end = Math.min(end, video.duration);
    video.currentTime = end;

    const id = videoID;
    const names = [...new Set(group.map(label))].join(" + ");
    const color = CATEGORIES[first.category][1];
    toast(`Skipped ${names} (${formatTime(end - from)})`, color, {
      label: "Undo",
      run: () => {
        if (videoID !== id) return;
        // Everything the jump covered, or playback would skip again at once.
        for (const s of segments) {
          if (s.start < end && s.end > from) ignored.add(s);
        }
        video.currentTime = from;
        toast(`Playing ${names}`, color);
      },
    });
  };

  const tick = () => {
    const root = player();
    const id = root?.getVideoData?.()?.video_id;
    if (!id) return;
    if (id !== videoID) {
      load(id);
      return;
    }
    // Ads play in the same <video>, on their own timeline.
    if (root.classList.contains("ad-showing")) return;
    const video = root.querySelector("video");
    if (!video || !Number.isFinite(video.duration)) return;
    drawMarkers(video.duration);
    if (video.paused) return;

    clearTimeout(wakeup);
    const now = video.currentTime;
    const active = segments.filter(
      (s) => SKIP.has(s.category) && !ignored.has(s),
    );
    const current = active.find((s) => now >= s.start && now < s.end - 0.1);
    if (current) {
      skip(video, current);
      return;
    }
    // timeupdate only fires about four times a second; land on the boundary.
    const next = active.find((s) => s.start > now);
    const wait = next && ((next.start - now) / video.playbackRate) * 1000;
    if (wait < 500) wakeup = setTimeout(tick, wait);
  };

  // Media events don't bubble but can be captured, which also covers the
  // player being replaced during YouTube's in-page navigation.
  for (const type of ["loadedmetadata", "playing", "timeupdate", "seeked"]) {
    document.addEventListener(type, tick, true);
  }
  tick();
})();
