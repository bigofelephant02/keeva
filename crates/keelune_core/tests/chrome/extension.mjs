import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { createInterface } from 'node:readline';
import { AutofillBroker } from '../../../../extensions/chrome/broker.mjs';
import { EncryptedConnection } from '../../../../extensions/chrome/crypto/connection.mjs';
import { openNoise } from '../../../../extensions/chrome/crypto/noise.mjs';

// Rust runs this client with anonymous pipes. Stdout carries fixture commands and encrypted frames.
const input = createInterface({ input: process.stdin })[Symbol.asyncIterator]();
async function exchange(command) {
  process.stdout.write(JSON.stringify(command) + '\n');
  const line = await input.next();
  assert.ok(!line.done, 'Core closed the test pipe');
  return JSON.parse(line.value);
}

const wasm = new URL('../../../../extensions/chrome/crypto/noise.wasm', import.meta.url);
globalThis.fetch = async url => {
  assert.equal(String(url), wasm.href);
  return new Response(await readFile(wasm));
};

async function run() {
  const outgoing = [];
  let state;
  let pins = 0;
  let invalidations = 0;
  const privateKey = crypto.getRandomValues(new Uint8Array(32));
  const connection = new EncryptedConnection({
    noise: await openNoise(privateKey),
    identity: { privateKey, pin: null },
    pair: true,
    send: frame => outgoing.push(frame),
    savePin: async () => { pins++; },
    onState: next => { state = next; },
    onEvent: event => {
      if (event.type === 'invalidate') {
        invalidations++;
        broker.invalidate();
      }
    },
  });
  async function receive(frames) {
    for (const frame of frames) await connection.receive(frame);
  }
  async function pump() {
    while (outgoing.length) await receive(await exchange({ op: 'packet', frame: outgoing.shift() }));
  }
  async function request(payload) {
    const pending = connection.request(payload);
    await pump();
    return pending;
  }

  connection.start();
  await pump();
  assert.equal(state.status, 'pairing');
  const query = { type: 'query', requestId: 'AAAAAAAAAAAAAAAAAAAAAA' };
  assert.equal(pins, 0);
  assert.throws(() => connection.request(query), /Native channel unavailable/);
  await receive(await exchange({ op: 'approve' }));
  assert.equal(pins, 1);
  assert.throws(() => connection.request(query), /Native channel unavailable/);
  await pump();
  assert.equal(state.status, 'ready');

  const origin = 'https://login.fixture.test';
  const frame = { url: `${origin}/login`, documentId: 'fixture-document', documentLifecycle: 'active' };
  const sender = { ...frame, id: 'fixture-extension', tab: { id: 5 }, frameId: 0, origin };
  let applied = 0;
  let release;
  const broker = new AutofillBroker({
    runtime: { id: sender.id },
    webNavigation: { getFrame: async () => frame },
    tabs: {
      get: async () => ({ active: true }),
      sendMessage: async (tabId, message, target) => {
        assert.equal(tabId, sender.tab.id);
        assert.equal(target.documentId, frame.documentId);
        if (message.op === 'apply') {
          assert.deepEqual(Object.keys(message.fields), ['password']);
          assert.ok(message.fields.password === 'SYNTHETIC_SENTINEL', 'wrong synthetic field');
          applied++;
        } else assert.equal(message.op, 'validate');
        return { valid: true };
      },
    },
  }, {
    connect: async () => state,
    request: async payload => {
      if (payload.type === 'release') release = payload;
      const reply = await request(payload);
      for (const item of reply.items ?? []) {
        assert.deepEqual(Object.keys(item).sort(), ['entryToken', 'hasTotp', 'matchLevel', 'title', 'username']);
      }
      return reply;
    },
  });
  const operation = (op, extra = {}) => broker.handle(sender, { op, marker: 'fixture-form', fieldSet: 'password', ...extra });
  const search = { search: 'Synthetic mail' };
  assert.equal((await operation('query', search)).status, 'locked');
  const view = await operation('unlock');
  assert.equal(view.status, 'ready');
  assert.equal(view.candidates.length, 1);
  assert.ok(view.candidates[0].title === search.search, 'wrong synthetic candidate');
  const choice = { entryToken: view.candidates[0].entryToken };
  const challenge = await operation('release', choice);
  assert.equal(challenge.status, 'confirmation');
  assert.equal(challenge.targetOrigin, origin);
  assert.equal(applied, 0);
  const confirmed = { ...choice, confirmationToken: challenge.confirmationToken };
  assert.equal((await operation('release', confirmed)).status, 'filled');
  assert.equal((await operation('release', confirmed)).status, 'cancelled');
  // Resend the same application request in a fresh Noise frame to exercise Core's token consumption.
  const replay = await request(release);
  assert.equal(replay.type, 'error');
  assert.ok(!Object.hasOwn(replay, 'fields'));
  assert.equal(applied, 1);

  const next = await operation('query', search);
  assert.equal(next.status, 'ready');
  await receive(await exchange({ op: 'lock' }));
  assert.equal(invalidations, 1);
  assert.equal((await operation('release', { entryToken: next.candidates[0].entryToken })).status, 'cancelled');
  assert.equal((await operation('query', search)).status, 'locked');
  assert.equal(applied, 1);
  connection.close();
  process.stdout.write(JSON.stringify({ op: 'done' }) + '\n');
}

const timeout = setTimeout(() => {
  console.error('Extension and Core did not complete the test exchange');
  process.exit(1);
}, 15_000);
try {
  await run();
} finally {
  clearTimeout(timeout);
  process.stdin.destroy();
}
