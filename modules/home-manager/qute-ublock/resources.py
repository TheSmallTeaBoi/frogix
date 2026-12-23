"""uBlock Origin-compatible scriptlets and $redirect surrogate resources.

Registered onto Brave's adblock-rust Engine via ``engine.add_resource(...)``.

Scriptlets use a two-stage dispatcher so pages never receive unused code or
duplicated function bodies when a domain has multiple rules for the same
scriptlet (e.g. YouTube's several ``##+js(json-prune, ...)`` rules):

1. Each scriptlet registered in adblock-rust is a 1-line stub:
   ``__quteUboS("name", "{{1}}", "{{2}}", ...);``
2. At injection time, ``compile_scriptlet_bundle(raw_injected_script)`` scans
   which scriptlet names were actually emitted for that URL and wraps ONLY
   those implementations + the emitted calls in a single IIFE.
"""

from __future__ import annotations

import base64
import re
from typing import Iterable

# ---------------------------------------------------------------------------
# Shared tiny JS helpers prepended whenever at least one scriptlet fires
# ---------------------------------------------------------------------------

_HELPERS_JS = r"""
const _arg = (v) => (!v || /^\{\{\d+\}\}$/.test(v)) ? '' : v;
const _toRe = (s, defFlags) => {
  if (!s) return null;
  if (s.length >= 2 && s[0] === '/') {
    const last = s.lastIndexOf('/');
    if (last > 0) {
      try { return new RegExp(s.slice(1, last), s.slice(last + 1)); } catch (_) {}
    }
  }
  const esc = s.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
  try { return new RegExp(esc, defFlags || ''); } catch (_) { return null; }
};
const _magic = () => 'quteUbo_' + Math.random().toString(36).slice(2, 10);
const _noop = () => {};
const _true = () => true;
const _false = () => false;
const _emptyStr = () => '';
const _emptyArr = () => [];
const _emptyObj = () => ({});
const _noopPromise = () => Promise.resolve(new Response('', { status: 200 }));
const _constVal = (v) => {
  switch (v) {
    case 'undefined': return undefined;
    case 'false': return false;
    case 'true': return true;
    case 'null': return null;
    case 'emptyObj': return {};
    case 'emptyArr': return [];
    case 'emptyStr': case "''": return '';
    case 'noopFunc': return _noop;
    case 'noopCallbackFunc': return () => _noop;
    case 'trueFunc': return _true;
    case 'falseFunc': return _false;
    case 'throwFunc': return () => { throw new Error(); };
    case 'noopPromiseResolve': return _noopPromise;
    case 'noopPromiseReject': return () => Promise.reject();
    default:
      if (/^-?\d+$/.test(v)) {
        const n = parseInt(v, 10);
        if (n >= -32768 && n <= 32767) return n;
      }
      return v;
  }
};
const _prunePath = (root, parts, idx) => {
  if (!root || typeof root !== 'object') return;
  const key = parts[idx];
  if (idx === parts.length - 1) {
    if (key === '*' || key === '[]') {
      if (Array.isArray(root)) root.length = 0;
      else for (const k of Object.keys(root)) delete root[k];
    } else if (key in root) {
      delete root[key];
    }
    return;
  }
  if (key === '[]' && Array.isArray(root)) {
    for (let i = 0; i < root.length; i++) _prunePath(root[i], parts, idx + 1);
  } else if (key === '*') {
    if (Array.isArray(root)) {
      for (let i = 0; i < root.length; i++) _prunePath(root[i], parts, idx + 1);
    } else {
      for (const k of Object.keys(root)) _prunePath(root[k], parts, idx + 1);
    }
  } else if (key in root) {
    _prunePath(root[key], parts, idx + 1);
  }
};
const _hasPath = (root, parts, idx) => {
  if (!root || typeof root !== 'object') return false;
  const key = parts[idx];
  if (idx === parts.length - 1) return key in root;
  if (key === '[]' && Array.isArray(root)) {
    return root.some((el) => _hasPath(el, parts, idx + 1));
  }
  if (key === '*') {
    const vals = Array.isArray(root) ? root : Object.values(root);
    return vals.some((el) => _hasPath(el, parts, idx + 1));
  }
  return (key in root) && _hasPath(root[key], parts, idx + 1);
};
const _applyPrune = (obj, rawProps, rawNeedles) => {
  if (!obj || typeof obj !== 'object') return obj;
  if (rawNeedles) {
    for (const needle of rawNeedles.split(/\s+/)) {
      if (needle && !_hasPath(obj, needle.split('.'), 0)) return obj;
    }
  }
  for (const prop of rawProps.split(/\s+/)) {
    if (prop) _prunePath(obj, prop.split('.'), 0);
  }
  return obj;
};
"""

# ---------------------------------------------------------------------------
# Scriptlet implementations: canonical_name -> (aliases, arg_count, js_fn_body)
# Each js_fn_body is a function `(a1, a2, a3, a4) => { ... }`
# ---------------------------------------------------------------------------

