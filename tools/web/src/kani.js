// The kani comment blocks of docs/editing-spec.md §4.1, as far as the page needs them. Pure, for tests.

// The first line of a block: "<!-- kani #id open", "<!-- kani: short", or an agent's "<!-- kani".
export const KANI_START = /^[ \t]*<!--[ \t]*kani(?=[\s:#]|-->|$)/;

const FENCE = /^(`{3,}|~{3,})/;

// Markdown source with its kani blocks taken out (拷贝为 Markdown), read line by line like KaniFormat.parse:
// blocks inside a code fence are the code's text and stay. Only the blank line a removed block leaves behind
// goes with it; the rest of the text keeps its blank lines. Text after "-->" on the block's last line stays.
export const stripKani = (text) => {
  const lines = text.replace(/\r\n?/g, '\n').split('\n');
  const out = [];
  let fence = null;
  let removed = false;
  let i = 0;
  const blank = (s) => s.trim() === '';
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
      while (end < lines.length && !lines[end].includes('-->')) end++;
      if (end < lines.length) {
        removed = true;
        const last = lines[end];
        const after = last.slice(last.indexOf('-->') + 3).replace(/^[ \t]+/, '');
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
  let s = out.join('\n');
  // A block at the very start or end leaves no blank line there.
  s = s.replace(/^\n+/, '').replace(/\n+$/, '');
  return s;
};
