import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/legacy.dart';

import '../bridge/editing_state.dart';
import '../bridge/recovery_state.dart';
import '../bridge/session_write_state.dart';
import '../bridge/vault_unlock.dart' show VaultUnlockReceipt, abandonVaultUnlockReceipt;
import '../platform/contracts.dart' show VaultLocation;
import '../platform/recovery_directory_access.dart';
import '../platform/safe_write_access.dart' show SafeWriteAccess;
import '../src/rust/api.dart' show
    BridgeReadError, BridgeWindowSelection, BridgeSessionConnection, BridgeSessionWriteState, BridgeUnlockPreflight,
    BridgeUnlockStep, BridgeWindowLockOutcome,
    BridgeUnlockStepResult, BridgeUnlockWorkflowResult,
    canResumeSubmittedUnlockSave, classifyUnlockStepFailure, consumeSaveConflictExit,  probeVaultSessionConnection,
    runSaveConflictExit, runUnlockWorkflow;
import 'vault_workspace_access.dart';
import 'window_navigation.dart';

/// A UI reference to the Rust-owned session, never a decrypted vault model.
class WindowSession {
  WindowSession({required this.operation, this.session});

  final int operation;
  /// Stable identity across operations until a new Rust session is published.
  final BridgeUnlockState? session;

  WindowSession advance() =>
      WindowSession(operation: operation + 1, session: session);

  WindowSession withSession(BridgeUnlockState? next) =>
      WindowSession(operation: operation, session: next);

  WindowSession retire() => WindowSession(operation: operation + 1);

  bool accepts(int generation) => operation == generation;

  WindowSession? publish(BridgeUnlockState next, {required int operation}) =>
      accepts(operation) ? withSession(next) : null;
}

final windowSessionProvider = ChangeNotifierProvider<WindowSessionController>(
  (ref) => WindowSessionController(
    resetNavigation: () => ref.read(windowNavigationProvider.notifier).resetSession(),
  ),
);

typedef VaultSelection = ({String? id, String? filename});

class RecoveredSaveOutcome {
  const RecoveredSaveOutcome({this.failure});

  final PlatformException? failure;
  bool get saved => failure == null;
  bool get conflict => failure?.code == 'external_modification';

  String? get message {
    final issue = failure;
    return issue == null ? null : submittedSaveFailureMessage(issue);
  }

  String? messageAfterInitialization(PlatformException? failure) =>
      message ?? (failure == null ? null : submittedSaveFailureMessage(failure, saved: saved));
}

class RecoveredWorkspaceInitializationFailure extends PlatformException {
  RecoveredWorkspaceInitializationFailure(
    PlatformException failure, {
    required bool saved,
    required this.isCurrent,
  }) : super(
    code: failure.code,
    message: submittedSaveFailureMessage(failure, saved: saved),
    details: failure.details,
  );

  final bool Function() isCurrent;
}

typedef PublishedVaultUnlock = ({
  VaultUnlockReceipt receipt,
  RustVaultWorkspaceAccess workspace,
  RecoveredSaveOutcome? recoveredSave,
  bool Function() isCurrent,
});

typedef InitializeUnlockedWorkspace = Future<void> Function(
  RustVaultWorkspaceAccess access,
  RecoveredSaveOutcome? recoveredSave,
);

typedef WorkspaceAccessFactory = RustVaultWorkspaceAccess Function(
  BridgeUnlockState,
  bool Function(),
);

/// Retires local state. A host confirmation identifies a source whose native
/// window owns final revocation during application termination.
typedef VaultSessionRetirement = ({
  FutureOr<PlatformException?> Function({required bool retainSelection}) retire,
  Future<void> Function()? confirmHost,
  RecoveryDirectoryAccess? Function()? readLockedRecovery,
});

typedef VaultAuthentication = Future<VaultUnlockReceipt> Function(
  String selection,
  bool Function() isCurrent,
);

