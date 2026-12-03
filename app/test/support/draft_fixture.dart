import 'package:keelune/src/rust/api/session.dart';
import 'package:keelune/src/rust/api/workspace.dart';
import 'package:keelune/src/rust/api/workspace_draft.dart';
import 'package:keelune/src/rust/api/workspace_save.dart';

import 'reader_media_fixture.dart';

ReplyView attachmentReply({
  List<EffectView> effects = const [],
  DraftAttachmentStatusView? status,
}) => ReplyView(
  changed: false,
  effects: effects,
  events: [if (status != null) EventView.attachmentPicker(status: status)],
);

class WorkspaceDraftFixture extends ReaderMediaFixture {
  final began = <({String session, String? entryId, String? groupId})>[];
  final updates =
      <({String revision, BigInt operation, DraftChangeView change})>[];
  final discarded = <String>[];
  final filled = <BigInt>[];
  final resumed = <String>[];
  final saved = <String>[];
  final attachmentPicks = <(String, BigInt)>[];
  final attachmentDecisions = <(BigInt, bool)>[];
  final attachmentReceipts = <OutcomeInput>[];
  ReplyView Function()? attachmentRequest;
  ReplyView Function(bool)? attachmentDecision;
  ReplyView Function(OutcomeInput)? attachmentReceipt;
  List<DraftAttachmentView> initialAttachments = const [];
  Future<ReplyView> Function(String revision)? saveReply;
  List<DraftStandardFieldView> initialStandardFields = const [];
  DraftView Function(DraftView, DraftView, DraftChangeView)? projectUpdate;
  bool rejectNext = false;
  DraftView? current;

  void resetDraft() {
    resetMenu();
    resetGenerator();
    workspaceWriteRestriction = null;
    began.clear();
    updates.clear();
    discarded.clear();
    filled.clear();
    resumed.clear();
    rejectNext = false;
    current = null;
    saved.clear();
    attachmentPicks.clear();
    attachmentDecisions.clear();
    attachmentReceipts.clear();
    attachmentRequest = null;
    attachmentDecision = null;
    attachmentReceipt = null;
    initialAttachments = const [];
    saveReply = null;
    saveBlock = null;
    reloaded.clear();
    initialStandardFields = const [];
    projectUpdate = null;
    workspaceQueries.clear();
    browseReply = null;
    initialWorkspaceScope = const BrowseScopeView(kind: ScopeKindView.all);
  }

  @override
  ReplyView crateApiWorkspaceDraftWorkspacePickDraftAttachment({
    required String session,
    required String revision,
    required BigInt operation,
  }) {
    attachmentPicks.add((revision, operation));
    return attachmentRequest!();
  }

  @override
  ReplyView crateApiWorkspaceDraftWorkspaceDecideDraftAttachment({
    required BigInt token,
    required bool replace,
  }) {
    attachmentDecisions.add((token, replace));
    return attachmentDecision!(replace);
  }

  @override
  Future<ReplyView> crateApiSessionReportEffect({
    required OutcomeInput outcome,
    required BigInt nowMs,
  }) async {
    final receipt = attachmentReceipt;
    if (receipt == null) {
      return super.crateApiSessionReportEffect(outcome: outcome, nowMs: nowMs);
    }
    attachmentReceipts.add(outcome);
    return receipt(outcome);
  }

  DraftView attachmentView(DraftAttachmentView file) {
    final draft = current!;
    return current = DraftView(
      draftId: draft.draftId,
      revision: 'fixture-attachment-${attachmentPicks.last.$2}',
      entryId: draft.entryId,
      groupId: draft.groupId,
      template: draft.template,
      fields: draft.fields,
      tags: draft.tags,
      hasTotp: draft.hasTotp,
      attachments: [file],
      dirty: true,
      canUndo: draft.canUndo,
      canRedo: draft.canRedo,
      availableStandardFields: draft.availableStandardFields,
      removedFields: draft.removedFields,
    );
  }

  @override
  Future<ReplyView> crateApiWorkspaceSaveWorkspaceSaveDraft({
    required String session,
    required String revision,
  }) async {
    saved.add(revision);
    return await saveReply!(revision);
  }

  // 与 Rust 门面一致：规则的唯一执行点在 keelune_facade 的单元测试里。
  @override
  bool crateApiWorkspaceSaveDraftSaveIssueRetryable({
    required DraftSaveIssueView issue,
  }) => switch (issue) {
    DraftSaveIssueView.writeFailed ||
    DraftSaveIssueView.readFailed ||
    DraftSaveIssueView.readbackUnavailable => true,
    _ => false,
  };

  @override
  bool crateApiWorkspaceSaveDraftSaveIssueBlocksSave({
    required DraftSaveIssueView issue,
  }) =>
      issue == DraftSaveIssueView.externalModification ||
      issue == DraftSaveIssueView.conflict ||
      issue == DraftSaveIssueView.outcomeUncertain;

  @override
  DraftView? crateApiWorkspaceDraftWorkspaceResumeDraft({
    required String session,
  }) {
    resumed.add(session);
    return current;
  }

