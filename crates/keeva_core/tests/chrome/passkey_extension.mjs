import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { createInterface } from 'node:readline';
import { createHash, createPublicKey, verify } from 'node:crypto';
import { PasskeyBroker } from '../../../../extensions/chrome/passkey_broker.mjs';
import { EncryptedConnection } from '../../../../extensions/chrome/crypto/connection.mjs';
import { openNoise } from '../../../../extensions/chrome/crypto/noise.mjs';

const input = createInterface({ input: process.stdin })[Symbol.asyncIterator]();
const wasm = new URL('../../../../extensions/chrome/crypto/noise.wasm', import.meta.url);
globalThis.fetch = async url => {
  assert.equal(String(url), wasm.href);
  return new Response(await readFile(wasm));
};
async function exchange(command) {
  process.stdout.write(JSON.stringify(command) + '\n');
  const line = await input.next(); assert.equal(line.done, false);
  return JSON.parse(line.value);
}
const tick = () => new Promise(resolve => setImmediate(resolve));
const bytes = value => Buffer.from(value, 'base64url');
const b64 = value => Buffer.from(value).toString('base64url');
async function run() {
  const outgoing = [], preserved = [], views = [];
  let state, broker, pumping, verified = false, registered;
  const privateKey = crypto.getRandomValues(new Uint8Array(32));
  const connection = new EncryptedConnection({
    noise: await openNoise(privateKey), identity: { privateKey, pin: null }, pair: true,
    send: frame => outgoing.push(frame), savePin: async () => {},
    onState: value => { state = value; },
    onEvent: event => {
      if (event.type === 'invalidate') {
        if (event.preserveRequestId) preserved.push(event.preserveRequestId);
        broker?.invalidate(event.preserveRequestId);
      }
    },
  });
  async function receive(reply) {
    if (reply.checks?.readbackVerified) {
      assert.ok(reply.checks.saveStages && reply.checks.persistedPasskey);
      verified = true;
    }
    for (const frame of reply.frames) await connection.receive(frame);
  }
  async function pump() {
    if (pumping) return pumping;
    pumping = (async () => {
      while (outgoing.length) await receive(await exchange({ op: 'packet', frame: outgoing.shift() }));
    })();
    try { await pumping; } finally { pumping = undefined; }
  }
  async function transact(action) {
    const pending = action(); await pump(); return pending;
  }
  const channel = { connect: async () => state,
    passkeyCreateBegin: value => transact(() => connection.passkeyCreateBegin(value)),
    passkeyAssertQuery: value => transact(() => connection.passkeyAssertQuery(value)),
    passkeyAssertSign: value => transact(() => connection.passkeyAssertSign(value)),
    passkeyUnlock: value => transact(() => connection.passkeyUnlock(value)),
    awaitPasskey: value => connection.awaitPasskey(value),
    cancel: async value => { connection.cancel(value); },
  };
  const browser = { runtime: { id: 'synthetic-extension' }, tabs: { get: async () => ({ active: true }) },
    webNavigation: { getFrame: async () => ({ url: 'https://example.com/security', documentId: 'synthetic-document', documentLifecycle: 'active' }) } };
  let serial = 10;
  broker = new PasskeyBroker(browser, channel, { makeRequestId: () => b64(Buffer.alloc(16, ++serial)) });
  const makePort = () => ({ name: 'keeva-passkey', sender: { id: browser.runtime.id, tab: { id: 7 },
    frameId: 0, documentId: 'synthetic-document', origin: 'https://example.com', url: 'https://example.com/security' },
    onMessage: { addListener() {} }, onDisconnect: { addListener() {} },
    postMessage(message) {
      views.push(message.view);
      if (message.view.status === 'passkeyCreated') {
        assert.ok(verified, 'registration cannot precede authenticated readback');
        registered = JSON.parse(message.view.responseJson);
      }
    },
  });
  const create = { rp: { id: 'example.com', name: 'Synthetic Example' },
    user: { id: b64([8, 9]), name: 'synthetic-user', displayName: 'Synthetic User' },
    challenge: b64(Buffer.alloc(32, 33)), pubKeyCredParams: [{ type: 'public-key', alg: -7 }], extensions: { credProps: true } };
  try {
    connection.start(); await pump(); assert.equal(state.status, 'pairing');
    await receive(await exchange({ op: 'approve' })); await pump();
    assert.equal(state.status, 'ready'); assert.equal(connection.capabilities, 63);
    const first = makePort(); assert.equal(broker.attach(first), true);
    await broker.handle(first, { op: 'begin', kind: 'create', requestJson: JSON.stringify(create) });
    assert.equal(views.at(-1).status, 'passkeyCreatePending'); assert.equal(registered, undefined);
    await receive(await exchange({ op: 'confirm_create' })); await tick();
    assert.ok(registered); assert.equal(preserved.length, 1);
    const clientCreate = JSON.parse(bytes(registered.response.clientDataJSON));
    assert.equal(clientCreate.type, 'webauthn.create'); assert.equal(clientCreate.origin, 'https://example.com');
    assert.equal(clientCreate.challenge, create.challenge); assert.equal(registered.clientExtensionResults.credProps.rk, true);
    const assertion = { rpId: 'example.com', challenge: b64(Buffer.alloc(32, 44)),
      allowCredentials: [{ type: 'public-key', id: registered.rawId }] };
    const second = makePort(); broker.attach(second);
    await broker.handle(second, { op: 'begin', kind: 'assert', requestJson: JSON.stringify(assertion) });
    const candidates = views.at(-1); assert.equal(candidates.status, 'passkeyCandidates'); assert.equal(candidates.items.length, 1);
    await broker.handle(second, { op: 'sign', entryToken: candidates.items[0].entryToken });
    const signed = views.at(-1); assert.equal(signed.status, 'passkeySigned');
    const authentication = JSON.parse(signed.responseJson), response = authentication.response;
    const clientBytes = bytes(response.clientDataJSON), client = JSON.parse(clientBytes);
    assert.equal(client.type, 'webauthn.get'); assert.equal(client.challenge, assertion.challenge);
    assert.equal(client.origin, 'https://example.com'); assert.equal(authentication.rawId, registered.rawId);
    const authData = bytes(response.authenticatorData);
    assert.equal(authData.length, 37); assert.ok(authData.subarray(0, 32).equals(createHash('sha256').update('example.com').digest()));
    assert.equal(authData[32] & 0x1d, 0x1d);
    const publicKey = createPublicKey({ key: bytes(registered.response.publicKey), format: 'der', type: 'spki' });
    assert.ok(verify('sha256', Buffer.concat([authData, createHash('sha256').update(clientBytes).digest()]), publicKey, bytes(response.signature)),
      'independent Node crypto must verify ES256 WebAuthn assertion');
    const third = makePort(); broker.attach(third);
    await broker.handle(third, { op: 'begin', kind: 'create', requestJson: JSON.stringify(create) });
    assert.equal(views.at(-1).status, 'passkeyCreatePending');
    await receive(await exchange({ op: 'lock' })); await tick(); await pump();
    assert.equal(broker.flows.size, 0); assert.equal(views.at(-1).status, 'error');
    assert.equal(views.filter(view => view.status === 'passkeyCreated').length, 1);
    assert.equal(views.filter(view => view.status === 'passkeySigned').length, 1);
    process.stdout.write(JSON.stringify({ op: 'done' }) + '\n');
  } finally { broker.invalidate(); connection.close(); privateKey.fill(0); }
}
const deadline = setTimeout(() => { console.error('passkeyInterop', false); process.exit(1); }, 15000);
try { await run(); }
catch { console.error('passkeyInterop', false); process.exitCode = 1; }
finally { clearTimeout(deadline); process.stdin.destroy(); }