typedef PreparedUnlockSource = ({
  bool Function() isCurrent,
  RecoveryDirectoryAccess? readRecovery,
  RecoveryDirectoryAccess? cleanupRecovery,
  Future<void> Function()? prepareQuickMetadata,
  void Function()? closeSource,
  Future<void> Function(VaultUnlockReceipt) rejectUnlock,
  SafeWriteAccess Function()? Function(VaultUnlockReceipt, VaultUnlockRoute) bindWriter,
  UnlockedWorkspaceFactory bindWorkspace,
  Future<VaultUnlockReceipt> Function(
    String selection,
    bool Function() isCurrent, {
    required bool allowWriter,
  }) authenticate,
  Future<bool> Function(
    String selection,
    bool Function() isCurrent,
  )? authorizeRecovery,
  VaultAuthentication? authenticateRecovery,
});

typedef UnlockedWorkspaceFactory = RustVaultWorkspaceAccess Function(
  VaultUnlockReceipt receipt,
  bool Function() isCurrent,
  SafeWriteAccess Function()? writeAccess,
);

enum SessionConnectionLoss { retired, interrupted }

/// Owns the current reference and generation for one vault window.
class WindowSessionController extends ValueNotifier<WindowSession> {
  WindowSessionController({VoidCallback? resetNavigation})
    : _resetNavigation = resetNavigation,
      super(WindowSession(operation: 0));

  final VoidCallback? _resetNavigation;
  bool _disposed = false;
  int _viewRevision = 0;
  int get viewRevision => _viewRevision;

  @override
  void dispose() {
    _disposed = true;
    _selection?.observe();
    super.dispose();
  }

  ({Object identity, int operation})? _authentication;
  bool get authenticating => _authentication?.operation == value.operation;

  Object? _passwordSubmission;
  bool get submittingPassword => _passwordSubmission != null;

  bool get hasPendingAuthentication => authenticating || submittingPassword;

  Future<T?> submitPassword<T>(Future<T> Function() authenticate) async {
    if (_disposed || submittingPassword) return null;
    final submission = Object();
    _passwordSubmission = submission;
    try {
      return await authenticate();
    } finally {
      if (identical(_passwordSubmission, submission)) _passwordSubmission = null;
    }
  }

  /// Opaque selection identity and its file label, retained while locked.
  BridgeWindowSelection? _selection;
  String? _filename;
  String? get selectedSource => _selection?.selected();
  String? get selectedFilename => _filename;
  String? get retainedSelection => _selection?.retained();

  bool get connectionInterrupted => _selection?.connectionInterrupted() ?? false;
  bool get canAuthenticateSelection =>
      !_disposed && (_selection?.permitsAuthentication() ?? false);

  void requireReopeningAfterConnectionLoss() {
    (_selection ??= BridgeWindowSelection()).recordLockReceipt(confirmed: false);
  }

  PlatformException unconfirmedLock() {
    requireReopeningAfterConnectionLoss();
    return PlatformException(
      code: 'vault_revocation_unconfirmed',
      message: '无法确认密码库已锁定，请重新打开密码库。',
    );
  }

  Future<void> finishLock({
    required FutureOr<PlatformException?> Function() retire,
    bool? hostReceipt,
    required bool Function() isWindowActive,
    required Future<void> Function()? revoke,
    required void Function(bool) onRevoking,
    required void Function(PlatformException) onFailure,
    required Future<void> Function()? inspectRecovery,
  }) async {
    final owner = _selection ??= BridgeWindowSelection();
    final ticket = owner.beginLock(hostReceipt: hostReceipt);
    var locked = value;
    bool current() => !_disposed && isWindowActive() && identical(value, locked);
    PlatformException? failure;
    Object? capabilityError;
    StackTrace? capabilityTrace;
    final outcome = await owner.finishLock(
      ticket: ticket,
      hostReceipt: hostReceipt,
      requiresHostConfirmation: revoke != null,
      isCurrent: current,
      retire: () async {
        if (!current()) return false;
        try {
          final reply = retire();
          locked = value;
          failure = await reply;
          return failure == null;
        } catch (error, trace) {
          locked = value;
          capabilityError = error;
          capabilityTrace = trace;
          return false;
        }
      },
      inspect: () async { if (current()) await inspectRecovery?.call(); },
      revokeHost: () async {
        if (!current()) return false;
        onRevoking(true);
        try {
          await revoke!();
          return true;
        } catch (error, trace) {
          capabilityError = error;
          capabilityTrace = trace;
          return false;
        } finally {
          if (current()) onRevoking(false);
        }
      },
    );
    if (!current()) return;
    switch (outcome) {
      case BridgeWindowLockOutcome.revoked:
        return;
      case BridgeWindowLockOutcome.unconfirmed:
        if (capabilityError is UnimplementedError) {
          Error.throwWithStackTrace(capabilityError!, capabilityTrace!);
        }
        onFailure(failure ?? PlatformException(code: 'vault_revocation_unconfirmed',
            message: '无法确认密码库已锁定，请重新打开密码库。'));
      case BridgeWindowLockOutcome.locked:
        return;
    }
  }

