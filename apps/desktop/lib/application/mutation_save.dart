import 'package:flutter/services.dart';

import 'accepted_mutation_save.dart';

enum MutationSaveResult { saved, revoked, editUnconfirmed, saveUnconfirmed }

typedef MutationTransport = Future<Map<String, dynamic>?> Function(
  String method,
  Map<String, dynamic> arguments,
);

class _UnconfirmedMutation implements Exception {}

class _UnconfirmedSave implements Exception {}

/// One interaction owns the existing accepted-revision receipt. UI `staged`
/// is presentation only: it must never reconstruct or replace a save revision.
class MutationSaveCoordinator {
  MutationSaveCoordinator({this.onUnconfirmed});
  final void Function()? onUnconfirmed;
  final receipt = AcceptedMutationSaveCoordinator();
  bool _retryBlocked = false;
  bool get retryBlocked => _retryBlocked;
  void _block() {
    if (!_retryBlocked) {
      _retryBlocked = true;
      onUnconfirmed?.call();
    }
  }

  Future<MutationSaveResult> run({
    required bool staged,
    required String method,
    required Map<String, dynamic> arguments,
    required bool Function() isCurrent,
    required MutationTransport invoke,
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
        execute: () async {
          final result = await invoke(method, arguments);
          final revision = result?['revision'];
          if (result?['dirty'] != true ||
              revision is! int ||
              revision < 1 ||
              revision > 0x7fffffffffffffff) {
            throw _UnconfirmedMutation();
          }
          return revision;
        },
        onAccepted: (_) => onStaged(true),
        save: (revision) async {
          final saved = await invoke('save', {'expectedRevision': revision});
          if (saved?['dirty'] != false) throw _UnconfirmedSave();
        },
      );
      return saved ? MutationSaveResult.saved : MutationSaveResult.revoked;
    } on _UnconfirmedMutation {
      _block();
      return isCurrent()
          ? MutationSaveResult.editUnconfirmed
          : MutationSaveResult.revoked;
    } on _UnconfirmedSave {
      return isCurrent()
          ? MutationSaveResult.saveUnconfirmed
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
    } catch (_) {
      if (receipt.pendingRevision == null) _block();
      rethrow;
    }
  }
}
