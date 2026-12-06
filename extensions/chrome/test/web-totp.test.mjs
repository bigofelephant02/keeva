import test from 'node:test';
import assert from 'node:assert/strict';
import { AutofillBroker } from '../broker.mjs';

function fixture() {
  const top = { frameId: 0, documentId: 'original', documentLifecycle: 'active', url: 'https://fixture.test/security' };
  const child = { ...top, frameId: 2, documentId: 'child', url: 'https://child.fixture.test/security' };
  const calls = [], views = [];
  let finish;
  const released = new Promise(resolve => { finish = resolve; });
  let id;
  const channel = {
    state: { status: 'ready' },
    connect: async () => ({ status: 'ready' }),
    webTotpBegin: async payload => { calls.push(payload); id = payload.requestId; return { type: 'webTotpAck', requestId: id, nextIndex: 0 }; },
    webTotpChunk: async payload => { calls.push(payload); return { type: 'webTotpPending', requestId: id }; },
    awaitWebTotp: async () => released,
    webTotpFillResult: async payload => calls.push(payload),
    cancel: async requestId => calls.push({ type: 'cancel', requestId }),
  };
  const browser = {
    runtime: { id: 'extension' },
    tabs: {
      get: async () => ({ id: 7, active: true, windowId: 3, url: top.url }),
      captureVisibleTab: async () => 'data:image/png;base64,AQID',
      sendMessage: async (tabId, message, options) => {
        calls.push({ tabId, message, options });
        return message.op === 'attest' ? { origin: new URL(top.url).origin, documentId: top.documentId } : { filled: true };
      },
    },
    webNavigation: { getFrame: async ({ frameId }) => frameId === 0 ? top : child },
  };
  const broker = new AutofillBroker(browser, channel, { onWebTotp: view => views.push(view) });
  return { broker, browser, top, child, channel, calls, views, release: () => finish({ type: 'webTotpReleased', requestId: id, fields: { totp: '123456' } }) };
}

const flush = async () => { for (let i = 0; i < 20; i++) await Promise.resolve(); };

test('web binding accepts a page without login fields and reports authenticated save separately from fill', async t => {
  const original = globalThis.createImageBitmap;
  globalThis.createImageBitmap = async () => ({ width: 128, height: 128, close() {} });
  t.after(() => { globalThis.createImageBitmap = original; });
  const f = fixture();
  assert.equal((await f.broker.beginWebTotp({ tabId: 7, frameId: 0, documentId: 'original' }, 'popup')).status, 'webTotpPending');
  assert.equal(f.calls[0].pageUrl, 'https://fixture.test/security');
  assert.equal(f.calls[0].context.documentId, 'original');
  assert.equal(f.calls[1].index, 0);
  f.release();
  await flush();
  assert.deepEqual(f.calls.find(call => call.message)?.options, { documentId: 'original' });
  assert.deepEqual(f.views.at(-1), { status: 'webTotpSaved', filled: true });
  assert.deepEqual(f.calls.at(-1), { requestId: f.calls[0].requestId, filled: true });
});

test('changed original document prevents late code fill without changing the save result', async t => {
  const original = globalThis.createImageBitmap;
  globalThis.createImageBitmap = async () => ({ width: 128, height: 128, close() {} });
  t.after(() => { globalThis.createImageBitmap = original; });
  const f = fixture();
  await f.broker.beginWebTotp({ tabId: 7, frameId: 0, documentId: 'original' }, 'popup');
  f.top.documentId = 'replacement';
  f.release();
  await flush();
  assert.equal(f.calls.some(call => call.message?.op === 'fillWebTotp'), false);
  assert.deepEqual(f.views.at(-1), { status: 'webTotpSaved', filled: false });
});

