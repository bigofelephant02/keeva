import 'package:flutter/services.dart';

import '../src/rust/api.dart'
    show BridgeMutationRetryAction, BridgeSaveState, acceptedMutationRevision;
import 'accepted_mutation_save.dart';

enum MutationSaveResult { saved, revoked, editUnconfirmed }

class _UnconfirmedMutation implements Exception {}

/// One interaction owns the existing accepted-revision receipt. UI `staged`
/// is presentation only: it must never reconstruct or replace a save revision.
class MutationSaveCoordinator {
  MutationSaveCoordinator({this.onUnconfirmed});
  final void Function()? onUnconfirmed;
  final receipt = AcceptedMutationSaveCoordinator();
  bool get retryBlocked => receipt.retryBlocked;
  bool _notified = false;

  int _acceptedRevision(BridgeSaveState? result) {
    final revision = result == null
        ? null
        : acceptedMutationRevision(result: result);
    if (revision == null) throw _UnconfirmedMutation();
    return revision.toInt();
  }

  void recordAccepted(BridgeSaveState result, void Function(bool) onStaged) {
    receipt.recordAccepted(
      _acceptedRevision(result),
      onAccepted: (_) => onStaged(true),
    );
  }

  void _notifyBlocked() {
    if (retryBlocked && !_notified) {
      _notified = true;
      onUnconfirmed?.call();
    }
  }

  Future<MutationSaveResult> run({
    required bool staged,
    required bool Function() isCurrent,
    required Future<BridgeSaveState?> Function() submit,
    required Future<void> Function(int revision) save,
    required void Function(bool dirty) onStaged,
  }) async {
    if (!isCurrent()) return MutationSaveResult.revoked;
    if (receipt.nextAction(staged: staged) ==
        BridgeMutationRetryAction.requireConfirmation) {
      _notifyBlocked();
      return MutationSaveResult.editUnconfirmed;
    }
    try {
      final saved = await receipt.run(
        isCurrent: isCurrent,
        staged: staged,
        execute: () async => _acceptedRevision(await submit()),
        onAccepted: (_) => onStaged(true),
        save: save,
      );
      return saved ? MutationSaveResult.saved : MutationSaveResult.revoked;
    } on _UnconfirmedMutation {
      receipt.recordFailure('mutation_unconfirmed');
      _notifyBlocked();
      return isCurrent()
          ? MutationSaveResult.editUnconfirmed
          : MutationSaveResult.revoked;
    } on PlatformException catch (error) {
      receipt.recordFailure(error.code);
      _notifyBlocked();
      rethrow;
    } on UnimplementedError {
      rethrow;
    } catch (_) {
      receipt.recordFailure('unknown');
      _notifyBlocked();
      rethrow;
    }
  }
}
