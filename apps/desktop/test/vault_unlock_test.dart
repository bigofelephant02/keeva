import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keeplune/bridge/vault_unlock.dart';

import 'editing_test.dart' show SyntheticCore, prepare;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('dev.keeplune/core');
  // SyntheticRustApi also uses the product channel to simulate Rust only in tests.
  // Its legacy "unlock" call is not a product platform fallback.
  for (final mode in [
    'success',
    'empty-password',
    'bad-scope',
    'foreign-session',
    'readonly-mismatch',
    'late-rust',
    'late-platform',
    'platform-refused',
    'invalid-database',
    'transport-shape',
    'authentication',
  ]) {
    test(
      'typed unlock $mode keeps capability and session publication separate',
      () async {
        var current = true;
        final calls = <MethodCall>[];
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, (call) async {
              calls.add(call);
              switch (call.method) {
                case 'prepareUnlock':
                  expect((call.arguments as Map).keys, ['selection']);
                  return {
                    'host': 2,
                    'source': 1,
                    'selection': mode == 'bad-scope'
                        ? 'another-source'
                        : 'synthetic',
                    'ticket': 'test-ticket',
                    'requestEditable': mode != 'readonly-mismatch',
                  };
                case 'testUnlockSelection':
                  return {'selection': 'synthetic'};
                case 'unlock':
                  expect(
                    (call.arguments as Map)['password'],
                    mode == 'empty-password' ? '' : 'synthetic-only',
                  );
                  if (mode == 'authentication')
                    throw PlatformException(
                      code: 'core_5',
                      message: 'internal decoder detail',
                    );
                  if (mode == 'late-rust') current = false;
                  if (mode == 'invalid-database') return null;
                  return {
                    'host': mode == 'foreign-session' ? 3 : 2,
                    'handle': mode == 'transport-shape'
                        ? 'unexpected transport data'
                        : 7,
                    'epoch': 4,
                    'editable': true,
                    'vaultName': 'Synthetic',
                  };
                case 'activateUnlocked':
                  expect(
                    (call.arguments as Map).containsKey('password'),
                    false,
                  );
                  expect((call.arguments as Map)['ticket'], 'test-ticket');
                  if (mode == 'late-platform') current = false;
                  return mode != 'platform-refused';
                case 'abandonUnlock':
                  expect(call.arguments, {'host': 2, 'handle': 7, 'epoch': 4});
                  return null;
              }
              return null;
            });
        addTearDown(
          () => TestDefaultBinaryMessengerBinding
              .instance
              .defaultBinaryMessenger
              .setMockMethodCallHandler(channel, null),
        );
        final future = unlockSelectedVault(
          channel: channel,
          selection: 'synthetic',
          password: mode == 'empty-password' ? '' : 'synthetic-only',
          isCurrent: () => current,
        );
        if (mode == 'success' || mode == 'empty-password') {
          final result = await future;
          expect(result['handle'], 7);
          expect(result['vaultName'], 'Synthetic');
          expect(calls.where((c) => c.method == 'abandonUnlock'), isEmpty);
        } else {
          await expectLater(
            future,
            throwsA(
              isA<PlatformException>().having(
                (error) => error.message,
                'safe message',
                mode == 'transport-shape'
                    ? equals('无法解锁密码库，请重试')
                    : mode == 'authentication'
                    ? equals('无法验证主密码。请检查密码；当前版本暂不支持需要密钥文件的密码库。')
                    : isNotNull,
              ),
            ),
          );
          final shouldClose = {
            'readonly-mismatch',
            'late-rust',
            'late-platform',
            'platform-refused',
          }.contains(mode);
          expect(
            calls.where((c) => c.method == 'abandonUnlock').length,
            shouldClose ? 1 : 0,
          );
          expect(
            calls.where((c) => c.method == 'revokeUnlocked').length,
            shouldClose ? 1 : 0,
          );
          if ({
            'bad-scope',
            'foreign-session',
            'readonly-mismatch',
            'late-rust',
            'invalid-database',
          }.contains(mode)) {
            expect(calls.where((c) => c.method == 'activateUnlocked'), isEmpty);
          }
        }
      },
    );
  }
  testWidgets(
    'first authoritative read failure revokes accepted result and can retry',
    (tester) async {
      final core = SyntheticCore()..failEditingStateRead = true;
      await prepare(tester, core, selectEntry: false);
      expect(core.abandonedUnlocks, 1);
      expect(core.revokedUnlocks, 1);
      expect(find.byKey(const Key('unlock')), findsOneWidget);
      expect(find.text('Synthetic title'), findsNothing);
      core.failEditingStateRead = false;
      await tester.enterText(
        find.byKey(const Key('password')),
        'synthetic-only',
      );
      await tester.tap(find.byKey(const Key('unlock')));
      await tester.pumpAndSettle();
      expect(find.text('Synthetic title'), findsOneWidget);
      expect(core.unlocks, 2);
      expect(core.abandonedUnlocks, 1);
      expect(core.revokedUnlocks, 1);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
