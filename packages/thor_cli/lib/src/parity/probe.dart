/// The scripts that measure a page. The same ones run on the original and
/// on the Thor page: numbers of two different probes don't compare.
library;

/// Leaves the page still: no animation, every lazy image loaded, whatever
/// appears on scroll shown, back at the top.
const settleScript = r'''
(async () => {
  const limit = (p, ms) => Promise.race([p, new Promise((r) => setTimeout(r, ms))]);
  const frame = () => limit(new Promise((r) => requestAnimationFrame(() => r())), 100);
  if (!document.getElementById('thor-still')) {
    const s = document.createElement('style');
    s.id = 'thor-still';
    s.textContent = '*,*::before,*::after{animation-duration:0s!important;' +
      'animation-delay:0s!important;transition:none!important;' +
      'scroll-behavior:auto!important;caret-color:transparent!important}';
    document.head.append(s);
  }
  for (const v of document.querySelectorAll('video')) v.pause();
  for (const i of document.images) i.loading = 'eager';
  const step = innerHeight;
  for (let y = 0; y < document.documentElement.scrollHeight; y += step) {
    scrollTo(0, y);
    await frame();
  }
  scrollTo(0, 0);
  await limit(document.fonts.ready, 4000);
  await limit(Promise.all([...document.images].map((i) => i.decode().catch(() => {}))), 6000);
  await frame();
  await frame();
  return document.documentElement.scrollHeight;
})()
''';

