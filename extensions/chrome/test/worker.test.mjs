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
  assert.equal(calls.at(-1).msg.resetHost, false);
  await router.message({ ...message('retry'), pair: true }, popup);
  assert.equal(calls.at(-1).msg.pair, true);
  assert.equal(calls.at(-1).msg.resetHost, false);
  await router.message({ ...message('retry'), pair: true, resetHost: true }, popup);
  assert.equal(calls.at(-1).msg.command, 'retry');
  assert.equal(calls.at(-1).msg.opening, false);
  assert.equal(calls.at(-1).msg.pair, true);
  assert.equal(calls.at(-1).msg.resetHost, true);
  await router.message(message('retry'), popup);
  assert.equal(calls.at(-1).msg.pair, false);
  assert.equal(calls.at(-1).msg.resetHost, false);
  await router.message({ ...message('query'), pair: true, resetHost: true }, popup);
  assert.equal(calls.at(-1).msg.pair, false);
  assert.equal(calls.at(-1).msg.resetHost, false);
  await router.message({ ...message('retry'), pair: true, launch: true }, popup);
  assert.equal(calls.at(-1).msg.launch, true);
  await router.message({ ...message('query'), launch: true }, popup);
  assert.equal(calls.at(-1).msg.launch, false);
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

test('popup retry re-discovering a form preserves command retry and resetHost', async () => {
  let hasForm = false;
  const delivered = [];
  const runtime = { id: 'test', getURL: (s) => `chrome-extension://test/${s}` };
  const browser = {
    runtime,
    tabs: {
      query: async () => [{ id: 8 }],
      sendMessage: async (_id, msg) => {
        if (msg.op === 'describe') return { supported: hasForm, focused: hasForm };
        delivered.push(msg);
        return { status: 'pairing', pairingId: 'fresh-pair' };
      },
    },
    webNavigation: {
      getAllFrames: async () => [
        { frameId: 0, documentId: 'doc-1', documentLifecycle: 'active', url: 'https://fixture.test' },
      ],
    },
  };
  const channel = { connect: async () => ({ status: 'hostChanged' }) };
  const router = createRouter(browser, {}, channel, async () => ({}));
  const popup = { id: runtime.id, url: runtime.getURL('popup.html') };
  const openView = await router.message({ action: 'popup', op: 'open', contextKey: 'late-form' }, popup);
  assert.equal(openView.status, 'hostChanged');
  hasForm = true;
  const resetView = await router.message(
    { action: 'popup', op: 'retry', pair: true, resetHost: true, contextKey: 'late-form' },
    popup,
  );
  assert.equal(resetView.status, 'pairing');
  assert.equal(delivered.length, 1);
  assert.equal(delivered[0].command, 'retry');
  assert.equal(delivered[0].opening, true);
  assert.equal(delivered[0].pair, true);
  assert.equal(delivered[0].resetHost, true);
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
  assert.deepEqual(await router.message({ ...message, op: 'retry', pair: true, resetHost: true }, popup), view);
  assert.deepEqual(await router.message({ ...message, op: 'open', resetHost: true }, popup), view);
  await router.message({ ...message, op: 'retry', pair: true, launch: true }, popup);
  await router.message({ ...message, op: 'open', launch: true }, popup);
  await router.message({ ...message, op: 'cancelPairing', pairingId: view.pairingId }, popup);
  assert.deepEqual(calls, [
    { pair: true },
    { pair: false },
    { pair: true },
    { pair: true, resetHost: true },
    { pair: true },
    { pair: true, launch: true },
    { pair: true },
    { pairingId: waiting.pairingId },
  ]);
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
    'qr_dom.js',
    'content.js',
  ]);
  assert.deepEqual(manifest.content_scripts[1], {
    matches: ['http://*/*', 'https://*/*'],
    js: ['attest.js'],
    all_frames: false,
    run_at: 'document_start',
  });
  assert.equal(manifest.minimum_chrome_version, '111');
  assert.equal(manifest.content_scripts.length, 4);
  assert.deepEqual(manifest.content_scripts[2], {
    matches: ['https://*/*', 'http://localhost/*'],
    js: ['passkey_bridge.js'],
    all_frames: false,
    run_at: 'document_start',
  });
  assert.deepEqual(manifest.content_scripts[3], {
    matches: ['https://*/*', 'http://localhost/*'],
    js: ['passkey_page.js'],
    world: 'MAIN',
    all_frames: false,
    run_at: 'document_start',
  });
  assert.equal(manifest.permissions.includes('webAuthenticationProxy'), false);
  assert.equal(manifest.permissions.includes('scripting'), false);
  assert.ok(manifest.commands['scan-totp-qr']);
});

