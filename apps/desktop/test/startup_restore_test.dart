import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:keeplune/platform/composition.dart';
import 'package:keeplune/main.dart';
import 'synthetic_macos_host.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  for (final mode in [
    'default',
    'enabled',
    'disabled',
    'empty',
    'failed',
    'unavailable',
    'records-unavailable',
    'manual',
    'replacement-unavailable',
    'recent-choices',
  ]) {
    testWidgets('startup recent restoration: $mode', (tester) async {
      tester.view.physicalSize = const Size(1120, 760);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      var opened = 0, unlocks = 0;
      var remembered = 0;
      var selectedRecent = 'synthetic-id';
      final delayedPreferences = Completer<Object?>();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(coreChannel, (call) async {
            switch (call.method) {
              case 'preferences':
                if (mode == 'manual') return delayedPreferences.future;
                if (mode == 'default') return {};
                if (mode == 'unavailable')
                  throw PlatformException(code: 'preferences');
                return {'restoreRecentVault': mode != 'disabled'};
              case 'lastOpenedVault':
                if (mode == 'records-unavailable') {
                  throw PlatformException(code: 'file_access');
                }
                return mode == 'empty'
                    ? null
                    : 'synthetic-id';
              case 'reopenLastOpened':
                opened++;
                expect((call.arguments as Map)['id'], 'synthetic-id');
                if (mode == 'failed')
                  throw PlatformException(
                    code: 'stale',
                    message: '无法重新打开上次使用的密码库，请重新选择文件',
                  );
                return {
                  'name': 'synthetic.kdbx',
                  'selection': 'synthetic-selection',
                  'recovery': 0,
                };
              case 'adoptSelection':
                return true;
              case 'rememberOpenedSelection':
                remembered++;
                return true;
              case 'recentVaults':
                if (mode != 'recent-choices') return [];
                return [
                  {
                    'id': 'synthetic-id',
                    'filename': 'synthetic.kdbx',
                    'title': '同名密码库',
                    'current': selectedRecent == 'synthetic-id',
                  },
                  {
                    'id': 'readonly-id',
                    'filename': 'readonly.kdbx',
                    'title': '同名密码库',
                    'current': selectedRecent == 'readonly-id',
                    'readOnly': true,
                  },
                  {
                    'id': 'missing-id',
                    'filename': 'missing.kdbx',
                    'current': false,
                  },
                ];
              case 'reopenRecentVault':
                final args = call.arguments as Map;
                expect(args['selection'], 'synthetic-selection');
                if (args['id'] == 'missing-id') {
                  throw PlatformException(
                    code: 'file_access',
                    details: {'canReselect': true, 'fileReason': 'notFound'},
                  );
                }
                expect(args['id'], 'readonly-id');
                selectedRecent = 'readonly-id';
                return {'name': 'readonly.kdbx', 'selection': 'readonly-selection'};
              case 'open':
                if (mode == 'replacement-unavailable') {
                  expect((call.arguments as Map)['selection'], 'synthetic-selection');
                  throw PlatformException(
                    code: 'file_access',
                    message: '无法访问文件，请重新选择',
                    details: {
                      'canReselect': true,
                      'fileReason': 'permissionDenied',
                    },
                  );
                }
                return {
                  'name': 'manual.kdbx',
                  'selection': 'manual-selection',
                  'recovery': 0,
                };
              case 'prepareRecoveryReadScope':
                return {
                  'host': 2,
                  'source': 1,
                  'registration': 67,
                  'selection': (call.arguments as Map)['selection'],
                };
              case 'closeRecoveryReadScope':
              case 'endUnlockEditingScope':
              case 'closeSelection':
                return true;
              case 'syntheticRecoveryState':
                return 0;
              case 'prepareUnlock':
                return {
                  'host': 2,
                  'source': 1,
                  'selection': (call.arguments as Map)['selection'],
                  'requestEditable': true,
                  'ticket': (call.arguments as Map)['attempt'],
                  'unlockAttempt': 73,
                };
              case 'activateUnlocked':
                return true;
              case 'unlock':
                unlocks++;
                return null;
              case 'editingState':
                return {'dirty': false, 'authorized': false};
              default:
                return null;
            }
          });
      await tester.pumpWidget(ProviderScope(
        overrides: [
          platformServicesProvider.overrideWithValue(
            syntheticMacosHost(),
          ),
        ],
        child: KeepluneApp(home: buildVaultWindow()),
      ));
      if (mode != 'manual') await tester.pumpAndSettle();
      if (mode == 'manual') {
        await tester.pump();
        await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.keyO);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
        await tester.pump();
        delayedPreferences.complete({'restoreRecentVault': true});
        await tester.pumpAndSettle();
        expect(find.text('manual'), findsOneWidget);
      }
      expect(unlocks, 0);
      expect(opened, ['default', 'enabled', 'failed', 'replacement-unavailable', 'recent-choices'].contains(mode) ? 1 : 0);
      if (mode == 'enabled' || mode == 'default') {
        expect(find.text('解锁密码库'), findsOneWidget);
        expect(
          tester
              .widget<TextField>(find.byKey(const Key('password')))
              .controller!
              .text,
          isEmpty,
        );
        final editable = tester.widget<EditableText>(
          find.descendant(
            of: find.byKey(const Key('password')),
            matching: find.byType(EditableText),
          ),
        );
        expect(editable.focusNode.hasFocus, isTrue);
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pumpAndSettle();
        expect(editable.focusNode.hasFocus, isFalse);
        await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
        await tester.pumpAndSettle();
        expect(editable.focusNode.hasFocus, isTrue);

        // Use the active keyboard client, without tapping/requesting focus.
        tester.testTextInput.enterText('synthetic-keyboard-only');
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await tester.pumpAndSettle();
        expect(unlocks, 1);
      }
      if (mode == 'records-unavailable') {
        expect(find.text('打开密码库'), findsOneWidget);
        expect(find.text('重试'), findsNothing);
        await tester.tap(find.byKey(const Key('open')));
        await tester.pumpAndSettle();
        expect(find.text('manual'), findsOneWidget);
        expect(find.byKey(const Key('password')), findsOneWidget);
      }
      if (mode == 'replacement-unavailable') {
        expect(find.text('synthetic'), findsOneWidget);
        await tester.tap(find.byTooltip('切换密码库'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('打开其他密码库…'));
        await tester.pumpAndSettle();
        expect(find.text('synthetic'), findsOneWidget);
        expect(find.byKey(const Key('password')), findsOneWidget);
        expect(find.text('没有权限读取所选密码库。'), findsOneWidget);
        expect(find.text('重新选择'), findsNothing);
        expect(find.byKey(const Key('entry-feedback')), findsNothing);
        expect(tester.widget<EditableText>(find.byType(EditableText)).readOnly, isFalse);
      }
      if (mode == 'recent-choices') {
        final unlock = find.byKey(const Key('unlock'));
        final initialPosition = tester.getTopLeft(unlock);
        final writesBeforeReopen = remembered;
        Future<void> showRecent() async {
          await tester.tap(find.byTooltip('切换密码库'));
          await tester.pumpAndSettle();
        }
        await showRecent();
        expect(find.text('同名密码库'), findsNWidgets(3));
        await tester.tap(find.text('missing.kdbx'));
        await tester.pumpAndSettle();
        expect(find.text('找不到所选密码库文件。'), findsOneWidget);
        expect(tester.getTopLeft(unlock), initialPosition);
        expect(remembered, writesBeforeReopen);
        await showRecent();
        expect(find.text('不可用'), findsOneWidget);
        await tester.tap(find.text('readonly.kdbx'));
        await tester.pumpAndSettle();
        expect(find.text('readonly.kdbx'), findsOneWidget);
        expect(remembered, writesBeforeReopen + 1);
        expect(tester.widget<EditableText>(find.byType(EditableText)).readOnly, isFalse);
      }
      if (mode == 'failed') {
        expect(find.text('打开密码库'), findsOneWidget);
        expect(find.text('无法重新打开上次使用的密码库，请重新选择文件'), findsOneWidget);
      }
      await tester.pumpWidget(const SizedBox.shrink());
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(coreChannel, null);
    });
  }
}
