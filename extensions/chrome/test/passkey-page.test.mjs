import test from 'node:test';
import assert from 'node:assert/strict';
import vm from 'node:vm';
import { readFile } from 'node:fs/promises';
const source = await readFile(new URL('../passkey_page.js', import.meta.url), 'utf8');
const tick = () => new Promise(resolve => setImmediate(resolve));
function fixture(readyFirst = false) {
  const document = new EventTarget(), window = new EventTarget(), requests = [], native = [];
  document.addEventListener('keeva-passkey-request', event => requests.push(event.detail));
  if (readyFirst) document.addEventListener('keeva-passkey-ping', () => document.dispatchEvent(new CustomEvent('keeva-passkey-ready')));
  class PublicKeyCredential {}
  class AuthenticatorAttestationResponse {}
  class AuthenticatorAssertionResponse {}
  const credentials = {
    create: options => { native.push(['create', options]); return Promise.resolve('native-create'); },
    get: options => { native.push(['get', options]); return Promise.resolve('native-get'); },
  };
  vm.runInNewContext(source, { document, window, navigator: { credentials }, location: { hostname: 'example.com' },
    PublicKeyCredential, AuthenticatorAttestationResponse, AuthenticatorAssertionResponse,
    EventTarget, CustomEvent, ArrayBuffer, Uint8Array, DOMException, atob, btoa, setTimeout, clearTimeout });
  if (!readyFirst) document.dispatchEvent(new CustomEvent('keeva-passkey-ready'));
  return { credentials, document, window, requests, native, PublicKeyCredential,
    AuthenticatorAttestationResponse, AuthenticatorAssertionResponse,
    reply(detail) { document.dispatchEvent(new CustomEvent('keeva-passkey-response', { detail: { id: requests.findLast(x => x.action === 'begin').id, ...detail } })); } };
}
const options = () => ({ publicKey: { challenge: Uint8Array.of(1, 2, 3), rpId: 'example.com' } });
const b64 = bytes => Buffer.from(bytes).toString('base64url');
const assertion = () => ({ id: b64([1]), rawId: b64([1]), type: 'public-key', authenticatorAttachment: 'platform',
  response: { clientDataJSON: b64([2]), authenticatorData: b64([3]), signature: b64([4]), userHandle: b64([5]) },
  clientExtensionResults: {} });

test('non-public-key and conditional mediation pass the exact options to native', async () => {
  const f = fixture(), plain = { password: true }, conditional = { ...options(), mediation: 'conditional' };
  assert.equal(await f.credentials.get(plain), 'native-get');
  assert.equal(await f.credentials.get(conditional), 'native-get');
  assert.equal(f.native[0][1], plain); assert.equal(f.native[1][1], conditional); assert.equal(f.requests.length, 0);
});

test('readiness handshake works for either injection order and binary descriptors serialize', async () => {
  for (const first of [false, true]) {
    const f = fixture(first), value = options();
    value.publicKey.allowCredentials = [{ type: 'public-key', id: Uint8Array.of(7, 8) }];
    const pending = f.credentials.get(value);
    const parsed = JSON.parse(f.requests[0].requestJson);
    assert.equal(parsed.challenge, 'AQID'); assert.equal(parsed.allowCredentials[0].id, 'Bwg');
    f.reply({ action: 'fallback', code: 'cancelled' });
    assert.equal(await pending, 'native-get');
  }
});

test('pre-abort and mid-flight abort never fall back to native', async () => {
  const f = fixture(), early = new AbortController(); early.abort();
  await assert.rejects(f.credentials.get({ ...options(), signal: early.signal }), { name: 'AbortError' });
  const mid = new AbortController(), pending = f.credentials.get({ ...options(), signal: mid.signal });
  mid.abort(); await assert.rejects(pending, { name: 'AbortError' });
  assert.equal(f.native.length, 0); assert.equal(f.requests.at(-1).action, 'cancel');
  f.reply({ action: 'result', responseJson: JSON.stringify(assertion()) }); await tick();
  assert.equal(f.native.length, 0);
});

test('assertion facade has observable WebAuthn prototypes, bytes and JSON', async () => {
  const f = fixture(), data = assertion(), pending = f.credentials.get(options());
  f.reply({ action: 'result', responseJson: JSON.stringify(data) }); const result = await pending;
  assert.ok(result instanceof f.PublicKeyCredential);
  assert.ok(result.response instanceof f.AuthenticatorAssertionResponse);
  assert.deepEqual(Buffer.from(result.rawId), Buffer.from([1]));
  assert.deepEqual(Buffer.from(result.response.signature), Buffer.from([4]));
  assert.deepEqual(JSON.parse(JSON.stringify(result.toJSON())), data);
  assert.deepEqual(JSON.parse(JSON.stringify(result.getClientExtensionResults())), {});
  assert.throws(() => { result.id = 'changed'; }, TypeError);
});

