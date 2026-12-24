import { NativeChannel } from './crypto/channel.mjs';
import { AutofillBroker } from './broker.mjs';
import { createRouter } from './router.mjs';
import { APPEARANCE_SETTINGS } from './protocol.mjs';

const WEB_TOTP_TOASTS = {
  webTotpLocked: { title: '扫码需要解锁', text: '请在 Keeva 中解锁密码库', tone: 'warning' },
  offline: { title: '无法连接到 Keeva', text: '请打开 Keeva 后重试', tone: 'warning' },
  appNotRunning: { title: 'Keeva 未启动', text: '请先启动 Keeva', tone: 'warning' },
  serviceDisabled: { title: '浏览器填充未开启', text: '请在 Keeva 设置中开启自动填充', tone: 'warning' },
  hostMissing: { title: '未找到 Keeva', text: '请先安装 Keeva 桌面应用', tone: 'warning' },
  unpaired: { title: '扩展尚未配对', text: '请在扩展面板中连接 Keeva', tone: 'warning' },
  revoked: { title: '扩展授权已撤销', text: '请在扩展面板中重新连接 Keeva', tone: 'warning' },
  hostChanged: { title: 'Keeva 身份已变化', text: '仅在重装或重置 Keeva 后重新配对', tone: 'warning' },
  cancelled: { title: '扫码已取消', text: '请在支持的网页上重试扫码', tone: 'info' },
};
const WEB_TOTP_ERRORS = {
  readbackUncertain: ['保存结果待确认', '无法确认保存结果，未填入验证码'],
  readOnly: ['无法保存验证码', '密码库为只读，无法保存'],
  draftActive: ['无法保存验证码', '有未保存的编辑草稿，请先处理'],
  saveBlocked: ['无法保存验证码', '上次保存尚未恢复，请先处理'],
  saveFailed: ['无法保存验证码', '保存失败，修改未保存'],
  busy: ['Keeva 正忙', '正在处理，请稍后重试'],
  cancelled: ['已取消绑定', ''],
  denied: ['无法绑定验证码', '没有权限绑定验证码'],
  unsupported: ['无法绑定验证码', '当前页面不支持绑定验证码'],
  timeout: ['无法绑定验证码', '请求已超时，请重新发起绑定'],
  unavailable: ['无法绑定验证码', '验证码服务暂不可用'],
  noQrFound: ['无法识别二维码', '未识别到二维码'],
  notOtpAuth: ['无法识别二维码', '不是验证码二维码'],
  unsupportedHotp: ['无法识别二维码', '不支持 HOTP 验证码'],
  multipleQrCodes: ['无法识别二维码', '不支持多个二维码'],
  invalidConfig: ['无法识别二维码', '验证码配置无效'],
  tooLarge: ['无法识别二维码', '图片过大，请缩小后重试'],
  invalidImage: ['无法识别二维码', '无法读取此二维码图片'],
  invalidUpload: ['无法识别二维码', '无法读取此二维码图片'],
  unsupportedFormat: ['无法识别二维码', '无法读取此二维码图片'],
};

