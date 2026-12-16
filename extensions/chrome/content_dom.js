(() => {
  'use strict';
  const { inspectForm, planFor } = KeevaForms;
  const OWNER_SEL = 'input,form,[role="form"],dialog,fieldset,section,main';
  const CONTEXT_SEL = 'button,legend,h1,h2,[role="heading"]';
  const RELEVANT_SEL = `${OWNER_SEL},${CONTEXT_SEL}`;
  const FIELD_ATTRS = new Set(['type', 'autocomplete', 'name', 'id', 'action', 'form', 'disabled', 'readonly']);
  const VIS_ATTRS = new Set(['hidden', 'inert', 'aria-hidden', 'style', 'class']);
  const RELEVANT_ATTRS = [...FIELD_ATTRS, ...VIS_ATTRS];
  const isOpaqueOrigin = () => globalThis.location?.origin === 'null' || globalThis.origin === 'null';

  function isHtmlDocument(doc = document) {
    const root = doc?.documentElement;
    if (!root) return false;
    if (typeof globalThis.HTMLElement === 'function' && !(root instanceof globalThis.HTMLElement)) return false;
    if (root.namespaceURI !== undefined && root.namespaceURI !== 'http://www.w3.org/1999/xhtml') return false;
    return true;
  }

  function contextText(owner) {
    const controls = (owner || document).querySelectorAll(
      'button[type="submit"],button:not([type]),input[type="submit"],legend,h1,h2,[role="heading"]',
    );
    const labels = Array.from(controls, (node) => (node.tagName === 'INPUT' ? node.value : node.textContent));
    if (owner) labels.push(owner.id, owner.name, owner.action, owner.getAttribute('aria-label'));
    return [location.pathname, ...labels].join(' ');
  }

  function collectFormGroups() {
    const groups = new Map();
    for (const field of document.querySelectorAll('input')) {
      const owner = field.form || field.closest('[role="form"],dialog,fieldset,section,main') || null;
      if (!groups.has(owner)) groups.set(owner, []);
      groups.get(owner).push(field);
    }
    return [...groups].map(([owner, fields]) => {
      const description = contextText(owner);
      return { fields, description, form: inspectForm(fields, description) };
    });
  }

  function forms() {
    return collectFormGroups().map((group) => group.form);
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
        if (!field.isConnected || inspectForm([field], group.description).totp !== field) continue;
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
    return Boolean(node.tagName === 'INPUT' || node.matches?.(RELEVANT_SEL) || node.querySelector?.(RELEVANT_SEL));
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
    collectFormGroups,
    forms,
    plan,
    webTotpFields,
    isRelevantMutation,
    RELEVANT_ATTRS,
  });
})();
