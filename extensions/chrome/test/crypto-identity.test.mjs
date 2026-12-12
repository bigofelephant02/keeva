import assert from 'node:assert/strict';
import test from 'node:test';
import { loadIdentity, pinHost, resetIdentity } from '../crypto/identity.mjs';

// Node has WebCrypto but no IndexedDB. Serialize transactions and clone records
// at the storage boundary, including the nonextractable CryptoKey.
function extensionDatabase(t, hooks = {}) {
  const records = new Map();
  let exists = false;
  let tail = Promise.resolve();
  const db = {
    createObjectStore() {
      return { put: (value, key) => records.set(key, structuredClone(value)) };
    },
    close() {},
    transaction(_store, mode) {
      const operations = [];
      const tx = {
        objectStore: () => ({
          get(key) {
            const request = {};
            operations.push(draft => {
              request.result = structuredClone(draft.get(key));
              request.onsuccess();
            });
            return request;
          },
          put(value, key) {
            operations.push(draft => draft.set(key, structuredClone(value)));
          },
        }),
        abort() { tx.aborted = true; },
      };
      tail = tail.then(() => {
        const draft = structuredClone(records);
        for (const operation of operations) {
          if (tx.aborted) break;
          operation(draft);
        }
        if (mode === 'readwrite') hooks.beforeCommit?.();
        if (tx.aborted) return tx.onabort();
        records.clear();
        for (const [key, value] of draft) records.set(key, value);
        tx.oncomplete();
        if (mode === 'readwrite') hooks.afterCommit?.();
      });
      return tx;
    },
  };
  const origin = 'chrome-extension://fixture';
  const globals = {
    indexedDB: {
      open() {
        const request = { result: db };
        queueMicrotask(() => {
          if (!exists) {
            request.transaction = { abort: () => { request.error = new Error('Upgrade aborted'); } };
            request.onupgradeneeded({ oldVersion: 0 });
            if (request.error) return request.onerror();
            exists = true;
          }
          request.onsuccess();
        });
        return request;
      },
    },
    chrome: { runtime: { id: 'fixture', getURL: path => `${origin}/${path}` } },
    location: { protocol: 'chrome-extension:', origin },
  };
  for (const [key, value] of Object.entries(globals)) {
    const original = Object.getOwnPropertyDescriptor(globalThis, key);
    Object.defineProperty(globalThis, key, { configurable: true, value });
    t.after(() => {
      if (original) Object.defineProperty(globalThis, key, original);
      else delete globalThis[key];
    });
  }
  return records;
}

test('concurrent first use creates one persistent unpaired private key', async t => {
  extensionDatabase(t);
  const [first, second] = await Promise.all([loadIdentity(), loadIdentity()]);
  assert.equal(first.privateKey.length, 32);
  assert.equal(first.pin, null);
  assert.ok(Buffer.from(first.privateKey).equals(second.privateKey));
  first.privateKey.fill(0);
  assert.ok(Buffer.from((await loadIdentity()).privateKey).equals(second.privateKey));
});

test('only the current local identity can pin one exact host across competing writes', async t => {
  extensionDatabase(t);
  const { privateKey } = await loadIdentity();
  const stale = privateKey.slice();
  stale[0] ^= 0xff;
  const hosts = [new Uint8Array(32).fill(1), new Uint8Array(32).fill(2)];
  await assert.rejects(pinHost(stale, hosts[0]));
  assert.equal((await loadIdentity()).pin, null);

  const results = await Promise.allSettled(hosts.map(host => pinHost(privateKey, host)));
  const winners = hosts.filter((_, index) => results[index].status === 'fulfilled');
  assert.equal(winners.length, 1);
  const confirmed = winners[0];
  assert.deepEqual((await loadIdentity()).pin, confirmed);
  await pinHost(privateKey, confirmed);
  await assert.rejects(pinHost(stale, confirmed));
  assert.deepEqual((await loadIdentity()).pin, confirmed);
});

