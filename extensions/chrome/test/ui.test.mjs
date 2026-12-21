import test from 'node:test';
import assert from 'node:assert/strict';
import { setImmediate as settle } from 'node:timers/promises';
import '../ui_views.js';
import '../ui.js';

class TestElement {
  constructor(tag, ownerDocument) {
    this.tag = tag;
    this.ownerDocument = ownerDocument;
    this.children = [];
    this.parentNode = null;
    this.dataset = {};
    this.listeners = {};
    this.attrs = {};
    this.textContent = '';
  }
  append(...nodes) {
    for (const node of nodes) {
      node.parentNode = this;
      this.children.push(node);
    }
  }
  replaceChildren(...nodes) {
    for (const child of this.children) child.parentNode = null;
    this.children = [];
    this.append(...nodes);
  }
  remove() {
    if (this.parentNode) {
      this.parentNode.children = this.parentNode.children.filter(node => node !== this);
      this.parentNode = null;
    }
  }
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
  const menu = KeevaUI.mount(root, { origin: 'https://login.example', fieldSet: 'usernamePassword', ...opts });
  const button = name => root.descendants().find(node => node.tag === 'button' && (node.text.includes(name) || node.attrs['aria-label']?.includes(name)));
  return { root, doc, menu, button };
}
const account = { entryToken: 'fixture-token', title: '<img>Fixture', username: 'fixture-user', matchLevel: 'exact', hasTotp: true };
const ready = (entries = [account]) => ({ status: 'ready', candidates: entries });

test('not running has one calm launch action and continues without a second click', async () => {
  const calls = [];
  let finish;
  const { menu, root, button } = fixture({ retry: params => {
    calls.push(params);
    return new Promise(resolve => { finish = resolve; });
  } });
  menu.show({ status: 'appNotRunning' });
  assert.ok(root.text.includes('Keeva 未启动'));
  assert.equal(root.descendants().find(node => node.className === 'kl-notice').dataset.tone, 'info');
  assert.equal(button('启动 Keeva').className, 'kl-primary');
  assert.ok(!root.text.includes('设置'));
  button('启动 Keeva').emit('click', { isTrusted: false });
  assert.deepEqual(calls, []);
  button('启动 Keeva').emit('click');
  button('启动 Keeva').emit('click');
  assert.deepEqual(calls, [{ pair: true, launch: true }]);
  assert.ok(root.text.includes('正在启动 Keeva…'));
  finish(ready());
  await settle();
  assert.ok(button('Fixture'));
});

test('disabled filling offers open app and a secondary retry', async () => {
  const calls = [];
  let finish;
  const { menu, root, button } = fixture({ retry: params => {
    calls.push(params);
    return new Promise(resolve => { finish = resolve; });
  } });
  menu.show({ status: 'serviceDisabled' });
  assert.ok(root.text.includes('浏览器填充未开启'));
  assert.ok(root.text.includes('请在 Keeva 设置中开启自动填充'));
  assert.equal(button('打开 Keeva').className, 'kl-primary');
  button('打开 Keeva').emit('click');
  assert.ok(root.text.includes('正在打开 Keeva…'));
  finish({ status: 'serviceDisabled' });
  await settle();
  button('重试').emit('click');
  assert.deepEqual(calls, [{ pair: true, launch: true }, { pair: true }]);
  finish(ready());
  await settle();
});

test('missing app gives a brief installation hint', () => {
  const { menu, root, button } = fixture();
  menu.show({ status: 'hostMissing' });
  assert.ok(root.text.includes('未找到 Keeva'));
  assert.ok(root.text.includes('请先安装 Keeva 桌面应用'));
  assert.ok(button('重试'));
  assert.ok(!button('启动 Keeva'));
});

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

