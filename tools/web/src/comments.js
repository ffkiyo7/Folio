// Review Mode & in-page kani comments (docs/review-mode-spec.md §1, §3.4):
// - When review mode is OFF: completely clean reading view (zero marks, zero pins).
// - When review mode is ON: rounded multi-line mark fills above `.md` text (visible over code blocks & tables),
//   participant avatar clusters docked in the right margin, non-focus-stealing single-button "评论" bubble on
//   selection, image/codeblock hover triggers, cross-block & element quote location, and scroll-to-dismiss popover.
import { post, esc } from './bridge.js';
import { root, S } from './state.js';
import {
  mergeLineRects,
  parseQuoteSpec,
  matchQuoteInText,
  extractFilename,
  matchImageIndex,
  buildParticipants
} from './comments-core.js';

let reviewMode = false;
let list = []; // [{id, line, quote, count, unread, pending, authors, working, me}]
let userAvatar = null;
let activeId = null;
let placed = new Map(); // id -> {target, el, top}
let markHits = []; // [{id, rect}] in paint order (hit-tested in reverse so latest wins)
let contextTarget = null; // {kind: 'image'|'code', el, line, ...} for right-click without selection
let popoverScrollAnchor = null;
let rafScheduled = false;
let observedArticle = null;

export const isReviewMode = () => reviewMode;

// Layers inside #kani-layer: #kani-marks above .md (pointer-events: none), #kani-pins above that.
const layer = document.createElement('div');
layer.id = 'kani-layer';
const marksLayer = document.createElement('div');
marksLayer.id = 'kani-marks';
const pinsLayer = document.createElement('div');
pinsLayer.id = 'kani-pins';
layer.appendChild(marksLayer);
layer.appendChild(pinsLayer);
document.body.appendChild(layer);

const BUBBLE_ICON = '<svg aria-hidden="true" width="13" height="13" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.1" stroke-linecap="round" stroke-linejoin="round"><path d="M20 12.5a7.5 7.5 0 0 1-11 6.6L4 20l1.1-4.2A7.5 7.5 0 1 1 20 12.5Z"></path></svg>';
const CHECK_ICON = '<svg aria-hidden="true" width="11" height="11" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.8" stroke-linecap="round" stroke-linejoin="round"><polyline points="20 6 9 17 4 12"></polyline></svg>';

const AGENT_SVGS = {
  // Claude starburst
  claude: '<svg aria-hidden="true" width="11" height="11" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.5" stroke-linecap="round"><path d="M12 3v18M3 12h18M5.6 5.6l12.8 12.8M18.4 5.6L5.6 18.4"/></svg>',
  // Codex / OpenAI geometric hexagon knot
  codex: '<svg aria-hidden="true" width="11" height="11" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.2" stroke-linejoin="round"><polygon points="12 2.5 20.2 7.25 20.2 16.75 12 21.5 3.8 16.75 3.8 7.25"/><circle cx="12" cy="12" r="2.8"/></svg>',
  // Gemini / Antigravity 4-point sparkle
  gemini: '<svg aria-hidden="true" width="11" height="11" viewBox="0 0 24 24" fill="currentColor"><path d="M12 2c.7 5.2 4.8 9.3 10 10-5.2.7-9.3 4.8-10 10-.7-5.2-4.8-9.3-10-10 5.2-.7 9.3-4.8 10-10Z"/></svg>',
  // Cursor pointer
  cursor: '<svg aria-hidden="true" width="11" height="11" viewBox="0 0 24 24" fill="currentColor"><path d="M5.5 3.2 19 11.4l-6.1 1.6-2.8 5.8-4.6-15.6Z"/></svg>'
};

// Non-focus-stealing single-button "评论" bubble shown beside a selection in review mode (D7).
const selBtn = document.createElement('button');
selBtn.id = 'kani-sel-btn';
selBtn.type = 'button';
selBtn.hidden = true;
selBtn.innerHTML = BUBBLE_ICON + '<span>评论</span>';
selBtn.addEventListener('mousedown', (e) => e.preventDefault()); // preserve selection & focus for ⌘C
selBtn.addEventListener('click', (e) => {
  e.stopPropagation();
  commentSelection();
  hideSelBtn();
});
document.body.appendChild(selBtn);

