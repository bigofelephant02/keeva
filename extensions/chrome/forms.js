(() => {
  const login = /sign[\s_-]*in|log[\s_-]*in|登录|登入/i;
  const nonLogin =
    /sign[\s_-]*up|register|registration|create[\s_-]*(an?[\s_-]*)?account|(?:change|reset|forgot|recover|update)[\s_-]*(?:your[\s_-]*)?password|subscribe|newsletter|checkout|shipping|contact[\s_-]*us|订阅|订购|注册|註冊|创建账号|修改密码|重置密码|更改密碼|忘记密码/i;
  const textTypes = new Set(['text', 'email', 'tel']);
  const disallowedAutocompletePrefixes = ['cc-', 'address-', 'bday-', 'honorific-', 'transaction-'];
  const disallowedAutocompleteExact = new Set([
    'billing',
    'shipping',
    'name',
    'given-name',
    'additional-name',
    'family-name',
    'nickname',
    'organization-title',
    'organization',
    'street-address',
    'country',
    'country-name',
    'postal-code',
    'bday',
    'sex',
    'url',
    'photo',
    'language',
    'impp',
    'search',
  ]);
  const usernamePositiveWords = new Set([
    'user',
    'username',
    'userid',
    'uname',
    'login',
    'loginid',
    'loginname',
    'signin',
    'email',
    'mail',
    'account',
    'acct',
    'identifier',
    'uid',
    'phone',
    'mobile',
    'tel',
    'cellphone',
    'member',
    'passport',
    'handle',
  ]);
  const usernamePositiveCjk = ['账号', '帐号', '用户名', '邮箱', '手机号', '手机', '登录名'];
  const usernameNegativeWords = new Set([
    'search',
    'query',
    'keyword',
    'keywords',
    'filter',
    'captcha',
    'verify',
    'vcode',
    'smscode',
    'sms',
    'otp',
    'totp',
    '2fa',
    'mfa',
    'coupon',
    'promo',
    'voucher',
    'zip',
    'zipcode',
    'postal',
    'postcode',
    'address',
    'street',
    'city',
    'state',
    'country',
    'card',
    'cvv',
    'cvc',
    'iban',
    'comment',
    'message',
    'subject',
    'title',
    'firstname',
    'lastname',
    'givenname',
    'familyname',
    'fullname',
    'company',
    'organization',
    'org',
  ]);
  const usernameNegativeCjk = [
    '搜索',
    '查找',
    '筛选',
    '验证码',
    '校验码',
    '图形码',
    '动态码',
    '优惠',
    '地址',
    '邮编',
    '银行卡',
    '姓名',
    '昵称',
  ];
  const otpPositiveWords = new Set([
    'otp',
    'totp',
    '2fa',
    'mfa',
    'twofactor',
    'authcode',
    'authenticator',
    'googlecode',
    'mfacode',
    'otpcode',
  ]);
  const otpPositiveCjk = ['动态码', '动态口令', '双因素', '两步验证', '身份验证器'];
  const otpNegativeWords = new Set([
    'captcha',
    'img',
    'image',
    'pic',
    'postal',
    'postcode',
    'zip',
    'zipcode',
    'coupon',
    'promo',
    'referral',
    'invite',
    'country',
    'area',
    'currency',
    'product',
    'order',
  ]);
  const otpNegativeCjk = ['图形', '图片', '邮编', '区号', '优惠', '邀请'];
  const autoTokens = (field) => (field.autocomplete || '').toLowerCase().split(/\s+/).filter(Boolean);

  function asciiWords(text) {
    return (text || '').toLowerCase().match(/[a-z0-9]+/g) || [];
  }

  function hasAnyWord(text, wordSet) {
    return asciiWords(text).some((word) => wordSet.has(word));
  }

  function hasAnySubstr(text, needles) {
    return Boolean(text) && needles.some((needle) => text.includes(needle));
  }

  function isDisallowedAutocompleteToken(token) {
    return (
      disallowedAutocompleteExact.has(token) ||
      disallowedAutocompletePrefixes.some((prefix) => token.startsWith(prefix))
    );
  }

  function isNegativeUsernameHint(hint) {
    return hasAnyWord(hint, usernameNegativeWords) || hasAnySubstr(hint, usernameNegativeCjk);
  }

  function isLoginFieldName(hint) {
    if (isNegativeUsernameHint(hint)) return false;
    return hasAnyWord(hint, usernamePositiveWords) || hasAnySubstr(hint, usernamePositiveCjk);
  }

  function isOtpFieldHint(hint) {
    if (hasAnyWord(hint, otpNegativeWords) || hasAnySubstr(hint, otpNegativeCjk)) return false;
    return hasAnyWord(hint, otpPositiveWords) || hasAnySubstr(hint, otpPositiveCjk);
  }

  function fieldHintText(field) {
    const ariaLabel = typeof field.getAttribute === 'function' ? field.getAttribute('aria-label') : field.ariaLabel;
    return [field.name, field.id, field.placeholder, ariaLabel].filter(Boolean).join(' ');
  }

  function hasDisallowedAutocomplete(tokens) {
    return tokens.some(
      (token) => !token.startsWith('section-') && token !== 'webauthn' && isDisallowedAutocompleteToken(token),
    );
  }

  function editable(field) {
    if (
      field.disabled ||
      field.hidden ||
      field.readOnly ||
      field.matches?.(':disabled') ||
      field.closest?.('[inert],[hidden],[aria-hidden="true"]')
    )
      return false;
    if (!field.getBoundingClientRect) return true;
    const rect = field.getBoundingClientRect();
    return (
      rect.width > 0 &&
      rect.height > 0 &&
      (typeof field.checkVisibility !== 'function' ||
        field.checkVisibility({ visibilityProperty: true, opacityProperty: true }))
    );
  }

  function classifyFieldRole(field, description = '') {
    if (nonLogin.test(description)) return null;
    const tokens = autoTokens(field);
    if (hasDisallowedAutocomplete(tokens)) return null;
    const hasUsername = tokens.includes('username');
    const hasCurrentPassword = tokens.includes('current-password');
    const hasNewPassword = tokens.includes('new-password');
    const hasOneTimeCode = tokens.includes('one-time-code');
    const hasEmail = tokens.includes('email');
    const isLogin = login.test(description);
    const hints = fieldHintText(field);
    if (field.type === 'password') {
      if (hasOneTimeCode && !hasCurrentPassword && !hasNewPassword) return 'totp';
      if (hasNewPassword && !hasCurrentPassword) return isLogin ? 'password' : null;
      return 'password';
    }
    const isTextType = textTypes.has(field.type);
    if (isTextType || field.type === 'number') {
      if (hasOneTimeCode) return 'totp';
      if (isOtpFieldHint(hints) && isLogin) return 'totp';
      if (isTextType) {
        if (hasUsername) return 'username';
        if (!isNegativeUsernameHint(hints) && isLogin && (field.type === 'email' || hasEmail || isLoginFieldName(hints))) {
          return 'username';
        }
      }
    }
    return null;
  }

  function pickPrecedingUsername(visible, passwordField) {
    const passIndex = visible.indexOf(passwordField);
    for (let i = passIndex - 1; i >= 0; i--) {
      const candidate = visible[i];
      if (!textTypes.has(candidate.type)) continue;
      const tokens = autoTokens(candidate);
      if (hasDisallowedAutocomplete(tokens) || tokens.includes('one-time-code')) continue;
      const hints = fieldHintText(candidate);
      if (isNegativeUsernameHint(hints) || isOtpFieldHint(hints)) continue;
      return candidate;
    }
    return null;
  }

  function inspectForm(fields, description = '') {
    const form = {};
    if (nonLogin.test(description)) return form;
    const visible = fields.filter(editable);
    const visiblePasswords = visible.filter((field) => field.type === 'password');
    if (visiblePasswords.length > 1) return form;

    const usernames = [];
    const passwords = [];
    const totps = [];
    for (const field of visible) {
      const role = classifyFieldRole(field, description);
      if (role === 'username') usernames.push(field);
      else if (role === 'password') passwords.push(field);
      else if (role === 'totp') totps.push(field);
    }

    if (passwords.length > 1) return {};
    if (passwords.length === 1) form.password = passwords[0];

    if (usernames.length === 1) {
      form.username = usernames[0];
    } else if (usernames.length > 1) {
      const explicitUsers = usernames.filter((field) => autoTokens(field).includes('username'));
      if (form.password) {
        const passIndex = visible.indexOf(form.password);
        const before = (explicitUsers.length ? explicitUsers : usernames).filter(
          (field) => visible.indexOf(field) < passIndex,
        );
        if (before.length) form.username = before[before.length - 1];
        else if (explicitUsers.length === 1) form.username = explicitUsers[0];
        else return {};
      } else if (explicitUsers.length === 1) {
        form.username = explicitUsers[0];
      } else {
        return {};
      }
    } else if (form.password) {
      const inferred = pickPrecedingUsername(visible, form.password);
      if (inferred) form.username = inferred;
    }

    if (totps.length === 1) {
      form.totp = totps[0];
    } else if (totps.length >= 6 && totps.length <= 8 && totps.every((field) => field.maxLength === 1)) {
      form.totp = totps[0];
      form.totpCells = totps;
    } else if (totps.length > 1 && !form.username && !form.password) {
      return {};
    }

    return form;
  }

  function initialField(forms) {
    const fields = ['username', 'password', 'totp'].flatMap((role) =>
      forms.map((form) => form[role]).filter(Boolean),
    );
    return fields.find((field) => !field.value) || fields[0] || null;
  }

  function planFor(form, field) {
    if (!field) return null;
    if (field === form.totp || form.totpCells?.includes(field)) {
      return { fieldSet: 'totp', targets: { totp: form.totpCells || field } };
    }
    if (field !== form.username && field !== form.password) return null;
    const targets = {};
    if (form.username) targets.username = form.username;
    if (form.password) targets.password = form.password;
    return {
      fieldSet: form.username && form.password ? 'usernamePassword' : Object.keys(targets)[0],
      targets,
    };
  }

  function fallbackPlanFor(field) {
    if (!field || !editable(field)) return null;
    if (field.type === 'password') return { fieldSet: 'password', targets: { password: field } };
    if (textTypes.has(field.type)) return { fieldSet: 'username', targets: { username: field } };
    return null;
  }

  function sameTarget(a, b) {
    if (a === b) return true;
    return Array.isArray(a) && Array.isArray(b) && a.length === b.length && a.every((item, idx) => item === b[idx]);
  }

  function samePlan(a, b) {
    return Boolean(
      a &&
        b &&
        a.fieldSet === b.fieldSet &&
        Object.keys(a.targets).length === Object.keys(b.targets).length &&
        Object.keys(a.targets).every((role) => sameTarget(a.targets[role], b.targets[role])),
    );
  }

  globalThis.KeevaForms = {
    inspectForm,
    planFor,
    fallbackPlanFor,
    initialField,
    samePlan,
    editable,
    classifyFieldRole,
  };
})();
