import { test } from 'node:test';
import assert from 'node:assert/strict';
import { KANI_START, stripKani } from '../src/kani.js';

test('a kani block starts with its marker, not with any comment', () => {
  assert.ok(KANI_START.test('<!-- kani #a3f9 open'));
  assert.ok(KANI_START.test('  <!-- kani: 这里要改 -->'));
  assert.ok(KANI_START.test('<!--kani'));
  assert.ok(!KANI_START.test('<!-- kanita -->'));
  assert.ok(!KANI_START.test('<!-- note -->'));
});

test('拷贝为 Markdown leaves the comments out', () => {
  const src = 'para\n\n<!-- kani #a3f9 open\n> q\n@ruru: 口径？\n-->\n\nnext\n- a\n  <!-- kani: 短 -->\n- b';
  assert.equal(stripKani(src), 'para\n\nnext\n- a\n- b');
  assert.equal(stripKani('<!-- other -->\ntext'), '<!-- other -->\ntext');
});

test('拷贝为 Markdown keeps a kani block inside a code fence', () => {
  const src = '```markdown\n<!-- kani #a3f9 open\n@ruru: 示例\n-->\n```';
  assert.equal(stripKani(src), src);
});

test('拷贝为 Markdown keeps blank lines that no block left', () => {
  const src = 'def a():\n    pass\n\n\ndef b():\n    pass';
  assert.equal(stripKani(src), src);
  assert.equal(stripKani('x = 1\n\n\n<!-- kani: 注 -->\n\ny = 2'), 'x = 1\n\n\ny = 2');
});

test('拷贝为 Markdown keeps text after a one-line block', () => {
  assert.equal(stripKani('<!-- kani: x --> text\n\n<!-- kani: y -->\nmore'), 'text\n\nmore');
});