test('popup and scanning distinguish ordinary pages from protected browser pages', async () => {
  const runtime = { id: 'fixture', getURL: name => `chrome-extension://fixture/${name}` };
  for (const url of ['https://fixture.test/security', 'chrome://settings']) {
    const browser = {
      runtime,
      tabs: { query: async () => [{ id: 7 }], sendMessage: async () => ({ supported: false, hasTotp: false }) },
      webNavigation: { getAllFrames: async () => [{ frameId: 0, documentId: 'top', documentLifecycle: 'active', url }] },
    };
    const router = createRouter(browser, { beginWebTotp: async () => ({ status: 'webTotpPending' }) },
      { connect: async () => ({ status: 'ready' }) }, async () => ({}));
    const ordinary = url.startsWith('https:');
    const view = await router.message({ action: 'popup', contextKey: 'popup', op: 'open' },
      { id: runtime.id, url: runtime.getURL('popup.html') });
    assert.equal(view.status, 'unsupported');
    assert.equal(view.canWebTotp, ordinary);
    assert.equal(view.origin, ordinary ? 'https://fixture.test' : undefined);
    const scanned = await router.scanTotp(7);
    assert.equal(scanned.status, ordinary ? 'webTotpPending' : 'webTotpError');
    if (!ordinary) assert.equal(scanned.code, 'unsupported');
  }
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

test('worker tolerates Chrome before 140 where storage.local.setAccessLevel is unavailable', async () => {
  const { createWorkerHandlers } = await import('../worker.mjs');
  let getCalled = false;
  const handlers = createWorkerHandlers({
    storage: { local: { get: async key => { getCalled = key === 'appearance'; return {}; } } },
  }, {});
  assert.equal(await handlers.readAppearance(), undefined);
  assert.equal(getCalled, true);
});

test('pending shortcut feedback preserves save uncertainty and read-only causes', async t => {
  const fixture = await shortcutWorker(t, () => ({ status: 'webTotpPending' }));
  for (const code of ['readbackUncertain', 'readOnly']) {
    fixture.command('scan-totp-qr', { id: 7 });
    await settleShortcut();
    fixture.emit({ status: 'webTotpError', code });
    await settleShortcut();
    const message = fixture.toasts.at(-1).message;
    assert.ok(!message.title.includes('扫码'));
    assert.ok(!message.text.includes('二维码'));
    assert.ok(!message.text.includes('重试'));
    if (code === 'readbackUncertain') {
      assert.equal(message.title, '保存结果待确认');
      assert.ok(message.text.includes('无法确认保存结果'));
    } else {
      assert.ok(message.text.includes('只读'));
    }
  }
});

test('shortcut and popup preserve the same error-code meaning', async t => {
  await import('../ui_views.js');
  const fixture = await shortcutWorker(t, () => ({ status: 'webTotpPending' }));
  for (const code of ['readbackUncertain', 'readOnly', 'draftActive', 'saveBlocked', 'saveFailed', 'busy',
    'cancelled', 'denied', 'unsupported', 'timeout', 'unavailable', 'noQrFound', 'notOtpAuth',
    'unsupportedHotp', 'multipleQrCodes', 'invalidConfig', 'tooLarge', 'invalidImage', 'invalidUpload', 'unsupportedFormat']) {
    fixture.command('scan-totp-qr', { id: 7 });
    await settleShortcut();
    const view = { status: 'webTotpError', code };
    fixture.emit(view);
    await settleShortcut();
    const spec = KeevaUIViews.resolveWebTotpSpec(view, true);
    const message = fixture.toasts.at(-1).message;
    assert.equal(message.title, spec.title, code);
    assert.equal(message.text, spec.text || '', code);
  }
});

test('shortcut completion distinguishes save from webpage fill', async t => {
  const fixture = await shortcutWorker(t, () => ({ status: 'webTotpPending' }));
  for (const filled of [true, false]) {
    fixture.command('scan-totp-qr', { id: 7 });
    await settleShortcut();
    fixture.emit({ status: 'webTotpSaved', filled });
    await settleShortcut();
    const message = fixture.toasts.at(-1).message;
    assert.equal(message.title, filled ? '已保存并填入验证码' : '已保存到密码库');
    if (!filled) assert.ok(message.text.includes('条目详情'));
  }
});

let shortcutFixtureId = 0;
async function shortcutWorker(t, begin) {
  const { AutofillBroker } = await import('../broker.mjs');
  const originalChrome = globalThis.chrome;
  const originalBegin = AutofillBroker.prototype.beginWebTotp;
  const updates = [], toasts = [];
  let command, messageListener, broker, opened = 0;
  const event = () => ({ addListener() {} });
  const top = { frameId: 0, documentId: 'top', url: 'https://fixture.test/security', documentLifecycle: 'active' };
  AutofillBroker.prototype.beginWebTotp = async function(target, contextKey) {
    broker = this;
    return begin(this, target, contextKey);
  };
  globalThis.chrome = {
    action: { openPopup: async () => { opened++; throw Error('Popup unavailable'); } },
    runtime: { id: 'shortcut-fixture', getURL: name => `chrome-extension://shortcut-fixture/${name}`,
      onMessage: { addListener(listener) { messageListener = listener; } }, sendMessage: async view => updates.push(view) },
    storage: { local: { setAccessLevel: async () => {}, get: async () => ({}) } },
    tabs: { query: async () => [{ id: 7 }], onRemoved: event(), onReplaced: event(),
      sendMessage: async (tabId, message, options) => {
        if (message.action === 'toast') toasts.push({ tabId, message, options });
        return { hasTotp: false };
      } },
    webNavigation: { getAllFrames: async () => [top],
      onBeforeNavigate: event(), onCommitted: event(), onHistoryStateUpdated: event(), onReferenceFragmentUpdated: event() },
    commands: { onCommand: { addListener(listener) { command = listener; } } },
  };
  t.after(() => { globalThis.chrome = originalChrome; AutofillBroker.prototype.beginWebTotp = originalBegin; });
  await import(`../worker.mjs?shortcut-notification-${shortcutFixtureId++}`);
  return {
    command, updates, toasts,
    get opened() { return opened; },
    emit(view) { broker.onWebTotp(view); },
    popup(op) {
      return new Promise(resolve => messageListener(
        { action: 'popup', op, contextKey: 'popup-fixture' },
        { id: 'shortcut-fixture', url: 'chrome-extension://shortcut-fixture/popup.html' }, resolve,
      ));
    },
  };
}
const settleShortcut = () => new Promise(resolve => setImmediate(resolve));

for (const status of ['webTotpLocked', 'webTotpError', 'offline', 'unpaired', 'revoked', 'hostChanged', 'cancelled']) {
  test(`QR shortcut reports ${status} once to the original top frame`, async t => {
    const fixture = await shortcutWorker(t, broker => {
      broker.onWebTotp({ status: 'cancelled' });
      broker.onWebTotp({ status });
      return { status };
    });
    fixture.command('scan-totp-qr', { id: 7 });
    await settleShortcut();
    assert.equal(fixture.opened, 1);
    assert.equal(fixture.toasts.length, 1);
    assert.equal(fixture.toasts[0].tabId, 7);
    assert.deepEqual(fixture.toasts[0].options, { frameId: 0 });
    assert.deepEqual(Object.keys(fixture.toasts[0].message).sort(), ['action', 'text', 'title', 'tone']);
    assert.ok(fixture.toasts[0].message.title.length > 0);
    assert.ok(fixture.toasts[0].message.text.length > 0);
    assert.ok(['info', 'warning', 'error'].includes(fixture.toasts[0].message.tone));
    assert.ok(fixture.updates.some(message => message.action === 'webTotpChanged' && message.view.status === status));
  });
}

test('pending QR shortcut reports saved once, with no popup-only notifications afterward', async t => {
  const fixture = await shortcutWorker(t, broker => {
    broker.onWebTotp({ status: 'webTotpPending' });
    return { status: 'webTotpPending' };
  });
  fixture.command('scan-totp-qr', { id: 7 });
  await settleShortcut();
  assert.deepEqual(fixture.toasts, []);
  fixture.emit({ status: 'webTotpSaved', filled: true });
  fixture.emit({ status: 'webTotpSaved', filled: true });
  await settleShortcut();
  assert.equal(fixture.toasts.length, 1);
  assert.equal(fixture.toasts[0].message.tone, 'success');
  assert.equal(fixture.toasts[0].tabId, 7);
  assert.deepEqual(fixture.toasts[0].options, { frameId: 0 });
  await fixture.popup('webTotpBegin');
  fixture.emit({ status: 'webTotpError', code: 'unavailable' });
  await settleShortcut();
  assert.equal(fixture.toasts.length, 1);
  assert.equal(fixture.updates.at(-1).action, 'webTotpChanged');
  assert.equal(fixture.updates.at(-1).view.status, 'webTotpError');
});

test('pending shortcut internal cancellation retains its error but not later popup errors', async t => {
  const fixture = await shortcutWorker(t, () => ({ status: 'webTotpPending' }));
  fixture.command('scan-totp-qr', { id: 7 });
  await settleShortcut();
  fixture.emit({ status: 'cancelled' });
  fixture.emit({ status: 'webTotpError', code: 'unavailable' });
  await settleShortcut();
  assert.equal(fixture.toasts.length, 1);
  assert.equal(fixture.toasts[0].message.tone, 'error');
  fixture.command('scan-totp-qr', { id: 7 });
  await settleShortcut();
  fixture.emit({ status: 'cancelled' });
  await settleShortcut();
  await fixture.popup('webTotpBegin');
  fixture.emit({ status: 'webTotpError', code: 'unavailable' });
  await settleShortcut();
  assert.equal(fixture.toasts.length, 1);
});

test('a fast QR terminal event before begin resolves is not lost or duplicated', async t => {
  const fixture = await shortcutWorker(t, broker => {
    broker.onWebTotp({ status: 'webTotpPending' });
    broker.onWebTotp({ status: 'webTotpSaved', filled: false });
    return { status: 'webTotpPending' };
  });
  fixture.command('scan-totp-qr', { id: 7 });
  await settleShortcut();
  assert.equal(fixture.toasts.length, 1);
  assert.equal(fixture.toasts[0].message.tone, 'success');
});

test('invalid shortcut tabs and popup scans never receive shortcut toasts', async t => {
  const fixture = await shortcutWorker(t, broker => {
    broker.onWebTotp({ status: 'webTotpError', code: 'unavailable' });
    return { status: 'webTotpError', code: 'unavailable' };
  });
  for (const id of [undefined, -1, 1.5]) {
    fixture.command('scan-totp-qr', { id });
    await settleShortcut();
  }
  await fixture.popup('webTotpBegin');
  await settleShortcut();
  assert.deepEqual(fixture.toasts, []);
});

test('a repeated QR shortcut cannot replace the pending shortcut original tab', async t => {
  const fixture = await shortcutWorker(t, (broker, target) => {
    broker.webTotp = { context: { tabId: target.tabId } };
    broker.onWebTotp({ status: 'webTotpPending' });
    return { status: 'webTotpPending' };
  });
  fixture.command('scan-totp-qr', { id: 7 });
  await settleShortcut();
  fixture.command('scan-totp-qr', { id: 9 });
  await settleShortcut();
  assert.equal(fixture.toasts.length, 1);
  assert.equal(fixture.toasts[0].tabId, 9);
  assert.equal(fixture.toasts[0].message.tone, 'error');
  fixture.emit({ status: 'webTotpSaved', filled: false });
  await settleShortcut();
  assert.equal(fixture.toasts.length, 2);
  assert.equal(fixture.toasts[1].tabId, 7);
  assert.equal(fixture.toasts[1].message.tone, 'success');
});

for (const [status, title] of [
  ['appNotRunning', 'Keeva 未启动'], ['serviceDisabled', '浏览器填充未开启'], ['hostMissing', '未找到 Keeva'],
]) {
  test(`QR shortcut explains ${status} instead of generic offline`, async t => {
    const fixture = await shortcutWorker(t, () => ({status}));
    fixture.command('scan-totp-qr', {id: 7});
    await settleShortcut();
    assert.equal(fixture.toasts.length, 1);
    assert.equal(fixture.toasts[0].message.title, title);
  });
}

test('QR shortcut still scans when the popup API is absent', async t => {
  let began = 0;
  const fixture = await shortcutWorker(t, () => { began++; return { status: 'offline' }; });
  delete globalThis.chrome.action;
  fixture.command('scan-totp-qr', { id: 7 });
  await settleShortcut();
  assert.equal(began, 1);
  assert.equal(fixture.toasts.length, 1);
});

test('router probeQr validates tab sender, bounds and forwards luma bytes to probeTotpQr', async () => {
  const runtime = { id: 'extension', getURL: name => `chrome-extension://extension/${name}` };
  let probed = [];
  const router = createRouter(
    { runtime },
    {},
    {},
    async () => ({}),
    {
      probeTotpQr: async (luma, width, height) => {
        probed.push({ copy: luma.slice(), luma, width, height });
        return true;
      },
    },
  );
  const tabSender = { id: runtime.id, tab: { id: 7 } };
  const popupSender = { id: runtime.id, url: runtime.getURL('popup.html') };
  assert.deepEqual(
    await router.message({ action: 'probeQr', width: 16, height: 16, luma: Buffer.alloc(256, 9).toString('base64') }, popupSender),
    { status: 'cancelled' },
  );
  for (const bad of [
    { width: 15, height: 16, luma: Buffer.alloc(15 * 16).toString('base64') },
    { width: 321, height: 16, luma: Buffer.alloc(321 * 16).toString('base64') },
    { width: 16, height: 16, luma: Buffer.alloc(255).toString('base64') },
    { width: 16, height: 16, luma: 'not*base64' },
  ]) {
    assert.deepEqual(await router.message({ action: 'probeQr', ...bad }, tabSender), { isTotp: false });
  }
  assert.equal(probed.length, 0);

  const luma = Buffer.alloc(16 * 16, 42).toString('base64');
  assert.deepEqual(await router.message({ action: 'probeQr', width: 16, height: 16, luma }, tabSender), { isTotp: true });
  assert.equal(probed.length, 1);
  assert.equal(probed[0].width, 16);
  assert.equal(probed[0].height, 16);
  assert.equal(probed[0].copy[0], 42);
  assert.equal(probed[0].luma.every(b => b === 0), true);
});

test('router webTotpElement dispatches tab-only begin, unlock and cancel without exposing popup capture', async () => {
  const runtime = { id: 'extension', getURL: name => `chrome-extension://extension/${name}` };
  const calls = [];
  const broker = {
    beginWebTotpElement: async (sender, key, imageDataUrl) => {
      calls.push(['begin', sender.documentId, key, imageDataUrl]);
      return { status: 'webTotpPending' };
    },
    unlockWebTotp: async key => { calls.push(['unlock', key]); return { status: 'webTotpPending' }; },
    cancelWebTotp: key => { calls.push(['cancel', key]); return { status: 'cancelled' }; },
  };
  const router = createRouter({ runtime }, broker, {}, async () => ({}));
  const tabSender = { id: runtime.id, tab: { id: 7 }, documentId: 'doc-1' };
  assert.deepEqual(
    await router.message({ action: 'popup', op: 'webTotpBegin', contextKey: 'x' }, tabSender),
    { status: 'cancelled' },
  );
  assert.deepEqual(
    await router.message({ action: 'webTotpElement', op: 'begin', contextKey: 'inline-1', imageDataUrl: 'data:image/png;base64,AQID' }, tabSender),
    { status: 'webTotpPending' },
  );
  assert.deepEqual(
    await router.message({ action: 'webTotpElement', op: 'unlock', contextKey: 'inline-1' }, tabSender),
    { status: 'webTotpPending' },
  );
  assert.deepEqual(
    await router.message({ action: 'webTotpElement', op: 'cancel', contextKey: 'inline-1' }, tabSender),
    { status: 'cancelled' },
  );
  assert.deepEqual(calls, [
    ['begin', 'doc-1', 'inline-1', 'data:image/png;base64,AQID'],
    ['unlock', 'inline-1'],
    ['cancel', 'inline-1'],
  ]);
});

test('worker webTotpElement forwards inline status updates to originating document and toasts terminal outcomes', async () => {
  const { createWorkerHandlers } = await import('../worker.mjs');
  const sentToTab = [];
  let onWebTotpRef;
  const fakeChrome = {
    runtime: { sendMessage: async () => {} },
    storage: { local: { setAccessLevel: async () => {}, get: async () => ({}) } },
    tabs: {
      sendMessage: async (tabId, message, options) => {
        sentToTab.push({ tabId, message, options });
      },
    },
  };
  const fakeBroker = { onWebTotp: view => onWebTotpRef?.(view) };
  const handlers = createWorkerHandlers(fakeChrome, fakeBroker);
  onWebTotpRef = handlers.onWebTotp;

  const sender = { id: 'ext', tab: { id: 7 }, documentId: 'doc-1' };
  const fakeRouter = {
    async message(msg) {
      if (msg.op === 'begin') {
        handlers.onWebTotp({ status: 'webTotpLocked' });
        return { status: 'webTotpLocked' };
      }
      if (msg.op === 'unlock') {
        handlers.onWebTotp({ status: 'webTotpPending' });
        return { status: 'webTotpPending' };
      }
      return { status: 'cancelled' };
    },
  };

  assert.equal((await handlers.webTotpElement({ action: 'webTotpElement', op: 'begin', contextKey: 'inline-1' }, sender, fakeRouter)).status, 'webTotpLocked');
  await settleShortcut();
  assert.equal(sentToTab.filter(x => x.message.action === 'toast').length, 1);
  assert.equal(sentToTab.at(-1).message.action, 'toast');
  assert.deepEqual(sentToTab.at(-1).options, { frameId: 0 });

  assert.equal((await handlers.webTotpElement({ action: 'webTotpElement', op: 'unlock', contextKey: 'inline-1' }, sender, fakeRouter)).status, 'webTotpPending');
  handlers.onWebTotp({ status: 'webTotpSaved', filled: true });
  await settleShortcut();
  assert.ok(sentToTab.some(x => x.message.action === 'webTotpStatus' && x.message.view.status === 'webTotpSaved' && x.options.documentId === 'doc-1'));
  assert.equal(sentToTab.filter(x => x.message.action === 'toast').at(-1).message.tone, 'success');
});
