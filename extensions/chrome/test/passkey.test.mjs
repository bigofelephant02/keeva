import test from 'node:test';
import assert from 'node:assert/strict';
import { PasskeyBroker } from '../passkey_broker.mjs';
import { EncryptedConnection } from '../crypto/connection.mjs';
import { MAX_NOISE_PLAINTEXT_BYTES } from '../protocol.mjs';

const id = n => Buffer.alloc(16, n).toString('base64url');
const context = { tabId: 1, frameId: 0, documentId: 'doc', topDocumentId: 'doc',
  frameOrigin: 'https://example.com', topOrigin: 'https://example.com' };
const payload = n => ({ requestId: id(n), context, requestJson: '{"rpId":"example.com"}' });
const flush = () => new Promise(resolve => setImmediate(resolve));
function port(tabId = 1) {
  const callbacks = {};
  return { name: 'keeva-passkey', sender: { id: 'extension', tab: { id: tabId }, frameId: 0,
    documentId: 'doc', origin: 'https://example.com', url: 'https://example.com/login' },
    views: [], onMessage: { addListener(fn) { callbacks.message = fn; } },
    onDisconnect: { addListener(fn) { callbacks.disconnect = fn; } }, callbacks,
    postMessage(message) { this.views.push(message.view); } };
}
function fixture() {
  let serial = 0;
  const cancelled = [], queries = [], completions = [];
  const browser = { runtime: { id: 'extension' }, tabs: { get: async () => ({ active: true }) },
    webNavigation: { getFrame: async () => ({ url: 'https://example.com/login', documentId: 'doc', documentLifecycle: 'active' }) } };
  const channel = { connect: async () => ({ status: 'ready' }), cancel: async value => cancelled.push(value),
    passkeyAssertQuery: async value => { queries.push(value); return { type: 'passkeyCandidates', requestId: value.requestId,
      rpId: 'example.com', origin: 'https://example.com', items: [{ entryToken: 'entry', entryTitle: 'Synthetic', username: 'user' }] }; },
    passkeyCreateBegin: async value => ({ type: 'passkeyCreatePending', requestId: value.requestId }),
    passkeyAssertSign: async value => ({ type: 'passkeySigned', requestId: value.requestId, responseJson: '{}' }),
    passkeyUnlock: async value => channel.passkeyAssertQuery(value),
    awaitPasskey: value => new Promise(resolve => completions.push(reply => resolve({ requestId: value, ...reply }))) };
  const broker = new PasskeyBroker(browser, channel, { makeRequestId: () => id(++serial) });
  return { broker, browser, channel, cancelled, queries, completions };
}
function connection(capabilities = 63) {
  const sent = [], events = [];
  const instance = new EncryptedConnection({ noise: { write: bytes => bytes.slice() },
    identity: { privateKey: new Uint8Array(32) }, send: frame => sent.push(frame), onEvent: event => events.push(event) });
  instance.phase = 'ready'; instance.capabilities = capabilities;
  return { instance, sent, events };
}

test('port requests derive context from trusted Chrome sender and reject claimed fields', async () => {
  const f = fixture(), p = port();
  assert.equal(f.broker.attach(p), true);
  await f.broker.handle(p, { op: 'begin', kind: 'assert', requestJson: '{}' });
  assert.deepEqual(f.queries[0].context, context);
  assert.equal(p.views.at(-1).status, 'passkeyCandidates');
  await f.broker.handle(p, { op: 'sign', entryToken: 'entry', origin: 'https://attacker.invalid' });
  assert.equal(p.views.at(-1).code, 'invalidRequest');
  assert.equal(f.broker.flows.size, 0);
});

test('top frame, actual document and HTTPS or localhost origin are mandatory', async () => {
  for (const mutation of [{ frameId: 1 }, { origin: 'https://attacker.invalid' }, { documentId: 'stale' }]) {
    const f = fixture(), p = port(); Object.assign(p.sender, mutation);
    await f.broker.handle(p, { op: 'begin', kind: 'assert', requestJson: '{}' });
    assert.equal(f.queries.length, 0); assert.equal(p.views.at(-1).code, 'invalidOrigin');
  }
  const f = fixture(), p = port(); p.sender.id = 'foreign';
  assert.equal(f.broker.attach(p), false);
});

test('candidate signing requires an offered token on its owned port', async () => {
  const f = fixture(), p = port();
  await f.broker.handle(p, { op: 'begin', kind: 'assert', requestJson: '{}' });
  await f.broker.handle(p, { op: 'sign', entryToken: 'foreign-token' });
  assert.equal(p.views.at(-1).code, 'invalidToken');
  await f.broker.handle(p, { op: 'sign', entryToken: 'entry' });
  assert.equal(p.views.at(-1).status, 'passkeySigned');
  assert.equal(f.broker.flows.size, 0);
});

test('create retry errors do not terminate the desktop confirmation flow', async () => {
  const f = fixture(), p = port();
  await f.broker.handle(p, { op: 'begin', kind: 'create', requestJson: '{}' });
  for (const code of ['overwriteConfirmationRequired', 'invalidRequest', 'busy']) {
    f.completions.shift()({ type: 'error', code }); await flush();
    assert.deepEqual(p.views.at(-1), { status: 'passkeyCreatePending', code });
    assert.equal(f.broker.flows.size, 1);
  }
  f.completions.shift()({ type: 'passkeyCreated', responseJson: '{}' }); await flush();
  assert.equal(p.views.at(-1).status, 'passkeyCreated');
  assert.equal(f.broker.flows.size, 0);
});

