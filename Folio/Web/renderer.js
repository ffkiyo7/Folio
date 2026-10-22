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
    // `restore` is the reading position saved with the last session.
    const anchor = p.preserve ? captureAnchor() : (p.restore || null);
    clearFlash();
    matches = [];
    S.kind = p.kind;
    S.text = p.text;
    S.view = null;
    S.lastHeading = null;
    heads = [];
    if (p.accent) setAccent(p.accent);
    if (p.style) setStyle(p.style);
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

  // Body text and window settings: font family, size, column width, page opacity.
  const SERIF = 'ui-serif, "New York", "Songti SC", Georgia, serif';
  const setStyle = (st) => {
    const s = document.documentElement.style;
    s.setProperty('--body-font', st.font === 'serif' ? SERIF : 'var(--sans)');
    if (st.size) s.setProperty('--body-size', st.size + 'px');
    if (st.width) s.setProperty('--measure', st.width + 'px');
    s.setProperty('--page-alpha', String(st.opacity === undefined ? 1 : st.opacity));
    if (S.view && S.view.virtual) S.view.draw();
  };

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
  // Settle timer while an outline click glides to its heading: the outline keeps the target selected
  // instead of stepping through every heading passed on the way.
  let gliding = null;
  const trackHeading = () => {
    if (!heads.length || gliding) return;
    const id = currentHeading();
    if (id !== S.lastHeading) { S.lastHeading = id; post({ type: 'heading', id }); }
  };

  // `id` is an element id, or ":h<n>" for the n-th heading in the document (from ⌘P).
  const scrollToHeading = (id, smooth) => {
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
  const endGlide = () => { gliding = null; trackHeading(); };

  // The reading position goes back to the app after scrolling settles, for session restore.
  let anchorTimer = null;
  const reportAnchor = () => {
    clearTimeout(anchorTimer);
    anchorTimer = setTimeout(() => {
      const a = captureAnchor();
      if (a) post({ type: 'anchor', line: a.line, delta: a.delta });
    }, 250);
  };

  let ticking = false;
  window.addEventListener('scroll', () => {
    reportAnchor(); // not in the frame callback: frames are throttled while the window is covered
    if (gliding) { clearTimeout(gliding); gliding = setTimeout(endGlide, 150); }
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

  // ---------- Selection ----------

  // The native selection is transparent (style.css); this highlight paints the same range on the text only.
  if (window.CSS && CSS.highlights && window.Highlight) {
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
  }

  // ---------- Search and the hit highlight ----------

  // Main board timing in ms: wait for the scroll, band sweep, underline draw (after the band), hold, fade.
  const FLASH = { wait: 340, band: 320, line: 380, hold: 1000, fade: 450 };
  const MAX_ITEMS = 300;
  const MAX_COUNT = 1000;
  let matches = []; // {start, end} as {node, offset} in rendered text, or {line, offset} in a line view
  const BLOCKS = 'p, li, pre, tr, blockquote, h1, h2, h3, h4, h5, h6, .ln, .pl, dd, dt, td, th';
  let matchLen = 0;

  const skipText = (node) => {
    const el = node.parentElement;
    return !el || !!el.closest('.cb-tools, .katex-mathml, .ln .g, script, style, #flash');
  };

  const sectionOf = (node) => {
    let title = '';
    for (const h of root.querySelectorAll('h1, h2, h3, h4, h5, h6')) {
      if (h.compareDocumentPosition(node) & Node.DOCUMENT_POSITION_FOLLOWING) title = h.textContent.trim();
      else break;
    }
    return title;
  };

  const clean = (s) => s.replace(/\s+/g, ' ');
  const snippet = (text, i, len) => {
    const s = Math.max(0, i - 14);
    const end = i + len;
    return {
      before: (s > 0 ? '…' : '') + clean(text.slice(s, i)).trimStart(),
      match: text.slice(i, end),
      after: clean(text.slice(end, end + 40)) + (end + 40 < text.length ? '…' : '')
    };
  };

  const search = (q) => {
    matches = [];
    const needle = (q || '').toLowerCase();
    matchLen = needle.length;
    if (!needle) return { count: 0, items: [] };
    const items = [];
    if (S.view) {
      const raw = S.view.raw || [];
      for (let line = 0; line < raw.length && matches.length < MAX_COUNT; line++) {
        const low = raw[line].toLowerCase();
        for (let i = low.indexOf(needle); i !== -1 && matches.length < MAX_COUNT; i = low.indexOf(needle, i + needle.length)) {
          matches.push({ line, offset: i });
          if (items.length < MAX_ITEMS) items.push({ section: '第 ' + (line + 1) + ' 行', ...snippet(raw[line], i, needle.length) });
        }
      }
      return { count: matches.length, items };
    }
    // Matched per block across inline elements, so "a `folio` script" is one run of text. Line breaks
    // inside a paragraph match a space.
    const scan = (run) => {
      const low = run.text.toLowerCase().replace(/\n/g, ' ');
      for (let i = low.indexOf(needle); i !== -1 && matches.length < MAX_COUNT; i = low.indexOf(needle, i + needle.length)) {
        matches.push({ start: positionIn(run, i), end: positionIn(run, i + needle.length) });
        if (items.length < MAX_ITEMS) items.push({ section: sectionOf(run.parts[0].node), ...snippet(run.text, i, needle.length) });
      }
    };
    const walker = document.createTreeWalker(root, NodeFilter.SHOW_TEXT);
    let run = null;
    let node;
    while ((node = walker.nextNode()) && matches.length < MAX_COUNT) {
      if (skipText(node)) continue;
      const block = node.parentElement.closest(BLOCKS) || root;
      if (!run || run.block !== block) {
        if (run) scan(run);
        run = { block, parts: [], text: '' };
      }
      run.parts.push({ node, start: run.text.length });
      run.text += node.nodeValue;
    }
    if (run && matches.length < MAX_COUNT) scan(run);
    return { count: matches.length, items };
  };

  // The text node and offset at character `i` of a run.
  const positionIn = (run, i) => {
    let k = run.parts.length - 1;
    while (k > 0 && run.parts[k].start > i) k--;
    return { node: run.parts[k].node, offset: i - run.parts[k].start };
  };

  // A Range over `len` characters starting at `offset` within el's text, crossing span boundaries.
  const rangeIn = (el, offset, len) => {
    const walker = document.createTreeWalker(el, NodeFilter.SHOW_TEXT);
    const range = document.createRange();
    let pos = 0;
    let started = false;
    let node;
    while ((node = walker.nextNode())) {
      if (skipText(node)) continue;
      const n = node.nodeValue.length;
      if (!started && offset < pos + n) { range.setStart(node, offset - pos); started = true; }
      if (started && offset + len <= pos + n) { range.setEnd(node, offset + len - pos); return range; }
      pos += n;
    }
    return null;
  };

  const visibleText = (el) => {
    const walker = document.createTreeWalker(el, NodeFilter.SHOW_TEXT);
    let out = '';
    let node;
    while ((node = walker.nextNode())) if (!skipText(node)) out += node.nodeValue;
    return out;
  };

  const rowElement = (line) => {
    if (S.view && S.view.virtual) S.view.draw();
    const row = root.querySelector(`.ln[data-line="${line}"] .c`);
    return row;
  };

  const rangeForMatch = (m) => {
    if (m.start) {
      if (!m.start.node.isConnected || !m.end.node.isConnected) return null;
      const r = document.createRange();
      r.setStart(m.start.node, m.start.offset);
      r.setEnd(m.end.node, m.end.offset);
      return r;
    }
    const row = rowElement(m.line);
    return row ? rangeIn(row, m.offset, matchLen) : null;
  };

  let flashTimers = [];
  const clearFlash = () => {
    flashTimers.forEach(clearTimeout);
    flashTimers = [];
    const old = document.getElementById('flash');
    if (old) old.remove();
  };

  const wave = (w) => {
    let d = 'M0 2.5';
    for (let x = 0, up = true; x < w; x += 3, up = !up) d += ' q1.5 ' + (up ? '-2.2' : '2.2') + ' 3 0';
    return d;
  };

  // Accent band sweeping across the line(s) of the hit, then a wavy underline drawn under the keyword.
  const flashRange = (range, scroll) => {
    clearFlash();
    const rects = Array.from(range.getClientRects()).filter((r) => r.width > 0);
    if (!rects.length) return;
    const block = (range.startContainer.parentElement || root).closest(BLOCKS) || range.startContainer.parentElement;
    const blockRange = document.createRange();
    blockRange.selectNodeContents(block);
    const lineRects = Array.from(blockRange.getClientRects()).filter((r) => r.width > 0);
    const sx = window.scrollX;
    const sy = window.scrollY;
    // One band per visual line the hit sits on, spanning that line's text.
    const rows = rects.map((mr) => {
      const mid = mr.top + mr.height / 2;
      const same = lineRects.filter((r) => r.top <= mid && r.bottom >= mid);
      const left = Math.min(mr.left, ...same.map((r) => r.left));
      const right = Math.max(mr.right, ...same.map((r) => r.right));
      return { x: left - 8 + sx, y: mr.top - 4 + sy, w: right - left + 16, h: mr.height + 8 };
    });
    const bx = Math.min(...rows.map((r) => r.x));
    const by = Math.min(...rows.map((r) => r.y));
    const bw = Math.max(...rows.map((r) => r.x + r.w)) - bx;
    const bh = Math.max(...rows.map((r) => r.y + r.h)) - by;

    const el = document.createElement('div');
    el.id = 'flash';
    el.style.cssText = `left:${bx}px;top:${by}px;width:${bw}px;height:${bh}px`;
    const band = document.createElement('div');
    band.className = 'band';
    for (const r of rows) {
      const f = document.createElement('div');
      f.className = 'fill';
      f.style.cssText = `left:${r.x - bx}px;top:${r.y - by}px;width:${r.w}px;height:${r.h}px`;
      band.appendChild(f);
    }
    el.appendChild(band);
    for (const r of rects) {
      const w = Math.max(6, Math.round(r.width));
      const line = document.createElement('div');
      line.className = 'wave';
      line.style.cssText = `left:${r.left + sx - bx}px;top:${r.bottom + sy - by}px;width:${w}px`;
      line.innerHTML = `<svg width="${w}" height="5" viewBox="0 0 ${w} 5" fill="none"><path d="${wave(w)}" stroke="currentColor" stroke-width="1.4" stroke-linecap="round" stroke-linejoin="round"/></svg>`;
      el.appendChild(line);
    }
    document.body.appendChild(el);
    el.style.setProperty('--band', FLASH.band + 'ms');
    el.style.setProperty('--line', FLASH.line + 'ms');
    el.style.setProperty('--fade', FLASH.fade + 'ms');

    if (scroll) {
      const top = by - window.innerHeight * 0.35;
      const visible = by > sy + 60 && by + bh < sy + window.innerHeight - 60;
      if (!visible) window.scrollTo({ top: Math.max(0, top), behavior: 'smooth' });
    }
    const shown = FLASH.wait + FLASH.band + FLASH.line + FLASH.hold;
    flashTimers = [
      setTimeout(() => el.classList.add('on'), FLASH.wait),
      setTimeout(() => el.classList.add('out'), shown),
      setTimeout(clearFlash, shown + FLASH.fade + 50)
    ];
  };

  const pick = (i) => {
    const m = matches[i];
    if (!m) return;
    if (m.line !== undefined) {
      S.view.scrollToLine(m.line, window.innerHeight * 0.35);
      if (S.kind === 'log') setFollowing(atBottom());
    }
    const r = rangeForMatch(m);
    if (r) flashRange(r, m.line === undefined);
  };

  // Marks the first occurrence of `query` on source line `line` (folder search picks).
  const reveal = ({ line, query }) => {
    const needle = (query || '').toLowerCase();
    if (!needle) return;
    matchLen = needle.length;
    if (S.view || S.kind === 'text') {
      const raw = S.view ? S.view.raw : S.lines;
      const i = (raw[line] || '').toLowerCase().indexOf(needle);
      if (S.view) {
        S.view.scrollToLine(line, window.innerHeight * 0.35);
        const row = rowElement(line);
        const r = row && i >= 0 ? rangeIn(row, i, needle.length) : null;
        if (r) flashRange(r, false);
        return;
      }
      const el = root.querySelector(`.pl[data-line="${line}"]`);
      const r = el && i >= 0 ? rangeIn(el, i, needle.length) : null;
      if (r) flashRange(r, true);
      return;
    }
    // Markdown: the innermost block whose source range holds the line, then the hit inside it.
    let block = null;
    for (const el of root.querySelectorAll('[data-line]')) {
      const a = Number(el.dataset.line);
      const b = Number(el.dataset.lineEnd || a + 1);
      if (a <= line && line < b) block = el;
      else if (a > line) break;
    }
    const scope = block || root;
    const text = visibleText(scope).toLowerCase();
    const i = text.indexOf(needle);
    const r = i >= 0 ? rangeIn(scope, i, needle.length) : null;
    if (r) flashRange(r, true);
    else if (block) block.scrollIntoView({ block: 'center' });
  };

  window.Folio = {
    render,
    append,
    search,
    pick,
    reveal,
    clearSearch: () => { matches = []; clearFlash(); },
    scrollToHeading,
    setAccent,
    setStyle,
    setStale: (on) => document.body.classList.toggle('stale', !!on),
    selectionMarkdown,
    documentHTML: () => root.innerHTML,
    documentText: () => root.innerText
  };

  post({ type: 'ready' });
})();
