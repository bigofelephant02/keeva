import assert from 'node:assert/strict';
import test from 'node:test';
import {captureElementPng, capturePage, encodeChunk} from '../capture.mjs';

// Synthetic PNG bytes only. Browser decoding is the atomic platform seam.
function platform(t, {width = 4096, height = 1024, output = Uint8Array.of(137, 80, 78, 71), fail} = {}) {
  const calls = [], bitmap = {width, height, close() { calls.push(['close']); }};
  let canvas;
  let raw;
  t.mock.method(globalThis, 'createImageBitmap', async blob => {
    raw = new Uint8Array(await blob.arrayBuffer());
    calls.push(['bitmap', blob.type]);
    return bitmap;
  });
  const originalCanvas = globalThis.OffscreenCanvas;
  t.after(() => { globalThis.OffscreenCanvas = originalCanvas; });
  globalThis.OffscreenCanvas = class {
    constructor(width, height) { this.width = width; this.height = height; canvas = this; calls.push(['canvas', width, height]); }
    getContext(type) {
      assert.equal(type, '2d');
      return {drawImage(image, x, y, width, height) { assert.equal(image, bitmap); calls.push(['draw', x, y, width, height]); }};
    }
    async convertToBlob(options) {
      assert.deepEqual(options, {type: 'image/png'});
      if (fail) throw new Error(fail);
      return {arrayBuffer: async () => output.buffer};
    }
  };
  const browser = {tabs: {async captureVisibleTab(windowId, options) {
    calls.push(['capture', windowId, options]);
    return 'data:image/png;base64,iVBORw==';
  }}};
  return {browser, calls, bitmap, get canvas() { return canvas; }, get raw() { return raw; }};
}

// Node does not provide the worker image primitives.
globalThis.createImageBitmap ??= async () => {};
globalThis.OffscreenCanvas ??= class {};

test('capture returns bounded PNG bytes and releases browser image resources', async t => {
  const fixture = platform(t);
  const captured = await capturePage(fixture.browser, 7);
  assert.deepEqual(captured, {bytes: Uint8Array.of(137, 80, 78, 71), mime: 'image/png', chunkCount: 1});
  assert.deepEqual(fixture.calls, [
    ['capture', 7, {format: 'png'}], ['bitmap', 'image/png'],
    ['canvas', 2048, 512], ['draw', 0, 0, 2048, 512], ['close'],
  ]);
  assert.equal(fixture.canvas.width, 0);
  assert.equal(fixture.canvas.height, 0);
  assert.equal(encodeChunk(captured.bytes), 'iVBORw');
  captured.bytes.fill(0);
});

test('capture preserves a small PNG without allocating a canvas', async t => {
  const fixture = platform(t, {width: 128, height: 64});
  const captured = await capturePage(fixture.browser, 8);
  assert.deepEqual(captured.bytes, Uint8Array.of(137, 80, 78, 71));
  assert.equal(fixture.canvas, undefined);
  assert.deepEqual(fixture.calls, [['capture', 8, {format: 'png'}], ['bitmap', 'image/png'], ['close']]);
  captured.bytes.fill(0);
});

test('capture reports invalidImage when the browser cannot decode the PNG', async t => {
  const fixture = platform(t);
  t.mock.method(globalThis, 'createImageBitmap', async () => { throw new Error('synthetic decode failure'); });
  await assert.rejects(capturePage(fixture.browser, 7), error => error.code === 'invalidImage');
});

test('capture rejects a PNG over two MiB and clears failed output resources', async t => {
  const output = new Uint8Array(2097153).fill(7);
  const fixture = platform(t, {output});
  await assert.rejects(capturePage(fixture.browser, 7), error => error.code === 'tooLarge');
  assert.ok(output.every(byte => byte === 0));
  assert.equal(fixture.canvas.width, 0);
  assert.equal(fixture.canvas.height, 0);
  assert.deepEqual(fixture.calls.at(-1), ['close']);
});

test('capture accepts exactly two MiB as 64 bounded chunks', async t => {
  const output = new Uint8Array(2097152).fill(7);
  const fixture = platform(t, {output});
  const captured = await capturePage(fixture.browser, 7);
  assert.equal(captured.bytes.length, 2097152);
  assert.equal(captured.chunkCount, 64);
  const chunk = captured.bytes.subarray(0, 32768);
  assert.equal(encodeChunk(chunk), Buffer.from(chunk).toString('base64url'));
  for (const invalid of [new Uint8Array(), new Uint8Array(32769), null]) {
    assert.throws(() => encodeChunk(invalid), error => error.code === 'invalidUpload');
  }
  captured.bytes.fill(0);
});

test('capture closes a bitmap and releases canvas when PNG encoding fails', async t => {
  const fixture = platform(t, {fail: 'synthetic encode failure'});
  await assert.rejects(capturePage(fixture.browser, 7), /synthetic encode failure/);
  assert.deepEqual(fixture.calls.at(-1), ['close']);
  assert.equal(fixture.canvas.width, 0);
  assert.equal(fixture.canvas.height, 0);
});

test('small captured PNGs also obey the two MiB budget', async t => {
  const fixture = platform(t, {width: 64, height: 64});
  fixture.browser.tabs.captureVisibleTab = async () => `data:image/png;base64,${Buffer.alloc(2097153).toString('base64')}`;
  await assert.rejects(capturePage(fixture.browser, 7), error => error.code === 'tooLarge');
  assert.equal(fixture.canvas, undefined);
  assert.deepEqual(fixture.calls.at(-1), ['close']);
});

test('capture uses shared protocol constants and codec base64url encoder', async () => {
  const protocol = await import('../protocol.mjs');
  const { encodeBase64Url } = await import('../crypto/codec.mjs');
  const sample = Uint8Array.of(0xfb, 0xff, 0x00, 0x12, 0x34);
  assert.equal(encodeChunk(sample), encodeBase64Url(sample));
  assert.equal(protocol.MAX_EDGE_PX, 2048);
  assert.equal(protocol.MAX_CAPTURE_BYTES, 2 * 1024 * 1024);
  assert.equal(protocol.CHUNK_BYTES, 32768);
  assert.equal(protocol.MAX_CHUNKS, 64);
});

test('captureElementPng normalizes PNG data URLs and rejects invalid or oversized payloads before decode', async t => {
  const fixture = platform(t);
  const captured = await captureElementPng('data:image/png;base64,iVBORw==');
  assert.deepEqual(captured, {bytes: Uint8Array.of(137, 80, 78, 71), mime: 'image/png', chunkCount: 1});
  assert.deepEqual(fixture.calls, [
    ['bitmap', 'image/png'],
    ['canvas', 2048, 512], ['draw', 0, 0, 2048, 512], ['close'],
  ]);
  captured.bytes.fill(0);

  const before = fixture.calls.length;
  for (const invalid of [null, 123, 'data:image/jpeg;base64,iVBORw==', 'data:image/png;base64,not*valid']) {
    await assert.rejects(captureElementPng(invalid), error => error.code === 'invalidImage');
  }
  await assert.rejects(
    captureElementPng(`data:image/png;base64,${'A'.repeat(2800000)}`),
    error => error.code === 'tooLarge',
  );
  assert.equal(fixture.calls.length, before, 'pre-decode validation must reject before createImageBitmap');
});
