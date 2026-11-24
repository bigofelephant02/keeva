// Runs against installed Google Chrome with an isolated headless profile.
// Only the synthetic Core host and loopback HTTPS forms participate.
import assert from "node:assert/strict";
import { execFileSync, spawn } from "node:child_process";
import { createHash, X509Certificate } from "node:crypto";
import { once } from "node:events";
import { mkdirSync, mkdtempSync, openSync, closeSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { createServer } from "node:https";
import { join, resolve } from "node:path";
import { createInterface } from "node:readline";
import { stdin, stdout } from "node:process";
import { setTimeout as delay } from "node:timers/promises";
import { fileURLToPath } from "node:url";

const chromePath = "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome";
assert.ok(process.platform === "darwin" && process.argv[2], "pass the macOS Rust probe binary");
const idOnly = process.argv[2] === "--extension-id";
const binary = idOnly ? null : resolve(process.argv[2]);
const app = process.argv[3] ? resolve(process.argv[3]) : null;
const prompt = app ? createInterface({ input: stdin, output: stdout }) : null;
const terminal = prompt?.[Symbol.asyncIterator]();

async function resume(message) {
  console.log(message);
  const line = await terminal.next();
  assert.equal(line.value, "continue", "verification must be explicitly resumed");
}
const extension = fileURLToPath(new URL("../../apps/chrome", import.meta.url));
const directory = mkdtempSync("/tmp/kl-fill-");
const socket = join(directory, "core.sock");
const processes = [];
let server;
let closeBrowser;
let release;

function startProgram(path, args, options) {
  const child = spawn(path, args, options);
  processes.push(child);
  return child;
}

function protocol(chrome) {
  let next = 0;
  const replies = new Map();
  let buffered = "";
  const output = chrome.stdio[4];
  output.setEncoding("utf8");
  output.on("data", (data) => {
    buffered += data;
    let end;
    while ((end = buffered.indexOf("\0")) !== -1) {
      const message = JSON.parse(buffered.slice(0, end));
      buffered = buffered.slice(end + 1);
      const callback = replies.get(message.id);
      if (callback) {
        replies.delete(message.id);
        callback(message);
      }
    }
  });
  return async (method, params = {}, sessionId) => {
    const id = ++next;
    return new Promise((resolve, reject) => {
      const timer = setTimeout(() => {
        replies.delete(id);
        reject(new Error(`Chrome timed out at ${method}`));
      }, 8000);
      replies.set(id, (message) => {
        clearTimeout(timer);
        if (message.error) reject(new Error(`${method}: ${message.error.message}`));
        else resolve(message.result);
      });
      chrome.stdio[3].write(JSON.stringify({ id, method, params, sessionId }) + "\0");
    });
  };
}

async function until(get, description) {
  for (let attempt = 0; attempt < 80; attempt++) {
    const value = await get();
    if (value) return value;
    await delay(50);
  }
  throw new Error(`Timed out waiting for ${description}`);
}

async function verify() {
  const cert = join(directory, "cert.pem");
  const key = join(directory, "key.pem");
  execFileSync("/usr/bin/openssl", [
    "req", "-x509", "-newkey", "rsa:2048", "-nodes", "-days", "1",
    "-subj", "/CN=127.0.0.1", "-keyout", key, "-out", cert,
  ], { stdio: ["ignore", "ignore", "pipe"] });
  const spki = createHash("sha256").update(
    new X509Certificate(readFileSync(cert)).publicKey.export({ type: "spki", format: "der" })
  ).digest("base64");
  server = createServer({ cert: readFileSync(cert), key: readFileSync(key) }, (_req, res) => {
    res.writeHead(200, { "Content-Type": "text/html; charset=utf-8" });
    res.end(`<!doctype html><title>Synthetic login</title>
<form method="post"><input id="user" autocomplete="username">
<input id="password" type="password" autocomplete="current-password"></form>`);
  });
  server.listen(0, "127.0.0.1");
  await once(server, "listening");
  const origin = `https://127.0.0.1:${server.address().port}`;

  let core;
  let lines;
  if (!app && !idOnly) {
    core = startProgram(binary, ["core", socket, origin], { stdio: ["pipe", "pipe", "inherit"] });
    lines = createInterface({ input: core.stdout })[Symbol.asyncIterator]();
    assert.equal(await control(), "ready");
  }
  async function control(command) {
    if (command) core.stdin.write(command + "\n");
    const timeout = AbortSignal.timeout(8000);
    const line = await Promise.race([
      lines.next(),
      once(timeout, "abort").then(() => { throw new Error("Core control timeout"); }),
    ]);
    return line.value;
  }
  async function count(expected) {
    if (core) assert.equal(await control("count"), expected);
  }

  const profile = join(directory, "chrome");
  const nativeHosts = join(profile, "NativeMessagingHosts");
  mkdirSync(nativeHosts, { recursive: true });
  const chrome = startProgram(chromePath, [
    "--headless", "--no-first-run", "--no-default-browser-check", "--disable-sync",
    "--disable-background-networking", "--remote-debugging-pipe", "--enable-unsafe-extension-debugging",
    "--enable-logging=stderr",
    `--user-data-dir=${profile}`, `--ignore-certificate-errors-spki-list=${spki}`, "about:blank",
  ], { stdio: ["ignore", "ignore", "pipe", "pipe", "pipe"] });
  chrome.stderr.setEncoding("utf8");
  chrome.stderr.on("data", (chunk) => {
    // Report only constant, nonsecret diagnostic strings from our relay.
    for (const match of chunk.matchAll(/Keelune Chrome: ([a-z ]+)\b/g)) console.error(match[0]);
  });
  const cdp = protocol(chrome);
  closeBrowser = () => cdp("Browser.close");
  const version = await cdp("Browser.getVersion");
  assert.match(version.product, /^Chrome\//);
  const { id } = await cdp("Extensions.loadUnpacked", { path: extension });
  const extensionOrigin = `chrome-extension://${id}/`;
  if (idOnly) {
    console.log(id);
    return;
  }

  const worker = await until(async () => (await cdp("Target.getTargets", { filter: [{}] })).targetInfos.find((target) =>
    target.url === extensionOrigin + "worker.js"), "the extension service worker");
  const workerSession = (await cdp("Target.attachToTarget", { targetId: worker.targetId, flatten: true })).sessionId;

  let unlockFixture;
  if (app) {
    const plist = join(app, "Contents", "Info.plist");
    const plistValue = (key) => execFileSync("/usr/libexec/PlistBuddy", ["-c", "Print " + key, plist],
      { encoding: "utf8" }).trim();
    assert.equal(plistValue("CFBundleIdentifier"), "dev.keeplune.chrome.verification");
    assert.equal(plistValue("KeeluneChromeExtension"), id);
    const probe = spawn("/usr/bin/pgrep", ["-x", "Keelune"], { stdio: "ignore" });
    const [running] = await once(probe, "exit");
    assert.equal(running, 1, "close the existing Keelune before launching the synthetic release");
    const registration = fileURLToPath(new URL("../../scripts/macos_chrome_autofill.py", import.meta.url));
    execFileSync("python3", [registration, app, "--chrome-profile", profile], { stdio: "pipe" });
    const fixture = join(directory, "Synthetic Chrome Login.kdbx");
    execFileSync(binary, ["fixture", fixture, origin]);
    const out = openSync(join(directory, "keelune.stdout.log"), "wx", 0o600);
    const err = openSync(join(directory, "keelune.stderr.log"), "wx", 0o600);
    try {
      release = startProgram(join(app, "Contents/MacOS/Keelune"), [], { stdio: ["ignore", out, err] });
    } finally {
      closeSync(out);
      closeSync(err);
    }
    unlockFixture = fixture;
  } else {
    const host = "dev.keeplune.chrome.autofill";
    const relay = join(directory, "relay");
    const shellQuote = (value) => "'" + value.replaceAll("'", "'\\''") + "'";
    writeFileSync(relay, [
      "#!/bin/sh",
      "exec " + [binary, "relay", socket, extensionOrigin].map(shellQuote).join(" ") + ' "$@"',
      "",
    ].join("\n"), { mode: 0o700 });
    writeFileSync(join(nativeHosts, host + ".json"),
      JSON.stringify({ name: host, description: "Synthetic Keelune probe", path: relay,
        type: "stdio", allowed_origins: [extensionOrigin] }), { mode: 0o600 });

  }

  const targets = async () => (await cdp("Target.getTargets", { filter: [{}] })).targetInfos;
  const page = await until(async () => (await targets()).find((target) => target.type === "page"),
    "the fixture tab");
  const browserTab = await until(async () => (await targets()).find((target) => target.type === "tab"),
    "the browser tab target");
  const attach = async (targetId) => (await cdp("Target.attachToTarget", { targetId, flatten: true })).sessionId;
  const tab = await attach(page.targetId);
  async function evaluate(sessionId, expression) {
    const result = await cdp("Runtime.evaluate", { expression, awaitPromise: true, returnByValue: true },
      sessionId);
    if (result.exceptionDetails) throw new Error("Chrome probe evaluation failed");
    return result.result.value;
  }
  async function navigate(path) {
    const url = origin + path;
    const result = await cdp("Page.navigate", { url }, tab);
    assert.ok(!result.errorText, "fixture navigation failed");
    await until(async () => {
      try {
        return await evaluate(tab, `location.href === ${JSON.stringify(url)} && !!document.querySelector("form")`);
      } catch { return false; }
    }, "the new login document");
  }

  async function offer() {
    await cdp("Extensions.triggerAction", { id, targetId: browserTab.targetId });
    const popup = await until(async () => (await targets()).find((target) =>
      target.url === extensionOrigin + "choose.html"), "the account popup");
    const popupSession = await attach(popup.targetId);
    const state = await until(() => evaluate(popupSession, 'document.querySelector("#status")?.dataset.state'),
      "the popup status");
    assert.equal(state, "offer");
    return until(() => evaluate(workerSession, "current?.request"), "the account offer");
  }
  function select(request, choice = 0) {
    return evaluate(workerSession, `choose(${JSON.stringify(request)}, ${choice})`);
  }

  if (app) {
    // The app creates CoreBridge asynchronously as its main window loads.
    await until(() => evaluate(workerSession, `new Promise(resolve => {
      chrome.runtime.sendNativeMessage("dev.keeplune.chrome.autofill",
        {action:"prepare", origin:${JSON.stringify(origin)}, document:"readiness", revision:0, witness:"readiness"},
        response => {
          void chrome.runtime.lastError;
          resolve(response?.status === "denied" && response.reason === "revoked");
        });
    })`), "the authenticated, locked Release");
    await navigate("/locked");
    await cdp("Extensions.triggerAction", { id, targetId: browserTab.targetId });
    const lockedPopup = await until(async () => (await targets()).find((target) =>
      target.url === extensionOrigin + "choose.html"), "the locked app popup");
    const lockedSession = await attach(lockedPopup.targetId);
    const state = await until(() => evaluate(lockedSession, 'document.querySelector("#status")?.dataset.state'),
      "the signed relay response");
    assert.equal(state, "revoked", "authenticated relay must see the locked Release");
    console.log("PASS signed Chrome host communicated with the locked Release");
    await resume(`Open and unlock the generated fixture in Keelune, then type continue: ${unlockFixture}`);
  }

  await navigate("/login");
  await evaluate(tab, `(() => {
    const username = document.querySelector("#user");
    const password = document.querySelector("#password");
    username.name = "userName";
    username.autocomplete = "off";
    password.name = "password";
    password.autocomplete = "off";
  })()`);
  await evaluate(tab, 'document.querySelector("#password").autocomplete = "new-password"');
  await cdp("Extensions.triggerAction", { id, targetId: browserTab.targetId });
  const unsuitablePopup = await until(async () => (await targets()).find((target) =>
    target.url === extensionOrigin + "choose.html"), "the unsupported form popup");
  const unsuitable = await attach(unsuitablePopup.targetId);
  await until(() => evaluate(unsuitable, 'document.querySelector("#status")?.dataset.state === "targetUnavailable"'),
    "Rust rejecting a new-password field");
  assert.equal(await evaluate(unsuitable, 'document.querySelectorAll("#accounts button").length'), 0);
  await evaluate(tab, 'document.querySelector("#password").autocomplete = "off"');
  await evaluate(tab, `(() => {
    const signup = document.createElement("form");
    signup.innerHTML = '<input autocomplete="username"><input type="password" autocomplete="new-password">';
    document.body.append(signup);
  })()`);
  const filledRequest = await offer();
  const popup = await until(async () => (await targets()).find((target) =>
    target.url === extensionOrigin + "choose.html"), "the account popup");
  const popupSession = await attach(popup.targetId);
  assert.equal(await evaluate(popupSession, 'document.querySelectorAll("#accounts button").length'), 2);
  assert.equal(await evaluate(popupSession, 'document.querySelector("#site").textContent'), origin);
  const selected = await evaluate(popupSession, `(() => {
    const button = document.querySelectorAll("#accounts button")[1];
    const username = button.querySelector(".username").textContent;
    button.focus();
    button.click();
    return username;
  })()`);
  await until(() => evaluate(popupSession, 'document.querySelector("#status")?.dataset.state === "filled"'),
    "successful fill feedback");
  assert.ok(await evaluate(tab, `document.querySelector("#user").value === ${JSON.stringify(selected)}
    && document.querySelector("#password").value === document.querySelector("#user").value + "-fixture-password"`));
  await count("count 1 1");
  assert.deepEqual(await select(filledRequest), { status: "noRequest" });
  console.log("PASS Chrome filled matching synthetic credentials through Native Messaging");

  await navigate("/login-again");
  const staleNavigation = await offer();
  await navigate("/another-document-same-origin");
  assert.deepEqual(await select(staleNavigation), { status: "denied", reason: "changed" });
  await count("count 2 1");
  async function empty(sessionId = tab) {
    return evaluate(sessionId, `!document.querySelector("#user")?.value && !document.querySelector("#password")?.value`);
  }
  assert.ok(await empty());
  console.log("PASS same-origin navigation rejected the old request before secret delivery");

  const staleTab = await offer();
  const alternateUrl = origin + "/other-tab";
  const alternate = await cdp("Target.createTarget", { url: alternateUrl });
  await cdp("Target.activateTarget", { targetId: alternate.targetId });
  const alternateSession = await attach(alternate.targetId);
  await until(() => evaluate(alternateSession, '!!document.querySelector("form")'), "the second tab");
  await until(() => evaluate(workerSession, "current?.revision > current?.target?.revision"),
    "the browser tab change observation");
  await cdp("Target.activateTarget", { targetId: page.targetId });
  assert.deepEqual(await select(staleTab), { status: "denied", reason: "changed" });
  await count("count 3 1");
  assert.ok(await empty() && await empty(alternateSession));
  console.log("PASS Rust rejected the old request after switching away and back, before secret delivery");

  const staleForm = await offer();
  await evaluate(tab, `document.querySelector("form").setAttribute("action", "/other-login")`);
  assert.deepEqual(await select(staleForm), { status: "denied", reason: "changed" });
  await count("count 4 1");
  assert.ok(await empty());
  console.log("PASS Rust rejected the old request after the same-page form destination changed");

  // Pause the script dispatch after Core has replied, with the actual script unchanged.
  async function pauseNextWrite() {
    await evaluate(workerSession, `(() => {
      const executeScript = chrome.scripting.executeScript;
      chrome.scripting.executeScript = async (injection) => {
        if (injection.target.documentIds) {
          await new Promise(resolve => { globalThis.resumeSyntheticFill = resolve; });
          delete globalThis.resumeSyntheticFill;
          chrome.scripting.executeScript = executeScript;
        }
        return executeScript.call(chrome.scripting, injection);
      };
    })()`);
  }

  const queuedRequest = await offer();
  await pauseNextWrite();
  const queuedFill = select(queuedRequest);
  await until(() => evaluate(workerSession, "!!globalThis.resumeSyntheticFill"), "the queued DOM write");
  assert.equal(await evaluate(workerSession, `(() => {
    const previous = current;
    globalThis.nextSyntheticBegin = begin();
    return current === previous;
  })()`), true, "a new popup must wait for the same document's dispatched write");
  await cdp("Target.activateTarget", { targetId: alternate.targetId });
  await until(() => evaluate(tab, 'document.visibilityState === "hidden"'), "the original document becoming hidden");
  await cdp("Target.activateTarget", { targetId: page.targetId });
  await until(() => evaluate(workerSession, `(async () => {
    const target = await inspect(current);
    return !!target && target.witness !== current.target.witness;
  })()`), "the returned document's fresh witness");
  await evaluate(workerSession, "globalThis.resumeSyntheticFill()");
  assert.deepEqual(await queuedFill, { status: "targetChanged" });
  await count("count 5 2");
  assert.ok(await empty() && await empty(alternateSession));
  await cdp("Target.closeTarget", { targetId: alternate.targetId });
  console.log("PASS the returned document rejected a queued fill at the DOM write point");

  const nextOffer = await evaluate(workerSession, "globalThis.nextSyntheticBegin");
  assert.equal(nextOffer.status, "offer");
  await pauseNextWrite();
  const replacedField = select(nextOffer.request);
  await until(() => evaluate(workerSession, "!!globalThis.resumeSyntheticFill"), "the queued form write");
  await evaluate(tab, `(() => {
    const field = document.querySelector("#password");
    field.replaceWith(field.cloneNode());
  })()`);
  await evaluate(workerSession, "globalThis.resumeSyntheticFill()");
  assert.deepEqual(await replacedField, { status: "targetChanged" });
  await count("count 6 3");
  assert.ok(await empty());
  console.log("PASS a replacement field in the same document rejected the queued fill");

  const staleLock = await offer();
  if (core) assert.equal(await control("lock"), "locked");
  else await resume("Lock the synthetic Keelune session, then type continue");
  assert.deepEqual(await select(staleLock), { status: "denied", reason: "revoked" });
  await count("count 7 3");
  assert.ok(await empty());
  console.log("PASS Core lock rejected the old request and Chrome fields stayed empty");
  await evaluate(tab, 'document.querySelector("form").remove()');
  await cdp("Extensions.triggerAction", { id, targetId: browserTab.targetId });
  const lockedWithoutForm = await until(async () => (await targets()).find((target) =>
    target.url === extensionOrigin + "choose.html"), "the locked popup without a form");
  const lockedWithoutFormSession = await attach(lockedWithoutForm.targetId);
  await until(() => evaluate(lockedWithoutFormSession, 'document.querySelector("#status")?.dataset.state === "revoked"'),
    "locked state without a login form");
  assert.equal(await evaluate(lockedWithoutFormSession, 'document.querySelector("#open-app").textContent'),
    "解锁 Keelune");
  console.log("PASS lock status and unlock action are available without a login form");

  if (core) {
    assert.equal(await control("unlock"), "unlocked");
    await navigate("/after-lock");
    const staleVault = await offer();
    assert.equal(await control("switch"), "unlocked");
    const rejected = await select(staleVault);
    assert.equal(rejected.status, "denied");
    assert.ok(await empty());
    console.log("PASS switching synthetic vaults rejected the previous request");

    await offer();
    const singlePopup = await until(async () => (await targets()).find((target) =>
      target.url === extensionOrigin + "choose.html"), "the single account popup");
    const single = await attach(singlePopup.targetId);
    assert.equal(await evaluate(single, 'document.querySelector("#accounts button").textContent'), "填充");
    assert.equal(await evaluate(single, 'document.activeElement.className'), "fill");
    await evaluate(single, 'document.querySelector("#accounts button").click()');
    await until(() => evaluate(single, 'document.querySelector("#status")?.dataset.state === "filled"'),
      "single account fill");
    assert.ok(await evaluate(tab, `document.querySelector("#user").value === "synthetic-first"
      && document.querySelector("#password").value === document.querySelector("#user").value + "-fixture-password"`));
    console.log("PASS the single account button filled both fields");
  }

  if (core) {
    await evaluate(tab, 'document.querySelector("form").remove()');
    await cdp("Extensions.triggerAction", { id, targetId: browserTab.targetId });
    const noFormPopup = await until(async () => (await targets()).find((target) =>
      target.url === extensionOrigin + "choose.html"), "the no-form popup");
    const noForm = await attach(noFormPopup.targetId);
    await until(() => evaluate(noForm, 'document.querySelector("#status")?.dataset.state === "targetUnavailable"'),
      "the missing login form message");
    assert.equal(await evaluate(noForm, 'document.querySelectorAll("#accounts button").length'), 0);
    console.log("PASS a page without a login form offered no fill action");

  }
  console.log(version.product);
  if (release) {
    await resume("Quit the verification Release normally, then type continue");
    assert.equal(release.exitCode, 0, "the verification Release must exit normally");
  }
}

try {
  await verify();
} finally {
  prompt?.close();
  await closeBrowser?.().catch(() => {});
  for (const child of processes.toReversed()) {
    if (child === release && child.exitCode === null && child.signalCode === null) {
      child.unref();
      console.error("Close the verification Release normally. Its fixture directory remains until then.");
      continue;
    }
    if (child.exitCode === null && child.signalCode === null) {
      child.kill();
      await once(child, "exit");
    }
  }
  if (server) await new Promise((resolve) => server.close(resolve));
  try {
    if (!release || release.exitCode !== null || release.signalCode !== null) rmSync(directory, { recursive: true, force: true, maxRetries: 5, retryDelay: 150 });
  } catch {
    console.error("The isolated fixture directory could not be fully removed");
  }
}
