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
  }) : _form = openFlow.creationForm();

  final VaultCreationAccess access;
  final VaultOpenFlow<T> openFlow;
  final WindowSessionController session;
  final Future<PublishedVaultUnlock?> Function(String, bool Function()) unlock;
  final VoidCallback? beforeDestination;
  final core.BridgeCreationForm _form;
  VaultSelectionFence? _selectionFence;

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

  Future<VaultCreationSubmission?> submit(
    String title,
    String password, {
    required bool Function() isCurrent,
    required bool Function() canOpen,
  }) async {
    if (!isCurrent()) return null;
    final previous = _selectionFence;
    VaultSelectionFence? selected;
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
              retry: resume,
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
          } on UnimplementedError catch (error, stack) {
            failure = error;
            trace = stack;
            return null;
          } on PlatformFailure catch (error) {
            message = error.message;
            return core.BridgeCreationFormSelection(failure: error.code);
          } on PlatformException catch (error) {
            message = error.message;
            return core.BridgeCreationFormSelection(failure: error.code);
          } on core.BridgeReadError catch (error) {
            return core.BridgeCreationFormSelection(failure: error.name);
          } catch (_) {
            return const core.BridgeCreationFormSelection(failure: 'core_15');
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
        transfer: () async {
          final created = location;
          if (created == null) return 'missing_location';
          try {
            final adopted = await openFlow.adoptCreated(
              created,
              originalSelection: originalSelection,
              isCurrent: () => selected?.call() == true,
              finishTransfer: _finish,
              afterAdoption: (retained) async {
                final published = await session.submitPassword(
                  () => unlock(password, retained),
                );
                final proof = published?.receipt.verifiedUnlock;
                if (published == null ||
                    !published.isCurrent() ||
                    proof == null)
                  return null;
                return core.BridgeCreatedAuthentication(
                  selection: published.receipt.session.selection,
                  unlock: proof,
                );
              },
            );
            return adopted ? null : 'not_adopted';
          } on core.BridgeReadError catch (error) {
            return error.name;
          } on PlatformException catch (error) {
            return error.code;
          } on PlatformFailure catch (error) {
            return error.code;
          } on UnimplementedError catch (error, stack) {
            failure = error;
            trace = stack;
            return 'unavailable';
          } catch (_) {
            return 'unknown';
          }
        },
        release: _release,
        isCurrent: () => isCurrent() && (selected?.call() ?? true),
      );
      if (!canOpen()) return null;
      if (failure != null) Error.throwWithStackTrace(failure!, trace!);
      if (outcome == null) return null;
      return (
        outcome: outcome,
        error:
            message ??
            (switch (outcome) {
              VaultCreationOutcome.createdNeedsOpen =>
                vaultCreatedNotOpened().message,
              VaultCreationOutcome.checkDestination => '请先检查保存位置，再打开密码库。',
              _ => null,
            }),
      );
    } on PlatformFailure catch (error) {
      return isCurrent()
          ? (
              outcome: core.creationFlowOutcome(failure: error.code),
              error: error.message,
            )
          : null;
    } on core.BridgeReadError catch (error) {
      return isCurrent()
          ? (
              outcome: core.creationFlowOutcome(failure: error.name),
              error: '无法准备新建密码库。',
            )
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
  required Future<PublishedVaultUnlock?> Function(String password) onAdopted,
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
