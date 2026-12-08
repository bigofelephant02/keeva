part of 'app_shell.dart';

/// Shared TOTP preview. Rust supplies every value. Keys are
/// `<keyPrefix>-preview`, `<keyPrefix>-code` and `<keyPrefix>-countdown`.
class _TotpPreviewCard extends StatelessWidget {
  const _TotpPreviewCard({
    required this.keyPrefix,
    required this.issuer,
    required this.account,
    required this.digits,
    required this.period,
    required this.code,
    required this.remainingMs,
  });

  final String keyPrefix;
  final String? issuer;
  final String account;
  final int digits, period, remainingMs;
  final String? code;

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    const second = Duration.millisecondsPerSecond;
    final amount = remainingMs > 0 ? (remainingMs + second - 1) ~/ second : 0;
    final value = code;
    final half = (value?.length ?? 0) ~/ 2;
    final display = value != null && remainingMs > 0
        ? '${value.substring(0, half)} ${value.substring(half)}'
        : '—';
    const tabular = [engine.FontFeature.tabularFigures()];
    Widget metadata(String label, String text) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: ui.style(ui.type.caption, color: ui.colors.onTealC)),
        Text(text, style: ui.style(ui.type.body, color: ui.colors.onTealC)),
      ],
    );
    return Container(
      key: Key('$keyPrefix-preview'),
      padding: const EdgeInsets.all(KSpace.md),
      decoration: BoxDecoration(
        color: ui.colors.tealC,
        borderRadius: BorderRadius.circular(KRadius.control),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: KSpace.md,
        children: [
          if (issuer case final name? when name.isNotEmpty)
            metadata('发行方', name),
          if (account.isNotEmpty) metadata('账户', account),
          metadata('配置', '$digits 位 · $period 秒'),
          Text(
            display,
            key: Key('$keyPrefix-code'),
            style: ui
                .style(KTypeTokens.totpCode, color: ui.colors.onTealC)
                .copyWith(
                  fontFeatures: tabular,
                  letterSpacing: KTypeTokens.totpCodeSpacing,
                ),
          ),
          Text(
            '剩 $amount 秒',
            key: Key('$keyPrefix-countdown'),
            style: ui
                .style(ui.type.caption, color: ui.colors.onTealC)
                .copyWith(fontFeatures: tabular),
          ),
        ],
      ),
    );
  }
}

class _DraftTotpSetupDialog extends StatefulWidget {
  const _DraftTotpSetupDialog({
    super.key,
    required this.session,
    required this.revision,
    required this.host,
    required this.hasTotp,
    required this.nextOperation,
    required this.onApplied,
    required this.onClose,
  });

  final String session, revision;
  final EffectHost host;
  final bool hasTotp;
  final BigInt Function() nextOperation;
  final ValueChanged<DraftView> onApplied;
  final VoidCallback onClose;

  @override
  State<_DraftTotpSetupDialog> createState() => _DraftTotpSetupDialogState();
}

