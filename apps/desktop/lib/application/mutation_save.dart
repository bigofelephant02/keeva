import 'package:flutter/services.dart';

import '../src/rust/api.dart' show BridgeSavePhase, BridgeSaveState;
import 'accepted_mutation_save.dart';

enum MutationSaveResult { saved, revoked, editUnconfirmed }

class _UnconfirmedMutation implements Exception {}

/// One interaction owns the existing accepted-revision receipt. UI `staged`
/// is presentation only: it must never reconstruct or replace a save revision.
class MutationSaveCoordinator {
  MutationSaveCoordinator({this.onUnconfirmed});
  final void Function()? onUnconfirmed;
  final receipt = AcceptedMutationSaveCoordinator();
  bool _retryBlocked = false;
  bool get retryBlocked => _retryBlocked;

  int _acceptedRevision(BridgeSaveState? result) {
    if (result == null ||
        result.phase != BridgeSavePhase.dirty ||
        result.revision <= BigInt.zero ||
        result.revision > BigInt.from(0x7fffffffffffffff)) {
      throw _UnconfirmedMutation();
    }
    return result.revision.toInt();
  }

  void recordAccepted(BridgeSaveState result, void Function(bool) onStaged) {
    receipt.recordAccepted(_acceptedRevision(result), onAccepted: (_) => onStaged(true));
  }

  void _block() {
    if (!_retryBlocked) {
      _retryBlocked = true;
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
    if (_retryBlocked || (staged && receipt.pendingRevision == null)) {
      _block();
      return MutationSaveResult.editUnconfirmed;
    }
    try {
      final saved = await receipt.run(
        isCurrent: isCurrent,
        execute: () async => _acceptedRevision(await submit()),
        onAccepted: (_) => onStaged(true),
        save: save,
      );
      return saved ? MutationSaveResult.saved : MutationSaveResult.revoked;
    } on _UnconfirmedMutation {
      _block();
      return isCurrent()
          ? MutationSaveResult.editUnconfirmed
          : MutationSaveResult.revoked;
    } on PlatformException catch (error) {
      if (receipt.pendingRevision == null &&
          [
            'core_14',
            'core_15',
            'core_255',
            'mutation_unconfirmed',
            'bridge_unavailable',
          ].contains(error.code)) {
        _block();
      }
      rethrow;
    } on UnimplementedError {
      rethrow;
    } catch (_) {
      if (receipt.pendingRevision == null) _block();
      rethrow;
    }
  }
}
