// Folio's renderer. Swift calls window.Folio.* with the file's text; outline, links, copy requests and
// context-menu details go back over the "folio" message handler.
(() => {
  'use strict';

  const V = window.FolioVendor;
  const root = document.getElementById('root');
  const followBtn = document.getElementById('follow');
  const VIRTUAL_MIN_LINES = 5000; // above this, line views only keep the visible rows in the DOM
  const HIGHLIGHT_MAX = 1024 * 1024; // larger code files are shown without syntax colors

  const post = (msg) => {
    try { window.webkit.messageHandlers.folio.postMessage(msg); } catch (e) { /* not hosted by Folio */ }
  };
  const esc = (s) => s.replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;').replace(/"/g, '&quot;');
  const COPY_ICON = '<svg aria-hidden="true" width="15" height="15" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.7" stroke-linecap="round" stroke-linejoin="round"><rect x="8.5" y="8.5" width="11.5" height="11.5" rx="2.5"></rect><path d="M15.5 8.5V6.5A2.5 2.5 0 0 0 13 4H6.5A2.5 2.5 0 0 0 4 6.5V13a2.5 2.5 0 0 0 2.5 2.5h2"></path></svg>';

  // ---------- Markdown ----------

  const md = V.MarkdownIt({ html: true, linkify: true, typographer: false });
  md.use(V.frontMatter, () => {});
  md.use(V.footnote);
  md.use(V.taskLists, { enabled: false });
  md.use(V.katex, { throwOnError: false });
  md.use(V.alerts);

  // Every block keeps its source line range, for scroll restore and "拷贝为 Markdown".
  md.core.ruler.push('folio_lines', (state) => {
    for (const t of state.tokens) {
      if (t.map && t.block && t.nesting === 1) {
        t.attrSet('data-line', String(t.map[0]));
        t.attrSet('data-line-end', String(t.map[1]));
      }
    }
  });

  const highlight = (code, lang) => {
    if (lang && V.hljs.getLanguage(lang)) {
      try { return V.hljs.highlight(code, { language: lang, ignoreIllegals: true }).value; } catch (e) { /* fall through */ }
    }
    return esc(code);
  };

  md.renderer.rules.fence = (tokens, idx) => {
    const t = tokens[idx];
    const info = (t.info || '').trim().split(/\s+/)[0] || '';
    const lines = t.map ? ` data-line="${t.map[0]}" data-line-end="${t.map[1]}"` : '';
    const label = info ? `<span class="cb-lang">${esc(info)}</span>` : '';
    return `<div class="codeblock"${lines}><div class="cb-tools">${label}<button class="cb-copy" type="button" aria-label="拷贝代码" title="拷贝代码">${COPY_ICON}</button></div>` +
      `<pre><code>${highlight(t.content, info.toLowerCase())}</code></pre></div>\n`;
  };
  md.renderer.rules.code_block = md.renderer.rules.fence;

  const tableOpen = md.renderer.rules.table_open || ((tokens, idx, opts, env, self) => self.renderToken(tokens, idx, opts));
  md.renderer.rules.table_open = (...args) => '<div class="table-wrap">' + tableOpen(...args);
  const tableClose = md.renderer.rules.table_close || ((tokens, idx, opts, env, self) => self.renderToken(tokens, idx, opts));
  md.renderer.rules.table_close = (...args) => tableClose(...args) + '</div>';

  // Files are local and trusted only so far: inline HTML is kept, but nothing in it may run.
  const sanitize = (frag) => {
    frag.querySelectorAll('script, iframe, object, embed, frame, frameset, base, meta, link, form').forEach((el) => el.remove());
    frag.querySelectorAll('*').forEach((el) => {
      for (const a of Array.from(el.attributes)) {
        const n = a.name.toLowerCase();
        if (n.startsWith('on') || ((n === 'href' || n === 'src' || n === 'xlink:href' || n === 'action') && /^\s*javascript:/i.test(a.value))) {
          el.removeAttribute(a.name);
        }
      }
    });
  };

  const slug = (text) => text.trim().toLowerCase()
    .replace(/[^\p{L}\p{N}\s_-]/gu, '')
    .replace(/\s+/g, '-') || 'section';

  let heads = [];

  const renderMarkdown = (text) => {
    const tpl = document.createElement('template');
    tpl.innerHTML = md.render(text);
    sanitize(tpl.content);
    const article = document.createElement('article');
    article.className = 'md';
    article.appendChild(tpl.content);
    const used = new Set(Array.from(article.querySelectorAll('[id]')).map((el) => el.id));
    const all = Array.from(article.querySelectorAll('h1, h2, h3, h4, h5, h6'));
    for (const h of all) {
      if (h.id) continue;
      const base = slug(h.textContent);
      let id = base;
      for (let i = 1; used.has(id); i++) id = base + '-' + i;
      used.add(id);
      h.id = id;
    }
    root.replaceChildren(article);
    // A single H1 is the document's title, which the window already shows: the outline starts below it.
    const h1s = all.filter((h) => h.tagName === 'H1');
    heads = h1s.length === 1 ? all.filter((h) => h !== h1s[0]) : all;
    post({
      type: 'outline',
      items: heads.map((h) => ({ id: h.id, level: Number(h.tagName[1]), text: h.textContent.trim() }))
    });
  };

  // ---------- Plain text ----------

  const renderPlain = (lines) => {
    const div = document.createElement('div');
    div.className = 'plain';
    div.innerHTML = lines.map((l, i) => `<div class="pl" data-line="${i}">${esc(l)}</div>`).join('');
    root.replaceChildren(div);
  };

  // ---------- Line views (code, logs, very large text) ----------

  // Splits highlight.js output into per-line HTML, closing and reopening spans across line breaks.
  const splitHighlighted = (html) => {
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

  const formatLog = (line) => {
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

  class LineView {
    constructor(kind, rows, gutter) {
      this.kind = kind;
      this.rows = rows;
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
    }

    gutterWidth() { return Math.max(44, String(this.rows.length).length * 8 + 22); }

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
      let longest = 0;
      for (const r of this.raw || []) if (r.length > longest) longest = r.length;
      this.el.style.minWidth = longest ? `calc(${longest}ch + ${this.gutter ? this.gw : 0}px + 60px)` : '';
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
      if (!this.virtual && this.rows.length > VIRTUAL_MIN_LINES) {
        for (let i = from; i < this.rows.length; i++) this.fresh.set(i, now);
        this.mount();
        return;
      }
      for (let i = from; i < this.rows.length; i++) this.fresh.set(i, now);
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

  // ---------- State ----------

  const S = {
    kind: null,
    text: '',
    view: null, // LineView for code, log and large text
    following: false,
    lastHeading: null
  };

  const splitLines = (text) => text.replace(/\r\n?/g, '\n').split('\n');

  // Where the reader is, in source lines, so a re-render can put them back.
  const captureAnchor = () => {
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

  const restoreAnchor = (a) => {
    if (!a) return;
    if (S.view) { S.view.scrollToLine(a.line, a.delta); return; }
    let target = null;
    for (const el of root.querySelectorAll('[data-line]')) {
      const n = Number(el.dataset.line);
      if (n <= a.line) target = el; else break;
    }
    if (target) window.scrollBy(0, target.getBoundingClientRect().top - a.delta);
  };

  const atBottom = () => window.scrollY + window.innerHeight >= document.documentElement.scrollHeight - 8;
  const scrollToBottom = () => {
    window.scrollTo(0, document.documentElement.scrollHeight);
    if (S.view) S.view.draw();
  };
  const setFollowing = (on) => {
    S.following = on;
    followBtn.hidden = S.kind !== 'log';
    followBtn.classList.toggle('on', on);
    followBtn.setAttribute('aria-pressed', on ? 'true' : 'false');
  };

  const logRows = (lines) => {
    const rows = lines.map(formatLog);
    if (rows.length > 1 && lines[lines.length - 1] === '') rows.pop(); // trailing newline
    return rows;
  };

  const render = (p) => {
    const anchor = p.preserve ? captureAnchor() : null;
    S.kind = p.kind;
    S.text = p.text;
    S.view = null;
    S.lastHeading = null;
    heads = [];
    if (p.accent) setAccent(p.accent);
    setBase(p.base);
    document.body.classList.toggle('stale', !!p.stale);

    if (p.kind === 'markdown') {
      renderMarkdown(p.text);
    } else {
      const lines = splitLines(p.text);
      S.lines = lines;
      if (p.kind === 'text' && p.text.length <= HIGHLIGHT_MAX) {
        renderPlain(lines);
      } else if (p.kind === 'log') {
        S.view = new LineView('log', logRows(lines), false);
      } else {
        const rows = p.lang && p.text.length <= HIGHLIGHT_MAX
          ? splitHighlighted(highlight(lines.join('\n'), p.lang))
          : lines.map(esc);
        if (rows.length > 1 && lines[lines.length - 1] === '') rows.pop();
        S.view = new LineView('code', rows, true);
      }
      if (S.view) { S.view.raw = lines; S.view.mount(); }
      post({ type: 'outline', items: [] });
    }

    if (p.kind === 'log') {
      if (!p.preserve || S.following) { setFollowing(true); scrollToBottom(); }
      else { setFollowing(false); restoreAnchor(anchor); }
    } else {
      setFollowing(false);
      if (anchor) restoreAnchor(anchor);
      else if (p.fragment) scrollToHeading(p.fragment);
      else window.scrollTo(0, 0);
    }
    trackHeading();
  };

  // New bytes at the end of a log (tail -f).
  const append = (text) => {
    if (S.kind !== 'log' || !S.view) return;
    const parts = text.replace(/\r\n?/g, '\n').split('\n');
    const lines = S.lines;
    const from = Math.max(0, lines.length - 1);
    lines[lines.length - 1] += parts[0];
    for (let i = 1; i < parts.length; i++) lines.push(parts[i]);
    S.text += text;
    const rows = logRows(lines);
    S.view.rows = rows;
    S.view.raw = lines;
    S.view.update(Math.min(from, rows.length));
    if (S.following) scrollToBottom();
  };

  let baseEl = null;
  const setBase = (href) => {
    if (!href) return;
    if (!baseEl) { baseEl = document.createElement('base'); document.head.prepend(baseEl); }
    baseEl.href = href;
  };

  const hexToRGB = (hex) => {
    const h = String(hex).replace('#', '');
    const f = h.length === 3 ? h.split('').map((x) => x + x).join('') : h.slice(0, 6);
    const n = parseInt(f, 16);
    return [(n >> 16) & 255, (n >> 8) & 255, n & 255].join(',');
  };
  const setAccent = (hex) => {
    const s = document.documentElement.style;
    const rgb = hexToRGB(hex);
    const dark = matchMedia('(prefers-color-scheme: dark)').matches;
    s.setProperty('--accent', hex);
    s.setProperty('--accent-soft', `rgba(${rgb},${dark ? 0.26 : 0.16})`);
    s.setProperty('--accent-select', `rgba(${rgb},${dark ? 0.4 : 0.28})`);
    S.accent = hex;
  };
  matchMedia('(prefers-color-scheme: dark)').addEventListener('change', () => { if (S.accent) setAccent(S.accent); });

  // ---------- Outline tracking ----------

  // The current heading is the first one visible in the reading area; above all of them, the last one passed.
  const currentHeading = () => {
    let passed = null;
    for (const h of heads) {
      const r = h.getBoundingClientRect();
      if (r.top >= 0 && r.top < window.innerHeight) return h.id;
      if (r.top < 0) passed = h.id;
    }
    return passed || (heads[0] ? heads[0].id : null);
  };
  const trackHeading = () => {
    if (!heads.length) return;
    const id = currentHeading();
    if (id !== S.lastHeading) { S.lastHeading = id; post({ type: 'heading', id }); }
  };

  const scrollToHeading = (id) => {
    const el = document.getElementById(id) || document.getElementsByName(id)[0];
    if (!el) return;
    window.scrollTo({ top: el.getBoundingClientRect().top + window.scrollY - 16, behavior: 'auto' });
  };

  let ticking = false;
  window.addEventListener('scroll', () => {
    if (ticking) return;
    ticking = true;
    requestAnimationFrame(() => {
      ticking = false;
      if (S.view) S.view.draw();
      trackHeading();
      if (S.kind === 'log') {
        const bottom = atBottom();
        if (bottom !== S.following) setFollowing(bottom);
      }
    });
  }, { passive: true });
  window.addEventListener('resize', () => { if (S.view && S.view.virtual) S.view.draw(); });

  followBtn.addEventListener('click', () => { setFollowing(true); scrollToBottom(); });

  // ---------- Links, copy buttons, context menu ----------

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
    post({
      type: 'context',
      href: a ? a.href : null,
      rawHref: a ? a.getAttribute('href') : null,
      text: sel ? sel.toString() : ''
    });
  }, true);

  // ---------- Keyboard: j/k scroll, [ ] between headings, gg / G top and bottom ----------

  let lastG = 0;
  document.addEventListener('keydown', (e) => {
    if (e.metaKey || e.ctrlKey || e.altKey || e.defaultPrevented) return;
    const t = e.target;
    if (t && (t.isContentEditable || /^(INPUT|TEXTAREA|SELECT)$/.test(t.tagName))) return;
    const line = 56;
    switch (e.key) {
      case 'j': window.scrollBy(0, line); break;
      case 'k': window.scrollBy(0, -line); break;
      case 'G': scrollToBottom(); break;
      case 'g': {
        const now = Date.now();
        if (now - lastG < 500) { window.scrollTo(0, 0); lastG = 0; } else lastG = now;
        break;
      }
      case ']': {
        const next = heads.find((h) => h.getBoundingClientRect().top > 20);
        if (next) scrollToHeading(next.id);
        break;
      }
      case '[': {
        const prev = heads.filter((h) => h.getBoundingClientRect().top < -2).pop();
        if (prev) scrollToHeading(prev.id);
        break;
      }
      default: return;
    }
    e.preventDefault();
  });

  // ---------- Copy as Markdown ----------

  const blockOf = (node) => {
    const el = node.nodeType === 1 ? node : node.parentElement;
    return el ? el.closest('[data-line]') : null;
  };

  const selectionMarkdown = () => {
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
    return splitLines(S.text).slice(from, to).join('\n').replace(/\n+$/, '');
  };

  window.Folio = {
    render,
    append,
    scrollToHeading,
    setAccent,
    setStale: (on) => document.body.classList.toggle('stale', !!on),
    selectionMarkdown,
    documentHTML: () => root.innerHTML,
    documentText: () => root.innerText
  };

  post({ type: 'ready' });
})();
