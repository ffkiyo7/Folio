// The selection: painted on the text only, and copied as its Markdown source.
import { S, splitLines } from './state.js';
import { stripKani } from './kani.js';

const blockOf = (node) => {
  const el = node.nodeType === 1 ? node : node.parentElement;
  return el ? el.closest('[data-line]') : null;
};

export const selectionMarkdown = () => {
  const sel = window.getSelection();
  if (!sel || sel.isCollapsed || !sel.rangeCount) return '';
  if (S.kind !== 'markdown') return sel.toString();
  const r = sel.getRangeAt(0);
  const a = blockOf(r.startContainer);
  const b = blockOf(r.endContainer);
  if (!a || !b) return sel.toString();
  // Inside one block, keep exactly what was selected; across blocks, take the source of every block touched.
  if (a === b && sel.toString().trim() !== a.textContent.trim()) return sel.toString();
  const from = Number(a.dataset.line);
  const to = Math.max(Number(a.dataset.lineEnd), Number(b.dataset.lineEnd));
  return stripKani(splitLines(S.text).slice(from, to).join('\n'));
};

// The native selection is transparent (style.css); this highlight paints the same range on the text only.
export const paintSelection = () => {
  if (!(window.CSS && CSS.highlights && window.Highlight)) return;
  const painted = new Highlight();
  CSS.highlights.set('folio-selection', painted);
  document.addEventListener('selectionchange', () => {
    painted.clear();
    const sel = window.getSelection();
    for (let i = 0; i < sel.rangeCount; i++) {
      const r = sel.getRangeAt(i);
      if (!r.collapsed) painted.add(r.cloneRange());
    }
  });
};
