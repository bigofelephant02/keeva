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

test('capture permission is activeTab, host_permissions and web_accessible_resources are removed, and content script load order matches assets/ui split', async () => {
  const { readFile } = await import('node:fs/promises');
  const manifest = JSON.parse(await readFile(new URL('../manifest.json', import.meta.url), 'utf8'));
  assert.equal(manifest.permissions.includes('activeTab'), true);
  assert.equal(manifest.permissions.includes('<all_urls>'), false);
  assert.equal(Object.hasOwn(manifest, 'host_permissions'), false);
  assert.equal(Object.hasOwn(manifest, 'web_accessible_resources'), false);
  assert.equal(manifest.permissions.includes('offscreen'), false);
  assert.deepEqual(manifest.content_scripts[0].js, [
    'ui_assets.g.js',
    'forms.js',
    'ui_views.js',
    'ui.js',
    'content_dom.js',
    'content.js',
  ]);
  assert.ok(manifest.commands['scan-totp-qr']);
});

test('scan targets focused TOTP frame, unique TOTP child, or top fallback without guessing', async () => {
  const runtime = { id: 'extension', getURL: name => `chrome-extension://extension/${name}` };
  for (const scenario of [
    { focus: 'child1', totp: ['top', 'child1', 'child2'], expected: 'child1' },
    { focus: null, totp: ['top', 'child1'], expected: 'top' },
    { focus: null, totp: ['child2'], expected: 'child2' },
    { focus: null, totp: ['child1', 'child2'], expected: 'top' },
    { focus: null, totp: [], expected: 'top' },
  ]) {
    let captured;
    const frames = ['top', 'child1', 'child2'].map((documentId, frameId) => ({
      documentId, frameId, url: `https://fixture.test/${documentId}`, documentLifecycle: 'active',
    }));
    const browser = {
      runtime, tabs: {
        query: async () => [{ id: 7 }],
        sendMessage: async (_, msg, { documentId }) => ({ hasTotp: scenario.totp.includes(documentId), supported: false }),
      },
      webNavigation: { getAllFrames: async () => frames },
    };
    const broker = {
      context: async () => ({ tabId: 7, documentId: scenario.focus }),
      beginWebTotp: async target => { captured = target; return { status: 'webTotpPending' }; },
    };
    const router = createRouter(browser, broker, {}, async () => ({}));
    if (scenario.focus) await router.message({ action: 'focus' }, { id: runtime.id, tab: { id: 7 } });
    const view = await router.message({ action: 'popup', op: 'webTotpBegin', contextKey: 'popup' },
      { id: runtime.id, url: runtime.getURL('popup.html') });
    assert.equal(view.status, 'webTotpPending');
    assert.equal(captured.documentId, scenario.expected);
  }
});

test('content cannot request page capture and popup close does not cancel accepted binding', async () => {
  const runtime = { id: 'extension', getURL: name => `chrome-extension://extension/${name}` };
  let cancelled = 0, began = 0;
  const browser = { runtime, tabs: { query: async () => [{ id: 7 }], sendMessage: async () => ({ hasTotp: false }) }, webNavigation: {
    getAllFrames: async () => [{ frameId: 0, documentId: 'top', url: 'https://fixture.test', documentLifecycle: 'active' }],
  } };
  const broker = {
    beginWebTotp: async () => { began++; return { status: 'webTotpPending' }; },
    cancelWebTotp: () => { cancelled++; return { status: 'cancelled' }; },
  };
  const router = createRouter(browser, broker, {}, async () => ({}));
  const popup = { id: runtime.id, url: runtime.getURL('popup.html') };
  const msg = { action: 'popup', op: 'webTotpBegin', contextKey: 'popup' };
  assert.equal((await router.message(msg, { ...popup, tab: { id: 7 } })).status, 'cancelled');
  assert.equal(began, 0);
  assert.equal((await router.message(msg, popup)).status, 'webTotpPending');
  assert.equal(began, 1);
  await router.message({ ...msg, op: 'close' }, popup);
  assert.equal(cancelled, 0);
  await router.message({ ...msg, op: 'webTotpCancel' }, popup);
  assert.equal(cancelled, 1);
});

