import 'dart:async';

import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart'
    show PlatformInt64, PlatformInt64Util;
import 'package:material_ui/material_ui.dart';

import '../host/effect_host.dart';
import '../src/rust/api/session.dart';
import '../src/rust/api/vault.dart';
import '../src/rust/api/workspace_save.dart';
import '../theme/theme.dart';
import '../ui/glyphs.dart';
import '../ui/settings_section.dart';
import '../ui/ui.dart';
import 'access_feedback.dart';
import 'draft_save_feedback.dart';

part 'workspace_library_credentials.dart';

enum LibrarySettingsSection { general, history, credentials }

enum _Field { name, count, size }

class LibrarySettingsDetail extends StatefulWidget {
  const LibrarySettingsDetail({
    super.key,
    required this.compact,
    required this.contentPadding,
    required this.session,
    required this.settings,
    required this.section,
    required this.writable,
    required this.host,
    required this.keyFileName,
    required this.onRefresh,
    this.onBusyChanged,
    this.onOpenCredentials,
    required this.fileName,
    this.saveBlock,
    this.active = true,
  });

  final bool compact;
  final EdgeInsetsDirectional contentPadding;
  final String session;
  final LibrarySettingsView settings;
  final LibrarySettingsSection section;
  final bool writable, active;
  final EffectHost host;
  final String? keyFileName;
  final String fileName;
  final SaveBlockKindView? saveBlock;
  final VoidCallback onRefresh;
  final VoidCallback? onOpenCredentials;
  final ValueChanged<bool>? onBusyChanged;

  @override
  State<LibrarySettingsDetail> createState() => LibrarySettingsDetailState();
}

class LibrarySettingsDetailState extends State<LibrarySettingsDetail> {
  final _inputs = {
    for (final field in _Field.values) field: TextEditingController(),
  };
  final _focus = {for (final field in _Field.values) field: FocusNode()};
  final _historySwitch = FocusScopeNode();
  final _credentials = GlobalKey<_LibraryCredentialsFormState>();
  LibrarySettingsPreviewView? _preview;
  FocusNode? _origin;
  DraftSaveIssueView? _issue;
  LibrarySettingsEditView? _retryEdit;
  final _confirmation = KConfirmationController();
  bool _leaving = false;

  bool finishFieldEditing() {
    if (_preview != null) return false;
    if (!_editable) return true;
    for (final field in _Field.values) {
      if (!_focus[field]!.hasFocus) continue;
      _submitField(field);
      return _preview == null && _issue == null;
    }
    return true;
  }

  Future<bool> canLeave() => _confirmDiscard('关闭');

  Future<bool> _confirmDiscard(String action) async {
    if (_busy || _leaving) return false;
    final dirty =
        (_credentials.currentState?.dirty ?? false) ||
        (widget.settings.pendingSettingsReadback == null &&
            (_retryEdit != null ||
                _Field.values.any(
                  (field) =>
                      _inputs[field]!.text != _text(field, widget.settings),
                )));
    if (!dirty) return true;
    _leaving = true;
    try {
      return await _confirmation.ask(
        context,
        title: '放弃未完成的修改并$action？',
        detail: '未保存的修改将丢失。',
        cancel: '继续编辑',
        action: '放弃修改并$action',
        danger: true,
      );
    } finally {
      _leaving = false;
    }
  }

  bool _saving = false;
  bool _reportedBusy = false;
  bool _credentialBusy = false;
  bool get _busy => _saving || _preview != null || _credentialBusy;
  bool get _editable =>
      widget.writable &&
      widget.saveBlock == null &&
      !_busy &&
      widget.settings.pendingSettingsReadback == null &&
      widget.settings.pendingCredentialsReadback == null;

  String? _credentialIssue;

  void _credentialChanged({required bool busy, required String? issue}) {
    _credentialBusy = busy;
    if (_credentialIssue != issue) setState(() => _credentialIssue = issue);
    _busyChanged();
  }

  void _busyChanged() {
    final busy = _busy;
    if (busy == _reportedBusy) return;
    _reportedBusy = busy;
    widget.onBusyChanged?.call(busy);
    setState(() {});
  }

  String _limitText(PlatformInt64? value) =>
      value == null || value == PlatformInt64Util.from(-1)
      ? ''
      : value.toString();

  String _text(_Field field, LibrarySettingsView settings) => switch (field) {
    _Field.name => settings.name ?? '',
    _Field.count => _limitText(settings.historyMaxItems),
    _Field.size => _sizeText(settings.historyMaxSize),
  };