  /// Confirm host revocation without applying a late failure to a new selection.
  /// Synchronous host closures keep their result synchronous.
  FutureOr<void> _confirmLockRevocation(
    FutureOr<void> Function() revoke, {
    required bool Function() isCurrent,
    required void Function(PlatformException) onFailure,
  }) {
    void failed(Object issue, StackTrace stack) {
      final current = isCurrent();
      if (issue is UnimplementedError) {
        if (current) requireReopeningAfterConnectionLoss();
        Error.throwWithStackTrace(issue, stack);
      }
      if (current) onFailure(unconfirmedLock());
    }

    try {
      final result = revoke();
      if (result is Future<void>) return result.catchError(failed);
    } catch (issue, stack) {
      failed(issue, stack);
    }
  }

  String? _vaultTitle;
  String? get vaultTitle => _vaultTitle;

  set vaultTitle(String? value) {
    final title = value?.trim();
    _vaultTitle = title == null || title.isEmpty ? null : title;
  }

  void updateVaultTitle(BridgeUnlockState session, String name) {
    if (_disposed || !identical(value.session, session)) return;
    vaultTitle = name;
  }

  ({
    WindowSession window,
    RustVaultWorkspaceAccess access,
    WorkspaceAccessFactory create,
  })? _workspace;
  RustVaultWorkspaceAccess? _initializedWorkspace;

  RustVaultWorkspaceAccess? get workspace {
    final bound = _workspace;
    if (_disposed || bound == null || !identical(value, bound.window)) return null;
    return bound.access.active ? bound.access : null;
  }

  Future<void> initializeWorkspaceOnce(
    RustVaultWorkspaceAccess access,
    Future<void> Function(bool Function() isCurrent) initialize,
  ) async {
    final window = value;
    bool current() => !_disposed &&
        identical(value, window) &&
        identical(workspace, access);
    if (!current() || identical(_initializedWorkspace, access)) return;
    _initializedWorkspace = access;
    try {
      await initialize(current);
    } catch (_) {
      if (identical(_initializedWorkspace, access)) _initializedWorkspace = null;
      rethrow;
    }
  }

  int advanceKeepingWorkspace() => advance(retainWorkspace: true);

  int advance({
    bool retainWorkspace = false,
    WorkspaceAccessFactory? createWorkspace,
  }) {
    final previous = _workspace;
    final retained = retainWorkspace && previous != null &&
            identical(previous.window, value)
        ? previous
        : null;
    final next = value.advance();
    final session = next.session;
    final create = createWorkspace ?? retained?.create;
    if (session == null || create == null) {
      _workspace = null;
    } else {
      final access = create(session, () => !_disposed && identical(value, next));
      _workspace = (window: next, access: access, create: create);
    }
    value = next;
    return next.operation;
  }

