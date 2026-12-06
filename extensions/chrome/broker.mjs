function origin(url) {
  try {
    const parsed = new URL(url);
    return ['https:', 'http:'].includes(parsed.protocol) ? parsed.origin : null;
  } catch {
    return null;
  }
}

export function requestId() {
  const bytes = crypto.getRandomValues(new Uint8Array(16));
  return btoa(String.fromCharCode(...bytes))
    .replaceAll('+', '-')
    .replaceAll('/', '_')
    .replace(/=+$/, '');
}

const fieldsBySet = new Map([
  ['username', ['username']],
  ['password', ['password']],
  ['usernamePassword', ['username', 'password']],
  ['totp', ['totp']],
]);
const cancelled = () => ({ status: 'cancelled' });
const MAX_AGE = 60_000;
const sameContext = (a, b) => b && Object.keys(a).every((key) => a[key] === b[key]);

export function connectionView(state, pair) {
  if (state.status === 'pairing') {
    return pair && state.pairingId
      ? { status: 'pairing', pairingId: state.pairingId }
      : { status: 'unpaired' };
  }
  return { status: state.status };
}

export async function cancelPairing(channel, pairingId) {
  try {
    await channel.cancelPairing({ pairingId });
  } catch {
    // Native approval may have finished before this click reached the worker.
    const state = channel.state;
    if (state.status === 'ready') return { status: 'paired' };
    if (pairingId && state.status === 'pairing' && state.pairingId === pairingId) return state;
  }
  return cancelled();
}

export class AutofillBroker {
  constructor(browser, channel, { onTiming, onWebTotp = () => {} } = {}) {
    this.onTiming = onTiming;
    this.onWebTotp = onWebTotp;
    this.browser = browser;
    this.channel = channel;
    this.requests = new Map();
    this.hints = new Map();
  }

  async context(sender, signal) {
    const tabId = sender.tab?.id;
    const { frameId, documentId } = sender;
    if (
      sender.id !== this.browser.runtime.id ||
      !Number.isInteger(tabId) ||
      !Number.isInteger(frameId) ||
      !documentId
    )
      return null;
    if (signal?.aborted) return null;
    const frameFor = (id) => this.browser.webNavigation.getFrame({ tabId, frameId: id });
    const [tab, top, frame] = await Promise.all([
      this.browser.tabs.get(tabId),
      frameFor(0),
      frameFor(frameId),
    ]);
    if (signal?.aborted) return null;
    const frameOrigin = origin(frame?.url);
    const topOrigin = origin(top?.url);
    if (
      !tab.active ||
      !topOrigin ||
      !frameOrigin ||
      frameOrigin !== sender.origin ||
      origin(sender.url) !== frameOrigin ||
      frame.documentId !== documentId ||
      !top.documentId ||
      frame.documentLifecycle !== 'active' ||
      top.documentLifecycle !== 'active'
    )
      return null;
    if (frameId !== 0) {
      const proof = await this.browser.tabs.sendMessage(
        tabId,
        { action: 'document', op: 'attest' },
        { documentId: top.documentId },
      );
      if (signal?.aborted || proof?.origin !== topOrigin || proof.documentId !== top.documentId) return null;
    }
    return { tabId, frameId, topDocumentId: top.documentId, documentId, frameOrigin, topOrigin };
  }

  drop(req, cancelNative = true) {
    if (this.requests.get(req.key) !== req) return;
    this.requests.delete(req.key);
    clearTimeout(req.timer);
    if (cancelNative) this.channel.cancel?.(req.id)?.catch?.(() => {});
  }

  invalidate(preserveRequestId) {
    if (this.webTotp?.id !== preserveRequestId) this.cancelWebTotp();
    for (const req of this.requests.values()) this.drop(req);
    for (const hint of this.hints.values()) clearTimeout(hint.timer);
    this.hints.clear();
  }

