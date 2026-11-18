"use strict";

const status = document.getElementById("status");
const accounts = document.getElementById("accounts");

function present(result) {
  status.textContent = result.status === "denied" ? result.reason : result.status;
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
