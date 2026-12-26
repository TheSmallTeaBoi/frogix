// ==UserScript==
// @name         frogix no AV1
// @version      1.0.0
// @description  Tell YouTube that AV1 is unsupported, so it sends VP9 or H.264
// @match        *://*.youtube.com/*
// @match        *://*.youtube-nocookie.com/*
// @run-at       document-start
// ==/UserScript==

// YouTube prefers AV1 wherever the browser can play it, even when that means
// decoding on the CPU. The page asks through these three APIs.
(() => {
  "use strict";
  const w = unsafeWindow;
  const isAv1 = (type) => /av01|av1/i.test(String(type));

  const wrap = (owner, name, refusal) => {
    const original = owner?.[name];
    if (!original) return;
    owner[name] = function (type) {
      return isAv1(type) ? refusal : original.apply(this, arguments);
    };
  };
  wrap(w.MediaSource, "isTypeSupported", false);
  wrap(w.ManagedMediaSource, "isTypeSupported", false);
  wrap(w.HTMLMediaElement?.prototype, "canPlayType", "");

  const caps = w.MediaCapabilities?.prototype;
  const decodingInfo = caps?.decodingInfo;
  if (decodingInfo) {
    caps.decodingInfo = function (config) {
      if (!isAv1(config?.video?.contentType)) return decodingInfo.apply(this, arguments);
      return w.Promise.resolve({
        supported: false, smooth: false, powerEfficient: false, configuration: config,
      });
    };
  }
})();