test('preserve invalidation retains only the matching binding and clears ordinary relay state', async t => {
  const original = globalThis.createImageBitmap;
  globalThis.createImageBitmap = async () => ({ width: 128, height: 128, close() {} });
  t.after(() => { globalThis.createImageBitmap = original; });
  const f = fixture();
  await f.broker.beginWebTotp({ tabId: 7, frameId: 0, documentId: 'original' }, 'popup');
  f.broker.hints.set(7, { timer: undefined });
  f.broker.invalidate(f.calls[0].requestId);
  assert.equal(f.broker.hints.size, 0);
  f.release();
  await flush();
  assert.deepEqual(f.views.at(-1), { status: 'webTotpSaved', filled: true });
});

test('plain invalidation and navigation cancel pending binding and discard late release', async t => {
  const original = globalThis.createImageBitmap;
  globalThis.createImageBitmap = async () => ({ width: 128, height: 128, close() {} });
  t.after(() => { globalThis.createImageBitmap = original; });
  for (const revoke of [f => f.broker.invalidate(), f => f.broker.navigate(7, 0, 'https://other.fixture.test')]) {
    const f = fixture();
    await f.broker.beginWebTotp({ tabId: 7, frameId: 0, documentId: 'original' }, 'popup');
    revoke(f);
    f.release();
    await flush();
    assert.equal(f.calls.some(call => call.message?.op === 'fillWebTotp'), false);
    assert.equal(f.views.at(-1).status, 'cancelled');
  }
});

test('web binding uses trusted child page URL and attests its exact top document', async t => {
  const original = globalThis.createImageBitmap;
  globalThis.createImageBitmap = async () => ({ width: 128, height: 128, close() {} });
  t.after(() => { globalThis.createImageBitmap = original; });
  const f = fixture();
  assert.equal((await f.broker.beginWebTotp({ tabId: 7, frameId: 2, documentId: 'child' }, 'popup')).status, 'webTotpPending');
  const begin = f.calls.find(call => call.type === 'webTotpBegin');
  assert.equal(begin.pageUrl, 'https://child.fixture.test/security');
  assert.deepEqual(begin.context, { tabId: 7, frameId: 2, documentId: 'child', topDocumentId: 'original',
    frameOrigin: 'https://child.fixture.test', topOrigin: 'https://fixture.test' });
  f.release();
  await flush();
  assert.equal(f.calls.find(call => call.message?.op === 'fillWebTotp').options.documentId, 'child');
});

test('document replacement during capture cancels before upload and releases the request slot', async t => {
  const original = globalThis.createImageBitmap;
  globalThis.createImageBitmap = async () => ({ width: 128, height: 128, close() {} });
  t.after(() => { globalThis.createImageBitmap = original; });
  const f = fixture();
  const capture = f.browser.tabs.captureVisibleTab;
  f.browser.tabs.captureVisibleTab = async () => { f.top.documentId = 'replacement'; return capture(); };
  assert.equal((await f.broker.beginWebTotp({ tabId: 7, frameId: 0, documentId: 'original' }, 'popup')).status, 'cancelled');
  assert.equal(f.calls.some(call => call.type === 'webTotpBegin'), false);
  f.browser.tabs.captureVisibleTab = capture;
  assert.equal((await f.broker.beginWebTotp({ tabId: 7, frameId: 0, documentId: 'replacement' }, 'popup')).status, 'webTotpPending');
  f.broker.cancelWebTotp();
});

test('trusted frame URL containing a control character cannot reach capture or the native host', async t => {
  const original = globalThis.createImageBitmap;
  globalThis.createImageBitmap = async () => ({ width: 128, height: 128, close() {} });
  t.after(() => { globalThis.createImageBitmap = original; });
  const f = fixture();
  f.top.url += '\u0085';
  let captured = false;
  f.browser.tabs.captureVisibleTab = async () => { captured = true; return 'data:image/png;base64,AQID'; };
  const view = await f.broker.beginWebTotp({ tabId: 7, frameId: 0, documentId: 'original' }, 'popup');
  assert.equal(view.status, 'cancelled');
  assert.equal(captured, false);
  assert.equal(f.calls.some(call => call.type === 'webTotpBegin'), false);
  f.broker.cancelWebTotp();
});

