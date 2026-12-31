import test from 'node:test';
import assert from 'node:assert/strict';
import { reply } from '../tgcloud/lib/reply.js';

test('only private commands, no reflected profile data or arguments', () => {
  const msg = { chat: { type: 'private' }, from: { username: 'secret' } };
  for (const command of ['/start', '/profile', '/help', '/privacy']) {
    const text = reply({ ...msg, text: command + '@NoctwaveBot secret' });
    assert.ok(text);
    assert.doesNotMatch(text, /secret/);
    assert.equal(reply({ chat: { type: 'group' }, text: command }), undefined);
  }
  for (const text of [undefined, 'hello', '/unknown', '/start@otherbot']) {
    assert.equal(reply({ ...msg, text }), undefined);
  }
});
