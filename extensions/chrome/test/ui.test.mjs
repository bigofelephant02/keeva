import test from 'node:test';
import assert from 'node:assert/strict';
import { setImmediate as settle } from 'node:timers/promises';
import '../ui.js';

// A DOM port for node:test. Events and focus stay inside this test document.
class TestElement {
  constructor(tag, ownerDocument) {
    this.tag = tag;
    this.ownerDocument = ownerDocument;
    this.children = [];
    this.dataset = {};
    this.listeners = {};
    this.attrs = {};
    this.textContent = '';
  }
  append(...nodes) { this.children.push(...nodes); }
  replaceChildren(...nodes) { this.children = nodes; }
  setAttribute(key, value) { this.attrs[key] = String(value); }
  getAttribute(key) { return this.attrs[key]; }
  addEventListener(type, listener) { this.listeners[type] = listener; }
  emit(type, props = {}) {
    this.listeners[type]?.({ target: this, isTrusted: true, preventDefault() {}, stopPropagation() {}, ...props });
  }
  focus() { this.ownerDocument.activeElement = this; }
  getRootNode() { return this.ownerDocument; }
  descendants() { return this.children.flatMap(node => [node, ...node.descendants()]); }
  get text() { return this.textContent + this.children.map(node => node.text).join(''); }
  querySelectorAll() { return this.descendants().filter(node => ['input', 'button'].includes(node.tag) && !node.disabled); }
}
function fixture(opts = {}) {
  const doc = { createElement: tag => new TestElement(tag, doc) };
  const root = doc.createElement('div');
  const menu = KeeluneUI.mount(root, { origin: 'https://login.example', fieldSet: 'usernamePassword', ...opts });
  const button = name => root.descendants().find(node => node.tag === 'button' && (node.text.includes(name) || node.attrs['aria-label']?.includes(name)));
  return { root, doc, menu, button };
}
const account = { entryToken: 'fixture-token', title: '<img>Fixture', username: 'fixture-user', matchLevel: 'exact', hasTotp: true };
const ready = (entries = [account]) => ({ status: 'ready', candidates: entries });

test('a user selects a summary then explicitly confirms the destination returned by Rust', async () => {
  const calls = [];
  const { menu, root, button, doc } = fixture({ release: async params => {
    calls.push(params);
    return calls.length === 1
      ? { status: 'confirmation', targetOrigin: 'https://vendor.example', confirmationToken: 'confirm', ...params }
      : { status: 'filled' };
  } });
  menu.show(ready());
  assert.ok(root.text.includes('<img>Fixture'));
  button('Fixture').emit('click', { isTrusted: false });
  assert.equal(calls.length, 0);
  button('Fixture').emit('click');
  await settle();
  assert.ok(root.text.includes('https://vendor.example'));
  assert.equal(doc.activeElement, button('取消'));
  assert.deepEqual(calls, [{ entryToken: 'fixture-token', intent: 'fill' }]);
  button('确认填写').emit('click');
  await settle();
  assert.deepEqual(calls[1], { entryToken: 'fixture-token', intent: 'fill', confirmationToken: 'confirm' });
  assert.ok(root.text.includes('已填写'));
});

test('the code card waits for fill or a fresh copy-only candidate selection', async () => {
  const queries = [], releases = [];
  const { menu, root, button } = fixture({ fieldSet: 'totp',
    query: async params => { queries.push(params); return ready([{ ...account, entryToken: 'copy-token' }]); },
    release: async params => { releases.push(params); return { status: 'copied' }; },
  });
  menu.show(ready([account, { ...account, title: 'No code', hasTotp: false }]));
  assert.ok(!root.text.includes('No code'));
  button('Fixture').emit('click');
  assert.ok(button('填写验证码'));
  assert.ok(button('切换账号'));
  assert.deepEqual(releases, []);
  button('复制验证码').emit('click');
  await settle();
  assert.equal(queries[0].intent, 'copyTotp');
  assert.deepEqual(releases, []);
  button('Fixture').emit('click');
  await settle();
  assert.deepEqual(releases, [{ entryToken: 'copy-token', intent: 'copyTotp' }]);
  assert.ok(root.text.includes('已复制'));
});

test('search hides stale candidates immediately and discards results after clearing or locking', async () => {
  const pending = [], requests = [];
  const { menu, root, button } = fixture({ query: params => {
    requests.push(params);
    return new Promise(resolve => pending.push(resolve));
  } });
  menu.show(ready());
  const input = root.descendants().find(node => node.tag === 'input');
  input.value = 'fixture';
  input.emit('input', { isTrusted: false });
  assert.ok(button('Fixture'));
  input.emit('input');
  assert.ok(!button('Fixture'));
  await new Promise(resolve => setTimeout(resolve, 275));
  assert.deepEqual(requests, [{ search: 'fixture', intent: 'fill' }]);
  input.value = '';
  input.emit('input');
  assert.equal(requests.length, 2);
  pending[1](ready([{ ...account, title: 'Current' }]));
  await settle();
  pending[0](ready());
  await settle();
  assert.ok(button('Current'));
  assert.ok(!button('Fixture'));
  assert.ok(root.descendants().includes(input));
  input.value = 'never';
  input.emit('input');
  menu.show({ status: 'locked' });
  await new Promise(resolve => setTimeout(resolve, 275));
  assert.equal(requests.length, 2);
  assert.ok(root.text.includes('密码库已锁定'));
});