  @override
  void initState() {
    super.initState();
    for (final field in _Field.values) {
      _inputs[field]!.text = _text(field, widget.settings);
      _focus[field]!.addListener(() {
        if (!_focus[field]!.hasFocus && mounted) _submitField(field);
      });
    }
  }

  @override
  void didUpdateWidget(LibrarySettingsDetail oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.settings.pendingSettingsReadback != null &&
        widget.settings.pendingSettingsReadback == null &&
        (_issue == DraftSaveIssueView.readbackUnavailable ||
            _issue == DraftSaveIssueView.busy)) {
      _issue = null;
    }
    if (widget.settings.pendingCredentialsReadback !=
        oldWidget.settings.pendingCredentialsReadback) {
      _credentialIssue = null;
    }
    for (final field in _Field.values) {
      final latest = _text(field, widget.settings);
      if (latest != _text(field, oldWidget.settings) || !widget.writable) {
        if (_inputs[field]!.text != latest) _inputs[field]!.text = latest;
      }
    }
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

  PlatformInt64 _sizeLimit(String input) {
    final text = input.trim();
    final match = _decimal.firstMatch(text);
    if (match == null) throw DraftSaveIssueView.invalidHistoryLimit;
    final whole = match[1]!;
    final fraction = match[2] ?? '';
    if (whole.isEmpty && fraction.isEmpty) {
      throw DraftSaveIssueView.invalidHistoryLimit;
    }
    final digits = '$whole$fraction'.replaceFirst(RegExp(r'^0+'), '');
    if (digits.isEmpty) throw DraftSaveIssueView.invalidHistoryLimit;
    final exponent = BigInt.parse(match[3] ?? '0');
    final position = BigInt.from(digits.length - fraction.length) + exponent;
    if (position > BigInt.from(13)) {
      throw DraftSaveIssueView.invalidHistoryLimit;
    }
    // Less than half a byte rounds to zero. Bound the exponent before pow().
    if (position < BigInt.from(-6)) {
      throw DraftSaveIssueView.invalidHistoryLimit;
    }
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
    if (rounded < BigInt.one || rounded > _maxBytes) {
      throw DraftSaveIssueView.invalidHistoryLimit;
    }
    return PlatformInt64Util.from(rounded.toInt());
  }

  void _submitField(_Field field) {
    if (!_editable || _leaving) return;
    final controller = _inputs[field]!;
    final text = controller.text.trim();
    final original = _text(field, widget.settings);
    if (text == original) {
      if (controller.text != original) controller.text = original;
      return;
    }
    try {
      final edit = switch (field) {
        _Field.name => LibrarySettingsEditView(name: text),
        _Field.count => LibrarySettingsEditView(
          historyMaxItems: _countLimit(text),
        ),
        _Field.size => LibrarySettingsEditView(
          historyMaxSize: _sizeLimit(text),
        ),
      };
      if ((field == _Field.count &&
              edit.historyMaxItems == widget.settings.historyMaxItems) ||
          (field == _Field.size &&
              edit.historyMaxSize == widget.settings.historyMaxSize)) {
        controller.text = original;
        return;
      }
      _review(edit, origin: _focus[field]);
    } on DraftSaveIssueView catch (issue) {
      setState(() => _issue = issue);
    }
  }

  PlatformInt64 _countLimit(String text) {
    final count = BigInt.tryParse(text, radix: 10);
    if (count == null || count < BigInt.one || count > _maxBytes) {
      throw DraftSaveIssueView.invalidHistoryLimit;
    }
    return PlatformInt64Util.from(count.toInt());
  }

  void _review(LibrarySettingsEditView edit, {FocusNode? origin}) async {
    if (!_editable) return;
    try {
      final preview = workspacePreviewLibrarySettings(
        session: widget.session,
        edit: edit,
      );
      _retryEdit = edit;
      if (preview.removedVersions == BigInt.zero) {
        unawaited(_save(preview.reference, confirmed: false));
      } else {
        setState(() {
          _preview = preview;
          _origin = origin;
          _issue = null;
        });
        _busyChanged();
        final confirmed = await _confirmation.ask(
          context,
          title: '永久移除旧版本？',
          detail:
              '将从 ${preview.affectedEntries} 个条目移除 ${preview.removedVersions} 个历史版本。此操作不可撤销。',
          action: '移除旧版本',
          danger: true,
        );
        if (!mounted) return;
        if (confirmed && widget.writable && widget.saveBlock == null) {
          await _save(preview.reference, confirmed: true);
        } else {
          _cancelPreview();
        }
      }
    } on DraftSaveIssueView catch (issue) {
      setState(() => _issue = issue);
      widget.onRefresh();
    }
  }

