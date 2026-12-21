(() => {
  'use strict';
  const { initialField, samePlan, fallbackPlanFor } = KeevaForms;
  const {
    isHtmlDocument,
    isOpaqueOrigin,
    queryInputsDeep,
    activeElementDeep,
    collectFormGroups,
    forms,
    plan,
    webTotpFields,
    isRelevantMutation,
    RELEVANT_ATTRS,
  } = KeevaContentDom;
  if (!isHtmlDocument()) return;
  const qrDom = globalThis.KeevaQrDom;
  const send = (message) => chrome.runtime.sendMessage(message).catch(() => ({ status: 'offline' }));
  let host = null, root = null, surface = null, trigger = null, panel = null, toast = null, qrBadge = null, qrLabel = null;
  let anchor, selection, menu, scheduled, appearance, appearanceRequested = false, cancelledTarget, hoverField, toastTimer;
  let qrTarget = null, qrTargetSig = '', qrState = 'idle', qrContextKey = null, qrScanTimer, qrScanRunning = false;
  const savedQrSigs = new WeakMap();
  const hasDocumentInputs = () => queryInputsDeep(host).length > 0;
  const hasDocumentMedia = () => Boolean(qrDom && document.querySelectorAll('img,canvas,svg').length > 0);
  let hasInputs = hasDocumentInputs();
  let hasMedia = hasDocumentMedia();

  function ensureUi() {
    if (host) return true;
    const el = document.createElement('div');
    if (!el?.style || typeof el.attachShadow !== 'function') return false;
    el.style.cssText =
      'all:initial!important;display:block!important;position:fixed!important;inset:0!important;pointer-events:none!important;z-index:2147483647!important';
    root = el.attachShadow({ mode: 'closed' });
    const sheet = document.createElement('style');
    sheet.textContent = KeevaAssets.css;
    surface = document.createElement('div');
    trigger = document.createElement('button');
    trigger.type = 'button';
    trigger.className = 'kl-trigger';
    trigger.hidden = true;
    trigger.setAttribute('aria-label', '选择 Keeva 账号');
    trigger.setAttribute('aria-haspopup', 'dialog');
    trigger.setAttribute('aria-expanded', 'false');
    trigger.style.cssText =
      'position:fixed;pointer-events:auto;box-sizing:border-box;padding:0;margin:0;width:26px;height:26px';
    const mark = document.createElement('img');
    mark.src = KeevaAssets.brandUrl;
    mark.alt = '';
    mark.width = mark.height = 20;
    trigger.append(mark);
    panel = document.createElement('div');
    panel.hidden = true;
    panel.style.cssText =
      'position:fixed;pointer-events:auto;width:min(340px, 96vw);max-height:70vh;overflow:auto';
    toast = document.createElement('div');
    toast.className = 'kl-toast';
    toast.hidden = true;
    toast.setAttribute('role', 'status');
    qrBadge = document.createElement('button');
    qrBadge.type = 'button';
    qrBadge.className = 'kl-qr-badge';
    qrBadge.hidden = true;
    qrBadge.style.cssText = 'position:fixed;pointer-events:auto;box-sizing:border-box;margin:0';
    const qrMark = document.createElement('img');
    qrMark.src = KeevaAssets.brandUrl;
    qrMark.alt = '';
    qrMark.width = qrMark.height = 18;
    qrLabel = document.createElement('span');
    qrLabel.textContent = '保存到 Keeva';
    qrBadge.setAttribute('aria-label', '保存到 Keeva');
    qrBadge.setAttribute('aria-busy', 'false');
    qrBadge.append(qrMark, qrLabel);
    surface.append(trigger, panel, toast, qrBadge);
    root.append(sheet, surface);
    host = el;

    qrBadge.addEventListener('click', onQrBadgeClick);
    trigger.addEventListener('click', (event) => {
      if (event.isTrusted) menu ? close(true) : void openMenu(true);
    });
    root.addEventListener('keydown', (event) => {
      if (event.isTrusted && event.key === 'Escape' && menu) {
        event.preventDefault();
        event.stopPropagation();
        close(true);
      }
    });
    KeevaUI.applyAppearance(surface, appearance ?? {});
    if (!appearanceRequested && appearance === undefined) {
      appearanceRequested = true;
      void send({ action: 'appearance' }).then((view) => {
        if (view?.appearance) theme(view.appearance);
      });
    }
    return true;
  }

  function showToast(message) {
    clearTimeout(toastTimer);
    if (!ensureUi()) return;
    if (!host.isConnected) document.documentElement?.append(host);
    toast.textContent = [message.title, message.text].filter(Boolean).join(' ');
    toast.dataset.tone = ['info', 'success', 'warning', 'error'].includes(message.tone) ? message.tone : 'info';
    toast.hidden = false;
    toastTimer = setTimeout(() => { toast.hidden = true; toast.textContent = ''; }, 3600);
  }

  function fillInputs(pairs) {
    const setValue = Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, 'value').set;
    const expanded = [];
    for (const [target, value] of pairs) {
      if (Array.isArray(target)) {
        const chars = String(value);
        for (let i = 0; i < target.length; i++) {
          expanded.push([target[i], chars[i] ?? '']);
        }
      } else {
        expanded.push([target, value]);
      }
    }
    // Assign before dispatch. Page handlers may synchronously replace the entire form.
    for (const [input, value] of expanded) setValue.call(input, value);
    for (const [input] of expanded) {
      input.dispatchEvent(new Event('input', { bubbles: true, composed: true }));
      input.dispatchEvent(new Event('change', { bubbles: true }));
    }
  }

  function focusedFallbackField() {
    if (document.hidden || isOpaqueOrigin()) return null;
    const active = activeElementDeep();
    if (!(active instanceof HTMLInputElement) || !active.isConnected) return null;
    return fallbackPlanFor(active) ? active : null;
  }

  function fillWebTotp(code) {
    if (isOpaqueOrigin() || typeof code !== 'string' || !/^\d{6,8}$/.test(code)) return { filled: false };
    const fields = webTotpFields(collectFormGroups(host));
    const active = activeElementDeep();
    const target = fields.includes(active)
      ? active
      : fields.length === 1 ? fields[0] : null;
    if (!target) return { filled: false };
    fillInputs([[target, code]]);
    return { filled: true };
  }

  function valid(marker, fieldSet, collection = forms(host)) {
    if (
      selection?.marker !== marker ||
      selection.plan.fieldSet !== fieldSet ||
      selection.href !== location.href ||
      selection.field.form !== selection.owner ||
      selection.owner?.action !== selection.action ||
      document.hidden
    ) {
      return false;
    }
    const currentPlan = selection.fallback
      ? fallbackPlanFor(selection.field)
      : plan(collection, selection.field);
    return samePlan(selection.plan, currentPlan);
  }

  function encodeBase64(bytes) {
    let binary = '';
    for (let i = 0; i < bytes.length; i += 0x8000) {
      binary += String.fromCharCode(...bytes.subarray(i, i + 0x8000));
    }
    return btoa(binary);
  }

  const qrScanner = qrDom?.createQrScanner({
    async probeRemote({ luma, width, height }) {
      const reply = await send({ action: 'probeQr', width, height, luma: encodeBase64(luma) });
      return { isTotp: reply?.isTotp === true };
    },
  });

  function setQrBadgeLabel(text, { disabled = false, busy = false } = {}) {
    if (!qrBadge || !qrLabel) return;
    qrLabel.textContent = text;
    qrBadge.disabled = disabled;
    qrBadge.setAttribute('aria-busy', busy ? 'true' : 'false');
    qrBadge.setAttribute('aria-label', text);
  }

  function placeQrBadge() {
    if (
      !qrDom ||
      !qrTarget ||
      !qrTarget.isConnected ||
      document.hidden ||
      menu ||
      isOpaqueOrigin() ||
      savedQrSigs.get(qrTarget) === qrTargetSig
    ) {
      if (qrBadge) qrBadge.hidden = true;
      return;
    }
    const rect = qrTarget.getBoundingClientRect?.();
    if (
      !rect ||
      rect.bottom <= 0 ||
      rect.right <= 0 ||
      rect.top >= innerHeight ||
      rect.left >= innerWidth ||
      !qrDom.isQrCandidate(qrTarget, host)
    ) {
      if (qrState === 'idle') qrTarget = null;
      if (qrBadge) qrBadge.hidden = true;
      return;
    }
    if (!ensureUi()) return;
    if (!host.isConnected) document.documentElement?.append(host);
    qrBadge.hidden = false;
    const badgeRect = qrBadge.getBoundingClientRect?.();
    const badgeW = badgeRect?.width > 0 ? badgeRect.width : 112;
    const badgeH = badgeRect?.height > 0 ? badgeRect.height : 30;
    const top = rect.top - badgeH - 6 >= 4
      ? rect.top - badgeH - 6
      : Math.min(innerHeight - badgeH - 4, rect.bottom + 6);
    const left = Math.max(4, Math.min(innerWidth - badgeW - 4, rect.right - badgeW));
    qrBadge.style.top = `${Math.max(4, top)}px`;
    qrBadge.style.left = `${left}px`;
  }

  function resetQrState() {
    qrState = 'idle';
    qrContextKey = null;
    setQrBadgeLabel('保存到 Keeva');
    placeQrBadge();
  }

  function applyQrStatus(view) {
    const status = view?.status;
    if (status === 'webTotpUploading') {
      ensureUi();
      qrState = 'uploading';
      setQrBadgeLabel('正在保存…', { disabled: true, busy: true });
    } else if (status === 'webTotpLocked') {
      ensureUi();
      qrState = 'locked';
      setQrBadgeLabel('打开 Keeva 解锁');
    } else if (status === 'webTotpPending') {
      ensureUi();
      qrState = 'pending';
      setQrBadgeLabel('请在 Keeva 确认', { disabled: true });
    } else if (status === 'webTotpSaved') {
      if (qrTarget && qrTargetSig) savedQrSigs.set(qrTarget, qrTargetSig);
      qrTarget = null;
      qrTargetSig = '';
      resetQrState();
      return;
    } else {
      resetQrState();
      return;
    }
    placeQrBadge();
  }

  async function runQrScan() {
    qrScanTimer = undefined;
    if (!qrScanner || qrScanRunning || document.hidden || isOpaqueOrigin() || qrState !== 'idle') return;
    if (
      qrTarget &&
      qrTarget.isConnected &&
      qrDom.elementSignature(qrTarget) === qrTargetSig &&
      qrDom.isQrCandidate(qrTarget, host) &&
      savedQrSigs.get(qrTarget) !== qrTargetSig
    ) {
      placeQrBadge();
      return;
    }
    qrScanRunning = true;
    try {
      const result = await qrScanner.scan(host, savedQrSigs);
      if (qrState !== 'idle') return;
      qrTarget = result.target;
      qrTargetSig = result.sig;
      placeQrBadge();
      if (!result.target && result.needsFollowup) scheduleQrScan(600);
    } finally {
      qrScanRunning = false;
    }
  }

  function scheduleQrScan(delay = 250) {
    if (!qrScanner || isOpaqueOrigin() || document.hidden || qrState !== 'idle') return;
    clearTimeout(qrScanTimer);
    qrScanTimer = setTimeout(() => { void runQrScan(); }, delay);
  }

  function close(restore = false, notifyWorker = true) {
    const old = selection;
    selection = null;
    menu?.destroy();
    menu = null;
    if (panel) panel.hidden = true;
    if (trigger) trigger.setAttribute('aria-expanded', 'false');
    if (old) {
      if (notifyWorker) void send({ action: 'field', op: 'close', marker: old.marker });
      if (restore && old.field.isConnected) old.field.focus({ preventScroll: true });
    }
    placeQrBadge();
  }

  function place(collection = forms(host)) {
    scheduled = false;
    if (selection && !valid(selection.marker, selection.plan.fieldSet, collection)) close();
    if (hoverField) {
      const hovered = hoverField;
      hoverField = null;
      if (hovered.isConnected && plan(collection, hovered)) {
        cancelledTarget = false;
        anchor = hovered;
      }
    }
    if (!plan(collection, anchor)) anchor = initialField(collection);
    const rect = anchor?.getBoundingClientRect();
    const visible =
      rect &&
      rect.bottom > 0 &&
      rect.right > 0 &&
      rect.top < innerHeight &&
      rect.left < innerWidth &&
      !document.hidden &&
      !cancelledTarget;
    if (!visible) {
      if (trigger) trigger.hidden = true;
      if (menu && !selection?.fallback) close();
      placeQrBadge();
      return;
    }
    if (!ensureUi()) return;
    trigger.hidden = false;
    if (!host.isConnected) document.documentElement?.append(host);
    const size = Math.max(24, Math.min(30, Math.round(rect.height - 4)));
    trigger.style.width = trigger.style.height = `${size}px`;
    trigger.style.left = `${Math.max(0, Math.min(innerWidth - size, rect.right - size - 4))}px`;
    trigger.style.top = `${Math.max(0, Math.min(innerHeight - size, rect.top + (rect.height - size) / 2))}px`;
    panel.style.left = `${Math.max(4, Math.min(rect.left, innerWidth - Math.min(340, innerWidth * 0.96) - 4))}px`;
    const below = innerHeight - rect.bottom;
    panel.style.top = below < 180 && rect.top > below ? 'auto' : `${Math.max(0, rect.bottom + 4)}px`;
    panel.style.bottom = panel.style.top === 'auto' ? `${Math.max(0, innerHeight - rect.top + 4)}px` : 'auto';
    placeQrBadge();
  }

  function schedule() {
    if (!scheduled) {
      scheduled = true;
      requestAnimationFrame(() => {
        if (hasInputs || anchor || selection) {
          place();
        } else {
          scheduled = false;
          if (qrTarget) placeQrBadge();
        }
      });
    }
  }

  function positionPanelFor(field) {
    if (!ensureUi()) return false;
    if (!host.isConnected) document.documentElement?.append(host);
    const rect = field?.getBoundingClientRect?.();
    if (!rect || rect.bottom <= 0 || rect.right <= 0 || rect.top >= innerHeight || rect.left >= innerWidth) {
      return false;
    }
    panel.style.left = `${Math.max(4, Math.min(rect.left, innerWidth - Math.min(340, innerWidth * 0.96) - 4))}px`;
    const below = innerHeight - rect.bottom;
    panel.style.top = below < 180 && rect.top > below ? 'auto' : `${Math.max(0, rect.bottom + 4)}px`;
    panel.style.bottom = panel.style.top === 'auto' ? `${Math.max(0, innerHeight - rect.top + 4)}px` : 'auto';
    return true;
  }

  function begin(contextKey, { allowFallback = false } = {}) {
    close();
    const collection = forms(host);
    place(collection);
    let targetField = anchor;
    let targetPlan = plan(collection, targetField);
    let fallback = false;
    if ((!targetPlan || !trigger || trigger.hidden) && allowFallback) {
      const focused = focusedFallbackField();
      const focusedPlan = focused ? fallbackPlanFor(focused) : null;
      if (focused && focusedPlan && positionPanelFor(focused)) {
        targetField = focused;
        targetPlan = focusedPlan;
        fallback = true;
      }
    }
    if (!targetPlan || (!fallback && (!trigger || trigger.hidden))) return null;
    selection = {
      contextKey,
      marker: [...crypto.getRandomValues(new Uint8Array(16))]
        .map((n) => n.toString(16).padStart(2, '0'))
        .join(''),
      field: targetField,
      plan: targetPlan,
      owner: targetField.form,
      action: targetField.form?.action,
      href: location.href,
      intent: 'fill',
      fallback,
    };
    return collection;
  }

  async function operate(op, params = {}, initialCollection) {
    const current = selection;
    if (!current || !valid(current.marker, current.plan.fieldSet, initialCollection)) return { status: 'cancelled' };
    const allowTotpCopy = op === 'release' && current.plan.fieldSet === 'totp' && current.intent === 'fill' && params.intent === 'copyTotp';
    if (op === 'release' && params.intent !== current.intent && !allowTotpCopy) return { status: 'cancelled' };
    if (op === 'query' || op === 'retry') current.intent = params.intent ?? 'fill';
    const view = await send({
      action: 'field',
      op: op === 'retry' ? 'query' : op,
      marker: current.marker,
      fieldSet: current.plan.fieldSet,
      intent: allowTotpCopy ? 'copyTotp' : current.intent,
      pair: params.pair === true,
      resetHost: op === 'retry' && params.pair === true && params.resetHost === true,
      launch: op === 'retry' && params.launch === true,
      pairingId: params.pairingId,
      search: params.search,
      entryToken: params.entryToken,
      confirmationToken: params.confirmationToken,
    });
    if (current !== selection) return { status: 'cancelled' };
    if (view.status === 'confirmation' && view.intent === 'copyTotp') current.intent = 'copyTotp';
    if (view.status === 'filled') {
      const group = forms(host).find((form) => Object.values(form).includes(current.field));
      const next = current.plan.fieldSet !== 'totp' && group?.totp && !group.totp.value ? group.totp : null;
      const inline = Boolean(menu);
      close(false, false);
      if (next) anchor = next;
      if (inline) (next || current.field).focus({ preventScroll: true });
      schedule();
    }
    return { ...view, origin: location.origin, fieldSet: current.plan.fieldSet, appearance };
  }

  async function openMenu(pair = false, { allowFallback = false } = {}) {
    const collection = begin(undefined, { allowFallback });
    if (!collection) return;
    const current = selection;
    panel.hidden = false;
    if (trigger && !trigger.hidden) trigger.setAttribute('aria-expanded', 'true');
    menu = KeevaUI.mount(panel, {
      appearance,
      origin: location.origin,
      fieldSet: current.plan.fieldSet,
      query: (params) => operate('query', params),
      release: (params) => operate('release', params),
      unlock: () => operate('unlock'),
      retry: (params) => operate('retry', params),
      cancelPairing: (params) => operate('cancelPairing', params),
      close: () => close(true),
    });
    placeQrBadge();
    menu.show({ status: 'connecting' });
    const view = await operate('query', { pair }, collection);
    if (current === selection) menu?.show(view);
  }

  function apply(message) {
    if (!valid(message.marker, message.fieldSet) || selection.applied) return { valid: false };
    const expected = selection.plan.targets;
    const fields = message.fields;
    if (
      !fields ||
      Object.keys(fields).length !== Object.keys(expected).length ||
      !Object.keys(expected).every((role) => typeof fields[role] === 'string')
    )
      return { valid: false };
    selection.applied = true;
    fillInputs(Object.entries(expected).map(([role, input]) => [input, fields[role]]));
    return { valid: true };
  }

  function move(event) {
    if (!event.isTrusted || selection || event.target === host) return;
    const field = event.composedPath?.()[0] ?? event.target;
    if (event.type === 'pointerover') {
      if (field instanceof HTMLInputElement && (field !== anchor || cancelledTarget)) {
        hasInputs = true;
        hoverField = field;
        schedule();
      }
      return;
    }
    hoverField = null;
    if (field instanceof HTMLInputElement) {
      hasInputs = true;
      cancelledTarget = !plan(forms(host), field);
      if (!cancelledTarget) {
        anchor = field;
        void send({ action: 'focus' });
      } else if (fallbackPlanFor(field)) {
        void send({ action: 'focus' });
      }
      schedule();
    } else if (hasInputs || anchor) {
      cancelledTarget = false;
      schedule();
    }
  }

  function theme(value) {
    if (value === undefined && appearance !== undefined) return;
    appearance = value;
    if (surface) KeevaUI.applyAppearance(surface, value);
  }

  function handlePopupCommand(msg, respond) {
    const isOpen = msg.command === 'open' || msg.opening === true;
    if (!isOpen && (!selection || selection.contextKey !== msg.contextKey)) {
      respond({ status: 'cancelled' });
      return false;
    }
    if (msg.command === 'close') {
      close();
      respond({ status: 'cancelled' });
      return false;
    }
    const collection = isOpen ? begin(msg.contextKey, { allowFallback: true }) : undefined;
    if (isOpen && !collection) {
      respond({ status: 'unsupported' });
      return false;
    }
    operate(msg.command === 'open' ? 'query' : msg.command, msg, collection).then(respond, () =>
      respond({ status: 'offline' }),
    );
    return true;
  }

  function handleDocumentMessage(msg, respond) {
    if (msg.op === 'fillWebTotp') return respond(fillWebTotp(msg.code));
    if (msg.op === 'attest') {
      if (globalThis.__keevaAttestInstalled) return;
      void send({ action: 'identity' }).then(respond);
      return true;
    }
    if (msg.op === 'validate') return respond({ valid: valid(msg.marker, msg.fieldSet) });
    if (msg.op === 'apply') return respond(apply(msg));
    if (msg.op === 'shortcut') {
      void openMenu(false, { allowFallback: true });
      return respond({});
    }
    if (msg.op === 'describe') {
      if (isOpaqueOrigin()) return respond({ supported: false, hasTotp: false, focused: false });
      const groups = collectFormGroups(host);
      place(groups.map((group) => group.form));
      const fallback = focusedFallbackField();
      const active = activeElementDeep();
      return respond({
        supported: Boolean((trigger && !trigger.hidden) || fallback),
        hasTotp: webTotpFields(groups).length > 0,
        focused: document.hasFocus() && (active === anchor || (Boolean(fallback) && active === fallback)),
      });
    }
    if (msg.op === 'popup') return handlePopupCommand(msg, respond);
  }

  async function onQrBadgeClick(event) {
    if (!event.isTrusted || !qrDom || !qrTarget || isOpaqueOrigin()) return;
    if (qrState === 'idle') {
      const target = qrTarget;
      const sig = qrDom.elementSignature(target);
      if (savedQrSigs.get(target) === sig) {
        placeQrBadge();
        return;
      }
      const keyBytes = crypto.getRandomValues(new Uint8Array(12));
      const contextKey = `inline-${[...keyBytes].map((n) => n.toString(16).padStart(2, '0')).join('')}`;
      qrContextKey = contextKey;
      qrState = 'uploading';
      setQrBadgeLabel('正在保存…', { disabled: true, busy: true });
      const imageDataUrl = await qrDom.rasterizeToPng(target);
      if (qrContextKey !== contextKey || qrState !== 'uploading') return;
      if (!imageDataUrl) {
        resetQrState();
        showToast({ title: '无法读取此二维码图片', text: '请使用工具栏图标或快捷键识别', tone: 'warning' });
        return;
      }
      const view = await send({ action: 'webTotpElement', op: 'begin', contextKey, imageDataUrl });
      if (qrContextKey !== contextKey) return;
      applyQrStatus(view);
    } else if (qrState === 'locked' && qrContextKey) {
      const contextKey = qrContextKey;
      qrState = 'uploading';
      setQrBadgeLabel('正在保存…', { disabled: true, busy: true });
      const view = await send({ action: 'webTotpElement', op: 'unlock', contextKey });
      if (qrContextKey !== contextKey) return;
      applyQrStatus(view);
    }
  }

  document.addEventListener('pointerdown', (event) => {
    if (event.isTrusted && menu && event.target !== host) close();
  }, true);
  document.addEventListener('focusin', move, true);
  document.addEventListener('pointerover', move, true);
  document.addEventListener('load', (event) => {
    if (qrDom && event.target?.tagName?.toUpperCase?.() === 'IMG') {
      hasMedia = true;
      scheduleQrScan(120);
    }
  }, true);
  window.addEventListener('scroll', () => {
    if (hasInputs || anchor || selection || qrTarget) schedule();
    if (hasMedia || qrTarget) scheduleQrScan(350);
  }, true);
  window.addEventListener('resize', () => {
    if (hasInputs || anchor || selection || qrTarget) schedule();
    if (hasMedia || qrTarget) scheduleQrScan(350);
  });
  window.addEventListener('pagehide', () => {
    close();
    resetQrState();
  });
  document.addEventListener('visibilitychange', () => {
    if (document.hidden) close();
    if (hasInputs || anchor || selection || qrTarget) schedule();
    if (!document.hidden && (hasMedia || qrTarget)) scheduleQrScan(250);
  });
  new MutationObserver((records) => {
    const formRelevant = hasInputs || anchor || selection
      ? records.some((record) => isRelevantMutation(record, { host, anchor, selectionField: selection?.field }))
      : records.some((record) => record.type === 'childList' && isRelevantMutation(record, { host, anchor, selectionField: null }));
    if (formRelevant) {
      hasInputs = true;
      schedule();
    }
    if (qrDom) {
      const qrRelevant = hasMedia || qrTarget
        ? records.some((record) => qrDom.isRelevantQrMutation(record, { host, qrTarget }))
        : records.some((record) => record.type === 'childList' && qrDom.isRelevantQrMutation(record, { host, qrTarget: null }));
      if (qrRelevant) {
        hasMedia = true;
        scheduleQrScan(250);
      }
    }
  }).observe(document.documentElement, {
    childList: true,
    subtree: true,
    attributes: true,
    attributeFilter: [...RELEVANT_ATTRS, 'src', 'srcset', 'width', 'height', 'viewBox'],
  });
  chrome.runtime.onMessage.addListener((msg, sender, respond) => {
    if (sender.id !== chrome.runtime.id || sender.tab) return;
    if (msg.action === 'toast') return showToast(msg);
    if (msg.action === 'appearanceChanged') return theme(msg.appearance);
    if (msg.action === 'pairingEnded') return menu?.pairingEnded(msg);
    if (msg.action === 'webTotpStatus') return applyQrStatus(msg.view);
    if (msg.action === 'invalidate') {
      close();
      if (!msg.preserveRequestId) resetQrState();
      return;
    }
    if (msg.action === 'document') return handleDocumentMessage(msg, respond);
  });
  if (hasInputs) place();
  if (hasMedia) scheduleQrScan(250);
})();
