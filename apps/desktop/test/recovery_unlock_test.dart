import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keeplune/bridge/vault_unlock.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('dev.keeplune/core');
  for (final mode in [
    'success',
    'authentication',
    'storage',
    'uncertain',
    'late-rust',
    'late-platform',
    'foreign-host',
    'wrong-registration',
    'platform-refused',
  ]) {
    test(
      'typed recovery $mode preserves scoped ownership without a password platform call',
      () async {
        var current = true;
        final calls = <MethodCall>[];
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, (call) async {
              calls.add(call);
              switch (call.method) {
                case 'prepareRestoreUnlock':
                  expect(call.arguments, {'selection': 'synthetic'});
                  return {
                    'host': 2,
                    'source': 1,
                    'selection': 'synthetic',
                    'requestEditable': true,
                    'ticket': 'restore-ticket',
                    'registration': 55,
                  };
                case 'testUnlockSelection':
                  return {'selection': 'synthetic'};
                case 'unlock':
                  // Internal SyntheticRustApi only; no product Native credential call.
                  expect((call.arguments as Map)['restore'], true);
                  if (mode == 'authentication')
                    throw PlatformException(
                      code: 'core_5',
                      message: 'internal authentication detail',
                    );
                  if (mode == 'storage')
                    throw PlatformException(
                      code: 'core_13',
                      message: 'internal file detail',
                    );
                  if (mode == 'uncertain')
                    throw PlatformException(
                      code: 'core_15',
                      message: 'internal transaction detail',
                    );
                  if (mode == 'late-rust') current = false;
                  return {
                    'host': mode == 'foreign-host' ? 3 : 2,
                    'handle': 7,
                    'epoch': 4,
                    'writer': 19,
                    'authority': 23,
                    'registration': mode == 'wrong-registration' ? 56 : 55,
                    'vaultName': 'Recovered Synthetic',
                  };
                case 'activateUnlocked':
                  final args = call.arguments as Map;
                  expect(args.containsKey('password'), false);
                  expect(args.containsKey('unlockAttempt'), false);
                  expect(args['registration'], 55);
                  expect(args['writer'], 19);
                  expect(args['authority'], 23);
                  if (mode == 'late-platform') current = false;
                  return mode != 'platform-refused';
                case 'abandonRecoveryUnlock':
                  expect(call.arguments, {
                    'host': 2,
                    'handle': 7,
                    'epoch': 4,
                    'writer': 19,
                  });
                  return null;
                case 'revokeUnlocked':
                  return true;
              }
              return null;
            });
        addTearDown(
          () => TestDefaultBinaryMessengerBinding
              .instance
              .defaultBinaryMessenger
              .setMockMethodCallHandler(channel, null),
        );
        final result = unlockSelectedVault(
          channel: channel,
          selection: 'synthetic',
          password: 'synthetic-only',
          restore: true,
          isCurrent: () => current,
        );
        if (mode == 'success') {
          final value = await result;
          expect(value['writer'], 19);
          expect(value['vaultName'], 'Recovered Synthetic');
          expect(
            calls.where((c) => c.method == 'abandonRecoveryUnlock'),
            isEmpty,
          );
        } else {
          await expectLater(
            result,
            throwsA(
              isA<PlatformException>().having(
                (e) => e.message,
                'safe message',
                isNot(contains('internal')),
              ),
            ),
          );
          final cleanup = {
            'late-rust',
            'late-platform',
            'wrong-registration',
            'platform-refused',
          }.contains(mode);
          expect(
            calls.where((c) => c.method == 'abandonRecoveryUnlock').length,
            cleanup ? 1 : 0,
          );
          expect(
            calls.where((c) => c.method == 'revokeUnlocked').length,
            cleanup ? 1 : 0,
          );
        }
        expect(calls.where((c) => c.method == 'restoreUnlock'), isEmpty);
      },
    );
  }
  test('recovery cleanup closes exact token even when Native already released writer', () async {
    final calls = <MethodCall>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          calls.add(call);
          if (call.method == 'abandonRecoveryUnlock')
            throw PlatformException(code: 'core_2');
          if (call.method == 'abandonUnlock')
            expect(call.arguments, {'host': 2, 'handle': 7, 'epoch': 4});
          return call.method == 'revokeUnlocked' ? true : null;
        });
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null),
    );
    await revokeVaultUnlockResult(channel, {
      'host': 2,
      'handle': 7,
      'epoch': 4,
      'writer': 19,
      'selection': 'synthetic',
    });
    expect(calls.map((c) => c.method), [
      'abandonRecoveryUnlock',
      'abandonUnlock',
      'revokeUnlocked',
    ]);
  });
}
