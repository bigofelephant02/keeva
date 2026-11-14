import 'dart:async';

import '../bridge/vault_creation.dart'
    show
        VaultCreationAttempt,
        VaultCreationOutcome,
        VaultCreationOutcomePresentation,
        nextVaultCreationOutcome;
import '../platform/contracts.dart' show PlatformFailure, VaultLocation;
import '../platform/vault_creation_access.dart' show VaultCreationAccess;
import '../src/rust/api.dart' as core;
import '../vault_creation_fields.dart';

import 'package:flutter/services.dart';

import 'vault_open_flow.dart';
import 'window_session.dart';

export '../vault_creation_fields.dart' show VaultCreationSubmission;

typedef VaultCreationFormSession = ({
  VaultCreationSubmit submit,
  Future<void> Function() close,
});

bool shouldRetireCreationDestination(VaultCreationOutcome outcome) =>
    outcome != VaultCreationOutcome.opened && !outcome.keepsDestination;

class VaultCreationDestination {
  VaultCreationDestination({
    required VaultCreationAccess access,
    required this.originalSelection,
    required bool Function() isCurrent,
    required ({int id, void Function() close}) targetHost,
  }) : attempt = VaultCreationAttempt(
         access: access,
         selection: originalSelection,
         destinationHost: targetHost.id,
         isCurrent: isCurrent,
       ),
       _closeHost = targetHost.close;

  final String? originalSelection;
  final VaultCreationAttempt attempt;
  void Function()? _closeHost;

  void _releaseHost() {
    final close = _closeHost;
    _closeHost = null;
    close?.call();
  }

  Future<void> finish() async {
    try {
      await attempt.close();
    } finally {
      _releaseHost();
    }
  }

  /// Lock must retire its Rust host synchronously, even if the grant closes later.
  void cancel(void Function(PlatformException) onFailure) {
    unawaited(
      attempt.close().onError<PlatformException>((failure, _) {
        onFailure(failure);
      }),
    );
    _releaseHost();
  }
}

/// A retry can reuse the selection intent only while its destination is live.
Future<bool Function()?>
prepareVaultCreationSelection<T extends VaultLocation>({
  required VaultOpenFlow<T> openFlow,
  required bool Function() isCurrent,
  ({VaultCreationAttempt attempt, Future<void> Function() retire})? previous,
}) async {
  final resume = previous?.attempt.isCurrent;
  final canResume = resume?.call() == true;
  if (previous != null && !canResume) {
    await previous.retire();
  }
  return openFlow.prepareSelectionChange(
    isCurrent: isCurrent,
    resume: canResume ? resume : null,
  );
}

/// Runs the same creation-to-selection transfer for every file authority.
Future<VaultCreationSubmission?> submitCreatedVault<T extends VaultLocation>({
  required VaultCreationDestination destination,
  required VaultOpenFlow<T> openFlow,
  required WindowSessionController session,
  required String title,
  required String password,
  required bool Function() canOpen,
  required bool Function() isCurrent,
  required Future<void> Function() finishTransfer,
  required Future<void> Function(bool Function()) afterAdoption,
}) async {
  final submission = await destination.attempt.submit(
    title: title,
    password: password,
    canOpen: canOpen,
  );
  final location = submission.location;
  if (location == null) {
    if (!isCurrent()) return null;
    if (shouldRetireCreationDestination(submission.outcome)) {
      await finishTransfer();
      if (!isCurrent()) return null;
    }
    return (outcome: submission.outcome, error: submission.message);
  }
  final adopted = await openFlow.adoptCreated(
    location,
    originalSelection: destination.originalSelection,
    isCurrent: isCurrent,
    finishTransfer: finishTransfer,
    afterAdoption: (retained) async {
      await session.submitPassword(() => afterAdoption(retained));
    },
  );
  // Authentication can advance the window operation while the form is live.
  return adopted && canOpen()
      ? (outcome: VaultCreationOutcome.opened, error: null)
      : null;
}

/// Keeps form retries and handoff on one destination across all file providers.
class VaultCreationFlow<T extends VaultLocation> {
  VaultCreationFlow({
    required this.access,
    required this.openFlow,
    required this.session,
    required this.unlock,
    this.beforeDestination,
    this.closeHost,
  });

