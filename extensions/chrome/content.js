(() => {
  'use strict';
  const { initialField, samePlan } = KeeluneForms;
  const {
    isOpaqueOrigin,
    collectFormGroups,
    forms,
    plan,
    webTotpFields,
    isRelevantMutation,
    RELEVANT_ATTRS,
  } = KeeluneContentDom;
  const send = (message) => chrome.runtime.sendMessage(message).catch(() => ({ status: 'offline' }));
  const host = document.createElement('div');
  host.style.cssText =
    'all:initial!important;display:block!important;position:fixed!important;inset:0!important;pointer-events:none!important;z-index:2147483647!important';
  const root = host.attachShadow({ mode: 'closed' });
  const sheet = document.createElement('style');
  sheet.textContent = KeeluneAssets.css;
  const surface = document.createElement('div');
  const trigger = document.createElement('button');
  trigger.type = 'button';
  trigger.className = 'kl-trigger';
  trigger.setAttribute('aria-label', '选择 Keelune 账号');
  trigger.setAttribute('aria-haspopup', 'dialog');
  trigger.setAttribute('aria-expanded', 'false');
  trigger.style.cssText =
    'position:fixed;pointer-events:auto;box-sizing:border-box;padding:0;margin:0;width:26px;height:26px';
  const mark = document.createElement('img');
  mark.src = KeeluneAssets.brandUrl;
  mark.alt = '';
  mark.width = mark.height = 20;
  trigger.append(mark);
  const panel = document.createElement('div');
  panel.style.cssText =
    'position:fixed;pointer-events:auto;width:min(340px, 96vw);max-height:70vh;overflow:auto';
  const toast = document.createElement('div');
  toast.className = 'kl-toast';
  toast.hidden = true;
  toast.setAttribute('role', 'status');
  surface.append(trigger, panel, toast);
  root.append(sheet, surface);
  let anchor, selection, menu, scheduled, appearance, cancelledTarget, hoverField, toastTimer;

  function showToast(message) {
    clearTimeout(toastTimer);
    if (!host.isConnected) document.documentElement.append(host);
    toast.textContent = [message.title, message.text].filter(Boolean).join(' ');
    toast.dataset.tone = ['info', 'success', 'warning', 'error'].includes(message.tone) ? message.tone : 'info';
    toast.hidden = false;
    toastTimer = setTimeout(() => { toast.hidden = true; toast.textContent = ''; }, 3600);
  }

  function fillWebTotp(code) {
    if (isOpaqueOrigin() || typeof code !== 'string' || !/^\d{6,8}$/.test(code)) return { filled: false };
    const fields = webTotpFields();
    const target = fields.includes(document.activeElement)
      ? document.activeElement
      : fields.length === 1 ? fields[0] : null;
    if (!target) return { filled: false };
    Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, 'value').set.call(target, code);
    target.dispatchEvent(new Event('input', { bubbles: true, composed: true }));
    target.dispatchEvent(new Event('change', { bubbles: true }));
    return { filled: true };
  }

  function valid(marker, fieldSet, collection = forms()) {
    return (
      selection?.marker === marker &&
      selection.plan.fieldSet === fieldSet &&
      selection.href === location.href &&
      selection.field.form === selection.owner &&
      selection.owner?.action === selection.action &&
      !document.hidden &&
      samePlan(selection.plan, plan(collection, selection.field))
    );
  }

  function close(restore = false, notifyWorker = true) {
    const old = selection;
    selection = null;
    menu?.destroy();
    menu = null;
    panel.hidden = true;
    trigger.setAttribute('aria-expanded', 'false');
    if (old) {
      if (notifyWorker) void send({ action: 'field', op: 'close', marker: old.marker });
      if (restore && old.field.isConnected) old.field.focus({ preventScroll: true });
    }
  }

  function place(collection = forms()) {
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
    trigger.hidden = !visible;
    if (!visible) {
      if (menu) close();
      return;
    }
    if (!host.isConnected) document.documentElement.append(host);
    const size = Math.max(24, Math.min(30, Math.round(rect.height - 4)));
    trigger.style.width = trigger.style.height = `${size}px`;
    trigger.style.left = `${Math.max(0, Math.min(innerWidth - size, rect.right - size - 4))}px`;
    trigger.style.top = `${Math.max(0, Math.min(innerHeight - size, rect.top + (rect.height - size) / 2))}px`;
    panel.style.left = `${Math.max(4, Math.min(rect.left, innerWidth - Math.min(340, innerWidth * 0.96) - 4))}px`;
    const below = innerHeight - rect.bottom;
    panel.style.top = below < 180 && rect.top > below ? 'auto' : `${Math.max(0, rect.bottom + 4)}px`;
    panel.style.bottom = panel.style.top === 'auto' ? `${Math.max(0, innerHeight - rect.top + 4)}px` : 'auto';
  }

  function schedule() {
    if (!scheduled) {
      scheduled = true;
      requestAnimationFrame(() => place());
    }
  }

  function begin(contextKey) {
    close();
    const collection = forms();
    place(collection);
    const targetPlan = plan(collection, anchor);
    if (!targetPlan || trigger.hidden) return null;
    selection = {
      contextKey,
      marker: [...crypto.getRandomValues(new Uint8Array(16))]
        .map((n) => n.toString(16).padStart(2, '0'))
        .join(''),
      field: anchor,
      plan: targetPlan,
      owner: anchor.form,
      action: anchor.form?.action,
      href: location.href,
      intent: 'fill',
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
      pairingId: params.pairingId,
      search: params.search,
      entryToken: params.entryToken,
      confirmationToken: params.confirmationToken,
    });
    if (current !== selection) return { status: 'cancelled' };
    if (view.status === 'confirmation' && view.intent === 'copyTotp') current.intent = 'copyTotp';
    if (view.status === 'filled') {
      const group = forms().find((form) => Object.values(form).includes(current.field));
      const next = current.plan.fieldSet !== 'totp' && group?.totp && !group.totp.value ? group.totp : null;
      const inline = Boolean(menu);
      close(false, false);
      if (next) anchor = next;
      if (inline) (next || current.field).focus({ preventScroll: true });
      schedule();
    }
    return { ...view, origin: location.origin, fieldSet: current.plan.fieldSet, appearance };
  }

  async function openMenu(pair = false) {
    const collection = begin();
    if (!collection) return;
    const current = selection;
    panel.hidden = false;
    trigger.setAttribute('aria-expanded', 'true');
    menu = KeeluneUI.mount(panel, {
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
    const setValue = Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, 'value').set;
    // Assign before dispatch. Page handlers may synchronously replace the entire form.
    for (const [role, input] of Object.entries(expected)) setValue.call(input, fields[role]);
    for (const input of Object.values(expected)) {
      input.dispatchEvent(new Event('input', { bubbles: true, composed: true }));
      input.dispatchEvent(new Event('change', { bubbles: true }));
    }
    return { valid: true };
  }

  function move(event) {
    if (!event.isTrusted || selection || event.target === host) return;
    const field = event.target;
    if (event.type === 'pointerover') {
      if (field instanceof HTMLInputElement && (field !== anchor || cancelledTarget)) {
        hoverField = field;
        schedule();
      }
      return;
    }
    hoverField = null;
    if (field instanceof HTMLInputElement) {
      cancelledTarget = !plan(forms(), field);
      if (!cancelledTarget) {
        anchor = field;
        void send({ action: 'focus' });
      }
      schedule();
    } else {
      cancelledTarget = false;
      schedule();
    }
  }

  function theme(value) {
    appearance = value;
    KeeluneUI.applyAppearance(surface, value);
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
    const collection = isOpen ? begin(msg.contextKey) : undefined;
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
      void send({ action: 'identity' }).then(respond);
      return true;
    }
    if (msg.op === 'validate') return respond({ valid: valid(msg.marker, msg.fieldSet) });
    if (msg.op === 'apply') return respond(apply(msg));
    if (msg.op === 'shortcut') {
      void openMenu();
      return respond({});
    }
    if (msg.op === 'describe') {
      if (isOpaqueOrigin()) return respond({ supported: false, hasTotp: false, focused: false });
      const groups = collectFormGroups();
      place(groups.map((group) => group.form));
      return respond({
        supported: !trigger.hidden,
        hasTotp: webTotpFields(groups).length > 0,
        focused: document.hasFocus() && document.activeElement === anchor,
      });
    }
    if (msg.op === 'popup') return handlePopupCommand(msg, respond);
  }

  trigger.addEventListener('click', (event) => {
    if (event.isTrusted) menu ? close(true) : void openMenu(true);
  });
  document.addEventListener('pointerdown', (event) => {
    if (event.isTrusted && menu && event.target !== host) close();
  }, true);
  document.addEventListener('focusin', move, true);
  document.addEventListener('pointerover', move, true);
  root.addEventListener('keydown', (event) => {
    if (event.isTrusted && event.key === 'Escape' && menu) {
      event.preventDefault();
      event.stopPropagation();
      close(true);
    }
  });
  window.addEventListener('scroll', schedule, true);
  window.addEventListener('resize', schedule);
  window.addEventListener('pagehide', () => close());
  document.addEventListener('visibilitychange', () => {
    if (document.hidden) close();
    schedule();
  });
  new MutationObserver((records) => {
    if (records.some((record) => isRelevantMutation(record, { host, anchor, selectionField: selection?.field }))) {
      schedule();
    }
  }).observe(document.documentElement, {
    childList: true,
    subtree: true,
    attributes: true,
    attributeFilter: RELEVANT_ATTRS,
  });
  chrome.runtime.onMessage.addListener((msg, sender, respond) => {
    if (sender.id !== chrome.runtime.id || sender.tab) return;
    if (msg.action === 'toast') return showToast(msg);
    if (msg.action === 'appearanceChanged') return theme(msg.appearance);
    if (msg.action === 'pairingEnded') return menu?.pairingEnded(msg);
    if (msg.action === 'invalidate') return close();
    if (msg.action === 'document') return handleDocumentMessage(msg, respond);
  });
  theme({});
  void send({ action: 'appearance' }).then((view) => theme(view?.appearance));
  place();
})();
