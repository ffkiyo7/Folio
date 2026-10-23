// The document's base URL, accent color and body text settings.
import { S } from './state.js';

let baseEl = null;
export const setBase = (href) => {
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

export const setAccent = (hex) => {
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
export const setStyle = (st) => {
  const s = document.documentElement.style;
  s.setProperty('--body-font', st.font === 'serif' ? SERIF : 'var(--sans)');
  if (st.size) s.setProperty('--body-size', st.size + 'px');
  if (st.width) s.setProperty('--measure', st.width + 'px');
  s.setProperty('--page-alpha', String(st.opacity === undefined ? 1 : st.opacity));
  if (S.view && S.view.virtual) S.view.draw();
};
