import 'package:flutter/foundation.dart'
    show ChangeNotifier, ValueChanged, VoidCallback;
import 'package:material_ui/material_ui.dart' show GlobalKey;

import '../src/rust/api/session_views.dart';
import '../src/rust/api/vault.dart';
import '../src/rust/api/workspace.dart';
import '../src/rust/api/workspace_draft.dart';
import '../src/rust/api/workspace_save.dart';
import '../ui/glyphs.dart' show entryMonogram;
import 'draft_save_feedback.dart';

class DraftEditorController extends ChangeNotifier {
  DraftEditorController({
    required this.session,
    required DraftView initialDraft,
    this.onRevisionChanged,
  }) : _draft = initialDraft {
    refreshGroupNames(notify: false);
  }

  final String session;
  final VoidCallback? onRevisionChanged;
  DraftView _draft;
  final Map<String, GlobalKey> _identities = {};
  final Set<Object> _unaccepted = {};
  final Map<String, String> _groupNames = {};

  BigInt _operation = BigInt.zero;
  BigInt _editGroup = BigInt.zero;
  String? _visibleField;
  String? _lastRemovedField;
  String? _issue;
  String? _titleIssue;
  String? _renameIssueField;
  String? _renameIssue;
  bool _saving = false;
  bool _addingAttachment = false;
  bool _retrySave = false;
  bool _saveBlocked = false;
  bool _customField = false;
  bool _customFieldDirty = false;
  bool _disposed = false;
  DraftAttachmentStatusView_ConfirmReplacement? _attachmentDecision;

  DraftView get draft => _draft;
  String? get visibleField => _visibleField;
  String? get lastRemovedField => _lastRemovedField;
  String? get issue => _issue;
  String? get titleIssue => _titleIssue;
  String? renameIssueFor(String field) =>
      _renameIssueField == field ? _renameIssue : null;
  bool get isSaving => _saving;
  bool get isAddingAttachment => _addingAttachment;
  bool get isBusy => _saving || _addingAttachment;
  bool get retrySave => _retrySave;
  bool get saveBlocked => _saveBlocked;
  bool get customField => _customField;
  bool get customFieldDirty => _customField && _customFieldDirty;
  DraftAttachmentStatusView_ConfirmReplacement? get attachmentDecision =>
      _attachmentDecision;

  bool get hasUnsubmittedInput => _unaccepted.isNotEmpty || customFieldDirty;
  bool get hasDirtyOrUnaccepted =>
      _draft.dirty || _unaccepted.isNotEmpty || customFieldDirty;

  bool canSave(SaveBlockKindView? externalSaveBlock) =>
      !isBusy &&
      !_saveBlocked &&
      externalSaveBlock == null &&
      _draft.dirty &&
      !_customField &&
      _unaccepted.isEmpty;

  bool historyReady({required bool hasModalPrompt}) =>
      !isBusy && !hasModalPrompt && _unaccepted.isEmpty;

  bool canStepHistory({required bool redo, required bool hasModalPrompt}) =>
      historyReady(hasModalPrompt: hasModalPrompt) &&
      (redo ? _draft.canRedo : _draft.canUndo);

  BigInt nextOperation() => _operation += BigInt.one;
  BigInt nextEditGroup() => _editGroup += BigInt.one;

  GlobalKey identityForField(String name) =>
      _identities.putIfAbsent(name, GlobalKey.new);

  GlobalKey? existingIdentityForField(String name) => _identities[name];

  DraftOrderedFieldView? get titleField =>
      _draft.orderedFields
          .where(
            (field) => field.role == FieldRoleView.title && !field.isRemoved,
          )
          .firstOrNull ??
      _draft.fields
          .where((field) => field.role == FieldRoleView.title)
          .map(
            (field) => DraftOrderedFieldView(
              name: field.name,
              role: field.role,
              isRemoved: false,
              value: field.value,
              isProtected: field.isProtected,
              isSecret: field.isSecret,
              fixedName: field.fixedName,
              templateFieldKind: field.templateFieldKind,
            ),
          )
          .firstOrNull;

  String get _titleFieldName => titleField?.name ?? 'Title';

