"use strict";

const status = document.getElementById("status");
const accounts = document.getElementById("accounts");
const site = document.getElementById("site");
const retryPage = "页面已变化，请重新打开扩展";
const messages = {
  filled: "已填入用户名和密码",
  revoked: "请先在 Keelune 解锁，再重新打开扩展",
  changed: retryPage,
  targetChanged: retryPage,
  targetUnavailable: "未找到可填充的密码登录表单",
  noMatch: "当前网站没有匹配账号",
  noRequest: retryPage,
  unavailable: "无法连接 Keelune，请确认应用已打开",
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
}

function present(result) {
  if (result.origin) {
    site.textContent = result.origin;
    site.hidden = false;
  }
  accounts.replaceChildren();
  const state = result.status === "denied" ? result.reason : result.status;
  status.dataset.state = state;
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

void request({ action: "begin" });
