const MAX_EDGE = 2048;
const MAX_BYTES = 2 * 1024 * 1024;
const CHUNK_BYTES = 32768;

function failure(code) {
  return Object.assign(new Error(code), {code});
}

export function encodeChunk(bytes) {
  if (!(bytes instanceof Uint8Array) || bytes.length === 0 || bytes.length > CHUNK_BYTES) {
    throw failure('invalidUpload');
  }
  let binary = '';
  for (let offset = 0; offset < bytes.length; offset += 8192) {
    binary += String.fromCharCode(...bytes.subarray(offset, offset + 8192));
  }
  return btoa(binary).replaceAll('+', '-').replaceAll('/', '_').replace(/=+$/, '');
}

// Only the trusted worker may call this after a popup or command gesture.
// The caller owns the returned PNG bytes and must zero them in its finally block.
export async function capturePage(browser, windowId) {
  let dataUrl, raw, bitmap, canvas, output;
  try {
    dataUrl = await browser.tabs.captureVisibleTab(windowId, {format: 'png'});
    if (typeof dataUrl !== 'string' || !/^data:image\/png;base64,[A-Za-z0-9+/]+={0,2}$/.test(dataUrl)) {
      throw failure('invalidImage');
    }
    try {
      const binary = atob(dataUrl.slice('data:image/png;base64,'.length));
      raw = Uint8Array.from(binary, ch => ch.charCodeAt(0));
      bitmap = await createImageBitmap(new Blob([raw], {type: 'image/png'}));
    } catch { throw failure('invalidImage'); }
    if (!Number.isSafeInteger(bitmap.width) || !Number.isSafeInteger(bitmap.height) || bitmap.width < 1 || bitmap.height < 1) {
      throw failure('invalidImage');
    }
    if (Math.max(bitmap.width, bitmap.height) <= MAX_EDGE) {
      output = raw.slice();
    } else {
      const scale = MAX_EDGE / Math.max(bitmap.width, bitmap.height);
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
    if (output.length > MAX_BYTES) throw failure('tooLarge');
    const result = {bytes: output, mime: 'image/png', chunkCount: Math.ceil(output.length / CHUNK_BYTES)};
    output = undefined;
    return result;
  } finally {
    dataUrl = undefined;
    raw?.fill(0);
    output?.fill(0);
    bitmap?.close();
    if (canvas) {
      canvas.width = 0;
      canvas.height = 0;
    }
  }
}