  String currentGroupName({String? entryGroupId, String? entryGroupName}) {
    final cached = _nonEmpty(_groupNames[_draft.groupId]);
    if (cached != null) return cached;
    refreshGroupNames(notify: false);
    final loaded = _nonEmpty(_groupNames[_draft.groupId]);
    if (loaded != null) return loaded;
    if (entryGroupId == _draft.groupId) {
      final entryName = _nonEmpty(entryGroupName);
      if (entryName != null) return entryName;
    }
    return '密码库根目录';
  }

  void refreshGroupNames({bool notify = true}) {
    try {
      final groups = workspaceDraftGroups(session: session);
      for (final group in groups) {
        _groupNames[group.id] = _displayGroupName(group);
      }
      if (notify) notifyListeners();
    } on OpenErrorView {
      // The session may be locked or mocked without workspaceDraftGroups.
    }
  }

  void rememberGroupName(String id, String name) {
    final normalized = _nonEmpty(name);
    if (normalized != null) {
      _groupNames[id] = normalized;
      notifyListeners();
    }
  }

  void setLocalInput(Object identity, bool blocked) {
    if (_disposed) return;
    final changed = blocked
        ? _unaccepted.add(identity)
        : _unaccepted.remove(identity);
    if (!blocked && _renameIssueField != null && _unaccepted.isEmpty) {
      _renameIssueField = null;
      _renameIssue = null;
      notifyListeners();
      return;
    }
    if (changed) notifyListeners();
  }

  void toggleReveal(String fieldName) {
    _visibleField = _visibleField == fieldName ? null : fieldName;
    notifyListeners();
  }

  void hideRevealed() {
    if (_visibleField == null) return;
    _visibleField = null;
    notifyListeners();
  }

  void openCustomField() {
    if (_customField) return;
    _customField = true;
    _customFieldDirty = false;
    notifyListeners();
  }

  void setCustomFieldDirty(bool dirty) {
    if (_customFieldDirty == dirty) return;
    _customFieldDirty = dirty;
    notifyListeners();
  }

  void closeCustomField() {
    if (!_customField && !_customFieldDirty) return;
    _customField = false;
    _customFieldDirty = false;
    notifyListeners();
  }

  void clearHistoryViewState() {
    _visibleField = null;
    _titleIssue = null;
    notifyListeners();
  }

  void acceptDraft(DraftView reply) {
    _accept(reply);
    notifyListeners();
  }

  void _accept(DraftView reply) {
    _draft = reply;
    final activeNames = reply.orderedFields
        .where((field) => !field.isRemoved)
        .map((field) => field.name)
        .toSet();
    if (!activeNames.contains(_visibleField)) _visibleField = null;
    _identities.removeWhere((name, identity) {
      if (activeNames.contains(name)) return false;
      _unaccepted.remove((identity, true));
      _unaccepted.remove((identity, false));
      return true;
    });
    _issue = null;
    _renameIssueField = null;
    _renameIssue = null;
  }

  bool applyChange(
    DraftChangeView change, {
    void Function(DraftTemplateView template, List<String> fields)?
    onTemplateConfirm,
    ValueChanged<String>? onIssue,
  }) {
    if (isBusy) return false;
    try {
      final prev = _draft;
      final hadIssue = _issue != null;
      final hadTitleIssue = _titleIssue != null;
      final prevTitleValue = titleField?.value ?? '';
      final reply = workspaceUpdateDraft(
        session: session,
        revision: _draft.revision,
        operation: nextOperation(),
        change: change,
      );
      if (change.kind == DraftChangeKindView.renameField &&
          change.field != null &&
          change.text != null) {
        final identity = _identities.remove(change.field);
        if (identity != null) _identities[change.text!] = identity;
      }
      if (change.kind == DraftChangeKindView.setValue &&
          change.field == _titleFieldName) {
        _titleIssue = null;
      }
      _accept(reply);
      final skipNotify =
          change.kind == DraftChangeKindView.setValue &&
          change.field != null &&
          change.text != null &&
          !_needsShellNotifyForValueEdit(
            prev: prev,
            next: reply,
            fieldName: change.field!,
            expectedValue: change.text!,
            prevTitleValue: prevTitleValue,
            hadIssue: hadIssue,
            hadTitleIssue: hadTitleIssue,
          );
      if (!skipNotify) {
        notifyListeners();
      } else {
        onRevisionChanged?.call();
      }
      return true;
    } on DraftIssueView catch (error) {
      if (onTemplateConfirm != null &&
          error.kind == DraftIssueKindView.templateWouldRemoveFields &&
          change.template != null) {
        onTemplateConfirm(change.template!, error.fields);
      } else if (onIssue != null) {
        onIssue(draftIssueText(error.kind));
      } else {
        final message = draftIssueText(error.kind);
        if (change.kind == DraftChangeKindView.renameField &&
            change.field != null) {
          _renameIssueField = change.field;
          _renameIssue = message;
          _issue = null;
        } else {
          _issue = message;
        }
        notifyListeners();
      }
      return false;
    }
  }

