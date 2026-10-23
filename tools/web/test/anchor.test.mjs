import { test } from 'node:test';
import assert from 'node:assert/strict';
import { describe, locate, trim } from '../src/anchor.js';

const doc = '实时刷新：其他应用写入文件后立即重新渲染。编码检测：支持 GB18030。实时刷新的说明在后面。';

test('describe keeps the quote and its surroundings', () => {
  const start = doc.indexOf('编码检测');
  const a = describe(doc, start, start + 4);
  assert.equal(a.quote, '编码检测');
  assert.ok(doc.slice(0, start).endsWith(a.prefix));
  assert.ok(a.suffix.startsWith('：支持'));
});

test('trim drops white space at the ends of a selection', () => {
  assert.deepEqual(trim('  ab \n', 0, 6), { start: 2, end: 4 });
});

test('locate finds the quote again after text before it changed', () => {
  const start = doc.indexOf('编码检测');
  const a = describe(doc, start, start + 4);
  const edited = '新加的一段。' + doc;
  assert.deepEqual(locate(edited, a), { start: start + 6, end: start + 10 });
});

test('locate picks the occurrence whose context matches', () => {
  const second = doc.lastIndexOf('实时刷新');
  const a = describe(doc, second, second + 4);
  assert.equal(locate(doc, a).start, second);
  // Without context, the one nearest the hint wins.
  assert.equal(locate(doc, { quote: '实时刷新', prefix: '', suffix: '' }, doc.length).start, second);
  assert.equal(locate(doc, { quote: '实时刷新', prefix: '', suffix: '' }, 0).start, 0);
});

test('locate reports a quote that is gone', () => {
  assert.equal(locate(doc.replace('编码检测', '编码'), { quote: '编码检测', prefix: '', suffix: '' }), null);
  assert.equal(locate(doc, { quote: '', prefix: '', suffix: '' }), null);
});
