import test from 'node:test';
import assert from 'node:assert/strict';
import vm from 'node:vm';
import { readFileSync } from 'node:fs';
import { setImmediate as settle } from 'node:timers/promises';

// Synthetic document port. No real pages, browser profiles, or credentials.
function documentPort() {
  const fields = [],
    sent = [],
    targets = [],
    getUrlCalls = [];
  let worker, host, options, stage, nextFrame, mutationCallback, scanCount = 0;
  class Element {
    constructor(tagName) {
      this.tagName = tagName.toUpperCase();
      this.style = {};
      this.dataset = {};
      this.children = [];
      this.listeners = {};
      this.events = [];
      this.isConnected = true;
      this.nodeType = 1;
    }
    append(...items) {
      this.children.push(...items);
    }
    setAttribute() {}
    getAttribute() {
      return null;
    }
    attachShadow() {
      this.shadow = new Element('shadow');
      host = this;
      this.isConnected = false;
      return this.shadow;
    }
    getBoundingClientRect() {
      return { left: 20, right: 160, top: 20, bottom: 48, width: 140, height: 28 };
    }
    matches() {
      return false;
    }
    closest() {
      return null;
    }
    querySelector() {
      return null;
    }
    contains() {
      return false;
    }
    checkVisibility() {
      return true;
    }
    addEventListener(type, listener) {
      this.listeners[type] = listener;
    }
    emit(type, options = {}) {
      this.listeners[type]?.({ type, target: this, isTrusted: true, ...options });
    }
    dispatchEvent(event) {
      this.events.push(event);
      this.emit(event.type, { isTrusted: false });
    }
    focus() {
      doc.activeElement = this;
    }
  }
  class Input extends Element {
    constructor(role, type) {
      super('input');
      this.autocomplete = role;
      this.type = type;
      this.form = null;
      this.value = '';
    }
    get value() {
      return this.stored;
    }
    set value(v) {
      this.stored = v;
    }
  }
  const doc = new Element('document');
  doc.documentElement = new Element('html');
  doc.documentElement.append = (node) => {
    node.isConnected = true;
  };
  doc.hasFocus = () => true;
  doc.createElement = (tag) => new Element(tag);
  doc.querySelectorAll = (selector) => {
    if (selector === 'input') {
      scanCount++;
      return fields;
    }
    return [];
  };
  const user = new Input('username', 'text'),
    password = new Input('current-password', 'password'),
    otp = new Input('one-time-code', 'text');
  fields.push(user, password, otp);
  const window = new Element('window');
  const ctx = vm.createContext({
    document: doc,
    window,
    HTMLInputElement: Input,
    Event,
    crypto,
    location: new URL('https://site.fixture.test/login'),
    origin: 'https://site.fixture.test',
    innerWidth: 600,
    innerHeight: 700,
    MutationObserver: class {
      constructor(cb) {
        mutationCallback = cb;
      }
      observe() {}
    },
    setTimeout: fn => { return { callback: fn }; },
    clearTimeout() {},
    requestAnimationFrame: (fn) => {
      nextFrame = fn;
    },
    chrome: {
      runtime: {
        id: 'fixture',
        getURL: (p) => {
          getUrlCalls.push(p);
          return `chrome-extension://fixture/${p}`;
        },
        onMessage: {
          addListener: (cb) => {
            worker = cb;
          },
        },
        sendMessage: async (m) => {
          sent.push(m);
          if (m.action === 'appearance') return { appearance: {} };
          if (m.op === 'query') {
            targets.push(m.marker);
            return { status: 'ready', candidates: [] };
          }
          if (m.op === 'release') return { status: m.intent === 'copyTotp' ? 'copied' : 'filled' };
          return { status: 'cancelled' };
        },
      },
    },
    KeeluneUI: {
      applyAppearance() {},
      mount(_box, callbacks) {
        options = callbacks;
        return {
          show(view) {
            stage = view.status;
          },
          destroy() {},
        };
      },
    },
  });
  for (const path of ['../ui_assets.g.js', '../forms.js', '../content_dom.js', '../content.js'])
    vm.runInContext(readFileSync(new URL(path, import.meta.url), 'utf8'), ctx);
  function documentMessage(message) {
    return new Promise((resolve) => worker({ action: 'document', ...message }, { id: 'fixture' }, resolve));
  }
  return {
    user,
    password,
    otp,
    doc,
    win: window,
    host,
    ctx,
    Element,
    fields,
    sent,
    targets,
    getUrlCalls,
    trigger: host.shadow.children[1].children[0],
    get options() {
      return options;
    },
    get stage() {
      return stage;
    },
    get scanCount() {
      return scanCount;
    },
    resetScans() {
      scanCount = 0;
    },
    hasPendingFrame() {
      return Boolean(nextFrame);
    },
    mutate(records) {
      mutationCallback(records);
    },
    refresh() {
      const fn = nextFrame;
      nextFrame = undefined;
      fn?.();
    },
    documentMessage,
    toast(message, sender = { id: 'fixture' }) {
      worker({ action: 'toast', ...message }, sender, () => {});
      return host.shadow.children[1].children[2];
    },
    deliver(message, sender = { id: 'fixture' }) {
      let response;
      worker({ action: 'document', ...message }, sender, value => { response = value; });
      return response;
    },
  };
}

