(() => {
  'use strict';
  const { inspectForm, planFor } = KeevaForms;
  const OWNER_SEL = 'input,form,[role="form"],dialog,fieldset,section,main';
  const CONTEXT_SEL = 'button,legend,h1,h2,[role="heading"]';
  const RELEVANT_SEL = `${OWNER_SEL},${CONTEXT_SEL}`;
  const FIELD_ATTRS = new Set(['type', 'autocomplete', 'name', 'id', 'placeholder', 'aria-label', 'inputmode', 'pattern', 'maxlength', 'action', 'form', 'disabled', 'readonly']);
  const VIS_ATTRS = new Set(['hidden', 'inert', 'aria-hidden', 'style', 'class']);
  const RELEVANT_ATTRS = [...FIELD_ATTRS, ...VIS_ATTRS];
  const LOGIN_LABEL = /sign[\s_-]*in|log[\s_-]*in|登录|登入/i;
  const SECONDARY_AUTH_LINK =
    /sign[\s_-]*up|register|create[\s_-]*(an?[\s_-]*)?account|forgot[\s_-]*(?:your[\s_-]*)?password|立即注册|免费注册|注册账号|注册|忘记密码|找回密码/i;
  const HARD_NON_LOGIN_PATH =
    /sign[\s_-]*up|register|registration|create[\s_-]*(an?[\s_-]*)?account|(?:change|reset|forgot|recover|update)[\s_-]*(?:your[\s_-]*)?password|subscribe|newsletter|checkout|shipping|contact[\s_-]*us/i;
  const MAX_SHADOW_DEPTH = 6;
  const isOpaqueOrigin = () => globalThis.location?.origin === 'null' || globalThis.origin === 'null';

  function isHtmlDocument(doc = document) {
    const root = doc?.documentElement;
    if (!root) return false;
    if (typeof globalThis.HTMLElement === 'function' && !(root instanceof globalThis.HTMLElement)) return false;
    if (root.namespaceURI !== undefined && root.namespaceURI !== 'http://www.w3.org/1999/xhtml') return false;
    return true;
  }

  function queryInputsDeep(host) {
    const collected = Array.from(document.querySelectorAll('input') || []);
    if (typeof document.createTreeWalker !== 'function' || !globalThis.NodeFilter?.SHOW_ELEMENT) {
      return collected;
    }
    const seen = new Set(collected);
    const visitRoot = (root, depth) => {
      if (!root || depth > MAX_SHADOW_DEPTH) return;
      const walker = document.createTreeWalker(root, globalThis.NodeFilter.SHOW_ELEMENT);
      let node = walker.nextNode();
      while (node) {
        if (node !== host && node.shadowRoot) {
          for (const input of node.shadowRoot.querySelectorAll?.('input') || []) {
            if (!seen.has(input)) {
              seen.add(input);
              collected.push(input);
            }
          }
          visitRoot(node.shadowRoot, depth + 1);
        }
        node = walker.nextNode();
      }
    };
    visitRoot(document.documentElement, 0);
    return collected;
  }

  function activeElementDeep() {
    let active = document.activeElement;
    let depth = 0;
    while (active?.shadowRoot?.activeElement && depth < MAX_SHADOW_DEPTH) {
      active = active.shadowRoot.activeElement;
      depth++;
    }
    return active || null;
  }

  function contextText(owner) {
    const path = location.pathname || '';
    if (!owner) return path;
    const controls = owner.querySelectorAll?.(
      'button[type="submit"],button:not([type]),input[type="submit"],legend,h1,h2,[role="heading"]',
    ) || [];
    const controlLabels = Array.from(controls, (node) =>
      String(node.tagName === 'INPUT' ? node.value || '' : node.textContent || '').trim(),
    ).filter(Boolean);
    const ownerMeta = [owner.id, owner.name, owner.action, owner.getAttribute?.('aria-label')]
      .filter(Boolean)
      .map(String);
    const hasExplicitLoginControl =
      !HARD_NON_LOGIN_PATH.test(path) &&
      (controlLabels.some((label) => LOGIN_LABEL.test(label) && !SECONDARY_AUTH_LINK.test(label)) ||
        ownerMeta.some((label) => LOGIN_LABEL.test(label)));
    const filteredLabels = hasExplicitLoginControl
      ? controlLabels.filter((label) => !(SECONDARY_AUTH_LINK.test(label) && !LOGIN_LABEL.test(label)))
      : controlLabels;
    return [path, ...filteredLabels, ...ownerMeta].join(' ');
  }

  function collectFormGroups(host) {
    const groups = new Map();
    for (const field of queryInputsDeep(host)) {
      const owner = field.form || field.closest?.('[role="form"],dialog,fieldset,section,main') || null;
      if (!groups.has(owner)) groups.set(owner, []);
      groups.get(owner).push(field);
    }
    return [...groups].map(([owner, fields]) => {
      const description = contextText(owner);
      return { fields, description, form: inspectForm(fields, description) };
    });
  }

  function forms(host) {
    return collectFormGroups(host).map((group) => group.form);
  }

  function plan(collection, field) {
    for (const form of collection) {
      const result = planFor(form, field);
      if (result) return result;
    }
    return null;
  }

  function webTotpFields(groups = collectFormGroups()) {
    if (document.hidden || isOpaqueOrigin()) return [];
    const matches = [];
    for (const group of groups) {
      for (const field of group.fields) {
        const tokens = (field.autocomplete || '').toLowerCase().split(/\s+/);
        if (!field.isConnected || !tokens.includes('one-time-code') || inspectForm([field], group.description).totp !== field) continue;
        const rect = field.getBoundingClientRect();
        if (rect.bottom > 0 && rect.right > 0 && rect.top < innerHeight && rect.left < innerWidth) {
          matches.push(field);
        }
      }
    }
    return matches;
  }

  function isRelevantNode(node, host) {
    if (!node || node === host || (node.nodeType !== undefined && node.nodeType !== 1)) return false;
    return Boolean(node.tagName === 'INPUT' || node.matches?.(RELEVANT_SEL) || node.querySelector?.(RELEVANT_SEL) || node.shadowRoot);
  }

  function isRelevantMutation(record, { host, anchor, selectionField }) {
    const target = record.target;
    if (!target || target === host) return false;
    if (record.type === 'attributes') {
      if (FIELD_ATTRS.has(record.attributeName)) {
        return Boolean(target.tagName === 'INPUT' || target.tagName === 'FORM' || target.matches?.(RELEVANT_SEL));
      }
      if (!VIS_ATTRS.has(record.attributeName)) return false;
      return Boolean(
        target.tagName === 'INPUT' ||
          target === anchor ||
          target === selectionField ||
          target.contains?.(anchor) ||
          target.contains?.(selectionField) ||
          target.querySelector?.('input'),
      );
    }
    if (record.type !== 'childList') return false;
    if ((selectionField && !selectionField.isConnected) || (anchor && !anchor.isConnected)) return true;
    if (target.matches?.(CONTEXT_SEL) || target.closest?.(CONTEXT_SEL)) return true;
    return [...(record.addedNodes || []), ...(record.removedNodes || [])].some((node) => isRelevantNode(node, host));
  }

  globalThis.KeevaContentDom = Object.freeze({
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
  });
})();
