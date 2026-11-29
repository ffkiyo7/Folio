import { test } from 'node:test';
import assert from 'node:assert/strict';
import {
  mergeLineRects,
  parseQuoteSpec,
  matchQuoteInText,
  extractFilename,
  matchImageIndex,
  brandOf,
  buildParticipants
} from '../src/comments-core.js';

test('mergeLineRects filters empty rects and merges fragments with >30% vertical overlap', () => {
  const rects = [
    { left: 10, top: 100, width: 0, height: 18 }, // empty width
    { left: 10, top: 100, width: 80, height: 18 }, // normal text
    { left: 90, top: 96, width: 40, height: 24 }, // taller inline code / KaTeX on same line
    { left: 132, top: 102, width: 50, height: 16 }, // trailing text on same line
    { left: 10, top: 128, width: 120, height: 18 } // next line
  ];
  const merged = mergeLineRects(rects);
  assert.equal(merged.length, 2);
  assert.deepEqual(
    { left: merged[0].left, top: merged[0].top, right: merged[0].right, bottom: merged[0].bottom },
    { left: 10, top: 96, right: 182, bottom: 120 }
  );
  assert.deepEqual(
    { left: merged[1].left, top: merged[1].top, right: merged[1].right, bottom: merged[1].bottom },
    { left: 10, top: 128, right: 130, bottom: 146 }
  );
});

test('parseQuoteSpec distinguishes image, code, head-tail anchor, legacy prefix, and exact quotes', () => {
  assert.deepEqual(parseQuoteSpec('[图片: 架构图]'), { kind: 'image', label: '架构图' });
  assert.deepEqual(parseQuoteSpec('[代码: swift func foo()]'), { kind: 'code', label: 'swift func foo()' });
  assert.deepEqual(parseQuoteSpec('[代码]'), { kind: 'code', label: '' });
  assert.deepEqual(parseQuoteSpec('开头标题 … 结尾正文'), { kind: 'anchor', text: '开头标题 … 结尾正文', splits: [{ head: '开头标题', tail: '结尾正文' }] });
  const legacy80 = '旧'.repeat(79) + '…';
  assert.deepEqual(parseQuoteSpec(legacy80), { kind: 'prefix', text: legacy80, prefix: '旧'.repeat(79) });
  // A short quote that just ends in "…" is the text as written, not the old cut.
  assert.deepEqual(parseQuoteSpec('and so on…'), { kind: 'exact', text: 'and so on…' });
  // Chinese ellipsis …… should NOT be treated as legacy single-ellipsis truncation
  assert.deepEqual(parseQuoteSpec('中文省略号……'), { kind: 'exact', text: '中文省略号……' });
  assert.deepEqual(parseQuoteSpec('增长了 38%'), { kind: 'exact', text: '增长了 38%' });
});

test('matchQuoteInText matches exact, legacy prefix, cross-block anchor, and partial tail fallback', () => {
  const windowText = '## 架构设计 第一段介绍了核心机制。 第二段补充了缓存策略。 第三段总结了性能指标。';
  const anchor = parseQuoteSpec('架构设计 … 性能指标。');
  const hit = matchQuoteInText(windowText, anchor);
  assert.ok(hit && !hit.partial);
  assert.equal(windowText.slice(hit.start, hit.end), '架构设计 第一段介绍了核心机制。 第二段补充了缓存策略。 第三段总结了性能指标。');

  // Head outside the 8-block lookback window -> highlight matched tail without failing
  const farAnchor = parseQuoteSpec('很远的开头 … 性能指标。');
  const partial = matchQuoteInText(windowText, farAnchor);
  assert.ok(partial && partial.partial);
  assert.equal(windowText.slice(partial.start, partial.end), '性能指标。');

  // Legacy trailing … prefix (exactly the old cut length)
  const longText = '甲'.repeat(100);
  const legHit = matchQuoteInText(longText, parseQuoteSpec('甲'.repeat(79) + '…'));
  assert.ok(legHit);
  assert.equal(legHit.end - legHit.start, 79);

  // Completely gone text -> null
  assert.equal(matchQuoteInText(windowText, parseQuoteSpec('完全不存在的原文')), null);
});

