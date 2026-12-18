import {
  CHUNK_BYTES,
  UPLOAD_TIMEOUT_MS,
  isValidPageUrl,
  isValidTotpCode,
} from './protocol.mjs';
import { cancelled, sameContext } from './broker_context.mjs';

const NON_TERMINAL_WEB_TOTP = new Set(['webTotpUploading', 'webTotpLocked', 'webTotpPending']);

export class WebTotpBroker {
  constructor(browser, channel, { onWebTotp = () => {}, resolveContext, makeRequestId, connectionView }) {
    this.browser = browser;
    this.channel = channel;
    this.onWebTotp = onWebTotp;
    this.resolveContext = resolveContext;
    this.makeRequestId = makeRequestId;
    this.connectionView = connectionView;
    this.webTotp = undefined;
  }

  activeView(contextKey) {
    const req = this.webTotp;
    const view = req?.view;
    if (!view || !NON_TERMINAL_WEB_TOTP.has(view.status)) return null;
    if (contextKey !== undefined) req.contextKeys?.add(contextKey);
    return { ...view };
  }

  clearTimer(req) {
    clearTimeout(req.timer);
    req.timer = undefined;
  }

  armUploadTimer(req) {
    if (req.timer) return;
    req.timer = setTimeout(() => {
      if (this.webTotp === req) this.cancel();
    }, UPLOAD_TIMEOUT_MS);
    req.timer.unref?.();
  }

  async target(target, signal) {
    if (!target || !Number.isInteger(target.tabId) || !Number.isInteger(target.frameId) || !target.documentId)
      return null;
    const frame = await this.browser.webNavigation.getFrame({ tabId: target.tabId, frameId: target.frameId });
    if (signal?.aborted) return null;
    const pageUrl = frame?.url;
    if (!isValidPageUrl(pageUrl)) return null;
    const proof = await this.browser.tabs
      .sendMessage(target.tabId, { action: 'document', op: 'attest' }, { documentId: target.documentId })
      .catch(() => null);
    if (
      signal?.aborted ||
      !proof ||
      typeof proof.origin !== 'string' ||
      proof.origin === 'null' ||
      proof.documentId !== target.documentId ||
      (proof.frameId !== undefined && proof.frameId !== target.frameId)
    )
      return null;
    const context = await this.resolveContext({
      id: this.browser.runtime.id,
      tab: { id: target.tabId },
      frameId: target.frameId,
      documentId: target.documentId,
      origin: proof.origin,
      url: proof.url ?? pageUrl,
    }, signal);
    return context ? { context, pageUrl } : null;
  }

  cancel(contextKey) {
    const req = this.webTotp;
    if (!req || (contextKey !== undefined && !req.contextKeys?.has(contextKey))) return cancelled();
    this.webTotp = undefined;
    req.view = undefined;
    this.clearTimer(req);
    req.bytes?.fill(0);
    req.bytes = undefined;
    try { this.channel.cancel?.(req.id)?.catch?.(() => {}); } catch { /* Transport ended. */ }
    this.onWebTotp({ status: 'cancelled' });
    return cancelled();
  }

