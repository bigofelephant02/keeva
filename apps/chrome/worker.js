"use strict";

const host = "dev.keeplune.chrome.autofill";
let current;

function retire(request = current) {
  if (!request || request !== current) return;
  current = undefined;
  request.cancelExchange?.();
  request.port?.disconnect();
}

// Report an uninterrupted observation of the tab and document to Core. A
// restored document can have the same document ID after its tab was left.
chrome.tabs.onActivated.addListener(({ tabId, windowId }) => {
  if (current && (current.tabId === undefined ||
      (current.windowId === windowId && current.tabId !== tabId))) current.revision++;
});
chrome.tabs.onUpdated.addListener((tabId, change) => {
  if (current?.tabId === tabId && (change.status === "loading" ||
      change.url !== undefined || change.discarded)) current.revision++;
});
function observeDeparture(tabId) {
  if (current?.tabId === tabId) current.revision++;
}
chrome.tabs.onRemoved.addListener(observeDeparture);
chrome.tabs.onDetached.addListener(observeDeparture);
chrome.tabs.onReplaced.addListener((_added, removed) => observeDeparture(removed));
chrome.windows.onFocusChanged.addListener((windowId) => {
  if (windowId !== chrome.windows.WINDOW_ID_NONE && current &&
      current.windowId !== windowId) current.revision++;
});

// This function runs inside the main document's isolated world. The page
// supplies form structure, never the target identity used to authorize a fill.
function observeOrFill(expectedOrigin, credential, expectedWitness, login) {
  const origin = location.origin;
  if (document.visibilityState !== "visible" || location.protocol !== "https:" ||
      (expectedOrigin && origin !== expectedOrigin)) {
    return { origin, applied: false };
  }
  let observation = globalThis.keeluneDocumentObservation;
  if (!observation && !credential && PerformanceObserver.supportedEntryTypes.includes("visibility-state")) {
    const state = { witness: crypto.randomUUID() };
    state.visibility = new PerformanceObserver((entries) => {
      if (entries.getEntries().length) state.witness = crypto.randomUUID();
    });
    state.visibility.observe({ type: "visibility-state" });
    globalThis.keeluneDocumentObservation = observation = state;
  }
  // Check the document's own observation at the synchronous write point.
  // Take Chrome's pending records even if its observer callback has yet to run.
  if (observation?.visibility.takeRecords().length) observation.witness = crypto.randomUUID();
  if (!observation) return { origin, applied: false };
  const visible = (input) => !input.disabled && !input.readOnly &&
    input.getClientRects().length !== 0 &&
    getComputedStyle(input).visibility === "visible";
  // Associated submitters can sit outside the form subtree.
  const overrideForms = new Set(Array.from(document.querySelectorAll("[formaction]"),
    (control) => control.form));
  const forms = [];
  for (const form of document.forms) {
    // Observe the resolved form destination as well as the current document.
    const action = new URL(form.action, document.baseURI);
    const hasActionOverride = overrideForms.has(form) || Boolean(form.querySelector("[formaction]"));
    const fields = [...form.elements].filter((element) => element instanceof HTMLInputElement);
    const identifiers = fields.filter((input) => ["text", "email"].includes(input.type) &&
      visible(input));
    const passwords = fields.filter((input) => input.type === "password" && visible(input));
    if (passwords.length) forms.push({ form, identifiers, passwords, action: action.href, actionOrigin: action.origin, hasActionOverride });
  }
  if (forms.length === 0) return { origin, applied: false };
  const sample = (input) => ({
    name: input.name, autocomplete: input.autocomplete, empty: input.value === "",
  });
  const facts = forms.map(({ identifiers, passwords, actionOrigin, hasActionOverride }) => ({
    actionOrigin, hasActionOverride, identifiers: identifiers.map(sample), passwords: passwords.map(sample),
  }));
  const signature = JSON.stringify(facts);
  if (signature.length > 4096) return { origin, applied: false };
  const previous = observation.targets;
  const sameNodes = (left, right) => left.length === right.length &&
    left.every((node, index) => node === right[index]);
  if (!previous || previous.length !== forms.length || signature !== observation.signature ||
      forms.some((target, index) => {
        const prior = previous[index];
        return prior.form !== target.form || prior.action !== target.action ||
          !sameNodes(prior.identifiers, target.identifiers) ||
          !sameNodes(prior.passwords, target.passwords);
      })) {
    observation.targets = forms;
    observation.signature = signature;
    observation.witness = crypto.randomUUID();
  }
  const { witness } = observation;
  if (credential) {
    if (expectedWitness !== witness) return { origin, applied: false };
    const target = forms[login?.form];
    const username = target?.identifiers[login?.identifier];
    const password = target?.passwords[0];
    if (!username || !password || username.value || password.value) return { origin, applied: false };
    username.value = credential.username;
    password.value = credential.password;
    for (const input of [username, password]) {
      input.dispatchEvent(new Event("input", { bubbles: true }));
      input.dispatchEvent(new Event("change", { bubbles: true }));
    }
  }
  return { origin, applied: true, witness, forms: facts };
}

async function activeTab() {
  const [tab] = await chrome.tabs.query({ active: true, lastFocusedWindow: true });
  return tab;
}

