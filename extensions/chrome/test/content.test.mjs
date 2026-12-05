import test from 'node:test';
import assert from 'node:assert/strict';
import vm from 'node:vm';
import { readFileSync } from 'node:fs';
import { setImmediate as settle } from 'node:timers/promises';

// Synthetic document port. No real pages, browser profiles, or credentials.
function documentPort() {
  const fields = [],
    sent = [],
    targets = [];
  let worker, host, options, stage, nextFrame;
  class Element {
    constructor(tagName) {
      this.tagName = tagName.toUpperCase();
      this.style = {};
      this.children = [];
      this.listeners = {};
      this.isConnected = true;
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
  doc.querySelectorAll = (selector) => (selector === 'input' ? fields : []);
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
    innerWidth: 600,
    innerHeight: 700,
    MutationObserver: class {
      observe() {}
    },
    requestAnimationFrame: (fn) => {
      nextFrame = fn;
    },
    chrome: {
      runtime: {
        id: 'fixture',
        getURL: (p) => `chrome-extension://fixture/${p}`,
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
  for (const path of ['../forms.js', '../content.js'])
    vm.runInContext(readFileSync(new URL(path, import.meta.url), 'utf8'), ctx);
  function documentMessage(message) {
    return new Promise((resolve) => worker({ action: 'document', ...message }, { id: 'fixture' }, resolve));
  }
  return {
    user,
    password,
    otp,
    doc,
    fields,
    sent,
    targets,
    trigger: host.shadow.children[1].children[0],
    get options() {
      return options;
    },
    get stage() {
      return stage;
    },
    refresh() {
      nextFrame?.();
    },
    documentMessage,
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
  await page.options.query({ search: 'fixture' });
  await page.options.retry();
  await page.options.retry({ pair: true });
  assert.deepEqual(page.sent.filter(message => message.op === 'query').map(message => message.pair),
    [false, false, false, true]);
});
