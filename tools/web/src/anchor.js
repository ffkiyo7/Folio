// Where an annotation sits in the document's text (docs/architecture-review.md §5.1): it keeps the quoted text
// with about 32 characters on each side, and its source line. After the file changes the quote is looked up
// again; if it is gone the annotation is reported as lost. Pure functions, tested with `npm test`.

export const CONTEXT = 32;

// The quote and its surroundings for text[start, end).
export const describe = (text, start, end) => ({
  quote: text.slice(start, end),
  prefix: text.slice(Math.max(0, start - CONTEXT), start),
  suffix: text.slice(end, end + CONTEXT)
});

// Selections often start or end on white space; the quote doesn't.
export const trim = (text, start, end) => {
  while (start < end && /\s/.test(text[start])) start++;
  while (end > start && /\s/.test(text[end - 1])) end--;
  return { start, end };
};

const sameEnding = (a, b) => {
  let n = 0;
  while (n < a.length && n < b.length && a[a.length - 1 - n] === b[b.length - 1 - n]) n++;
  return n;
};

const sameStart = (a, b) => {
  let n = 0;
  while (n < a.length && n < b.length && a[n] === b[n]) n++;
  return n;
};

// Of every place the quote occurs, the one whose surroundings match the saved ones best; among equals the one
// nearest `hint` (where its source line starts now). Null when the quote is no longer there.
export const locate = (text, a, hint = 0) => {
  if (!a.quote) return null;
  let best = null;
  for (let i = text.indexOf(a.quote); i !== -1; i = text.indexOf(a.quote, i + 1)) {
    const end = i + a.quote.length;
    const context = sameEnding(text.slice(Math.max(0, i - CONTEXT), i), a.prefix || '')
      + sameStart(text.slice(end, end + CONTEXT), a.suffix || '');
    const distance = Math.abs(i - hint);
    if (!best || context > best.context || (context === best.context && distance < best.distance)) {
      best = { start: i, end, context, distance };
    }
  }
  return best && { start: best.start, end: best.end };
};
