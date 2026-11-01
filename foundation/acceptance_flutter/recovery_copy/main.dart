// Independent acceptance entrypoint, never imported by the product target.
// Uses the real Rust/Native implementation and the unchanged product widgets.
// A private HOME control file arms one named scenario; faults are transport
// boundaries or external-IO gates, not mock business responses or product UI.
//
// control.json: {"marker":"KEEPLUNE_SYNTHETIC_RECOVERY_COPY_PROBE_V1",
//   "scenario":"detached-ack-1","mode":"run_ack_lost",
//   "family":"recovery","armed":true}
// Gates publish ready-<scenario>.json and await release-<scenario>.json with the
// same marker/scenario for at most 60 seconds. Use a fresh scenario name per run.
// family is recovery (default), copy, or backup. Backup has no separate finish.
// observe records safe call counts without a fault. run_and_reconcile_ack_lost
// drops two genuine Created responses (create, then first reconciliation); its
// consumed file persists drops=1/complete=false, then drops=2/complete=true.
// HOME must resolve to the copy77 helper sandbox; there is no real-user fallback.
// Reports contain no task arguments, credentials, tokens or decrypted models.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart';
import 'package:keeplune/bridge_bootstrap.dart';
import 'package:keeplune/main.dart' as product;
import 'package:keeplune/protected_clipboard.dart';
import 'package:keeplune/src/rust/api.dart' as frb;
import 'package:keeplune/src/rust/frb_generated.dart';

const _marker = 'KEEPLUNE_SYNTHETIC_RECOVERY_COPY_PROBE_V1';
const _modes = {
  'observe',
  'run_ack_lost',
  'run_and_reconcile_ack_lost',
  'finish_ack_lost',
  'finish_before_gate',
  'run_before_gate',
  'open_before_gate',
  'lock_before_run',
  'lock_after_run',
};

class _Family {
  const _Family(this.prepare, this.run, this.finish);
  final String prepare, run;
  final String? finish;
  bool contains(String name) =>
      name == prepare || name == run || name == finish;
}

const _families = {
  'recovery': _Family(
    'prepare_recovery_copy',
    'run_recovery_copy',
    'finish_recovery_copy',
  ),
  'copy': _Family(
    'prepare_session_copy',
    'run_session_copy',
    'finish_session_copy',
  ),
  'backup': _Family('prepare_manual_backup', 'run_manual_backup', null),
};
const _maximumControlBytes = 4096;

class _ProbeTransportFailure implements Exception {
  const _ProbeTransportFailure();
}

class _Control {
  const _Control(this.scenario, this.mode, this.family);
  final String scenario, mode, family;
  _Family get methods => _families[family]!;
}

class _Scenario {
  _Scenario(this.control);
  final _Control control;
  bool consumed = false;
  int dropCount = 0;
  Future<void> initialized = Future<void>.value();
  final counts = <String, int>{
    'auth': 0,
    'prepare': 0,
    'drop': 0,
    'run': 0,
    'reconcile': 0,
    'finish': 0,
  };
  final events = <Map<String, Object?>>[];
}

class RecoveryCopyProbeHandler extends BaseHandler {
  RecoveryCopyProbeHandler(this.root);
  final Directory root;
  final _scenarios = <String, _Scenario>{};
  Future<void> _writing = Future<void>.value();

  File _file(String name) => File('${root.path}/$name');

  Future<Map<String, dynamic>?> _readObject(File file) async {
    try {
      if (!await file.exists() || await file.length() > _maximumControlBytes) {
        return null;
      }
      final value = jsonDecode(await file.readAsString());
      return value is Map<String, dynamic> ? value : null;
    } catch (_) {
      return null;
    }
  }

