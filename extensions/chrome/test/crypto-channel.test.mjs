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

test('an explicit request waits for Keelune to authorize and acknowledge the connection', async () => {
  const {connection, saved, sent, states} = await startPairing();
  const waiting = states.at(-1);
  assert.deepEqual(payloadOf(sent.at(-1)), {type: 'pairRequest'});
  assert.match(waiting.pairingId, /^[A-Za-z0-9_-]{22}$/);
  assert.deepEqual(waiting, {status: 'pairing', pairingId: waiting.pairingId});
  assert.deepEqual(saved, []);
  assert.throws(() => connection.request({type: 'query', requestId: id}));
  await connection.receive(control({type: 'paired'}));
  assert.deepEqual(saved, [remote]);
  assert.deepEqual(payloadOf(sent.at(-1)), {type: 'pairAck'});
  assert.throws(() => connection.request({type: 'query', requestId: id}));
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


test('only the pending request identifier can cancel pairing', async () => {
  const {connection, saved, states} = await startPairing();
  assert.equal(connection.cancelPairing('stale'), false);
  assert.equal(connection.cancelPairing(states.at(-1).pairingId), true);
  await assert.rejects(connection.receive(control({type: 'paired'})));
  assert.deepEqual(saved, []);
});

test('a cancelled pin write cannot acknowledge a connection', async () => {
  let finishWrite;
  let signal;
  const {connection, sent, states} = setup({pin: null, pair: true, savePin: (_identity, _host, lifetime) => {
    signal = lifetime;
    return new Promise(resolve => { finishWrite = resolve; });
  }});
  await connection.receive(frame('handshake', Uint8Array.of(0, 0, 0, 15)));
  await connection.receive(control({type: 'auth', pinned: false}));
  const saving = connection.receive(control({type: 'paired'}));
  assert.equal(connection.cancelPairing(states.at(-1).pairingId), true);
  assert.equal(signal.aborted, true);
  finishWrite();
  await assert.rejects(saving);
  assert.deepEqual(payloadOf(sent.at(-1)), {type: 'pairRequest'});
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

test('ready before native approval fails closed', async () => {
  const {connection, saved} = await startPairing();
  await assert.rejects(connection.receive(control({type: 'ready'})));
  assert.deepEqual(saved, []);
  assert.throws(() => connection.request({type: 'query', requestId: id}));
});

test('a revoked peer needs a new explicit request to pair with the same host', async () => {
  for (const pair of [false, true]) {
    const {connection, sent, states} = setup({pair});
    await connection.receive(frame('handshake', Uint8Array.of(0, 0, 0, 15)));
    const auth = connection.receive(control({type: 'auth', pinned: false}));
    if (pair) {
      await auth;
      assert.deepEqual(payloadOf(sent.at(-1)), {type: 'pairRequest'});
      assert.equal(states.at(-1).status, 'pairing');
    } else {
      await assert.rejects(auth, /revoked/);
      assert.deepEqual(payloadOf(sent.at(-1)), {type: 'auth', pinned: true});
      assert.deepEqual(states, []);
    }
  }
});