SCRIPTLETS: dict[str, tuple[list[str], int, str]] = {
    "set-constant": (
        ["set.js", "set-constant.js", "set"],
        3,
        r"""(chain, rawVal) => {
          chain = _arg(chain); rawVal = _arg(rawVal);
          if (!chain) return;
          const val = _constVal(rawVal);
          const parts = chain.split('.');
          const setTrap = (obj, idx) => {
            const prop = parts[idx];
            if (idx === parts.length - 1) {
              try {
                Object.defineProperty(obj, prop, {
                  configurable: true,
                  get: () => val,
                  set: () => {},
                });
              } catch (_) {
                try { obj[prop] = val; } catch (__) {}
              }
              return;
            }
            let cur = obj[prop];
            if (cur && typeof cur === 'object') {
              setTrap(cur, idx + 1);
              return;
            }
            const desc = Object.getOwnPropertyDescriptor(obj, prop);
            if (desc && !desc.configurable) return;
            let backing = cur;
            try {
              Object.defineProperty(obj, prop, {
                configurable: true,
                get: () => backing,
                set: (nv) => {
                  backing = nv;
                  if (nv && typeof nv === 'object') setTrap(nv, idx + 1);
                },
              });
            } catch (_) {}
          };
          setTrap(window, 0);
        }""",
    ),
    "abort-on-stack-trace": (
        ["aost.js", "abort-on-stack-trace.js", "aost"],
        2,
        r"""(chain, needle) => {
          chain = _arg(chain); needle = _arg(needle);
          if (!chain || !needle) return;
          const neg = needle.startsWith('!');
          const re = _toRe(neg ? needle.slice(1) : needle);
          if (!re) return;
          const m = _magic();
          const origErr = window.onerror;
          window.onerror = function(msg) {
            if (typeof msg === 'string' && msg.includes(m)) return true;
            return origErr ? origErr.apply(this, arguments) : false;
          };
          const checkStack = () => {
            const st = (new Error()).stack || '';
            if (re.test(st) !== neg) throw new ReferenceError(m);
          };
          const parts = chain.split('.');
          const trap = (obj, idx) => {
            if (!obj) return;
            const prop = parts[idx];
            if (idx === parts.length - 1) {
              const cur = obj[prop];
              if (typeof cur === 'function') {
                try {
                  Object.defineProperty(obj, prop, {
                    configurable: true,
                    writable: true,
                    value: function() {
                      checkStack();
                      return cur.apply(this, arguments);
                    },
                  });
                } catch (_) {}
                return;
              }
              let val = cur;
              try {
                Object.defineProperty(obj, prop, {
                  configurable: true,
                  get: () => { checkStack(); return val; },
                  set: (nv) => { checkStack(); val = nv; },
                });
              } catch (_) {}
              return;
            }
            const next = obj[prop];
            if (next && (typeof next === 'object' || typeof next === 'function')) {
              trap(next, idx + 1);
            }
          };
          trap(window, 0);
        }""",
    ),
    "trusted-click-element": (
        ["trusted-click-element.js"],
        3,
        r"""(selector) => {
          selector = _arg(selector);
          if (!selector) return;
          const run = () => {
            try {
              const el = document.querySelector(selector);
              if (el && typeof el.click === 'function') el.click();
            } catch (_) {}
          };
          if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', run, { once: true });
          else run();
        }""",
    ),
    "abort-on-property-read": (
        ["aopr.js", "abort-on-property-read.js", "aopr"],
        1,
        r"""(chain) => {
          chain = _arg(chain);
          if (!chain) return;
          const m = _magic();
          const abort = () => { throw new ReferenceError(m); };
          const parts = chain.split('.');
          const trap = (obj, idx) => {
            const prop = parts[idx];
            if (idx === parts.length - 1) {
              try {
                Object.defineProperty(obj, prop, {
                  configurable: true,
                  get: abort,
                  set: () => {},
                });
              } catch (_) {}
              return;
            }
            let cur = obj[prop];
            if (cur && typeof cur === 'object') { trap(cur, idx + 1); return; }
            let backing = cur;
            try {
              Object.defineProperty(obj, prop, {
                configurable: true,
                get: () => backing,
                set: (nv) => {
                  backing = nv;
                  if (nv && typeof nv === 'object') trap(nv, idx + 1);
                },
              });
            } catch (_) {}
          };
          const origErr = window.onerror;
          window.onerror = function(msg) {
            if (typeof msg === 'string' && msg.includes(m)) return true;
            return origErr ? origErr.apply(this, arguments) : false;
          };
          trap(window, 0);
        }""",
    ),
    "abort-on-property-write": (
        ["aopw.js", "abort-on-property-write.js", "aopw"],
        1,
        r"""(chain) => {
          chain = _arg(chain);
          if (!chain) return;
          const m = _magic();
          const abort = () => { throw new ReferenceError(m); };
          const parts = chain.split('.');
          const trap = (obj, idx) => {
            const prop = parts[idx];
            if (idx === parts.length - 1) {
              let cur = obj[prop];
              try {
                Object.defineProperty(obj, prop, {
                  configurable: true,
                  get: () => cur,
                  set: abort,
                });
              } catch (_) {}
              return;
            }
            let cur = obj[prop];
            if (cur && typeof cur === 'object') { trap(cur, idx + 1); return; }
            let backing = cur;
            try {
              Object.defineProperty(obj, prop, {
                configurable: true,
                get: () => backing,
                set: (nv) => {
                  backing = nv;
                  if (nv && typeof nv === 'object') trap(nv, idx + 1);
                },
              });
            } catch (_) {}
          };
          const origErr = window.onerror;
          window.onerror = function(msg) {
            if (typeof msg === 'string' && msg.includes(m)) return true;
            return origErr ? origErr.apply(this, arguments) : false;
          };
          trap(window, 0);
        }""",
    ),
    "abort-current-script": (
        ["acs.js", "abort-current-script.js", "acs", "abort-current-inline-script.js", "acis.js"],
        3,
        r"""(target, needle, context) => {
          target = _arg(target); needle = _arg(needle); context = _arg(context);
          if (!target) return;
          const reNeedle = _toRe(needle);
          const reCtx = _toRe(context);
          const m = _magic();
          const parts = target.split('.');
          const origErr = window.onerror;
          window.onerror = function(msg) {
            if (typeof msg === 'string' && msg.includes(m)) return true;
            return origErr ? origErr.apply(this, arguments) : false;
          };
          const shouldAbort = () => {
            const cs = document.currentScript;
            if (!cs) return false;
            const src = cs.src || '';
            const txt = cs.textContent || '';
            if (reCtx && !reCtx.test(src) && !reCtx.test(txt)) return false;
            if (reNeedle && !reNeedle.test(txt) && !reNeedle.test(src)) return false;
            return true;
          };
          const trap = (obj, idx) => {
            const prop = parts[idx];
            if (idx === parts.length - 1) {
              let val = obj[prop];
              try {
                Object.defineProperty(obj, prop, {
                  configurable: true,
                  get: () => { if (shouldAbort()) throw new ReferenceError(m); return val; },
                  set: (nv) => { if (shouldAbort()) throw new ReferenceError(m); val = nv; },
                });
              } catch (_) {}
              return;
            }
            let cur = obj[prop];
            if (cur && typeof cur === 'object') { trap(cur, idx + 1); return; }
            let backing = cur;
            try {
              Object.defineProperty(obj, prop, {
                configurable: true,
                get: () => backing,
                set: (nv) => {
                  backing = nv;
                  if (nv && typeof nv === 'object') trap(nv, idx + 1);
                },
              });
            } catch (_) {}
          };
          trap(window, 0);
        }""",
    ),
    "json-prune": (
        ["json-prune.js"],
        3,
        r"""(rawProps, rawNeedles) => {
          rawProps = _arg(rawProps); rawNeedles = _arg(rawNeedles);
          if (!rawProps) return;
          if (!window.__quteUboJsonPrune) {
            const rules = [];
            window.__quteUboJsonPrune = rules;
            const origParse = JSON.parse;
            JSON.parse = function(...args) {
              const res = origParse.apply(this, args);
              if (res && typeof res === 'object') {
                for (let i = 0; i < rules.length; i++) {
                  _applyPrune(res, rules[i][0], rules[i][1]);
                }
              }
              return res;
            };
            const origJson = Response.prototype.json;
            Response.prototype.json = function(...args) {
              return origJson.apply(this, args).then((res) => {
                if (res && typeof res === 'object') {
                  for (let i = 0; i < rules.length; i++) {
                    _applyPrune(res, rules[i][0], rules[i][1]);
                  }
                }
                return res;
              });
            };
          }
          window.__quteUboJsonPrune.push([rawProps, rawNeedles]);
        }""",
    ),
    "json-prune-fetch-response": (
        ["json-prune-fetch-response.js"],
        4,
        r"""(rawProps, rawNeedles, propsToMatch) => {
          rawProps = _arg(rawProps); rawNeedles = _arg(rawNeedles); propsToMatch = _arg(propsToMatch);
          if (!rawProps) return;
          const reUrl = _toRe(propsToMatch);
          const origFetch = window.fetch;
          window.fetch = function(input, init) {
            const url = typeof input === 'string' ? input : (input && input.url) || '';
            const p = origFetch.apply(this, arguments);
            if (reUrl && !reUrl.test(url)) return p;
            return p.then((resp) => {
              const origJson = resp.json.bind(resp);
              resp.json = () => origJson().then((d) => _applyPrune(d, rawProps, rawNeedles));
              const origText = resp.text.bind(resp);
              resp.text = () => origText().then((t) => {
                try { return JSON.stringify(_applyPrune(JSON.parse(t), rawProps, rawNeedles)); }
                catch (_) { return t; }
              });
              return resp;
            });
          };
        }""",
    ),
    "json-prune-xhr-response": (
        ["json-prune-xhr-response.js"],
        4,
        r"""(rawProps, rawNeedles, propsToMatch) => {
          rawProps = _arg(rawProps); rawNeedles = _arg(rawNeedles); propsToMatch = _arg(propsToMatch);
          if (!rawProps) return;
          const reUrl = _toRe(propsToMatch);
          const origOpen = XMLHttpRequest.prototype.open;
          const respDesc = Object.getOwnPropertyDescriptor(XMLHttpRequest.prototype, 'response');
          const textDesc = Object.getOwnPropertyDescriptor(XMLHttpRequest.prototype, 'responseText');
          XMLHttpRequest.prototype.open = function(method, url) {
            this.__quteUboUrl = String(url || '');
            return origOpen.apply(this, arguments);
          };
          if (textDesc && textDesc.get) {
            Object.defineProperty(XMLHttpRequest.prototype, 'responseText', {
              configurable: true,
              get: function() {
                const raw = textDesc.get.call(this);
                if (reUrl && !reUrl.test(this.__quteUboUrl || '')) return raw;
                try { return JSON.stringify(_applyPrune(JSON.parse(raw), rawProps, rawNeedles)); }
                catch (_) { return raw; }
              },
            });
          }
          if (respDesc && respDesc.get) {
            Object.defineProperty(XMLHttpRequest.prototype, 'response', {
              configurable: true,
              get: function() {
                const raw = respDesc.get.call(this);
                if (reUrl && !reUrl.test(this.__quteUboUrl || '')) return raw;
                if (typeof raw === 'string') {
                  try { return JSON.stringify(_applyPrune(JSON.parse(raw), rawProps, rawNeedles)); }
                  catch (_) { return raw; }
                }
                if (raw && typeof raw === 'object') return _applyPrune(raw, rawProps, rawNeedles);
                return raw;
              },
            });
          }
        }""",
    ),
    "no-setTimeout-if": (
        ["nostif.js", "no-setTimeout-if.js", "setTimeout-defuser.js", "nostif"],
        2,
        r"""(needle, delay) => {
          needle = _arg(needle); delay = _arg(delay);
          const negNeedle = needle.startsWith('!');
          const re = _toRe(negNeedle ? needle.slice(1) : needle);
          const negDelay = delay.startsWith('!');
          const dVal = delay ? parseInt(negDelay ? delay.slice(1) : delay, 10) : NaN;
          const orig = window.setTimeout;
          window.setTimeout = function(fn, ms) {
            const s = typeof fn === 'function' ? Function.prototype.toString.call(fn) : String(fn);
            const mNeedle = !re || (re.test(s) !== negNeedle);
            const mDelay = Number.isNaN(dVal) || ((Number(ms) === dVal) !== negDelay);
            if (mNeedle && mDelay) return 0;
            return orig.apply(this, arguments);
          };
        }""",
    ),
    "no-setInterval-if": (
        ["nosiif.js", "no-setInterval-if.js", "setInterval-defuser.js", "nosiif"],
        2,
        r"""(needle, delay) => {
          needle = _arg(needle); delay = _arg(delay);
          const negNeedle = needle.startsWith('!');
          const re = _toRe(negNeedle ? needle.slice(1) : needle);
          const negDelay = delay.startsWith('!');
          const dVal = delay ? parseInt(negDelay ? delay.slice(1) : delay, 10) : NaN;
          const orig = window.setInterval;
          window.setInterval = function(fn, ms) {
            const s = typeof fn === 'function' ? Function.prototype.toString.call(fn) : String(fn);
            const mNeedle = !re || (re.test(s) !== negNeedle);
            const mDelay = Number.isNaN(dVal) || ((Number(ms) === dVal) !== negDelay);
            if (mNeedle && mDelay) return 0;
            return orig.apply(this, arguments);
          };
        }""",
    ),
    "nano-setInterval-booster": (
        ["nano-sib.js", "nano-setInterval-booster.js", "nano-sib"],
        3,
        r"""(needle, delay, boost) => {
          needle = _arg(needle); delay = _arg(delay); boost = _arg(boost);
          const re = _toRe(needle);
          const dVal = delay && delay !== '*' ? parseInt(delay, 10) : NaN;
          const mult = Math.max(0.02, Math.min(50, parseFloat(boost) || 0.05));
          const orig = window.setInterval;
          window.setInterval = function(fn, ms) {
            const s = typeof fn === 'function' ? Function.prototype.toString.call(fn) : String(fn);
            if ((!re || re.test(s)) && (Number.isNaN(dVal) || Number(ms) === dVal)) {
              const args = Array.from(arguments);
              args[1] = Math.max(1, Math.round((Number(ms) || 10) * mult));
              return orig.apply(this, args);
            }
            return orig.apply(this, arguments);
          };
        }""",
    ),
    "nano-setTimeout-booster": (
        ["nano-stb.js", "nano-setTimeout-booster.js", "nano-stb"],
        3,
        r"""(needle, delay, boost) => {
          needle = _arg(needle); delay = _arg(delay); boost = _arg(boost);
          const re = _toRe(needle);
          const dVal = delay && delay !== '*' ? parseInt(delay, 10) : NaN;
          const mult = Math.max(0.02, Math.min(50, parseFloat(boost) || 0.05));
          const orig = window.setTimeout;
          window.setTimeout = function(fn, ms) {
            const s = typeof fn === 'function' ? Function.prototype.toString.call(fn) : String(fn);
            if ((!re || re.test(s)) && (Number.isNaN(dVal) || Number(ms) === dVal)) {
              const args = Array.from(arguments);
              args[1] = Math.max(1, Math.round((Number(ms) || 10) * mult));
              return orig.apply(this, args);
            }
            return orig.apply(this, arguments);
          };
        }""",
    ),
    "no-fetch-if": (
        ["no-fetch-if.js", "prevent-fetch.js"],
        2,
        r"""(propsToMatch, respBody) => {
          propsToMatch = _arg(propsToMatch); respBody = _arg(respBody);
          const re = _toRe(propsToMatch);
          const orig = window.fetch;
          window.fetch = function(input) {
            const url = typeof input === 'string' ? input : (input && input.url) || '';
            if (!re || re.test(url)) {
              const body = respBody === 'emptyObj' ? '{}' : (respBody === 'emptyArr' ? '[]' : '');
              return Promise.resolve(new Response(body, { status: 200 }));
            }
            return orig.apply(this, arguments);
          };
        }""",
    ),
    "no-xhr-if": (
        ["no-xhr-if.js", "prevent-xhr.js"],
        2,
        r"""(propsToMatch) => {
          propsToMatch = _arg(propsToMatch);
          const re = _toRe(propsToMatch);
          const origOpen = XMLHttpRequest.prototype.open;
          const origSend = XMLHttpRequest.prototype.send;
          XMLHttpRequest.prototype.open = function(m, url) {
            this.__quteUboBlock = !re || re.test(String(url || ''));
            return origOpen.apply(this, arguments);
          };
          XMLHttpRequest.prototype.send = function() {
            if (this.__quteUboBlock) {
              Object.defineProperties(this, {
                readyState: { value: 4 },
                status: { value: 200 },
                response: { value: '' },
                responseText: { value: '' },
              });
              this.dispatchEvent(new Event('readystatechange'));
              this.dispatchEvent(new Event('load'));
              this.dispatchEvent(new Event('loadend'));
              return;
            }
            return origSend.apply(this, arguments);
          };
        }""",
    ),
    "no-window-open-if": (
        ["nowoif.js", "no-window-open-if.js", "window.open-defuser.js", "nowoif"],
        3,
        r"""(pattern, delay) => {
          pattern = _arg(pattern); delay = _arg(delay);
          const neg = pattern.startsWith('!');
          const re = _toRe(neg ? pattern.slice(1) : pattern);
          const orig = window.open;
          const decoy = () => new Proxy(window, {
            get(target, prop) {
              if (prop === 'closed') return false;
              const v = Reflect.get(target, prop);
              return typeof v === 'function' ? _noop : v;
            },
            set() { return true; },
          });
          window.open = function() {
            const haystack = Array.from(arguments).join(' ');
            if (!re || (re.test(haystack) !== neg)) {
              return delay ? decoy() : null;
            }
            return orig.apply(this, arguments);
          };
        }""",
    ),
    "trusted-replace-node-text": (
        ["trusted-replace-node-text.js", "replace-node-text.js", "rpnt.js"],
        4,
        r"""(nodeName, pattern, replacement, extra) => {
          nodeName = _arg(nodeName); pattern = _arg(pattern);
          replacement = _arg(replacement); extra = _arg(extra);
          if (!nodeName || !pattern) return;
          // AdGuard 4-arg form: (nodeName, condition, search, replace)
          let condRe = null;
          let searchRe = null;
          let repl = replacement;
          if (extra) {
            condRe = _toRe(pattern);
            searchRe = _toRe(replacement, 'g');
            repl = extra;
          } else {
            searchRe = _toRe(pattern, 'g');
          }
          if (!searchRe) return;
          const tagRe = _toRe(nodeName, 'i');
          const patchNode = (node) => {
            if (!node || !node.nodeName || (tagRe && !tagRe.test(node.nodeName))) return;
            const txt = node.textContent;
            if (!txt) return;
            if (condRe && !condRe.test(txt)) return;
            const next = txt.replace(searchRe, repl);
            if (next !== txt) node.textContent = next;
          };
          const obs = new MutationObserver((muts) => {
            for (let i = 0; i < muts.length; i++) {
              const added = muts[i].addedNodes;
              for (let j = 0; j < added.length; j++) patchNode(added[j]);
            }
          });
          obs.observe(document, { childList: true, subtree: true });
          document.addEventListener('DOMContentLoaded', () => obs.disconnect(), { once: true });
        }""",
    ),
    "addEventListener-defuser": (
        ["aeld.js", "addEventListener-defuser.js", "prevent-addEventListener.js", "aeld"],
        2,
        r"""(typePat, fnPat) => {
          typePat = _arg(typePat); fnPat = _arg(fnPat);
          const reType = _toRe(typePat);
          const reFn = _toRe(fnPat);
          const orig = EventTarget.prototype.addEventListener;
          EventTarget.prototype.addEventListener = function(type, listener) {
            const tOk = !reType || reType.test(String(type || ''));
            let fOk = !reFn;
            if (!fOk && listener) {
              const s = typeof listener === 'function'
                ? Function.prototype.toString.call(listener)
                : String(listener);
              fOk = reFn.test(s);
            }
            if (tOk && fOk) return;
            return orig.apply(this, arguments);
          };
        }""",
    ),
    "remove-attr": (
        ["ra.js", "remove-attr.js", "ra"],
        3,
        r"""(attrs, selector) => {
          attrs = _arg(attrs); selector = _arg(selector);
          if (!attrs) return;
          const list = attrs.split(/\s*\|\s*/).filter(Boolean);
          const sel = selector || list.map((a) => '[' + a + ']').join(',');
          const run = () => {
            try {
              const els = document.querySelectorAll(sel);
              for (let i = 0; i < els.length; i++) {
                for (let j = 0; j < list.length; j++) els[i].removeAttribute(list[j]);
              }
            } catch (_) {}
          };
          if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', run, { once: true });
          else run();
        }""",
    ),
    "remove-class": (
        ["rc.js", "remove-class.js", "rc"],
        3,
        r"""(classes, selector) => {
          classes = _arg(classes); selector = _arg(selector);
          if (!classes) return;
          const list = classes.split(/\s*\|\s*/).filter(Boolean);
          const sel = selector || list.map((c) => '.' + CSS.escape(c)).join(',');
          const run = () => {
            try {
              const els = document.querySelectorAll(sel);
              for (let i = 0; i < els.length; i++) els[i].classList.remove(...list);
            } catch (_) {}
          };
          if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', run, { once: true });
          else run();
        }""",
    ),
    "set-attr": (
        ["set-attr.js"],
        3,
        r"""(selector, attr, val) => {
          selector = _arg(selector); attr = _arg(attr); val = _arg(val);
          if (!selector || !attr) return;
          const run = () => {
            try {
              const els = document.querySelectorAll(selector);
              for (let i = 0; i < els.length; i++) els[i].setAttribute(attr, val);
            } catch (_) {}
          };
          if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', run, { once: true });
          else run();
        }""",
    ),
    "set-local-storage-item": (
        ["set-local-storage-item.js"],
        2,
        r"""(key, val) => {
          key = _arg(key); val = _arg(val);
          if (!key) return;
          try {
            if (val === '$remove$') localStorage.removeItem(key);
            else localStorage.setItem(key, val);
          } catch (_) {}
        }""",
    ),
    "set-session-storage-item": (
        ["set-session-storage-item.js"],
        2,
        r"""(key, val) => {
          key = _arg(key); val = _arg(val);
          if (!key) return;
          try {
            if (val === '$remove$') sessionStorage.removeItem(key);
            else sessionStorage.setItem(key, val);
          } catch (_) {}
        }""",
    ),
    "set-cookie": (
        ["set-cookie.js"],
        3,
        r"""(name, val, path) => {
          name = _arg(name); val = _arg(val); path = _arg(path) || '/';
          if (!name) return;
          try { document.cookie = `${name}=${val}; path=${path}; SameSite=Lax`; } catch (_) {}
        }""",
    ),
    "nowebrtc": (
        ["nowebrtc.js"],
        0,
        r"""() => {
          const dummy = function() {};
          dummy.prototype = { close: _noop, createDataChannel: _noop, createOffer: _noopPromise, setRemoteDescription: _noopPromise };
          for (const k of ['RTCPeerConnection', 'webkitRTCPeerConnection', 'mozRTCPeerConnection']) {
            try { Object.defineProperty(window, k, { value: dummy, configurable: true }); } catch (_) {}
          }
        }""",
    ),
    "noeval-if": (
        ["noeval-if.js", "noeval.js", "noeval-silent.js"],
        1,
        r"""(needle) => {
          needle = _arg(needle);
          const re = _toRe(needle);
          const orig = window.eval;
          window.eval = function(code) {
            if (!re || re.test(String(code))) return undefined;
            return orig.call(window, code);
          };
        }""",
    ),
    "nobab": (
        ["nobab.js", "bab-defuser.js"],
        0,
        r"""() => {
          const orig = window.setTimeout;
          window.setTimeout = function(fn, ms) {
            if (typeof fn === 'function' && /babasbm|blockadblock/i.test(fn.toString())) return 0;
            return orig.apply(this, arguments);
          };
        }""",
    ),
    "nofab": (
        ["nofab.js", "fuckadblock.js-3.2.0"],
        0,
        r"""() => {
          const Fab = function() {};
          Fab.prototype = {
            check: _noop, clearEvent: _noop, emitEvent: () => Fab.prototype,
            on: function(detected, fn) { if (!detected && typeof fn === 'function') fn(); return this; },
            onDetected: function() { return this; },
            onNotDetected: function(fn) { if (typeof fn === 'function') fn(); return this; },
            setOption: function() { return this; },
          };
          const inst = new Fab();
          for (const k of ['fuckAdBlock', 'blockAdBlock', 'sniffAdBlock']) {
            try { Object.defineProperty(window, k, { get: () => inst, set: _noop, configurable: true }); } catch (_) {}
          }
        }""",
    ),
    "popads-dummy": (
        ["popads-dummy.js"],
        0,
        r"""() => {
          for (const k of ['PopAds', 'popns']) {
            try { Object.defineProperty(window, k, { value: {}, configurable: true }); } catch (_) {}
          }
        }""",
    ),
    "overlay-buster": (
        ["overlay-buster.js"],
        0,
        r"""() => {
          if (window !== window.top) return;
          const orig = EventTarget.prototype.addEventListener;
          EventTarget.prototype.addEventListener = function(t) {
            if (t === 'mousedown' || t === 'click') return orig.apply(this, arguments);
            return orig.apply(this, arguments);
          };
        }""",
    ),
    "alert-buster": (
        ["alert-buster.js"],
        0,
        r"""() => { window.alert = _noop; }""",
    ),
    "window-close-if": (
        ["window-close-if.js"],
        1,
        r"""(pat) => {
          pat = _arg(pat);
          const re = _toRe(pat);
          if (!re || re.test(window.location.href)) window.close();
        }""",
    ),
    "href-sanitizer": (
        ["href-sanitizer.js"],
        2,
        r"""(selector, source) => {
          selector = _arg(selector); source = _arg(source) || 'text';
          if (!selector) return;
          const run = () => {
            try {
              for (const a of document.querySelectorAll(selector)) {
                let target = '';
                if (source === 'text') target = (a.textContent || '').trim();
                else if (source.startsWith('?')) {
                  try { target = new URL(a.href).searchParams.get(source.slice(1)) || ''; } catch (_) {}
                } else if (source.startsWith('[') && source.endsWith(']')) {
                  target = a.getAttribute(source.slice(1, -1)) || '';
                }
                if (/^https?:\/\//i.test(target)) a.href = target;
              }
            } catch (_) {}
          };
          if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', run, { once: true });
          else run();
        }""",
    ),
    "xml-prune": (
        ["xml-prune.js"],
        3,
        r"""(selector, selectorCheck, urlPat) => {
          selector = _arg(selector); selectorCheck = _arg(selectorCheck); urlPat = _arg(urlPat);
          if (!selector) return;
          const reUrl = _toRe(urlPat);
          const pruneXml = (text) => {
            try {
              const doc = new DOMParser().parseFromString(text, 'text/xml');
              if (selectorCheck && !doc.querySelector(selectorCheck)) return text;
              const nodes = doc.querySelectorAll(selector);
              if (!nodes.length) return text;
              nodes.forEach((n) => n.remove());
              return new XMLSerializer().serializeToString(doc);
            } catch (_) { return text; }
          };
          const origFetch = window.fetch;
          window.fetch = function(input) {
            const url = typeof input === 'string' ? input : (input && input.url) || '';
            const p = origFetch.apply(this, arguments);
            if (reUrl && !reUrl.test(url)) return p;
            return p.then((resp) => {
              const origText = resp.text.bind(resp);
              resp.text = () => origText().then(pruneXml);
              return resp;
            });
          };
        }""",
    ),
}

