import { encodeBase64Url } from './crypto/codec.mjs';
import { CHUNK_BYTES, MAX_CAPTURE_BYTES, MAX_CHUNKS, MAX_EDGE_PX } from './protocol.mjs';

function failure(code) {
  return Object.assign(new Error(code), {code});
}

export function encodeChunk(bytes) {
  if (!(bytes instanceof Uint8Array) || bytes.length === 0 || bytes.length > CHUNK_BYTES) {
    throw failure('invalidUpload');
  }
  return encodeBase64Url(bytes);
}

const PNG_DATA_PREFIX = 'data:image/png;base64,';
const MAX_BASE64_PNG_CHARS = Math.ceil(MAX_CAPTURE_BYTES * 4 / 3) + 4;

export async function captureElementPng(dataUrl) {
  let raw, bitmap, canvas, output;
  try {
    if (typeof dataUrl !== 'string' || !dataUrl.startsWith(PNG_DATA_PREFIX)) {
      throw failure('invalidImage');
    }
    const payload = dataUrl.slice(PNG_DATA_PREFIX.length);
    if (payload.length > MAX_BASE64_PNG_CHARS) {
      throw failure('tooLarge');
    }
    if (!/^[A-Za-z0-9+/]+={0,2}$/.test(payload)) {
      throw failure('invalidImage');
    }
    try {
      const binary = atob(payload);
      raw = Uint8Array.from(binary, ch => ch.charCodeAt(0));
      bitmap = await createImageBitmap(new Blob([raw], {type: 'image/png'}));
    } catch { throw failure('invalidImage'); }
    if (!Number.isSafeInteger(bitmap.width) || !Number.isSafeInteger(bitmap.height) || bitmap.width < 1 || bitmap.height < 1) {
      throw failure('invalidImage');
    }
    if (Math.max(bitmap.width, bitmap.height) <= MAX_EDGE_PX) {
      output = raw.slice();
    } else {
      const scale = MAX_EDGE_PX / Math.max(bitmap.width, bitmap.height);
      const width = Math.max(1, Math.floor(bitmap.width * scale));
      const height = Math.max(1, Math.floor(bitmap.height * scale));
      canvas = new OffscreenCanvas(width, height);
      const context = canvas.getContext('2d');
      if (!context) throw failure('unavailable');
      context.drawImage(bitmap, 0, 0, width, height);
      const png = await canvas.convertToBlob({type: 'image/png'});
      output = new Uint8Array(await png.arrayBuffer());
    }
    if (output.length === 0) throw failure('invalidImage');
    const chunkCount = Math.ceil(output.length / CHUNK_BYTES);
    if (output.length > MAX_CAPTURE_BYTES || chunkCount > MAX_CHUNKS) throw failure('tooLarge');
    const result = {bytes: output, mime: 'image/png', chunkCount};
    output = undefined;
    return result;
  } finally {
    raw?.fill(0);
    output?.fill(0);
    bitmap?.close();
    if (canvas) {
      canvas.width = 0;
      canvas.height = 0;
    }
  }
}

// Only the trusted worker may call this after a popup or command gesture.
// The caller owns the returned PNG bytes and must zero them in its finally block.
export async function capturePage(browser, windowId) {
  let dataUrl;
  try {
    dataUrl = await browser.tabs.captureVisibleTab(windowId, {format: 'png'});
    return await captureElementPng(dataUrl);
  } finally {
    dataUrl = undefined;
  }
}
