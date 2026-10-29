import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keeplune/main.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  for (final mode in ['enabled', 'disabled', 'empty', 'failed', 'manual']) {
    testWidgets('startup recent restoration: $mode', (tester) async {
      var opened = 0, unlocks = 0;
      final delayedPreferences = Completer<Object?>();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(coreChannel, (call) async {
            switch (call.method) {
              case 'preferences':
                if (mode == 'manual') return delayedPreferences.future;
                return {'restoreRecentVault': mode != 'disabled'};
              case 'recentVaults':
                return mode == 'empty'
                    ? []
                    : [
                        {'id': 'synthetic-id', 'name': 'synthetic.kdbx'},
                      ];
              case 'openRecent':
                opened++;
                expect((call.arguments as Map)['id'], 'synthetic-id');
                if (mode == 'failed')
                  throw PlatformException(
                    code: 'stale',
                    message: '最近记录已失效，请重新选择密码库',
                  );
                return {
                  'name': 'synthetic.kdbx',
                  'selection': 'synthetic-selection',
                  'recovery': 0,
                };
              case 'open':
                return {
                  'name': 'manual.kdbx',
                  'selection': 'manual-selection',
                  'recovery': 0,
                };
              case 'unlock':
                unlocks++;
                return null;
              case 'editingState':
                return {'dirty': false, 'authorized': false};
              default:
                return null;
            }
          });
      await tester.pumpWidget(const MaterialApp(home: VaultWindow()));
      await tester.pumpAndSettle();
      if (mode == 'manual') {
        await tester.tap(find.text('打开密码库'));
        await tester.pumpAndSettle();
        delayedPreferences.complete({'restoreRecentVault': true});
        await tester.pumpAndSettle();
        expect(find.text('manual.kdbx'), findsOneWidget);
      }
      expect(unlocks, 0);
      expect(opened, mode == 'enabled' || mode == 'failed' ? 1 : 0);
      if (mode == 'enabled') {
        expect(find.text('解锁密码库'), findsOneWidget);
      }
      if (mode == 'failed') {
        expect(find.text('打开密码库'), findsOneWidget);
        expect(find.text('最近记录已失效，请重新选择密码库'), findsOneWidget);
      }
      await tester.pumpWidget(const SizedBox.shrink());
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(coreChannel, null);
    });
  }
}
