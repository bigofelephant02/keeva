import test from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { runInNewContext } from 'node:vm';
import { setImmediate as settle } from 'node:timers/promises';

async function popup() {
  const messages = [], views = [], themes = [];
  let options, broadcast, hide, resolveOpen;
  const runtime = {
    id: 'fixture-extension',
    onMessage: { addListener: callback => { broadcast = callback; }, removeListener() {} },
    async sendMessage(message) {
      messages.push(message);
      if (message.op === 'open') return new Promise(resolve => { resolveOpen = resolve; });
      return { status: 'cancelled' };
    },
  };
  const window = { close() {}, addEventListener(name, listener) { if (name === 'pagehide') hide = listener; } };
  const code = await readFile(new URL('../popup.js', import.meta.url), 'utf8');
  runInNewContext(code, { chrome: { runtime }, crypto: { randomUUID: () => 'fixture-context' },
    document: { getElementById: () => ({}) }, window,
    KeeluneUI: { applyAppearance: (_, value) => themes.push(value), mount: (_, config) => {
      options = config;
      return { show: view => views.push(view), destroy() {} };
    } },
  });
  return { messages, views, themes, options, broadcast, hide, resolveOpen };
}

test('the action popup binds every request to the same opening and closes it on dismissal', async () => {
  const p = await popup();
  p.resolveOpen({ status: 'ready', candidates: [] });
  await settle();
  await p.options.query({ search: 'fixture' });
  await p.options.release({ entryToken: 'fixture-token', intent: 'copyTotp' });
  await p.options.retry({ pair: true });
  p.hide({ isTrusted: true });
  assert.deepEqual(p.messages.map(message => message.op), ['open', 'query', 'release', 'retry', 'close']);
  assert.ok(p.messages.every(message => message.action === 'popup' && message.contextKey === 'fixture-context'));
  assert.equal(p.messages[1].search, 'fixture');
  assert.equal(p.messages[2].entryToken, 'fixture-token');
  assert.equal(p.messages[3].pair, true);
});

test('worker cancellation replaces a pending popup open and tab senders cannot change it', async () => {
  const p = await popup();
  const event = { action: 'popupChanged', view: { status: 'cancelled' } };
  p.broadcast(event, { id: 'fixture-extension', tab: { id: 1 } });
  assert.ok(!p.views.some(view => view.status === 'cancelled'));
  p.broadcast(event, { id: 'fixture-extension' });
  p.resolveOpen({ status: 'ready', candidates: [] });
  await settle();
  assert.equal(p.views.at(-1).status, 'cancelled');
  p.broadcast({ action: 'appearanceChanged', appearance: { appearanceMode: 'dark' } }, { id: 'fixture-extension' });
  assert.equal(p.themes.at(-1).appearanceMode, 'dark');
});