test('the inline menu shows its connecting state until the first query resolves', async () => {
  const page = documentPort();
  page.trigger.emit('click');
  assert.equal(page.stage, 'connecting');
  await settle();
  assert.equal(page.stage, 'ready');
});

test('page load and synthetic clicks do not request or fill credentials', async () => {
  const page = documentPort();
  page.trigger.emit('click', { isTrusted: false });
  await settle();
  assert.equal(
    page.sent.some((m) => m.action === 'field'),
    false,
  );
  assert.deepEqual(
    page.fields.map((f) => f.value),
    ['', '', ''],
  );
  page.trigger.emit('click');
  await settle();
  assert.equal(page.stage, 'ready');
  assert.equal(page.sent.at(-1).pair, true);
  assert.equal(page.sent.at(-1).fieldSet, 'usernamePassword');
  assert.deepEqual(
    page.fields.map((f) => f.value),
    ['', '', ''],
  );
});

test('a stale field cannot be filled; valid credentials leave the OTP untouched', async () => {
  const page = documentPort();
  page.trigger.emit('click');
  await settle();
  const release = {
    op: 'apply',
    fieldSet: 'usernamePassword',
    marker: page.targets[0],
    fields: { username: 'fixture', password: 'fixture-value' },
  };
  page.password.readOnly = true;
  assert.equal((await page.documentMessage(release)).valid, false);
  assert.deepEqual(
    page.fields.map((f) => f.value),
    ['', '', ''],
  );
  page.password.readOnly = false;
  assert.equal((await page.documentMessage(release)).valid, true);
  assert.deepEqual(
    page.fields.map((f) => f.value),
    ['fixture', 'fixture-value', ''],
  );
});

test('the single trigger follows editable fields; ordinary input hides it', async () => {
  const page = documentPort();
  page.doc.emit('focusin', { target: page.otp });
  page.refresh();
  page.trigger.emit('click');
  await settle();
  assert.equal(page.sent.at(-1).fieldSet, 'totp');
  page.options.close();
  page.password.readOnly = true;
  page.doc.emit('focusin', { target: page.password });
  page.refresh();
  assert.equal(page.trigger.hidden, true);
});

test('hovering a non-login input does not hide the focused login trigger', () => {
  const page = documentPort();
  page.doc.emit('focusin', { target: page.password });
  page.refresh();
  const search = new page.ctx.HTMLInputElement('search', 'text');
  page.fields.push(search);
  page.doc.emit('pointerover', { target: search });
  page.refresh();
  assert.equal(page.trigger.hidden, false);
});

test('TOTP card can copy with the fill offer without writing to the page', async () => {
  const page = documentPort();
  page.doc.emit('focusin', { target: page.otp });
  page.refresh();
  page.trigger.emit('click');
  await settle();
  assert.equal((await page.options.release({ entryToken: 'pick', intent: 'copyTotp' })).status, 'copied');
  assert.equal(page.sent.at(-1).intent, 'copyTotp');
  assert.equal(page.sent.at(-1).fieldSet, 'totp');
  assert.ok(page.fields.every(field => field.value === ''));
});