  final VaultCreationAccess access;
  final VaultOpenFlow<T> openFlow;
  final WindowSessionController session;
  final Future<void> Function(String, bool Function()) unlock;
  final VoidCallback? beforeDestination;
  final void Function(BigInt)? closeHost;
  VaultCreationDestination? _destination;

  VaultCreationDestination? _takeDestination() {
    final destination = _destination;
    _destination = null;
    return destination;
  }

  Future<void> close() async => _takeDestination()?.finish();

  void cancel(void Function(PlatformException) onFailure) {
    _takeDestination()?.cancel(onFailure);
  }

  Future<VaultCreationSubmission?> submit(
    String title,
    String password, {
    required bool Function() isCurrent,
    required bool Function() canOpen,
  }) async {
    if (!isCurrent()) return null;
    try {
      final previous = _destination;
      final current = await prepareVaultCreationSelection(
        openFlow: openFlow,
        isCurrent: isCurrent,
        previous: previous == null
            ? null
            : (attempt: previous.attempt, retire: close),
      );
      if (current == null || !current()) return null;
      var destination = _destination;
      if (destination == null) {
        beforeDestination?.call();
        if (!current()) return null;
        final originalSelection = openFlow.currentSelection;
        final host = core.createDocumentHost();
        destination = VaultCreationDestination(
          access: access,
          originalSelection: originalSelection,
          isCurrent: () =>
              current() && openFlow.currentSelection == originalSelection,
          targetHost: (
            id: host.toInt(),
            close: () {
              final release = closeHost;
              if (release == null) {
                core.closeDocumentHost(hostHandle: host);
              } else {
                release(host);
              }
            },
          ),
        );
        _destination = destination;
      }
      final activeDestination = destination;
      return await submitCreatedVault(
        destination: activeDestination,
        openFlow: openFlow,
        session: session,
        title: title,
        password: password,
        canOpen: canOpen,
        isCurrent: current,
        finishTransfer: () async {
          if (identical(_destination, activeDestination)) await close();
        },
        afterAdoption: (retained) => unlock(password, retained),
      );
    } on UnimplementedError {
      await close();
      rethrow;
    } on PlatformFailure catch (failure) {
      return isCurrent()
          ? (outcome: VaultCreationOutcome.retry, error: failure.message)
          : null;
    } on core.BridgeReadError {
      return isCurrent()
          ? (outcome: VaultCreationOutcome.retry, error: '无法准备新建密码库。')
          : null;
    } on PlatformException catch (failure) {
      if (!isCurrent()) return null;
      final outcome = nextVaultCreationOutcome(
        _destination?.attempt,
        failure: failure,
      );
      if (shouldRetireCreationDestination(outcome)) {
        try {
          await close();
        } on PlatformException catch (cleanup) {
          return isCurrent()
              ? (
                  outcome: nextVaultCreationOutcome(null, failure: cleanup),
                  error: cleanup.message ?? '无法确认创建操作已取消。',
                )
              : null;
        }
      }
      return isCurrent()
          ? (outcome: outcome, error: failure.message ?? '无法打开新建的密码库。')
          : null;
    }
  }
}

/// Binds the shared creation flow to one live dialog and window operation.
VaultCreationFormSession bindVaultCreationForm({
  required VaultCreationAccess access,
  required VaultOpenFlow<VaultLocation> openFlow,
  required WindowSessionController session,
  required bool Function() isWindowActive,
  required Future<void> Function(String password) onAdopted,
  required ValueChanged<PlatformException> onFailure,
}) {
  var operation = session.value.operation;
  bool isCurrent() => isWindowActive() && session.value.accepts(operation);
  var closed = false;
  final flow = VaultCreationFlow(
    access: access,
    openFlow: openFlow,
    session: session,
    unlock: (password, _) => onAdopted(password),
    beforeDestination: () => operation = session.advanceKeepingWorkspace(),
  );
  return (
    submit: (title, password, formCurrent) => flow.submit(
      title,
      password,
      canOpen: formCurrent,
      isCurrent: () => !closed && isCurrent() && formCurrent(),
    ),
    close: () async {
      closed = true;
      try {
        await flow.close();
      } on PlatformException catch (failure) {
        if (isCurrent()) onFailure(failure);
      }
    },
  );
}