test('storage keeps an authenticated ciphertext with a nonextractable AES-256 key', async t => {
  const records = extensionDatabase(t);
  const { privateKey } = await loadIdentity();
  const host = new Uint8Array(32).fill(9);
  const [initial] = records.values();
  assert.equal(initial.key.algorithm.name, 'AES-GCM');
  assert.equal(initial.key.algorithm.length, 256);
  assert.equal(initial.iv.length, 12);
  await assert.rejects(crypto.subtle.exportKey('raw', initial.key));
  await pinHost(privateKey, host);
  const [paired] = records.values();
  assert.equal(paired.iv.length, 12);
  assert.ok(!Buffer.from(paired.iv).equals(initial.iv));
  paired.ciphertext[0] ^= 1;
  await assert.rejects(loadIdentity());
  await assert.rejects(pinHost(privateKey, host));
  assert.deepEqual([...records.values()][0].ciphertext, paired.ciphertext);
  records.clear();
  await assert.rejects(loadIdentity());
  assert.equal(records.size, 0);
});

test('a web origin cannot create an extension identity', async t => {
  const records = extensionDatabase(t);
  location.protocol = 'https:';
  location.origin = 'https://fixture.test';
  await assert.rejects(loadIdentity(), /trusted extension origin/);
  assert.equal(records.size, 0);
});

test('pairing takes a snapshot of the supplied local and remote keys', async t => {
  extensionDatabase(t);
  const { privateKey } = await loadIdentity();
  const host = new Uint8Array(32).fill(3);
  const savedHost = host.slice();
  const pending = pinHost(privateKey, host);
  privateKey.fill(0);
  host.fill(0);
  await pending;
  assert.deepEqual((await loadIdentity()).pin, savedHost);
});

test('a pairing request cannot create or replace a missing local identity', async t => {
  const records = extensionDatabase(t);
  await assert.rejects(pinHost(new Uint8Array(32), new Uint8Array(32)));
  assert.equal(records.size, 0);
  assert.equal((await loadIdentity()).pin, null);
});

test('cancelling an uncommitted pin preserves the unpaired identity', async t => {
  const controller = new AbortController();
  let writes = 0;
  extensionDatabase(t, { beforeCommit() { writes++; controller.abort(); } });
  const { privateKey } = await loadIdentity();
  const host = new Uint8Array(32).fill(4);
  await assert.rejects(pinHost(privateKey, host, AbortSignal.abort()), { name: 'AbortError' });
  assert.equal(writes, 0);
  await assert.rejects(pinHost(privateKey, host, controller.signal), { name: 'AbortError' });
  assert.equal(writes, 1);
  assert.equal((await loadIdentity()).pin, null);
});

test('cancelling immediately after commit preserves the confirmed host', async t => {
  const controller = new AbortController();
  extensionDatabase(t, { afterCommit() { controller.abort(); } });
  const { privateKey } = await loadIdentity();
  const host = new Uint8Array(32).fill(5);
  await pinHost(privateKey, host, controller.signal);
  assert.equal(controller.signal.aborted, true);
  assert.deepEqual((await loadIdentity()).pin, host);
});

test('resetIdentity rotates private key and clears pin only when a host is pinned', async t => {
  const records = extensionDatabase(t);
  const initial = await loadIdentity();
  await resetIdentity();
  const stillUnpaired = await loadIdentity();
  assert.deepEqual(stillUnpaired.privateKey, initial.privateKey);
  assert.equal(stillUnpaired.pin, null);

  const oldHost = new Uint8Array(32).fill(6);
  const newHost = new Uint8Array(32).fill(7);
  await pinHost(initial.privateKey, oldHost);
  assert.deepEqual((await loadIdentity()).pin, oldHost);

  await resetIdentity();
  const rotated = await loadIdentity();
  assert.equal(rotated.pin, null);
  assert.equal(rotated.privateKey.length, 32);
  assert.ok(!Buffer.from(rotated.privateKey).equals(initial.privateKey));
  await assert.rejects(pinHost(initial.privateKey, newHost), /Extension identity changed/);
  await pinHost(rotated.privateKey, newHost);
  assert.deepEqual((await loadIdentity()).pin, newHost);

  const [stored] = records.values();
  stored.ciphertext[0] ^= 1;
  await assert.rejects(resetIdentity());
});

test('resetIdentity rejects untrusted web origins', async t => {
  extensionDatabase(t);
  const { privateKey } = await loadIdentity();
  await pinHost(privateKey, new Uint8Array(32).fill(8));
  location.protocol = 'https:';
  location.origin = 'https://fixture.test';
  await assert.rejects(resetIdentity(), /trusted extension origin/);
});
