import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import test from 'node:test';
import '../forms.js';
import * as protocol from '../protocol.mjs';

const { inspectForm } = globalThis.KeeluneForms;
const wasmUrl = new URL('../crypto/noise.wasm', import.meta.url);
const utf8 = new TextEncoder();
const decodeUtf8 = new TextDecoder('utf-8', { fatal: true });

async function instantiateWasm() {
  const wasmBytes = await readFile(wasmUrl);
  let api;
  const { instance } = await WebAssembly.instantiate(wasmBytes, {
    webcrypto: {
      fill_random(address, length) {
        try {
          crypto.getRandomValues(new Uint8Array(api.memory.buffer, address, length));
          return 0;
        } catch {
          return -1;
        }
      },
    },
  });
  api = instance.exports;
  return api;
}

function classifyViaWasm(api, fieldType, autocomplete, nameOrId, description) {
  const parts = [fieldType, autocomplete, nameOrId, description].map((s) => utf8.encode(s));
  const total = parts.reduce((sum, part) => sum + 2 + part.length, 0);
  const inputPtr = api.noise_input();
  const outputPtr = api.noise_output();
  const view = new DataView(api.memory.buffer);
  let offset = inputPtr;
  for (const part of parts) {
    view.setUint16(offset, part.length, true);
    offset += 2;
    new Uint8Array(api.memory.buffer, offset, part.length).set(part);
    offset += part.length;
  }
  const len = api.classify_field_role(total);
  assert.ok(len >= 0, 'WASM classify_field_role failed on valid UTF-8 framing');
  if (len === 0) return null;
  return decodeUtf8.decode(new Uint8Array(api.memory.buffer, outputPtr, len));
}

test('real WASM protocol_config matches protocol.mjs constants and config tables exactly', async () => {
  const api = await instantiateWasm();
  const len = api.protocol_config();
  assert.ok(len > 0 && len <= protocol.MAX_NOISE_BYTES);
  const config = JSON.parse(
    decodeUtf8.decode(new Uint8Array(api.memory.buffer, api.noise_output(), len)),
  );
  for (const [key, expected] of Object.entries(config)) {
    assert.deepEqual(protocol[key], expected, `protocol.mjs mismatch for ${key}`);
  }
  assert.equal(Object.isFrozen(protocol.APPEARANCE_SETTINGS), true);
  assert.equal(Object.isFrozen(protocol.FIELDS_BY_SET), true);
});

test('protocol.mjs validators enforce shared TOTP digit and page URL rules', () => {
  for (const valid of ['000000', '123456', '1234567', '94287082']) {
    assert.equal(protocol.isValidTotpCode(valid), true);
  }
  for (const invalid of ['', '12345', '123456789', '12345a', ' 123456', 123456, null]) {
    assert.equal(protocol.isValidTotpCode(invalid), false);
  }

  for (const valid of [
    'http://localhost:8080/login',
    'https://example.test/auth?next=1',
    'https://[::1]:443/path',
  ]) {
    assert.equal(protocol.isValidPageUrl(valid), true);
  }
  for (const invalid of [
    '',
    null,
    'file:///synthetic.png',
    'ftp://example.test/',
    'https://user@example.test/',
    'https://example.test/\nlogin',
    'https://example.test/\u0085login',
    'https://example.test:0/',
    `https://example.test/${'a'.repeat(protocol.MAX_URL_BYTES)}`,
    `https://example.test/${'é'.repeat(1024)}`,
  ]) {
    assert.equal(protocol.isValidPageUrl(invalid), false);
  }
});

test('real WASM classify_field_role matches forms.js inspectForm policy across descriptions and attributes', async () => {
  const api = await instantiateWasm();
  const descriptions = [
    '',
    'Sign in',
    'SIGN-IN',
    'log_in',
    '/login',
    '账号登录',
    '立即登入',
    'Sign up',
    'Create an account',
    'Create account',
    'Create a account',
    'Change password',
    'Reset your password',
    'Forgot-your_password',
    'Recover password',
    'Update password',
    'Subscribe',
    '/login Subscribe to updates',
    'Register',
    'Registration',
    'Newsletter',
    'Checkout',
    'Shipping',
    'Contact us',
    '订阅',
    '订购',
    '注册',
    '註冊',
    '创建账号',
    '修改密码',
    '重置密码',
    '更改密碼',
    '忘记密码',
  ];
  const fields = [
    { type: 'text', autocomplete: 'username', name: '', id: '' },
    { type: 'text', autocomplete: 'section-a webauthn username', name: '', id: '' },
    { type: 'password', autocomplete: 'current-password', name: '', id: '' },
    { type: 'text', autocomplete: 'one-time-code', name: '', id: '' },
    { type: 'number', autocomplete: 'one-time-code', name: '', id: '' },
    { type: 'password', autocomplete: 'one-time-code', name: '', id: '' },
    { type: 'text', autocomplete: 'one-time-code username', name: '', id: '' },
    { type: 'email', autocomplete: '', name: '', id: '' },
    { type: 'email', autocomplete: 'email', name: '', id: '' },
    { type: 'tel', autocomplete: 'username', name: '', id: '' },
    { type: 'text', autocomplete: '', name: 'user', id: '' },
    { type: 'text', autocomplete: '', name: 'username', id: '' },
    { type: 'text', autocomplete: '', name: 'login', id: '' },
    { type: 'text', autocomplete: '', name: '', id: 'Email' },
    { type: 'text', autocomplete: '', name: 'other', id: 'username' },
    { type: 'text', autocomplete: '', name: 'user_name', id: '' },
    { type: 'password', autocomplete: '', name: '', id: '' },
    { type: 'password', autocomplete: 'new-password', name: '', id: '' },
    { type: 'text', autocomplete: 'cc-number', name: 'login', id: '' },
    { type: 'text', autocomplete: 'current-password', name: '', id: '' },
    { type: 'text', autocomplete: '验证码', name: '', id: '' },
    { type: 'text', autocomplete: 'a验证码', name: '', id: '' },
    { type: 'text', autocomplete: 'section-验证码 username', name: '', id: '' },
    { type: 'hidden', autocomplete: 'username', name: 'username', id: '' },
  ];

  for (const description of descriptions) {
    for (const spec of fields) {
      const form = inspectForm([spec], description);
      const jsRole =
        form.username === spec
          ? 'username'
          : form.password === spec
            ? 'password'
            : form.totp === spec
              ? 'totp'
              : null;
      const wasmRole = classifyViaWasm(
        api,
        spec.type,
        spec.autocomplete,
        spec.name || spec.id || '',
        description,
      );
      assert.equal(
        wasmRole,
        jsRole,
        `parity mismatch for field=${JSON.stringify(spec)} description=${JSON.stringify(description)}`,
      );
    }
  }

  // Malformed buffer framing returns -1 cleanly.
  const inputPtr = api.noise_input();
  new Uint8Array(api.memory.buffer, inputPtr, 4).set([10, 0, 0x41, 0x42]);
  assert.equal(api.classify_field_role(4), -1);
  assert.equal(api.classify_field_role(protocol.MAX_NOISE_BYTES + 1), -1);
});