  bool _needsShellNotifyForValueEdit({
    required DraftView prev,
    required DraftView next,
    required String fieldName,
    required String expectedValue,
    required String prevTitleValue,
    required bool hadIssue,
    required bool hadTitleIssue,
  }) {
    if (hadIssue ||
        hadTitleIssue ||
        prev.dirty != next.dirty ||
        prev.canUndo != next.canUndo ||
        prev.canRedo != next.canRedo ||
        prev.glyph != next.glyph ||
        prev.toneSlot != next.toneSlot ||
        prev.groupId != next.groupId ||
        prev.template != next.template ||
        prev.orderedFields.length != next.orderedFields.length) {
      return true;
    }
    if (fieldName == _titleFieldName &&
        (prevTitleValue.trim().isEmpty != expectedValue.trim().isEmpty ||
            entryMonogram(prevTitleValue) != entryMonogram(expectedValue))) {
      return true;
    }
    var matchedEdited = false;
    for (var i = 0; i < prev.orderedFields.length; i++) {
      final a = prev.orderedFields[i];
      final b = next.orderedFields[i];
      if (a.name != b.name ||
          a.role != b.role ||
          a.isRemoved != b.isRemoved ||
          a.isProtected != b.isProtected ||
          a.isSecret != b.isSecret ||
          a.fixedName != b.fixedName) {
        return true;
      }
      if (b.name == fieldName && !b.isRemoved) {
        if (b.value != expectedValue) return true;
        matchedEdited = true;
      } else if (a.value != b.value) {
        return true;
      }
    }
    return !matchedEdited;
  }

  String? submitCustomField(
    String name,
    bool protect, {
    ValueChanged<String>? onAdded,
  }) {
    String? failure;
    if (!applyChange(
      DraftChangeView(
        kind: DraftChangeKindView.addField,
        field: name,
        flag: protect,
      ),
      onIssue: (message) => failure = message,
    )) {
      return failure ?? '无法添加字段';
    }
    _customField = false;
    _customFieldDirty = false;
    notifyListeners();
    if (_draft.lastAddedField case final added?) {
      onAdded?.call(added);
    }
    return null;
  }

  bool markRemovedField(String name) {
    if (!applyChange(
      DraftChangeView(kind: DraftChangeKindView.removeField, field: name),
    )) {
      return false;
    }
    _lastRemovedField = name;
    notifyListeners();
    return true;
  }

  bool addStandardField(
    DraftStandardFieldView field, {
    ValueChanged<String>? onAdded,
  }) {
    if (!applyChange(
      DraftChangeView(
        kind: DraftChangeKindView.addStandardField,
        standardField: field,
      ),
    )) {
      return false;
    }
    if (_draft.lastAddedField case final added?) onAdded?.call(added);
    return true;
  }

  bool restoreField(String name, {ValueChanged<String>? onRestored}) {
    if (!applyChange(
      DraftChangeView(kind: DraftChangeKindView.restoreField, field: name),
    )) {
      return false;
    }
    onRestored?.call(name);
    return true;
  }

