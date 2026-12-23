import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../host/effect_host.dart';
import '../src/rust/api/workspace_save.dart';
import '../ui/ui.dart';
import 'access_feedback.dart';
import 'draft_save_feedback.dart';
import 'workspace_library_credential_bridge.dart';
import 'workspace_library_credentials.dart';
import 'workspace_library_credentials_views.dart';
import 'workspace_library_settings_views.dart';
import 'workspace_library_transfer.dart';

export 'workspace_library_settings_views.dart' show LibrarySettingsSection;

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

  final bool compact, writable, active;
  final EdgeInsetsDirectional contentPadding;
  final String session;
  final LibrarySettingsView settings;
  final LibrarySettingsSection section;
  final EffectHost host;
  final String? keyFileName, fileName;
  final SaveBlockKindView? saveBlock;
  final VoidCallback onRefresh;
  final VoidCallback? onOpenCredentials;
  final ValueChanged<bool>? onBusyChanged;

  @override
  State<LibrarySettingsDetail> createState() => LibrarySettingsDetailState();
}

class LibrarySettingsDetailState extends State<LibrarySettingsDetail> {
  final _inputs = {for (final f in _Field.values) f: TextEditingController()};
  final _focus = {for (final f in _Field.values) f: FocusNode()};
  final _historySwitch = FocusScopeNode();
  GlobalKey<LibraryCredentialsFormState> _credentials = GlobalKey();
  final _confirmation = KConfirmationController();
  LibrarySettingsPreviewView? _preview;
  FocusNode? _origin;
  DraftSaveIssueView? _issue;
  LibrarySettingsEditView? _retryEdit;
  bool _reloadingConfirm = false, _saving = false, _reloading = false;
  bool _reportedBusy = false, _credentialBusy = false, _transferBusy = false;
  int _blurCommitSuppressionDepth = 0;
  String? _credentialIssue;
  late bool _credentialsMounted =
      widget.section == LibrarySettingsSection.credentials;
  late bool _transferMounted =
      widget.section == LibrarySettingsSection.transfer;

  bool get _blurCommitSuppressed => _blurCommitSuppressionDepth > 0;

  bool get _busy =>
      _saving ||
      _reloading ||
      _preview != null ||
      _credentialBusy ||
      _transferBusy;
  bool get _editable =>
      widget.writable &&
      widget.saveBlock == null &&
      !_busy &&
      widget.settings.pendingSettingsReadback == null &&
      widget.settings.pendingCredentialsReadback == null;

  void setBlurCommitSuppressed(bool suppressed) {
    if (suppressed) {
      _blurCommitSuppressionDepth += 1;
    } else if (_blurCommitSuppressionDepth > 0) {
      _blurCommitSuppressionDepth -= 1;
    }
  }

  bool finishFieldEditing() {
    if (_preview != null || _issue != null) return false;
    if (!_editable) return true;
    for (final field in _Field.values) {
      final dirty = _inputs[field]!.text != _text(field, widget.settings);
      if (!_focus[field]!.hasFocus && !dirty) continue;
      _submitField(field);
      if (_preview != null || _issue != null) return false;
    }
    return _preview == null && _issue == null;
  }

  bool get hasUnsubmittedInput =>
      (_credentials.currentState?.hasUnsubmittedInput ?? false) ||
      (widget.settings.pendingSettingsReadback == null &&
          (_retryEdit != null ||
              _Field.values.any(
                (f) => _inputs[f]!.text != _text(f, widget.settings),
              )));

  bool get isBusy => _busy;

  void _credentialChanged({required bool busy, required String? issue}) {
    _credentialBusy = busy;
    if (_credentialIssue != issue) setState(() => _credentialIssue = issue);
    _busyChanged();
  }

  void _transferChanged(bool busy) {
    _transferBusy = busy;
    _busyChanged();
  }

  void _busyChanged() {
    final busy = _busy;
    if (busy == _reportedBusy) return;
    _reportedBusy = busy;
    widget.onBusyChanged?.call(busy);
    setState(() {});
  }

  String _text(_Field field, LibrarySettingsView settings) => switch (field) {
    _Field.name => settings.name ?? '',
    _Field.count => formatHistoryCount(count: settings.historyMaxItems),
    _Field.size =>
      settings.historyMaxSize == null
          ? ''
          : formatHistorySizeMib(bytes: settings.historyMaxSize!),
  };

  @override
  void initState() {
    super.initState();
    for (final field in _Field.values) {
      _inputs[field]!.text = _text(field, widget.settings);
      _focus[field]!.addListener(() {
        if (!_focus[field]!.hasFocus && mounted && !_blurCommitSuppressed) {
          _submitField(field);
        }
      });
    }
  }

