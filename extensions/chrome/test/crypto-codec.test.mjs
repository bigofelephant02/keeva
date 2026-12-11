import assert from 'node:assert/strict';
import test from 'node:test';
import {
  decodeBase64Url,
  decodeJsonBytes,
  decodePacket,
  encodeBase64Url,
  encodeJsonBytes,
  encodePacket,
  equalBytes,
  isControl,
} from '../crypto/codec.mjs';
import { CHUNK_BYTES, MAX_NOISE_BASE64URL_BYTES, MAX_NOISE_BYTES } from '../protocol.mjs';

const ALPHABET = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_';

test('encodeBase64Url and decodeBase64Url round-trip across mod classes and maximum bounds', () => {
  for (let len = 0; len <= 260; len++) {
    const bytes = Uint8Array.from({ length: len }, (_, i) => (i * 131 + 17) & 0xff);
    const encoded = encodeBase64Url(bytes);
    assert.equal(encoded, Buffer.from(bytes).toString('base64url'));
    assert.deepEqual(decodeBase64Url(encoded), bytes);
    assert.deepEqual(decodeBase64Url(encoded, len), bytes);
  }
  for (const len of [CHUNK_BYTES, MAX_NOISE_BYTES]) {
    const bytes = Uint8Array.from({ length: len }, (_, i) => (i * 37 + 3) & 0xff);
    const encoded = encodeBase64Url(bytes);
    assert.equal(encoded.length <= MAX_NOISE_BASE64URL_BYTES, true);
    assert.equal(encoded, Buffer.from(bytes).toString('base64url'));
    assert.deepEqual(decodeBase64Url(encoded, len), bytes);
  }
});

test('decodeBase64Url rejects mod-1 lengths, non-zero trailing bits, padding, and oversized strings', () => {
  // mod 4 === 1 lengths
  for (const bad of ['A', 'AAAAA', 'A'.repeat(MAX_NOISE_BASE64URL_BYTES + 1)]) {
    assert.throws(() => decodeBase64Url(bad), /Invalid native channel message/);
  }
  // mod 4 === 2 requires low 4 bits of second char to be zero
  assert.deepEqual(decodeBase64Url('AA'), Uint8Array.of(0));
  for (let low4 = 1; low4 < 16; low4++) {
    assert.throws(() => decodeBase64Url(`A${ALPHABET[low4]}`), /Invalid native channel message/);
  }
  // mod 4 === 3 requires low 2 bits of third char to be zero
  assert.deepEqual(decodeBase64Url('AQI'), Uint8Array.of(1, 2));
  for (let low2 = 1; low2 < 4; low2++) {
    assert.throws(() => decodeBase64Url(`AQ${ALPHABET[8 | low2]}`), /Invalid native channel message/);
  }
  // non-alphabet, padding, wrong type, wrong expected length, > 87380
  for (const bad of ['AA==', 'AA+', 'AA/', 'AA\n', 'AAé', 'AAAA'.repeat(21846), null, 123, {}]) {
    assert.throws(() => decodeBase64Url(bad), /Invalid native channel message/);
  }
  assert.throws(() => decodeBase64Url('AQ', 2), /Invalid native channel message/);
});

test('decodePacket enforces exact structured packet shape and IPC bounds without JSON.stringify', () => {
  const maxPayload = Uint8Array.from({ length: MAX_NOISE_BYTES }, (_, i) => i & 0xff);
  const maxPacket = encodePacket('transport', maxPayload);
  assert.equal(maxPacket.body.length, MAX_NOISE_BASE64URL_BYTES);
  assert.deepEqual(decodePacket(maxPacket, 'transport'), maxPayload);

  const hsPacket = encodePacket('handshake', Uint8Array.of(1, 2, 3));
  assert.deepEqual(decodePacket(hsPacket, 'handshake'), Uint8Array.of(1, 2, 3));

  for (const bad of [
    null,
    undefined,
    ['v', 'kind', 'body'],
    { v: 2, kind: 'transport', body: 'AQ' },
    { v: 1, kind: 'handshake', body: 'AQ' },
    { v: 1, kind: 'transport', body: 'AQ', extra: 1 },
    { v: 1, kind: 'transport' },
    { v: 1, kind: 'transport', body: 42 },
    { v: 1, kind: 'transport', body: 'A'.repeat(MAX_NOISE_BASE64URL_BYTES + 4) },
    { v: 1, kind: 'transport', body: 'AB' },
  ]) {
    assert.throws(() => decodePacket(bad, 'transport'), /Invalid native channel message/);
  }
});

test('decodeJsonBytes, equalBytes, and isControl validate and wipe buffers cleanly', () => {
  const encoded = encodeJsonBytes({ type: 'ready' });
  assert.deepEqual(decodeJsonBytes(encoded), { type: 'ready' });
  assert.deepEqual(encoded, new Uint8Array(encoded.length));

  for (const invalidJson of ['null', '[]', '"str"', '123', '{bad']) {
    const buf = new TextEncoder().encode(invalidJson);
    assert.throws(() => decodeJsonBytes(buf), /Invalid native channel message/);
    assert.deepEqual(buf, new Uint8Array(buf.length));
  }

  assert.equal(equalBytes(Uint8Array.of(1, 2), Uint8Array.of(1, 2)), true);
  assert.equal(equalBytes(Uint8Array.of(1, 2), Uint8Array.of(1, 3)), false);
  assert.equal(equalBytes(Uint8Array.of(1), Uint8Array.of(1, 2)), false);
  assert.equal(isControl({ type: 'auth', pinned: true }, 'auth', 'pinned'), true);
  assert.equal(isControl({ type: 'auth', pinned: true, extra: 1 }, 'auth', 'pinned'), false);
  assert.equal(isControl({ type: 'ready' }, 'ready'), true);
});