test('the code card copies its selected entry in one gesture', async () => {
  const queries = [], releases = [];
  const { menu, root, button } = fixture({ fieldSet: 'totp',
    query: async params => { queries.push(params); return ready(); },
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
  assert.deepEqual(queries, []);
  assert.deepEqual(releases, [{ entryToken: 'fixture-token', intent: 'copyTotp' }]);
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

test('desktop approval restores the account action only for its pending request', async () => {
  const { menu, root, button } = fixture({
    retry: async () => ({ status: 'locked' }), unlock: async () => ready(),
  });
  menu.show({ status: 'pairing', pairingId: 'fixture-pair' });
  menu.pairingEnded({ status: 'paired', pairingId: 'older-request' });
  assert.ok(root.text.includes('请在 Keeva 中允许连接'));
  assert.ok(!button('查看账号'));
  menu.pairingEnded({ status: 'paired', pairingId: 'fixture-pair' });
  button('查看账号').emit('click');
  await settle();
  button('打开 Keeva').emit('click');
  await settle();
  assert.ok(button('Fixture'));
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
  KeevaUI.applyAppearance(fieldButton, appearance);
  menu.show({ ...ready(), appearance });
  assert.deepEqual(root.children[0].dataset, fieldButton.dataset);
  assert.deepEqual(fieldButton.dataset, { klColor: 'emerald', klTheme: 'dark', klIcons: 'solar', klMaterial: 'standard' });
  KeevaUI.applyAppearance(fieldButton, { appearanceMode: 'unknown' });
  assert.equal(fieldButton.dataset.klTheme, 'system');
  assert.equal(fieldButton.dataset.klColor, 'ocean');
});


test('an approval that arrives before the opening response still updates the menu', () => {
  const { menu, root } = fixture();
  menu.pairingEnded({ status: 'paired', pairingId: 'fixture-pair' });
  menu.show({ status: 'pairing', pairingId: 'fixture-pair' });
  assert.ok(root.text.includes('Chrome 扩展已连接'));
});

test('users can request pairing from the unpaired and revoked menus', async () => {
  for (const [status, label] of [['unpaired', '连接 Keeva'], ['revoked', '重新连接']]) {
    const requests = [];
    const { menu, button } = fixture({ retry: async params => { requests.push(params); return ready(); } });
    menu.show({ status });
    button(label).emit('click', { isTrusted: false });
    assert.deepEqual(requests, []);
    button(label).emit('click');
    await settle();
    assert.deepEqual(requests, [{ pair: true }]);
  }
});

test('hostChanged warns the user and requires explicit trusted click to reset and re-pair', async () => {
  const requests = [];
  const { menu, root, button } = fixture({ retry: async params => { requests.push(params); return ready(); } });
  menu.show({ status: 'hostChanged' });
  assert.ok(root.text.includes('Keeva 主机身份已变更'));
  button('重置并重新配对').emit('click', { isTrusted: false });
  assert.deepEqual(requests, []);
  button('重置并重新配对').emit('click');
  await settle();
  assert.deepEqual(requests, [{ pair: true, resetHost: true }]);
});

test('a disconnected authorization shows the same retry action in either event order', async () => {
  for (const endedFirst of [true, false]) {
    const retries = [];
    const { menu, root, button } = fixture({ retry: async params => { retries.push(params?.pair); return ready(); } });
    const waiting = { status: 'pairing', pairingId: 'fixture-request' };
    const ended = { ...waiting, status: 'offline' };
    if (endedFirst) menu.pairingEnded(ended);
    menu.show(waiting);
    if (!endedFirst) menu.pairingEnded(ended);
    assert.ok(root.text.includes('连接未获允许或已断开'));
    assert.ok(!root.text.includes('连接未获允许或已断开。'));
    button('重试连接').emit('click', { isTrusted: false });
    assert.deepEqual(retries, []);
    button('重试连接').emit('click');
    await settle();
    assert.deepEqual(retries, [true]);
    assert.ok(button('Fixture'));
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

test('cancellation uses the displayed request ID and renders the returned authorization state', async () => {
  const calls = [];
  const { menu, button } = fixture({ surface: 'popup', cancelPairing: async params => {
    calls.push(params);
    return { status: 'paired' };
  } });
  menu.show({ status: 'pairing', pairingId: 'challenge' });
  button('取消连接请求').emit('click', { isTrusted: false });
  assert.deepEqual(calls, []);
  button('取消连接请求').emit('click');
  await settle();
  assert.deepEqual(calls, [{ pairingId: 'challenge' }]);
  assert.ok(button('查看账号'));
  assert.ok(!button('取消连接请求'));
});

test('after pairing the toolbar waits for the user before querying accounts', async () => {
  let retries = 0;
  const { menu, root, button } = fixture({ surface: 'popup', retry: async () => { retries++; return ready(); } });
  menu.show({ status: 'paired' });
  assert.ok(root.text.includes('已连接'));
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


test('popup views never render a standalone QR scan button on ordinary, ready, or cancelled states', () => {
  const { menu, root, button } = fixture({ surface: 'popup', webTotp() {} });
  for (const status of [
    'connecting', 'unpaired', 'pairing', 'paired', 'locked', 'offline', 'revoked',
    'appNotRunning', 'serviceDisabled', 'hostMissing',
    'hostChanged', 'busy', 'denied', 'confirmation', 'filled', 'copied', 'cancelled',
  ]) {
    menu.show({ status, candidates: [] });
    assert.equal(Boolean(button('识别当前页二维码')), false, status);
  }
  menu.show({ status: 'unsupported', canWebTotp: false });
  assert.ok(root.text.includes('此页面不支持填充'));
  assert.equal(Boolean(button('识别当前页二维码')), false);
  menu.show({ status: 'unsupported', canWebTotp: true });
  assert.ok(root.text.includes('当前页没有可填充的登录表单'));
  assert.ok(!root.text.includes('若页面有两步验证二维码'));
  assert.equal(Boolean(button('识别当前页二维码')), false);
  menu.show(ready());
  assert.equal(Boolean(button('识别当前页二维码')), false);
  assert.equal(root.descendants().filter(el => el.className?.includes('kl-footer-divider')).length, 0);
});

test('state changes update headings, semantics and empty candidate labels', () => {
  const { menu, root, button } = fixture({ surface: 'popup', webTotp() {} });
  const heading = () => root.descendants().find(el => el.className === 'kl-heading').text;
  menu.show({ status: 'locked' });
  assert.equal(heading(), 'Keeva');
  menu.show({ status: 'webTotpLocked' });
  assert.equal(heading(), '绑定网页验证码');
  menu.show({ status: 'hostChanged' });
  assert.equal(button('重置并重新配对').className, 'kl-danger');
  assert.equal(root.descendants().find(el => el.className === 'kl-notice').dataset.tone, 'warning');
  menu.show(ready([{ ...account, title: '', matchLevel: 'host' }]));
  assert.ok(button('（无标题）'));
  assert.ok(root.text.includes('精确匹配'));
  assert.ok(heading().includes('用户名和密码'));
});

test('arrow navigation and search clear keep focus inside the menu', async () => {
  const queries = [];
  const { menu, root, doc, button } = fixture({ query: async params => { queries.push(params); return ready(); } });
  menu.show(ready([account, { ...account, title: 'Second', entryToken: 'second' }]));
  const panel = root.children[0];
  panel.emit('keydown', { key: 'ArrowDown' });
  assert.equal(doc.activeElement, button('Second'));
  panel.emit('keydown', { key: 'ArrowUp' });
  assert.equal(doc.activeElement, button('Fixture'));
  panel.emit('keydown', { key: 'End' });
  assert.equal(doc.activeElement, button('Second'));
  panel.emit('keydown', { key: 'Home' });
  assert.equal(doc.activeElement, button('Fixture'));
  const input = root.descendants().find(el => el.tag === 'input');
  input.focus();
  input.value = 'search';
  input.emit('input');
  assert.ok(root.text.includes('正在搜索…'));
  const clear = button('清空搜索');
  assert.equal(clear.hidden, false);
  clear.emit('click');
  await settle();
  assert.equal(queries.length, 1);
  assert.equal(input.value, '');
  assert.equal(doc.activeElement, input);
  assert.equal(clear.hidden, true);
  assert.equal(clear.disabled, true);
});

test('cross-site copy confirmation identifies the selected account and requested action', async () => {
  const releases = [];
  const { menu, root, button, doc } = fixture({ fieldSet: 'totp', release: async params => {
    releases.push(params);
    return { status: 'confirmation', topOrigin: 'https://top.fixture', targetOrigin: 'https://target.fixture', confirmationToken: 'confirm', ...params };
  } });
  menu.show(ready());
  button('Fixture').emit('click');
  button('复制验证码').emit('click');
  await settle();
  assert.ok(root.text.includes('<img>Fixture · 复制验证码'));
  assert.ok(root.text.includes('https://target.fixture'));
  assert.equal(doc.activeElement, button('取消'));
  assert.equal(releases.length, 1);
  assert.equal(releases[0].intent, 'copyTotp');
});

test('search editing keys preserve native caret behavior and arrow navigation can return to search', () => {
  const { menu, root, doc, button } = fixture();
  menu.show(ready());
  const panel = root.children[0];
  const input = root.descendants().find(el => el.tag === 'input');
  input.focus();
  for (const key of ['Home', 'End', 'ArrowUp']) {
    let prevented = false;
    panel.emit('keydown', { key, preventDefault() { prevented = true; } });
    assert.equal(doc.activeElement, input, key);
    assert.equal(prevented, false, key);
  }
  panel.emit('keydown', { key: 'ArrowDown' });
  assert.equal(doc.activeElement, button('Fixture'));
  panel.emit('keydown', { key: 'ArrowUp' });
  assert.equal(doc.activeElement, input);
});

test('empty account titles use a safe brand avatar instead of a punctuation glyph', () => {
  const { menu, root } = fixture();
  menu.show(ready([{ ...account, title: '' }]));
  assert.equal(root.descendants().find(el => el.className === 'kl-avatar').text, 'K');
});

test('retryable web OTP error in popup can retry recognition and ignores untrusted clicks', async () => {
  let begins = 0;
  const { menu, button } = fixture({ surface: 'popup', webTotp: async () => {
    begins++;
    return { status: 'webTotpPending' };
  } });
  menu.show({ status: 'webTotpError', code: 'noQrFound' });
  const retry = button('重新识别');
  assert.ok(retry);
  retry.emit('click', { isTrusted: false });
  assert.equal(begins, 0);
  retry.emit('click');
  retry.emit('click');
  await settle();
  assert.equal(begins, 1);
});


test('web OTP wait and lock views expose explicit cancellation and their dedicated unlock intent', async () => {
  const calls = [];
  const { menu, button, root } = fixture({ surface: 'popup',
    cancelWebTotp: async () => { calls.push('cancel'); return { status: 'cancelled' }; },
    unlockWebTotp: async () => { calls.push('unlock'); return { status: 'webTotpPending' }; },
    close: () => { calls.push('close'); },
  });
  menu.show({ status: 'webTotpUploading' });
  assert.equal(root.children[0].getAttribute('aria-busy'), 'true');
  assert.ok(!button('识别当前页二维码'));
  button('取消识别').emit('click');
  await settle();
  assert.deepEqual(calls, ['cancel']);
  menu.show({ status: 'webTotpLocked' });
  button('打开 Keeva').emit('click');
  await settle();
  assert.deepEqual(calls, ['cancel', 'unlock']);
  assert.ok(button('取消'));
  button('关闭菜单').emit('click');
  assert.deepEqual(calls, ['cancel', 'unlock', 'close']);
  button('取消').emit('click');
  await settle();
  assert.deepEqual(calls, ['cancel', 'unlock', 'close', 'cancel']);
});


test('web OTP completion distinguishes saved-only from filled and never retries uncertain readback', () => {
  const calls = [];
  const { menu, root, button } = fixture({ surface: 'popup',
    webTotp: () => { calls.push('begin'); }, close: () => { calls.push('close'); },
  });
  menu.show({ status: 'webTotpSaved', filled: false });
  assert.ok(root.text.includes('已保存到密码库'));
  assert.ok(!root.text.includes('已保存并填入验证码'));
  button('完成').emit('click');
  assert.deepEqual(calls, ['close']);
  menu.show({ status: 'webTotpSaved', filled: true });
  assert.ok(root.text.includes('已保存并填入验证码'));
  menu.show({ status: 'webTotpError', code: 'readbackUncertain' });
  assert.ok(root.text.includes('无法确认保存结果，未填入验证码'));
  assert.ok(!button('识别当前页二维码'));
  assert.ok(!button('重新识别'));
  assert.deepEqual(calls, ['close']);
});


test('recognition becomes busy immediately and explicit cancellation discards its late reply', async () => {
  let finish;
  const calls = [];
  const { menu, root, button } = fixture({ surface: 'popup',
    webTotp: () => new Promise(resolve => { finish = resolve; }),
    cancelWebTotp: async () => { calls.push('cancel'); return { status: 'cancelled' }; },
  });
  menu.show({ status: 'webTotpError', code: 'noQrFound' });
  button('重新识别').emit('click');
  assert.ok(button('取消识别'), 'recognition must remain cancellable while the worker is busy');
  assert.equal(root.children[0].getAttribute('aria-busy'), 'true');
  button('取消识别').emit('click');
  await settle();
  assert.deepEqual(calls, ['cancel']);
  finish({ status: 'webTotpPending' });
  await settle();
  assert.ok(root.text.includes('本次请求已取消'));
  assert.ok(!button('取消识别'));
});


test('blocked web OTP saves expose cancellation instead of another save attempt', () => {
  const { menu, root, button } = fixture({ surface: 'popup', webTotp() {} });
  for (const [code, message] of [
    ['readOnly', '密码库为只读，无法保存'],
    ['draftActive', '有未保存的编辑草稿，请先处理'],
    ['saveBlocked', '上次保存尚未恢复，请先处理'],
  ]) {
    menu.show({ status: 'webTotpError', code });
    assert.ok(root.text.includes(message));
    assert.ok(button('取消'));
    assert.ok(!button('重新识别'));
  }
});

test('inline account menus never expose page capture even with a callback', () => {
  let begins = 0;
  const { menu, button } = fixture({ webTotp: () => { begins++; } });
  menu.show(ready());
  assert.ok(!button('识别当前页二维码'));
  assert.equal(begins, 0);
});

test('brand image and appearance choices use KeevaAssets with safe fallbacks', async () => {
  const prevAssets = globalThis.KeevaAssets;
  try {
    delete globalThis.KeevaAssets;
    const fallback = fixture();
    const fallbackBrand = fallback.root.descendants().find(node => node.tag === 'img');
    assert.equal(fallbackBrand.src, 'brand.png');

    await import('../ui_assets.g.js');
    assert.ok(globalThis.KeevaAssets?.brandUrl?.startsWith('data:image/png;base64,'));
    assert.ok(globalThis.KeevaAssets?.css?.includes('.kl-panel[aria-busy="true"] button { cursor: progress; }'));
    const withAssets = fixture();
    const assetBrand = withAssets.root.descendants().find(node => node.tag === 'img');
    assert.equal(assetBrand.src, globalThis.KeevaAssets.brandUrl);

    const customTarget = new TestElement('div', withAssets.doc);
    globalThis.KeevaAssets = Object.freeze({
      ...globalThis.KeevaAssets,
      appearance: {
        colorStyle: ['custom-color'],
        appearanceMode: ['custom-mode'],
        iconPack: ['custom-icons'],
        surfaceMaterial: ['custom-material'],
      },
    });
    KeevaUI.applyAppearance(customTarget, { colorStyle: 'ocean', appearanceMode: 'custom-mode' });
    assert.deepEqual(customTarget.dataset, {
      klColor: 'custom-color',
      klTheme: 'custom-mode',
      klIcons: 'custom-icons',
      klMaterial: 'custom-material',
    });
  } finally {
    if (prevAssets === undefined) delete globalThis.KeevaAssets;
    else globalThis.KeevaAssets = prevAssets;
  }
});

test('popup search keeps candidates clean without injecting a QR recognition footer', async () => {
  const { menu, root } = fixture({
    surface: 'popup',
    query: async () => ready([{ ...account, title: 'Filtered' }]),
    webTotp: async () => ({ status: 'webTotpPending' }),
  });
  menu.show(ready());
  const input = root.descendants().find(node => node.tag === 'input');
  input.value = 'filt';
  input.emit('input');
  await new Promise(resolve => setTimeout(resolve, 275));
  await settle();
  assert.ok(root.text.includes('Filtered'));
  const qrButtons = root.descendants().filter(
    node => node.tag === 'button' && node.text.includes('识别当前页二维码'),
  );
  assert.equal(qrButtons.length, 0);
});

test('web OTP error views map all 20 codes accurately and distinguish cancelled from save and QR errors', () => {
  const calls = [];
  const { menu, root, button } = fixture({
    surface: 'popup',
    webTotp: () => { calls.push('retry'); },
    cancelWebTotp: () => { calls.push('cancel'); },
    close: () => { calls.push('close'); },
  });

  menu.show({ status: 'webTotpError', code: 'cancelled' });
  assert.ok(root.text.includes('已取消绑定'));
  assert.ok(!root.text.includes('无法识别二维码'));
  assert.ok(!button('取消'));
  assert.ok(!button('重新识别'));
  const closeBtn = button('关闭');
  assert.ok(closeBtn);
  closeBtn.emit('click');
  assert.deepEqual(calls, ['close']);

  const expectedErrors = [
    ['saveFailed', '无法保存验证码', '保存失败，修改未保存', true],
    ['busy', 'Keeva 正忙', '正在处理，请稍后重试', true],
    ['readbackUncertain', '保存结果待确认', '无法确认保存结果，未填入验证码', false],
    ['readOnly', '无法保存验证码', '密码库为只读，无法保存', false],
    ['draftActive', '无法保存验证码', '有未保存的编辑草稿，请先处理', false],
    ['saveBlocked', '无法保存验证码', '上次保存尚未恢复，请先处理', false],
    ['timeout', '无法绑定验证码', '请求已超时，请重新发起绑定', true],
    ['unavailable', '无法绑定验证码', '验证码服务暂不可用', true],
    ['denied', '无法绑定验证码', '没有权限绑定验证码', false],
    ['unsupported', '无法绑定验证码', '当前页面不支持绑定验证码', false],
    ['noQrFound', '无法识别二维码', '未识别到二维码', true],
    ['notOtpAuth', '无法识别二维码', '不是验证码二维码', true],
    ['invalidConfig', '无法识别二维码', '验证码配置无效', true],
    ['tooLarge', '无法识别二维码', '图片过大，请缩小后重试', true],
    ['unsupportedFormat', '无法识别二维码', '无法读取此二维码图片', true],
    ['invalidImage', '无法识别二维码', '无法读取此二维码图片', true],
    ['invalidUpload', '无法识别二维码', '无法读取此二维码图片', true],
    ['unsupportedHotp', '无法识别二维码', '不支持 HOTP 验证码', true],
    ['multipleQrCodes', '无法识别二维码', '不支持多个二维码', true],
  ];

  for (const [code, title, text, retryable] of expectedErrors) {
    menu.show({ status: 'webTotpError', code });
    assert.ok(root.text.includes(title), `${code}: expected title ${title}, got ${root.text}`);
    assert.ok(root.text.includes(text), `${code}: expected text ${text}, got ${root.text}`);
    assert.ok(button('取消'), `${code}: expected cancel button`);
    assert.equal(Boolean(button('重新识别')), retryable, `${code}: retryable mismatch`);
  }

  menu.show({ status: 'webTotpError', code: 'futureUnknownCode' });
  assert.ok(root.text.includes('无法绑定验证码'));
  assert.ok(!button('重新识别'));

  const noRetry = fixture({ surface: 'popup', cancelWebTotp: () => {} });
  noRetry.menu.show({ status: 'webTotpError', code: 'saveFailed' });
  assert.ok(noRetry.root.text.includes('无法保存验证码'));
  assert.ok(!noRetry.button('重新识别'));
});

test('unlock and retry show transient visible waiting feedback and restore on completion or rejection', async () => {
  let resolveUnlock, rejectRetry, resolveRetry;
  let unlockCalls = 0, retryCalls = 0;
  const { menu, root, button } = fixture({
    surface: 'popup',
    webTotp: () => {},
    unlock: () => {
      unlockCalls++;
      return new Promise(resolve => { resolveUnlock = resolve; });
    },
    retry: () => {
      retryCalls++;
      return new Promise((resolve, reject) => {
        resolveRetry = resolve;
        rejectRetry = reject;
      });
    },
  });

  menu.show({ status: 'locked' });
  const unlockBtn = button('打开 Keeva');
  unlockBtn.emit('click');
  assert.equal(root.children[0].getAttribute('aria-busy'), 'true');
  assert.equal(unlockBtn.getAttribute('aria-disabled'), 'true');
  assert.ok(root.descendants().some(node => node.className === 'kl-loading' && node.getAttribute('role') === 'status'));
  assert.ok(root.text.includes('正在等待 Keeva 解锁…'));
  unlockBtn.emit('click');
  assert.equal(unlockCalls, 1);

  resolveUnlock({ status: 'locked' });
  await settle();
  assert.equal(root.children[0].getAttribute('aria-busy'), 'false');
  assert.ok(!root.text.includes('正在等待 Keeva 解锁…'));
  assert.equal(root.descendants().some(node => node.className === 'kl-loading'), false);
  assert.equal(button('打开 Keeva').getAttribute('aria-disabled'), undefined);
  button('打开 Keeva').emit('click');
  assert.equal(unlockCalls, 2);
  resolveUnlock(ready());
  await settle();
  assert.ok(button('Fixture'));

  menu.show({ status: 'offline' });
  const retryBtn = button('重试连接');
  retryBtn.emit('click');
  assert.equal(root.children[0].getAttribute('aria-busy'), 'true');
  assert.equal(retryBtn.getAttribute('aria-disabled'), 'true');
  assert.ok(root.text.includes('正在连接 Keeva…'));
  retryBtn.emit('click');
  assert.equal(retryCalls, 1);
  rejectRetry(new Error('offline'));
  await settle();
  assert.equal(root.children[0].getAttribute('aria-busy'), 'false');
  assert.ok(!root.text.includes('正在连接 Keeva…'));
  assert.equal(button('重试连接').getAttribute('aria-disabled'), undefined);

  menu.show({ status: 'paired' });
  button('查看账号').emit('click');
  assert.ok(root.text.includes('正在获取账号…'));
  assert.equal(root.children[0].getAttribute('aria-busy'), 'true');
  resolveRetry(ready());
  await settle();
  assert.equal(root.children[0].getAttribute('aria-busy'), 'false');
  assert.ok(button('Fixture'));

  menu.show({ status: 'busy' });
  button('重试').emit('click');
  assert.ok(root.text.includes('正在重试…'));
  resolveRetry({ status: 'busy' });
  await settle();
  assert.equal(root.children[0].getAttribute('aria-busy'), 'false');
  assert.ok(!root.text.includes('正在重试…'));
});

test('detached focus, destroyed pending unlock, and search race handling remain safe', async () => {
  const doc = { createElement: tag => new TestElement(tag, doc) };
  const prior = new TestElement('input', doc);
  prior.isConnected = false;
  doc.activeElement = prior;
  const root = doc.createElement('div');
  let resolveUnlock, closed = 0;
  const menu = KeevaUI.mount(root, {
    origin: 'https://login.example',
    fieldSet: 'usernamePassword',
    unlock: () => new Promise(resolve => { resolveUnlock = resolve; }),
    close: () => { closed++; },
  });
  menu.show({ status: 'locked' });
  root.descendants().find(n => n.tag === 'button' && n.text.includes('打开 Keeva')).emit('click');
  menu.destroy();
  resolveUnlock(ready());
  await settle();
  assert.equal(root.children.length, 0);

  const root2 = doc.createElement('div');
  let priorFocused = false;
  prior.focus = () => { priorFocused = true; };
  const menu2 = KeevaUI.mount(root2, {
    origin: 'https://login.example',
    fieldSet: 'usernamePassword',
    close: () => { closed++; },
  });
  menu2.show({ status: 'unsupported' });
  root2.descendants().find(n => n.tag === 'button' && n.attrs['aria-label'] === '关闭菜单').emit('click');
  assert.equal(closed, 1);
  assert.equal(priorFocused, false);

  let resolveStaleUnlock;
  const superseded = fixture({
    unlock: () => new Promise(resolve => { resolveStaleUnlock = resolve; }),
  });
  superseded.menu.show({ status: 'locked' });
  superseded.button('打开 Keeva').emit('click');
  assert.ok(superseded.root.text.includes('正在等待 Keeva 解锁…'));
  superseded.menu.show({ status: 'paired' });
  assert.equal(superseded.root.children[0].getAttribute('aria-busy'), 'false');
  assert.ok(!superseded.root.text.includes('正在等待 Keeva 解锁…'));
  resolveStaleUnlock(ready());
  await settle();
  assert.ok(superseded.root.text.includes('Chrome 扩展已连接'));
  assert.ok(!superseded.button('Fixture'));
});

test('unlockWebTotp enters webTotpUnlocking waiting state instead of recognition and allows cancellation', async () => {
  let resolveUnlock;
  const calls = [];
  const { menu, root, button } = fixture({
    surface: 'popup',
    unlockWebTotp: () => new Promise(resolve => {
      calls.push('unlock');
      resolveUnlock = resolve;
    }),
    cancelWebTotp: async () => {
      calls.push('cancel');
      return { status: 'cancelled' };
    },
  });

  menu.show({ status: 'webTotpLocked' });
  button('打开 Keeva').emit('click');
  assert.equal(root.children[0].getAttribute('aria-busy'), 'true');
  assert.ok(root.text.includes('正在等待 Keeva 解锁…'));
  assert.ok(!root.text.includes('正在识别二维码…'));
  assert.ok(button('取消'));
  assert.ok(!button('取消识别'));

  button('取消').emit('click');
  await settle();
  assert.deepEqual(calls, ['unlock', 'cancel']);
  resolveUnlock({ status: 'webTotpPending' });
  await settle();
  assert.ok(root.text.includes('本次请求已取消'));
  assert.ok(!root.text.includes('请在 Keeva 主窗口确认保存'));

  menu.show({ status: 'webTotpLocked' });
  button('打开 Keeva').emit('click');
  assert.ok(root.text.includes('正在等待 Keeva 解锁…'));
  resolveUnlock({ status: 'webTotpPending' });
  await settle();
  assert.equal(root.children[0].getAttribute('aria-busy'), 'false');
  assert.ok(root.text.includes('请在 Keeva 主窗口确认保存'));
});

test('reloadRequired instructs the user to refresh instead of showing a generic cancellation', () => {
  const { menu, root } = fixture();
  menu.show({ status: 'reloadRequired' });
  assert.ok(root.text.includes('请刷新当前页面'));
  assert.ok(root.text.includes('刷新后即可自动填充'));
  assert.ok(!root.text.includes('本次请求已取消'));
});
