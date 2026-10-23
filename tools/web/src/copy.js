// Copying out of the page. Rendered Markdown goes to other apps (飞书, Notes, Mail) as HTML with the page's look
// inlined, since pasted HTML keeps no stylesheet: code keeps a light syntax palette, a formula becomes its TeX
// source once (KaTeX renders each twice, as MathML and as HTML), task boxes become ☑/☐, and Folio's own
// controls are dropped. Used for ⌘C on a selection and for 拷贝全文为富文本.
//
// 选中文字后自动拷贝 (Settings › 通用 › 阅读): a selection made with the mouse (drag, double or triple click) is
// copied as ⌘C would. Selections extended with the keyboard are not.
import { post } from './bridge.js';
import { root, S } from './state.js';

const MONO = "ui-monospace, 'SF Mono', Menlo, monospace";
const DROP = '.cb-tools, .doc-date, .footnote-backref, #ann-bar, #ann-layer, #flash, script, style';

// The page's light palette (style.css), whatever the reader's appearance: pasted text lands on white.
const SYNTAX = [
  [['keyword', 'literal', 'selector-tag'], 'color:#9B2393'],
  [['title', 'type', 'built_in', 'attr', 'attribute', 'name', 'selector-class', 'selector-id', 'variable'], 'color:#0B4F79'],
  [['string', 'regexp', 'template-tag', 'symbol', 'link', 'char'], 'color:#C41A16'],
  [['number', 'bullet'], 'color:#1C00CF'],
  [['comment', 'quote', 'meta'], 'color:#5D6C79'],
  [['section'], 'color:#0B4F79;font-weight:600'],
  [['punctuation', 'operator'], 'color:#6E6E73'],
  [['addition'], 'color:#30A14E'],
  [['deletion'], 'color:#D12F1B'],
  [['emphasis'], 'font-style:italic'],
  [['strong'], 'font-weight:600']
];
const SYNTAX_STYLE = new Map(SYNTAX.flatMap(([names, style]) => names.map((n) => [n, style])));

const TAG_STYLE = {
  H1: 'font-size:1.9em;font-weight:700;margin:0.8em 0 0.4em',
  H2: 'font-size:1.45em;font-weight:650;margin:0.8em 0 0.4em',
  H3: 'font-size:1.2em;font-weight:650;margin:0.8em 0 0.4em',
  H4: 'font-size:1em;font-weight:650;margin:0.8em 0 0.4em',
  PRE: `background:#F5F5F7;border-radius:8px;padding:12px 14px;font-family:${MONO};font-size:12.5px;line-height:1.55;white-space:pre-wrap;color:#1D1D1F`,
  BLOCKQUOTE: 'margin:0.8em 0;padding:2px 14px;border-left:3px solid #D2D2D7;color:#6E6E73',
  TABLE: 'border-collapse:collapse;margin:0.8em 0',
  TH: 'border:1px solid #D2D2D7;padding:6px 10px;background:#F5F5F7;font-weight:600;text-align:left',
  TD: 'border:1px solid #D2D2D7;padding:6px 10px',
  A: 'color:#0066CC',
  HR: 'border:none;border-top:1px solid #D2D2D7',
  MARK: 'background:#FFE58F'
};
const INLINE_CODE = `font-family:${MONO};font-size:0.9em;background:#F0F0F2;border-radius:4px;padding:0.1em 0.35em`;

const syntaxStyle = (el) => {
  for (const c of el.classList) {
    if (!c.startsWith('hljs-')) continue;
    const style = SYNTAX_STYLE.get(c.slice(5));
    if (style) return style;
  }
  return null;
};

const texOf = (katex) => {
  const a = katex.querySelector('annotation[encoding="application/x-tex"]');
  return (a ? a.textContent : katex.textContent).trim();
};