test('only worker messages can show non-sensitive shortcut feedback', () => {
  const page = documentPort();
  const toast = page.toast({ title: 'Not allowed' }, { id: 'page' });
  assert.equal(toast.hidden, true);
  page.toast({ title: 'Not allowed' }, { id: 'fixture', tab: { id: 1 } });
  assert.equal(toast.hidden, true);
  page.toast({ title: '已保存到密码库', tone: 'success' });
  assert.equal(toast.hidden, false);
  assert.equal(toast.dataset.tone, 'success');
  assert.equal(toast.textContent, '已保存到密码库');
});

test('an already applied selection cannot write into a form again', async () => {
  const page = documentPort();
  page.trigger.emit('click');
  await settle();
  const message = {op:'apply',marker:page.targets[0],fieldSet:'usernamePassword',fields:{username:'first',password:'synthetic'}};
  assert.equal((await page.documentMessage(message)).valid,true);
  page.user.value = 'updated-by-user';
  assert.equal((await page.documentMessage(message)).valid,false);
  assert.equal(page.user.value,'updated-by-user');
});


test('only an explicit connection retry can request authorization after a shortcut', async () => {
  const page = documentPort();
  await page.documentMessage({ op: 'shortcut' });
  await settle();
  await page.options.query({ search: 'fixture', pair: true, resetHost: true });
  await page.options.retry();
  await page.options.retry({ pair: true });
  await page.options.retry({ pair: true, resetHost: true });
  const queries = page.sent.filter(message => message.op === 'query');
  assert.deepEqual(queries.map(message => message.pair), [false, true, false, true, true]);
  assert.deepEqual(queries.map(message => message.resetHost), [false, false, false, false, true]);
});

test('popup retry with opening true initializes selection and preserves resetHost', async () => {
  const page = documentPort();
  await page.deliver({
    op: 'popup',
    command: 'retry',
    opening: true,
    pair: true,
    resetHost: true,
    contextKey: 'late-form',
  });
  const queries = page.sent.filter(message => message.op === 'query');
  assert.equal(queries.length, 1);
  assert.equal(queries[0].pair, true);
  assert.equal(queries[0].resetHost, true);

  await page.deliver({
    op: 'popup',
    command: 'open',
    opening: true,
    pair: true,
    resetHost: true,
    contextKey: 'open-cannot-reset',
  });
  const afterOpen = page.sent.filter(message => message.op === 'query');
  assert.equal(afterOpen.length, 2);
  assert.equal(afterOpen[1].pair, true);
  assert.equal(afterOpen[1].resetHost, false);
});


test('a worker can fill a visible explicit OTP without opening a field selection', () => {
  const page = documentPort();
  Object.defineProperty(page.otp, 'value', {
    get() { return this.stored; },
    set() { throw new Error('page setter must not receive the code'); },
  });
  const response = page.deliver({ op: 'fillWebTotp', code: '482619' });
  assert.equal(response?.filled, true);
  assert.deepEqual(page.fields.map(field => field.value), ['', '', '482619']);
  assert.deepEqual(page.otp.events.map(event => [event.type, event.bubbles]), [['input', true], ['change', true]]);
  assert.equal(page.otp.events[0].composed, true);
  assert.equal(page.sent.some(message => message.action === 'field'), false);
});


test('document description reports current visible explicit OTP availability', () => {
  const page = documentPort();
  assert.equal(page.deliver({ op: 'describe' }).hasTotp, true);
  page.otp.readOnly = true;
  assert.equal(page.deliver({ op: 'describe' }).hasTotp, false);
  page.otp.readOnly = false;
  page.otp.getBoundingClientRect = () => ({ left: 20, right: 160, top: 800, bottom: 828, width: 140, height: 28 });
  assert.equal(page.deliver({ op: 'describe' }).hasTotp, false);
});


test('web OTP fill ignores one-time-code fields inside non-login forms', () => {
  const page = documentPort();
  page.otp.form = {
    action: '/checkout',
    id: '',
    name: '',
    getAttribute: () => null,
    querySelectorAll: () => [],
  };
  assert.equal(page.deliver({ op: 'describe' }).hasTotp, false);
  assert.equal(page.deliver({ op: 'fillWebTotp', code: '482619' }).filled, false);
  assert.equal(page.otp.value, '');
});


