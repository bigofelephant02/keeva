import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keeplune/bridge/editing_state.dart';
import 'package:keeplune/bridge/vault_settings.dart';
import 'package:keeplune/main.dart' show coreChannel;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const session = BridgeUnlockState(
    host: 41,
    handle: 9,
    epoch: 3,
    editable: false,
    selection: 'synthetic-selection',
  );
  late Map<String, dynamic> response;
  late List<MethodCall> calls;
  String? failure;
  setUp(() {
    response = {
      'epoch': 3,
      'revision': 7,
      'name': 'Synthetic 库',
      'history_max_items': null,
      'history_max_size': 9007199254740993,
      'recycle_bin_enabled': false,
      'recycle_bin_group': 'synthetic-bin',
    };
    calls = [];
    failure = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(coreChannel, (call) async {
          calls.add(call);
          expect(call.method, 'syntheticVaultSettings');
          if (failure != null)
            throw PlatformException(
              code: failure!,
              message: 'synthetic private diagnostic',
            );
          return response;
        });
  });
  tearDown(
    () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(coreChannel, null),
  );

  test('typed settings keep exact large limits, missing values, metadata and requesting session', () async {
    final result = await readVaultSettings(session);
    expect(calls.single.arguments, {'host': 41, 'handle': 9, 'epoch': 3});
    expect(result.revision, 7);
    expect(result.name, 'Synthetic 库');
    expect(result.historyMaxItems, isNull);
    expect(result.historyMaxSize, BigInt.parse('9007199254740993'));
    expect(result.recycleBinEnabled, isFalse);
    expect(result.recycleBinGroup, 'synthetic-bin');
    expect(result.matches(session), isTrue);
    expect(
      result.matches(
        const BridgeUnlockState(
          host: 42,
          handle: 9,
          epoch: 3,
          editable: false,
          selection: 'synthetic-selection',
        ),
      ),
      isFalse,
    );
    expect(
      result.matches(
        const BridgeUnlockState(
          host: 41,
          handle: 10,
          epoch: 3,
          editable: false,
          selection: 'synthetic-selection',
        ),
      ),
      isFalse,
    );
    expect(
      result.matches(
        const BridgeUnlockState(
          host: 41,
          handle: 9,
          epoch: 4,
          editable: false,
          selection: 'synthetic-selection',
        ),
      ),
      isFalse,
    );
    expect(
      result.matches(
        const BridgeUnlockState(
          host: 41,
          handle: 9,
          epoch: 3,
          editable: false,
          selection: 'other-source',
        ),
      ),
      isFalse,
    );
  });
  for (final limit in [null, -1, 0, 7, 0x7fffffffffffffff]) {
    test('signed history limit is not defaulted or rounded: $limit', () async {
      response['history_max_items'] = limit;
      response['history_max_size'] = limit;
      final result = await readVaultSettings(session);
      expect(result.historyMaxItems, limit == null ? null : BigInt.from(limit));
      expect(result.historyMaxSize, limit == null ? null : BigInt.from(limit));
    });
  }
  test('an epoch-mismatched response is rejected', () async {
    response['epoch'] = 4;
    await expectLater(
      readVaultSettings(session),
      throwsA(
        isA<PlatformException>().having((e) => e.code, 'code', 'staleEpoch'),
      ),
    );
    expect(calls.length, 1);
  });
  test('invalid revision is rejected without a legacy retry', () async {
    response['revision'] = -1;
    await expectLater(
      readVaultSettings(session),
      throwsA(
        isA<PlatformException>().having(
          (e) => e.code,
          'code',
          'invalid_projection',
        ),
      ),
    );
    expect(calls.length, 1);
  });
  for (final kind in ['platform', 'state']) {
    test(
      'unexpected $kind transport failure is sanitized without retry',
      () async {
        response['synthetic_transport_failure'] = kind;
        await expectLater(
          readVaultSettings(session),
          throwsA(
            isA<PlatformException>()
                .having((e) => e.code, 'code', 'bridge_unavailable')
                .having(
                  (e) => e.message,
                  'message',
                  isNot(contains('synthetic private diagnostic')),
                ),
          ),
        );
        expect(calls.length, 1);
      },
    );
  }
  for (final code in ['locked', 'staleEpoch', 'conflict', 'internal']) {
    test('typed $code errors are localized and not retried', () async {
      failure = code;
      await expectLater(
        readVaultSettings(session),
        throwsA(
          isA<PlatformException>()
              .having((e) => e.code, 'code', code)
              .having(
                (e) => e.message,
                'message',
                isNot(contains('synthetic private diagnostic')),
              ),
        ),
      );
      expect(calls.length, 1);
    });
  }
}
