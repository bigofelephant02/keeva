(function () {
  var root = document.documentElement;
  var theme = null;
  var lang = null;

  try {
    var storedTheme = localStorage.getItem('keeva-theme');
    if (storedTheme === 'light' || storedTheme === 'dark') {
      theme = storedTheme;
    }
  } catch (_) {}

  if (!theme) {
    try {
      theme = window.matchMedia && window.matchMedia('(prefers-color-scheme: dark)').matches
        ? 'dark'
        : 'light';
    } catch (_) {
      theme = 'light';
    }
  }
  root.dataset.theme = theme;

  try {
    var params = new URLSearchParams(window.location.search);
    var queryLang = params.get('lang');
    if (queryLang === 'zh' || queryLang === 'en') {
      lang = queryLang;
    }
  } catch (_) {}

  if (!lang) {
    try {
      var storedLang = localStorage.getItem('keeva-lang');
      if (storedLang === 'zh' || storedLang === 'en') {
        lang = storedLang;
      }
    } catch (_) {}
  }

  if (!lang) {
    var navLang = '';
    try {
      navLang = (navigator.language || navigator.userLanguage || '').toLowerCase();
    } catch (_) {}
    lang = navLang.indexOf('zh') === 0 ? 'zh' : 'en';
  }

  root.dataset.lang = lang;
  root.lang = lang === 'zh' ? 'zh-CN' : 'en';
})();
