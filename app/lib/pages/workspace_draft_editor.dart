import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../host/effect_host.dart';
import '../src/rust/api/ui.dart';
import '../src/rust/api/workspace.dart';
import '../src/rust/api/workspace_draft.dart';
import '../src/rust/api/workspace_save.dart';
import '../ui/ui.dart';
import 'access_feedback.dart';
import 'draft_editor_controller.dart';
import 'draft_save_feedback.dart';
import 'workspace_draft_fields.dart';
import 'workspace_draft_layout.dart';
import 'workspace_draft_panels.dart';
import 'workspace_totp_setup.dart';

class WorkspaceDraftEditor extends StatefulWidget {
  const WorkspaceDraftEditor({
    super.key,
    required this.session,
    required this.host,
    required this.draft,
    required this.tags,
    required this.compact,
    required this.single,
    required this.onClose,
    required this.onOpenGenerator,
    required this.onSave,
    required this.onReloadLatest,
    this.saveBlock,
    required this.onHistoryChanged,
    this.entry,
    this.autofocusTitleWhenEmpty = false,
  });

  final String session;
  final EffectHost host;
  final DraftView draft;
  final List<String> tags;
  final BrowseEntryView? entry;
  final bool compact, single;
  final bool autofocusTitleWhenEmpty;
  final void Function(DraftView, {bool restoreFocus}) onClose;
  final ValueChanged<FocusNode> onOpenGenerator;
  final Future<void> Function(DraftView) onSave;
  final VoidCallback onReloadLatest;
  final SaveBlockKindView? saveBlock;
  final VoidCallback? onHistoryChanged;

  @override
  State<WorkspaceDraftEditor> createState() => WorkspaceDraftEditorState();
}