  Future<void> resolveSaveConflict({
    required bool Function() isCurrent,
    required Future<bool> Function(bool Function() isCurrent) confirmExit,
    required Future<void> Function()? exit,
    required VaultSessionRetirement retirement,
  }) async {
    final window = value;
    final session = window.session;
    bool current() => !_disposed && isCurrent() && identical(window, value);
    if (!current() || session == null) return;
    Object? failure;
    Future<bool> platform(Future<bool> Function() action) async {
      try {
        return await action();
      } catch (error) {
        failure = error;
        return false;
      }
    }
    try {
      await runSaveConflictExit(
        host: BigInt.from(session.host),
        session: BigInt.from(session.handle),
        epoch: BigInt.from(session.epoch),
        hostConfirmsExit: retirement.confirmHost != null,
        supportsExit: exit != null,
        isCurrent: () async => current(),
        confirm: () => platform(() => current() ? confirmExit(current) : Future.value(false)),
        retire: () => platform(() async {
          final error = await retirement.retire(retainSelection: false);
          if (error != null) throw error;
          return true;
        }),
        exit: () => platform(() async {
          if (exit == null) {
            // TODO: Supply application termination when bringing up each host.
            throw UnimplementedError('Application exit is not configured for this host');
          }
          if (_disposed) return false;
          await exit();
          return true;
        }),
      );
    } on BridgeReadError catch (error) {
      if (failure != null) throw failure!;
      if (error == BridgeReadError.storageUnavailable && exit == null) {
        // TODO: Supply application termination when bringing up each host.
        throw UnimplementedError('Application exit is not configured for this host');
      }
      throw switch (error) {
        BridgeReadError.retirementUnconfirmed =>
          PlatformException(code: 'unlock_retirement_unconfirmed', message: '无法确认密码库已关闭，请重试。'),
        _ => PlatformException(code: 'core_4', message: '密码库状态已改变，请重新打开。'),
      };
    }
    if (failure != null) throw failure!;
  }

  Future<bool> approveWindowClose({
    required bool conflictExit,
    required bool Function() isWindowActive,
    required Future<bool> Function(bool Function() isCurrent) prepareClose,
  }) async {
    final closing = value;
    bool current() => !_disposed && isWindowActive() && identical(value, closing);
    if (!current()) return false;
    if (conflictExit) {
      final session = closing.session;
      if (session == null) return false;
      try {
        return consumeSaveConflictExit(
          host: BigInt.from(session.host),
          session: BigInt.from(session.handle),
          epoch: BigInt.from(session.epoch),
        );
      } on BridgeReadError {
        return false;
      }
    }
    return await prepareClose(current) && current();
  }

  Future<bool> finishSubmittedChanges({
    required bool Function() isCurrent,
    int? expectedRevision,
    void Function(BridgeSessionWriteState)? onObserved,
    Future<bool> Function(int revision)? saveRevision,
    Future<void> Function(bool Function() isCurrent)? onSaveConflict,
  }) async {
    if (_disposed || !isCurrent()) return false;
    final window = value;
    final access = workspace;
    bool current() => !_disposed && isCurrent() && identical(value, window);
    return finishSubmittedWindowSave(
      session: window.session, workspaceAvailable: access != null,
      current: current, expectedRevision: expectedRevision, observe: onObserved, conflict: onSaveConflict,
      save: saveRevision ?? (revision) async {
        await access!.saveWorkspace(expectedRevision: revision, isCommandCurrent: current);
        return current();
      },
    );
  }

