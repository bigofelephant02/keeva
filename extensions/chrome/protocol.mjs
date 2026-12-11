export const MAX_NOISE_BYTES = 65535;
export const MAX_NOISE_PLAINTEXT_BYTES = 65519;
export const MAX_NOISE_BASE64URL_BYTES = 87380;
export const MAX_IPC_BYTES = 96 * 1024;
export const MAX_CAPTURE_BYTES = 2 * 1024 * 1024;
export const CHUNK_BYTES = 32768;
export const MAX_CHUNKS = 64;
export const MAX_URL_BYTES = 2048;
export const MAX_EDGE_PX = 2048;
export const CAPABILITY_MASK = 31;

export const CONNECT_TIMEOUT_MS = 15000;
export const ENROLLMENT_TIMEOUT_MS = 90000;
export const REQUEST_LIFETIME_MS = 60000;
export const UPLOAD_TIMEOUT_MS = 15000;

export const TOTP_MIN_DIGITS = 6;
export const TOTP_MAX_DIGITS = 8;
export const MAX_PENDING_REQUESTS = 64;

export const EXTENSION_ORIGIN = 'chrome-extension://ilbggiplepcnckedpafmnenhdgjobpab/';
export const NATIVE_HOST = 'tech.taicheng.keelune';

export const APPEARANCE_SETTINGS = Object.freeze({
  colorStyle: Object.freeze(['ocean', 'violet', 'emerald', 'terracotta', 'amber', 'berry']),
  appearanceMode: Object.freeze(['system', 'light', 'dark']),
  iconPack: Object.freeze(['mingcute', 'solar', 'phosphor', 'hugeicons']),
  surfaceMaterial: Object.freeze(['liquid', 'standard']),
});

export const FIELDS_BY_SET = Object.freeze({
  username: Object.freeze(['username']),
  password: Object.freeze(['password']),
  usernamePassword: Object.freeze(['username', 'password']),
  totp: Object.freeze(['totp']),
});

const utf8 = new TextEncoder();

export function isValidTotpCode(code) {
  if (typeof code !== 'string') return false;
  if (code.length < TOTP_MIN_DIGITS || code.length > TOTP_MAX_DIGITS) return false;
  for (let i = 0; i < code.length; i++) {
    const ch = code.charCodeAt(i);
    if (ch < 48 || ch > 57) return false;
  }
  return true;
}

export function isValidPageUrl(pageUrl) {
  if (typeof pageUrl !== 'string' || pageUrl.length === 0) return false;
  if (utf8.encode(pageUrl).length > MAX_URL_BYTES) return false;
  for (let i = 0; i < pageUrl.length; i++) {
    const ch = pageUrl.charCodeAt(i);
    if (ch <= 0x1f || (ch >= 0x7f && ch <= 0x9f)) return false;
  }
  let parsed;
  try {
    parsed = new URL(pageUrl);
  } catch {
    return false;
  }
  if (parsed.protocol !== 'http:' && parsed.protocol !== 'https:') return false;
  if (parsed.username || parsed.password || parsed.port === '0') return false;
  return true;
}
