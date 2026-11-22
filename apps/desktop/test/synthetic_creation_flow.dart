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
    if (['core_15', 'created_not_opened', 'creation_retirement_unconfirmed', 'retirementUnconfirmed'].contains(failure)) {
      return core.BridgeCreationOutcome.checkDestination;
    }
    final state = states[flow];
    if (state?.retirementUnconfirmed == true) return core.BridgeCreationOutcome.checkDestination;
    if (state?.receipt != null) {
      return state!.receipt!.phase == core.BridgeVaultCreationPhase.created
          ? core.BridgeCreationOutcome.openCreated
          : core.BridgeCreationOutcome.retrySameDestination;
    }
    return state?.conflict == true ? core.BridgeCreationOutcome.selectAnother : core.BridgeCreationOutcome.retry;
  }

  Future<void> close(BigInt flow, FutureOr<bool> Function(String) close) async {
    final state = states[flow];
    if (state == null) return;
    final receipt = state.receipt;
    if (receipt != null) await api.crateApiCancelVaultCreation(hostHandle: receipt.host, request: receipt.request);
    if (!await close(state.ticket)) throw core.BridgeVaultCreationError.commitUncertain;
    states.remove(flow);
  }

  Future<core.BridgeCreationSubmission> submit({
    required BigInt flow, required String title, required String password,
    required FutureOr<core.BridgeCreationScopeReply> Function(String, String) open,
    required FutureOr<core.BridgeCreationScopeReply> Function(BigInt, BigInt, String, core.BridgeCreationGrantSource) renew,
    required FutureOr<core.BridgeCreatedLocationReply> Function(core.BridgeVaultCreationReceipt, String) activate,
    required FutureOr<bool> Function(String) close,
    required FutureOr<bool> Function() isCurrent,
  }) async {
    final state = states[flow]!;
    if (state.retirementUnconfirmed) {
      return const core.BridgeCreationSubmission(
        outcome: core.BridgeCreationOutcome.checkDestination,
        error: 'creation_retirement_unconfirmed',
      );
    }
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
      if (await close(state.ticket)) {
        state.receipt = null;
      } else {
        error = 'creation_retirement_unconfirmed';
        location = null;
        state.retirementUnconfirmed = true;
      }
      state.conflict = error == 'core_10';
    }
    return core.BridgeCreationSubmission(location: location, outcome: location != null ? core.BridgeCreationOutcome.opened : outcome(flow, error), error: error);
  }
}

class SyntheticCreationForm implements core.BridgeCreationForm {
  SyntheticCreationForm(this.api, this.flows);

  final RustLibApi api;
  final SyntheticCreationFlows flows;
  core.BridgeCreationFormAttempt? _attempt;
  final _pending = <BigInt>{};
  bool _closed = false;
  core.BridgeCreationOutcome? _terminal;

  @override
  void withdraw({required bool shuttingDown}) {
    _closed |= shuttingDown;
    final attempt = _attempt;
    _attempt = null;
    if (attempt == null) return;
    api.crateApiCloseDocumentHost(hostHandle: attempt.host);
    _pending.add(attempt.flow);
  }

  @override
  Future<void> finish({required FutureOr<bool> Function(String) release}) async {
    withdraw(shuttingDown: false);
    await _drain(release);
  }

  Future<void> _drain(FutureOr<bool> Function(String) release) async {
    for (final flow in _pending.toList()) {
      await flows.close(flow, release);
      _pending.remove(flow);
    }
  }

  @override
  Future<core.BridgeCreationOutcome?> run({
    required bool canResume,
    required FutureOr<String?> Function() transfer,
    required FutureOr<core.BridgeCreationFormSelection?> Function(bool) prepare,
    required FutureOr<core.BridgeCreationOutcome> Function(core.BridgeCreationFormAttempt) submit,
    required FutureOr<bool> Function(String) release,
    required FutureOr<bool> Function() isCurrent,
  }) async {
    if (_closed || !await isCurrent()) return null;
    if (_terminal != null) {
      await finish(release: release);
      return !_closed && await isCurrent() ? _terminal : null;
    }
    if (!canResume && _attempt != null && flows.outcome(_attempt!.flow, null) == core.BridgeCreationOutcome.openCreated) {
      _terminal = core.BridgeCreationOutcome.createdNeedsOpen;
      await finish(release: release);
      return !_closed && await isCurrent() ? _terminal : null;
    }
    final resume = canResume && _attempt != null;
    if (!resume) withdraw(shuttingDown: false);
    await _drain(release);
    if (_closed || !await isCurrent()) return null;
    final prepared = await prepare(resume);
    if (prepared == null || _closed || !await isCurrent()) return null;
    if (prepared.failure != null) {
      final outcome = flows.outcome(_attempt?.flow, prepared.failure);
      if (outcome == core.BridgeCreationOutcome.checkDestination) _terminal = outcome;
      if (outcome != core.BridgeCreationOutcome.openCreated &&
          outcome != core.BridgeCreationOutcome.retrySameDestination) {
        await finish(release: release);
      }
      return !_closed && await isCurrent() ? outcome : null;
    }
    final host = _attempt?.host ?? api.crateApiCreateDocumentHost();
    final attempt = _attempt ??= core.BridgeCreationFormAttempt(
      host: host,
      flow: flows.start(host, prepared.selection),
      selection: prepared.selection,
    );
    final result = await submit(attempt);
    final live = !_closed && await isCurrent();
    if (result == core.BridgeCreationOutcome.checkDestination) _terminal = result;
    if (!live || !const {
      core.BridgeCreationOutcome.opened,
      core.BridgeCreationOutcome.openCreated,
      core.BridgeCreationOutcome.retrySameDestination,
    }.contains(result)) {
      await finish(release: release);
    }
    if (!live) return null;
    if (result != core.BridgeCreationOutcome.opened) {
      return !_closed && await isCurrent() ? result : null;
    }
    _terminal = core.BridgeCreationOutcome.createdNeedsOpen;
    final issue = await transfer();
    await finish(release: release);
    if (_closed) return null;
    return _terminal = switch (issue) {
      null => core.BridgeCreationOutcome.opened,
      'retirementUnconfirmed' || 'creation_retirement_unconfirmed' || 'core_15' =>
        core.BridgeCreationOutcome.checkDestination,
      _ => core.BridgeCreationOutcome.createdNeedsOpen,
    };
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _State {
  _State(this.host, this.selection, this.ticket);
  final BigInt? host;
  final String? selection;
  final String ticket;
  core.BridgeVaultCreationReceipt? receipt;
  bool conflict = false;
  bool retirementUnconfirmed = false;
}
