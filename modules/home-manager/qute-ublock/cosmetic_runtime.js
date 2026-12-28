/* qute-ublock isolated cosmetic + domSurveyor + procedural runtime.
 *
 * Runs in QtWebEngine ApplicationWorld (never touches MainWorld).
 * Zero layout/reflow reads: never calls getBoundingClientRect / offsetHeight /
 * getComputedStyle. All heavy selector matching lives in Blink C++ or Rust.
 */
(function(INIT) {
  'use strict';

  const STATE = window.__quteUboState || (window.__quteUboState = {
    sheet: null,
    genericSheet: null,
    styleEl: null,
    genericStyleEl: null,
    baseCss: '',
    genericRules: new Set(),
    seenClasses: new Set(),
    seenIds: new Set(),
    pendingClasses: [],
    pendingIds: [],
    surveyTimer: null,
    surveyObserver: null,
    procRules: [],
    procObserver: null,
    procTimer: null,
    procHidden: new WeakSet(),
    rpcReady: false,
    rpcInitSent: false,
    rpcNextId: 1,
    rpcPending: new Map(),
    rpcQueue: [],
    blockedUrls: new Set(),
    collapseTimer: null,
    collapseChecked: new WeakSet(),
    collapseQueue: [],
    collapseObserver: null,
    iframeSrcObserver: null,
    enabled: true,
    url: location.href,
  });

  // -------------------------------------------------------------------------
  // 1. Zero-reflow CSP-immune stylesheet management
  // -------------------------------------------------------------------------
  function ensureSheet() {
    if (STATE.sheet || STATE.styleEl) return;
    try {
      if (typeof CSSStyleSheet === 'function' && 'adoptedStyleSheets' in document) {
        const s = new CSSStyleSheet();
        const gs = new CSSStyleSheet();
        document.adoptedStyleSheets = [...document.adoptedStyleSheets, s, gs];
        STATE.sheet = s;
        STATE.genericSheet = gs;
        return;
      }
    } catch (_) {}
    const el = document.createElement('style');
    el.setAttribute('data-qute-ubo', '1');
    const gel = document.createElement('style');
    gel.setAttribute('data-qute-ubo-g', '1');
    const parent = document.head || document.documentElement;
    parent.appendChild(el);
    parent.appendChild(gel);
    STATE.styleEl = el;
    STATE.genericStyleEl = gel;
  }

  function renderCss() {
    ensureSheet();
    if (!STATE.enabled) {
      if (STATE.sheet) STATE.sheet.replaceSync('');
      else if (STATE.styleEl) STATE.styleEl.textContent = '';
      if (STATE.genericSheet) STATE.genericSheet.replaceSync('');
      else if (STATE.genericStyleEl) STATE.genericStyleEl.textContent = '';
      return;
    }
    const base = '[data-qute-ubo-c] { display: none !important; }\n' + STATE.baseCss;
    if (STATE.sheet) {
      try { STATE.sheet.replaceSync(base); } catch (_) {}
    } else if (STATE.styleEl) {
      STATE.styleEl.textContent = base;
    }
    if (STATE.genericRules.size > 0) {
      const gcss = Array.from(STATE.genericRules).join(',\n') + ' { display: none !important; }\n';
      if (STATE.genericSheet) {
        try { STATE.genericSheet.replaceSync(gcss); } catch (_) {}
      } else if (STATE.genericStyleEl) {
        STATE.genericStyleEl.textContent = gcss;
      }
    }
  }

  function appendGenericSelectors(newSelectors) {
    if (!STATE.enabled || !newSelectors.length) return;
    ensureSheet();
    if (STATE.genericSheet) {
      for (let i = 0; i < newSelectors.length; i++) {
        try {
          STATE.genericSheet.insertRule(
            newSelectors[i] + ' { display: none !important; }',
            STATE.genericSheet.cssRules.length
          );
        } catch (_) {}
      }
    } else if (STATE.genericStyleEl) {
      STATE.genericStyleEl.textContent +=
        '\n' + newSelectors.join(',\n') + ' { display: none !important; }\n';
    }
  }

  // -------------------------------------------------------------------------
  // 2. Shared QWebChannel JSON-RPC hub over qt.webChannelTransport
  //    (avoids shipping 16KB qwebchannel.js and lets qute-ublock and
  //     qute-darkreader share one ApplicationWorld channel without collisions)
  // -------------------------------------------------------------------------
  function getRpcHub() {
    if (window.__quteWebChannelHub) return window.__quteWebChannelHub;
    const t = window.qt && window.qt.webChannelTransport;
    if (!t || typeof t.send !== 'function') return null;
    const hub = {
      ready: false,
      nextId: 1,
      pending: new Map(),
      queue: [],
      call(object, method, args, cb) {
        const fire = () => {
          const id = hub.nextId++;
          if (cb) hub.pending.set(id, cb);
          t.send(JSON.stringify({ type: 6, id, object, method, args }));
        };
        if (hub.ready) fire();
        else hub.queue.push(fire);
      },
    };
    const prevOnMessage = typeof t.onmessage === 'function' ? t.onmessage : null;
    t.onmessage = (ev) => {
      let msg;
      try { msg = JSON.parse(ev.data); } catch (_) {
        if (prevOnMessage) prevOnMessage(ev);
        return;
      }
      if (msg.type === 10 && hub.pending.has(msg.id)) {
        const cb = hub.pending.get(msg.id);
        hub.pending.delete(msg.id);
        cb(msg.data);
      } else if (prevOnMessage) {
        prevOnMessage(ev);
      }
    };
    const initId = hub.nextId++;
    hub.pending.set(initId, () => {
      hub.ready = true;
      const q = hub.queue.splice(0);
      for (let i = 0; i < q.length; i++) q[i]();
    });
    t.send(JSON.stringify({ type: 3, id: initId }));
    window.__quteWebChannelHub = hub;
    return hub;
  }

  function callPython(method, args, cb) {
    const hub = getRpcHub();
    if (!hub) return;
    hub.call('ubo', method, args, cb);
  }

  // -------------------------------------------------------------------------
  // 3. Incremental O(delta) domSurveyor (ONLY when generichide === false)
  // -------------------------------------------------------------------------
  const rIC = window.requestIdleCallback || ((fn) => setTimeout(() => fn({ timeRemaining: () => 8 }), 50));

  const MAX_SEEN_CLASSES = 4000;
  const MAX_SEEN_IDS = 1500;

  function collectNodeTokens(node) {
    if (!node || node.nodeType !== 1) return;
    const id = node.id;
    if (id && STATE.seenIds.size < MAX_SEEN_IDS && !STATE.seenIds.has(id)) {
      STATE.seenIds.add(id);
      STATE.pendingIds.push(id);
    }
    const cl = node.classList;
    if (cl && cl.length && STATE.seenClasses.size < MAX_SEEN_CLASSES) {
      for (let i = 0; i < cl.length; i++) {
        const c = cl[i];
        if (c && !STATE.seenClasses.has(c)) {
          STATE.seenClasses.add(c);
          STATE.pendingClasses.push(c);
          if (STATE.seenClasses.size >= MAX_SEEN_CLASSES) break;
        }
      }
    }
  }

  function flushSurvey() {
    STATE.surveyTimer = null;
    if (!STATE.enabled) return;
    if (!STATE.pendingClasses.length && !STATE.pendingIds.length) return;
    const classes = STATE.pendingClasses.splice(0, 500);
    const ids = STATE.pendingIds.splice(0, 500);
    callPython('queryGeneric', [classes, ids, location.href], (matched) => {
      if (!Array.isArray(matched) || !matched.length) return;
      const added = [];
      for (let i = 0; i < matched.length; i++) {
        const s = matched[i];
        if (s && !STATE.genericRules.has(s)) {
          STATE.genericRules.add(s);
          added.push(s);
        }
      }
      if (added.length) appendGenericSelectors(added);
    });
    if (STATE.pendingClasses.length || STATE.pendingIds.length) {
      scheduleSurvey();
    }
  }

  function scheduleSurvey() {
    if (STATE.surveyTimer !== null) return;
    STATE.surveyTimer = setTimeout(() => {
      rIC(flushSurvey, { timeout: 1000 });
    }, 400);
  }

  function startSurveyor() {
    if (STATE.surveyObserver) return;
    const initialScan = () => {
      const all = document.getElementsByTagName('*');
      const limit = Math.min(all.length, 4000);
      for (let i = 0; i < limit; i++) collectNodeTokens(all[i]);
      flushSurvey();
      const root = document.documentElement;
      if (!root) return;
      const obs = new MutationObserver((muts) => {
        if (
          STATE.seenClasses.size >= MAX_SEEN_CLASSES &&
          STATE.seenIds.size >= MAX_SEEN_IDS
        ) {
          stopSurveyor();
          return;
        }
        let budget = 250;
        for (let i = 0; i < muts.length && budget > 0; i++) {
          const m = muts[i];
          if (m.addedNodes && m.addedNodes.length) {
            for (let j = 0; j < m.addedNodes.length && budget > 0; j++) {
              const n = m.addedNodes[j];
              if (n.nodeType !== 1) continue;
              collectNodeTokens(n);
              budget--;
              if (n.firstElementChild && budget > 0) {
                const kids = n.getElementsByTagName('*');
                const kLim = Math.min(kids.length, budget);
                for (let k = 0; k < kLim; k++) collectNodeTokens(kids[k]);
                budget -= kLim;
              }
            }
          }
        }
        if (STATE.pendingClasses.length || STATE.pendingIds.length) {
          scheduleSurvey();
        }
      });
      // Observe childList only (not attributes: class/id), because reactive
      // SPAs mutate class names on every hover/animation frame.
      obs.observe(root, {
        childList: true,
        subtree: true,
      });
      STATE.surveyObserver = obs;
    };
    if (document.readyState === 'loading') {
      document.addEventListener('DOMContentLoaded', initialScan, { once: true });
    } else {
      rIC(initialScan, { timeout: 300 });
    }
  }

  function stopSurveyor() {
    if (STATE.surveyObserver) {
      STATE.surveyObserver.disconnect();
      STATE.surveyObserver = null;
    }
    if (STATE.surveyTimer !== null) {
      clearTimeout(STATE.surveyTimer);
      STATE.surveyTimer = null;
    }
  }

  // -------------------------------------------------------------------------
  // 4. Budgeted procedural filter executor (ONLY if domain has procedural rules)
  //    Strict 4ms frame budget, WeakSet memoized, zero layout reads.
  // -------------------------------------------------------------------------
  function compileTextMatcher(arg) {
    if (arg.length >= 2 && arg[0] === '/') {
      const last = arg.lastIndexOf('/');
      if (last > 0) {
        try {
          const re = new RegExp(arg.slice(1, last), arg.slice(last + 1));
          return (txt) => re.test(txt);
        } catch (_) {}
      }
    }
    return (txt) => txt.includes(arg);
  }

  function compileProcRules(rawRules) {
    const out = [];
    for (let i = 0; i < rawRules.length; i++) {
      const ops = rawRules[i];
      if (!Array.isArray(ops) || ops.length < 2 || ops[0][0] !== 'base') continue;
      const base = ops[0][1];
      if (!base || base === '*' || base === 'html *') continue;
      const steps = [];
      let action = 'hide';
      let styleStr = '';
      let ok = true;
      for (let j = 1; j < ops.length; j++) {
        const [op, arg] = ops[j];
        if (op === 'has-text') {
          steps.push({ op, fn: compileTextMatcher(arg) });
        } else if (op === 'upward') {
          const n = /^\d+$/.test(arg) ? parseInt(arg, 10) : 0;
          steps.push({ op, n, sel: n ? '' : arg });
        } else if (op === 'has') {
          steps.push({ op, sel: arg });
        } else if (op === 'action') {
          action = arg;
        } else if (op === 'style') {
          action = 'style';
          styleStr = arg;
        } else {
          ok = false;
          break;
        }
      }
      if (ok && steps.length) out.push({ base, steps, action, styleStr });
    }
    return out;
  }

  function runProceduralSweep() {
    STATE.procTimer = null;
    if (!STATE.enabled || !STATE.procRules.length) return;
    const t0 = performance.now();
    const BUDGET_MS = 4.0;
    for (let r = 0; r < STATE.procRules.length; r++) {
      if (performance.now() - t0 > BUDGET_MS) break;
      const rule = STATE.procRules[r];
      let nodes;
      try { nodes = document.querySelectorAll(rule.base); } catch (_) { continue; }
      for (let i = 0; i < nodes.length; i++) {
        if ((i & 31) === 31 && performance.now() - t0 > BUDGET_MS) break;
        let cur = nodes[i];
        if (STATE.procHidden.has(cur)) continue;
        let matched = true;
        for (let s = 0; s < rule.steps.length; s++) {
          const st = rule.steps[s];
          if (st.op === 'has-text') {
            if (!st.fn(cur.textContent || '')) { matched = false; break; }
          } else if (st.op === 'has') {
            try {
              if (!cur.querySelector(st.sel)) { matched = false; break; }
            } catch (_) { matched = false; break; }
          } else if (st.op === 'upward') {
            if (st.n > 0) {
              for (let k = 0; k < st.n && cur; k++) cur = cur.parentElement;
            } else {
              cur = cur.parentElement ? cur.parentElement.closest(st.sel) : null;
            }
            if (!cur) { matched = false; break; }
          }
        }
        if (matched && cur && !STATE.procHidden.has(cur)) {
          STATE.procHidden.add(cur);
          if (rule.action === 'remove') {
            cur.remove();
          } else if (rule.action === 'style') {
            cur.style.cssText += ';' + rule.styleStr;
          } else {
            cur.style.setProperty('display', 'none', 'important');
          }
        }
      }
    }
  }

  function scheduleProcedural() {
    if (STATE.procTimer !== null) return;
    STATE.procTimer = setTimeout(() => {
      rIC(runProceduralSweep, { timeout: 600 });
    }, 350);
  }

  function startProcedural() {
    if (!STATE.procRules.length) {
      if (STATE.procObserver) {
        STATE.procObserver.disconnect();
        STATE.procObserver = null;
      }
      return;
    }
    const boot = () => {
      runProceduralSweep();
      if (STATE.procObserver || !document.documentElement) return;
      const obs = new MutationObserver(() => scheduleProcedural());
      obs.observe(document.documentElement, { childList: true, subtree: true });
      STATE.procObserver = obs;
    };
    if (document.readyState === 'loading') {
      document.addEventListener('DOMContentLoaded', boot, { once: true });
    } else {
      boot();
    }
  }

  // -------------------------------------------------------------------------
  // 5. uBO-style domCollapser (eliminates gray ERR_BLOCKED_BY_CLIENT boxes)
  //    Actively checks live iframe/img/object/embed elements against Python's
  //    network blockers (adblock-rust + $denyallow + hostblock) over QWebChannel,
  //    plus watches error events and dynamic iframe insertions/src mutations.
  // -------------------------------------------------------------------------
  const TAG_TO_TYPE = {
    iframe: 'sub_frame',
    img: 'image',
    object: 'object',
    embed: 'object',
    audio: 'media',
    video: 'media',
  };

  function elemUrl(el) {
    const tag = el.localName;
    if (tag === 'object') return el.data || el.getAttribute('data') || '';
    const raw = el.currentSrc || el.src || el.getAttribute('src') || '';
    if (!raw) return '';
    try { return new URL(raw, location.href).href; } catch (_) { return raw; }
  }

  function stampCollapsed(el) {
    el.setAttribute('data-qute-ubo-c', '');
  }

  function queueCollapsible(el, force) {
    if (!el || el.nodeType !== 1) return;
    const tag = el.localName;
    if (!(tag in TAG_TO_TYPE)) return;
    if (!force && STATE.collapseChecked.has(el)) return;
    const url = elemUrl(el);
    if (!url || !url.startsWith('http')) return;
    STATE.collapseChecked.add(el);
    if (STATE.blockedUrls.has(url)) {
      stampCollapsed(el);
      return;
    }
    STATE.collapseQueue.push([el, TAG_TO_TYPE[tag], url]);
    scheduleCollapse();
  }

  function flushCollapsible() {
    STATE.collapseTimer = null;
    if (!STATE.enabled || !STATE.collapseQueue.length) return;
    const batch = STATE.collapseQueue.splice(0, 50);
    const items = [];
    const seen = new Set();
    for (let i = 0; i < batch.length; i++) {
      const key = batch[i][1] + ' ' + batch[i][2];
      if (!seen.has(key)) {
        seen.add(key);
        items.push([batch[i][1], batch[i][2]]);
      }
    }
    callPython('checkCollapsible', [items, location.href], (blockedList) => {
      if (!Array.isArray(blockedList) || !blockedList.length) return;
      const bset = new Set(blockedList);
      for (let i = 0; i < blockedList.length; i++) STATE.blockedUrls.add(blockedList[i]);
      for (let i = 0; i < batch.length; i++) {
        if (bset.has(batch[i][2])) stampCollapsed(batch[i][0]);
      }
    });
    if (STATE.collapseQueue.length) scheduleCollapse();
  }

  function scheduleCollapse() {
    if (STATE.collapseTimer !== null) return;
    STATE.collapseTimer = setTimeout(flushCollapsible, 150);
  }

  function startCollapser() {
    if (STATE.collapseObserver) return;
    const srcObs = new MutationObserver((muts) => {
      for (let i = 0; i < muts.length; i++) queueCollapsible(muts[i].target, true);
    });
    STATE.iframeSrcObserver = srcObs;

    const scanAll = () => {
      const iframes = document.getElementsByTagName('iframe');
      for (let i = 0; i < iframes.length; i++) {
        srcObs.observe(iframes[i], { attributes: true, attributeFilter: ['src'] });
        queueCollapsible(iframes[i], false);
      }
      const imgs = document.images || document.getElementsByTagName('img');
      for (let i = 0; i < imgs.length; i++) {
        if (imgs[i].complete && imgs[i].naturalWidth === 0) queueCollapsible(imgs[i], false);
      }
      const embeds = document.embeds || document.getElementsByTagName('embed');
      for (let i = 0; i < embeds.length; i++) queueCollapsible(embeds[i], false);
      const objs = document.getElementsByTagName('object');
      for (let i = 0; i < objs.length; i++) queueCollapsible(objs[i], false);
      if (STATE.collapseQueue.length) flushCollapsible();

      document.addEventListener('error', (ev) => {
        if (ev.target && ev.target.localName in TAG_TO_TYPE) {
          queueCollapsible(ev.target, true);
        }
      }, true);

      if (!document.documentElement) return;
      const obs = new MutationObserver((muts) => {
        for (let i = 0; i < muts.length; i++) {
          const added = muts[i].addedNodes;
          for (let j = 0; j < added.length; j++) {
            const n = added[j];
            if (n.nodeType !== 1) continue;
            // Only proactively check newly inserted iframes; blocked imgs /
            // media fire the capture-phase 'error' listener above.
            if (n.localName === 'iframe') {
              srcObs.observe(n, { attributes: true, attributeFilter: ['src'] });
              queueCollapsible(n, false);
            } else if (n.firstElementChild) {
              const kids = n.getElementsByTagName('iframe');
              for (let k = 0; k < kids.length; k++) {
                srcObs.observe(kids[k], { attributes: true, attributeFilter: ['src'] });
                queueCollapsible(kids[k], false);
              }
            }
          }
        }
      });
      obs.observe(document.documentElement, { childList: true, subtree: true });
      STATE.collapseObserver = obs;
    };

    if (document.readyState === 'loading') {
      document.addEventListener('DOMContentLoaded', scanAll, { once: true });
    } else {
      scanAll();
    }
  }

  window.__quteUboCollapse = function(urls) {
    if (!Array.isArray(urls) || !urls.length) return;
    for (let i = 0; i < urls.length; i++) {
      if (urls[i]) STATE.blockedUrls.add(urls[i]);
    }
    const iframes = document.getElementsByTagName('iframe');
    for (let i = 0; i < iframes.length; i++) {
      const u = elemUrl(iframes[i]);
      if (u && STATE.blockedUrls.has(u)) stampCollapsed(iframes[i]);
    }
  };

  // -------------------------------------------------------------------------
  // 6. Apply / live-update entry point
  // -------------------------------------------------------------------------
  function applyPayload(payload) {
    STATE.url = location.href;
    STATE.enabled = payload.enabled !== false;
    STATE.baseCss = payload.css || '';
    STATE.procRules = compileProcRules(payload.procedural || []);
    if (Array.isArray(payload.blocked) && payload.blocked.length) {
      for (let i = 0; i < payload.blocked.length; i++) STATE.blockedUrls.add(payload.blocked[i]);
    }
    renderCss();
    if (STATE.enabled) startCollapser();
    if (STATE.enabled && !payload.generichide) {
      startSurveyor();
    } else {
      stopSurveyor();
    }
    if (STATE.enabled && STATE.procRules.length) {
      startProcedural();
    } else if (STATE.procObserver) {
      STATE.procObserver.disconnect();
      STATE.procObserver = null;
    }
  }

  window.__quteUboUpdate = applyPayload;

  window.__quteUboToggleCosmetic = function() {
    STATE.enabled = !STATE.enabled;
    renderCss();
    return STATE.enabled;
  };

  // Interactive Element Zapper (:ublock-zap)
  window.__quteUboZap = function() {
    if (window.__quteUboZapping) return;
    window.__quteUboZapping = true;
    const overlay = document.createElement('div');
    overlay.style.cssText =
      'position:fixed;pointer-events:none;z-index:2147483647;' +
      'background:rgba(255,60,60,0.25);border:2px solid #ff3c3c;box-sizing:border-box;';
    document.documentElement.appendChild(overlay);
    let target = null;
    const onMove = (e) => {
      const el = document.elementFromPoint(e.clientX, e.clientY);
      if (!el || el === overlay || el === document.documentElement || el === document.body) return;
      target = el;
      const r = el.getBoundingClientRect();
      overlay.style.left = r.left + 'px';
      overlay.style.top = r.top + 'px';
      overlay.style.width = r.width + 'px';
      overlay.style.height = r.height + 'px';
    };
    const cleanup = () => {
      window.__quteUboZapping = false;
      overlay.remove();
      document.removeEventListener('mousemove', onMove, true);
      document.removeEventListener('click', onClick, true);
      document.removeEventListener('keydown', onKey, true);
    };
    const onClick = (e) => {
      e.preventDefault();
      e.stopPropagation();
      if (target) target.style.setProperty('display', 'none', 'important');
      cleanup();
    };
    const onKey = (e) => {
      if (e.key === 'Escape') { e.preventDefault(); cleanup(); }
    };
    document.addEventListener('mousemove', onMove, true);
    document.addEventListener('click', onClick, true);
    document.addEventListener('keydown', onKey, true);
  };

  applyPayload(INIT);
})(__INIT_JSON__);
