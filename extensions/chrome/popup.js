(() => {
  'use strict';
  const container = document.getElementById('popup');
  const contextKey = crypto.randomUUID();
  let opening = true;
  let disposed = false;

  async function send(op, params) {
    try {
      return await chrome.runtime.sendMessage({ ...params, action: 'popup', op, contextKey });
    } catch {
      return { status: 'offline' };
    }
  }
  function dismiss() {
    if (disposed) return;
    disposed = true;
    opening = false;
    chrome.runtime.onMessage.removeListener(changed);
    menu.destroy();
    void send('close');
  }
  KeeluneUI.applyAppearance(container);
  const menu = KeeluneUI.mount(container, {
    surface: 'popup',
    query: params => send('query', params),
    release: params => send('release', params),
    unlock: () => send('unlock'),
    cancelPairing: params => send('cancelPairing', params),
    retry: params => send('retry', params),
    close() { dismiss(); window.close(); },
  });
  function changed(message, sender) {
    if (disposed || sender.id !== chrome.runtime.id || sender.tab) return;
    if (message?.action === 'popupChanged') {
      opening = false;
      menu.show(message.view);
    } else if (message?.action === 'pairingEnded') {
      menu.pairingEnded(message);
    } else if (message?.action === 'appearanceChanged') {
      KeeluneUI.applyAppearance(container, message.appearance);
    }
  }
  chrome.runtime.onMessage.addListener(changed);
  window.addEventListener('pagehide', event => { if (event.isTrusted) dismiss(); }, { once: true });
  menu.show({ status: 'connecting' });
  void send('open').then(view => { if (opening) { opening = false; menu.show(view); } });
})();
