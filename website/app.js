(function () {
  var REPO = 'iamdennisme/keeva';
  var RELEASES_URL = 'https://github.com/' + REPO + '/releases';
  var LATEST_API = 'https://api.github.com/repos/' + REPO + '/releases/latest';
  var TECH_DOCS_URL = {
    zh: 'https://github.com/' + REPO + '/blob/main/docs/ARCHITECTURE.zh-CN.md',
    en: 'https://github.com/' + REPO + '/blob/main/docs/ARCHITECTURE.md',
  };

  var I18N = {
    zh: {
      'meta.title': 'Keeva · 跨平台、本地缓存、个人掌控的 KeePass 密码管理器',
      'meta.description':
        '跨平台、本地缓存优先的 KeePass 密码管理器。支持 macOS、Windows、Linux、Android 与 Chrome 扩展，内置独立 TOTP 验证码视图。',
      'a11y.skip': '跳转到正文',
      'a11y.zoomPreview': '放大查看截图',
      'a11y.closePreview': '关闭预览',
      'a11y.prevPreview': '上一张',
      'a11y.nextPreview': '下一张',
      'nav.features': '特性',
      'nav.showcase': '预览',
      'nav.security': '安全',
      'nav.download': '下载',
      'nav.cta': '下载',
      'hero.pill.text': 'Linux 桌面端与独立 TOTP 视图',
      'hero.title': '你的密码库，只属于你。',
      'hero.lead': '跨平台、本地缓存优先的 KeePass 密码管理器，让个人凭据管理清爽顺手。',
      'hero.cta.download': '下载 Keeva',
      'hero.cta.github': 'GitHub',
      'hero.cta.os.macos': '下载 macOS 版',
      'hero.cta.os.windows': '下载 Windows 版',
      'hero.cta.os.linux': '下载 Linux 版',
      'hero.cta.os.android': '下载 Android 版',
      'hero.imgLightAlt': 'Keeva 浅色模式 macOS 沉浸式工作区与 Android 界面',
      'hero.imgDarkAlt': 'Keeva 深色模式 macOS 沉浸式工作区与 Android 界面',
      'hero.zoomCaption': 'macOS 沉浸式三栏工作区与 Android 移动端界面。',
      'hero.meta': 'macOS 沉浸式工作区 · Android 移动端 · 液态玻璃',
      'hero.theme.light': '浅色',
      'hero.theme.dark': '深色',
      'metrics.platforms.val': '5 端覆盖',
      'metrics.platforms': 'macOS · Windows · Linux · Android · Chrome',
      'metrics.cache.val': '本地缓存',
      'metrics.cache': '断网照常查密码与验证码',
      'metrics.own.val': '个人掌控',
      'metrics.own': '标准 KDBX · 零账号零遥测',
      'metrics.design.val': '现代界面',
      'metrics.design': '六套液态玻璃深浅主题',
      'features.kicker': '核心价值',
      'features.title': '跨平台、本地优先，好看也好用',
      'features.subtitle': '不绑定云端账号，也不妥协日常手感。',
      'feat.1.title': '个人密码库，标准无损',
      'feat.1.desc':
        '完整读写标准 KDBX 4.0 与 4.1，保留分组、标签、拼音搜索、历史版本与自定义字段，随时迁往其他 KeePass 客户端。',
      'feat.2.title': '本地优先，断网照常可用',
      'feat.2.desc':
        '统一管理本机、WebDAV 与 Dropbox，自动防覆盖。远端库在本地保留加密只读缓存，断网也能查密码和看验证码。',
      'feat.3.title': '液态玻璃，久看清爽',
      'feat.3.desc': '六套深浅液态玻璃配色、标准材质与四套图标包，桌面与手机保持同一套秩序。',
      'feat.4.title': '独立 TOTP 视图与密码生成',
      'feat.4.desc':
        '侧边栏集中实时刷码、常用置顶与临期提醒，支持扫码即录和解锁直达。内置随机密码与易记短语生成。',
      'feat.5.title': '快速解锁与桌面后台秒开',
      'feat.5.desc':
        '支持生物识别、系统钥匙串与密钥文件。桌面关窗后保持低内存解锁，从托盘或 Dock 点击即刻恢复。',
      'feat.6.title': '自动填充与通行密钥',
      'feat.6.desc': 'Chrome 扩展本地加密配对填充，Android 集成系统自动填充与通行密钥服务。',
      'showcase.kicker': '实机预览',
      'showcase.title': '通透秩序，一目了然',
      'showcase.subtitle': '点击任意画面放大浏览，支持方向键切换全部预览。',
      'showcase.zoomHint': '放大查看',
      'showcase.tab.totp': '独立 TOTP 视图',
      'showcase.tab.themes': '液态玻璃主题',
      'showcase.tab.workflow': '核心工作流',
      'showcase.tab.mobile': 'Android 移动端',
      'showcase.alt.totp': 'Keeva macOS 与 Android 独立 TOTP 验证码视图',
      'showcase.alt.themes': 'Keeva macOS 与 Windows 11 六套液态玻璃主题预览',
      'showcase.alt.workflow': 'macOS 快速解锁、Windows 11 远端密码库与 macOS 密码生成器',
      'showcase.alt.mobile': 'Keeva Android 移动端界面：指纹解锁、验证码与通行密钥、Emerald 浅色列表',
      'showcase.cap.totp': '桌面与移动端实时批量刷码、常用置顶、临期红色提醒，支持设为解锁后默认首页。',
      'showcase.cap.themes':
        '原生沉浸式标题栏适配 macOS 与 Windows 11，六套深浅液态玻璃配色并支持标准材质与四套图标包。',
      'showcase.cap.workflow': 'macOS 快速解锁与密钥文件、Windows 11 远端密码库浏览与内置密码生成器。',
      'showcase.cap.mobile': '指纹解锁、实时验证码与通行密钥详情、Emerald 浅色列表。',
      'whatsNew.kicker': 'v1.1.0',
      'whatsNew.title': 'v1.1.0 更新重点',
      'whatsNew.link': '完整更新日志',
      'whatsNew.1.title': 'Linux 桌面端',
      'whatsNew.1.desc': '支持钥匙串、屏幕扫码与 Chrome 填充，提供 .deb 和 .tar.gz。',
      'whatsNew.2.title': '独立 TOTP 视图',
      'whatsNew.2.desc': '实时批量刷码、置顶与临期提醒，可设为解锁后默认首页。',
      'whatsNew.3.title': '后台保持解锁',
      'whatsNew.3.desc': '桌面关窗低内存驻留，从托盘或 Dock 秒开，启动无闪屏。',
      'whatsNew.4.title': '图标与兼容性',
      'whatsNew.4.desc': '单色雕塑感 K 图标、居中库选择器，兼容至 Android 12。',
      'security.kicker': '隐私与安全',
      'security.title': '保存有核验，锁定即清理',
      'security.subtitle': '不建后端、不传遥测，把控制权留在你的设备上。',
      'sec.1.title': '防覆盖与写后核验',
      'sec.1.desc': '保存前检查外部修改并保留草稿，写入后重新读回解密确认成功。',
      'sec.2.title': '锁定即清理内存',
      'sec.2.desc': '锁定、切库、锁屏、睡眠或退出时清理敏感数据并取消过期任务。',
      'sec.3.title': '剪贴板与防截屏',
      'sec.3.desc': '敏感复制内容定时清除，不误删后续剪贴板，支持平台开启防截屏保护。',
      'sec.4.title': '零遥测、无服务器',
      'sec.4.desc': '无账号、无统计上报、无开发者后端。可选诊断日志默认关闭且仅存本地。',
      'sec.tech.pre': '技术架构与源码构建请见 ',
      'sec.tech.link': '技术文档',
      'sec.tech.post': '。',
      'dl.kicker': '获取 Keeva',
      'dl.title': '选择你的平台',
      'dl.subtitle': '开源免费，安装包附带 SHA-256 校验清单。',
      'dl.pill': 'GitHub Releases',
      'dl.pillLatest': '最新版本 {tag}',
      'dl.changelog': '更新日志',
      'dl.recommended': '当前系统',
      'dl.macos.req': 'Apple 芯片 · macOS 15+',
      'dl.macos.btn': '下载 DMG',
      'dl.windows.req': 'Windows 11 (x64)',
      'dl.windows.btn': '下载安装包',
      'dl.linux.req': 'Linux (x64) · .deb / .tar.gz',
      'dl.linux.debBtn': '下载 .deb',
      'dl.linux.tarBtn': '下载 .tar.gz',
      'dl.android.req': 'Android 12+ (arm64)',
      'dl.android.btn': '下载 APK',
      'dl.chrome.name': 'Chrome 扩展',
      'dl.chrome.req': 'Chrome 桌面浏览器',
      'dl.chrome.btn': '下载 ZIP',
      'dl.note.pre': '下载后请用发布页的 ',
      'dl.note.post': ' 校验完整性。Chrome 扩展解压后在 chrome://extensions 加载，本地配对需安装 Keeva 桌面版。',
      'footer.copy': 'Keeva · Apache-2.0 开源',
      'footer.changelog': '更新日志',
      'footer.techDocs': '技术文档',
      'footer.privacy': '隐私政策',
      'footer.security': '安全报告',
      'footer.license': '许可证',
      'footer.issues': '反馈问题',
      'aria.themeToDark': '切换深色模式',
      'aria.themeToLight': '切换浅色模式',
      'aria.langSwitch': 'Switch to English',
    },
    en: {
      'meta.title': 'Keeva · Cross-Platform, Local-First KeePass Password Manager',
      'meta.description':
        'A cross-platform, local-first KeePass password manager with offline cache, Liquid Glass themes, and a dedicated TOTP view across macOS, Windows, Linux, Android, and Chrome.',
      'a11y.skip': 'Skip to content',
      'a11y.zoomPreview': 'Zoom preview image',
      'a11y.closePreview': 'Close preview',
      'a11y.prevPreview': 'Previous preview',
      'a11y.nextPreview': 'Next preview',
      'nav.features': 'Features',
      'nav.showcase': 'Preview',
      'nav.security': 'Security',
      'nav.download': 'Download',
      'nav.cta': 'Download',
      'hero.pill.text': 'Linux desktop and dedicated TOTP view',
      'hero.title': 'Your vault, entirely yours.',
      'hero.lead':
        'A cross-platform, local-first KeePass password manager built for daily clarity.',
      'hero.cta.download': 'Download Keeva',
      'hero.cta.github': 'GitHub',
      'hero.cta.os.macos': 'Download for macOS',
      'hero.cta.os.windows': 'Download for Windows',
      'hero.cta.os.linux': 'Download for Linux',
      'hero.cta.os.android': 'Download for Android',
      'hero.imgLightAlt': 'Keeva light mode macOS immersive workspace and Android interface',
      'hero.imgDarkAlt': 'Keeva dark mode macOS immersive workspace and Android interface',
      'hero.zoomCaption': 'macOS immersive three-pane workspace and Android interface.',
      'hero.meta': 'macOS immersive workspace · Android · Liquid Glass',
      'hero.theme.light': 'Light',
      'hero.theme.dark': 'Dark',
      'metrics.platforms.val': '5 platforms',
      'metrics.platforms': 'macOS · Windows · Linux · Android · Chrome',
      'metrics.cache.val': 'Offline cache',
      'metrics.cache': 'Vaults & codes ready offline',
      'metrics.own.val': 'You own it',
      'metrics.own': 'Standard KDBX · zero telemetry',
      'metrics.design.val': 'Modern UI',
      'metrics.design': 'Six light & dark glass themes',
      'features.kicker': 'Core value',
      'features.title': 'Cross-platform, local-first, calm to use',
      'features.subtitle': 'No account lock-in, no clutter.',
      'feat.1.title': 'Personal vaults, standard and lossless',
      'feat.1.desc':
        'Read and save KDBX 4.0 and 4.1 files with groups, tags, Pinyin search, version history, and custom fields intact.',
      'feat.2.title': 'Local-first, ready offline',
      'feat.2.desc':
        'Browse local files, WebDAV, and Dropbox with conflict checks. Verified remote vaults keep an encrypted read-only cache for offline use.',
      'feat.3.title': 'Liquid Glass, easy on the eyes',
      'feat.3.desc':
        'Six light and dark Liquid Glass palettes, standard material, and four icon packs across desktop and mobile.',
      'feat.4.title': 'Dedicated TOTP view and generator',
      'feat.4.desc':
        'Live batch codes, pinned favorites, expiry warnings, quick QR setup, and optional unlock landing. Includes password and passphrase generation.',
      'feat.5.title': 'Quick unlock and instant resume',
      'feat.5.desc':
        'Use biometrics, system keyrings, or keyfiles. Closing the desktop window keeps your vault unlocked with low memory and restores from the tray or Dock.',
      'feat.6.title': 'Autofill and passkeys',
      'feat.6.desc':
        'Local encrypted pairing for Chrome autofill and passkeys, plus Android Autofill and Credential Provider.',
      'showcase.kicker': 'Real captures',
      'showcase.title': 'Calm clarity, every screen',
      'showcase.subtitle': 'Click any capture to zoom in. Use arrow keys to browse all previews.',
      'showcase.zoomHint': 'Zoom',
      'showcase.tab.totp': 'TOTP Authenticator',
      'showcase.tab.themes': 'Liquid Glass Themes',
      'showcase.tab.workflow': 'Core Workflows',
      'showcase.tab.mobile': 'Android Mobile',
      'showcase.alt.totp': 'Keeva dedicated TOTP authenticator view across macOS and Android',
      'showcase.alt.themes': 'Keeva six Liquid Glass themes across macOS and Windows 11',
      'showcase.alt.workflow': 'Quick unlock on macOS, remote vault browser on Windows 11, and password generator on macOS',
      'showcase.alt.mobile': 'Keeva Android interface: biometric unlock, TOTP and passkeys, and Emerald light list',
      'showcase.cap.totp': 'Live batch codes, pinned favorites, expiry warnings, and optional unlock landing across desktop and mobile.',
      'showcase.cap.themes':
        'Native immersive titlebars on macOS and Windows 11 with six light and dark Liquid Glass palettes, standard material, and four icon packs.',
      'showcase.cap.workflow': 'Quick unlock with keyfiles on macOS, remote vault browser on Windows 11, and password generator on macOS.',
      'showcase.cap.mobile': 'Fingerprint unlock, live TOTP and passkey details, and Emerald light vault list.',
      'whatsNew.kicker': 'v1.1.0',
      'whatsNew.title': "What's new in v1.1.0",
      'whatsNew.link': 'Full changelog',
      'whatsNew.1.title': 'Linux desktop',
      'whatsNew.1.desc': 'System keyring, screen QR scan, Chrome autofill, .deb and .tar.gz.',
      'whatsNew.2.title': 'Dedicated TOTP view',
      'whatsNew.2.desc': 'Live batch codes, pins, expiry warnings, and optional unlock landing.',
      'whatsNew.3.title': 'Background keep-unlocked',
      'whatsNew.3.desc': 'Low-memory desktop residency, instant tray resume, flicker-free start.',
      'whatsNew.4.title': 'Icon and compatibility',
      'whatsNew.4.desc': 'Monochrome K icon, centered vault switcher, Android 12+ support.',
      'security.kicker': 'Privacy & Safety',
      'security.title': 'Verified saves, clean locks',
      'security.subtitle': 'No backend, no tracking. Control stays on your device.',
      'sec.1.title': 'Conflict checks and read-back',
      'sec.1.desc':
        'Checks for external edits before saving and decrypts the file back to confirm success.',
      'sec.2.title': 'Memory cleared on lock',
      'sec.2.desc':
        'Locking, switching vaults, sleep, or quitting clears drafts and cancels stale tasks.',
      'sec.3.title': 'Clipboard and screen defense',
      'sec.3.desc':
        'Sensitive clipboard items clear on a timer without erasing later copies. Supported systems block capture.',
      'sec.4.title': 'Zero telemetry, no servers',
      'sec.4.desc':
        'No accounts, no tracking, no developer backend. Optional diagnostic logs stay off and local.',
      'sec.tech.pre': 'For architecture and source builds, read the ',
      'sec.tech.link': 'technical docs',
      'sec.tech.post': '.',
      'dl.kicker': 'Get Keeva',
      'dl.title': 'Choose your platform',
      'dl.subtitle': 'Free and open source, with SHA-256 verification checksums.',
      'dl.pill': 'GitHub Releases',
      'dl.pillLatest': 'Latest {tag}',
      'dl.changelog': 'Changelog',
      'dl.recommended': 'Your OS',
      'dl.macos.req': 'Apple Silicon · macOS 15+',
      'dl.macos.btn': 'Download DMG',
      'dl.windows.req': 'Windows 11 (x64)',
      'dl.windows.btn': 'Download Installer',
      'dl.linux.req': 'Linux (x64) · .deb / .tar.gz',
      'dl.linux.debBtn': 'Download .deb',
      'dl.linux.tarBtn': 'Download .tar.gz',
      'dl.android.req': 'Android 12+ (arm64)',
      'dl.android.btn': 'Download APK',
      'dl.chrome.name': 'Chrome Extension',
      'dl.chrome.req': 'Chrome Desktop browser',
      'dl.chrome.btn': 'Download ZIP',
      'dl.note.pre': 'Verify downloads against ',
      'dl.note.post':
        '. Load the extracted Chrome extension in chrome://extensions; local pairing requires Keeva desktop.',
      'footer.copy': 'Keeva · Apache-2.0 open source',
      'footer.changelog': 'Changelog',
      'footer.techDocs': 'Technical Docs',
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
  var heroReleasePill = document.getElementById('hero-release-pill');
  var heroReleaseTag = document.getElementById('hero-release-tag');
  var releasePill = document.getElementById('release-pill');
  var releasePillText = document.getElementById('release-pill-text');
  var heroDownloadBtn = document.getElementById('hero-download-btn');
  var heroDownloadLabel = document.getElementById('hero-download-label');
  var checksumsLink = document.getElementById('checksums-link');
  var techDocsLink = document.getElementById('tech-docs-link');
  var footerTechDocs = document.getElementById('footer-tech-docs');
  var siteHeader = document.querySelector('.site-header');
  var showcaseTabs = document.getElementById('showcase-tabs');
  var tabIndicator = document.getElementById('tab-indicator');
  var showcaseStage = document.getElementById('showcase-stage');
  var lightbox = document.getElementById('lightbox');
  var lightboxImg = document.getElementById('lightbox-img');
  var lightboxCaption = document.getElementById('lightbox-caption');
  var lightboxClose = document.getElementById('lightbox-close');
  var lightboxPrev = document.getElementById('lightbox-prev');
  var lightboxNext = document.getElementById('lightbox-next');
  var lightboxCounter = document.getElementById('lightbox-counter');
  var heroThemeButtons = Array.prototype.slice.call(
    document.querySelectorAll('#hero-theme-switch .hero-theme-btn[data-set-theme]')
  );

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
    if (
      combined.indexOf('iphone') !== -1 ||
      combined.indexOf('ipad') !== -1 ||
      combined.indexOf('ipod') !== -1
    ) {
      return null;
    }
    if (combined.indexOf('mac') !== -1) return 'macos';
    if (combined.indexOf('win') !== -1) return 'windows';
    if (combined.indexOf('linux') !== -1 && combined.indexOf('cros') === -1) return 'linux';
    return null;
  }

  function formatSize(bytes) {
    if (typeof bytes !== 'number' || !isFinite(bytes) || bytes <= 0) return '';
    if (bytes >= 1024 * 1024) {
      return (bytes / (1024 * 1024)).toFixed(1) + ' MB';
    }
    return Math.max(1, Math.round(bytes / 1024)) + ' KB';
  }

  function t(key) {
    var dict = I18N[state.lang] || I18N.zh;
    return dict[key] !== undefined ? dict[key] : (I18N.zh[key] || '');
  }

  function updateThemeButton() {
    var isDark = state.theme === 'dark';
    if (themeToggle) {
      themeToggle.setAttribute('aria-pressed', String(isDark));
      themeToggle.setAttribute('aria-label', t(isDark ? 'aria.themeToLight' : 'aria.themeToDark'));
    }
    heroThemeButtons.forEach(function (btn) {
      btn.setAttribute('aria-pressed', String(btn.getAttribute('data-set-theme') === state.theme));
    });
  }

  function updateReleasePill() {
    if (heroReleaseTag && state.latestTag) {
      heroReleaseTag.textContent = state.latestTag;
    }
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
    var assetKey = state.os === 'linux' ? 'linuxDeb' : state.os;
    if (assetKey && state.assets[assetKey]) {
      heroDownloadBtn.href = state.assets[assetKey].url;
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

    var ariaNodes = document.querySelectorAll('[data-i18n-aria-label]');
    for (var k = 0; k < ariaNodes.length; k++) {
      var target = ariaNodes[k];
      var ariaKey = target.getAttribute('data-i18n-aria-label');
      if (ariaKey) {
        target.setAttribute('aria-label', t(ariaKey));
      }
    }

    var docsUrl = TECH_DOCS_URL[state.lang] || TECH_DOCS_URL.zh;
    if (techDocsLink) techDocsLink.href = docsUrl;
    if (footerTechDocs) footerTechDocs.href = docsUrl;

    if (langToggle) {
      langToggle.textContent = state.lang === 'zh' ? 'EN' : '中文';
      langToggle.setAttribute('aria-label', t('aria.langSwitch'));
    }

    updateThemeButton();
    updateReleasePill();
    updateHeroDownload();
    syncTabIndicator(true);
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

  heroThemeButtons.forEach(function (btn) {
    btn.addEventListener('click', function () {
      setTheme(btn.getAttribute('data-set-theme'), true);
    });
  });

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

  // Accessible Showcase Tabs with sliding indicator & height-stable directional switch
  var tabs = Array.prototype.slice.call(document.querySelectorAll('.tab-btn[data-tab]'));
  var panels = {
    totp: document.getElementById('panel-totp'),
    themes: document.getElementById('panel-themes'),
    workflow: document.getElementById('panel-workflow'),
    mobile: document.getElementById('panel-mobile'),
  };
  var activeTabIndex = Math.max(
    0,
    tabs.findIndex(function (tab) {
      return tab.getAttribute('aria-selected') === 'true';
    })
  );
  var stageResetTimer = null;

  function syncTabIndicator(instant) {
    if (!showcaseTabs || !tabIndicator || !tabs.length) return;
    var activeTab = tabs[activeTabIndex] || tabs[0];
    if (!activeTab) return;
    var width = activeTab.offsetWidth;
    var height = activeTab.offsetHeight;
    if (!width || !height) return;
    var x = activeTab.offsetLeft;
    var y = activeTab.offsetTop;

    showcaseTabs.classList.add('has-indicator');
    if (instant) {
      tabIndicator.classList.add('is-instant');
    } else {
      tabIndicator.classList.remove('is-instant');
    }
    tabIndicator.style.width = width + 'px';
    tabIndicator.style.height = height + 'px';
    tabIndicator.style.transform = 'translate3d(' + x + 'px, ' + y + 'px, 0)';
    tabIndicator.classList.add('is-ready');

    if (instant) {
      // Flush style before re-enabling transitions for subsequent clicks.
      void tabIndicator.offsetWidth;
      tabIndicator.classList.remove('is-instant');
    }
  }

  function selectTab(targetName, focusTab) {
    var nextIndex = tabs.findIndex(function (tab) {
      return tab.getAttribute('data-tab') === targetName;
    });
    if (nextIndex === -1) return;
    var prevIndex = activeTabIndex;
    var dir = nextIndex > prevIndex ? 'next' : 'prev';
    activeTabIndex = nextIndex;

    var fromHeight = showcaseStage ? showcaseStage.offsetHeight : 0;
    if (showcaseStage && fromHeight && nextIndex !== prevIndex) {
      if (stageResetTimer) {
        clearTimeout(stageResetTimer);
        stageResetTimer = null;
      }
      showcaseStage.style.height = fromHeight + 'px';
    }

    for (var i = 0; i < tabs.length; i++) {
      var tab = tabs[i];
      var active = i === nextIndex;
      tab.setAttribute('aria-selected', String(active));
      tab.setAttribute('tabindex', active ? '0' : '-1');
      if (active && focusTab) {
        tab.focus();
      }
    }

    for (var key in panels) {
      if (Object.prototype.hasOwnProperty.call(panels, key) && panels[key]) {
        var panel = panels[key];
        var show = key === targetName;
        if (show) {
          if (nextIndex !== prevIndex) {
            panel.setAttribute('data-dir', dir);
          } else {
            panel.removeAttribute('data-dir');
          }
          panel.hidden = false;
        } else {
          panel.hidden = true;
          panel.removeAttribute('data-dir');
        }
      }
    }

    syncTabIndicator(false);

    if (showcaseStage && fromHeight && nextIndex !== prevIndex) {
      var activePanel = panels[targetName];
      var toHeight = activePanel ? activePanel.offsetHeight : 0;
      if (toHeight) {
        window.requestAnimationFrame(function () {
          showcaseStage.style.height = toHeight + 'px';
          stageResetTimer = setTimeout(function () {
            showcaseStage.style.height = '';
            stageResetTimer = null;
          }, 280);
        });
      } else {
        showcaseStage.style.height = '';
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

  var resizeRaf = null;
  window.addEventListener(
    'resize',
    function () {
      if (resizeRaf) window.cancelAnimationFrame(resizeRaf);
      resizeRaf = window.requestAnimationFrame(function () {
        resizeRaf = null;
        syncTabIndicator(true);
      });
    },
    { passive: true }
  );

  // Subtle header elevation after scrolling past top edge
  if (siteHeader) {
    var syncHeaderScroll = function () {
      siteHeader.classList.toggle('is-scrolled', (window.scrollY || 0) > 12);
    };
    window.addEventListener('scroll', syncHeaderScroll, { passive: true });
    syncHeaderScroll();
  }

  // Preload hidden showcase tab images on idle so switching feels instant
  function preloadShowcaseAssets() {
    var srcs = [
      './assets/themes-showcase.webp?v=6',
      './assets/features-workflow.webp?v=6',
      './assets/mobile-showcase.webp?v=6',
    ];
    srcs.forEach(function (src) {
      var img = new Image();
      img.decoding = 'async';
      img.src = src;
    });
  }

  if (window.requestIdleCallback) {
    window.requestIdleCallback(preloadShowcaseAssets, { timeout: 1500 });
  } else {
    setTimeout(preloadShowcaseAssets, 600);
  }

  // Click-to-zoom screenshot gallery lightbox with Prev/Next & keyboard navigation
  if (lightbox && lightboxImg && lightbox.showModal) {
    var galleryItems = [
      {
        src: function () {
          return state.theme === 'dark' ? './assets/hero-dark.webp?v=6' : './assets/hero-light.webp?v=6';
        },
        altKey: function () {
          return state.theme === 'dark' ? 'hero.imgDarkAlt' : 'hero.imgLightAlt';
        },
        captionKey: 'hero.zoomCaption',
      },
      {
        src: function () { return './assets/totp-showcase.webp?v=6'; },
        altKey: function () { return 'showcase.alt.totp'; },
        captionKey: 'showcase.cap.totp',
      },
      {
        src: function () { return './assets/themes-showcase.webp?v=6'; },
        altKey: function () { return 'showcase.alt.themes'; },
        captionKey: 'showcase.cap.themes',
      },
      {
        src: function () { return './assets/features-workflow.webp?v=6'; },
        altKey: function () { return 'showcase.alt.workflow'; },
        captionKey: 'showcase.cap.workflow',
      },
      {
        src: function () { return './assets/mobile-showcase.webp?v=6'; },
        altKey: function () { return 'showcase.alt.mobile'; },
        captionKey: 'showcase.cap.mobile',
      },
    ];
    var activeGalleryIndex = 0;

    function renderGallerySlide(index) {
      var total = galleryItems.length;
      activeGalleryIndex = ((index % total) + total) % total;
      var item = galleryItems[activeGalleryIndex];
      lightboxImg.src = item.src();
      lightboxImg.alt = t(item.altKey());
      if (lightboxCaption) {
        lightboxCaption.textContent = t(item.captionKey);
      }
      if (lightboxCounter) {
        lightboxCounter.textContent = (activeGalleryIndex + 1) + ' / ' + total;
      }
    }

    var triggers = Array.prototype.slice.call(document.querySelectorAll('.zoom-trigger'));
    triggers.forEach(function (btn) {
      btn.addEventListener('click', function () {
        var idxAttr = parseInt(btn.getAttribute('data-gallery-index') || '0', 10);
        renderGallerySlide(isNaN(idxAttr) ? 0 : idxAttr);
        lightbox.showModal();
      });
    });

    if (lightboxPrev) {
      lightboxPrev.addEventListener('click', function () {
        renderGallerySlide(activeGalleryIndex - 1);
      });
    }

    if (lightboxNext) {
      lightboxNext.addEventListener('click', function () {
        renderGallerySlide(activeGalleryIndex + 1);
      });
    }

    if (lightboxClose) {
      lightboxClose.addEventListener('click', function () {
        lightbox.close();
      });
    }

    lightbox.addEventListener('keydown', function (e) {
      if (e.key === 'ArrowLeft') {
        e.preventDefault();
        renderGallerySlide(activeGalleryIndex - 1);
      } else if (e.key === 'ArrowRight') {
        e.preventDefault();
        renderGallerySlide(activeGalleryIndex + 1);
      }
    });

    lightbox.addEventListener('click', function (e) {
      if (e.target === lightbox) {
        lightbox.close();
      }
    });
  }

  // Subtle scrollspy for top nav
  if (window.IntersectionObserver) {
    var navLinks = Array.prototype.slice.call(document.querySelectorAll('.site-nav .nav-link[data-nav]'));
    var sections = navLinks
      .map(function (link) {
        return document.getElementById(link.getAttribute('data-nav'));
      })
      .filter(Boolean);

    var setActiveNav = function (id) {
      navLinks.forEach(function (link) {
        if (link.getAttribute('data-nav') === id) {
          link.setAttribute('aria-current', 'true');
        } else {
          link.removeAttribute('aria-current');
        }
      });
    };

    var observer = new IntersectionObserver(
      function (entries) {
        entries.forEach(function (entry) {
          if (entry.isIntersecting) {
            setActiveNav(entry.target.id);
          }
        });
      },
      { rootMargin: '-32% 0px -56% 0px', threshold: 0 }
    );

    sections.forEach(function (sec) {
      observer.observe(sec);
    });
  }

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
        if (heroReleasePill && release.html_url) {
          heroReleasePill.href = release.html_url;
        }
        updateReleasePill();

        var assetList = Array.isArray(release.assets) ? release.assets : [];
        var matchers = {
          macos: /-macos-arm64\.dmg$/,
          windows: /-x64-setup\.exe$/,
          linuxDeb: /-linux-x64\.deb$/,
          linuxTar: /-linux-x64\.tar\.gz$/,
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
          for (var key in matchers) {
            if (
              Object.prototype.hasOwnProperty.call(matchers, key) &&
              matchers[key].test(asset.name)
            ) {
              var sizeLabel = formatSize(asset.size);
              state.assets[key] = {
                name: asset.name,
                url: asset.browser_download_url,
                size: sizeLabel,
              };
              var btn = document.querySelector('[data-download="' + key + '"]');
              var lbl = document.querySelector('[data-asset-label="' + key + '"]');
              if (btn) btn.href = asset.browser_download_url;
              if (lbl) lbl.textContent = sizeLabel ? asset.name + ' · ' + sizeLabel : asset.name;
            }
          }
        }
        updateHeroDownload();
      })
      .catch(function () {
        clearTimeout(timer);
        if (releasePill) {
          releasePill.href = RELEASES_URL;
        }
      });
  }

  applyLanguage(state.lang);
  hydrateLatestRelease();
})();
