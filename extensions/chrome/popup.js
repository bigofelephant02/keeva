(() => {
  'use strict';
  const container = document.getElementById('popup');
  const contextKey = crypto.randomUUID();
  let opening = true;
  let disposed = false;
  let webFlow = false;
  let webRevision = 0;
  let webView;

  async function send(op, params) {
    try {
      return await chrome.runtime.sendMessage({ ...params, action: 'popup', op, contextKey });
    } catch {
      return { status: 'offline' };
    }
  }
  async function webOperation(op) {
    opening = false;
    if (op === 'webTotpBegin') {
      webFlow = true;
      webView = undefined;
    }
    const revision = webRevision;
    const reply = await send(op);
    const view = revision !== webRevision && webView ? webView : reply;
    webFlow = view?.status?.startsWith('webTotp') === true;
    return view;
  }
  function dismiss() {
    if (disposed) return;
    disposed = true;
    opening = false;
    chrome.runtime.onMessage.removeListener(changed);
    menu.destroy();
    void send('close');
  }
  KeevaUI.applyAppearance(container);
  const menu = KeevaUI.mount(container, {
    surface: 'popup',
    webTotp: () => webOperation('webTotpBegin'),
    cancelWebTotp: () => webOperation('webTotpCancel'),
    unlockWebTotp: () => webOperation('webTotpUnlock'),
    query: params => send('query', params),
    release: async params => {
      const view = await send('release', params);
      if (view?.status === 'filled') {
        dismiss();
        window.close();
      }
      return view;
    },
    unlock: () => send('unlock'),
    cancelPairing: params => send('cancelPairing', params),
    retry: params => send('retry', params),
    close() { dismiss(); window.close(); },
  });
  function changed(message, sender) {
    if (disposed || sender.id !== chrome.runtime.id || sender.tab) return;
    if (message?.action === 'webTotpChanged') {
      opening = false;
      webRevision++;
      webView = message.view;
      webFlow = message.view?.status?.startsWith('webTotp') === true;
      menu.show(message.view);
    } else if (message?.action === 'popupChanged') {
      if (webFlow || (opening && message.preserveRequestId)) return;
      opening = false;
      menu.show(message.view);
    } else if (message?.action === 'pairingEnded') {
      menu.pairingEnded(message);
    } else if (message?.action === 'appearanceChanged') {
      KeevaUI.applyAppearance(container, message.appearance);
    }
  }
  chrome.runtime.onMessage.addListener(changed);
  window.addEventListener('pagehide', event => { if (event.isTrusted) dismiss(); }, { once: true });
  menu.show({ status: 'connecting' });
  void send('open').then(view => {
    if (!opening) return;
    opening = false;
    webFlow = view?.status?.startsWith('webTotp') === true;
    if (webFlow) webView = view;
    menu.show(view);
  });
})();
