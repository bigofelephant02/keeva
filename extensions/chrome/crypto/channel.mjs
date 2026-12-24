import {
  CONNECT_TIMEOUT_MS,
  ENROLLMENT_TIMEOUT_MS,
  EXTENSION_ORIGIN,
  NATIVE_HOST,
} from '../protocol.mjs';
import {EncryptedConnection} from './connection.mjs';
import {loadIdentity, pinHost, resetIdentity} from './identity.mjs';
import {openNoise} from './noise.mjs';

export class NativeChannel {
  #attempt;
  #state = Object.freeze({status: 'offline'});
  #onState;
  #onEvent;

  constructor({onState = () => {}, onEvent = () => {}} = {}) {
    this.#onState = onState;
    this.#onEvent = onEvent;
  }

  get state() { return this.#state; }

  async connect({pair = false, resetHost = false, launch = false} = {}) {
    const current = this.#attempt;
    if (current) {
      if (pair === true) {
        current.pair = true;
        if (current.connection) current.connection.pair = true;
      }
      if (current.settled) return this.state;
      return current.result;
    }
    const shouldResetHost = pair === true && resetHost === true && this.#state.status === 'hostChanged';
    const attempt = {
      pair: pair === true, resetHost: shouldResetHost, launch: launch === true,
      awaitingLaunch: launch === true, receivedNoiseFrame: false, queued: 0, queue: Promise.resolve(),
    };
    attempt.result = new Promise(resolve => { attempt.resolve = resolve; });
    this.#attempt = attempt;
    this.#timeout(attempt, CONNECT_TIMEOUT_MS);
    this.#open(attempt).catch(() => this.#end(attempt, 'unavailable'));
    return attempt.result;
  }

  async #open(attempt) {
    if (chrome.runtime.getURL('') !== EXTENSION_ORIGIN) throw new Error('Unexpected extension origin');
    // 兼容 Chrome 111–139；Chrome 140+ 继续把本地设置限制为仅受信任扩展上下文读取。
    if (typeof chrome.storage.local.setAccessLevel === 'function') {
      await chrome.storage.local.setAccessLevel({accessLevel: 'TRUSTED_CONTEXTS'});
    }
    if (this.#attempt !== attempt) return;
    if (attempt.resetHost) {
      attempt.resetAbort = new AbortController();
      await resetIdentity(attempt.resetAbort.signal);
      if (this.#attempt !== attempt) return;
    }
    const identity = await loadIdentity();
    attempt.identity = identity;
    if (this.#attempt !== attempt) {
      identity.privateKey.fill(0);
      return;
    }
    if (!identity.pin && !attempt.pair) {
      this.#end(attempt, 'pairing');
      return;
    }
    const noise = await openNoise(identity.privateKey);
    if (this.#attempt !== attempt) return;
    let port;
    try {
      port = chrome.runtime.connectNative(NATIVE_HOST);
    } catch {
      this.#end(attempt, 'offline');
      return;
    }
    attempt.port = port;
    const connection = new EncryptedConnection({
      noise, identity, pair: attempt.pair, send: frame => port.postMessage(frame), savePin: pinHost,
      onState: state => this.#notify(attempt, state), onEvent: event => this.#onEvent(event),
      onFailure: () => this.#end(attempt, 'unavailable'),
    });
    attempt.connection = connection;
    port.onDisconnect.addListener(() => {
      // Chrome supplies lastError only for the lifetime of this callback.
      const message = chrome.runtime.lastError?.message || '';
      this.#end(attempt, !attempt.receivedNoiseFrame && /native messaging host not found/i.test(message)
        ? 'hostMissing' : 'offline');
    });
    port.onMessage.addListener(frame => {
      if (this.#attempt !== attempt) return;
      if (!attempt.receivedNoiseFrame && frame && typeof frame === 'object' && !Array.isArray(frame) &&
          Object.keys(frame).length === 3 && frame.v === 1 && frame.kind === 'hostStatus' &&
          typeof frame.reason === 'string') {
        if (['appNotRunning', 'serviceDisabled', 'launchFailed'].includes(frame.reason)) {
          this.#end(attempt, frame.reason === 'launchFailed' ? 'offline' : frame.reason);
          return;
        }
        if (frame.reason === 'ready' && attempt.awaitingLaunch) {
          attempt.awaitingLaunch = false;
          connection.start();
          return;
        }
      }
      if (++attempt.queued > 16) {
        this.#end(attempt, 'unavailable');
        return;
      }
      // Pairing includes asynchronous WebCrypto and IndexedDB calls. Preserve
      // the native port's FIFO order across both operations and Noise nonces.
      attempt.receivedNoiseFrame = true;
      attempt.queue = attempt.queue.then(async () => {
        if (this.#attempt !== attempt) return;
        attempt.queued--;
        await connection.receive(frame);
      }).catch(error => this.#end(
        attempt,
        error.message === 'revoked' || error.message === 'hostChanged' ? error.message : 'unavailable',
      ));
    });
    if (attempt.launch) {
      try { port.postMessage({v: 1, kind: 'launch'}); }
      catch { this.#end(attempt, 'offline'); }
    } else {
      connection.start();
    }
  }

  #notify(attempt, state) {
    if (this.#attempt !== attempt) return;
    if (state.status === 'ready') clearTimeout(attempt.timer);
    if (state.status === 'pairing' && state.pairingId) this.#timeout(attempt, ENROLLMENT_TIMEOUT_MS);
    this.#publish(attempt, state);
  }

  #publish(attempt, state) {
    this.#state = Object.freeze({...state});
    attempt.settled = true;
    attempt.resolve(this.state);
    this.#onState(this.state);
  }

  #timeout(attempt, ms) {
    clearTimeout(attempt.timer);
    attempt.timer = setTimeout(() => this.#end(attempt, 'unavailable'), ms);
  }

  #end(attempt, status) {
    if (this.#attempt !== attempt) return;
    this.#attempt = undefined;
    clearTimeout(attempt.timer);
    attempt.resetAbort?.abort();
    attempt.connection?.close();
    attempt.identity?.privateKey.fill(0);
    try { attempt.port?.disconnect(); } catch { /* Port already closed. */ }
    this.#publish(attempt, {status});
  }

  cancelPairing({pairingId} = {}) {
    const attempt = this.#attempt;
    if (!attempt?.connection?.cancelPairing(pairingId)) throw new Error('Connection request expired');
    this.#end(attempt, 'pairing');
    return this.state;
  }

  #readyConnection() {
    const connection = this.#attempt?.connection;
    if (!connection || this.state.status !== 'ready') throw new Error('Native channel unavailable');
    return connection;
  }

  async request(payload) { return this.#readyConnection().request(payload); }
  async webTotpBegin(payload) { return this.#readyConnection().webTotpBegin(payload); }
  async webTotpChunk(payload) { return this.#readyConnection().webTotpChunk(payload); }
  async webTotpUnlock(payload) { return this.#readyConnection().webTotpUnlock(payload); }
  async awaitWebTotp(requestId) { return this.#readyConnection().awaitWebTotp(requestId); }
  async webTotpFillResult(payload) { return this.#readyConnection().webTotpFillResult(payload); }
  async passkeyAssertQuery(payload) { return this.#readyConnection().passkeyAssertQuery(payload); }
  async passkeyAssertSign(payload) { return this.#readyConnection().passkeyAssertSign(payload); }
  async passkeyCreateBegin(payload) { return this.#readyConnection().passkeyCreateBegin(payload); }
  async passkeyUnlock(payload) { return this.#readyConnection().passkeyUnlock(payload); }
  async awaitPasskey(requestId) { return this.#readyConnection().awaitPasskey(requestId); }

  async cancel(requestId) {
    this.#attempt?.connection?.cancel(requestId);
  }
}
