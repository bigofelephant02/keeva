import { NativeChannel } from './crypto/channel.mjs';
import { AutofillBroker } from './broker.mjs';
import { createRouter } from './router.mjs';
import { APPEARANCE_SETTINGS } from './protocol.mjs';

export function createWorkerHandlers(browser, broker, appearanceSettings = APPEARANCE_SETTINGS) {
  const storageReady = browser.storage.local.setAccessLevel({ accessLevel: 'TRUSTED_CONTEXTS' });
  async function readAppearance() {
    await storageReady;
    return (await browser.storage.local.get('appearance')).appearance;
  }
  async function broadcast(message) {
    const tabs = await browser.tabs.query({});
    await Promise.allSettled(
      tabs
        .filter((tab) => Number.isInteger(tab?.id) && tab.id >= 0)
        .map((tab) => browser.tabs.sendMessage(tab.id, message)),
    );
  }
  function invalidate(preserveRequestId) {
    broker.invalidate(preserveRequestId);
    const message = preserveRequestId ? { action: 'invalidate', preserveRequestId } : { action: 'invalidate' };
    void broadcast(message).catch(() => {});
    const popupChanged = preserveRequestId
      ? { action: 'popupChanged', view: { status: 'cancelled' }, preserveRequestId }
      : { action: 'popupChanged', view: { status: 'cancelled' } };
    void browser.runtime.sendMessage(popupChanged).catch(() => {});
  }
  let appearanceWrite = Promise.resolve();
  function onEvent(event) {
    if (event.type === 'invalidate') invalidate(event.preserveRequestId);
    if (
      event.type === 'appearance' &&
      Object.entries(appearanceSettings).every(([key, allowed]) => allowed.includes(event[key]))
    ) {
      const appearance = Object.fromEntries(Object.keys(appearanceSettings).map((key) => [key, event[key]]));
      appearanceWrite = appearanceWrite
        .then(async () => {
          await storageReady;
          await browser.storage.local.set({ appearance });
          const msg = { action: 'appearanceChanged', appearance };
          await Promise.allSettled([browser.runtime.sendMessage(msg), broadcast(msg)]);
        })
        .catch(() => {});
    }
  }
  return { readAppearance, broadcast, onEvent, invalidate };
}

if (globalThis.chrome?.runtime?.onMessage) {
  let handlers;
  let previousState;
  const channel = new NativeChannel({
    onEvent(event) { handlers?.onEvent(event); },
    onState(state) {
      if (previousState?.status === 'ready' && state.status !== 'ready') handlers?.invalidate();
      if (previousState?.pairingId && previousState.pairingId !== state.pairingId) {
        const status = state.status === 'ready' ? 'paired' : state.status === 'pairing' ? 'cancelled' : state.status;
        const message = { action: 'pairingEnded', pairingId: previousState.pairingId, status };
        void Promise.allSettled([chrome.runtime.sendMessage(message), handlers?.broadcast(message)]);
      }
      previousState = state;
    },
  });
  const broker = new AutofillBroker(chrome, channel, {
    onWebTotp(view) { void chrome.runtime.sendMessage({ action: 'webTotpChanged', view }).catch(() => {}); },
  });
  handlers = createWorkerHandlers(chrome, broker);
  const router = createRouter(chrome, broker, channel, handlers.readAppearance);
  chrome.runtime.onMessage.addListener((msg, sender, respond) => {
    if (!['field', 'popup', 'appearance', 'focus', 'identity'].includes(msg?.action)) return;
    router.message(msg, sender).then(respond, () => respond({ status: 'cancelled' }));
    return true;
  });
  for (const source of [
    chrome.webNavigation.onBeforeNavigate,
    chrome.webNavigation.onCommitted,
    chrome.webNavigation.onHistoryStateUpdated,
    chrome.webNavigation.onReferenceFragmentUpdated,
  ]) {
    source.addListener(({ tabId, frameId, url }) => router.navigate(tabId, frameId, url));
  }
  chrome.tabs.onRemoved.addListener((tabId) => router.navigate(tabId, 0, null));
  chrome.tabs.onReplaced.addListener((_, removed) => router.navigate(removed, 0, null));
  chrome.commands.onCommand.addListener((command, tab) => {
    if (command === 'open-accounts') void router.shortcut(tab?.id).catch(() => {});
    if (command === 'scan-totp-qr') void router.scanTotp(tab?.id).catch(() => {});
  });
  // A known peer reconnects to receive settings and revocations while the vault is locked.
  void channel.connect().catch(() => {});
}