test('ports isolate disconnect, preserved invalidation and navigation cancellation', async () => {
  const f = fixture(), first = port(1), second = port(2);
  f.broker.attach(first); f.broker.attach(second);
  await f.broker.handle(first, { op: 'begin', kind: 'assert', requestJson: '{}' });
  await f.broker.handle(second, { op: 'begin', kind: 'assert', requestJson: '{}' });
  const preserve = f.broker.flows.get(second).id;
  first.callbacks.disconnect();
  assert.equal(f.broker.flows.size, 1);
  f.broker.invalidate(preserve); assert.equal(f.broker.flows.size, 1);
  f.broker.navigate(99, 0); assert.equal(f.broker.flows.size, 1);
  f.broker.navigate(2, 0); assert.equal(f.broker.flows.size, 0);
  assert.equal(second.views.at(-1).code, 'cancelled');
});

test('terminal desktop failure and channel loss release only owned flows', async () => {
  const f = fixture(), p = port();
  await f.broker.handle(p, { op: 'begin', kind: 'create', requestJson: '{}' });
  f.completions.shift()({ type: 'error', code: 'cancelled' }); await flush();
  assert.equal(p.views.at(-1).code, 'cancelled'); assert.equal(f.broker.flows.size, 0);
  await f.broker.handle(p, { op: 'begin', kind: 'assert', requestJson: '{}' });
  f.broker.invalidate(); assert.equal(f.broker.flows.size, 0);
});

test('legacy capability31 declines passkeys without affecting ordinary transport', async () => {
  const f = connection(31);
  const reply = await f.instance.passkeyAssertQuery(payload(1));
  assert.equal(reply.code, 'unsupported'); assert.equal(f.sent.length, 0);
  f.instance.close();
});

test('persistent transport resumes locked requests without an unlock acknowledgement', async () => {
  const f = connection(), value = payload(2);
  const begin = f.instance.passkeyAssertQuery(value);
  f.instance.deliver({ requestId: value.requestId, type: 'locked' }); await begin;
  const unlock = f.instance.passkeyUnlock({ requestId: value.requestId, context });
  assert.equal(f.instance.pending.get(value.requestId).stage, 'unlock');
  f.instance.deliver({ type: 'passkeyCandidates', requestId: value.requestId, rpId: 'example.com', origin: context.frameOrigin, items: [] });
  assert.equal((await unlock).type, 'passkeyCandidates'); f.instance.close();
});

test('persistent create preserves its receipt and retries until the terminal response', async () => {
  const f = connection(), value = payload(3);
  const begin = f.instance.passkeyCreateBegin(value);
  f.instance.deliver({ type: 'passkeyCreatePending', requestId: value.requestId }); await begin;
  f.instance.deliverEvent({ type: 'invalidate', preserveRequestId: value.requestId });
  assert.equal(f.instance.pending.has(value.requestId), true);
  for (const code of ['overwriteConfirmationRequired', 'invalidRequest', 'busy']) {
    const waiting = f.instance.awaitPasskey(value.requestId);
    f.instance.deliver({ type: 'error', requestId: value.requestId, code });
    assert.equal((await waiting).code, code);
    assert.equal(f.instance.pending.get(value.requestId).stage, 'createPending');
  }
  f.instance.deliver({ type: 'passkeyCreated', requestId: value.requestId, responseJson: '{}' });
  assert.equal((await f.instance.awaitPasskey(value.requestId)).type, 'passkeyCreated');
  f.instance.close();
});

test('eight active ports are bounded and overflow cannot replace an existing owner', async () => {
  const f = fixture();
  for (let tab = 1; tab <= 8; tab++) await f.broker.handle(port(tab), { op: 'begin', kind: 'assert', requestJson: '{}' });
  const ninth = port(9);
  await f.broker.handle(ninth, { op: 'begin', kind: 'assert', requestJson: '{}' });
  assert.equal(ninth.views.at(-1).code, 'busy'); assert.equal(f.broker.flows.size, 8);
  f.broker.invalidate(); assert.equal(f.broker.flows.size, 0);
});

test('a changed document prevents terminal credential delivery', async () => {
  const f = fixture(), p = port();
  await f.broker.handle(p, { op: 'begin', kind: 'create', requestJson: '{}' });
  f.browser.webNavigation.getFrame = async () => ({ url: 'https://example.com/new', documentId: 'new-doc', documentLifecycle: 'active' });
  f.completions.shift()({ type: 'passkeyCreated', responseJson: '{}' }); await flush();
  assert.equal(p.views.at(-1).code, 'invalidOrigin');
  assert.equal(p.views.some(view => view.responseJson), false); assert.equal(f.broker.flows.size, 0);
});

test('passkey envelope cannot exceed the actual Noise plaintext budget', () => {
  const f = connection();
  assert.throws(() => f.instance.passkeyCreateBegin({ ...payload(4), requestJson: 'x'.repeat(MAX_NOISE_PLAINTEXT_BYTES) }));
  assert.equal(f.sent.length, 0); assert.equal(f.instance.pending.size, 0); f.instance.close();
});
