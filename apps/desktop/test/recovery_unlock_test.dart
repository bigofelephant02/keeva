import 'package:keeplune/bridge/editing_state.dart';
import 'package:keeplune/platform/vault_unlock_access.dart';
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
    'conflict',
    'reply-lost',
    'late-rust',
    'late-platform',
    'foreign-host',
    'wrong-registration',
    'platform-refused',
  ]) {
    test(
      'typed recovery $mode preserves scoped ownership without a password platform call',
      () async {
        var current = true, pendingRestore = false;
        var cancelledUnknown = 0;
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
                  if (mode == 'conflict')
                    throw PlatformException(code: 'core_10');
                  pendingRestore = true;
                  if (mode == 'reply-lost')
                    throw PlatformException(code: 'reply_lost');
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
                  if (mode != 'platform-refused') pendingRestore = false;
                  return mode != 'platform-refused';
                case 'abandonRecoveryUnlock':
                  expect(call.arguments, {
                    'host': 2,
                    'handle': 7,
                    'epoch': 4,
                    'writer': 19,
                  });
                  return null;
                case 'endRestoreUnlockScope':
                  expect(call.arguments, {
                    'selection': 'synthetic',
                    'ticket': 'restore-ticket',
                    'registration': 55,
                  });
                  if (pendingRestore) {
                    cancelledUnknown++;
                    pendingRestore = false;
                  }
                  return true;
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
          access: ChannelVaultUnlockAccess(channel),
          selection: 'synthetic',
          password: 'synthetic-only',
          restore: true,
          isCurrent: () => current,
        );
        if (mode == 'success') {
          final value = await result;
          expect(value.writer, 19);
          expect(value.vaultName, 'Recovered Synthetic');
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
        expect(
          calls.where((c) => c.method == 'endRestoreUnlockScope').length,
          1,
        );
        if (mode == 'reply-lost') {
          expect(cancelledUnknown, 1);
          expect(pendingRestore, false);
          expect(calls.where((c) => c.method == 'activateUnlocked'), isEmpty);
          expect(
            calls.where((c) => c.method == 'abandonRecoveryUnlock'),
            isEmpty,
          );
        }
        expect(calls.where((c) => c.method == 'restoreUnlock'), isEmpty);
      },
    );
  }
  test(
    'ending a successful restore scope cannot close a later Native session',
    () async {
      var laterSession = false;
      final calls = <MethodCall>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            calls.add(call);
            switch (call.method) {
              case 'prepareRestoreUnlock':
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
                return {
                  'host': 2,
                  'handle': 7,
                  'epoch': 4,
                  'writer': 19,
                  'authority': 23,
                };
              case 'activateUnlocked':
                return true;
              case 'endRestoreUnlockScope':
                laterSession = true;
                expect(call.arguments, {
                  'selection': 'synthetic',
                  'ticket': 'restore-ticket',
                  'registration': 55,
                });
                return false;
              default:
                fail('Successful restore must not abandon any session');
            }
          });
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null),
      );
      final result = await unlockSelectedVault(
        access: ChannelVaultUnlockAccess(channel),
        selection: 'synthetic',
        password: 'synthetic-only',
        restore: true,
        isCurrent: () => true,
      );
      expect(result.session.handle, 7);
      expect(laterSession, true);
      expect(calls.where((call) => call.method == 'abandonUnlock'), isEmpty);
    },
  );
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
    await revokeVaultUnlockResult(
      ChannelVaultUnlockAccess(channel),
      const VaultUnlockReceipt(
        BridgeUnlockState(host: 2, handle: 7, epoch: 4, editable: true, selection: 'synthetic'),
        writer: 19,
      ),
    );
    expect(calls.map((c) => c.method), [
      'abandonRecoveryUnlock',
      'abandonUnlock',
      'revokeUnlocked',
    ]);
  });
}