# ---------------------------------------------------------------------------
# $redirect= surrogate resources: (name, mime, bytes, aliases)
# ---------------------------------------------------------------------------

_GIF_1X1 = base64.b64decode(
    "R0lGODlhAQABAAAAACH5BAEKAAEALAAAAAABAAEAAAICTAEAOw=="
)
_PNG_2X2 = base64.b64decode(
    "iVBORw0KGgoAAAANSUhEUgAAAAIAAAACCAYAAABytg0kAAAAC0lEQVQI12NgwAcAABQAAe9/0uUAAAAASUVORK5CYII="
)

REDIRECT_RESOURCES: list[tuple[str, str, bytes, list[str]]] = [
    ("noopjs", "application/javascript", b"(()=>{})();", ["noop.js", "empty.js"]),
    ("noopcss", "text/css", b"", ["noop.css"]),
    ("nooptext", "text/plain", b"", ["noop.txt", "empty"]),
    ("noophtml", "text/html", b"<!DOCTYPE html><html><head></head><body></body></html>", ["noop.html", "noopframe"]),
    ("1x1.gif", "image/gif", _GIF_1X1, ["1x1-transparent.gif"]),
    ("2x2.png", "image/png", _PNG_2X2, ["2x2-transparent.png", "3x2.png", "3x2-transparent.png", "32x32.png", "32x32-transparent.png"]),
    (
        "google-analytics_analytics.js",
        "application/javascript",
        (
            b"(()=>{const n=()=>{};const ga=function(){const a=arguments;"
            b"const l=a[a.length-1];if(l&&typeof l==='object'&&typeof l.hitCallback==='function')"
            b"{try{l.hitCallback();}catch(_){}}};ga.create=()=>({get:n,set:n,send:n});"
            b"ga.getByName=()=>null;ga.getAll=()=>[];ga.remove=n;ga.loaded=true;"
            b"window.ga=ga;const dl=window.dataLayer;if(Array.isArray(dl)){"
            b"const p=dl.push.bind(dl);dl.push=function(o){if(o&&typeof o.eventCallback==='function')"
            b"{try{setTimeout(o.eventCallback,1);}catch(_){}}return p(o);};}})();"
        ),
        ["google-analytics.com/analytics.js", "analytics.js"],
    ),
    (
        "google-analytics_ga.js",
        "application/javascript",
        b"(()=>{const n=()=>{};window._gat={_getTracker:()=>({_trackPageview:n,_trackEvent:n,_setAccount:n}),_createTracker:()=>({_trackPageview:n})};window._gaq={push:n};})();",
        ["google-analytics.com/ga.js", "ga.js"],
    ),
    (
        "googletagmanager_gtm.js",
        "application/javascript",
        (
            b"(()=>{const n=()=>{};window.ga=window.ga||n;const dl=window.dataLayer;"
            b"if(Array.isArray(dl)){for(const o of dl){if(o&&typeof o.eventCallback==='function')"
            b"{try{setTimeout(o.eventCallback,1);}catch(_){}}}const p=dl.push.bind(dl);"
            b"dl.push=function(o){if(o&&typeof o.eventCallback==='function')"
            b"{try{setTimeout(o.eventCallback,1);}catch(_){}}return p(o);};}})();"
        ),
        ["googletagmanager.com/gtm.js", "gtm.js"],
    ),
    (
        "googlesyndication_adsbygoogle.js",
        "application/javascript",
        b"(()=>{window.adsbygoogle=window.adsbygoogle||{loaded:true,push:()=>{}};})();",
        ["googlesyndication.com/adsbygoogle.js", "adsbygoogle.js"],
    ),
    (
        "googletagservices_gpt.js",
        "application/javascript",
        (
            b"(()=>{const n=()=>{};const slot={addService:()=>slot,clearTargeting:()=>slot,"
            b"defineSizeMapping:()=>slot,set:()=>slot,setCategoryExclusion:()=>slot,"
            b"setClickUrl:()=>slot,setCollapseEmptyDiv:()=>slot,setTargeting:()=>slot};"
            b"const ps={addEventListener:()=>ps,clear:n,clearCategoryExclusions:()=>ps,"
            b"clearTagForChildDirectedTreatment:()=>ps,collapseEmptyDivs:n,disableInitialLoad:n,"
            b"enableAsyncRendering:n,enableSingleRequest:n,enableSyncRendering:n,enableVideoAds:n,"
            b"get:n,getAttributeKeys:()=>[],getTargeting:()=>[],getTargetingKeys:()=>[],"
            b"refresh:n,set:()=>ps,setCategoryExclusion:()=>ps,setCentering:n,"
            b"setCookieOptions:()=>ps,setForceSafeFrame:()=>ps,setLocation:()=>ps,"
            b"setPublisherProvidedId:()=>ps,setSafeFrameConfig:()=>ps,setTagForChildDirectedTreatment:()=>ps,"
            b"setTargeting:()=>ps,setVideoContent:()=>ps,updateCorrelator:n};"
            b"const gt=window.googletag||{};gt.apiReady=true;gt.cmd=gt.cmd||[];"
            b"gt.cmd.push=(f)=>{try{f();}catch(_){}};gt.defineOutOfPageSlot=()=>slot;"
            b"gt.defineSlot=()=>slot;gt.destroySlots=n;gt.disablePublisherConsole=n;"
            b"gt.display=n;gt.enableServices=n;gt.getVersion=()=>'';gt.pubads=()=>ps;"
            b"gt.pubadsReady=true;gt.setAdIframeTitle=n;gt.sizeMapping=()=>({addSize:function(){return this;},build:()=>[]});"
            b"window.googletag=gt;})();"
        ),
        ["googletagservices.com/gpt.js", "gpt.js"],
    ),
    (
        "amazon_apstag.js",
        "application/javascript",
        b"(()=>{const n=()=>{};window.apstag={fetchBids:(a,cb)=>{if(typeof cb==='function')cb([]);},init:n,setDisplayBids:n,targetingKeys:()=>[]};})();",
        ["apstag.js"],
    ),
    (
        "scorecardresearch_beacon.js",
        "application/javascript",
        b"(()=>{window._comscore=window._comscore||[];window.COMSCORE={purge:()=>{},beacon:()=>{}};})();",
        ["scorecardresearch.com/beacon.js"],
    ),
    (
        "popads.js",
        "application/javascript",
        b"(()=>{window.PopAds={};window.popns={};})();",
        ["popads.net/pop.js"],
    ),
]

