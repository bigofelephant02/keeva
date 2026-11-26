import 'package:flutter/services.dart';

import '../history_dialog.dart';
import '../src/rust/api.dart'
    show BridgeMutationFailureKind, classifyMutationFailure;
import 'accepted_mutation_save.dart';

/// Keeps the exact history target and accepted revision through save retries.
class HistoryMutation {
  final receipt = AcceptedMutationSaveCoordinator();
  bool get staged => receipt.pendingRevision != null;

  Future<HistoryRestoreSaveResult> apply({
    required HistoryMutationInputs inputs,
    required bool deleting,
    required bool Function() isCurrent,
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
    HistoryRestoreSaveResult unconfirmed() {
      onUnconfirmed?.call();
      return failed('无法确认历史修改结果，请关闭后重新打开密码库核对', true);
    }

    if (!isCurrent()) return failed();
    try {
      final saved = await receipt.runHistory(
        inputs,
        isCurrent: isCurrent,
        save: save,
        onAccepted: onAccepted,
      );
      if (!isCurrent()) return failed();
      if (saved) {
        return const HistoryRestoreSaveResult(saved: true, staged: true);
      }
      if (receipt.retryBlocked) return unconfirmed();
      return failed(staged ? '修改已保留，尚未写入密码库，请重试保存' : '尚未确认修改，请重试');
    } on UnimplementedError {
      rethrow;
    } on PlatformException catch (error) {
      if (!isCurrent()) return failed();
      if (receipt.retryBlocked) return unconfirmed();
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
