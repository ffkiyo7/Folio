// In-document search and the hit highlight: an accent band sweeping across the hit's lines, then a wavy
// underline under the keyword.
import { root, S } from './state.js';
import { atBottom, setFollowing } from './follow.js';

// Main board timing in ms: wait for the scroll, band sweep, underline draw (after the band), hold, fade.
const FLASH = { wait: 340, band: 320, line: 380, hold: 1000, fade: 450 };
const MAX_ITEMS = 300;
const MAX_COUNT = 1000;
let matches = []; // {start, end} as {node, offset} in rendered text, or {line, offset} in a line view
const BLOCKS = 'p, li, pre, tr, blockquote, h1, h2, h3, h4, h5, h6, .ln, .pl, dd, dt, td, th';
let matchLen = 0;

const skipText = (node) => {
  const el = node.parentElement;
  return !el || !!el.closest('.cb-tools, .katex-mathml, .ln .g, .doc-date, script, style, #flash');
};

const sectionOf = (node) => {
  let title = '';
  for (const h of root.querySelectorAll('h1, h2, h3, h4, h5, h6')) {
    if (h.compareDocumentPosition(node) & Node.DOCUMENT_POSITION_FOLLOWING) title = h.textContent.trim();
    else break;
  }
  return title;
};

const clean = (s) => s.replace(/\s+/g, ' ');
const snippet = (text, i, len) => {
  const s = Math.max(0, i - 14);
  const end = i + len;
  return {
    before: (s > 0 ? '…' : '') + clean(text.slice(s, i)).trimStart(),
    match: text.slice(i, end),
    after: clean(text.slice(end, end + 40)) + (end + 40 < text.length ? '…' : '')
  };
};

export const search = (q) => {
  matches = [];
  const needle = (q || '').toLowerCase();
  matchLen = needle.length;
  if (!needle) return { count: 0, items: [] };
  const items = [];
  if (S.view) {
    const raw = S.view.raw || [];
    for (let line = 0; line < raw.length && matches.length < MAX_COUNT; line++) {
      const low = raw[line].toLowerCase();
      for (let i = low.indexOf(needle); i !== -1 && matches.length < MAX_COUNT; i = low.indexOf(needle, i + needle.length)) {
        matches.push({ line, offset: i });
        if (items.length < MAX_ITEMS) items.push({ section: '第 ' + (line + 1) + ' 行', ...snippet(raw[line], i, needle.length) });
      }
    }
    return { count: matches.length, items };
  }
  // Matched per block across inline elements, so "a `folio` script" is one run of text. Line breaks
  // inside a paragraph match a space.
  const scan = (run) => {
    const low = run.text.toLowerCase().replace(/\n/g, ' ');
    for (let i = low.indexOf(needle); i !== -1 && matches.length < MAX_COUNT; i = low.indexOf(needle, i + needle.length)) {
      matches.push({ start: positionIn(run, i), end: positionIn(run, i + needle.length) });
      if (items.length < MAX_ITEMS) items.push({ section: sectionOf(run.parts[0].node), ...snippet(run.text, i, needle.length) });
    }
  };
  const walker = document.createTreeWalker(root, NodeFilter.SHOW_TEXT);
  let run = null;
  let node;
  while ((node = walker.nextNode()) && matches.length < MAX_COUNT) {
    if (skipText(node)) continue;
    const block = node.parentElement.closest(BLOCKS) || root;
    if (!run || run.block !== block) {
      if (run) scan(run);
      run = { block, parts: [], text: '' };
    }
    run.parts.push({ node, start: run.text.length });
    run.text += node.nodeValue;
  }
  if (run && matches.length < MAX_COUNT) scan(run);
  return { count: matches.length, items };
};

// The text node and offset at character `i` of a run.
const positionIn = (run, i) => {
  let k = run.parts.length - 1;
  while (k > 0 && run.parts[k].start > i) k--;
  return { node: run.parts[k].node, offset: i - run.parts[k].start };
};

// A Range over `len` characters starting at `offset` within el's text, crossing span boundaries.
const rangeIn = (el, offset, len) => {
  const walker = document.createTreeWalker(el, NodeFilter.SHOW_TEXT);
  const range = document.createRange();
  let pos = 0;
  let started = false;
  let node;
  while ((node = walker.nextNode())) {
    if (skipText(node)) continue;
    const n = node.nodeValue.length;
    if (!started && offset < pos + n) { range.setStart(node, offset - pos); started = true; }
    if (started && offset + len <= pos + n) { range.setEnd(node, offset + len - pos); return range; }
    pos += n;
  }
  return null;
};

const visibleText = (el) => {
  const walker = document.createTreeWalker(el, NodeFilter.SHOW_TEXT);
  let out = '';
  let node;
  while ((node = walker.nextNode())) if (!skipText(node)) out += node.nodeValue;
  return out;
};

const rowElement = (line) => {
  if (S.view && S.view.virtual) S.view.draw();
  const row = root.querySelector(`.ln[data-line="${line}"] .c`);
  return row;
};

const rangeForMatch = (m) => {
  if (m.start) {
    if (!m.start.node.isConnected || !m.end.node.isConnected) return null;
    const r = document.createRange();
    r.setStart(m.start.node, m.start.offset);
    r.setEnd(m.end.node, m.end.offset);
    return r;
  }
  const row = rowElement(m.line);
  return row ? rangeIn(row, m.offset, matchLen) : null;
};

let flashTimers = [];
export const clearFlash = () => {
  flashTimers.forEach(clearTimeout);
  flashTimers = [];
  const old = document.getElementById('flash');
  if (old) old.remove();
};

