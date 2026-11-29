// Generated from tools/web/src by tools/web/build.mjs; edit the sources there.
(() => {
  // src/bridge.js
  var V = window.FolioVendor;
  var post = (msg) => {
    try {
      window.webkit.messageHandlers.folio.postMessage(msg);
    } catch (e) {
    }
  };
  var esc = (s) => s.replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;").replace(/"/g, "&quot;");

  // src/state.js
  var root = document.getElementById("root");
  var followBtn = document.getElementById("follow");
  var VIRTUAL_MIN_LINES = 5e3;
  var HIGHLIGHT_MAX = 1024 * 1024;
  var S = {
    kind: null,
    text: "",
    lines: null,
    // source lines, for everything but Markdown
    view: null,
    // LineView for code, log and large text
    heads: [],
    // headings the outline lists
    following: false,
    lastHeading: null,
    accent: null
  };
  var splitLines = (text) => text.replace(/\r\n?/g, "\n").split("\n");

  // src/kani.js
  var KANI_START = /^[ \t]*<!--[ \t]*kani(?=[\s:#]|-->|$)/;
  var FENCE = /^(`{3,}|~{3,})/;
  var stripKani = (text) => {
    const lines = text.replace(/\r\n?/g, "\n").split("\n");
    const out = [];
    let fence = null;
    let removed = false;
    let i = 0;
    const blank = (s2) => s2.trim() === "";
    while (i < lines.length) {
      const line = lines[i];
      const t = line.trim();
      if (fence) {
        if (t.startsWith(fence) && [...t].every((c) => c === fence[0])) fence = null;
        out.push(line);
        i++;
        continue;
      }
      const f = FENCE.exec(t);
      if (f) {
        fence = f[1];
        out.push(line);
        i++;
        continue;
      }
      if (KANI_START.test(line)) {
        let end = i;
        while (end < lines.length && !lines[end].includes("-->")) end++;
        if (end < lines.length) {
          removed = true;
          const last = lines[end];
          const after = last.slice(last.indexOf("-->") + 3).replace(/^[ \t]+/, "");
          if (after) {
            out.push(line.match(/^[ \t]*/)[0] + after);
            i = end + 1;
            continue;
          }
          let next = end + 1;
          if ((out.length === 0 || blank(out[out.length - 1])) && next < lines.length && blank(lines[next])) next++;
          i = next;
          continue;
        }
      }
      out.push(line);
      i++;
    }
    if (!removed) return text;
    let s = out.join("\n");
    s = s.replace(/^\n+/, "").replace(/\n+$/, "");
    return s;
  };

  // src/markdown.js
  var COPY_ICON = '<svg aria-hidden="true" width="15" height="15" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.7" stroke-linecap="round" stroke-linejoin="round"><rect x="8.5" y="8.5" width="11.5" height="11.5" rx="2.5"></rect><path d="M15.5 8.5V6.5A2.5 2.5 0 0 0 13 4H6.5A2.5 2.5 0 0 0 4 6.5V13a2.5 2.5 0 0 0 2.5 2.5h2"></path></svg>';
  var md = V.MarkdownIt({ html: true, linkify: true, typographer: false });
  md.use(V.frontMatter, () => {
  });
  md.use(V.footnote);
  md.use(V.taskLists, { enabled: false });
  md.use(V.katex, { throwOnError: false });
  md.use(V.alerts);
  md.core.ruler.push("folio_lines", (state) => {
    for (const t of state.tokens) {
      if (t.map && t.block && t.nesting === 1) {
        t.attrSet("data-line", String(t.map[0]));
        t.attrSet("data-line-end", String(t.map[1]));
      }
    }
  });
  var highlight = (code, lang) => {
    if (lang && V.hljs.getLanguage(lang)) {
      try {
        return V.hljs.highlight(code, { language: lang, ignoreIllegals: true }).value;
      } catch (e) {
      }
    }
    return esc(code);
  };
  md.renderer.rules.fence = (tokens, idx) => {
    const t = tokens[idx];
    const info = (t.info || "").trim().split(/\s+/)[0] || "";
    const lines = t.map ? ` data-line="${t.map[0]}" data-line-end="${t.map[1]}"` : "";
    const label = info ? `<span class="cb-lang">${esc(info)}</span>` : "";
    return `<div class="codeblock"${lines}><div class="cb-tools">${label}<button class="cb-copy" type="button" aria-label="\u62F7\u8D1D\u4EE3\u7801" title="\u62F7\u8D1D\u4EE3\u7801">${COPY_ICON}</button></div><pre><code>${highlight(t.content, info.toLowerCase())}</code></pre></div>
`;
  };
  md.renderer.rules.code_block = md.renderer.rules.fence;
  var htmlBlock = md.renderer.rules.html_block;
  md.renderer.rules.html_block = (tokens, idx, ...rest) => {
    const t = tokens[idx];
    if (KANI_START.test(t.content)) {
      const line = t.map ? t.map[0] : -1;
      if (!t.content.includes("-->")) {
        const lines = t.map ? ` data-line="${t.map[0]}" data-line-end="${t.map[1]}"` : "";
        return `<pre class="kani-broken"${lines}>${esc(t.content.replace(/\n+$/, ""))}</pre>
`;
      }
      return `<span class="kani-anchor" data-kani-line="${line}" hidden></span>
`;
    }
    return htmlBlock(tokens, idx, ...rest);
  };
  var tableOpen = md.renderer.rules.table_open || ((tokens, idx, opts, env, self) => self.renderToken(tokens, idx, opts));
  md.renderer.rules.table_open = (...args) => '<div class="table-wrap">' + tableOpen(...args);
  var tableClose = md.renderer.rules.table_close || ((tokens, idx, opts, env, self) => self.renderToken(tokens, idx, opts));
  md.renderer.rules.table_close = (...args) => tableClose(...args) + "</div>";
  var sanitize = (frag) => {
    frag.querySelectorAll("script, iframe, object, embed, frame, frameset, base, meta, link, form").forEach((el) => el.remove());
    frag.querySelectorAll("*").forEach((el) => {
      for (const a of Array.from(el.attributes)) {
        const n = a.name.toLowerCase();
        if (n.startsWith("on") || (n === "href" || n === "src" || n === "xlink:href" || n === "action") && /^\s*javascript:/i.test(a.value)) {
          el.removeAttribute(a.name);
        }
      }
    });
  };
  var slug = (text) => text.trim().toLowerCase().replace(/[^\p{L}\p{N}\s_-]/gu, "").replace(/\s+/g, "-") || "section";
  var renderMarkdown = (text, dateLine) => {
    const tpl = document.createElement("template");
    tpl.innerHTML = md.render(text);
    sanitize(tpl.content);
    const article2 = document.createElement("article");
    article2.className = "md";
    if (dateLine) {
      const date = document.createElement("div");
      date.className = "doc-date";
      date.textContent = dateLine;
      article2.appendChild(date);
    }
    article2.appendChild(tpl.content);
    const used = new Set(Array.from(article2.querySelectorAll("[id]")).map((el) => el.id));
    const all = Array.from(article2.querySelectorAll("h1, h2, h3, h4, h5, h6"));
    for (const h of all) {
      if (h.id) continue;
      const base = slug(h.textContent);
      let id = base;
      for (let i = 1; used.has(id); i++) id = base + "-" + i;
      used.add(id);
      h.id = id;
    }
    root.replaceChildren(article2);
    const h1s = all.filter((h) => h.tagName === "H1");
    S.heads = h1s.length === 1 ? all.filter((h) => h !== h1s[0]) : all;
    post({
      type: "outline",
      items: S.heads.map((h) => ({ id: h.id, level: Number(h.tagName[1]), text: h.textContent.trim() }))
    });
  };

  // src/lines.js
  var renderPlain = (lines) => {
    const div = document.createElement("div");
    div.className = "plain";
    div.innerHTML = lines.map((l, i) => `<div class="pl" data-line="${i}">${esc(l)}</div>`).join("");
    root.replaceChildren(div);
  };
  var splitHighlighted = (html) => {
    const out = [];
    const open = [];
    let cur = "";
    const re = /<span[^>]*>|<\/span>|[^<]+/g;
    let m;
    while (m = re.exec(html)) {
      const tok = m[0];
      if (tok.startsWith("<span")) {
        open.push(tok);
        cur += tok;
      } else if (tok === "</span>") {
        open.pop();
        cur += tok;
      } else {
        const parts = tok.split("\n");
        for (let i = 0; i < parts.length; i++) {
          if (i > 0) {
            out.push(cur + "</span>".repeat(open.length));
            cur = open.join("");
          }
          cur += parts[i];
        }
      }
    }
    out.push(cur);
    return out;
  };
  var TIME_RE = /^(\[?\d{4}-\d{2}-\d{2}[ T]\d{2}:\d{2}:\d{2}(?:[.,]\d+)?(?:Z|[+-]\d{2}:?\d{2})?\]?|\[?\d{2}:\d{2}:\d{2}(?:[.,]\d+)?\]?)/;
  var LEVEL_RE = /\b(FATAL|CRITICAL|ERROR|ERR|WARNING|WARN|INFO|NOTICE|DEBUG|TRACE)\b/;
  var levelClass = (lv) => /^(FATAL|CRITICAL|ERROR|ERR)$/.test(lv) ? "lv lv-error" : /^WARN/.test(lv) ? "lv lv-warn" : "lv";
  var formatLog = (line) => {
    let rest = line;
    let html = "";
    const t = TIME_RE.exec(rest);
    if (t) {
      html += `<span class="t">${esc(t[0])}</span>`;
      rest = rest.slice(t[0].length);
    }
    const lv = LEVEL_RE.exec(rest);
    if (lv && lv.index < 40) {
      html += esc(rest.slice(0, lv.index)) + `<span class="${levelClass(lv[1])}">${lv[1]}</span>` + esc(rest.slice(lv.index + lv[1].length));
    } else {
      html += esc(rest);
    }
    return html;
  };
  var logRows = (lines) => {
    const rows = lines.map(formatLog);
    if (rows.length > 1 && lines[lines.length - 1] === "") rows.pop();
    return rows;
  };
  var extendLogRows = (rows, lines, from) => {
    rows.length = Math.min(rows.length, from);
    for (let i = rows.length; i < lines.length; i++) rows.push(formatLog(lines[i]));
    if (rows.length > 1 && lines[lines.length - 1] === "") rows.pop();
    return rows;
  };
  var LineView = class {
    // `raw` are the source lines, for search and the column width; `rows` their HTML.
    constructor(kind, rows, raw, gutter) {
      this.kind = kind;
      this.rows = rows;
      this.raw = raw;
      this.gutter = gutter;
      this.fresh = /* @__PURE__ */ new Map();
      this.el = document.createElement("div");
      this.el.className = "lines " + kind;
      this.body = document.createElement("div");
      this.body.className = "rows";
      this.el.appendChild(this.body);
      this.virtual = false;
      this.rowH = 0;
      this.drawn = [-1, -1];
      this.longest = 0;
    }
    gutterWidth() {
      return Math.max(44, String(this.rows.length).length * 8 + 22);
    }
    // The longest source line, kept up to date as lines from `from` on change (they only grow in a log).
    measure(from) {
      if (from === 0) this.longest = 0;
      for (let i = from; i < this.raw.length; i++) if (this.raw[i].length > this.longest) this.longest = this.raw[i].length;
    }
    rowHTML(i) {
      const g = this.gutter ? `<span class="g" style="width:${this.gw}px">${i + 1}</span>` : "";
      const t = this.fresh.get(i);
      let cls = "ln";
      let style = "";
      if (t !== void 0) {
        const age = performance.now() - t;
        if (age < 2400) {
          cls += " fresh";
          style = ` style="animation-delay:-${Math.round(age)}ms"`;
        } else this.fresh.delete(i);
      }
      return `<div class="${cls}" data-line="${i}"${style}>${g}<span class="c">${this.rows[i] || " "}</span></div>`;
    }
    mount() {
      root.replaceChildren(this.el);
      this.measure(0);
      this.gw = this.gutterWidth();
      this.virtual = this.rows.length > VIRTUAL_MIN_LINES;
      this.el.classList.toggle("virtual", this.virtual);
      if (!this.virtual) {
        this.body.innerHTML = this.rows.map((_, i) => this.rowHTML(i)).join("");
        return;
      }
      this.body.innerHTML = this.rowHTML(0);
      this.rowH = this.body.firstElementChild.getBoundingClientRect().height || 20;
      this.layout();
    }
    layout() {
      const pad = parseFloat(getComputedStyle(this.el).paddingTop) + parseFloat(getComputedStyle(this.el).paddingBottom);
      this.el.style.height = this.rows.length * this.rowH + pad + "px";
      this.el.style.minWidth = this.longest ? `calc(${this.longest}ch + ${this.gutter ? this.gw : 0}px + 60px)` : "";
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
      let html = "";
      for (let i = first; i < last; i++) html += this.rowHTML(i);
      this.body.style.top = parseFloat(getComputedStyle(this.el).paddingTop) + first * this.rowH + "px";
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
      if (this.virtual) {
        this.layout();
        return;
      }
      this.gw = this.gutterWidth();
      while (this.body.children.length > from) this.body.lastElementChild.remove();
      let html = "";
      for (let i = from; i < this.rows.length; i++) html += this.rowHTML(i);
      this.body.insertAdjacentHTML("beforeend", html);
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
  };

  // src/style.js
  var baseEl = null;
  var setBase = (href) => {
    if (!href) return;
    if (!baseEl) {
      baseEl = document.createElement("base");
      document.head.prepend(baseEl);
    }
    baseEl.href = href;
  };
  var hexToRGB = (hex) => {
    const h = String(hex).replace("#", "");
    const f = h.length === 3 ? h.split("").map((x) => x + x).join("") : h.slice(0, 6);
    const n = parseInt(f, 16);
    return [n >> 16 & 255, n >> 8 & 255, n & 255].join(",");
  };
  var setAccent = (hex) => {
    const s = document.documentElement.style;
    const rgb = hexToRGB(hex);
    const dark = matchMedia("(prefers-color-scheme: dark)").matches;
    s.setProperty("--accent", hex);
    s.setProperty("--accent-soft", `rgba(${rgb},${dark ? 0.26 : 0.16})`);
    s.setProperty("--accent-select", `rgba(${rgb},${dark ? 0.4 : 0.28})`);
    S.accent = hex;
  };
  matchMedia("(prefers-color-scheme: dark)").addEventListener("change", () => {
    if (S.accent) setAccent(S.accent);
  });
  var SERIF = 'ui-serif, "New York", "Songti SC", Georgia, serif';
  var setStyle = (st) => {
    const s = document.documentElement.style;
    s.setProperty("--body-font", st.font === "serif" ? SERIF : "var(--sans)");
    if (st.size) s.setProperty("--body-size", st.size + "px");
    if (st.width) s.setProperty("--measure", st.width + "px");
    s.setProperty("--page-alpha", String(st.opacity === void 0 ? 1 : st.opacity));
    if (S.view && S.view.virtual) S.view.draw();
  };

  // src/outline.js
  var currentHeading = () => {
    let passed = null;
    for (const h of S.heads) {
      const r = h.getBoundingClientRect();
      if (r.top >= 0 && r.top < window.innerHeight) return h.id;
      if (r.top < 0) passed = h.id;
    }
    return passed || (S.heads[0] ? S.heads[0].id : null);
  };
  var gliding = null;
  var trackHeading = () => {
    if (!S.heads.length || gliding) return;
    const id = currentHeading();
    if (id !== S.lastHeading) {
      S.lastHeading = id;
      post({ type: "heading", id });
    }
  };
  var endGlide = () => {
    gliding = null;
    trackHeading();
  };
  var keepGliding = () => {
    if (gliding) {
      clearTimeout(gliding);
      gliding = setTimeout(endGlide, 150);
    }
  };
  var scrollToHeading = (id, smooth) => {
    const nth = /^:h(\d+)$/.exec(id);
    const el = nth ? root.querySelectorAll("h1, h2, h3, h4, h5, h6")[Number(nth[1])] : document.getElementById(id) || document.getElementsByName(id)[0];
    if (!el) return;
    const top = el.getBoundingClientRect().top + window.scrollY - 16;
    if (!smooth) {
      window.scrollTo({ top, behavior: "auto" });
      return;
    }
    clearTimeout(gliding);
    gliding = setTimeout(endGlide, 150);
    window.scrollTo({ top, behavior: "smooth" });
  };
  var captureAnchor = () => {
    if (S.view) return S.view.firstVisible();
    const els = root.querySelectorAll("[data-line]");
    let best = null;
    for (const el of els) {
      const r = el.getBoundingClientRect();
      if (r.bottom <= 0 || r.height === 0) continue;
      if (r.top > 0) {
        if (!best) best = { line: Number(el.dataset.line), delta: r.top };
        break;
      }
      best = { line: Number(el.dataset.line), delta: r.top };
    }
    return best;
  };
  var restoreAnchor = (a) => {
    if (!a) return;
    if (S.view) {
      S.view.scrollToLine(a.line, a.delta);
      return;
    }
    let target = null;
    for (const el of root.querySelectorAll("[data-line]")) {
      const n = Number(el.dataset.line);
      if (n <= a.line) target = el;
      else break;
    }
    if (target) window.scrollBy(0, target.getBoundingClientRect().top - a.delta);
  };
  var anchorTimer = null;
  var reportAnchor = () => {
    clearTimeout(anchorTimer);
    anchorTimer = setTimeout(() => {
      const a = captureAnchor();
      if (a) post({ type: "anchor", line: a.line, delta: a.delta });
    }, 250);
  };

  // src/follow.js
  var atBottom = () => window.scrollY + window.innerHeight >= document.documentElement.scrollHeight - 8;
  var scrollToBottom = () => {
    window.scrollTo(0, document.documentElement.scrollHeight);
    if (S.view) S.view.draw();
  };
  var setFollowing = (on) => {
    S.following = on;
    followBtn.hidden = S.kind !== "log";
    followBtn.classList.toggle("on", on);
    followBtn.setAttribute("aria-pressed", on ? "true" : "false");
  };

  // src/search.js
  var FLASH = { wait: 340, band: 320, line: 380, hold: 1e3, fade: 450 };
  var MAX_ITEMS = 300;
  var MAX_COUNT = 1e3;
  var matches = [];
  var BLOCKS = "p, li, pre, tr, blockquote, h1, h2, h3, h4, h5, h6, .ln, .pl, dd, dt, td, th";
  var matchLen = 0;
  var skipText = (node) => {
    const el = node.parentElement;
    return !el || !!el.closest(".cb-tools, .katex-mathml, .ln .g, .doc-date, script, style, #flash");
  };
  var sectionOf = (node) => {
    let title = "";
    for (const h of root.querySelectorAll("h1, h2, h3, h4, h5, h6")) {
      if (h.compareDocumentPosition(node) & Node.DOCUMENT_POSITION_FOLLOWING) title = h.textContent.trim();
      else break;
    }
    return title;
  };
  var clean = (s) => s.replace(/\s+/g, " ");
  var snippet = (text, i, len) => {
    const s = Math.max(0, i - 14);
    const end = i + len;
    return {
      before: (s > 0 ? "\u2026" : "") + clean(text.slice(s, i)).trimStart(),
      match: text.slice(i, end),
      after: clean(text.slice(end, end + 40)) + (end + 40 < text.length ? "\u2026" : "")
    };
  };
  var search = (q) => {
    matches = [];
    const needle = (q || "").toLowerCase();
    matchLen = needle.length;
    if (!needle) return { count: 0, items: [] };
    const items = [];
    if (S.view) {
      const raw = S.view.raw || [];
      for (let line = 0; line < raw.length && matches.length < MAX_COUNT; line++) {
        const low = raw[line].toLowerCase();
        for (let i = low.indexOf(needle); i !== -1 && matches.length < MAX_COUNT; i = low.indexOf(needle, i + needle.length)) {
          matches.push({ line, offset: i });
          if (items.length < MAX_ITEMS) items.push({ section: "\u7B2C " + (line + 1) + " \u884C", ...snippet(raw[line], i, needle.length) });
        }
      }
      return { count: matches.length, items };
    }
    const scan = (run2) => {
      const low = run2.text.toLowerCase().replace(/\n/g, " ");
      for (let i = low.indexOf(needle); i !== -1 && matches.length < MAX_COUNT; i = low.indexOf(needle, i + needle.length)) {
        matches.push({ start: positionIn(run2, i), end: positionIn(run2, i + needle.length) });
        if (items.length < MAX_ITEMS) items.push({ section: sectionOf(run2.parts[0].node), ...snippet(run2.text, i, needle.length) });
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
        run = { block, parts: [], text: "" };
      }
      run.parts.push({ node, start: run.text.length });
      run.text += node.nodeValue;
    }
    if (run && matches.length < MAX_COUNT) scan(run);
    return { count: matches.length, items };
  };
  var positionIn = (run, i) => {
    let k = run.parts.length - 1;
    while (k > 0 && run.parts[k].start > i) k--;
    return { node: run.parts[k].node, offset: i - run.parts[k].start };
  };
  var rangeIn = (el, offset, len) => {
    const walker = document.createTreeWalker(el, NodeFilter.SHOW_TEXT);
    const range = document.createRange();
    let pos = 0;
    let started = false;
    let node;
    while (node = walker.nextNode()) {
      if (skipText(node)) continue;
      const n = node.nodeValue.length;
      if (!started && offset < pos + n) {
        range.setStart(node, offset - pos);
        started = true;
      }
      if (started && offset + len <= pos + n) {
        range.setEnd(node, offset + len - pos);
        return range;
      }
      pos += n;
    }
    return null;
  };
  var visibleText = (el) => {
    const walker = document.createTreeWalker(el, NodeFilter.SHOW_TEXT);
    let out = "";
    let node;
    while (node = walker.nextNode()) if (!skipText(node)) out += node.nodeValue;
    return out;
  };
  var rowElement = (line) => {
    if (S.view && S.view.virtual) S.view.draw();
    const row = root.querySelector(`.ln[data-line="${line}"] .c`);
    return row;
  };
  var rangeForMatch = (m) => {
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
  var flashTimers = [];
  var clearFlash = () => {
    flashTimers.forEach(clearTimeout);
    flashTimers = [];
    const old = document.getElementById("flash");
    if (old) old.remove();
  };
  var clearSearch = () => {
    matches = [];
    clearFlash();
  };
  var wave = (w) => {
    let d = "M0 2.5";
    for (let x = 0, up = true; x < w; x += 3, up = !up) d += " q1.5 " + (up ? "-2.2" : "2.2") + " 3 0";
    return d;
  };
  var flashRange = (range, scroll) => {
    clearFlash();
    const rects = Array.from(range.getClientRects()).filter((r) => r.width > 0);
    if (!rects.length) return;
    const block = (range.startContainer.parentElement || root).closest(BLOCKS) || range.startContainer.parentElement;
    const blockRange = document.createRange();
    blockRange.selectNodeContents(block);
    const lineRects = Array.from(blockRange.getClientRects()).filter((r) => r.width > 0);
    const sx = window.scrollX;
    const sy = window.scrollY;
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
    const el = document.createElement("div");
    el.id = "flash";
    el.style.cssText = `left:${bx}px;top:${by}px;width:${bw}px;height:${bh}px`;
    const band = document.createElement("div");
    band.className = "band";
    for (const r of rows) {
      const f = document.createElement("div");
      f.className = "fill";
      f.style.cssText = `left:${r.x - bx}px;top:${r.y - by}px;width:${r.w}px;height:${r.h}px`;
      band.appendChild(f);
    }
    el.appendChild(band);
    for (const r of rects) {
      const w = Math.max(6, Math.round(r.width));
      const line = document.createElement("div");
      line.className = "wave";
      line.style.cssText = `left:${r.left + sx - bx}px;top:${r.bottom + sy - by}px;width:${w}px`;
      line.innerHTML = `<svg width="${w}" height="5" viewBox="0 0 ${w} 5" fill="none"><path d="${wave(w)}" stroke="currentColor" stroke-width="1.4" stroke-linecap="round" stroke-linejoin="round"/></svg>`;
      el.appendChild(line);
    }
    document.body.appendChild(el);
    el.style.setProperty("--band", FLASH.band + "ms");
    el.style.setProperty("--line", FLASH.line + "ms");
    el.style.setProperty("--fade", FLASH.fade + "ms");
    if (scroll) {
      const top = by - window.innerHeight * 0.35;
      const visible = by > sy + 60 && by + bh < sy + window.innerHeight - 60;
      if (!visible) window.scrollTo({ top: Math.max(0, top), behavior: "smooth" });
    }
    const shown = FLASH.wait + FLASH.band + FLASH.line + FLASH.hold;
    flashTimers = [
      setTimeout(() => el.classList.add("on"), FLASH.wait),
      setTimeout(() => el.classList.add("out"), shown),
      setTimeout(clearFlash, shown + FLASH.fade + 50)
    ];
  };
  var pick = (i) => {
    const m = matches[i];
    if (!m) return;
    if (m.line !== void 0) {
      S.view.scrollToLine(m.line, window.innerHeight * 0.35);
      if (S.kind === "log") setFollowing(atBottom());
    }
    const r = rangeForMatch(m);
    if (r) flashRange(r, m.line === void 0);
  };
  var reveal = ({ line, query }) => {
    const needle = (query || "").toLowerCase();
    if (!needle) return;
    matchLen = needle.length;
    if (S.view || S.kind === "text") {
      const raw = S.view ? S.view.raw : S.lines;
      const i2 = (raw[line] || "").toLowerCase().indexOf(needle);
      if (S.view) {
        S.view.scrollToLine(line, window.innerHeight * 0.35);
        const row = rowElement(line);
        const r3 = row && i2 >= 0 ? rangeIn(row, i2, needle.length) : null;
        if (r3) flashRange(r3, false);
        return;
      }
      const el = root.querySelector(`.pl[data-line="${line}"]`);
      const r2 = el && i2 >= 0 ? rangeIn(el, i2, needle.length) : null;
      if (r2) flashRange(r2, true);
      return;
    }
    let block = null;
    for (const el of root.querySelectorAll("[data-line]")) {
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
    else if (block) block.scrollIntoView({ block: "center" });
  };

  // src/anchor.js
  var CONTEXT = 32;
  var describe = (text, start, end) => ({
    quote: text.slice(start, end),
    prefix: text.slice(Math.max(0, start - CONTEXT), start),
    suffix: text.slice(end, end + CONTEXT)
  });
  var trim = (text, start, end) => {
    while (start < end && /\s/.test(text[start])) start++;
    while (end > start && /\s/.test(text[end - 1])) end--;
    return { start, end };
  };
  var sameEnding = (a, b) => {
    let n = 0;
    while (n < a.length && n < b.length && a[a.length - 1 - n] === b[b.length - 1 - n]) n++;
    return n;
  };
  var sameStart = (a, b) => {
    let n = 0;
    while (n < a.length && n < b.length && a[n] === b[n]) n++;
    return n;
  };
  var locate = (text, a, hint = 0) => {
    if (!a.quote) return null;
    let best = null;
    for (let i = text.indexOf(a.quote); i !== -1; i = text.indexOf(a.quote, i + 1)) {
      const end = i + a.quote.length;
      const context = sameEnding(text.slice(Math.max(0, i - CONTEXT), i), a.prefix || "") + sameStart(text.slice(end, end + CONTEXT), a.suffix || "");
      const distance = Math.abs(i - hint);
      if (!best || context > best.context || context === best.context && distance < best.distance) {
        best = { start: i, end, context, distance };
      }
    }
    return best && { start: best.start, end: best.end };
  };

  // src/comments-core.js
  var escRegex = (s) => s.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
  var wsPattern = (s) => s.trim().split(/\s+/).map(escRegex).join("\\s+");
  var mergeLineRects = (rects, gapTolerance = 16) => {
    const valid = [];
    for (const r of rects || []) {
      if (!r || r.width <= 0 || r.height <= 0) continue;
      valid.push({
        left: r.left,
        top: r.top,
        right: r.right !== void 0 ? r.right : r.left + r.width,
        bottom: r.bottom !== void 0 ? r.bottom : r.top + r.height,
        width: r.width,
        height: r.height
      });
    }
    if (!valid.length) return [];
    const canMerge = (a, b) => {
      const overlapY = Math.min(a.bottom, b.bottom) - Math.max(a.top, b.top);
      const minH = Math.min(a.height, b.height);
      if (minH <= 0 || overlapY <= 0.3 * minH) return false;
      return b.left <= a.right + gapTolerance && a.left <= b.right + gapTolerance;
    };
    const combine = (a, b) => {
      const left = Math.min(a.left, b.left);
      const top = Math.min(a.top, b.top);
      const right = Math.max(a.right, b.right);
      const bottom = Math.max(a.bottom, b.bottom);
      return { left, top, right, bottom, width: right - left, height: bottom - top };
    };
    const merged = [];
    for (const r of valid) {
      let placed3 = false;
      for (let i = 0; i < merged.length; i++) {
        if (canMerge(merged[i], r)) {
          merged[i] = combine(merged[i], r);
          placed3 = true;
          break;
        }
      }
      if (!placed3) merged.push(r);
    }
    let changed = true;
    while (changed) {
      changed = false;
      for (let i = 0; i < merged.length; i++) {
        for (let j = i + 1; j < merged.length; j++) {
          if (canMerge(merged[i], merged[j])) {
            merged[i] = combine(merged[i], merged[j]);
            merged.splice(j, 1);
            changed = true;
            break;
          }
        }
        if (changed) break;
      }
    }
    return merged;
  };
  var QUOTE_LIMIT = 80;
  var SEP = " \u2026 ";
  var parseQuoteSpec = (quote) => {
    const q = (quote || "").trim();
    if (!q) return null;
    const img = /^\[图片:\s*(.+)\]$/.exec(q);
    if (img) return { kind: "image", label: img[1].trim() };
    const code = /^\[代码(?::\s*(.+))?\]$/.exec(q);
    if (code) return { kind: "code", label: (code[1] || "").trim() };
    const splits = [];
    for (let i = q.indexOf(SEP); i > 0; i = q.indexOf(SEP, i + 1)) {
      const head = q.slice(0, i).trim();
      const tail = q.slice(i + SEP.length).trim();
      if (head && tail) splits.push({ head, tail });
    }
    if (splits.length) return { kind: "anchor", text: q, splits };
    if (q.endsWith("\u2026") && !q.endsWith("\u2026\u2026") && Array.from(q).length === QUOTE_LIMIT) {
      const prefix = q.slice(0, -1).trim();
      if (prefix) return { kind: "prefix", text: q, prefix };
    }
    return { kind: "exact", text: q };
  };
  var findAllMatches = (text, pattern) => {
    const re = new RegExp(pattern, "g");
    const out = [];
    let m;
    while ((m = re.exec(text)) !== null) {
      out.push({ start: m.index, end: m.index + m[0].length });
      if (m[0].length === 0) re.lastIndex++;
    }
    return out;
  };
  var matchQuoteInText = (text, spec, minEnd) => {
    if (!text || !spec) return null;
    const windowed = typeof minEnd === "number";
    const pick2 = (matches2) => {
      const ok = windowed ? matches2.filter((m) => m.end > minEnd) : matches2;
      if (!ok.length) return null;
      return windowed ? ok[ok.length - 1] : ok[0];
    };
    const whole = (s) => {
      const m = pick2(findAllMatches(text, wsPattern(s)));
      return m ? { start: m.start, end: m.end, partial: false } : null;
    };
    if (spec.kind === "exact") return whole(spec.text);
    if (spec.kind === "prefix") return whole(spec.text) || whole(spec.prefix);
    if (spec.kind === "anchor") {
      const verbatim = whole(spec.text);
      if (verbatim) return verbatim;
      let partial = null;
      for (const { head, tail } of spec.splits) {
        const heads = findAllMatches(text, wsPattern(head));
        let tails = findAllMatches(text, wsPattern(tail));
        if (windowed) tails = tails.filter((t) => t.end > minEnd);
        if (!tails.length) continue;
        for (let ti = tails.length - 1; ti >= 0; ti--) {
          const t = tails[ti];
          const before = heads.filter((h) => h.start <= t.start);
          if (before.length) return { start: before[before.length - 1].start, end: t.end, partial: false };
        }
        if (!partial) {
          const last = tails[tails.length - 1];
          partial = { start: last.start, end: last.end, partial: true };
        }
      }
      return partial;
    }
    return null;
  };
  var extractFilename = (src) => {
    if (!src) return "";
    const clean2 = String(src).split(/[?#]/)[0];
    const last = clean2.split("/").pop() || "";
    try {
      return decodeURIComponent(last);
    } catch {
      return last;
    }
  };
  var matchImageIndex = (images, label) => {
    if (!images || !images.length) return -1;
    const target = (label || "").trim();
    if (!target) return 0;
    for (let i = 0; i < images.length; i++) {
      const alt = (images[i].alt || "").trim();
      const fn = (images[i].filename || "").trim();
      if (alt && alt === target) return i;
      if (fn && fn === target) return i;
      if (alt && fn && `${alt} (${fn})` === target) return i;
    }
    return 0;
  };
  var brandOf = (author) => {
    const lower = (author || "").trim().toLowerCase();
    if (lower.startsWith("claude")) return "claude";
    if (lower.startsWith("codex") || lower.startsWith("openai")) return "codex";
    if (lower.startsWith("gemini") || lower.startsWith("antigravity")) return "gemini";
    if (lower.startsWith("cursor")) return "cursor";
    return "other";
  };
  var buildParticipants = (authors, working, me) => {
    const workingLower = new Set((working || []).map((a) => String(a).trim().toLowerCase()).filter(Boolean));
    const items = [];
    const seen = /* @__PURE__ */ new Set();
    for (const raw of authors || []) {
      const name = String(raw || "").trim();
      if (!name) continue;
      const key = name.toLowerCase();
      if (seen.has(key)) continue;
      seen.add(key);
      items.push({
        name,
        isMe: name === me,
        brand: name === me ? "me" : brandOf(name),
        working: workingLower.has(key)
      });
    }
    for (const raw of working || []) {
      const name = String(raw || "").trim();
      if (!name) continue;
      const key = name.toLowerCase();
      if (seen.has(key)) continue;
      seen.add(key);
      items.push({
        name,
        isMe: false,
        brand: brandOf(name),
        working: true
      });
    }
    if (items.length > 3) {
      return { shown: items.slice(0, 2), overflow: items.length - 2 };
    }
    return { shown: items, overflow: 0 };
  };

  // src/comments.js
  var reviewMode = false;
  var list = [];
  var userAvatar = null;
  var activeId = null;
  var placed = /* @__PURE__ */ new Map();
  var markHits = [];
  var contextTarget = null;
  var popoverScrollAnchor = null;
  var rafScheduled = false;
  var observedArticle = null;
  var isReviewMode = () => reviewMode;
  var layer = document.createElement("div");
  layer.id = "kani-layer";
  var marksLayer = document.createElement("div");
  marksLayer.id = "kani-marks";
  var pinsLayer = document.createElement("div");
  pinsLayer.id = "kani-pins";
  layer.appendChild(marksLayer);
  layer.appendChild(pinsLayer);
  document.body.appendChild(layer);
  var BUBBLE_ICON = '<svg aria-hidden="true" width="13" height="13" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.1" stroke-linecap="round" stroke-linejoin="round"><path d="M20 12.5a7.5 7.5 0 0 1-11 6.6L4 20l1.1-4.2A7.5 7.5 0 1 1 20 12.5Z"></path></svg>';
  var CHECK_ICON = '<svg aria-hidden="true" width="11" height="11" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.8" stroke-linecap="round" stroke-linejoin="round"><polyline points="20 6 9 17 4 12"></polyline></svg>';
  var AGENT_SVGS = {
    // Claude starburst
    claude: '<svg aria-hidden="true" width="11" height="11" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.5" stroke-linecap="round"><path d="M12 3v18M3 12h18M5.6 5.6l12.8 12.8M18.4 5.6L5.6 18.4"/></svg>',
    // Codex / OpenAI geometric hexagon knot
    codex: '<svg aria-hidden="true" width="11" height="11" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.2" stroke-linejoin="round"><polygon points="12 2.5 20.2 7.25 20.2 16.75 12 21.5 3.8 16.75 3.8 7.25"/><circle cx="12" cy="12" r="2.8"/></svg>',
    // Gemini / Antigravity 4-point sparkle
    gemini: '<svg aria-hidden="true" width="11" height="11" viewBox="0 0 24 24" fill="currentColor"><path d="M12 2c.7 5.2 4.8 9.3 10 10-5.2.7-9.3 4.8-10 10-.7-5.2-4.8-9.3-10-10 5.2-.7 9.3-4.8 10-10Z"/></svg>',
    // Cursor pointer
    cursor: '<svg aria-hidden="true" width="11" height="11" viewBox="0 0 24 24" fill="currentColor"><path d="M5.5 3.2 19 11.4l-6.1 1.6-2.8 5.8-4.6-15.6Z"/></svg>'
  };
  var selBtn = document.createElement("button");
  selBtn.id = "kani-sel-btn";
  selBtn.type = "button";
  selBtn.hidden = true;
  selBtn.innerHTML = BUBBLE_ICON + "<span>\u8BC4\u8BBA</span>";
  selBtn.addEventListener("mousedown", (e) => e.preventDefault());
  selBtn.addEventListener("click", (e) => {
    e.stopPropagation();
    commentSelection();
    hideSelBtn();
  });
  document.body.appendChild(selBtn);
  var hideSelBtn = () => {
    selBtn.hidden = true;
  };
  var imgBtn = document.createElement("button");
  imgBtn.id = "kani-img-btn";
  imgBtn.type = "button";
  imgBtn.hidden = true;
  imgBtn.title = "\u8BC4\u8BBA\u56FE\u7247";
  imgBtn.setAttribute("aria-label", "\u8BC4\u8BBA\u56FE\u7247");
  imgBtn.innerHTML = BUBBLE_ICON;
  var hoveredImg = null;
  imgBtn.addEventListener("mousedown", (e) => e.preventDefault());
  imgBtn.addEventListener("click", (e) => {
    e.stopPropagation();
    if (hoveredImg) emitImageComment(hoveredImg);
    hideImgBtn();
  });
  document.body.appendChild(imgBtn);
  var hideImgBtn = () => {
    imgBtn.hidden = true;
    hoveredImg = null;
  };
  var targetOf = (anchor) => {
    const parent = anchor.parentElement;
    if (parent && parent.tagName === "LI") return parent;
    let el = anchor.previousElementSibling;
    while (el && el.classList.contains("kani-anchor")) el = el.previousElementSibling;
    return el || parent && parent.closest("[data-line]") || null;
  };
  var isLookbackBlock = (b) => !b.classList.contains("kani-anchor") && !b.classList.contains("doc-date");
  var lookbackStart = (el, maxPrev = 8) => {
    const article2 = el.closest(".md") || root;
    const all = Array.from(article2.querySelectorAll("[data-line]")).filter(isLookbackBlock);
    let k = all.indexOf(el);
    if (k <= 0) return el;
    let n = 0;
    while (k > 0 && n < maxPrev) {
      k--;
      if (!all[k].contains(el)) n++;
    }
    return all[k];
  };
  var skipText2 = (n) => n.parentElement && n.parentElement.closest(".cb-tools, .katex-mathml, .kani-anchor");
  var indexRange = (from, to, anchor) => {
    const span = document.createRange();
    span.setStartBefore(from);
    span.setEndAfter(to);
    const nodes = [];
    let text = "";
    let block = null;
    let anchorStart = -1;
    const walker = document.createTreeWalker(span.commonAncestorContainer, NodeFilter.SHOW_TEXT, {
      acceptNode: (n) => skipText2(n) || !span.intersectsNode(n) ? NodeFilter.FILTER_REJECT : NodeFilter.FILTER_ACCEPT
    });
    for (let n = walker.nextNode(); n; n = walker.nextNode()) {
      const b = n.parentElement && n.parentElement.closest("[data-line]");
      if (b !== block) {
        if (block && text.length > 0 && !/\s$/.test(text)) text += " ";
        block = b;
      }
      if (anchorStart < 0 && anchor && anchor.contains(n)) anchorStart = text.length;
      nodes.push({ node: n, start: text.length, end: text.length + n.data.length });
      text += n.data;
    }
    return { text, nodes, anchorStart: anchorStart < 0 ? text.length : anchorStart };
  };
  var indexBlocks = (blocks) => indexRange(blocks[0], blocks[blocks.length - 1], null);
  var rangeFromMatch = (index, match) => {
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
  var findQuote = (el, quote) => {
    const spec = parseQuoteSpec(quote);
    if (!spec) return null;
    if (spec.kind === "image") {
      const imgs = Array.from(el.querySelectorAll("img"));
      if (!imgs.length) return null;
      const candidates = imgs.map((img) => ({
        alt: img.getAttribute("alt") || "",
        filename: extractFilename(img.getAttribute("src") || img.src || "")
      }));
      const idx = matchImageIndex(candidates, spec.label);
      return idx >= 0 ? { type: "element", element: imgs[idx] } : null;
    }
    if (spec.kind === "code") {
      const cb = el.classList.contains("codeblock") ? el : el.querySelector(".codeblock");
      return cb ? { type: "element", element: cb } : null;
    }
    const singleIdx = indexBlocks([el]);
    const singleHit = matchQuoteInText(singleIdx.text, spec);
    if (singleHit && !singleHit.partial) {
      const r = rangeFromMatch(singleIdx, singleHit);
      if (r) return { type: "range", range: r };
    }
    const from = lookbackStart(el, 8);
    if (from !== el) {
      const multiIdx = indexRange(from, el, el);
      const multiHit = matchQuoteInText(multiIdx.text, spec, multiIdx.anchorStart);
      if (multiHit) {
        const r = rangeFromMatch(multiIdx, multiHit);
        if (r) return { type: "range", range: r };
      }
    } else if (singleHit) {
      const r = rangeFromMatch(singleIdx, singleHit);
      if (r) return { type: "range", range: r };
    }
    return null;
  };
  var syncCodeblockTriggers = () => {
    const article2 = root.querySelector(".md");
    if (!article2) return;
    for (const tools of article2.querySelectorAll(".codeblock > .cb-tools")) {
      if (tools.querySelector(".cb-comment")) continue;
      const btn = document.createElement("button");
      btn.className = "cb-comment";
      btn.type = "button";
      btn.setAttribute("aria-label", "\u8BC4\u8BBA\u4EE3\u7801\u5757");
      btn.title = "\u8BC4\u8BBA\u4EE3\u7801\u5757";
      btn.innerHTML = BUBBLE_ICON;
      tools.insertBefore(btn, tools.firstChild);
    }
  };
  var buildAvatarHTML = (p) => {
    const workingCls = p.working ? " working" : "";
    if (p.isMe && userAvatar) {
      return `<span class="kani-av kani-av-me${workingCls}" title="${esc(p.name)}"><img src="${esc(userAvatar)}" alt=""></span>`;
    }
    if (!p.isMe && AGENT_SVGS[p.brand]) {
      return `<span class="kani-av kani-av-${p.brand}${workingCls}" title="${esc(p.name)}">${AGENT_SVGS[p.brand]}</span>`;
    }
    const initial = esc((p.name || "?").slice(0, 1).toUpperCase());
    const cls = p.isMe ? "kani-av-me" : "kani-av-other";
    return `<span class="kani-av ${cls}${workingCls}" title="${esc(p.name)}">${initial}</span>`;
  };
  var SCROLLERS = ".codeblock pre, .table-wrap, .katex-display";
  var textRects = (range) => {
    const out = [];
    const container = range.commonAncestorContainer;
    const nodes = [];
    if (container.nodeType === 3) {
      nodes.push(container);
    } else {
      const walker = document.createTreeWalker(container, NodeFilter.SHOW_TEXT, {
        acceptNode: (n) => skipText2(n) || !range.intersectsNode(n) ? NodeFilter.FILTER_REJECT : NodeFilter.FILTER_ACCEPT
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
        if (!clip) {
          out.push(r);
          continue;
        }
        const left = Math.max(r.left, clip.left), right = Math.min(r.right, clip.right);
        const top = Math.max(r.top, clip.top), bottom = Math.min(r.bottom, clip.bottom);
        if (right > left && bottom > top) out.push({ left, top, right, bottom, width: right - left, height: bottom - top });
      }
    }
    return out;
  };
  var clearOverlays = () => {
    placed = /* @__PURE__ */ new Map();
    markHits = [];
    marksLayer.replaceChildren();
    pinsLayer.replaceChildren();
    hideImgBtn();
  };
  var applyComments = () => {
    clearOverlays();
    if (S.kind !== "markdown" || S.view) {
      hideSelBtn();
      return;
    }
    syncCodeblockTriggers();
    ensureArticleObserver();
    const anchors = new Map(Array.from(root.querySelectorAll(".kani-anchor")).map((a) => [Number(a.dataset.kaniLine), a]));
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
        post({ type: "commentsPlaced", missing });
      }
      return;
    }
    const article2 = root.querySelector(".md");
    const articleRect = article2 ? article2.getBoundingClientRect() : null;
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
      const stateCls = (c.pending ? " pending" : " open") + (isActive ? " active" : "");
      if (target && target.type === "range") {
        const bands = mergeLineRects(textRects(target.range));
        if (bands.length) firstBox = bands[0];
        for (const b of bands) {
          const left = b.left - 3;
          const top2 = b.top - 1.5;
          const width = b.width + 6;
          const height = b.height + 3;
          const div = document.createElement("div");
          div.className = "kani-mark" + stateCls;
          div.dataset.commentId = c.id;
          div.style.left = left + scrollX + "px";
          div.style.top = top2 + scrollY + "px";
          div.style.width = width + "px";
          div.style.height = height + "px";
          marksLayer.appendChild(div);
          markHits.push({ id: c.id, left: left + scrollX, top: top2 + scrollY, right: left + width + scrollX, bottom: top2 + height + scrollY });
        }
      } else if (target && target.type === "element") {
        const rect = target.element.getBoundingClientRect();
        if (rect.width > 0 && rect.height > 0) {
          firstBox = rect;
          const div = document.createElement("div");
          div.className = "kani-mark kani-mark-el" + stateCls;
          div.dataset.commentId = c.id;
          div.style.left = rect.left + scrollX - 2 + "px";
          div.style.top = rect.top + scrollY - 2 + "px";
          div.style.width = rect.width + 4 + "px";
          div.style.height = rect.height + 4 + "px";
          marksLayer.appendChild(div);
          markHits.push({ id: c.id, left: rect.left + scrollX - 2, top: rect.top + scrollY - 2, right: rect.right + scrollX + 2, bottom: rect.bottom + scrollY + 2 });
        }
      }
      const anchorBox = firstBox || el.getBoundingClientRect();
      let top = anchorBox.top + scrollY + (anchorBox.height > 26 ? 0 : (anchorBox.height - 24) / 2);
      while (taken.some((t) => Math.abs(t - top) < 28)) top += 28;
      taken.push(top);
      const participants = buildParticipants(c.authors || [], c.working || [], c.me || "");
      const pin = document.createElement("button");
      pin.type = "button";
      pin.className = "kani-pin kani-bubble" + (c.unread ? " unread" : "") + (c.pending ? " pending" : "") + (isActive ? " active" : "");
      pin.dataset.commentId = c.id;
      let html = '<span class="kani-avs">' + participants.shown.map(buildAvatarHTML).join("") + "</span>";
      if (participants.overflow > 0) {
        html += `<span class="kani-more">+${participants.overflow}</span>`;
      }
      if (c.pending) {
        html += `<span class="kani-check" aria-hidden="true">${CHECK_ICON}</span>`;
      }
      pin.innerHTML = html;
      pin.title = c.pending ? "\u5DF2\u5904\u7406\uFF0C\u5F85\u786E\u8BA4" : "\u8BA8\u8BBA";
      pin.setAttribute("aria-label", (c.pending ? "\u5DF2\u5904\u7406\u7684\u8BA8\u8BBA\uFF0C" : "\u8BA8\u8BBA\uFF0C") + `${c.count || 1} \u6761` + (c.unread ? "\uFF0C\u6709\u65B0\u56DE\u590D" : ""));
      pin.style.top = top + "px";
      pin.style.left = "0px";
      pinsLayer.appendChild(pin);
      const pinW = pin.offsetWidth || 40;
      const marginLeft = articleRight + 14;
      const fitsMargin = marginLeft + pinW <= window.innerWidth - 10;
      const viewportLeft = fitsMargin ? marginLeft : Math.max(8, Math.min(articleRight - pinW, window.innerWidth - pinW - 10));
      pin.style.left = viewportLeft + scrollX + "px";
      pin.addEventListener("click", (e) => {
        e.stopPropagation();
        const r = pin.getBoundingClientRect();
        popoverScrollAnchor = window.scrollY;
        post({ type: "commentClicked", id: c.id, x: r.left, y: r.top, w: r.width, h: r.height });
      });
      placed.set(c.id, { target, el, top });
    }
    post({ type: "commentsPlaced", missing });
  };
  var scheduleApplyComments = () => {
    if (rafScheduled) return;
    rafScheduled = true;
    requestAnimationFrame(() => {
      rafScheduled = false;
      applyComments();
    });
  };
  var articleObserver = new ResizeObserver(() => {
    if (reviewMode && list.length) scheduleApplyComments();
  });
  var ensureArticleObserver = () => {
    const article2 = root.querySelector(".md");
    if (article2 === observedArticle) return;
    if (observedArticle) articleObserver.unobserve(observedArticle);
    observedArticle = article2;
    if (article2) articleObserver.observe(article2);
  };
  root.addEventListener("load", (e) => {
    if (e.target && e.target.tagName === "IMG" && reviewMode && list.length) scheduleApplyComments();
  }, true);
  if (document.fonts && document.fonts.ready) {
    document.fonts.ready.then(() => {
      if (reviewMode && list.length) scheduleApplyComments();
    });
  }
  window.addEventListener("resize", () => {
    if (reviewMode && list.length) scheduleApplyComments();
  });
  document.addEventListener("scroll", (e) => {
    if (e.target !== document && reviewMode && list.length) scheduleApplyComments();
  }, true);
  var setReviewMode = (on) => {
    const next = !!on;
    if (next === reviewMode) return;
    reviewMode = next;
    document.body.classList.toggle("review-mode", reviewMode);
    if (!reviewMode) {
      hideSelBtn();
      hideImgBtn();
    }
    applyComments();
  };
  var setComments = (payload) => {
    if (Array.isArray(payload)) {
      list = payload;
    } else if (payload && typeof payload === "object") {
      list = payload.items || [];
      userAvatar = payload.userAvatar || null;
      if ("active" in payload) activeId = payload.active || null;
    } else {
      list = [];
    }
    applyComments();
  };
  var setActiveComment = (id) => {
    activeId = id || null;
    if (activeId) popoverScrollAnchor = window.scrollY;
    else popoverScrollAnchor = null;
    for (const el of marksLayer.querySelectorAll(".kani-mark")) {
      el.classList.toggle("active", el.dataset.commentId === activeId);
    }
    for (const el of pinsLayer.querySelectorAll(".kani-pin")) {
      el.classList.toggle("active", el.dataset.commentId === activeId);
    }
  };
  var scrollToComment = (id) => {
    const p = placed.get(id);
    if (!p) {
      const item = list.find((c) => c.id === id);
      if (!item) return;
      const anchor = root.querySelector(`.kani-anchor[data-kani-line="${item.line}"]`);
      const el = anchor && targetOf(anchor);
      if (!el) return;
      const top = el.getBoundingClientRect().top + window.scrollY;
      window.scrollTo({ top: top - window.innerHeight * 0.3, behavior: "smooth" });
      flashElement(el);
      return;
    }
    window.scrollTo({ top: p.top - window.innerHeight * 0.3, behavior: "smooth" });
    flashElement(p.el);
  };
  var flashElement = (el) => {
    el.classList.remove("kani-flash");
    void el.offsetWidth;
    el.classList.add("kani-flash");
    setTimeout(() => el.classList.remove("kani-flash"), 1400);
  };
  var blockOf = (node) => {
    const el = node && (node.nodeType === 1 ? node : node.parentElement);
    return el ? el.closest("[data-line]") : null;
  };
  var isAtBlockStart = (block, node, offset) => {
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
  var normalizeEndBlock = (range) => {
    const rawEnd = blockOf(range.endContainer);
    if (!rawEnd || !isAtBlockStart(rawEnd, range.endContainer, range.endOffset)) return rawEnd;
    const startBlock = blockOf(range.startContainer);
    if (startBlock && startBlock === rawEnd) return rawEnd;
    const ancestor = range.commonAncestorContainer.nodeType === 1 ? range.commonAncestorContainer : range.commonAncestorContainer.parentElement;
    if (ancestor) {
      let lastBlock = null;
      const walker = document.createTreeWalker(ancestor, NodeFilter.SHOW_TEXT);
      for (let n = walker.nextNode(); n; n = walker.nextNode()) {
        if (!n.data || !n.data.trim()) continue;
        if (range.comparePoint(n, 0) < 0) continue;
        if (range.comparePoint(n, n.data.length) > 0) {
          if (range.comparePoint(n, 0) === 0 && n !== range.endContainer) {
            const b2 = blockOf(n);
            if (b2 && b2 !== rawEnd) lastBlock = b2;
          }
          break;
        }
        const b = blockOf(n);
        if (b && b !== rawEnd) lastBlock = b;
      }
      if (lastBlock) return lastBlock;
    }
    let prev = rawEnd.previousElementSibling;
    while (prev && (prev.classList.contains("kani-anchor") || !prev.hasAttribute("data-line"))) {
      prev = prev.previousElementSibling;
    }
    return prev || startBlock || rawEnd;
  };
  var emitImageComment = (img) => {
    const block = img.closest("[data-line]");
    const line = block ? Number(block.dataset.line) : 0;
    const alt = (img.getAttribute("alt") || "").trim();
    const filename = extractFilename(img.getAttribute("src") || img.src || "");
    const siblings = block ? Array.from(block.querySelectorAll("img")) : [img];
    const disambiguate = siblings.length > 1 && (!alt || siblings.filter((x) => (x.getAttribute("alt") || "").trim() === alt).length > 1);
    const rect = img.getBoundingClientRect();
    popoverScrollAnchor = window.scrollY;
    post({
      type: "comment",
      line,
      startLine: line,
      endLine: line,
      kind: "image",
      quote: alt || filename,
      alt,
      filename,
      disambiguate,
      x: rect.left,
      y: rect.top,
      w: rect.width,
      h: rect.height
    });
  };
  var emitCodeComment = (cb) => {
    const line = Number(cb.dataset.line) || 0;
    const langEl = cb.querySelector(".cb-lang");
    const language = langEl ? langEl.textContent.trim() : "";
    const pre = cb.querySelector("pre");
    const code = pre ? pre.textContent : "";
    const rect = cb.getBoundingClientRect();
    popoverScrollAnchor = window.scrollY;
    post({
      type: "comment",
      line,
      startLine: line,
      endLine: line,
      kind: "code",
      quote: code,
      language,
      x: rect.left,
      y: rect.top,
      w: rect.width,
      h: rect.height
    });
  };
  var setContextTarget = (target) => {
    contextTarget = null;
    if (S.kind !== "markdown" || S.view || !target) return false;
    const img = target.closest && target.closest(".md img");
    if (img && img.closest("[data-line]")) {
      contextTarget = { kind: "image", el: img };
      return true;
    }
    const cb = target.closest && target.closest(".md .codeblock[data-line]");
    if (cb) {
      contextTarget = { kind: "code", el: cb };
      return true;
    }
    return false;
  };
  var commentSelection = () => {
    if (S.kind !== "markdown" || S.view) return false;
    const sel = window.getSelection();
    if (sel && !sel.isCollapsed && sel.rangeCount && sel.toString().trim()) {
      const r = sel.getRangeAt(0);
      if (!root.contains(r.commonAncestorContainer)) return false;
      const startBlock = blockOf(r.startContainer);
      const endBlock = normalizeEndBlock(r) || startBlock;
      const startLine = startBlock ? Number(startBlock.dataset.line) : 0;
      const endLine = endBlock ? Number(endBlock.dataset.line) : startLine;
      const text = sel.toString();
      if (startBlock && startBlock === endBlock && startBlock.classList.contains("codeblock")) {
        const pre = startBlock.querySelector("pre");
        if (pre && text.trim() === pre.textContent.trim()) {
          emitCodeComment(startBlock);
          return true;
        }
      }
      const rect = r.getBoundingClientRect();
      popoverScrollAnchor = window.scrollY;
      post({
        type: "comment",
        line: endLine,
        startLine,
        endLine,
        kind: "text",
        quote: text,
        x: rect.left,
        y: rect.top,
        w: rect.width,
        h: rect.height
      });
      return true;
    }
    if (contextTarget) {
      const t = contextTarget;
      contextTarget = null;
      if (t.kind === "image") emitImageComment(t.el);
      else if (t.kind === "code") emitCodeComment(t.el);
      return true;
    }
    return false;
  };
  var showSelBtn = () => {
    if (!reviewMode || S.kind !== "markdown" || S.view) return hideSelBtn();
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
    selBtn.style.left = x + "px";
    selBtn.style.top = y + "px";
  };
  document.addEventListener("mouseup", (e) => {
    if (!reviewMode || e.button !== 0) return;
    if (selBtn.contains(e.target) || imgBtn.contains(e.target) || e.target.closest(".kani-pin, .cb-tools")) return;
    setTimeout(showSelBtn, 0);
  });
  document.addEventListener("selectionchange", () => {
    const sel = window.getSelection();
    if (!sel || sel.isCollapsed) hideSelBtn();
  });
  document.addEventListener("keydown", (e) => {
    if (e.key === "Escape") hideSelBtn();
  });
  window.addEventListener("scroll", () => {
    hideSelBtn();
    hideImgBtn();
    if (popoverScrollAnchor !== null && Math.abs(window.scrollY - popoverScrollAnchor) > 8) {
      popoverScrollAnchor = null;
      post({ type: "dismissCommentPopover" });
    }
  }, { passive: true });
  document.addEventListener("click", (e) => {
    const cbBtn = e.target.closest(".cb-comment");
    if (cbBtn) {
      e.preventDefault();
      e.stopPropagation();
      const cb = cbBtn.closest(".codeblock");
      if (cb) emitCodeComment(cb);
      return;
    }
    if (!reviewMode || !markHits.length) return;
    if (e.target.closest("a, button, .kani-pin, #kani-sel-btn, #kani-img-btn, #ann-bar, .cb-tools")) return;
    const sel = window.getSelection();
    if (sel && !sel.isCollapsed) return;
    const px = e.clientX + window.scrollX;
    const py = e.clientY + window.scrollY;
    for (let i = markHits.length - 1; i >= 0; i--) {
      const h = markHits[i];
      if (px >= h.left && px <= h.right && py >= h.top && py <= h.bottom) {
        popoverScrollAnchor = window.scrollY;
        post({ type: "commentClicked", id: h.id, x: e.clientX, y: e.clientY, w: 1, h: 1 });
        return;
      }
    }
  });
  document.addEventListener("mouseover", (e) => {
    if (!reviewMode || S.kind !== "markdown" || S.view) return;
    if (e.target === imgBtn || imgBtn.contains(e.target)) return;
    const img = e.target.closest && e.target.closest(".md img");
    if (img && img.closest("[data-line]")) {
      hoveredImg = img;
      const rect = img.getBoundingClientRect();
      imgBtn.style.left = rect.right - 34 + "px";
      imgBtn.style.top = rect.top + 8 + "px";
      imgBtn.hidden = false;
    } else if (hoveredImg) {
      hideImgBtn();
    }
  });

  // src/annotations.js
  var COLORS = ["yellow", "green", "blue", "pink"];
  var LABEL = { yellow: "\u9EC4\u8272\u9AD8\u4EAE", green: "\u7EFF\u8272\u9AD8\u4EAE", blue: "\u84DD\u8272\u9AD8\u4EAE", pink: "\u7C89\u8272\u9AD8\u4EAE" };
  var SKIP = ".cb-tools, .katex-mathml, .ln .g, .doc-date, script, style, #flash, #ann-bar, #ann-layer";
  var list2 = [];
  var numbers = false;
  var placed2 = /* @__PURE__ */ new Map();
  var supported = () => !!(window.CSS && CSS.highlights && window.Highlight);
  var annotatable = () => S.kind === "markdown" || S.kind === "text" && !S.view;
  var indexText = () => {
    const nodes = [];
    const at = /* @__PURE__ */ new Map();
    let text = "";
    const walker = document.createTreeWalker(root, NodeFilter.SHOW_TEXT, {
      acceptNode: (n) => !n.parentElement || n.parentElement.closest(SKIP) ? NodeFilter.FILTER_REJECT : NodeFilter.FILTER_ACCEPT
    });
    for (let n = walker.nextNode(); n; n = walker.nextNode()) {
      nodes.push({ node: n, start: text.length });
      at.set(n, text.length);
      text += n.data;
    }
    return { text, nodes, at };
  };
  var offsetOf = (index, container, offset) => {
    if (container.nodeType === 3 && index.at.has(container)) return index.at.get(container) + offset;
    const point = document.createRange();
    point.setStart(container, offset);
    for (const e of index.nodes) if (point.comparePoint(e.node, 0) >= 0) return e.start;
    return index.text.length;
  };
  var pointAt = (index, pos, isEnd) => {
    const ns = index.nodes;
    let lo = 0;
    let hi = ns.length - 1;
    while (lo < hi) {
      const mid = lo + hi + 1 >> 1;
      if (ns[mid].start < pos || !isEnd && ns[mid].start === pos) lo = mid;
      else hi = mid - 1;
    }
    const e = ns[lo];
    return { node: e.node, offset: Math.min(Math.max(pos - e.start, 0), e.node.data.length) };
  };
  var hintFor = (index, blocks, line) => {
    let el = null;
    for (const b of blocks) {
      if (Number(b.dataset.line) <= line) el = b;
      else break;
    }
    if (!el) return 0;
    const walker = document.createTreeWalker(el, NodeFilter.SHOW_TEXT);
    for (let n = walker.nextNode(); n; n = walker.nextNode()) if (index.at.has(n)) return index.at.get(n);
    return 0;
  };
  var blockOf2 = (node) => {
    const el = node.nodeType === 1 ? node : node.parentElement;
    return el ? el.closest("[data-line]") : null;
  };
  var setAnnotations = (p) => {
    list2 = p.items || [];
    numbers = !!p.numbers;
    applyAnnotations();
  };
  var sets = null;
  var applyAnnotations = () => {
    if (!supported()) return;
    if (!sets) {
      sets = Object.fromEntries(COLORS.map((c) => [c, new Highlight()]));
      for (const c of COLORS) CSS.highlights.set("folio-ann-" + c, sets[c]);
    }
    for (const c of COLORS) sets[c].clear();
    placed2 = /* @__PURE__ */ new Map();
    const found = [];
    const missing = [];
    if (annotatable() && list2.length) {
      const index = indexText();
      const blocks = Array.from(root.querySelectorAll("[data-line]"));
      for (const a of list2) {
        const at = index.nodes.length ? locate(index.text, a, hintFor(index, blocks, a.line)) : null;
        if (!at) {
          missing.push(a.id);
          continue;
        }
        const s = pointAt(index, at.start, false);
        const e = pointAt(index, at.end, true);
        const r = document.createRange();
        r.setStart(s.node, s.offset);
        r.setEnd(e.node, e.offset);
        (sets[a.color] || sets.yellow).add(r);
        found.push({ id: a.id, start: at.start, range: r, color: a.color });
      }
    }
    found.sort((x, y) => x.start - y.start);
    for (const f of found) placed2.set(f.id, f.range);
    drawNumbers(found);
    if (annotatable()) post({ type: "annotations", found: found.map((f) => f.id), missing });
  };
  var layer2 = document.createElement("div");
  layer2.id = "ann-layer";
  document.body.appendChild(layer2);
  var drawNumbers = (found) => {
    layer2.replaceChildren();
    if (!numbers) return;
    found.forEach((f, i) => {
      const rects = f.range.getClientRects();
      const last = rects[rects.length - 1];
      if (!last) return;
      const n = document.createElement("span");
      n.className = "ann-no " + f.color;
      n.textContent = String(i + 1);
      n.style.left = last.right + window.scrollX + 1 + "px";
      n.style.top = last.top + window.scrollY - 7 + "px";
      layer2.appendChild(n);
    });
  };
  window.addEventListener("resize", () => {
    if (numbers && placed2.size) applyAnnotations();
  });
  var scrollToAnnotation = (id) => {
    const r = placed2.get(id);
    if (!r) return;
    const rect = r.getBoundingClientRect();
    window.scrollTo({ top: window.scrollY + rect.top - window.innerHeight * 0.3, behavior: "smooth" });
  };
  var watched = null;
  var checkWatched = () => {
    const r = watched && placed2.get(watched.id);
    if (!r) return;
    const rect = r.getBoundingClientRect();
    if (rect.bottom > 0 && rect.top < window.innerHeight) {
      watched.seen = true;
    } else if (watched.seen) {
      post({ type: "annotationLeft", id: watched.id });
      watched = null;
    }
  };
  var watchAnnotation = (id) => {
    watched = id ? { id, seen: false } : null;
    checkWatched();
  };
  window.addEventListener("scroll", checkWatched, { passive: true });
  var annotateSelection = (color, withNote) => {
    const sel = window.getSelection();
    if (!sel || sel.isCollapsed || !sel.rangeCount || !annotatable()) return false;
    const r = sel.getRangeAt(0);
    if (!root.contains(r.commonAncestorContainer)) return false;
    const index = indexText();
    const span = trim(index.text, offsetOf(index, r.startContainer, r.startOffset), offsetOf(index, r.endContainer, r.endOffset));
    if (span.end <= span.start) return false;
    const block = blockOf2(r.startContainer);
    post({
      type: "annotate",
      ...describe(index.text, span.start, span.end),
      line: block ? Number(block.dataset.line) : 0,
      color: color || "yellow",
      withNote: !!withNote
    });
    sel.removeAllRanges();
    return true;
  };
  var bar = document.createElement("div");
  bar.id = "ann-bar";
  bar.hidden = true;
  bar.setAttribute("role", "toolbar");
  bar.innerHTML = COLORS.map((c) => `<button class="sw ${c}" data-color="${c}" aria-label="${LABEL[c]}" title="${LABEL[c]}"></button>`).join("") + '<span class="sep"></span><button class="act" data-act="note">\u7B14\u8BB0</button><button class="act chip" data-act="comment"><svg aria-hidden="true" width="13" height="13" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.2" stroke-linecap="round" stroke-linejoin="round"><path d="M20 12.5a7.5 7.5 0 0 1-11 6.6L4 20l1.1-4.2A7.5 7.5 0 1 1 20 12.5Z"></path></svg>\u8BC4\u8BBA</button><button class="act" data-act="copy">\u62F7\u8D1D</button>';
  document.body.appendChild(bar);
  var hideBar = () => {
    bar.hidden = true;
  };
  var showBar = () => {
    if (isReviewMode() && S.kind === "markdown" && !S.view) return hideBar();
    const sel = window.getSelection();
    if (!sel || sel.isCollapsed || !sel.rangeCount || !annotatable() || !sel.toString().trim()) return hideBar();
    const r = sel.getRangeAt(0);
    if (!root.contains(r.commonAncestorContainer)) return hideBar();
    const rect = r.getBoundingClientRect();
    bar.querySelector('[data-act="comment"]').hidden = S.kind !== "markdown" || !!S.view;
    bar.hidden = false;
    const w = bar.offsetWidth;
    const x = Math.min(Math.max(8, rect.left + rect.width / 2 - w / 2), window.innerWidth - w - 8);
    const y = rect.top > 54 ? rect.top - 46 : rect.bottom + 8;
    bar.style.left = x + "px";
    bar.style.top = y + "px";
  };
  bar.addEventListener("mousedown", (e) => e.preventDefault());
  bar.addEventListener("click", (e) => {
    const b = e.target.closest("button");
    if (!b) return;
    if (b.dataset.color) annotateSelection(b.dataset.color, false);
    else if (b.dataset.act === "note") annotateSelection("yellow", true);
    else if (b.dataset.act === "comment") commentSelection();
    else if (b.dataset.act === "copy") post({ type: "copySelection" });
    hideBar();
  });
  document.addEventListener("mouseup", (e) => {
    if (bar.contains(e.target) || e.button !== 0) return;
    setTimeout(showBar, 0);
  });
  document.addEventListener("selectionchange", () => {
    const sel = window.getSelection();
    if (!sel || sel.isCollapsed) hideBar();
  });
  window.addEventListener("scroll", hideBar, { passive: true });
  document.addEventListener("keydown", (e) => {
    if (e.key === "Escape") hideBar();
  });
  document.addEventListener("click", (e) => {
    if (!placed2.size || bar.contains(e.target) || e.target.closest("a")) return;
    const sel = window.getSelection();
    if (sel && !sel.isCollapsed) return;
    const pos = document.caretRangeFromPoint(e.clientX, e.clientY);
    if (!pos) return;
    for (const [id, r] of placed2) {
      if (r.isPointInRange(pos.startContainer, pos.startOffset)) {
        post({ type: "annotationClicked", id });
        return;
      }
    }
  });

  // src/render.js
  var render = (p) => {
    const anchor = p.preserve ? captureAnchor() : p.restore || null;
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
    document.body.classList.toggle("stale", !!p.stale);
    if (p.kind === "markdown") {
      renderMarkdown(p.text, p.dateLine);
    } else {
      const lines = splitLines(p.text);
      S.lines = lines;
      if (p.kind === "text" && p.text.length <= HIGHLIGHT_MAX) {
        renderPlain(lines);
      } else if (p.kind === "log") {
        S.view = new LineView("log", logRows(lines), lines, false);
      } else {
        const rows = p.lang && p.text.length <= HIGHLIGHT_MAX ? splitHighlighted(highlight(lines.join("\n"), p.lang)) : lines.map(esc);
        if (rows.length > 1 && lines[lines.length - 1] === "") rows.pop();
        S.view = new LineView("code", rows, lines, true);
      }
      if (S.view) S.view.mount();
      post({ type: "outline", items: [] });
    }
    const jump = p.jump !== void 0 && p.jump !== null ? { line: p.jump, delta: window.innerHeight * 0.3 } : null;
    if (p.kind === "log") {
      if (!p.preserve || S.following || p.toEnd) {
        setFollowing(true);
        scrollToBottom();
      } else {
        setFollowing(false);
        restoreAnchor(jump || anchor);
      }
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
  var append = (text) => {
    if (S.kind !== "log" || !S.view) return;
    const parts = text.replace(/\r\n?/g, "\n").split("\n");
    const lines = S.lines;
    const from = Math.max(0, lines.length - 1);
    lines[lines.length - 1] += parts[0];
    for (let i = 1; i < parts.length; i++) lines.push(parts[i]);
    S.text += text;
    extendLogRows(S.view.rows, lines, from);
    S.view.update(Math.min(from, S.view.rows.length));
    if (S.following) scrollToBottom();
  };

  // src/selection.js
  var blockOf3 = (node) => {
    const el = node.nodeType === 1 ? node : node.parentElement;
    return el ? el.closest("[data-line]") : null;
  };
  var selectionMarkdown = () => {
    const sel = window.getSelection();
    if (!sel || sel.isCollapsed || !sel.rangeCount) return "";
    if (S.kind !== "markdown") return sel.toString();
    const r = sel.getRangeAt(0);
    const a = blockOf3(r.startContainer);
    const b = blockOf3(r.endContainer);
    if (!a || !b) return sel.toString();
    if (a === b && sel.toString().trim() !== a.textContent.trim()) return sel.toString();
    const from = Number(a.dataset.line);
    const to = Math.max(Number(a.dataset.lineEnd), Number(b.dataset.lineEnd));
    return stripKani(splitLines(S.text).slice(from, to).join("\n"));
  };
  var paintSelection = () => {
    if (!(window.CSS && CSS.highlights && window.Highlight)) return;
    const painted = new Highlight();
    CSS.highlights.set("folio-selection", painted);
    document.addEventListener("selectionchange", () => {
      painted.clear();
      const sel = window.getSelection();
      for (let i = 0; i < sel.rangeCount; i++) {
        const r = sel.getRangeAt(i);
        if (!r.collapsed) painted.add(r.cloneRange());
      }
    });
  };

  // src/diff.js
  var KIND = ["same", "add", "del", "chg"];
  var SIGN = { add: "+", del: "\u2212" };
  var sync = false;
  var applying = false;
  var renderDiff = (p) => {
    clearSearch();
    S.kind = "diff";
    S.text = "";
    S.lines = null;
    S.view = null;
    S.heads = [];
    S.lastHeading = null;
    const rows = p.rows;
    const no = (n) => n < 0 ? "" : String(n + 1);
    const text = (lines, n) => n < 0 ? "" : esc(lines[n]);
    const out = [];
    for (let i = 0; i < rows.length; i += 3) {
      const k = KIND[rows[i]];
      const o = rows[i + 1];
      const n = rows[i + 2];
      if (p.layout === "unified") {
        const t = n >= 0 ? text(p.new, n) : text(p.old, o);
        out.push(`<div class="dr ${k}"><span class="no">${no(o)}</span><span class="no">${no(n)}</span><span class="sg">${SIGN[k] || ""}</span><span class="tx">${t}</span></div>`);
      } else if (p.layout === "split") {
        out.push(`<div class="dr ${k}"><span class="no">${no(o)}</span><span class="tx${o < 0 ? " gap" : ""}">${text(p.old, o)}</span><span class="no">${no(n)}</span><span class="tx${n < 0 ? " gap" : ""}">${text(p.new, n)}</span></div>`);
      } else {
        const left = p.layout === "left";
        const m = left ? o : n;
        if (!p.marked && m < 0) continue;
        const src = m < 0 ? "" : (left ? p.old : p.new)[m];
        const head = /^#{1,2}\s/.test(src) ? src.startsWith("# ") ? " h1" : " h2" : "";
        out.push(`<div class="dr ${p.marked ? k : "same"}${m < 0 ? " gap" : ""}${head}"><span class="no">${no(m)}</span><span class="tx">${esc(src)}</span></div>`);
      }
    }
    const div = document.createElement("div");
    div.className = "diff " + p.layout;
    div.innerHTML = out.join("");
    root.replaceChildren(div);
    post({ type: "outline", items: [] });
    applyAnnotations();
    applyComments();
    sync = !!p.sync;
    if (p.restore !== void 0 && p.restore !== null) {
      applying = true;
      window.scrollTo(0, p.restore);
    } else if (p.toChange) {
      const first = div.querySelector(".add, .del, .chg");
      if (first) first.scrollIntoView({ block: "center" });
      else window.scrollTo(0, 0);
    } else {
      window.scrollTo(0, 0);
    }
  };
  var scrollTop = (top) => {
    if (Math.abs(window.scrollY - top) < 1) return;
    applying = true;
    window.scrollTo(0, top);
  };
  var reportScroll = () => {
    if (!sync || S.kind !== "diff") return;
    if (applying) {
      applying = false;
      return;
    }
    post({ type: "scroll", top: window.scrollY });
  };

  // src/input.js
  var lastMetrics = "";
  var reportMetrics = () => {
    const height = (document.scrollingElement || document.documentElement).scrollHeight;
    const key = `${window.scrollY},${height},${window.innerHeight}`;
    if (key === lastMetrics) return;
    lastMetrics = key;
    post({ type: "metrics", top: window.scrollY, height, view: window.innerHeight });
  };
  var scrollToOffset = (y) => window.scrollTo(0, y);
  var listen = () => {
    let ticking = false;
    window.addEventListener("scroll", () => {
      reportAnchor();
      reportScroll();
      keepGliding();
      if (ticking) return;
      ticking = true;
      requestAnimationFrame(() => {
        ticking = false;
        if (S.view) S.view.draw();
        trackHeading();
        reportMetrics();
        if (S.kind === "log") {
          const bottom = atBottom();
          if (bottom !== S.following) setFollowing(bottom);
        }
      });
    }, { passive: true });
    window.addEventListener("resize", () => {
      if (S.view && S.view.virtual) S.view.draw();
      reportMetrics();
    });
    new ResizeObserver(reportMetrics).observe(document.body);
    followBtn.addEventListener("click", () => {
      setFollowing(true);
      scrollToBottom();
    });
    document.addEventListener("click", (e) => {
      const copy = e.target.closest(".cb-copy");
      if (copy) {
        e.preventDefault();
        const pre = copy.closest(".codeblock").querySelector("pre");
        post({ type: "copy", text: pre.textContent });
        return;
      }
      const a = e.target.closest("a[href]");
      if (!a) return;
      e.preventDefault();
      const raw = a.getAttribute("href");
      if (raw.startsWith("#")) {
        scrollToHeading(decodeURIComponent(raw.slice(1)));
        return;
      }
      post({ type: "link", href: a.href, newWindow: e.metaKey });
    }, true);
    document.addEventListener("contextmenu", (e) => {
      const a = e.target.closest("a[href]");
      const sel = window.getSelection();
      const hasCommentTarget = setContextTarget(e.target);
      post({
        type: "context",
        href: a ? a.href : null,
        rawHref: a ? a.getAttribute("href") : null,
        text: sel ? sel.toString() : "",
        hasCommentTarget
      });
    }, true);
    let typed = "";
    let typedAt = 0;
    document.addEventListener("keydown", (e) => {
      if (e.metaKey || e.ctrlKey || e.altKey || e.defaultPrevented) return;
      const t = e.target;
      if (t && (t.isContentEditable || /^(INPUT|TEXTAREA|SELECT)$/.test(t.tagName))) return;
      if (e.key.length !== 1) return;
      const now = Date.now();
      let seq = (now - typedAt < 500 ? typed : "") + e.key;
      let hit = matchKeys(seq);
      if (!hit.name && !hit.prefix && seq.length > 1) {
        seq = e.key;
        hit = matchKeys(seq);
      }
      typed = "";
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
  var keys = { down: "j", up: "k", next: "]", prev: "[", top: "gg", bottom: "G" };
  var setKeys = (k) => {
    keys = { ...k };
  };
  var matchKeys = (seq) => {
    let name = null;
    let prefix = false;
    for (const [n, k] of Object.entries(keys)) {
      if (k === seq) name = n;
      else if (k.startsWith(seq)) prefix = true;
    }
    return { name, prefix };
  };
  var runKey = (name) => {
    const line = 56;
    switch (name) {
      case "down":
        window.scrollBy(0, line);
        break;
      case "up":
        window.scrollBy(0, -line);
        break;
      case "bottom":
        scrollToBottom();
        break;
      case "top":
        window.scrollTo(0, 0);
        break;
      case "next": {
        const next = S.heads.find((h) => h.getBoundingClientRect().top > 20);
        if (next) scrollToHeading(next.id);
        break;
      }
      case "prev": {
        const prev = S.heads.filter((h) => h.getBoundingClientRect().top < -2).pop();
        if (prev) scrollToHeading(prev.id);
        break;
      }
    }
  };

  // src/copy.js
  var MONO = "ui-monospace, 'SF Mono', Menlo, monospace";
  var DROP = ".cb-tools, .doc-date, .footnote-backref, #ann-bar, #ann-layer, #flash, script, style";
  var SYNTAX = [
    [["keyword", "literal", "selector-tag"], "color:#9B2393"],
    [["title", "type", "built_in", "attr", "attribute", "name", "selector-class", "selector-id", "variable"], "color:#0B4F79"],
    [["string", "regexp", "template-tag", "symbol", "link", "char"], "color:#C41A16"],
    [["number", "bullet"], "color:#1C00CF"],
    [["comment", "quote", "meta"], "color:#5D6C79"],
    [["section"], "color:#0B4F79;font-weight:600"],
    [["punctuation", "operator"], "color:#6E6E73"],
    [["addition"], "color:#30A14E"],
    [["deletion"], "color:#D12F1B"],
    [["emphasis"], "font-style:italic"],
    [["strong"], "font-weight:600"]
  ];
  var SYNTAX_STYLE = new Map(SYNTAX.flatMap(([names, style]) => names.map((n) => [n, style])));
  var TAG_STYLE = {
    H1: "font-size:1.9em;font-weight:700;margin:0.8em 0 0.4em",
    H2: "font-size:1.45em;font-weight:650;margin:0.8em 0 0.4em",
    H3: "font-size:1.2em;font-weight:650;margin:0.8em 0 0.4em",
    H4: "font-size:1em;font-weight:650;margin:0.8em 0 0.4em",
    PRE: `background:#F5F5F7;border-radius:8px;padding:12px 14px;font-family:${MONO};font-size:12.5px;line-height:1.55;white-space:pre-wrap;color:#1D1D1F`,
    BLOCKQUOTE: "margin:0.8em 0;padding:2px 14px;border-left:3px solid #D2D2D7;color:#6E6E73",
    TABLE: "border-collapse:collapse;margin:0.8em 0",
    TH: "border:1px solid #D2D2D7;padding:6px 10px;background:#F5F5F7;font-weight:600;text-align:left",
    TD: "border:1px solid #D2D2D7;padding:6px 10px",
    A: "color:#0066CC",
    HR: "border:none;border-top:1px solid #D2D2D7",
    MARK: "background:#FFE58F"
  };
  var INLINE_CODE = `font-family:${MONO};font-size:0.9em;background:#F0F0F2;border-radius:4px;padding:0.1em 0.35em`;
  var syntaxStyle = (el) => {
    for (const c of el.classList) {
      if (!c.startsWith("hljs-")) continue;
      const style = SYNTAX_STYLE.get(c.slice(5));
      if (style) return style;
    }
    return null;
  };
  var texOf = (katex) => {
    const a = katex.querySelector('annotation[encoding="application/x-tex"]');
    return (a ? a.textContent : katex.textContent).trim();
  };
  var inline = (box) => {
    box.querySelectorAll(DROP).forEach((el) => el.remove());
    for (const d of box.querySelectorAll(".katex-display")) {
      const p = document.createElement("p");
      p.textContent = `$$${texOf(d)}$$`;
      p.setAttribute("style", `font-family:${MONO};text-align:center`);
      d.replaceWith(p);
    }
    for (const k of box.querySelectorAll(".katex")) {
      const span = document.createElement("span");
      span.textContent = `$${texOf(k)}$`;
      span.setAttribute("style", `font-family:${MONO}`);
      k.replaceWith(span);
    }
    for (const input of box.querySelectorAll("input[type=checkbox]")) {
      input.replaceWith(document.createTextNode(input.checked || input.hasAttribute("checked") ? "\u2611 " : "\u2610 "));
    }
    for (const wrap of box.querySelectorAll(".table-wrap")) wrap.replaceWith(...wrap.childNodes);
    for (const alert of box.querySelectorAll(".markdown-alert")) {
      alert.setAttribute("data-style", "margin:0.8em 0;padding:2px 14px;border-left:3px solid #0066CC");
    }
    for (const el of box.querySelectorAll("*")) {
      let style = el.getAttribute("data-style") || TAG_STYLE[el.tagName] || null;
      if (el.tagName === "CODE" && !el.closest("pre")) style = INLINE_CODE;
      else if (el.tagName === "SPAN") style = syntaxStyle(el);
      else if (el.classList.contains("markdown-alert-title")) style = "font-weight:600";
      for (const a of Array.from(el.attributes)) {
        if (!["href", "src", "alt", "title", "colspan", "rowspan", "start"].includes(a.name)) el.removeAttribute(a.name);
      }
      if (style) el.setAttribute("style", style);
    }
  };
  var plainOf = (box) => {
    const host = document.createElement("div");
    host.setAttribute("style", "position:fixed;left:-100000px;top:0;width:800px;white-space:normal");
    host.appendChild(box);
    document.body.appendChild(host);
    const text = box.innerText;
    host.remove();
    return text.replace(/\n{3,}/g, "\n\n").trim();
  };
  var article = () => root.querySelector(".md");
  var KEEP = /* @__PURE__ */ new Set(["PRE", "CODE", "A", "STRONG", "EM", "B", "I", "DEL", "S", "MARK", "SUP", "SUB", "BLOCKQUOTE"]);
  var selectionBox = () => {
    const sel = window.getSelection();
    if (!sel || sel.isCollapsed || !sel.rangeCount) return null;
    const r = sel.getRangeAt(0);
    const md2 = article();
    if (!md2 || !md2.contains(r.commonAncestorContainer)) return null;
    let content = r.cloneContents();
    for (let el = r.commonAncestorContainer.nodeType === 1 ? r.commonAncestorContainer : r.commonAncestorContainer.parentElement; el && el !== md2; el = el.parentElement) {
      if (el.closest(".katex")) continue;
      if (!KEEP.has(el.tagName)) continue;
      const wrap = el.cloneNode(false);
      wrap.appendChild(content);
      content = wrap;
    }
    const formula = (r.commonAncestorContainer.nodeType === 1 ? r.commonAncestorContainer : r.commonAncestorContainer.parentElement).closest(".katex");
    const box = document.createElement("div");
    box.appendChild(formula ? formula.cloneNode(true) : content);
    return box;
  };
  var rich = (box) => {
    inline(box);
    return { html: box.innerHTML, text: plainOf(box) };
  };
  var documentRich = () => {
    const md2 = S.kind === "markdown" ? article() : null;
    if (!md2) return { html: "", text: root.innerText };
    const box = document.createElement("div");
    box.appendChild(md2.cloneNode(true));
    return rich(box);
  };
  document.addEventListener("copy", (e) => {
    if (S.kind !== "markdown" || !e.clipboardData) return;
    const box = selectionBox();
    if (!box) return;
    const out = rich(box);
    e.clipboardData.setData("text/html", out.html);
    e.clipboardData.setData("text/plain", out.text);
    e.preventDefault();
  });
  var autoCopy = false;
  var setAutoCopy = (on) => {
    autoCopy = !!on;
  };
  document.addEventListener("mouseup", (e) => {
    if (!autoCopy || e.button !== 0 || e.target.closest("#ann-bar, #follow, button")) return;
    setTimeout(() => {
      const sel = window.getSelection();
      if (!sel || sel.isCollapsed || !sel.toString().trim()) return;
      post({ type: "copySelection" });
    }, 0);
  });

  // src/main.js
  listen();
  paintSelection();
  window.Folio = {
    render,
    //                 (payload)        replace the document
    renderDiff,
    //             (payload)        show a diff instead (timeline, compare)
    scrollTop,
    //              (y)              follow the other pane of a comparison
    scrollToOffset,
    //         (y)              the window's scroll bar was dragged
    append,
    //                 (text)           new bytes at the end of a log
    search,
    //                 (query)          -> {count, items}: matches in the document
    pick,
    //                   (index)          scroll to a match and mark it
    reveal,
    //                 ({line, query})  mark the hit of a folder search on a source line
    clearSearch,
    //            ()               forget the matches, remove the mark
    scrollToHeading,
    //        (id, smooth)     an element id, or ":h<n>" for the n-th heading
    setAccent,
    //              (hex)
    setStyle,
    //               ({font, size, width, opacity})
    setAnnotations,
    //         ({items, numbers}) highlights to place now and after every render
    annotateSelection,
    //      (color, withNote) -> bool  the selection as an annotation (posts "annotate")
    scrollToAnnotation,
    //     (id)
    watchAnnotation,
    //        (id or null)     posts "annotationLeft" once the picked passage scrolls out of view
    setComments,
    //           ({items, userAvatar, active}) the file's threads: marks and avatar clusters
    setReviewMode,
    //          (on)             show/hide review mode highlights, avatar clusters & selection bubble
    setActiveComment,
    //       (id or null)     emphasize the active thread's highlight and avatar cluster
    commentSelection,
    //       () -> bool       the selection as a new comment (posts "comment")
    scrollToComment,
    //        (id)
    setKeys,
    //                ({down, up, next, prev, top, bottom})  reading keys, one or two characters each
    setAutoCopy,
    //            (on)             copy mouse selections at once
    setStale: (on) => document.body.classList.toggle("stale", !!on),
    // the file is gone: dim the last content
    selectionMarkdown,
    //      () -> string     the selection's Markdown source
    documentRich
    //             () -> {html, text}  the whole document for 拷贝全文为富文本
  };
  post({ type: "ready" });
})();
