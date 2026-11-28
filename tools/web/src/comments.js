// Comments in the file (docs/editing-spec.md §4, Comments board): the text each thread is about is underlined and a
// bubble with its count sits in the margin beside it. Swift reads the threads from the text and sends them with
// setComments; the kani blocks themselves render as hidden anchors (markdown.js) so the bubbles know their block.
import { post } from './bridge.js';
import { root, S } from './state.js';

let list = []; // [{id, line, quote, count, unread, pending}]
let placed = new Map(); // id -> {range, el}

const supported = () => !!(window.CSS && CSS.highlights && window.Highlight);
let marks = null;

const layer = document.createElement('div');
layer.id = 'kani-layer';
document.body.appendChild(layer);

const BUBBLE = '<svg aria-hidden="true" width="13" height="13" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M20 12.5a7.5 7.5 0 0 1-11 6.6L4 20l1.1-4.2A7.5 7.5 0 1 1 20 12.5Z"></path></svg>';

// The block a thread is about: the list item it sits in, else the block right before it.
const targetOf = (anchor) => {
  const parent = anchor.parentElement;
  if (parent && parent.tagName === 'LI') return parent;
  let el = anchor.previousElementSibling;
  while (el && el.classList.contains('kani-anchor')) el = el.previousElementSibling;
  return el || (parent && parent.closest('[data-line]')) || null;
};

// The quote in the block's text, whitespace-insensitive; null when it isn't there (it was edited, or quotes source).
const findQuote = (el, quote) => {
  const q = (quote || '').trim();
  if (!q) return null;
  const nodes = [];
  let text = '';
  const walker = document.createTreeWalker(el, NodeFilter.SHOW_TEXT, {
    acceptNode: (n) => (n.parentElement && n.parentElement.closest('.cb-tools, .katex-mathml') ? NodeFilter.FILTER_REJECT : NodeFilter.FILTER_ACCEPT)
  });
  for (let n = walker.nextNode(); n; n = walker.nextNode()) {
    nodes.push({ node: n, start: text.length });
    text += n.data;
  }
  const pattern = q.split(/\s+/).map((w) => w.replace(/[.*+?^${}()|[\]\\]/g, '\\$&')).join('\\s+');
  const m = new RegExp(pattern).exec(text);
  if (!m) return null;
  const at = (pos, isEnd) => {
    let e = nodes[0];
    for (const x of nodes) {
      if (x.start < pos || (!isEnd && x.start === pos)) e = x;
      else break;
    }
    return { node: e.node, offset: Math.min(Math.max(pos - e.start, 0), e.node.data.length) };
  };
  const s = at(m.index, false);
  const e = at(m.index + m[0].length, true);
  const r = document.createRange();
  r.setStart(s.node, s.offset);
  r.setEnd(e.node, e.offset);
  return r;
};

// ([{id, line, quote, count, unread, pending}]) from Swift.
export const setComments = (items) => {
  list = items || [];
  applyComments();
};

export const applyComments = () => {
  if (supported() && !marks) {
    marks = { open: new Highlight(), pending: new Highlight() };
    CSS.highlights.set('folio-comment', marks.open);
    CSS.highlights.set('folio-comment-done', marks.pending);
  }
  if (marks) { marks.open.clear(); marks.pending.clear(); }
  placed = new Map();
  layer.replaceChildren();
  if (S.kind !== 'markdown' || S.view || !list.length) return;
  const anchors = new Map(Array.from(root.querySelectorAll('.kani-anchor')).map((a) => [Number(a.dataset.kaniLine), a]));
  const article = root.querySelector('.md');
  const right = article ? article.getBoundingClientRect().right : window.innerWidth - 60;
  const taken = [];
  const missing = [];
  for (const c of list) {
    const anchor = anchors.get(c.line);
    const el = anchor && targetOf(anchor);
    if (!el) continue;
    const range = findQuote(el, c.quote);
    if (c.quote && !range) missing.push(c.id);
    if (range && marks) (c.pending ? marks.pending : marks.open).add(range);
    const box = (range && range.getClientRects()[0]) || el.getBoundingClientRect();
    // Bubbles on the same line stack downwards instead of covering each other.
    let top = box.top + window.scrollY + (box.height > 24 ? 0 : (box.height - 22) / 2);
    while (taken.some((t) => Math.abs(t - top) < 24)) top += 26;
    taken.push(top);
    const b = document.createElement('button');
    b.type = 'button';
    b.className = 'kani-bubble' + (c.unread ? ' unread' : '') + (c.pending ? ' pending' : '');
    b.innerHTML = BUBBLE + `<span>${Number(c.count) || 1}</span>`;
    b.title = c.pending ? '已处理，待确认' : '讨论';
    b.setAttribute('aria-label', (c.pending ? '已处理的讨论，' : '讨论，') + `${c.count} 条` + (c.unread ? '，有新回复' : ''));
    b.style.left = Math.min(right + 14, window.innerWidth - 52) + window.scrollX + 'px';
    b.style.top = top + 'px';
    b.addEventListener('click', () => post({ type: 'commentClicked', id: c.id }));
    layer.appendChild(b);
    placed.set(c.id, { range, el, top });
  }
  post({ type: 'commentsPlaced', missing });
};

window.addEventListener('resize', () => { if (list.length) applyComments(); });

export const scrollToComment = (id) => {
  const p = placed.get(id);
  if (!p) return;
  window.scrollTo({ top: p.top - window.innerHeight * 0.3, behavior: 'smooth' });
  p.el.classList.remove('kani-flash');
  void p.el.offsetWidth;
  p.el.classList.add('kani-flash');
  setTimeout(() => p.el.classList.remove('kani-flash'), 1400);
};

// The selection as the start of a new comment: Swift opens the box under it (posts "comment").
export const commentSelection = () => {
  const sel = window.getSelection();
  if (S.kind !== 'markdown' || S.view || !sel || sel.isCollapsed || !sel.rangeCount) return false;
  const r = sel.getRangeAt(0);
  if (!root.contains(r.commonAncestorContainer) || !sel.toString().trim()) return false;
  const start = r.startContainer.nodeType === 1 ? r.startContainer : r.startContainer.parentElement;
  const block = start && start.closest('[data-line]');
  const rect = r.getBoundingClientRect();
  post({
    type: 'comment',
    line: block ? Number(block.dataset.line) : 0,
    quote: sel.toString(),
    x: rect.left, y: rect.top, w: rect.width, h: rect.height
  });
  return true;
};

// A click on underlined text opens its thread.
document.addEventListener('click', (e) => {
  if (!placed.size || e.target.closest('a, .kani-bubble, #ann-bar')) return;
  const sel = window.getSelection();
  if (sel && !sel.isCollapsed) return;
  const pos = document.caretRangeFromPoint(e.clientX, e.clientY);
  if (!pos) return;
  for (const [id, p] of placed) {
    if (p.range && p.range.isPointInRange(pos.startContainer, pos.startOffset)) { post({ type: 'commentClicked', id }); return; }
  }
});
