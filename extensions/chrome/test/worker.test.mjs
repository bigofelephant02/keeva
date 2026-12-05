import test from 'node:test';
import assert from 'node:assert/strict';
import { createRouter } from '../router.mjs';

test('toolbar actions stay attached to the document selected when the popup opened', async () => {
  let currentTab = 8;
  const calls = [];
  const browser = {
    runtime: { id: 'test', getURL: (s) => `chrome-extension://test/${s}` },
    tabs: {
      query: async () => [{ id: currentTab }],
      sendMessage: async (id, msg, { documentId }) => {
        calls.push({ id, msg, documentId });
        return msg.op === 'describe' ? { supported: true, focused: true } : { status: 'ready' };
      },
    },
    webNavigation: {
      getAllFrames: async () => [
        { frameId: 0, documentId: 'original', documentLifecycle: 'active', url: 'https://fixture.test' },
      ],
    },
  };
  const router = createRouter(browser, {}, { connect: async () => ({ status: 'ready' }) }, async () => ({}));
  const popup = { id: 'test', url: 'chrome-extension://test/popup.html' };
  const message = (op) => ({ action: 'popup', op, contextKey: 'fixture-context' });
  assert.equal((await router.message(message('open'), popup)).status, 'ready');
  assert.equal(calls.at(-1).msg.pair, true);
  await router.message({ ...message('retry'), pair: true }, popup);
  assert.equal(calls.at(-1).msg.pair, true);
  await router.message(message('retry'), popup);
  assert.equal(calls.at(-1).msg.pair, false);
  await router.message({ ...message('query'), pair: true }, popup);
  assert.equal(calls.at(-1).msg.pair, false);
  currentTab = 10;
  assert.equal((await router.message(message('release'), popup)).status, 'cancelled');
  assert.equal(
    calls.some((call) => call.msg.command === 'release'),
    false,
  );
  assert.equal(
    (await router.message(message('open'), { ...popup, tab: { id: 8 }, url: 'https://fixture.test' })).status,
    'cancelled',
  );
});


test('toolbar opening can authorize without a target page and cancellation uses the displayed ID', async () => {
  const calls = [];
  const runtime = { id: 'test', getURL: name => `chrome-extension://test/${name}` };
  const waiting = { status: 'pairing', pairingId: 'fixture-request' };
  const channel = {
    connect: async options => { calls.push(options); return waiting; },
    cancelPairing: async request => calls.push(request),
  };
  const router = createRouter({ runtime, tabs: { query: async () => [] } }, {}, channel, async () => ({}));
  const popup = { id: runtime.id, url: runtime.getURL('popup.html') };
  const message = { action: 'popup', contextKey: 'opening', op: 'open' };
  assert.equal((await router.message(message, { ...popup, tab: { id: 1 } })).status, 'cancelled');
  assert.deepEqual(calls, []);
  const view = await router.message(message, popup);
  assert.deepEqual(view, { ...waiting, appearance: {} });
  assert.equal((await router.message({ ...message, op: 'retry' }, popup)).status, 'unpaired');
  assert.deepEqual(await router.message({ ...message, op: 'retry', pair: true }, popup), view);
  await router.message({ ...message, op: 'cancelPairing', pairingId: view.pairingId }, popup);
  assert.deepEqual(calls, [{ pair: true }, { pair: false }, { pair: true }, { pairingId: waiting.pairingId }]);
});


test('a toolbar cancellation after the native decision reflects the active connection', async () => {
  const pairingId = 'fixture-current';
  const runtime = { id: 'test', getURL: name => `chrome-extension://test/${name}` };
  const channel = {
    state: { status: 'pairing', pairingId },
    cancelPairing() { throw Error('Connection request expired'); },
  };
  const router = createRouter({ runtime }, {}, channel, async () => ({}));
  const popup = { id: runtime.id, url: runtime.getURL('popup.html') };
  const cancel = () => router.message({ action: 'popup', op: 'cancelPairing', contextKey: 'open', pairingId }, popup);
  assert.deepEqual(await cancel(), channel.state);
  channel.state = { status: 'ready' };
  assert.deepEqual(await cancel(), { status: 'paired' });
  channel.state = { status: 'offline' };
  assert.deepEqual(await cancel(), { status: 'cancelled' });
});


test('toolbar finds login subframes without a prior focus event', async () => {
  const runtime = { id: 'test', getURL: name => `chrome-extension://test/${name}` };
  for (const focused of [null, 'second']) {
    let selected;
    const frames = ['top', 'first', 'second'].map((documentId, frameId) => ({
      documentId, frameId, documentLifecycle: 'active', url: 'https://fixture.test',
    }));
    const browser = {
      runtime,
      webNavigation: { getAllFrames: async () => frames },
      tabs: {
        query: async () => [{ id: 1 }],
        sendMessage: async (_, message, { documentId }) => {
          if (message.op === 'describe') return { supported: documentId !== 'top', focused: documentId === focused };
          selected = documentId;
          return { status: 'ready' };
        },
      },
    };
    const router = createRouter(browser, {}, {}, async () => ({}));
    const view = await router.message({ action: 'popup', op: 'open', contextKey: 'fixture' },
      { id: runtime.id, url: runtime.getURL('popup.html') });
    assert.equal(view.status, 'ready');
    assert.equal(selected, focused ?? 'first');
  }
});
