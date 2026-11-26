import 'package:flutter/services.dart';

import '../platform/safe_write_access.dart';
import '../src/rust/api.dart';
import '../bridge/editing_authorization.dart' show WorkspaceGrantPort;
import '../bridge/history.dart' show historyReadError;

typedef HistoryMutationInputs = ({
  BridgeHistoryMutationTarget target,
  String? selection,
  WorkspaceGrantPort grant,
  Future<SafeWriteScope> Function() open,
  Future<BridgeSafeSavePolicy> Function() policy,
  Future<void> Function() close,
  void Function(BridgeSessionWriteState) observe,
});

/// A UI reference to the Rust receipt; retries never reconstruct business state.
class AcceptedMutationSaveCoordinator {
  final _core = BridgeMutationCoordinator();
  int? get pendingRevision => _core.pendingRevision()?.toInt();
  bool get retryBlocked => _core.retryBlocked();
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
    required Future<int?> Function() execute,
    required Future<void> Function(int) save,
    void Function(int)? onAccepted,
    bool staged = false,
  }) async {
    Object? failure;
    StackTrace? trace;
    Future<BridgeMutationExecution> submit() async {
      try {
        final revision = await execute();
        return BridgeMutationExecution(
          unchanged: revision == null,
          revision: revision == null ? null : BigInt.from(revision),
        );
      } catch (error, stack) {
        failure = error;
        trace = stack;
        return BridgeMutationExecution(
          unchanged: false,
          failure: error is PlatformException
              ? error.code
              : error is UnimplementedError
              ? 'unavailable'
              : 'unknown',
        );
      }
    }

    Future<String?> persist(BigInt revision) async {
      try {
        await save(revision.toInt());
        return null;
      } catch (error, stack) {
        failure = error;
        trace = stack;
        return error is PlatformException ? error.code : 'unknown';
      }
    }

    void notify(BigInt revision) => onAccepted?.call(revision.toInt());
    final result = await _core.run(
      staged: staged,
      execute: submit,
      save: persist,
      accepted: notify,
      isCurrent: isCurrent,
    );
    if (!isCurrent()) return false;
    if (failure != null) Error.throwWithStackTrace(failure!, trace!);
    return result;
  }

  Future<bool> runHistory(
    HistoryMutationInputs history, {
    required bool Function() isCurrent,
    required Future<void> Function(int) save,
    required void Function() onAccepted,
  }) async {
    (Object, StackTrace)? effectFailure;
    UnimplementedError? unavailable;
    try {
      final outcome = await _core.runHistory(
        target: history.target,
        selection: history.selection,
        selectGrant: history.grant.select,
        adoptGrant: history.grant.adopt,
        closeGrant: history.grant.close,
        open: () async {
          if (!isCurrent())
            return const BridgeSaveScopeReply(failure: 'core_4');
          try {
            return BridgeSaveScopeReply(
              request: (await history.open()).request,
            );
          } on UnimplementedError catch (error) {
            unavailable = error;
            return const BridgeSaveScopeReply(failure: 'unavailable');
          } on PlatformException catch (error) {
            return BridgeSaveScopeReply(failure: error.code);
          } catch (_) {
            return const BridgeSaveScopeReply(
              failure: 'save_scope_unavailable',
            );
          }
        },
        policy: () async {
          try {
            return await history.policy();
          } on UnimplementedError catch (error) {
            unavailable = error;
            return null;
          } catch (_) {
            return null;
          }
        },
        close: () async {
          try {
            await history.close();
            return true;
          } catch (_) {
            return false;
          }
        },
        accepted: (_) {
          if (!isCurrent()) return;
          try {
            onAccepted();
          } catch (error, trace) {
            effectFailure ??= (error, trace);
          }
        },
        save: (revision) async {
          try {
            await save(revision.toInt());
            return null;
          } catch (error, trace) {
            effectFailure ??= (error, trace);
            return error is PlatformException ? error.code : 'unknown';
          }
        },
        observe: (state) {
          if (!isCurrent()) return false;
          try {
            history.observe(state);
            return true;
          } catch (error, trace) {
            effectFailure ??= (error, trace);
            return false;
          }
        },
        isCurrent: isCurrent,
      );
      if (!isCurrent()) return false;
      if (outcome.failure case final code?) {
        if (unavailable != null &&
            (code == 'unavailable' || code == 'preferences')) {
          throw unavailable!;
        }
        if (effectFailure case (final PlatformException error, final trace)
            when error.code == code) {
          Error.throwWithStackTrace(error, trace);
        }
        throw PlatformException(code: code);
      }
      if (outcome.result != BridgeHistoryRunResult.saved) {
        if (effectFailure case (final error, final trace)) {
          Error.throwWithStackTrace(error, trace);
        }
      }
      return switch (outcome.result) {
        BridgeHistoryRunResult.saved => true,
        BridgeHistoryRunResult.incomplete => false,
        BridgeHistoryRunResult.needsAuthorization => throw PlatformException(
          code: 'history_authorization',
        ),
        BridgeHistoryRunResult.acceptedNeedsAuthorization =>
          throw PlatformException(code: 'history_save_authorization'),
      };
    } on BridgeReadError catch (error) {
      if (!isCurrent()) return false;
      if (effectFailure case (final error, final trace)) {
        Error.throwWithStackTrace(error, trace);
      }
      if (error == BridgeReadError.storageUnavailable &&
          history.grant.unavailable != null) {
        throw history.grant.unavailable!;
      }
      throw historyReadError(error);
    }
  }
}
