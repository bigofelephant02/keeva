import 'package:flutter/services.dart';

import '../history_dialog.dart';
import '../src/rust/api.dart' show BridgeMutationFailureKind, classifyMutationFailure;
import 'accepted_mutation_save.dart';

/// Keeps the exact history target and accepted revision through save retries.
class HistoryMutation {
  final receipt = AcceptedMutationSaveCoordinator();
  (bool, int, int)? _target;
  bool get staged => receipt.pendingRevision != null;

  Future<HistoryRestoreSaveResult> apply({
    required int index,
    required int revision,
    required bool deleting,
    required bool Function() isCurrent,
    required Future<String?> Function(bool staged) prepare,
    required Future<int> Function(void Function(int) recordAccepted) execute,
    required Future<void> Function(int) save,
    required void Function() onAccepted,
    required void Function() onConflict,
    void Function()? onUnconfirmed,
  }) async {
    HistoryRestoreSaveResult failed([
      String? error,
      bool retryBlocked = false,
    ]) => HistoryRestoreSaveResult(
      saved: false,
      staged: staged,
      error: error,
      retryBlocked: retryBlocked,
    );

    if (!isCurrent()) return failed();
    final target = (deleting, index, revision);
    if (staged && _target != target) return failed('上次历史修改尚未完成，请重试保存');
    void accepted(int _) {
      _target = target;
      onAccepted();
    }

    try {
      final issue = await prepare(staged);
      if (!isCurrent() || issue != null) return failed(issue);
      final saved = await receipt.run(
        isCurrent: isCurrent,
        execute: () => execute((revision) {
          if (isCurrent())
            receipt.recordAccepted(revision, onAccepted: accepted);
        }),
        save: save,
        onAccepted: accepted,
      );
      if (!isCurrent()) return failed();
      if (saved) {
        return const HistoryRestoreSaveResult(saved: true, staged: true);
      }
      return failed(staged ? '修改已保留，尚未写入密码库，请重试保存' : '尚未确认修改，请重试');
    } on UnimplementedError {
      rethrow;
    } on PlatformException catch (error) {
      if (!isCurrent()) return failed();
      receipt.recordFailure(error.code);
      if (receipt.retryBlocked) {
        onUnconfirmed?.call();
        return failed('无法确认历史修改结果，请关闭后重新打开密码库核对', true);
      }
      if (classifyMutationFailure(accepted: staged, code: error.code) ==
          BridgeMutationFailureKind.sourceConflict) {
        onConflict();
      }
      return failed(
        historyErrorMessage(error, staged: staged, deleting: deleting),
      );
    } catch (error) {
      return failed(
        historyErrorMessage(error, staged: staged, deleting: deleting),
      );
    }
  }
}
