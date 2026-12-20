import test from 'node:test';
import assert from 'node:assert/strict';
import '../forms.js';
const { inspectForm, planFor, initialField } = globalThis.KeevaForms;
const field = (autocomplete, type = 'text', props = {}) => ({ autocomplete, type, ...props });
const user = field('username');
const password = field('current-password', 'password');
const otp = field('one-time-code');

test('six login layouts request editable credentials and ask separately for a code', () => {
  for (const [fields, expected] of [
    [[user, password], 'usernamePassword'],
    [[user, password, otp], 'usernamePassword'],
    [[user], 'username'],
    [[password], 'password'],
    [[otp], 'totp'],
    [[password, otp], 'password'],
  ]) {
    const form = inspectForm(fields, 'Sign in');
    assert.equal(planFor(form, fields[0]).fieldSet, expected);
    if (fields.includes(otp)) assert.equal(planFor(form, otp).fieldSet, 'totp');
  }
});

test('ordinary text, registration and change-password forms never expose an entry point', () => {
  for (const [fields, context] of [
    [[field(''), field('email', 'email')], 'Subscribe'],
    [[user, password], 'Create an account'],
    [[user, password, field('new-password', 'password')], 'Sign in'],
    [[password, field('', 'password')], 'Change password'],
    [[field('current-password', 'text')], 'Sign in'],
  ])
    assert.deepEqual(inspectForm(fields, context), {});
});

test('baidu-style login with hidden password honeypot, off autocomplete, and unlabeled username is recognized', () => {
  const honeypot = field('off', 'password', { hidden: true });
  const baiduUser = field('off', 'text', {
    name: 'userName',
    id: 'TANGRAM__PSP_11__userName',
    placeholder: '手机号/用户名/邮箱',
  });
  const baiduPass = field('off', 'password', {
    name: 'password',
    id: 'TANGRAM__PSP_11__password',
    placeholder: '密码',
  });
  const form = inspectForm([honeypot, baiduUser, baiduPass], '');
  assert.equal(form.username, baiduUser);
  assert.equal(form.password, baiduPass);
  assert.equal(planFor(form, baiduUser).fieldSet, 'usernamePassword');

  const unlabeledUser = field('nope', 'text', { name: 'acct_x1', id: 'f0' });
  const plainPass = field('false', 'password', { name: 'p0' });
  const inferred = inspectForm([unlabeledUser, plainPass], '');
  assert.equal(inferred.username, unlabeledUser);
  assert.equal(inferred.password, plainPass);

  const searchBeforePass = field('', 'text', { name: 'search_query', placeholder: '搜索' });
  const noSearch = inspectForm([searchBeforePass, plainPass], '');
  assert.equal(noSearch.username, undefined);
  assert.equal(noSearch.password, plainPass);
});

test('split 6-cell OTP inputs produce a single totp plan targeting all cells', () => {
  const cells = Array.from({ length: 6 }, (_, i) =>
    field('one-time-code', 'text', { id: `otp-${i}`, maxLength: 1 }),
  );
  const form = inspectForm(cells, 'Sign in');
  assert.equal(form.totp, cells[0]);
  assert.deepEqual(form.totpCells, cells);
  assert.deepEqual(planFor(form, cells[3]), { fieldSet: 'totp', targets: { totp: cells } });
});

test('read-only, disabled, and hidden fields cannot receive credentials', () => {
  for (const prop of ['disabled', 'readOnly', 'hidden']) {
    const blocked = { ...user, [prop]: true };
    const form = inspectForm([blocked, password], 'Sign in');
    assert.equal(planFor(form, password).fieldSet, 'password');
    assert.equal(planFor(form, blocked), null);
  }
});

test('a recognizable login can use common unannotated fields', () => {
  const email = field('', 'email');
  const pass = field('', 'password');
  const form = inspectForm([email, pass], 'Log in');
  assert.equal(planFor(form, pass).fieldSet, 'usernamePassword');
  assert.equal(initialField([inspectForm([{ ...user, value: 'fixture' }, password, otp])]), password);
});

test('replacing a field or form owner while waiting invalidates a selection', () => {
  const first = inspectForm([user, password]);
  const snapshot = planFor(first, password);
  assert.equal(globalThis.KeevaForms.samePlan(snapshot, planFor(first, user)), true);
  const replaced = inspectForm([user, { ...password }]);
  assert.equal(globalThis.KeevaForms.samePlan(snapshot, planFor(replaced, user)), false);
  assert.equal(globalThis.KeevaForms.samePlan(snapshot, planFor(replaced, otp)), false);
});

test('checkout and subscription fields on a login page cannot inherit its login role', () => {
  assert.deepEqual(inspectForm([field('email', 'email')], '/login Subscribe to updates'), {});
  assert.deepEqual(inspectForm([field('cc-number', 'text', { name: 'login' })], '/login'), {});
});

