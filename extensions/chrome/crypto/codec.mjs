import {
  CHUNK_BYTES,
  MAX_CAPTURE_BYTES,
  MAX_CHUNKS,
  MAX_IPC_BYTES,
  MAX_NOISE_BASE64URL_BYTES,
  MAX_NOISE_PLAINTEXT_BYTES,
  isValidPageUrl,
} from '../protocol.mjs';

const ALPHABET = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_';
const ENCODE_CODES = Uint8Array.from(ALPHABET, (ch) => ch.charCodeAt(0));
const DECODE_TABLE = new Int8Array(128).fill(-1);
for (let i = 0; i < ENCODE_CODES.length; i++) DECODE_TABLE[ENCODE_CODES[i]] = i;

// JSON envelope overhead for {"v":1,"kind":"handshake|transport","body":""}.
const PACKET_ENVELOPE_BYTES = 36;
const utf8 = new TextEncoder();
const decodeUtf8 = new TextDecoder('utf-8', { fatal: true, ignoreBOM: true });

export const invalidChannelMessage = () => new Error('Invalid native channel message');

function charVal(value, index) {
  const code = value.charCodeAt(index);
  return code < 128 ? DECODE_TABLE[code] : -1;
}

export function encodeBase64Url(bytes) {
  if (!(bytes instanceof Uint8Array)) throw invalidChannelMessage();
  const len = bytes.length;
  if (len === 0) return '';
  const rem = len % 3;
  const fullEnd = len - rem;
  const outLen = Math.floor(len / 3) * 4 + (rem === 0 ? 0 : rem + 1);
  const chars = new Uint8Array(outLen);
  let out = 0;
  for (let i = 0; i < fullEnd; i += 3) {
    const n = (bytes[i] << 16) | (bytes[i + 1] << 8) | bytes[i + 2];
    chars[out++] = ENCODE_CODES[(n >>> 18) & 63];
    chars[out++] = ENCODE_CODES[(n >>> 12) & 63];
    chars[out++] = ENCODE_CODES[(n >>> 6) & 63];
    chars[out++] = ENCODE_CODES[n & 63];
  }
  if (rem === 1) {
    const b0 = bytes[fullEnd];
    chars[out++] = ENCODE_CODES[b0 >>> 2];
    chars[out] = ENCODE_CODES[(b0 & 0x03) << 4];
  } else if (rem === 2) {
    const b0 = bytes[fullEnd];
    const b1 = bytes[fullEnd + 1];
    chars[out++] = ENCODE_CODES[b0 >>> 2];
    chars[out++] = ENCODE_CODES[((b0 & 0x03) << 4) | (b1 >>> 4)];
    chars[out] = ENCODE_CODES[(b1 & 0x0f) << 2];
  }
  let result = '';
  for (let offset = 0; offset < outLen; offset += 8192) {
    result += String.fromCharCode(...chars.subarray(offset, offset + 8192));
  }
  return result;
}

export function decodeBase64Url(value, size) {
  if (typeof value !== 'string' || value.length > MAX_NOISE_BASE64URL_BYTES) {
    throw invalidChannelMessage();
  }
  const len = value.length;
  const rem = len & 3;
  if (rem === 1) throw invalidChannelMessage();
  const outLen = (len >>> 2) * 3 + (rem === 0 ? 0 : rem - 1);
  if (size !== undefined && outLen !== size) throw invalidChannelMessage();
  const out = new Uint8Array(outLen);
  let outPos = 0;
  const fullEnd = len - rem;
  for (let i = 0; i < fullEnd; i += 4) {
    const c0 = charVal(value, i);
    const c1 = charVal(value, i + 1);
    const c2 = charVal(value, i + 2);
    const c3 = charVal(value, i + 3);
    if ((c0 | c1 | c2 | c3) < 0) {
      out.fill(0);
      throw invalidChannelMessage();
    }
    const n = (c0 << 18) | (c1 << 12) | (c2 << 6) | c3;
    out[outPos++] = (n >>> 16) & 0xff;
    out[outPos++] = (n >>> 8) & 0xff;
    out[outPos++] = n & 0xff;
  }
  if (rem === 2) {
    const c0 = charVal(value, fullEnd);
    const c1 = charVal(value, fullEnd + 1);
    if ((c0 | c1) < 0 || (c1 & 0x0f) !== 0) {
      out.fill(0);
      throw invalidChannelMessage();
    }
    out[outPos] = (c0 << 2) | (c1 >>> 4);
  } else if (rem === 3) {
    const c0 = charVal(value, fullEnd);
    const c1 = charVal(value, fullEnd + 1);
    const c2 = charVal(value, fullEnd + 2);
    if ((c0 | c1 | c2) < 0 || (c2 & 0x03) !== 0) {
      out.fill(0);
      throw invalidChannelMessage();
    }
    const n = (c0 << 10) | (c1 << 4) | (c2 >>> 2);
    out[outPos++] = (n >>> 8) & 0xff;
    out[outPos] = n & 0xff;
  }
  return out;
}

export function encodePacket(kind, bytes) {
  return { v: 1, kind, body: encodeBase64Url(bytes) };
}

export function decodePacket(packet, expectedKind) {
  if (!packet || typeof packet !== 'object' || Array.isArray(packet)) {
    throw invalidChannelMessage();
  }
  if (
    Object.keys(packet).length !== 3 ||
    !Object.hasOwn(packet, 'v') ||
    !Object.hasOwn(packet, 'kind') ||
    !Object.hasOwn(packet, 'body')
  ) {
    throw invalidChannelMessage();
  }
  const { v, kind, body } = packet;
  if (v !== 1 || kind !== expectedKind || typeof body !== 'string') {
    throw invalidChannelMessage();
  }
  if (body.length > MAX_NOISE_BASE64URL_BYTES || PACKET_ENVELOPE_BYTES + body.length > MAX_IPC_BYTES) {
    throw invalidChannelMessage();
  }
  return decodeBase64Url(body);
}

