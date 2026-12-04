import test from 'node:test';
import assert from 'node:assert/strict';
import { createRouter } from '../router.mjs';

test('toolbar actions stay attached to the document selected when the popup opened', async () => {
  let currentTab = 8;
  const calls = [];
  const browser = {
    runtime: { id: 'test', getURL: (s) => `chrome-extension://test/${s}` },
    tabs: {
      query: async () => [{ id: currentTab }],
      sendMessage: async (id, msg, { documentId }) => {
        calls.push({ id, msg, documentId });
        return msg.op === 'describe' ? { supported: true, focused: true } : { status: 'ready' };
      },
    },
    webNavigation: {
      getAllFrames: async () => [
        { frameId: 0, documentId: 'original', documentLifecycle: 'active', url: 'https://fixture.test' },
      ],
    },
  };
  const router = createRouter(browser, {}, {}, async () => ({}));
  const popup = { id: 'test', url: 'chrome-extension://test/popup.html' };
  const message = (op) => ({ action: 'popup', op, contextKey: 'fixture-context' });
  assert.equal((await router.message(message('open'), popup)).status, 'ready');
  currentTab = 10;
  assert.equal((await router.message(message('release'), popup)).status, 'cancelled');
  assert.equal(
    calls.some((call) => call.msg.command === 'release'),
    false,
  );
  assert.equal(
    (await router.message(message('open'), { ...popup, tab: { id: 8 }, url: 'https://fixture.test' })).status,
    'cancelled',
  );
});
