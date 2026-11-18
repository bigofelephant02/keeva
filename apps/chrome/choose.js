"use strict";

const status = document.getElementById("status");
const accounts = document.getElementById("accounts");
const messages = {
  filled: "已填入账号",
  revoked: "请在 Keelune 解锁密码库，然后重试",
  changed: "页面或密码库已改变，请重新填充",
  targetChanged: "当前页面已改变，请重新填充",
  targetUnavailable: "当前页面没有可填充的登录表单",
  noMatch: "没有匹配当前网站的账号",
  noRequest: "此请求已结束，请重试",
  unavailable: "请打开 Keelune，并确认已连接 Chrome",
};

function present(result) {
  const state = result.status === "denied" ? result.reason : result.status;
  status.dataset.state = state;
  status.textContent = state === "offer" ? "选择要填入的账号" :
    (messages[state] ?? "无法填充，请重试");
  if (result.status !== "offer") return;
  result.candidates.forEach((candidate, choice) => {
    const button = document.createElement("button");
    button.textContent = [candidate.title, candidate.username].filter(Boolean).join(" · ");
    button.addEventListener("click", async () => {
      accounts.replaceChildren();
      present(await chrome.runtime.sendMessage({ action: "choose", request: result.request, choice }));
    });
    accounts.append(button);
  });
}

chrome.runtime.sendMessage({ action: "begin" }).then(present);
