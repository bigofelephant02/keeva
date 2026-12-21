import test from 'node:test';
import assert from 'node:assert/strict';
import { AutofillBroker } from '../broker.mjs';

function fixture(options) {
  const top = { documentId: 'top-doc', url: 'https://login.fixture.test/', documentLifecycle: 'active' };
  const frame = { ...top, documentId: 'frame-doc' };
  const sender = {
    id: 'test-extension',
    tab: { id: 4 },
    frameId: 2,
    documentId: frame.documentId,
    origin: 'https://login.fixture.test',
    url: frame.url,
  };
  const sent = [],
    deliveries = [];
  const native = {
    state: { status: 'ready' },
    connect: async () => native.state,
    request: async (msg) => {
      sent.push(msg);
      if (msg.type === 'query')
        return {
          type: 'candidates',
          requestId: msg.requestId,
          items: [
            { entryToken: 'pick', title: 'Fixture', username: 'user', hasTotp: false, matchLevel: 'host' },
          ],
        };
      return {
        type: 'released',
        requestId: msg.requestId,
        fields: { password: 'fixture-pass' },
        relayRef: 'opaque-hint',
      };
    },
  };
  const browser = {
    runtime: { id: sender.id },
    webNavigation: { getFrame: async ({ frameId }) => (frameId === 0 ? top : frame) },
    tabs: {
      get: async () => ({ active: true }),
      sendMessage: async (tabId, msg, options) => {
        deliveries.push({ tabId, msg, options });
        if (msg.op === 'attest') return { origin: new URL(top.url).origin, documentId: top.documentId };
        return { valid: true };
      },
    },
  };
  const broker = new AutofillBroker(browser, native, options);
  const operation = (op, extra = {}) =>
    broker.handle(sender, { op, marker: 'form-one', fieldSet: 'password', intent: 'fill', ...extra });
  return { sender, top, frame, operation, native, sent, deliveries, broker };
}

test('explicit query launch reaches the native channel without changing release authorization', async () => {
  const f = fixture();
  const options = [];
  f.native.connect = async value => { options.push(value); return f.native.state; };
  assert.equal((await f.operation('query', {pair: true, launch: true})).status, 'ready');
  assert.equal((await f.operation('release', {entryToken: 'pick', launch: true})).status, 'filled');
  assert.deepEqual(options, [{pair: true, launch: true}, {pair: false}]);
});

test('query binds the actual tab and both Chrome documents, ignoring supplied origin', async () => {
  const f = fixture();
  const view = await f.operation('query', { topOrigin: 'https://other.fixture.test', context: { tabId: 9 } });
  assert.equal(view.status, 'ready');
  assert.deepEqual(f.sent[0].context, {
    tabId: 4,
    frameId: 2,
    topDocumentId: 'top-doc',
    documentId: 'frame-doc',
    frameOrigin: 'https://login.fixture.test',
    topOrigin: 'https://login.fixture.test',
  });
  assert.equal(
    f.deliveries.some((d) => d.msg.op === 'apply'),
    false,
  );
});

test('only a listed account can be released once into the exact document and fields', async () => {
  const f = fixture();
  await f.operation('query');
  assert.equal((await f.operation('release', { entryToken: 'forged' })).status, 'cancelled');
  assert.equal((await f.operation('release', { entryToken: 'pick' })).status, 'filled');
  const delivery = f.deliveries.find((d) => d.msg.op === 'apply');
  assert.deepEqual(delivery.options, { documentId: 'frame-doc' });
  assert.deepEqual(delivery.msg.fields, { password: 'fixture-pass' });
  assert.equal((await f.operation('release', { entryToken: 'pick' })).status, 'cancelled');
  await f.operation('query');
  assert.equal(f.sent.at(-1).relayRef, 'opaque-hint');
});

test('navigation and invalidation while the native response is pending discard secrets', async () => {
  for (const change of [
    (f) => {
      f.top.documentId = 'replacement';
    },
    (f) => {
      f.frame.documentId = 'replacement';
    },
    (f) => {
      f.broker.invalidate();
    },
  ]) {
    const f = fixture();
    await f.operation('query');
    f.native.request = async (msg) => {
      change(f);
      return { type: 'released', requestId: msg.requestId, fields: { password: 'synthetic' } };
    };
    assert.equal((await f.operation('release', { entryToken: 'pick' })).status, 'cancelled');
    assert.equal(
      f.deliveries.some((d) => d.msg.op === 'apply'),
      false,
    );
  }
});

test('an opaque or stale sender cannot query, and an over-broad response never reaches a page', async () => {
  const f = fixture();
  const real = f.sender.origin;
  f.sender.origin = 'null';
  assert.equal((await f.operation('query')).status, 'cancelled');
  assert.equal(f.sent.length, 0);
  f.sender.origin = real;
  await f.operation('query');
  f.native.request = async (msg) => ({
    type: 'released',
    requestId: msg.requestId,
    fields: { password: 'synthetic', totp: '012345' },
  });
  assert.equal((await f.operation('release', { entryToken: 'pick' })).status, 'cancelled');
  assert.equal(
    f.deliveries.some((d) => d.msg.op === 'apply'),
    false,
  );
});