const hideSelBtn = () => { selBtn.hidden = true; };

// Floating hover trigger at top-right of standalone <img> in review mode (never mutates <p> DOM).
const imgBtn = document.createElement('button');
imgBtn.id = 'kani-img-btn';
imgBtn.type = 'button';
imgBtn.hidden = true;
imgBtn.title = '评论图片';
imgBtn.setAttribute('aria-label', '评论图片');
imgBtn.innerHTML = BUBBLE_ICON;
let hoveredImg = null;
imgBtn.addEventListener('mousedown', (e) => e.preventDefault());
imgBtn.addEventListener('click', (e) => {
  e.stopPropagation();
  if (hoveredImg) emitImageComment(hoveredImg);
  hideImgBtn();
});
document.body.appendChild(imgBtn);

const hideImgBtn = () => {
  imgBtn.hidden = true;
  hoveredImg = null;
};

// MARK: Anchor & Quote Location

// The block a thread is about: the list item it sits in, else the block right before it.
const targetOf = (anchor) => {
  const parent = anchor.parentElement;
  if (parent && parent.tagName === 'LI') return parent;
  let el = anchor.previousElementSibling;
  while (el && el.classList.contains('kani-anchor')) el = el.previousElementSibling;
  return el || (parent && parent.closest('[data-line]')) || null;
};

const isLookbackBlock = (b) => !b.classList.contains('kani-anchor') && !b.classList.contains('doc-date');

// The lookback window for `el`: from the `maxPrev`-th `[data-line]` block before it in document order (not
// counting the lists and items it is inside) to the end of `el`. A list item's window reaches the paragraph
// before its list, and a nested item's its parent item's text.
const lookbackStart = (el, maxPrev = 8) => {
  const article = el.closest('.md') || root;
  const all = Array.from(article.querySelectorAll('[data-line]')).filter(isLookbackBlock);
  let k = all.indexOf(el);
  if (k <= 0) return el;
  let n = 0;
  while (k > 0 && n < maxPrev) {
    k--;
    if (!all[k].contains(el)) n++;
  }
  return all[k];
};

const skipText = (n) => n.parentElement && n.parentElement.closest('.cb-tools, .katex-mathml, .kani-anchor');

// A continuous text index over the text from the start of `from` to the end of `to`, with a virtual ' ' where
// one block ends and the next begins, so a match can cross from an <h2> into a <p>. `anchorStart` is where the
// text of `anchor` begins.
const indexRange = (from, to, anchor) => {
  const span = document.createRange();
  span.setStartBefore(from);
  span.setEndAfter(to);
  const nodes = [];
  let text = '';
  let block = null;
  let anchorStart = -1;
  const walker = document.createTreeWalker(span.commonAncestorContainer, NodeFilter.SHOW_TEXT, {
    acceptNode: (n) => (skipText(n) || !span.intersectsNode(n) ? NodeFilter.FILTER_REJECT : NodeFilter.FILTER_ACCEPT)
  });
  for (let n = walker.nextNode(); n; n = walker.nextNode()) {
    const b = n.parentElement && n.parentElement.closest('[data-line]');
    if (b !== block) {
      if (block && text.length > 0 && !/\s$/.test(text)) text += ' '; // virtual block boundary space
      block = b;
    }
    if (anchorStart < 0 && anchor && anchor.contains(n)) anchorStart = text.length;
    nodes.push({ node: n, start: text.length, end: text.length + n.data.length });
    text += n.data;
  }
  return { text, nodes, anchorStart: anchorStart < 0 ? text.length : anchorStart };
};

const indexBlocks = (blocks) => indexRange(blocks[0], blocks[blocks.length - 1], null);