  Future<PublishedVaultUnlock?> unlockWorkspace({
    required bool usingPassword,
    required bool Function() isCurrent,
    required Future<void> Function(bool Function() isCurrent) onConflict,
    required InitializeUnlockedWorkspace? initialize,
    void Function(RecoveredSaveOutcome)? onRecoveredSave,
    required FutureOr<PreparedUnlockSource?> Function(
      String selection,
      bool Function() isCurrent,
    ) prepareSource,
    Future<bool> Function(String selection, bool Function() isCurrent)?
        refreshSource,
    void Function(VaultRecoveryStatus)? onRecoveryStatus,
    VoidCallback? onRecoverySaveStarted,
  }) async {
    if (_disposed || !isCurrent()) return null;
    final selection = selectedSource;
    if (selection == null || !canAuthenticateSelection) {
      throw PlatformException(code: 'core_4', message: '操作已失效，请重新打开密码库');
    }
    final operation = value.operation;
    PreparedUnlockSource? preparedSource;
    bool current() => !_disposed && isCurrent() &&
        !connectionInterrupted &&
        value.accepts(operation) && selectedSource == selection &&
        (preparedSource?.isCurrent() ?? true);
    VaultUnlockReceipt? receipt;
    WindowSession? published;
    RustVaultWorkspaceAccess? access;
    RecoveredSaveOutcome? recoveredSave;
    (Object, StackTrace)? failure;
    final attempt = Object();
    void finishAuthentication() {
      if (identical(_authentication?.identity, attempt)) _authentication = null;
    }

    Future<VaultUnlockReceipt> authenticate(
      Future<VaultUnlockReceipt> Function() run,
    ) async {
      _authentication = (identity: attempt, operation: operation);
      try {
        return await run();
      } catch (_) {
        finishAuthentication();
        rethrow;
      }
    }

    bool publishedCurrent() =>
        current() && published != null && identical(value, published) &&
        identical(value.session, receipt?.session) &&
        access != null && identical(workspace, access);

    Future<BridgeUnlockStepResult> perform(BridgeUnlockStep step) async {
      final source = preparedSource!;
      const done = BridgeUnlockStepResult.done;
      const cancelled = BridgeUnlockStepResult.cancelled;
      try {
        switch (step) {
          case BridgeUnlockStep.prepareQuickMetadata:
            await source.prepareQuickMetadata?.call();
          case BridgeUnlockStep.retireSavedRecovery:
            await retireSavedRecoveryForUnlock(
              selection: selection,
              access: source.cleanupRecovery,
              isCurrent: current,
            );
            if (current()) onRecoveryStatus?.call(VaultRecoveryStatus.none);
          case BridgeUnlockStep.authorizeRecovery:
            final authorize = source.authorizeRecovery;
            if (authorize != null && !await authorize(selection, current)) {
              return cancelled;
            }
          case BridgeUnlockStep.authenticateReadOnly:
          case BridgeUnlockStep.authenticateWithWriter:
            receipt = await authenticate(() => source.authenticate(
              selection,
              current,
              allowWriter: step == BridgeUnlockStep.authenticateWithWriter,
            ));
          case BridgeUnlockStep.authenticateRecovery:
            receipt = await authenticate(() => source.authenticateRecovery!(selection, current));
          case BridgeUnlockStep.publishOrdinary:
          case BridgeUnlockStep.publishRecovery:
            final route = step == BridgeUnlockStep.publishOrdinary
                ? VaultUnlockRoute.ordinary : VaultUnlockRoute.resumeSubmittedSave;
            final authenticated = receipt!;
            try {
              published = await _publishAuthenticated(
                authenticated,
                operation: operation,
                isCurrent: current,
                createWorkspace: (result, active) => source.bindWorkspace(
                  result, active, source.bindWriter(result, route),
                ),
                route: route,
              );
            } finally {
              finishAuthentication();
            }
            if (published == null) return cancelled;
            access = workspace;
            if (!publishedCurrent()) return cancelled;
          case BridgeUnlockStep.resumeSave:
            final outcome = await _resumePublishedSave(
              access!, publishedCurrent, onRecoverySaveStarted,
            );
            if (outcome == null) return cancelled;
            recoveredSave = outcome;
            if (outcome.conflict) return BridgeUnlockStepResult.conflict;
          case BridgeUnlockStep.reportSaveConflict:
            await onConflict(publishedCurrent);
            return publishedCurrent() ? done : cancelled;
          case BridgeUnlockStep.finishPresentation:
            if (!publishedCurrent()) return cancelled;
            final recovery = recoveredSave;
            if (recovery != null) onRecoveredSave?.call(recovery);
            if (!publishedCurrent()) return cancelled;
            try {
              await initialize?.call(access!, recovery);
            } on PlatformException catch (issue) {
              if (recovery == null) rethrow;
              if (!publishedCurrent()) return cancelled;
              throw RecoveredWorkspaceInitializationFailure(
                issue, saved: recovery.saved, isCurrent: publishedCurrent,
              );
            }
            return publishedCurrent() ? done : cancelled;
          case BridgeUnlockStep.rejectReceipt:
            await rejectUnlock(receipt!, source.rejectUnlock);
          case BridgeUnlockStep.closeFailedSource:
            source.closeSource?.call();
        }
        return done;
      } catch (issue, stack) {
        failure = (issue, stack);
        final result = classifyUnlockStepFailure(
          step: step,
          code: issue is PlatformException ? issue.code : null,
        );
        if (result == BridgeUnlockStepResult.interrupted && current()) {
          requireReopeningAfterConnectionLoss();
        }
        return result;
      }
    }

    try {
      final result = await runUnlockWorkflow(
        usingPassword: usingPassword,
        refreshSource: () async {
          try {
            final refreshed = refreshSource == null ||
                await refreshSource(selection, current);
            return refreshed
                ? BridgeUnlockPreflight.ready
                : BridgeUnlockPreflight.cancelled;
          } catch (issue, stack) {
            failure = (issue, stack);
            return BridgeUnlockPreflight.failed;
          }
        },
        prepareSource: () async {
          try {
            final source = await prepareSource(selection, current);
            preparedSource = source;
            if (source == null) return BridgeUnlockPreflight.cancelled;
            return source.authenticateRecovery == null
                ? BridgeUnlockPreflight.ready
                : BridgeUnlockPreflight.recoveryReady;
          } catch (issue, stack) {
            failure = (issue, stack);
            return BridgeUnlockPreflight.failed;
          }
        },
        readRecovery: () async {
          try {
            final status = await readRecoveryState(
              selection: selection, access: preparedSource!.readRecovery, isCurrent: current,
            );
            if (current()) onRecoveryStatus?.call(status);
            return status;
          } catch (issue, stack) {
            failure = (issue, stack);
            return null;
          }
        },
        perform: perform,
        isCurrent: () async => current(),
      );
      switch (result) {
        case BridgeUnlockWorkflowResult.cancelled:
          return null;
        case BridgeUnlockWorkflowResult.requirePassword:
          throw PlatformException(
            code: 'quick_unlock',
            message: '请使用主密码解锁，以完成上次修改。',
          );
        case BridgeUnlockWorkflowResult.failed:
          if (failure case (final issue, final stack)) {
            Error.throwWithStackTrace(issue, stack);
          }
          throw PlatformException(code: 'unlock', message: '无法解锁密码库，请重试');
        case BridgeUnlockWorkflowResult.recoveryUnavailable:
          throw PlatformException(
            code: 'recovery_unavailable',
            message: '暂时无法接续上次保存。上次修改仍保留在恢复记录中。',
          );
        case BridgeUnlockWorkflowResult.externalModification:
          throw PlatformException(
            code: 'external_modification',
            message: '密码库已被其他应用修改。上次修改仍保留在恢复记录中。',
          );
        case BridgeUnlockWorkflowResult.published:
          return publishedCurrent() ? (
            receipt: receipt!,
            workspace: access!,
            recoveredSave: recoveredSave,
            isCurrent: publishedCurrent,
          ) : null;
      }
    } finally {
      finishAuthentication();
    }
  }

