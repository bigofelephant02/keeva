(function () {
  var REPO = 'iamdennisme/keeva';
  var RELEASES_URL = 'https://github.com/' + REPO + '/releases';
  var LATEST_API = 'https://api.github.com/repos/' + REPO + '/releases/latest';

  var I18N = {
    zh: {
      'meta.title': 'Keeva · 本地优先的跨平台 KeePass 密码管理器',
      'meta.description':
        'Keeva 是一款本地优先、跨平台的 KeePass KDBX 4.0 / 4.1 密码管理器。采用零 unsafe Rust 核心与 Flutter 界面，支持 macOS、Windows、Android 与 Chrome 扩展。',
      'a11y.skip': '跳转到正文',
      'nav.features': '特性',
      'nav.showcase': '预览',
      'nav.security': '安全',
      'nav.architecture': '架构',
      'nav.download': '下载',
      'nav.cta': '下载',
      'hero.eyebrow': 'KDBX 4.0 & 4.1 · Rust 核心 · Apache-2.0',
      'hero.title': '你的密码库，只属于你。',
      'hero.lead':
        '本地优先、跨平台的 KeePass KDBX 4.0 与 4.1 密码管理器。共享零 unsafe Rust 核心与 Flutter 液态玻璃界面，在 macOS、Windows、Android 与 Chrome 间安全一致地管理凭据。',
      'hero.cta.download': '下载 Keeva',
      'hero.cta.github': 'GitHub 源码',
      'hero.cta.os.macos': '下载 macOS 版',
      'hero.cta.os.windows': '下载 Windows 版',
      'hero.cta.os.android': '下载 Android 版',
      'hero.plat.macos': 'macOS 15+',
      'hero.plat.windows': 'Windows 11',
      'hero.plat.android': 'Android 12+',
      'hero.plat.chrome': 'Chrome 扩展',
      'hero.imgLightAlt': 'Keeva 浅色模式桌面端与 Android 移动端界面',
      'hero.imgDarkAlt': 'Keeva 深色模式桌面端与 Android 移动端界面',
      'features.kicker': '核心能力',
      'features.title': '为日常可靠而设计',
      'features.subtitle': '完整兼容 KeePass 生态标准，兼顾本地掌控力、多端同步与原生交互体验。',
      'feat.1.title': '标准 KDBX 无损编辑',
      'feat.1.desc':
        '支持 KDBX 4.0 / 4.1 嵌套分组、多标签、中文拼音检索与历史版本。保存时保留未知字段、UUID 与自定义图标，无法保证无损往返时阻断写入。',
      'feat.2.title': '本机与远端同步',
      'feat.2.desc':
        '同一面板管理本机 .kdbx、WebDAV 与 Dropbox。全程强制 HTTPS 与冲突校验（ETag / rev），断网时自动回退至加密只读缓存。',
      'feat.3.title': '硬件快速解锁',
      'feat.3.desc':
        '支持 XML v1/v2、二进制与 SHA-256 密钥文件及 .keyx 生成。接入 Touch ID、Android Keystore 生物识别与 Windows Hello / TPM。',
      'feat.4.title': '自动填充与通行密钥',
      'feat.4.desc':
        'Chrome 扩展通过 Rust/WASM Noise 本地加密配对并支持 WebAuthn 通行密钥；Android 集成 AutofillService 与 CredentialProviderService（Android 14+）。',
      'feat.5.title': 'TOTP 与密码生成',
      'feat.5.desc':
        '兼容 RFC 6238 otpauth:// 与 KeePassXC otp 字段，支持屏幕、图片及网页扫码绑定；内置 CSPRNG 随机密码与易记短语生成器。',
      'feat.6.title': '液态玻璃多主题',
      'feat.6.desc':
        '六套液态玻璃配色覆盖浅色与深色模式，提供标准材质与四套图标包切换，兼顾高对比度与跨端统一视觉节奏。',
      'showcase.kicker': '界面预览',
      'showcase.title': '通透秩序，一目了然',
      'showcase.subtitle': '从桌面三栏工作区到移动端单手操作，围绕高频读取与安全编辑打磨细节。',
      'showcase.tab.themes': '液态玻璃主题',
      'showcase.tab.workflow': '高频安全工作流',
      'showcase.tab.mobile': 'Android 移动端',
      'showcase.alt.themes': 'Keeva 六套液态玻璃主题预览',
      'showcase.alt.workflow': '硬件快速解锁、远端密码库浏览与密码生成器界面',
      'showcase.alt.mobile': 'Keeva Android 移动端界面预览',
      'showcase.cap.themes':
        '六套液态玻璃配色主题覆盖浅色与深色模式，并支持标准材质与四套图标包切换。',
      'showcase.cap.workflow':
        '硬件快速解锁与密钥文件、本机 / WebDAV / Dropbox 统一密码库浏览，以及内置 CSPRNG 密码生成器。',
      'showcase.cap.mobile':
        '响应式 Android 移动端界面，支持生物识别快速解锁、TOTP 验证码与通行密钥摘要。',
      'security.kicker': '安全设计',
      'security.title': '安全是架构前提，不是附加功能',
      'security.subtitle': '每一次写入、解锁与回调都由 Rust 状态机强制校验，避免竞态与静默覆写。',
      'sec.1.title': '写前核验，写后读回',
      'sec.1.desc':
        '保存前校验来源身份与内容哈希以阻断外部覆写；完成原子替换与刷盘后，Rust 重新读回并解密通过才报告成功，不确定结果触发核对而非盲目重试。',
      'sec.2.title': '零残留内存清零',
      'sec.2.desc':
        '手动锁定、切库、空闲超时、系统锁屏或退出时，通过 Zeroizing 清零内存草稿与已解码秘密，并递增 epoch 与 generation 丢弃过期回调。',
      'sec.3.title': '防截屏与剪贴板所有权',
      'sec.3.desc':
        '敏感剪贴板写入附带所有权令牌，定时清除只删除 Keeva 写入的内容；各端开启系统级防截屏与安全输入保护，阻止屏幕捕获。',
      'sec.4.title': '零遥测、零追踪',
      'sec.4.desc':
        'Keeva 不包含任何遥测上报或第三方统计。诊断日志默认关闭，仅写本地文件，并按白名单对所有输出字段严格脱敏。',
      'arch.kicker': '清晰分层',
      'arch.title': '一套核心，四端原生',
      'arch.subtitle': '依赖严格单向流动。核心业务不碰平台 API，原生宿主不持有密码库状态。',
      'arch.ui.name': 'Flutter UI 呈现层',
      'arch.ui.desc': '负责页面、导航与未提交输入，不包含业务规则或网络请求',
      'arch.facade.name': 'Rust 门面与共享 HTTPS 层',
      'arch.facade.desc': '唯一 FRB 绑定出口，后台线程经系统证书校验访问 WebDAV 与 Dropbox',
      'arch.core.name': 'Rust 核心引擎',
      'arch.core.desc': 'KDBX 4.0 / 4.1 编解码、业务规则、会话状态机与 epoch 撤销',
      'arch.platform.name': '平台契约层',
      'arch.platform.desc': '无状态原子能力与跨端合约测试，约束各端行为一致',
      'arch.note': '全部远端密码库请求仅在 Rust 后台线程执行，URL、OAuth 令牌与密文缓冲区不跨越 Dart FFI。',
      'dl.kicker': '获取 Keeva',
      'dl.title': '选择你的平台',
      'dl.subtitle': '开源免费，安装包由 GitHub Actions 自动构建并附带 SHA-256 校验清单。',
      'dl.pill': 'GitHub Releases',
      'dl.pillLatest': '最新版本 {tag}',
      'dl.recommended': '推荐',
      'dl.macos.req': 'Apple 芯片 arm64 · macOS 15.0+',
      'dl.macos.btn': '下载 DMG',
      'dl.windows.req': 'x64 · Windows 11 22H2+',
      'dl.windows.btn': '下载安装包',
      'dl.android.req': 'arm64-v8a · Android 12 / API 31+',
      'dl.android.btn': '下载 APK',
      'dl.chrome.name': 'Chrome 扩展',
      'dl.chrome.req': '桌面版 Chrome · 本地 Noise 桥接',
      'dl.chrome.btn': '下载 ZIP',
      'dl.note.pre': '下载后请使用发布页的 ',
      'dl.note.post':
        ' 核对文件完整性。Chrome 扩展解压后在 chrome://extensions 开启开发者模式并选择“加载已解压的扩展程序”，本地桥接需在同一台电脑安装 Keeva 桌面版。',
      'footer.copy': 'Keeva · 源代码采用 Apache-2.0 许可证开源',
      'footer.privacy': '隐私政策',
      'footer.security': '安全报告',
      'footer.license': '许可证',
      'footer.issues': '反馈问题',
      'aria.themeToDark': '切换深色模式',
      'aria.themeToLight': '切换浅色模式',
      'aria.langSwitch': 'Switch to English',
    },
    en: {
      'meta.title': 'Keeva · Local-first Cross-Platform KeePass Password Manager',
      'meta.description':
        'Keeva is a local-first, cross-platform KeePass KDBX 4.0 / 4.1 password manager powered by a zero-unsafe Rust core and Flutter UI for macOS, Windows, Android, and Chrome.',
      'a11y.skip': 'Skip to content',
      'nav.features': 'Features',
      'nav.showcase': 'Preview',
      'nav.security': 'Security',
      'nav.architecture': 'Architecture',
      'nav.download': 'Download',
      'nav.cta': 'Download',
      'hero.eyebrow': 'KDBX 4.0 & 4.1 · Rust Core · Apache-2.0',
      'hero.title': 'Your vault, entirely yours.',
      'hero.lead':
        'A local-first, cross-platform KeePass KDBX 4.0 and 4.1 password manager. One zero-unsafe Rust core with a Liquid Glass Flutter interface across macOS, Windows, Android, and Chrome.',
      'hero.cta.download': 'Download Keeva',
      'hero.cta.github': 'View on GitHub',
      'hero.cta.os.macos': 'Download for macOS',
      'hero.cta.os.windows': 'Download for Windows',
      'hero.cta.os.android': 'Download for Android',
      'hero.plat.macos': 'macOS 15+',
      'hero.plat.windows': 'Windows 11',
      'hero.plat.android': 'Android 12+',
      'hero.plat.chrome': 'Chrome Extension',
      'hero.imgLightAlt': 'Keeva light mode desktop and Android interface',
      'hero.imgDarkAlt': 'Keeva dark mode desktop and Android interface',
      'features.kicker': 'Capabilities',
      'features.title': 'Built for daily reliability',
      'features.subtitle':
        'Full compatibility with the KeePass standard, combining local ownership, remote sync, and native ergonomics.',
      'feat.1.title': 'Lossless KDBX 4.0 & 4.1',
      'feat.1.desc':
        'Nested groups, multi-tag filters, Pinyin search, and entry version history. Unknown fields, UUIDs, and custom icons are preserved, blocking writes if lossless round-trip cannot be guaranteed.',
      'feat.2.title': 'Local, WebDAV & Dropbox',
      'feat.2.desc':
        'Browse local .kdbx files alongside WebDAV and Dropbox in one picker. Strict HTTPS and conflict checks (ETag / rev), with encrypted read-only offline caching.',
      'feat.3.title': 'Hardware Quick Unlock',
      'feat.3.desc':
        'Supports XML v1/v2, binary, and SHA-256 keyfiles plus .keyx generation. Integrates Touch ID, Android Keystore biometrics, and Windows Hello / TPM.',
      'feat.4.title': 'Autofill & Passkeys',
      'feat.4.desc':
        'The Chrome extension pairs locally over Rust/WASM Noise encryption with WebAuthn passkey support. Android integrates AutofillService and CredentialProviderService (Android 14+).',
      'feat.5.title': 'TOTP & Generator',
      'feat.5.desc':
        'Parses RFC 6238 otpauth:// URIs and KeePassXC otp fields via screen, image, or webpage QR scan, alongside a built-in CSPRNG password and passphrase generator.',
      'feat.6.title': 'Liquid Glass Design',
      'feat.6.desc':
        'Six Liquid Glass color palettes across light and dark modes, with selectable standard material and four icon packs built for clarity and contrast.',
      'showcase.kicker': 'Preview',
      'showcase.title': 'Calm clarity, every screen',
      'showcase.subtitle':
        'From the three-pane desktop workspace to one-handed mobile lookup, crafted around fast reading and safe editing.',
      'showcase.tab.themes': 'Liquid Glass Themes',
      'showcase.tab.workflow': 'Core Workflows',
      'showcase.tab.mobile': 'Android Mobile',
      'showcase.alt.themes': 'Keeva six Liquid Glass themes showcase',
      'showcase.alt.workflow': 'Quick unlock, remote vault browser, and password generator views',
      'showcase.alt.mobile': 'Keeva Android mobile interface showcase',
      'showcase.cap.themes':
        'Six Liquid Glass color palettes across light and dark modes, with standard material and four icon packs.',
      'showcase.cap.workflow':
        'Hardware quick unlock with keyfiles, unified local, WebDAV, and Dropbox browsing, and the built-in CSPRNG password generator.',
      'showcase.cap.mobile':
        'Responsive Android interface with biometric quick unlock, TOTP codes, and passkey summaries.',
      'security.kicker': 'Security',
      'security.title': 'Security is the foundation, not a layer',
      'security.subtitle':
        'Every write, unlock, and callback is enforced by the Rust state machine to prevent races and silent overwrites.',
      'sec.1.title': 'Verified Atomic Writes',
      'sec.1.desc':
        'Checks source identity and content hash before saving. After atomic replace and flush, Rust reads back and decrypts the vault before confirming success. Uncertain outcomes trigger verification instead of blind retries.',
      'sec.2.title': 'Instant Zeroize & Revocation',
      'sec.2.desc':
        'Locking, switching vaults, screen lock, sleep, or shutdown zeroizes drafts and decoded secrets via Zeroizing while incrementing epoch and generation to drop stale callbacks.',
      'sec.3.title': 'Capture & Clipboard Defense',
      'sec.3.desc':
        'Sensitive clipboard writes carry ownership tokens so timed clears only remove Keeva entries. Each OS enables native capture protection and secure input guards.',
      'sec.4.title': 'Zero Telemetry',
      'sec.4.desc':
        'Keeva sends no telemetry or analytics. Diagnostic logs stay off by default, write only to local files, and redact every field outside an explicit allowlist.',
      'arch.kicker': 'Architecture',
      'arch.title': 'One core, four native hosts',
      'arch.subtitle':
        'Dependencies flow strictly in one direction. Core logic never calls OS APIs, and native hosts never own vault state.',
      'arch.ui.name': 'Flutter UI Layer',
      'arch.ui.desc': 'Owns presentation, navigation, and unsubmitted input with zero business or HTTP logic',
      'arch.facade.name': 'Rust Facade & Shared HTTPS',
      'arch.facade.desc': 'Single FRB boundary running WebDAV and Dropbox requests with OS TLS verification',
      'arch.core.name': 'Rust Core Engine',
      'arch.core.desc': 'KDBX 4.0 / 4.1 codec, business rules, session state machines, and epoch revocation',
      'arch.platform.name': 'Platform Contract',
      'arch.platform.desc': 'Stateless atomic capabilities verified by cross-platform contract tests',
      'arch.note':
        'All remote vault HTTPS traffic runs on Rust background workers. URLs, OAuth tokens, and secret buffers never cross Dart FFI.',
      'dl.kicker': 'Get Keeva',
      'dl.title': 'Choose your platform',
      'dl.subtitle':
        'Free and open source. Releases are built by GitHub Actions with SHA-256 verification checksums.',
      'dl.pill': 'GitHub Releases',
      'dl.pillLatest': 'Latest {tag}',
      'dl.recommended': 'Recommended',
      'dl.macos.req': 'Apple Silicon arm64 · macOS 15.0+',
      'dl.macos.btn': 'Download DMG',
      'dl.windows.req': 'x64 · Windows 11 22H2+',
      'dl.windows.btn': 'Download Installer',
      'dl.android.req': 'arm64-v8a · Android 12 / API 31+',
      'dl.android.btn': 'Download APK',
      'dl.chrome.name': 'Chrome Extension',
      'dl.chrome.req': 'Chrome Desktop · Local Noise Bridge',
      'dl.chrome.btn': 'Download ZIP',
      'dl.note.pre': 'Verify downloads against ',
      'dl.note.post':
        ' on the release page. Extract the Chrome extension ZIP and load it unpacked in chrome://extensions with Developer mode enabled. The local bridge requires Keeva desktop on the same computer.',
      'footer.copy': 'Keeva · Source code licensed under Apache-2.0',
      'footer.privacy': 'Privacy Policy',
      'footer.security': 'Security',
      'footer.license': 'License',
      'footer.issues': 'Issues',
      'aria.themeToDark': 'Switch to dark mode',
      'aria.themeToLight': 'Switch to light mode',
      'aria.langSwitch': '切换为中文',
    },
  };

  var root = document.documentElement;
  var langToggle = document.getElementById('lang-toggle');
  var themeToggle = document.getElementById('theme-toggle');
  var releasePill = document.getElementById('release-pill');
  var releasePillText = document.getElementById('release-pill-text');
  var heroDownloadBtn = document.getElementById('hero-download-btn');
  var heroDownloadLabel = document.getElementById('hero-download-label');
  var checksumsLink = document.getElementById('checksums-link');

  var state = {
    lang: root.dataset.lang === 'en' ? 'en' : 'zh',
    theme: root.dataset.theme === 'dark' ? 'dark' : 'light',
    os: detectOS(),
    latestTag: null,
    assets: {},
  };

  function detectOS() {
    var platform = '';
    var ua = '';
    try {
      platform = (navigator.userAgentData && navigator.userAgentData.platform) || '';
    } catch (_) {}
    try {
      ua = navigator.userAgent || '';
    } catch (_) {}
    var combined = (platform + ' ' + ua).toLowerCase();
    if (combined.indexOf('android') !== -1) return 'android';
    if (combined.indexOf('mac') !== -1) return 'macos';
    if (combined.indexOf('win') !== -1) return 'windows';
    return null;
  }

  function t(key) {
    var dict = I18N[state.lang] || I18N.zh;
    return dict[key] !== undefined ? dict[key] : (I18N.zh[key] || '');
  }

  function updateThemeButton() {
    if (!themeToggle) return;
    var isDark = state.theme === 'dark';
    themeToggle.setAttribute('aria-pressed', String(isDark));
    themeToggle.setAttribute('aria-label', t(isDark ? 'aria.themeToLight' : 'aria.themeToDark'));
  }

  function updateReleasePill() {
    if (!releasePillText) return;
    if (state.latestTag) {
      releasePillText.textContent = t('dl.pillLatest').replace('{tag}', state.latestTag);
    } else {
      releasePillText.textContent = t('dl.pill');
    }
  }

  function updateHeroDownload() {
    if (!heroDownloadBtn || !heroDownloadLabel) return;
    var osKey = state.os ? 'hero.cta.os.' + state.os : 'hero.cta.download';
    heroDownloadLabel.textContent = t(osKey);
    if (state.os && state.assets[state.os]) {
      heroDownloadBtn.href = state.assets[state.os].url;
      heroDownloadBtn.setAttribute('target', '_blank');
      heroDownloadBtn.setAttribute('rel', 'noopener noreferrer');
    } else {
      heroDownloadBtn.href = '#download';
      heroDownloadBtn.removeAttribute('target');
      heroDownloadBtn.removeAttribute('rel');
    }
  }

  function applyLanguage(lang) {
    state.lang = lang === 'en' ? 'en' : 'zh';
    root.dataset.lang = state.lang;
    root.lang = state.lang === 'zh' ? 'zh-CN' : 'en';

    document.title = t('meta.title');
    var metaDesc = document.querySelector('meta[name="description"]');
    if (metaDesc) {
      metaDesc.setAttribute('content', t('meta.description'));
    }

    var textNodes = document.querySelectorAll('[data-i18n]');
    for (var i = 0; i < textNodes.length; i++) {
      var el = textNodes[i];
      var key = el.getAttribute('data-i18n');
      if (key) {
        el.textContent = t(key);
      }
    }

    var altNodes = document.querySelectorAll('[data-i18n-alt]');
    for (var j = 0; j < altNodes.length; j++) {
      var img = altNodes[j];
      var altKey = img.getAttribute('data-i18n-alt');
      if (altKey) {
        img.setAttribute('alt', t(altKey));
      }
    }

    if (langToggle) {
      langToggle.textContent = state.lang === 'zh' ? 'EN' : '中文';
      langToggle.setAttribute('aria-label', t('aria.langSwitch'));
    }

    updateThemeButton();
    updateReleasePill();
    updateHeroDownload();
  }

  function setTheme(theme, persist) {
    state.theme = theme === 'dark' ? 'dark' : 'light';
    root.dataset.theme = state.theme;
    if (persist) {
      try {
        localStorage.setItem('keeva-theme', state.theme);
      } catch (_) {}
    }
    updateThemeButton();
  }

  if (langToggle) {
    langToggle.addEventListener('click', function () {
      var next = state.lang === 'zh' ? 'en' : 'zh';
      try {
        localStorage.setItem('keeva-lang', next);
      } catch (_) {}
      applyLanguage(next);
    });
  }

  if (themeToggle) {
    themeToggle.addEventListener('click', function () {
      setTheme(state.theme === 'dark' ? 'light' : 'dark', true);
    });
  }

  if (window.matchMedia) {
    var mq = window.matchMedia('(prefers-color-scheme: dark)');
    var onSchemeChange = function (e) {
      var stored = null;
      try {
        stored = localStorage.getItem('keeva-theme');
      } catch (_) {}
      if (stored !== 'light' && stored !== 'dark') {
        setTheme(e.matches ? 'dark' : 'light', false);
      }
    };
    if (mq.addEventListener) {
      mq.addEventListener('change', onSchemeChange);
    } else if (mq.addListener) {
      mq.addListener(onSchemeChange);
    }
  }

  // Highlight recommended OS download card
  if (state.os) {
    var recCard = document.querySelector('.download-card[data-platform="' + state.os + '"]');
    if (recCard) {
      recCard.classList.add('is-recommended');
    }
  }

  // Accessible Showcase Tabs
  var tabs = Array.prototype.slice.call(document.querySelectorAll('.tab-btn[data-tab]'));
  var panels = {
    themes: document.getElementById('panel-themes'),
    workflow: document.getElementById('panel-workflow'),
    mobile: document.getElementById('panel-mobile'),
  };

  function selectTab(targetName, focusTab) {
    for (var i = 0; i < tabs.length; i++) {
      var tab = tabs[i];
      var active = tab.getAttribute('data-tab') === targetName;
      tab.setAttribute('aria-selected', String(active));
      tab.setAttribute('tabindex', active ? '0' : '-1');
      if (active && focusTab) {
        tab.focus();
      }
    }
    for (var key in panels) {
      if (Object.prototype.hasOwnProperty.call(panels, key) && panels[key]) {
        panels[key].hidden = key !== targetName;
      }
    }
  }

  tabs.forEach(function (tab, index) {
    tab.addEventListener('click', function () {
      selectTab(tab.getAttribute('data-tab'), false);
    });
    tab.addEventListener('keydown', function (e) {
      var nextIndex = index;
      if (e.key === 'ArrowRight') nextIndex = (index + 1) % tabs.length;
      else if (e.key === 'ArrowLeft') nextIndex = (index - 1 + tabs.length) % tabs.length;
      else if (e.key === 'Home') nextIndex = 0;
      else if (e.key === 'End') nextIndex = tabs.length - 1;
      else return;
      e.preventDefault();
      selectTab(tabs[nextIndex].getAttribute('data-tab'), true);
    });
  });

  // Progressive enhancement: fetch latest GitHub Release assets
  function hydrateLatestRelease() {
    if (!window.fetch || !window.AbortController) return;
    var controller = new AbortController();
    var timer = setTimeout(function () {
      controller.abort();
    }, 4000);

    fetch(LATEST_API, {
      headers: { Accept: 'application/vnd.github+json' },
      signal: controller.signal,
    })
      .then(function (res) {
        clearTimeout(timer);
        if (!res.ok) return null;
        return res.json();
      })
      .then(function (release) {
        if (!release || !release.tag_name) return;
        state.latestTag = release.tag_name;
        if (releasePill && release.html_url) {
          releasePill.href = release.html_url;
        }
        updateReleasePill();

        var assetList = Array.isArray(release.assets) ? release.assets : [];
        var matchers = {
          macos: /-macos-arm64\.dmg$/,
          windows: /-x64-setup\.exe$/,
          android: /-android-arm64\.apk$/,
          chrome: /-chrome-extension\.zip$/,
        };

        for (var i = 0; i < assetList.length; i++) {
          var asset = assetList[i];
          if (!asset || !asset.name || !asset.browser_download_url) continue;
          if (asset.name === 'SHA256SUMS.txt' && checksumsLink) {
            checksumsLink.href = asset.browser_download_url;
            continue;
          }
          for (var plat in matchers) {
            if (
              Object.prototype.hasOwnProperty.call(matchers, plat) &&
              matchers[plat].test(asset.name)
            ) {
              state.assets[plat] = {
                name: asset.name,
                url: asset.browser_download_url,
              };
              var btn = document.querySelector('[data-download="' + plat + '"]');
              var lbl = document.querySelector('[data-asset-label="' + plat + '"]');
              if (btn) btn.href = asset.browser_download_url;
              if (lbl) lbl.textContent = asset.name;
            }
          }
        }
        updateHeroDownload();
      })
      .catch(function () {
        clearTimeout(timer);
        // Keep clean GitHub Releases fallback links silently.
        if (releasePill) {
          releasePill.href = RELEASES_URL;
        }
      });
  }

  applyLanguage(state.lang);
  hydrateLatestRelease();
})();
