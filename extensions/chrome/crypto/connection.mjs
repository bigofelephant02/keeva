import {
  CAPABILITY_MASK, MAX_NOISE_PLAINTEXT_BYTES, MAX_PENDING_REQUESTS,
  REQUEST_LIFETIME_MS, UPLOAD_TIMEOUT_MS,
} from '../protocol.mjs';
import {
  decodeBase64Url, decodeJsonBytes, decodePacket, encodeBase64Url,
  encodeJsonBytes, encodePacket, equalBytes, invalidChannelMessage, isControl,
  nextWebTotpStage, requiredRequestCapabilities, validateWebTotpBegin, validateWebTotpChunk,
} from './codec.mjs';

const ADVERTISED_CAPABILITIES = Uint8Array.of(0, 0, 0, CAPABILITY_MASK);

export class EncryptedConnection {
  constructor({ noise, identity, pair, send, savePin, onState, onEvent, onFailure }) {
    Object.assign(this, { noise, identity, pair, send, savePin, onState, onEvent, onFailure });
    this.phase = 'new';
    this.pending = new Map();
    this.lifetime = new AbortController();
  }

  start() {
    if (this.phase !== 'new') throw invalidChannelMessage();
    this.phase = 'handshake';
    this.write('handshake', ADVERTISED_CAPABILITIES);
  }

  write(kind, bytes) {
    try {
      if (!this.noise || bytes.length > MAX_NOISE_PLAINTEXT_BYTES) throw invalidChannelMessage();
      this.send(encodePacket(kind, this.noise.write(bytes)));
    } catch (error) {
      this.close();
      this.onFailure?.();
      throw error;
    }
  }

  async receive(packet) {
    if (this.receiving) {
      this.close();
      throw invalidChannelMessage();
    }
    this.receiving = true;
    try { await this.readPacket(packet); }
    catch (error) { this.close(); throw error; }
    finally { this.receiving = false; }
  }

  async readPacket(packet) {
    if (this.phase === 'closed') throw invalidChannelMessage();
    const expectedKind = this.phase === 'handshake' ? 'handshake' : 'transport';
    const plain = this.noise.read(decodePacket(packet, expectedKind));
    if (plain.length > MAX_NOISE_PLAINTEXT_BYTES) {
      plain.fill(0);
      throw invalidChannelMessage();
    }
    if (this.phase === 'handshake') return this.handleHandshake(plain);
    const message = decodeJsonBytes(plain);
    if (this.phase === 'ready') return this.deliver(message);
    return this.handleAuthControl(message);
  }

  handleHandshake(plain) {
    if (plain.length !== 4) { plain.fill(0); throw invalidChannelMessage(); }
    this.capabilities = new DataView(plain.buffer, plain.byteOffset, 4).getUint32(0) & CAPABILITY_MASK;
    if (this.identity.pin && !equalBytes(this.identity.pin, this.noise.peer())) throw new Error('hostChanged');
    this.write('handshake', new Uint8Array());
    this.binding = this.noise.finish();
    this.phase = 'auth';
    this.sendJson({ type: 'auth', pinned: this.identity.pin !== null });
  }

  async handleAuthControl(message) {
    if (this.phase === 'auth' && isControl(message, 'auth', 'pinned') && typeof message.pinned === 'boolean') {
      if (this.identity.pin && message.pinned) { this.phase = 'waitingReady'; return; }
      if (!this.pair) throw new Error(this.identity.pin ? 'revoked' : 'unpaired');
      this.pairingId = encodeBase64Url(crypto.getRandomValues(new Uint8Array(16)));
      this.phase = 'pairing';
      this.sendJson({ type: 'pairRequest' });
      this.onState({ status: 'pairing', pairingId: this.pairingId });
      return;
    }
    if (this.phase === 'pairing' && isControl(message, 'paired')) {
      this.phase = 'saving';
      await this.savePin(this.identity.privateKey, this.binding.remote, this.lifetime.signal);
      if (this.phase !== 'saving') throw invalidChannelMessage();
      this.phase = 'waitingReady';
      this.sendJson({ type: 'pairAck' });
      return;
    }
    if (this.phase === 'waitingReady' && isControl(message, 'ready')) {
      this.phase = 'ready';
      this.identity.privateKey.fill(0);
      this.onState({ status: 'ready' });
      return;
    }
    throw invalidChannelMessage();
  }

  cancelPairing(pairingId) {
    if (!['pairing', 'saving'].includes(this.phase) || pairingId !== this.pairingId) return false;
    this.close();
    return true;
  }