test('concurrent scan gestures accept only one binding instead of replacing it', async t => {
  const original = globalThis.createImageBitmap;
  globalThis.createImageBitmap = async () => ({ width: 128, height: 128, close() {} });
  t.after(() => { globalThis.createImageBitmap = original; });
  const f = fixture();
  const target = { tabId: 7, frameId: 0, documentId: 'original' };
  const views = await Promise.all([f.broker.beginWebTotp(target, 'first'), f.broker.beginWebTotp(target, 'second')]);
  assert.equal(views.filter(view => view.status === 'webTotpPending').length, 1);
  assert.deepEqual(views.find(view => view.status !== 'webTotpPending'), { status: 'webTotpError', code: 'busy' });
  assert.equal(f.calls.filter(call => call.type === 'webTotpBegin').length, 1);
  f.broker.cancelWebTotp();
});

test('explicit cancellation clears the captured bytes retained for locked continuation', async t => {
  const bitmap = globalThis.createImageBitmap;
  const canvas = globalThis.OffscreenCanvas;
  const encoded = Uint8Array.of(1, 2, 3);
  globalThis.createImageBitmap = async () => ({ width: 4096, height: 2048, close() {} });
  globalThis.OffscreenCanvas = class {
    getContext() { return { drawImage() {} }; }
    async convertToBlob() { return { arrayBuffer: async () => encoded.buffer }; }
  };
  t.after(() => { globalThis.createImageBitmap = bitmap; globalThis.OffscreenCanvas = canvas; });
  const f = fixture();
  f.channel.webTotpBegin = async payload => { f.calls.push(payload); return { type: 'locked', requestId: payload.requestId }; };
  assert.equal((await f.broker.beginWebTotp({ tabId: 7, frameId: 0, documentId: 'original' }, 'popup')).status, 'webTotpLocked');
  assert.deepEqual([...encoded], [1, 2, 3]);
  f.broker.cancelWebTotp('popup');
  assert.deepEqual([...encoded], [0, 0, 0]);
  assert.equal(f.calls.at(-1).type, 'cancel');
});

test('unpaired scan reports the existing connection state without capture or automatic authorization', async () => {
  const f = fixture();
  const connections = [];
  f.channel.connect = async options => { connections.push(options); return { status: 'pairing' }; };
  let captured = false;
  f.browser.tabs.captureVisibleTab = async () => { captured = true; return 'data:image/png;base64,AQID'; };
  const view = await f.broker.beginWebTotp({ tabId: 7, frameId: 0, documentId: 'original' }, 'shortcut');
  assert.deepEqual(view, { status: 'unpaired' });
  assert.deepEqual(connections, [undefined]);
  assert.equal(captured, false);
});

test('abort registered before the first document await prevents late binding and capture', async t => {
  const bitmap = globalThis.createImageBitmap;
  globalThis.createImageBitmap = async () => ({ width: 128, height: 128, close() {} });
  t.after(() => { globalThis.createImageBitmap = bitmap; });
  const f = fixture();
  t.after(() => f.broker.cancelWebTotp());
  const originalFrame = f.browser.webNavigation.getFrame;
  let releaseFrame, entered;
  const lookup = new Promise(resolve => { releaseFrame = resolve; });
  const selecting = new Promise(resolve => { entered = resolve; });
  let first = true, captured = false;
  f.browser.webNavigation.getFrame = async args => {
    if (first) { first = false; entered(); await lookup; }
    return originalFrame(args);
  };
  f.browser.tabs.captureVisibleTab = async () => { captured = true; return 'data:image/png;base64,AQID'; };
  const controller = new AbortController();
  const pending = f.broker.beginWebTotp({ tabId: 7, frameId: 0, documentId: 'original' }, 'popup', { signal: controller.signal });
  await selecting;
  controller.abort();
  releaseFrame();
  assert.equal((await pending).status, 'cancelled');
  assert.equal(captured, false);
  assert.equal(f.calls.some(call => call.type === 'webTotpBegin'), false);
});

