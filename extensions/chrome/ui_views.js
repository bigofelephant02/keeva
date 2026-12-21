(() => {
  'use strict';
  const fieldNames = { username: '用户名', password: '密码', usernamePassword: '用户名和密码', totp: '验证码' };
  const matchLabels = { host: '精确匹配', site: '同注册域名', manual: '手动搜索结果' };
  const webTotpErrors = {
    unsupported: '当前页面不支持绑定验证码',
    unavailable: '验证码服务暂不可用',
    busy: '正在处理，请稍后重试',
    denied: '没有权限绑定验证码',
    cancelled: '已取消绑定',
    timeout: '请求已超时，请重新发起绑定',
    readOnly: '密码库为只读，无法保存',
    draftActive: '有未保存的编辑草稿，请先处理',
    saveBlocked: '上次保存尚未恢复，请先处理',
    invalidUpload: '无法读取此二维码图片',
    tooLarge: '图片过大，请缩小后重试',
    unsupportedFormat: '无法读取此二维码图片',
    invalidImage: '无法读取此二维码图片',
    noQrFound: '未识别到二维码',
    notOtpAuth: '不是验证码二维码',
    unsupportedHotp: '不支持 HOTP 验证码',
    multipleQrCodes: '不支持多个二维码',
    invalidConfig: '验证码配置无效',
    saveFailed: '保存失败，修改未保存',
    readbackUncertain: '无法确认保存结果，未填入验证码',
  };
  const webTotpErrorGroups = [
    { codes: new Set(['readbackUncertain']), title: '保存结果待确认', retry: false },
    { codes: new Set(['readOnly', 'draftActive', 'saveBlocked']), title: '无法保存验证码', retry: false },
    { codes: new Set(['saveFailed']), title: '无法保存验证码', retry: true },
    { codes: new Set(['busy']), title: 'Keeva 正忙', retry: true },
    { codes: new Set(['denied', 'unsupported']), title: '无法绑定验证码', retry: false },
    { codes: new Set(['timeout', 'unavailable']), title: '无法绑定验证码', retry: true },
    {
      codes: new Set([
        'noQrFound', 'notOtpAuth', 'invalidConfig', 'tooLarge',
        'unsupportedFormat', 'invalidImage', 'invalidUpload', 'unsupportedHotp', 'multipleQrCodes',
      ]),
      title: '无法识别二维码',
      retry: true,
    },
  ];
  const webTotpSpecs = {
    webTotpUploading: { title: '正在识别二维码…', busy: true, buttons: [['取消识别', 'cancelWebTotp']] },
    webTotpUnlocking: { title: '正在等待 Keeva 解锁…', busy: true, buttons: [['取消', 'cancelWebTotp']] },
    webTotpPending: { title: '请在 Keeva 主窗口确认保存', icon: 'qr', buttons: [['取消', 'cancelWebTotp']] },
    webTotpLocked: {
      title: '密码库已锁定',
      tone: 'warning', icon: 'lock',
      buttons: [['打开 Keeva', 'unlockWebTotp', 'kl-primary'], ['取消', 'cancelWebTotp']],
    },
  };
  const statusSpecs = {
    appNotRunning: {
      title: 'Keeva 未启动', tone: 'info', icon: 'power',
      buttons: [['启动 Keeva', 'retry', { pair: true, launch: true }, 'kl-primary']],
    },
    serviceDisabled: {
      title: '浏览器填充未开启', text: '请在 Keeva 设置中开启自动填充',
      tone: 'warning', icon: 'warning',
      buttons: [
        ['打开 Keeva', 'retry', { pair: true, launch: true }, 'kl-primary'],
        ['重试', 'retry', { pair: true }],
      ],
    },
    hostMissing: {
      title: '未找到 Keeva', text: '请先安装 Keeva 桌面应用',
      tone: 'warning', icon: 'warning',
      buttons: [['重试', 'retry', { pair: true }]],
    },
    unpaired: {
      title: 'Chrome 扩展尚未连接',
      tone: 'warning', icon: 'key',
      text: '发起后请在 Keeva 中允许连接',
      button: ['连接 Keeva', 'retry', { pair: true }, 'kl-primary'],
    },
    paired: { title: 'Chrome 扩展已连接', tone: 'success', icon: 'check', button: ['查看账号', 'retry', undefined, 'kl-primary'] },
    locked: { title: '密码库已锁定', tone: 'warning', icon: 'lock', button: ['打开 Keeva', 'unlock', undefined, 'kl-primary'] },
    revoked: {
      title: '连接授权已撤销',
      tone: 'warning', icon: 'key',
      text: '重新发起后请在 Keeva 中允许连接',
      button: ['重新连接', 'retry', { pair: true }, 'kl-primary'],
    },
    hostChanged: {
      title: 'Keeva 主机身份已变更',
      text: '仅在重装或重置 Keeva 后继续，否则请勿重新配对',
      tone: 'warning', icon: 'warning',
      button: ['重置并重新配对', 'retry', { pair: true, resetHost: true }, 'kl-danger'],
    },
    busy: { title: 'Keeva 正忙', button: ['重试', 'retry'] },
    denied: { title: '已阻止填充', text: 'Keeva 未允许此次填充请求', tone: 'error', icon: 'error' },
    reloadRequired: {
      title: '请刷新当前页面',
      text: '此页面在扩展就绪前已打开，刷新后即可自动填充',
      tone: 'warning',
      icon: 'warning',
    },
    cancelled: { title: '本次请求已取消', text: '请重新打开菜单' },
    copied: { title: '已复制验证码', text: '已复制验证码，稍后自动清除', tone: 'success', icon: 'check' },
    filled: { title: '已填写', tone: 'success', icon: 'check' },
  };
  const fallbackStatusSpec = { title: '自动填充未就绪', text: '请在 Keeva 设置中检查自动填充' };

  function createNode(doc, tag, className, text) {
    const el = doc.createElement(tag);
    el.className = className;
    if (typeof text === 'string') el.textContent = text;
    return el;
  }

  function focusElement(el) {
    el?.focus({ preventScroll: true });
  }

  const iconPaths = {
    power: 'M12 3v9M6.8 6.8a8 8 0 1 0 10.4 0',
    close: 'M6 6l12 12M18 6L6 18',
    search: 'M21 21l-5-5M18 10a8 8 0 1 1-16 0 8 8 0 0 1 16 0',
    key: 'M14 8a5 5 0 1 1-4 8l-5 5H2v-3l5-5a5 5 0 0 1 7-5Z',
    lock: 'M7 10V7a5 5 0 0 1 10 0v3M5 10h14v11H5z',
    check: 'M5 12l4 4L19 6',
    warning: 'M12 3L2 21h20L12 3ZM12 9v5M12 17h.01',
    error: 'M12 3a9 9 0 1 0 0 18 9 9 0 0 0 0-18ZM12 7v6M12 17h.01',
    clock: 'M12 3a9 9 0 1 0 0 18 9 9 0 0 0 0-18ZM12 7v5l3 2',
    qr: 'M3 3h6v6H3zM15 3h6v6h-6zM3 15h6v6H3zM15 15h3v3h3v3h-6z',
  };

  function createIcon(doc, name) {
    const node = tag => doc.createElementNS
      ? doc.createElementNS('http://www.w3.org/2000/svg', tag)
      : doc.createElement(tag);
    const svg = node('svg');
    svg.setAttribute('class', 'kl-icon');
    svg.setAttribute('viewBox', '0 0 24 24');
    svg.setAttribute('aria-hidden', 'true');
    svg.setAttribute('fill', 'none');
    svg.setAttribute('stroke', 'currentColor');
    svg.setAttribute('stroke-width', '1.75');
    svg.setAttribute('stroke-linecap', 'round');
    svg.setAttribute('stroke-linejoin', 'round');
    const path = node('path');
    path.setAttribute('d', iconPaths[name] || iconPaths.lock);
    svg.append(path);
    return svg;
  }

  function appendNotice(doc, body, title, text, { tone = 'info', icon = 'lock' } = {}) {
    const box = createNode(doc, 'div', 'kl-notice');
    box.dataset.tone = tone;
    box.setAttribute('role', 'status');
    const mark = createNode(doc, 'span', 'kl-state-icon');
    mark.append(createIcon(doc, icon));
    box.append(mark, createNode(doc, 'strong', 'kl-state-title', title));
    if (text) box.append(createNode(doc, 'p', 'kl-description', text));
    body.append(box);
  }

  function appendActions(doc, body, ...items) {
    const row = createNode(doc, 'div', 'kl-actions');
    row.append(...items);
    body.append(row);
    return row;
  }

  function resolveWaitingText(op, status, params) {
    if (op === 'unlock') return '正在等待 Keeva 解锁…';
    if (params?.launch) return status === 'serviceDisabled' ? '正在打开 Keeva…' : '正在启动 Keeva…';
    if (params?.pair) return '正在连接 Keeva…';
    if (status === 'paired') return '正在获取账号…';
    return '正在重试…';
  }

  function appendWaiting(doc, body, text) {
    const row = createNode(doc, 'div', 'kl-loading');
    row.setAttribute('role', 'status');
    const spinner = createNode(doc, 'span', 'kl-spinner');
    spinner.setAttribute('aria-hidden', 'true');
    row.append(spinner, createNode(doc, 'span', 'kl-loading-text', text));
    body.append(row);
    return row;
  }

  function handlePanelKeydown(event, panel, onClose) {
    if (!event.isTrusted) return;
    event.stopPropagation();
    if (event.key === 'Escape') {
      event.preventDefault();
      onClose();
    } else if (['ArrowDown', 'ArrowUp', 'Home', 'End'].includes(event.key)) {
      const candidates = [...panel.querySelectorAll('button.kl-candidate')]
        .filter(el => el.className?.split(' ').includes('kl-candidate') && !el.disabled);
      if (!candidates.length) return;
      const active = panel.getRootNode().activeElement;
      const isInput = (active?.tagName || active?.tag || '').toLowerCase() === 'input';
      if (isInput && event.key !== 'ArrowDown') return;
      const index = candidates.indexOf(active);
      if (index === 0 && event.key === 'ArrowUp') {
        const input = [...panel.querySelectorAll('input:not(:disabled)')]
          .find(el => (el.tagName || el.tag || '').toLowerCase() === 'input' && !el.disabled);
        if (input) {
          event.preventDefault();
          focusElement(input);
          return;
        }
      }
      const next = event.key === 'Home' ? 0 : event.key === 'End' ? candidates.length - 1
        : index < 0 ? (event.key === 'ArrowUp' ? candidates.length - 1 : 0)
        : (index + (event.key === 'ArrowDown' ? 1 : -1) + candidates.length) % candidates.length;
      event.preventDefault();
      focusElement(candidates[next]);
    } else if (event.key === 'Tab') {
      const controls = [...panel.querySelectorAll('button:not(:disabled), input:not(:disabled)')];
      const active = panel.getRootNode().activeElement;
      if (active === (event.shiftKey ? controls[0] : controls.at(-1))) {
        event.preventDefault();
        focusElement(event.shiftKey ? controls.at(-1) : controls[0]);
      }
    }
  }

  function buildPanelShell(doc, container, options, handlers) {
    const panel = createNode(doc, 'section', 'kl-panel');
    const theme = container.closest?.('[data-kl-theme]') || panel;
    if (options.appearance || theme === panel) handlers.applyAppearance(theme, options.appearance);
    panel.setAttribute('role', 'dialog');
    panel.setAttribute('aria-label', 'Keeva 自动填充');
    const heading = createNode(doc, 'strong', 'kl-heading');
    const source = createNode(doc, 'bdi', 'kl-origin');
    source.dir = 'ltr';
    const brand = createNode(doc, 'img', 'kl-brand');
    brand.src = globalThis.KeevaAssets?.brandUrl || 'brand.png';
    brand.alt = '';
    const labels = createNode(doc, 'div', 'kl-labels');
    labels.append(heading, source);
    const close = createNode(doc, 'button', 'kl-close');
    close.append(createIcon(doc, 'close'));
    close.type = 'button';
    close.setAttribute('aria-label', '关闭菜单');
    close.addEventListener('click', (event) => { if (event.isTrusted) handlers.onClose(); });
    const header = createNode(doc, 'header', 'kl-header');
    header.append(brand, labels, close);
    const body = createNode(doc, 'div', 'kl-body');
    panel.append(header, body);
    container.append(panel);
    panel.addEventListener('keydown', (event) => {
      if (!handlers.isDisposed()) handlePanelKeydown(event, panel, handlers.onClose);
    });
    const input = createNode(doc, 'input', 'kl-search');
    input.type = 'search';
    input.placeholder = '搜索标题或用户名';
    input.setAttribute('aria-label', input.placeholder);
    input.autocomplete = 'off';
    input.spellcheck = false;
    input.addEventListener('input', handlers.onSearch);
    input.addEventListener('compositionend', handlers.onSearch);
    const searchBox = createNode(doc, 'div', 'kl-search-box');
    const searchIcon = createNode(doc, 'span', 'kl-search-icon');
    searchIcon.append(createIcon(doc, 'search'));
    const clearSearch = createNode(doc, 'button', 'kl-search-clear');
    clearSearch.type = 'button';
    clearSearch.setAttribute('aria-label', '清空搜索');
    clearSearch.append(createIcon(doc, 'close'));
    clearSearch.hidden = clearSearch.disabled = true;
    clearSearch.addEventListener('click', event => { if (event.isTrusted && !handlers.isDisposed()) handlers.onClearSearch(); });
    searchBox.append(searchIcon, input, clearSearch);
    const results = createNode(doc, 'div', 'kl-results');
    results.setAttribute('aria-live', 'polite');
    return { panel, theme, heading, source, close, body, input, searchBox, clearSearch, results };
  }

  function updateClearSearch({ input, clearSearch }) {
    clearSearch.hidden = clearSearch.disabled = !input.value;
  }

  function buildCandidateRow(doc, entry, buttonEl) {
    const rawTitle = entry.title?.trim() || '';
    const displayTitle = rawTitle || '（无标题）';
    const avatar = createNode(doc, 'span', 'kl-avatar', Array.from(rawTitle)[0] || 'K');
    avatar.setAttribute('aria-hidden', 'true');
    const summary = createNode(doc, 'span', 'kl-summary');
    summary.append(
      createNode(doc, 'strong', 'kl-title', displayTitle),
      createNode(doc, 'small', 'kl-username', entry.username),
    );
    buttonEl.append(avatar, summary);
    return buttonEl;
  }

  function resolveHeading(status, intent, fieldSet) {
    if (status?.startsWith('webTotp')) return '绑定网页验证码';
    if (!['ready', 'card', 'confirmation'].includes(status)) return 'Keeva';
    if (intent === 'copyTotp') return '选择账号以复制验证码';
    return fieldNames[fieldSet] ? `填写${fieldNames[fieldSet]}` : 'Keeva';
  }

  function resolveWebTotpSpec(view, canRetry) {
    if (webTotpSpecs[view.status]) return webTotpSpecs[view.status];
    if (view.status === 'webTotpSaved') {
      return {
        title: view.filled ? '已保存并填入验证码' : '已保存到密码库',
        tone: 'success', icon: 'check',
        text: view.filled ? undefined : '可在条目详情中查看',
        buttons: [['完成', 'close', 'kl-primary']],
      };
    }
    if (view.status !== 'webTotpError') return null;
    if (view.code === 'cancelled') return { title: '已取消绑定', buttons: [['关闭', 'close', 'kl-primary']] };
    const group = webTotpErrorGroups.find((item) => item.codes.has(view.code));
    const buttons = [['取消', 'cancelWebTotp']];
    if (group?.retry && canRetry) buttons.push(['重新识别', 'webTotp', 'kl-primary']);
    return {
      title: group?.title || '无法绑定验证码',
      tone: 'error', icon: 'error',
      text: webTotpErrors[view.code],
      buttons,
    };
  }

  function resolveStatusSpec(view, pendingPairingId, host) {
    if (view?.status === 'unsupported') {
      return host.canWebTotp() && host.pageCanWebTotp
        ? { title: '当前页没有可填充的登录表单' }
        : { title: '此页面不支持填充', text: '仅支持普通网页（http/https）' };
    }
    if (view?.status === 'pairing') {
      return {
        title: '请在 Keeva 中允许连接',
        button: pendingPairingId ? ['取消连接请求', 'cancelPairing', { pairingId: view.pairingId }] : undefined,
      };
    }
    if (view?.status === 'offline') {
      return {
        title: view.pairingId ? '连接未获允许或已断开' : '无法连接到 Keeva',
        text: view.pairingId ? undefined : '请打开 Keeva 后重试',
        tone: 'error', icon: 'error',
        button: ['重试连接', 'retry', { pair: true }],
      };
    }
    return statusSpecs[view?.status] || fallbackStatusSpec;
  }

  function renderCardView(host, entry, view) {
    appendNotice(host.doc, host.dom.body, `${entry.title?.trim() || '（无标题）'} · 验证码`, entry.username, { icon: 'clock' });
    const fill = host.button('填写验证码', () => host.request('release', { entryToken: entry.entryToken, intent: 'fill' }), 'kl-primary');
    const copy = host.button('复制验证码', () => host.request('release', { entryToken: entry.entryToken, intent: 'copyTotp' }), 'kl-action kl-copy');
    appendActions(host.doc, host.dom.body, fill, copy, host.button('切换账号', () => host.render(view)));
    return fill;
  }

  function renderReadyView(host, view, state) {
    const { body, input, searchBox, results, close } = host.dom;
    if (!state.keepSearch) {
      input.value = state.search;
      body.append(searchBox, results);
    }
    updateClearSearch(host.dom);
    results.replaceChildren();
    const candidates = Array.isArray(view.candidates) ? view.candidates : [];
    if (state.relayCard && state.fieldSet === 'totp' && state.intent === 'fill' && view.relayEntryToken) {
      const entry = candidates.find((item) => item.hasTotp && item.entryToken === view.relayEntryToken);
      if (entry) { host.showCard(entry, view); return null; }
    }
    let first = close;
    let lastGroup;
    for (const entry of candidates) {
      if (state.fieldSet === 'totp' && !entry.hasTotp) continue;
      const row = buildCandidateRow(host.doc, entry, host.button('', () => {
        host.selectedEntry = entry;
        if (state.fieldSet === 'totp' && state.intent === 'fill') host.showCard(entry, view);
        else host.request('release', { entryToken: entry.entryToken, intent: state.intent });
      }, 'kl-candidate'));
      const group = entry.entryToken === view.relayEntryToken ? '刚选账号' : matchLabels[entry.matchLevel];
      if (group && group !== lastGroup) results.append(createNode(host.doc, 'small', 'kl-group', group));
      lastGroup = group;
      results.append(row);
      if (first === close) first = row;
    }
    if (first === close) {
      results.append(createNode(host.doc, 'p', 'kl-description', state.search ? '没有搜索结果' : '没有匹配的账号'));
      return input;
    }
    return first;
  }

  function renderConfirmationView(host, view) {
    const { body } = host.dom;
    const title = host.selectedEntry?.title?.trim() || '（无标题）';
    const action = view.intent === 'copyTotp' ? '复制验证码' : `填写${fieldNames[host.fieldSet] || '登录信息'}`;
    appendNotice(host.doc, body, '确认接收网站', `${title} · ${action}`, { tone: 'warning', icon: 'warning' });
    const origins = createNode(host.doc, 'dl', 'kl-origins');
    const addOrigin = (label, value) => {
      const destination = createNode(host.doc, 'dd', 'kl-destination', value);
      destination.dir = 'ltr';
      origins.append(createNode(host.doc, 'dt', 'kl-group', label), destination);
    };
    if (view.topOrigin && view.topOrigin !== view.targetOrigin) addOrigin('当前页面来源', view.topOrigin);
    addOrigin('目标表单来源', view.targetOrigin);
    body.append(origins);
    const cancel = host.button('取消', () => host.closeMenu());
    const verb = view.intent === 'copyTotp' ? '复制' : '填写';
    const confirm = host.button(`确认${verb}`, () => host.request('release', {
      entryToken: view.entryToken, intent: view.intent, confirmationToken: view.confirmationToken,
    }), 'kl-primary');
    appendActions(host.doc, body, cancel, confirm);
    return cancel;
  }

  function renderWebTotpView(host, spec) {
    if (spec.busy) {
      host.dom.panel.setAttribute('aria-busy', 'true');
      appendWaiting(host.doc, host.dom.body, spec.title);
    } else {
      appendNotice(host.doc, host.dom.body, spec.title, spec.text, spec);
    }
    const buttons = spec.buttons.map(([label, op, className]) =>
      host.button(label, () => (op === 'close' ? host.closeMenu() : host.request(op)), className));
    appendActions(host.doc, host.dom.body, ...buttons);
    return buttons[0];
  }

  function renderStatusView(host, view, pendingPairingId) {
    if (view?.status === 'connecting') {
      host.dom.panel.setAttribute('aria-busy', 'true');
      appendWaiting(host.doc, host.dom.body, '正在连接 Keeva…');
      return host.dom.close;
    }
    const spec = resolveStatusSpec(view, pendingPairingId, host);
    appendNotice(host.doc, host.dom.body, spec.title, spec.text, spec);
    const specs = spec.buttons || (spec.button ? [spec.button] : []);
    if (!specs.length) return host.dom.close;
    const buttons = specs.map(([label, op, params, className]) =>
      host.button(label, () => host.request(op, params), className));
    appendActions(host.doc, host.dom.body, ...buttons);
    return buttons[0];
  }

  globalThis.KeevaUIViews = Object.freeze({
    focusElement,
    updateClearSearch,
    appendWaiting,
    buildPanelShell,
    resolveHeading,
    resolveWaitingText,
    resolveWebTotpSpec,
    renderCardView,
    renderReadyView,
    renderConfirmationView,
    renderWebTotpView,
    renderStatusView,
  });
})();
