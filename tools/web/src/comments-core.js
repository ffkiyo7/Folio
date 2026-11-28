// Pure, DOM-free helpers for review-mode highlights, quote matching, and participant clusters
// (docs/review-mode-spec.md §1.3–1.5). Tested directly with Node's test runner.

const escRegex = (s) => s.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
const wsPattern = (s) => s.trim().split(/\s+/).map(escRegex).join('\\s+');

// Merge client rects belonging to the same visual line when vertical overlap exceeds 30% of the shorter rect
// and horizontal distance is within a small inline tolerance (handles inline code, sub/sup, and KaTeX).
export const mergeLineRects = (rects, gapTolerance = 16) => {
  const valid = [];
  for (const r of rects || []) {
    if (!r || r.width <= 0 || r.height <= 0) continue;
    valid.push({
      left: r.left,
      top: r.top,
      right: r.right !== undefined ? r.right : r.left + r.width,
      bottom: r.bottom !== undefined ? r.bottom : r.top + r.height,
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
    let placed = false;
    for (let i = 0; i < merged.length; i++) {
      if (canMerge(merged[i], r)) {
        merged[i] = combine(merged[i], r);
        placed = true;
        break;
      }
    }
    if (!placed) merged.push(r);
  }

  // Second pass in case an intermediate rect bridged two earlier bands on the same line.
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

// Parse a kani `>` quote line into a structured matcher spec.
export const parseQuoteSpec = (quote) => {
  const q = (quote || '').trim();
  if (!q) return null;
  const img = /^\[图片:\s*(.+)\]$/.exec(q);
  if (img) return { kind: 'image', label: img[1].trim() };
  const code = /^\[代码(?::\s*(.+))?\]$/.exec(q);
  if (code) return { kind: 'code', label: (code[1] || '').trim() };

  const sepIdx = q.indexOf(' … ');
  if (sepIdx > 0) {
    const head = q.slice(0, sepIdx).trim();
    const tail = q.slice(sepIdx + 3).trim();
    if (head && tail) return { kind: 'anchor', head, tail };
  }

  // Legacy read-only compatibility: old KaniFormat.quote 79-char trailing `…` truncation.
  if (q.endsWith('…') && !q.endsWith('……')) {
    const prefix = q.slice(0, -1).trim();
    if (prefix) return { kind: 'prefix', prefix };
  }

  return { kind: 'exact', text: q };
};

const findAllMatches = (text, pattern) => {
  const re = new RegExp(pattern, 'g');
  const out = [];
  let m;
  while ((m = re.exec(text)) !== null) {
    out.push({ start: m.index, end: m.index + m[0].length });
    if (m[0].length === 0) re.lastIndex++;
  }
  return out;
};

// Match a parsed quote spec against continuous text (single block or multi-block lookback window).
// Returns { start, end, partial } or null.
export const matchQuoteInText = (text, spec) => {
  if (!text || !spec) return null;
  if (spec.kind === 'exact') {
    const m = new RegExp(wsPattern(spec.text)).exec(text);
    return m ? { start: m.index, end: m.index + m[0].length, partial: false } : null;
  }
  if (spec.kind === 'prefix') {
    const m = new RegExp(wsPattern(spec.prefix)).exec(text);
    return m ? { start: m.index, end: m.index + m[0].length, partial: false } : null;
  }
  if (spec.kind === 'anchor') {
    const heads = findAllMatches(text, wsPattern(spec.head));
    const tails = findAllMatches(text, wsPattern(spec.tail));
    if (!tails.length) return null;
    // Prefer the latest tail in the lookback window (anchor sits right after the end block)
    // paired with the earliest head before it (or closest head when repeated).
    for (let ti = tails.length - 1; ti >= 0; ti--) {
      const t = tails[ti];
      const validHeads = heads.filter((h) => h.start <= t.start);
      if (validHeads.length) {
        const h = validHeads[validHeads.length - 1];
        return { start: h.start, end: t.end, partial: false };
      }
    }
    // Head fell outside the 8-block lookback window: highlight the matched tail without marking quoteMissing.
    const lastTail = tails[tails.length - 1];
    return { start: lastTail.start, end: lastTail.end, partial: true };
  }
  return null;
};

export const extractFilename = (src) => {
  if (!src) return '';
  const clean = String(src).split(/[?#]/)[0];
  const last = clean.split('/').pop() || '';
  try { return decodeURIComponent(last); } catch { return last; }
};

// Match `[图片: <label>]` against candidate images in a paragraph: exact alt, filename, or `alt (filename)`.
export const matchImageIndex = (images, label) => {
  if (!images || !images.length) return -1;
  const target = (label || '').trim();
  if (!target) return 0;
  for (let i = 0; i < images.length; i++) {
    const alt = (images[i].alt || '').trim();
    const fn = (images[i].filename || '').trim();
    if (alt && alt === target) return i;
    if (fn && fn === target) return i;
    if (alt && fn && `${alt} (${fn})` === target) return i;
  }
  return 0;
};

export const brandOf = (author) => {
  const lower = (author || '').trim().toLowerCase();
  if (lower.startsWith('claude')) return 'claude';
  if (lower.startsWith('codex') || lower.startsWith('openai')) return 'codex';
  if (lower.startsWith('gemini') || lower.startsWith('antigravity')) return 'gemini';
  if (lower.startsWith('cursor')) return 'cursor';
  return 'other';
};

// Build deduplicated participant avatars for a thread pill: authors in first-seen order, plus any active
// working agent appended to the right if it hasn't replied yet; cap at 2 + `+N` when > 3 participants.
export const buildParticipants = (authors, working, me) => {
  const workingLower = new Set((working || []).map((a) => String(a).trim().toLowerCase()).filter(Boolean));
  const items = [];
  const seen = new Set();
  for (const raw of authors || []) {
    const name = String(raw || '').trim();
    if (!name) continue;
    const key = name.toLowerCase();
    if (seen.has(key)) continue;
    seen.add(key);
    items.push({
      name,
      isMe: name === me,
      brand: name === me ? 'me' : brandOf(name),
      working: workingLower.has(key)
    });
  }
  for (const raw of working || []) {
    const name = String(raw || '').trim();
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
