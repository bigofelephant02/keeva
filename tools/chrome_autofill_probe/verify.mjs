// Runs against installed Google Chrome with an isolated headless profile.
// Only the synthetic Core host and loopback HTTPS forms participate.
import assert from "node:assert/strict";
import { execFileSync, spawn } from "node:child_process";
import { createHash, X509Certificate } from "node:crypto";
import { once } from "node:events";
import { mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { createServer } from "node:https";
import { join, resolve } from "node:path";
import { createInterface } from "node:readline";
import { setTimeout as delay } from "node:timers/promises";
import { fileURLToPath } from "node:url";

const chromePath = "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome";
assert.ok(process.platform === "darwin" && process.argv[2], "pass the macOS Rust probe binary");
const binary = resolve(process.argv[2]);
const extension = fileURLToPath(new URL("extension", import.meta.url));
const directory = mkdtempSync("/tmp/kl-fill-");
const socket = join(directory, "core.sock");
const processes = [];
let server;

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

  const core = startProgram(binary, ["core", socket, origin], { stdio: ["pipe", "pipe", "inherit"] });
  const lines = createInterface({ input: core.stdout })[Symbol.asyncIterator]();
  async function control(command) {
    if (command) core.stdin.write(command + "\n");
    const timeout = AbortSignal.timeout(8000);
    const line = await Promise.race([
      lines.next(),
      once(timeout, "abort").then(() => { throw new Error("Core control timeout"); }),
    ]);
    return line.value;
  }
  assert.equal(await control(), "ready");

  const profile = join(directory, "chrome");
  const nativeHosts = join(profile, "NativeMessagingHosts");
  mkdirSync(nativeHosts, { recursive: true });
  const chrome = startProgram(chromePath, [
    "--headless", "--no-first-run", "--no-default-browser-check", "--disable-sync",
    "--disable-background-networking", "--remote-debugging-pipe", "--enable-unsafe-extension-debugging",
    `--user-data-dir=${profile}`, `--ignore-certificate-errors-spki-list=${spki}`, "about:blank",
  ], { stdio: ["ignore", "ignore", "ignore", "pipe", "pipe"] });
  const cdp = protocol(chrome);
  const version = await cdp("Browser.getVersion");
  assert.match(version.product, /^Chrome\//);
  const { id } = await cdp("Extensions.loadUnpacked", { path: extension });
  const extensionOrigin = `chrome-extension://${id}/`;
  const host = "dev.keelune.synthetic_autofill";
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

  const worker = await until(async () => (await targets()).find((target) =>
    target.url === extensionOrigin + "worker.js"), "the extension service worker");
  const workerSession = await attach(worker.targetId);
  async function offer() {
    await cdp("Extensions.triggerAction", { id, targetId: browserTab.targetId });
    return until(() => evaluate(workerSession, "current?.request"), "the account offer");
  }
  function select(request, choice = 0) {
    return evaluate(workerSession, `choose(${request}, ${choice})`);
  }

  await navigate("/login");
  const filledRequest = await offer();
  const popup = await until(async () => (await targets()).find((target) =>
    target.url === extensionOrigin + "choose.html"), "the account popup");
  const popupSession = await attach(popup.targetId);
  assert.equal(await evaluate(popupSession, 'document.querySelectorAll("button").length'), 2);
  await evaluate(popupSession, 'document.querySelectorAll("button")[1].click()');
  await until(() => evaluate(popupSession, 'document.querySelector("#status").textContent === "filled"'),
    "successful fill feedback");
  assert.ok(await evaluate(tab, `["synthetic-first", "synthetic-second"].includes(document.querySelector("#user").value)
    && document.querySelector("#password").value === document.querySelector("#user").value + "-fixture-password"`));
  assert.equal(await control("count"), "count 1 1");
  assert.deepEqual(await select(filledRequest), { status: "noRequest" });
  console.log("PASS Chrome filled matching synthetic credentials through Native Messaging");

  await navigate("/login-again");
  const staleNavigation = await offer();
  await navigate("/another-document-same-origin");
  assert.deepEqual(await select(staleNavigation), { status: "denied", reason: "changed" });
  assert.equal(await control("count"), "count 2 1");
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
  assert.deepEqual(await select(staleTab), { status: "targetChanged" });
  assert.equal(await control("count"), "count 2 1");
  assert.ok(await empty() && await empty(alternateSession));
  await cdp("Target.closeTarget", { targetId: alternate.targetId });
  await cdp("Target.activateTarget", { targetId: page.targetId });
  console.log("PASS switching tabs rejected the old request before contacting the Core host");

  const staleLock = await offer();
  assert.equal(await control("lock"), "locked");
  assert.deepEqual(await select(staleLock), { status: "denied", reason: "revoked" });
  assert.equal(await control("count"), "count 3 1");
  assert.ok(await empty());
  console.log("PASS Core lock rejected the old request and Chrome fields stayed empty");
  console.log(version.product);
}

try {
  await verify();
} finally {
  for (const child of processes.toReversed()) {
    if (child.exitCode === null && child.signalCode === null) {
      child.kill();
      await once(child, "exit");
    }
  }
  if (server) await new Promise((resolve) => server.close(resolve));
  rmSync(directory, { recursive: true, force: true, maxRetries: 5, retryDelay: 150 });
}
