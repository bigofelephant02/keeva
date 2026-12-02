part of 'app_shell.dart';

class _LibrarySettingsPanel extends StatefulWidget {
  const _LibrarySettingsPanel({
    super.key,
    required this.session,
    required this.original,
    required this.vaultName,
    required this.fileName,
    this.keyFileName,
    this.pendingSettings,
    required this.onSettingsReadback,
    this.pendingCredential,
    required this.onCredentialReadback,
    required this.compact,
    required this.host,
    required this.onClose,
    required this.onSaved,
  });

  final String session;
  final LibrarySettingsView original;
  final String vaultName, fileName;
  final String? keyFileName;
  final BigInt? pendingSettings;
  final ValueChanged<BigInt?> onSettingsReadback;
  final BigInt? pendingCredential;
  final ValueChanged<BigInt?> onCredentialReadback;
  final bool compact;
  final EffectHost host;
  final VoidCallback onClose, onSaved;

  @override
  State<_LibrarySettingsPanel> createState() => _LibrarySettingsPanelState();
}

class _LibrarySettingsPanelState extends State<_LibrarySettingsPanel> {
  late final _name = TextEditingController(text: widget.original.name ?? '');
  late final _count = TextEditingController(
    text: _limitText(widget.original.historyMaxItems),
  );
  late final _originalSizeText = _sizeText(widget.original.historyMaxSize);
  late final _size = TextEditingController(text: _originalSizeText);
  final _countFocus = FocusNode();
  final _sizeFocus = FocusNode();
  final _saveFocus = FocusNode();
  late bool _recycle = widget.original.recycleEnabled;
  LibrarySettingsPreviewView? _preview;
  late DraftSaveIssueView? _issue = widget.pendingSettings == null
      ? null
      : DraftSaveIssueView.readbackUnavailable;
  bool _saving = false;
  late BigInt? _readback = widget.pendingSettings;
  _LibraryDiscard? _discard;
  FocusNode? _confirmationOrigin;
  final _credentialToggleFocus = FocusNode();
  final _credentialsKey = GlobalKey<_LibraryCredentialsFormState>();
  late bool _credentialsOpen = widget.pendingCredential != null;
  late BigInt? _credentialReference = widget.pendingCredential;

  bool get _changed =>
      _name.text != (widget.original.name ?? '') ||
      _count.text != _limitText(widget.original.historyMaxItems) ||
      _size.text != _originalSizeText ||
      _recycle != widget.original.recycleEnabled;

  String _limitText(PlatformInt64? value) =>
      value == null || value == PlatformInt64Util.from(-1)
      ? ''
      : value.toString();

  PlatformInt64? _limit(String text, PlatformInt64? original) {
    final trimmed = text.trim();
    if (trimmed == _limitText(original)) return null;
    final value = trimmed.isEmpty ? -1 : int.tryParse(trimmed, radix: 10);
    if (value == null) throw DraftSaveIssueView.invalidHistoryLimit;
    return PlatformInt64Util.from(value);
  }

  static final _bytesPerMiB = BigInt.from(1024 * 1024);
  static final _maxBytes = (BigInt.one << 63) - BigInt.one;
  static final _decimal = RegExp(
    r'^[+]?([0-9]*)(?:\.([0-9]*))?(?:[eE]([+-]?[0-9]+))?$',
  );

  String _sizeText(PlatformInt64? value) {
    final text = _limitText(value);
    if (text.isEmpty) return text;
    final bytes = BigInt.parse(text);
    final whole = bytes ~/ _bytesPerMiB;
    final remainder = bytes.abs().remainder(_bytesPerMiB);
    if (remainder == BigInt.zero) return whole.toString();
    // The denominator is a power of two. Every value has a finite decimal.
    final fraction = (remainder * BigInt.from(5).pow(20))
        .toString()
        .padLeft(20, '0')
        .replaceFirst(RegExp(r'0+$'), '');
    return '${bytes.isNegative ? '-' : ''}${whole.abs()}.$fraction';
  }