  navigate(tabId, frameId, url) {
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

  async webTarget(target, signal) {
    if (!target || !Number.isInteger(target.tabId) || !Number.isInteger(target.frameId) || !target.documentId)
      return null;
    const frame = await this.browser.webNavigation.getFrame({ tabId: target.tabId, frameId: target.frameId });
    if (signal?.aborted) return null;
    const pageUrl = frame?.url;
    if (typeof pageUrl !== 'string' || pageUrl.length > 2048 || /[\x00-\x1f\x7f-\x9f]/.test(pageUrl)) return null;
    const context = await this.context({
      id: this.browser.runtime.id, tab: { id: target.tabId }, frameId: target.frameId,
      documentId: target.documentId, origin: origin(pageUrl), url: pageUrl,
    }, signal);
    return context ? { context, pageUrl } : null;
  }

  cancelWebTotp(contextKey) {
    const req = this.webTotp;
    if (!req || (contextKey !== undefined && req.contextKey !== contextKey)) return cancelled();
    this.webTotp = undefined;
    clearTimeout(req.timer);
    req.bytes?.fill(0);
    req.bytes = undefined;
    try { this.channel.cancel?.(req.id)?.catch?.(() => {}); } catch { /* Transport ended. */ }
    this.onWebTotp({ status: 'cancelled' });
    return cancelled();
  }

  async beginWebTotp(target, contextKey, { signal } = {}) {
    if (this.webTotp) return { status: 'webTotpError', code: 'busy' };
    let req;
    const onAbort = () => {
      if (req && this.webTotp === req) this.cancelWebTotp(req.contextKey);
    };
    signal?.addEventListener('abort', onAbort, { once: true });
    try {
      if (signal?.aborted) return cancelled();
      const bound = await this.webTarget(target, signal).catch(() => null);
      if (signal?.aborted || !bound) return cancelled();
      if (this.webTotp) return { status: 'webTotpError', code: 'busy' };
      req = { ...bound, target, contextKey, signal, id: requestId(), busy: true };
      this.webTotp = req;
      req.timer = setTimeout(() => this.cancelWebTotp(), 120000);
      req.timer.unref?.();
      const state = await this.channel.connect();
      if (signal?.aborted || this.webTotp !== req) return cancelled();
      if (state.status !== 'ready') {
        this.cancelWebTotp(req.contextKey);
        return this.webView(connectionView(state, false));
      }
      const { capturePage } = await import('./capture.mjs');
      if (signal?.aborted || this.webTotp !== req) return cancelled();
      const tab = await this.browser.tabs.get(target.tabId);
      if (signal?.aborted || this.webTotp !== req) return cancelled();
      const captured = await capturePage(this.browser, tab.windowId);
      req.bytes = captured.bytes;
      if (signal?.aborted || !(await this.webCurrent(req))) return cancelled();
      const reply = await this.channel.webTotpBegin({
        type: 'webTotpBegin', requestId: req.id, context: req.context, pageUrl: req.pageUrl,
        totalBytes: req.bytes.length, chunkCount: captured.chunkCount, mime: captured.mime,
      });
      if (signal?.aborted || this.webTotp !== req) return cancelled();
      if (reply.requestId !== req.id) return this.webError(req, 'unavailable');
      if (reply.type === 'locked') {
        req.locked = true;
        return this.webView({ status: 'webTotpLocked' });
      }
      if (reply.type !== 'webTotpAck' || reply.nextIndex !== 0) return this.webError(req, reply.code);
      return await this.uploadWebTotp(req);
    } catch (error) {
      return req && this.webTotp === req ? this.webError(req, error.code || 'unavailable') : cancelled();
    } finally {
      signal?.removeEventListener('abort', onAbort);
      if (req) {
        req.busy = false;
        if (this.webTotp !== req) { req.bytes?.fill(0); req.bytes = undefined; }
      }
    }
  }

  async unlockWebTotp(contextKey) {
    const req = this.webTotp;
    if (!req || req.contextKey !== contextKey || !req.locked || req.busy) return cancelled();
    req.busy = true;
    try {
      if (!(await this.webCurrent(req))) return cancelled();
      const reply = await this.channel.webTotpUnlock({ type: 'unlock', requestId: req.id, context: req.context });
      if (this.webTotp !== req) return cancelled();
      if (reply.requestId !== req.id) return this.webError(req, 'unavailable');
      if (reply.type === 'locked') return this.webView({ status: 'webTotpLocked' });
      if (reply.type !== 'webTotpReady') return this.webError(req, reply.code);
      req.locked = false;
      return await this.uploadWebTotp(req);
    } catch { return this.webTotp === req ? this.webError(req, 'unavailable') : cancelled(); }
    finally { req.busy = false; }
  }

  webView(view) { this.onWebTotp(view); return view; }

  webError(req, code = 'unavailable') {
    if (this.webTotp === req) this.cancelWebTotp();
    return this.webView({ status: 'webTotpError', code });
  }

  async webCurrent(req, cancelOnMismatch = true) {
    if (this.webTotp !== req) return false;
    const current = await this.webTarget(req.target, req.signal).catch(() => null);
    const valid = !req.signal?.aborted && this.webTotp === req && current && sameContext(req.context, current.context) && current.pageUrl === req.pageUrl;
    if (!valid && cancelOnMismatch && this.webTotp === req) this.cancelWebTotp(req.contextKey);
    return valid;
  }

  async uploadWebTotp(req) {
    const { encodeChunk } = await import('./capture.mjs');
    if (req.signal?.aborted || this.webTotp !== req) return cancelled();
    const chunkCount = Math.ceil(req.bytes.length / 32768);
    try {
      for (let index = 0; index < chunkCount; index++) {
        if (!(await this.webCurrent(req))) return cancelled();
        const data = encodeChunk(req.bytes.subarray(index * 32768, (index + 1) * 32768));
        const reply = await this.channel.webTotpChunk({ type: 'webTotpChunk', requestId: req.id, index, data });
        if (this.webTotp !== req) return cancelled();
        if (reply.requestId !== req.id) return this.webError(req, 'unavailable');
        if (index === chunkCount - 1) {
          if (reply.type !== 'webTotpPending') return this.webError(req, reply.code);
        } else if (reply.type !== 'webTotpAck' || reply.nextIndex !== index + 1) return this.webError(req, reply.code);
      }
      const view = this.webView({ status: 'webTotpPending' });
      void this.finishWebTotp(req);
      return view;
    } finally { req.bytes?.fill(0); req.bytes = undefined; }
  }

  async finishWebTotp(req) {
    try {
      const reply = await this.channel.awaitWebTotp(req.id);
      if (this.webTotp !== req) return;
      if (reply.requestId !== req.id || reply.type !== 'webTotpReleased') {
        this.webError(req, reply.code);
        return;
      }
      const fields = reply.fields;
      let filled = false;
      if (fields && Object.keys(fields).length === 1 && typeof fields.totp === 'string' && /^[0-9]{6,8}$/.test(fields.totp)) {
        const current = await this.webCurrent(req, false);
        if (this.webTotp !== req) return;
        if (current) {
          const result = await this.browser.tabs.sendMessage(req.context.tabId,
            { action: 'document', op: 'fillWebTotp', code: fields.totp },
            { documentId: req.context.documentId }).catch(() => null);
          if (this.webTotp !== req) return;
          const stillCurrent = await this.webCurrent(req, false);
          if (this.webTotp !== req) return;
          filled = result?.filled === true && Boolean(stillCurrent);
        }
      }
      // The authenticated release proves save. Failed fill never requests a second save.
      // Revoked requests cannot publish over a newer binding's global status.
      if (this.webTotp !== req) return;
      this.webView({ status: 'webTotpSaved', filled });
      try { await this.channel.webTotpFillResult({ requestId: req.id, filled }); } catch { /* Save remains successful. */ }
      if (this.webTotp === req) this.webTotp = undefined;
      clearTimeout(req.timer);
    } catch {
      if (this.webTotp === req) this.webError(req, 'unavailable');
    }
  }

  remember(context, ref) {
    if (typeof ref !== 'string' || !ref.length || ref.length > 512) return;
    const { tabId, frameId, frameOrigin } = context;
    clearTimeout(this.hints.get(tabId)?.timer);
    const timer = setTimeout(() => this.hints.delete(tabId), MAX_AGE);
    timer.unref?.();
    this.hints.set(tabId, {
      origin: frameOrigin,
      topOrigin: context.topOrigin,
      frameId,
      ref,
      timer,
      expires: Date.now() + MAX_AGE,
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
    const context = await this.context(sender);
    mark?.('contextMs');
    if (!context) return cancelled();
    const key = `${context.tabId}/${context.frameId}`;
    let req = this.requests.get(key);
    if (msg.op === 'close') {
      if (req?.marker === msg.marker && sameContext(req.context, context)) this.drop(req);
      return cancelled();
    }
    if (
      !fieldsBySet.has(msg.fieldSet) ||
      typeof msg.marker !== 'string' ||
      !msg.marker ||
      msg.marker.length > 128
    )
      return cancelled();
    if (msg.op === 'cancelPairing') return cancelPairing(this.channel, msg.pairingId);
    const intent = msg.intent ?? 'fill';
    if (intent !== 'fill' && !(intent === 'copyTotp' && msg.fieldSet === 'totp')) return cancelled();
    let payload;
    if (msg.op === 'query') {
      if (typeof msg.search !== 'undefined' && (typeof msg.search !== 'string' || msg.search.length > 256))
        return cancelled();
      if (req) this.drop(req);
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
      req = {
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
      req.timer = setTimeout(() => this.drop(req), MAX_AGE);
      req.timer.unref?.();
      payload = { type: 'query', intent, fieldSet: req.fieldSet };
      if (msg.search) payload.search = msg.search;
      if (relayRef && !msg.search) payload.relayRef = relayRef;
    } else {
      if (
        !req ||
        req.busy ||
        !sameContext(req.context, context) ||
        req.marker !== msg.marker ||
        req.fieldSet !== msg.fieldSet ||
        req.intent !== intent
      )
        return cancelled();
      if (msg.op === 'unlock' && req.locked) payload = { type: 'unlock' };
      else if (msg.op === 'release' && req.tokens.has(msg.entryToken)) {
        if (
          msg.confirmationToken !== req.confirm?.token ||
          (req.confirm && req.confirm.entry !== msg.entryToken)
        )
          return cancelled();
        payload = { type: 'release', intent, fieldSet: req.fieldSet, entryToken: msg.entryToken };
        if (req.confirm) payload.confirmationToken = req.confirm.token;
      } else return cancelled();
    }
    req.busy = true;
    try {
      const pair = msg.op === 'query' && msg.pair === true;
      if (timing) timing.reconnected = this.channel.state?.status !== 'ready';
      const state = await this.channel.connect({ pair });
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
      if (reply.type === 'locked') {
        req.locked = true;
        req.tokens.clear();
        return { status: 'locked' };
      }
      if (
        reply.type === 'candidates' &&
        ['query', 'unlock'].includes(payload.type) &&
        Array.isArray(reply.items)
      ) {
        const candidates = reply.items
          .filter(
            (item) =>
              typeof item?.entryToken === 'string' && (req.fieldSet !== 'totp' || item.hasTotp === true),
          )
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
      if (
        payload.type === 'release' &&
        reply.type === 'confirmOrigin' &&
        !req.confirm &&
        reply.frameOrigin === context.frameOrigin &&
        reply.topOrigin === context.topOrigin &&
        typeof reply.confirmationToken === 'string' &&
        reply.confirmationToken
      ) {
        req.confirm = { token: reply.confirmationToken, entry: msg.entryToken };
        return {
          status: 'confirmation',
          targetOrigin: context.frameOrigin,
          topOrigin: context.topOrigin,
          confirmationToken: req.confirm.token,
          entryToken: msg.entryToken,
          intent,
        };
      }
      if (payload.type === 'release' && reply.type === 'copied' && intent === 'copyTotp') {
        this.drop(req, false);
        return { status: 'copied' };
      }
      if (payload.type === 'release' && reply.type === 'released' && intent === 'fill') {
        const wanted = fieldsBySet.get(req.fieldSet);
        const fields = reply.fields;
        if (
          fields &&
          Object.keys(fields).length === wanted.length &&
          wanted.every((name) => typeof fields[name] === 'string')
        ) {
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
    } finally {
      req.busy = false;
    }
  }
}