test('web OTP fill chooses a focused explicit target and rejects unfocused ambiguity', () => {
  const page = documentPort();
  page.user.autocomplete = 'one-time-code';
  assert.equal(page.deliver({ op: 'fillWebTotp', code: '482619' }).filled, false);
  page.doc.activeElement = page.user;
  assert.equal(page.deliver({ op: 'fillWebTotp', code: '482619' }).filled, true);
  assert.deepEqual(page.fields.map(field => field.value), ['482619', '', '']);
  page.user.autocomplete = '';
  page.otp.autocomplete = '';
  assert.equal(page.deliver({ op: 'fillWebTotp', code: '603274' }).filled, false);
  assert.deepEqual(page.fields.map(field => field.value), ['482619', '', '']);
});

test('web OTP fill rejects hidden, disconnected, disabled, read-only and offscreen targets', () => {
  const cases = [
    page => { page.doc.hidden = true; },
    page => { page.otp.isConnected = false; },
    page => { page.otp.hidden = true; },
    page => { page.otp.disabled = true; },
    page => { page.otp.readOnly = true; },
    page => { page.otp.checkVisibility = () => false; },
    page => { page.otp.getBoundingClientRect = () => ({ left: 800, right: 940, top: 20, bottom: 48, width: 140, height: 28 }); },
  ];
  for (const change of cases) {
    const page = documentPort();
    change(page);
    assert.equal(page.deliver({ op: 'fillWebTotp', code: '482619' }).filled, false);
    assert.equal(page.otp.value, '');
    assert.equal(page.otp.events.length, 0);
  }
});

test('only extension worker messages can fill a web OTP', () => {
  const page = documentPort();
  for (const sender of [{ id: 'page' }, { id: 'fixture', tab: { id: 7 } }]) {
    assert.equal(page.deliver({ op: 'fillWebTotp', code: '482619' }, sender), undefined);
    assert.equal(page.otp.value, '');
  }
  assert.equal(page.sent.some(message => message.action === 'capture' || message.action === 'webTotpBegin'), false);
});

test('describe and web OTP fill reject opaque origins on location or globalThis', () => {
  for (const makeOpaque of [
    ctx => { ctx.location = { origin: 'null', href: 'https://site.fixture.test/login', pathname: '/login' }; },
    ctx => { ctx.origin = 'null'; },
  ]) {
    const fields = [];
    let worker;
    class Element {
      constructor(tag) {
        this.tagName = tag.toUpperCase();
        this.style = {};
        this.children = [];
        this.listeners = {};
        this.events = [];
        this.isConnected = true;
      }
      append(...items) { this.children.push(...items); }
      setAttribute() {}
      getAttribute() { return null; }
      attachShadow() { this.shadow = new Element('shadow'); return this.shadow; }
      getBoundingClientRect() { return { left: 20, right: 160, top: 20, bottom: 48, width: 140, height: 28 }; }
      matches() { return false; }
      closest() { return null; }
      checkVisibility() { return true; }
      addEventListener(type, listener) { this.listeners[type] = listener; }
      dispatchEvent(event) { this.events.push(event); }
    }
    class Input extends Element {
      constructor(role, type) {
        super('input');
        this.autocomplete = role;
        this.type = type;
        this.form = null;
        this.stored = '';
      }
      get value() { return this.stored; }
      set value(v) { this.stored = v; }
    }
    const doc = new Element('document');
    doc.documentElement = new Element('html');
    doc.hasFocus = () => true;
    doc.createElement = tag => new Element(tag);
    doc.querySelectorAll = selector => (selector === 'input' ? fields : []);
    const otp = new Input('one-time-code', 'text');
    fields.push(otp);
    const ctx = vm.createContext({
      document: doc,
      window: new Element('window'),
      HTMLInputElement: Input,
      Event,
      crypto,
      location: new URL('https://site.fixture.test/login'),
      origin: 'https://site.fixture.test',
      innerWidth: 600,
      innerHeight: 700,
      MutationObserver: class { observe() {} },
      requestAnimationFrame: () => {},
      chrome: {
        runtime: {
          id: 'fixture',
          getURL: p => `chrome-extension://fixture/${p}`,
          onMessage: { addListener: cb => { worker = cb; } },
          sendMessage: async () => ({ appearance: {} }),
        },
      },
      KeeluneUI: { applyAppearance() {}, mount() { return { show() {}, destroy() {} }; } },
    });
    makeOpaque(ctx);
    for (const path of ['../ui_assets.g.js', '../forms.js', '../content_dom.js', '../content.js'])
      vm.runInContext(readFileSync(new URL(path, import.meta.url), 'utf8'), ctx);
    let described, filled;
    worker({ action: 'document', op: 'describe' }, { id: 'fixture' }, v => { described = v; });
    worker({ action: 'document', op: 'fillWebTotp', code: '482619' }, { id: 'fixture' }, v => { filled = v; });
    assert.deepEqual({ ...described }, { supported: false, hasTotp: false, focused: false });
    assert.deepEqual({ ...filled }, { filled: false });
    assert.equal(otp.value, '');
    assert.equal(otp.events.length, 0);
  }
});