  Future<_Scenario?> _control() async {
    final value = await _readObject(_file('control.json'));
    if (value == null || value['marker'] != _marker || value['armed'] != true) {
      return null;
    }
    final scenario = value['scenario'], mode = value['mode'];
    final family = value['family'] ?? 'recovery';
    if (scenario is! String ||
        !RegExp(r'^[A-Za-z0-9][A-Za-z0-9_-]{0,63}$').hasMatch(scenario) ||
        mode is! String ||
        !_modes.contains(mode) ||
        family is! String ||
        !_families.containsKey(family)) {
      return null;
    }
    final previous = _scenarios[scenario];
    // A scenario cannot change its meaning after an operation has begun.
    if (previous != null) {
      await previous.initialized;
      return previous.control.mode == mode && previous.control.family == family
          ? previous
          : null;
    }
    if (_scenarios.length >= 64) return null;
    final state = _Scenario(_Control(scenario, mode, family));
    // Consumption persists through helper restart; no accidental second fault.
    state.initialized = (() async {
      final file = _file('consumed-$scenario.json');
      if (!await file.exists()) return;
      final saved = await _readObject(file);
      // A malformed or foreign consumption marker fails closed: never reinject.
      if (saved == null ||
          saved['marker'] != _marker ||
          saved['scenario'] != scenario ||
          saved['mode'] != mode ||
          (saved['family'] ?? 'recovery') != family) {
        state.consumed = true;
        return;
      }
      final drops = saved['drops'];
      if (mode == 'run_and_reconcile_ack_lost' && drops != 1 && drops != 2) {
        state.consumed = true;
        return;
      }
      state.dropCount = drops is int && drops >= 0 && drops <= 2 ? drops : 0;
      state.counts['drop'] = state.dropCount;
      state.consumed =
          mode != 'run_and_reconcile_ack_lost' ||
          saved['complete'] != false ||
          state.dropCount >= 2;
    })();
    _scenarios[scenario] = state;
    await state.initialized;
    return state;
  }

  Future<void> _writeObject(File file, Map<String, Object?> value) {
    // Freeze a safe snapshot before queueing; parallel task completions must
    // not interleave truncation/write operations in one machine-readable file.
    final encoded = '${jsonEncode(value)}\n';
    final write = _writing.then((_) async {
      await root.create(recursive: true);
      await file.writeAsString(encoded, flush: true);
    });
    _writing = write.catchError((Object _) {});
    return write;
  }

  Future<void> _event(
    _Scenario state,
    String event,
    String debugName,
    bool? reconcile,
    String outcome,
  ) async {
    if (state.events.length < 128) {
      state.events.add({
        'event': event,
        'debugName': debugName,
        'reconcile': reconcile,
        'outcome': outcome,
      });
    }
    await _writeObject(_file('report-${state.control.scenario}.json'), {
      'marker': _marker,
      'scenario': state.control.scenario,
      'mode': state.control.mode,
      'family': state.control.family,
      'counts': state.counts,
      'events': state.events,
    });
  }

  Future<void> _persistConsumption(
    _Scenario state,
    String debugName,
    bool? reconcile,
  ) => _writeObject(_file('consumed-${state.control.scenario}.json'), {
    'marker': _marker,
    'scenario': state.control.scenario,
    'mode': state.control.mode,
    'family': state.control.family,
    'debugName': debugName,
    'reconcile': reconcile,
    'drops': state.dropCount,
    'complete': state.consumed,
  });

  Future<bool> _consume(
    _Scenario state,
    String debugName,
    bool? reconcile, {
    int drops = 0,
  }) async {
    if (state.consumed) return false;
    // Mutate before await so concurrent completions cannot consume twice.
    state.consumed = true;
    state.dropCount = drops;
    state.counts['drop'] = drops;
    await _persistConsumption(state, debugName, reconcile);
    await _event(state, 'fault_consumed', debugName, reconcile, 'armed');
    return true;
  }