test('registration facade supports ES256 public key accessors and credProps', async () => {
  const f = fixture(), value = options();
  delete value.publicKey.rpId;
  Object.assign(value.publicKey, { rp: { name: 'Synthetic' }, user: { id: Uint8Array.of(8), name: 'user' },
    pubKeyCredParams: [{ type: 'public-key', alg: -7 }], extensions: { credProps: true } });
  const pending = f.credentials.create(value), parsed = JSON.parse(f.requests[0].requestJson);
  assert.equal(parsed.rp.id, 'example.com'); assert.equal(parsed.user.id, 'CA');
  const data = { ...assertion(), response: { clientDataJSON: b64([2]), attestationObject: b64([3]),
    authenticatorData: b64([4]), publicKey: b64([5]), publicKeyAlgorithm: -7, transports: ['internal'] },
    clientExtensionResults: { credProps: { rk: true } } };
  f.reply({ action: 'result', responseJson: JSON.stringify(data) }); const result = await pending;
  assert.ok(result.response instanceof f.AuthenticatorAttestationResponse);
  assert.deepEqual(Buffer.from(result.response.getAuthenticatorData()), Buffer.from([4]));
  assert.deepEqual(Buffer.from(result.response.getPublicKey()), Buffer.from([5]));
  assert.equal(result.response.getPublicKeyAlgorithm(), -7);
  assert.deepEqual([...result.response.getTransports()], ['internal']);
  assert.equal(result.getClientExtensionResults().credProps.rk, true);
});

test('unsupported extension or cross-platform selection uses native unchanged', async () => {
  const f = fixture(), value = options(); value.publicKey.extensions = { prf: {} };
  assert.equal(await f.credentials.get(value), 'native-get');
  value.publicKey.extensions = {}; value.publicKey.authenticatorSelection = { authenticatorAttachment: 'cross-platform' };
  assert.equal(await f.credentials.create(value), 'native-create'); assert.equal(f.requests.length, 0);
});

test('failed or uncertain persistence never starts another native registration', async () => {
  for (const code of ['saveFailed', 'readbackUncertain', 'saveBlocked']) {
    const f = fixture(), value = options();
    Object.assign(value.publicKey, { rp: { name: 'Synthetic' }, user: { id: Uint8Array.of(8), name: 'user' },
      pubKeyCredParams: [{ type: 'public-key', alg: -7 }] });
    const pending = f.credentials.create(value);
    f.reply({ action: 'fallback', code });
    await assert.rejects(pending, { name: 'NotAllowedError' });
    assert.equal(f.native.length, 0);
  }
});

test('malformed authenticated registration rejects without a second native registration', async () => {
  const f = fixture(), value = options();
  Object.assign(value.publicKey, { rp: { name: 'Synthetic' }, user: { id: Uint8Array.of(8), name: 'user' },
    pubKeyCredParams: [{ type: 'public-key', alg: -7 }] });
  const pending = f.credentials.create(value);
  f.reply({ action: 'result', responseJson: '{invalid-json' });
  await assert.rejects(pending, { name: 'UnknownError' });
  assert.equal(f.native.length, 0);
});

test('pageshow restores interception after pagehide without retaining the old request', async () => {
  const f = fixture(true), first = f.credentials.get(options());
  f.window.dispatchEvent(new Event('pagehide'));
  await assert.rejects(first, { name: 'AbortError' });
  f.window.dispatchEvent(new Event('pageshow'));
  const next = f.credentials.get(options());
  assert.equal(f.requests.filter(request => request.action === 'begin').length, 2);
  f.reply({ action: 'fallback', code: 'cancelled' });
  assert.equal(await next, 'native-get');
});

for (const [code, name] of [['excludedCredential', 'InvalidStateError'], ['invalidOrigin', 'SecurityError'], ['rpIdMismatch', 'SecurityError']]) {
  test(`${code} returns the WebAuthn exception without native fallback`, async () => {
    const f = fixture(), pending = f.credentials.get(options());
    f.reply({ action: 'fallback', code });
    await assert.rejects(pending, { name });
    assert.equal(f.native.length, 0);
  });
}

for (const code of ['readOnly', 'offlineCache', 'draftActive']) {
  test(`${code} permits native registration fallback`, async () => {
    const f = fixture(), value = options();
    Object.assign(value.publicKey, { rp: { name: 'Synthetic' }, user: { id: Uint8Array.of(8), name: 'user' },
      pubKeyCredParams: [{ type: 'public-key', alg: -7 }] });
    const pending = f.credentials.create(value);
    f.reply({ action: 'fallback', code });
    assert.equal(await pending, 'native-create');
    assert.equal(f.native.length, 1);
  });
}

test('pagehide aborts an in-flight request and releases the next operation', async () => {
  const f = fixture(), pending = f.credentials.get(options());
  f.window.dispatchEvent(new Event('pagehide')); await assert.rejects(pending, { name: 'AbortError' });
  assert.equal(await f.credentials.get(options()), 'native-get');
});
