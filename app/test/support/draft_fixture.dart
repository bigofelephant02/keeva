import 'dart:typed_data';

import 'package:keelune/src/rust/api/session.dart';
import 'package:keelune/src/rust/api/workspace.dart';
import 'package:keelune/src/rust/api/workspace_draft.dart';
import 'package:keelune/src/rust/api/workspace_save.dart';

import 'reader_media_fixture.dart';

EffectView attachmentEffect(
  EffectKind kind,
  int token, {
  String reference = '',
}) => EffectView(
  kind: kind,
  reference: reference,
  token: BigInt.from(token),
  atMs: BigInt.zero,
  owner: '',
  account: '',
  bytes: Uint8List(0),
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
  final attachmentReceipts = <OutcomeView>[];
  DraftAttachmentReplyView Function()? attachmentRequest;
  DraftAttachmentReplyView Function(bool)? attachmentDecision;
  DraftAttachmentReplyView Function(OutcomeView)? attachmentReceipt;
  List<DraftAttachmentView> initialAttachments = const [];
  Future<DraftSaveReplyView> Function(String revision)? saveReply;
  bool rejectNext = false;
  DraftView? current;

  void resetDraft() {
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
    workspaceQueries.clear();
    browseReply = null;
    initialWorkspaceScope = const BrowseScopeView(kind: ScopeKindView.all);
  }

  @override
  DraftAttachmentReplyView crateApiWorkspaceDraftWorkspacePickDraftAttachment({
    required String session,
    required String revision,
    required BigInt operation,
  }) {
    attachmentPicks.add((revision, operation));
    return attachmentRequest!();
  }

  @override
  DraftAttachmentReplyView
  crateApiWorkspaceDraftWorkspaceDecideDraftAttachment({
    required BigInt token,
    required bool replace,
  }) {
    attachmentDecisions.add((token, replace));
    return attachmentDecision!(replace);
  }

  @override
  Future<DraftAttachmentReplyView>
  crateApiWorkspaceDraftWorkspaceReportDraftAttachment({
    required OutcomeView outcome,
  }) async {
    attachmentReceipts.add(outcome);
    return attachmentReceipt!(outcome);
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
    );
  }

  @override
  Future<DraftSaveReplyView> crateApiWorkspaceSaveWorkspaceSaveDraft({
    required String session,
    required String revision,
  }) async {
    saved.add(revision);
    return await saveReply!(revision);
  }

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
        draftField('UserName', 'lin@atlas.example'),
        draftField('Password', 'fixture-draft-placeholder', secret: true),
        draftField('URL', 'https://atlas.example'),
        draftField('Notes', '合成备注'),
        draftField('项目别名', '合成标签', fixed: false),
      ],
      tags: const ['团队'],
      hasTotp: false,
      attachments: initialAttachments,
      dirty: false,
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
    return current = DraftView(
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
    );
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
