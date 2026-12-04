import assert from 'node:assert/strict';
import test from 'node:test';
import { EncryptedConnection } from '../crypto/connection.mjs';

// This peer exercises the port state machine. The WASM tests cover Noise itself.
const remote = new Uint8Array(32).fill(5);
const hash = new Uint8Array(32).fill(19);
const id = 'AgICAgICAgICAgICAgICAg';
const text = new TextEncoder();
const frame = (kind, bytes) => ({v: 1, kind, body: Buffer.from(bytes).toString('base64url')});
const control = message => frame('transport', text.encode(JSON.stringify(message)));

function setup({pin = remote, pair = false, savePin = async () => {}} = {}) {
  const sent = [], states = [], events = [];
  const connection = new EncryptedConnection({
    noise: {read: bytes => bytes, write: bytes => bytes, peer: () => remote, finish: () => ({remote, hash})},
    identity: {pin, privateKey: new Uint8Array(32)}, pair,
    send: packet => sent.push(packet), savePin,
    onState: state => states.push(state), onEvent: event => events.push(event),
  });
  connection.start();
  return {connection, sent, states, events};
}

test('a changed host pin terminates the handshake before the client reveals its identity', async () => {
  const {connection, sent} = setup({pin: new Uint8Array(32), pair: true});
  await assert.rejects(connection.receive(frame('handshake', Uint8Array.of(0, 0, 0, 15))));
  assert.equal(sent.length, 1);
  assert.throws(() => connection.request({type: 'query', requestId: id}));
});

async function pinnedConnection() {
  const endpoint = setup();
  await endpoint.connection.receive(frame('handshake', Uint8Array.of(0, 0, 0, 15)));
  await endpoint.connection.receive(control({type: 'auth', pinned: true}));
  await endpoint.connection.receive(control({type: 'ready'}));
  return endpoint;
}

test('invalidation rejects a pending request and ignores its late response', async () => {
  const {connection, events, states} = await pinnedConnection();
  assert.deepEqual(states.at(-1), {status: 'ready'});
  const pending = connection.request({type: 'query', requestId: id});
  await connection.receive(control({type: 'invalidate'}));
  await assert.rejects(pending);
  await connection.receive(control({type: 'candidates', requestId: id, items: []}));
  assert.deepEqual(events, [{type: 'invalidate'}]);
  connection.close();
});

const payloadOf = packet => JSON.parse(Buffer.from(packet.body, 'base64url').toString('utf8'));

async function startPairing() {
  const saved = [];
  const endpoint = setup({pin: null, pair: true, savePin: async (_identity, host) => saved.push(host)});
  await endpoint.connection.receive(frame('handshake', Uint8Array.of(0, 0, 0, 15)));
  assert.deepEqual(payloadOf(endpoint.sent.at(-1)), {type: 'auth', pinned: false});
  await endpoint.connection.receive(control({type: 'auth', pinned: false}));
  return {...endpoint, saved};
}

test('pairing derives the same six digits and requires both confirmations to save the pin', async () => {
  const {createHash} = await import('node:crypto');
  const {connection, saved, sent, states} = await startPairing();
  const nonce = Buffer.alloc(32, 41);
  const digest = createHash('sha256').update('Keelune/pair-commit/v1').update(Buffer.of(2)).update(hash).update(nonce).digest('base64url');
  const commit = payloadOf(sent.at(-1));
  assert.equal(commit.type, 'pairCommit');
  await connection.receive(control({type: 'pairCommit', digest}));
  const clientNonce = Buffer.from(payloadOf(sent.at(-1)).nonce, 'base64url');
  assert.equal(createHash('sha256').update('Keelune/pair-commit/v1').update(Buffer.of(1)).update(hash).update(clientNonce).digest('base64url'), commit.digest);
  await connection.receive(control({type: 'pairReveal', nonce: nonce.toString('base64url')}));
  const sas = createHash('sha256').update('Keelune/pair-sas/v1').update(hash).update(clientNonce).update(nonce).digest().readUInt32BE() % 1_000_000;
  const displayed = states.at(-1);
  assert.equal(displayed.status, 'pairing');
  assert.equal(displayed.code, String(sas).padStart(6, '0'));
  assert.match(displayed.pairingId, /^[A-Za-z0-9_-]{22}$/);
  assert.equal(saved.length, 0);
  assert.throws(() => connection.request({type: 'query', requestId: id}));
  await connection.receive(control({type: 'paired'}));
  assert.deepEqual(saved, []);
  await assert.rejects(connection.approve({...displayed, pairingId: 'stale'}));
  await assert.rejects(connection.approve({...displayed, code: 'invalid'}));
  assert.deepEqual(saved, []);
  await connection.approve(displayed);
  assert.deepEqual(saved, [remote]);
  assert.deepEqual(payloadOf(sent.at(-1)), {type: 'pairAck'});
  await connection.receive(control({type: 'ready'}));
  assert.deepEqual(states.at(-1), {status: 'ready'});
  connection.close();
});

