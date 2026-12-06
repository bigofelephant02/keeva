// Shared by the action popup and the content script's closed shadow root.
(() => {
  'use strict';
  const fieldNames = { username: '用户名', password: '密码', usernamePassword: '用户名和密码', totp: '验证码' };

  function applyAppearance(element, appearance = {}) {
    const value = (key, choices) => choices.includes(appearance?.[key]) ? appearance[key] : choices[0];
    element.dataset.klColor = value('colorStyle', ['ocean', 'violet', 'emerald', 'terracotta', 'amber', 'berry']);
    element.dataset.klTheme = value('appearanceMode', ['system', 'light', 'dark']);
    element.dataset.klIcons = value('iconPack', ['mingcute', 'solar', 'phosphor', 'hugeicons']);
    element.dataset.klMaterial = value('surfaceMaterial', ['liquid', 'standard']);
  }

  function mount(container, options) {
    const doc = container.ownerDocument;
    const priorFocus = container.getRootNode().activeElement;
    let origin = options.origin;
    let fieldSet = options.fieldSet;
    let version = 0;
    let disposed = false;
    let busy = false;
    let scene = 0;
    let intent = 'fill';
    let search = '';
    let timer;
    let editing = false;
    let relayCard = true;
    let displayedStatus;
    let pendingPairingId;
    let lastPairingResult;

    function node(tag, className, text) {
      const el = doc.createElement(tag);
      el.className = className;
      if (typeof text === 'string') el.textContent = text;
      return el;
    }
    const panel = node('section', 'kl-panel');
    const theme = container.closest?.('[data-kl-theme]') || panel;
    if (options.appearance || theme === panel) applyAppearance(theme, options.appearance);
    panel.setAttribute('role', 'dialog');
    panel.setAttribute('aria-label', 'Keelune 自动填充');
    const heading = node('strong', 'kl-heading');
    const source = node('bdi', 'kl-origin');
    source.dir = 'ltr';
    const brand = node('img', 'kl-brand');
    brand.src = globalThis.chrome?.runtime?.getURL('brand.png') || 'brand.png';
    brand.alt = '';
    const labels = node('div', 'kl-labels');
    labels.append(heading, source);
    const header = node('header', 'kl-header');
    const close = node('button', 'kl-close', '×');
    close.type = 'button';
    close.setAttribute('aria-label', '关闭菜单');
    close.addEventListener('click', event => { if (event.isTrusted && !disposed) closeMenu(); });
    header.append(brand, labels, close);
    const body = node('div', 'kl-body');
    panel.append(header, body);
    container.append(panel);
    panel.addEventListener('keydown', event => {
      if (!event.isTrusted || disposed) return;
      event.stopPropagation();
      if (event.key === 'Escape') {
        event.preventDefault();
        closeMenu();
      } else if (event.key === 'Tab') {
        const controls = [...panel.querySelectorAll('button:not(:disabled), input:not(:disabled)')];
        const active = panel.getRootNode().activeElement;
        if (active === (event.shiftKey ? controls[0] : controls.at(-1))) {
          event.preventDefault();
          focus(event.shiftKey ? controls.at(-1) : controls[0]);
        }
      }
    });

    const input = node('input', 'kl-search');
    input.type = 'search';
    input.placeholder = '搜索标题或用户名';
    input.setAttribute('aria-label', input.placeholder);
    input.autocomplete = 'off';
    input.spellcheck = false;
    const results = node('div', 'kl-results');
    results.setAttribute('aria-live', 'polite');
    function changeSearch(event) {
      if (!event.isTrusted || disposed || displayedStatus !== 'ready' || (busy && !editing)) return;
      search = input.value;
      relayCard = false;
      editing = true;
      version++;
      scene++;
      clearTimeout(timer);
      results.replaceChildren();
      if (event.isComposing) return;
      if (search) timer = setTimeout(() => query(intent), 250);
      else query(intent);
    }
    input.addEventListener('input', changeSearch);
    input.addEventListener('compositionend', changeSearch);

    function button(label, action, className = 'kl-action') {
      const el = node('button', className, label);
      const active = scene;
      el.type = 'button';
      el.addEventListener('click', event => {
        if (event.isTrusted && !disposed && !busy && active === scene) action();
      });
      return el;
    }
    function focus(el) { el?.focus({ preventScroll: true }); }
    async function request(op, params) {
      if (op === 'retry') {
        intent = 'fill';
        search = '';
        relayCard = true;
      }
      if (op === 'webTotp' || op === 'unlockWebTotp') render({ status: 'webTotpUploading' });
      const pending = ++version;
      busy = op !== 'webTotp' && op !== 'unlockWebTotp';
      panel.setAttribute('aria-busy', 'true');
      let next;
      try { next = await options[op](params); }
      catch { next = { status: 'offline' }; }
      if (pending === version && !disposed) {
        if (op === 'cancelPairing' && next?.status === 'offline') next = { ...next, pairingId: params.pairingId };
        render(next);
      }
    }
    function closeMenu() {
      if (priorFocus?.isConnected) focus(priorFocus);
      options.close();
    }
    function release(params) { return request('release', params); }
    function notice(title, text) {
      const box = node('div', 'kl-notice');
      box.setAttribute('role', 'status');
      box.append(node('strong', 'kl-state-title', title));
      if (text) box.append(node('p', 'kl-description', text));
      body.append(box);
    }
    function actions(...items) {
      const row = node('div', 'kl-actions');
      row.append(...items);
      body.append(row);
    }
    function webTotpAction() {
      if (options.surface === 'popup' && options.webTotp) {
        actions(button('识别当前页二维码', () => request('webTotp'), 'kl-primary'));
      }
    }
    function query(nextIntent) {
      intent = nextIntent;
      return request('query', search ? { intent, search } : { intent });
    }
    function card(entry, view) {
      scene++;
      displayedStatus = 'card';
      relayCard = false;
      body.replaceChildren();
      notice(`${entry.title} · 验证码`, entry.username);
      const fill = button('填写验证码', () => release({ entryToken: entry.entryToken, intent: 'fill' }), 'kl-primary');
      const copy = button('复制验证码', () => query('copyTotp'), 'kl-action kl-copy');
      actions(fill, copy, button('切换账号', () => render(view)));
      webTotpAction();
      focus(fill);
    }
    function show(view) {
      intent = 'fill';
      search = '';
      editing = false;
      relayCard = true;
      render(view);
    }
    function render(view) {
      if (disposed) return;
      pendingPairingId = view?.status === 'pairing' ? view.pairingId : undefined;
      if (pendingPairingId && lastPairingResult?.pairingId === pendingPairingId) {
        view = { ...view, status: lastPairingResult.status };
        pendingPairingId = undefined;
      }
      version++;
      scene++;
      busy = false;
      panel.setAttribute('aria-busy', 'false');
      clearTimeout(timer);
      const keepSearch = editing && displayedStatus === 'ready' && view?.status === 'ready';
      editing = false;
      displayedStatus = view?.status;
      if (!keepSearch) body.replaceChildren();
      if (view?.status !== 'ready') {
        results.replaceChildren();
        input.value = '';
        search = '';
      }
      if (view?.appearance) applyAppearance(theme, view.appearance);
      if (view?.origin !== undefined) origin = view.origin;
      if (view?.fieldSet !== undefined) fieldSet = view.fieldSet;
      heading.textContent = intent === 'copyTotp' ? '选择账号以复制验证码' : (fieldNames[fieldSet] ? `填写${fieldNames[fieldSet]}` : 'Keelune');
      source.textContent = origin || '';
      let first = close;
      switch (view?.status) {
        case 'ready': {
          if (!keepSearch) {
            input.value = search;
            body.append(input, results);
          }
          results.replaceChildren();
          const candidates = Array.isArray(view.candidates) ? view.candidates : [];
          if (relayCard && fieldSet === 'totp' && intent === 'fill' && view.relayEntryToken) {
            const entry = candidates.find(item => item.hasTotp && item.entryToken === view.relayEntryToken);
            if (entry) { card(entry, view); return; }
          }
          let lastGroup;
          for (const entry of candidates) {
            if (fieldSet === 'totp' && !entry.hasTotp) continue;
            const row = button('', () => {
              if (fieldSet === 'totp' && intent === 'fill') card(entry, view);
              else release({ entryToken: entry.entryToken, intent });
            }, 'kl-candidate');
            const avatar = node('span', 'kl-avatar', Array.from(entry.title || '')[0] || 'K');
            avatar.setAttribute('aria-hidden', 'true');
            const summary = node('span', 'kl-summary');
            summary.append(node('strong', 'kl-title', entry.title), node('small', 'kl-username', entry.username));
            row.append(avatar, summary);
            const group = entry.entryToken === view.relayEntryToken ? '刚选账号' :
              ({ host: '匹配主机名', site: '同一注册域名', manual: '手动搜索结果' })[entry.matchLevel];
            if (group && group !== lastGroup) results.append(node('small', 'kl-group', group));
            lastGroup = group;
            results.append(row);
            if (first === close) first = row;
          }
          if (first === close) {
            results.append(node('p', 'kl-description', search ? '没有搜索结果' : '没有匹配的账号'));
            first = input;
          }
          break;
        }
        case 'confirmation': {
          notice('核对接收信息的网站');
          if (view.topOrigin && view.topOrigin !== view.targetOrigin) {
            body.append(node('small', 'kl-group', '顶层来源'), node('bdi', 'kl-destination', view.topOrigin));
          }
          body.append(node('small', 'kl-group', '目标来源'));
          const destination = node('bdi', 'kl-destination', view.targetOrigin);
          destination.dir = 'ltr';
          body.append(destination);
          first = button('取消', closeMenu);
          const verb = view.intent === 'copyTotp' ? '复制' : '填写';
          actions(first, button(`确认${verb}`, () => release({
            entryToken: view.entryToken, intent: view.intent, confirmationToken: view.confirmationToken,
          }), 'kl-primary'));
          break;
        }
        case 'webTotpUploading':
          notice('正在识别二维码…');
          panel.setAttribute('aria-busy', 'true');
          first = button('取消识别', () => request('cancelWebTotp'));
          actions(first);
          break;
        case 'webTotpPending':
          notice('请在 Keelune 主窗口确认保存');
          first = button('取消', () => request('cancelWebTotp'));
          actions(first);
          break;
        case 'webTotpLocked':
          notice('密码库已锁定');
          first = button('打开 Keelune', () => request('unlockWebTotp'), 'kl-primary');
          actions(first, button('取消', () => request('cancelWebTotp')));
          break;
        case 'webTotpSaved':
          notice(view.filled ? '已保存并填入验证码' : '已保存到密码库',
            view.filled ? undefined : '可在条目详情中查看或复制验证码。');
          first = button('完成', closeMenu, 'kl-primary');
          actions(first);
          break;
        case 'webTotpError': {
          const uncertain = view.code === 'readbackUncertain';
          const blocked = ['readOnly', 'draftActive', 'saveBlocked'].includes(view.code);
          const messages = {
            multipleQrCodes: '不支持多个二维码。',
            unsupportedHotp: '不支持 HOTP 验证码。',
            readbackUncertain: '无法确认保存结果，未填入验证码。',
            readOnly: '密码库为只读，无法保存。',
            draftActive: '有未保存的编辑草稿，请先处理。',
            saveBlocked: '上次保存尚未恢复，请先处理。',
          };
          notice(uncertain ? '保存结果待确认' : blocked ? '无法保存验证码' : '无法识别二维码', messages[view.code]);
          first = button('取消', () => request('cancelWebTotp'));
          if (!uncertain && !blocked && options.surface === 'popup' && options.webTotp) {
            actions(first, button('重新识别', () => request('webTotp'), 'kl-primary'));
          } else actions(first);
          break;
        }
        case 'connecting': notice('正在连接 Keelune…', ''); break;
        case 'unpaired':
          notice('Chrome 扩展尚未连接', '发起请求后，请在 Keelune 中允许连接。');
          first = button('连接 Keelune', () => request('retry', { pair: true }), 'kl-primary');
          actions(first);
          break;
        case 'pairing':
          notice('请在 Keelune 中允许连接');
          if (pendingPairingId) {
            first = button('取消连接请求', () => request('cancelPairing', { pairingId: view.pairingId }));
            actions(first);
          }
          break;
        case 'paired':
          notice('Chrome 扩展已连接');
          first = button('查看账号', () => request('retry'), 'kl-primary');
          actions(first);
          break;
        case 'locked':
          notice('密码库已锁定');
          first = button('打开 Keelune', () => request('unlock'), 'kl-primary');
          actions(first);
          break;
        case 'offline':
          if (view.pairingId) notice('连接未获允许或已断开。');
          else notice('无法连接到 Keelune', '请打开 Keelune 后重试。');
          first = button('重试连接', () => request('retry', { pair: true }));
          actions(first);
          break;
        case 'revoked':
          notice('连接授权已撤销', '发起新请求后，请在 Keelune 中允许连接。');
          first = button('重新连接', () => request('retry', { pair: true }), 'kl-primary');
          actions(first);
          break;
        case 'unsupported': notice('此页面不支持填充'); break;
        case 'busy':
          notice('Keelune 正忙');
          first = button('重试', () => request('retry'));
          actions(first);
          break;
        case 'denied': notice('已阻止填充', 'Keelune 未授权此次操作。'); break;
        case 'cancelled': notice('本次请求已取消', '请重新打开菜单。'); break;
        case 'copied': notice('已复制验证码', ''); break;
        case 'filled': notice('已填写', ''); break;
        default: notice('自动填充未就绪', '请在 Keelune 设置中检查浏览器连接。');
      }
      if (!view?.status?.startsWith('webTotp')) webTotpAction();
      if (!keepSearch) focus(first);
    }
    function destroy() {
      disposed = true;
      version++;
      clearTimeout(timer);
      input.value = '';
      results.replaceChildren();
      body.replaceChildren();
      panel.remove();
    }
    function pairingEnded(result) {
      lastPairingResult = result;
      if (pendingPairingId === result.pairingId) show(result);
    }
    return { show, destroy, pairingEnded };
  }
  globalThis.KeeluneUI = Object.freeze({ mount, applyAppearance });
})();