  Future<WindowSession?> _publishAuthenticated(
    VaultUnlockReceipt receipt, {
    required int operation,
    required bool Function() isCurrent,
    required RustVaultWorkspaceAccess Function(
      VaultUnlockReceipt receipt, bool Function() isCurrent,
    ) createWorkspace,
    required VaultUnlockRoute route,
  }) async {
    final session = receipt.session;
    bool current() => isCurrent() && selectedSource == session.selection;
    if (!current()) return null;
    if (route == VaultUnlockRoute.ordinary) {
      await readSessionWriteState(session, isCurrent: current);
    }
    if (!current()) return null;
    final next = value.publish(session, operation: operation);
    if (next == null) return null;
    final access = createWorkspace(receipt, () => current() && identical(value, next));
    if (!current()) return null;
    vaultTitle = receipt.vaultName;
    _workspace = (
      window: next,
      access: access,
      create: (_, isCurrent) => createWorkspace(receipt, isCurrent),
    );
    value = next;
    return current() && identical(value, next) ? next : null;
  }

  Future<void> rejectUnlock(
    VaultUnlockReceipt receipt,
    Future<void> Function(VaultUnlockReceipt) onRejected,
  ) async {
    final window = value;
    try {
      await abandonVaultUnlockReceipt(receipt, revokePresentation: onRejected);
    } catch (_) {
      _markSourceRevocationFailure(
        window,
        receipt.session.selection,
        (session) => identical(session, receipt.session),
      );
      rethrow;
    } finally {
      if (!_disposed && identical(value.session, receipt.session)) {
        clearSession(preserveVaultTitle: true);
      }
    }
  }

