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

async function pinnedConnection(capabilities = 15) {
  const endpoint = setup();
  await endpoint.connection.receive(frame('handshake', Uint8Array.of(0, 0, 0, capabilities)));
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

const beginCapture = (requestId = id, totalBytes = 4) => ({
  requestId, context: {tabId: 7, frameId: 0, documentId: 'synthetic-document', frameOrigin: 'https://example.test'},
  pageUrl: 'https://example.test/login', totalBytes,
  chunkCount: Math.ceil(totalBytes / 32768), mime: 'image/png',
});

test('web TOTP keeps its final response when it arrives before the caller waits', async () => {
  const {connection, sent} = await pinnedConnection(31);
  try {
    assert.deepEqual(Array.from(Buffer.from(sent[0].body, 'base64url')), [0, 0, 0, 31]);
    const begin = connection.webTotpBegin(beginCapture());
    await connection.receive(control({type: 'webTotpAck', requestId: id, nextIndex: 0}));
    assert.equal((await begin).nextIndex, 0);
    const chunk = connection.webTotpChunk({requestId: id, index: 0, data: 'iVBORw'});
    await connection.receive(control({type: 'webTotpPending', requestId: id}));
    assert.equal((await chunk).type, 'webTotpPending');
    await connection.receive(control({type: 'webTotpReleased', requestId: id, fields: {totp: '123456'}}));
    assert.deepEqual(await connection.awaitWebTotp(id), {type: 'webTotpReleased', requestId: id, fields: {totp: '123456'}});
    connection.webTotpFillResult({requestId: id, filled: true});
    assert.deepEqual(payloadOf(sent.at(-1)), {type: 'webTotpFillResult', requestId: id, filled: true});
    assert.throws(() => connection.awaitWebTotp(id), /expired/);
  } finally { connection.close(); }
});

test('locked web TOTP preserves only its active request and resumes chunk zero after unlock', async () => {
  const {connection, events, sent} = await pinnedConnection(31);
  const other = Buffer.alloc(16, 9).toString('base64url');
  try {
    const begin = connection.webTotpBegin(beginCapture());
    await connection.receive(control({type: 'locked', requestId: id}));
    assert.equal((await begin).type, 'locked');
    const ordinary = connection.request({type: 'query', requestId: other});
    const ordinaryCancelled = assert.rejects(ordinary, /Cancelled/);
    await connection.receive(control({type: 'invalidate', preserveRequestId: id}));
    await ordinaryCancelled;
    assert.deepEqual(events.at(-1), {type: 'invalidate', preserveRequestId: id});
    const unlock = connection.webTotpUnlock({requestId: id, context: beginCapture().context});
    assert.deepEqual(payloadOf(sent.at(-1)), {type: 'unlock', requestId: id, context: beginCapture().context});
    await connection.receive(control({type: 'webTotpReady', requestId: id}));
    assert.equal((await unlock).type, 'webTotpReady');
    const chunk = connection.webTotpChunk({requestId: id, index: 0, data: 'iVBORw'});
    await connection.receive(control({type: 'webTotpPending', requestId: id}));
    assert.equal((await chunk).type, 'webTotpPending');
    const final = connection.awaitWebTotp(id);
    const cancelled = assert.rejects(final, /Cancelled/);
    connection.cancel(id);
    await cancelled;
    await connection.receive(control({type: 'webTotpReleased', requestId: id, fields: {totp: '123456'}}));
    assert.throws(() => connection.awaitWebTotp(id), /expired/);
  } finally { connection.close(); }
});

test('an ordinary or invalid preservation token becomes a plain invalidation', async () => {
  for (const preserveRequestId of [id, 'bad', `${id}=`, Buffer.alloc(16, 8).toString('base64url')]) {
    const {connection, events} = await pinnedConnection(31);
    const pending = connection.request({type: 'query', requestId: id});
    const cancelled = assert.rejects(pending, /Cancelled/);
    await connection.receive(control({type: 'invalidate', preserveRequestId}));
    await cancelled;
    assert.deepEqual(events, [{type: 'invalidate'}]);
    connection.close();
  }
});

test('a legacy host refuses capture and cannot preserve requests', async () => {
  const {connection, sent, events} = await pinnedConnection(15);
  assert.deepEqual(await connection.webTotpBegin(beginCapture()), {type: 'error', requestId: id, code: 'unsupported'});
  assert.equal(payloadOf(sent.at(-1)).type, 'auth');
  const ordinary = connection.request({type: 'query', requestId: id});
  const cancelled = assert.rejects(ordinary, /Cancelled/);
  await connection.receive(control({type: 'invalidate', preserveRequestId: id}));
  await cancelled;
  assert.deepEqual(events, [{type: 'invalidate'}]);
  connection.close();
});

test('capture chunks enforce strict IDs, base64url, byte budgets and stop-and-wait', async () => {
  const {connection, sent} = await pinnedConnection(31);
  try {
    for (const payload of [
      {...beginCapture(), requestId: `${id}=`}, {...beginCapture(), requestId: 'abc'},
      beginCapture(id, 2097153), {...beginCapture(), chunkCount: 65},
    ]) assert.throws(() => connection.webTotpBegin(payload));
    const begin = connection.webTotpBegin(beginCapture(id, 32769));
    await connection.receive(control({type: 'webTotpAck', requestId: id, nextIndex: 0}));
    await begin;
    for (const payload of [
      {requestId: id, index: 1, data: 'AA'}, {requestId: id, index: 0, data: 'AA=='},
      {requestId: id, index: 0, data: 'AB'}, {requestId: id, index: 0, data: Buffer.alloc(32769).toString('base64url')},
    ]) assert.throws(() => connection.webTotpChunk(payload));
    const first = connection.webTotpChunk({requestId: id, index: 0, data: Buffer.alloc(32768).toString('base64url')});
    assert.throws(() => connection.webTotpChunk({requestId: id, index: 0, data: Buffer.alloc(32768).toString('base64url')}));
    assert.ok(Buffer.from(sent.at(-1).body, 'base64url').length <= 65519);
    await connection.receive(control({type: 'webTotpAck', requestId: id, nextIndex: 1}));
    assert.equal((await first).nextIndex, 1);
    const last = connection.webTotpChunk({requestId: id, index: 1, data: 'AA'});
    await connection.receive(control({type: 'webTotpPending', requestId: id}));
    await last;
    const final = connection.awaitWebTotp(id);
    await connection.receive(control({type: 'error', requestId: id, code: 'invalidUpload'}));
    assert.equal((await final).code, 'invalidUpload');
  } finally { connection.close(); }
});

test('plain invalidation cancels a capture step immediately and ignores late ACKs', async () => {
  const {connection, events} = await pinnedConnection(31);
  const begin = connection.webTotpBegin(beginCapture());
  const cancelled = assert.rejects(begin, /Cancelled/);
  await connection.receive(control({type: 'invalidate'}));
  await cancelled;
  await connection.receive(control({type: 'webTotpAck', requestId: id, nextIndex: 0}));
  assert.deepEqual(events, [{type: 'invalidate'}]);
  assert.throws(() => connection.awaitWebTotp(id), /expired/);
  connection.close();
});

test('the capture protocol accepts JPEG and variable-sized chunks within declared totals', async () => {
  const {connection} = await pinnedConnection(31);
  try {
    const begin = connection.webTotpBegin({...beginCapture(), mime: 'image/jpeg', chunkCount: 2});
    await connection.receive(control({type: 'webTotpAck', requestId: id, nextIndex: 0}));
    await begin;
    const first = connection.webTotpChunk({requestId: id, index: 0, data: 'AQI'});
    await connection.receive(control({type: 'webTotpAck', requestId: id, nextIndex: 1}));
    await first;
    const last = connection.webTotpChunk({requestId: id, index: 1, data: 'AwQ'});
    await connection.receive(control({type: 'webTotpPending', requestId: id}));
    assert.equal((await last).type, 'webTotpPending');
  } finally { connection.close(); }
});

test('capture metadata rejects non-HTTP URLs, origin mismatch, controls and overlong URLs', async () => {
  for (const pageUrl of [
    'file:///synthetic.png', 'https://other.test/login', 'https://example.test/\nlogin',
    'https://example.test/\u0085login', `https://example.test/${'a'.repeat(2048)}`,
  ]) {
    const {connection} = await pinnedConnection(31);
    try {
      assert.throws(() => {
        const promise = connection.webTotpBegin({...beginCapture(),
          context: {...beginCapture().context, frameOrigin: 'https://example.test'}, pageUrl});
        promise.catch(() => {});
      }, /Invalid native channel message/);
    } finally { connection.close(); }
  }
});

test('a late capture error cannot replace a completed saved TOTP response', async () => {
  const {connection} = await pinnedConnection(31);
  try {
    const begin = connection.webTotpBegin(beginCapture());
    await connection.receive(control({type: 'webTotpAck', requestId: id, nextIndex: 0}));
    await begin;
    const chunk = connection.webTotpChunk({requestId: id, index: 0, data: 'iVBORw'});
    await connection.receive(control({type: 'webTotpPending', requestId: id}));
    await chunk;
    const saved = {type: 'webTotpReleased', requestId: id, fields: {totp: '123456'}};
    await connection.receive(control(saved));
    await connection.receive(control({type: 'error', requestId: id, code: 'invalidUpload'}));
    assert.deepEqual(await connection.awaitWebTotp(id), saved);
    connection.webTotpFillResult({requestId: id, filled: false});
  } finally { connection.close(); }
});

test('a terminal capture response remains available after the response deadline until fill result', async t => {
  t.mock.timers.enable({apis: ['setTimeout']});
  const {connection} = await pinnedConnection(31);
  try {
    const begin = connection.webTotpBegin(beginCapture());
    await connection.receive(control({type: 'webTotpAck', requestId: id, nextIndex: 0}));
    await begin;
    const chunk = connection.webTotpChunk({requestId: id, index: 0, data: 'iVBORw'});
    await connection.receive(control({type: 'webTotpPending', requestId: id}));
    await chunk;
    await connection.receive(control({type: 'webTotpReleased', requestId: id, fields: {totp: '123456'}}));
    t.mock.timers.tick(90001);
    assert.equal((await connection.awaitWebTotp(id)).type, 'webTotpReleased');
    connection.webTotpFillResult({requestId: id, filled: false});
    assert.throws(() => connection.awaitWebTotp(id), /expired/);
  } finally { connection.close(); }
});
