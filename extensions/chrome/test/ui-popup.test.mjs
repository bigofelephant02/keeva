import test from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { runInNewContext } from 'node:vm';
import { setImmediate as settle } from 'node:timers/promises';

async function popup({ begin, release } = {}) {
  const messages = [], views = [], themes = [];
  let options, broadcast, hide, resolveOpen, destroyed = 0, closed = 0;
  const runtime = {
    id: 'fixture-extension',
    onMessage: { addListener: callback => { broadcast = callback; }, removeListener() {} },
    async sendMessage(message) {
      messages.push(message);
      if (message.op === 'open') return new Promise(resolve => { resolveOpen = resolve; });
      if (message.op === 'webTotpBegin' && begin) return begin();
      if (message.op === 'release' && release) return release(message);
      return { status: 'cancelled' };
    },
  };
  const window = {
    close() { closed++; },
    addEventListener(name, listener) { if (name === 'pagehide') hide = listener; },
  };
  const code = await readFile(new URL('../popup.js', import.meta.url), 'utf8');
  runInNewContext(code, { chrome: { runtime }, crypto: { randomUUID: () => 'fixture-context' },
    document: { getElementById: () => ({}) }, window,
    KeevaUI: { applyAppearance: (_, value) => themes.push(value), mount: (_, config) => {
      options = config;
      return { show: view => views.push(view), destroy() { destroyed++; } };
    } },
  });
  return {
    messages, views, themes, options, broadcast, hide, resolveOpen,
    get destroyed() { return destroyed; },
    get closed() { return closed; },
  };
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


test('the toolbar exposes web OTP begin, cancel and unlock without a normal form selection', async () => {
  const p = await popup();
  p.resolveOpen({ status: 'unsupported' });
  await settle();
  assert.equal(typeof p.options.webTotp, 'function');
  await p.options.webTotp();
  await p.options.unlockWebTotp();
  await p.options.cancelWebTotp();
  p.hide({ isTrusted: true });
  assert.deepEqual(p.messages.map(message => message.op), ['open', 'webTotpBegin', 'webTotpUnlock', 'webTotpCancel', 'close']);
  assert.ok(p.messages.every(message => message.contextKey === 'fixture-context'));
});


test('live web OTP completion wins over pending replies and normal popup invalidation', async () => {
  let finish;
  const p = await popup({ begin: () => new Promise(resolve => { finish = resolve; }) });
  const pending = p.options.webTotp();
  p.broadcast({ action: 'webTotpChanged', view: { status: 'webTotpPending' } }, { id: 'fixture-extension', tab: { id: 7 } });
  assert.equal(p.views.at(-1).status, 'connecting');
  p.broadcast({ action: 'webTotpChanged', view: { status: 'webTotpPending' } }, { id: 'fixture-extension' });
  assert.equal(p.views.at(-1).status, 'webTotpPending');
  p.broadcast({ action: 'popupChanged', view: { status: 'cancelled' } }, { id: 'fixture-extension' });
  assert.equal(p.views.at(-1).status, 'webTotpPending');
  p.resolveOpen({ status: 'unsupported' });
  const saved = { status: 'webTotpSaved', filled: true };
  p.broadcast({ action: 'webTotpChanged', view: saved }, { id: 'fixture-extension' });
  finish({ status: 'webTotpPending' });
  assert.equal((await pending).status, 'webTotpSaved');
  await settle();
  assert.equal(p.views.at(-1).status, 'webTotpSaved');
  p.hide({ isTrusted: true });
  assert.deepEqual(p.messages.map(message => message.op), ['open', 'webTotpBegin', 'close']);
});

test('popup restores active webTotp on open and ignores preservation popupChanged across reopen race', async () => {
  const restored = await popup();
  restored.broadcast(
    { action: 'popupChanged', view: { status: 'cancelled' }, preserveRequestId: 'req-1' },
    { id: 'fixture-extension' },
  );
  restored.resolveOpen({ status: 'webTotpPending', appearance: {} });
  await settle();
  assert.equal(restored.views.at(-1).status, 'webTotpPending');
  restored.broadcast(
    { action: 'popupChanged', view: { status: 'cancelled' }, preserveRequestId: 'req-1' },
    { id: 'fixture-extension' },
  );
  assert.equal(restored.views.at(-1).status, 'webTotpPending');
  restored.broadcast({ action: 'webTotpChanged', view: { status: 'cancelled' } }, { id: 'fixture-extension' });
  assert.equal(restored.views.at(-1).status, 'cancelled');

  const ordinary = await popup();
  ordinary.resolveOpen({ status: 'ready', candidates: [] });
  await settle();
  ordinary.broadcast(
    { action: 'popupChanged', view: { status: 'cancelled' }, preserveRequestId: 'req-1' },
    { id: 'fixture-extension' },
  );
  assert.equal(ordinary.views.at(-1).status, 'cancelled');
});

test('popup closes immediately after a successful fill while keeping copied feedback open', async () => {
  const filledPopup = await popup({ release: async () => ({ status: 'filled' }) });
  filledPopup.resolveOpen({ status: 'ready', candidates: [] });
  await settle();
  const filled = await filledPopup.options.release({ entryToken: 'fixture-token', intent: 'fill' });
  assert.equal(filled.status, 'filled');
  assert.equal(filledPopup.destroyed, 1);
  assert.equal(filledPopup.closed, 1);
  assert.deepEqual(filledPopup.messages.map(m => m.op), ['open', 'release', 'close']);

  const copiedPopup = await popup({ release: async () => ({ status: 'copied' }) });
  copiedPopup.resolveOpen({ status: 'ready', candidates: [] });
  await settle();
  const copied = await copiedPopup.options.release({ entryToken: 'fixture-token', intent: 'copyTotp' });
  assert.equal(copied.status, 'copied');
  assert.equal(copiedPopup.destroyed, 0);
  assert.equal(copiedPopup.closed, 0);
});

test('popup.html loads ui_assets.g.js and ui_views.js before ui.js and popup.js', async () => {
  const html = await readFile(new URL('../popup.html', import.meta.url), 'utf8');
  const scripts = [...html.matchAll(/<script[^>]+src="([^"]+)"/g)].map(match => match[1]);
  assert.deepEqual(scripts, ['ui_assets.g.js', 'ui_views.js', 'ui.js', 'popup.js']);
});
