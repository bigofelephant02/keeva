import test from 'node:test';
import assert from 'node:assert/strict';
import '../forms.js';
const { inspectForm, planFor, initialField } = globalThis.KeeluneForms;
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
    [[user, password, field('new-password', 'password', { hidden: true })], 'Sign in'],
    [[password, field('', 'password')], 'Change password'],
    [[field('current-password', 'text')], 'Sign in'],
  ])
    assert.deepEqual(inspectForm(fields, context), {});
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
  assert.equal(globalThis.KeeluneForms.samePlan(snapshot, planFor(first, user)), true);
  const replaced = inspectForm([user, { ...password }]);
  assert.equal(globalThis.KeeluneForms.samePlan(snapshot, planFor(replaced, user)), false);
  assert.equal(globalThis.KeeluneForms.samePlan(snapshot, planFor(replaced, otp)), false);
});

test('checkout and subscription fields on a login page cannot inherit its login role', () => {
  assert.deepEqual(inspectForm([field('email', 'email')], '/login Subscribe to updates'), {});
  assert.deepEqual(inspectForm([field('cc-number', 'text', { name: 'login' })], '/login'), {});
});