const rangeFromMatch = (index, match) => {
  const ns = index.nodes;
  if (!ns.length) return null;
  const startPoint = (pos) => {
    for (const x of ns) {
      if (pos < x.end) {
        const clamped = Math.max(pos, x.start);
        return { node: x.node, offset: Math.min(clamped - x.start, x.node.data.length) };
      }
    }
    const last = ns[ns.length - 1];
    return { node: last.node, offset: last.node.data.length };
  };
  const endPoint = (pos) => {
    let best = ns[0];
    for (const x of ns) {
      if (x.start < pos) best = x;
      else break;
    }
    return { node: best.node, offset: Math.min(Math.max(pos - best.start, 0), best.node.data.length) };
  };
  const s = startPoint(match.start);
  const e = endPoint(match.end);
  const r = document.createRange();
  r.setStart(s.node, s.offset);
  r.setEnd(e.node, e.offset);
  return r;
};

// Locate a thread's quote on the page: returns { type: 'range', range } | { type: 'element', element } | null.
const findQuote = (el, quote) => {
  const spec = parseQuoteSpec(quote);
  if (!spec) return null;

  // 1. Image or codeblock element anchor
  if (spec.kind === 'image') {
    const imgs = Array.from(el.querySelectorAll('img'));
    if (!imgs.length) return null;
    const candidates = imgs.map((img) => ({
      alt: img.getAttribute('alt') || '',
      filename: extractFilename(img.getAttribute('src') || img.src || '')
    }));
    const idx = matchImageIndex(candidates, spec.label);
    return idx >= 0 ? { type: 'element', element: imgs[idx] } : null;
  }
  if (spec.kind === 'code') {
    const cb = el.classList.contains('codeblock') ? el : el.querySelector('.codeblock');
    return cb ? { type: 'element', element: cb } : null;
  }

  // 2. Single-block match first (fast path; for head-tail anchor require non-partial match to stop here)
  const singleIdx = indexBlocks([el]);
  const singleHit = matchQuoteInText(singleIdx.text, spec);
  if (singleHit && !singleHit.partial) {
    const r = rangeFromMatch(singleIdx, singleHit);
    if (r) return { type: 'range', range: r };
  }

  // 3. Multi-block lookback (up to 8 blocks before it in document order) for cross-block selections & head-tail
  // anchors. The match has to end in the anchor block: the same words in an earlier paragraph aren't it.
  const from = lookbackStart(el, 8);
  if (from !== el) {
    const multiIdx = indexRange(from, el, el);
    const multiHit = matchQuoteInText(multiIdx.text, spec, multiIdx.anchorStart);
    if (multiHit) {
      const r = rangeFromMatch(multiIdx, multiHit);
      if (r) return { type: 'range', range: r };
    }
  } else if (singleHit) {
    // Anchor whose head fell outside a single-block window: still highlight matched tail.
    const r = rangeFromMatch(singleIdx, singleHit);
    if (r) return { type: 'range', range: r };
  }

  return null;
};

// MARK: Codeblock review button injection

const syncCodeblockTriggers = () => {
  const article = root.querySelector('.md');
  if (!article) return;
  for (const tools of article.querySelectorAll('.codeblock > .cb-tools')) {
    if (tools.querySelector('.cb-comment')) continue;
    const btn = document.createElement('button');
    btn.className = 'cb-comment';
    btn.type = 'button';
    btn.setAttribute('aria-label', '评论代码块');
    btn.title = '评论代码块';
    btn.innerHTML = BUBBLE_ICON;
    tools.insertBefore(btn, tools.firstChild);
  }
};

// MARK: Rendering Marks & Avatar Clusters

const buildAvatarHTML = (p) => {
  const workingCls = p.working ? ' working' : '';
  if (p.isMe && userAvatar) {
    return `<span class="kani-av kani-av-me${workingCls}" title="${esc(p.name)}"><img src="${esc(userAvatar)}" alt=""></span>`;
  }
  if (!p.isMe && AGENT_SVGS[p.brand]) {
    return `<span class="kani-av kani-av-${p.brand}${workingCls}" title="${esc(p.name)}">${AGENT_SVGS[p.brand]}</span>`;
  }
  const initial = esc((p.name || '?').slice(0, 1).toUpperCase());
  const cls = p.isMe ? 'kani-av-me' : 'kani-av-other';
  return `<span class="kani-av ${cls}${workingCls}" title="${esc(p.name)}">${initial}</span>`;
};

// Elements that scroll sideways on their own: a highlight inside one is cut to what it shows.
const SCROLLERS = '.codeblock pre, .table-wrap, .katex-display';

