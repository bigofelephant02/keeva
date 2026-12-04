export function createRouter(browser, broker, channel, readAppearance) {
  const popups = new Map();
  const focused = new Map();
  const cancelled = () => ({ status: 'cancelled' });
  const activeTab = async () => (await browser.tabs.query({ active: true, lastFocusedWindow: true }))[0]?.id;
  const deliver = (target, command) =>
    browser.tabs.sendMessage(
      target.tabId,
      { action: 'document', ...command },
      { documentId: target.documentId },
    );

  async function choose(tabId) {
    if (!Number.isInteger(tabId)) return null;
    const frames = ((await browser.webNavigation.getAllFrames({ tabId })) || []).filter(
      (frame) => frame.documentLifecycle === 'active' && /^https?:\/\//.test(frame.url),
    );
    const preferred = focused.get(tabId);
    // A blurred action popup can still refer to the last field the user focused.
    const options = [
      frames.find((frame) => frame.documentId === preferred),
      frames.find((frame) => frame.frameId === 0),
    ].filter(Boolean);
    for (const frame of options) {
      const target = { tabId, frameId: frame.frameId, documentId: frame.documentId };
      const info = await deliver(target, { op: 'describe' }).catch(() => null);
      if (info?.supported) return target;
    }
    return null;
  }

  async function message(msg, sender) {
    if (!msg || sender.id !== browser.runtime.id) return cancelled();
    if (msg.action === 'appearance') return { appearance: await readAppearance() };
    if (msg.action === 'focus') {
      const context = await broker.context(sender);
      if (context) focused.set(context.tabId, context.documentId);
      return {};
    }
    if (msg.action === 'identity' && sender.tab && sender.frameId === 0)
      return { origin: sender.origin, documentId: sender.documentId };
    if (msg.action === 'field') return broker.handle(sender, msg);
    if (
      msg.action !== 'popup' ||
      sender.tab ||
      sender.url !== browser.runtime.getURL('popup.html') ||
      typeof msg.contextKey !== 'string' ||
      !msg.contextKey ||
      msg.contextKey.length > 128
    )
      return cancelled();
    // Pairing identities and the comparison code stay on the extension origin.
    function pairingView(state) {
      return state.status === 'pairing' && !state.code ? { status: 'unpaired' } : state;
    }
    if (msg.op === 'cancelPairing') {
      await channel.cancelPairing({ pairingId: msg.pairingId });
      return { status: 'unpaired' };
    }
    if (msg.op === 'approve') {
      const state =
        msg.pairingId || msg.code
          ? await channel.approve({ pairingId: msg.pairingId, code: msg.code })
          : await channel.connect({ pair: true });
      return state.status === 'ready' ? { status: 'paired' } : pairingView(state);
    }
    const tabId = await activeTab();
    const key = msg.contextKey;
    let target = popups.get(key);
    const opening = msg.op === 'open' || (!target && msg.op === 'retry');
    if (opening) {
      if (target) popups.delete(key);
      target = await choose(tabId);
      if (!target) {
        const state = await channel.connect();
        return {
          ...(['pairing', 'revoked'].includes(state.status) ? pairingView(state) : { status: 'unsupported' }),
          appearance: await readAppearance(),
        };
      }
      for (const [oldKey, old] of popups) if (old.tabId === tabId) popups.delete(oldKey);
      popups.set(key, target);
    }
    if (
      !target ||
      target.tabId !== tabId ||
      !['open', 'retry', 'approve', 'query', 'release', 'unlock', 'close'].includes(msg.op)
    )
      return cancelled();
    if (msg.op === 'close') popups.delete(key);
    const view = await deliver(target, {
      op: 'popup',
      command: opening ? 'open' : msg.op,
      contextKey: key,
      intent: msg.intent,
      search: msg.search,
      entryToken: msg.entryToken,
      confirmationToken: msg.confirmationToken,
    });
    return view?.status === 'useToolbar'
      ? { ...pairingView(channel.state), origin: view.origin, appearance: await readAppearance() }
      : view;
  }

  function navigate(tabId, frameId, url) {
    broker.navigate(tabId, frameId, url);
    if (frameId === 0) focused.delete(tabId);
    for (const [key, target] of popups) {
      if (target.tabId === tabId && (!frameId || frameId === target.frameId)) popups.delete(key);
    }
  }

  return {
    message,
    navigate,
    async shortcut(tabId) {
      const target = await choose(tabId ?? (await activeTab()));
      if (target) await deliver(target, { op: 'shortcut' });
    },
  };
}
