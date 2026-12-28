/* qute-darkreader: fast pywal-native website themer runtime.
 *
 * Runs in QtWebEngine ApplicationWorld at DocumentCreation (zero white flash,
 * CSP-immune via Constructable StyleSheets / adoptedStyleSheets).
 *
 * - Same-origin stylesheets: single-pass CSSOM -> palette CSS variable overrides
 * - Cross-origin stylesheets: cached async compilation via shared QWebChannel hub
 * - Live wallpaper switches: O(1) `:root` CSS variable swap (<1 ms, zero re-parse)
 * - Clean instant disable / mode switch without page reload
 */
(function(INIT) {
  'use strict';

  const PROTO = location.protocol;
  if (PROTO !== 'http:' && PROTO !== 'https:' && PROTO !== 'file:') return;

  if (window.__quteDrState) {
    if (window.__quteDrApplyConfig) window.__quteDrApplyConfig(INIT);
    return;
  }

  // -------------------------------------------------------------------------
  // 1. Named CSS colours -> [r, g, b] (0..1)
  // -------------------------------------------------------------------------
  const NAMED_HEX = {
    aliceblue:'f0f8ff',antiquewhite:'faebd7',aqua:'00ffff',aquamarine:'7fffd4',
    azure:'f0ffff',beige:'f5f5dc',bisque:'ffe4c4',black:'000000',
    blanchedalmond:'ffebcd',blue:'0000ff',blueviolet:'8a2be2',brown:'a52a2a',
    burlywood:'deb887',cadetblue:'5f9ea0',chartreuse:'7fff00',chocolate:'d2691e',
    coral:'ff7f50',cornflowerblue:'6495ed',cornsilk:'fff8dc',crimson:'dc143c',
    cyan:'00ffff',darkblue:'00008b',darkcyan:'008b8b',darkgoldenrod:'b8860b',
    darkgray:'a9a9a9',darkgreen:'006400',darkgrey:'a9a9a9',darkkhaki:'bdb76b',
    darkmagenta:'8b008b',darkolivegreen:'556b2f',darkorange:'ff8c00',
    darkorchid:'9932cc',darkred:'8b0000',darksalmon:'e9967a',darkseagreen:'8fbc8f',
    darkslateblue:'483d8b',darkslategray:'2f4f4f',darkslategrey:'2f4f4f',
    darkturquoise:'00ced1',darkviolet:'9400d3',deeppink:'ff1493',deepskyblue:'00bfff',
    dimgray:'696969',dimgrey:'696969',dodgerblue:'1e90ff',firebrick:'b22222',
    floralwhite:'fffaf0',forestgreen:'228b22',fuchsia:'ff00ff',gainsboro:'dcdcdc',
    ghostwhite:'f8f8ff',gold:'ffd700',goldenrod:'daa520',gray:'808080',
    green:'008000',greenyellow:'adff2f',grey:'808080',honeydew:'f0fff0',
    hotpink:'ff69b4',indianred:'cd5c5c',indigo:'4b0082',ivory:'fffff0',
    khaki:'f0e68c',lavender:'e6e6fa',lavenderblush:'fff0f5',lawngreen:'7cfc00',
    lemonchiffon:'fffacd',lightblue:'add8e6',lightcoral:'f08080',lightcyan:'e0ffff',
    lightgoldenrodyellow:'fafad2',lightgray:'d3d3d3',lightgreen:'90ee90',
    lightgrey:'d3d3d3',lightpink:'ffb6c1',lightsalmon:'ffa07a',
    lightseagreen:'20b2aa',lightskyblue:'87cefa',lightslategray:'778899',
    lightslategrey:'778899',lightsteelblue:'b0c4de',lightyellow:'ffffe0',
    lime:'00ff00',limegreen:'32cd32',linen:'faf0e6',magenta:'ff00ff',
    maroon:'800000',mediumaquamarine:'66cdaa',mediumblue:'0000cd',
    mediumorchid:'ba55d3',mediumpurple:'9370db',mediumseagreen:'3cb371',
    mediumslateblue:'7b68ee',mediumspringgreen:'00fa9a',mediumturquoise:'48d1cc',
    mediumvioletred:'c71585',midnightblue:'191970',mintcream:'f5fffa',
    mistyrose:'ffe4e1',moccasin:'ffe4b5',navajowhite:'ffdead',navy:'000080',
    oldlace:'fdf5e6',olive:'808000',olivedrab:'6b8e23',orange:'ffa500',
    orangered:'ff4500',orchid:'da70d6',palegoldenrod:'eee8aa',palegreen:'98fb98',
    paleturquoise:'afeeee',palevioletred:'db7093',papayawhip:'ffefd5',
    peachpuff:'ffdab9',peru:'cd853f',pink:'ffc0cb',plum:'dda0dd',
    powderblue:'b0e0e6',purple:'800080',rebeccapurple:'663399',red:'ff0000',
    rosybrown:'bc8f8f',royalblue:'4169e1',saddlebrown:'8b4513',salmon:'fa8072',
    sandybrown:'f4a460',seagreen:'2e8b57',seashell:'fff5ee',sienna:'a0522d',
    silver:'c0c0c0',skyblue:'87ceeb',slateblue:'6a5acd',slategray:'708090',
    slategrey:'708090',snow:'fffafa',springgreen:'00ff7f',steelblue:'4682b4',
    tan:'d2b48c',teal:'008080',thistle:'d8bfd8',tomato:'ff6347',
    turquoise:'40e0d0',violet:'ee82ee',wheat:'f5deb3',white:'ffffff',
    whitesmoke:'f5f5f5',yellow:'ffff00',yellowgreen:'9acd32',
  };

  const NAMED_ALT = Object.keys(NAMED_HEX).sort((a, b) => b.length - a.length).join('|');
  const COLOR_TOKEN_RE = new RegExp(
    '(?:url\\(\\s*(?:"[^"]*"|\'[^\']*\'|[^)]*)\\s*\\))' +
    '|(?:#(?:[0-9a-f]{8}|[0-9a-f]{6}|[0-9a-f]{4}|[0-9a-f]{3})\\b)' +
    '|(?:(?:rgba?|hsla?|oklch|oklab)\\(\\s*(?:[^()]|\\([^()]*\\)){1,140}\\))' +
    '|(?:var\\(\\s*(--[a-z0-9_-]+)(?:\\s*,\\s*([^()]+))?\\s*\\))' +
    '|(?<![a-z0-9_-])(' + NAMED_ALT + ')(?![a-z0-9_-])',
    'gi'
  );
  const PURE_COLOR_RE = new RegExp(
    '^\\s*(?:#(?:[0-9a-f]{8}|[0-9a-f]{6}|[0-9a-f]{4}|[0-9a-f]{3})' +
    '|(?:rgba?|hsla?|oklch|oklab)\\(\\s*(?:[^()]|\\([^()]*\\)){1,140}\\)' +
    '|' + NAMED_ALT + ')\\s*$',
    'i'
  );

  const BG_PROPS = new Set(['background', 'background-color', 'background-image']);
  const FG_PROPS = new Set([
    'color', 'text-decoration-color', 'caret-color',
    'fill', 'stroke', 'stop-color', 'flood-color',
  ]);
  const BORDER_PROPS = new Set([
    'border', 'border-color', 'border-top', 'border-right', 'border-bottom', 'border-left',
    'border-top-color', 'border-right-color', 'border-bottom-color', 'border-left-color',
    'border-block', 'border-block-start', 'border-block-end', 'border-block-color',
    'border-inline', 'border-inline-start', 'border-inline-end', 'border-inline-color',
    'outline', 'outline-color', 'column-rule', 'column-rule-color',
  ]);
  const SHADOW_PROPS = new Set(['box-shadow', 'text-shadow']);
  const ACCENT_PROPS = new Set(['accent-color', 'scrollbar-color']);

  const VAR_SHADOW_RE = /(?:^|-)shadow(?:$|[-0-9])/i;
  const VAR_STATIC_OVERLAY_RE = /(?:^|-)(?:static-overlay|overlay-(?:text|fg|bg|background|icon|button|tonal|scrim)|media-overlay|video-overlay)(?:$|[-0-9])/i;
  const VAR_ON_SURFACE_RE = /(?:^|-)on-(?:bg|bkg|background|surface|primary|secondary|accent|card|error|warning|success|info|emphasis|dark|light|container|canvas|panel|btn|button)(?:$|[-0-9])/i;
  const VAR_BG_RE = /(?:^|-)(?:bg|bkg|background|surface|canvas|backdrop|ground|paper|well|gutter|elevated|raised|sunken)(?:$|[-0-9])/i;
  const VAR_BORDER_RE = /(?:^|-)(?:border|divider|outline|separator|stroke|rule|ring|hairline)(?:$|[-0-9])/i;
  const VAR_FG_RE = /(?:^|-)(?:text|txt|fg|foreground|font|ink|icon|glyph|label|title|heading|caption|placeholder|caret|link|visited|content|a)(?:$|[-0-9])/i;
  const CAMEL_RE = /([a-z0-9])([A-Z])/g;
  const VAR_ALIAS_RE = /^\s*var\(\s*(--[a-z0-9_-]+)(?:\s*,\s*([^()]+))?\s*\)\s*$/i;
  const TRIPLET_RE = /^\s*(-?\d+(?:\.\d+)?(?:deg|rad|turn|%)?)[,\s]+(-?\d+(?:\.\d+)?%?)[,\s]+(-?\d+(?:\.\d+)?%?)\s*$/i;
  const INNER_VAR_RE = /var\(\s*(--[a-z0-9_-]+)(?:\s*,\s*([^()]+))?\s*\)/gi;
  const LIGHT_DARK_RE = /light-dark\(\s*([^,()]+(?:\([^()]*\)[^,()]*)?)\s*,\s*([^()]+(?:\([^()]*\)[^()]*)?)\s*\)/gi;
  const THIN_SIZE_RE = /^\s*([0-6](?:\.\d+)?)px\s*$/i;
  // Video-player overlay chrome sits on top of raw video frames (never page
  // background); keep its native dark frosted pills, white icons, and drop
  // shadows untouched in both dark and light mode.
  const VIDEO_CHROME_RE = /(?:\.ytp-|\.html5-video-player|\.vjs-|\.plyr__controls|\.jw-controlbar|\.shaka-controls)/i;
  const FILLED_BTN_SEL_RE = /(?:(?:button|btn|cta|submit|subscribe)[^,{]*?(?:filled|primary|solid|inverted)|(?:filled|primary|solid|inverted)[^,{]*?(?:button|btn|cta|submit|subscribe))/i;
  const NON_FILLED_BTN_RE = /(?:outline|ghost|tonal|subtle|secondary|text|link|icon|disabled|overlay|transparent)/i;
  const TRANSPARENT_BG_VAL_RE = /^\s*(?:transparent|none|rgba\(\s*\d+\s*,\s*\d+\s*,\s*\d+\s*,\s*0(?:\.0+)?\s*\)|rgb\(\s*\d+\s+\d+\s+\d+\s*\/\s*0(?:\.0+)?%?\s*\))\s*$/i;

  // -------------------------------------------------------------------------
  // 2. OKLab / OKLCH colour math (matches palette.py & css_engine.py)
  // -------------------------------------------------------------------------
  function srgbToLin(c) {
    return c <= 0.04045 ? c / 12.92 : Math.pow((c + 0.055) / 1.055, 2.4);
  }

  function rgbToOklch(r, g, b) {
    const lr = srgbToLin(r), lg = srgbToLin(g), lb = srgbToLin(b);
    const l_ = Math.cbrt(0.4122214708 * lr + 0.5363325363 * lg + 0.0514459929 * lb);
    const m_ = Math.cbrt(0.2119034982 * lr + 0.6806995451 * lg + 0.1073969566 * lb);
    const s_ = Math.cbrt(0.0883024619 * lr + 0.2817188376 * lg + 0.6299787005 * lb);
    const L = 0.2104542553 * l_ + 0.7936177850 * m_ - 0.0040720468 * s_;
    const a = 1.9779984951 * l_ - 2.4285922050 * m_ + 0.4505937099 * s_;
    const b_ = 0.0259040371 * l_ + 0.7827717662 * m_ - 0.8086757660 * s_;
    const C = Math.hypot(a, b_);
    const H = (Math.atan2(b_, a) * (180 / Math.PI) + 360) % 360;
    return [L, C, H];
  }

  function parseAlpha(tok) {
    const t = tok.trim();
    if (t.toLowerCase().startsWith('var(')) {
      const comma = t.indexOf(',');
      if (comma >= 0) {
        const fb = t.slice(comma + 1).replace(/\)\s*$/, '').trim();
        const v = fb.endsWith('%') ? parseFloat(fb) / 100 : parseFloat(fb);
        if (Number.isFinite(v)) return Math.max(0, Math.min(1, v));
      }
      return 1;
    }
    const v = t.endsWith('%') ? parseFloat(t) / 100 : parseFloat(t);
    return Number.isFinite(v) ? Math.max(0, Math.min(1, v)) : 1;
  }

  function parseAngle(tok) {
    const t = tok.trim().toLowerCase();
    let v = parseFloat(t);
    if (!Number.isFinite(v)) return 0;
    if (t.endsWith('rad')) v *= 180 / Math.PI;
    else if (t.endsWith('grad')) v *= 0.9;
    else if (t.endsWith('turn')) v *= 360;
    return ((v % 360) + 360) % 360;
  }

  function hslToRgb(h, s, l) {
    const c = (1 - Math.abs(2 * l - 1)) * s;
    const x = c * (1 - Math.abs(((h / 60) % 2) - 1));
    const m = l - c / 2;
    let r = 0, g = 0, b = 0;
    if (h < 60) { r = c; g = x; }
    else if (h < 120) { r = x; g = c; }
    else if (h < 180) { g = c; b = x; }
    else if (h < 240) { g = x; b = c; }
    else if (h < 300) { r = x; b = c; }
    else { r = c; b = x; }
    return [r + m, g + m, b + m];
  }

  function parseColorOklch(raw) {
    const s = raw.trim().toLowerCase();
    if (!s) return null;
    const named = NAMED_HEX[s];
    if (named) {
      const r = parseInt(named.slice(0, 2), 16) / 255;
      const g = parseInt(named.slice(2, 4), 16) / 255;
      const b = parseInt(named.slice(4, 6), 16) / 255;
      const [L, C, H] = rgbToOklch(r, g, b);
      return [L, C, H, 1];
    }
    if (s.charCodeAt(0) === 35) { // '#'
      const hx = s.slice(1);
      let r, g, b, a = 1;
      if (hx.length === 3 || hx.length === 4) {
        r = parseInt(hx[0] + hx[0], 16) / 255;
        g = parseInt(hx[1] + hx[1], 16) / 255;
        b = parseInt(hx[2] + hx[2], 16) / 255;
        if (hx.length === 4) a = parseInt(hx[3] + hx[3], 16) / 255;
      } else if (hx.length === 6 || hx.length === 8) {
        r = parseInt(hx.slice(0, 2), 16) / 255;
        g = parseInt(hx.slice(2, 4), 16) / 255;
        b = parseInt(hx.slice(4, 6), 16) / 255;
        if (hx.length === 8) a = parseInt(hx.slice(6, 8), 16) / 255;
      } else {
        return null;
      }
      if (!Number.isFinite(r) || !Number.isFinite(g) || !Number.isFinite(b)) return null;
      const [L, C, H] = rgbToOklch(r, g, b);
      return [L, C, H, a];
    }
    const idx = s.indexOf('(');
    if (idx <= 0 || !s.endsWith(')')) return null;
    const fn = s.slice(0, idx).trim();
    let inner = s.slice(idx + 1, -1).trim();
    if (inner.includes('calc(') || inner.includes('from ')) return null;
    if (STATE.triplets && STATE.triplets.size && inner.includes('var(')) {
      INNER_VAR_RE.lastIndex = 0;
      inner = inner.replace(INNER_VAR_RE, (m, vName) => {
        const t = STATE.triplets.get(vName.toLowerCase());
        return t !== undefined ? t : m;
      });
    }

    let parts, a = 1;
    const slash = inner.indexOf('/');
    if (slash >= 0) {
      const left = inner.slice(0, slash).trim();
      if (left.includes('var(')) return null;
      parts = left.split(/[\s,]+/).filter(Boolean);
      a = parseAlpha(inner.slice(slash + 1));
    } else {
      const vIdx = inner.indexOf('var(');
      if (vIdx >= 0) {
        const left = inner.slice(0, vIdx).replace(/[,\s]+$/, '');
        parts = left.split(/[\s,]+/).filter(Boolean);
        if (parts.length !== 3) return null;
        a = parseAlpha(inner.slice(vIdx));
      } else {
        parts = inner.split(/[\s,]+/).filter(Boolean);
        if (parts.length === 4) a = parseAlpha(parts[3]);
      }
    }
    if (parts.length < 3) return null;

    if (fn === 'rgb' || fn === 'rgba') {
      const ch = [0, 0, 0];
      for (let i = 0; i < 3; i++) {
        const p = parts[i];
        const v = p.endsWith('%') ? parseFloat(p) / 100 : parseFloat(p) / 255;
        if (!Number.isFinite(v)) return null;
        ch[i] = Math.max(0, Math.min(1, v));
      }
      const [L, C, H] = rgbToOklch(ch[0], ch[1], ch[2]);
      return [L, C, H, a];
    }
    if (fn === 'hsl' || fn === 'hsla') {
      const h = parseAngle(parts[0]);
      const sat = Math.max(0, Math.min(1, parseFloat(parts[1]) / 100));
      const lit = Math.max(0, Math.min(1, parseFloat(parts[2]) / 100));
      if (!Number.isFinite(sat) || !Number.isFinite(lit)) return null;
      const [r, g, b] = hslToRgb(h, sat, lit);
      const [L, C, H] = rgbToOklch(r, g, b);
      return [L, C, H, a];
    }
    if (fn === 'oklch') {
      const L = parts[0].endsWith('%') ? parseFloat(parts[0]) / 100 : parseFloat(parts[0]);
      const C = parts[1].endsWith('%') ? parseFloat(parts[1]) * 0.004 : parseFloat(parts[1]);
      const H = parts[2] === 'none' ? 0 : parseAngle(parts[2]);
      if (!Number.isFinite(L) || !Number.isFinite(C)) return null;
      return [Math.max(0, Math.min(1, L)), Math.max(0, C), H, a];
    }
    if (fn === 'oklab') {
      const L = parts[0].endsWith('%') ? parseFloat(parts[0]) / 100 : parseFloat(parts[0]);
      const aa = parts[1].endsWith('%') ? parseFloat(parts[1]) * 0.004 : parseFloat(parts[1]);
      const bb = parts[2].endsWith('%') ? parseFloat(parts[2]) * 0.004 : parseFloat(parts[2]);
      if (!Number.isFinite(L) || !Number.isFinite(aa) || !Number.isFinite(bb)) return null;
      return [Math.max(0, Math.min(1, L)), Math.hypot(aa, bb), (Math.atan2(bb, aa) * 180 / Math.PI + 360) % 360, a];
    }
    return null;
  }

  function withAlpha(expr, a) {
    if (a >= 0.99) return expr;
    const pct = Math.max(1, Math.min(99, Math.round(a * 100)));
    return `color-mix(in srgb, ${expr} ${pct}%, transparent)`;
  }

  function hueBucket(H) {
    if (H >= 340 || H < 42) return 'red';
    if (H < 108) return 'yellow';
    if (H < 175) return 'green';
    if (H < 210) return 'cyan';
    if (H < 285) return 'blue';
    return 'magenta';
  }

  function remapOklch(L, C, H, a, role, riceMode, hasChromBg, nativeLight, thinIndicator) {
    if (a <= 0.005) return null;
    const dark = riceMode === 'dark';
    const neutralCap = (L > 0.88 || L < 0.22) ? 0.018 : 0.042;
    const neutral = C < neutralCap;

    if (role === 'bg') {
      if (neutral) {
        if (a < 0.95) {
          if (L < 0.25) {
            if (!dark) return withAlpha('var(--fq-fg)', a);
            // Keep translucent dark scrims/video pills dark down to 18% alpha;
            // only flip ultra-subtle light-mode hover washes (<18%) to --fq-fg.
            return withAlpha(a >= 0.18 ? 'var(--fq-sunken)' : 'var(--fq-fg)', a);
          }
          if (L > 0.75) {
            if (!dark) return withAlpha('var(--fq-bg)', a);
            return withAlpha(a >= 0.55 ? 'var(--fq-bg)' : 'var(--fq-fg)', a);
          }
          return withAlpha('var(--fq-overlay)', a);
        }
        if (L >= 0.55) {
          if (L >= 0.988) return 'var(--fq-bg)';
          if (L >= 0.95) return dark ? 'var(--fq-raised)' : 'var(--fq-sunken)';
          if (L >= 0.89) return dark ? 'var(--fq-overlay)' : 'var(--fq-raised)';
          return 'var(--fq-border)';
        }
        // Always remap dark surfaces to light surfaces in light mode too so
        // dark-themed sites (YouTube dark, DuckDuckGo dark, GitHub dark) and
        // live dark->light switches convert cleanly to the light palette.
        if (L < 0.13) return dark ? 'var(--fq-sunken)' : 'var(--fq-bg)';
        if (L < 0.215) return 'var(--fq-bg)';
        if (L < 0.30) return dark ? 'var(--fq-raised)' : 'var(--fq-sunken)';
        if (L < 0.42) return dark ? 'var(--fq-overlay)' : 'var(--fq-raised)';
        return 'var(--fq-border)';
      }
      const b = hueBucket(H);
      if (thinIndicator) {
        const im = {
          red: 'var(--fq-error)', yellow: 'var(--fq-warning)',
          green: 'var(--fq-success)', blue: 'var(--fq-accent)',
          cyan: 'var(--fq-info)', magenta: 'var(--fq-second)',
        };
        return withAlpha(im[b], a);
      }
      const tintFloor = dark ? 0.76 : 0.62;
      if (L >= tintFloor || (dark && L <= 0.30)) {
        const tm = {
          red: 'var(--fq-tint-error)', yellow: 'var(--fq-tint-warning)',
          green: 'var(--fq-tint-success)', blue: 'var(--fq-tint-accent)',
          cyan: 'var(--fq-tint-info)', magenta: 'var(--fq-tint-accent)',
        };
        return withAlpha(tm[b], a);
      }
      const bm = {
        red: 'var(--fq-btn-error)', yellow: 'var(--fq-btn-warning)',
        green: 'var(--fq-btn-success)', blue: 'var(--fq-btn-accent)',
        cyan: 'var(--fq-btn-info)', magenta: 'var(--fq-btn-accent)',
      };
      return withAlpha(bm[b], a);
    }

    if (role === 'fg' || role === 'svg') {
      if (neutral) {
        if (dark) {
          const v = (L < 0.36 || L >= 0.74) ? 'var(--fq-fg)'
            : (L < 0.56 ? 'var(--fq-subtle)' : 'var(--fq-faint)');
          return withAlpha(v, a);
        }
        // Light mode: preserve white text ONLY on solid chromatic button fills
        // (--fq-btn-*); all other light/white text remaps to dark --fq-fg so
        // dark-themed pages & lightened banners never end up white-on-light.
        if (L >= 0.92 && hasChromBg) {
          return withAlpha('var(--fq-on-btn)', a);
        }
        const v = L < 0.38 ? 'var(--fq-fg)'
          : (L < 0.60 ? 'var(--fq-subtle)' : (L < 0.76 ? 'var(--fq-faint)' : 'var(--fq-fg)'));
        return withAlpha(v, a);
      }
      const b = hueBucket(H);
      const fm = {
        red: 'var(--fq-text-red)', yellow: 'var(--fq-text-yellow)',
        green: 'var(--fq-text-green)', cyan: 'var(--fq-text-cyan)',
        blue: 'var(--fq-link)', magenta: 'var(--fq-text-magenta)',
      };
      return withAlpha(fm[b], a);
    }

    if (role === 'border') {
      if (neutral) {
        if ((dark && L > 0.78) || (!dark && L < 0.25)) {
          return withAlpha('var(--fq-border)', a < 0.99 ? a : 0.75);
        }
        return withAlpha('var(--fq-border)', a);
      }
      const b = hueBucket(H);
      const bm = {
        red: 'var(--fq-error)', yellow: 'var(--fq-warning)',
        green: 'var(--fq-success)', blue: 'var(--fq-accent)',
        cyan: 'var(--fq-info)', magenta: 'var(--fq-second)',
      };
      return withAlpha(bm[b], a);
    }

    if (role === 'shadow') {
      if (neutral) {
        if (L < 0.30) return null;
        return withAlpha('var(--fq-border)', Math.min(a, 0.5));
      }
      const b = hueBucket(H);
      if (b === 'blue' || b === 'cyan') return withAlpha('var(--fq-accent)', a);
      if (b === 'red') return withAlpha('var(--fq-error)', a);
      return withAlpha('var(--fq-border)', a);
    }

    return null;
  }

  // -------------------------------------------------------------------------
  // 3. Shared QWebChannel JSON-RPC hub (coexists with qute-ublock)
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

  // -------------------------------------------------------------------------
  // 4. State & host resolution
  // -------------------------------------------------------------------------
  function resolveHost() {
    try {
      if (window.top && window.top.location && window.top.location.hostname) {
        return window.top.location.hostname.toLowerCase();
      }
    } catch (_) {}
    return (location.hostname || '').toLowerCase();
  }

  const STATE = {
    cfg: INIT,
    host: resolveHost(),
    enabled: true,
    mode: 'dynamic',
    accentTint: true,
    riceMode: INIT.riceMode || 'dark',
    nativeLight: true,
    // Constructable stylesheets (CSP-immune)
    useAdopted: typeof CSSStyleSheet === 'function' && 'adoptedStyleSheets' in document,
    varsSheet: null,
    baseSheet: null,
    dynamicSheet: null,
    remoteSheet: null,
    filterSheet: null,
    styleEls: {},
    ownSheets: new Set(),
    // Caches
    colorCache: new Map(),
    rawVars: new Map(),
    triplets: new Map(),
    varAliases: new Map(),
    sheetCache: new WeakMap(),
    lastSheetCount: 0,
    lastTokenSigs: { dark: '', light: '' },
    modeSnapshots: { dark: null, light: null }, // { sig, css } for instant dark<->light flips
    flipSeq: 0,
    sheetOrder: [],
    remoteRequested: new Map(), // key -> reqKey
    remotePending: new Set(),   // active reqKeys belonging to this document
    remoteMedia: new Map(),     // reqKey -> mediaText
    remoteBlocks: new Map(),    // reqKey -> css
    remoteDocId: Math.random().toString(36).slice(2, 10),
    remoteNextId: 1,
    inlineOriginals: new WeakMap(),
    svgOriginals: new WeakMap(),
    bgAttrOriginals: new WeakMap(),
    shadowRoots: new Map(),     // ShadowRoot -> { sheet, len }
    // Observers & timers
    observer: null,
    rafId: 0,
    pendingNodes: new Set(),
    pendingStyles: new Set(),
    sheetsDirty: false,
    // Stats
    localSheetCount: 0,
    remoteSheetCount: 0,
    inlineCount: 0,
    lastMs: 0,
  };
  window.__quteDrState = STATE;

  function resolveEffective(cfg) {
    const sites = cfg.sites || {};
    const site = sites[STATE.host] || null;
    const enabled = site && typeof site.enabled === 'boolean' ? site.enabled : cfg.globalEnabled !== false;
    const mode = (site && site.mode) || cfg.defaultMode || 'dynamic';
    const accentTint = site && typeof site.accent === 'boolean' ? site.accent : cfg.defaultAccent !== false;
    return { enabled, mode, accentTint, riceMode: cfg.riceMode || 'dark' };
  }

  // -------------------------------------------------------------------------
  // 5. CSP-immune stylesheet & SVG filter management
  // -------------------------------------------------------------------------
  function ensureSheets() {
    if (STATE.varsSheet || STATE.styleEls.vars) return;
    if (STATE.useAdopted) {
      try {
        STATE.varsSheet = new CSSStyleSheet();
        STATE.baseSheet = new CSSStyleSheet();
        STATE.dynamicSheet = new CSSStyleSheet();
        STATE.remoteSheet = new CSSStyleSheet();
        STATE.filterSheet = new CSSStyleSheet();
        STATE.ownSheets.add(STATE.varsSheet);
        STATE.ownSheets.add(STATE.baseSheet);
        STATE.ownSheets.add(STATE.dynamicSheet);
        STATE.ownSheets.add(STATE.remoteSheet);
        STATE.ownSheets.add(STATE.filterSheet);
        document.adoptedStyleSheets = [
          ...document.adoptedStyleSheets,
          STATE.varsSheet,
          STATE.baseSheet,
          STATE.dynamicSheet,
          STATE.remoteSheet,
          STATE.filterSheet,
        ];
        return;
      } catch (_) {
        STATE.useAdopted = false;
      }
    }
    const parent = document.head || document.documentElement;
    if (!parent) return;
    for (const k of ['vars', 'base', 'dynamic', 'remote', 'filter']) {
      const el = document.createElement('style');
      el.setAttribute('data-fq-dr', k);
      parent.appendChild(el);
      STATE.styleEls[k] = el;
    }
  }

  function setSheetText(name, css) {
    ensureSheets();
    if (STATE.useAdopted) {
      const s = STATE[name + 'Sheet'];
      if (s) {
        try { s.replaceSync(css); } catch (_) {}
      }
    } else if (STATE.styleEls[name]) {
      STATE.styleEls[name].textContent = css;
    }
  }

  function buildBaseCss(riceMode) {
    return (
      `html{color-scheme:${riceMode}!important;background-color:var(--fq-bg);color:var(--fq-fg);}\n` +
      `:where(body){background-color:var(--fq-bg);color:var(--fq-fg);}\n` +
      `:where(a){color:var(--fq-link);}\n` +
      `:where(a:visited){color:var(--fq-link-visited);}\n` +
      `::selection{background-color:var(--fq-selection)!important;color:var(--fq-on-selection)!important;}\n` +
      `:where(input,textarea,select,button){background-color:var(--fq-raised);color:var(--fq-fg);border-color:var(--fq-border);}\n` +
      `:where(input::placeholder,textarea::placeholder){color:var(--fq-faint);}\n` +
      `:where(hr){border-color:var(--fq-border);}\n` +
      `:where(pre,code,samp){background-color:var(--fq-sunken);color:var(--fq-fg);border-color:var(--fq-border);}\n` +
      `:where(blockquote){border-color:var(--fq-border);color:var(--fq-subtle);}\n` +
      `:where(table,th,td){border-color:var(--fq-border);}\n` +
      `::-webkit-scrollbar{width:8px;height:8px;background-color:var(--fq-scrollbar-track);}\n` +
      `::-webkit-scrollbar-thumb{background-color:var(--fq-scrollbar-thumb);border-radius:4px;}\n` +
      `::-webkit-scrollbar-corner{background-color:var(--fq-scrollbar-track);}`
    );
  }

  function ensureFilterSvg(matrix) {
    let svg = document.getElementById('__fq_dr_svg');
    if (!svg) {
      const root = document.documentElement;
      if (!root) return;
      svg = document.createElementNS('http://www.w3.org/2000/svg', 'svg');
      svg.id = '__fq_dr_svg';
      svg.setAttribute('aria-hidden', 'true');
      svg.style.cssText = 'position:fixed;width:0;height:0;pointer-events:none;opacity:0;';
      const defs = document.createElementNS('http://www.w3.org/2000/svg', 'defs');
      const flt = document.createElementNS('http://www.w3.org/2000/svg', 'filter');
      flt.id = 'fq-color-filter';
      flt.setAttribute('color-interpolation-filters', 'sRGB');
      const mat = document.createElementNS('http://www.w3.org/2000/svg', 'feColorMatrix');
      mat.id = '__fq_dr_matrix';
      mat.setAttribute('type', 'matrix');
      mat.setAttribute('values', matrix);
      flt.appendChild(mat);
      defs.appendChild(flt);
      svg.appendChild(defs);
      root.appendChild(svg);
    } else {
      const mat = svg.querySelector('#__fq_dr_matrix');
      if (mat) mat.setAttribute('values', matrix);
    }
  }

  function removeFilterSvg() {
    const svg = document.getElementById('__fq_dr_svg');
    if (svg) svg.remove();
  }

  function buildFilterCss(riceMode) {
    if (riceMode === 'dark') {
      return (
        'html{background-color:var(--fq-bg)!important;color-scheme:dark!important;' +
        'filter:invert(1) hue-rotate(180deg) url(#fq-color-filter)!important;}\n' +
        'img,video,picture,canvas,svg image,[style*="background-image"]{' +
        'filter:invert(1) hue-rotate(180deg)!important;}\n' +
        'picture img,[style*="background-image"] img,[style*="background-image"] video{' +
        'filter:none!important;}'
      );
    }
    return (
      'html{background-color:var(--fq-bg)!important;color-scheme:light!important;' +
      'filter:url(#fq-color-filter)!important;}'
    );
  }

  // -------------------------------------------------------------------------
  // 6. Fast declaration & CSSOM rewriter
  // -------------------------------------------------------------------------
  function classifyCustomVar(name) {
    const norm = name.replace(CAMEL_RE, '$1-$2').toLowerCase();
    if (VAR_STATIC_OVERLAY_RE.test(norm)) return null;
    if (VAR_SHADOW_RE.test(norm)) return 'shadow';
    if (VAR_ON_SURFACE_RE.test(norm)) return 'fg';
    const hasFg = VAR_FG_RE.test(norm);
    const hasBg = VAR_BG_RE.test(norm);
    const hasBorder = VAR_BORDER_RE.test(norm);
    if (hasBorder && !hasFg && !hasBg) return 'border';
    if (hasFg && !hasBg) return 'fg';
    if (hasBg && !hasFg && !hasBorder) return 'bg';
    return null;
  }

  function propRole(prop) {
    if (BG_PROPS.has(prop)) return 'bg';
    if (FG_PROPS.has(prop)) return (prop === 'fill' || prop === 'stroke') ? 'svg' : 'fg';
    if (BORDER_PROPS.has(prop)) return 'border';
    if (SHADOW_PROPS.has(prop)) return 'shadow';
    if (ACCENT_PROPS.has(prop)) return 'accent';
    return null;
  }

  function resolveLightDark(val) {
    if (!val || !val.toLowerCase().includes('light-dark(')) return val;
    LIGHT_DARK_RE.lastIndex = 0;
    return val.replace(LIGHT_DARK_RE, (_, lVal, dVal) =>
      (STATE.riceMode === 'dark' ? dVal : lVal).trim()
    );
  }

  function rewriteValue(val, role, hasChromBg, thinIndicator) {
    if (!val) return null;
    if (role === 'accent') {
      const l = val.toLowerCase();
      if (l.includes('auto') || l.includes('inherit')) return null;
      return 'var(--fq-accent)';
    }
    const work = resolveLightDark(val);
    let changed = work !== val;
    COLOR_TOKEN_RE.lastIndex = 0;
    const out = work.replace(COLOR_TOKEN_RE, (tok, varName, fallback) => {
      const low = tok.toLowerCase();
      if (low.startsWith('url(')) return tok;
      if (varName) {
        const raw = STATE.rawVars.get(varName);
        if (raw) {
          const mapped = remapOklch(
            raw[0], raw[1], raw[2], raw[3], role, STATE.riceMode, hasChromBg, STATE.nativeLight, thinIndicator
          );
          if (mapped) { changed = true; return mapped; }
        }
        if (fallback && PURE_COLOR_RE.test(fallback)) {
          const fbOklch = parseColorOklch(fallback);
          if (fbOklch) {
            const mappedFb = remapOklch(
              fbOklch[0], fbOklch[1], fbOklch[2], fbOklch[3], role, STATE.riceMode, hasChromBg, STATE.nativeLight, thinIndicator
            );
            if (mappedFb) { changed = true; return `var(${varName}, ${mappedFb})`; }
          }
        }
        return tok;
      }
      const key = low + '|' + role + '|' + (hasChromBg ? 1 : 0) + '|' + (thinIndicator ? 1 : 0);
      let mapped = STATE.colorCache.get(key);
      if (mapped === undefined) {
        const oklch = parseColorOklch(low);
        mapped = oklch
          ? remapOklch(oklch[0], oklch[1], oklch[2], oklch[3], role, STATE.riceMode, hasChromBg, STATE.nativeLight, thinIndicator)
          : null;
        STATE.colorCache.set(key, mapped);
      }
      if (mapped) {
        changed = true;
        return mapped;
      }
      return tok;
    });
    return changed ? out : null;
  }

  function resolveSingleColorOklch(val) {
    if (!val) return null;
    COLOR_TOKEN_RE.lastIndex = 0;
    const m = COLOR_TOKEN_RE.exec(val);
    if (!m) return null;
    const tok = m[0].toLowerCase();
    if (tok.startsWith('url(')) return null;
    if (m[1]) return STATE.rawVars.get(m[1]) || (m[2] && PURE_COLOR_RE.test(m[2]) ? parseColorOklch(m[2]) : null);
    return parseColorOklch(tok);
  }

  function hasChromaticBgDecl(style) {
    const bg = style.getPropertyValue('background-color') || style.getPropertyValue('background');
    const oklch = resolveSingleColorOklch(bg);
    if (!oklch) return false;
    const dark = STATE.riceMode === 'dark';
    const tintFloor = dark ? 0.76 : 0.62;
    return !!(oklch[1] >= 0.08 && oklch[0] < tintFloor && !(dark && oklch[0] <= 0.30) && oklch[3] > 0.7);
  }

  function isFilledMonoButtonSel(sel) {
    return !!(sel && FILLED_BTN_SEL_RE.test(sel) && !NON_FILLED_BTN_RE.test(sel));
  }

  function rewriteInvertedBtnVal(val, role, isHover) {
    const oklch = resolveSingleColorOklch(val);
    if (!oklch || oklch[3] <= 0.80) return null;
    const neutralCap = (oklch[0] > 0.88 || oklch[0] < 0.22) ? 0.025 : 0.045;
    if (oklch[1] >= neutralCap) return null;
    if (role === 'bg') return isHover ? 'var(--fq-subtle)' : 'var(--fq-fg)';
    if (role === 'fg') return 'var(--fq-bg)';
    return null;
  }

  function isBgClipText(style) {
    const c1 = style.getPropertyValue('background-clip');
    const c2 = style.getPropertyValue('-webkit-background-clip');
    return (c1 && c1.includes('text')) || (c2 && c2.includes('text'));
  }

  function isThinIndicator(style) {
    const h = style.getPropertyValue('height') || style.getPropertyValue('max-height');
    if (h && THIN_SIZE_RE.test(h)) return true;
    const w = style.getPropertyValue('width') || style.getPropertyValue('max-width');
    if (w && THIN_SIZE_RE.test(w)) return true;
    return false;
  }

  function sheetMediaText(sheet) {
    try {
      const m = sheet && sheet.media && sheet.media.mediaText;
      return m ? m.trim() : '';
    } catch (_) {
      return '';
    }
  }

  function isInactiveMedia(mediaText) {
    if (!mediaText) return false;
    const low = mediaText.toLowerCase().replace(/\s+/g, ' ').trim();
    const compact = low.replace(/\s+/g, '');
    if (compact === 'print' || compact === 'speech') return true;
    // Handle both `(prefers-color-scheme: dark)` and `not (prefers-color-scheme: dark)`
    const m = /(not\s*)?\(\s*prefers-color-scheme\s*:\s*(dark|light)\s*\)/i.exec(low);
    if (m) {
      const negated = !!m[1];
      const target = m[2].toLowerCase();
      const effective = negated ? (target === 'dark' ? 'light' : 'dark') : target;
      if (effective !== STATE.riceMode) return true;
    }
    return false;
  }

  function isActiveMediaForPass1(mediaText) {
    if (!mediaText) return true;
    if (isInactiveMedia(mediaText)) return false;
    const low = mediaText.toLowerCase();
    // Skip high-contrast / forced-colors alternate sheets during Pass 1 token
    // collection unless the browser actually matches them.
    if (low.includes('prefers-contrast') || low.includes('forced-colors') || low.includes('inverted-colors')) {
      try {
        // Strip prefers-color-scheme so we test the remaining media features
        // even when riceMode differs from Chromium's boot scheme.
        if (low.includes('prefers-contrast: more') && !matchMedia('(prefers-contrast: more)').matches) return false;
        if (low.includes('forced-colors: active') && !matchMedia('(forced-colors: active)').matches) return false;
      } catch (_) {}
    }
    return true;
  }

  function wrapMedia(css, mediaText) {
    if (!css || !mediaText) return css;
    const low = mediaText.toLowerCase().trim();
    if (low === 'all' || low === 'screen') return css;
    return `@media ${mediaText}{\n${css}\n}`;
  }

  function collectRawVarsFromRules(rules) {
    for (let i = 0; i < rules.length; i++) {
      const r = rules[i];
      if (r.type === 1) { // STYLE_RULE
        const st = r.style;
        if (!st || !st.length) continue;
        // Lazily compute activeRoot ONLY when this rule actually declares a
        // `--` custom property (~1% of rules), avoiding 10,000+ DOM matches()
        // calls on large sites like YouTube and GitHub.
        let activeRoot = -1;
        for (let j = 0; j < st.length; j++) {
          const p = st[j];
          if (p.charCodeAt(0) !== 45 || p.charCodeAt(1) !== 45) continue;
          if (VAR_STATIC_OVERLAY_RE.test(p)) continue;
          if (activeRoot === -1) {
            const sel = (r.selectorText || '').trim();
            if (sel && document.documentElement && !sel.includes('::') && !sel.includes(':host')) {
              try {
                activeRoot = (
                  document.documentElement.matches(sel) ||
                  !!(document.body && document.body.matches(sel))
                ) ? 1 : 0;
              } catch (_) {
                activeRoot = 0;
              }
            } else {
              activeRoot = 1;
            }
          }
          const isAct = activeRoot === 1;
          const rawVal = st.getPropertyValue(p).trim();
          if (TRIPLET_RE.test(rawVal)) {
            const pk = p.toLowerCase();
            if (isAct || !STATE.triplets.has(pk)) STATE.triplets.set(pk, rawVal);
            continue;
          }
          if (classifyCustomVar(p)) continue;
          const v = resolveLightDark(rawVal);
          if (PURE_COLOR_RE.test(v)) {
            const oklch = parseColorOklch(v);
            if (oklch && (isAct || !STATE.rawVars.has(p))) STATE.rawVars.set(p, oklch);
          } else {
            const am = VAR_ALIAS_RE.exec(v);
            if (am && (isAct || !STATE.varAliases.has(p))) STATE.varAliases.set(p, [am[1], am[2] || '']);
          }
        }
        const selRaw = r.selectorText;
        if (selRaw && selRaw.length <= 12) {
          const lowSel = selRaw.trim().toLowerCase();
          if (lowSel === 'html' || lowSel === 'body' || lowSel === 'html, body') {
            const bg = st.getPropertyValue('background-color') || st.getPropertyValue('background');
            if (bg) {
              COLOR_TOKEN_RE.lastIndex = 0;
              const m = COLOR_TOKEN_RE.exec(bg);
              if (m && !m[0].toLowerCase().startsWith('url(') && !m[0].toLowerCase().startsWith('var(')) {
                const oklch = parseColorOklch(m[0]);
                if (oklch && oklch[3] > 0.5) STATE.nativeLight = oklch[0] >= 0.50;
              }
            }
          }
        }
        if (r.cssRules && r.cssRules.length) {
          collectRawVarsFromRules(r.cssRules);
        }
      } else if (r.type === 3) { // CSSImportRule
        const im = (r.media && r.media.mediaText) ? r.media.mediaText.trim() : '';
        if (!isActiveMediaForPass1(im)) continue;
        try {
          if (r.styleSheet && r.styleSheet.cssRules && r.styleSheet.cssRules.length) {
            collectRawVarsFromRules(r.styleSheet.cssRules);
          }
        } catch (_) {}
      } else if (r.cssRules && (r.type === 4 || r.type === 12 || r.constructor.name === 'CSSLayerBlockRule' || r.constructor.name === 'CSSContainerRule')) {
        // Never let inactive @media (e.g. prefers-color-scheme: dark while in
        // light mode, or prefers-contrast: more) clobber active token values.
        if (r.type === 4 && r.conditionText && !isActiveMediaForPass1(r.conditionText)) continue;
        collectRawVarsFromRules(r.cssRules);
      }
    }
  }

  function resolveVarAliases() {
    for (let hop = 0; hop < 5; hop++) {
      let progressed = false;
      STATE.varAliases.forEach(([target, fb], name) => {
        if (STATE.rawVars.has(name)) return;
        const t = STATE.rawVars.get(target);
        if (t) {
          STATE.rawVars.set(name, t);
          progressed = true;
        } else if (fb && PURE_COLOR_RE.test(fb)) {
          const oklch = parseColorOklch(fb);
          if (oklch) {
            STATE.rawVars.set(name, oklch);
            progressed = true;
          }
        }
      });
      if (!progressed) break;
    }
  }

  const PENDING_BORDER_SHORTHANDS = [
    'border', 'border-top', 'border-right', 'border-bottom', 'border-left',
  ];

  function compileRuleList(rules, out) {
    for (let i = 0; i < rules.length; i++) {
      const r = rules[i];
      if (r.type === 1) { // CSSStyleRule
        const st = r.style;
        const stLen = st ? st.length : 0;
        if (stLen) {
          // Fast single-pass scan: skip layout-only rules (~70% of CSS) with
          // zero getPropertyValue() / selectorText / regex overhead!
          let items = null;
          let hasClipProp = false;
          let hasSizeProp = false;
          let sawBg = false;
          let sawFg = false;
          let pendingBg = false;
          let pendingBorder = false;
          let pendingOutline = false;
          for (let j = 0; j < stLen; j++) {
            const prop = st[j];
            if (prop.charCodeAt(0) === 45 && prop.charCodeAt(1) === 45) {
              const vrole = classifyCustomVar(prop);
              if (!vrole) continue;
              const val = st.getPropertyValue(prop);
              if (!val) continue;
              if (!items) items = [];
              items.push(prop, val, vrole, 1); // 1 = custom var
              continue;
            }
            const role = propRole(prop);
            if (!role) {
              if (prop === 'background-clip' || prop === '-webkit-background-clip') hasClipProp = true;
              else if (prop === 'height' || prop === 'width' || prop === 'max-height' || prop === 'max-width') hasSizeProp = true;
              continue;
            }
            const val = st.getPropertyValue(prop);
            if (!val) {
              // Chromium pending-substitution shorthand (e.g. `background: var(--x)`)
              if (role === 'bg') pendingBg = true;
              else if (prop === 'outline' || prop === 'outline-color') pendingOutline = true;
              else if (role === 'border') pendingBorder = true;
              continue;
            }
            if (role === 'bg') sawBg = true;
            else if (role === 'fg' || role === 'svg') sawFg = true;
            if (!items) items = [];
            items.push(prop, val, role, 0);
          }

          if (items || pendingBg || pendingBorder || pendingOutline) {
            const selText = r.selectorText || '';
            if (selText && VIDEO_CHROME_RE.test(selText)) continue;
            const clipText = hasClipProp ? isBgClipText(st) : false;
            const thinInd = (hasSizeProp && (sawBg || pendingBg)) ? isThinIndicator(st) : false;
            const chromBg = (sawFg && (sawBg || pendingBg)) ? hasChromaticBgDecl(st) : false;
            const isShadowSel = sawFg && selText.toLowerCase().includes('shadow');
            const isFilledBtn = (sawBg || pendingBg || sawFg) && isFilledMonoButtonSel(selText);
            const isHoverBtn = isFilledBtn && /:hover|:active/i.test(selText);
            let decls = '';

            if (items) {
              for (let j = 0; j < items.length; j += 4) {
                const prop = items[j];
                const val = items[j + 1];
                let role = items[j + 2];
                const isVar = items[j + 3];
                if (isVar) {
                  if (!PURE_COLOR_RE.test(val) && !VAR_ALIAS_RE.test(val) && !val.toLowerCase().includes('light-dark(')) {
                    continue;
                  }
                  const nv = rewriteValue(val, role, false, false);
                  if (nv) {
                    const imp = st.getPropertyPriority(prop) === 'important' ? '!important' : '';
                    decls += `${prop}:${nv}${imp};`;
                  }
                  continue;
                }
                if (role === 'svg' && isShadowSel) role = 'shadow';
                if (role === 'bg' && clipText) role = 'fg';
                if (prop === 'scrollbar-color') {
                  const imp = st.getPropertyPriority(prop) === 'important' ? '!important' : '';
                  decls += `scrollbar-color:var(--fq-scrollbar-thumb) var(--fq-scrollbar-track)${imp};`;
                  continue;
                }
                if ((prop === 'background-color' || prop === 'background') && TRANSPARENT_BG_VAL_RE.test(val)) {
                  const imp = st.getPropertyPriority(prop) === 'important' ? '!important' : '';
                  decls += `${prop}:${val}${imp};`;
                  continue;
                }
                if (isFilledBtn && (role === 'bg' || role === 'fg')) {
                  const inv = rewriteInvertedBtnVal(val, role, isHoverBtn);
                  if (inv) {
                    const imp = st.getPropertyPriority(prop) === 'important' ? '!important' : '';
                    decls += `${prop}:${inv}${imp};`;
                    continue;
                  }
                }
                const nv = rewriteValue(val, role, chromBg, thinInd);
                if (nv) {
                  const imp = st.getPropertyPriority(prop) === 'important' ? '!important' : '';
                  decls += `${prop}:${nv}${imp};`;
                }
              }
            }

            if (pendingBg && !sawBg) {
              const sv = st.getPropertyValue('background');
              if (sv && sv.includes('var(')) {
                const srole = clipText ? 'fg' : 'bg';
                const imp = st.getPropertyPriority('background') === 'important' ? '!important' : '';
                const inv = (isFilledBtn && srole === 'bg') ? rewriteInvertedBtnVal(sv, 'bg', isHoverBtn) : null;
                const nv = inv || rewriteValue(sv, srole, chromBg, thinInd);
                if (nv) decls += `background:${nv}${imp};`;
              }
            }
            if (pendingBorder) {
              for (let k = 0; k < PENDING_BORDER_SHORTHANDS.length; k++) {
                const sp = PENDING_BORDER_SHORTHANDS[k];
                const sv = st.getPropertyValue(sp);
                if (!sv || !sv.includes('var(')) continue;
                const nv = rewriteValue(sv, 'border', chromBg, thinInd);
                if (nv) {
                  const imp = st.getPropertyPriority(sp) === 'important' ? '!important' : '';
                  decls += `${sp}:${nv}${imp};`;
                }
              }
            }
            if (pendingOutline) {
              const sv = st.getPropertyValue('outline');
              if (sv && sv.includes('var(')) {
                const nv = rewriteValue(sv, 'border', chromBg, thinInd);
                if (nv) {
                  const imp = st.getPropertyPriority('outline') === 'important' ? '!important' : '';
                  decls += `outline:${nv}${imp};`;
                }
              }
            }

            if (decls) {
              if (selText) out.push(`${selText}{${decls}}`);
              else out.push(decls);
            }
          }
        }
        // Recurse into CSS Nesting child rules (Chromium 120+), preserving
        // parent selector scope so nested `&:hover` / `@media` stay scoped.
        if (r.cssRules && r.cssRules.length) {
          const nested = [];
          compileRuleList(r.cssRules, nested);
          if (nested.length) {
            if (r.selectorText) out.push(`${r.selectorText}{${nested.join('')}}`);
            else out.push(nested.join(''));
          }
        }
      } else if (r.type === 3) { // CSSImportRule
        const im = (r.media && r.media.mediaText) ? r.media.mediaText.trim() : '';
        if (isInactiveMedia(im)) continue;
        if (r.styleSheet) processStyleSheet(r.styleSheet, out, 0, im);
      } else if (r.type === 4) { // CSSMediaRule
        if (isInactiveMedia(r.conditionText)) continue;
        const inner = [];
        compileRuleList(r.cssRules, inner);
        if (inner.length) out.push(`@media ${r.conditionText}{${inner.join('')}}`);
      } else if (r.type === 12) { // CSSSupportsRule
        const inner = [];
        compileRuleList(r.cssRules, inner);
        if (inner.length) out.push(`@supports ${r.conditionText}{${inner.join('')}}`);
      } else if (r.style && !r.selectorText) { // CSSNestedDeclarations
        const st = r.style;
        let decls = '';
        for (let j = 0; j < st.length; j++) {
          const prop = st[j];
          const val = st.getPropertyValue(prop);
          if (!val) continue;
          const imp = st.getPropertyPriority(prop) === 'important' ? '!important' : '';
          if (prop.charCodeAt(0) === 45 && prop.charCodeAt(1) === 45) {
            const vrole = classifyCustomVar(prop);
            if (!vrole) continue;
            if (!PURE_COLOR_RE.test(val) && !VAR_ALIAS_RE.test(val) && !val.toLowerCase().includes('light-dark(')) continue;
            const nv = rewriteValue(val, vrole, false, false);
            if (nv) decls += `${prop}:${nv}${imp};`;
            continue;
          }
          const role = propRole(prop);
          if (!role) continue;
          const nv = rewriteValue(val, role, false, false);
          if (nv) decls += `${prop}:${nv}${imp};`;
        }
        if (decls) out.push(decls);
      } else if (r.cssRules) {
        const cname = r.constructor && r.constructor.name;
        if (cname === 'CSSLayerBlockRule') {
          const inner = [];
          compileRuleList(r.cssRules, inner);
          if (inner.length) out.push(`@layer ${r.name || ''}{${inner.join('')}}`);
        } else if (cname === 'CSSContainerRule') {
          const inner = [];
          compileRuleList(r.cssRules, inner);
          if (inner.length) out.push(`@container ${r.conditionText}{${inner.join('')}}`);
        }
      }
    }
  }

  function requestRemoteCss(href, depth, mediaText) {
    if (!href || depth > 2) return;
    if (isInactiveMedia(mediaText)) return;
    if (!href.startsWith('http://') && !href.startsWith('https://')) return;
    const key = STATE.riceMode + '|' + (mediaText || '') + '|' + href;
    if (STATE.remoteRequested.has(key)) return;
    const hub = getRpcHub();
    if (!hub) return;
    const reqKey = STATE.remoteDocId + ':' + (STATE.remoteNextId++);
    STATE.remoteRequested.set(key, reqKey);
    STATE.remotePending.add(reqKey);
    // Reserve slot in DOM stylesheet order so slow base sheets never land
    // after fast component override sheets in the cascade.
    STATE.remoteBlocks.set(reqKey, '');
    if (mediaText) STATE.remoteMedia.set(reqKey, mediaText);
    hub.call('darkreader', 'requestCss', [reqKey, href, STATE.riceMode, STATE.host], (res) => {
      if (!res || !res.ready) return;
      deliverRemoteCss(reqKey, res.css || '', res.imports || [], depth);
    });
  }

  function deliverRemoteCss(reqKey, css, imports, depth) {
    if (!STATE.enabled || STATE.mode !== 'dynamic') return;
    if (!STATE.remotePending.has(reqKey)) return;
    STATE.remotePending.delete(reqKey);
    const mediaText = STATE.remoteMedia.get(reqKey) || '';
    STATE.remoteMedia.delete(reqKey);
    const wrapped = wrapMedia(css, mediaText);
    if (wrapped) {
      STATE.remoteBlocks.set(reqKey, wrapped);
      let count = 0;
      const parts = [];
      STATE.remoteBlocks.forEach((v) => {
        if (v) { count++; parts.push(v); }
      });
      STATE.remoteSheetCount = count;
      setSheetText('remote', parts.join('\n'));
    } else {
      STATE.remoteBlocks.delete(reqKey);
    }
    if (Array.isArray(imports) && imports.length && (depth || 0) < 2) {
      for (let i = 0; i < imports.length; i++) {
        requestRemoteCss(imports[i], (depth || 0) + 1, mediaText);
      }
    }
  }

  window.__quteDrDeliverCss = function(reqKey, css, imports) {
    deliverRemoteCss(reqKey, css, imports, 0);
  };

  function processStyleSheet(sheet, collectOut, depth, extraMedia) {
    if (!sheet || STATE.ownSheets.has(sheet) || sheet.disabled) return null;
    if (sheet.ownerNode && sheet.ownerNode.hasAttribute && sheet.ownerNode.hasAttribute('data-fq-dr')) return null;

    const mediaText = extraMedia || sheetMediaText(sheet);
    if (isInactiveMedia(mediaText)) return '';

    let rules;
    try {
      rules = sheet.cssRules;
    } catch (_) {
      if (sheet.href) requestRemoteCss(sheet.href, depth || 0, mediaText);
      return null;
    }
    if (!rules || !rules.length) return '';

    let entry = STATE.sheetCache.get(sheet);
    const sig = rules.length + ':' + mediaText + ':' + (sheet.ownerNode && sheet.ownerNode.tagName === 'STYLE' ? sheet.ownerNode.textContent.length : 0);
    const cached = entry && entry[STATE.riceMode];
    if (cached && cached.sig === sig) {
      if (collectOut) collectOut.push(cached.css);
      return cached.css;
    }

    collectRawVarsFromRules(rules);
    const out = [];
    compileRuleList(rules, out);
    const css = wrapMedia(out.join('\n'), mediaText);
    if (!entry) {
      entry = {};
      STATE.sheetCache.set(sheet, entry);
    }
    entry[STATE.riceMode] = { sig, css };
    if (collectOut) collectOut.push(css);
    return css;
  }

  function collectDocumentSheets() {
    const out = [];
    const sheets = document.styleSheets;
    for (let i = 0; i < sheets.length; i++) out.push(sheets[i]);
    if (STATE.useAdopted && document.adoptedStyleSheets) {
      const adopted = document.adoptedStyleSheets;
      for (let i = 0; i < adopted.length; i++) {
        if (adopted[i] && !STATE.ownSheets.has(adopted[i])) out.push(adopted[i]);
      }
    }
    return out;
  }

  function computeSheetsSig(sheets) {
    let sig = String(sheets.length);
    for (let i = 0; i < sheets.length; i++) {
      const sh = sheets[i];
      if (!sh || STATE.ownSheets.has(sh) || sh.disabled) continue;
      const own = sh.ownerNode;
      if (own && own.hasAttribute && own.hasAttribute('data-fq-dr')) continue;
      let len = -1;
      try { len = sh.cssRules ? sh.cssRules.length : 0; } catch (_) {}
      sig += ',' + len + ':' + (own && own.tagName === 'STYLE' ? own.textContent.length : 0);
    }
    return sig;
  }

  function scanAllStyleSheets() {
    if (!STATE.enabled || STATE.mode !== 'dynamic') return;
    const t0 = performance.now();
    const sheets = collectDocumentSheets();
    STATE.lastSheetCount = document.styleSheets.length;
    const curSig = computeSheetsSig(sheets);
    const snap = STATE.modeSnapshots[STATE.riceMode];
    if (snap && snap.sig === curSig) {
      setSheetText('dynamic', snap.css);
      STATE.lastMs = Math.round((performance.now() - t0) * 10) / 10;
      return;
    }
    const chunks = [];
    let localCount = 0;

    // Pass 1: gather channel triplets, raw custom properties & multi-hop aliases
    const pass1 = () => {
      for (let i = 0; i < sheets.length; i++) {
        const sh = sheets[i];
        if (!sh || STATE.ownSheets.has(sh) || sh.disabled) continue;
        if (sh.ownerNode && sh.ownerNode.hasAttribute && sh.ownerNode.hasAttribute('data-fq-dr')) continue;
        if (!isActiveMediaForPass1(sheetMediaText(sh))) continue;
        try {
          if (sh.cssRules && sh.cssRules.length) collectRawVarsFromRules(sh.cssRules);
        } catch (_) {}
      }
    };
    const prevTrips = STATE.triplets.size;
    pass1();
    if (STATE.triplets.size > prevTrips) pass1();
    resolveVarAliases();

    // If newly loaded sheets introduced tokens/triplets, invalidate sheet cache
    // for the active polarity so earlier sheets referencing them recompile.
    const tokSig = STATE.rawVars.size + ':' + STATE.triplets.size;
    if (tokSig !== STATE.lastTokenSigs[STATE.riceMode]) {
      STATE.lastTokenSigs[STATE.riceMode] = tokSig;
      STATE.colorCache.clear();
      for (let i = 0; i < sheets.length; i++) {
        const entry = STATE.sheetCache.get(sheets[i]);
        if (entry) delete entry[STATE.riceMode];
      }
    }

    // Pass 2: compile accessible sheets & request cross-origin sheets
    for (let i = 0; i < sheets.length; i++) {
      const css = processStyleSheet(sheets[i], null, 0);
      if (css !== null) {
        localCount++;
        if (css) chunks.push(css);
      }
    }
    STATE.localSheetCount = localCount;
    const combined = chunks.join('\n');
    STATE.modeSnapshots[STATE.riceMode] = { sig: curSig, css: combined };
    setSheetText('dynamic', combined);
    STATE.lastMs = Math.round((performance.now() - t0) * 10) / 10;
  }

  // -------------------------------------------------------------------------
  // 7. Restorable inline styles, monochrome SVG icons & open Shadow DOM
  // -------------------------------------------------------------------------
  const VIDEO_CHROME_DOM_SEL = '.html5-video-player,.video-js,.plyr__controls,.jw-controlbar,.shaka-controls';

  function processInlineElement(el) {
    if (!el || el.nodeType !== 1 || !el.style || !el.style.length) return;
    if (typeof el.closest === 'function' && el.closest(VIDEO_CHROME_DOM_SEL)) return;
    const st = el.style;
    const chromBg = hasChromaticBgDecl(st);
    const clipText = isBgClipText(st);
    const thinInd = isThinIndicator(st);
    let orig = STATE.inlineOriginals.get(el);
    let touched = false;

    for (let i = 0; i < st.length; i++) {
      const prop = st[i];
      const val = st.getPropertyValue(prop);
      if (!val || val.includes('var(--fq-')) continue;
      let role = null;
      if (prop.charCodeAt(0) === 45 && prop.charCodeAt(1) === 45) {
        if (PURE_COLOR_RE.test(val) || VAR_ALIAS_RE.test(val)) role = classifyCustomVar(prop);
      } else {
        role = propRole(prop);
        if (role === 'bg' && clipText) role = 'fg';
      }
      if (!role) continue;
      const nv = rewriteValue(val, role, chromBg, thinInd);
      if (!nv || nv === val) continue;
      if (!orig) {
        orig = new Map();
        STATE.inlineOriginals.set(el, orig);
      }
      if (!orig.has(prop)) {
        orig.set(prop, [val, st.getPropertyPriority(prop)]);
      }
      st.setProperty(prop, nv, st.getPropertyPriority(prop));
      touched = true;
    }
    if (touched && !el.hasAttribute('data-fq-i')) {
      el.setAttribute('data-fq-i', '1');
      STATE.inlineCount++;
    }
  }

  function remapSvgElementAttrs(el) {
    const fill = el.getAttribute('fill');
    const stroke = el.getAttribute('stroke');
    if (!fill && !stroke) return;
    let orig = STATE.svgOriginals.get(el);
    let touched = false;
    for (const [attr, val] of [['fill', fill], ['stroke', stroke]]) {
      if (!val || val === 'none' || val === 'currentColor' || val.startsWith('url(') || val.includes('var(--fq-')) continue;
      const oklch = parseColorOklch(val);
      if (!oklch) continue;
      const neutralCap = (oklch[0] > 0.88 || oklch[0] < 0.22) ? 0.018 : 0.042;
      if (oklch[1] >= neutralCap) continue; // preserve coloured brand logos / artwork
      const nv = remapOklch(oklch[0], oklch[1], oklch[2], oklch[3], 'svg', STATE.riceMode, false, STATE.nativeLight, false);
      if (!nv) continue;
      if (!orig) { orig = {}; STATE.svgOriginals.set(el, orig); }
      if (!(attr in orig)) orig[attr] = val;
      el.setAttribute(attr, nv);
      touched = true;
    }
    if (touched && !el.hasAttribute('data-fq-svg')) {
      el.setAttribute('data-fq-svg', '1');
    }
  }

  function processSvgIcon(el) {
    if (!el || el.nodeType !== 1) return;
    if (typeof el.closest === 'function' && el.closest(VIDEO_CHROME_DOM_SEL)) return;
    // Skip large artwork illustrations (>64px); remap small UI icons and their shapes
    const w = parseFloat(el.getAttribute('width') || '0');
    const h = parseFloat(el.getAttribute('height') || '0');
    if (w > 64 || h > 64) return;
    remapSvgElementAttrs(el);
    if (typeof el.querySelectorAll === 'function') {
      const parts = el.querySelectorAll('path[fill],path[stroke],g[fill],g[stroke],circle[fill],circle[stroke],rect[fill],rect[stroke],polygon[fill],line[stroke],polyline[stroke]');
      const cap = Math.min(parts.length, 32);
      for (let i = 0; i < cap; i++) remapSvgElementAttrs(parts[i]);
    }
  }

  function themeShadowRoot(sr) {
    if (!sr || !STATE.enabled || STATE.mode !== 'dynamic') return;
    let entry = STATE.shadowRoots.get(sr);
    if (!entry && STATE.useAdopted && 'adoptedStyleSheets' in sr) {
      try {
        const sheet = new CSSStyleSheet();
        STATE.ownSheets.add(sheet);
        sr.adoptedStyleSheets = [...sr.adoptedStyleSheets, STATE.varsSheet, sheet];
        entry = { sheet, count: -1 };
        STATE.shadowRoots.set(sr, entry);
      } catch (_) { return; }
    }
    if (!entry) return;
    const chunks = [];
    const sheets = sr.styleSheets || [];
    for (let i = 0; i < sheets.length; i++) {
      const css = processStyleSheet(sheets[i], null, 0);
      if (css) chunks.push(css);
    }
    if (STATE.useAdopted && sr.adoptedStyleSheets) {
      const adopted = sr.adoptedStyleSheets;
      for (let i = 0; i < adopted.length; i++) {
        const sh = adopted[i];
        if (!sh || STATE.ownSheets.has(sh)) continue;
        const css = processStyleSheet(sh, null, 0);
        if (css) chunks.push(css);
      }
      // Keep our vars + override sheets at the end of the cascade if the
      // component appended more adoptedStyleSheets after initial theming.
      if (adopted[adopted.length - 1] !== entry.sheet) {
        try {
          const rest = adopted.filter((s) => s !== STATE.varsSheet && s !== entry.sheet);
          sr.adoptedStyleSheets = [...rest, STATE.varsSheet, entry.sheet];
        } catch (_) {}
      }
    }
    try { entry.sheet.replaceSync(chunks.join('\n')); } catch (_) {}
    const styled = sr.querySelectorAll('[style]');
    const cap = Math.min(styled.length, 300);
    for (let i = 0; i < cap; i++) processInlineElement(styled[i]);
  }

  function processBgAttrElement(el) {
    if (!el || el.nodeType !== 1 || !el.hasAttribute('bgcolor')) return;
    if (el.hasAttribute('data-fq-bg')) return;
    const raw = (el.getAttribute('bgcolor') || '').trim();
    if (!raw) return;
    const norm = /^[0-9a-f]{3,8}$/i.test(raw) ? ('#' + raw) : raw;
    const oklch = parseColorOklch(norm);
    if (!oklch) return;
    const nv = remapOklch(oklch[0], oklch[1], oklch[2], oklch[3], 'bg', STATE.riceMode, false, STATE.nativeLight, false);
    if (!nv) return;
    STATE.bgAttrOriginals.set(el, [
      el.style.getPropertyValue('background-color'),
      el.style.getPropertyPriority('background-color'),
    ]);
    el.style.setProperty('background-color', nv, 'important');
    el.setAttribute('data-fq-bg', '1');
    STATE.inlineCount++;
  }

  function scanSubtree(root, budget) {
    if (!root || !STATE.enabled || STATE.mode !== 'dynamic') return;
    let left = budget || 500;
    if (root.nodeType === 1) {
      if (root.hasAttribute && root.hasAttribute('style')) {
        processInlineElement(root);
        left--;
      }
      if (root.hasAttribute && root.hasAttribute('bgcolor')) {
        processBgAttrElement(root);
      }
      if (root.shadowRoot) themeShadowRoot(root.shadowRoot);
      if (root.tagName === 'svg' || root.tagName === 'SVG') processSvgIcon(root);
    }
    if (typeof root.querySelectorAll !== 'function') return;
    const bgAttrs = root.querySelectorAll('[bgcolor]');
    for (let i = 0; i < bgAttrs.length && i < 250; i++) {
      processBgAttrElement(bgAttrs[i]);
    }
    const styled = root.querySelectorAll('[style]');
    for (let i = 0; i < styled.length && left > 0; i++, left--) {
      processInlineElement(styled[i]);
    }
    const svgs = root.querySelectorAll('svg');
    for (let i = 0; i < svgs.length && i < 150; i++) {
      processSvgIcon(svgs[i]);
    }
    // Check common custom elements for open shadow roots (YouTube/Reddit)
    const all = root.querySelectorAll('*');
    const maxCheck = Math.min(all.length, 1500);
    for (let i = 0; i < maxCheck; i++) {
      if (all[i].shadowRoot) themeShadowRoot(all[i].shadowRoot);
    }
  }

  function restoreInlineAndSvg(root) {
    const scope = root || document;
    if (!scope || typeof scope.querySelectorAll !== 'function') return;
    const bgEls = scope.querySelectorAll('[data-fq-bg]');
    for (let i = 0; i < bgEls.length; i++) {
      const el = bgEls[i];
      const orig = STATE.bgAttrOriginals.get(el);
      if (orig) {
        if (orig[0]) el.style.setProperty('background-color', orig[0], orig[1]);
        else el.style.removeProperty('background-color');
        STATE.bgAttrOriginals.delete(el);
      }
      el.removeAttribute('data-fq-bg');
    }
    const styled = scope.querySelectorAll('[data-fq-i]');
    for (let i = 0; i < styled.length; i++) {
      const el = styled[i];
      const orig = STATE.inlineOriginals.get(el);
      if (orig) {
        orig.forEach(([v, pr], p) => {
          el.style.setProperty(p, v, pr);
        });
        STATE.inlineOriginals.delete(el);
      }
      el.removeAttribute('data-fq-i');
    }
    const svgs = scope.querySelectorAll('[data-fq-svg]');
    for (let i = 0; i < svgs.length; i++) {
      const el = svgs[i];
      const orig = STATE.svgOriginals.get(el);
      if (orig) {
        for (const k of Object.keys(orig)) el.setAttribute(k, orig[k]);
        STATE.svgOriginals.delete(el);
      }
      el.removeAttribute('data-fq-svg');
    }
    STATE.inlineCount = 0;
  }

  function clearShadowRoots() {
    STATE.shadowRoots.forEach((entry, sr) => {
      try {
        restoreInlineAndSvg(sr);
        entry.sheet.replaceSync('');
      } catch (_) {}
    });
  }

  // -------------------------------------------------------------------------
  // 8. Incremental debounced MutationObserver
  // -------------------------------------------------------------------------
  function scheduleFlush() {
    if (STATE.rafId) return;
    STATE.rafId = requestAnimationFrame(() => {
      STATE.rafId = 0;
      if (!STATE.enabled || STATE.mode !== 'dynamic') return;
      if (STATE.sheetsDirty || document.styleSheets.length !== STATE.lastSheetCount) {
        STATE.sheetsDirty = false;
        scanAllStyleSheets();
      }
      if (STATE.pendingStyles.size) {
        const els = Array.from(STATE.pendingStyles);
        STATE.pendingStyles.clear();
        const cap = Math.min(els.length, 250);
        for (let i = 0; i < cap; i++) processInlineElement(els[i]);
      }
      if (STATE.pendingNodes.size) {
        const nodes = Array.from(STATE.pendingNodes);
        STATE.pendingNodes.clear();
        let budget = 250;
        for (let i = 0; i < nodes.length && budget > 0; i++) {
          const n = nodes[i];
          if (!n.isConnected) continue;
          scanSubtree(n, budget);
          budget -= 25;
        }
      }
    });
  }

  function startObserver() {
    if (STATE.observer) return;
    const root = document.documentElement;
    if (!root) return;
    STATE.observer = new MutationObserver((mutations) => {
      if (!STATE.enabled || STATE.mode !== 'dynamic') return;
      for (let i = 0; i < mutations.length; i++) {
        const m = mutations[i];
        if (m.type === 'attributes') {
          if (m.attributeName === 'style') {
            STATE.pendingStyles.add(m.target);
          }
        } else if (m.type === 'childList') {
          const targetTag = m.target && m.target.tagName;
          if (targetTag === 'STYLE') {
            STATE.sheetsDirty = true;
            continue;
          }
          const added = m.addedNodes;
          for (let j = 0; j < added.length; j++) {
            const node = added[j];
            if (node.nodeType !== 1) continue;
            const tag = node.tagName;
            if (tag === 'STYLE' || (tag === 'LINK' && (node.rel || '').toLowerCase().includes('stylesheet'))) {
              if (!node.hasAttribute('data-fq-dr')) {
                STATE.sheetsDirty = true;
                if (tag === 'LINK') {
                  node.addEventListener('load', () => {
                    STATE.sheetsDirty = true;
                    scheduleFlush();
                  }, { once: true });
                }
              }
            } else {
              STATE.pendingNodes.add(node);
            }
          }
        }
      }
      if (document.styleSheets.length !== STATE.lastSheetCount) {
        STATE.sheetsDirty = true;
      }
      if (STATE.sheetsDirty || STATE.pendingStyles.size || STATE.pendingNodes.size) {
        scheduleFlush();
      }
    });
    STATE.observer.observe(root, {
      childList: true,
      subtree: true,
      attributes: true,
      attributeFilter: ['style'],
    });
  }

  function stopObserver() {
    if (STATE.observer) {
      STATE.observer.disconnect();
      STATE.observer = null;
    }
    if (STATE.rafId) {
      cancelAnimationFrame(STATE.rafId);
      STATE.rafId = 0;
    }
    STATE.pendingNodes.clear();
    STATE.pendingStyles.clear();
  }

  // -------------------------------------------------------------------------
  // 9. Lifecycle: Apply / Live Palette Update / Disable
  // -------------------------------------------------------------------------
  function applyVarsOnly() {
    const vars = STATE.accentTint ? STATE.cfg.varsCssAccent : STATE.cfg.varsCssNeutral;
    setSheetText('vars', vars || '');
    if (STATE.enabled && STATE.mode === 'filter') {
      ensureFilterSvg(STATE.cfg.filterMatrix || '');
    }
  }

  function disableAll() {
    stopObserver();
    setSheetText('vars', '');
    setSheetText('base', '');
    setSheetText('dynamic', '');
    setSheetText('remote', '');
    setSheetText('filter', '');
    removeFilterSvg();
    restoreInlineAndSvg(document);
    clearShadowRoots();
  }

  function applyFull(forceRecompile) {
    const eff = resolveEffective(STATE.cfg);
    const modeChanged = eff.riceMode !== STATE.riceMode || eff.mode !== STATE.mode;
    STATE.enabled = eff.enabled;
    STATE.mode = eff.mode;
    STATE.accentTint = eff.accentTint;
    STATE.riceMode = eff.riceMode;

    if (!STATE.enabled) {
      disableAll();
      return;
    }

    ensureSheets();
    applyVarsOnly();

    if (STATE.mode === 'filter') {
      stopObserver();
      setSheetText('base', '');
      setSheetText('dynamic', '');
      setSheetText('remote', '');
      restoreInlineAndSvg(document);
      clearShadowRoots();
      if (document.documentElement) {
        ensureFilterSvg(STATE.cfg.filterMatrix || '');
      } else {
        document.addEventListener('DOMContentLoaded', () => {
          if (STATE.enabled && STATE.mode === 'filter') {
            ensureFilterSvg(STATE.cfg.filterMatrix || '');
          }
        }, { once: true });
      }
      setSheetText('filter', buildFilterCss(STATE.riceMode));
      return;
    }

    // Dynamic mode
    removeFilterSvg();
    setSheetText('filter', '');
    setSheetText('base', buildBaseCss(STATE.riceMode));

    if (forceRecompile || modeChanged) {
      STATE.colorCache.clear();
      STATE.rawVars.clear();
      STATE.triplets.clear();
      STATE.varAliases.clear();
      // Preserve dual-mode sheetCache on polarity flips so toggling back
      // dark <-> light hits compiled CSS in <1 ms; only wipe cache on explicit
      // reload or mode change (dynamic <-> filter).
      if (forceRecompile || STATE.mode !== 'dynamic') {
        STATE.sheetCache = new WeakMap();
        STATE.lastTokenSigs = { dark: '', light: '' };
        STATE.modeSnapshots = { dark: null, light: null };
      }
      STATE.remoteRequested.clear();
      STATE.remotePending.clear();
      STATE.remoteMedia.clear();
      STATE.remoteBlocks.clear();
      STATE.remoteSheetCount = 0;
      setSheetText('remote', '');
      restoreInlineAndSvg(document);
    }

    if (document.readyState === 'loading') {
      // Zero-flash vars + base are already active; run full scan on DOMContentLoaded
      if (!STATE.dclBound) {
        STATE.dclBound = true;
        document.addEventListener('DOMContentLoaded', () => {
          if (STATE.enabled && STATE.mode === 'dynamic') {
            scanAllStyleSheets();
            scanSubtree(document.documentElement, 800);
            startObserver();
          }
        }, { once: true });
        window.addEventListener('load', () => {
          if (STATE.enabled && STATE.mode === 'dynamic') {
            scanAllStyleSheets();
            scanSubtree(document.body, 500);
          }
        }, { once: true });
      }
    } else {
      scanAllStyleSheets();
      scanSubtree(document.documentElement, 800);
      startObserver();
    }
  }

  // Live API called from Python (ricelive / panel / commands)
  window.__quteDrUpdatePalette = function(varsAccent, varsNeutral, filterMatrix, riceMode) {
    const prevMode = STATE.riceMode;
    STATE.cfg.varsCssAccent = varsAccent;
    STATE.cfg.varsCssNeutral = varsNeutral;
    STATE.cfg.filterMatrix = filterMatrix;
    STATE.cfg.riceMode = riceMode;

    if (!STATE.enabled) {
      STATE.riceMode = riceMode;
      return;
    }
    // Same dark/light polarity: O(1) instant CSS variable swap (<0.5 ms!)
    if (prevMode === riceMode) {
      applyVarsOnly();
      return;
    }
    // Polarity flipped (dark <-> light):
    // 1. Paint the new --fq-* palette variables + base sheet IMMEDIATELY (<1 ms)
    //    so the visible page flips ahead of ThemeWave on frame 0!
    // 2. If we already have a cached snapshot for this polarity, swap it now;
    //    otherwise run the polarity-specific recompile on the next frame so
    //    painting is never blocked.
    if (STATE.mode === 'filter') {
      applyFull(false);
      return;
    }

    const seq = ++STATE.flipSeq;
    const rootThemeSig = () => {
      const de = document.documentElement;
      if (!de) return '';
      return (
        document.styleSheets.length + '|' +
        de.className + '|' +
        (de.hasAttribute('dark') ? '1' : '0') + '|' +
        (de.getAttribute('data-color-mode') || '') + '|' +
        (de.getAttribute('data-theme') || '')
      );
    };
    const beforeSig = rootThemeSig();
    STATE.riceMode = riceMode;
    ensureSheets();
    applyVarsOnly();
    setSheetText('base', buildBaseCss(riceMode));

    const finishFlip = () => {
      if (seq !== STATE.flipSeq || !STATE.enabled || STATE.mode !== 'dynamic') return;
      STATE.colorCache.clear();
      STATE.rawVars.clear();
      STATE.triplets.clear();
      STATE.varAliases.clear();
      STATE.remoteRequested.clear();
      STATE.remotePending.clear();
      STATE.remoteMedia.clear();
      STATE.remoteBlocks.clear();
      STATE.remoteSheetCount = 0;
      setSheetText('remote', '');
      restoreInlineAndSvg(document);
      scanAllStyleSheets();
      scanSubtree(document.documentElement, 800);
      setTimeout(() => {
        if (seq !== STATE.flipSeq || !STATE.enabled || STATE.mode !== 'dynamic') return;
        if (rootThemeSig() !== beforeSig) {
          STATE.sheetCache = new WeakMap();
          STATE.rawVars.clear();
          STATE.triplets.clear();
          STATE.varAliases.clear();
          STATE.lastTokenSigs = { dark: '', light: '' };
          STATE.modeSnapshots[STATE.riceMode] = null;
          scanAllStyleSheets();
          scanSubtree(document.body, 500);
        }
      }, 260);
    };

    const snap = STATE.modeSnapshots[riceMode];
    if (snap && snap.sig === computeSheetsSig(collectDocumentSheets()) && STATE.remoteRequested.size === 0) {
      setSheetText('dynamic', snap.css);
      requestAnimationFrame(() => {
        if (seq !== STATE.flipSeq || !STATE.enabled || STATE.mode !== 'dynamic') return;
        restoreInlineAndSvg(document);
        scanSubtree(document.documentElement, 800);
      });
    } else {
      requestAnimationFrame(() => setTimeout(finishFlip, 0));
    }
  };

  window.__quteDrApplyConfig = function(newCfg) {
    const prevEnabled = STATE.enabled;
    const prevMode = STATE.mode;
    const prevRice = STATE.riceMode;
    STATE.cfg = newCfg;
    const eff = resolveEffective(newCfg);
    if (eff.enabled === prevEnabled && eff.mode === prevMode && eff.riceMode === prevRice) {
      STATE.accentTint = eff.accentTint;
      if (STATE.enabled) applyVarsOnly();
      return;
    }
    applyFull(eff.riceMode !== prevRice || eff.mode !== prevMode || !prevEnabled);
  };

  window.__quteDrStats = function() {
    return {
      host: STATE.host,
      enabled: STATE.enabled,
      mode: STATE.mode,
      riceMode: STATE.riceMode,
      accentTint: STATE.accentTint,
      localSheets: STATE.localSheetCount,
      remoteSheets: STATE.remoteSheetCount,
      inlineCount: STATE.inlineCount,
      shadowCount: STATE.shadowRoots.size,
      lastMs: STATE.lastMs,
    };
  };

  // Run immediately at DocumentCreation (0 ms, before first paint!)
  applyFull(false);
})(__INIT_JSON__);
