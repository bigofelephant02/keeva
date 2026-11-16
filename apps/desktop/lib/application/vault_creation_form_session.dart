import 'dart:async';

import '../bridge/vault_creation.dart'
    show
        VaultCreationAttempt,
        VaultCreationOutcome,
        nextVaultCreationOutcome,
        vaultCreatedNotOpened,
        vaultCreationFailure;
import '../platform/contracts.dart' show PlatformFailure, VaultLocation;
import '../platform/vault_creation_access.dart'
    show VaultCreationAccess, creationRetirementUnconfirmedCode;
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

/// Adapts form input and file capabilities to the shared Rust workflow.
class VaultCreationFlow<T extends VaultLocation> {
  VaultCreationFlow({
    required this.access,
    required this.openFlow,
    required this.session,
    required this.unlock,
    this.beforeDestination,
  });

  final VaultCreationAccess access;
  final VaultOpenFlow<T> openFlow;
  final WindowSessionController session;
  final Future<void> Function(String, bool Function()) unlock;
  final VoidCallback? beforeDestination;
  late final _form = core.BridgeCreationForm();
  bool Function()? _selectionFence;

  Future<bool> _release(String ticket) async {
    try {
      await access.close(ticket);
      return true;
    } catch (_) {
      return false;
    }
  }

  PlatformException _retirementFailure() => PlatformException(
        code: creationRetirementUnconfirmedCode,
        message: '无法确认创建操作已取消，请先检查保存位置。',
      );

  Future<void> _finish() async {
    try {
      await _form.finish(release: _release);
    } on core.BridgeVaultCreationError {
      throw _retirementFailure();
    }
  }

  Future<void> close() async {
    _selectionFence = null;
    try {
      _form.withdraw(shuttingDown: true);
    } on core.BridgeVaultCreationError {
      throw _retirementFailure();
    }
    await _finish();
  }

  void cancel(void Function(PlatformException) onFailure) {
    unawaited(close().onError<PlatformException>((failure, _) {
      onFailure(failure);
    }));
  }

  Future<VaultCreationSubmission?> submit(
    String title,
    String password, {
    required bool Function() isCurrent,
    required bool Function() canOpen,
  }) async {
    if (!isCurrent()) return null;
    final previous = _selectionFence;
    bool Function()? selected;
    VaultLocation? location;
    String? originalSelection;
    String? message;
    Object? failure;
    StackTrace? trace;

    try {
      final outcome = await _form.run(
        canResume: previous?.call() ?? false,
        prepare: (resume) async {
          try {
            final current = await openFlow.prepareSelectionChange(
              isCurrent: isCurrent,
              resume: resume ? previous : null,
            );
            if (current == null || !current()) return null;
            if (!resume) beforeDestination?.call();
            if (!current()) return null;
            selected = current;
            if (!resume) _selectionFence = current;
            return core.BridgeCreationFormSelection(
              selection: openFlow.currentSelection,
            );
          } catch (error, stack) {
            failure = error;
            trace = stack;
            return null;
          }
        },
        submit: (managed) async {
          originalSelection = managed.selection;
          try {
            final attempt = VaultCreationAttempt(
              access: access,
              selection: managed.selection,
              destinationHost: managed.host.toInt(),
              flow: managed.flow,
              isCurrent: () =>
                  selected?.call() == true &&
                  openFlow.currentSelection == managed.selection,
            );
            final reply = await attempt.submit(
              title: title,
              password: password,
              canOpen: canOpen,
            );
            location = reply.location;
            message = reply.message;
            return reply.outcome;
          } catch (error, stack) {
            failure = error;
            trace = stack;
            return core.creationFlowOutcome(
              failure: error is PlatformException ? error.code : 'core_15',
            );
          }
        },
        release: _release,
        isCurrent: () => isCurrent() && (selected?.call() ?? true),
      );
      if (failure != null) Error.throwWithStackTrace(failure!, trace!);
      if (outcome == null) return null;
      final created = location;
      if (created == null) return (outcome: outcome, error: message);

      final adopted = await openFlow.adoptCreated(
        created,
        originalSelection: originalSelection,
        isCurrent: () => selected?.call() == true,
        finishTransfer: _finish,
        afterAdoption: (retained) async {
          await session.submitPassword(() => unlock(password, retained));
        },
      );
      if (!canOpen()) return null;
      if (adopted) return (outcome: VaultCreationOutcome.opened, error: null);
      if (selected?.call() == true) throw vaultCreatedNotOpened();
      return null;
    } on PlatformFailure catch (error) {
      return isCurrent()
          ? (outcome: VaultCreationOutcome.retry, error: error.message)
          : null;
    } on core.BridgeReadError {
      return isCurrent()
          ? (outcome: VaultCreationOutcome.retry, error: '无法准备新建密码库。')
          : null;
    } on core.BridgeVaultCreationError catch (error) {
      if (!isCurrent()) return null;
      final presentation = vaultCreationFailure(error);
      return (
        outcome: nextVaultCreationOutcome(null, failure: presentation),
        error: presentation.message,
      );
    } on PlatformException catch (error) {
      return isCurrent()
          ? (
              outcome: nextVaultCreationOutcome(null, failure: error),
              error: error.message ?? '无法打开新建的密码库。',
            )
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
