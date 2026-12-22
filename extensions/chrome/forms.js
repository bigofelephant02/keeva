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
    'twostep',
    'authcode',
    'authenticator',
    'googlecode',
    'mfacode',
    'otpcode',
    'totpcode',
    'onetimecode',
  ]);
  const otpPositiveCjk = [
    '动态码',
    '动态口令',
    '双因素',
    '两步验证',
    '二步验证',
    '二次验证',
    '身份验证器',
    '一次性密码',
    '一次性验证码',
    '一次性口令',
  ];
  const otpContextualWords = new Set([
    'code',
    'vcode',
    'verifycode',
    'verificationcode',
    'passcode',
    'seccode',
  ]);
  const otpContextualCjk = ['验证码', '校验码', '安全码', '口令'];
  const otpContextWords = new Set([
    'verify',
    'verification',
    'sudo',
    'twofactor',
    'twostep',
    '2fa',
    'mfa',
    'otp',
    'totp',
    'authenticator',
    'authenticate',
    'reauthenticate',
    'challenge',
  ]);
  const otpContextCjk = [
    '验证',
    '确认访问',
    '确认身份',
    '二次验证',
    '两步验证',
    '二步验证',
    '双因素',
    '身份验证',
    '安全确认',
  ];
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
    'voucher',
    'discount',
    'gift',
    'redeem',
    'referral',
    'invite',
    'country',
    'area',
    'currency',
    'product',
    'order',
    'cvv',
    'cvc',
    'card',
    'search',
    'query',
  ]);
  const otpNegativeCjk = ['图形', '图片', '邮编', '区号', '优惠', '邀请', '折扣', '兑换', '礼品', '搜索', '查找'];
  const otpPatternDigitBounds = /\{(?:6|7|8|6\s*,\s*[78])\}/;
  const autoTokens = (field) => (field.autocomplete || '').toLowerCase().split(/\s+/).filter(Boolean);

  function asciiWords(text) {
    return (text || '').toLowerCase().match(/[a-z0-9]+/g) || [];
  }

  function hasAnyWord(text, wordSet) {
    return asciiWords(text).some((word) => wordSet.has(word));
  }

  function hasWordIn(words, wordSet) {
    return words.some((word) => wordSet.has(word));
  }

  function hasWordPair(words, firstSet, secondSet) {
    for (let i = 0; i + 1 < words.length; i++) {
      if (firstSet.has(words[i]) && secondSet.has(words[i + 1])) return true;
    }
    return false;
  }

  function hasWordTriple(words, firstSet, secondSet, thirdSet) {
    for (let i = 0; i + 2 < words.length; i++) {
      if (firstSet.has(words[i]) && secondSet.has(words[i + 1]) && thirdSet.has(words[i + 2])) return true;
    }
    return false;
  }

  function isRepeatMask(token, minLen, maxLen) {
    const chars = Array.from(token);
    if (chars.length < minLen || chars.length > maxLen) return false;
    const first = chars[0] === 'X' ? 'x' : chars[0];
    if (!['x', '0', '*', '•', '●', '#'].includes(first)) return false;
    return chars.every((ch) => (ch === 'X' ? 'x' : ch) === first);
  }

  function isSplitMaskPair(a, b) {
    return (isRepeatMask(a, 3, 4) && a.toLowerCase() === b.toLowerCase()) || (a === '123' && b === '456');
  }

  function hasMaskedOtpPlaceholder(text) {
    if (!text) return false;
    const tokens = String(text).trim().split(/\s+/).filter(Boolean);
    for (const token of tokens) {
      if (isRepeatMask(token, 6, 8) || token === '123456' || token === '12345678') return true;
      const dash = token.indexOf('-');
      if (dash > 0 && token.indexOf('-', dash + 1) === -1) {
        if (isSplitMaskPair(token.slice(0, dash), token.slice(dash + 1))) return true;
      }
    }
    for (let i = 0; i + 1 < tokens.length; i++) {
      if (isSplitMaskPair(tokens[i], tokens[i + 1])) return true;
    }
    return false;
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

  function isNegativeOtpHint(hint) {
    return hasAnyWord(hint, otpNegativeWords) || hasAnySubstr(hint, otpNegativeCjk);
  }

  const twoWords = new Set(['two', '2']);
  const factorStepWords = new Set(['factor', 'step']);
  const authPrefixWords = new Set(['auth', 'authentication', 'authenticator']);
  const codeTokenWords = new Set(['code', 'token']);
  const oneWord = new Set(['one']);
  const timeWord = new Set(['time']);
  const oneTimeTailWords = new Set(['code', 'password', 'passcode', 'pin']);
  const otpDigitCountWords = new Set(['6', 'six', '8', 'eight']);
  const digitWords = new Set(['digit', 'digits']);
  const confirmWord = new Set(['confirm']);
  const confirmTargetWords = new Set(['access', 'identity']);
  const reWord = new Set(['re']);
  const authenticateWord = new Set(['authenticate']);

  function isOtpFieldHint(hint) {
    if (isNegativeOtpHint(hint)) return false;
    if (hasAnySubstr(hint, otpPositiveCjk)) return true;
    const words = asciiWords(hint);
    return (
      hasWordIn(words, otpPositiveWords) ||
      hasWordPair(words, twoWords, factorStepWords) ||
      hasWordPair(words, authPrefixWords, codeTokenWords) ||
      hasWordTriple(words, oneWord, timeWord, oneTimeTailWords)
    );
  }

  function isContextualOtpHint(hint) {
    if (isNegativeOtpHint(hint) || isLoginFieldName(hint)) return false;
    if (hasAnySubstr(hint, otpContextualCjk) || hasMaskedOtpPlaceholder(hint)) return true;
    const words = asciiWords(hint);
    return hasWordIn(words, otpContextualWords) || hasWordPair(words, otpDigitCountWords, digitWords);
  }

  function isOtpContext(description) {
    if (login.test(description) || hasAnySubstr(description, otpContextCjk)) return true;
    const words = asciiWords(description);
    return (
      hasWordIn(words, otpContextWords) ||
      hasWordPair(words, confirmWord, confirmTargetWords) ||
      hasWordPair(words, twoWords, factorStepWords) ||
      hasWordPair(words, oneWord, timeWord) ||
      hasWordPair(words, reWord, authenticateWord)
    );
  }

  function fieldHintText(field) {
    const ariaLabel = typeof field.getAttribute === 'function' ? field.getAttribute('aria-label') : field.ariaLabel;
    const labelTexts = field.labels ? Array.from(field.labels, (label) => String(label?.textContent || '').trim()) : [];
    return [field.name, field.id, field.placeholder, ariaLabel, ...labelTexts].filter(Boolean).join(' ');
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
      if (isOtpFieldHint(hints)) return 'totp';
      if (isTextType && hasUsername) return 'username';
      if (field.type !== 'email' && !hasEmail && isContextualOtpHint(hints) && isOtpContext(description)) {
        return 'totp';
      }
      if (
        isTextType &&
        !isNegativeUsernameHint(hints) &&
        isLogin &&
        (field.type === 'email' || hasEmail || isLoginFieldName(hints))
      ) {
        return 'username';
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
      if (isNegativeUsernameHint(hints) || isOtpFieldHint(hints) || isContextualOtpHint(hints)) continue;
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

  function isNumericOtpFallbackInput(field, hints) {
    if (isNegativeOtpHint(hints) || isLoginFieldName(hints)) return false;
    const inputMode = String(
      field.inputMode || (typeof field.getAttribute === 'function' ? field.getAttribute('inputmode') : '') || '',
    ).toLowerCase();
    if (inputMode !== 'numeric' && field.type !== 'number') return false;
    const maxLen = Number(field.maxLength);
    if (Number.isInteger(maxLen) && maxLen >= 6 && maxLen <= 8) return true;
    const pattern = String(
      field.pattern || (typeof field.getAttribute === 'function' ? field.getAttribute('pattern') : '') || '',
    );
    return otpPatternDigitBounds.test(pattern);
  }

  function isOtpFallbackField(field) {
    const tokens = autoTokens(field);
    if (hasDisallowedAutocomplete(tokens)) return false;
    const hasOneTimeCode = tokens.includes('one-time-code');
    if (field.type === 'password') {
      return hasOneTimeCode && !tokens.includes('current-password') && !tokens.includes('new-password');
    }
    const isTextOrNumber = textTypes.has(field.type) || field.type === 'number';
    if (!isTextOrNumber) return false;
    if (hasOneTimeCode) return true;
    if (tokens.includes('username') || tokens.includes('email') || field.type === 'email') return false;
    const hints = fieldHintText(field);
    return isOtpFieldHint(hints) || isContextualOtpHint(hints) || isNumericOtpFallbackInput(field, hints);
  }

  function fallbackPlanFor(field) {
    if (!field || !editable(field)) return null;
    if (isOtpFallbackField(field)) return { fieldSet: 'totp', targets: { totp: field } };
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
  };
})();