test('unfocused cross-origin TOTP child falls back to top but a focused child remains eligible', async () => {
  const runtime = { id: 'extension', getURL: name => `chrome-extension://extension/${name}` };
  for (const { focused, mixed } of [{ focused: false }, { focused: true }, { focused: false, mixed: true }]) {
    let selected;
    const frames = [
      { frameId: 0, documentId: 'top', url: 'https://fixture.test', documentLifecycle: 'active' },
      { frameId: 2, documentId: 'cross-child', url: 'https://child.fixture.test', documentLifecycle: 'active' },
      ...(mixed ? [{ frameId: 3, documentId: 'same-child', url: 'https://fixture.test/child', documentLifecycle: 'active' }] : []),
    ];
    const browser = {
      runtime, tabs: { query: async () => [{ id: 7 }],
        sendMessage: async (_, __, { documentId }) => ({ hasTotp: documentId !== 'top' }) },
      webNavigation: { getAllFrames: async () => frames },
    };
    const broker = { context: async () => ({ tabId: 7, documentId: 'cross-child' }),
      beginWebTotp: async target => { selected = target.documentId; return { status: 'webTotpPending' }; } };
    const router = createRouter(browser, broker, {}, async () => ({}));
    if (focused) await router.message({ action: 'focus' }, { id: runtime.id, tab: { id: 7 } });
    await router.scanTotp(7);
    assert.equal(selected, focused ? 'cross-child' : 'top');
  }
});

test('the real worker connects the QR command to a page without login fields', async t => {
  const original = globalThis.chrome;
  let command;
  let described = 0;
  const updates = [];
  const event = () => ({ addListener() {} });
  const top = { frameId: 0, documentId: 'top', url: 'https://fixture.test/security', documentLifecycle: 'active' };
  globalThis.chrome = {
    runtime: { id: 'fixture-worker', getURL: name => `chrome-extension://fixture-worker/${name}`,
      onMessage: event(), sendMessage: async message => updates.push(message) },
    storage: { local: { setAccessLevel: async () => {}, get: async () => ({}) } },
    tabs: { query: async () => [{ id: 7 }], get: async () => ({ id: 7, active: true, windowId: 3 }),
      sendMessage: async (_, message, options) => {
        if (message.op === 'describe') { described++; return { hasTotp: false }; }
        if (message.op === 'attest' && options?.documentId === top.documentId) {
          return { origin: new URL(top.url).origin, url: top.url, documentId: top.documentId, frameId: top.frameId };
        }
        return {};
      },
      onRemoved: event(), onReplaced: event() },
    webNavigation: { getAllFrames: async () => [top], getFrame: async () => top,
      onBeforeNavigate: event(), onCommitted: event(), onHistoryStateUpdated: event(), onReferenceFragmentUpdated: event() },
    commands: { onCommand: { addListener(listener) { command = listener; } } },
  };
  t.after(() => { globalThis.chrome = original; });
  await import(`../worker.mjs?worker-command-fixture`);
  command('scan-totp-qr', { id: 7 });
  const { setImmediate } = await import('node:timers/promises');
  await setImmediate();
  assert.equal(described, 1);
  assert.ok(updates.some(message => message.action === 'webTotpChanged'));
});

test('cancelling while the trusted frame lookup is pending aborts scan before broker begin', async () => {
  const runtime = { id: 'extension', getURL: name => `chrome-extension://extension/${name}` };
  let resolveFrames, entered, began = 0;
  const lookup = new Promise(resolve => { resolveFrames = resolve; });
  const selecting = new Promise(resolve => { entered = resolve; });
  const browser = {
    runtime, tabs: { query: async () => [{ id: 7 }], sendMessage: async () => ({ hasTotp: false }) },
    webNavigation: { getAllFrames: async () => { entered(); return lookup; } },
  };
  const broker = { beginWebTotp: async () => { began++; return { status: 'webTotpPending' }; }, cancelWebTotp: () => ({ status: 'cancelled' }) };
  const router = createRouter(browser, broker, {}, async () => ({}));
  const popup = { id: runtime.id, url: runtime.getURL('popup.html') };
  const message = { action: 'popup', op: 'webTotpBegin', contextKey: 'popup' };
  const pending = router.message(message, popup);
  await selecting;
  await router.message({ ...message, op: 'webTotpCancel' }, popup);
  resolveFrames([{ frameId: 0, documentId: 'top', url: 'https://fixture.test', documentLifecycle: 'active' }]);
  assert.equal((await pending).status, 'cancelled');
  assert.equal(began, 0);
});