// The line boxes of the text in `range`, never the border box of an element it wholly contains (which
// Range.getClientRects also returns, and which would paint a whole paragraph as one block). Each text node's
// boxes are cut to the scrolling element it is in.
const textRects = (range) => {
  const out = [];
  const container = range.commonAncestorContainer;
  const nodes = [];
  if (container.nodeType === 3) {
    nodes.push(container);
  } else {
    const walker = document.createTreeWalker(container, NodeFilter.SHOW_TEXT, {
      acceptNode: (n) => (skipText(n) || !range.intersectsNode(n) ? NodeFilter.FILTER_REJECT : NodeFilter.FILTER_ACCEPT)
    });
    for (let n = walker.nextNode(); n; n = walker.nextNode()) nodes.push(n);
  }
  for (const n of nodes) {
    const sub = document.createRange();
    sub.selectNodeContents(n);
    if (n === range.startContainer) sub.setStart(n, range.startOffset);
    if (n === range.endContainer) sub.setEnd(n, range.endOffset);
    if (sub.collapsed) continue;
    const scroller = n.parentElement && n.parentElement.closest(SCROLLERS);
    const clip = scroller ? scroller.getBoundingClientRect() : null;
    for (const r of sub.getClientRects()) {
      if (!clip) { out.push(r); continue; }
      const left = Math.max(r.left, clip.left), right = Math.min(r.right, clip.right);
      const top = Math.max(r.top, clip.top), bottom = Math.min(r.bottom, clip.bottom);
      if (right > left && bottom > top) out.push({ left, top, right, bottom, width: right - left, height: bottom - top });
    }
  }
  return out;
};

const clearOverlays = () => {
  placed = new Map();
  markHits = [];
  marksLayer.replaceChildren();
  pinsLayer.replaceChildren();
  hideImgBtn();
};

