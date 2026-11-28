// Markdown: markdown-it with GFM plugins, highlighted code blocks, sanitized inline HTML.
import { V, post, esc } from './bridge.js';
import { root, S } from './state.js';
import { KANI_START } from './kani.js';

const COPY_ICON = '<svg aria-hidden="true" width="15" height="15" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.7" stroke-linecap="round" stroke-linejoin="round"><rect x="8.5" y="8.5" width="11.5" height="11.5" rx="2.5"></rect><path d="M15.5 8.5V6.5A2.5 2.5 0 0 0 13 4H6.5A2.5 2.5 0 0 0 4 6.5V13a2.5 2.5 0 0 0 2.5 2.5h2"></path></svg>';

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

export const highlight = (code, lang) => {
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

// A comment block (comments.js) is a hidden anchor where it sits, so its bubble knows its block. One left open
// would hide the rest of the file as an HTML comment: it shows as text instead, so the reader sees what happened.
const htmlBlock = md.renderer.rules.html_block;
md.renderer.rules.html_block = (tokens, idx, ...rest) => {
  const t = tokens[idx];
  if (KANI_START.test(t.content)) {
    const line = t.map ? t.map[0] : -1;
    if (!t.content.includes('-->')) {
      const lines = t.map ? ` data-line="${t.map[0]}" data-line-end="${t.map[1]}"` : '';
      return `<pre class="kani-broken"${lines}>${esc(t.content.replace(/\n+$/, ''))}</pre>\n`;
    }
    return `<span class="kani-anchor" data-kani-line="${line}" hidden></span>\n`;
  }
  return htmlBlock(tokens, idx, ...rest);
};

const tableOpen = md.renderer.rules.table_open || ((tokens, idx, opts, env, self) => self.renderToken(tokens, idx, opts));
md.renderer.rules.table_open = (...args) => '<div class="table-wrap">' + tableOpen(...args);
const tableClose = md.renderer.rules.table_close || ((tokens, idx, opts, env, self) => self.renderToken(tokens, idx, opts));
md.renderer.rules.table_close = (...args) => tableClose(...args) + '</div>';

// Files are local and trusted only so far: inline HTML is kept, but nothing in it may run. The page's CSP
// (index.html) is the second line: no inline scripts or event handlers even if something gets past this.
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

// `dateLine` ("更新于 …") goes above the document; it is not part of the source, so it has no data-line.
export const renderMarkdown = (text, dateLine) => {
  const tpl = document.createElement('template');
  tpl.innerHTML = md.render(text);
  sanitize(tpl.content);
  const article = document.createElement('article');
  article.className = 'md';
  if (dateLine) {
    const date = document.createElement('div');
    date.className = 'doc-date';
    date.textContent = dateLine;
    article.appendChild(date);
  }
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
  S.heads = h1s.length === 1 ? all.filter((h) => h !== h1s[0]) : all;
  post({
    type: 'outline',
    items: S.heads.map((h) => ({ id: h.id, level: Number(h.tagName[1]), text: h.textContent.trim() }))
  });
};
