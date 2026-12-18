import { MAX_NOISE_BYTES } from '../protocol.mjs';

const empty = new Uint8Array();
let modulePromise;
let qrInstancePromise;

function loadNoiseModule() {
  if (!modulePromise) {
    const pending = (async () => {
      const resource = await fetch(new URL('./noise.wasm', import.meta.url), { redirect: 'error' });
      if (!resource.ok) throw new Error('Noise module unavailable');
      if (typeof WebAssembly.compileStreaming === 'function' && typeof resource.clone === 'function') {
        try {
          return await WebAssembly.compileStreaming(resource.clone());
        } catch {
          // Fall back when the host response lacks application/wasm MIME (e.g. test fixtures).
        }
      }
      return WebAssembly.compile(await resource.arrayBuffer());
    })().catch((error) => {
      if (modulePromise === pending) modulePromise = undefined;
      throw error;
    });
    modulePromise = pending;
  }
  return modulePromise;
}

async function instantiateModule() {
  const module = await loadNoiseModule();
  let api;
  const instance = await WebAssembly.instantiate(module, {
    webcrypto: {
      fill_random(address, length) {
        try {
          crypto.getRandomValues(new Uint8Array(api.memory.buffer, address, length));
          return 0;
        } catch {
          return -1;
        }
      },
    },
  });
  api = instance.exports;
  return api;
}

function loadQrInstance() {
  if (!qrInstancePromise) {
    const pending = instantiateModule().catch((error) => {
      if (qrInstancePromise === pending) qrInstancePromise = undefined;
      throw error;
    });
    qrInstancePromise = pending;
  }
  return qrInstancePromise;
}

export async function probeTotpQr(luma, width, height) {
  if (
    !(luma instanceof Uint8Array) ||
    !Number.isInteger(width) ||
    !Number.isInteger(height) ||
    width < 16 ||
    width > 320 ||
    height < 16 ||
    height > 320 ||
    luma.length !== width * height
  ) {
    return false;
  }
  const api = await loadQrInstance();
  const inputPtr = api.qr_input();
  try {
    new Uint8Array(api.memory.buffer, inputPtr, luma.length).set(luma);
    return api.probe_totp_qr(width, height) === 1;
  } finally {
    new Uint8Array(api.memory.buffer, inputPtr, luma.length).fill(0);
  }
}

// Each connection owns its Wasm memory, handshake transcript and transport nonces.
export async function openNoise(privateKey) {
  if (!(privateKey instanceof Uint8Array) || privateKey.length !== 32) {
    throw new TypeError('Noise requires a 32-byte private key');
  }
  let api = await instantiateModule();
  const input = api.noise_input();
  const output = api.noise_output();

  function call(operation, bytes = empty) {
    if (!api) throw new Error('Noise connection closed');
    if (!(bytes instanceof Uint8Array) || bytes.length > MAX_NOISE_BYTES) {
      throw new RangeError('Invalid Noise packet');
    }
    const memory = api.memory;
    let length = -1;
    try {
      new Uint8Array(memory.buffer, input, bytes.length).set(bytes);
      length = api[operation](bytes.length);
      if (length < 0) throw new Error('Noise operation failed');
      return new Uint8Array(memory.buffer, output, length).slice();
    } catch (error) {
      api = null;
      throw error;
    } finally {
      // The allocator may grow memory during the call. Recreate views after it returns.
      new Uint8Array(memory.buffer, input, bytes.length).fill(0);
      new Uint8Array(memory.buffer, output, length < 0 ? MAX_NOISE_BYTES : length).fill(0);
    }
  }

  call('noise_open', privateKey);
  return {
    write(bytes) { return call('noise_write', bytes); },
    read(bytes) { return call('noise_read', bytes); },
    peer() { return call('noise_peer'); },
    finish() {
      const result = call('noise_finish');
      return { remote: result.slice(0, 32), hash: result.slice(32) };
    },
  };
}
