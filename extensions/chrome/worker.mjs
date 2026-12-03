import { NativeChannel } from './crypto/channel.mjs';
import { AutofillBroker } from './broker.mjs';
import { createRouter } from './router.mjs';

const settings = {
  colorStyle: ['ocean', 'violet', 'emerald', 'terracotta', 'amber', 'berry'],
  appearanceMode: ['system', 'light', 'dark'],
  iconPack: ['mingcute', 'solar', 'phosphor', 'hugeicons'],
  surfaceMaterial: ['liquid', 'standard'],
};
const storageReady = chrome.storage.local.setAccessLevel({ accessLevel: 'TRUSTED_CONTEXTS' });
async function readAppearance() {
  await storageReady;
  return (await chrome.storage.local.get('appearance')).appearance;
}
async function broadcast(message) {
  const tabs = await chrome.tabs.query({ url: ['http://*/*', 'https://*/*'] });
  await Promise.allSettled(tabs.map((tab) => chrome.tabs.sendMessage(tab.id, message)));
}
let appearanceWrite = Promise.resolve();
function onEvent(event) {
  if (event.type === 'invalidate') invalidate();
  if (
    event.type === 'appearance' &&
    Object.entries(settings).every(([key, allowed]) => allowed.includes(event[key]))
  ) {
    const appearance = Object.fromEntries(Object.keys(settings).map((key) => [key, event[key]]));
    appearanceWrite = appearanceWrite
      .then(async () => {
        await storageReady;
        await chrome.storage.local.set({ appearance });
        const msg = { action: 'appearanceChanged', appearance };
        await Promise.allSettled([chrome.runtime.sendMessage(msg), broadcast(msg)]);
      })
      .catch(() => {});
  }
}
function invalidate() {
  broker.invalidate();
  void broadcast({ action: 'invalidate' }).catch(() => {});
  void chrome.runtime.sendMessage({ action: 'popupChanged', view: { status: 'cancelled' } }).catch(() => {});
}
let wasReady = false;
const channel = new NativeChannel({
  onEvent,
  onState(state) {
    if (wasReady && state.status !== 'ready') invalidate();
    wasReady = state.status === 'ready';
  },
});
const broker = new AutofillBroker(chrome, channel);
const router = createRouter(chrome, broker, channel, readAppearance);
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
});
// A known peer reconnects to receive settings and revocations while the vault is locked.
void channel.connect().catch(() => {});