  PlatformInt64? _sizeLimit() {
    final text = _size.text.trim();
    if (text == _originalSizeText) return null;
    if (text.isEmpty) return PlatformInt64Util.from(-1);
    final match = _decimal.firstMatch(text);
    if (match == null) throw DraftSaveIssueView.invalidHistoryLimit;
    final whole = match[1]!;
    final fraction = match[2] ?? '';
    if (whole.isEmpty && fraction.isEmpty) {
      throw DraftSaveIssueView.invalidHistoryLimit;
    }
    final digits = '$whole$fraction'.replaceFirst(RegExp(r'^0+'), '');
    if (digits.isEmpty) return PlatformInt64Util.from(0);
    final exponent = BigInt.parse(match[3] ?? '0');
    final position = BigInt.from(digits.length - fraction.length) + exponent;
    if (position > BigInt.from(13)) {
      throw DraftSaveIssueView.invalidHistoryLimit;
    }
    // Less than half a byte rounds to zero. Bound the exponent before pow().
    if (position < BigInt.from(-6)) return PlatformInt64Util.from(0);
    final scale = digits.length - position.toInt();
    final bytes = BigInt.parse(digits) * _bytesPerMiB;
    final ten = BigInt.from(10);
    final BigInt rounded;
    if (scale > 0) {
      final divisor = ten.pow(scale);
      rounded = (bytes + (divisor >> 1)) ~/ divisor;
    } else {
      rounded = bytes * ten.pow(-scale);
    }
    if (rounded > _maxBytes) throw DraftSaveIssueView.invalidHistoryLimit;
    return PlatformInt64Util.from(rounded.toInt());
  }

  _LibraryCredentialsFormState? get _credentials =>
      _credentialsOpen ? _credentialsKey.currentState : null;
  bool get _credentialsDirty => _credentials?.dirty ?? false;
  bool get _credentialsBusy => _credentials?.busy ?? false;
  bool get _busy => _saving || _credentialsBusy;

  void _edit() => setState(() => _issue = null);

  void _review() {
    if (_busy || _credentialsDirty || _credentialReference != null) return;
    try {
      final original = widget.original;
      final preview = workspacePreviewLibrarySettings(
        session: widget.session,
        edit: LibrarySettingsEditView(
          name: _name.text == (original.name ?? '') ? null : _name.text,
          historyMaxItems: _limit(_count.text, original.historyMaxItems),
          historyMaxSize: _sizeLimit(),
          recycleEnabled: _recycle == original.recycleEnabled ? null : _recycle,
        ),
      );
      if (preview.removedVersions == BigInt.zero) {
        unawaited(_save(preview.reference, confirmed: false));
      } else {
        _showConfirmation(() => _preview = preview);
      }
    } on DraftSaveIssueView catch (issue) {
      setState(() => _issue = issue);
    }
  }

  void _showConfirmation(VoidCallback show) {
    _confirmationOrigin = FocusManager.instance.primaryFocus;
    _confirmationOrigin?.unfocus();
    setState(show);
  }