  @override
  DraftView crateApiWorkspaceDraftWorkspaceBeginDraft({
    required String session,
    String? entryId,
    String? groupId,
  }) {
    began.add((session: session, entryId: entryId, groupId: groupId));
    return current = DraftView(
      draftId: 'fixture-draft',
      revision: 'fixture-revision-0',
      entryId: entryId,
      groupId: groupId ?? (entryId == null ? 'root' : 'work'),
      template: DraftTemplateView.login,
      fields: [
        draftField('Title', entryId == null ? '' : 'Atlas 工作空间'),
        if (!initialStandardFields.contains(DraftStandardFieldView.username))
          draftField('UserName', 'lin@atlas.example'),
        if (!initialStandardFields.contains(DraftStandardFieldView.password))
          draftField('Password', 'fixture-draft-placeholder', secret: true),
        if (!initialStandardFields.contains(DraftStandardFieldView.url))
          draftField('URL', 'https://atlas.example'),
        if (!initialStandardFields.contains(DraftStandardFieldView.notes))
          draftField('Notes', '合成备注'),
        draftField('项目别名', '合成标签', fixed: false),
      ],
      tags: const ['团队'],
      hasTotp: false,
      attachments: initialAttachments,
      dirty: false,
      canUndo: false,
      canRedo: false,
      availableStandardFields: initialStandardFields,
      removedFields: const [],
    );
  }

  @override
  DraftView crateApiWorkspaceDraftWorkspaceUpdateDraft({
    required String session,
    required String revision,
    required BigInt operation,
    required DraftChangeView change,
  }) {
    final draft = current!;
    updates.add((revision: revision, operation: operation, change: change));
    if (revision != draft.revision) {
      throw const DraftIssueView(kind: DraftIssueKindView.stale, fields: []);
    }
    if (rejectNext) {
      rejectNext = false;
      throw const DraftIssueView(
        kind: DraftIssueKindView.invalidField,
        fields: [],
      );
    }
    final updated = DraftView(
      draftId: draft.draftId,
      revision: 'fixture-revision-$operation',
      entryId: draft.entryId,
      groupId: change.kind == DraftChangeKindView.setGroup
          ? change.text!
          : draft.groupId,
      template: change.template ?? draft.template,
      fields: [
        for (final field in draft.fields)
          if (field.name != change.field)
            field
          else if (change.kind != DraftChangeKindView.removeField)
            draftField(
              change.kind == DraftChangeKindView.renameField
                  ? change.text!
                  : field.name,
              change.kind == DraftChangeKindView.setValue
                  ? change.text!
                  : field.value,
              secret: change.flag ?? field.isProtected,
              fixed: field.fixedName,
            ),
        if (change.kind == DraftChangeKindView.addField)
          draftField(
            change.field!,
            '',
            secret: change.flag ?? false,
            fixed: false,
          ),
      ],
      tags: change.tags ?? draft.tags,
      hasTotp: switch (change.kind) {
        DraftChangeKindView.setTotp => true,
        DraftChangeKindView.removeTotp => false,
        _ => draft.hasTotp,
      },
      attachments: draft.attachments,
      dirty: true,
      canUndo: true,
      canRedo: false,
      availableStandardFields: draft.availableStandardFields,
      removedFields: draft.removedFields,
    );
    return current = projectUpdate?.call(draft, updated, change) ?? updated;
  }

  @override
  void crateApiWorkspaceDraftWorkspaceDiscardDraft({
    required String session,
    required String revision,
  }) {
    discarded.add(revision);
    current = null;
  }

  @override
  DraftView crateApiWorkspaceDraftWorkspaceFillDraftPassword({
    required String session,
    required String revision,
    required BigInt operation,
    required BigInt candidateId,
  }) {
    filled.add(candidateId);
    return crateApiWorkspaceDraftWorkspaceUpdateDraft(
      session: session,
      revision: revision,
      operation: operation,
      change: const DraftChangeView(
        kind: DraftChangeKindView.setValue,
        field: 'Password',
        text: '合成填入值',
      ),
    );
  }
}

DraftView draftProjection(
  DraftView draft, {
  List<DraftFieldView>? fields,
  List<DraftStandardFieldView>? available,
  List<DraftRemovedFieldView>? removed,
  bool? canUndo,
  bool? canRedo,
  bool? dirty,
}) => DraftView(
  draftId: draft.draftId,
  revision: draft.revision,
  entryId: draft.entryId,
  groupId: draft.groupId,
  template: draft.template,
  fields: fields ?? draft.fields,
  tags: draft.tags,
  hasTotp: draft.hasTotp,
  attachments: draft.attachments,
  dirty: dirty ?? draft.dirty,
  canUndo: canUndo ?? draft.canUndo,
  canRedo: canRedo ?? draft.canRedo,
  availableStandardFields: available ?? draft.availableStandardFields,
  removedFields: removed ?? draft.removedFields,
);

DraftFieldView draftField(
  String name,
  String value, {
  bool secret = false,
  bool fixed = true,
}) => DraftFieldView(
  name: name,
  value: value,
  isProtected: secret,
  fixedName: fixed,
);