export const applyComments = () => {
  clearOverlays();
  if (S.kind !== 'markdown' || S.view) {
    hideSelBtn();
    return;
  }
  syncCodeblockTriggers();
  ensureArticleObserver();

  // Compute quoteMissing even when review mode is off (so inspector cards still know).
  const anchors = new Map(Array.from(root.querySelectorAll('.kani-anchor')).map((a) => [Number(a.dataset.kaniLine), a]));
  const missing = [];

  if (!reviewMode || !list.length) {
    if (list.length) {
      for (const c of list) {
        const anchor = anchors.get(c.line);
        const el = anchor && targetOf(anchor);
        if (!el) continue;
        const found = c.quote ? findQuote(el, c.quote) : null;
        if (c.quote && !found) missing.push(c.id);
      }
      post({ type: 'commentsPlaced', missing });
    }
    return;
  }

  const article = root.querySelector('.md');
  const articleRect = article ? article.getBoundingClientRect() : null;
  const articleRight = articleRect ? articleRect.right : window.innerWidth - 60;
  const scrollX = window.scrollX;
  const scrollY = window.scrollY;
  const taken = [];

  for (const c of list) {
    const anchor = anchors.get(c.line);
    const el = anchor && targetOf(anchor);
    if (!el) continue;

    const target = c.quote ? findQuote(el, c.quote) : null;
    if (c.quote && !target) missing.push(c.id);

    let firstBox = null;
    const isActive = activeId === c.id;
    const stateCls = (c.pending ? ' pending' : ' open') + (isActive ? ' active' : '');

    if (target && target.type === 'range') {
      const bands = mergeLineRects(textRects(target.range));
      if (bands.length) firstBox = bands[0];
      for (const b of bands) {
        const left = b.left - 3;
        const top = b.top - 1.5;
        const width = b.width + 6;
        const height = b.height + 3;
        const div = document.createElement('div');
        div.className = 'kani-mark' + stateCls;
        div.dataset.commentId = c.id;
        div.style.left = (left + scrollX) + 'px';
        div.style.top = (top + scrollY) + 'px';
        div.style.width = width + 'px';
        div.style.height = height + 'px';
        marksLayer.appendChild(div);
        markHits.push({ id: c.id, left: left + scrollX, top: top + scrollY, right: left + width + scrollX, bottom: top + height + scrollY });
      }
    } else if (target && target.type === 'element') {
      const rect = target.element.getBoundingClientRect();
      if (rect.width > 0 && rect.height > 0) {
        firstBox = rect;
        const div = document.createElement('div');
        div.className = 'kani-mark kani-mark-el' + stateCls;
        div.dataset.commentId = c.id;
        div.style.left = (rect.left + scrollX - 2) + 'px';
        div.style.top = (rect.top + scrollY - 2) + 'px';
        div.style.width = (rect.width + 4) + 'px';
        div.style.height = (rect.height + 4) + 'px';
        marksLayer.appendChild(div);
        markHits.push({ id: c.id, left: rect.left + scrollX - 2, top: rect.top + scrollY - 2, right: rect.right + scrollX + 2, bottom: rect.bottom + scrollY + 2 });
      }
    }

    const anchorBox = firstBox || el.getBoundingClientRect();
    // Vertical alignment with first line of highlight, stacking downward to avoid overlaps (D8).
    let top = anchorBox.top + scrollY + (anchorBox.height > 26 ? 0 : (anchorBox.height - 24) / 2);
    while (taken.some((t) => Math.abs(t - top) < 28)) top += 28;
    taken.push(top);

    const participants = buildParticipants(c.authors || [], c.working || [], c.me || '');
    const pin = document.createElement('button');
    pin.type = 'button';
    pin.className = 'kani-pin kani-bubble' + (c.unread ? ' unread' : '') + (c.pending ? ' pending' : '') + (isActive ? ' active' : '');
    pin.dataset.commentId = c.id;
    let html = '<span class="kani-avs">' + participants.shown.map(buildAvatarHTML).join('') + '</span>';
    if (participants.overflow > 0) {
      html += `<span class="kani-more">+${participants.overflow}</span>`;
    }
    if (c.pending) {
      html += `<span class="kani-check" aria-hidden="true">${CHECK_ICON}</span>`;
    }
    pin.innerHTML = html;
    pin.title = c.pending ? '已处理，待确认' : '讨论';
    pin.setAttribute('aria-label', (c.pending ? '已处理的讨论，' : '讨论，') + `${c.count || 1} 条` + (c.unread ? '，有新回复' : ''));

    // Measure pin width before positioning so narrow windows degrade cleanly to inside the right edge (D8).
    pin.style.top = top + 'px';
    pin.style.left = '0px';
    pinsLayer.appendChild(pin);
    const pinW = pin.offsetWidth || 40;
    const marginLeft = articleRight + 14;
    const fitsMargin = marginLeft + pinW <= window.innerWidth - 10;
    const viewportLeft = fitsMargin
      ? marginLeft
      : Math.max(8, Math.min(articleRight - pinW, window.innerWidth - pinW - 10));
    pin.style.left = (viewportLeft + scrollX) + 'px';

    pin.addEventListener('click', (e) => {
      e.stopPropagation();
      const r = pin.getBoundingClientRect();
      popoverScrollAnchor = window.scrollY;
      post({ type: 'commentClicked', id: c.id, x: r.left, y: r.top, w: r.width, h: r.height });
    });

    placed.set(c.id, { target, el, top });
  }

  post({ type: 'commentsPlaced', missing });
};

const scheduleApplyComments = () => {
  if (rafScheduled) return;
  rafScheduled = true;
  requestAnimationFrame(() => {
    rafScheduled = false;
    applyComments();
  });
};

// Observe `.md` layout changes (resize, font/width changes, images loading, KaTeX/Mermaid async render).
const articleObserver = new ResizeObserver(() => {
  if (reviewMode && list.length) scheduleApplyComments();
});

const ensureArticleObserver = () => {
  const article = root.querySelector('.md');
  if (article === observedArticle) return;
  if (observedArticle) articleObserver.unobserve(observedArticle);
  observedArticle = article;
  if (article) articleObserver.observe(article);
};

root.addEventListener('load', (e) => {
  if (e.target && e.target.tagName === 'IMG' && reviewMode && list.length) scheduleApplyComments();
}, true);

if (document.fonts && document.fonts.ready) {
  document.fonts.ready.then(() => { if (reviewMode && list.length) scheduleApplyComments(); });
}