test('a pending scan stays busy and an older cancelled attempt cannot delete its replacement', async () => {
  const runtime = { id: 'extension', getURL: name => `chrome-extension://extension/${name}` };
  const frames = [{ frameId: 0, documentId: 'top', url: 'https://fixture.test', documentLifecycle: 'active' }];
  const releases = [], entered = [];
  let lookups = 0, begins = 0;
  const selections = [0, 1].map(index => new Promise(resolve => { entered[index] = resolve; }));
  const waits = [0, 1].map(index => new Promise(resolve => { releases[index] = resolve; }));
  const browser = { runtime, tabs: { query: async () => [{ id: 7 }], sendMessage: async () => ({ hasTotp: false }) },
    webNavigation: { getAllFrames: async () => { const index = lookups++; entered[index](); return waits[index]; } } };
  const broker = { beginWebTotp: async () => { begins++; return { status: 'webTotpPending' }; }, cancelWebTotp: () => ({ status: 'cancelled' }) };
  const router = createRouter(browser, broker, {}, async () => ({}));
  const popup = { id: runtime.id, url: runtime.getURL('popup.html') };
  const message = { action: 'popup', op: 'webTotpBegin', contextKey: 'popup' };
  const first = router.message(message, popup);
  await selections[0];
  assert.deepEqual(await router.message(message, popup), { status: 'webTotpError', code: 'busy' });
  await router.message({ ...message, op: 'webTotpCancel' }, popup);
  const second = router.message(message, popup);
  await selections[1];
  releases[0](frames);
  assert.equal((await first).status, 'cancelled');
  assert.deepEqual(await router.message(message, popup), { status: 'webTotpError', code: 'busy' });
  releases[1](frames);
  assert.equal((await second).status, 'webTotpPending');
  assert.equal(lookups, 2);
  assert.equal(begins, 1);
});

test('popup close preserves pending selection but tab navigation aborts it', async () => {
  for (const operation of ['close', 'navigate']) {
    const runtime = { id: 'extension', getURL: name => `chrome-extension://extension/${name}` };
    let release, entered, begins = 0, cancels = 0;
    const lookup = new Promise(resolve => { release = resolve; });
    const selecting = new Promise(resolve => { entered = resolve; });
    const browser = { runtime, tabs: { query: async () => [{ id: 7 }], sendMessage: async () => ({ hasTotp: false }) },
      webNavigation: { getAllFrames: async () => { entered(); return lookup; } } };
    const broker = { beginWebTotp: async () => { begins++; return { status: 'webTotpPending' }; },
      cancelWebTotp: () => { cancels++; return { status: 'cancelled' }; }, navigate() {} };
    const router = createRouter(browser, broker, {}, async () => ({}));
    const popup = { id: runtime.id, url: runtime.getURL('popup.html') };
    const message = { action: 'popup', op: 'webTotpBegin', contextKey: 'popup' };
    const pending = router.message(message, popup);
    await selecting;
    if (operation === 'close') await router.message({ ...message, op: 'close' }, popup);
    else router.navigate(7, 0, 'https://other.fixture.test');
    release([{ frameId: 0, documentId: 'top', url: 'https://fixture.test', documentLifecycle: 'active' }]);
    assert.equal((await pending).status, operation === 'close' ? 'webTotpPending' : 'cancelled');
    assert.equal(begins, operation === 'close' ? 1 : 0);
    assert.equal(cancels, 0);
  }
});