test('cross-origin confirmation is bound to the selected entry, request and actual target', async () => {
  const f = fixture();
  f.top.url = 'https://top.other.test';
  await f.operation('query');
  f.native.request = async (msg) => {
    f.sent.push(msg);
    return msg.confirmationToken
      ? { type: 'released', requestId: msg.requestId, fields: { password: 'fixture' } }
      : {
          type: 'confirmOrigin',
          requestId: msg.requestId,
          confirmationToken: 'second-choice',
          ...msg.context,
        };
  };
  assert.equal(
    (await f.operation('release', { entryToken: 'pick', confirmationToken: 'forged' })).status,
    'cancelled',
  );
  const view = await f.operation('release', { entryToken: 'pick' });
  assert.equal(view.status, 'confirmation');
  assert.equal(view.targetOrigin, 'https://login.fixture.test');
  assert.equal(
    f.deliveries.some((d) => d.msg.op === 'apply'),
    false,
  );
  assert.equal(
    (await f.operation('release', { entryToken: 'pick', confirmationToken: 'second-choice' })).status,
    'filled',
  );
});

test('opaque top document cannot assert a normal top origin through its displayed URL', async () => {
  const f = fixture();
  const original = f.broker.browser.tabs.sendMessage;
  f.broker.browser.tabs.sendMessage = async (id, msg, options) =>
    msg.op === 'attest' ? { origin: 'null', documentId: f.top.documentId } : original(id, msg, options);
  assert.equal((await f.operation('query')).status, 'cancelled');
  assert.equal(f.sent.length, 0);
});

test('switching origin clears an iframe relay even when the new top origin equals the old frame', async () => {
  const f = fixture();
  f.top.url = 'https://outer.fixture.test';
  await f.operation('query');
  await f.operation('release', { entryToken: 'pick' });
  f.broker.navigate(4, 0, 'https://login.fixture.test');
  f.broker.navigate(4, 0, f.top.url);
  await f.operation('query');
  assert.equal(Object.hasOwn(f.sent.at(-1), 'relayRef'), false);
});

test('TOTP fill offers allow clipboard-only release without allowing the reverse', async () => {
  const f = fixture();
  f.native.request = async msg => {
    f.sent.push(msg);
    return msg.type === 'query'
      ? { type: 'candidates', requestId: msg.requestId, items: [{ entryToken: 'code-only', hasTotp: true }] }
      : { type: 'copied', requestId: msg.requestId };
  };
  const op = (name, intent, extra = {}) => f.operation(name, { fieldSet: 'totp', intent, ...extra });
  await op('query', 'fill');
  assert.equal((await op('release', 'copyTotp', { entryToken: 'code-only' })).status, 'copied');
  assert.equal(f.sent.at(-1).intent, 'copyTotp');
  assert.equal(f.deliveries.some(d => d.msg.op === 'apply'), false);
  await op('query', 'copyTotp');
  const count = f.sent.length;
  assert.equal((await op('release', 'fill', { entryToken: 'code-only' })).status, 'cancelled');
  assert.equal(f.sent.length, count);
});

test('a copy downgrade remains copy-only through cross-site confirmation', async () => {
  const f = fixture();
  f.native.request = async msg => {
    f.sent.push(msg);
    if (msg.type === 'query') return { type: 'candidates', requestId: msg.requestId, items: [{ entryToken: 'code', hasTotp: true }] };
    return msg.confirmationToken
      ? { type: 'copied', requestId: msg.requestId }
      : { type: 'confirmOrigin', requestId: msg.requestId, confirmationToken: 'confirm-copy', ...msg.context };
  };
  const op = (name, intent, extra = {}) => f.operation(name, { fieldSet: 'totp', intent, ...extra });
  await op('query', 'fill');
  const confirmed = await op('release', 'copyTotp', { entryToken: 'code' });
  assert.equal(confirmed.status, 'confirmation');
  assert.equal(confirmed.intent, 'copyTotp');
  assert.equal((await op('release', 'fill', { entryToken: 'code', confirmationToken: 'confirm-copy' })).status, 'cancelled');
  assert.equal((await op('release', 'copyTotp', { entryToken: 'code', confirmationToken: 'confirm-copy' })).status, 'copied');
  assert.equal(f.deliveries.some(d => d.msg.op === 'apply'), false);
});

test('copying a code sends no credential data to the page', async () => {
  const f = fixture();
  const op = (name, extra = {}) => f.operation(name, { fieldSet: 'totp', intent: 'copyTotp', ...extra });
  f.native.request = async (msg) =>
    msg.type === 'query'
      ? { type: 'candidates', requestId: msg.requestId, items: [{ entryToken: 'code-only', hasTotp: true }] }
      : { type: 'copied', requestId: msg.requestId };
  assert.equal((await op('query')).status, 'ready');
  assert.equal((await op('release', { entryToken: 'code-only' })).status, 'copied');
  assert.equal(
    f.deliveries.some((d) => d.msg.op === 'apply'),
    false,
  );
});

