// Line views: plain text, and code, logs and very large text as rows, virtualized above VIRTUAL_MIN_LINES.
import { esc } from './bridge.js';
import { root, VIRTUAL_MIN_LINES } from './state.js';

export const renderPlain = (lines) => {
  const div = document.createElement('div');
  div.className = 'plain';
  div.innerHTML = lines.map((l, i) => `<div class="pl" data-line="${i}">${esc(l)}</div>`).join('');
  root.replaceChildren(div);
};

// Splits highlight.js output into per-line HTML, closing and reopening spans across line breaks.
export const splitHighlighted = (html) => {
  const out = [];
  const open = [];
  let cur = '';
  const re = /<span[^>]*>|<\/span>|[^<]+/g;
  let m;
  while ((m = re.exec(html))) {
    const tok = m[0];
    if (tok.startsWith('<span')) { open.push(tok); cur += tok; }
    else if (tok === '</span>') { open.pop(); cur += tok; }
    else {
      const parts = tok.split('\n');
      for (let i = 0; i < parts.length; i++) {
        if (i > 0) {
          out.push(cur + '</span>'.repeat(open.length));
          cur = open.join('');
        }
        cur += parts[i];
      }
    }
  }
  out.push(cur);
  return out;
};

const TIME_RE = /^(\[?\d{4}-\d{2}-\d{2}[ T]\d{2}:\d{2}:\d{2}(?:[.,]\d+)?(?:Z|[+-]\d{2}:?\d{2})?\]?|\[?\d{2}:\d{2}:\d{2}(?:[.,]\d+)?\]?)/;
const LEVEL_RE = /\b(FATAL|CRITICAL|ERROR|ERR|WARNING|WARN|INFO|NOTICE|DEBUG|TRACE)\b/;
const levelClass = (lv) => (/^(FATAL|CRITICAL|ERROR|ERR)$/.test(lv) ? 'lv lv-error' : /^WARN/.test(lv) ? 'lv lv-warn' : 'lv');

export const formatLog = (line) => {
  let rest = line;
  let html = '';
  const t = TIME_RE.exec(rest);
  if (t) { html += `<span class="t">${esc(t[0])}</span>`; rest = rest.slice(t[0].length); }
  const lv = LEVEL_RE.exec(rest);
  if (lv && lv.index < 40) {
    html += esc(rest.slice(0, lv.index)) + `<span class="${levelClass(lv[1])}">${lv[1]}</span>` + esc(rest.slice(lv.index + lv[1].length));
  } else {
    html += esc(rest);
  }
  return html;
};

// Rows for a log: one per line, without the empty one after a trailing newline.
export const logRows = (lines) => {
  const rows = lines.map(formatLog);
  if (rows.length > 1 && lines[lines.length - 1] === '') rows.pop();
  return rows;
};

// Lines from `from` on changed or were added (the log grew): only those are formatted again.
export const extendLogRows = (rows, lines, from) => {
  rows.length = Math.min(rows.length, from);
  for (let i = rows.length; i < lines.length; i++) rows.push(formatLog(lines[i]));
  if (rows.length > 1 && lines[lines.length - 1] === '') rows.pop();
  return rows;
};

export class LineView {
  // `raw` are the source lines, for search and the column width; `rows` their HTML.
  constructor(kind, rows, raw, gutter) {
    this.kind = kind;
    this.rows = rows;
    this.raw = raw;
    this.gutter = gutter;
    this.fresh = new Map(); // row index -> time it arrived, for the brief highlight on new log lines
    this.el = document.createElement('div');
    this.el.className = 'lines ' + kind;
    this.body = document.createElement('div');
    this.body.className = 'rows';
    this.el.appendChild(this.body);
    this.virtual = false;
    this.rowH = 0;
    this.drawn = [-1, -1];
    this.longest = 0;
  }

  gutterWidth() { return Math.max(44, String(this.rows.length).length * 8 + 22); }

  // The longest source line, kept up to date as lines from `from` on change (they only grow in a log).
  measure(from) {
    if (from === 0) this.longest = 0;
    for (let i = from; i < this.raw.length; i++) if (this.raw[i].length > this.longest) this.longest = this.raw[i].length;
  }