test('content inlines KeeluneAssets css and brand data URI without runtime.getURL', () => {
  const page = documentPort();
  const sheet = page.host.shadow.children[0];
  const mark = page.trigger.children[0];
  assert.equal(sheet.tagName, 'STYLE');
  assert.equal(sheet.textContent, page.ctx.KeeluneAssets.css);
  assert.equal(mark.src, page.ctx.KeeluneAssets.brandUrl);
  assert.deepEqual(page.getUrlCalls, []);
});

test('pointerover never scans synchronously and place/begin/describe/valid reuse single collection', async () => {
  const page = documentPort();
  page.resetScans();
  page.doc.emit('pointerover', { target: page.otp });
  assert.equal(page.scanCount, 0, 'pointerover must not perform synchronous forms scan');
  page.refresh();
  page.resetScans();
  assert.equal(page.deliver({ op: 'describe' }).hasTotp, true);
  assert.equal(page.scanCount, 1, 'describe must reuse a single scan');
  page.resetScans();
  page.trigger.emit('click');
  await settle();
  assert.equal(page.scanCount, 1, 'begin + initial query validation must reuse a single scan');
  page.resetScans();
  page.win.emit('scroll');
  page.refresh();
  assert.equal(page.scanCount, 1, 'place with active selection must pass single collection to valid');
});

test('MutationObserver filters irrelevant DOM mutations while keeping heading, form, visibility and field updates', () => {
  const page = documentPort();
  page.refresh();
  const unrelated = new page.Element('span');
  page.mutate([
    { type: 'childList', target: page.doc.documentElement, addedNodes: [unrelated], removedNodes: [] },
    { type: 'attributes', target: unrelated, attributeName: 'style' },
    { type: 'attributes', target: unrelated, attributeName: 'class' },
    { type: 'childList', target: page.doc.documentElement, addedNodes: [page.host], removedNodes: [] },
  ]);
  assert.equal(page.hasPendingFrame(), false, 'irrelevant DOM mutations must not schedule place()');

  const heading = new page.Element('h2');
  heading.matches = sel => sel.includes('h2');
  heading.closest = sel => (sel.includes('h2') ? heading : null);
  const form = new page.Element('form');
  form.matches = sel => sel.includes('form');
  const modal = new page.Element('div');
  modal.querySelector = sel => (sel.includes('input') ? page.user : null);

  for (const record of [
    { type: 'childList', target: heading, addedNodes: [{ nodeType: 3 }], removedNodes: [] },
    { type: 'attributes', target: form, attributeName: 'action' },
    { type: 'attributes', target: modal, attributeName: 'hidden' },
    { type: 'attributes', target: page.password, attributeName: 'readonly' },
  ]) {
    page.mutate([record]);
    assert.equal(page.hasPendingFrame(), true, `relevant mutation (${record.type}/${record.attributeName || 'text'}) must schedule`);
    page.refresh();
  }
});

test('successful fill closes menu with notifyWorker=false without redundant close IPC', async () => {
  const page = documentPort();
  page.trigger.emit('click');
  await settle();
  await page.options.release({ entryToken: 'pick', intent: 'fill' });
  assert.equal(
    page.sent.some(m => m.action === 'field' && m.op === 'close'),
    false,
    'filled outcome must not emit redundant close IPC',
  );
  page.trigger.emit('click');
  await settle();
  page.options.close();
  assert.equal(
    page.sent.some(m => m.action === 'field' && m.op === 'close'),
    true,
    'explicit cancel/close must still emit close IPC',
  );
});