test('matchImageIndex disambiguates multiple images in the same paragraph', () => {
  const imgs = [
    { alt: '预览', filename: extractFilename('assets/light%20mode.png?v=1') },
    { alt: '预览', filename: extractFilename('assets/dark.png#top') },
    { alt: '', filename: extractFilename('/img/diagram.svg') }
  ];
  assert.equal(matchImageIndex(imgs, '预览 (dark.png)'), 1);
  assert.equal(matchImageIndex(imgs, 'light mode.png'), 0);
  assert.equal(matchImageIndex(imgs, 'diagram.svg'), 2);
  assert.equal(matchImageIndex(imgs, 'nonexistent'), 0);
});

test('buildParticipants deduplicates, maps brands, appends working agents, and caps overflow', () => {
  assert.equal(brandOf('Claude-Code'), 'claude');
  assert.equal(brandOf('codex'), 'codex');
  assert.equal(brandOf('OpenAI'), 'codex');
  assert.equal(brandOf('gemini-2.5'), 'gemini');
  assert.equal(brandOf('Antigravity'), 'gemini');
  assert.equal(brandOf('cursor'), 'cursor');
  assert.equal(brandOf('reviewer'), 'other');

  // User only + claude working (before replying) -> claude appended on the right with working=true
  const p1 = buildParticipants(['ruru', 'ruru'], ['claude'], 'ruru');
  assert.equal(p1.overflow, 0);
  assert.deepEqual(p1.shown.map((x) => [x.name, x.brand, x.working]), [
    ['ruru', 'me', false],
    ['claude', 'claude', true]
  ]);

  // More than 3 participants -> first 2 + overflow count
  const p2 = buildParticipants(['ruru', 'claude', 'codex', 'gemini'], ['codex'], 'ruru');
  assert.equal(p2.shown.length, 2);
  assert.equal(p2.overflow, 2);
});

test('matchQuoteInText keeps a quote that has its own " … " or ends in "…"', () => {
  // Over 80 characters: head and tail, with " … " already in the head.
  const text = 'Wait … then we retry the request until it succeeds, and log every attempt so that the failure is visible.';
  const quote = 'Wait … then we retry the request unti … log every attempt so that the failure is visible.';
  const hit = matchQuoteInText(text, parseQuoteSpec(quote));
  assert.ok(hit && !hit.partial);
  assert.equal(hit.start, 0);
  assert.equal(hit.end, text.length);
  // Up to 80 characters, written as it is.
  const short = matchQuoteInText('and so on… then more', parseQuoteSpec('and so on…'));
  assert.equal(short.end - short.start, 'and so on…'.length);
  const verbatim = matchQuoteInText('x a … b y', parseQuoteSpec('a … b'));
  assert.deepEqual([verbatim.start, verbatim.end, verbatim.partial], [2, 7, false]);
});

test('matchQuoteInText in a lookback window only takes a match that ends in the anchor block', () => {
  // Paragraph 2 and paragraph 5 both say 缓存策略; the anchor block is paragraph 5, rewritten without it.
  const text = '第二段讲了缓存策略。 第三段。 第五段改写过了。';
  const anchorStart = text.indexOf('第五段');
  assert.equal(matchQuoteInText(text, parseQuoteSpec('缓存策略'), anchorStart), null);
  // When the anchor block has it, the last match is taken.
  const both = '缓存策略在前。 后面也有缓存策略。';
  const hit = matchQuoteInText(both, parseQuoteSpec('缓存策略'), both.indexOf('后面'));
  assert.equal(hit.start, both.lastIndexOf('缓存策略'));
  // A match that starts before the anchor block and ends in it is a cross-block selection.
  const cross = matchQuoteInText('甲段结尾 乙段开头', parseQuoteSpec('结尾 乙段'), 5);
  assert.ok(cross && !cross.partial);
});