window.addEventListener('resize', () => {
  if (reviewMode && list.length) scheduleApplyComments();
});

// A code block, table or formula scrolled sideways: its highlights move with it (scroll doesn't bubble, so
// this listens in the capture phase; the page's own scroll needs nothing, the marks are in page coordinates).
document.addEventListener('scroll', (e) => {
  if (e.target !== document && reviewMode && list.length) scheduleApplyComments();
}, true);

// MARK: Swift Bridge APIs

export const setReviewMode = (on) => {
  const next = !!on;
  if (next === reviewMode) return;
  reviewMode = next;
  document.body.classList.toggle('review-mode', reviewMode);
  if (!reviewMode) {
    hideSelBtn();
    hideImgBtn();
  }
  applyComments();
};

// Accepts `{items, userAvatar, active}` (current) or `[...]` (legacy).
export const setComments = (payload) => {
  if (Array.isArray(payload)) {
    list = payload;
  } else if (payload && typeof payload === 'object') {
    list = payload.items || [];
    userAvatar = payload.userAvatar || null;
    if ('active' in payload) activeId = payload.active || null;
  } else {
    list = [];
  }
  applyComments();
};

export const setActiveComment = (id) => {
  activeId = id || null;
  if (activeId) popoverScrollAnchor = window.scrollY;
  else popoverScrollAnchor = null;
  for (const el of marksLayer.querySelectorAll('.kani-mark')) {
    el.classList.toggle('active', el.dataset.commentId === activeId);
  }
  for (const el of pinsLayer.querySelectorAll('.kani-pin')) {
    el.classList.toggle('active', el.dataset.commentId === activeId);
  }
};

export const scrollToComment = (id) => {
  const p = placed.get(id);
  if (!p) {
    // Even if review mode is off, find anchor by line and scroll to its block.
    const item = list.find((c) => c.id === id);
    if (!item) return;
    const anchor = root.querySelector(`.kani-anchor[data-kani-line="${item.line}"]`);
    const el = anchor && targetOf(anchor);
    if (!el) return;
    const top = el.getBoundingClientRect().top + window.scrollY;
    window.scrollTo({ top: top - window.innerHeight * 0.3, behavior: 'smooth' });
    flashElement(el);
    return;
  }
  window.scrollTo({ top: p.top - window.innerHeight * 0.3, behavior: 'smooth' });
  flashElement(p.el);
};

const flashElement = (el) => {
  el.classList.remove('kani-flash');
  void el.offsetWidth;
  el.classList.add('kani-flash');
  setTimeout(() => el.classList.remove('kani-flash'), 1400);
};

// MARK: Selection, endLine Normalization & Element Triggers

const blockOf = (node) => {
  const el = node && (node.nodeType === 1 ? node : node.parentElement);
  return el ? el.closest('[data-line]') : null;
};

// True when (node, offset) sits at the very start of `block` with zero preceding text content inside `block`.
const isAtBlockStart = (block, node, offset) => {
  if (!block || offset !== 0) return false;
  const r = document.createRange();
  r.setStart(block, 0);
  try {
    r.setEnd(node, 0);
  } catch {
    return false;
  }
  return r.toString().length === 0;
};

// Triple-click or dragging to a newline often leaves WebKit's endContainer at offset 0 of the NEXT block.
// Walk back to the last text node actually inside the selection so endLine lands on the real end block (§1.4).
export const normalizeEndBlock = (range) => {
  const rawEnd = blockOf(range.endContainer);
  if (!rawEnd || !isAtBlockStart(rawEnd, range.endContainer, range.endOffset)) return rawEnd;

  const startBlock = blockOf(range.startContainer);
  if (startBlock && startBlock === rawEnd) return rawEnd;

  const ancestor = range.commonAncestorContainer.nodeType === 1
    ? range.commonAncestorContainer
    : range.commonAncestorContainer.parentElement;
  if (ancestor) {
    let lastBlock = null;
    const walker = document.createTreeWalker(ancestor, NodeFilter.SHOW_TEXT);
    for (let n = walker.nextNode(); n; n = walker.nextNode()) {
      if (!n.data || !n.data.trim()) continue;
      if (range.comparePoint(n, 0) < 0) continue; // before start
      if (range.comparePoint(n, n.data.length) > 0) {
        // Starts inside range and extends past end? Check if start of node is before range end
        if (range.comparePoint(n, 0) === 0 && n !== range.endContainer) {
          const b = blockOf(n);
          if (b && b !== rawEnd) lastBlock = b;
        }
        break;
      }
      // Strictly inside range; skip if this node is inside rawEnd
      const b = blockOf(n);
      if (b && b !== rawEnd) lastBlock = b;
    }
    if (lastBlock) return lastBlock;
  }

  let prev = rawEnd.previousElementSibling;
  while (prev && (prev.classList.contains('kani-anchor') || !prev.hasAttribute('data-line'))) {
    prev = prev.previousElementSibling;
  }
  return prev || startBlock || rawEnd;
};

