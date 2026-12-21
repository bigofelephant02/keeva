import { FIELDS_BY_SET, REQUEST_LIFETIME_MS } from './protocol.mjs';
import { WebTotpBroker } from './web_totp_broker.mjs';
import { PasskeyBroker } from './passkey_broker.mjs';
import {
  cancelPairing,
  cancelled,
  connectionView,
  origin,
  requestId,
  resolveSenderContext,
  resolveSenderContextDetailed,
  sameContext,
} from './broker_context.mjs';

export { cancelPairing, connectionView };

export class AutofillBroker {
  constructor(browser, channel, { onTiming, onWebTotp = () => {} } = {}) {
    this.onTiming = onTiming;
    this.onWebTotp = onWebTotp;
    this.browser = browser;
    this.channel = channel;
    this.passkeyBroker = new PasskeyBroker(browser, channel);
    this.requests = new Map();
    this.hints = new Map();
    this.webTotpBroker = new WebTotpBroker(browser, channel, {
      onWebTotp,
      resolveContext: (sender, signal) => this.context(sender, signal),
      makeRequestId: requestId,
      connectionView,
    });
  }

  attachPasskey(port) { return this.passkeyBroker.attach(port); }

  get webTotp() {
    return this.webTotpBroker.webTotp;
  }

  set webTotp(value) {
    this.webTotpBroker.webTotp = value;
  }

  context(sender, signal) {
    return resolveSenderContext(this.browser, sender, signal);
  }

  async contextResult(sender, signal) {
    return resolveSenderContextDetailed(this.browser, sender, signal);
  }

  drop(req, cancelNative = true) {
    if (this.requests.get(req.key) !== req) return;
    this.requests.delete(req.key);
    clearTimeout(req.timer);
    if (cancelNative) this.channel.cancel?.(req.id)?.catch?.(() => {});
  }

  invalidate(preserveRequestId) {
    this.passkeyBroker.invalidate(preserveRequestId);
    if (this.webTotp?.id !== preserveRequestId) this.cancelWebTotp();
    for (const req of this.requests.values()) this.drop(req);
    for (const hint of this.hints.values()) clearTimeout(hint.timer);
    this.hints.clear();
  }

  navigate(tabId, frameId, url) {
    this.passkeyBroker.navigate(tabId, frameId);
    const binding = this.webTotp;
    if (binding?.context.tabId === tabId && (!frameId || frameId === binding.context.frameId))
      this.cancelWebTotp();
    for (const req of this.requests.values()) {
      if (req.context.tabId === tabId && (!frameId || frameId === req.context.frameId)) this.drop(req);
    }
    const hint = this.hints.get(tabId);
    if (
      hint &&
      ((!frameId && origin(url) !== hint.topOrigin) ||
        (frameId === hint.frameId && origin(url) !== hint.origin))
    ) {
      clearTimeout(hint.timer);
      this.hints.delete(tabId);
    }
  }

  activeWebTotpView(contextKey) {
    return this.webTotpBroker.activeView(contextKey);
  }

  cancelWebTotp(contextKey) {
    return this.webTotpBroker.cancel(contextKey);
  }

  beginWebTotp(target, contextKey, options) {
    return this.webTotpBroker.begin(target, contextKey, options);
  }

  beginWebTotpElement(sender, contextKey, imageDataUrl, options) {
    return this.webTotpBroker.beginElement(sender, contextKey, imageDataUrl, options);
  }

  unlockWebTotp(contextKey) {
    return this.webTotpBroker.unlock(contextKey);
  }

  remember(context, ref) {
    if (typeof ref !== 'string' || !ref.length || ref.length > 512) return;
    const { tabId, frameId, frameOrigin } = context;
    clearTimeout(this.hints.get(tabId)?.timer);
    const timer = setTimeout(() => this.hints.delete(tabId), REQUEST_LIFETIME_MS);
    timer.unref?.();
    this.hints.set(tabId, {
      origin: frameOrigin,
      topOrigin: context.topOrigin,
      frameId,
      ref,
      timer,
      expires: Date.now() + REQUEST_LIFETIME_MS,
    });
  }

