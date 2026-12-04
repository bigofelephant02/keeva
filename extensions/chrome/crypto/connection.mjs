const MAX_NOISE_BYTES = 65535;
const advertised = Uint8Array.of(0, 0, 0, 15);
const utf8 = new TextEncoder();
const decodeUtf8 = new TextDecoder('utf-8', {fatal: true, ignoreBOM: true});
const invalid = () => new Error('Invalid native channel message');
const equal = (a, b) => a.length === b.length && a.every((byte, i) => byte === b[i]);

function encode(bytes) {
  let binary = '';
  for (let offset = 0; offset < bytes.length; offset += 8192) {
    binary += String.fromCharCode(...bytes.subarray(offset, offset + 8192));
  }
  return btoa(binary).replaceAll('+', '-').replaceAll('/', '_').replace(/=+$/, '');
}

function decode(value, size) {
  if (typeof value !== 'string' || value.length > 87380 || !/^[\w-]+$/.test(value)) throw invalid();
  const binary = atob(value.replaceAll('-', '+').replaceAll('_', '/'));
  const bytes = Uint8Array.from(binary, ch => ch.charCodeAt(0));
  if ((size !== undefined && bytes.length !== size) || encode(bytes) !== value) throw invalid();
  return bytes;
}

function isControl(message, type, field) {
  return message.type === type && Object.keys(message).length === (field ? 2 : 1) && (!field || Object.hasOwn(message, field));
}

export class EncryptedConnection {
  constructor({noise, identity, pair, send, savePin, onState, onEvent, onFailure}) {
    Object.assign(this, {noise, identity, pair, send, savePin, onState, onEvent, onFailure});
    this.phase = 'new';
    this.pending = new Map();
    this.lifetime = new AbortController();
  }

  start() {
    if (this.phase !== 'new') throw invalid();
    this.phase = 'handshake';
    this.write('handshake', advertised);
  }

  write(kind, bytes) {
    try {
      if (!this.noise || bytes.length > MAX_NOISE_BYTES - 16) throw invalid();
      this.send({v: 1, kind, body: encode(this.noise.write(bytes))});
    } catch (error) {
      this.close();
      this.onFailure?.();
      throw error;
    }
  }

  async receive(packet) {
    if (this.receiving) {
      this.close();
      throw invalid();
    }
    this.receiving = true;
    try {
      await this.readPacket(packet);
    } catch (error) {
      this.close();
      throw error;
    } finally {
      this.receiving = false;
    }
  }

  async readPacket(packet) {
    if (this.phase === 'closed' || !packet || Object.keys(packet).length !== 3 || packet.v !== 1) throw invalid();
    if (packet.kind !== (this.phase === 'handshake' ? 'handshake' : 'transport')) throw invalid();
    const plain = this.noise.read(decode(packet.body));
    if (this.phase === 'handshake') {
      if (plain.length !== 4) throw invalid();
      this.capabilities = new DataView(plain.buffer, plain.byteOffset, 4).getUint32(0) & 15;
      if (this.identity.pin && !equal(this.identity.pin, this.noise.peer())) {
        throw new Error('revoked');
      }
      this.write('handshake', new Uint8Array());
      this.binding = this.noise.finish();
      this.phase = 'auth';
      this.sendJson({type: 'auth', pinned: this.identity.pin !== null});
      return;
    }
    let message;
    try {
      message = JSON.parse(decodeUtf8.decode(plain));
    } finally {
      plain.fill(0);
    }
    if (message === null || typeof message !== 'object' || Array.isArray(message)) throw invalid();
    if (this.phase === 'ready') return this.deliver(message);
    if (this.phase === 'auth' && isControl(message, 'auth', 'pinned') && typeof message.pinned === 'boolean') {
      if (this.identity.pin && message.pinned) {
        this.phase = 'waitingReady';
        return;
      }
      if (!this.pair) throw new Error(this.identity.pin ? 'revoked' : 'unpaired');
      this.pairingId = encode(crypto.getRandomValues(new Uint8Array(16)));
      this.phase = 'pairing';
      this.sendJson({type: 'pairRequest'});
      this.onState({status: 'pairing', pairingId: this.pairingId});
      return;
    }
    if (this.phase === 'pairing' && isControl(message, 'paired')) {
      this.phase = 'saving';
      await this.savePin(this.identity.privateKey, this.binding.remote, this.lifetime.signal);
      if (this.phase !== 'saving') throw invalid();
      this.phase = 'waitingReady';
      this.sendJson({type: 'pairAck'});
      return;
    }
    if (this.phase === 'waitingReady' && isControl(message, 'ready')) {
      this.phase = 'ready';
      this.identity.privateKey.fill(0);
      this.onState({status: 'ready'});
      return;
    }
    throw invalid();
  }

  cancelPairing(pairingId) {
    if (!['pairing', 'saving'].includes(this.phase) || pairingId !== this.pairingId) return false;
    this.close();
    return true;
  }

  sendJson(message) {
    const plain = utf8.encode(JSON.stringify(message));
    try {
      this.write('transport', plain);
    } finally {
      plain.fill(0);
    }
  }

  deliver(message) {
    if (message.requestId === undefined) {
      if (message.type === 'invalidate') this.rejectAll();
      else if (message.type !== 'appearance' || !(this.capabilities & 8)) throw invalid();
      this.onEvent(message);
      return;
    }
    decode(message.requestId, 16);
    const request = this.pending.get(message.requestId);
    if (!request) return;
    if (!request.responses.includes(message.type) && message.type !== 'error') throw invalid();
    this.pending.delete(message.requestId);
    clearTimeout(request.timeout);
    request.resolve(message);
  }

  request(payload) {
    if (this.phase !== 'ready') throw new Error('Native channel unavailable');
    const {requestId, type} = payload;
    decode(requestId, 16);
    const release = type === 'release';
    let needed = release ? 2 : 1;
    if (payload.fieldSet === 'totp' || payload.intent === 'copyTotp') needed |= 4;
    if (!release && type !== 'query' && type !== 'unlock') throw invalid();
    if ((this.capabilities & needed) !== needed) return Promise.resolve({type: 'error', requestId, code: 'unsupported'});
    if (this.pending.has(requestId) || this.pending.size >= 64) throw new Error('Native channel busy');
    const responses = release ? ['released', 'copied', 'confirmOrigin'] : ['candidates', 'locked'];
    return new Promise((resolve, reject) => {
      const timeout = setTimeout(() => {
        try { this.cancel(requestId); } catch { /* Transport closed by write. */ }
      }, 90000);
      this.pending.set(requestId, {resolve, reject, timeout, responses});
      try {
        this.sendJson(payload);
      } catch (error) {
        this.pending.delete(requestId);
        clearTimeout(timeout);
        reject(error);
      }
    });
  }

  cancel(requestId) {
    decode(requestId, 16);
    if (this.phase !== 'ready') return;
    const request = this.pending.get(requestId);
    if (request) {
      this.pending.delete(requestId);
      clearTimeout(request.timeout);
      request.reject(new Error('Cancelled'));
    }
    this.sendJson({type: 'cancel', requestId});
  }

  rejectAll() {
    for (const request of this.pending.values()) {
      clearTimeout(request.timeout);
      request.reject(new Error('Cancelled'));
    }
    this.pending.clear();
  }

  close() {
    this.phase = 'closed';
    this.lifetime.abort();
    this.noise = null;
    this.identity.privateKey.fill(0);
    this.rejectAll();
  }
}
