(() => {
  'use strict';
  const { inspectForm, initialField, planFor, samePlan } = KeeluneForms;
  const send = (message) => chrome.runtime.sendMessage(message).catch(() => ({ status: 'offline' }));
  const host = document.createElement('div');
  host.style.cssText =
    'all:initial!important;display:block!important;position:fixed!important;inset:0!important;pointer-events:none!important;z-index:2147483647!important';
  const root = host.attachShadow({ mode: 'closed' });
  const sheet = document.createElement('link');
  sheet.rel = 'stylesheet';
  sheet.href = chrome.runtime.getURL('ui.css');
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
  mark.src = chrome.runtime.getURL('brand.png');
  mark.alt = '';
  mark.width = mark.height = 24;
  trigger.append(mark);
  const panel = document.createElement('div');
  panel.style.cssText =
    'position:fixed;pointer-events:auto;width:min(340px, 96vw);max-height:70vh;overflow:auto';
  surface.append(trigger, panel);
  root.append(sheet, surface);
  let anchor, selection, menu, scheduled, appearance, cancelledTarget;

  function contextText(owner) {
    const controls = (owner || document).querySelectorAll(
      'button[type="submit"],button:not([type]),input[type="submit"],legend,h1,h2,[role="heading"]',
    );
    const labels = Array.from(controls, (node) => (node.tagName === 'INPUT' ? node.value : node.textContent));
    if (owner) labels.push(owner.id, owner.name, owner.action, owner.getAttribute('aria-label'));
    return [location.pathname, ...labels].join(' ');
  }

  function forms() {
    const groups = new Map();
    for (const field of document.querySelectorAll('input')) {
      const owner = field.form || field.closest('[role="form"],dialog,fieldset,section,main') || null;
      if (!groups.has(owner)) groups.set(owner, []);
      groups.get(owner).push(field);
    }
    return [...groups].map(([owner, fields]) => inspectForm(fields, contextText(owner)));
  }

  function webTotpFields() {
    if (document.hidden) return [];
    return [...document.querySelectorAll('input')].filter((field) => {
      const owner = field.form || field.closest('[role="form"],dialog,fieldset,section,main') || null;
      if (!field.isConnected || inspectForm([field], contextText(owner)).totp !== field) return false;
      const rect = field.getBoundingClientRect();
      return rect.bottom > 0 && rect.right > 0 && rect.top < innerHeight && rect.left < innerWidth;
    });
  }

  function fillWebTotp(code) {
    if (typeof code !== 'string' || !/^\d{6,8}$/.test(code)) return { filled: false };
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

  function plan(collection, field) {
    for (const form of collection) {
      const result = planFor(form, field);
      if (result) return result;
    }
    return null;
  }

  function valid(marker, fieldSet) {
    return (
      selection?.marker === marker &&
      selection.plan.fieldSet === fieldSet &&
      selection.href === location.href &&
      selection.field.form === selection.owner &&
      selection.owner?.action === selection.action &&
      !document.hidden &&
      samePlan(selection.plan, plan(forms(), selection.field))
    );
  }

  function close(restore = false) {
    const old = selection;
    selection = null;
    menu?.destroy();
    menu = null;
    panel.hidden = true;
    trigger.setAttribute('aria-expanded', 'false');
    if (old) {
      void send({ action: 'field', op: 'close', marker: old.marker });
      if (restore && old.field.isConnected) old.field.focus({ preventScroll: true });
    }
  }

  function place() {
    scheduled = false;
    const collection = forms();
    if (selection && !valid(selection.marker, selection.plan.fieldSet)) close();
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
    trigger.style.left = `${Math.max(0, Math.min(innerWidth - 26, rect.right - 30))}px`;
    trigger.style.top = `${Math.max(0, Math.min(innerHeight - 26, rect.top + (rect.height - 26) / 2))}px`;
    panel.style.left = `${Math.max(4, Math.min(rect.left, innerWidth - Math.min(340, innerWidth * 0.96) - 4))}px`;
    const below = innerHeight - rect.bottom;
    panel.style.top = below < 180 && rect.top > below ? 'auto' : `${Math.max(0, rect.bottom + 4)}px`;
    panel.style.bottom = panel.style.top === 'auto' ? `${Math.max(0, innerHeight - rect.top + 4)}px` : 'auto';
  }
  function schedule() {
    if (!scheduled) {
      scheduled = true;
      requestAnimationFrame(place);
    }
  }

  function begin(contextKey) {
    close();
    place();
    const targetPlan = plan(forms(), anchor);
    if (!targetPlan || trigger.hidden) return false;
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
    return true;
  }

  async function operate(op, params = {}) {
    const current = selection;
    if (!current || !valid(current.marker, current.plan.fieldSet)) return { status: 'cancelled' };
    if (op === 'release' && params.intent !== current.intent) return { status: 'cancelled' };
    if (op === 'query' || op === 'retry') current.intent = params.intent ?? 'fill';
    const view = await send({
      action: 'field',
      op: op === 'retry' ? 'query' : op,
      marker: current.marker,
      fieldSet: current.plan.fieldSet,
      intent: current.intent,
      pair: params.pair === true,
      pairingId: params.pairingId,
      search: params.search,
      entryToken: params.entryToken,
      confirmationToken: params.confirmationToken,
    });
    if (current !== selection) return { status: 'cancelled' };
    if (view.status === 'filled') {
      const group = forms().find((form) => Object.values(form).includes(current.field));
      const next = current.plan.fieldSet !== 'totp' && group?.totp && !group.totp.value ? group.totp : null;
      const inline = Boolean(menu);
      close();
      if (next) anchor = next;
      if (inline) (next || current.field).focus({ preventScroll: true });
      schedule();
    }
    return { ...view, origin: location.origin, fieldSet: current.plan.fieldSet, appearance };
  }

  async function openMenu(pair = false) {
    if (!begin()) return;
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
    const view = await operate('query', { pair });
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

  trigger.addEventListener('click', (event) => {
    if (event.isTrusted) menu ? close(true) : void openMenu(true);
  });
  document.addEventListener(
    'pointerdown',
    (event) => {
      if (event.isTrusted && menu && event.target !== host) close();
    },
    true,
  );
  function move(event) {
    if (!event.isTrusted || selection || event.target === host) return;
    const field = event.target;
    if (field instanceof HTMLInputElement) {
      cancelledTarget = !plan(forms(), field);
      if (!cancelledTarget) {
        anchor = field;
        if (event.type === 'focusin') void send({ action: 'focus' });
      }
      schedule();
    } else if (event.type === 'focusin') {
      cancelledTarget = false;
      schedule();
    }
  }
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
  new MutationObserver(schedule).observe(document.documentElement, {
    childList: true,
    subtree: true,
    attributes: true,
    attributeFilter: [
      'type',
      'autocomplete',
      'name',
      'id',
      'action',
      'form',
      'hidden',
      'inert',
      'aria-hidden',
      'disabled',
      'readonly',
      'style',
      'class',
    ],
  });
  function theme(value) {
    appearance = value;
    KeeluneUI.applyAppearance(surface, value);
  }
  chrome.runtime.onMessage.addListener((msg, sender, respond) => {
    if (sender.id !== chrome.runtime.id || sender.tab) return;
    if (msg.action === 'appearanceChanged') {
      theme(msg.appearance);
      return;
    }
    if (msg.action === 'pairingEnded') {
      menu?.pairingEnded(msg);
      return;
    }
    if (msg.action === 'invalidate') {
      close();
      return;
    }
    if (msg.action !== 'document') return;
    if (msg.op === 'fillWebTotp') {
      respond(fillWebTotp(msg.code));
      return;
    }
    if (msg.op === 'attest') {
      void send({ action: 'identity' }).then(respond);
      return true;
    }
    if (msg.op === 'validate') {
      respond({ valid: valid(msg.marker, msg.fieldSet) });
      return;
    }
    if (msg.op === 'apply') {
      respond(apply(msg));
      return;
    }
    if (msg.op === 'describe') {
      place();
      respond({
        supported: !trigger.hidden,
        hasTotp: webTotpFields().length > 0,
        focused: document.hasFocus() && document.activeElement === anchor,
      });
      return;
    }
    if (msg.op === 'shortcut') {
      void openMenu();
      respond({});
      return;
    }
    if (msg.op === 'popup') {
      if (msg.command !== 'open' && (!selection || selection.contextKey !== msg.contextKey)) {
        respond({ status: 'cancelled' });
        return;
      }
      if (msg.command === 'close') {
        close();
        respond({ status: 'cancelled' });
        return;
      }
      if (msg.command === 'open' && !begin(msg.contextKey)) {
        respond({ status: 'unsupported' });
        return;
      }
      operate(msg.command === 'open' ? 'query' : msg.command, msg).then(respond, () =>
        respond({ status: 'offline' }),
      );
      return true;
    }
  });
  theme({});
  void send({ action: 'appearance' }).then((view) => theme(view?.appearance));
  place();
})();