  async handle(sender, msg) {
    if (!this.onTiming || !['query', 'release', 'unlock'].includes(msg.op)) {
      return this.#handle(sender, msg);
    }
    const now = () => globalThis.performance?.now?.() ?? Date.now();
    const elapsed = (start, end) => Math.max(0, Math.round(end - start));
    const start = now();
    let previous = start;
    const timing = {
      op: msg.op, status: 'error', reconnected: false, totalMs: 0,
      contextMs: null, connectMs: null, validateMs: null, nativeMs: null, applyMs: null,
    };
    const mark = (stage) => {
      const end = now();
      timing[stage] = elapsed(previous, end);
      previous = end;
    };
    try {
      const view = await this.#handle(sender, msg, mark, timing);
      timing.status = view.status;
      return view;
    } finally {
      timing.totalMs = elapsed(start, now());
      this.onTiming(timing);
    }
  }

  async #handle(sender, msg, mark, timing) {
    const resolved = await this.contextResult(sender);
    mark?.('contextMs');
    if (!resolved.context) {
      return resolved.reason === 'reloadRequired' && msg.op === 'query'
        ? { status: 'reloadRequired' }
        : cancelled();
    }
    const context = resolved.context;
    const key = `${context.tabId}/${context.frameId}`;
    if (msg.op === 'close') {
      const existing = this.requests.get(key);
      if (existing?.marker === msg.marker && sameContext(existing.context, context)) this.drop(existing);
      return cancelled();
    }
    if (
      !Object.hasOwn(FIELDS_BY_SET, msg.fieldSet) ||
      typeof msg.marker !== 'string' ||
      !msg.marker ||
      msg.marker.length > 128
    )
      return cancelled();
    if (msg.op === 'cancelPairing') return cancelPairing(this.channel, msg.pairingId);
    const intent = msg.intent ?? 'fill';
    if (intent !== 'fill' && !(intent === 'copyTotp' && msg.fieldSet === 'totp')) return cancelled();
    const prepared =
      msg.op === 'query'
        ? this.#prepareQuery(context, key, msg, intent)
        : this.#prepareFollowUp(context, key, msg, intent);
    if (!prepared) return cancelled();
    const pair = msg.op === 'query' && msg.pair === true;
    const resetHost = pair && msg.resetHost === true;
    const launch = msg.op === 'query' && msg.launch === true;
    return this.#executeRequest(sender, context, key, prepared.req, prepared.payload, pair, resetHost, launch, msg, mark, timing);
  }

  #prepareQuery(context, key, msg, intent) {
    if (typeof msg.search !== 'undefined' && (typeof msg.search !== 'string' || msg.search.length > 256))
      return null;
    const existing = this.requests.get(key);
    if (existing) this.drop(existing);
    const hint = this.hints.get(context.tabId);
    if (
      hint &&
      (hint.origin !== context.frameOrigin ||
        hint.topOrigin !== context.topOrigin ||
        Date.now() >= hint.expires)
    ) {
      clearTimeout(hint.timer);
      this.hints.delete(context.tabId);
    }
    const relayRef = this.hints.get(context.tabId)?.ref;
    const req = {
      id: requestId(),
      key,
      context,
      marker: msg.marker,
      fieldSet: msg.fieldSet,
      intent,
      relayRef,
      tokens: new Set(),
      busy: false,
    };
    this.requests.set(key, req);
    req.timer = setTimeout(() => this.drop(req), REQUEST_LIFETIME_MS);
    req.timer.unref?.();
    const payload = { type: 'query', intent, fieldSet: req.fieldSet };
    if (msg.search) payload.search = msg.search;
    if (relayRef && !msg.search) payload.relayRef = relayRef;
    return { req, payload };
  }

  #prepareFollowUp(context, key, msg, intent) {
    const req = this.requests.get(key);
    const allowTotpCopy = msg.op === 'release' && req?.fieldSet === 'totp' && req.intent === 'fill' && intent === 'copyTotp';
    if (
      !req ||
      req.busy ||
      !sameContext(req.context, context) ||
      req.marker !== msg.marker ||
      req.fieldSet !== msg.fieldSet ||
      (req.intent !== intent && !allowTotpCopy)
    )
      return null;
    if (msg.op === 'unlock' && req.locked) return { req, payload: { type: 'unlock' } };
    if (msg.op === 'release' && req.tokens.has(msg.entryToken)) {
      if (
        msg.confirmationToken !== req.confirm?.token ||
        (req.confirm && req.confirm.entry !== msg.entryToken)
      )
        return null;
      const payload = { type: 'release', intent, fieldSet: req.fieldSet, entryToken: msg.entryToken };
      if (req.confirm) payload.confirmationToken = req.confirm.token;
      return { req, payload };
    }
    return null;
  }

  async #executeRequest(sender, context, key, req, payload, pair, resetHost, launch, msg, mark, timing) {
    req.busy = true;
    try {
      if (timing) timing.reconnected = this.channel.state?.status !== 'ready';
      const state = await this.channel.connect({ pair, ...(resetHost ? { resetHost: true } : {}),
        ...(launch ? { launch: true } : {}) });
      mark?.('connectMs');
      if (state.status !== 'ready') {
        this.drop(req, false);
        return connectionView(state, pair);
      }
      const current = async () =>
        sameContext(context, await this.context(sender)) && this.requests.get(key) === req;
      const toDocument = (op, extra = {}) =>
        this.browser.tabs.sendMessage(
          context.tabId,
          { action: 'document', op, marker: req.marker, fieldSet: req.fieldSet, ...extra },
          { documentId: context.documentId },
        );
      const valid = (await toDocument('validate'))?.valid && (await current());
      mark?.('validateMs');
      if (!valid) return cancelled();
      const reply = await this.channel.request({ ...payload, requestId: req.id, context });
      const validReply = reply?.requestId === req.id && (await current());
      mark?.('nativeMs');
      if (!validReply) return cancelled();
      return await this.#applyReply(context, req, payload, msg, reply, toDocument, current, mark);
    } finally {
      req.busy = false;
    }
  }

  async #applyReply(context, req, payload, msg, reply, toDocument, current, mark) {
    if (reply.type === 'locked') {
      req.locked = true;
      req.tokens.clear();
      return { status: 'locked' };
    }
    if (reply.type === 'candidates' && ['query', 'unlock'].includes(payload.type) && Array.isArray(reply.items)) {
      return this.#candidatesView(context, req, reply);
    }
    if (
      payload.type === 'release' &&
      reply.type === 'confirmOrigin' &&
      !req.confirm &&
      reply.frameOrigin === context.frameOrigin &&
      reply.topOrigin === context.topOrigin &&
      typeof reply.confirmationToken === 'string' &&
      reply.confirmationToken
    ) {
      req.intent = payload.intent;
      req.confirm = { token: reply.confirmationToken, entry: msg.entryToken };
      return {
        status: 'confirmation',
        targetOrigin: context.frameOrigin,
        topOrigin: context.topOrigin,
        confirmationToken: req.confirm.token,
        entryToken: msg.entryToken,
        intent: req.intent,
      };
    }
    if (payload.type === 'release' && reply.type === 'copied' && payload.intent === 'copyTotp') {
      this.drop(req, false);
      return { status: 'copied' };
    }
    if (payload.type === 'release' && reply.type === 'released' && payload.intent === 'fill') {
      const wanted = FIELDS_BY_SET[req.fieldSet];
      const fields = reply.fields;
      if (fields && Object.keys(fields).length === wanted.length && wanted.every((n) => typeof fields[n] === 'string')) {
        const applied = await toDocument('apply', { fields });
        const filled = applied?.valid && (await current());
        mark?.('applyMs');
        if (filled) {
          this.remember(context, reply.relayRef);
          this.drop(req, false);
          return { status: 'filled' };
        }
      }
    }
    this.drop(req, false);
    return ['busy', 'unavailable', 'unsupported', 'denied'].includes(reply.code)
      ? { status: reply.code }
      : cancelled();
  }

  #candidatesView(context, req, reply) {
    const candidates = reply.items
      .filter((item) => typeof item?.entryToken === 'string' && (req.fieldSet !== 'totp' || item.hasTotp === true))
      .map(({ entryToken, title, username, hasTotp, matchLevel }) => ({
        entryToken,
        title,
        username,
        hasTotp,
        matchLevel,
      }));
    req.tokens = new Set(candidates.map((item) => item.entryToken));
    req.locked = false;
    return {
      status: 'ready',
      candidates,
      origin: context.frameOrigin,
      ...(req.relayRef && req.tokens.has(reply.relayEntryToken)
        ? { relayEntryToken: reply.relayEntryToken }
        : {}),
    };
  }
}
