"use strict";

const host = "dev.keeplune.chrome.autofill";
let current;
let generation = 0;

// This function runs inside the main document's isolated world. The page
// supplies form structure, never the target identity used to authorize a fill.
function observeOrFill(expectedOrigin, credential) {
  const origin = location.origin;
  if (location.protocol !== "https:" || (expectedOrigin && origin !== expectedOrigin)) {
    return { origin, applied: false };
  }
  const visible = (input) => !input.disabled && !input.readOnly &&
    input.getClientRects().length !== 0 &&
    getComputedStyle(input).visibility === "visible";
  const forms = [];
  for (const form of document.forms) {
    // Observe the resolved form destination as well as the current document.
    // Submitter overrides make this form ambiguous for the probe.
    if (new URL(form.action, document.baseURI).origin !== origin ||
        form.querySelector("[formaction]")) continue;
    const fields = [...form.elements].filter((element) => element instanceof HTMLInputElement);
    const usernames = fields.filter((input) => ["text", "email"].includes(input.type) &&
      input.autocomplete === "username" && visible(input));
    const passwords = fields.filter((input) => input.type === "password" && visible(input));
    if (usernames.length === 1 && passwords.length === 1 &&
        passwords[0].autocomplete === "current-password") {
      forms.push([usernames[0], passwords[0]]);
    }
  }
  if (forms.length !== 1 || forms[0].some((input) => input.value)) {
    return { origin, applied: false };
  }
  if (credential) {
    const [username, password] = forms[0];
    username.value = credential.username;
    password.value = credential.password;
    for (const input of [username, password]) {
      input.dispatchEvent(new Event("input", { bubbles: true }));
      input.dispatchEvent(new Event("change", { bubbles: true }));
    }
  }
  return { origin, applied: true };
}

async function activeTab() {
  const [tab] = await chrome.tabs.query({ active: true, lastFocusedWindow: true });
  return tab?.id;
}

async function inspect(tabId) {
  if (tabId === undefined || await activeTab() !== tabId) return null;
  try {
    const [frame] = await chrome.scripting.executeScript({
      target: { tabId, frameIds: [0] },
      func: observeOrFill,
      args: [null, null],
    });
    if (frame?.frameId === 0 && frame.documentId && frame.result?.applied) {
      return { document: frame.documentId, origin: frame.result.origin };
    }
  } catch {
    // Navigation or a restricted tab can retire the temporary grant.
  }
  return null;
}

function exchange(port, message) {
  return new Promise((resolve, reject) => {
    function finish() {
      port.onMessage.removeListener(receive);
      port.onDisconnect.removeListener(disconnected);
    }
    function receive(response) {
      finish();
      resolve(response);
    }
    function disconnected() {
      finish();
      // Chrome can include a host path in its error, so only use a typed reason.
      void chrome.runtime.lastError;
      reject(new Error("unavailable"));
    }
    port.onMessage.addListener(receive);
    port.onDisconnect.addListener(disconnected);
    try {
      port.postMessage(message);
    } catch {
      finish();
      reject(new Error("unavailable"));
    }
  });
}

async function begin() {
  const exact = ++generation;
  current?.port.disconnect();
  current = undefined;
  const tabId = await activeTab();
  const target = await inspect(tabId);
  if (!target || exact !== generation) return { status: "targetUnavailable" };
  const port = chrome.runtime.connectNative(host);
  try {
    const offer = await exchange(port, { action: "prepare", ...target });
    if (exact !== generation) return { status: "cancelled" };
    if (offer.status !== "offer") return offer;
    if (offer.candidates.length === 0) return { status: "noMatch" };
    current = { port, tabId, target, request: offer.request };
    return { status: "offer", request: offer.request, candidates: offer.candidates };
  } catch {
    return { status: "unavailable" };
  } finally {
    if (current?.port !== port) port.disconnect();
  }
}

async function choose(request, choice) {
  if (current?.request !== request) return { status: "noRequest" };
  const { port, tabId, target } = current;
  const exact = generation;
  current = undefined;
  try {
    const fresh = await inspect(tabId);
    if (exact !== generation || !fresh) return { status: "targetChanged" };
    const response = await exchange(port, { action: "consume", request, choice, ...fresh });
    if (response.status !== "credential") return response;
    if (await activeTab() !== tabId || exact !== generation) return { status: "targetChanged" };
    const [frame] = await chrome.scripting.executeScript({
      target: { tabId, documentIds: [target.document] },
      func: observeOrFill,
      args: [target.origin, { username: response.username, password: response.password }],
    });
    return { status: frame?.result?.applied ? "filled" : "targetChanged" };
  } catch {
    return { status: "targetChanged" };
  } finally {
    port.disconnect();
  }
}

chrome.runtime.onMessage.addListener((message, sender, reply) => {
  if (sender.url !== chrome.runtime.getURL("choose.html")) return false;
  if (message.action !== "begin" && message.action !== "choose") return false;
  const result = message.action === "begin" ? begin() : choose(message.request, message.choice);
  result.then(reply, () => reply({ status: "unavailable" }));
  return true;
});
