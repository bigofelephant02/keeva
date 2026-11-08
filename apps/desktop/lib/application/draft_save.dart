import 'package:flutter/services.dart';

import 'draft_submission.dart';
import 'accepted_mutation_save.dart';

enum DraftSaveResult { saved, revoked, invalidTotp }

enum DraftSaveFailureKind {
  submissionUnconfirmed,
  sourceConflict,
  recoveryRequired,
  acceptedSaveUnconfirmed,
  acceptedSaveFailed,
  submissionFailed,
}

DraftSaveFailureKind classifyDraftSaveFailure(
  PlatformException failure, {
  required bool accepted,
}) => switch ((accepted, failure.code)) {
  (false, 'workspace_unconfirmed' || 'core_14' || 'core_15') =>
    DraftSaveFailureKind.submissionUnconfirmed,
  (true, 'core_10') => DraftSaveFailureKind.sourceConflict,
  (true, 'core_14') => DraftSaveFailureKind.recoveryRequired,
  (true, 'core_15' || 'save_unconfirmed') => DraftSaveFailureKind.acceptedSaveUnconfirmed,
  (true, _) => DraftSaveFailureKind.acceptedSaveFailed,
  _ => DraftSaveFailureKind.submissionFailed,
};

String draftSaveFailureMessage(
  DraftSaveFailureKind kind,
  PlatformException failure,
) => switch (kind) {
  DraftSaveFailureKind.submissionUnconfirmed => '无法确认提交结果，请关闭后重新打开密码库核对',
  DraftSaveFailureKind.sourceConflict => '密码库文件已改变，未覆盖原文件。请锁定并重新打开密码库核对。',
  DraftSaveFailureKind.recoveryRequired => '修改已保留。请锁定并重新打开密码库，完成上次保存的恢复。',
  DraftSaveFailureKind.acceptedSaveUnconfirmed => '修改已保留，但无法确认是否完成保存，请重试保存',
  DraftSaveFailureKind.acceptedSaveFailed =>
    '修改已保留，但尚未写入密码库。${failure.message ?? '请重试保存'}',
  DraftSaveFailureKind.submissionFailed => failure.message ?? '无法保留修改，请重试',
};

/// Presentation submission checks plus the same accepted-revision lifecycle
/// used by other mutations. This class never constructs a business command.
class DraftSaveCoordinator {
  const DraftSaveCoordinator();
  Future<DraftSaveResult> run({
    required DraftSubmission submission,
    required AcceptedMutationSaveCoordinator receipt,
    required bool Function() isCurrent,
    required Future<bool> Function(String) validateTotp,
    required Future<int> Function(DraftSubmission) accept,
    required Future<void> Function(int) save,
    required void Function(int) onAccepted,
  }) async {
    if (!isCurrent()) return DraftSaveResult.revoked;
    if (receipt.pendingRevision == null) {
      final otp = submission.draft.fields
          .where((field) => field.name == 'otp' && !field.removed)
          .firstOrNull;
      if (otp != null && otp.value.trim().isNotEmpty) {
        final valid = await validateTotp(otp.value.trim());
        if (!isCurrent()) return DraftSaveResult.revoked;
        if (!valid) return DraftSaveResult.invalidTotp;
      }
    }
    final saved = await receipt.run(
      isCurrent: isCurrent,
      execute: () => accept(submission),
      save: save,
      onAccepted: onAccepted,
    );
    return saved && isCurrent()
        ? DraftSaveResult.saved
        : DraftSaveResult.revoked;
  }
}
