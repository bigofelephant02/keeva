import 'package:flutter/services.dart';

import '../application/draft_submission.dart';
import '../platform/safe_write_access.dart';
import '../src/rust/api.dart' as frb;
import 'editing_state.dart';
import 'safe_save.dart';

class WorkspaceCommitReceipt {
  const WorkspaceCommitReceipt(this.revision, this.entryId);
  final int revision;
  final String entryId;
}

PlatformException _unconfirmed() => PlatformException(
  code: 'workspace_unconfirmed',
  message: '无法确认提交结果，请关闭后重新打开密码库核对',
);
void _current(bool Function() current) {
  if (!current())
    throw PlatformException(code: 'core_4', message: '密码库已锁定或切换，请重新解锁');
}

int requireEditorBaseRevision(
  BridgeUnlockState session,
  frb.BridgeSaveState state, {
  required int? observed,
  required String dirtyMessage,
  required String changedMessage,
}) {
  try {
    return frb.editorBaseRevision(
      state: state,
      epoch: BigInt.from(session.epoch),
      observed: observed == null ? null : BigInt.from(observed),
    ).toInt();
  } on frb.BridgeEditorBaseError catch (error) {
    throw switch (error) {
      frb.BridgeEditorBaseError.stale => PlatformException(code: 'core_4'),
      frb.BridgeEditorBaseError.dirty =>
        PlatformException(code: 'dirty', message: dirtyMessage),
      frb.BridgeEditorBaseError.revisionChanged =>
        PlatformException(code: 'core_10', message: changedMessage),
    };
  }
}

int _accepted(
  frb.BridgeSaveState state,
  BridgeUnlockState session,
  int expected,
) {
  if (state.epoch != BigInt.from(session.epoch) ||
      state.phase != frb.BridgeSavePhase.dirty ||
      state.revision != BigInt.from(expected) + BigInt.one ||
      state.revision > BigInt.from(0x7fffffffffffffff) ||
      state.savedRevision != BigInt.from(expected))
    throw _unconfirmed();
  return state.revision.toInt();
}

Future<WorkspaceCommitReceipt> commitEntryWorkspace(
  BridgeUnlockState session,
  int expectedRevision,
  DraftSubmission submission, {
  required SafeWriteAccess access,
  required bool Function() isCurrent,
  SafeWriteScope? retainedScope,
  void Function(WorkspaceCommitReceipt)? onCommitted,
}) async {
  Future<WorkspaceCommitReceipt> submit() async {
    final scope = retainedScope ?? await prepareSafeWriteScope(
      session,
      isCurrent: isCurrent,
      access: access,
    );
    final receipt = await _commitEntryWorkspace(
      session,
      expectedRevision,
      expectedId: submission.creating ? null : submission.id,
      submit: () => frb.commitWorkspaceDraft(
        request: scope.request,
        expectedRevision: BigInt.from(expectedRevision),
        draft: _workspacePayload(submission),
      ),
      scope: scope,
      isCurrent: isCurrent,
    );
    if (isCurrent()) onCommitted?.call(receipt);
    return receipt;
  }
  final receipt = retainedScope != null
      ? await submit()
      : await withWriteAccess(session, access, submit);
  _current(isCurrent);
  return receipt;
}

frb.BridgeDraftWorkspaceSubmission _workspacePayload(DraftSubmission submission) {
  final draft = submission.draft;
  return frb.BridgeDraftWorkspaceSubmission(
    id: submission.creating ? null : submission.id,
    group: draft.group,
    rootGroup: submission.rootGroup,
    tags: draft.tags,
    groupChanged: submission.groupChanged,
    tagsChanged: submission.tagsChanged,
    fields: [
      for (final field in submission.creating ? draft.fields : submission.changed)
        frb.BridgeDraftMutationField(
          name: field.name,
          originalName: field.isNew ? null : field.originalName,
          value: field.removed ? '' : field.value,
          protected: field.protected,
          originalProtected: field.originalProtected,
          remove: field.removed,
        ),
    ],
    attachmentTokens: submission.attachmentTokens,
    removedAttachments: submission.removedAttachments,
  );
}

Future<WorkspaceCommitReceipt> _commitEntryWorkspace(
  BridgeUnlockState session,
  int expectedRevision, {
  required String? expectedId,
  required Future<frb.BridgeEntryWorkspaceResult> Function() submit,
  required SafeWriteScope scope,
  required bool Function() isCurrent,
}) async {
  _current(isCurrent);
  scope.requireSession(session);
  try {
    final result = await submit();
    _current(isCurrent);
    final revision = _accepted(result.state, session, expectedRevision);
    if (result.entryId.isEmpty ||
        result.entryId.length > 128 ||
        (expectedId != null && result.entryId != expectedId))
      throw _unconfirmed();
    return WorkspaceCommitReceipt(revision, result.entryId);
  } on frb.BridgeSaveError catch (error) {
    throw saveError(error);
  } on UnimplementedError {
    rethrow;
  } on PlatformException {
    rethrow;
  } catch (_) {
    throw _unconfirmed();
  }
}

Future<int> addEntryAttachment(
  BridgeUnlockState session,
  int expectedRevision,
  String id,
  String attachmentToken, {
  required SafeWriteScope scope,
  required bool Function() isCurrent,
}) async {
  final receipt = await _commitEntryWorkspace(
    session,
    expectedRevision,
    expectedId: id,
    submit: () => frb.commitEntryWorkspace(
      request: scope.request,
      expectedRevision: BigInt.from(expectedRevision),
      workspace: frb.BridgeEntryWorkspace(
        id: id,
        fields: const [],
        removeAttachments: const [],
        attachmentTokens: [attachmentToken],
      ),
    ),
    scope: scope,
    isCurrent: isCurrent,
  );
  return receipt.revision;
}

