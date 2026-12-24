(function () {
  var UI = {
    en: {
      title: 'Privacy Policy · Keeva',
      description:
        'Privacy Policy for Keeva (tech.taicheng.keeva), a local-first KeePass KDBX 4.0 / 4.1 password manager across Android, macOS, Windows, Linux, and Chrome.',
      skip: 'Skip to content',
      navHome: 'Home',
      navFeatures: 'Features',
      navSecurity: 'Security',
      navDownload: 'Download',
      back: 'Back to Keeva Home',
      footerCopy: 'Keeva · Source code licensed under Apache-2.0',
      footerHome: 'Home',
      footerChangelog: 'Changelog',
      footerSecurity: 'Security',
      footerLicense: 'License',
      footerIssues: 'Issues',
      langBtn: '中文',
      langAria: '切换为中文',
      themeToDark: 'Switch to dark mode',
      themeToLight: 'Switch to light mode',
    },
    zh: {
      title: '隐私政策 · Keeva',
      description:
        'Keeva（tech.taicheng.keeva）隐私政策：本地优先的 KeePass KDBX 4.0 / 4.1 密码管理器，覆盖 Android、macOS、Windows、Linux 与 Chrome 扩展。',
      skip: '跳转到正文',
      navHome: '首页',
      navFeatures: '特性',
      navSecurity: '安全',
      navDownload: '下载',
      back: '返回 Keeva 首页',
      footerCopy: 'Keeva · 源代码采用 Apache-2.0 许可证开源',
      footerHome: '首页',
      footerChangelog: '更新日志',
      footerSecurity: '安全报告',
      footerLicense: '许可证',
      footerIssues: '反馈问题',
      langBtn: 'EN',
      langAria: 'Switch to English',
      themeToDark: '切换深色模式',
      themeToLight: '切换浅色模式',
    },
  };

  var root = document.documentElement;
  var langToggle = document.getElementById('lang-toggle');
  var themeToggle = document.getElementById('theme-toggle');
  var policyEn = document.getElementById('policy-en');
  var policyZh = document.getElementById('policy-zh');

  var state = {
    lang: root.dataset.lang === 'zh' ? 'zh' : 'en',
    theme: root.dataset.theme === 'dark' ? 'dark' : 'light',
  };

  function setText(id, value) {
    var el = document.getElementById(id);
    if (el) el.textContent = value;
  }

  function updateThemeButton() {
    if (!themeToggle) return;
    var dict = UI[state.lang] || UI.en;
    var isDark = state.theme === 'dark';
    themeToggle.setAttribute('aria-pressed', String(isDark));
    themeToggle.setAttribute('aria-label', isDark ? dict.themeToLight : dict.themeToDark);
  }

  function applyLanguage(lang) {
    state.lang = lang === 'zh' ? 'zh' : 'en';
    var dict = UI[state.lang];
    root.dataset.lang = state.lang;
    root.lang = state.lang === 'zh' ? 'zh-CN' : 'en';

    document.title = dict.title;
    var metaDesc = document.querySelector('meta[name="description"]');
    if (metaDesc) metaDesc.setAttribute('content', dict.description);

    if (policyEn) policyEn.hidden = state.lang === 'zh';
    if (policyZh) policyZh.hidden = state.lang !== 'zh';

    setText('skip-link', dict.skip);
    setText('nav-home', dict.navHome);
    setText('nav-features', dict.navFeatures);
    setText('nav-security', dict.navSecurity);
    setText('nav-download', dict.navDownload);
    setText('back-label', dict.back);
    setText('footer-copy', dict.footerCopy);
    setText('footer-home', dict.footerHome);
    setText('footer-changelog', dict.footerChangelog);
    setText('footer-security', dict.footerSecurity);
    setText('footer-license', dict.footerLicense);
    setText('footer-issues', dict.footerIssues);

    if (langToggle) {
      langToggle.textContent = dict.langBtn;
      langToggle.setAttribute('aria-label', dict.langAria);
    }

    updateThemeButton();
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

  applyLanguage(state.lang);
})();
