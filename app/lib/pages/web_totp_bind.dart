part of 'app_shell.dart';

/// The main window presents one Rust web TOTP bind. Rust owns the phase.
/// This presenter only reads the projection and opens or closes the dialog.
class _WebTotpBindPresenter {
  _WebTotpBindPresenter(this.shell);
  final AppShellState shell;
  DialogRoute<void>? _route;
  String? _displayedId;
  bool _queued = false;

  static WebTotpBindView? _read() {
    try {
      return autofillWebTotpBindView();
    } on OpenErrorView {
      return null;
    }
  }

  void schedule() {
    if (_queued || (_route == null && _read() == null)) return;
    _queued = true;
    scheduleMicrotask(() {
      _queued = false;
      if (shell.mounted) unawaited(_present());
    });
  }

  Future<void> _present() async {
    final view = _read();
    final route = _route;
    if (route != null) {
      if (view?.bindId != _displayedId && route.isActive) {
        route.navigator?.removeRoute(route);
      }
      return;
    }
    if (view == null || !shell.canRequestClose) return;
    final context = shell.context;
    final dialog = confirmationRoute<void>(
      context,
      cancelled: null,
      builder: (close) => _WebTotpBindDialog(
        initial: view,
        host: shell.widget.host,
        onClose: () => close(null),
      ),
    );
    final id = view.bindId;
    _displayedId = id;
    _route = dialog;
    try {
      await Navigator.of(context).push(dialog);
    } finally {
      _route = null;
      _displayedId = null;
      if (shell.mounted && _read()?.bindId != id) schedule();
    }
  }

  void dispose() {
    final route = _route;
    if (route != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (route.isActive) route.navigator?.removeRoute(route);
      });
    }
  }
}

class _WebTotpBindDialog extends StatefulWidget {
  const _WebTotpBindDialog({
    required this.initial,
    required this.host,
    required this.onClose,
  });

  final WebTotpBindView initial;
  final EffectHost host;
  final VoidCallback onClose;

  @override
  State<_WebTotpBindDialog> createState() => _WebTotpBindDialogState();
}

