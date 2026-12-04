// Inputs are grouped by their actual form owner, including inputs with a form attribute.
(() => {
  const login = /sign[\s_-]*in|log[\s_-]*in|登录|登入/i;
  const nonLogin =
    /sign[\s_-]*up|register|registration|create[\s_-]*(an?[\s_-]*)?account|(?:change|reset|forgot|recover|update)[\s_-]*(?:your[\s_-]*)?password|subscribe|newsletter|checkout|shipping|contact[\s_-]*us|订阅|订购|注册|註冊|创建账号|修改密码|重置密码|更改密碼|忘记密码/i;
  const textTypes = new Set(['text', 'email', 'tel']);
  const autoTokens = (field) => (field.autocomplete || '').toLowerCase().split(/\s+/);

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
      field.checkVisibility({ visibilityProperty: true, opacityProperty: true })
    );
  }

  function inspectForm(fields, description = '') {
    const form = {};
    const passwordCount = fields.filter((field) => field.type === 'password').length;
    if (
      nonLogin.test(description) ||
      passwordCount > 1 ||
      fields.some((field) => autoTokens(field).includes('new-password'))
    )
      return form;
    for (const field of fields) {
      if (!editable(field)) continue;
      const tokens = autoTokens(field);
      const declared = tokens.filter((t) => t && !t.startsWith('section-') && t !== 'webauthn');
      if (
        declared.some(
          (t) => !['on', 'off', 'username', 'current-password', 'one-time-code', 'email'].includes(t),
        )
      )
        continue;
      let role;
      if (field.type === 'password' && (tokens.includes('current-password') || login.test(description)))
        role = 'password';
      if (textTypes.has(field.type) || field.type === 'number') {
        if (tokens.includes('one-time-code')) role = 'totp';
        else if (
          textTypes.has(field.type) &&
          (tokens.includes('username') ||
            (login.test(description) &&
              (field.type === 'email' || /^(?:user(?:name)?|login|email)$/i.test(field.name || field.id))))
        )
          role = 'username';
      }
      if (!role) continue;
      if (form[role]) return {}; // Ambiguous recipients require separate forms.
      form[role] = field;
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
    if (field === form.totp) return { fieldSet: 'totp', targets: { totp: field } };
    if (field !== form.username && field !== form.password) return null;
    const targets = {};
    if (form.username) targets.username = form.username;
    if (form.password) targets.password = form.password;
    return {
      fieldSet: form.username && form.password ? 'usernamePassword' : Object.keys(targets)[0],
      targets,
    };
  }

  function samePlan(a, b) {
    return Boolean(
      a &&
        b &&
        a.fieldSet === b.fieldSet &&
        Object.keys(a.targets).every((role) => a.targets[role] === b.targets[role]),
    );
  }

  globalThis.KeeluneForms = { inspectForm, planFor, initialField, samePlan };
})();