  async begin(target, contextKey, { signal } = {}) {
    return this.#startFlow(
      () => this.target(target, signal).catch(() => null),
      async (req) => {
        const { capturePage } = await import('./capture.mjs');
        if (signal?.aborted || this.webTotp !== req) return null;
        const tab = await this.browser.tabs.get(req.target.tabId);
        if (signal?.aborted || this.webTotp !== req) return null;
        return await capturePage(this.browser, tab.windowId);
      },
      contextKey,
      signal,
    );
  }

  async beginElement(sender, contextKey, imageDataUrl, { signal } = {}) {
    if (typeof contextKey !== 'string' || !contextKey || contextKey.length > 128 || typeof imageDataUrl !== 'string') {
      return cancelled();
    }
    return this.#startFlow(
      async () => {
        const context = await this.resolveContext(sender, signal).catch(() => null);
        if (signal?.aborted || !context) return null;
        const target = { tabId: context.tabId, frameId: context.frameId, documentId: context.documentId };
        const bound = await this.target(target, signal).catch(() => null);
        if (signal?.aborted || !bound) return null;
        return { ...bound, target };
      },
      async (req) => {
        const { captureElementPng } = await import('./capture.mjs');
        if (signal?.aborted || this.webTotp !== req) return null;
        return await captureElementPng(imageDataUrl);
      },
      contextKey,
      signal,
    );
  }

  async #startFlow(resolveBound, captureFn, contextKey, signal) {
    if (this.webTotp) return { status: 'webTotpError', code: 'busy' };
    let req;
    const onAbort = () => {
      if (req && this.webTotp === req) this.cancel(req.contextKey);
    };
    signal?.addEventListener('abort', onAbort, { once: true });
    try {
      if (signal?.aborted) return cancelled();
      const bound = await resolveBound();
      if (signal?.aborted || !bound) return cancelled();
      if (this.webTotp) return { status: 'webTotpError', code: 'busy' };
      req = {
        ...bound,
        target: bound.target ?? {
          tabId: bound.context.tabId,
          frameId: bound.context.frameId,
          documentId: bound.context.documentId,
        },
        contextKey,
        contextKeys: new Set([contextKey]),
        view: { status: 'webTotpUploading' },
        signal,
        id: this.makeRequestId(),
        busy: true,
      };
      this.webTotp = req;
      this.armUploadTimer(req);
      return await this.captureAndStart(req, captureFn);
    } catch (error) {
      return req && this.webTotp === req ? this.error(req, error.code || 'unavailable') : cancelled();
    } finally {
      signal?.removeEventListener('abort', onAbort);
      if (req) {
        req.busy = false;
        if (this.webTotp !== req) { req.bytes?.fill(0); req.bytes = undefined; }
      }
    }
  }

  async captureAndStart(req, captureFn) {
    const { signal } = req;
    const state = await this.channel.connect();
    if (signal?.aborted || this.webTotp !== req) return cancelled();
    if (state.status !== 'ready') {
      this.cancel(req.contextKey);
      return this.view(this.connectionView(state, false));
    }
    const captured = await captureFn(req);
    if (!captured) {
      if (this.webTotp === req) this.cancel(req.contextKey);
      return cancelled();
    }
    req.bytes = captured.bytes;
    if (signal?.aborted || !(await this.current(req))) return cancelled();
    const reply = await this.channel.webTotpBegin({
      type: 'webTotpBegin', requestId: req.id, context: req.context, pageUrl: req.pageUrl,
      totalBytes: req.bytes.length, chunkCount: captured.chunkCount, mime: captured.mime,
    });
    if (signal?.aborted || this.webTotp !== req) return cancelled();
    if (reply.requestId !== req.id) return this.error(req, 'unavailable');
    if (reply.type === 'locked') {
      this.clearTimer(req);
      req.locked = true;
      return this.view({ status: 'webTotpLocked' });
    }
    if (reply.type !== 'webTotpAck' || reply.nextIndex !== 0) return this.error(req, reply.code);
    return await this.upload(req);
  }

  async unlock(contextKey) {
    const req = this.webTotp;
    if (!req || !req.contextKeys?.has(contextKey) || !req.locked || req.busy) return cancelled();
    req.busy = true;
    try {
      if (!(await this.current(req))) return cancelled();
      const reply = await this.channel.webTotpUnlock({ type: 'unlock', requestId: req.id, context: req.context });
      if (this.webTotp !== req) return cancelled();
      if (reply.requestId !== req.id) return this.error(req, 'unavailable');
      if (reply.type === 'locked') return this.view({ status: 'webTotpLocked' });
      if (reply.type !== 'webTotpReady') return this.error(req, reply.code);
      req.locked = false;
      return await this.upload(req);
    } catch { return this.webTotp === req ? this.error(req, 'unavailable') : cancelled(); }
    finally { req.busy = false; }
  }

  view(view) {
    if (this.webTotp) {
      this.webTotp.view = NON_TERMINAL_WEB_TOTP.has(view?.status) ? { ...view } : undefined;
    }
    this.onWebTotp(view);
    return view;
  }

  error(req, code = 'unavailable') {
    if (this.webTotp === req) this.cancel();
    return this.view({ status: 'webTotpError', code });
  }

  async current(req, cancelOnMismatch = true) {
    if (this.webTotp !== req) return false;
    const result = await this.target(req.target, req.signal).catch(() => null);
    const valid = !req.signal?.aborted && this.webTotp === req && result &&
      sameContext(req.context, result.context) && result.pageUrl === req.pageUrl;
    if (!valid && cancelOnMismatch && this.webTotp === req) this.cancel(req.contextKey);
    return valid;
  }

  async upload(req) {
    const { encodeChunk } = await import('./capture.mjs');
    if (req.signal?.aborted || this.webTotp !== req) return cancelled();
    req.view = { status: 'webTotpUploading' };
    this.armUploadTimer(req);
    const chunkCount = Math.ceil(req.bytes.length / CHUNK_BYTES);
    try {
      // Attest at upload start and before the final committing chunk; webNavigation and
      // tab lifecycle listeners cancel this.webTotp immediately on mid-upload navigation.
      if (!(await this.current(req))) return cancelled();
      for (let index = 0; index < chunkCount; index++) {
        if (req.signal?.aborted || this.webTotp !== req) return cancelled();
        if (index === chunkCount - 1 && chunkCount > 1 && !(await this.current(req))) return cancelled();
        const data = encodeChunk(req.bytes.subarray(index * CHUNK_BYTES, (index + 1) * CHUNK_BYTES));
        const reply = await this.channel.webTotpChunk({ type: 'webTotpChunk', requestId: req.id, index, data });
        if (this.webTotp !== req) return cancelled();
        if (reply.requestId !== req.id) return this.error(req, 'unavailable');
        if (index === chunkCount - 1) {
          if (reply.type !== 'webTotpPending') return this.error(req, reply.code);
        } else if (reply.type !== 'webTotpAck' || reply.nextIndex !== index + 1) return this.error(req, reply.code);
      }
      this.clearTimer(req);
      const pendingView = this.view({ status: 'webTotpPending' });
      void this.finish(req);
      return pendingView;
    } finally { req.bytes?.fill(0); req.bytes = undefined; }
  }

  async finish(req) {
    try {
      const reply = await this.channel.awaitWebTotp(req.id);
      if (this.webTotp !== req) return;
      if (reply.requestId !== req.id || reply.type !== 'webTotpReleased') {
        this.error(req, reply.code);
        return;
      }
      const fields = reply.fields;
      let filled = false;
      if (fields && Object.keys(fields).length === 1 && isValidTotpCode(fields.totp)) {
        const current = await this.current(req, false);
        if (this.webTotp !== req) return;
        if (current) {
          const result = await this.browser.tabs.sendMessage(
            req.context.tabId,
            { action: 'document', op: 'fillWebTotp', code: fields.totp },
            { documentId: req.context.documentId },
          ).catch(() => null);
          if (this.webTotp !== req) return;
          const stillCurrent = await this.current(req, false);
          if (this.webTotp !== req) return;
          filled = result?.filled === true && Boolean(stillCurrent);
        }
      }
      // The authenticated release proves save. Failed fill never requests a second save.
      if (this.webTotp !== req) return;
      this.webTotp = undefined;
      this.clearTimer(req);
      this.view({ status: 'webTotpSaved', filled });
      try { await this.channel.webTotpFillResult({ requestId: req.id, filled }); } catch { /* Save remains successful. */ }
    } catch {
      if (this.webTotp === req) this.error(req, 'unavailable');
    }
  }
}