  sendJson(message) {
    const plain = encodeJsonBytes(message);
    try { this.write('transport', plain); }
    finally { plain.fill(0); }
  }

  deliver(message) {
    if (message.requestId === undefined) return this.deliverEvent(message);
    decodeBase64Url(message.requestId, 16);
    const request = this.pending.get(message.requestId);
    if (!request) return;
    if (request.kind === 'webTotp') return this.deliverWebTotp(request, message);
    if (!request.responses.includes(message.type) && message.type !== 'error') throw invalidChannelMessage();
    this.pending.delete(message.requestId);
    clearTimeout(request.timeout);
    request.resolve(message);
  }

  deliverEvent(message) {
    if (message.type === 'invalidate') {
      let preserve;
      try {
        decodeBase64Url(message.preserveRequestId, 16);
        const request = this.pending.get(message.preserveRequestId);
        if ((this.capabilities & 16) && request?.kind === 'webTotp' && request.stage !== 'terminal') {
          preserve = message.preserveRequestId;
        }
      } catch { /* An invalid preservation token is a plain invalidation. */ }
      this.rejectAll(preserve);
      this.onEvent(preserve ? { type: 'invalidate', preserveRequestId: preserve } : { type: 'invalidate' });
      return;
    }
    if (message.type !== 'appearance' || !(this.capabilities & 8)) throw invalidChannelMessage();
    this.onEvent(message);
  }

  pruneTerminalPending() {
    if (this.pending.size < MAX_PENDING_REQUESTS) return;
    for (const [id, entry] of this.pending) {
      if (entry.kind === 'webTotp' && entry.stage === 'terminal') {
        this.clearWebTotpTimer(entry);
        entry.terminal = undefined;
        this.pending.delete(id);
        if (this.pending.size < MAX_PENDING_REQUESTS) break;
      }
    }
  }

  request(payload) {
    if (this.phase !== 'ready') throw new Error('Native channel unavailable');
    const { requestId, type } = payload;
    decodeBase64Url(requestId, 16);
    const needed = requiredRequestCapabilities(payload);
    if ((this.capabilities & needed) !== needed) {
      return Promise.resolve({ type: 'error', requestId, code: 'unsupported' });
    }
    this.pruneTerminalPending();
    if (this.pending.has(requestId) || this.pending.size >= MAX_PENDING_REQUESTS) {
      throw new Error('Native channel busy');
    }
    const responses = type === 'release' ? ['released', 'copied', 'confirmOrigin'] : ['candidates', 'locked'];
    return new Promise((resolve, reject) => {
      const timeout = setTimeout(() => {
        try { this.cancel(requestId); } catch { /* Transport closed by write. */ }
      }, REQUEST_LIFETIME_MS);
      this.pending.set(requestId, { resolve, reject, timeout, responses });
      try { this.sendJson(payload); }
      catch (error) { this.pending.delete(requestId); clearTimeout(timeout); reject(error); }
    });
  }

  armWebTotpTimer(request, ms = UPLOAD_TIMEOUT_MS, unref = false) {
    this.clearWebTotpTimer(request);
    const { requestId } = request;
    request.timeout = setTimeout(() => {
      if (request.stage === 'terminal') {
        if (this.pending.get(requestId) === request) {
          this.pending.delete(requestId);
          request.terminal = undefined;
        }
        return;
      }
      try { this.cancel(requestId); } catch { /* Transport closes on write failure. */ }
    }, ms);
    if (unref) request.timeout.unref?.();
  }

  clearWebTotpTimer(request) {
    clearTimeout(request.timeout);
    request.timeout = undefined;
  }

  webTotpBegin(payload) {
    if (this.phase !== 'ready') throw new Error('Native channel unavailable');
    validateWebTotpBegin(payload);
    const { requestId, context, pageUrl, totalBytes, chunkCount, mime } = payload;
    if (!(this.capabilities & 16)) return Promise.resolve({ type: 'error', requestId, code: 'unsupported' });
    this.pruneTerminalPending();
    if (this.pending.has(requestId) || this.pending.size >= MAX_PENDING_REQUESTS) {
      throw new Error('Native channel busy');
    }
    const request = {
      kind: 'webTotp', requestId, stage: 'begin', totalBytes, chunkCount, sentBytes: 0, nextIndex: 0, waiters: [],
    };
    this.armWebTotpTimer(request);
    this.pending.set(requestId, request);
    return this.webTotpStep(request, { type: 'webTotpBegin', requestId, context, pageUrl, totalBytes, chunkCount, mime });
  }

