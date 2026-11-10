import '../bridge/vault_creation.dart' show VaultCreationAttempt, VaultCreationOutcome, nextVaultCreationOutcome;
import '../platform/contracts.dart' show VaultLocation;
import '../platform/vault_creation_access.dart' show VaultCreationAccess;
import '../vault_creation_fields.dart';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'vault_open_flow.dart';
import 'window_session.dart';

typedef VaultCreationFormSession = ({
  VaultCreationSubmit submit,
  Future<void> Function() close,
});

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
Future<({VaultCreationOutcome outcome, String? error})?> submitCreatedVault<T extends VaultLocation>({
  required VaultCreationAttempt attempt,
  required VaultOpenFlow<T> openFlow,
  required WindowSessionController session,
  required String title,
  required String password,
  required String? originalSelection,
  required bool Function() canOpen,
  required bool Function() isCurrent,
  required Future<T> Function(VaultLocation) resolve,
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
    return (outcome: submission.outcome, error: submission.message);
  }
  final adopted = await openFlow.adoptCreated(
    location,
    originalSelection: originalSelection,
    resolve: resolve,
    isCurrent: isCurrent,
    finishTransfer: finishTransfer,
    afterAdoption: (retained) async {
      await session.submitPassword(() => afterAdoption(retained));
    },
  );
  return adopted ? (outcome: VaultCreationOutcome.opened, error: null) : null;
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
  final creation = VaultCreationAttempt(
    access: access,
    selection: originalSelection,
    isCurrent: () => isCurrent() && openFlow.currentSelection == originalSelection,
  );

  return (
    submit: (title, password, formCurrent) async {
      bool current() => isCurrent() && formCurrent();
      try {
        final result = await submitCreatedVault(
          attempt: creation,
          openFlow: openFlow,
          session: session,
          title: title,
          password: password,
          originalSelection: originalSelection,
          canOpen: formCurrent,
          isCurrent: current,
          resolve: (created) async => created,
          finishTransfer: creation.close,
          afterAdoption: (_) => onAdopted(password),
        );
        if (result?.outcome == VaultCreationOutcome.opened) {
          return formCurrent() ? result : null;
        }
        return current() ? result : null;
      } on PlatformException catch (failure) {
        if (!current()) return null;
        return (
          outcome: nextVaultCreationOutcome(creation, failure: failure),
          error: failure.message ?? '无法打开新建的密码库。',
        );
      }
    },
    close: () async {
      try {
        await creation.close();
      } on PlatformException catch (failure) {
        if (isCurrent()) onFailure(failure);
      }
    },
  );
}
