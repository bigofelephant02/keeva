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
  bool retainAccess = false,
  void Function(WorkspaceCommitReceipt)? onCommitted,
}) async {
  Future<WorkspaceCommitReceipt> submit() async {
    final receipt = await _commitEntryWorkspace(
      session, expectedRevision, submission, access: access, isCurrent: isCurrent,
    );
    if (isCurrent()) onCommitted?.call(receipt);
    return receipt;
  }
  final receipt = retainAccess
      ? await submit()
      : await withWriteAccess(session, access, submit);
  _current(isCurrent);
  return receipt;
}

Future<WorkspaceCommitReceipt> _commitEntryWorkspace(
  BridgeUnlockState session,
  int expectedRevision,
  DraftSubmission submission, {
  required SafeWriteAccess access,
  required bool Function() isCurrent,
}) async {
  _current(isCurrent);
  final scope = await prepareSafeWriteScope(
    session,
    isCurrent: isCurrent,
    access: access,
  );
  final source = submission.creating
      ? submission.draft.fields.where((field) => !field.removed)
      : submission.changed;
  final workspace = frb.BridgeEntryWorkspace(
    id: submission.creating ? null : submission.id,
    group: submission.creating
        ? submission.draft.group
        : submission.groupChanged
        ? submission.draft.group ?? submission.rootGroup
        : null,
    tags: submission.creating || submission.tagsChanged
        ? submission.draft.tags
        : null,
    fields: [
      for (final field in source) ...[
        if (!submission.creating && !field.isNew && field.name != field.originalName)
          frb.BridgeEntryFieldInput(name: field.originalName, value: '', protected: null, remove: true),
        if (!field.removed || field.name == field.originalName)
        frb.BridgeEntryFieldInput(
          name: field.name,
          value: field.removed ? '' : field.value,
          protected: field.removed
              ? null
              : field.name == 'otp'
              ? true
              : submission.creating
              ? (field.protected ? true : null)
              : field.isNew || field.name != field.originalName || field.protected != field.originalProtected
              ? field.protected
              : null,
          remove: field.removed,
        ),
      ],
    ],
    removeAttachments: submission.removedAttachments,
    attachmentTokens: submission.attachmentTokens,
  );
  _current(isCurrent);
  try {
    final result = await frb.commitEntryWorkspace(
      request: scope.request,
      expectedRevision: BigInt.from(expectedRevision),
      workspace: workspace,
    );
    _current(isCurrent);
    final revision = _accepted(result.state, session, expectedRevision);
    if (result.entryId.isEmpty ||
        result.entryId.length > 128 ||
        (!submission.creating && result.entryId != submission.id))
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
  required SafeWriteAccess access,
  required bool Function() isCurrent,
}) async {
  _current(isCurrent);
  final scope = await prepareSafeWriteScope(
    session,
    isCurrent: isCurrent,
    access: access,
  );
  try {
    final state = await frb.addEntryAttachment(
      request: scope.request,
      expectedRevision: BigInt.from(expectedRevision),
      id: id,
      attachmentToken: attachmentToken,
    );
    _current(isCurrent);
    return _accepted(state, session, expectedRevision);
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

Future<void> discardWorkspaceAttachmentTokens(
  BridgeUnlockState session,
  List<String> tokens, {
  required SafeWriteAccess access,
  required bool Function() isCurrent,
}) async {
  _current(isCurrent);
  if (tokens.isEmpty) return;
  final scope = await prepareSafeWriteScope(
    session,
    isCurrent: isCurrent,
    access: access,
  );
  try {
    await frb.discardStagedAttachments(request: scope.request, tokens: tokens);
    _current(isCurrent);
  } on frb.BridgeSaveError catch (error) {
    throw saveError(error);
  }
}