  /// A failed document source may only clear the session owned by that host.
  void withdrawFailedUnlockSource({
    required int host,
    required String selection,
    required VoidCallback closeSource,
  }) {
    final window = value;
    bool ownsSource(BridgeUnlockState session) =>
        session.host == host && session.selection == selection;
    try {
      closeSource();
    } catch (_) {
      _markSourceRevocationFailure(window, selection, ownsSource);
      rethrow;
    } finally {
      final session = value.session;
      if (!_disposed && session != null && ownsSource(session)) {
        clearSession(preserveVaultTitle: true);
      }
    }
  }

  void _markSourceRevocationFailure(
    WindowSession window,
    String selection,
    bool Function(BridgeUnlockState) ownsSource,
  ) {
    final session = window.session;
    if (!_disposed && identical(value, window) && selectedSource == selection &&
        (session == null || ownsSource(session))) {
      requireReopeningAfterConnectionLoss();
    }
  }

  /// Keep recovery writes bound to the exact workspace that was published.
  Future<RecoveredSaveOutcome?> _resumePublishedSave(
    RustVaultWorkspaceAccess access,
    bool Function() current,
    VoidCallback? onStarted,
  ) async {
    if (!current()) return null;
    try {
      onStarted?.call();
      if (!current()) return null;
      final state = await access.writeState(isCommandCurrent: current);
      if (!current()) return null;
      if (!canResumeSubmittedUnlockSave(
        dirty: state.dirty,
        needsRecovery: state.needsRecovery,
        canSave: state.canSave,
        canAuthorize: access.authorizeWrite != null,
      )) {
        throw PlatformException(
          code: 'core_14',
          message: '恢复状态已改变，请重新打开密码库核对。',
        );
      }
      await access.saveWorkspace(
        expectedRevision: state.revision.toInt(),
        isCommandCurrent: current,
      );
      return current() ? const RecoveredSaveOutcome() : null;
    } on PlatformException catch (failure) {
      if (!current()) return null;
      final outcome = RecoveredSaveOutcome(failure: failure);
      return outcome;
    }
  }

  WindowSession? _checkingConnection;

  Future<void> checkConnection({
    required bool Function() isWindowActive,
    required void Function(SessionConnectionLoss) onLoss,
  }) async {
    if (_disposed || !isWindowActive()) return;
    final window = value;
    final session = window.session;
    if (session == null || identical(_checkingConnection, window)) return;
    bool current() => !_disposed && isWindowActive() && identical(value, window);
    _checkingConnection = window;
    SessionConnectionLoss? loss;
    try {
      final connection = await probeVaultSessionConnection(
        hostHandle: BigInt.from(session.host),
        sessionHandle: BigInt.from(session.handle),
        epoch: BigInt.from(session.epoch),
      );
      loss = switch (connection) {
        BridgeSessionConnection.active => null,
        BridgeSessionConnection.retired => SessionConnectionLoss.retired,
        BridgeSessionConnection.interrupted => SessionConnectionLoss.interrupted,
      };
    } on UnimplementedError {
      if (current()) rethrow;
    } catch (_) {
      loss = SessionConnectionLoss.interrupted;
    } finally {
      if (identical(_checkingConnection, window)) _checkingConnection = null;
    }
    if (loss != null && current()) onLoss(loss);
  }

