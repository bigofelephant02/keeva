import 'package:flutter/services.dart';

import '../src/rust/api.dart' as core;

import 'draft_submission.dart';
import 'accepted_mutation_save.dart';

enum DraftSaveResult { saved, unchanged, revoked }

typedef DraftSaveFailureKind = core.BridgeMutationFailureKind;
DraftSaveFailureKind classifyDraftSaveFailure(
  PlatformException failure, {
  required bool accepted,
}) => core.classifyMutationFailure(accepted: accepted, code: failure.code);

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

/// Hands edited fields to Core and presents the accepted-revision lifecycle.
class DraftSaveCoordinator {
  const DraftSaveCoordinator();
  Future<DraftSaveResult> run({
    required DraftSubmission submission,
    required AcceptedMutationSaveCoordinator receipt,
    required bool Function() isCurrent,
    required Future<int?> Function(DraftSubmission) accept,
    required Future<void> Function(int) save,
    required void Function(int) onAccepted,
  }) async {
    if (!isCurrent()) return DraftSaveResult.revoked;
    var unchanged = false;
    final completed = await receipt.run(
      isCurrent: isCurrent,
      execute: () async {
        final revision = await accept(submission);
        unchanged = revision == null;
        return revision;
      },
      save: save,
      onAccepted: onAccepted,
    );
    if (!completed || !isCurrent()) return DraftSaveResult.revoked;
    return unchanged ? DraftSaveResult.unchanged : DraftSaveResult.saved;
  }
}
