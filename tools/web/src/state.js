// What the page shows now, shared by the modules.

export const root = document.getElementById('root');
export const followBtn = document.getElementById('follow');

export const VIRTUAL_MIN_LINES = 5000; // above this, line views only keep the visible rows in the DOM
export const HIGHLIGHT_MAX = 1024 * 1024; // larger code files are shown without syntax colors

export const S = {
  kind: null,
  text: '',
  lines: null, // source lines, for everything but Markdown
  view: null, // LineView for code, log and large text
  heads: [], // headings the outline lists
  following: false,
  lastHeading: null,
  accent: null
};

export const splitLines = (text) => text.replace(/\r\n?/g, '\n').split('\n');