  Future<bool> _dropCreateAndReconcileAck(
    _Scenario state,
    String debugName,
    bool? reconcile,
  ) async {
    if (state.consumed ||
        (state.dropCount == 0 ? reconcile != false : reconcile != true))
      return false;
    state.dropCount += 1;
    state.counts['drop'] = state.dropCount;
    state.consumed = state.dropCount == 2;
    await _persistConsumption(state, debugName, reconcile);
    await _event(
      state,
      'ack_dropped',
      debugName,
      reconcile,
      'drop_${state.dropCount}_of_2',
    );
    if (state.consumed) {
      await _event(
        state,
        'fault_consumed',
        debugName,
        reconcile,
        'dropped_2_of_2',
      );
    }
    return true;
  }

  Future<void> _gate(_Scenario state, String debugName, bool? reconcile) async {
    final scenario = state.control.scenario;
    await _writeObject(_file('ready-$scenario.json'), {
      'marker': _marker,
      'scenario': scenario,
      'mode': state.control.mode,
      'family': state.control.family,
      'debugName': debugName,
      'reconcile': reconcile,
      'ready': true,
    });
    await _event(state, 'gate_ready', debugName, reconcile, 'waiting');
    final watch = Stopwatch()..start();
    while (watch.elapsed < const Duration(seconds: 60)) {
      final release = await _readObject(_file('release-$scenario.json'));
      if (release?['marker'] == _marker && release?['scenario'] == scenario) {
        await _event(state, 'gate_released', debugName, reconcile, 'released');
        return;
      }
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    await _event(state, 'gate_timeout', debugName, reconcile, 'timed_out');
    throw const _ProbeTransportFailure();
  }

  bool? _reconcile<S, E extends Object>(NormalTask<S, E> task, _Family family) {
    // Authentication/prepare arguments, including credentials, are never read.
    if (task.constMeta.debugName != family.run) return null;
    final index = task.constMeta.argNames.indexOf('reconcile');
    if (index < 0 || index >= task.argValues.length) return null;
    final value = task.argValues[index];
    return value is bool ? value : null;
  }

  String _outcome(Object? value, String debugName, _Control control) {
    if (value is frb.BridgeRecoveryCopyResult) {
      return value.outcome == frb.BridgeRecoveryCopyOutcome.created
          ? 'created'
          : 'ready_to_create';
    }
    if (value is frb.BridgeSessionCopyResult) {
      return value.outcome == frb.BridgeSessionCopyOutcome.created
          ? 'created'
          : 'ready_to_create';
    }
    if (value is frb.BridgeManualBackupResult) {
      return value.outcome == frb.BridgeManualBackupOutcome.created
          ? 'created'
          : 'ready_to_create';
    }
    if (debugName == control.methods.finish) return 'finished';
    if (debugName == control.methods.prepare)
      return control.family == 'recovery' ? 'authenticated' : 'prepared';
    return 'returned';
  }

  String _errorOutcome(Object error) {
    if (error is frb.BridgeRecoveryCopyError) return error.name;
    if (error is frb.BridgeSessionCopyError) return error.name;
    if (error is frb.BridgeManualBackupError) return error.name;
    return error is _ProbeTransportFailure
        ? 'injected_transport_loss'
        : 'error';
  }

  Future<void> _lock(_Scenario state, String debugName, bool? reconcile) async {
    // Real Native lock and its normal Flutter event; never a private host-wide
    // C call that bypasses platform presentation or input revocation.
    await product.coreChannel.invokeMethod<void>('lock');
    await _event(state, 'platform_lock', debugName, reconcile, 'requested');
  }

  @override
  Future<S> executeNormal<S, E extends Object>(NormalTask<S, E> task) async {
    final name = task.constMeta.debugName;
    if (!_families.values.any((family) => family.contains(name))) {
      return super.executeNormal(task);
    }
    final state = await _control();
    if (state == null || !state.control.methods.contains(name))
      return super.executeNormal(task);
    final family = state.control.methods;
    final reconcile = _reconcile(task, family);
    final firstCreate = name == family.run && reconcile == false;
    final countKey = name == family.prepare
        ? state.control.family == 'recovery'
              ? 'auth'
              : 'prepare'
        : name == family.finish
        ? 'finish'
        : reconcile == true
        ? 'reconcile'
        : 'run';
    state.counts[countKey] = (state.counts[countKey] ?? 0) + 1;
    await _event(state, 'call', name, reconcile, 'entered');
    final mode = state.control.mode;
    try {
      if (firstCreate &&
          (mode == 'run_before_gate' || mode == 'lock_before_run') &&
          await _consume(state, name, reconcile)) {
        if (mode == 'run_before_gate') {
          await _gate(state, name, reconcile);
        } else {
          await _lock(state, name, reconcile);
        }
      }
      if (name == family.finish &&
          mode == 'finish_before_gate' &&
          await _consume(state, name, reconcile)) {
        await _gate(state, name, reconcile);
      }
      // Genuine generated FFI dispatch and Rust decode, including all Native
      // scope callbacks and real file IO. Never fabricate a success projection.
      final result = await super.executeNormal<S, E>(task);
      final outcome = _outcome(result, name, state.control);
      await _event(state, 'real_return', name, reconcile, outcome);
      if (name == family.run &&
          outcome == 'created' &&
          mode == 'run_and_reconcile_ack_lost' &&
          await _dropCreateAndReconcileAck(state, name, reconcile)) {
        throw const _ProbeTransportFailure();
      }
      if (firstCreate &&
          outcome == 'created' &&
          (mode == 'run_ack_lost' || mode == 'lock_after_run') &&
          await _consume(
            state,
            name,
            reconcile,
            drops: mode == 'run_ack_lost' ? 1 : 0,
          )) {
        if (mode == 'lock_after_run') {
          await _lock(state, name, reconcile);
        } else {
          throw const _ProbeTransportFailure();
        }
      }
      if (name == family.finish &&
          (mode == 'finish_ack_lost' || mode == 'open_before_gate') &&
          await _consume(
            state,
            name,
            reconcile,
            drops: mode == 'finish_ack_lost' ? 1 : 0,
          )) {
        if (mode == 'open_before_gate') {
          await _gate(state, name, reconcile);
        } else {
          throw const _ProbeTransportFailure();
        }
      }
      return result;
    } catch (error) {
      await _event(state, 'call_error', name, reconcile, _errorOutcome(error));
      rethrow;
    }
  }
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  ProtectedClipboardBinding();
  const sandboxSuffix =
      '/Library/Containers/dev.keeplune.recovery.copy77.acceptance/Data';
  final home = Platform.environment['HOME'];
  if (home == null || !home.startsWith('/') || !home.endsWith(sandboxSuffix)) {
    throw StateError(
      'Independent recovery-copy probe requires its isolated sandbox HOME; no user-directory fallback is allowed',
    );
  }
  final String resolvedHome;
  try {
    resolvedHome = await Directory(home).resolveSymbolicLinks();
  } catch (_) {
    throw StateError(
      'Independent recovery-copy probe sandbox HOME cannot be verified',
    );
  }
  if (!resolvedHome.endsWith(sandboxSuffix)) {
    throw StateError(
      'Independent recovery-copy probe HOME resolves outside its isolated sandbox',
    );
  }
  final root = Directory(
    '$resolvedHome/Library/Application Support/KeepluneRecoveryCopyProbe',
  );
  runApp(
    BridgeBootstrap(
      initialize: () async {
        try {
          await RustLib.init(
            handler: RecoveryCopyProbeHandler(root),
            externalLibrary: ExternalLibrary.process(iKnowHowToUseIt: true),
          );
          if (await frb.bridgeAbiVersion() != 2) {
            throw StateError('Unsupported bridge ABI');
          }
        } catch (_) {
          RustLib.dispose();
          rethrow;
        }
      },
      child: const product.KeepluneApp(),
    ),
  );
}

@pragma('vm:entry-point')
void settingsMain() => product.settingsMain();