_USED_RE = re.compile(r'__quteUboS\("([^"]+)"')

# Map AdGuard / short uBO scriptlet names -> canonical SCRIPTLETS key
SCRIPTLET_NAME_MAP: dict[str, str] = {}
for _canon, (_aliases, _argc, _body) in SCRIPTLETS.items():
    SCRIPTLET_NAME_MAP[_canon] = _canon
    SCRIPTLET_NAME_MAP[f"{_canon}.js"] = _canon
    for _a in _aliases:
        SCRIPTLET_NAME_MAP[_a] = _canon
        if _a.endswith(".js"):
            SCRIPTLET_NAME_MAP[_a[:-3]] = _canon

SCRIPTLET_NAME_MAP.update(
    {
        "prevent-setTimeout": "no-setTimeout-if",
        "prevent-setInterval": "no-setInterval-if",
        "prevent-window-open": "no-window-open-if",
        "prevent-addEventListener": "addEventListener-defuser",
        "prevent-fetch": "no-fetch-if",
        "prevent-xhr": "no-xhr-if",
        "prevent-bab": "nobab",
        "prevent-fab-3.2.0": "nofab",
        "prevent-eval-if": "noeval-if",
        "abort-current-inline-script": "abort-current-script",
        "acis": "abort-current-script",
    }
)


