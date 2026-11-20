import 'package:flutter/services.dart';

import '../application/draft_submission.dart';
import '../platform/safe_write_access.dart';
import '../src/rust/api.dart' as frb;
import 'editing_state.dart';
import '../platform/editing_authorization_access.dart';
import 'editing_authorization.dart' show WorkspaceGrantPort;
import 'session_write_state.dart' show workspaceGrantException;
import 'safe_save.dart';

class WorkspaceCommitReceipt {
  const WorkspaceCommitReceipt(this.revision, this.entryId);
  final int revision;
  final String entryId;
}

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

Future<WorkspaceCommitReceipt> commitEntryWorkspace(
  BridgeUnlockState session,
  int expectedRevision,
  DraftSubmission submission, {
  required SafeWriteAccess access,
  required bool Function() isCurrent,
  EditingAuthorizationAccess? editingGrant,
  SafeWriteScope? retainedScope,
  void Function(WorkspaceCommitReceipt)? onCommitted,
}) async {
  final grant = WorkspaceGrantPort(editingGrant, session);
  Object? scopeFailure;
  final result = await frb.runDraftWorkspaceCommit(
    session: frb.BridgeEditingSessionIdentity(host: BigInt.from(session.host),
        session: BigInt.from(session.handle), epoch: BigInt.from(session.epoch)),
    revision: BigInt.from(expectedRevision), draft: _workspacePayload(submission),
    retained: retainedScope?.request,
    selection: editingGrant == null ? null : session.selection,
    selectGrant: grant.select, adoptGrant: grant.adopt, closeGrant: grant.close,
    current: isCurrent,
    open: () async {
      try {
        return frb.BridgeSaveScopeReply(request: (await access.scope(session)).request);
      } catch (error) {
        scopeFailure = error;
        return frb.BridgeSaveScopeReply(failure: error is PlatformException
            ? error.code : 'save_scope_unavailable');
      }
    },
    close: () async {
      try {
        await access.close(session);
        return true;
      } catch (_) {
        return false;
      }
    },
  );
  _current(isCurrent);
  if (result.receipt case final accepted?) {
    final receipt = WorkspaceCommitReceipt(accepted.state.revision.toInt(), accepted.entryId);
    // Rust keeps an accepted revision when closing its borrowed scope fails.
    onCommitted?.call(receipt);
    return receipt;
  }
  if (result.grantError case final issue?) {
    if (issue == frb.BridgeWorkspaceGrantError.unavailable && grant.unavailable != null) {
      throw grant.unavailable!;
    }
    throw workspaceGrantException(issue, '密码库状态已改变，请重新打开后重试。');
  }
  if (result.saveError case final issue?) throw saveError(issue);
  if (scopeFailure case final issue?) throw issue;
  throw PlatformException(
    code: result.failure ?? 'workspace_unconfirmed',
    message: result.failure == 'attachment_unavailable'
        ? '附件暂存授权已失效，请移除后重新添加附件。'
        : '无法确认编辑结果，请重新打开密码库核对。',
  );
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