  void _cancelPreview() {
    final preview = _preview;
    if (preview == null) return;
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
    setState(() {
      _preview = null;
      _retryEdit = null;
      for (final field in _Field.values) {
        if (_focus[field] == _origin) {
          _inputs[field]!.text = _text(field, widget.settings);
        }
      }
    });
    final focus = _origin;
    _origin = null;
    _busyChanged();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (focus == _historySwitch) {
        _historySwitch.traversalDescendants.firstOrNull?.requestFocus();
      } else {
        focus?.requestFocus();
      }
    });
  }

  Future<void> _save(BigInt reference, {required bool confirmed}) async {
    if (_saving || !widget.writable) return;
    setState(() {
      _saving = true;
      _preview = null;
      _origin = null;
      _issue = null;
    });
    _busyChanged();
    final host = widget.host;
    try {
      final events = await host.runSave(
        workspaceSaveLibrarySettings(
          session: widget.session,
          reference: reference,
          confirmed: confirmed,
        ),
      );
      if (saveResult(events) is! SaveEventView_LibrarySettingsSaved) {
        throw saveIssue(events);
      }
      _retryEdit = null;
      if (mounted) showToast(context, '已保存密码库设置', tone: KToastTone.success);
    } on DraftSaveIssueView catch (issue) {
      if (issue == DraftSaveIssueView.readbackUnavailable) {
        await host.notifyChanged();
      }
      if (!draftSaveIssueRetryable(issue: issue) ||
          issue == DraftSaveIssueView.readbackUnavailable) {
        _retryEdit = null;
      }
      if (mounted) setState(() => _issue = issue);
    } finally {
      if (mounted) {
        widget.onRefresh();
        setState(() => _saving = false);
        _busyChanged();
      }
    }
  }

  Future<_LibraryKeyFile?> _selectCredentialKeyFile(ReplyView reply) async {
    final events = await widget.host.run(reply);
    return switch (saveResult(events)) {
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
        showToast(context, draftSaveIssueText(issue), tone: KToastTone.error);
      }
    }
  }

  Future<_CredentialSaveResult> _saveCredential({
    required String currentPassword,
    required String newPassword,
    required String confirmation,
    required _LibraryKeyFilePolicy keyFilePolicy,
    required BigInt? pickedReference,
  }) async {
    final host = widget.host;
    final session = widget.session;
    return _finishCredential(host, () async {
      final request = await workspaceChangeCredentials(
        session: session,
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
      return request.reply;
    });
  }

  Future<_CredentialSaveResult> _verifyCredential() {
    final reference = widget.settings.pendingCredentialsReadback;
    if (reference == null) {
      return Future.value((
        issue: draftSaveIssueText(DraftSaveIssueView.expired),
        verify: false,
      ));
    }
    return _finishCredential(
      widget.host,
      () => workspaceRetryCredentialsReadback(
        session: widget.session,
        reference: reference,
      ),
      retry: true,
    );
  }

  Future<_CredentialSaveResult> _finishCredential(
    EffectHost host,
    Future<ReplyView> Function() request, {
    bool retry = false,
  }) async {
    try {
      final events = await host.runSave(request());
      if (saveResult(events) is! SaveEventView_CredentialsSaved) {
        throw saveIssue(events);
      }
      return (issue: null, verify: false);
    } on DraftSaveIssueView catch (issue) {
      if (issue == DraftSaveIssueView.readbackUnavailable) {
        await host.notifyChanged();
      }
      final verify =
          issue == DraftSaveIssueView.readbackUnavailable ||
          (retry && issue == DraftSaveIssueView.busy);
      return (
        issue: draftSaveIssueText(
          verify ? DraftSaveIssueView.readbackUnavailable : issue,
        ),
        verify: verify,
      );
    } finally {
      if (mounted) widget.onRefresh();
    }
  }

  @override
  void dispose() {
    _confirmation.dispose();
    final preview = _preview;
    if (preview != null) {
      try {
        workspaceCancelLibrarySettings(
          session: widget.session,
          reference: preview.reference,
        );
      } on DraftSaveIssueView catch (issue) {
        if (issue != DraftSaveIssueView.expired) rethrow;
      }
    }
    for (final controller in _inputs.values) {
      controller.dispose();
    }
    for (final node in _focus.values) {
      node.dispose();
    }
    _historySwitch.dispose();
    super.dispose();
  }

  Future<void> _reload() async {
    if (!await _confirmDiscard('重新加载') || !mounted) return;
    try {
      await widget.host.run(
        workspaceReloadAfterSaveBlock(session: widget.session),
      );
    } on DraftSaveIssueView catch (issue) {
      if (mounted) setState(() => _issue = issue);
    } finally {
      if (mounted) widget.onRefresh();
    }
  }

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    final settings = widget.settings;
    final preview = _preview;
    final host = widget.host;
    final session = widget.session;
    final pending = settings.pendingSettingsReadback;
    final showCredentials =
        widget.section == LibrarySettingsSection.credentials;
    final feedback = <Widget>[
      if (widget.saveBlock case final block?) ...[
        _librarySaveFeedback(
          ui,
          block == SaveBlockKindView.externalModification
              ? '密码库已被其他应用修改。'
              : '无法确认上次保存结果。',
        ),
        _libraryRecoveryAction(
          KButton(
            '重新加载密码库',
            key: const Key('library-settings-reload'),
            onPressed: _busy ? null : _reload,
          ),
        ),
      ],
      if (!showCredentials && settings.pendingCredentialsReadback != null) ...[
        _librarySaveFeedback(ui, '上次更新的解锁凭据仍待核对。'),
        if (widget.onOpenCredentials case final open?)
          _libraryRecoveryAction(
            KButton(
              '前往核对解锁凭据',
              key: const Key('library-settings-open-credentials-readback'),
              onPressed: _busy ? null : open,
            ),
          ),
      ],
      if (pending != null || _issue != null) ...[
        _librarySaveFeedback(
          ui,
          pending != null
              ? draftSaveIssueText(DraftSaveIssueView.readbackUnavailable)
              : draftSaveIssueText(_issue!),
        ),
        if (pending != null)
          _libraryRecoveryAction(
            KButton(
              '重新核对',
              key: const Key('library-settings-retry'),
              onPressed: _saving || !widget.writable
                  ? null
                  : () => _save(pending, confirmed: true),
            ),
          ),
        if (pending == null && _retryEdit != null && _editable)
          _libraryRecoveryAction(
            KButton(
              '重试保存',
              key: const Key('library-settings-retry-save'),
              onPressed: () => _review(_retryEdit!),
            ),
          ),
      ],
      if (showCredentials)
        if ((_credentialIssue ??
                (settings.pendingCredentialsReadback != null
                    ? '暂时无法确认保存结果'
                    : null))
            case final issue?)
          _librarySaveFeedback(ui, issue),
    ];
    return LayoutBuilder(
      builder: (context, limits) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: SingleChildScrollView(
              key: PageStorageKey((widget.session, widget.section)),
              primary: false,
              padding: widget.contentPadding,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (widget.section == LibrarySettingsSection.general) ...[
                    SettingsRows(
                      children: [
                        _input(ui, _Field.name, '库名', 'name', hint: '未设置名称'),
                        _row(
                          ui,
                          '文件名',
                          Text(
                            widget.fileName,
                            textAlign: TextAlign.end,
                            style: ui.style(
                              ui.type.body,
                              color: ui.colors.onSurfaceVariant,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: KSpace.lg),
                    SettingsSection(
                      title: '回收站',
                      child: SettingsRows(
                        children: [
                          KSwitchRow(
                            key: const Key('library-settings-recycle'),
                            fill: Colors.transparent,
                            title: '启用回收站',
                            value: settings.recycleEnabled,
                            onChanged: _editable
                                ? (v) => _review(
                                    LibrarySettingsEditView(recycleEnabled: v),
                                  )
                                : null,
                          ),
                        ],
                      ),
                    ),
                  ],
                  if (widget.section == LibrarySettingsSection.history ||
                      (widget.compact &&
                          widget.section ==
                              LibrarySettingsSection.general)) ...[
                    if (widget.compact) ...[
                      const SizedBox(height: KSpace.lg),
                      SettingsSection(title: '条目历史', child: _history(ui)),
                    ] else
                      _history(ui),
                  ],
                  Visibility(
                    visible: showCredentials,
                    maintainState: true,
                    child: SettingsRows(
                      children: [
                        Padding(
                          padding: const EdgeInsets.all(
                            KSpace.settingsCredentialCardInset,
                          ),
                          child: _LibraryCredentialsForm(
                            key: _credentials,
                            compact: widget.compact,
                            verifying:
                                settings.pendingCredentialsReadback != null,
                            enabled:
                                showCredentials &&
                                widget.active &&
                                widget.writable &&
                                widget.saveBlock == null &&
                                !_saving &&
                                pending == null &&
                                preview == null,
                            existingKeyFileName: widget.keyFileName,
                            onStateChanged: _credentialChanged,
                            onSaved: () => showToast(
                              context,
                              '已更新凭据',
                              tone: KToastTone.success,
                            ),
                            onPickKeyFile: () => _selectCredentialKeyFile(
                              workspacePickCredentialKeyFile(session: session),
                            ),
                            onGenerateKeyFile: () => _selectCredentialKeyFile(
                              workspaceGenerateCredentialKeyFile(
                                session: session,
                              ),
                            ),
                            onReleaseKeyFile: (reference) =>
                                _releaseCredentialKeyFile(
                                  host,
                                  session,
                                  reference,
                                ),
                            onSubmit: _saveCredential,
                            onVerify: _verifyCredential,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (feedback.isNotEmpty)
            ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight:
                    limits.maxHeight * KLayout.settingsFeedbackMaxFraction,
              ),
              child: SingleChildScrollView(
                primary: false,
                padding: widget.contentPadding.copyWith(top: KSpace.sm),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: feedback,
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _history(KUi ui) {
    final settings = widget.settings;
    final enabled = settings.historyEnabled;
    return SettingsRows(
      children: [
        FocusScope(
          node: _historySwitch,
          child: KSwitchRow(
            key: const Key('library-settings-history-enabled'),
            fill: Colors.transparent,
            title: '保留条目历史',
            value: enabled,
            onChanged: _editable
                ? (v) => _review(
                    LibrarySettingsEditView(historyEnabled: v),
                    origin: _historySwitch,
                  )
                : null,
          ),
        ),
        if (enabled) ...[
          _input(ui, _Field.count, '每个条目最多保留', 'history-count', unit: '个版本'),
          _input(ui, _Field.size, '单个条目历史上限', 'history-size', unit: 'MiB'),
        ],
      ],
    );
  }

  Widget _input(
    KUi ui,
    _Field field,
    String label,
    String key, {
    String? unit,
    String? hint,
  }) {
    final input = KInputSurface(
      key: Key('library-settings-$key'),
      controller: _inputs[field]!,
      focusNode: _focus[field],
      semanticLabel: unit == null ? label : '$label（$unit）',
      enabled: _editable,
      hint: hint ?? (unit != null ? '不限' : null),
      textAlign: unit == null ? TextAlign.start : TextAlign.end,
      keyboardType: unit == null
          ? TextInputType.text
          : TextInputType.numberWithOptions(decimal: field == _Field.size),
      onSubmitted: (_) => _submitField(field),
      onChanged: (_) {
        if (_issue != null) {
          setState(() {
            _issue = null;
            _retryEdit = null;
          });
        }
      },
    );
    if (unit == null) return _row(ui, label, input, name: true);
    return ConstrainedBox(
      constraints: BoxConstraints(minHeight: ui.metrics.settingsRow),
      child: Padding(
        padding: ui.settingsRowPadding,
        child: OverflowBar(
          alignment: MainAxisAlignment.spaceBetween,
          spacing: KSpace.md,
          overflowSpacing: KSpace.xs,
          children: [
            Text(label, style: ui.style(ui.settingsRowTitle)),
            Row(
              mainAxisSize: MainAxisSize.min,
              spacing: KSpace.historyUnitGap,
              children: [
                SizedBox(width: KControlShared.numberFieldWidth, child: input),
                Flexible(
                  child: Text(
                    unit,
                    style: ui.style(
                      ui.type.caption,
                      color: ui.colors.onSurfaceVariant,
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _row(KUi ui, String label, Widget value, {bool name = false}) {
    final stacked = name && widget.compact;
    final caption = Text(label, style: ui.style(ui.settingsRowTitle));
    return ConstrainedBox(
      constraints: BoxConstraints(minHeight: ui.metrics.settingsRow),
      child: Padding(
        padding: stacked
            ? ui.settingsRowPadding.copyWith(top: KSpace.sm, bottom: KSpace.sm)
            : ui.settingsRowPadding,
        child: stacked
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisAlignment: MainAxisAlignment.center,
                spacing: KSpace.xs,
                children: [caption, value],
              )
            : Row(
                spacing: KSpace.md,
                children: [
                  Expanded(child: caption),
                  Expanded(
                    flex: name ? 2 : 1,
                    child: Align(
                      alignment: AlignmentDirectional.centerEnd,
                      child: name
                          ? ConstrainedBox(
                              constraints: const BoxConstraints(
                                maxWidth: KLayout.settingsNameInputMax,
                              ),
                              child: value,
                            )
                          : value,
                    ),
                  ),
                ],
              ),
      ),
    );
  }
}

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

Widget _libraryRecoveryAction(KButton button) => Padding(
  padding: const EdgeInsets.only(top: KSpace.sm),
  child: Align(alignment: AlignmentDirectional.centerEnd, child: button),
);
