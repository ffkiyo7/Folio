// The kani comment blocks of docs/editing-spec.md §4.1, as far as the page needs them. Pure, for tests.

// The first line of a block: "<!-- kani #id open", "<!-- kani: short", or an agent's "<!-- kani".
export const KANI_START = /^[ \t]*<!--[ \t]*kani(?=[\s:#]|-->|$)/;

// Markdown source with its kani blocks taken out (拷贝为 Markdown), and the blank lines they leave behind.
export const stripKani = (text) => text
  .replace(/^[ \t]*<!--[ \t]*kani(?=[\s:#]|-->)[\s\S]*?-->[ \t]*(\n|$)/gm, '')
  .replace(/\n{3,}/g, '\n\n')
  .replace(/^\n+/, '')
  .replace(/\n+$/, '');
