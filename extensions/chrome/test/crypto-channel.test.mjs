import assert from 'node:assert/strict';
import test from 'node:test';
import { EncryptedConnection } from '../crypto/connection.mjs';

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
  await assert.rejects(connection.receive(frame('handshake', Uint8Array.of(0, 0, 0, 15))), /hostChanged/);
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

test('an explicit request waits for Keeva to authorize and acknowledge the connection', async () => {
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

test('missing trusted storage API still initializes identity and starts pairing on Chrome 138', async t => {
  const {NativeChannel} = await createNoiseChannelHarness(t);
  delete globalThis.chrome.storage.local.setAccessLevel;
  const channel = new NativeChannel();
  const state = await channel.connect({pair: true});
  assert.equal(state.status, 'pairing');
  assert.match(state.pairingId, /^[A-Za-z0-9_-]{22}$/);
  channel.cancelPairing({pairingId: state.pairingId});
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
    assert.deepEqual(Array.from(Buffer.from(sent[0].body, 'base64url')), [0, 0, 0, 63]);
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

test('NativeChannel enforces 15s connect timeout and 90s enrollment timeout', async t => {
  t.mock.timers.enable({apis: ['setTimeout']});
  const {NativeChannel} = await import('../crypto/channel.mjs');
  const origChrome = globalThis.chrome;
  const origIndexedDB = globalThis.indexedDB;
  t.after(() => {
    if (origChrome === undefined) delete globalThis.chrome;
    else globalThis.chrome = origChrome;
    if (origIndexedDB === undefined) delete globalThis.indexedDB;
    else globalThis.indexedDB = origIndexedDB;
  });

  let onMessage;
  globalThis.chrome = {
    runtime: {
      id: 'ilbggiplepcnckedpafmnenhdgjobpab',
      getURL: () => 'chrome-extension://ilbggiplepcnckedpafmnenhdgjobpab/',
      connectNative: () => ({
        postMessage() {},
        disconnect() {},
        onDisconnect: {addListener() {}},
        onMessage: {addListener(fn) { onMessage = fn; }},
      }),
    },
    storage: {local: {async setAccessLevel() {}}},
  };
  const stallingChannel = new NativeChannel();
  const stalledConnect = stallingChannel.connect({pair: true});
  t.mock.timers.tick(14999);
  let settled = false;
  void stalledConnect.then(() => { settled = true; });
  await Promise.resolve();
  assert.equal(settled, false);
  t.mock.timers.tick(1);
  assert.deepEqual(await stalledConnect, {status: 'unavailable'});
  assert.equal(onMessage, undefined);
});

async function createNoiseChannelHarness(t, {knownPeer = false} = {}) {
  const nodeCrypto = await import('node:crypto');
  const {NativeChannel} = await import('../crypto/channel.mjs');
  const {readFile} = await import('node:fs/promises');
  const wasmBytes = await readFile(new URL('../crypto/noise.wasm', import.meta.url));
  const origChrome = globalThis.chrome;
  const origIndexedDB = globalThis.indexedDB;
  const origLocation = globalThis.location;
  t.after(() => {
    if (origChrome === undefined) delete globalThis.chrome;
    else globalThis.chrome = origChrome;
    if (origIndexedDB === undefined) delete globalThis.indexedDB;
    else globalThis.indexedDB = origIndexedDB;
    if (origLocation === undefined) delete globalThis.location;
    else globalThis.location = origLocation;
  });
  t.mock.method(globalThis, 'fetch', async () => new Response(wasmBytes, {
    headers: {'Content-Type': 'application/wasm'},
  }));

  const sha256 = data => nodeCrypto.createHash('sha256').update(data).digest();
  const hmacSha256 = (key, data) => nodeCrypto.createHmac('sha256', key).update(data).digest();
  const hkdf2 = (ck, ikm) => {
    const temp = hmacSha256(ck, ikm);
    const out1 = hmacSha256(temp, Buffer.from([1]));
    const out2 = hmacSha256(temp, Buffer.concat([out1, Buffer.from([2])]));
    return [out1, out2];
  };
  const aead = (encrypt, key, nonceNum, ad, data) => {
    const iv = Buffer.alloc(12);
    iv.writeUInt32BE(nonceNum, 8);
    if (encrypt) {
      const cipher = nodeCrypto.createCipheriv('aes-256-gcm', key, iv);
      cipher.setAAD(ad);
      return Buffer.concat([cipher.update(data), cipher.final(), cipher.getAuthTag()]);
    }
    const decipher = nodeCrypto.createDecipheriv('aes-256-gcm', key, iv);
    decipher.setAAD(ad);
    decipher.setAuthTag(data.subarray(-16));
    return Buffer.concat([decipher.update(data.subarray(0, -16)), decipher.final()]);
  };
  const rawX25519 = keyObj => keyObj.export({type: 'spki', format: 'der'}).subarray(-32);
  const pubKeyObj = raw => nodeCrypto.createPublicKey({
    key: Buffer.concat([Buffer.from('302a300506032b656e032100', 'hex'), raw]),
    format: 'der',
    type: 'spki',
  });
  const dh = (priv, pubRaw) => nodeCrypto.diffieHellman({privateKey: priv, publicKey: pubKeyObj(pubRaw)});

  const origin = 'chrome-extension://ilbggiplepcnckedpafmnenhdgjobpab';
  const hostStatic = nodeCrypto.generateKeyPairSync('x25519');
  const seenClientPublicKeys = [];
  let storedRecord;
  let dbExists = false;
  Object.defineProperty(globalThis, 'location', {
    configurable: true,
    value: {protocol: 'chrome-extension:', origin},
  });
  globalThis.indexedDB = {
    open() {
      const req = {};
      queueMicrotask(() => {
        const db = {
          close() {},
          createObjectStore() { return {put(val) { storedRecord = val; }}; },
          transaction() {
            const tx = {
              objectStore() {
                return {
                  get() {
                    const getReq = {};
                    queueMicrotask(() => {
                      getReq.result = storedRecord;
                      getReq.onsuccess?.();
                      tx.oncomplete?.();
                    });
                    return getReq;
                  },
                  put(val) { storedRecord = val; },
                };
              },
            };
            return tx;
          },
        };
        req.result = db;
        if (!dbExists) {
          req.transaction = {abort() { req.error = new Error('Upgrade aborted'); }};
          req.onupgradeneeded?.({oldVersion: 0});
          if (req.error) return req.onerror?.();
          dbExists = true;
        }
        req.onsuccess?.();
      });
      return req;
    },
  };
  globalThis.chrome = {
    runtime: {
      id: 'ilbggiplepcnckedpafmnenhdgjobpab',
      getURL: () => `${origin}/`,
      connectNative: () => {
        const hostEphemeral = nodeCrypto.generateKeyPairSync('x25519');
        const protocolName = Buffer.from('Noise_XX_25519_AESGCM_SHA256');
        let ck = Buffer.alloc(32);
        protocolName.copy(ck);
        let h = sha256(Buffer.concat([ck, Buffer.from(`Keeva/Chrome/v1\n${origin}/`)]));
        let step = 0;
        let k;
        let clientSendKey;
        let hostSendKey;
        let onMessage;
        return {
          postMessage(pkt) {
            const msg = Buffer.from(pkt.body, 'base64url');
            if (step === 0) {
              step = 1;
              const eClient = msg.subarray(0, 32);
              const payload = msg.subarray(32);
              h = sha256(Buffer.concat([h, eClient]));
              h = sha256(Buffer.concat([h, payload]));
              const eHost = rawX25519(hostEphemeral.publicKey);
              h = sha256(Buffer.concat([h, eHost]));
              [ck, k] = hkdf2(ck, dh(hostEphemeral.privateKey, eClient));
              const encS = aead(true, k, 0, h, rawX25519(hostStatic.publicKey));
              h = sha256(Buffer.concat([h, encS]));
              [ck, k] = hkdf2(ck, dh(hostStatic.privateKey, eClient));
              const encCap = aead(true, k, 0, h, Buffer.from([0, 0, 0, 31]));
              h = sha256(Buffer.concat([h, encCap]));
              queueMicrotask(() => onMessage(frame('handshake', Buffer.concat([eHost, encS, encCap]))));
            } else if (step === 1) {
              step = 2;
              const sClient = aead(false, k, 1, h, msg.subarray(0, 48));
              seenClientPublicKeys.push(Buffer.from(sClient));
              h = sha256(Buffer.concat([h, msg.subarray(0, 48)]));
              [ck, k] = hkdf2(ck, dh(hostEphemeral.privateKey, sClient));
              aead(false, k, 0, h, msg.subarray(48));
              h = sha256(Buffer.concat([h, msg.subarray(48)]));
              [clientSendKey, hostSendKey] = hkdf2(ck, Buffer.alloc(0));
            } else if (step === 2) {
              step = 3;
              const req = JSON.parse(aead(false, clientSendKey, 0, Buffer.alloc(0), msg).toString('utf8'));
              assert.deepEqual(req, {type: 'auth', pinned: knownPeer});
              const reply = aead(true, hostSendKey, 0, Buffer.alloc(0),
                Buffer.from(JSON.stringify({type: 'auth', pinned: knownPeer})));
              queueMicrotask(() => {
                onMessage(frame('transport', reply));
                if (knownPeer) {
                  const ready = aead(true, hostSendKey, 1, Buffer.alloc(0), Buffer.from('{"type":"ready"}'));
                  onMessage(frame('transport', ready));
                }
              });
            }
          },
          disconnect() {},
          onDisconnect: {addListener() {}},
          onMessage: {addListener(fn) { onMessage = fn; }},
        };
      },
    },
    storage: {local: {async setAccessLevel() {}}},
  };
  return {NativeChannel, seenClientPublicKeys, hostPublicKey: new Uint8Array(rawX25519(hostStatic.publicKey))};
}

for (const [reason, status] of [['appNotRunning', 'appNotRunning'], ['serviceDisabled', 'serviceDisabled'], ['launchFailed', 'offline']]) {
  test(`NativeChannel recognizes helper ${reason} before Noise`, async t => {
    const {NativeChannel} = await createNoiseChannelHarness(t);
    const sent = [];
    let receive;
    chrome.runtime.connectNative = () => ({
      postMessage(packet) {
        sent.push(packet);
        queueMicrotask(() => receive({v: 1, kind: 'hostStatus', reason}));
      },
      disconnect() {}, onDisconnect: {addListener() {}},
      onMessage: {addListener(callback) { receive = callback; }},
    });
    const channel = new NativeChannel();
    assert.deepEqual(await channel.connect({pair: true, ...(reason === 'launchFailed' ? {launch: true} : {})}), {status});
    assert.equal(sent[0].kind, reason === 'launchFailed' ? 'launch' : 'handshake');
  });
}

test('NativeChannel distinguishes missing registration from an unexpected disconnect', async t => {
  const {NativeChannel} = await createNoiseChannelHarness(t);
  for (const [message, status] of [['Specified native messaging host not found.', 'hostMissing'], ['Native host has exited.', 'offline']]) {
    let disconnect;
    chrome.runtime.connectNative = () => ({
      postMessage() { queueMicrotask(() => {
        chrome.runtime.lastError = {message};
        disconnect();
        delete chrome.runtime.lastError;
      }); },
      disconnect() {}, onDisconnect: {addListener(callback) { disconnect = callback; }},
      onMessage: {addListener() {}},
    });
    assert.deepEqual(await new NativeChannel().connect({pair: true}), {status});
  }
});

test('explicit launch waits for helper ready then completes authenticated Noise on the same port', async t => {
  const {NativeChannel, hostPublicKey} = await createNoiseChannelHarness(t, {knownPeer: true});
  const {loadIdentity, pinHost} = await import('../crypto/identity.mjs');
  const identity = await loadIdentity();
  await pinHost(identity.privateKey, hostPublicKey);
  const connect = chrome.runtime.connectNative;
  const sent = [];
  let acknowledge, receive;
  chrome.runtime.connectNative = () => {
    const port = connect();
    return {...port,
      onMessage: {addListener(callback) { receive = callback; port.onMessage.addListener(callback); }},
      postMessage(packet) {
        sent.push(packet);
        if (packet.kind === 'launch') acknowledge = () => receive({v: 1, kind: 'hostStatus', reason: 'ready'});
        else port.postMessage(packet);
      },
    };
  };
  const channel = new NativeChannel();
  const pending = channel.connect({pair: true, launch: true});
  while (!acknowledge) await new Promise(resolve => setImmediate(resolve));
  assert.deepEqual(sent, [{v: 1, kind: 'launch'}]);
  acknowledge();
  assert.deepEqual(await pending, {status: 'ready'});
  assert.equal(sent[1].kind, 'handshake');
  receive({v: 1, kind: 'hostStatus', reason: 'appNotRunning'});
  await new Promise(resolve => setImmediate(resolve));
  assert.deepEqual(channel.state, {status: 'unavailable'});
});

test('NativeChannel enrollment pairing expires at 90s rather than 120s', async t => {
  t.mock.timers.enable({apis: ['setTimeout']});
  const {NativeChannel} = await createNoiseChannelHarness(t);

  const states = [];
  const channel = new NativeChannel({onState: s => states.push(s)});
  const connecting = channel.connect({pair: true});
  for (let i = 0; i < 40 && states.at(-1)?.status !== 'pairing'; i++) {
    await new Promise(r => queueMicrotask(r));
  }
  const result = await connecting;
  assert.equal(result.status, 'pairing');
  assert.match(result.pairingId, /^[A-Za-z0-9_-]{22}$/);

  t.mock.timers.tick(89999);
  assert.equal(channel.state.status, 'pairing');
  t.mock.timers.tick(1);
  assert.deepEqual(channel.state, {status: 'unavailable'});
});

test('NativeChannel reports hostChanged on host pin mismatch and only resets identity from hostChanged', async t => {
  const {NativeChannel, seenClientPublicKeys} = await createNoiseChannelHarness(t);
  const {loadIdentity, pinHost} = await import('../crypto/identity.mjs');
  const oldHost = new Uint8Array(32).fill(11);
  const initial = await loadIdentity();
  await pinHost(initial.privateKey, oldHost);

  const channel = new NativeChannel();
  assert.deepEqual(await channel.connect({pair: true, resetHost: true}), {status: 'hostChanged'});
  assert.deepEqual((await loadIdentity()).pin, oldHost);
  assert.equal(seenClientPublicKeys.length, 0);

  assert.deepEqual(await channel.connect({pair: true}), {status: 'hostChanged'});
  assert.deepEqual((await loadIdentity()).pin, oldHost);
  assert.equal(seenClientPublicKeys.length, 0);

  const pairing = await channel.connect({pair: true, resetHost: true});
  assert.equal(pairing.status, 'pairing');
  assert.match(pairing.pairingId, /^[A-Za-z0-9_-]{22}$/);
  assert.equal((await loadIdentity()).pin, null);
  assert.ok(!Buffer.from((await loadIdentity()).privateKey).equals(initial.privateKey));
  assert.equal(seenClientPublicKeys.length, 1);
  channel.cancelPairing({pairingId: pairing.pairingId});
});

test('connection request() times out at 60s rather than 90s', async t => {
  t.mock.timers.enable({apis: ['setTimeout']});
  const {connection, sent} = await pinnedConnection();
  try {
    const pending = connection.request({type: 'query', requestId: id});
    let rejectedError;
    pending.catch(err => { rejectedError = err; });
    t.mock.timers.tick(59999);
    await Promise.resolve();
    assert.equal(rejectedError, undefined);
    t.mock.timers.tick(1);
    await Promise.resolve();
    assert.match(rejectedError?.message ?? '', /Cancelled/);
    assert.deepEqual(payloadOf(sent.at(-1)), {type: 'cancel', requestId: id});
  } finally { connection.close(); }
});

test('interactive webTotp pending and locked stages are never killed by upload or request timeouts', async t => {
  t.mock.timers.enable({apis: ['setTimeout']});
  const {connection, sent} = await pinnedConnection(31);
  try {
    const begin = connection.webTotpBegin(beginCapture());
    await connection.receive(control({type: 'locked', requestId: id}));
    assert.equal((await begin).type, 'locked');

    const sentBeforeLockedWait = sent.length;
    t.mock.timers.tick(120000);
    assert.equal(sent.length, sentBeforeLockedWait, 'locked stage must not auto-cancel');

    const unlock = connection.webTotpUnlock({requestId: id, context: beginCapture().context});
    await connection.receive(control({type: 'webTotpReady', requestId: id}));
    assert.equal((await unlock).type, 'webTotpReady');

    const chunk = connection.webTotpChunk({requestId: id, index: 0, data: 'iVBORw'});
    await connection.receive(control({type: 'webTotpPending', requestId: id}));
    assert.equal((await chunk).type, 'webTotpPending');

    const awaiting = connection.awaitWebTotp(id);
    let awaitingError;
    awaiting.catch(err => { awaitingError = err; });
    const sentBeforePendingWait = sent.length;
    t.mock.timers.tick(120000);
    await Promise.resolve();
    assert.equal(awaitingError, undefined, 'interactive pending stage must not reject');
    assert.equal(sent.length, sentBeforePendingWait, 'interactive pending stage must not auto-cancel');

    await connection.receive(control({type: 'webTotpReleased', requestId: id, fields: {totp: '123456'}}));
    assert.deepEqual(await awaiting, {type: 'webTotpReleased', requestId: id, fields: {totp: '123456'}});
    connection.webTotpFillResult({requestId: id, filled: true});
  } finally { connection.close(); }
});

test('webTotp upload timeout is 15s and re-arms on unlock and upload', async t => {
  t.mock.timers.enable({apis: ['setTimeout']});
  {
    const {connection, sent} = await pinnedConnection(31);
    try {
      const begin = connection.webTotpBegin(beginCapture(id, 32769));
      await connection.receive(control({type: 'webTotpAck', requestId: id, nextIndex: 0}));
      await begin;
      const chunk = connection.webTotpChunk({requestId: id, index: 0, data: Buffer.alloc(32768).toString('base64url')});
      await connection.receive(control({type: 'webTotpAck', requestId: id, nextIndex: 1}));
      await chunk;
      const waiter = connection.awaitWebTotp(id);
      let waiterError;
      waiter.catch(err => { waiterError = err; });
      t.mock.timers.tick(14999);
      await Promise.resolve();
      assert.equal(waiterError, undefined);
      assert.notEqual(payloadOf(sent.at(-1)).type, 'cancel');
      t.mock.timers.tick(1);
      await Promise.resolve();
      assert.match(waiterError?.message ?? '', /Cancelled/);
      assert.deepEqual(payloadOf(sent.at(-1)), {type: 'cancel', requestId: id});
    } finally { connection.close(); }
  }
  {
    const {connection, sent} = await pinnedConnection(31);
    try {
      const begin = connection.webTotpBegin(beginCapture());
      await connection.receive(control({type: 'locked', requestId: id}));
      await begin;
      t.mock.timers.tick(120000);
      const unlock = connection.webTotpUnlock({requestId: id, context: beginCapture().context});
      await connection.receive(control({type: 'webTotpReady', requestId: id}));
      await unlock;
      const waiter = connection.awaitWebTotp(id);
      let waiterError;
      waiter.catch(err => { waiterError = err; });
      t.mock.timers.tick(14999);
      await Promise.resolve();
      assert.equal(waiterError, undefined);
      assert.notEqual(payloadOf(sent.at(-1)).type, 'cancel');
      t.mock.timers.tick(1);
      await Promise.resolve();
      assert.match(waiterError?.message ?? '', /Cancelled/);
      assert.deepEqual(payloadOf(sent.at(-1)), {type: 'cancel', requestId: id});
    } finally { connection.close(); }
  }
});

test('repeated terminal webTotp errors and unacknowledged releases do not wedge pending capacity at 64', async () => {
  const {connection} = await pinnedConnection(31);
  try {
    for (let i = 0; i < 65; i++) {
      const reqId = Buffer.alloc(16, i + 1).toString('base64url');
      const begin = connection.webTotpBegin(beginCapture(reqId));
      await connection.receive(control({type: 'error', requestId: reqId, code: 'invalidUpload'}));
      assert.equal((await begin).code, 'invalidUpload');
    }
    for (let i = 0; i < 65; i++) {
      const reqId = Buffer.alloc(16, i + 100).toString('base64url');
      const begin = connection.webTotpBegin(beginCapture(reqId));
      await connection.receive(control({type: 'webTotpAck', requestId: reqId, nextIndex: 0}));
      await begin;
      const chunk = connection.webTotpChunk({requestId: reqId, index: 0, data: 'iVBORw'});
      await connection.receive(control({type: 'webTotpPending', requestId: reqId}));
      await chunk;
      await connection.receive(control({type: 'webTotpReleased', requestId: reqId, fields: {totp: '123456'}}));
    }
    const followUp = connection.request({type: 'query', requestId: id});
    await connection.receive(control({type: 'candidates', requestId: id, items: []}));
    assert.equal((await followUp).type, 'candidates');
    const active = Array.from({length: 64}, (_, idx) => {
      const reqId = Buffer.alloc(16, idx + 170).toString('base64url');
      return connection.request({type: 'query', requestId: reqId});
    });
    const busyId = Buffer.alloc(16, 250).toString('base64url');
    assert.throws(() => connection.request({type: 'query', requestId: busyId}), /Native channel busy/);
    connection.close();
    await Promise.allSettled(active);
  } finally { connection.close(); }
});

test('connection rejects noncanonical base64url (mod 1, non-zero trailing bits) and invalid packet shapes', async () => {
  for (const packet of [
    {v: 1, kind: 'transport', body: 'A'},
    {v: 1, kind: 'transport', body: 'AAAAA'},
    {v: 1, kind: 'transport', body: 'AB'},
    {v: 1, kind: 'transport', body: 'AQJ'},
    {v: 1, kind: 'transport', body: 'AQ', extra: true},
    {v: 1, kind: 'transport', body: 12345},
    ['v', 'kind', 'body'],
  ]) {
    const {connection} = await pinnedConnection();
    const pending = connection.request({type: 'query', requestId: id});
    await Promise.all([assert.rejects(connection.receive(packet)), assert.rejects(pending)]);
  }
});