  @override
  void didUpdateWidget(LibrarySettingsDetail oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.session != widget.session ||
        oldWidget.host != widget.host ||
        oldWidget.onRefresh != widget.onRefresh) {
      _cachedCredentialCallbacks = null;
    }
    if (oldWidget.session != widget.session) {
      _confirmation.dispose();
      _credentials = GlobalKey();
      _credentialsMounted =
          widget.section == LibrarySettingsSection.credentials;
      _transferMounted = widget.section == LibrarySettingsSection.transfer;
      _preview = null;
      _origin = null;
      _issue = null;
      _retryEdit = null;
      _credentialIssue = null;
      _reloadingConfirm = false;
      _saving = false;
      _reloading = false;
      _credentialBusy = false;
      _transferBusy = false;
      _blurCommitSuppressionDepth = 0;
      if (_reportedBusy != _busy) {
        _reportedBusy = _busy;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) widget.onBusyChanged?.call(_reportedBusy);
        });
      }
    } else {
      if (widget.section == LibrarySettingsSection.credentials) {
        _credentialsMounted = true;
      }
      if (widget.section == LibrarySettingsSection.transfer) {
        _transferMounted = true;
      }
    }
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
      if (oldWidget.session != widget.session ||
          latest != _text(field, oldWidget.settings) ||
          !widget.writable) {
        if (_inputs[field]!.text != latest) _inputs[field]!.text = latest;
      }
    }
  }

  void _onInputChanged() {
    if (_issue != null) {
      setState(() {
        _issue = null;
        _retryEdit = null;
      });
    }
  }

  void _submitField(_Field field, {bool refocus = false}) {
    if (!_editable || _reloadingConfirm) return;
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
          historyMaxItems: parseHistoryCount(input: text),
        ),
        _Field.size => LibrarySettingsEditView(
          historyMaxSize: parseHistorySizeMib(text: text),
        ),
      };
      final unchanged =
          (field == _Field.count &&
              edit.historyMaxItems == widget.settings.historyMaxItems) ||
          (field == _Field.size &&
              edit.historyMaxSize == widget.settings.historyMaxSize);
      if (unchanged) {
        controller.text = original;
        return;
      }
      _review(edit, origin: _focus[field]);
    } on DraftSaveIssueView catch (issue) {
      setState(() => _issue = issue);
      if (refocus) _focus[field]?.requestFocus();
    }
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
        return;
      }
      setState(() {
        _preview = preview;
        _origin = origin;
        _issue = null;
      });
      _busyChanged();
      final confirmed = await _confirmation.ask(
        context,
        title: '永久删除旧版本？',
        detail:
            '将删除 ${preview.affectedEntries} 个条目中的 ${preview.removedVersions} 个旧版本，不可撤销',
        action: '删除旧版本',
        danger: true,
      );
      if (!mounted) return;
      if (confirmed && widget.writable && widget.saveBlock == null) {
        await _save(preview.reference, confirmed: true);
      } else {
        _cancelPreview();
      }
    } on DraftSaveIssueView catch (issue) {
      setState(() => _issue = issue);
      widget.onRefresh();
    } on Object {
      if (!mounted) return;
      final hadPreview = _preview != null;
      setState(() {
        _preview = null;
        _origin = null;
      });
      if (hadPreview) _busyChanged();
      widget.onRefresh();
      showToast(context, '操作失败，请稍后重试', tone: KToastTone.error);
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
      final events = await host.run(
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
    } on Object {
      _retryEdit = null;
      if (mounted) {
        showToast(context, '操作失败，请稍后重试', tone: KToastTone.error);
      }
    } finally {
      if (mounted) {
        widget.onRefresh();
        setState(() => _saving = false);
        _busyChanged();
      }
    }
  }

  LibraryCredentialsCallbacks? _cachedCredentialCallbacks;

  LibraryCredentialsCallbacks _credentialCallbacks() =>
      _cachedCredentialCallbacks ??=
          LibraryCredentialBridge(
            host: widget.host,
            session: widget.session,
            isMounted: () => mounted,
            onRefresh: widget.onRefresh,
            toastContext: () => context,
          ).buildCallbacks(
            onStateChanged: _credentialChanged,
            pendingCredentialsReadback: () =>
                widget.settings.pendingCredentialsReadback,
          );

  Future<bool> _confirmDiscardForReload() async {
    if (_busy || _reloadingConfirm) return false;
    if (!hasUnsubmittedInput) return true;
    _reloadingConfirm = true;
    try {
      return await _confirmation.ask(
        context,
        title: '放弃修改并重新加载？',
        detail: '未保存的修改将丢失',
        cancel: '继续编辑',
        action: '放弃并重新加载',
        danger: true,
      );
    } finally {
      _reloadingConfirm = false;
    }
  }

  Future<void> _reload() async {
    if (_reloading || !await _confirmDiscardForReload() || !mounted) return;
    setState(() => _reloading = true);
    _busyChanged();
    try {
      await widget.host.run(
        workspaceReloadAfterSaveBlock(session: widget.session),
      );
    } on DraftSaveIssueView catch (issue) {
      if (mounted) setState(() => _issue = issue);
    } on Object {
      if (mounted) {
        showToast(context, '操作失败，请稍后重试', tone: KToastTone.error);
      }
    } finally {
      if (mounted) {
        widget.onRefresh();
        setState(() => _reloading = false);
        _busyChanged();
      }
    }
  }

  @override
  void dispose() {
    _confirmation.dispose();
    if (_preview case final preview?) {
      try {
        workspaceCancelLibrarySettings(
          session: widget.session,
          reference: preview.reference,
        );
      } on DraftSaveIssueView {
        // Teardown must always proceed to dispose controllers and focus nodes.
      }
    }
    for (final c in _inputs.values) {
      c.dispose();
    }
    for (final n in _focus.values) {
      n.dispose();
    }
    _historySwitch.dispose();
    super.dispose();
  }

  Widget _buildGeneral(BuildContext context) => LibraryGeneralSection(
    compact: widget.compact,
    fileName: widget.fileName,
    nameController: _inputs[_Field.name]!,
    nameFocusNode: _focus[_Field.name]!,
    editable: _editable,
    recycleEnabled: widget.settings.recycleEnabled,
    onNameSubmitted: () => _submitField(_Field.name, refocus: true),
    onNameChanged: _onInputChanged,
    onRecycleChanged: (v) =>
        _review(LibrarySettingsEditView(recycleEnabled: v)),
  );

  Widget _buildHistory(BuildContext context) => LibraryHistorySection(
    historyEnabled: widget.settings.historyEnabled,
    editable: _editable,
    historySwitchFocus: _historySwitch,
    countController: _inputs[_Field.count]!,
    sizeController: _inputs[_Field.size]!,
    countFocusNode: _focus[_Field.count]!,
    sizeFocusNode: _focus[_Field.size]!,
    onHistoryEnabledChanged: (v) => _review(
      LibrarySettingsEditView(historyEnabled: v),
      origin: _historySwitch,
    ),
    onCountSubmitted: () => _submitField(_Field.count, refocus: true),
    onSizeSubmitted: () => _submitField(_Field.size, refocus: true),
    onInputChanged: _onInputChanged,
  );

  Widget _buildTransfer(BuildContext context) => WorkspaceLibraryTransfer(
    compact: widget.compact,
    session: widget.session,
    writable: widget.writable,
    saveBlock: widget.saveBlock,
    host: widget.host,
    onRefresh: widget.onRefresh,
    onBusyChanged: _transferChanged,
  );

  @override
  Widget build(BuildContext context) {
    final settings = widget.settings;
    final pending = settings.pendingSettingsReadback;
    final showCredentials =
        widget.section == LibrarySettingsSection.credentials;
    final hasFeedback =
        _saving ||
        (!widget.writable && widget.saveBlock == null) ||
        widget.saveBlock != null ||
        (!showCredentials && settings.pendingCredentialsReadback != null) ||
        pending != null ||
        _issue != null ||
        (showCredentials &&
            (_credentialIssue != null ||
                settings.pendingCredentialsReadback != null));
    return LibrarySettingsBody(
      compact: widget.compact,
      contentPadding: widget.contentPadding,
      session: widget.session,
      section: widget.section,
      verifyingCredentials: settings.pendingCredentialsReadback != null,
      credentialsEnabled:
          showCredentials &&
          widget.active &&
          widget.writable &&
          widget.saveBlock == null &&
          !_saving &&
          pending == null &&
          _preview == null,
      keyFileName: widget.keyFileName,
      credentialsKey: _credentials,
      credentialsMounted: _credentialsMounted,
      transferMounted: _transferMounted,
      buildGeneral: _buildGeneral,
      buildHistory: _buildHistory,
      buildTransfer: _buildTransfer,
      credentials: _credentialCallbacks(),
      feedbackPanel: hasFeedback
          ? LibrarySettingsFeedbackPanel(
              saving: _saving,
              reloading: _reloading,
              writable: widget.writable,
              editable: _editable,
              busy: _busy,
              showCredentials: showCredentials,
              hasRetryEdit: _retryEdit != null,
              saveBlock: widget.saveBlock,
              pendingSettingsReadback: pending,
              pendingCredentialsReadback: settings.pendingCredentialsReadback,
              issue: _issue,
              credentialIssue: _credentialIssue,
              onReload: _reload,
              onOpenCredentials: widget.onOpenCredentials,
              onRetryPendingReadback: () => _save(pending!, confirmed: true),
              onRetrySave: () => _review(_retryEdit!),
            )
          : null,
    );
  }
}