test('abort during capture cancels immediately and wipes late bytes without uploading them', async t => {
  const bitmap = globalThis.createImageBitmap, canvas = globalThis.OffscreenCanvas;
  const encoded = Uint8Array.of(1, 2, 3);
  globalThis.createImageBitmap = async () => ({ width: 4096, height: 2048, close() {} });
  globalThis.OffscreenCanvas = class {
    getContext() { return { drawImage() {} }; }
    async convertToBlob() { return { arrayBuffer: async () => encoded.buffer }; }
  };
  t.after(() => { globalThis.createImageBitmap = bitmap; globalThis.OffscreenCanvas = canvas; });
  const f = fixture();
  t.after(() => f.broker.cancelWebTotp());
  let releaseCapture, entered;
  const capture = new Promise(resolve => { releaseCapture = resolve; });
  const capturing = new Promise(resolve => { entered = resolve; });
  f.browser.tabs.captureVisibleTab = async () => { entered(); return capture; };
  const controller = new AbortController();
  const pending = f.broker.beginWebTotp({ tabId: 7, frameId: 0, documentId: 'original' }, 'popup', { signal: controller.signal });
  await capturing;
  controller.abort();
  const cancelledImmediately = f.calls.some(call => call.type === 'cancel');
  releaseCapture('data:image/png;base64,AQID');
  assert.equal((await pending).status, 'cancelled');
  assert.equal(cancelledImmediately, true);
  assert.deepEqual([...encoded], [0, 0, 0]);
  assert.equal(f.calls.some(call => call.type === 'webTotpBegin' || call.type === 'webTotpChunk'), false);
});

test('a cancelled or navigated binding cannot publish its late saved view over a new binding', async t => {
  const bitmap = globalThis.createImageBitmap;
  globalThis.createImageBitmap = async () => ({ width: 128, height: 128, close() {} });
  t.after(() => { globalThis.createImageBitmap = bitmap; });
  for (const stage of ['document', 'fill', 'verify']) {
    for (const revoke of ['cancel', 'navigate']) {
      const f = fixture();
      t.after(() => f.broker.cancelWebTotp());
      const finals = new Map();
      f.channel.awaitWebTotp = id => new Promise(resolve => finals.set(id, resolve));
      const target = { tabId: 7, frameId: 0, documentId: 'original' };
      await f.broker.beginWebTotp(target, 'A');
      const idA = f.calls.find(call => call.type === 'webTotpBegin').requestId;
      let resume, enter, hold = true, fillStarted = false;
      const delayed = new Promise(resolve => { resume = resolve; });
      const waiting = new Promise(resolve => { enter = resolve; });
      const originalFrame = f.browser.webNavigation.getFrame;
      f.browser.webNavigation.getFrame = async args => {
        if ((stage === 'document' || (stage === 'verify' && fillStarted)) && hold) {
          hold = false; enter(); await delayed;
        }
        return originalFrame(args);
      };
      const originalSend = f.browser.tabs.sendMessage;
      f.browser.tabs.sendMessage = async (...args) => {
        if (args[1].op === 'fillWebTotp') fillStarted = true;
        const result = originalSend(...args);
        if (stage === 'fill' && args[1].op === 'fillWebTotp' && hold) {
          hold = false; enter(); await delayed;
        }
        return result;
      };
      finals.get(idA)({ type: 'webTotpReleased', requestId: idA, fields: { totp: '123456' } });
      await waiting;
      if (revoke === 'cancel') f.broker.cancelWebTotp('A');
      else {
        f.broker.navigate(7, 0, 'https://fixture.test/next');
        f.top.documentId = 'replacement';
        f.top.url = 'https://fixture.test/next';
      }
      const nextTarget = { ...target, documentId: f.top.documentId };
      assert.equal((await f.broker.beginWebTotp(nextTarget, 'B')).status, 'webTotpPending');
      const afterB = f.views.length;
      resume();
      const { setImmediate } = await import('node:timers/promises');
      await setImmediate();
      assert.deepEqual(f.views.slice(afterB), [], `${stage}/${revoke}: A must not publish B's global status`);
      assert.equal(f.views.at(-1).status, 'webTotpPending');
      f.broker.cancelWebTotp('B');
    }
  }
});
