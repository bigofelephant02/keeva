import test from 'node:test';
import assert from 'node:assert/strict';
import vm from 'node:vm';
import { readFileSync } from 'node:fs';
import { setImmediate as settle } from 'node:timers/promises';

function documentPort({ qrElements = [], isTotpProbe = false, xhtml = false } = {}) {
  const fields = [],
    sent = [],
    targets = [],
    getUrlCalls = [],
    timers = [];
  let worker, host, options, stage, nextFrame, mutationCallback, scanCount = 0, loadListener;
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
      if (this === doc && type === 'load') loadListener = listener;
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
  if (xhtml) {
    doc.contentType = 'application/xhtml+xml';
    doc.documentElement.namespaceURI = 'http://www.w3.org/1999/xhtml';
  }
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
    if (selector === 'img,canvas,svg') return qrElements;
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
    btoa,
    Uint8Array,
    Uint8ClampedArray,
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
    setTimeout: fn => { const entry = { callback: fn, cancelled: false }; timers.push(entry); return entry; },
    clearTimeout(entry) { if (entry) entry.cancelled = true; },
    requestAnimationFrame: (fn) => {
      nextFrame = fn;
    },
    Image: class extends Element {
      constructor() {
        super('img');
        this.complete = true;
        this.naturalWidth = 180;
        this.naturalHeight = 180;
      }
      set src(v) { this._src = v; }
      get src() { return this._src; }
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
          if (m.action === 'probeQr') return { isTotp: isTotpProbe };
          if (m.action === 'webTotpElement') {
            return m.op === 'begin' ? { status: 'webTotpLocked' } : { status: 'webTotpPending' };
          }
          if (m.op === 'query') {
            targets.push(m.marker);
            return { status: 'ready', candidates: [] };
          }
          if (m.op === 'release') return { status: m.intent === 'copyTotp' ? 'copied' : 'filled' };
          return { status: 'cancelled' };
        },
      },
    },
    KeevaUI: {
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
  if (xhtml) ctx.HTMLElement = Element;
  for (const path of ['../ui_assets.g.js', '../forms.js', '../content_dom.js', '../qr_dom.js', '../content.js'])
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
    qrBadge: host.shadow.children[1].children[3],
    async flushTimers() {
      const pending = timers.splice(0).filter((t) => !t.cancelled);
      for (const t of pending) t.callback();
      await settle();
    },
    emitLoad(target) { loadListener?.({ target }); },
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
    deliverWorker(message, sender = { id: 'fixture' }) {
      worker(message, sender, () => {});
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
      KeevaUI: { applyAppearance() {}, mount() { return { show() {}, destroy() {} }; } },
    });
    makeOpaque(ctx);
    for (const path of ['../ui_assets.g.js', '../forms.js', '../content_dom.js', '../qr_dom.js', '../content.js'])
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

