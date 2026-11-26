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

Future<WorkspaceCommitReceipt?> commitEntryWorkspace(
  BridgeUnlockState session,
  int expectedRevision,
  DraftSubmission submission, {
  required SafeWriteAccess Function() access,
  required bool Function() isCurrent,
  EditingAuthorizationAccess? editingGrant,
  SafeWriteScope? retainedScope,
  void Function(WorkspaceCommitReceipt)? onCommitted,
}) async {
  final grant = WorkspaceGrantPort(editingGrant, session);
  Object? scopeFailure;
  SafeWriteAccess? writer;
  final frb.BridgeDraftCommitResult result;
  try {
    result = await frb.runDraftWorkspaceCommit(
      session: frb.BridgeEditingSessionIdentity(
        host: BigInt.from(session.host),
        session: BigInt.from(session.handle),
        epoch: BigInt.from(session.epoch),
      ),
      revision: BigInt.from(expectedRevision),
      draft: _workspacePayload(submission),
      retained: retainedScope?.request,
      selection: editingGrant == null ? null : session.selection,
      selectGrant: grant.select,
      adoptGrant: grant.adopt,
      closeGrant: grant.close,
      current: isCurrent,
      open: () async {
        if (!isCurrent())
          return const frb.BridgeSaveScopeReply(failure: 'core_4');
        try {
          return frb.BridgeSaveScopeReply(
            request: (await (writer ??= access()).scope(session)).request,
          );
        } catch (error) {
          scopeFailure = error;
          return frb.BridgeSaveScopeReply(
            failure: error is PlatformException
                ? error.code
                : 'save_scope_unavailable',
          );
        }
      },
      close: () async {
        try {
          await writer?.close(session);
          return true;
        } catch (_) {
          return false;
        }
      },
    );
  } catch (_) {
    _current(isCurrent);
    throw PlatformException(
      code: 'workspace_unconfirmed',
      message: '无法确认编辑结果，请重新打开密码库核对。',
    );
  }
  _current(isCurrent);
  final accepted = result.receipt;
  final receipt = accepted == null
      ? null
      : WorkspaceCommitReceipt(
          accepted.state.revision.toInt(),
          accepted.entryId,
        );
  if (receipt != null) {
    onCommitted?.call(receipt);
  }
  if (result.failure == 'save_grant_unconfirmed') {
    throw PlatformException(
      code: 'save_grant_unconfirmed',
      message: '无法确认编辑授权已撤销，请重新打开密码库核对。',
    );
  }
  if (receipt != null) return receipt;
  if (result.unchanged) return null;
  if (result.grantError case final issue?) {
    if (issue == frb.BridgeWorkspaceGrantError.unavailable &&
        grant.unavailable != null) {
      throw grant.unavailable!;
    }
    throw workspaceGrantException(issue, '密码库状态已改变，请重新打开后重试。');
  }
  if (result.saveError case final issue?) throw saveError(issue);
  if (scopeFailure case final issue?) throw issue;
  throw PlatformException(
    code: result.failure ?? 'workspace_unconfirmed',
    message: switch (result.failure) {
      'attachment_unavailable' => '附件暂存授权已失效，请移除后重新添加附件。',
      'draft_fields_limit' => '字段数量过多，请减少后重试。',
      'draft_attachment_limit' => '本次编辑添加的附件过多，请减少后重试。',
      'draft_attachment_name_conflict' => '已有同名附件。请移除旧附件后替换，或为新附件换名后重新添加。',
      'draft_field_too_long' => '内容过长，请缩短后重试',
      'draft_title_required' => '请输入标题',
      'draft_field_exists' => '此字段名称已存在，请使用其他名称。',
      _ => '无法确认编辑结果，请重新打开密码库核对。',
    },
  );
}

frb.BridgeDraftWorkspaceSubmission _workspacePayload(
  DraftSubmission submission,
) {
  final draft = submission.draft;
  return frb.BridgeDraftWorkspaceSubmission(
    id: submission.id,
    group: draft.group,
    tags: draft.tags,
    fields: [
      for (final field in draft.fields)
        frb.BridgeDraftMutationField(
          name: field.name,
          originalName: field.isNew ? null : field.originalName,
          value: field.removed ? '' : field.value,
          protected: field.protected,
          remove: field.removed,
        ),
    ],
    attachmentTokens: submission.attachmentTokens,
    removedAttachments: submission.removedAttachments,
  );
}
