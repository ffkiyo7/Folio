// The current heading, outline jumps, and the reading position reported back to the app.
import { post } from './bridge.js';
import { root, S } from './state.js';

// The current heading is the first one visible in the reading area; above all of them, the last one passed.
const currentHeading = () => {
  let passed = null;
  for (const h of S.heads) {
    const r = h.getBoundingClientRect();
    if (r.top >= 0 && r.top < window.innerHeight) return h.id;
    if (r.top < 0) passed = h.id;
  }
  return passed || (S.heads[0] ? S.heads[0].id : null);
};

// Settle timer while an outline click glides to its heading: the outline keeps the target selected
// instead of stepping through every heading passed on the way.
let gliding = null;
export const trackHeading = () => {
  if (!S.heads.length || gliding) return;
  const id = currentHeading();
  if (id !== S.lastHeading) { S.lastHeading = id; post({ type: 'heading', id }); }
};
const endGlide = () => { gliding = null; trackHeading(); };

// Called on every scroll: while gliding, the glide ends 150 ms after the last scroll event.
export const keepGliding = () => {
  if (gliding) { clearTimeout(gliding); gliding = setTimeout(endGlide, 150); }
};

// `id` is an element id, or ":h<n>" for the n-th heading in the document (from ⌘P).
export const scrollToHeading = (id, smooth) => {
  const nth = /^:h(\d+)$/.exec(id);
  const el = nth
    ? root.querySelectorAll('h1, h2, h3, h4, h5, h6')[Number(nth[1])]
    : document.getElementById(id) || document.getElementsByName(id)[0];
  if (!el) return;
  const top = el.getBoundingClientRect().top + window.scrollY - 16;
  if (!smooth) { window.scrollTo({ top, behavior: 'auto' }); return; }
  clearTimeout(gliding);
  gliding = setTimeout(endGlide, 150); // ends here too when there is nothing to scroll
  window.scrollTo({ top, behavior: 'smooth' });
};

// Where the reader is, in source lines, so a re-render can put them back.
export const captureAnchor = () => {
  if (S.view) return S.view.firstVisible();
  const els = root.querySelectorAll('[data-line]');
  let best = null;
  for (const el of els) {
    const r = el.getBoundingClientRect();
    if (r.bottom <= 0 || r.height === 0) continue;
    if (r.top > 0) { if (!best) best = { line: Number(el.dataset.line), delta: r.top }; break; }
    best = { line: Number(el.dataset.line), delta: r.top }; // innermost block that starts above the top edge
  }
  return best;
};

export const restoreAnchor = (a) => {
  if (!a) return;
  if (S.view) { S.view.scrollToLine(a.line, a.delta); return; }
  let target = null;
  for (const el of root.querySelectorAll('[data-line]')) {
    const n = Number(el.dataset.line);
    if (n <= a.line) target = el; else break;
  }
  if (target) window.scrollBy(0, target.getBoundingClientRect().top - a.delta);
};

// The reading position goes back to the app after scrolling settles, for session restore.
let anchorTimer = null;
export const reportAnchor = () => {
  clearTimeout(anchorTimer);
  anchorTimer = setTimeout(() => {
    const a = captureAnchor();
    if (a) post({ type: 'anchor', line: a.line, delta: a.delta });
  }, 250);
};