test('pairing starts on user request and a locked vault returns candidates without filling', async () => {
  const actions = [];
  const { menu, root, button } = fixture({ surface: 'popup',
    approve: async params => {
      actions.push(params || 'start');
      return { status: 'pairing', code: '035718', pairingId: 'fixture-pair', approved: Boolean(params) };
    },
    retry: async () => ({ status: 'locked' }), unlock: async () => ready(),
    release: async () => { actions.push('release'); },
  });
  menu.show({ status: 'unpaired' });
  button('开始配对').emit('click');
  await settle();
  assert.match(root.text, /035\s?718/);
  button('两端配对码一致').emit('click', { isTrusted: false });
  assert.deepEqual(actions, ['start']);
  button('两端配对码一致').emit('click');
  await settle();
  assert.ok(!button('两端配对码一致'));
  button('刷新').emit('click');
  await settle();
  button('打开 Keelune').emit('click');
  await settle();
  assert.ok(button('Fixture'));
  assert.deepEqual(actions, ['start', { code: '035718', pairingId: 'fixture-pair' }]);
});

test('Tab stays in the dialog and only a trusted Escape closes it', () => {
  let closed = 0;
  const { menu, root, doc } = fixture({ close: () => { closed++; } });
  menu.show(ready());
  const panel = root.children[0];
  const controls = panel.querySelectorAll();
  controls.at(-1).focus();
  panel.emit('keydown', { key: 'Tab' });
  assert.equal(doc.activeElement, controls[0]);
  panel.emit('keydown', { key: 'Tab', shiftKey: true });
  assert.equal(doc.activeElement, controls.at(-1));
  panel.emit('keydown', { key: 'Escape', isTrusted: false });
  assert.equal(closed, 0);
  panel.emit('keydown', { key: 'Escape' });
  assert.equal(closed, 1);
});

test('the menu and field button use the same validated client appearance', () => {
  const { menu, root } = fixture();
  const fieldButton = new TestElement('button', root.ownerDocument);
  const appearance = { colorStyle: 'emerald', appearanceMode: 'dark', iconPack: 'solar', surfaceMaterial: 'standard' };
  KeeluneUI.applyAppearance(fieldButton, appearance);
  menu.show({ ...ready(), appearance });
  assert.deepEqual(root.children[0].dataset, fieldButton.dataset);
  assert.deepEqual(fieldButton.dataset, { klColor: 'emerald', klTheme: 'dark', klIcons: 'solar', klMaterial: 'standard' });
  KeeluneUI.applyAppearance(fieldButton, { appearanceMode: 'unknown' });
  assert.equal(fieldButton.dataset.klTheme, 'system');
  assert.equal(fieldButton.dataset.klColor, 'ocean');
});


test('the in-page menu directs pairing to the toolbar without showing its code', () => {
  const { menu, root, button } = fixture();
  for (const status of ['useToolbar', 'unpaired', 'pairing', 'revoked']) {
    menu.show({ status, code: '035718', pairingId: 'fixture-pair' });
    assert.ok(root.text.includes('工具栏'));
    assert.doesNotMatch(root.text, /035\s?718/);
    assert.ok(!button('配对'));
  }
});


test('an associated account opens its code card and users can choose another account', async () => {
  const released = [];
  const { menu, button } = fixture({ fieldSet: 'totp', release: async params => {
    released.push(params);
    return { status: 'filled' };
  } });
  menu.show({ ...ready([account, { ...account, title: 'Second', entryToken: 'second' }]), relayEntryToken: account.entryToken });
  assert.ok(button('填写验证码'));
  button('切换账号').emit('click');
  button('Second').emit('click');
  assert.equal(released.length, 0);
  button('填写验证码').emit('click');
  await settle();
  assert.deepEqual(released, [{ entryToken: 'second', intent: 'fill' }]);
});

test('pairing cancellation is explicit and bound to the displayed challenge', async () => {
  const calls = [];
  const { menu, button } = fixture({ surface: 'popup', cancelPairing: async params => {
    calls.push(params);
    return { status: 'unpaired' };
  } });
  menu.show({ status: 'pairing', code: '123456', pairingId: 'challenge' });
  button('取消配对').emit('click', { isTrusted: false });
  assert.deepEqual(calls, []);
  button('取消配对').emit('click');
  await settle();
  assert.deepEqual(calls, [{ pairingId: 'challenge' }]);
  assert.ok(button('开始配对'));
});

test('after pairing the toolbar waits for the user before querying accounts', async () => {
  let retries = 0;
  const { menu, root, button } = fixture({ surface: 'popup', retry: async () => { retries++; return ready(); } });
  menu.show({ status: 'paired' });
  assert.ok(root.text.includes('已配对'));
  assert.equal(retries, 0);
  button('查看账号').emit('click');
  await settle();
  assert.ok(button('Fixture'));
});

test('manual search waits for the completed text composition', async () => {
  const queries = [];
  const { menu, root } = fixture({ query: async params => { queries.push(params); return ready([]); } });
  menu.show(ready());
  const input = root.descendants().find(node => node.tag === 'input');
  input.value = 's';
  input.emit('input', { isComposing: true });
  input.value = '示例';
  input.emit('compositionend');
  await new Promise(resolve => setTimeout(resolve, 275));
  assert.deepEqual(queries, [{ intent: 'fill', search: '示例' }]);
});