  webTotpChunk(payload) {
    const { requestId, index, data } = payload;
    const request = this.activeWebTotp(requestId);
    request.sentBytes = validateWebTotpChunk(request, index, data);
    request.stage = 'chunk';
    return this.webTotpStep(request, { type: 'webTotpChunk', requestId, index, data });
  }

  webTotpUnlock(payload) {
    const { requestId, context } = payload;
    const request = this.activeWebTotp(requestId);
    if (request.stage !== 'locked' || request.step) throw invalidChannelMessage();
    request.stage = 'unlock';
    this.armWebTotpTimer(request);
    return this.webTotpStep(request, { type: 'unlock', requestId, context });
  }

  awaitWebTotp(requestId) {
    const request = this.activeWebTotp(requestId);
    if (request.terminal) {
      const terminal = request.terminal;
      if (terminal.type === 'error') {
        this.clearWebTotpTimer(request);
        this.pending.delete(requestId);
        request.terminal = undefined;
      }
      return Promise.resolve(terminal);
    }
    return new Promise((resolve, reject) => request.waiters.push({ resolve, reject }));
  }

  webTotpFillResult(payload) {
    const { requestId, filled } = payload;
    const request = this.activeWebTotp(requestId);
    if (typeof filled !== 'boolean' || request.terminal?.type !== 'webTotpReleased') throw invalidChannelMessage();
    this.pending.delete(requestId);
    this.clearWebTotpTimer(request);
    request.terminal = undefined;
    this.sendJson({ type: 'webTotpFillResult', requestId, filled });
  }

  activeWebTotp(requestId) {
    decodeBase64Url(requestId, 16);
    if (this.phase !== 'ready') throw new Error('Native channel unavailable');
    const request = this.pending.get(requestId);
    if (request?.kind !== 'webTotp') throw new Error('Connection request expired');
    return request;
  }

  webTotpStep(request, payload) {
    return new Promise((resolve, reject) => {
      request.step = { resolve, reject };
      try { this.sendJson(payload); }
      catch (error) { this.rejectRequest(payload.requestId, error); }
    });
  }

  deliverWebTotp(request, message) {
    if (request.stage === 'terminal') return;
    if (message.type === 'error' || (message.type === 'webTotpReleased' && request.stage === 'pending')) {
      return this.finishWebTotpTerminal(request, message);
    }
    const next = nextWebTotpStage(request, message);
    if (!next || !request.step) throw invalidChannelMessage();
    if (next.advanceIndex) request.nextIndex++;
    if (next.timer === 'clear') this.clearWebTotpTimer(request);
    else if (next.timer === 'arm') this.armWebTotpTimer(request);
    request.stage = next.stage;
    const step = request.step;
    request.step = undefined;
    step.resolve(message);
  }

  finishWebTotpTerminal(request, message) {
    this.clearWebTotpTimer(request);
    const hadWaiters = Boolean(request.step) || request.waiters.length > 0;
    request.terminal = message;
    request.stage = 'terminal';
    request.step?.resolve(message);
    request.step = undefined;
    for (const waiter of request.waiters) waiter.resolve(message);
    request.waiters = [];
    if (message.type === 'error') {
      if (hadWaiters) {
        this.pending.delete(request.requestId);
        request.terminal = undefined;
      } else {
        this.armWebTotpTimer(request, REQUEST_LIFETIME_MS, true);
      }
    }
  }

  cancel(requestId) {
    decodeBase64Url(requestId, 16);
    this.rejectRequest(requestId, new Error('Cancelled'));
    if (this.phase === 'ready') this.sendJson({ type: 'cancel', requestId });
  }

  rejectRequest(requestId, error) {
    const request = this.pending.get(requestId);
    if (!request) return;
    this.pending.delete(requestId);
    clearTimeout(request.timeout);
    if (request.kind === 'webTotp') {
      request.step?.reject(error);
      request.step = undefined;
      for (const waiter of request.waiters) waiter.reject(error);
      request.waiters = [];
      request.terminal = undefined;
    } else request.reject(error);
  }

  rejectAll(preserveRequestId) {
    for (const requestId of this.pending.keys()) {
      if (requestId !== preserveRequestId) this.rejectRequest(requestId, new Error('Cancelled'));
    }
  }

  close() {
    this.phase = 'closed';
    this.lifetime.abort();
    this.noise = null;
    this.identity.privateKey.fill(0);
    this.rejectAll();
  }
}
