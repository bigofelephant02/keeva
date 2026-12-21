(() => {
  'use strict';
  const credentials = navigator.credentials;
  if (!credentials?.create || !credentials?.get) return;
  const native = { create: credentials.create.bind(credentials), get: credentials.get.bind(credentials) };
  const NativeEvent = CustomEvent;
  const add = EventTarget.prototype.addEventListener;
  const remove = EventTarget.prototype.removeEventListener;
  const dispatch = document.dispatchEvent.bind(document);
  const requestEvent = 'keeva-passkey-request', responseEvent = 'keeva-passkey-response';
  let ready = false, active, serial = 0;
  const send = detail => dispatch(new NativeEvent(requestEvent, { detail }));
  const clone = value => JSON.parse(JSON.stringify(value));
  const binary = value => {
    const bytes = Uint8Array.from(atob(value.replace(/-/g, '+').replace(/_/g, '/')), char => char.charCodeAt(0));
    return bytes.buffer;
  };
  const encode = value => {
    const bytes = ArrayBuffer.isView(value) ? new Uint8Array(value.buffer, value.byteOffset, value.byteLength)
      : value instanceof ArrayBuffer ? new Uint8Array(value) : null;
    if (!bytes) throw new TypeError('Expected BufferSource');
    let text = '';
    for (let i = 0; i < bytes.length; i += 8192) text += String.fromCharCode(...bytes.subarray(i, i + 8192));
    return btoa(text).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
  };
  function serialize(kind, options) {
    const key = options.publicKey;
    const value = { ...key, challenge: encode(key.challenge) };
    const descriptors = items => items.map(item => ({ ...item, id: encode(item.id) }));
    if (kind === 'create') {
      value.rp = { ...key.rp, id: key.rp?.id ?? location.hostname };
      value.user = { ...key.user, id: encode(key.user.id) };
      if (key.excludeCredentials) value.excludeCredentials = descriptors(key.excludeCredentials);
    } else {
      value.rpId = key.rpId ?? location.hostname;
      if (key.allowCredentials) value.allowCredentials = descriptors(key.allowCredentials);
    }
    return JSON.stringify(value);
  }
  function facade(json, kind) {
    const data = JSON.parse(json), source = data.response;
    if (data.type !== 'public-key' || typeof data.id !== 'string' || !source) throw new TypeError('Invalid credential');
    const prototype = kind === 'create' ? AuthenticatorAttestationResponse.prototype : AuthenticatorAssertionResponse.prototype;
    const response = Object.create(prototype);
    const fields = { clientDataJSON: binary(source.clientDataJSON) };
    if (kind === 'create') {
      fields.attestationObject = binary(source.attestationObject);
      Object.assign(fields, {
        getTransports: () => [...(source.transports ?? [])],
        getAuthenticatorData: () => binary(source.authenticatorData),
        getPublicKey: () => source.publicKey ? binary(source.publicKey) : null,
        getPublicKeyAlgorithm: () => source.publicKeyAlgorithm,
      });
    } else {
      fields.authenticatorData = binary(source.authenticatorData);
      fields.signature = binary(source.signature);
      fields.userHandle = source.userHandle == null ? null : binary(source.userHandle);
    }
    for (const [key, value] of Object.entries(fields)) Object.defineProperty(response, key, { value, enumerable: true });
    const credential = Object.create(PublicKeyCredential.prototype);
    const values = { id: data.id, rawId: binary(data.rawId), type: 'public-key', response,
      authenticatorAttachment: data.authenticatorAttachment ?? 'platform',
      getClientExtensionResults: () => clone(data.clientExtensionResults ?? {}), toJSON: () => clone(data) };
    for (const [key, value] of Object.entries(values)) Object.defineProperty(credential, key, { value, enumerable: true });
    return credential;
  }
  function supported(kind, options) {
    const extensions = Object.keys(options?.publicKey?.extensions ?? {});
    return options?.publicKey && options.mediation !== 'conditional' &&
      options.publicKey.authenticatorSelection?.authenticatorAttachment !== 'cross-platform' &&
      (extensions.length === 0 || (kind === 'create' && extensions.every(key => key === 'credProps')));
  }
  function intercept(kind, options) {
    if (!supported(kind, options)) return native[kind](options);
    if (options.signal?.aborted) return Promise.reject(new DOMException('Aborted', 'AbortError'));
    if (!ready || active) return native[kind](options);
    let requestJson;
    try { requestJson = serialize(kind, options); } catch { return native[kind](options); }
    return new Promise((resolve, reject) => {
      const item = { id: String(++serial), kind, resolve, reject, signal: options.signal };
      const cleanup = () => {
        clearTimeout(item.timer);
        if (item.signal) remove.call(item.signal, 'abort', item.abort);
        if (active === item) active = undefined;
      };
      item.fallback = code => {
        if (active !== item) return;
        send({ id: item.id, action: 'cancel' });
        cleanup();
        const exception = code === 'excludedCredential' ? 'InvalidStateError'
          : ['invalidOrigin', 'rpIdMismatch'].includes(code) ? 'SecurityError' : null;
        if (exception) {
          reject(new DOMException('Keeva could not complete this request', exception));
          return;
        }
        const eligible = ['unavailable', 'cancelled', 'noMatchingCredential', 'unsupported', 'unsupportedAlgorithm',
          'unpaired', 'locked', 'expired', 'timeout', 'busy', 'invalidRequest', 'readOnly', 'offlineCache', 'draftActive'];
        if (code && !eligible.includes(code)) {
          reject(new DOMException('Keeva could not complete this request', 'NotAllowedError'));
          return;
        }
        Promise.resolve().then(() => native[kind](options)).then(resolve, reject);
      };
      item.abort = () => {
        if (active !== item) return;
        send({ id: item.id, action: 'cancel' }); cleanup();
        reject(new DOMException('Aborted', 'AbortError'));
      };
      item.result = json => {
        if (active !== item) return;
        try { const value = facade(json, kind); cleanup(); resolve(value); }
        catch {
          cleanup();
          reject(new DOMException('Keeva returned an invalid credential response', 'UnknownError'));
        }
      };
      active = item;
      if (item.signal) add.call(item.signal, 'abort', item.abort, { once: true });
      const timeout = Number.isFinite(options.publicKey.timeout) && options.publicKey.timeout > 0
        ? Math.min(options.publicKey.timeout, 60000) : 60000;
      item.timer = setTimeout(item.fallback, timeout);
      send({ id: item.id, action: 'begin', kind: kind === 'get' ? 'assert' : 'create', requestJson });
    });
  }
  add.call(document, 'keeva-passkey-ready', () => { ready = true; });
  add.call(document, responseEvent, event => {
    const detail = event.detail;
    if (detail?.id !== active?.id) return;
    if (detail.action === 'result' && typeof detail.responseJson === 'string') active.result(detail.responseJson);
    else if (detail.action === 'fallback') active.fallback(detail.code);
  });
  add.call(window, 'pageshow', () => dispatch(new NativeEvent('keeva-passkey-ping')));
  add.call(window, 'pagehide', () => { ready = false; active?.abort(); });
  dispatch(new NativeEvent('keeva-passkey-ping'));
  Object.defineProperty(credentials, 'create', { configurable: true, writable: true, value: options => intercept('create', options) });
  Object.defineProperty(credentials, 'get', { configurable: true, writable: true, value: options => intercept('get', options) });
})();