const emitImageComment = (img) => {
  const block = img.closest('[data-line]');
  const line = block ? Number(block.dataset.line) : 0;
  const alt = (img.getAttribute('alt') || '').trim();
  const filename = extractFilename(img.getAttribute('src') || img.src || '');
  const siblings = block ? Array.from(block.querySelectorAll('img')) : [img];
  const disambiguate = siblings.length > 1 && (!alt || siblings.filter((x) => (x.getAttribute('alt') || '').trim() === alt).length > 1);
  const rect = img.getBoundingClientRect();
  popoverScrollAnchor = window.scrollY;
  post({
    type: 'comment',
    line,
    startLine: line,
    endLine: line,
    kind: 'image',
    quote: alt || filename,
    alt,
    filename,
    disambiguate,
    x: rect.left, y: rect.top, w: rect.width, h: rect.height
  });
};

const emitCodeComment = (cb) => {
  const line = Number(cb.dataset.line) || 0;
  const langEl = cb.querySelector('.cb-lang');
  const language = langEl ? langEl.textContent.trim() : '';
  const pre = cb.querySelector('pre');
  const code = pre ? pre.textContent : '';
  const rect = cb.getBoundingClientRect();
  popoverScrollAnchor = window.scrollY;
  post({
    type: 'comment',
    line,
    startLine: line,
    endLine: line,
    kind: 'code',
    quote: code,
    language,
    x: rect.left, y: rect.top, w: rect.width, h: rect.height
  });
};

// Called from input.js contextmenu handler so right-clicking an image or codeblock offers "评论…".
export const setContextTarget = (target) => {
  contextTarget = null;
  if (S.kind !== 'markdown' || S.view || !target) return false;
  const img = target.closest && target.closest('.md img');
  if (img && img.closest('[data-line]')) {
    contextTarget = { kind: 'image', el: img };
    return true;
  }
  const cb = target.closest && target.closest('.md .codeblock[data-line]');
  if (cb) {
    contextTarget = { kind: 'code', el: cb };
    return true;
  }
  return false;
};

// Selection (or right-clicked image/codeblock) as the start of a new comment.
export const commentSelection = () => {
  if (S.kind !== 'markdown' || S.view) return false;
  const sel = window.getSelection();
  if (sel && !sel.isCollapsed && sel.rangeCount && sel.toString().trim()) {
    const r = sel.getRangeAt(0);
    if (!root.contains(r.commonAncestorContainer)) return false;
    const startBlock = blockOf(r.startContainer);
    const endBlock = normalizeEndBlock(r) || startBlock;
    const startLine = startBlock ? Number(startBlock.dataset.line) : 0;
    const endLine = endBlock ? Number(endBlock.dataset.line) : startLine;
    const text = sel.toString();

    // Whole codeblock selection promotes cleanly to a codeblock element comment (§1.2).
    if (startBlock && startBlock === endBlock && startBlock.classList.contains('codeblock')) {
      const pre = startBlock.querySelector('pre');
      if (pre && text.trim() === pre.textContent.trim()) {
        emitCodeComment(startBlock);
        return true;
      }
    }

    const rect = r.getBoundingClientRect();
    popoverScrollAnchor = window.scrollY;
    post({
      type: 'comment',
      line: endLine,
      startLine,
      endLine,
      kind: 'text',
      quote: text,
      x: rect.left, y: rect.top, w: rect.width, h: rect.height
    });
    return true;
  }

  if (contextTarget) {
    const t = contextTarget;
    contextTarget = null;
    if (t.kind === 'image') emitImageComment(t.el);
    else if (t.kind === 'code') emitCodeComment(t.el);
    return true;
  }
  return false;
};