async function inspect(request) {
  const { tabId, revision } = request;
  if ((await activeTab())?.id !== tabId) return null;
  try {
    const [frame] = await chrome.scripting.executeScript({
      target: { tabId, frameIds: [0] },
      world: "ISOLATED",
      func: observeOrFill,
      args: [null, null, null, null],
    });
    if (request.revision === revision && frame?.frameId === 0 &&
        frame.documentId && frame.result?.applied && frame.result.witness) {
      return { document: frame.documentId, origin: frame.result.origin,
        revision, witness: frame.result.witness, forms: frame.result.forms };
    }
  } catch {
    // Navigation or a restricted tab can retire the temporary grant.
  }
  return null;
}

function exchange(request, message) {
  const { port } = request;
  return new Promise((resolve, reject) => {
    function finish() {
      request.cancelExchange = undefined;
      port.onMessage.removeListener(receive);
      port.onDisconnect.removeListener(disconnected);
    }
    function receive(response) {
      finish();
      resolve(response);
    }
    function cancel() {
      finish();
      reject(new Error("unavailable"));
    }
    function disconnected() {
      // Chrome can include a host path in its error, so only use a typed reason.
      void chrome.runtime.lastError;
      cancel();
    }
    request.cancelExchange = cancel;
    port.onMessage.addListener(receive);
    port.onDisconnect.addListener(disconnected);
    try {
      port.postMessage(message);
    } catch {
      cancel();
    }
  });
}

async function begin() {
  // Chrome does not cancel an already dispatched script. Keep the document
  // write and its receipt owned by the same operation until the call returns.
  if (current?.write) await current.write;
  retire();
  const pending = { revision: 0 };
  current = pending;
  try {
    const tab = await activeTab();
    if (current !== pending) return { status: "targetChanged" };
    if (tab?.id === undefined) return { status: "targetUnavailable" };
    const url = tab.url ? new URL(tab.url) : null;
    const origin = url?.protocol === "https:" ? url.origin : undefined;
    pending.origin = origin;
    pending.tabId = tab.id;
    pending.windowId = tab.windowId;
    pending.port = chrome.runtime.connectNative(host);
    const readiness = await exchange(pending, { action: "status" });
    if (current !== pending) return { status: "targetChanged" };
    if (readiness.status !== "ready") return { ...readiness, origin };
    const target = await inspect(pending);
    if (current !== pending) return { status: "targetChanged" };
    if (!target) return { status: "targetUnavailable", origin };
    const offer = await exchange(pending, { action: "prepare", ...target });
    if (current !== pending) return { status: "targetChanged" };
    if (pending.revision !== target.revision) return { status: "targetChanged", origin };
    if (offer.status !== "offer") return { ...offer, origin: target.origin };
    if (offer.candidates.length === 0) return { status: "noMatch", origin: target.origin };
    pending.target = target;
    pending.request = offer.request;
    return { status: "offer", request: offer.request, candidates: offer.candidates, origin: target.origin };
  } catch {
    return { status: current === pending ? "unavailable" : "targetChanged", origin: pending.origin };
  } finally {
    if (!pending.request) retire(pending);
  }
}

async function choose(request, choice) {
  const pending = current;
  if (!pending?.request || pending.request !== request) return { status: "noRequest" };
  const { tabId, target } = pending;
  // The popup has submitted its selection. Core enforces one-time use.
  pending.request = undefined;
  try {
    const fresh = await inspect(pending);
    if (current !== pending || !fresh) return { status: "targetChanged" };
    const response = await exchange(pending, { action: "consume", request, choice, ...fresh });
    if (current !== pending) return { status: "targetChanged" };
    if (response.status !== "credential") return response;
    pending.write = (async () => {
      let applied = false;
      try {
        if ((await activeTab())?.id === tabId && pending.revision === fresh.revision) {
          const [frame] = await chrome.scripting.executeScript({
            target: { tabId, documentIds: [target.document] },
            world: "ISOLATED",
            func: observeOrFill,
            args: [target.origin, { username: response.username, password: response.password },
              target.witness, response.login],
          });
          applied = frame?.result?.applied === true;
        }
      } catch {
        // A closed tab or revoked script grant cannot acknowledge a write.
      }
      return exchange(pending, { action: "finish", request, applied });
    })().catch(() => ({ status: "unavailable" }));
    return await pending.write;
  } catch {
    return { status: current === pending && pending.revision === target.revision
      ? "unavailable" : "targetChanged" };
  } finally {
    retire(pending);
  }
}

async function wake() {
  const request = { port: chrome.runtime.connectNative(host) };
  try {
    return await exchange(request, { action: "wake" });
  } finally {
    request.port.disconnect();
  }
}

chrome.runtime.onMessage.addListener((message, sender, reply) => {
  if (sender.url !== chrome.runtime.getURL("choose.html")) return false;
  let result;
  switch (message.action) {
    case "begin": result = begin(); break;
    case "choose": result = choose(message.request, message.choice); break;
    case "wake": result = wake(); break;
    default: return false;
  }
  result.then(reply, () => reply({ status: "unavailable" }));
  return true;
});