// The document is about to be replaced: matches point at nodes that are going away.
export const clearSearch = () => {
  matches = [];
  clearFlash();
};

const wave = (w) => {
  let d = 'M0 2.5';
  for (let x = 0, up = true; x < w; x += 3, up = !up) d += ' q1.5 ' + (up ? '-2.2' : '2.2') + ' 3 0';
  return d;
};

// Accent band sweeping across the line(s) of the hit, then a wavy underline drawn under the keyword.
const flashRange = (range, scroll) => {
  clearFlash();
  const rects = Array.from(range.getClientRects()).filter((r) => r.width > 0);
  if (!rects.length) return;
  const block = (range.startContainer.parentElement || root).closest(BLOCKS) || range.startContainer.parentElement;
  const blockRange = document.createRange();
  blockRange.selectNodeContents(block);
  const lineRects = Array.from(blockRange.getClientRects()).filter((r) => r.width > 0);
  const sx = window.scrollX;
  const sy = window.scrollY;
  // One band per visual line the hit sits on, spanning that line's text.
  const rows = rects.map((mr) => {
    const mid = mr.top + mr.height / 2;
    const same = lineRects.filter((r) => r.top <= mid && r.bottom >= mid);
    const left = Math.min(mr.left, ...same.map((r) => r.left));
    const right = Math.max(mr.right, ...same.map((r) => r.right));
    return { x: left - 8 + sx, y: mr.top - 4 + sy, w: right - left + 16, h: mr.height + 8 };
  });
  const bx = Math.min(...rows.map((r) => r.x));
  const by = Math.min(...rows.map((r) => r.y));
  const bw = Math.max(...rows.map((r) => r.x + r.w)) - bx;
  const bh = Math.max(...rows.map((r) => r.y + r.h)) - by;

  const el = document.createElement('div');
  el.id = 'flash';
  el.style.cssText = `left:${bx}px;top:${by}px;width:${bw}px;height:${bh}px`;
  const band = document.createElement('div');
  band.className = 'band';
  for (const r of rows) {
    const f = document.createElement('div');
    f.className = 'fill';
    f.style.cssText = `left:${r.x - bx}px;top:${r.y - by}px;width:${r.w}px;height:${r.h}px`;
    band.appendChild(f);
  }
  el.appendChild(band);
  for (const r of rects) {
    const w = Math.max(6, Math.round(r.width));
    const line = document.createElement('div');
    line.className = 'wave';
    line.style.cssText = `left:${r.left + sx - bx}px;top:${r.bottom + sy - by}px;width:${w}px`;
    line.innerHTML = `<svg width="${w}" height="5" viewBox="0 0 ${w} 5" fill="none"><path d="${wave(w)}" stroke="currentColor" stroke-width="1.4" stroke-linecap="round" stroke-linejoin="round"/></svg>`;
    el.appendChild(line);
  }
  document.body.appendChild(el);
  el.style.setProperty('--band', FLASH.band + 'ms');
  el.style.setProperty('--line', FLASH.line + 'ms');
  el.style.setProperty('--fade', FLASH.fade + 'ms');

  if (scroll) {
    const top = by - window.innerHeight * 0.35;
    const visible = by > sy + 60 && by + bh < sy + window.innerHeight - 60;
    if (!visible) window.scrollTo({ top: Math.max(0, top), behavior: 'smooth' });
  }
  const shown = FLASH.wait + FLASH.band + FLASH.line + FLASH.hold;
  flashTimers = [
    setTimeout(() => el.classList.add('on'), FLASH.wait),
    setTimeout(() => el.classList.add('out'), shown),
    setTimeout(clearFlash, shown + FLASH.fade + 50)
  ];
};

export const pick = (i) => {
  const m = matches[i];
  if (!m) return;
  if (m.line !== undefined) {
    S.view.scrollToLine(m.line, window.innerHeight * 0.35);
    if (S.kind === 'log') setFollowing(atBottom());
  }
  const r = rangeForMatch(m);
  if (r) flashRange(r, m.line === undefined);
};

// Marks the first occurrence of `query` on source line `line` (folder search picks).
export const reveal = ({ line, query }) => {
  const needle = (query || '').toLowerCase();
  if (!needle) return;
  matchLen = needle.length;
  if (S.view || S.kind === 'text') {
    const raw = S.view ? S.view.raw : S.lines;
    const i = (raw[line] || '').toLowerCase().indexOf(needle);
    if (S.view) {
      S.view.scrollToLine(line, window.innerHeight * 0.35);
      const row = rowElement(line);
      const r = row && i >= 0 ? rangeIn(row, i, needle.length) : null;
      if (r) flashRange(r, false);
      return;
    }
    const el = root.querySelector(`.pl[data-line="${line}"]`);
    const r = el && i >= 0 ? rangeIn(el, i, needle.length) : null;
    if (r) flashRange(r, true);
    return;
  }
  // Markdown: the innermost block whose source range holds the line, then the hit inside it.
  let block = null;
  for (const el of root.querySelectorAll('[data-line]')) {
    const a = Number(el.dataset.line);
    const b = Number(el.dataset.lineEnd || a + 1);
    if (a <= line && line < b) block = el;
    else if (a > line) break;
  }
  const scope = block || root;
  const text = visibleText(scope).toLowerCase();
  const i = text.indexOf(needle);
  const r = i >= 0 ? rangeIn(scope, i, needle.length) : null;
  if (r) flashRange(r, true);
  else if (block) block.scrollIntoView({ block: 'center' });
};
