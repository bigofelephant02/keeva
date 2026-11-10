import 'dart:async';

import '../bridge/vault_creation.dart' show VaultCreationAttempt, VaultCreationOutcome, nextVaultCreationOutcome;
import '../platform/contracts.dart' show PlatformFailure, VaultLocation;
import '../platform/vault_creation_access.dart' show VaultCreationAccess;
import '../vault_creation_fields.dart';

import 'package:flutter/material.dart';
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
    ({int id, void Function() close})? targetHost,
  }) : attempt = VaultCreationAttempt(
         access: access,
         selection: targetHost == null ? originalSelection : null,
         destinationHost: targetHost?.id,
         isCurrent: isCurrent,
       ),
       _closeHost = targetHost?.close;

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
    unawaited(attempt.close().onError<PlatformException>((failure, _) {
      onFailure(failure);
    }));
    _releaseHost();
  }
}

/// A retry can reuse the selection intent only while its destination is live.
Future<bool Function()?> prepareVaultCreationSelection<T extends VaultLocation>({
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

/// Binds creation to the source and intent accepted by the window.
VaultCreationFormSession bindScopedVaultCreation({
  required VaultCreationAccess access,
  required VaultOpenFlow<VaultLocation> openFlow,
  required WindowSessionController session,
  required bool Function() isWindowActive,
  required Future<void> Function(String password) onAdopted,
  required ValueChanged<PlatformException> onFailure,
}) {
  var operation = session.value.operation;
  bool isCurrent() => isWindowActive() && session.value.accepts(operation);
  VaultCreationDestination? destination;
  bool closed = false;

  Future<void> finish(VaultCreationDestination creation) async {
    try {
      await creation.finish();
    } finally {
      if (identical(destination, creation)) destination = null;
    }
  }

  return (
    submit: (title, password, formCurrent) async {
      bool current() => !closed && isCurrent() && formCurrent();
      if (!current()) return null;
      final previous = destination;
      final bool Function()? intent;
      try {
        intent = await prepareVaultCreationSelection(
          openFlow: openFlow,
          isCurrent: current,
          previous: previous == null
              ? null
              : (attempt: previous.attempt, retire: () => finish(previous)),
        );
      } on PlatformFailure catch (failure) {
        return current()
            ? (outcome: VaultCreationOutcome.retry, error: failure.message)
            : null;
      } on PlatformException catch (failure) {
        return current()
            ? (
                outcome: nextVaultCreationOutcome(destination?.attempt, failure: failure),
                error: failure.message ?? '无法准备新建密码库。',
              )
            : null;
      }
      final currentIntent = intent;
      if (currentIntent == null || !currentIntent()) return null;
      var creation = destination;
      if (creation == null) {
        operation = session.advanceKeepingWorkspace();
        final originalSelection = openFlow.currentSelection;
        creation = VaultCreationDestination(
          access: access,
          originalSelection: originalSelection,
          isCurrent: () =>
              currentIntent() && openFlow.currentSelection == originalSelection,
        );
        destination = creation;
      }
      final activeDestination = creation;
      try {
        return await submitCreatedVault(
          destination: activeDestination,
          openFlow: openFlow,
          session: session,
          title: title,
          password: password,
          canOpen: formCurrent,
          isCurrent: currentIntent,
          finishTransfer: () => finish(activeDestination),
          afterAdoption: (_) => onAdopted(password),
        );
      } on PlatformException catch (failure) {
        if (!current()) return null;
        final outcome = nextVaultCreationOutcome(activeDestination.attempt, failure: failure);
        if (identical(destination, activeDestination) &&
            shouldRetireCreationDestination(outcome)) {
          try {
            await finish(activeDestination);
          } on PlatformException catch (cleanup) {
            if (!current()) return null;
            return (
              outcome: nextVaultCreationOutcome(null, failure: cleanup),
              error: cleanup.message ?? '无法确认创建操作已取消。',
            );
          }
        }
        return current()
            ? (outcome: outcome, error: failure.message ?? '无法打开新建的密码库。')
            : null;
      }
    },
    close: () async {
      closed = true;
      final creation = destination;
      if (creation == null) return;
      try {
        await finish(creation);
      } on PlatformException catch (failure) {
        if (isCurrent()) onFailure(failure);
      }
    },
  );
}