export function decodeBase64(value) {
  if (typeof value !== 'string' || !value || !/^[A-Za-z0-9+/]+={0,2}$/.test(value)) {
    throw invalidChannelMessage();
  }
  if (typeof Uint8Array.fromBase64 === 'function') {
    return Uint8Array.fromBase64(value);
  }
  const binary = atob(value);
  const bytes = new Uint8Array(binary.length);
  for (let i = 0; i < binary.length; i += 1) bytes[i] = binary.charCodeAt(i);
  return bytes;
}

export function encodeJsonBytes(message) {
  return utf8.encode(JSON.stringify(message));
}

export function decodeJsonBytes(plain) {
  let message;
  try {
    message = JSON.parse(decodeUtf8.decode(plain));
  } catch {
    throw invalidChannelMessage();
  } finally {
    plain.fill(0);
  }
  if (message === null || typeof message !== 'object' || Array.isArray(message)) {
    throw invalidChannelMessage();
  }
  return message;
}

export function isControl(message, type, field) {
  return (
    message.type === type &&
    Object.keys(message).length === (field ? 2 : 1) &&
    (!field || Object.hasOwn(message, field))
  );
}

export function equalBytes(left, right) {
  if (!(left instanceof Uint8Array) || !(right instanceof Uint8Array) || left.length !== right.length) {
    return false;
  }
  let diff = 0;
  for (let i = 0; i < left.length; i++) diff |= left[i] ^ right[i];
  return diff === 0;
}

export function validateWebTotpBegin(payload) {
  const { requestId, context, pageUrl, totalBytes, chunkCount, mime } = payload;
  decodeBase64Url(requestId, 16);
  if (!isValidPageUrl(pageUrl) || new URL(pageUrl).origin !== context?.frameOrigin) {
    throw invalidChannelMessage();
  }
  if (
    !Number.isSafeInteger(totalBytes) ||
    totalBytes < 1 ||
    totalBytes > MAX_CAPTURE_BYTES ||
    !Number.isSafeInteger(chunkCount) ||
    chunkCount < 1 ||
    chunkCount > MAX_CHUNKS ||
    !['image/png', 'image/jpeg'].includes(mime)
  ) {
    throw invalidChannelMessage();
  }
}

export function validatePasskeyPayload(payload, type) {
  const field = type === 'passkeyAssertSign' ? 'entryToken'
    : type === 'passkeyUnlock' ? null : 'requestJson';
  const keys = ['requestId', 'context', ...(field ? [field] : [])];
  if (!payload || typeof payload !== 'object' || Array.isArray(payload) ||
      Object.keys(payload).length !== keys.length || keys.some(key => !Object.hasOwn(payload, key))) {
    throw invalidChannelMessage();
  }
  decodeBase64Url(payload.requestId, 16);
  if (!payload.context || typeof payload.context !== 'object' || Array.isArray(payload.context) ||
      (field && (typeof payload[field] !== 'string' || !payload[field]))) throw invalidChannelMessage();
  const bytes = encodeJsonBytes({ type, ...payload });
  try {
    if (bytes.length > MAX_NOISE_PLAINTEXT_BYTES) throw invalidChannelMessage();
  } finally { bytes.fill(0); }
}

export function isRetryablePasskeyError(message, stage) {
  return stage === 'createPending' && message.type === 'error' &&
    ['overwriteConfirmationRequired', 'invalidRequest', 'busy'].includes(message.code);
}

export function requiredRequestCapabilities(payload) {
  const { type, fieldSet, intent } = payload;
  if (type !== 'release' && type !== 'query' && type !== 'unlock') {
    throw invalidChannelMessage();
  }
  let needed = type === 'release' ? 2 : 1;
  if (fieldSet === 'totp' || intent === 'copyTotp') needed |= 4;
  return needed;
}

export function nextWebTotpStage(request, message) {
  const { type } = message;
  if ((request.stage === 'begin' || request.stage === 'unlock') && type === 'locked') {
    return { stage: 'locked', timer: 'clear' };
  }
  if (request.stage === 'unlock' && type === 'webTotpReady') {
    return { stage: 'upload', timer: 'arm' };
  }
  if (request.stage === 'begin' && type === 'webTotpAck' && message.nextIndex === 0) {
    return { stage: 'upload', timer: 'arm' };
  }
  if (request.stage === 'chunk') {
    const last = request.nextIndex === request.chunkCount - 1;
    if (last && type === 'webTotpPending') return { stage: 'pending', timer: 'clear' };
    if (!last && type === 'webTotpAck' && message.nextIndex === request.nextIndex + 1) {
      return { stage: 'upload', advanceIndex: true };
    }
  }
  return null;
}

export function validateWebTotpChunk(request, index, data) {
  if (request.stage !== 'upload' || request.step || index !== request.nextIndex) {
    throw invalidChannelMessage();
  }
  const bytes = decodeBase64Url(data);
  try {
    const total = request.sentBytes + bytes.length;
    const last = index === request.chunkCount - 1;
    if (
      bytes.length < 1 ||
      bytes.length > CHUNK_BYTES ||
      total > request.totalBytes ||
      (last && total !== request.totalBytes)
    ) {
      throw invalidChannelMessage();
    }
    return total;
  } finally {
    bytes.fill(0);
  }
}
