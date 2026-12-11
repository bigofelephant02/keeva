import { encodeBase64Url } from './crypto/codec.mjs';

export function origin(url) {
  try {
    const parsed = new URL(url);
    return ['https:', 'http:'].includes(parsed.protocol) ? parsed.origin : null;
  } catch {
    return null;
  }
}

export function requestId() {
  return encodeBase64Url(crypto.getRandomValues(new Uint8Array(16)));
}

export const cancelled = () => ({ status: 'cancelled' });
export const sameContext = (a, b) => b && Object.keys(a).every((key) => a[key] === b[key]);

export function connectionView(state, pair) {
  if (state.status === 'pairing') {
    return pair && state.pairingId
      ? { status: 'pairing', pairingId: state.pairingId }
      : { status: 'unpaired' };
  }
  return { status: state.status };
}

export async function cancelPairing(channel, pairingId) {
  try {
    await channel.cancelPairing({ pairingId });
  } catch {
    // Native approval may have finished before this click reached the worker.
    const state = channel.state;
    if (state.status === 'ready') return { status: 'paired' };
    if (pairingId && state.status === 'pairing' && state.pairingId === pairingId) return state;
  }
  return cancelled();
}

export async function resolveSenderContext(browser, sender, signal) {
  const tabId = sender.tab?.id;
  const { frameId, documentId } = sender;
  if (
    sender.id !== browser.runtime.id ||
    !Number.isInteger(tabId) ||
    !Number.isInteger(frameId) ||
    !documentId
  )
    return null;
  if (signal?.aborted) return null;
  const frameFor = (id) => browser.webNavigation.getFrame({ tabId, frameId: id });
  const [tab, top, frame] = await Promise.all([
    browser.tabs.get(tabId),
    frameFor(0),
    frameFor(frameId),
  ]);
  if (signal?.aborted) return null;
  const frameOrigin = origin(frame?.url);
  const topOrigin = origin(top?.url);
  if (
    !tab.active ||
    !topOrigin ||
    !frameOrigin ||
    frameOrigin !== sender.origin ||
    origin(sender.url) !== frameOrigin ||
    frame.documentId !== documentId ||
    !top.documentId ||
    frame.documentLifecycle !== 'active' ||
    top.documentLifecycle !== 'active'
  )
    return null;
  if (frameId !== 0) {
    const proof = await browser.tabs
      .sendMessage(tabId, { action: 'document', op: 'attest' }, { documentId: top.documentId })
      .catch(() => null);
    if (
      signal?.aborted ||
      !proof ||
      proof.origin === 'null' ||
      proof.origin !== topOrigin ||
      proof.documentId !== top.documentId ||
      (proof.frameId !== undefined && proof.frameId !== 0)
    )
      return null;
  }
  return { tabId, frameId, topDocumentId: top.documentId, documentId, frameOrigin, topOrigin };
}
