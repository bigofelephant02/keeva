import { requestId, resolveSenderContext, sameContext } from './broker_context.mjs';
import { REQUEST_LIFETIME_MS } from './protocol.mjs';

const RETRY = new Set(['overwriteConfirmationRequired', 'invalidRequest', 'busy']);
const validMessage = message => {
  if (!message || typeof message !== 'object' || Array.isArray(message)) return false;
  const fields = message.op === 'begin' ? ['op', 'kind', 'requestJson']
    : message.op === 'sign' ? ['op', 'entryToken']
      : ['unlock', 'cancel'].includes(message.op) ? ['op'] : [];
  return fields.length > 0 && Object.keys(message).length === fields.length &&
    fields.every(key => Object.hasOwn(message, key)) &&
    (message.op !== 'begin' || (['assert', 'create'].includes(message.kind) &&
      typeof message.requestJson === 'string' && message.requestJson.length > 0)) &&
    (message.op !== 'sign' || typeof message.entryToken === 'string');
};
const topContext = context => context?.frameId === 0 &&
  context.documentId === context.topDocumentId && context.frameOrigin === context.topOrigin &&
  (() => { try { const url = new URL(context.frameOrigin);
    return url.protocol === 'https:' || (url.protocol === 'http:' && url.hostname === 'localhost');
  } catch { return false; } })();

export class PasskeyBroker {
  constructor(browser, channel, { resolveContext, makeRequestId = requestId } = {}) {
    this.browser = browser;
    this.channel = channel;
    this.resolveContext = resolveContext ?? ((sender, signal) => resolveSenderContext(browser, sender, signal));
    this.makeRequestId = makeRequestId;
    this.flows = new Map();
  }

  attach(port) {
    if (port.name !== 'keeva-passkey' || port.sender?.id !== this.browser.runtime.id || !port.sender?.tab) return false;
    port.onMessage.addListener(message => {
      void this.handle(port, message).catch(() => this.cancel(port, 'unavailable'));
    });
    port.onDisconnect.addListener(() => this.cancel(port, 'cancelled', false));
    return true;
  }

  emit(port, view) {
    try { port.postMessage({ action: 'passkeyStatus', view }); }
    catch { this.cancel(port, 'cancelled', false); }
  }

  drop(flow, cancelNative) {
    if (this.flows.get(flow.port) !== flow) return;
    this.flows.delete(flow.port);
    clearTimeout(flow.timer);
    flow.controller.abort();
    flow.tokens.clear();
    if (cancelNative) {
      try { this.channel.cancel(flow.id)?.catch?.(() => {}); } catch { /* Connection ended. */ }
    }
  }

  cancel(port, code = 'cancelled', notify = true) {
    const flow = this.flows.get(port);
    if (flow) this.drop(flow, true);
    if (notify) this.emit(port, { status: 'error', code });
  }

  invalidate(preserveRequestId) {
    for (const flow of this.flows.values()) {
      if (flow.id !== preserveRequestId) this.cancel(flow.port);
    }
  }

  navigate(tabId, frameId) {
    for (const flow of this.flows.values()) {
      if (flow.sender.tab.id === tabId && (frameId === 0 || frameId === flow.sender.frameId)) this.cancel(flow.port);
    }
  }

  async current(flow) {
    if (this.flows.get(flow.port) !== flow || flow.controller.signal.aborted) return false;
    const context = await this.resolveContext(flow.sender, flow.controller.signal).catch(() => null);
    const live = this.flows.get(flow.port) === flow && !flow.controller.signal.aborted;
    if (!live) return false;
    if (!topContext(context) || (flow.context && !sameContext(flow.context, context))) {
      this.cancel(flow.port, 'invalidOrigin');
      return false;
    }
    flow.context ??= context;
    return true;
  }

  async handle(port, message) {
    if (!validMessage(message)) { this.cancel(port, 'invalidRequest'); return; }
    if (message.op === 'cancel') { this.cancel(port); return; }
    if (message.op === 'begin') {
      if (this.flows.has(port) || this.flows.size >= 8) { this.emit(port, { status: 'error', code: 'busy' }); return; }
      const flow = { port, sender: port.sender, id: this.makeRequestId(), create: message.kind === 'create',
        stage: 'begin', busy: true, tokens: new Set(), controller: new AbortController() };
      this.flows.set(port, flow);
      flow.timer = setTimeout(() => this.cancel(port, 'expired'), REQUEST_LIFETIME_MS);
      flow.timer.unref?.();
      if (!(await this.current(flow))) return;
      const state = await this.channel.connect();
      if (this.flows.get(port) !== flow) return;
      if (state.status !== 'ready') { this.cancel(port, 'unavailable'); return; }
      if (!(await this.current(flow))) return;
      const payload = { requestId: flow.id, context: flow.context, requestJson: message.requestJson };
      const reply = await (flow.create ? this.channel.passkeyCreateBegin(payload) : this.channel.passkeyAssertQuery(payload));
      await this.consume(flow, reply);
      return;
    }
    const flow = this.flows.get(port);
    if (!flow || flow.busy || (message.op === 'sign' && (flow.stage !== 'candidates' || !flow.tokens.has(message.entryToken))) ||
        (message.op === 'unlock' && flow.stage !== 'locked')) { this.emit(port, { status: 'error', code: 'invalidToken' }); return; }
    flow.busy = true;
    if (!(await this.current(flow))) return;
    const payload = { requestId: flow.id, context: flow.context };
    const reply = await (message.op === 'sign'
      ? this.channel.passkeyAssertSign({ ...payload, entryToken: message.entryToken })
      : this.channel.passkeyUnlock(payload));
    await this.consume(flow, reply);
  }

  async consume(flow, reply, startWait = true) {
    if (!(await this.current(flow))) return;
    if (reply.requestId !== flow.id) { this.cancel(flow.port, 'unavailable'); return; }
    flow.busy = false;
    if (reply.type === 'locked') {
      flow.stage = 'locked';
      this.emit(flow.port, { status: 'locked' });
    } else if (reply.type === 'passkeyCandidates' && !flow.create) {
      flow.stage = 'candidates';
      flow.tokens = new Set(reply.items.map(item => item.entryToken));
      this.emit(flow.port, { status: reply.type, rpId: reply.rpId, origin: reply.origin, items: reply.items });
    } else if (reply.type === 'passkeyCreatePending' && flow.create) {
      flow.stage = 'createPending';
      this.emit(flow.port, { status: reply.type });
      if (startWait) void this.finish(flow).catch(() => {
        if (this.flows.get(flow.port) === flow) this.cancel(flow.port, 'unavailable');
      });
    } else if ((reply.type === 'passkeySigned' && !flow.create) || (reply.type === 'passkeyCreated' && flow.create)) {
      this.emit(flow.port, { status: reply.type, responseJson: reply.responseJson });
      this.drop(flow, false);
    } else if (reply.type === 'error') {
      this.emit(flow.port, { status: 'error', code: reply.code });
      this.drop(flow, false);
    } else this.cancel(flow.port, 'unavailable');
  }

  async finish(flow) {
    while (this.flows.get(flow.port) === flow) {
      const reply = await this.channel.awaitPasskey(flow.id);
      if (!(await this.current(flow))) return;
      if (reply.type === 'error' && reply.requestId === flow.id && RETRY.has(reply.code)) {
        this.emit(flow.port, { status: 'passkeyCreatePending', code: reply.code });
        continue;
      }
      await this.consume(flow, reply, false);
      return;
    }
  }
}