class _DraftTotpSetupDialogState extends State<_DraftTotpSetupDialog>
    with WidgetsBindingObserver {
  final _input = TextEditingController();
  final _inputFocus = FocusNode();
  final _imageFocus = FocusNode();
  final _pasteFocus = FocusNode();
  final _screenFocus = FocusNode();
  final _cameraFocus = FocusNode();
  final _albumFocus = FocusNode();
  final _manualFocus = FocusNode();
  final _confirmFocus = FocusNode();
  TotpPreviewView? _preview;
  TotpSetupErrorView? _persistentError;
  TotpSetupSourceView? _lastSource;
  String? _inputError;
  Timer? _timer;
  VoidCallback? _releaseDrop;
  FocusNode? _sourceFocus;
  int _flight = 0;
  bool _busy = false;
  bool _manual = false;
  bool _closed = false;
  bool _disposed = false;

  bool get _desktop => usesDesktopWindows(Theme.of(context).platform);
  bool get _canRead =>
      !_busy &&
      (_persistentError == null ||
          _persistentError == TotpSetupErrorView.screenPermissionDenied);
  int get _remainingMs =>
      (_preview?.validUntilMs.toInt() ?? 0) -
      DateTime.now().millisecondsSinceEpoch;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _registerDrop();
  }

  void _registerDrop() {
    _releaseDrop = widget.host.pushDropContext(
      DropContextView.totpSetup(
        session: widget.session,
        revision: widget.revision,
      ),
      onDrop: _onDrop,
    );
  }

  @override
  void didUpdateWidget(_DraftTotpSetupDialog oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.session == widget.session &&
        oldWidget.revision == widget.revision &&
        identical(oldWidget.host, widget.host)) {
      return;
    }
    _releaseDrop?.call();
    _releaseDrop = null;
    if (!_closed) {
      _invalidate(session: oldWidget.session, host: oldWidget.host);
      _registerDrop();
    }
  }

  static Future<void> _discardRun(Future<List<EventView>> task) async {
    try {
      await task;
    } on Object {
      // A revoked run must still finish its host receipts. It owns no UI feedback.
    }
  }

  void _cancelRust(String session, EffectHost host) {
    // Revoke synchronously before the effect runner can yield to another dialog.
    final reply = workspaceCancelDraftTotpSetup(session: session);
    unawaited(_discardRun(host.run(reply)));
  }

  void _invalidate({String? session, EffectHost? host}) {
    _flight += 1;
    _timer?.cancel();
    _timer = null;
    _preview = null;
    _busy = false;
    _persistentError = null;
    _inputError = null;
    _input.clear();
    _dismissToast();
    _cancelRust(session ?? widget.session, host ?? widget.host);
  }

  void _close() {
    if (_closed) return;
    _closed = true;
    _releaseDrop?.call();
    _releaseDrop = null;
    _invalidate();
    widget.onClose();
  }

  @override
  void dispose() {
    _disposed = true;
    WidgetsBinding.instance.removeObserver(this);
    _releaseDrop?.call();
    _releaseDrop = null;
    if (!_closed) {
      _closed = true;
      _invalidate();
    }
    _timer?.cancel();
    _preview = null;
    _dismissToast();
    _input.dispose();
    _inputFocus.dispose();
    _imageFocus.dispose();
    _pasteFocus.dispose();
    _screenFocus.dispose();
    _cameraFocus.dispose();
    _albumFocus.dispose();
    _manualFocus.dispose();
    _confirmFocus.dispose();
    super.dispose();
  }

  void _dismissToast() {
    if (_disposed || !mounted) return;
    KStatusToast.dismiss(context);
  }

  void _showErrorToast(String message) {
    if (!mounted || _closed) return;
    KStatusToast.show(context, message, tone: KToastTone.error);
  }

  bool _owns(int flight, String revision) =>
      mounted && !_closed && flight == _flight && revision == widget.revision;

  void _startRead() {
    _timer?.cancel();
    _timer = null;
    _dismissToast();
    setState(() {
      _busy = true;
      _manual = false;
      _preview = null;
      _persistentError = null;
      _inputError = null;
      _input.clear();
    });
  }

  Future<void> _read(
    ReplyView Function() request,
    TotpSetupSourceView source,
    FocusNode focus,
  ) async {
    if (!_canRead || _closed) return;
    _sourceFocus = focus;
    _lastSource = source;
    final flight = ++_flight;
    final revision = widget.revision;
    _startRead();
    try {
      final task = widget.host.run(request());
      await _consumeRun(task, flight, revision, source);
    } on TotpSetupErrorView catch (error) {
      if (_owns(flight, revision)) _fail(error, source);
    } on Exception {
      if (_owns(flight, revision)) {
        _fail(TotpSetupErrorView.fileReadFailed, source);
      }
    }
  }

  void _onDrop(Future<List<EventView>> task) {
    if (_closed || !mounted || !_canRead) {
      // Rust receives the drop even when busy. Do not replace the first run.
      unawaited(_discardRun(task));
      return;
    }
    _sourceFocus = _imageFocus;
    final flight = ++_flight;
    final revision = widget.revision;
    _startRead();
    unawaited(
      _consumeRun(task, flight, revision, TotpSetupSourceView.dropImage),
    );
  }

  Future<void> _consumeRun(
    Future<List<EventView>> task,
    int flight,
    String revision,
    TotpSetupSourceView source,
  ) async {
    try {
      final events = await task;
      if (!_owns(flight, revision)) return;
      final status = events.whereType<EventView_TotpSetup>().lastOrNull?.status;
      switch (status) {
        case TotpSetupStatusView_Preview(:final preview):
          _showPreview(preview);
        case TotpSetupStatusView_Failed(:final source, :final error):
          _fail(error, source);
        case TotpSetupStatusView_Cancelled() || null:
          setState(() => _busy = false);
          _restoreSourceFocus();
      }
    } on TotpSetupErrorView catch (error) {
      if (_owns(flight, revision)) _fail(error, source);
    } on Exception {
      if (_owns(flight, revision)) {
        _fail(TotpSetupErrorView.fileReadFailed, source);
      }
    }
  }

  void _pickImage() => _read(
    () => workspaceBeginDraftTotpPickImage(
      session: widget.session,
      revision: widget.revision,
    ),
    TotpSetupSourceView.pickImage,
    _imageFocus,
  );

  void _pasteImage() => _read(
    () => workspaceBeginDraftTotpClipboardImage(
      session: widget.session,
      revision: widget.revision,
    ),
    TotpSetupSourceView.clipboardImage,
    _pasteFocus,
  );

  void _scanScreen() => _read(
    () => workspaceBeginDraftTotpScreenCapture(
      session: widget.session,
      revision: widget.revision,
    ),
    TotpSetupSourceView.screenCapture,
    _screenFocus,
  );

  void _captureCamera() => _read(
    () => workspaceBeginDraftTotpCameraImage(
      session: widget.session,
      revision: widget.revision,
    ),
    TotpSetupSourceView.cameraImage,
    _cameraFocus,
  );

  void _pickPhoto() => _read(
    () => workspaceBeginDraftTotpPhotoImage(
      session: widget.session,
      revision: widget.revision,
    ),
    TotpSetupSourceView.photoImage,
    _albumFocus,
  );

  void _restoreSourceFocus() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _closed) return;
      final focus = _sourceFocus ?? _imageFocus;
      if (focus.context != null) focus.requestFocus();
    });
  }

  void _cancelRead() {
    if (_closed) return;
    setState(_invalidate);
    _restoreSourceFocus();
  }

  void _reselect() {
    if (_closed) return;
    setState(() {
      _invalidate();
      _manual = false;
    });
    _restoreSourceFocus();
  }

  void _enterManual() {
    if (!_canRead || _closed) return;
    _sourceFocus = _manualFocus;
    setState(() {
      _invalidate();
      _manual = true;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && !_closed) _inputFocus.requestFocus();
    });
  }

  void _previewManual() {
    if (_busy || _closed || _input.text.trim().isEmpty) return;
    _flight += 1;
    _dismissToast();
    try {
      final preview = workspacePreviewDraftTotpManual(
        session: widget.session,
        revision: widget.revision,
        input: _input.text,
      );
      _input.clear();
      _showPreview(preview);
    } on TotpSetupErrorView catch (error) {
      _fail(error, TotpSetupSourceView.manual);
    }
  }

  void _showPreview(TotpPreviewView preview, {bool focusConfirm = true}) {
    setState(() {
      _busy = false;
      _manual = false;
      _preview = preview;
      _persistentError = null;
      _inputError = null;
    });
    _scheduleTick();
    if (focusConfirm) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !_closed && _preview != null) {
          _confirmFocus.requestFocus();
        }
      });
    }
  }

  static String _errorText(
    TotpSetupErrorView error, [
    TotpSetupSourceView? source,
  ]) => switch (error) {
    TotpSetupErrorView.multipleQrCodes => '不支持多个二维码。',
    TotpSetupErrorView.noQrFound => '未识别到二维码。',
    TotpSetupErrorView.notOtpAuth => '不是验证码二维码。',
    TotpSetupErrorView.unsupportedHotp => '不支持 HOTP 验证码。',
    TotpSetupErrorView.fileReadFailed ||
    TotpSetupErrorView.invalidImage => '无法读取此图片。',
    TotpSetupErrorView.unsupportedFormat => '仅支持 PNG 或 JPEG。',
    TotpSetupErrorView.tooLarge => '图片过大，请缩小后重试。',
    TotpSetupErrorView.clipboardEmpty => '剪贴板中没有图片。',
    TotpSetupErrorView.screenUnavailable =>
      source == TotpSetupSourceView.cameraImage ? '当前设备没有可用相机。' : '当前没有可用显示器。',
    TotpSetupErrorView.unsupportedPlatform => '当前平台暂不支持此操作。',
    TotpSetupErrorView.invalidConfig ||
    TotpSetupErrorView.unrecognizedTotp => '验证码配置无效。',
    TotpSetupErrorView.screenPermissionDenied =>
      source == TotpSetupSourceView.cameraImage
          ? '未获得相机权限，请在系统设置中开启。'
          : '未获得屏幕录制权限，请在系统设置中开启。',
    TotpSetupErrorView.readOnly => '密码库只读，无法设置验证码。',
    TotpSetupErrorView.saveBlocked => '保存已阻塞，请先处理密码库冲突。',
    TotpSetupErrorView.busy => '正在处理验证码，请稍后重试。',
    TotpSetupErrorView.staleSession ||
    TotpSetupErrorView.staleRevision ||
    TotpSetupErrorView.noDraft => '草稿已失效，请关闭后重试。',
  };

  void _fail(TotpSetupErrorView error, TotpSetupSourceView source) {
    _timer?.cancel();
    _timer = null;
    _lastSource = source;
    final persistent = switch (error) {
      TotpSetupErrorView.screenPermissionDenied ||
      TotpSetupErrorView.readOnly ||
      TotpSetupErrorView.saveBlocked ||
      TotpSetupErrorView.staleSession ||
      TotpSetupErrorView.staleRevision ||
      TotpSetupErrorView.noDraft => true,
      _ => false,
    };
    final manualInvalid = source == TotpSetupSourceView.manual && !persistent;
    setState(() {
      _busy = false;
      _preview = null;
      _persistentError = persistent ? error : null;
      _inputError = manualInvalid ? _errorText(error, source) : null;
      _manual = manualInvalid;
    });
    if (manualInvalid) {
      _inputFocus.requestFocus();
    } else if (!persistent) {
      _showErrorToast(_errorText(error, source));
      _restoreSourceFocus();
    }
  }

  void _scheduleTick() {
    _timer?.cancel();
    if (_preview == null || _closed) return;
    const second = Duration.millisecondsPerSecond;
    final remaining = _remainingMs;
    final next = remaining > 0 ? (remaining - 1) % second + 1 : second;
    _timer = Timer(Duration(milliseconds: next), () {
      if (!mounted || _closed || _preview == null) return;
      if (_remainingMs <= 0) {
        _refresh();
      } else {
        setState(() {});
        _scheduleTick();
      }
    });
  }

  void _refresh() {
    final preview = _preview;
    if (preview == null || _closed) return;
    try {
      _showPreview(
        workspaceRefreshDraftTotpPreview(
          session: widget.session,
          revision: widget.revision,
          candidate: preview.candidate,
        ),
        focusConfirm: false,
      );
    } on TotpSetupErrorView catch (error) {
      _fail(error, preview.source);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (_closed || _preview == null) return;
    if (state == AppLifecycleState.resumed) {
      _refresh();
    } else {
      _timer?.cancel();
      _timer = null;
      setState(() {});
    }
  }

  void _confirm() {
    final preview = _preview;
    if (_closed || _busy || preview == null || _remainingMs <= 0) return;
    try {
      final draft = workspaceConfirmDraftTotpCandidate(
        session: widget.session,
        revision: widget.revision,
        operation: widget.nextOperation(),
        candidate: preview.candidate,
      );
      // Confirmation consumed the candidate. Disposing must not cancel a new run.
      _closed = true;
      _flight += 1;
      _timer?.cancel();
      _preview = null;
      _releaseDrop?.call();
      _releaseDrop = null;
      _dismissToast();
      widget.onApplied(draft);
      widget.onClose();
    } on DraftIssueView catch (error) {
      if (error.kind == DraftIssueKindView.stale) {
        _fail(TotpSetupErrorView.staleRevision, preview.source);
      } else if (error.kind == DraftIssueKindView.busy) {
        _fail(TotpSetupErrorView.saveBlocked, preview.source);
      } else {
        _timer?.cancel();
        setState(() {
          _preview = null;
          _busy = false;
        });
        _showErrorToast(_draftIssueText(error.kind));
      }
    } on TotpSetupErrorView catch (error) {
      _fail(error, preview.source);
    }
  }

  Widget _dropzone(KUi ui) {
    final body = Padding(
      padding: const EdgeInsets.all(KSpace.lg),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        spacing: KSpace.sm,
        children: [
          GlyphIcon(Glyph.paperclip, color: ui.colors.onSurfaceVariant),
          Text('拖入二维码图片，或点击选择', style: ui.style(ui.type.body)),
          Text(
            '支持 PNG、JPEG',
            style: ui.style(ui.type.caption, color: ui.colors.onSurfaceVariant),
          ),
        ],
      ),
    );
    return DecoratedBox(
      key: const Key('workspace-totp-dropzone'),
      decoration: BoxDecoration(
        color: ui.colors.container,
        border: Border.all(color: ui.colors.outline),
        borderRadius: BorderRadius.circular(KRadius.control),
      ),
      child: _canRead
          ? KListAction(
              label: '拖入二维码图片，或点击选择。支持 PNG、JPEG',
              focusNode: _imageFocus,
              onPressed: _pickImage,
              child: body,
            )
          : Semantics(
              button: true,
              enabled: false,
              label: '拖入二维码图片，或点击选择。支持 PNG、JPEG',
              child: ExcludeSemantics(child: body),
            ),
    );
  }

  Widget _sources(KUi ui) {
    if (!_desktop) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: KSpace.sm,
        children: [
          KButton(
            '扫描二维码',
            key: const Key('workspace-totp-mobile-scan'),
            focusNode: _cameraFocus,
            glyph: Glyph.search,
            kind: KButtonKind.primary,
            layout: KButtonLayout.form,
            onPressed: _canRead ? _captureCamera : null,
          ),
          KButton(
            '从相册选图',
            key: const Key('workspace-totp-mobile-album'),
            focusNode: _albumFocus,
            glyph: Glyph.folder,
            kind: KButtonKind.tonal,
            layout: KButtonLayout.form,
            onPressed: _canRead ? _pickPhoto : null,
          ),
          KButton(
            '手动输入',
            key: const Key('workspace-totp-manual'),
            focusNode: _manualFocus,
            glyph: Glyph.key,
            kind: KButtonKind.neutral,
            layout: KButtonLayout.form,
            onPressed: _canRead ? _enterManual : null,
          ),
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: KSpace.md,
      children: [
        _dropzone(ui),
        Wrap(
          spacing: KSpace.sm,
          runSpacing: KSpace.sm,
          children: [
            KButton(
              '读取剪贴板',
              key: const Key('workspace-totp-paste'),
              focusNode: _pasteFocus,
              glyph: Glyph.copy,
              capsule: true,
              kind: KButtonKind.quiet,
              onPressed: _canRead ? _pasteImage : null,
            ),
            KButton(
              '扫描屏幕',
              key: const Key('workspace-totp-screen'),
              focusNode: _screenFocus,
              glyph: Glyph.search,
              capsule: true,
              kind: KButtonKind.quiet,
              onPressed: _canRead ? _scanScreen : null,
            ),
            KButton(
              '手动输入',
              key: const Key('workspace-totp-manual'),
              focusNode: _manualFocus,
              glyph: Glyph.key,
              capsule: true,
              kind: KButtonKind.quiet,
              onPressed: _canRead ? _enterManual : null,
            ),
          ],
        ),
      ],
    );
  }

  Widget _persistentMessage(KUi ui, TotpSetupErrorView error) {
    final permission = error == TotpSetupErrorView.screenPermissionDenied;
    return Semantics(
      liveRegion: true,
      child: Container(
        key: Key(
          permission ? 'workspace-totp-permission' : 'workspace-totp-guard',
        ),
        padding: const EdgeInsets.all(KSpace.md),
        decoration: BoxDecoration(
          color: permission ? ui.colors.orangeC : ui.colors.errorContainer,
          borderRadius: BorderRadius.circular(KRadius.control),
        ),
        child: Text(
          _errorText(error, _lastSource),
          style: ui.style(
            ui.type.body,
            color: permission
                ? ui.colors.onOrangeC
                : ui.colors.onErrorContainer,
          ),
        ),
      ),
    );
  }

  Widget _previewBody(KUi ui, TotpPreviewView preview) => _TotpPreviewCard(
    keyPrefix: 'workspace-totp',
    issuer: preview.issuer,
    account: preview.account,
    digits: preview.digits,
    period: preview.period,
    code: preview.code,
    remainingMs: _remainingMs,
  );

  Widget _panel(KUi ui) {
    final preview = _preview;
    final compact = MediaQuery.sizeOf(context).width < KBreakpoint.medium;
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): _close,
        if (_desktop && !_manual) ...{
          const SingleActivator(LogicalKeyboardKey.keyV, meta: true):
              _pasteImage,
          const SingleActivator(LogicalKeyboardKey.keyV, control: true):
              _pasteImage,
        },
      },
      child: KDialogShell(
        compact: compact,
        title: widget.hasTotp ? '更换验证码' : '设置验证码',
        leading:
            compact &&
                (preview != null ||
                    _persistentError ==
                        TotpSetupErrorView.screenPermissionDenied ||
                    _manual)
            ? KIconAction(
                key: const Key('workspace-totp-reselect'),
                label: '重新选择',
                glyph: Glyph.back,
                style: KIconActionStyle.liquidToolbar,
                onPressed: _busy ? null : _reselect,
              )
            : null,
        closeKey: const Key('workspace-totp-close'),
        onClose: _close,
        focusClose: true,
        footer: compact && preview == null && !_manual
            ? null
            : Wrap(
                alignment: WrapAlignment.end,
                spacing: KSpace.sm,
                runSpacing: KSpace.sm,
                children: [
                  if (!compact || preview != null)
                    KButton('取消', capsule: true, onPressed: _close),
                  if (preview != null)
                    KButton(
                      preview.replacesExisting ? '更换' : '添加',
                      key: const Key('workspace-totp-confirm'),
                      focusNode: _confirmFocus,
                      kind: KButtonKind.primary,
                      capsule: true,
                      onPressed: _busy || _remainingMs <= 0 ? null : _confirm,
                    )
                  else if (_manual)
                    KButton(
                      '预览',
                      key: const Key('workspace-totp-manual-preview'),
                      kind: KButtonKind.primary,
                      capsule: true,
                      onPressed: _busy || _input.text.trim().isEmpty
                          ? null
                          : _previewManual,
                    ),
                ],
              ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: KSpace.md,
          children: [
            if (preview != null)
              _previewBody(ui, preview)
            else if (_manual)
              KField(
                label: '密钥或配置链接',
                hint: '粘贴密钥或 otpauth 链接',
                fieldKey: const Key('workspace-draft-prompt-input'),
                controller: _input,
                focusNode: _inputFocus,
                reserveValidationSpace: false,
                sensitive: true,
                obscure: true,
                error: _inputError,
                enabled: !_busy,
                onChanged: (_) => setState(() => _inputError = null),
                onSubmitted: (_) => _previewManual(),
              )
            else
              _sources(ui),
            if (_busy) ...[
              Semantics(
                liveRegion: true,
                child: Text('正在读取图片…', style: ui.style(ui.type.body)),
              ),
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: KButton(
                  '取消识别',
                  key: const Key('workspace-totp-cancel-read'),
                  onPressed: _cancelRead,
                ),
              ),
            ],
            if (_persistentError case final error?)
              _persistentMessage(ui, error),
            if (!compact &&
                (preview != null ||
                    _persistentError ==
                        TotpSetupErrorView.screenPermissionDenied ||
                    _manual))
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: KButton(
                  '重新选择',
                  key: const Key('workspace-totp-reselect'),
                  kind: KButtonKind.quiet,
                  onPressed: _busy ? null : _reselect,
                ),
              ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    return _panel(ui);
  }
}