test('forms.js single-field classification matches real Rust WASM classify_field_role across rules', async () => {
  const { readFile } = await import('node:fs/promises');
  const wasmBytes = await readFile(new URL('../crypto/noise.wasm', import.meta.url));
  const { instance } = await WebAssembly.instantiate(wasmBytes, {
    webcrypto: { fill_random: () => 0 },
  });
  const api = instance.exports;
  const encoder = new TextEncoder();
  const decoder = new TextDecoder();

  function wasmClassifyRole(fieldType, autocomplete, nameOrId, description) {
    const parts = [fieldType, autocomplete, nameOrId, description].map((s) => encoder.encode(s));
    const total = parts.reduce((sum, buf) => sum + 2 + buf.length, 0);
    const inputPtr = api.noise_input();
    const inputView = new DataView(api.memory.buffer, inputPtr, total);
    const inputBytes = new Uint8Array(api.memory.buffer, inputPtr, total);
    let offset = 0;
    for (const buf of parts) {
      inputView.setUint16(offset, buf.length, true);
      offset += 2;
      inputBytes.set(buf, offset);
      offset += buf.length;
    }
    const outLen = api.classify_field_role(total);
    assert.ok(outLen >= 0, `WASM classify_field_role failed with ${outLen}`);
    if (outLen === 0) return null;
    const outputPtr = api.noise_output();
    return decoder.decode(new Uint8Array(api.memory.buffer, outputPtr, outLen));
  }

  const cases = [
    ['text', 'username', '', ''],
    ['text', 'section-primary webauthn username', '', ''],
    ['email', 'on email', '', 'Sign in'],
    ['email', '', '', 'Log in'],
    ['email', '', '', ''],
    ['tel', 'username', 'phone', ''],
    ['text', '', 'login', 'Sign in'],
    ['text', '', 'USER', '/login'],
    ['text', '', 'email', '账号登录'],
    ['text', '', 'firstName', 'Sign in'],
    ['password', 'current-password', '', ''],
    ['password', '', '', 'Sign in'],
    ['password', '', '', '立即登入'],
    ['password', '', '', ''],
    ['password', 'one-time-code', '', 'Sign in'],
    ['password', 'one-time-code', '', ''],
    ['text', 'one-time-code', '', ''],
    ['number', 'ONE-TIME-CODE', '', ''],
    ['number', '', 'otp', 'Sign in'],
    ['text', 'cc-number', 'login', '/login'],
    ['text', 'given-name', 'username', 'Sign in'],
    ['password', 'current-password', '', 'Sign up'],
    ['password', 'current-password', '', 'Create an account'],
    ['password', 'current-password', '', 'Change password'],
    ['password', 'current-password', '', 'Forgot-your_password'],
    ['email', 'username', 'user', '/login Subscribe to updates'],
    ['text', 'one-time-code', '', 'Checkout'],
    ['text', 'one-time-code', '', '忘记密码'],
    ['text', 'username', '', '注册'],
  ];

  for (const [type, autocomplete, nameOrId, description] of cases) {
    const wasmRole = wasmClassifyRole(type, autocomplete, nameOrId, description);
    const inspected = inspectForm([field(autocomplete, type, { name: nameOrId })], description);
    const jsRole = ['username', 'password', 'totp'].find((role) => Boolean(inspected[role])) ?? null;
    assert.equal(
      jsRole,
      wasmRole,
      `parity mismatch for (${JSON.stringify({ type, autocomplete, nameOrId, description })}): js=${jsRole}, wasm=${wasmRole}`,
    );
  }
});

test('forms.js enforces DOM grouping and visibility host facts outside Rust classification', () => {
  const hiddenByInert = field('username', 'text', {
    closest: (selector) => (selector.includes('[inert]') ? {} : null),
  });
  const invisibleRect = field('username', 'text', {
    getBoundingClientRect: () => ({ width: 0, height: 24 }),
    checkVisibility: () => true,
  });
  const invisibleStyle = field('one-time-code', 'text', {
    getBoundingClientRect: () => ({ width: 120, height: 24 }),
    checkVisibility: () => false,
  });
  const visiblePass = field('current-password', 'password', {
    getBoundingClientRect: () => ({ width: 120, height: 24 }),
    checkVisibility: () => true,
  });
  const form = inspectForm([hiddenByInert, invisibleRect, invisibleStyle, visiblePass], 'Sign in');
  assert.deepEqual(form, { password: visiblePass });
  assert.deepEqual(inspectForm([visiblePass, { ...visiblePass }], 'Sign in'), {});
});

test('formless password login with plain id=name username field plans usernamePassword fill', () => {
  const user = field('', 'text', { id: 'name' });
  const pass = field('', 'password', { id: 'password' });
  const agree = field('', 'checkbox');
  const form = inspectForm([user, pass, agree], '/nuke/account_copy.html');
  assert.deepEqual(form, { username: user, password: pass });
  assert.deepEqual(planFor(form, user), {
    fieldSet: 'usernamePassword',
    targets: { username: user, password: pass },
  });
});
