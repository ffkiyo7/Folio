// Diffs Swift worked out (LineDiff in Folio/History/LineDiff.swift): the timeline's unified and side-by-side
// views, and one side of a comparison (compare mode, two panes scrolled together).
import { post, esc } from './bridge.js';
import { root, S } from './state.js';
import { clearSearch } from './search.js';
import { applyAnnotations } from './annotations.js';
import { applyComments } from './comments.js';

const KIND = ['same', 'add', 'del', 'chg'];
const SIGN = { add: '+', del: '−' };

let sync = false;
let applying = false;

// p: { layout: 'unified' | 'split' | 'left' | 'right', old: [line], new: [line], rows: [kind, old, new, ...],
//      marked (left/right: tint the changes), sync (left/right: report scrolling), toChange, restore }
// Line indices are 0-based, -1 where the line is missing on that side.
export const renderDiff = (p) => {
  clearSearch();
  S.kind = 'diff';
  S.text = '';
  S.lines = null;
  S.view = null;
  S.heads = [];
  S.lastHeading = null;
  const rows = p.rows;
  const no = (n) => (n < 0 ? '' : String(n + 1));
  const text = (lines, n) => (n < 0 ? '' : esc(lines[n]));
  const out = [];
  for (let i = 0; i < rows.length; i += 3) {
    const k = KIND[rows[i]];
    const o = rows[i + 1];
    const n = rows[i + 2];
    if (p.layout === 'unified') {
      const t = n >= 0 ? text(p.new, n) : text(p.old, o);
      out.push(`<div class="dr ${k}"><span class="no">${no(o)}</span><span class="no">${no(n)}</span>`
        + `<span class="sg">${SIGN[k] || ''}</span><span class="tx">${t}</span></div>`);
    } else if (p.layout === 'split') {
      out.push(`<div class="dr ${k}"><span class="no">${no(o)}</span><span class="tx${o < 0 ? ' gap' : ''}">${text(p.old, o)}</span>`
        + `<span class="no">${no(n)}</span><span class="tx${n < 0 ? ' gap' : ''}">${text(p.new, n)}</span></div>`);
    } else {
      const left = p.layout === 'left';
      const m = left ? o : n;
      // Without marking, a comparison is just the file: no gaps, no tint.
      if (!p.marked && m < 0) continue;
      const src = m < 0 ? '' : (left ? p.old : p.new)[m];
      const head = /^#{1,2}\s/.test(src) ? (src.startsWith('# ') ? ' h1' : ' h2') : '';
      out.push(`<div class="dr ${p.marked ? k : 'same'}${m < 0 ? ' gap' : ''}${head}"><span class="no">${no(m)}</span>`
        + `<span class="tx">${esc(src)}</span></div>`);
    }
  }
  const div = document.createElement('div');
  div.className = 'diff ' + p.layout;
  div.innerHTML = out.join('');
  root.replaceChildren(div);
  post({ type: 'outline', items: [] });
  applyAnnotations();
  applyComments(); // clears them: a diff has none
  sync = !!p.sync;
  if (p.restore !== undefined && p.restore !== null) {
    applying = true;
    window.scrollTo(0, p.restore);
  } else if (p.toChange) {
    const first = div.querySelector('.add, .del, .chg');
    if (first) first.scrollIntoView({ block: 'center' });
    else window.scrollTo(0, 0);
  } else {
    window.scrollTo(0, 0);
  }
};

// The other pane of a comparison scrolled.
export const scrollTop = (top) => {
  if (Math.abs(window.scrollY - top) < 1) return;
  applying = true;
  window.scrollTo(0, top);
};

// Called on every scroll: in a comparison, tell Swift so the other pane follows (not for scrolls it caused).
export const reportScroll = () => {
  if (!sync || S.kind !== 'diff') return;
  if (applying) { applying = false; return; }
  post({ type: 'scroll', top: window.scrollY });
};
