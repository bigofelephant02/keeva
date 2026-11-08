import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keeplune/bridge/recovery_cleanup.dart';
import 'package:keeplune/platform/recovery_directory_access.dart';
import 'package:keeplune/src/rust/api.dart' as frb;
import 'package:keeplune/src/rust/frb_generated.dart';

import 'flutter_test_config.dart';

class CleanupApi extends SyntheticRustApi {
  int calls = 0;
  Object? error;
  Future<void> Function()? during;
  frb.BridgeRecoveryCleanupResult? result;
  @override
  Future<frb.BridgeRecoveryCleanupResult> crateApiCleanupSavedRecovery({
    required BigInt hostHandle,
    required BigInt sourceHandle,
    required BigInt registration,
  }) async {
    calls++;
    expect(hostHandle, BigInt.from(2));
    expect(sourceHandle, BigInt.from(3));
    expect(registration, BigInt.from(4));
    await during?.call();
    if (error != null) throw error!;
    return result ??
        frb.BridgeRecoveryCleanupResult(
          host: hostHandle,
          source: sourceHandle,
          registration: registration,
          sourceEpoch: BigInt.from(6),
        );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('dev.keeplune/core');
  late CleanupApi api;
  late bool current;
  late int prepares, closes;
  late Map<String, dynamic> scope;
  setUp(() {
    api = CleanupApi();
    RustLib.dispose();
    RustLib.initMock(api: api);
    current = true;
    prepares = 0;
    closes = 0;
    scope = {
      'host': 2,
      'source': 3,
      'registration': 4,
      'selection': 'synthetic',
    };
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          switch (call.method) {
            case 'prepareCleanupRecoveryScope':
              prepares++;
              expect(call.arguments, {'selection': 'synthetic'});
              return scope;
            case 'closeCleanupRecoveryScope':
              closes++;
              expect(call.arguments, {'registration': 4});
              return true;
            default:
              fail('No legacy business/password call: ${call.method}');
          }
        });
  });
  tearDown(
    () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null),
  );
  Future<void> cleanup() => cleanupSavedRecovery(
    selection: 'synthetic',
    access: const ChannelRecoveryDirectoryAccess(channel).borrowCleanup,
    isCurrent: () => current,
  );
  Matcher code(String value) =>
      throwsA(isA<PlatformException>().having((e) => e.code, 'code', value));
  test(
    'typed cleanup borrows only opaque capability and always withdraws it',
    () async {
      await cleanup();
      expect(api.calls, 1);
      expect(prepares, 1);
      expect(closes, 1);
    },
  );
  test('stale caller never obtains authority', () async {
    current = false;
    await expectLater(cleanup(), code('core_4'));
    expect(prepares, 0);
    expect(api.calls, 0);
  });
  test(
    'a different selection rejects before Rust and closes exact capability',
    () async {
      scope['selection'] = 'new-source';
      await expectLater(cleanup(), code('core_4'));
      expect(api.calls, 0);
      expect(closes, 1);
    },
  );
  test(
    'malformed scope withdraws its exact known registration without dispatch',
    () async {
      scope.remove('host');
      await expectLater(cleanup(), code('core_1'));
      expect(api.calls, 0);
      expect(closes, 1);
    },
  );
  test('late receipt cannot advance into password unlock', () async {
    api.during = () async {
      current = false;
    };
    await expectLater(cleanup(), code('core_15'));
    expect(api.calls, 1);
    expect(closes, 1);
  });
  test('wrong receipt does not look successful', () async {
    api.result = frb.BridgeRecoveryCleanupResult(
      host: BigInt.from(2),
      source: BigInt.from(99),
      registration: BigInt.from(4),
      sourceEpoch: BigInt.from(6),
    );
    await expectLater(cleanup(), code('core_15'));
    expect(closes, 1);
  });
  for (final entry in {
    frb.BridgeRecoveryCleanupError.conflict: 'core_10',
    frb.BridgeRecoveryCleanupError.storageUnavailable: 'core_13',
    frb.BridgeRecoveryCleanupError.commitUncertain: 'core_15',
    frb.BridgeRecoveryCleanupError.internal: 'core_15',
  }.entries) {
    test(
      '${entry.key.name} does not retry or expose implementation detail',
      () async {
        api.error = entry.key;
        await expectLater(cleanup(), code(entry.value));
        expect(api.calls, 1);
        expect(closes, 1);
      },
    );
  }
  test('untyped post-dispatch failure is uncertain', () async {
    api.error = PlatformException(
      code: 'private',
      message: 'private diagnostic',
    );
    await expectLater(cleanup(), code('core_15'));
    expect(closes, 1);
  });
}
