// Shared by the action popup and the content script's closed shadow root.
(() => {
  'use strict';
  const defaultAppearance = {
    colorStyle: ['ocean', 'violet', 'emerald', 'terracotta', 'amber', 'berry'],
    appearanceMode: ['system', 'light', 'dark'],
    iconPack: ['mingcute', 'solar', 'phosphor', 'hugeicons'],
    surfaceMaterial: ['liquid', 'standard'],
  };

  function applyAppearance(element, appearance = {}) {
    const pick = (key) => {
      const assetChoices = globalThis.KeeluneAssets?.appearance?.[key];
      const choices = Array.isArray(assetChoices) && assetChoices.length ? assetChoices : defaultAppearance[key];
      return choices.includes(appearance?.[key]) ? appearance[key] : choices[0];
    };
    element.dataset.klColor = pick('colorStyle');
    element.dataset.klTheme = pick('appearanceMode');
    element.dataset.klIcons = pick('iconPack');
    element.dataset.klMaterial = pick('surfaceMaterial');
  }

  function disableButtons(node) {
    if (!node) return;
    if ((node.tagName || node.tag || '').toLowerCase() === 'button') node.setAttribute('aria-disabled', 'true');
    for (const child of node.children || []) disableButtons(child);
  }

  class MenuController {
    constructor(container, options) {
      this.views = globalThis.KeeluneUIViews;
      this.doc = container.ownerDocument;
      this.options = options;
      this.priorFocus = container.getRootNode().activeElement;
      this.origin = options.origin;
      this.fieldSet = options.fieldSet;
      this.version = 0;
      this.scene = 0;
      this.disposed = false;
      this.busy = false;
      this.intent = 'fill';
      this.search = '';
      this.editing = false;
      this.relayCard = true;
      this.webTotpRow = null;
      this.pageCanWebTotp = true;
      this.selectedEntry = null;
      this.dom = this.views.buildPanelShell(this.doc, container, options, {
        applyAppearance,
        onClose: () => { if (!this.disposed) this.closeMenu(); },
        onSearch: (event) => this.changeSearch(event),
        onClearSearch: () => {
          this.dom.input.value = '';
          this.changeSearch({ isTrusted: true });
          this.views.focusElement(this.dom.input);
        },
        isDisposed: () => this.disposed,
      });
    }

    button(label, action, className = 'kl-action') {
      const el = this.doc.createElement('button');
      el.className = className;
      if (typeof label === 'string') el.textContent = label;
      const active = this.scene;
      el.type = 'button';
      el.addEventListener('click', (event) => {
        if (event.isTrusted && !this.disposed && !this.busy && active === this.scene) action();
      });
      return el;
    }

    canWebTotp() {
      return this.options.surface === 'popup' && Boolean(this.options.webTotp);
    }

    webTotpAction() {
      this.webTotpRow?.remove();
      this.webTotpRow = null;
      if (!this.canWebTotp() || !this.pageCanWebTotp || !['unsupported', 'ready', 'cancelled'].includes(this.displayedStatus)) return;
      const primary = this.displayedStatus === 'unsupported';
      const className = primary ? 'kl-primary' : this.displayedStatus === 'ready' ? 'kl-action kl-qr-footer' : 'kl-action';
      const trigger = this.button('识别当前页二维码', () => this.request('webTotp'), className);
      this.webTotpRow = this.views.appendActions(this.doc, this.dom.body, trigger);
      if (this.displayedStatus === 'ready') this.webTotpRow.className += ' kl-footer-divider';
    }

    clearBody() {
      this.dom.body.replaceChildren();
      this.webTotpRow = null;
    }

    showWaiting(op, params) {
      disableButtons(this.dom.body);
      const text = this.views.resolveWaitingText(op, this.displayedStatus, params);
      this.views.appendWaiting(this.doc, this.dom.body, text, this.webTotpRow);
    }

    changeSearch(event) {
      if (!event.isTrusted || this.disposed || this.displayedStatus !== 'ready' || (this.busy && !this.editing)) return;
      this.search = this.dom.input.value;
      this.relayCard = false;
      this.editing = true;
      this.version++;
      this.scene++;
      clearTimeout(this.timer);
      this.dom.results.replaceChildren();
      this.views.updateClearSearch(this.dom);
      if (event.isComposing) return;
      if (this.search) this.views.appendWaiting(this.doc, this.dom.results, '正在搜索…');
      if (this.search) this.timer = setTimeout(() => this.query(this.intent), 250);
      else this.query(this.intent);
    }

    query(nextIntent) {
      this.intent = nextIntent;
      return this.request('query', this.search ? { intent: this.intent, search: this.search } : { intent: this.intent });
    }

    async request(op, params) {
      if (op === 'retry') {
        this.intent = 'fill';
        this.search = '';
        this.relayCard = true;
      }
      if (op === 'webTotp') this.render({ status: 'webTotpUploading' });
      else if (op === 'unlockWebTotp') this.render({ status: 'webTotpUnlocking' });
      const pending = ++this.version;
      this.busy = op !== 'webTotp' && op !== 'unlockWebTotp';
      this.dom.panel.setAttribute('aria-busy', 'true');
      if (op === 'unlock' || op === 'retry') this.showWaiting(op, params);
      let next;
      try { next = await this.options[op](params); }
      catch { next = { status: 'offline' }; }
      if (pending === this.version && !this.disposed) {
        if (op === 'cancelPairing' && next?.status === 'offline') next = { ...next, pairingId: params.pairingId };
        this.render(next);
      }
    }

    closeMenu() {
      if (this.priorFocus?.isConnected) this.views.focusElement(this.priorFocus);
      this.options.close();
    }

    show(view) {
      this.selectedEntry = null;
      this.intent = 'fill';
      this.search = '';
      this.editing = false;
      this.relayCard = true;
      this.render(view);
    }

    pairingEnded(result) {
      this.lastPairingResult = result;
      if (this.pendingPairingId === result.pairingId) this.show(result);
    }

    destroy() {
      this.selectedEntry = null;
      this.disposed = true;
      this.version++;
      clearTimeout(this.timer);
      this.dom.input.value = '';
      this.dom.results.replaceChildren();
      this.clearBody();
      this.dom.panel.remove();
    }

    showCard(entry, view) {
      this.scene++;
      this.displayedStatus = 'card';
      this.relayCard = false;
      this.clearBody();
      this.selectedEntry = entry;
      this.dom.heading.textContent = this.views.resolveHeading('card', this.intent, this.fieldSet);
      const fill = this.views.renderCardView(this, entry, view);
      this.views.focusElement(fill);
    }

    renderBody(view, keepSearch) {
      if (view?.status === 'ready') {
        return this.views.renderReadyView(this, view, {
          fieldSet: this.fieldSet, intent: this.intent, search: this.search, keepSearch, relayCard: this.relayCard,
        });
      }
      if (view?.status === 'confirmation') return this.views.renderConfirmationView(this, view);
      const webTotpSpec = view ? this.views.resolveWebTotpSpec(view, this.canWebTotp()) : null;
      return webTotpSpec
        ? this.views.renderWebTotpView(this, webTotpSpec)
        : this.views.renderStatusView(this, view, this.pendingPairingId);
    }

    render(rawView) {
      if (this.disposed) return;
      this.pendingPairingId = rawView?.status === 'pairing' ? rawView.pairingId : undefined;
      let view = rawView;
      if (this.pendingPairingId && this.lastPairingResult?.pairingId === this.pendingPairingId) {
        view = { ...rawView, status: this.lastPairingResult.status };
        this.pendingPairingId = undefined;
      }
      this.version++;
      this.scene++;
      this.busy = false;
      this.dom.panel.setAttribute('aria-busy', 'false');
      clearTimeout(this.timer);
      const keepSearch = this.editing && this.displayedStatus === 'ready' && view?.status === 'ready';
      this.editing = false;
      this.displayedStatus = view?.status;
      if (!keepSearch) this.clearBody();
      if (view?.status !== 'ready') {
        this.dom.results.replaceChildren();
        this.dom.input.value = '';
        this.search = '';
      }
      if (view?.appearance) applyAppearance(this.dom.theme, view.appearance);
      if (view?.canWebTotp !== undefined) this.pageCanWebTotp = view.canWebTotp === true;
      if (view?.status === 'confirmation') this.intent = view.intent;
      if (view?.origin !== undefined) this.origin = view.origin;
      if (view?.fieldSet !== undefined) this.fieldSet = view.fieldSet;
      this.dom.heading.textContent = this.views.resolveHeading(view?.status, this.intent, this.fieldSet);
      this.dom.source.textContent = this.origin || '';
      const first = this.renderBody(view, keepSearch);
      if (first === null) return;
      this.webTotpAction();
      if (!keepSearch) this.views.focusElement(first);
    }
  }

  function mount(container, options) {
    const controller = new MenuController(container, options);
    return {
      show: (view) => controller.show(view),
      destroy: () => controller.destroy(),
      pairingEnded: (result) => controller.pairingEnded(result),
    };
  }
  globalThis.KeeluneUI = Object.freeze({ mount, applyAppearance });
})();