test('denied trusted storage closes the channel before it opens a native port', async t => {
  const {NativeChannel} = await import('../crypto/channel.mjs');
  let opened = false;
  t.after(() => { delete globalThis.chrome; });
  globalThis.chrome = {
    runtime: {getURL: () => 'chrome-extension://ilbggiplepcnckedpafmnenhdgjobpab/', connectNative() { opened = true; }},
    storage: {local: {async setAccessLevel() { throw Error('access denied'); }}},
  };
  const channel = new NativeChannel({});
  assert.deepEqual(channel.state, {status: 'offline'});
  assert.deepEqual(await channel.connect({pair: true}), {status: 'unavailable'});
  await assert.rejects(channel.request({type: 'query', requestId: id}));
  assert.equal(opened, false);
});


test('cancelling the displayed comparison discards both confirmations', async () => {
  const {createHash} = await import('node:crypto');
  const {connection, saved, states} = await startPairing();
  const nonce = Buffer.alloc(32, 27);
  const digest = createHash('sha256').update('Keelune/pair-commit/v1').update(Buffer.of(2)).update(hash).update(nonce).digest('base64url');
  await connection.receive(control({type: 'pairCommit', digest}));
  await connection.receive(control({type: 'pairReveal', nonce: nonce.toString('base64url')}));
  const displayed = states.at(-1);
  await connection.approve(displayed);
  assert.equal(connection.cancelPairing('stale'), false);
  assert.equal(connection.cancelPairing(displayed.pairingId), true);
  await assert.rejects(connection.receive(control({type: 'paired'})));
  assert.deepEqual(saved, []);
});

test('a different Chrome extension ID cannot use the packaged Noise prologue', async t => {
  const {NativeChannel} = await import('../crypto/channel.mjs');
  let usedStorage = false;
  t.after(() => { delete globalThis.chrome; });
  globalThis.chrome = {
    runtime: {getURL: () => 'chrome-extension://bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb/'},
    storage: {local: {setAccessLevel() { usedStorage = true; }}},
  };
  assert.deepEqual(await new NativeChannel().connect({pair: true}), {status: 'unavailable'});
  assert.equal(usedStorage, false);
});

test('concurrent queries receive their own replies with interleaved appearance updates', async () => {
  const {connection, events} = await pinnedConnection();
  const other = Buffer.alloc(16, 3).toString('base64url');
  const query = requestId => ({type: 'query', requestId});
  const first = connection.request(query(id));
  assert.throws(() => connection.request(query(id)));
  const second = connection.request(query(other));
  await connection.receive(control({type: 'appearance', appearanceMode: 'light'}));
  await connection.receive(control({type: 'locked', requestId: other}));
  await connection.receive(control({type: 'candidates', requestId: id, items: []}));
  assert.equal((await first).type, 'candidates');
  assert.equal((await second).type, 'locked');
  assert.deepEqual(events, [{type: 'appearance', appearanceMode: 'light'}]);
  connection.close();
});

test('malformed authenticated input closes the connection and discards its outstanding requests', async () => {
  for (const packet of [
    frame('transport', Uint8Array.of(0xff)),
    {v: 1, kind: 'transport', body: 'Q'.repeat(87381)},
    {v: 1, kind: 'transport', body: 'YQ=='},
    control({type: 'error', code: 'badFrame'}),
  ]) {
    const {connection} = await pinnedConnection();
    const pending = connection.request({type: 'query', requestId: id});
    await Promise.all([assert.rejects(connection.receive(packet)), assert.rejects(pending)]);
    assert.throws(() => connection.request({type: 'query', requestId: id}));
  }
});

test('a substituted nonce never produces a code or a host pin', async () => {
  const {connection, states, saved} = await startPairing();
  const fake = Buffer.alloc(32, 17).toString('base64url');
  await connection.receive(control({type: 'pairCommit', digest: fake}));
  await assert.rejects(connection.receive(control({type: 'pairReveal', nonce: fake})));
  assert.deepEqual(states, []);
  assert.deepEqual(saved, []);
});