class _WebTotpBindDialogState extends State<_WebTotpBindDialog>
    with WidgetsBindingObserver {
  final _title = TextEditingController();
  final _username = TextEditingController();
  final _url = TextEditingController();
  late WebTotpBindView _view;
  Timer? _timer;
  late final StreamSubscription<void> _updates;
  String? _targetId;
  bool _createNew = false;
  bool _overwrite = false;
  bool _crossSite = false;
  bool _busy = false;
  bool _saving = false;
  bool _closed = false;

  int get _remainingMs =>
      (_view.validUntilMs ?? 0) - DateTime.now().millisecondsSinceEpoch;

  WebTotpBindEntryView? get _entry {
    for (final entry in _view.entries) {
      if (entry.entryId == _targetId) return entry;
    }
    return null;
  }

  bool get _pending => _view.phase is WebTotpBindPhaseView_PendingConfirm;

  bool get _canSave {
    if (_busy || !_pending) return false;
    if (_createNew) {
      return _title.text.trim().isNotEmpty &&
          _view.prefillUrl.trim().isNotEmpty &&
          (!_view.crossSiteIframe || _crossSite);
    }
    final entry = _entry;
    if (entry == null) return false;
    return (!entry.requiresOverwriteConfirm || _overwrite) &&
        (!entry.requiresCrossSiteConfirm || _crossSite);
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _view = widget.initial;
    _title.text = _view.prefillTitle;
    _username.text = _view.prefillUsername;
    _url.text = _view.prefillUrl;
    // 有匹配条目时不预选。没有匹配条目时直接显示新建表单。
    _targetId = null;
    _createNew = _view.entries.isEmpty;
    _updates = widget.host.changes.listen((_) {
      if (!mounted || _closed || _busy) return;
      _reload();
    });
    _scheduleTick();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _updates.cancel();
    _timer?.cancel();
    _title.dispose();
    _username.dispose();
    _url.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && !_closed && !_busy) _reload();
  }

  void _leave() {
    if (_closed) return;
    _closed = true;
    _timer?.cancel();
    widget.onClose();
  }

  void _reload() {
    if (_closed) return;
    final WebTotpBindView? next;
    try {
      next = autofillWebTotpBindView();
    } on OpenErrorView {
      _leave();
      return;
    }
    if (next == null || next.bindId != _view.bindId) {
      _leave();
      return;
    }
    setState(() => _view = next!);
    _scheduleTick();
  }

  void _scheduleTick() {
    _timer?.cancel();
    if (_closed || !_pending || _view.validUntilMs == null) return;
    const second = Duration.millisecondsPerSecond;
    final remaining = _remainingMs;
    final next = remaining > 0 ? (remaining - 1) % second + 1 : second;
    _timer = Timer(Duration(milliseconds: next), () {
      if (!mounted || _closed) return;
      if (_remainingMs <= 0) {
        _reload();
      } else {
        setState(() {});
        _scheduleTick();
      }
    });
  }

  void _toast(String message) {
    if (mounted) KStatusToast.show(context, message, tone: KToastTone.error);
  }

  Future<void> _act(
    ReplyView Function() action, {
    bool save = false,
    bool leave = false,
  }) async {
    if (_busy || _closed) return;
    setState(() {
      _busy = true;
      _saving = save;
    });
    try {
      final task = save
          ? widget.host.runSave(action())
          : widget.host.run(action());
      final events = await task;
      if (saveResult(events) case SaveEventView_Failed(:final issue)) {
        _toast(draftSaveIssueText(issue));
      }
    } on DraftSaveIssueView catch (issue) {
      _toast(draftSaveIssueText(issue));
    } on OpenErrorView {
      // Rust revoked this bind. The reload below closes the dialog.
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _saving = false;
        });
      }
    }
    if (!mounted) return;
    if (leave) {
      _leave();
    } else {
      _reload();
    }
  }

  void _cancel() =>
      _act(() => autofillCancelWebTotpBind(bindId: _view.bindId), leave: true);

  void _dismiss() =>
      _act(() => autofillDismissWebTotpBind(bindId: _view.bindId), leave: true);

  void _recheck() => _act(
    () => workspaceRetryWebTotpReadback(
      session: _view.session,
      bindId: _view.bindId,
    ),
  );

  void _confirm() {
    if (!_canSave) return;
    final entry = _entry;
    final target = _createNew
        ? WebTotpBindTargetInput.newLogin(
            title: _title.text.trim(),
            username: _username.text.trim(),
            url: _view.prefillUrl,
          )
        : WebTotpBindTargetInput.existing(entryId: entry!.entryId);
    final input = WebTotpBindConfirmInput(
      bindId: _view.bindId,
      target: target,
      overwriteConfirmed: !_createNew && _overwrite,
      crossSiteConfirmed: _crossSite,
    );
    _act(() => autofillConfirmWebTotpBind(input: input), save: true);
  }

  void _selectExisting(String entryId) {
    if (_busy || (!_createNew && entryId == _targetId)) return;
    setState(() {
      _targetId = entryId;
      _createNew = false;
      _overwrite = false;
      _crossSite = false;
    });
  }

  void _selectNew() {
    if (_busy || _createNew) return;
    setState(() {
      _targetId = null;
      _createNew = true;
      _overwrite = false;
      _crossSite = false;
    });
  }

  void _escape() {
    if (_busy) return;
    switch (_view.phase) {
      case WebTotpBindPhaseView_PendingConfirm():
        _cancel();
      case WebTotpBindPhaseView_Completed() || WebTotpBindPhaseView_Failed():
        _dismiss();
      case WebTotpBindPhaseView_Saving() ||
          WebTotpBindPhaseView_ReadbackUncertain():
        break;
    }
  }

  static String _errorText(WebTotpBindErrorView error) => switch (error) {
    WebTotpBindErrorView.unsupported => '当前页面不支持绑定验证码。',
    WebTotpBindErrorView.unavailable => '验证码服务暂不可用。',
    WebTotpBindErrorView.busy => '正在处理，请稍后重试。',
    WebTotpBindErrorView.denied => '没有权限绑定验证码。',
    WebTotpBindErrorView.cancelled => '已取消绑定。',
    WebTotpBindErrorView.timeout => '请求已超时，请重新发起绑定。',
    WebTotpBindErrorView.readOnly => '密码库为只读，无法保存。',
    WebTotpBindErrorView.draftActive => '有未保存的编辑草稿，请先处理。',
    WebTotpBindErrorView.saveBlocked => '上次保存尚未恢复，请先处理。',
    WebTotpBindErrorView.invalidUpload ||
    WebTotpBindErrorView.invalidImage ||
    WebTotpBindErrorView.unsupportedFormat => '无法读取此二维码图片。',
    WebTotpBindErrorView.tooLarge => '图片过大，请缩小后重试。',
    WebTotpBindErrorView.noQrFound => '未识别到二维码。',
    WebTotpBindErrorView.notOtpAuth => '不是验证码二维码。',
    WebTotpBindErrorView.unsupportedHotp => '不支持 HOTP 验证码。',
    WebTotpBindErrorView.multipleQrCodes => '不支持多个二维码。',
    WebTotpBindErrorView.invalidConfig => '验证码配置无效。',
    WebTotpBindErrorView.saveFailed => '保存失败，修改尚未保存。',
    WebTotpBindErrorView.readbackUncertain => '无法确认保存结果，未填入验证码。',
  };

  static String _matchText(WebTotpMatchLevelView level) => switch (level) {
    WebTotpMatchLevelView.host => '同主机',
    WebTotpMatchLevelView.site => '同站点',
    WebTotpMatchLevelView.manual => '手动匹配',
  };

  Widget _note(KUi ui, String text, {required bool error}) => Semantics(
    liveRegion: true,
    child: Container(
      padding: const EdgeInsets.all(KSpace.md),
      decoration: BoxDecoration(
        color: error ? ui.colors.errorContainer : ui.colors.orangeC,
        borderRadius: BorderRadius.circular(KRadius.control),
      ),
      child: Text(
        text,
        style: ui.style(
          ui.type.body,
          color: error ? ui.colors.onErrorContainer : ui.colors.onOrangeC,
        ),
      ),
    ),
  );

  Widget _source(KUi ui) {
    Widget line(String label, String value) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: ui.style(ui.type.caption, color: ui.colors.onSurfaceVariant),
        ),
        Text(value, style: ui.style(ui.type.body)),
      ],
    );
    return Container(
      key: const Key('workspace-web-totp-source'),
      padding: const EdgeInsets.all(KSpace.md),
      decoration: BoxDecoration(
        color: ui.colors.container,
        borderRadius: BorderRadius.circular(KRadius.control),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: KSpace.sm,
        children: [
          line('来源', _view.topOrigin),
          if (_view.crossSiteIframe) line('嵌入框架来源', _view.frameOrigin),
        ],
      ),
    );
  }

  Widget _preview(KUi ui) {
    const second = Duration.millisecondsPerSecond;
    final remaining = _remainingMs;
    final amount = remaining > 0 ? (remaining + second - 1) ~/ second : 0;
    final code = _view.currentCode;
    final half = (code?.length ?? 0) ~/ 2;
    final display = code != null && remaining > 0
        ? '${code.substring(0, half)} ${code.substring(half)}'
        : '—';
    const tabular = [engine.FontFeature.tabularFigures()];
    Widget metadata(String label, String value) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: ui.style(ui.type.caption, color: ui.colors.onTealC)),
        Text(value, style: ui.style(ui.type.body, color: ui.colors.onTealC)),
      ],
    );
    return Container(
      key: const Key('workspace-web-totp-preview'),
      padding: const EdgeInsets.all(KSpace.md),
      decoration: BoxDecoration(
        color: ui.colors.tealC,
        borderRadius: BorderRadius.circular(KRadius.control),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: KSpace.md,
        children: [
          if (_view.issuer case final issuer? when issuer.isNotEmpty)
            metadata('发行方', issuer),
          if (_view.account.isNotEmpty) metadata('账户', _view.account),
          metadata('配置', '${_view.digits} 位 · ${_view.period} 秒'),
          Text(
            display,
            key: const Key('workspace-web-totp-code'),
            style: ui
                .style(KTypeTokens.totpCode, color: ui.colors.onTealC)
                .copyWith(
                  fontFeatures: tabular,
                  letterSpacing: KTypeTokens.totpCodeSpacing,
                ),
          ),
          Text(
            '剩 $amount 秒',
            key: const Key('workspace-web-totp-countdown'),
            style: ui
                .style(ui.type.caption, color: ui.colors.onTealC)
                .copyWith(fontFeatures: tabular),
          ),
        ],
      ),
    );
  }

  Widget _targets(KUi ui) {
    final entries = _view.entries;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: KSpace.sm,
      children: [
        Text(
          entries.isEmpty ? '没有匹配条目' : '选择保存条目',
          style: ui.style(ui.type.fieldLabel),
        ),
        for (final entry in entries)
          KChoice(
            key: ValueKey('workspace-web-totp-target-${entry.entryId}'),
            label:
                '${entry.title}\n${entry.username} · ${_matchText(entry.matchLevel)}',
            selected: !_createNew && _targetId == entry.entryId,
            onPressed: () => _selectExisting(entry.entryId),
          ),
        KChoice(
          key: const Key('workspace-web-totp-target-new'),
          label: '新建条目',
          selected: _createNew,
          onPressed: _selectNew,
        ),
      ],
    );
  }

  Widget _targetDetails(KUi ui) {
    final entry = _entry;
    final needsCross =
        (_createNew && _view.crossSiteIframe) ||
        (entry != null && entry.requiresCrossSiteConfirm);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: KSpace.md,
      children: [
        if (_createNew) ...[
          KField(
            label: '条目名称',
            fieldKey: const Key('workspace-web-totp-title'),
            controller: _title,
            reserveValidationSpace: false,
            enabled: !_busy,
            onChanged: (_) => setState(() {}),
          ),
          KField(
            label: '用户名',
            fieldKey: const Key('workspace-web-totp-username'),
            controller: _username,
            reserveValidationSpace: false,
            enabled: !_busy,
          ),
          KField(
            label: '网址',
            fieldKey: const Key('workspace-web-totp-url'),
            controller: _url,
            reserveValidationSpace: false,
            enabled: false,
          ),
        ],
        if (entry != null && entry.requiresOverwriteConfirm) ...[
          _note(ui, '此条目已有验证码，保存后将替换。', error: false),
          KCheckChoice(
            key: const Key('workspace-web-totp-overwrite-confirm'),
            label: '确认替换已有验证码',
            value: _overwrite,
            onChanged: _busy
                ? null
                : (value) => setState(() => _overwrite = value),
          ),
        ],
        if (needsCross) ...[
          _note(
            ui,
            _view.crossSiteIframe
                ? '二维码来自嵌入的其他站点。请确认来源可信。'
                : '此条目与当前站点不匹配。请确认绑定目标。',
            error: false,
          ),
          KCheckChoice(
            key: const Key('workspace-web-totp-cross-site-confirm'),
            label: '确认来源可信',
            value: _crossSite,
            onChanged: _busy
                ? null
                : (value) => setState(() => _crossSite = value),
          ),
        ],
      ],
    );
  }

  Widget _status(KUi ui, String text) => Semantics(
    liveRegion: true,
    child: Text(text, style: ui.style(ui.type.body)),
  );

  (String, List<Widget>, List<Widget>) _layout(KUi ui) {
    if (_busy && _saving) {
      return ('绑定网页验证码', [_status(ui, '正在保存…')], const []);
    }
    switch (_view.phase) {
      case WebTotpBindPhaseView_PendingConfirm():
        return (
          '绑定网页验证码',
          [_source(ui), _preview(ui), _targets(ui), _targetDetails(ui)],
          [
            KButton(
              '取消',
              key: const Key('workspace-web-totp-cancel'),
              capsule: true,
              autofocus: true,
              onPressed: _busy ? null : _cancel,
            ),
            KButton(
              '保存并填充',
              key: const Key('workspace-web-totp-save'),
              kind: KButtonKind.primary,
              capsule: true,
              onPressed: _canSave ? _confirm : null,
            ),
          ],
        );
      case WebTotpBindPhaseView_Saving():
        return ('绑定网页验证码', [_status(ui, '正在保存…')], const []);
      case WebTotpBindPhaseView_ReadbackUncertain():
        return (
          '保存结果待确认',
          [
            _note(
              ui,
              _errorText(WebTotpBindErrorView.readbackUncertain),
              error: true,
            ),
          ],
          [
            KButton(
              '取消',
              key: const Key('workspace-web-totp-dismiss'),
              capsule: true,
              onPressed: _busy ? null : _dismiss,
            ),
            KButton(
              '重新核对',
              key: const Key('workspace-web-totp-retry-readback'),
              kind: KButtonKind.primary,
              capsule: true,
              autofocus: true,
              busy: _busy,
              onPressed: _busy ? null : _recheck,
            ),
          ],
        );
      case WebTotpBindPhaseView_Completed(:final filled):
        return (
          filled == true ? '已保存并填入验证码' : '已保存到密码库',
          [
            if (filled == false) ...[
              _status(ui, '未自动填入网页。'),
              _status(ui, '可在条目详情中查看或复制验证码。'),
            ] else if (filled == null)
              _status(ui, '可在条目详情中查看或复制验证码。'),
          ],
          [
            KButton(
              '完成',
              key: const Key('workspace-web-totp-finish'),
              kind: KButtonKind.primary,
              capsule: true,
              autofocus: true,
              onPressed: _busy ? null : _dismiss,
            ),
          ],
        );
      case WebTotpBindPhaseView_Failed(:final error):
        return (
          '无法绑定验证码',
          [_note(ui, _errorText(error), error: true)],
          [
            KButton(
              '关闭',
              key: const Key('workspace-web-totp-dismiss'),
              kind: KButtonKind.primary,
              capsule: true,
              autofocus: true,
              onPressed: _busy ? null : _dismiss,
            ),
          ],
        );
    }
  }

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    final (title, body, actions) = _layout(ui);
    return CallbackShortcuts(
      bindings: {const SingleActivator(LogicalKeyboardKey.escape): _escape},
      child: Center(
        child: KDialogShell(
          key: const Key('workspace-web-totp-bind'),
          title: title,
          showClose: false,
          footer: actions.isEmpty
              ? null
              : Wrap(
                  alignment: WrapAlignment.end,
                  spacing: KSpace.sm,
                  runSpacing: KSpace.sm,
                  children: actions,
                ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: KSpace.md,
            children: body,
          ),
        ),
      ),
    );
  }
}
