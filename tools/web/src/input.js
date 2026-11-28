// Scrolling, clicks (links, copy buttons), the context menu, and the reading keys: by default j/k scroll,
// [ ] move between headings, gg / G go to the top and bottom (Settings › 快捷键 can change them: setKeys).
import { post } from './bridge.js';
import { followBtn, S } from './state.js';
import { atBottom, scrollToBottom, setFollowing } from './follow.js';
import { keepGliding, reportAnchor, scrollToHeading, trackHeading } from './outline.js';
import { reportScroll } from './diff.js';
import { setContextTarget } from './comments.js';

// The page shows no scroll bar of its own: the window draws it at its right edge (EdgeScroller), from where the
// page is scrolled to, how tall it is and how much of it shows.
let lastMetrics = '';
const reportMetrics = () => {
  const height = (document.scrollingElement || document.documentElement).scrollHeight;
  const key = `${window.scrollY},${height},${window.innerHeight}`;
  if (key === lastMetrics) return;
  lastMetrics = key;
  post({ type: 'metrics', top: window.scrollY, height, view: window.innerHeight });
};

// The window's scroll bar was dragged.
export const scrollToOffset = (y) => window.scrollTo(0, y);

export const listen = () => {
  let ticking = false;
  window.addEventListener('scroll', () => {
    reportAnchor(); // not in the frame callback: frames are throttled while the window is covered
    reportScroll();
    keepGliding();
    if (ticking) return;
    ticking = true;
    requestAnimationFrame(() => {
      ticking = false;
      if (S.view) S.view.draw();
      trackHeading();
      reportMetrics();
      if (S.kind === 'log') {
        const bottom = atBottom();
        if (bottom !== S.following) setFollowing(bottom);
      }
    });
  }, { passive: true });
  window.addEventListener('resize', () => {
    if (S.view && S.view.virtual) S.view.draw();
    reportMetrics();
  });
  // Renders, appended log lines and images loading change the height.
  new ResizeObserver(reportMetrics).observe(document.body);

  followBtn.addEventListener('click', () => { setFollowing(true); scrollToBottom(); });

  document.addEventListener('click', (e) => {
    const copy = e.target.closest('.cb-copy');
    if (copy) {
      e.preventDefault();
      const pre = copy.closest('.codeblock').querySelector('pre');
      post({ type: 'copy', text: pre.textContent });
      return;
    }
    const a = e.target.closest('a[href]');
    if (!a) return;
    e.preventDefault();
    const raw = a.getAttribute('href');
    if (raw.startsWith('#')) {
      scrollToHeading(decodeURIComponent(raw.slice(1)));
      return;
    }
    post({ type: 'link', href: a.href, newWindow: e.metaKey });
  }, true);

  document.addEventListener('contextmenu', (e) => {
    const a = e.target.closest('a[href]');
    const sel = window.getSelection();
    const hasCommentTarget = setContextTarget(e.target);
    post({
      type: 'context',
      href: a ? a.href : null,
      rawHref: a ? a.getAttribute('href') : null,
      text: sel ? sel.toString() : '',
      hasCommentTarget
    });
  }, true);

  let typed = '';
  let typedAt = 0;
  document.addEventListener('keydown', (e) => {
    if (e.metaKey || e.ctrlKey || e.altKey || e.defaultPrevented) return;
    const t = e.target;
    if (t && (t.isContentEditable || /^(INPUT|TEXTAREA|SELECT)$/.test(t.tagName))) return;
    if (e.key.length !== 1) return;
    const now = Date.now();
    // A key may finish a two-key sequence ("gg") started just before it.
    let seq = (now - typedAt < 500 ? typed : '') + e.key;
    let hit = matchKeys(seq);
    if (!hit.name && !hit.prefix && seq.length > 1) {
      seq = e.key;
      hit = matchKeys(seq);
    }
    typed = '';
    if (hit.name) {
      runKey(hit.name);
    } else if (hit.prefix) {
      typed = seq;
      typedAt = now;
    } else {
      return;
    }
    e.preventDefault();
  });
};

// Reading key -> characters; names without a key are turned off.
let keys = { down: 'j', up: 'k', next: ']', prev: '[', top: 'gg', bottom: 'G' };

export const setKeys = (k) => { keys = { ...k }; };

const matchKeys = (seq) => {
  let name = null;
  let prefix = false;
  for (const [n, k] of Object.entries(keys)) {
    if (k === seq) name = n;
    else if (k.startsWith(seq)) prefix = true;
  }
  return { name, prefix };
};

const runKey = (name) => {
  const line = 56;
  switch (name) {
    case 'down': window.scrollBy(0, line); break;
    case 'up': window.scrollBy(0, -line); break;
    case 'bottom': scrollToBottom(); break;
    case 'top': window.scrollTo(0, 0); break;
    case 'next': {
      const next = S.heads.find((h) => h.getBoundingClientRect().top > 20);
      if (next) scrollToHeading(next.id);
      break;
    }
    case 'prev': {
      const prev = S.heads.filter((h) => h.getBoundingClientRect().top < -2).pop();
      if (prev) scrollToHeading(prev.id);
      break;
    }
  }
};