// Rewrites `box` (a detached copy of rendered Markdown) into self-contained HTML.
const inline = (box) => {
  box.querySelectorAll(DROP).forEach((el) => el.remove());
  for (const d of box.querySelectorAll('.katex-display')) {
    const p = document.createElement('p');
    p.textContent = `$$${texOf(d)}$$`;
    p.setAttribute('style', `font-family:${MONO};text-align:center`);
    d.replaceWith(p);
  }
  for (const k of box.querySelectorAll('.katex')) {
    const span = document.createElement('span');
    span.textContent = `$${texOf(k)}$`;
    span.setAttribute('style', `font-family:${MONO}`);
    k.replaceWith(span);
  }
  for (const input of box.querySelectorAll('input[type=checkbox]')) {
    input.replaceWith(document.createTextNode(input.checked || input.hasAttribute('checked') ? '☑ ' : '☐ '));
  }
  for (const wrap of box.querySelectorAll('.table-wrap')) wrap.replaceWith(...wrap.childNodes);
  for (const alert of box.querySelectorAll('.markdown-alert')) {
    alert.setAttribute('data-style', 'margin:0.8em 0;padding:2px 14px;border-left:3px solid #0066CC');
  }
  for (const el of box.querySelectorAll('*')) {
    let style = el.getAttribute('data-style') || TAG_STYLE[el.tagName] || null;
    if (el.tagName === 'CODE' && !el.closest('pre')) style = INLINE_CODE;
    else if (el.tagName === 'SPAN') style = syntaxStyle(el);
    else if (el.classList.contains('markdown-alert-title')) style = 'font-weight:600';
    for (const a of Array.from(el.attributes)) {
      if (!['href', 'src', 'alt', 'title', 'colspan', 'rowspan', 'start'].includes(a.name)) el.removeAttribute(a.name);
    }
    if (style) el.setAttribute('style', style);
  }
};

// Plain text as the page lays it out (block breaks included), from the rewritten copy.
const plainOf = (box) => {
  const host = document.createElement('div');
  host.setAttribute('style', 'position:fixed;left:-100000px;top:0;width:800px;white-space:normal');
  host.appendChild(box);
  document.body.appendChild(host);
  const text = box.innerText;
  host.remove();
  return text.replace(/\n{3,}/g, '\n\n').trim();
};

const article = () => root.querySelector('.md');

// Elements that give a partial selection its look, re-wrapped around the copied part.
const KEEP = new Set(['PRE', 'CODE', 'A', 'STRONG', 'EM', 'B', 'I', 'DEL', 'S', 'MARK', 'SUP', 'SUB', 'BLOCKQUOTE']);

const selectionBox = () => {
  const sel = window.getSelection();
  if (!sel || sel.isCollapsed || !sel.rangeCount) return null;
  const r = sel.getRangeAt(0);
  const md = article();
  if (!md || !md.contains(r.commonAncestorContainer)) return null;
  let content = r.cloneContents();
  for (let el = r.commonAncestorContainer.nodeType === 1 ? r.commonAncestorContainer : r.commonAncestorContainer.parentElement;
    el && el !== md; el = el.parentElement) {
    if (el.closest('.katex')) continue; // the formula itself is copied whole below
    if (!KEEP.has(el.tagName)) continue;
    const wrap = el.cloneNode(false);
    wrap.appendChild(content);
    content = wrap;
  }
  // A selection inside a formula copies the whole formula.
  const formula = (r.commonAncestorContainer.nodeType === 1 ? r.commonAncestorContainer : r.commonAncestorContainer.parentElement).closest('.katex');
  const box = document.createElement('div');
  box.appendChild(formula ? formula.cloneNode(true) : content);
  return box;
};

const rich = (box) => {
  inline(box);
  return { html: box.innerHTML, text: plainOf(box) };
};

// 拷贝全文为富文本: {html, text}. Outside Markdown, the text as it shows.
export const documentRich = () => {
  const md = S.kind === 'markdown' ? article() : null;
  if (!md) return { html: '', text: root.innerText };
  const box = document.createElement('div');
  box.appendChild(md.cloneNode(true));
  return rich(box);
};

document.addEventListener('copy', (e) => {
  if (S.kind !== 'markdown' || !e.clipboardData) return;
  const box = selectionBox();
  if (!box) return;
  const out = rich(box);
  e.clipboardData.setData('text/html', out.html);
  e.clipboardData.setData('text/plain', out.text);
  e.preventDefault();
});

let autoCopy = false;

export const setAutoCopy = (on) => { autoCopy = !!on; };

document.addEventListener('mouseup', (e) => {
  if (!autoCopy || e.button !== 0 || e.target.closest('#ann-bar, #follow, button')) return;
  // After the click has settled the selection.
  setTimeout(() => {
    const sel = window.getSelection();
    if (!sel || sel.isCollapsed || !sel.toString().trim()) return;
    post({ type: 'copySelection' });
  }, 0);
});
