import 'package:flutter/services.dart';

import '../platform/editing_authorization_access.dart';
import '../platform/safe_write_access.dart';
import '../src/rust/api.dart' as frb;
import 'editing_authorization.dart' show WorkspaceGrantPort;
import 'editing_state.dart';

Future<frb.BridgeSaveState?> prepareCredentialChange(
  BridgeUnlockState session, {
  required SafeWriteAccess Function() access,
  required EditingAuthorizationAccess? editingGrant,
  required bool Function() isCurrent,
  required Future<void> Function(BigInt revision) save,
}) async {
  final grant = WorkspaceGrantPort(editingGrant, session);
  final scopes = <int, SafeWriteAccess>{};
  (Object, StackTrace)? saveFailure;
  UnimplementedError? unavailable;
  try {
    return await frb.prepareCredentialChange(
      scope: attachmentRetirementScope(session),
      selection: editingGrant == null ? null : session.selection,
      selectGrant: grant.select,
      adoptGrant: grant.adopt,
      closeGrant: grant.close,
      open: (ticket) async {
        if (!isCurrent())
          return const frb.BridgeSaveScopeReply(failure: 'core_4');
        try {
          final writer = scopes.putIfAbsent(ticket, access);
          return frb.BridgeSaveScopeReply(
            request: (await writer.scope(session)).request,
          );
        } on UnimplementedError catch (error) {
          unavailable = error;
          return const frb.BridgeSaveScopeReply(failure: 'unavailable');
        } on PlatformException catch (error) {
          return frb.BridgeSaveScopeReply(failure: error.code);
        } catch (_) {
          return const frb.BridgeSaveScopeReply(
            failure: 'save_scope_unavailable',
          );
        }
      },
      close: (ticket) async {
        try {
          await scopes[ticket]?.close(session);
          scopes.remove(ticket);
          return true;
        } catch (_) {
          return false;
        }
      },
      save: (revision) async {
        try {
          await save(revision);
          return true;
        } catch (error, trace) {
          saveFailure = (error, trace);
          return false;
        }
      },
      isCurrent: isCurrent,
    );
  } on frb.BridgeCredentialPreparationError catch (error) {
    if (saveFailure case (final issue, final trace)
        when error == frb.BridgeCredentialPreparationError.stateUnavailable) {
      Error.throwWithStackTrace(issue, trace);
    }
    if (error == frb.BridgeCredentialPreparationError.scopeUnavailable) {
      final missing = unavailable ?? grant.unavailable;
      if (missing != null) throw missing;
    }
    throw PlatformException(
      code: switch (error) {
        frb.BridgeCredentialPreparationError.dirty => 'dirty',
        frb.BridgeCredentialPreparationError.uncertain => 'core_15',
        frb.BridgeCredentialPreparationError.externalModification =>
          'external_modification',
        frb.BridgeCredentialPreparationError.authorizationUnconfirmed =>
          'save_grant_unconfirmed',
        frb.BridgeCredentialPreparationError.stateUnavailable ||
        frb.BridgeCredentialPreparationError.scopeUnavailable =>
          'credential_state_unavailable',
      },
    );
  }
}