test('locked query resumes with candidates and a separate click releases the password', async () => {
  const f = fixture();
  const original = f.native.request;
  f.native.request = async (msg) =>
    msg.type === 'query' ? { type: 'locked', requestId: msg.requestId } : original({ ...msg, type: 'query' });
  assert.equal((await f.operation('query')).status, 'locked');
  assert.equal((await f.operation('release', { entryToken: 'pick' })).status, 'cancelled');
  assert.equal((await f.operation('unlock')).status, 'ready');
  assert.equal(
    f.deliveries.some((d) => d.msg.op === 'apply'),
    false,
  );
});

test('requesting another origin in the same tab forgets the previous account', async () => {
  const f = fixture();
  await f.operation('query');
  await f.operation('release', { entryToken: 'pick' });
  const original = f.frame.url;
  f.sender.url = f.frame.url = 'https://elsewhere.fixture.test';
  f.sender.origin = new URL(f.frame.url).origin;
  await f.operation('query');
  f.sender.url = f.frame.url = original;
  f.sender.origin = new URL(original).origin;
  await f.operation('query');
  assert.equal(Object.hasOwn(f.sent.at(-1), 'relayRef'), false);
});


test('the field trigger can authorize, while a normal query cannot open or cancel a prompt', async () => {
  const f = fixture();
  const calls = [];
  const waiting = { status: 'pairing', pairingId: 'fixture-request' };
  f.native.connect = async options => { calls.push(options); return waiting; };
  f.native.cancelPairing = async request => calls.push(request);
  assert.deepEqual(await f.operation('query'), { status: 'unpaired' });
  assert.deepEqual(await f.operation('query', { pair: true }), waiting);
  assert.deepEqual(await f.operation('query', { pair: true, resetHost: true }), waiting);
  assert.deepEqual(await f.operation('query', { resetHost: true }), { status: 'unpaired' });
  await f.operation('cancelPairing', { pairingId: waiting.pairingId });
  assert.deepEqual(calls, [
    { pair: false },
    { pair: true },
    { pair: true, resetHost: true },
    { pair: false },
    { pairingId: waiting.pairingId },
  ]);
  assert.deepEqual(f.sent, []);
});


test('a late field cancellation preserves the pending request and a completed approval', async () => {
  const f = fixture();
  const pairingId = 'fixture-current';
  const cancel = () => f.operation('cancelPairing', { pairingId });
  f.native.cancelPairing = async () => { throw Error('Connection request expired'); };
  f.native.state = { status: 'pairing', pairingId };
  assert.deepEqual(await cancel(), f.native.state);
  f.native.state = { status: 'ready' };
  assert.deepEqual(await cancel(), { status: 'paired' });
  f.native.state = { status: 'pairing', pairingId: 'another-request' };
  assert.deepEqual(await cancel(), { status: 'cancelled' });
});


test('search and fill timings expose only stage durations and operation state', async () => {
  const records = [];
  const f = fixture({ onTiming: record => records.push(record) });
  await f.operation('query', { search: 'private search' });
  await f.operation('release', { entryToken: 'pick' });
  assert.equal(records.length, 2);
  for (const [index, record] of records.entries()) {
    const { op, status, reconnected, ...durations } = record;
    assert.equal(op, index === 0 ? 'query' : 'release');
    assert.equal(status, index === 0 ? 'ready' : 'filled');
    assert.equal(reconnected, false);
    assert.deepEqual(Object.keys(durations).sort(), ['applyMs', 'connectMs', 'contextMs', 'nativeMs', 'totalMs', 'validateMs']);
    for (const [stage, duration] of Object.entries(durations)) {
      if (stage === 'applyMs' && index === 0) assert.equal(duration, null);
      else assert.ok(Number.isInteger(duration) && duration >= 0);
    }
  }
});

test('child iframe returns reloadRequired when active top document has no content script yet', async () => {
  const f = fixture();
  const original = f.broker.browser.tabs.sendMessage;
  f.broker.browser.tabs.sendMessage = async (id, msg, options) => {
    if (msg.op === 'attest') throw new Error('Could not establish connection. Receiving end does not exist.');
    return original(id, msg, options);
  };
  assert.deepEqual(await f.operation('query'), { status: 'reloadRequired' });
  assert.equal(f.sent.length, 0);
  // Follow-up release remains cancelled even if top document is uninjected.
  assert.deepEqual(await f.operation('release', { entryToken: 'pick' }), { status: 'cancelled' });
});

test('child iframe returns cancelled when top document navigates away during failed attestation', async () => {
  const f = fixture();
  let topChecks = 0;
  f.broker.browser.webNavigation.getFrame = async ({ frameId }) => {
    if (frameId !== 0) return f.frame;
    topChecks += 1;
    return topChecks === 1 ? f.top : { ...f.top, documentId: 'top-doc-navigated' };
  };
  const original = f.broker.browser.tabs.sendMessage;
  f.broker.browser.tabs.sendMessage = async (id, msg, options) => {
    if (msg.op === 'attest') throw new Error('Receiving end does not exist.');
    return original(id, msg, options);
  };
  assert.deepEqual(await f.operation('query'), { status: 'cancelled' });
  assert.equal(f.sent.length, 0);
});