/// What the page shows, as JSON: its anchors (texts, images, icons, fields,
/// painted empty boxes) in document order, and the elements around them.
const probeScript = r'''
(() => {
  const round = (v) => Math.round(v * 10) / 10;
  const px = (v) => round(parseFloat(v) || 0);
  // Colors as the screen has them: `oklch()`, `color-mix()` and hex compare.
  const cv = document.createElement('canvas');
  cv.width = cv.height = 1;
  const cx = cv.getContext('2d', { willReadFrequently: true });
  const seen = new Map();
  const color = (c) => {
    if (seen.has(c)) return seen.get(c);
    cx.clearRect(0, 0, 1, 1);
    cx.fillStyle = '#0000';
    cx.fillStyle = c;
    cx.fillRect(0, 0, 1, 1);
    const [r, g, b, a] = cx.getImageData(0, 0, 1, 1).data;
    const h = (n) => n.toString(16).padStart(2, '0');
    const out = a === 0 ? '' : '#' + h(r) + h(g) + h(b) + (a === 255 ? '' : h(a));
    seen.set(c, out);
    return out;
  };
  const els = [], index = new Map(), styles = new Map();
  const cs = (e) => {
    let s = styles.get(e);
    if (!s) styles.set(e, (s = getComputedStyle(e)));
    return s;
  };
  const rect = (r) => [round(r.left + scrollX), round(r.top + scrollY), round(r.width), round(r.height)];
  const sides = (s, a, b) => ['Top', 'Right', 'Bottom', 'Left'].map((k) => px(s[a + k + b]));
  const shadow = (s) => s.boxShadow === 'none' ? '' : s.boxShadow
    .replace(/(rgba?|oklch|oklab|color|color-mix|lab|lch|hsla?)\((?:[^()]|\([^()]*\))*\)/g, (c) => color(c) || 'none')
    .split(/,\s*(?![^(]*\))/).filter((x) => !x.startsWith('none')).join(', ');
  // The color behind an element: a white border on white is not seen.
  const behind = (e) => {
    for (let x = e.parentElement; x; x = x.parentElement) {
      if (cs(x).backgroundImage !== 'none') return '';
      const c = color(cs(x).backgroundColor);
      if (c !== '') return c;
    }
    return '#ffffff';
  };
  const borders = (e, s) => ['Top', 'Right', 'Bottom', 'Left'].map((k) => {
    const c = color(s['border' + k + 'Color']);
    return s['border' + k + 'Style'] === 'none' || c === '' || c === behind(e) ? 0 : px(s['border' + k + 'Width']);
  });
  const painted = (e, s) => color(s.backgroundColor) !== '' || s.backgroundImage !== 'none' ||
    shadow(s) !== '' || borders(e, s).some((x) => x > 0);
  // `50%` is of the box, not 50 px.
  const radius = (s, r) => s.borderTopLeftRadius.includes('%')
    ? round(parseFloat(s.borderTopLeftRadius) / 100 * Math.min(r.width, r.height)) : px(s.borderTopLeftRadius);
  const add = (e) => {
    if (!e || e === document.documentElement) return -1;
    if (index.has(e)) return index.get(e);
    const parent = add(e.parentElement);
    const s = cs(e);
    const bw = borders(e, s);
    const i = els.length;
    index.set(e, i);
    const flow = /flex|grid/.test(s.display);
    const cls = typeof e.className === 'string' ? e.className : '';
    els.push({
      p: parent, tag: e.tagName.toLowerCase(), cls: cls.slice(0, 160),
      w: e.getAttribute('data-thor') || undefined,
      src: e.getAttribute('data-thor-src') || undefined,
      at: e.getAttribute('data-thor-at') || undefined,
      r: rect(e.getBoundingClientRect()),
      d: s.display, dir: flow ? (s.display.includes('grid') ? 'grid' : s.flexDirection) : undefined,
      gap: flow ? [px(s.rowGap), px(s.columnGap)] : undefined,
      pad: sides(s, 'padding', ''), mar: sides(s, 'margin', ''),
      paint: painted(e, s) || undefined,
      bg: color(s.backgroundColor), img: s.backgroundImage === 'none' ? undefined : 1,
      bw, bc: bw.some((x) => x > 0) ? color(s['border' + ['Top', 'Right', 'Bottom', 'Left'][bw.findIndex((x) => x > 0)] + 'Color']) : '',
      rad: radius(s, e.getBoundingClientRect()), sh: shadow(s), op: parseFloat(s.opacity),
    });
    return i;
  };
  const inline = (e) => /^(inline|contents)$/.test(cs(e).display);
  const shown = (e) => e.checkVisibility({ visibilityProperty: true, opacityProperty: true });
  const anchors = [], blocks = new Map();
  const leaf = new Set(['img', 'svg', 'video', 'canvas', 'iframe', 'input', 'select', 'textarea', 'picture']);
  const visit = (e) => {
    const tag = e.tagName.toLowerCase();
    if (/^(script|style|template|noscript|thor-inspect|thor-overlay)$/.test(tag)) return;
    if (tag === 'picture') { for (const k of e.children) visit(k); return; }
    if (tag !== 'body' && !shown(e) && cs(e).display !== 'contents') return;
    if (leaf.has(tag)) {
      const r = e.getBoundingClientRect();
      if (r.width < 2 || r.height < 2 || (tag === 'input' && e.type === 'hidden')) return;
      const name = tag === 'img' ? (e.alt || '') : tag === 'svg' ? '' :
        (e.getAttribute('aria-label') || e.placeholder || e.name || '');
      anchors.push({ k: tag === 'svg' ? 'icon' : tag === 'img' ? 'image' : tag, t: name.trim(), e: add(e), r: rect(r) });
      return;
    }
    let kids = 0;
    for (const n of e.childNodes) {
      if (n.nodeName === 'BR') {
        let b = e;
        while (b !== document.body && inline(b)) b = b.parentElement;
        blocks.get(b)?.nodes.push(n);
        continue;
      }
      if (n.nodeType === 1) { kids++; visit(n); continue; }
      if (n.nodeType !== 3 || !n.data.trim()) continue;
      kids++;
      let b = e;
      while (b !== document.body && inline(b)) b = b.parentElement;
      let a = blocks.get(b);
      if (!a) {
        const s = cs(e);
        a = { k: 'text', t: '', e: add(e), nodes: [], s: {
          fontSize: px(s.fontSize), lineHeight: s.lineHeight === 'normal' ? 0 : px(s.lineHeight),
          fontWeight: +s.fontWeight, fontFamily: s.fontFamily.split(',')[0].replace(/["']/g, '').trim(),
          color: color(s.color), letterSpacing: s.letterSpacing === 'normal' ? 0 : Math.round(parseFloat(s.letterSpacing) * 100) / 100,
          textTransform: s.textTransform, textDecoration: s.textDecorationLine, fontStyle: s.fontStyle } };
        blocks.set(b, a);
        anchors.push(a);
      }
      a.nodes.push(n);
      // A line drawn by an inline ancestor (a link around the text) is seen
      // on the text too, but its own computed value says `none`.
      for (let x = e; a.s.textDecoration === 'none'; x = x.parentElement) {
        a.s.textDecoration = cs(x).textDecorationLine;
        if (x === b) break;
      }
    }
    if (kids === 0 && painted(e, cs(e))) {
      const r = e.getBoundingClientRect();
      if (r.width >= 1 && r.height >= 1) anchors.push({ k: 'box', t: '', e: add(e), r: rect(r) });
    }
  };
  visit(document.body);
  const range = document.createRange();
  const out = [];
  for (const a of anchors) {
    if (a.nodes) {
      let l = 1e9, t = 1e9, r = -1e9, b = -1e9, text = '';
      const lines = new Set();
      for (const n of a.nodes) {
        if (n.nodeName === 'BR') { text += ' '; continue; }
        range.selectNodeContents(n);
        for (const q of range.getClientRects()) {
          if (q.width < 0.5) continue;
          l = Math.min(l, q.left); t = Math.min(t, q.top);
          r = Math.max(r, q.right); b = Math.max(b, q.bottom);
          lines.add(Math.round(q.bottom / 4));
        }
        text += n.data;
      }
      delete a.nodes;
      if (r - l < 2 || b - t < 2) continue;
      a.t = text.replace(/\s+/g, ' ').trim();
      a.r = rect({ left: l, top: t, width: r - l, height: b - t });
      a.n = lines.size;
    }
    // Kept off the screen (a skip link until it gets the focus).
    if (a.r[1] + a.r[3] <= 0 || a.r[0] + a.r[2] <= 0) continue;
    out.push(a);
  }
  const d = document.documentElement;
  return { width: innerWidth, height: d.scrollHeight, overflowX: d.scrollWidth > d.clientWidth + 1,
    title: document.title, anchors: out, els };
})()
''';

