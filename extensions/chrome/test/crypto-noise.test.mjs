import assert from 'node:assert/strict';
import { spawn } from 'node:child_process';
import { once } from 'node:events';
import { readFile } from 'node:fs/promises';
import { createInterface } from 'node:readline';
import { test } from 'node:test';
import { fileURLToPath } from 'node:url';
import { openNoise } from '../crypto/noise.mjs';

const wasmUrl = new URL('../crypto/noise.wasm', import.meta.url);
const crate = fileURLToPath(new URL('../crypto/wasm/', import.meta.url));
const empty = new Uint8Array();
const encode = (text) => new TextEncoder().encode(text);

// Node's fetch has no file: loader. Serve exactly the bundled extension resource.
function serveWasm(t) {
  t.mock.method(globalThis, 'fetch', async (url) => {
    assert.equal(String(url), wasmUrl.href);
    return new Response(await readFile(wasmUrl), {
      headers: { 'Content-Type': 'application/wasm' },
    });
  });
}

test('XX authenticates the Rust responder before flight three and exchanges encrypted messages', async (t) => {
  serveWasm(t);
  // RFC 7748 section 6.1, Alice's synthetic test scalar.
  const privateKey = Buffer.from('77076d0a7318a57d3c16c17251b26645df4c2f87ebc0992ab177fba51db92c2a', 'hex');
  const client = await openNoise(privateKey);
  const peer = spawn('cargo', ['run', '--locked', '--quiet', '--example', 'interop_responder'], {
    cwd: crate,
    stdio: ['pipe', 'pipe', 'inherit'],
  });
  t.after(() => peer.kill());
  const exit = once(peer, 'exit');
  const lines = createInterface({ input: peer.stdout })[Symbol.asyncIterator]();
  async function receive() {
    const { done, value } = await lines.next();
    assert.equal(done, false, 'responder ended before returning a packet');
    return Uint8Array.from(Buffer.from(value, 'hex'));
  }
  function send(packet) {
    peer.stdin.write(Buffer.from(packet).toString('hex') + '\n');
  }

  const publicKey = await receive();
  send(client.write(Uint8Array.of(0, 0, 0, 15)));
  assert.deepEqual(client.read(await receive()), Uint8Array.of(0, 0, 0, 3));
  assert.deepEqual(client.peer(), publicKey);
  send(client.write(empty));
  const { remote, hash } = client.finish();
  assert.deepEqual(remote, publicKey);
  assert.deepEqual(hash, await receive());
  send(client.write(encode('client request')));
  const reply = await receive();
  assert.deepEqual(client.read(reply), encode('host response'));
  assert.throws(() => client.read(reply), 'reject replayed ciphertext');
  peer.stdin.end();
  assert.deepEqual(await exit, [0, null]);
});

test('overlapping connections have independent handshake state and ephemeral keys', async (t) => {
  serveWasm(t);
  const key = crypto.getRandomValues(new Uint8Array(32));
  const [first, second] = await Promise.all([openNoise(key), openNoise(key)]);
  const firstFlight = first.write(empty);
  const secondFlight = second.write(empty);
  assert.equal(firstFlight.length, 32);
  assert.equal(secondFlight.length, 32);
  assert.notDeepEqual(firstFlight, secondFlight);
});

test('failure to obtain WebCrypto randomness prevents the handshake', async (t) => {
  serveWasm(t);
  const key = crypto.getRandomValues(new Uint8Array(32));
  const client = await openNoise(key);
  t.mock.method(crypto, 'getRandomValues', () => { throw new Error('unavailable'); });
  assert.throws(() => client.write(empty), /Noise operation failed/);
  assert.throws(() => client.write(empty), /Noise connection closed/);
});

test('WASM matches the independent Python v1 transcript and transport ciphertexts', async t => {
  serveWasm(t);
  const fixture = new URL('../crypto/wasm/tests/fixtures/noise-v1.json', import.meta.url);
  const kat = JSON.parse(await readFile(fixture, 'utf8'));
  const bytes = hex => Uint8Array.from(Buffer.from(hex, 'hex'));
  const client = await openNoise(bytes(kat.clientStatic));
  t.mock.method(crypto, 'getRandomValues', target => {
    assert.equal(target.length, 32);
    target.set(bytes(kat.clientEphemeral));
    return target;
  });
  for (const [index, step] of kat.handshake.entries()) {
    if (step.sender === 'client') {
      assert.deepEqual(client.write(bytes(step.payload)), bytes(step.ciphertext), `handshake flight ${index + 1}`);
    } else {
      assert.deepEqual(client.read(bytes(step.ciphertext)), bytes(step.payload), `handshake flight ${index + 1}`);
      assert.deepEqual(client.peer(), bytes(kat.hostPublic));
    }
  }
  const binding = client.finish();
  assert.deepEqual(binding.hash, bytes(kat.handshakeHash));
  assert.deepEqual(binding.remote, bytes(kat.hostPublic));
  for (const step of kat.transport) {
    if (step.sender === 'client') {
      assert.deepEqual(client.write(encode(step.json)), bytes(step.ciphertext));
    } else {
      assert.deepEqual(client.read(bytes(step.ciphertext)), encode(step.json));
    }
  }
});

test('the production X25519 resolver rejects noncontributory key material', async () => {
  const checks = spawn('cargo', ['test', '--locked', '--quiet', '--lib'], { cwd: crate, stdio: 'inherit' });
  assert.deepEqual(await once(checks, 'exit'), [0, null]);
});
