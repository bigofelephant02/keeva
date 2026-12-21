import test from 'node:test';
import assert from 'node:assert/strict';
import vm from 'node:vm';
import { readFile } from 'node:fs/promises';
const source = await readFile(new URL('../passkey_bridge.js', import.meta.url), 'utf8');
class Node {
  constructor(tag) { this.tag = tag; this.children = []; this.listeners = {}; this.attributes = {}; }
  appendChild(node) { node.parent = this; this.children.push(node); }
  replaceChildren() { this.children = []; }
  remove() { if (this.parent) this.parent.children = this.parent.children.filter(node => node !== this); }
  attachShadow(options) { this.shadowMode = options.mode; this.root = new Node('shadow'); return this.root; }
  get shadowRoot() { return null; }
  setAttribute(key, value) { this.attributes[key] = value; }
  addEventListener(type, listener) { (this.listeners[type] ??= []).push(listener); }
  click(trusted) { for (const listener of this.listeners.click ?? []) listener({ isTrusted: trusted }); }
  set innerHTML(_) { throw new Error('HTML injection forbidden'); }
}
function fixture(rootExists = true, pingFirst = false) {
  const document = new EventTarget(), window = new EventTarget(), ports = [], responses = [], ready = [];
  document.documentElement = rootExists ? new Node('html') : null;
  document.createElement = tag => new Node(tag);
  document.addEventListener('keeva-passkey-response', event => responses.push(event.detail));
  document.addEventListener('keeva-passkey-ready', () => ready.push(true));
  if (pingFirst) document.dispatchEvent(new CustomEvent('keeva-passkey-ping'));
  const chrome = { runtime: { connect(options) {
    assert.equal(options.name, 'keeva-passkey');
    const callbacks = {}, port = { sent: [], callbacks, disconnected: false,
      onMessage: { addListener(fn) { callbacks.message = fn; } },
      onDisconnect: { addListener(fn) { callbacks.disconnect = fn; } },
      postMessage(message) { this.sent.push(message); }, disconnect() { this.disconnected = true; callbacks.disconnect?.(); } };
    ports.push(port); return port;
  } } };
  vm.runInNewContext(source, { document, window, chrome, CustomEvent, EventTarget,
    location: { origin: 'https://example.com', hostname: 'example.com' } });
  const send = detail => document.dispatchEvent(new CustomEvent('keeva-passkey-request', { detail }));
  const begin = () => send({ id: 'page-id', action: 'begin', kind: 'assert', requestJson: '{"rpId":"example.com"}' });
  return { document, window, ports, responses, ready, send, begin,
    status(view) { ports.at(-1).callbacks.message({ action: 'passkeyStatus', view }); } };
}
function all(node) { return [node, ...node.children.flatMap(all)]; }
function buttons(f) { return all(f.document.documentElement.children[0].root).filter(node => node.tag === 'button'); }

test('ready and ping work without a nonce or injection order assumption', () => {
  for (const first of [false, true]) {
    const f = fixture(true, first); assert.equal(f.ready.length, 1);
    f.document.dispatchEvent(new CustomEvent('keeva-passkey-ping')); assert.equal(f.ready.length, 2);
  }
});

test('closed chooser keeps tokens isolated and rejects synthetic clicks and MAIN sign', () => {
  const f = fixture();
  f.send({ id: 'forged', action: 'sign', entryToken: 'hidden-token' }); assert.equal(f.ports.length, 0);
  f.begin(); const port = f.ports[0], host = f.document.documentElement.children[0];
  assert.equal(host.shadowMode, 'closed'); assert.equal(host.shadowRoot, null);
  f.status({ status: 'passkeyCandidates', rpId: 'example.com', origin: 'https://example.com',
    items: [{ entryToken: 'hidden-token', entryTitle: '<script>bad()</script>', username: '<img src=x>' }] });
  const candidate = buttons(f)[0]; assert.equal(candidate.textContent, '<img src=x>');
  candidate.click(false); assert.equal(port.sent.length, 1);
  assert.equal(f.responses.length, 0);
  candidate.click(true); assert.equal(port.sent.at(-1).op, 'sign');
  assert.equal(port.sent.at(-1).entryToken, 'hidden-token');
  assert.equal(JSON.stringify(f.responses).includes('hidden-token'), false);
});

test('unlock and native fallback require trusted closed-shadow actions', () => {
  const f = fixture(); f.begin(); f.status({ status: 'locked' });
  buttons(f)[0].click(false); assert.equal(f.ports[0].sent.length, 1);
  buttons(f)[0].click(true); assert.equal(f.ports[0].sent.at(-1).op, 'unlock');
  buttons(f).at(-1).click(false); assert.equal(f.responses.length, 0);
  buttons(f).at(-1).click(true); assert.equal(f.responses[0].action, 'fallback');
  assert.equal(f.ports[0].sent.at(-1).op, 'cancel'); assert.equal(f.ports[0].disconnected, true);
});

test('only authenticated terminal response JSON reaches MAIN', () => {
  const f = fixture(); f.begin();
  f.status({ status: 'passkeyCreatePending', code: 'busy' }); assert.equal(f.responses.length, 0);
  f.status({ status: 'passkeyCreated', responseJson: '{"id":"synthetic"}' });
  assert.equal(f.responses.length, 1); assert.equal(f.responses[0].action, 'result');
  assert.equal(f.responses[0].responseJson, '{"id":"synthetic"}');
  assert.equal(f.ports[0].disconnected, true);
});

test('document-start without body/root defers chooser while binding the port', () => {
  const f = fixture(false); f.begin(); assert.equal(f.ports[0].sent[0].op, 'begin');
  f.document.documentElement = new Node('html');
  f.document.dispatchEvent(new Event('DOMContentLoaded'));
  assert.equal(f.document.documentElement.children[0].shadowMode, 'closed');
});

test('pageshow announces bridge readiness after pagehide cleanup', () => {
  const f = fixture(); f.begin();
  f.window.dispatchEvent(new Event('pagehide'));
  f.window.dispatchEvent(new Event('pageshow'));
  assert.equal(f.ready.length, 2);
  assert.equal(f.document.documentElement.children.length, 0);
});

test('abort, pagehide and port loss clean the chooser and reject late status', () => {
  for (const reason of ['cancel', 'pagehide', 'disconnect']) {
    const f = fixture(); f.begin();
    if (reason === 'cancel') f.send({ id: 'page-id', action: 'cancel' });
    else if (reason === 'pagehide') f.window.dispatchEvent(new Event('pagehide'));
    else f.ports[0].callbacks.disconnect();
    const count = f.responses.length;
    assert.equal(f.document.documentElement.children.length, 0);
    f.status({ status: 'passkeySigned', responseJson: '{}' }); assert.equal(f.responses.length, count);
  }
});