test('content inlines KeevaAssets css and brand data URI without runtime.getURL', () => {
  const page = documentPort();
  const sheet = page.host.shadow.children[0];
  const mark = page.trigger.children[0];
  assert.equal(sheet.tagName, 'STYLE');
  assert.equal(sheet.textContent, page.ctx.KeevaAssets.css);
  assert.equal(mark.src, page.ctx.KeevaAssets.brandUrl);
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

test('inline QR badge appears for TOTP QR, handles begin/unlock/saved lifecycle, and ignores untrusted clicks', async () => {
  const page = documentPort({ isTotpProbe: true });
  const qrCanvas = new page.Element('canvas');
  qrCanvas.width = 180;
  qrCanvas.height = 180;
  qrCanvas.getBoundingClientRect = () => ({ left: 40, top: 80, right: 220, bottom: 260, width: 180, height: 180 });
  qrCanvas.getContext = () => ({
    fillStyle: '',
    fillRect() {},
    drawImage() {},
    getImageData(_x, _y, w, h) {
      return { data: new Uint8ClampedArray(w * h * 4).fill(55) };
    },
  });
  qrCanvas.toDataURL = () => 'data:image/png;base64,iVBORw==';
  const originalCreate = page.doc.createElement;
  page.doc.createElement = (tag) => {
    if (tag === 'canvas') {
      const temp = new page.Element('canvas');
      temp.getContext = qrCanvas.getContext;
      temp.toDataURL = qrCanvas.toDataURL;
      return temp;
    }
    return originalCreate(tag);
  };

  page.qrBadge.getBoundingClientRect = () => ({ width: 112, height: 30 });
  await page.flushTimers();
  assert.equal(page.qrBadge.hidden, true);

  const img = new page.Element('img');
  img.complete = true;
  img.naturalWidth = 180;
  img.naturalHeight = 180;
  img.src = 'data:image/png;base64,qr';
  img.getBoundingClientRect = () => ({ left: 40, top: 80, right: 220, bottom: 260, width: 180, height: 180 });
  const parent = page.doc.documentElement;
  parent.children.push(img);
  page.doc.querySelectorAll = (selector) => {
    if (selector === 'input') return page.fields;
    if (selector === 'img,canvas,svg') return [img];
    return [];
  };
  page.mutate([{ type: 'childList', target: parent, addedNodes: [img], removedNodes: [] }]);
  await page.flushTimers();
  assert.equal(page.qrBadge.hidden, false);
  assert.equal(page.qrBadge.children[1].textContent, '保存到 Keeva');

  page.trigger.emit('click');
  await settle();
  assert.equal(page.qrBadge.hidden, true);
  page.options.close();
  assert.equal(page.qrBadge.hidden, false);

  page.qrBadge.emit('click', { isTrusted: false });
  await settle();
  assert.equal(page.sent.some((m) => m.action === 'webTotpElement'), false);

  page.qrBadge.emit('click');
  await settle();
  const beginMsg = page.sent.find((m) => m.action === 'webTotpElement' && m.op === 'begin');
  assert.ok(beginMsg);
  assert.equal(beginMsg.imageDataUrl, 'data:image/png;base64,iVBORw==');
  assert.equal(page.qrBadge.children[1].textContent, '打开 Keeva 解锁');

  page.qrBadge.emit('click');
  await settle();
  assert.ok(page.sent.some((m) => m.action === 'webTotpElement' && m.op === 'unlock' && m.contextKey === beginMsg.contextKey));
  assert.equal(page.qrBadge.children[1].textContent, '请在 Keeva 确认');

  page.deliverWorker({ action: 'webTotpStatus', view: { status: 'webTotpSaved', filled: true } });
  assert.equal(page.qrBadge.hidden, true);
  page.mutate([{ type: 'childList', target: parent, addedNodes: [img], removedNodes: [] }]);
  await page.flushTimers();
  assert.equal(page.qrBadge.hidden, true);
});

for (const fixture of [
  { name: 'SVG', tagName: 'svg', namespaceURI: 'http://www.w3.org/2000/svg', contentType: 'image/svg+xml', htmlConstructor: true },
  { name: 'XML', tagName: 'rss', namespaceURI: null, contentType: 'application/xml' },
  { name: 'missing-root', tagName: null, contentType: 'application/xml' },
]) {
  test(`${fixture.name} documents skip content initialization without side effects`, () => {
    const calls = { create: 0, listen: 0, send: 0, observe: 0, append: 0 };
    class HTMLElement {}
    const documentElement = fixture.tagName ? {
      tagName: fixture.tagName,
      namespaceURI: fixture.namespaceURI,
      append() { calls.append++; },
    } : null;
    const ctx = vm.createContext({
      document: {
        documentElement,
        contentType: fixture.contentType,
        createElement() { calls.create++; return { style: undefined }; },
        addEventListener() { calls.listen++; },
      },
      HTMLElement: fixture.htmlConstructor ? HTMLElement : undefined,
      window: { addEventListener() { calls.listen++; } },
      MutationObserver: class {
        observe() { calls.observe++; }
      },
      chrome: {
        runtime: {
          id: 'fixture',
          onMessage: { addListener() { calls.listen++; } },
          async sendMessage() { calls.send++; return {}; },
        },
      },
    });
    assert.doesNotThrow(() => {
      for (const path of ['../ui_assets.g.js', '../forms.js', '../content_dom.js', '../qr_dom.js', '../content.js'])
        vm.runInContext(readFileSync(new URL(path, import.meta.url), 'utf8'), ctx);
    });
    assert.equal(ctx.KeevaContentDom.isHtmlDocument(), false);
    assert.deepEqual(calls, { create: 0, listen: 0, send: 0, observe: 0, append: 0 });
  });
}

test('XHTML documents still initialize the shadow UI and worker listener', () => {
  const page = documentPort({ xhtml: true });
  assert.ok(page.doc.documentElement instanceof page.ctx.HTMLElement);
  assert.equal(page.ctx.KeevaContentDom.isHtmlDocument(), true);
  assert.ok(page.host.shadow);
  assert.equal(page.host.isConnected, true);
  assert.equal(page.trigger.hidden, false);
  assert.equal(page.deliver({ op: 'describe' }).supported, true);
  assert.ok(page.sent.some(message => message.action === 'appearance'));
});

test('frames without inputs or media defer shadow UI, appearance IPC, and scroll work until SPA inserts a form', async () => {
  const fields = [], sent = [], timers = [];
  let attachCalls = 0, nextFrame, mutationCallback, worker;
  class El {
    constructor(tag) {
      this.tagName = tag.toUpperCase();
      this.style = {};
      this.dataset = {};
      this.children = [];
      this.listeners = {};
      this.isConnected = true;
      this.nodeType = 1;
    }
    append(...items) { this.children.push(...items); }
    setAttribute() {}
    getAttribute() { return null; }
    attachShadow() {
      attachCalls++;
      this.shadow = new El('shadow');
      this.isConnected = false;
      return this.shadow;
    }
    getBoundingClientRect() { return { left: 20, right: 160, top: 20, bottom: 48, width: 140, height: 28 }; }
    matches() { return false; }
    closest() { return null; }
    querySelector() { return null; }
    contains() { return false; }
    checkVisibility() { return true; }
    addEventListener(type, fn) { this.listeners[type] = fn; }
    emit(type, opts = {}) { this.listeners[type]?.({ type, target: this, isTrusted: true, ...opts }); }
  }
  class Input extends El {
    constructor(role, type) { super('input'); this.autocomplete = role; this.type = type; this.form = null; this.value = ''; }
  }
  const doc = new El('document');
  doc.documentElement = new El('html');
  doc.documentElement.append = (n) => { n.isConnected = true; };
  doc.createElement = (tag) => new El(tag);
  doc.querySelectorAll = (sel) => (sel === 'input' ? fields : []);
  doc.hasFocus = () => true;
  const win = new El('window');
  const ctx = vm.createContext({
    document: doc,
    window: win,
    HTMLInputElement: Input,
    Event,
    crypto,
    btoa,
    Uint8Array,
    Uint8ClampedArray,
    location: new URL('https://idle.fixture.test/article'),
    origin: 'https://idle.fixture.test',
    innerWidth: 600,
    innerHeight: 700,
    MutationObserver: class { constructor(cb) { mutationCallback = cb; } observe() {} },
    setTimeout: (fn) => { const t = { cb: fn, cancelled: false }; timers.push(t); return t; },
    clearTimeout: (t) => { if (t) t.cancelled = true; },
    requestAnimationFrame: (fn) => { nextFrame = fn; },
    chrome: {
      runtime: {
        id: 'fixture',
        onMessage: { addListener(cb) { worker = cb; } },
        sendMessage: async (m) => { sent.push(m); return { appearance: {} }; },
      },
    },
    KeevaUI: { applyAppearance() {}, mount() { return { show() {}, destroy() {} }; } },
  });
  for (const p of ['../ui_assets.g.js', '../forms.js', '../content_dom.js', '../qr_dom.js', '../content.js']) {
    vm.runInContext(readFileSync(new URL(p, import.meta.url), 'utf8'), ctx);
  }
  // Idle page: zero ShadowRoot, zero appearance IPC, zero scroll rAF or QR scan timers.
  win.emit('scroll');
  win.emit('resize');
  mutationCallback([{ type: 'attributes', target: new El('div'), attributeName: 'class' }]);
  assert.equal(attachCalls, 0);
  assert.equal(sent.length, 0);
  assert.equal(nextFrame, undefined);
  assert.equal(timers.length, 0);

  // SPA dynamically inserts a login form -> mounts ShadowRoot + requests appearance cleanly.
  const user = new Input('username', 'text');
  const pass = new Input('current-password', 'password');
  fields.push(user, pass);
  mutationCallback([{ type: 'childList', target: doc.documentElement, addedNodes: [user, pass], removedNodes: [] }]);
  assert.ok(nextFrame, 'SPA form insertion must schedule place()');
  nextFrame();
  await settle();
  assert.equal(attachCalls, 1);
  assert.ok(sent.some(m => m.action === 'appearance'));
  let described;
  worker({ action: 'document', op: 'describe' }, { id: 'fixture' }, (r) => { described = r; });
  assert.equal(described.supported, true);
});

test('baidu login dialog with secondary forgot/register buttons and hidden honeypot fills username and password', async () => {
  const page = documentPort();
  page.fields.length = 0;
  const heading = new page.Element('h2');
  heading.textContent = '账号登录';
  const submit = new page.Element('input');
  submit.value = '登录';
  const forgot = new page.Element('button');
  forgot.textContent = '忘记密码';
  const register = new page.Element('button');
  register.textContent = '立即注册';
  const modalForm = {
    action: 'https://passport.baidu.com/v2/api/?login',
    id: 'TANGRAM__PSP_11__form',
    name: '',
    getAttribute: () => null,
    querySelectorAll: () => [heading, submit, forgot, register],
  };
  const honeypot = new page.ctx.HTMLInputElement('off', 'password');
  honeypot.hidden = true;
  honeypot.form = modalForm;
  const user = new page.ctx.HTMLInputElement('off', 'text');
  user.name = 'userName';
  user.id = 'TANGRAM__PSP_11__userName';
  user.placeholder = '手机号/用户名/邮箱';
  user.form = modalForm;
  const pass = new page.ctx.HTMLInputElement('off', 'password');
  pass.name = 'password';
  pass.id = 'TANGRAM__PSP_11__password';
  pass.placeholder = '密码';
  pass.form = modalForm;
  page.fields.push(honeypot, user, pass);

  assert.equal(page.deliver({ op: 'describe' }).supported, true);
  page.trigger.emit('click');
  await settle();
  const applied = await page.documentMessage({
    op: 'apply',
    fieldSet: 'usernamePassword',
    marker: page.targets.at(-1),
    fields: { username: 'synthetic-baidu-user', password: 'synthetic-baidu-pass' },
  });
  assert.equal(applied.valid, true);
  assert.equal(user.value, 'synthetic-baidu-user');
  assert.equal(pass.value, 'synthetic-baidu-pass');
  assert.equal(honeypot.value, '');
});

test('focused unrecognized input supports explicit popup fallback without showing automatic trigger', async () => {
  const page = documentPort();
  page.fields.length = 0;
  const obscure = new page.ctx.HTMLInputElement('', 'text');
  obscure.name = 'x9a2';
  obscure.id = 'f0';
  page.fields.push(obscure);
  page.doc.emit('focusin', { target: obscure });
  page.refresh();
  assert.equal(page.trigger.hidden, true);

  page.doc.activeElement = obscure;
  assert.equal(page.deliver({ op: 'describe' }).supported, true);
  const popupReply = await page.documentMessage({
    op: 'popup',
    command: 'open',
    opening: true,
    pair: false,
    contextKey: 'fallback-ctx',
  });
  assert.equal(popupReply.status, 'ready');
  assert.equal(popupReply.fieldSet, 'username');
  const applied = await page.documentMessage({
    op: 'apply',
    fieldSet: 'username',
    marker: page.targets.at(-1),
    fields: { username: 'synthetic-fallback-user' },
  });
  assert.equal(applied.valid, true);
  assert.equal(obscure.value, 'synthetic-fallback-user');
});

test('split 6-cell OTP fills one digit per cell with input and change events', async () => {
  const page = documentPort();
  page.fields.length = 0;
  const cells = Array.from({ length: 6 }, (_, i) => {
    const cell = new page.ctx.HTMLInputElement('one-time-code', 'text');
    cell.id = `code-${i}`;
    cell.maxLength = 1;
    return cell;
  });
  page.fields.push(...cells);
  assert.equal(page.deliver({ op: 'describe' }).supported, true);
  page.trigger.emit('click');
  await settle();
  const applied = await page.documentMessage({
    op: 'apply',
    fieldSet: 'totp',
    marker: page.targets.at(-1),
    fields: { totp: '482619' },
  });
  assert.equal(applied.valid, true);
  assert.deepEqual(
    cells.map((c) => c.value),
    ['4', '8', '2', '6', '1', '9'],
  );
  assert.ok(cells.every((c) => c.events.map((e) => e.type).join(',') === 'input,change'));
});

test('document_start attest.js answers top-frame identity probes and deduplicates content.js attest handling', async () => {
  const listeners = [];
  const sent = [];
  const ctx = vm.createContext({
    chrome: {
      runtime: {
        id: 'fixture',
        onMessage: { addListener: (cb) => listeners.push(cb) },
        sendMessage: async (m) => {
          sent.push(m);
          return { origin: 'https://bbs.nga.cn', documentId: 'top-doc', frameId: 0 };
        },
      },
    },
  });
  vm.runInContext(readFileSync(new URL('../attest.js', import.meta.url), 'utf8'), ctx);
  assert.equal(listeners.length, 1);
  assert.equal(ctx.__keevaAttestInstalled, true);

  let ignored = false;
  listeners[0]({ action: 'document', op: 'attest' }, { id: 'fixture', tab: { id: 1 } }, () => { ignored = true; });
  listeners[0]({ action: 'document', op: 'attest' }, { id: 'other-ext' }, () => { ignored = true; });
  await settle();
  assert.equal(ignored, false);
  assert.equal(sent.length, 0);

  const proof = await new Promise((resolve) => {
    const keptOpen = listeners[0]({ action: 'document', op: 'attest' }, { id: 'fixture' }, resolve);
    assert.equal(keptOpen, true);
  });
  assert.deepEqual(
    sent.map((m) => ({ ...m })),
    [{ action: 'identity' }],
  );
  assert.deepEqual(proof, { origin: 'https://bbs.nga.cn', documentId: 'top-doc', frameId: 0 });

  // When attest.js has already registered in the same isolated world, content.js yields attest handling.
  const page = documentPort();
  page.ctx.__keevaAttestInstalled = true;
  const beforeSent = page.sent.length;
  const reply = page.deliverWorker({ action: 'document', op: 'attest' });
  await settle();
  assert.equal(reply, undefined);
  assert.equal(page.sent.length, beforeSent);
});

test('GitHub Confirm access sudo page recognizes OTP inline trigger and fills totp from popup', async () => {
  const page = documentPort();
  page.fields.length = 0;
  page.ctx.location = new URL('https://github.com/sessions/sudo');
  const heading = new page.Element('h1');
  heading.textContent = 'Confirm access';
  const submit = new page.Element('button');
  submit.textContent = 'Verify';
  const sudoForm = {
    action: 'https://github.com/sessions/sudo',
    id: '',
    name: '',
    getAttribute: () => null,
    querySelectorAll: () => [heading, submit],
  };
  const otpInput = new page.ctx.HTMLInputElement('off', 'text');
  otpInput.name = 'app_otp';
  otpInput.id = 'app_totp';
  otpInput.placeholder = 'XXXXXX';
  otpInput.inputMode = 'numeric';
  otpInput.form = sudoForm;
  page.fields.push(otpInput);

  page.doc.activeElement = otpInput;
  page.doc.emit('focusin', { target: otpInput });
  page.refresh();
  assert.equal(page.trigger.hidden, false, 'inline Keeva trigger must appear on sudo OTP field');
  assert.equal(page.deliver({ op: 'describe' }).supported, true);

  const popupReply = await page.documentMessage({
    op: 'popup',
    command: 'open',
    opening: true,
    pair: false,
    contextKey: 'github-sudo-otp',
  });
  assert.equal(popupReply.status, 'ready');
  assert.equal(popupReply.fieldSet, 'totp');

  const applied = await page.documentMessage({
    op: 'apply',
    fieldSet: 'totp',
    marker: page.targets.at(-1),
    fields: { totp: '482619' },
  });
  assert.equal(applied.valid, true);
  assert.equal(otpInput.value, '482619');
});

test('focused unrecognized OTP input on non-login URL falls back to totp instead of username in popup', async () => {
  const page = documentPort();
  page.fields.length = 0;
  page.ctx.location = new URL('https://github.com/settings/passkeys/register');
  const sudoOtp = new page.ctx.HTMLInputElement('off', 'text');
  sudoOtp.name = 'app_otp';
  sudoOtp.id = 'app_totp';
  sudoOtp.placeholder = 'XXXXXX';
  sudoOtp.inputMode = 'numeric';
  page.fields.push(sudoOtp);

  page.doc.activeElement = sudoOtp;
  page.doc.emit('focusin', { target: sudoOtp });
  page.refresh();
  assert.equal(page.trigger.hidden, true, 'non-login URL must not show automatic inline trigger');
  assert.equal(page.deliver({ op: 'describe' }).supported, true);

  const popupReply = await page.documentMessage({
    op: 'popup',
    command: 'open',
    opening: true,
    pair: false,
    contextKey: 'sudo-fallback-otp',
  });
  assert.equal(popupReply.status, 'ready');
  assert.equal(popupReply.fieldSet, 'totp');

  const applied = await page.documentMessage({
    op: 'apply',
    fieldSet: 'totp',
    marker: page.targets.at(-1),
    fields: { totp: '739104' },
  });
  assert.equal(applied.valid, true);
  assert.equal(sudoOtp.value, '739104');
});
