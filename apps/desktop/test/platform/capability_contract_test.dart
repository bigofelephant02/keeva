import 'package:flutter_test/flutter_test.dart';
import 'package:keeplune/platform/capabilities.dart';

import 'fake_platform.dart';

/// Platform-independent capability contracts. Every implementation must pass
/// [runCapabilityContracts]; a new platform reads only the capability list and
/// these tests.
void runCapabilityContracts(String name, PlatformCapabilities Function() create) {
  group('$name capability contract', () {
    late PlatformCapabilities p;
    setUp(() => p = create());

    test('every capability answers with a typed outcome', () async {
      for (final c in Capability.values) {
        final outcome = await p.invoke(c, const {'handle': -1, 'reference': 'x', 'account': 'a', 'token': -1, 'url': 'https://example.invalid', 'path': '/x', 'text': 't', 'secret': <int>[], 'bytes': <int>[], 'mode': 'read'});
        expect(outcome, isA<CapabilityOutcome>(), reason: c.name);
      }
    });

    test('unknown handles fail without side effects', () async {
      for (final c in [Capability.endAccess, Capability.releaseReference, Capability.openFd, Capability.fileIdentity]) {
        final outcome = await p.invoke(c, const {'handle': 987654, 'mode': 'read'});
        expect(outcome, anyOf(isA<CapabilityFailed>(), isA<CapabilityUnimplemented>()), reason: c.name);
      }
    });

    test('clipboardClearIfToken clears only its own write', () async {
      final first = await p.invoke(Capability.clipboardWrite, const {'text': 'a'});
      if (first is CapabilityUnimplemented) return;
      final firstToken = ((first as CapabilityOk).value as Map)['token'];
      final second = await p.invoke(Capability.clipboardWrite, const {'text': 'b'}) as CapabilityOk;
      final secondToken = (second.value as Map)['token'];
      expect(await p.invoke(Capability.clipboardClearIfToken, {'token': firstToken}), isA<CapabilityOk>().having((o) => (o.value as Map)['cleared'], 'cleared', false));
      expect(await p.invoke(Capability.clipboardClearIfToken, {'token': secondToken}), isA<CapabilityOk>().having((o) => (o.value as Map)['cleared'], 'cleared', true));
    });

    test('keychain round trip and delete', () async {
      final put = await p.invoke(Capability.keychainPut, const {'account': 'k', 'secret': [1, 2]});
      if (put is CapabilityUnimplemented) return;
      expect(await p.invoke(Capability.keychainGet, const {'account': 'k'}), isA<CapabilityOk>());
      await p.invoke(Capability.keychainDelete, const {'account': 'k'});
      expect(await p.invoke(Capability.keychainGet, const {'account': 'k'}), isA<CapabilityFailed>());
    });
  });
}

/// Stand-in for Rust's runtime: one flow, opaque tokens, staleness decided
/// here only. Mirrors crates/vault_native/src/effect.rs semantics.
class _ScriptedCore implements EffectCore {
  final List<Map<String, Object?>> results = [];
  int _id = 0;
  Map<String, Object?> _effects(List<(String, Map<String, Object?>)> list) => {
        'kind': 'effects',
        'effects': [
          for (final (c, a) in list) {'id': ++_id, 'capability': c, 'args': a, 'token': 'opaque-$_id'},
        ],
      };

  @override
  Future<Map<String, Object?>> submitIntent(Map<String, Object?> intent) async =>
      _effects([('beginAccess', {'path': '/v'}), ('clipboardWrite', {'text': 's'})]);

  @override
  Future<Map<String, Object?>> completeEffect(Map<String, Object?> result) async {
    results.add(result);
    final outcome = result['outcome'] as Map;
    if (outcome['kind'] == 'ok' && (outcome['value'] as Map?)?['handle'] != null && results.length <= 2) {
      return _effects([('endAccess', {'handle': (outcome['value'] as Map)['handle']})]);
    }
    return {'kind': 'done', 'value': {'ok': true}};
  }
}

void main() {
  runCapabilityContracts('FakePlatform', FakePlatform.new);

  group('EffectExecutor', () {
    test('runs every effect, echoes tokens unchanged, releases handles', () async {
      final core = _ScriptedCore();
      final platform = FakePlatform();
      final step = await EffectExecutor(core, platform).submit('probe');
      expect(step['kind'], 'done');
      expect(core.results.map((r) => r['token']), containsAll(['opaque-1', 'opaque-2', 'opaque-3']));
      for (final r in core.results) {
        expect(r['token'], 'opaque-${r['id']}');
      }
      expect(platform.openHandles, 0);
    });

    test('unknown capability is reported unimplemented, not skipped', () async {
      final core = _UnknownCore();
      await EffectExecutor(core, FakePlatform()).submit('x');
      expect((core.result!['outcome'] as Map)['kind'], 'unimplemented');
    });
  });
}

class _UnknownCore implements EffectCore {
  Map<String, Object?>? result;
  @override
  Future<Map<String, Object?>> submitIntent(Map<String, Object?> intent) async => {
        'kind': 'effects',
        'effects': [
          {'id': 1, 'capability': 'teleport', 'args': {}, 'token': 't'},
        ],
      };
  @override
  Future<Map<String, Object?>> completeEffect(Map<String, Object?> r) async {
    result = r;
    return {'kind': 'idle'};
  }
}