class WorkspaceDraftEditorState extends State<WorkspaceDraftEditor>
    with WidgetsBindingObserver {
  late DraftEditorController _controller = DraftEditorController(
    session: widget.session,
    initialDraft: widget.draft,
    onRevisionChanged: _notifyHistoryChanged,
  );
  final _focus = DraftEditorFocus();
  Widget Function(VoidCallback)? _prompt;
  FocusNode? _promptOrigin;
  bool _promptDismissible = false;
  bool _historyNotifyQueued = false;
  (String, bool, bool, bool, bool, bool, bool, SaveBlockKindView?)?
  _lastHistoryKey;

  bool get hasUnsubmittedInput => _controller.hasUnsubmittedInput;
  bool get hasDirtyOrUnaccepted => _controller.hasDirtyOrUnaccepted;
  bool get isBusy => _controller.isBusy;
  bool get hasModalPrompt =>
      _prompt != null ||
      _controller.customField ||
      _controller.attachmentDecision != null;
  ({VoidCallback? undo, VoidCallback? redo}) get historyActions => _history;
  Future<void> saveDraft() => _save();

  ({VoidCallback? undo, VoidCallback? redo}) get _history {
    final modal = _prompt != null || _controller.customField;
    return (
      undo: _controller.canStepHistory(redo: false, hasModalPrompt: modal)
          ? () => _stepHistory(redo: false)
          : null,
      redo: _controller.canStepHistory(redo: true, hasModalPrompt: modal)
          ? () => _stepHistory(redo: true)
          : null,
    );
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _controller.addListener(_onControllerChanged);
    _notifyHistoryChanged();
    _maybeAutofocusTitle();
  }

  void _maybeAutofocusTitle() {
    if (!widget.autofocusTitleWhenEmpty) return;
    final title = _controller.titleField?.value?.trim() ?? '';
    if (title.isEmpty) {
      _focusAfterFrame(_focus.title);
    }
  }

  @override
  void didUpdateWidget(WorkspaceDraftEditor oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.session != widget.session ||
        oldWidget.draft.draftId != widget.draft.draftId) {
      _controller.removeListener(_onControllerChanged);
      _controller.dispose();
      _controller = DraftEditorController(
        session: widget.session,
        initialDraft: widget.draft,
        onRevisionChanged: _notifyHistoryChanged,
      )..addListener(_onControllerChanged);
      _prompt = null;
      _promptOrigin = null;
      _promptDismissible = false;
      _lastHistoryKey = null;
      _notifyHistoryChanged();
      _maybeAutofocusTitle();
    } else if (oldWidget.draft != widget.draft ||
        oldWidget.saveBlock != widget.saveBlock ||
        (oldWidget.onHistoryChanged == null) !=
            (widget.onHistoryChanged == null)) {
      if ((oldWidget.onHistoryChanged == null) !=
          (widget.onHistoryChanged == null)) {
        _lastHistoryKey = null;
      }
      _notifyHistoryChanged();
    }
  }

  void _notifyHistoryChanged() {
    if (!mounted || widget.onHistoryChanged == null) return;
    final modal = _prompt != null || _controller.customField;
    final key = (
      _controller.draft.revision,
      _controller.canStepHistory(redo: false, hasModalPrompt: modal),
      _controller.canStepHistory(redo: true, hasModalPrompt: modal),
      _controller.draft.dirty,
      _controller.hasUnsubmittedInput,
      _controller.isBusy,
      hasModalPrompt,
      widget.saveBlock,
    );
    if (key == _lastHistoryKey) return;
    _lastHistoryKey = key;
    if (_historyNotifyQueued) return;
    _historyNotifyQueued = true;
    scheduleMicrotask(() {
      _historyNotifyQueued = false;
      if (mounted) widget.onHistoryChanged?.call();
    });
  }

  void _onControllerChanged() {
    if (!mounted) return;
    setState(() {});
    _notifyHistoryChanged();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) _controller.hideRevealed();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _controller.removeListener(_onControllerChanged);
    _controller.dispose();
    _focus.dispose();
    super.dispose();
  }

  bool _isCurrent(DraftEditorController controller) =>
      mounted && identical(_controller, controller);

  void _focusAfterFrame(FocusNode? node, {bool ensureVisible = false}) {
    final controller = _controller;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_isCurrent(controller) || node?.context == null) return;
      node!.requestFocus();
      if (ensureVisible) {
        Scrollable.ensureVisible(
          node.context!,
          alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtStart,
        );
      }
    });
  }

  void _stepHistory({required bool redo}) {
    final modal = _prompt != null || _controller.customField;
    if (!_controller.canStepHistory(redo: redo, hasModalPrompt: modal)) return;
    final kind = redo ? DraftChangeKindView.redo : DraftChangeKindView.undo;
    if (_apply(DraftChangeView(kind: kind))) {
      _controller.clearHistoryViewState();
    }
  }

  bool _apply(
    DraftChangeView change, {
    FocusNode? templateOrigin,
    ValueChanged<String>? onIssue,
  }) => _controller.applyChange(
    change,
    onTemplateConfirm: templateOrigin == null
        ? null
        : (choice, names) => _confirmTemplate(choice, names, templateOrigin),
    onIssue: onIssue,
  );

  void _closeCustomField() {
    _controller.closeCustomField();
    _focusAfterFrame(_focus.addField, ensureVisible: true);
  }

  String? _submitCustomField(String name, bool protect) =>
      _controller.submitCustomField(name, protect, onAdded: _focusField);

  Future<void> _pickAttachment() async {
    final controller = _controller;
    if (controller.isBusy) return;
    controller.beginAttachmentPick();
    await _runAttachment(
      controller,
      () => workspacePickDraftAttachment(
        session: widget.session,
        revision: controller.draft.revision,
        operation: controller.nextOperation(),
      ),
    );
  }

  Future<void> _decideAttachment(
    DraftEditorController controller,
    DraftAttachmentStatusView_ConfirmReplacement decision, {
    required bool replace,
  }) async {
    if (!_isCurrent(controller)) return;
    controller.setAttachmentDecision(null);
    _closePrompt();
    await _runAttachment(
      controller,
      () => workspaceDecideDraftAttachment(
        token: decision.token,
        replace: replace,
      ),
    );
  }

  Future<void> _runAttachment(
    DraftEditorController controller,
    CommandResultView Function() request,
  ) async {
    try {
      final events = await widget.host.run(request());
      if (!_isCurrent(controller)) return;
      final res = controller.resolveAttachmentEvents(events);
      if (res.decision case final decision?) {
        _openPrompt(
          (_) => buildAttachmentReplaceDialog(
            decision,
            onCancel: () =>
                _decideAttachment(controller, decision, replace: false),
            onReplace: () =>
                _decideAttachment(controller, decision, replace: true),
          ),
        );
        return;
      }
      _finishAttachment(controller, draft: res.draft, error: res.error);
    } on DraftIssueView catch (error) {
      if (_isCurrent(controller)) {
        _finishAttachment(controller, error: draftIssueText(error.kind));
      }
    } on Exception {
      if (_isCurrent(controller)) {
        _finishAttachment(controller, error: '无法读取附件，请重新选择');
      }
    }
  }

  void _finishAttachment(
    DraftEditorController controller, {
    DraftView? draft,
    String? error,
  }) {
    if (!_isCurrent(controller)) return;
    controller.finishAttachment(draft: draft);
    if (error != null) showToast(context, error, tone: KToastTone.error);
    _focusAfterFrame(_focus.attachment);
  }

  bool fillPassword(BigInt candidate) => _controller.fillPassword(
    candidate,
    onError: (message) => showToast(context, message, tone: KToastTone.error),
  );

  void _openPrompt(
    Widget Function(VoidCallback) builder, {
    FocusNode? origin,
    bool dismissible = false,
  }) {
    if (_prompt != null ||
        (_controller.isBusy && _controller.attachmentDecision == null)) {
      return;
    }
    _promptOrigin = origin ?? FocusManager.instance.primaryFocus;
    _controller.hideRevealed();
    setState(() {
      _prompt = builder;
      _promptDismissible = dismissible;
    });
    _notifyHistoryChanged();
  }

  void _closePrompt() {
    final origin = _promptOrigin;
    _promptOrigin = null;
    setState(() {
      _prompt = null;
      _promptDismissible = false;
    });
    _notifyHistoryChanged();
    _focusAfterFrame(origin);
  }

  Future<void> cancel() async {
    final controller = _controller;
    if (controller.isSaving) return;
    if (controller.attachmentDecision case final decision?) {
      await _decideAttachment(controller, decision, replace: false);
      return;
    }
    if (_controller.isAddingAttachment) return;
    if (_prompt != null) {
      _closePrompt();
      return;
    }
    if (_controller.customField) {
      _closeCustomField();
      return;
    }
    if (!_controller.hasDirtyOrUnaccepted) {
      _discard();
      return;
    }
    _openPrompt(
      (close) => buildDraftDiscardDialog(onCancel: close, onDiscard: _discard),
    );
  }

  Future<bool> confirmLeave() async {
    final controller = _controller;
    if (controller.isBusy ||
        controller.attachmentDecision != null ||
        _prompt != null) {
      return false;
    }
    if (controller.customField && !controller.customFieldDirty) {
      _closeCustomField();
    }
    if (!controller.hasDirtyOrUnaccepted) return _discard(restoreFocus: false);
    final previousFocus = FocusManager.instance.primaryFocus;
    final confirmed =
        await Navigator.of(context).push(
          confirmationRoute<bool>(
            context,
            cancelled: false,
            builder: (close) => buildDraftDiscardDialog(
              onCancel: () => close(false),
              onDiscard: () => close(true),
            ),
          ),
        ) ??
        false;
    if (!_isCurrent(controller)) return false;
    if (confirmed) return _discard(restoreFocus: false);
    if (previousFocus?.context != null) previousFocus!.requestFocus();
    return false;
  }

  void _confirmDiscard() {
    if (!_controller.hasDirtyOrUnaccepted) {
      _discard();
      return;
    }
    _openPrompt(
      (close) => buildDraftDiscardDialog(onCancel: close, onDiscard: _discard),
    );
  }

  void _confirmReload() {
    if (!_controller.hasDirtyOrUnaccepted) {
      widget.onReloadLatest();
      return;
    }
    _openPrompt(
      (close) => KConfirmation(
        title: '重新加载密码库？',
        detail: '重新加载密码库将丢失未保存的修改',
        cancel: '继续编辑',
        action: '重新加载',
        danger: true,
        onCancel: close,
        onAction: () {
          close();
          widget.onReloadLatest();
        },
      ),
    );
  }

  bool _discard({bool restoreFocus = true}) {
    final discarded = _controller.discard();
    if (discarded) {
      widget.onClose(_controller.draft, restoreFocus: restoreFocus);
      return true;
    }
    if (_prompt != null) _closePrompt();
    return false;
  }

  Future<void> _save() async {
    final controller = _controller;
    if (!controller.canSave(widget.saveBlock)) return;
    final origin = _focus.form.focusedChild;
    controller.beginSave();
    try {
      await widget.onSave(controller.draft);
    } on Object catch (error) {
      if (!mounted || !identical(_controller, controller)) return;
      if (error is! DraftSaveIssueView && error is! DraftIssueView) rethrow;
      final outcome = controller.handleSaveFailure(
        error,
        hasSaveBlockBanner: widget.saveBlock != null,
      );
      if (outcome.focusTitle) {
        _focus.title.requestFocus();
      } else {
        if (outcome.toast case final message?) {
          showToast(context, message, tone: KToastTone.error);
        }
        if (origin?.context != null) origin?.requestFocus();
      }
    } finally {
      if (_isCurrent(controller)) controller.endSave();
    }
  }

  void _confirmTemplate(
    DraftTemplateView choice,
    List<String> names,
    FocusNode origin,
  ) => _openPrompt(
    origin: origin,
    draftTemplateConfirmPrompt(
      controller: _controller,
      choice: choice,
      names: names,
      isCurrent: _isCurrent,
      onApply: _apply,
    ),
  );

  void _pickGroup() => _openPrompt(
    origin: _focus.group,
    dismissible: true,
    draftGroupPickerPrompt(
      session: widget.session,
      controller: _controller,
      compact: widget.compact,
      isCurrent: _isCurrent,
      onApply: _apply,
    ),
  );

  void _pickTags() => _openPrompt(
    origin: _focus.tag,
    dismissible: true,
    draftTagPickerPrompt(
      controller: _controller,
      available: widget.tags,
      compact: widget.compact,
      isCurrent: _isCurrent,
      onApply: _apply,
    ),
  );

  void _setTotp() {
    final controller = _controller;
    final key = UniqueKey();
    _openPrompt(
      origin: _focus.totp,
      dismissible: true,
      (close) => TotpSetupDialog(
        key: key,
        session: widget.session,
        revision: controller.draft.revision,
        host: widget.host,
        hasTotp: controller.draft.hasTotp,
        nextOperation: controller.nextOperation,
        onApplied: (reply) {
          if (_isCurrent(controller)) controller.acceptDraft(reply);
        },
        onClose: close,
      ),
    );
  }

  void _removePasskey() {
    final passkey = _controller.draft.passkey;
    if (passkey == null) return;
    _openPrompt(
      (close) => buildRemovePasskeyDialog(
        rpId: passkey.rpId,
        onCancel: close,
        onRemove: () {
          close();
          _apply(
            const DraftChangeView(kind: DraftChangeKindView.removePasskey),
          );
        },
      ),
    );
  }

  void _removeTotp() {
    if (!_controller.draft.hasTotp) return;
    _openPrompt(
      origin: _focus.totp,
      (close) => buildRemoveTotpDialog(
        onCancel: close,
        onRemove: () {
          close();
          _apply(const DraftChangeView(kind: DraftChangeKindView.removeTotp));
        },
      ),
    );
  }

  void _removeAttachment(String name) {
    _openPrompt(
      origin: _focus.attachment,
      (close) => buildRemoveAttachmentDialog(
        name: name,
        onCancel: close,
        onRemove: () {
          close();
          _apply(
            DraftChangeView(
              kind: DraftChangeKindView.removeAttachment,
              text: name,
            ),
          );
        },
      ),
    );
  }

  void _removeField(String name) {
    if (_controller.markRemovedField(name)) _focusAfterFrame(_focus.restore);
  }

  void _focusField(String name) {
    final controller = _controller;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_isCurrent(controller)) return;
      final identity = controller.existingIdentityForField(name);
      if (identity != null) {
        GlobalObjectKey<DraftTextState>(identity).currentState?.focusInput();
      }
    });
  }

  late final _fieldCallbacks = DraftFieldCallbacks(
    onApply: _apply,
    onLocalInput: (identity, blocked) =>
        _controller.setLocalInput(identity, blocked),
    nextEditGroup: () => _controller.nextEditGroup(),
    onToggleReveal: (name) => _controller.toggleReveal(name),
    onRemove: _removeField,
    renameErrorFor: _controller.renameIssueFor,
    onGeneratePassword: () {
      _controller.hideRevealed();
      widget.onOpenGenerator(_focus.generator);
    },
  );

  @override
  Widget build(BuildContext context) => WorkspaceDraftShell(
    session: widget.session,
    controller: _controller,
    focus: _focus,
    entry: widget.entry,
    compact: widget.compact,
    single: widget.single,
    saveBlock: widget.saveBlock,
    prompt: _prompt,
    promptDismissible: _promptDismissible,
    fieldCallbacks: _fieldCallbacks,
    onClosePrompt: _closePrompt,
    onCancel: cancel,
    onSave: _save,
    onDiscard: _confirmDiscard,
    onReloadLatest: _confirmReload,
    onApply: _apply,
    onPickGroup: _pickGroup,
    onSelectTemplate: (choice) => _apply(
      DraftChangeView(kind: DraftChangeKindView.setTemplate, template: choice),
      templateOrigin: _focus.template,
    ),
    onOpenCustomField: _controller.openCustomField,
    onCloseCustomField: _closeCustomField,
    onCustomFieldDirtyChanged: _controller.setCustomFieldDirty,
    onSubmitCustomField: _submitCustomField,
    onAddStandardField: (f) =>
        _controller.addStandardField(f, onAdded: _focusField),
    onRestoreField: (n) => _controller.restoreField(n, onRestored: _focusField),
    onPickTags: _pickTags,
    onSetupTotp: _setTotp,
    onRemoveTotp: _removeTotp,
    onRemovePasskey: _removePasskey,
    onPickAttachment: _pickAttachment,
    onRemoveAttachment: _removeAttachment,
  );
}
