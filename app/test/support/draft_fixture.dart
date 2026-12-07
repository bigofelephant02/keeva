import 'dart:async';

import 'package:keelune/src/rust/api/access.dart';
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
  final totpRequests =
      <
        ({
          TotpSetupSourceView source,
          String session,
          String revision,
          int? displayId,
        })
      >[];
  final totpManualRequests =
      <({String session, String revision, String input})>[];
  final totpConfirmations =
      <
        ({String session, String revision, BigInt operation, BigInt candidate})
      >[];
  final totpRefreshes =
      <({String session, String revision, BigInt candidate})>[];
  final totpCancellations = <String>[];
  final totpOrder = <String>[];
  final totpDrops = <({String handle, DropContextView? context})>[];
  final totpReceipts = <OutcomeInput>[];
  ReplyView Function(TotpSetupSourceView)? totpRequest;
  TotpPreviewView Function()? totpManualPreview;
  TotpPreviewView Function(BigInt)? totpRefresh;
  DraftView Function(BigInt)? totpConfirmation;
  FutureOr<ReplyView> Function(OutcomeInput)? totpReceipt;
  ReplyView Function(DropContextView?)? totpDrop;

  ReplyView _beginTotp(
    TotpSetupSourceView source,
    String session,
    String revision, {
    int? displayId,
  }) {
    totpOrder.add('begin/${source.name}');
    totpRequests.add((
      source: source,
      session: session,
      revision: revision,
      displayId: displayId,
    ));
    return totpRequest?.call(source) ??
        const ReplyView(changed: false, effects: [], events: []);
  }

  @override
  ReplyView crateApiWorkspaceDraftWorkspaceBeginDraftTotpPickImage({
    required String session,
    required String revision,
  }) => _beginTotp(TotpSetupSourceView.pickImage, session, revision);

  @override
  ReplyView crateApiWorkspaceDraftWorkspaceBeginDraftTotpClipboardImage({
    required String session,
    required String revision,
  }) => _beginTotp(TotpSetupSourceView.clipboardImage, session, revision);

  @override
  ReplyView crateApiWorkspaceDraftWorkspaceBeginDraftTotpScreenCapture({
    required String session,
    required String revision,
    int? displayId,
  }) => _beginTotp(
    TotpSetupSourceView.screenCapture,
    session,
    revision,
    displayId: displayId,
  );

  @override
  ReplyView crateApiWorkspaceDraftWorkspaceBeginDraftTotpPhotoImage({
    required String session,
    required String revision,
  }) => _beginTotp(TotpSetupSourceView.photoImage, session, revision);

  @override
  ReplyView crateApiWorkspaceDraftWorkspaceBeginDraftTotpCameraImage({
    required String session,
    required String revision,
  }) => _beginTotp(TotpSetupSourceView.cameraImage, session, revision);

  @override
  TotpPreviewView crateApiWorkspaceDraftWorkspacePreviewDraftTotpManual({
    required String session,
    required String revision,
    required String input,
  }) {
    totpManualRequests.add((
      session: session,
      revision: revision,
      input: input,
    ));
    return totpManualPreview?.call() ?? totpPreview();
  }

  @override
  TotpPreviewView crateApiWorkspaceDraftWorkspaceRefreshDraftTotpPreview({
    required String session,
    required String revision,
    required BigInt candidate,
  }) {
    totpRefreshes.add((
      session: session,
      revision: revision,
      candidate: candidate,
    ));
    return totpRefresh?.call(candidate) ?? totpPreview(candidate: candidate);
  }

  @override
  DraftView crateApiWorkspaceDraftWorkspaceConfirmDraftTotpCandidate({
    required String session,
    required String revision,
    required BigInt operation,
    required BigInt candidate,
  }) {
    totpConfirmations.add((
      session: session,
      revision: revision,
      operation: operation,
      candidate: candidate,
    ));
    return current =
        totpConfirmation?.call(candidate) ??
        draftProjection(
          current!,
          revision: 'fixture-totp-$operation',
          hasTotp: true,
          dirty: true,
        );
  }

  @override
  ReplyView crateApiWorkspaceDraftWorkspaceCancelDraftTotpSetup({
    required String session,
  }) {
    totpOrder.add('cancel/$session');
    totpCancellations.add(session);
    return const ReplyView(changed: false, effects: [], events: []);
  }

  @override
  ReplyView crateApiAccessFileDropped({
    required String handle,
    DropContextView? context,
  }) {
    totpOrder.add('drop/$handle');
    totpDrops.add((handle: handle, context: context));
    final reply = totpDrop;
    if (reply != null) return reply(context);
    return super.crateApiAccessFileDropped(handle: handle, context: context);
  }

  void resetDraft() {
    resetMenu();
    resetWebTotp();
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
    totpRequests.clear();
    totpManualRequests.clear();
    totpConfirmations.clear();
    totpRefreshes.clear();
    totpCancellations.clear();
    totpOrder.clear();
    totpDrops.clear();
    totpReceipts.clear();
    totpRequest = null;
    totpManualPreview = null;
    totpRefresh = null;
    totpConfirmation = null;
    totpReceipt = null;
    totpDrop = null;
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
    final totp = totpReceipt;
    if (totp != null) {
      totpReceipts.add(outcome);
      return await totp(outcome);
    }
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
  bool? hasTotp,
  String? revision,
}) => DraftView(
  draftId: draft.draftId,
  revision: revision ?? draft.revision,
  entryId: draft.entryId,
  groupId: draft.groupId,
  template: draft.template,
  fields: fields ?? draft.fields,
  tags: draft.tags,
  hasTotp: hasTotp ?? draft.hasTotp,
  attachments: draft.attachments,
  dirty: dirty ?? draft.dirty,
  canUndo: canUndo ?? draft.canUndo,
  canRedo: canRedo ?? draft.canRedo,
  availableStandardFields: available ?? draft.availableStandardFields,
  removedFields: removed ?? draft.removedFields,
);

TotpPreviewView totpPreview({
  BigInt? candidate,
  TotpSetupSourceView source = TotpSetupSourceView.manual,
  String? issuer = 'Synthetic issuer',
  String account = 'synthetic-account@example.invalid',
  String code = '123456',
  int? validUntilMs,
  bool replacesExisting = false,
}) => TotpPreviewView(
  candidate: candidate ?? BigInt.parse('18446744073709551614'),
  source: source,
  issuer: issuer,
  account: account,
  digits: 6,
  period: 30,
  code: code,
  validUntilMs: validUntilMs ?? DateTime.now().millisecondsSinceEpoch + 60000,
  replacesExisting: replacesExisting,
);

ReplyView totpReply(TotpSetupStatusView status) => ReplyView(
  changed: false,
  effects: const [],
  events: [EventView.totpSetup(status: status)],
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
