// Folio.render and Folio.append: the payload Swift builds in RenderPayload (Folio/Reader/PageProtocol.swift).
import { post, esc } from './bridge.js';
import { S, HIGHLIGHT_MAX, splitLines } from './state.js';
import { renderMarkdown, highlight } from './markdown.js';
import { LineView, renderPlain, splitHighlighted, logRows, extendLogRows } from './lines.js';
import { setAccent, setBase, setStyle } from './style.js';
import { captureAnchor, restoreAnchor, scrollToHeading, trackHeading } from './outline.js';
import { scrollToBottom, setFollowing } from './follow.js';
import { clearSearch, reveal } from './search.js';
import { applyAnnotations } from './annotations.js';
import { applyComments } from './comments.js';

export const render = (p) => {
  // `restore` is the reading position saved with the last session.
  const anchor = p.preserve ? captureAnchor() : (p.restore || null);
  clearSearch();
  S.kind = p.kind;
  S.text = p.text;
  S.lines = null;
  S.view = null;
  S.lastHeading = null;
  S.heads = [];
  if (p.accent) setAccent(p.accent);
  if (p.style) setStyle(p.style);
  setBase(p.base);
  document.body.classList.toggle('stale', !!p.stale);

  if (p.kind === 'markdown') {
    renderMarkdown(p.text, p.dateLine);
  } else {
    const lines = splitLines(p.text);
    S.lines = lines;
    if (p.kind === 'text' && p.text.length <= HIGHLIGHT_MAX) {
      renderPlain(lines);
    } else if (p.kind === 'log') {
      S.view = new LineView('log', logRows(lines), lines, false);
    } else {
      const rows = p.lang && p.text.length <= HIGHLIGHT_MAX
        ? splitHighlighted(highlight(lines.join('\n'), p.lang))
        : lines.map(esc);
      if (rows.length > 1 && lines[lines.length - 1] === '') rows.pop();
      S.view = new LineView('code', rows, lines, true);
    }
    if (S.view) S.view.mount();
    post({ type: 'outline', items: [] });
  }

  // After a change on disk, Settings can move the reader to the change or to the end instead.
  const jump = p.jump !== undefined && p.jump !== null ? { line: p.jump, delta: window.innerHeight * 0.3 } : null;
  if (p.kind === 'log') {
    if (!p.preserve || S.following || p.toEnd) { setFollowing(true); scrollToBottom(); }
    else { setFollowing(false); restoreAnchor(jump || anchor); }
  } else {
    setFollowing(false);
    if (p.toEnd) scrollToBottom();
    else if (jump) restoreAnchor(jump);
    else if (anchor) restoreAnchor(anchor);
    else if (p.fragment) scrollToHeading(p.fragment);
    else window.scrollTo(0, 0);
  }
  trackHeading();
  if (p.reveal) reveal(p.reveal);
  applyAnnotations();
  applyComments();
};

// New bytes at the end of a log (tail -f). Only the line they continue and the new ones are formatted.
export const append = (text) => {
  if (S.kind !== 'log' || !S.view) return;
  const parts = text.replace(/\r\n?/g, '\n').split('\n');
  const lines = S.lines;
  const from = Math.max(0, lines.length - 1);
  lines[lines.length - 1] += parts[0];
  for (let i = 1; i < parts.length; i++) lines.push(parts[i]);
  S.text += text;
  extendLogRows(S.view.rows, lines, from);
  S.view.update(Math.min(from, S.view.rows.length));
  if (S.following) scrollToBottom();
};
