"use strict";

const status = document.getElementById("status");
const accounts = document.getElementById("accounts");
const site = document.getElementById("site");
const openApp = document.getElementById("open-app");
const reconnect = document.getElementById("reconnect");
const retryPage = "页面已变化，请重新打开扩展";
const messages = {
  filled: "已填入用户名和密码",
  revoked: "密码库已锁定",
  changed: retryPage,
  targetChanged: retryPage,
  targetUnavailable: "未找到可填充的密码登录表单",
  noMatch: "当前网站没有匹配账号",
  noRequest: retryPage,
  unavailable: "无法连接 Keelune",
  browserUnverified: "无法验证 Chrome，请完全退出 Chrome 后重新打开",
  waking: "已请求打开 Keelune，返回后重新连接",
};

function accountLabel(element, candidate) {
  const title = document.createElement("span");
  title.className = "title";
  title.textContent = candidate.title || "登录账号";
  element.append(title);
  if (candidate.username) {
    const username = document.createElement("span");
    username.className = "username";
    username.textContent = candidate.username;
    element.append(username);
  }
  if (candidate.savedHost) {
    const saved = document.createElement("span");
    saved.className = "username";
    saved.textContent = `保存于 ${candidate.savedHost}`;
    element.append(saved);
  }
}

function present(result) {
  if (result.origin) {
    site.textContent = result.origin;
    site.hidden = false;
  }
  accounts.replaceChildren();
  const state = result.status === "denied" ? result.reason : result.status;
  status.dataset.state = state;
  openApp.textContent = state === "revoked" ? "解锁 Keelune" : "打开 Keelune";
  if (state !== "offer") {
    status.textContent = messages[state] ?? "无法填充，请重新打开扩展";
    return;
  }

  const single = result.candidates.length === 1;
  status.textContent = single ? "可填充账号" : "选择要填充的账号";
  result.candidates.forEach((candidate, choice) => {
    const button = document.createElement("button");
    button.type = "button";
    if (single) {
      const summary = document.createElement("div");
      summary.className = "account";
      accountLabel(summary, candidate);
      accounts.append(summary);
      button.className = "fill";
      button.textContent = "填充";
    } else {
      button.className = "account";
      accountLabel(button, candidate);
    }
    button.addEventListener("click", () => {
      accounts.replaceChildren();
      status.textContent = "正在填充…";
      void request({ action: "choose", request: result.request, choice });
    });
    accounts.append(button);
  });
  accounts.querySelector("button")?.focus();
}

async function request(message) {
  try {
    present(await chrome.runtime.sendMessage(message));
  } catch {
    present({ status: "unavailable" });
  }
}

openApp.addEventListener("click", () => void request({ action: "wake" }));
reconnect.addEventListener("click", () => void request({ action: "begin" }));
void request({ action: "begin" });