  Future<void> inspectLockedRecovery({
    required RecoveryDirectoryAccess? readAccess,
    required bool Function() isWindowActive,
    required void Function(VaultRecoveryStatus) onStatus,
    required void Function(PlatformException) onFailure,
  }) async {
    if (_disposed) return;
    final locked = value;
    final selection = selectedSource;
    if (selection == null || locked.session != null || connectionInterrupted) return;
    bool current() =>
        !_disposed && isWindowActive() &&
        identical(locked, value) &&
        selectedSource == selection;
    if (!current()) return;
    try {
      final status = await readRecoveryState(
        selection: selection,
        access: readAccess,
        isCurrent: current,
      );
      if (current()) onStatus(status);
    } on PlatformException catch (failure) {
      if (current()) onFailure(failure);
    }
  }

  /// Publish a checked file selection. Refreshes retain the current title and navigation.
  void publishSelection(
    VaultLocation location, {
    bool refreshing = false,
    VoidCallback? revokeCapabilities,
  }) {
    (_selection ??= BridgeWindowSelection()).publish(selection: location.selection, refresh: refreshing);
    final selection = (id: location.selection, filename: location.name);
    if (refreshing) {
      clearSession(
        selection: selection,
        preserveVaultTitle: true,
        revokeCapabilities: revokeCapabilities,
      );
      return;
    }
    _clearSessionAndNavigation(selection: selection, revokeCapabilities: revokeCapabilities);
  }

  /// Returns true when the matching source and its pending operations retired.
  bool invalidateSelection(
    String selection, {
    required bool preserveTransfer,
    VoidCallback? revokeCapabilities,
  }) {
    if (selectedSource != selection) return false;
    if (!preserveTransfer) {
      retireSession(
        retainSelection: false,
        revokeCapabilities: revokeCapabilities,
      );
      return true;
    }
    _clearSessionAndNavigation(
      selection: (id: null, filename: null),
      revokeCapabilities: revokeCapabilities,
    );
    return false;
  }

  void clearReleasedCandidate(String selection) {
    if (!_disposed && value.session == null &&
        _selection?.releaseObserved(selection: selection) == true) {
      clearSession(selection: (id: null, filename: null));
    }
  }

  void _clearSessionAndNavigation({
    VaultSelection? selection,
    bool revokePending = false,
    bool preserveVaultTitle = false,
    VoidCallback? revokeCapabilities,
  }) {
    clearSession(
      selection: selection,
      revokePending: revokePending,
      preserveVaultTitle: preserveVaultTitle,
      revokeCapabilities: revokeCapabilities,
    );
    _resetNavigation?.call();
  }

  /// Retire pending work even if closing the underlying source fails.
  void retireSession({
    required bool retainSelection,
    VoidCallback? closeSource,
    void Function(PlatformException)? onSourceRevocationFailure,
    VoidCallback? revokeCapabilities,
  }) {
    _passwordSubmission = null;
    PlatformException? revocationFailure;
    try {
      if (closeSource != null) {
        if (onSourceRevocationFailure == null) {
          closeSource();
        } else {
          final retiring = value;
          _confirmLockRevocation(
            closeSource,
            isCurrent: () => !_disposed && identical(value, retiring),
            onFailure: (failure) => revocationFailure = failure,
          );
        }
      }
    } finally {
      _clearSessionAndNavigation(
        revokePending: true,
        preserveVaultTitle: retainSelection,
        selection: retainSelection ? null : (id: null, filename: null),
        revokeCapabilities: revokeCapabilities,
      );
    }
    if (revocationFailure case final failure?) {
      onSourceRevocationFailure?.call(failure);
    }
  }

  void clearSession({
    bool revokePending = false,
    bool preserveVaultTitle = false,
    VaultSelection? selection,
    VoidCallback? revokeCapabilities,
  }) {
    if (selection != null) {
      final id = selection.id;
      if (id != null) {
        (_selection ??= BridgeWindowSelection()).observe(selection: id);
      } else {
        _selection?.observe();
      }
      _filename = selection.filename;
    }
    if (!preserveVaultTitle) _vaultTitle = null;
    _initializedWorkspace = null;
    _workspace = null;
    _viewRevision++;
    value = revokePending ? value.retire() : value.withSession(null);
    revokeCapabilities?.call();
  }
}