  bool fillPassword(BigInt candidate, {ValueChanged<String>? onError}) {
    if (isBusy) return false;
    try {
      final reply = workspaceFillDraftPassword(
        session: session,
        revision: _draft.revision,
        operation: nextOperation(),
        candidateId: candidate,
      );
      _accept(reply);
      final passwordField = reply.orderedFields
          .where(
            (field) => !field.isRemoved && field.role == FieldRoleView.password,
          )
          .firstOrNull;
      if (passwordField != null) {
        final identity = _identities[passwordField.name];
        if (identity != null) {
          _unaccepted.remove((identity, false));
        }
      }
      _visibleField = null;
      notifyListeners();
      return true;
    } on DraftIssueView catch (error) {
      onError?.call(draftIssueText(error.kind));
      return false;
    }
  }

  void beginAttachmentPick() {
    _addingAttachment = true;
    notifyListeners();
  }

  void setAttachmentDecision(
    DraftAttachmentStatusView_ConfirmReplacement? decision,
  ) {
    _attachmentDecision = decision;
    notifyListeners();
  }

  void finishAttachment({DraftView? draft, String? error}) {
    if (draft != null) _accept(draft);
    _addingAttachment = false;
    notifyListeners();
  }

  ({
    DraftAttachmentStatusView_ConfirmReplacement? decision,
    DraftView? draft,
    String? error,
  })
  resolveAttachmentEvents(List<EventView> events) {
    final status = events
        .whereType<EventView_AttachmentPicker>()
        .lastOrNull
        ?.status;
    if (status
        case final DraftAttachmentStatusView_ConfirmReplacement decision) {
      _attachmentDecision = decision;
      notifyListeners();
      return (decision: decision, draft: null, error: null);
    }
    final error = switch (status) {
      DraftAttachmentStatusView_Rejected(:final issue) => draftIssueText(
        issue.kind,
      ),
      _ => draftAttachmentErrorText(status),
    };
    final draft = switch (status) {
      DraftAttachmentStatusView_Accepted(:final draft) => draft,
      _ => null,
    };
    return (decision: null, draft: draft, error: error);
  }

  ({bool focusTitle, String? toast}) handleSaveFailure(
    Object error, {
    bool hasSaveBlockBanner = false,
  }) {
    if (error is DraftSaveIssueView) {
      final external = draftSaveIssueBlocksSave(issue: error);
      handleSaveIssue(error);
      if (error == DraftSaveIssueView.titleRequired) {
        return (focusTitle: true, toast: null);
      }
      return (
        focusTitle: false,
        toast: external && hasSaveBlockBanner
            ? null
            : draftSaveIssueText(error),
      );
    }
    if (error is DraftIssueView) {
      handleDraftIssueOnSave(error);
      return (
        focusTitle: error.kind == DraftIssueKindView.titleRequired,
        toast: null,
      );
    }
    return (focusTitle: false, toast: null);
  }

  void beginSave() {
    _saving = true;
    _visibleField = null;
    _issue = null;
    _titleIssue = null;
    notifyListeners();
  }

  void handleSaveIssue(DraftSaveIssueView error) {
    if (error == DraftSaveIssueView.titleRequired) {
      _titleIssue = draftSaveIssueText(error);
    }
    _saveBlocked = draftSaveIssueBlocksSave(issue: error);
    _retrySave = draftSaveIssueRetryable(issue: error);
    notifyListeners();
  }

  void handleDraftIssueOnSave(DraftIssueView error) {
    final message = draftIssueText(error.kind);
    if (error.kind == DraftIssueKindView.titleRequired) {
      _titleIssue = message;
    } else {
      _issue = message;
    }
    notifyListeners();
  }

  void endSave() {
    if (!_saving) return;
    _saving = false;
    notifyListeners();
  }

  bool discard() {
    try {
      workspaceDiscardDraft(session: session, revision: _draft.revision);
      return true;
    } on DraftIssueView catch (error) {
      _issue = draftIssueText(error.kind);
      notifyListeners();
      return false;
    }
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

String _displayGroupName(DraftGroupView group) {
  final trimmed = _nonEmpty(group.name);
  if (trimmed != null) return trimmed;
  return group.isRoot ? '密码库根目录' : '未命名分组';
}

String? _nonEmpty(String? value) {
  final trimmed = value?.trim();
  return trimmed == null || trimmed.isEmpty ? null : trimmed;
}
