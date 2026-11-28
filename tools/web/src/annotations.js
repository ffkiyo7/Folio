// Private annotations (Annotate board): highlights in four colors, numbered when the notes are shown, and the
// floating bar that creates them from a selection. Swift stores them (Folio/Annotations) and hands the list over
// with setAnnotations; they are placed again after every render, and the ones whose text is gone are reported.
import { post } from './bridge.js';
import { root, S } from './state.js';
import { describe, locate, trim } from './anchor.js';
import { commentSelection, isReviewMode } from './comments.js';

const COLORS = ['yellow', 'green', 'blue', 'pink'];
const LABEL = { yellow: '黄色高亮', green: '绿色高亮', blue: '蓝色高亮', pink: '粉色高亮' };
const SKIP = '.cb-tools, .katex-mathml, .ln .g, .doc-date, script, style, #flash, #ann-bar, #ann-layer';

let list = []; // [{id, quote, prefix, suffix, line, color}]
let numbers = false;
let placed = new Map(); // id -> Range, in document order

const supported = () => !!(window.CSS && CSS.highlights && window.Highlight);
// Rendered Markdown and plain text; not code, logs, very large text or diffs.
export const annotatable = () => S.kind === 'markdown' || (S.kind === 'text' && !S.view);

// The document's text as one string, and where each text node starts in it.
const indexText = () => {
  const nodes = [];
  const at = new Map();
  let text = '';
  const walker = document.createTreeWalker(root, NodeFilter.SHOW_TEXT, {
    acceptNode: (n) => (!n.parentElement || n.parentElement.closest(SKIP) ? NodeFilter.FILTER_REJECT : NodeFilter.FILTER_ACCEPT)
  });
  for (let n = walker.nextNode(); n; n = walker.nextNode()) {
    nodes.push({ node: n, start: text.length });
    at.set(n, text.length);
    text += n.data;
  }
  return { text, nodes, at };
};

const offsetOf = (index, container, offset) => {
  if (container.nodeType === 3 && index.at.has(container)) return index.at.get(container) + offset;
  // An element boundary (or a skipped node): the first indexed text node at or after it.
  const point = document.createRange();
  point.setStart(container, offset);
  for (const e of index.nodes) if (point.comparePoint(e.node, 0) >= 0) return e.start;
  return index.text.length;
};

// A text offset as a DOM point; an end on a node boundary stays at the end of the node before.
const pointAt = (index, pos, isEnd) => {
  const ns = index.nodes;
  let lo = 0;
  let hi = ns.length - 1;
  while (lo < hi) {
    const mid = (lo + hi + 1) >> 1;
    if (ns[mid].start < pos || (!isEnd && ns[mid].start === pos)) lo = mid;
    else hi = mid - 1;
  }
  const e = ns[lo];
  return { node: e.node, offset: Math.min(Math.max(pos - e.start, 0), e.node.data.length) };
};

// Where source line `line` starts in the text: the hint for finding a quote that occurs more than once.
const hintFor = (index, blocks, line) => {
  let el = null;
  for (const b of blocks) {
    if (Number(b.dataset.line) <= line) el = b;
    else break;
  }
  if (!el) return 0;
  const walker = document.createTreeWalker(el, NodeFilter.SHOW_TEXT);
  for (let n = walker.nextNode(); n; n = walker.nextNode()) if (index.at.has(n)) return index.at.get(n);
  return 0;
};

const blockOf = (node) => {
  const el = node.nodeType === 1 ? node : node.parentElement;
  return el ? el.closest('[data-line]') : null;
};

// ({items, numbers}) from Swift.
export const setAnnotations = (p) => {
  list = p.items || [];
  numbers = !!p.numbers;
  applyAnnotations();
};

// One highlight per color, registered once and refilled on every change: WebKit doesn't always repaint where a
// replaced highlight was, so a deleted annotation's color would stay on the page.
let sets = null;

export const applyAnnotations = () => {
  if (!supported()) return;
  if (!sets) {
    sets = Object.fromEntries(COLORS.map((c) => [c, new Highlight()]));
    for (const c of COLORS) CSS.highlights.set('folio-ann-' + c, sets[c]);
  }
  for (const c of COLORS) sets[c].clear();
  placed = new Map();
  const found = [];
  const missing = [];
  if (annotatable() && list.length) {
    const index = indexText();
    const blocks = Array.from(root.querySelectorAll('[data-line]'));
    for (const a of list) {
      const at = index.nodes.length ? locate(index.text, a, hintFor(index, blocks, a.line)) : null;
      if (!at) { missing.push(a.id); continue; }
      const s = pointAt(index, at.start, false);
      const e = pointAt(index, at.end, true);
      const r = document.createRange();
      r.setStart(s.node, s.offset);
      r.setEnd(e.node, e.offset);
      (sets[a.color] || sets.yellow).add(r);
      found.push({ id: a.id, start: at.start, range: r, color: a.color });
    }
  }
  found.sort((x, y) => x.start - y.start);
  for (const f of found) placed.set(f.id, f.range);
  drawNumbers(found);
  if (annotatable()) post({ type: 'annotations', found: found.map((f) => f.id), missing });
};

// Numbers after each highlight, matching the cards in the notes panel. They sit in a layer over the page, so
// the document's text (search, copy, anchors) is untouched.
const layer = document.createElement('div');
layer.id = 'ann-layer';
document.body.appendChild(layer);

