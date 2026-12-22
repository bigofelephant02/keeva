import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { inflateSync } from 'node:zlib';
import test from 'node:test';
import '../forms.js';
import { probeTotpQr } from '../crypto/noise.mjs';
import * as protocol from '../protocol.mjs';

const { inspectForm } = globalThis.KeevaForms;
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
    'Confirm access Verify',
    '/sessions/sudo',
    '安全验证',
    '/settings/profile Save',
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
    { type: 'text', autocomplete: 'off', name: 'app_otp', id: 'app_totp', placeholder: 'XXXXXX' },
    { type: 'text', autocomplete: 'off', name: '', id: '', placeholder: 'XXXXXX' },
    { type: 'text', autocomplete: '', name: 'two_factor_code', id: '' },
    { type: 'text', autocomplete: '', name: 'code', id: '' },
    { type: 'text', autocomplete: '', name: 'user_code', id: '' },
    { type: 'text', autocomplete: '', name: 'postal_code', id: '', placeholder: '000000' },
    { type: 'text', autocomplete: '', name: 'captcha_code', id: '', placeholder: '图形验证码' },
    { type: 'text', autocomplete: '', name: 'promo_code', id: '' },
    { type: 'text', autocomplete: '', name: '', id: '', placeholder: '一次性密码' },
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
        [spec.name, spec.id, spec.placeholder, spec.ariaLabel].filter(Boolean).join(' '),
        description,
      );
      assert.equal(
        wasmRole,
        jsRole,
        `parity mismatch for field=${JSON.stringify(spec)} description=${JSON.stringify(description)}`,
      );
    }
  }

  const inputPtr = api.noise_input();
  new Uint8Array(api.memory.buffer, inputPtr, 4).set([10, 0, 0x41, 0x42]);
  assert.equal(api.classify_field_role(4), -1);
  assert.equal(api.classify_field_role(protocol.MAX_NOISE_BYTES + 1), -1);
});

function decodeSubFilteredGrayPng(pngBytes) {
  let pos = 8;
  let width = 0;
  let height = 0;
  const idats = [];
  while (pos < pngBytes.length) {
    const len = pngBytes.readUInt32BE(pos);
    const type = pngBytes.subarray(pos + 4, pos + 8).toString('ascii');
    const data = pngBytes.subarray(pos + 8, pos + 8 + len);
    if (type === 'IHDR') {
      width = data.readUInt32BE(0);
      height = data.readUInt32BE(4);
    } else if (type === 'IDAT') {
      idats.push(data);
    }
    pos += 12 + len;
  }
  const raw = inflateSync(Buffer.concat(idats));
  const luma = new Uint8Array(width * height);
  for (let y = 0; y < height; y++) {
    const row = y * (width + 1);
    assert.equal(raw[row], 1);
    let prev = 0;
    for (let x = 0; x < width; x++) {
      prev = (raw[row + 1 + x] + prev) & 0xff;
      luma[y * width + x] = prev;
    }
  }
  return { luma, width, height };
}

function renderPackedQr(size, hex, scale = 4, quiet = 4) {
  const bytes = Buffer.from(hex, 'hex');
  const edge = (size + quiet * 2) * scale;
  const luma = new Uint8Array(edge * edge).fill(255);
  for (let my = 0; my < size; my++) {
    for (let mx = 0; mx < size; mx++) {
      const bitIndex = my * size + mx;
      const dark = (bytes[bitIndex >> 3] & (1 << (bitIndex & 7))) !== 0;
      if (!dark) continue;
      for (let dy = 0; dy < scale; dy++) {
        const py = (my + quiet) * scale + dy;
        for (let dx = 0; dx < scale; dx++) {
          const px = (mx + quiet) * scale + dx;
          luma[py * edge + px] = 0;
        }
      }
    }
  }
  return { luma, width: edge, height: edge };
}

test('real WASM probe_totp_qr and probeTotpQr accept TOTP QR, reject URL/HOTP/blank/invalid and zero memory', async (t) => {
  const webTotpSrc = await readFile(
    new URL('../../../crates/keeva_core/tests/chrome/web_totp_extension.mjs', import.meta.url),
    'utf8',
  );
  const b64 = webTotpSrc.match(/const QR_PNG = '([^']+)';/)[1];
  const totp = decodeSubFilteredGrayPng(Buffer.from(b64, 'base64'));
  const plainUrl = renderPackedQr(
    25,
    '7f1bfd831a0876d9d1edeaafdb45593748a3e05f557f80c300edd8a5378f14915d7c58c101a35c68ddb2fda3f555b446da8fe488ff016aa2fe65540f9a8cd4c5f3ababde7e578fb520402b7f51fe01',
  );
  const hotp = renderPackedQr(
    29,
    '7f69c23fa8c60976bd13dd2e14a9db55f1748340a6e05f55f507a04f00f90f2bfd9017b50c5b0e18472027190dcd8c537ac73b55295ec4e944b2c34eaa6230d461ad457ad8cb63787eaf9f7f00a229c2dfb65709aad6885de5fba92b92457659f3fd20b864fab7290100',
  );
  const blank = { luma: new Uint8Array(64 * 64).fill(255), width: 64, height: 64 };

  const api = await instantiateWasm();
  const ptr = api.qr_input();
  new Uint8Array(api.memory.buffer, ptr, totp.luma.length).set(totp.luma);
  assert.equal(api.probe_totp_qr(totp.width, totp.height), 1);
  assert.equal(
    new Uint8Array(api.memory.buffer, ptr, totp.luma.length).every((b) => b === 0),
    true,
  );

  for (const negative of [plainUrl, hotp, blank]) {
    new Uint8Array(api.memory.buffer, ptr, negative.luma.length).set(negative.luma);
    assert.equal(api.probe_totp_qr(negative.width, negative.height), 0);
    assert.equal(
      new Uint8Array(api.memory.buffer, ptr, negative.luma.length).every((b) => b === 0),
      true,
    );
  }
  assert.equal(api.probe_totp_qr(15, 15), -1);
  assert.equal(api.probe_totp_qr(321, 64), -1);
  assert.equal(api.probe_totp_qr(64, 321), -1);

  const originalFetch = globalThis.fetch;
  globalThis.fetch = async (url) => {
    assert.equal(String(url), wasmUrl.href);
    return new Response(await readFile(wasmUrl));
  };
  t.after(() => {
    globalThis.fetch = originalFetch;
  });

  assert.equal(await probeTotpQr(totp.luma, totp.width, totp.height), true);
  assert.equal(await probeTotpQr(plainUrl.luma, plainUrl.width, plainUrl.height), false);
  assert.equal(await probeTotpQr(hotp.luma, hotp.width, hotp.height), false);
  assert.equal(await probeTotpQr(blank.luma, blank.width, blank.height), false);
  assert.equal(await probeTotpQr(totp.luma, 15, 15), false);
  assert.equal(await probeTotpQr(totp.luma, 321, 64), false);
  assert.equal(await probeTotpQr(totp.luma.subarray(0, 10), totp.width, totp.height), false);
  assert.equal(await probeTotpQr(Array.from(blank.luma), 64, 64), false);
});
