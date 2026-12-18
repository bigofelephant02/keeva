import test from 'node:test';
import assert from 'node:assert/strict';
import { setImmediate as flush } from 'node:timers/promises';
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
        if (message.op !== 'attest') return { filled: true };
        const matched = [top, child].find(frame => frame.documentId === options?.documentId);
        return matched
          ? { origin: new URL(matched.url).origin, url: matched.url, documentId: matched.documentId, frameId: matched.frameId }
          : null;
      },
    },
    webNavigation: { getFrame: async ({ frameId }) => frameId === 0 ? top : child },
  };
  const broker = new AutofillBroker(browser, channel, { onWebTotp: view => views.push(view) });
  return { broker, browser, top, child, channel, calls, views, release: () => finish({ type: 'webTotpReleased', requestId: id, fields: { totp: '123456' } }) };
}

test('web binding accepts a page without login fields and reports authenticated save separately from fill', async t => {
  const original = globalThis.createImageBitmap;
  globalThis.createImageBitmap = async () => ({ width: 128, height: 128, close() {} });
  t.after(() => { globalThis.createImageBitmap = original; });
  const f = fixture();
  assert.equal((await f.broker.beginWebTotp({ tabId: 7, frameId: 0, documentId: 'original' }, 'popup')).status, 'webTotpPending');
  const begin = f.calls.find(call => call.type === 'webTotpBegin');
  const chunk = f.calls.find(call => call.type === 'webTotpChunk');
  assert.equal(begin.pageUrl, 'https://fixture.test/security');
  assert.equal(begin.context.documentId, 'original');
  assert.equal(chunk.index, 0);
  f.release();
  await flush();
  assert.deepEqual(f.calls.find(call => call.message?.op === 'fillWebTotp')?.options, { documentId: 'original' });
  assert.deepEqual(f.views.at(-1), { status: 'webTotpSaved', filled: true });
  assert.deepEqual(f.calls.at(-1), { requestId: begin.requestId, filled: true });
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
  f.broker.invalidate(f.calls.find(call => call.type === 'webTotpBegin').requestId);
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

test('sandbox allow-scripts opaque origin and unattested targets are rejected before capture and native IPC', async t => {
  const original = globalThis.createImageBitmap;
  globalThis.createImageBitmap = async () => ({ width: 128, height: 128, close() {} });
  t.after(() => { globalThis.createImageBitmap = original; });
  for (const scenario of [
    { name: 'sandboxed top frame returns opaque origin', target: { tabId: 7, frameId: 0, documentId: 'original' }, proof: { origin: 'null', url: 'https://fixture.test/security', documentId: 'original', frameId: 0 } },
    { name: 'sandboxed iframe returns opaque origin despite normal frame.url', target: { tabId: 7, frameId: 2, documentId: 'child' }, proof: { origin: 'null', url: 'https://child.fixture.test/security', documentId: 'child', frameId: 2 } },
    { name: 'missing attest proof', target: { tabId: 7, frameId: 0, documentId: 'original' }, proof: null },
    { name: 'documentId mismatch in attest proof', target: { tabId: 7, frameId: 2, documentId: 'child' }, proof: { origin: 'https://child.fixture.test', documentId: 'other-doc', frameId: 2 } },
    { name: 'proof url origin mismatch', target: { tabId: 7, frameId: 0, documentId: 'original' }, proof: { origin: 'https://fixture.test', url: 'https://evil.fixture.test/', documentId: 'original', frameId: 0 } },
  ]) {
    const f = fixture();
    let captured = false, connected = false;
    f.channel.connect = async () => { connected = true; return { status: 'ready' }; };
    f.browser.tabs.captureVisibleTab = async () => { captured = true; return 'data:image/png;base64,AQID'; };
    f.browser.tabs.sendMessage = async (tabId, message, options) => {
      f.calls.push({ tabId, message, options });
      if (message.op === 'attest' && options?.documentId === scenario.target.documentId) return scenario.proof;
      return { origin: new URL(f.top.url).origin, url: f.top.url, documentId: f.top.documentId, frameId: 0 };
    };
    const view = await f.broker.beginWebTotp(scenario.target, 'popup');
    assert.equal(view.status, 'cancelled', scenario.name);
    assert.equal(captured, false, `${scenario.name}: must reject before capture`);
    assert.equal(connected, false, `${scenario.name}: must reject before native connect`);
    assert.equal(f.calls.some(c => c.type === 'webTotpBegin'), false, `${scenario.name}: must reject before native IPC`);
  }
});

test('webTarget rejects child binding when top-document attestation fails', async t => {
  const original = globalThis.createImageBitmap;
  globalThis.createImageBitmap = async () => ({ width: 128, height: 128, close() {} });
  t.after(() => { globalThis.createImageBitmap = original; });
  const f = fixture();
  let captured = false;
  f.browser.tabs.captureVisibleTab = async () => { captured = true; return 'data:image/png;base64,AQID'; };
  f.browser.tabs.sendMessage = async (tabId, message, options) => {
    f.calls.push({ tabId, message, options });
    if (options?.documentId === 'child') {
      return { origin: new URL(f.child.url).origin, url: f.child.url, documentId: 'child', frameId: 2 };
    }
    return { origin: 'null', documentId: 'original', frameId: 0 };
  };
  const view = await f.broker.beginWebTotp({ tabId: 7, frameId: 2, documentId: 'child' }, 'popup');
  assert.equal(view.status, 'cancelled');
  assert.equal(captured, false);
  assert.equal(f.calls.some(c => c.type === 'webTotpBegin'), false);
});

test('broker tracks latest non-terminal webTotpView and clears it on terminal states', async t => {
  const original = globalThis.createImageBitmap;
  globalThis.createImageBitmap = async () => ({ width: 128, height: 128, close() {} });
  t.after(() => { globalThis.createImageBitmap = original; });
  const f = fixture();
  assert.equal(f.broker.activeWebTotpView(), null);
  let resolveUnlock, resolveChunk, unlockEntered, chunkEntered;
  const waitingUnlock = new Promise(resolve => { unlockEntered = resolve; });
  const waitingChunk = new Promise(resolve => { chunkEntered = resolve; });
  f.channel.webTotpBegin = async payload => {
    f.calls.push(payload);
    return { type: 'locked', requestId: payload.requestId };
  };
  f.channel.webTotpUnlock = async payload => {
    f.calls.push(payload);
    unlockEntered();
    return new Promise(resolve => { resolveUnlock = resolve; });
  };
  f.channel.webTotpChunk = async payload => {
    f.calls.push(payload);
    chunkEntered();
    return new Promise(resolve => { resolveChunk = resolve; });
  };
  const target = { tabId: 7, frameId: 0, documentId: 'original' };
  assert.equal((await f.broker.beginWebTotp(target, 'popup-1')).status, 'webTotpLocked');
  assert.deepEqual(f.broker.activeWebTotpView('popup-2'), { status: 'webTotpLocked' });
  const unlockPromise = f.broker.unlockWebTotp('popup-2');
  const reqId = f.calls.find(c => c.type === 'webTotpBegin').requestId;
  await waitingUnlock;
  resolveUnlock({ type: 'webTotpReady', requestId: reqId });
  await waitingChunk;
  assert.deepEqual(f.broker.activeWebTotpView(), { status: 'webTotpUploading' });
  resolveChunk({ type: 'webTotpPending', requestId: reqId });
  assert.equal((await unlockPromise).status, 'webTotpPending');
  assert.deepEqual(f.broker.activeWebTotpView(), { status: 'webTotpPending' });
  f.release();
  await flush();
  assert.equal(f.broker.activeWebTotpView(), null);
  assert.equal((await f.broker.beginWebTotp(target, 'popup-3')).status, 'webTotpLocked');
  assert.equal(f.broker.cancelWebTotp('popup-1').status, 'cancelled');
  assert.deepEqual(f.broker.activeWebTotpView(), { status: 'webTotpLocked' });
  assert.equal(f.broker.cancelWebTotp('popup-3').status, 'cancelled');
  assert.equal(f.broker.activeWebTotpView(), null);
});

test('upload and capture timeout at 15s, cleared on locked and pending so Core owns interactive wait', async t => {
  const original = globalThis.createImageBitmap;
  globalThis.createImageBitmap = async () => ({ width: 128, height: 128, close() {} });
  t.after(() => { globalThis.createImageBitmap = original; });
  t.mock.timers.enable({ apis: ['setTimeout'] });

  {
    const f = fixture();
    let releaseCapture;
    f.browser.tabs.captureVisibleTab = () => new Promise(resolve => { releaseCapture = resolve; });
    const pending = f.broker.beginWebTotp({ tabId: 7, frameId: 0, documentId: 'original' }, 'popup');
    await flush();
    t.mock.timers.tick(14999);
    assert.deepEqual(f.broker.activeWebTotpView(), { status: 'webTotpUploading' });
    t.mock.timers.tick(1);
    assert.equal(f.broker.activeWebTotpView(), null);
    assert.equal(f.views.at(-1).status, 'cancelled');
    releaseCapture('data:image/png;base64,AQID');
    assert.equal((await pending).status, 'cancelled');
  }

  {
    const f = fixture();
    let resolveChunk;
    f.channel.webTotpBegin = async payload => { f.calls.push(payload); return { type: 'locked', requestId: payload.requestId }; };
    f.channel.webTotpUnlock = async payload => { f.calls.push(payload); return { type: 'webTotpReady', requestId: payload.requestId }; };
    f.channel.webTotpChunk = async payload => {
      f.calls.push(payload);
      if (f.calls.filter(c => c.type === 'webTotpChunk').length === 1) {
        return new Promise(resolve => { resolveChunk = resolve; });
      }
      return { type: 'webTotpPending', requestId: payload.requestId };
    };
    assert.equal((await f.broker.beginWebTotp({ tabId: 7, frameId: 0, documentId: 'original' }, 'popup')).status, 'webTotpLocked');
    t.mock.timers.tick(120000);
    assert.deepEqual(f.broker.activeWebTotpView(), { status: 'webTotpLocked' });
    assert.equal(f.calls.some(c => c.type === 'cancel'), false);

    const unlocked = f.broker.unlockWebTotp('popup');
    await flush();
    t.mock.timers.tick(14999);
    assert.deepEqual(f.broker.activeWebTotpView(), { status: 'webTotpUploading' });
    t.mock.timers.tick(1);
    assert.equal(f.broker.activeWebTotpView(), null);
    resolveChunk({ type: 'webTotpPending', requestId: f.calls.find(c => c.type === 'webTotpBegin').requestId });
    assert.equal((await unlocked).status, 'cancelled');
  }

  {
    const f = fixture();
    assert.equal((await f.broker.beginWebTotp({ tabId: 7, frameId: 0, documentId: 'original' }, 'popup')).status, 'webTotpPending');
    t.mock.timers.tick(120000);
    assert.deepEqual(f.broker.activeWebTotpView(), { status: 'webTotpPending' });
    assert.equal(f.calls.some(c => c.type === 'cancel'), false);
    f.release();
    await flush();
    assert.deepEqual(f.views.at(-1), { status: 'webTotpSaved', filled: true });
  }
});

test('webTarget rejects over-budget UTF-8 pageUrl before capture and native IPC', async t => {
  const original = globalThis.createImageBitmap;
  globalThis.createImageBitmap = async () => ({ width: 128, height: 128, close() {} });
  t.after(() => { globalThis.createImageBitmap = original; });
  const f = fixture();
  let captured = false;
  f.browser.tabs.captureVisibleTab = async () => { captured = true; return 'data:image/png;base64,AQID'; };
  f.top.url = `https://fixture.test/${'é'.repeat(1024)}`;
  const view = await f.broker.beginWebTotp({ tabId: 7, frameId: 0, documentId: 'original' }, 'popup');
  assert.equal(view.status, 'cancelled');
  assert.equal(captured, false);
  assert.equal(f.calls.some(c => c.type === 'webTotpBegin'), false);
});

test('plain invalidate cancels both ordinary requests and active webTotp while invalid released code never fills', async t => {
  const original = globalThis.createImageBitmap;
  globalThis.createImageBitmap = async () => ({ width: 128, height: 128, close() {} });
  t.after(() => { globalThis.createImageBitmap = original; });

  {
    const f = fixture();
    const ordinarySender = {
      id: 'extension',
      tab: { id: 7 },
      frameId: 0,
      documentId: 'original',
      origin: 'https://fixture.test',
      url: f.top.url,
    };
    f.channel.request = async msg => ({
      type: 'candidates',
      requestId: msg.requestId,
      items: [{ entryToken: 'entry-1', title: 'Synthetic', username: 'u', hasTotp: false, matchLevel: 'host' }],
    });
    const prevSend = f.browser.tabs.sendMessage;
    f.browser.tabs.sendMessage = async (tabId, msg, opts) =>
      msg.op === 'validate' ? { valid: true } : prevSend(tabId, msg, opts);
    assert.equal((await f.broker.handle(ordinarySender, { op: 'query', marker: 'm1', fieldSet: 'password', intent: 'fill' })).status, 'ready');
    assert.equal((await f.broker.beginWebTotp({ tabId: 7, frameId: 0, documentId: 'original' }, 'popup')).status, 'webTotpPending');
    assert.equal(f.broker.requests.size, 1);
    f.broker.invalidate();
    assert.equal(f.broker.requests.size, 0);
    assert.equal(f.broker.activeWebTotpView(), null);
    assert.equal(f.views.at(-1).status, 'cancelled');
  }

  for (const badCode of ['12345', '123456789', '12345a']) {
    const f = fixture();
    let reqId;
    f.channel.webTotpBegin = async payload => {
      f.calls.push(payload);
      reqId = payload.requestId;
      return { type: 'webTotpAck', requestId: reqId, nextIndex: 0 };
    };
    f.channel.webTotpChunk = async payload => {
      f.calls.push(payload);
      return { type: 'webTotpPending', requestId: payload.requestId };
    };
    f.channel.awaitWebTotp = async () => ({ type: 'webTotpReleased', requestId: reqId, fields: { totp: badCode } });
    await f.broker.beginWebTotp({ tabId: 7, frameId: 0, documentId: 'original' }, 'popup');
    await flush();
    assert.equal(f.calls.some(c => c.message?.op === 'fillWebTotp'), false);
    assert.deepEqual(f.views.at(-1), { status: 'webTotpSaved', filled: false });
  }
});

test('beginWebTotpElement uploads element PNG without captureVisibleTab, supports unlock and fills OTP', async t => {
  const original = globalThis.createImageBitmap;
  globalThis.createImageBitmap = async () => ({ width: 128, height: 128, close() {} });
  t.after(() => { globalThis.createImageBitmap = original; });

  const f = fixture();
  let capturedVisibleTab = false;
  f.browser.tabs.captureVisibleTab = async () => { capturedVisibleTab = true; return 'data:image/png;base64,AQID'; };
  let reqId;
  f.channel.webTotpBegin = async payload => {
    f.calls.push(payload);
    reqId = payload.requestId;
    return { type: 'locked', requestId: reqId };
  };
  f.channel.webTotpUnlock = async payload => {
    f.calls.push(payload);
    return { type: 'webTotpReady', requestId: reqId };
  };
  f.channel.webTotpChunk = async payload => {
    f.calls.push(payload);
    return { type: 'webTotpPending', requestId: reqId };
  };
  f.channel.awaitWebTotp = async () => ({ type: 'webTotpReleased', requestId: reqId, fields: { totp: '123456' } });
  const sender = {
    id: 'extension',
    tab: { id: 7 },
    frameId: 0,
    documentId: 'original',
    origin: 'https://fixture.test',
    url: f.top.url,
  };
  assert.equal(
    (await f.broker.beginWebTotpElement(sender, 'inline-1', 'data:image/png;base64,AQID')).status,
    'webTotpLocked',
  );
  assert.equal(capturedVisibleTab, false);
  assert.equal((await f.broker.unlockWebTotp('inline-1')).status, 'webTotpPending');
  f.release();
  await flush();
  assert.deepEqual(f.calls.find(call => call.message?.op === 'fillWebTotp')?.options, { documentId: 'original' });
  assert.deepEqual(f.views.at(-1), { status: 'webTotpSaved', filled: true });
});

test('beginWebTotpElement enforces attestation, busy guard, and zeroes PNG bytes on abort', async t => {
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
  const sender = {
    id: 'extension',
    tab: { id: 7 },
    frameId: 0,
    documentId: 'original',
    origin: 'https://fixture.test',
    url: f.top.url,
  };
  assert.equal(
    (await f.broker.beginWebTotpElement({ ...sender, origin: 'null' }, 'inline-bad', 'data:image/png;base64,AQID')).status,
    'cancelled',
  );
  assert.equal(f.calls.some(call => call.type === 'webTotpBegin'), false);

  assert.equal(
    (await f.broker.beginWebTotpElement(sender, 'inline-ok', 'data:image/png;base64,AQID')).status,
    'webTotpPending',
  );
  assert.deepEqual(
    await f.broker.beginWebTotpElement(sender, 'inline-dup', 'data:image/png;base64,AQID'),
    { status: 'webTotpError', code: 'busy' },
  );
  f.broker.cancelWebTotp('inline-ok');
  assert.deepEqual([...encoded], [0, 0, 0]);
});

test('multi-chunk upload attests at start and final chunk only while honoring mid-upload revocation', async t => {
  const bitmap = globalThis.createImageBitmap;
  globalThis.createImageBitmap = async () => ({ width: 256, height: 256, close() {} });
  t.after(() => { globalThis.createImageBitmap = bitmap; });

  const twoMiB = Buffer.alloc(64 * 32 * 1024, 0x42);
  const dataUrl = `data:image/png;base64,${twoMiB.toString('base64')}`;

  // 1. 64-chunk upload performs only 2 upload-phase attestations (start + final chunk) instead of 64.
  {
    const f = fixture();
    t.after(() => f.broker.cancelWebTotp());
    f.browser.tabs.captureVisibleTab = async () => dataUrl;
    let attestDuringUpload = 0;
    let inUpload = false;
    const origSend = f.browser.tabs.sendMessage;
    f.browser.tabs.sendMessage = async (tabId, message, options) => {
      if (inUpload && message?.op === 'attest') attestDuringUpload++;
      return origSend(tabId, message, options);
    };
    const origBegin = f.channel.webTotpBegin;
    f.channel.webTotpBegin = async (payload) => {
      const reply = await origBegin(payload);
      inUpload = true;
      return reply;
    };
    f.channel.webTotpChunk = async (payload) => {
      f.calls.push(payload);
      if (payload.index === 63) {
        inUpload = false;
        return { type: 'webTotpPending', requestId: payload.requestId };
      }
      return { type: 'webTotpAck', requestId: payload.requestId, nextIndex: payload.index + 1 };
    };
    assert.equal(
      (await f.broker.beginWebTotp({ tabId: 7, frameId: 0, documentId: 'original' }, 'popup')).status,
      'webTotpPending',
    );
    assert.equal(attestDuringUpload, 2);
    assert.equal(f.calls.filter(c => c.type === 'webTotpChunk').length, 64);
  }

  // 2. Mid-upload navigation cancels immediately without sending remaining chunks.
  {
    const f = fixture();
    t.after(() => f.broker.cancelWebTotp());
    f.browser.tabs.captureVisibleTab = async () => dataUrl;
    f.channel.webTotpChunk = async (payload) => {
      f.calls.push(payload);
      if (payload.index === 5) f.broker.navigate(7, 0, 'https://other.fixture.test');
      return { type: 'webTotpAck', requestId: payload.requestId, nextIndex: payload.index + 1 };
    };
    assert.equal(
      (await f.broker.beginWebTotp({ tabId: 7, frameId: 0, documentId: 'original' }, 'popup')).status,
      'cancelled',
    );
    assert.equal(f.calls.filter(c => c.type === 'webTotpChunk').length, 6);
  }

  // 3. Silent document replacement before final chunk is caught by final attestation before commit.
  {
    const f = fixture();
    t.after(() => f.broker.cancelWebTotp());
    f.browser.tabs.captureVisibleTab = async () => dataUrl;
    f.channel.webTotpChunk = async (payload) => {
      f.calls.push(payload);
      if (payload.index === 62) f.top.documentId = 'replaced-silently';
      return { type: 'webTotpAck', requestId: payload.requestId, nextIndex: payload.index + 1 };
    };
    assert.equal(
      (await f.broker.beginWebTotp({ tabId: 7, frameId: 0, documentId: 'original' }, 'popup')).status,
      'cancelled',
    );
    assert.equal(f.calls.filter(c => c.type === 'webTotpChunk').length, 63);
  }
});
