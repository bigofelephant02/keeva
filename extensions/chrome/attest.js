(() => {
  'use strict';
  if (globalThis.__keevaAttestInstalled) return;
  globalThis.__keevaAttestInstalled = true;
  chrome.runtime.onMessage.addListener((msg, sender, respond) => {
    if (sender.id !== chrome.runtime.id || sender.tab) return;
    if (msg?.action === 'document' && msg.op === 'attest') {
      chrome.runtime.sendMessage({ action: 'identity' }).then(respond, () => respond(null));
      return true;
    }
  });
})();
