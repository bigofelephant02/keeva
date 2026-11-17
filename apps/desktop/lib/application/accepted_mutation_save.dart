import 'package:flutter/services.dart';

import '../src/rust/api.dart';

/// A UI reference to the Rust receipt; retries never reconstruct business state.
class AcceptedMutationSaveCoordinator {
  final _core = BridgeMutationCoordinator();
  int? get pendingRevision => _core.pendingRevision()?.toInt();
  bool get retryBlocked => _core.retryBlocked();
  BridgeMutationRetryAction nextAction({bool staged = false}) =>
      _core.nextAction(staged: staged);
  void recordFailure(String code) => _core.recordFailure(code: code);
  void recordAccepted(int revision, {void Function(int)? onAccepted}) {
    if (_core.recordAccepted(revision: BigInt.from(revision)))
      onAccepted?.call(revision);
  }

  Future<BridgeConfirmedMutationOutcome> retryConfirmed({
    required Future<BridgeConfirmedMutationAttempt> Function() attempt,
    required Future<bool> Function(BridgeMutationRetryNotice) confirmRetry,
    BridgeSaveFailureContext context = BridgeSaveFailureContext.mutation,
    required bool Function() isCurrent,
  }) async {
    (Object, StackTrace)? failure;
    final result = await _core.retryConfirmed(
      context: context,
      attempt: attempt,
      confirmRetry: (notice) async {
        if (!isCurrent()) return false;
        try {
          return await confirmRetry(notice);
        } catch (issue, trace) {
          failure = (issue, trace);
          return false;
        }
      },
      isCurrent: isCurrent,
    );
    if (isCurrent() && failure != null) {
      final (issue, trace) = failure!;
      Error.throwWithStackTrace(issue, trace);
    }
    return result;
  }

  Future<bool> run({
    required bool Function() isCurrent,
    required Future<int> Function() execute,
    required Future<void> Function(int) save,
    void Function(int)? onAccepted,
    bool staged = false,
  }) async {
    Object? failure;
    StackTrace? trace;
    final result = await _core.run(
      staged: staged,
      execute: () async {
        try {
          return BridgeMutationExecution(
            revision: BigInt.from(await execute()),
          );
        } catch (error, stack) {
          failure = error;
          trace = stack;
          return BridgeMutationExecution(
            failure: error is PlatformException
                ? error.code
                : error is UnimplementedError
                    ? 'unavailable'
                    : 'unknown',
          );
        }
      },
      save: (revision) async {
        try {
          await save(revision.toInt());
          return true;
        } catch (error, stack) {
          failure = error;
          trace = stack;
          return false;
        }
      },
      accepted: (revision) => onAccepted?.call(revision.toInt()),
      isCurrent: isCurrent,
    );
    if (failure != null) Error.throwWithStackTrace(failure!, trace!);
    return result;
  }
}