  rowHTML(i) {
    const g = this.gutter ? `<span class="g" style="width:${this.gw}px">${i + 1}</span>` : '';
    const t = this.fresh.get(i);
    let cls = 'ln';
    let style = '';
    if (t !== undefined) {
      const age = performance.now() - t;
      if (age < 2400) { cls += ' fresh'; style = ` style="animation-delay:-${Math.round(age)}ms"`; }
      else this.fresh.delete(i);
    }
    return `<div class="${cls}" data-line="${i}"${style}>${g}<span class="c">${this.rows[i] || ' '}</span></div>`;
  }

  mount() {
    root.replaceChildren(this.el);
    this.measure(0);
    this.gw = this.gutterWidth();
    this.virtual = this.rows.length > VIRTUAL_MIN_LINES;
    this.el.classList.toggle('virtual', this.virtual);
    if (!this.virtual) {
      this.body.innerHTML = this.rows.map((_, i) => this.rowHTML(i)).join('');
      return;
    }
    this.body.innerHTML = this.rowHTML(0);
    this.rowH = this.body.firstElementChild.getBoundingClientRect().height || 20;
    this.layout();
  }

  layout() {
    const pad = parseFloat(getComputedStyle(this.el).paddingTop) + parseFloat(getComputedStyle(this.el).paddingBottom);
    this.el.style.height = (this.rows.length * this.rowH + pad) + 'px';
    // Rows are only measured while drawn, so the width comes from the longest line instead.
    this.el.style.minWidth = this.longest ? `calc(${this.longest}ch + ${this.gutter ? this.gw : 0}px + 60px)` : '';
    this.drawn = [-1, -1];
    this.draw();
  }

  draw() {
    if (!this.virtual) return;
    const top = this.el.getBoundingClientRect().top + window.scrollY + parseFloat(getComputedStyle(this.el).paddingTop);
    const first = Math.max(0, Math.floor((window.scrollY - top) / this.rowH) - 40);
    const last = Math.min(this.rows.length, Math.ceil((window.scrollY + window.innerHeight - top) / this.rowH) + 40);
    if (first === this.drawn[0] && last === this.drawn[1]) return;
    this.drawn = [first, last];
    let html = '';
    for (let i = first; i < last; i++) html += this.rowHTML(i);
    this.body.style.top = (parseFloat(getComputedStyle(this.el).paddingTop) + first * this.rowH) + 'px';
    this.body.innerHTML = html;
  }

  // Rows from `from` on changed or were added.
  update(from) {
    const now = performance.now();
    for (let i = from; i < this.rows.length; i++) this.fresh.set(i, now);
    if (!this.virtual && this.rows.length > VIRTUAL_MIN_LINES) {
      this.mount();
      return;
    }
    this.measure(from);
    if (this.virtual) { this.layout(); return; }
    this.gw = this.gutterWidth();
    while (this.body.children.length > from) this.body.lastElementChild.remove();
    let html = '';
    for (let i = from; i < this.rows.length; i++) html += this.rowHTML(i);
    this.body.insertAdjacentHTML('beforeend', html);
  }

  firstVisible() {
    if (this.virtual) {
      const top = this.el.getBoundingClientRect().top + parseFloat(getComputedStyle(this.el).paddingTop);
      const y = -top;
      const i = Math.max(0, Math.floor(y / this.rowH));
      return { line: i, delta: top + i * this.rowH };
    }
    for (const el of this.body.children) {
      const r = el.getBoundingClientRect();
      if (r.bottom > 0) return { line: Number(el.dataset.line), delta: r.top };
    }
    return null;
  }

  scrollToLine(line, delta) {
    if (this.virtual) {
      const top = this.el.getBoundingClientRect().top + window.scrollY + parseFloat(getComputedStyle(this.el).paddingTop);
      window.scrollTo(0, top + Math.min(line, this.rows.length - 1) * this.rowH - delta);
      this.draw();
      return;
    }
    const el = this.body.children[Math.min(line, this.body.children.length - 1)];
    if (el) window.scrollBy(0, el.getBoundingClientRect().top - delta);
  }
}