export function createWorkerHandlers(browser, broker, appearanceSettings = APPEARANCE_SETTINGS) {
  // Chrome 140 才为 storage.local 提供 setAccessLevel；旧版保持可用，新版继续限制内容脚本访问。
  const storageReady = typeof browser.storage.local.setAccessLevel === 'function'
    ? browser.storage.local.setAccessLevel({ accessLevel: 'TRUSTED_CONTEXTS' })
    : Promise.resolve();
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
  let shortcutScan;
  let inlineScan;
  const INLINE_TERMINAL = new Set([
    'appNotRunning', 'serviceDisabled', 'hostMissing',
    'webTotpSaved', 'webTotpError', 'cancelled', 'offline', 'unpaired', 'revoked', 'hostChanged',
  ]);
  const INLINE_ACTIONABLE = new Set([
    'appNotRunning', 'serviceDisabled', 'hostMissing',
    'webTotpSaved', 'webTotpError', 'webTotpLocked', 'offline', 'unpaired', 'revoked', 'hostChanged',
  ]);
  function sendInlineStatus(attempt, view) {
    if (!attempt || !Number.isInteger(attempt.tabId) || attempt.tabId < 0 || !attempt.documentId) return;
    void browser.tabs
      .sendMessage(attempt.tabId, { action: 'webTotpStatus', view }, { documentId: attempt.documentId })
      .catch(() => {});
  }
  function toast(tabId, view) {
    let message = WEB_TOTP_TOASTS[view?.status];
    if (view?.status === 'webTotpError') {
      const [title, text] = WEB_TOTP_ERRORS[view.code] || ['无法绑定验证码', '请在 Keeva 中检查本次请求'];
      message = { title, text, tone: view.code === 'cancelled' ? 'info' : 'error' };
    } else if (view?.status === 'webTotpSaved') {
      message = { title: view.filled === true ? '已保存并填入验证码' : '已保存到密码库',
        text: view.filled === true ? '' : '可在条目详情中查看', tone: 'success' };
    }
    if (!message || !Number.isInteger(tabId) || tabId < 0) return;
    void browser.tabs.sendMessage(tabId, { action: 'toast', ...message }, { frameId: 0 }).catch(() => {});
  }
  function finishShortcut(attempt, view) {
    if (shortcutScan !== attempt) return;
    shortcutScan = undefined;
    toast(attempt.tabId, view);
  }
  function finishInline(attempt, view, { allowToast = true } = {}) {
    if (inlineScan !== attempt) return;
    inlineScan = undefined;
    sendInlineStatus(attempt, view);
    if (allowToast && INLINE_ACTIONABLE.has(view?.status)) toast(attempt.tabId, view);
  }
  function onWebTotp(view) {
    void browser.runtime.sendMessage({ action: 'webTotpChanged', view }).catch(() => {});
    const inline = inlineScan;
    if (inline) {
      inline.view = view;
      sendInlineStatus(inline, view);
      if (inline.phase !== 'starting') {
        if (INLINE_TERMINAL.has(view?.status)) {
          finishInline(inline, view, { allowToast: view.status !== 'cancelled' });
        } else if (view?.status === 'webTotpLocked' && inline.lastToastStatus !== 'webTotpLocked') {
          inline.lastToastStatus = 'webTotpLocked';
          toast(inline.tabId, view);
        } else if (view?.status === 'webTotpPending' || view?.status === 'webTotpUploading') {
          inline.lastToastStatus = undefined;
        }
      }
    }
    const attempt = shortcutScan;
    if (!attempt) return;
    attempt.view = view;
    if (attempt.phase === 'starting') return;
    if (view?.status === 'webTotpSaved' || view?.status === 'webTotpError') {
      finishShortcut(attempt, view);
    } else if (view?.status === 'cancelled') {
      queueMicrotask(() => {
        if (shortcutScan === attempt && attempt.view?.status === 'cancelled') shortcutScan = undefined;
      });
    }
  }
  async function webTotpElement(msg, sender, router) {
    if (msg.op !== 'begin') return router.message(msg, sender);
    const tabId = sender?.tab?.id;
    const documentId = sender?.documentId;
    const attempt = !inlineScan && Number.isInteger(tabId) && tabId >= 0 && documentId
      ? { tabId, documentId, contextKey: msg.contextKey, phase: 'starting' }
      : undefined;
    if (attempt) inlineScan = attempt;
    let view;
    try {
      view = await router.message(msg, sender);
    } catch (error) {
      if (inlineScan === attempt) inlineScan = undefined;
      throw error;
    }
    if (!attempt) {
      if (Number.isInteger(tabId) && tabId >= 0 && documentId) {
        void browser.tabs
          .sendMessage(tabId, { action: 'webTotpStatus', view }, { documentId })
          .catch(() => {});
      }
      if (INLINE_ACTIONABLE.has(view?.status)) toast(tabId, view);
      return view;
    }
    if (view?.status === 'webTotpPending' || view?.status === 'webTotpLocked') {
      attempt.phase = view.status === 'webTotpLocked' ? 'locked' : 'pending';
      if (INLINE_TERMINAL.has(attempt.view?.status)) {
        finishInline(attempt, attempt.view, { allowToast: attempt.view.status !== 'cancelled' });
      } else if (view.status === 'webTotpLocked' && attempt.lastToastStatus !== 'webTotpLocked') {
        attempt.lastToastStatus = 'webTotpLocked';
        sendInlineStatus(attempt, view);
        toast(attempt.tabId, view);
      }
    } else {
      finishInline(attempt, view, { allowToast: view?.status !== 'cancelled' });
    }
    return view;
  }
  async function scanTotp(tabId, router) {
    void browser.action?.openPopup?.()?.catch?.(() => {});
    const attempt = !shortcutScan && Number.isInteger(tabId) && tabId >= 0
      ? { tabId, phase: 'starting' } : undefined;
    if (attempt) shortcutScan = attempt;
    let view;
    try {
      view = await router.scanTotp(tabId);
    } catch (error) {
      if (shortcutScan === attempt) shortcutScan = undefined;
      throw error;
    }
    if (!attempt) {
      toast(tabId, view);
    } else if (view?.status !== 'webTotpPending') {
      finishShortcut(attempt, view);
    } else {
      attempt.phase = 'pending';
      if (attempt.view?.status === 'webTotpSaved' || attempt.view?.status === 'webTotpError') {
        finishShortcut(attempt, attempt.view);
      } else if (attempt.view?.status === 'cancelled' && shortcutScan === attempt) {
        shortcutScan = undefined;
      }
    }
    return view;
  }
  return { readAppearance, broadcast, onEvent, invalidate, onWebTotp, scanTotp, webTotpElement };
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
    onWebTotp(view) { handlers?.onWebTotp(view); },
  });
  handlers = createWorkerHandlers(chrome, broker);
  const router = createRouter(chrome, broker, channel, handlers.readAppearance);
  chrome.runtime.onConnect?.addListener(port => {
    if (!router.connect(port)) { try { port.disconnect(); } catch { /* Port closed. */ } }
  });
  chrome.runtime.onMessage.addListener((msg, sender, respond) => {
    if (!['field', 'popup', 'appearance', 'focus', 'identity', 'probeQr', 'webTotpElement'].includes(msg?.action)) return;
    const pending = msg.action === 'webTotpElement'
      ? handlers.webTotpElement(msg, sender, router)
      : router.message(msg, sender);
    pending.then(respond, () => respond({ status: 'cancelled' }));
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
    if (command === 'scan-totp-qr') void handlers.scanTotp(tab?.id, router).catch(() => {});
  });
  // A known peer reconnects to receive settings and revocations while the vault is locked.
  void channel.connect().catch(() => {});
}
