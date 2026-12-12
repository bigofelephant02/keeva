const STORE = 'identity';
const RECORD = 'static';
const CONTEXT = new TextEncoder().encode('Keelune Chrome identity v1');

function openDatabase(initial) {
  if (globalThis.location?.protocol !== 'chrome-extension:' ||
      location.origin !== `chrome-extension://${globalThis.chrome?.runtime?.id}`) {
    throw new Error('Extension identity requires the trusted extension origin');
  }
  return new Promise((resolve, reject) => {
    const request = indexedDB.open('keelune-extension-identity', 1);
    request.onupgradeneeded = event => {
      if (event.oldVersion !== 0 || !initial) {
        request.transaction.abort();
        return;
      }
      request.result.createObjectStore(STORE).put(initial, RECORD);
    };
    request.onsuccess = () => resolve(request.result);
    request.onerror = () => reject(request.error);
  });
}

// Keep WebCrypto work outside the transaction. IndexedDB commits after the
// last request callback returns, even if its caller is awaiting encryption.
function accessRecord(db, update, signal) {
  return new Promise((resolve, reject) => {
    signal?.throwIfAborted();
    const tx = db.transaction(STORE, update ? 'readwrite' : 'readonly');
    const store = tx.objectStore(STORE);
    const request = store.get(RECORD);
    let result;
    let failure;
    request.onsuccess = () => {
      try {
        result = request.result;
        if (!result) throw new Error('Extension identity record is missing');
        if (update) {
          const replacement = update(result);
          if (replacement) {
            store.put(replacement, RECORD);
            result = replacement;
          }
        }
      } catch (error) {
        failure = error;
        tx.abort();
      }
    };
    const cancel = () => {
      try {
        tx.abort();
        failure = signal.reason;
      } catch (error) {
        // The database can finish committing before oncomplete is delivered.
        if (error.name !== 'InvalidStateError') throw error;
      }
    };
    signal?.addEventListener('abort', cancel, { once: true });
    tx.oncomplete = () => {
      signal?.removeEventListener('abort', cancel);
      resolve(result);
    };
    tx.onabort = () => {
      signal?.removeEventListener('abort', cancel);
      reject(failure ?? tx.error ?? new Error('Identity transaction aborted'));
    };
  });
}

async function seal(key, plaintext) {
  const iv = crypto.getRandomValues(new Uint8Array(12));
  const ciphertext = new Uint8Array(await crypto.subtle.encrypt(
    { name: 'AES-GCM', iv, additionalData: CONTEXT }, key, plaintext,
  ));
  return { key, iv, ciphertext };
}

async function unseal({ key, iv, ciphertext }) {
  if (!(key instanceof CryptoKey) || key.type !== 'secret' || key.extractable ||
      key.algorithm.name !== 'AES-GCM' || key.algorithm.length !== 256 ||
      !key.usages.includes('encrypt') || !key.usages.includes('decrypt') ||
      !(iv instanceof Uint8Array) || iv.length !== 12 ||
      !(ciphertext instanceof Uint8Array) || ![48, 80].includes(ciphertext.length)) {
    throw new Error('Invalid extension identity record');
  }
  const plaintext = new Uint8Array(await crypto.subtle.decrypt(
    { name: 'AES-GCM', iv, additionalData: CONTEXT }, key, ciphertext,
  ));
  try {
    return {
      privateKey: plaintext.slice(0, 32),
      pin: plaintext.length === 64 ? plaintext.slice(32) : null,
    };
  } finally {
    plaintext.fill(0);
  }
}

async function createSealedIdentity() {
  const key = await crypto.subtle.generateKey({ name: 'AES-GCM', length: 256 }, false,
    ['encrypt', 'decrypt']);
  const privateKey = crypto.getRandomValues(new Uint8Array(32));
  try {
    return await seal(key, privateKey);
  } finally {
    privateKey.fill(0);
  }
}

export async function loadIdentity() {
  // Prepare a candidate before opening the database so creation and the first
  // record commit in the same version-change transaction. Only the creator's
  // candidate is used. A missing record in an existing database is an error.
  const initial = await createSealedIdentity();
  const db = await openDatabase(initial);
  try {
    return await unseal(await accessRecord(db));
  } finally {
    db.close();
  }
}

function sameBytes(left, right) {
  if (!(left instanceof Uint8Array) || left.length !== right.length) return false;
  let difference = 0;
  for (let index = 0; index < left.length; index++) difference |= left[index] ^ right[index];
  return difference === 0;
}

function verifyHost(identity, expected, remote) {
  if (!sameBytes(identity.privateKey, expected)) throw new Error('Extension identity changed');
  if (identity.pin && !sameBytes(identity.pin, remote)) throw new Error('Pinned host changed');
}

export async function pinHost(expectedPrivateKey, remote, signal) {
  signal?.throwIfAborted();
  if (!(expectedPrivateKey instanceof Uint8Array) || expectedPrivateKey.length !== 32 ||
      !(remote instanceof Uint8Array) || remote.length !== 32) {
    throw new Error('Invalid pairing key');
  }
  const expected = new Uint8Array(expectedPrivateKey);
  const host = new Uint8Array(remote);
  let db;
  try {
    db = await openDatabase(null);
    const observed = await accessRecord(db, null, signal);
    const identity = await unseal(observed);
    try {
      signal?.throwIfAborted();
      verifyHost(identity, expected, host);
      if (identity.pin) return;
    } finally {
      identity.privateKey.fill(0);
    }
    const plaintext = new Uint8Array(64);
    plaintext.set(expected);
    plaintext.set(host, 32);
    let sealed;
    try {
      sealed = await seal(observed.key, plaintext);
    } finally {
      plaintext.fill(0);
    }

    // Compare and write in one transaction. A competing pin is accepted only
    // after authenticating the committed record and comparing both identities.
    const committed = await accessRecord(db, current => {
      if (sameBytes(current.iv, observed.iv) && sameBytes(current.ciphertext, observed.ciphertext)) {
        return { ...sealed, key: current.key };
      }
    }, signal);
    const winner = await unseal(committed);
    try {
      verifyHost(winner, expected, host);
      if (!winner.pin) throw new Error('Host pin was not committed');
    } finally {
      winner.privateKey.fill(0);
    }
  } finally {
    expected.fill(0);
    db?.close();
  }
}

export async function resetIdentity(signal) {
  signal?.throwIfAborted();
  let db;
  try {
    db = await openDatabase(null);
    const observed = await accessRecord(db, null, signal);
    const current = await unseal(observed);
    let hasPin;
    try {
      hasPin = current.pin !== null;
    } finally {
      current.privateKey.fill(0);
    }
    if (!hasPin) return;
    signal?.throwIfAborted();
    const replacement = await createSealedIdentity();
    await accessRecord(db, record => {
      if (sameBytes(record.iv, observed.iv) && sameBytes(record.ciphertext, observed.ciphertext)) {
        return replacement;
      }
    }, signal);
  } finally {
    db?.close();
  }
}
