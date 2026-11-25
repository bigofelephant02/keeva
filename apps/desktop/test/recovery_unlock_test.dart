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
        String? restoreTicket;
        var cancelledUnknown = 0;
        final calls = <MethodCall>[];
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, (call) async {
              calls.add(call);
              switch (call.method) {
                case 'prepareRestoreUnlock':
                  final args = call.arguments as Map;
                  expect(args['selection'], 'synthetic');
                  restoreTicket = args['attempt'] as String;
                  return {
                    'host': 2,
                    'source': 1,
                    'selection': 'synthetic',
                    'requestEditable': true,
                    'ticket': restoreTicket,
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
                  expect(args.containsKey('editable'), false);
                  expect(args['registration'], 55);
                  expect(args['writer'], 19);
                  expect(args['authority'], 23);
                  expect(args.containsKey('vaultName'), false);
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
                    'ticket': restoreTicket,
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
        final result = unlockVaultForRecovery(
          access: ChannelVaultUnlockAccess(channel).ports,
          selection: 'synthetic',
          password: 'synthetic-only',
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
            cleanup && mode != 'wrong-registration' ? 1 : 0,
          );
          expect(
            calls.where((c) => c.method == 'revokeUnlocked').length,
            cleanup ? 1 : 0,
          );
          if (mode == 'wrong-registration') {
            expect(calls.where((c) => c.method == 'abandonUnlock').length, 1);
          }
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
  test('malformed recovery grant closes by the caller-owned attempt', () async {
    String? attempt;
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      final arguments = call.arguments as Map;
      switch (call.method) {
        case 'prepareRestoreUnlock':
          attempt = arguments['attempt'] as String;
          return {'selection': 'synthetic', 'ticket': attempt, 'registration': 55};
        case 'endRestoreUnlockScope':
          expect(attempt, isNotNull);
          expect(arguments, {
            'selection': 'synthetic',
            'ticket': attempt,
          });
          return true;
        default:
          fail('Malformed scope must not reach authentication');
      }
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    await expectLater(
      unlockVaultForRecovery(
        access: ChannelVaultUnlockAccess(channel).ports,
        selection: 'synthetic',
        password: 'synthetic-only',
        isCurrent: () => true,
      ),
      throwsA(isA<PlatformException>().having((error) => error.code, 'code', 'invalid')),
    );
  });

  test(
    'ending a successful restore scope cannot close a later Native session',
    () async {
      var laterSession = false;
      String? restoreTicket;
      final calls = <MethodCall>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            calls.add(call);
            switch (call.method) {
              case 'prepareRestoreUnlock':
                restoreTicket = (call.arguments as Map)['attempt'] as String;
                return {
                  'host': 2,
                  'source': 1,
                  'selection': 'synthetic',
                  'requestEditable': true,
                  'ticket': restoreTicket,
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
                  'ticket': restoreTicket,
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
      final result = await unlockVaultForRecovery(
        access: ChannelVaultUnlockAccess(channel).ports,
        selection: 'synthetic',
        password: 'synthetic-only',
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
    await abandonVaultUnlockReceipt(
      const VaultUnlockReceipt(
        BridgeUnlockState(host: 2, handle: 7, epoch: 4, editable: true, selection: 'synthetic'),
        writer: 19,
      ),
      revokePresentation: (receipt) =>
          revokePlatformVaultUnlock(ChannelVaultUnlockAccess(channel), receipt),
    );
    expect(calls.map((c) => c.method), [
      'abandonRecoveryUnlock',
      'abandonUnlock',
      'revokeUnlocked',
    ]);
  });
}