// MARK: Event Listeners

const showSelBtn = () => {
  if (!reviewMode || S.kind !== 'markdown' || S.view) return hideSelBtn();
  const sel = window.getSelection();
  if (!sel || sel.isCollapsed || !sel.rangeCount || !sel.toString().trim()) return hideSelBtn();
  const r = sel.getRangeAt(0);
  if (!root.contains(r.commonAncestorContainer)) return hideSelBtn();
  const rect = r.getBoundingClientRect();
  if (rect.width === 0 && rect.height === 0) return hideSelBtn();
  selBtn.hidden = false;
  const w = selBtn.offsetWidth || 68;
  const x = Math.min(Math.max(8, rect.left + rect.width / 2 - w / 2), window.innerWidth - w - 8);
  const y = rect.top > 48 ? rect.top - 40 : rect.bottom + 8;
  selBtn.style.left = x + 'px';
  selBtn.style.top = y + 'px';
};

document.addEventListener('mouseup', (e) => {
  if (!reviewMode || e.button !== 0) return;
  if (selBtn.contains(e.target) || imgBtn.contains(e.target) || e.target.closest('.kani-pin, .cb-tools')) return;
  setTimeout(showSelBtn, 0);
});

document.addEventListener('selectionchange', () => {
  const sel = window.getSelection();
  if (!sel || sel.isCollapsed) hideSelBtn();
});

document.addEventListener('keydown', (e) => {
  if (e.key === 'Escape') hideSelBtn();
});

// Scroll hides selection bubble and dismisses native NSPopover once scrolled > 8px (§1.6).
window.addEventListener('scroll', () => {
  hideSelBtn();
  hideImgBtn();
  if (popoverScrollAnchor !== null && Math.abs(window.scrollY - popoverScrollAnchor) > 8) {
    popoverScrollAnchor = null;
    post({ type: 'dismissCommentPopover' });
  }
}, { passive: true });

// Click on codeblock comment button OR on an existing highlight mark rect.
document.addEventListener('click', (e) => {
  const cbBtn = e.target.closest('.cb-comment');
  if (cbBtn) {
    e.preventDefault();
    e.stopPropagation();
    const cb = cbBtn.closest('.codeblock');
    if (cb) emitCodeComment(cb);
    return;
  }

  if (!reviewMode || !markHits.length) return;
  if (e.target.closest('a, button, .kani-pin, #kani-sel-btn, #kani-img-btn, #ann-bar, .cb-tools')) return;
  const sel = window.getSelection();
  if (sel && !sel.isCollapsed) return;

  const px = e.clientX + window.scrollX;
  const py = e.clientY + window.scrollY;
  // Reverse order so the latest overlapping comment wins (§1.3).
  for (let i = markHits.length - 1; i >= 0; i--) {
    const h = markHits[i];
    if (px >= h.left && px <= h.right && py >= h.top && py <= h.bottom) {
      popoverScrollAnchor = window.scrollY;
      post({ type: 'commentClicked', id: h.id, x: e.clientX, y: e.clientY, w: 1, h: 1 });
      return;
    }
  }
});

// Hover trigger for standalone images in review mode.
document.addEventListener('mouseover', (e) => {
  if (!reviewMode || S.kind !== 'markdown' || S.view) return;
  if (e.target === imgBtn || imgBtn.contains(e.target)) return;
  const img = e.target.closest && e.target.closest('.md img');
  if (img && img.closest('[data-line]')) {
    hoveredImg = img;
    const rect = img.getBoundingClientRect();
    imgBtn.style.left = (rect.right - 34) + 'px';
    imgBtn.style.top = (rect.top + 8) + 'px';
    imgBtn.hidden = false;
  } else if (hoveredImg) {
    hideImgBtn();
  }
});