def resolve_scriptlet_name(name: str) -> str | None:
    """Resolve a uBO or AdGuard scriptlet name to our canonical key."""
    n = name.strip()
    if n.startswith("ubo-"):
        n = n[4:]
    return SCRIPTLET_NAME_MAP.get(n) or SCRIPTLET_NAME_MAP.get(n.removesuffix(".js"))


def format_scriptlet_calls(calls: Iterable[tuple[str, list[str]]]) -> str:
    """Format ``[(canonical_name, [arg1, arg2, ...]), ...]`` into dispatcher calls."""
    lines: list[str] = []
    for name, args in calls:
        if name not in SCRIPTLETS:
            continue
        escaped = ", ".join(
            '"' + a.replace("\\", "\\\\").replace('"', '\\"').replace("\n", "\\n") + '"'
            for a in args
        )
        if escaped:
            lines.append(f'try {{ __quteUboS("{name}", {escaped}); }} catch (e) {{}}')
        else:
            lines.append(f'try {{ __quteUboS("{name}"); }} catch (e) {{}}')
    return "\n".join(lines)


def register_resources(engine) -> int:
    """Register all scriptlet dispatchers and redirect surrogates on ``engine``.

    Returns the number of resources registered.
    """
    count = 0
    for name, (aliases, argc, _body) in SCRIPTLETS.items():
        args = ", ".join(f'"{{{{{i}}}}}"' for i in range(1, argc + 1))
        stub = f'__quteUboS("{name}"{", " + args if args else ""});'
        b64 = base64.b64encode(stub.encode("utf-8")).decode("ascii")
        # Ensure primary name has .js (adblock-rust looks up `<name>.js`)
        primary = name if name.endswith(".js") else f"{name}.js"
        all_aliases = [a for a in aliases if a != primary]
        if name != primary and name not in all_aliases:
            all_aliases.append(name)
        try:
            engine.add_resource(primary, "application/javascript", b64, aliases=all_aliases)
            count += 1
        except Exception:
            pass

    for name, mime, raw_bytes, aliases in REDIRECT_RESOURCES:
        b64 = base64.b64encode(raw_bytes).decode("ascii")
        try:
            engine.add_resource(name, mime, b64, aliases=aliases)
            count += 1
        except Exception:
            pass

    return count