  void _resume(VoidCallback dismiss) {
    final origin = _confirmationOrigin;
    _confirmationOrigin = null;
    setState(dismiss);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && origin?.context != null) origin?.requestFocus();
    });
  }

  void back() {
    if (_busy) return;
    if (_discard != null) {
      _resume(() => _discard = null);
      return;
    }
    final preview = _preview;
    if (preview == null) {
      if ((_readback == null && _changed) || _credentialsDirty) {
        _showConfirmation(() => _discard = _LibraryDiscard.page);
      } else {
        widget.onClose();
      }
      return;
    }
    try {
      workspaceCancelLibrarySettings(
        session: widget.session,
        reference: preview.reference,
      );
    } on DraftSaveIssueView catch (issue) {
      if (issue != DraftSaveIssueView.expired) {
        setState(() => _issue = issue);
        return;
      }
    }
    _resume(() => _preview = null);
  }

  void _toggleCredentials() {
    if (_busy) return;
    if (!_credentialsOpen) {
      setState(() => _credentialsOpen = true);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _credentials?.requestInputFocus();
      });
    } else if (_credentialsDirty) {
      _showConfirmation(() => _discard = _LibraryDiscard.credentials);
    } else {
      _collapseCredentials();
    }
  }

  void _collapseCredentials() {
    setState(() {
      _discard = null;
      _credentialsOpen = false;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _credentialToggleFocus.requestFocus();
    });
  }

  Future<void> _save(BigInt reference, {required bool confirmed}) async {
    if (_busy) return;
    setState(() {
      _saving = true;
      _preview = null;
      _confirmationOrigin = null;
      if (_readback == null) _issue = null;
    });
    try {
      final result = await widget.host.runSave(
        workspaceSaveLibrarySettings(
          session: widget.session,
          reference: reference,
          confirmed: confirmed,
        ),
      );
      if (!mounted) return;
      if (_saveResult(result) is! SaveEventView_LibrarySettingsSaved) {
        throw _saveIssue(result);
      }
      widget.onSettingsReadback(null);
      widget.onSaved();
    } on DraftSaveIssueView catch (issue) {
      if (!mounted) return;
      final readback = switch (issue) {
        DraftSaveIssueView.readbackUnavailable => reference,
        DraftSaveIssueView.busy => _readback,
        _ => null,
      };
      widget.onSettingsReadback(readback);
      setState(() {
        _issue = readback != null
            ? DraftSaveIssueView.readbackUnavailable
            : issue;
        _readback = readback;
      });
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<_LibraryKeyFile?> _selectCredentialKeyFile(ReplyView reply) async {
    final events = await widget.host.run(reply);
    return switch (_saveResult(events)) {
      SaveEventView_CredentialKeyFilePicked(:final selection) => (
        name: selection.displayName,
        reference: selection.reference,
      ),
      SaveEventView_CredentialKeyFileFailed(:final issue) => throw issue,
      _ => null,
    };
  }

  Future<void> _releaseCredentialKeyFile(
    EffectHost host,
    String session,
    BigInt reference,
  ) async {
    try {
      await host.run(
        workspaceClearCredentialKeyFile(session: session, reference: reference),
      );
    } on DraftSaveIssueView catch (issue) {
      if (mounted && issue != DraftSaveIssueView.expired) {
        showToast(context, draftSaveIssueText(issue));
      }
    }
  }

  void _setCredentialReference(BigInt? reference) {
    if (!mounted) return;
    _credentialReference = reference;
    widget.onCredentialReadback(reference);
  }

  Future<_CredentialSaveResult> _saveCredential({
    required String currentPassword,
    required String newPassword,
    required String confirmation,
    required _LibraryKeyFilePolicy keyFilePolicy,
    required BigInt? pickedReference,
  }) async {
    final host = widget.host;
    try {
      final request = await workspaceChangeCredentials(
        session: widget.session,
        change: CredentialChangeView(
          currentPassword: currentPassword,
          newPassword: newPassword,
          confirmation: confirmation,
          keyFile: switch (keyFilePolicy) {
            _LibraryKeyFilePolicy.keep => CredentialKeyFileChangeView.keep,
            _LibraryKeyFilePolicy.remove => CredentialKeyFileChangeView.remove,
            _LibraryKeyFilePolicy.replace || _LibraryKeyFilePolicy.generate =>
              CredentialKeyFileChangeView.replace,
          },
          pickedReference: pickedReference,
        ),
      );
      _setCredentialReference(request.reference);
      return await _finishCredentialSave(host, Future.value(request.reply));
    } on DraftSaveIssueView catch (issue) {
      return (issue: draftSaveIssueText(issue), verify: false);
    }
  }

  Future<_CredentialSaveResult> _verifyCredential() {
    final reference = _credentialReference;
    return reference == null
        ? Future.value((issue: '暂时无法确认保存结果', verify: false))
        : _finishCredentialSave(
            widget.host,
            workspaceRetryCredentialsReadback(
              session: widget.session,
              reference: reference,
            ),
          );
  }

  Future<_CredentialSaveResult> _finishCredentialSave(
    EffectHost host,
    Future<ReplyView> request,
  ) async {
    DraftSaveIssueView? issue;
    try {
      final events = await host.runSave(request);
      if (_saveResult(events) is! SaveEventView_CredentialsSaved) {
        issue = _saveIssue(events);
      }
    } on DraftSaveIssueView catch (failure) {
      issue = failure;
    }
    final uncertain =
        issue == DraftSaveIssueView.readbackUnavailable ||
        (issue == DraftSaveIssueView.busy && _credentialReference != null);
    if (!uncertain) _setCredentialReference(null);
    return (
      issue: issue == null
          ? null
          : draftSaveIssueText(
              uncertain ? DraftSaveIssueView.readbackUnavailable : issue,
            ),
      verify: uncertain,
    );
  }

  @override
  void dispose() {
    _name.dispose();
    _count.dispose();
    _size.dispose();
    _countFocus.dispose();
    _sizeFocus.dispose();
    _saveFocus.dispose();
    _credentialToggleFocus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final discard = _discard;
    final preview = _preview;
    final confirmation = discard != null
        ? KConfirmation(
            title: discard == _LibraryDiscard.page ? '放弃修改？' : '放弃凭据修改？',
            cancel: '继续编辑',
            action: '放弃修改',
            danger: true,
            onCancel: back,
            onAction: discard == _LibraryDiscard.page
                ? widget.onClose
                : _collapseCredentials,
          )
        : preview != null
        ? KConfirmation(
            title: '缩减条目历史？',
            detail:
                '将永久删除 ${preview.affectedEntries} 个条目的 '
                '${preview.removedVersions} 个版本。',
            cancel: '取消',
            action: '删除并保存',
            danger: true,
            onCancel: back,
            onAction: () =>
                unawaited(_save(preview.reference, confirmed: true)),
          )
        : null;
    return Stack(
      fit: StackFit.expand,
      children: [
        ExcludeSemantics(
          excluding: confirmation != null,
          child: ExcludeFocus(
            excluding: confirmation != null,
            child: LayoutBuilder(builder: _buildPage),
          ),
        ),
        if (confirmation != null) ...[
          ModalBarrier(color: KUi.of(context).colors.scrim, dismissible: false),
          FocusScope(autofocus: true, child: confirmation),
        ],
      ],
    );
  }

  Widget _buildPage(BuildContext context, BoxConstraints constraints) {
    final ui = KUi.of(context);
    final readback = _readback;
    final pending = readback != null || _credentialReference != null;
    final dirty = _changed || _credentialsDirty;
    final busy = _busy;
    final enabled = !busy && !pending;
    final narrow = widget.compact || constraints.maxWidth < KBreakpoint.medium;
    final wide = !narrow && constraints.maxWidth >= KBreakpoint.expanded;
    final edge = narrow
        ? KSpace.md
        : wide
        ? ui.metrics.pageInset
        : KSpace.lg;
    final gutter = EdgeInsets.symmetric(horizontal: edge);
    final save = KButton(
      readback == null ? '保存' : '重新核对',
      key: const Key('library-settings-save'),
      kind: KButtonKind.primary,
      busy: _saving,
      focusNode: _saveFocus,
      autofocus: readback != null,
      onPressed: busy || _credentialsDirty || _credentialReference != null
          ? null
          : readback != null
          ? () => unawaited(_save(readback, confirmed: true))
          : _changed
          ? _review
          : null,
    );
    final heading = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: KSpace.xs,
      children: [
        Semantics(
          header: true,
          child: Text(
            '当前库设置',
            style: ui.style(
              narrow ? KTypeTokens.workspaceHeading : KTypeTokens.dialogTitle,
            ),
          ),
        ),
        Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: KSpace.related,
          runSpacing: KSpace.xs,
          children: [
            Text(
              widget.vaultName,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: ui.style(
                ui.type.caption,
                color: ui.colors.onSurfaceVariant,
              ),
            ),
            Semantics(
              liveRegion: true,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(KRadius.chip),
                  color: ui.colors.containerHigh,
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: KSpace.sm),
                  child: Text(
                    pending
                        ? '待核对'
                        : dirty
                        ? '已修改'
                        : '未修改',
                    key: const Key('library-settings-state'),
                    style: ui.style(ui.type.caption),
                  ),
                ),
              ),
            ),
          ],
        ),
      ],
    );
    final Widget backButton = narrow
        ? KIconAction(
            key: const Key('library-settings-back'),
            label: '返回工作区',
            glyph: Glyph.back,
            onPressed: busy ? null : back,
          )
        : KButton(
            '返回工作区',
            key: const Key('library-settings-back'),
            kind: KButtonKind.neutral,
            glyph: Glyph.back,
            onPressed: busy ? null : back,
          );
    return Material(
      color: ui.colors.surface,
      child: SafeArea(
        child: Padding(
          padding: EdgeInsets.only(
            bottom: MediaQuery.viewInsetsOf(context).bottom,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding:
                    gutter + const EdgeInsets.symmetric(vertical: KSpace.sm),
                child: Row(
                  spacing: narrow ? KSpace.sm : KSpace.md,
                  children: [
                    backButton,
                    Expanded(child: heading),
                    if (narrow) save,
                  ],
                ),
              ),
              _divider(ui),
              Expanded(
                child: ColoredBox(
                  color: ui.colors.container,
                  child: SingleChildScrollView(
                    key: const Key('library-settings-scroll'),
                    padding:
                        gutter +
                        const EdgeInsets.symmetric(vertical: KSpace.lg),
                    child: Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(
                          maxWidth: KLayout.librarySettingsContentMax,
                        ),
                        child: _buildSections(
                          ui,
                          wide: wide,
                          narrow: narrow,
                          enabled: enabled,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              if (_issue case final issue?)
                Padding(
                  padding:
                      gutter + const EdgeInsets.symmetric(vertical: KSpace.sm),
                  child: _librarySaveFeedback(ui, draftSaveIssueText(issue)),
                ),
              if (!narrow) ...[
                _divider(ui),
                Padding(
                  padding:
                      gutter + const EdgeInsets.symmetric(vertical: KSpace.md),
                  child: Wrap(
                    alignment: WrapAlignment.end,
                    spacing: KSpace.md,
                    runSpacing: KSpace.sm,
                    children: [
                      KButton(
                        readback == null ? '取消' : '关闭',
                        key: const Key('library-settings-cancel'),
                        kind: KButtonKind.neutral,
                        onPressed: busy ? null : back,
                      ),
                      save,
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildSections(
    KUi ui, {
    required bool wide,
    required bool narrow,
    required bool enabled,
  }) {
    final c = ui.colors;
    final host = widget.host;
    final session = widget.session;
    final count = _input(
      ui,
      '每个条目的版本上限',
      _count,
      key: const Key('library-settings-history-count'),
      focusNode: _countFocus,
      nextFocus: _sizeFocus,
      enabled: enabled,
      keyboard: TextInputType.number,
    );
    final size = _input(
      ui,
      '每个条目的大小上限（MiB）',
      _size,
      key: const Key('library-settings-history-size'),
      focusNode: _sizeFocus,
      nextFocus: _changed ? _saveFocus : null,
      enabled: enabled,
      keyboard: const TextInputType.numberWithOptions(decimal: true),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: narrow ? KSpace.md : KSpace.lg,
      children: [
        _section(
          ui,
          '常规',
          Glyph.vault,
          c.blueC,
          c.onBlueC,
          wide,
          _card(
            ui,
            padding: true,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: KSpace.sm,
              children: [
                _input(
                  ui,
                  '库名',
                  _name,
                  key: const Key('library-settings-name'),
                  nextFocus: _countFocus,
                  enabled: enabled,
                  autofocus: !_credentialsOpen,
                ),
                _note(ui, '文件名：${widget.fileName}。更改库名不会重命名文件。'),
              ],
            ),
          ),
        ),
        _section(
          ui,
          '条目历史',
          Glyph.versions,
          c.orangeC,
          c.onOrangeC,
          wide,
          _card(
            ui,
            padding: true,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: KSpace.sm,
              children: [
                LayoutBuilder(
                  builder: (context, limits) {
                    final scale = MediaQuery.textScalerOf(context);
                    final label = ui.type.fieldLabel.size;
                    final pair =
                        !narrow &&
                        limits.maxWidth >=
                            KLayout.librarySettingsHistoryPairMin *
                                scale.scale(label) /
                                label;
                    return Flex(
                      direction: pair ? Axis.horizontal : Axis.vertical,
                      crossAxisAlignment: pair
                          ? CrossAxisAlignment.end
                          : CrossAxisAlignment.stretch,
                      spacing: pair ? KSpace.md : KSpace.sm,
                      children: pair
                          ? [Expanded(child: count), Expanded(child: size)]
                          : [count, size],
                    );
                  },
                ),
                _note(ui, '两项上限同时生效。任一项为 0 时，不保留历史。'),
              ],
            ),
          ),
        ),
        _section(
          ui,
          '回收站',
          Glyph.trash,
          c.tealC,
          c.onTealC,
          wide,
          _card(
            ui,
            child: KSwitchRow(
              title: '启用回收站',
              fill: c.surface,
              padding: const EdgeInsets.symmetric(
                horizontal: KSpace.lg,
                vertical: KSpace.sm,
              ),
              value: _recycle,
              onChanged: enabled
                  ? (value) => setState(() {
                      _recycle = value;
                      _issue = null;
                    })
                  : null,
            ),
          ),
        ),
        _section(
          ui,
          '解锁凭据',
          Glyph.lock,
          c.roseC,
          c.onRoseC,
          wide,
          _card(
            ui,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Semantics(
                  expanded: _credentialsOpen,
                  child: KMenuRow(
                    key: const Key('library-credentials-open'),
                    label: '修改主密码或密钥文件',
                    settingsRow: true,
                    closeOnPressed: false,
                    focusNode: _credentialToggleFocus,
                    onPressed: _busy || _readback != null
                        ? null
                        : _toggleCredentials,
                    status: Padding(
                      padding: const EdgeInsetsDirectional.only(end: KSpace.sm),
                      child: AnimatedRotation(
                        turns: _credentialsOpen ? .5 : 0,
                        duration: MediaQuery.disableAnimationsOf(ui.context)
                            ? Duration.zero
                            : KDurations.feedback,
                        child: GlyphIcon(
                          Glyph.chevron,
                          color: c.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ),
                ),
                if (_credentialsOpen) ...[
                  _divider(ui),
                  Padding(
                    padding: const EdgeInsets.all(KSpace.lg),
                    child: _LibraryCredentialsForm(
                      key: _credentialsKey,
                      verifying: _credentialReference != null,
                      enabled: !_saving && _readback == null,
                      existingKeyFileName: widget.keyFileName,
                      onCancel: _toggleCredentials,
                      onStateChanged: () => setState(() {}),
                      onSaved: () {
                        showToast(context, '已保存凭据');
                        if (_changed || _readback != null) {
                          _collapseCredentials();
                        } else {
                          widget.onClose();
                        }
                      },
                      onPickKeyFile: () => _selectCredentialKeyFile(
                        workspacePickCredentialKeyFile(session: session),
                      ),
                      onGenerateKeyFile: () => _selectCredentialKeyFile(
                        workspaceGenerateCredentialKeyFile(session: session),
                      ),
                      onReleaseKeyFile: (reference) =>
                          _releaseCredentialKeyFile(host, session, reference),
                      onSubmit: _saveCredential,
                      onVerify: _verifyCredential,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _input(
    KUi ui,
    String label,
    TextEditingController controller, {
    required Key key,
    required bool enabled,
    FocusNode? focusNode,
    FocusNode? nextFocus,
    bool autofocus = false,
    TextInputType? keyboard,
  }) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    spacing: KSpace.labelField,
    children: [
      Text(label, style: ui.style(ui.type.fieldLabel)),
      KInputSurface(
        key: key,
        controller: controller,
        focusNode: focusNode,
        autofocus: autofocus && enabled,
        semanticLabel: label,
        enabled: enabled,
        hint: keyboard == null ? null : '不限',
        keyboardType: keyboard,
        onChanged: (_) => _edit(),
        onSubmitted: nextFocus == null ? null : (_) => nextFocus.requestFocus(),
      ),
    ],
  );

  Widget _note(KUi ui, String note) => Text(
    note,
    style: ui.style(ui.type.caption, color: ui.colors.onSurfaceVariant),
  );

  Widget _divider(KUi ui) => ColoredBox(
    color: ui.colors.outline,
    child: const SizedBox(height: KStroke.border),
  );

  Widget _card(KUi ui, {required Widget child, bool padding = false}) {
    final radius = BorderRadius.circular(KRadius.row);
    return DecoratedBox(
      position: DecorationPosition.foreground,
      decoration: BoxDecoration(
        borderRadius: radius,
        border: Border.all(color: ui.colors.outline, width: KStroke.border),
      ),
      child: ClipRRect(
        borderRadius: radius,
        child: ColoredBox(
          color: ui.colors.surface,
          child: Padding(
            padding: padding
                ? const EdgeInsets.all(KSpace.lg)
                : EdgeInsets.zero,
            child: child,
          ),
        ),
      ),
    );
  }

  Widget _section(
    KUi ui,
    String title,
    Glyph glyph,
    Color fill,
    Color ink,
    bool wide,
    Widget card,
  ) {
    final heading = Row(
      spacing: KSpace.sm,
      children: [
        DecoratedBox(
          decoration: BoxDecoration(
            color: fill,
            borderRadius: BorderRadius.circular(KRadius.tag),
          ),
          child: SizedBox.square(
            dimension: KIconSize.entrySlot,
            child: Center(child: GlyphIcon(glyph, color: ink)),
          ),
        ),
        Flexible(
          child: Semantics(
            header: true,
            child: Text(title, style: ui.style(KTypeTokens.workspaceHeading)),
          ),
        ),
      ],
    );
    return LayoutBuilder(
      builder: (context, limits) {
        return wide
            ? Row(
                spacing: KSpace.lg,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  ConstrainedBox(
                    constraints: BoxConstraints(
                      minWidth: KLayout.librarySettingsSectionHeadingMin,
                      maxWidth: limits.maxWidth * .25,
                    ),
                    child: Padding(
                      padding: const EdgeInsets.only(top: KSpace.sm),
                      child: heading,
                    ),
                  ),
                  Expanded(child: card),
                ],
              )
            : Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: KSpace.sm,
                children: [heading, card],
              );
      },
    );
  }
}

enum _LibraryDiscard { page, credentials }

Widget _librarySaveFeedback(KUi ui, String issue) => Semantics(
  liveRegion: true,
  child: DecoratedBox(
    decoration: BoxDecoration(
      borderRadius: BorderRadius.circular(KRadius.notice),
      color: ui.colors.errorContainer,
    ),
    child: Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: KSpace.md,
        vertical: KSpace.sm,
      ),
      child: Text(
        issue,
        style: ui.style(ui.type.caption, color: ui.colors.onErrorContainer),
      ),
    ),
  ),
);
