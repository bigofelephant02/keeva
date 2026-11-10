import 'dart:async';

import '../bridge/vault_creation.dart' show VaultCreationAttempt, VaultCreationOutcome, nextVaultCreationOutcome;
import '../platform/contracts.dart' show VaultLocation;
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

class VaultCreationDestination {
  VaultCreationDestination(this.attempt, {void Function()? closeHost})
    : _closeHost = closeHost;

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
  required VaultCreationAttempt attempt,
  required VaultOpenFlow<T> openFlow,
  required WindowSessionController session,
  required String title,
  required String password,
  required String? originalSelection,
  required bool Function() canOpen,
  required bool Function() isCurrent,
  required Future<void> Function() finishTransfer,
  required Future<void> Function(bool Function()) afterAdoption,
}) async {
  final submission = await attempt.submit(
    title: title,
    password: password,
    canOpen: canOpen,
  );
  final location = submission.location;
  if (location == null) {
    if (!isCurrent()) return null;
    return (outcome: submission.outcome, error: submission.message);
  }
  final adopted = await openFlow.adoptCreated(
    location,
    originalSelection: originalSelection,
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
  required bool Function() isCurrent,
  required Future<void> Function(String password) onAdopted,
  required ValueChanged<PlatformException> onFailure,
}) {
  final originalSelection = openFlow.currentSelection;
  final creation = VaultCreationDestination(VaultCreationAttempt(
    access: access,
    selection: originalSelection,
    isCurrent: () => isCurrent() && openFlow.currentSelection == originalSelection,
  ));

  return (
    submit: (title, password, formCurrent) async {
      bool current() => isCurrent() && formCurrent();
      try {
        return await submitCreatedVault(
          attempt: creation.attempt,
          openFlow: openFlow,
          session: session,
          title: title,
          password: password,
          originalSelection: originalSelection,
          canOpen: formCurrent,
          isCurrent: current,
          finishTransfer: creation.finish,
          afterAdoption: (_) => onAdopted(password),
        );
      } on PlatformException catch (failure) {
        if (!current()) return null;
        return (
          outcome: nextVaultCreationOutcome(creation.attempt, failure: failure),
          error: failure.message ?? '无法打开新建的密码库。',
        );
      }
    },
    close: () async {
      try {
        await creation.finish();
      } on PlatformException catch (failure) {
        if (isCurrent()) onFailure(failure);
      }
    },
  );
}
