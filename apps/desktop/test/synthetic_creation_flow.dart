import 'dart:async';
import 'package:keeplune/src/rust/api.dart' as core;
import 'package:keeplune/src/rust/frb_generated.dart';

// Widget transport fixture. Real candidate ownership, reconciliation and
// retirement are covered by local/vault_creation_tests.rs against real Core.
class SyntheticCreationFlows {
  SyntheticCreationFlows(this.api);
  final RustLibApi api;
  final states = <BigInt, _State>{};
  int serial = 0;
  BigInt start(BigInt? host, String? selection) {
    final id = BigInt.from(++serial);
    states[id] = _State(host, selection, 'synthetic-creation-$id');
    return id;
  }

  core.BridgeCreationOutcome outcome(BigInt? flow, String? failure) {
    if (['core_15', 'created_not_opened', 'creation_retirement_unconfirmed'].contains(failure)) {
      return core.BridgeCreationOutcome.checkDestination;
    }
    final state = states[flow];
    if (state?.receipt != null) {
      return state!.receipt!.phase == core.BridgeVaultCreationPhase.created
          ? core.BridgeCreationOutcome.openCreated
          : core.BridgeCreationOutcome.retrySameDestination;
    }
    return state?.conflict == true ? core.BridgeCreationOutcome.selectAnother : core.BridgeCreationOutcome.retry;
  }

  Future<void> close(BigInt flow, FutureOr<bool> Function(String) close) async {
    final state = states.remove(flow);
    if (state == null) return;
    final receipt = state.receipt;
    if (receipt != null) await api.crateApiCancelVaultCreation(hostHandle: receipt.host, request: receipt.request);
    await close(state.ticket);
  }

  Future<core.BridgeCreationSubmission> submit({
    required BigInt flow, required String title, required String password,
    required FutureOr<core.BridgeCreationScopeReply> Function(String, String) open,
    required FutureOr<core.BridgeCreationScopeReply> Function(BigInt, BigInt, String) renew,
    required FutureOr<core.BridgeCreatedLocationReply> Function(core.BridgeVaultCreationReceipt, String) activate,
    required FutureOr<bool> Function(String) close,
    required FutureOr<bool> Function() isCurrent,
  }) async {
    final state = states[flow]!;
    String? error;
    core.BridgeCreatedLocation? location;
    try {
      if (!await isCurrent()) throw core.BridgeVaultCreationError.staleEpoch;
      if (state.receipt == null) {
        final reply = await open(state.ticket, '${title.trim()}.kdbx');
        final scope = reply.scope;
        if (reply.error != null) return core.BridgeCreationSubmission(outcome: outcome(flow, reply.error), error: reply.error);
        if (scope == null) {
          await close(state.ticket);
          return core.BridgeCreationSubmission(outcome: outcome(flow, null));
        }
        if (!await isCurrent()) throw core.BridgeVaultCreationError.staleEpoch;
        state.receipt = await api.crateApiPrepareVaultCreation(hostHandle: scope.host, registration: scope.registration, title: title.trim(), password: password);
      }
      var receipt = state.receipt!;
      if (receipt.phase != core.BridgeVaultCreationPhase.created) {
        try {
          receipt = await api.crateApiRunVaultCreation(hostHandle: receipt.host, request: receipt.request, registration: receipt.registration, reconcile: false);
        } on core.BridgeVaultCreationError catch (failure) {
          if (failure == core.BridgeVaultCreationError.staleEpoch) rethrow;
          receipt = await api.crateApiRunVaultCreation(hostHandle: receipt.host, request: receipt.request, registration: receipt.registration, reconcile: true);
        }
        state.receipt = receipt;
      }
      if (!await isCurrent()) throw core.BridgeVaultCreationError.staleEpoch;
      if (receipt.phase != core.BridgeVaultCreationPhase.created) {
        error = 'creation_not_written';
      } else {
        final reply = await activate(receipt, state.ticket);
        error = reply.error;
        location = reply.location;
      }
    } on core.BridgeVaultCreationError catch (failure) {
      error = switch (failure) {
        core.BridgeVaultCreationError.conflict => 'core_10',
        core.BridgeVaultCreationError.staleEpoch => 'core_4',
        _ => 'core_15',
      };
    }
    if (error == 'core_10' || !await isCurrent() || state.receipt == null) {
      final receipt = state.receipt;
      if (receipt != null) await api.crateApiCancelVaultCreation(hostHandle: receipt.host, request: receipt.request);
      await close(state.ticket);
      state.receipt = null;
      state.conflict = error == 'core_10';
    }
    return core.BridgeCreationSubmission(location: location, outcome: location != null ? core.BridgeCreationOutcome.opened : outcome(flow, error), error: error);
  }
}

class _State {
  _State(this.host, this.selection, this.ticket);
  final BigInt? host;
  final String? selection;
  final String ticket;
  core.BridgeVaultCreationReceipt? receipt;
  bool conflict = false;
}