/// Compares two screenshots (`THOR_A`, `THOR_B`: base64 PNGs, replaced) in a
/// page's canvas: the share of pixels that differ by more than 2 %, for the
/// page and per band, and the picture of one band (original | Thor).
String comparePixelsScript(
  String original,
  String thor, {
  int band = 700,
  int? picture,
}) =>
    '''
(async () => {
  const load = async (b) => createImageBitmap(await (await fetch('data:image/png;base64,' + b)).blob());
  const [a, b] = await Promise.all([load('$original'), load('$thor')]);
  const w = Math.max(a.width, b.width), h = Math.max(a.height, b.height), band = $band;
  const read = (i, y, n) => {
    const c = new OffscreenCanvas(w, n), x = c.getContext('2d', { willReadFrequently: true });
    x.fillStyle = '#f0f'; x.fillRect(0, 0, w, n); x.drawImage(i, 0, -y);
    return x.getImageData(0, 0, w, n).data;
  };
  let total = 0; const bands = [];
  for (let y = 0; y < h; y += band) {
    const n = Math.min(band, h - y), p = read(a, y, n), q = read(b, y, n);
    let bad = 0;
    for (let i = 0; i < p.length; i += 4) {
      if (Math.abs(p[i] - q[i]) > 5 || Math.abs(p[i + 1] - q[i + 1]) > 5 || Math.abs(p[i + 2] - q[i + 2]) > 5) bad++;
    }
    total += bad; bands.push({ y, percent: +(100 * bad / (w * n)).toFixed(2) });
  }
  const worst = bands.reduce((m, x) => x.percent > m.percent ? x : m, bands[0]);
  const y = ${picture ?? 'worst.y'};
  const c = new OffscreenCanvas(w * 2 + 16, band), x = c.getContext('2d');
  x.fillStyle = '#f0f'; x.fillRect(0, 0, c.width, band);
  x.drawImage(a, 0, -y); x.clearRect(w, 0, 16, band); x.drawImage(b, w + 16, -y);
  const bytes = new Uint8Array(await (await c.convertToBlob({ type: 'image/png' })).arrayBuffer());
  let s = ''; for (let i = 0; i < bytes.length; i += 8192) s += String.fromCharCode(...bytes.subarray(i, i + 8192));
  return { percent: +(100 * total / (w * h)).toFixed(2), heights: [a.height, b.height], bands, y, image: btoa(s) };
})()
''';