test('identity returns Chrome sender origin, url, documentId and frameId for any tab frame', async () => {
  const runtime = { id: 'extension', getURL: name => `chrome-extension://extension/${name}` };
  const router = createRouter(
    { runtime, tabs: { query: async () => [] } },
    {},
    {},
    async () => ({}),
  );
  for (const frameId of [0, 2]) {
    const sender = {
      id: runtime.id,
      tab: { id: 7 },
      frameId,
      documentId: `doc-${frameId}`,
      origin: 'https://fixture.test',
      url: `https://fixture.test/frame-${frameId}`,
    };
    assert.deepEqual(await router.message({ action: 'identity' }, sender), {
      origin: sender.origin,
      url: sender.url,
      documentId: sender.documentId,
      frameId: sender.frameId,
    });
  }
  assert.deepEqual(
    await router.message({ action: 'identity' }, { id: runtime.id, url: runtime.getURL('popup.html') }),
    { status: 'cancelled' },
  );
});

test('popup open restores active web TOTP view and appearance without normal form discovery', async () => {
  const runtime = { id: 'extension', getURL: name => `chrome-extension://extension/${name}` };
  let queriedTabs = 0, listedFrames = 0, sentMessages = 0;
  const restoredKeys = [];
  const appearance = { colorStyle: 'violet', appearanceMode: 'dark', iconPack: 'solar', surfaceMaterial: 'standard' };
  const browser = {
    runtime,
    tabs: {
      query: async () => { queriedTabs++; return [{ id: 7 }]; },
      sendMessage: async () => { sentMessages++; return { supported: true }; },
    },
    webNavigation: {
      getAllFrames: async () => { listedFrames++; return []; },
    },
  };
  const broker = {
    activeWebTotpView(contextKey) {
      restoredKeys.push(contextKey);
      return { status: 'webTotpPending' };
    },
  };
  const router = createRouter(browser, broker, {}, async () => appearance);
  const popup = { id: runtime.id, url: runtime.getURL('popup.html') };
  const view = await router.message({ action: 'popup', op: 'open', contextKey: 'reopened-popup' }, popup);
  assert.deepEqual(view, { status: 'webTotpPending', appearance });
  assert.deepEqual(restoredKeys, ['reopened-popup']);
  assert.equal(queriedTabs, 0);
  assert.equal(listedFrames, 0);
  assert.equal(sentMessages, 0);
});

test('worker invalidate propagates preserveRequestId in popupChanged and uses tabs.query({}) for broadcast', async () => {
  const { createWorkerHandlers } = await import('../worker.mjs');
  const runtimeMessages = [], queriedArgs = [], tabMessages = [], invalidatedArgs = [];
  const fakeChrome = {
    runtime: { sendMessage: async m => runtimeMessages.push(m) },
    storage: { local: { setAccessLevel: async () => {}, get: async () => ({}) } },
    tabs: {
      query: async opts => { queriedArgs.push(opts); return [{ id: 7 }]; },
      sendMessage: async (tabId, msg) => { tabMessages.push({ tabId, msg }); },
    },
  };
  const fakeBroker = { invalidate: arg => invalidatedArgs.push(arg) };
  const { onEvent } = createWorkerHandlers(fakeChrome, fakeBroker);
  onEvent({ type: 'invalidate', preserveRequestId: 'keep-web-req' });
  await new Promise(resolve => setTimeout(resolve, 0));
  assert.deepEqual(invalidatedArgs, ['keep-web-req']);
  assert.deepEqual(queriedArgs, [{}]);
  assert.deepEqual(tabMessages, [{ tabId: 7, msg: { action: 'invalidate', preserveRequestId: 'keep-web-req' } }]);
  assert.deepEqual(runtimeMessages, [{
    action: 'popupChanged',
    view: { status: 'cancelled' },
    preserveRequestId: 'keep-web-req',
  }]);
  onEvent({ type: 'invalidate' });
  await new Promise(resolve => setTimeout(resolve, 0));
  assert.deepEqual(invalidatedArgs, ['keep-web-req', undefined]);
  assert.deepEqual(runtimeMessages.at(-1), { action: 'popupChanged', view: { status: 'cancelled' } });
});