def compile_scriptlet_bundle(raw_injected_script: str) -> str:
    """Wrap adblock-rust's emitted stub calls with ONLY the needed scriptlets.

    Returns an empty string if no scriptlets fired for this URL.
    """
    if not raw_injected_script or "__quteUboS(" not in raw_injected_script:
        return ""
    used: list[str] = []
    seen: set[str] = set()
    for name in _USED_RE.findall(raw_injected_script):
        if name not in seen and name in SCRIPTLETS:
            seen.add(name)
            used.append(name)
    if not used:
        return ""

    fns = ",\n".join(f'"{name}": {SCRIPTLETS[name][2]}' for name in used)
    return (
        "(function(){\n"
        "'use strict';\n"
        "if (window.__quteUboRan) return;\n"
        "window.__quteUboRan = true;\n"
        f"{_HELPERS_JS}\n"
        f"const _S = {{\n{fns}\n}};\n"
        "const __quteUboS = (n, ...a) => { try { const f = _S[n]; if (f) f(...a); } catch (_) {} };\n"
        f"{raw_injected_script}\n"
        "})();\n"
    )


def used_scriptlet_names(raw_injected_script: str) -> list[str]:
    """Return deduplicated list of scriptlet names active in ``raw_injected_script``."""
    if not raw_injected_script:
        return []
    seen: set[str] = set()
    out: list[str] = []
    for name in _USED_RE.findall(raw_injected_script):
        if name not in seen:
            seen.add(name)
            out.append(name)
    return out