const drawNumbers = (found) => {
  layer.replaceChildren();
  if (!numbers) return;
  found.forEach((f, i) => {
    const rects = f.range.getClientRects();
    const last = rects[rects.length - 1];
    if (!last) return;
    const n = document.createElement('span');
    n.className = 'ann-no ' + f.color;
    n.textContent = String(i + 1);
    n.style.left = last.right + window.scrollX + 1 + 'px';
    n.style.top = last.top + window.scrollY - 7 + 'px';
    layer.appendChild(n);
  });
};

window.addEventListener('resize', () => { if (numbers && placed.size) applyAnnotations(); });

export const scrollToAnnotation = (id) => {
  const r = placed.get(id);
  if (!r) return;
  const rect = r.getBoundingClientRect();
  window.scrollTo({ top: window.scrollY + rect.top - window.innerHeight * 0.3, behavior: 'smooth' });
};

// The card picked in the notes panel stays picked while the reader is at its passage: once the passage has been
// on screen and scrolls out of view, Swift is told so and drops the pick.
let watched = null; // {id, seen}

const checkWatched = () => {
  const r = watched && placed.get(watched.id);
  if (!r) return;
  const rect = r.getBoundingClientRect();
  if (rect.bottom > 0 && rect.top < window.innerHeight) {
    watched.seen = true;
  } else if (watched.seen) {
    post({ type: 'annotationLeft', id: watched.id });
    watched = null;
  }
};

// (id) from Swift, or null for none.
export const watchAnnotation = (id) => {
  watched = id ? { id, seen: false } : null;
  checkWatched();
};

window.addEventListener('scroll', checkWatched, { passive: true });

// The selection as an annotation: posts it to Swift, which stores it and sends the list back.
export const annotateSelection = (color, withNote) => {
  const sel = window.getSelection();
  if (!sel || sel.isCollapsed || !sel.rangeCount || !annotatable()) return false;
  const r = sel.getRangeAt(0);
  if (!root.contains(r.commonAncestorContainer)) return false;
  const index = indexText();
  const span = trim(index.text, offsetOf(index, r.startContainer, r.startOffset), offsetOf(index, r.endContainer, r.endOffset));
  if (span.end <= span.start) return false;
  const block = blockOf(r.startContainer);
  post({
    type: 'annotate',
    ...describe(index.text, span.start, span.end),
    line: block ? Number(block.dataset.line) : 0,
    color: color || 'yellow',
    withNote: !!withNote
  });
  sel.removeAllRanges();
  return true;
};

// The bar above a mouse selection: four colors, 笔记, 评论 (Markdown), 拷贝.
const bar = document.createElement('div');
bar.id = 'ann-bar';
bar.hidden = true;
bar.setAttribute('role', 'toolbar');
bar.innerHTML = COLORS.map((c) => `<button class="sw ${c}" data-color="${c}" aria-label="${LABEL[c]}" title="${LABEL[c]}"></button>`).join('')
  + '<span class="sep"></span><button class="act" data-act="note">笔记</button>'
  + '<button class="act chip" data-act="comment"><svg aria-hidden="true" width="13" height="13" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.2" stroke-linecap="round" stroke-linejoin="round"><path d="M20 12.5a7.5 7.5 0 0 1-11 6.6L4 20l1.1-4.2A7.5 7.5 0 1 1 20 12.5Z"></path></svg>评论</button>'
  + '<button class="act" data-act="copy">拷贝</button>';
document.body.appendChild(bar);

const hideBar = () => { bar.hidden = true; };

const showBar = () => {
  if (isReviewMode() && S.kind === 'markdown' && !S.view) return hideBar();
  const sel = window.getSelection();
  if (!sel || sel.isCollapsed || !sel.rangeCount || !annotatable() || !sel.toString().trim()) return hideBar();
  const r = sel.getRangeAt(0);
  if (!root.contains(r.commonAncestorContainer)) return hideBar();
  const rect = r.getBoundingClientRect();
  bar.querySelector('[data-act="comment"]').hidden = S.kind !== 'markdown' || !!S.view;
  bar.hidden = false;
  const w = bar.offsetWidth;
  const x = Math.min(Math.max(8, rect.left + rect.width / 2 - w / 2), window.innerWidth - w - 8);
  const y = rect.top > 54 ? rect.top - 46 : rect.bottom + 8;
  bar.style.left = x + 'px';
  bar.style.top = y + 'px';
};

bar.addEventListener('mousedown', (e) => e.preventDefault()); // keep the selection
bar.addEventListener('click', (e) => {
  const b = e.target.closest('button');
  if (!b) return;
  if (b.dataset.color) annotateSelection(b.dataset.color, false);
  else if (b.dataset.act === 'note') annotateSelection('yellow', true);
  else if (b.dataset.act === 'comment') commentSelection();
  else if (b.dataset.act === 'copy') post({ type: 'copySelection' });
  hideBar();
});

document.addEventListener('mouseup', (e) => {
  if (bar.contains(e.target) || e.button !== 0) return;
  setTimeout(showBar, 0);
});
document.addEventListener('selectionchange', () => {
  const sel = window.getSelection();
  if (!sel || sel.isCollapsed) hideBar();
});
window.addEventListener('scroll', hideBar, { passive: true });
document.addEventListener('keydown', (e) => { if (e.key === 'Escape') hideBar(); });

// A click on a highlight selects its card in the notes panel.
document.addEventListener('click', (e) => {
  if (!placed.size || bar.contains(e.target) || e.target.closest('a')) return;
  const sel = window.getSelection();
  if (sel && !sel.isCollapsed) return;
  const pos = document.caretRangeFromPoint(e.clientX, e.clientY);
  if (!pos) return;
  for (const [id, r] of placed) {
    if (r.isPointInRange(pos.startContainer, pos.startOffset)) { post({ type: 'annotationClicked', id }); return; }
  }
});
