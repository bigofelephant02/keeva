import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keeplune/main.dart';
import 'package:keeplune/platform/composition.dart';

import 'history_restore_save_test.dart' show nativeEvent;
import 'editing_test.dart' show SyntheticCore, prepare;
import 'synthetic_macos_host.dart';

Widget macosVault() => ProviderScope(
  overrides: [
    platformServicesProvider.overrideWithValue(
      syntheticMacosHost(),
    ),
  ],
  child: KeepluneApp(home: buildVaultWindow()),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('an unconfirmed system lock retires the workspace and requires reopening', (tester) async {
    final core = SyntheticCore();
    await prepare(tester, core);
    final reads = core.pageReads;
    await sendSyntheticSystemLock(confirmed: false);
    await tester.pumpAndSettle();
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('entry-0')), findsNothing);
    expect(find.text('无法确认密码库已锁定，请重新打开密码库。'), findsOneWidget);
    expect(core.pageReads, reads);
  });

  testWidgets('lock releases a late native file selection', (tester) async {
    final pending = Completer<Map<String, Object>>();
    final closed = <Object?>[];
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(coreChannel, (call) async {
      switch (call.method) {
        case 'adoptSelection':
          fail('a retired candidate must not be adopted');
        case 'syntheticRemember':
          return true;
        case 'open':
          return pending.future;
        case 'syntheticLastOpened':
          return null;
        case 'closeSelection':
          closed.add((call.arguments as Map)['selection']);
          return true;
        default:
          return null;
      }
    });
    addTearDown(() => messenger.setMockMethodCallHandler(coreChannel, null));
    await tester.pumpWidget(macosVault());
    await tester.pumpAndSettle();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyO);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
    await tester.pump();
    await sendSyntheticSystemLock();
    await tester.pumpAndSettle();
    pending.complete({'name': 'Synthetic late.kdbx', 'selection': 'late-source'});
    await tester.pumpAndSettle();

    expect(closed, ['late-source']);
    expect(find.byKey(const Key('password')), findsNothing);
    expect(find.text('Synthetic late.kdbx'), findsNothing);
  });

  testWidgets('a failed native source handoff clears the retired selection', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1120, 760);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final pending = Completer<Object?>();
    final selections = <Object?>[];
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(coreChannel, (call) async {
      switch (call.method) {
        case 'adoptSelection':
          return switch ((call.arguments as Map)['selection']) {
            'original' => true,
            'candidate' => pending.future,
            _ => false,
          };
        case 'syntheticRemember':
          return true;
        case 'open':
          selections.add((call.arguments as Map)['selection']);
          return switch (selections.length) {
            1 => {'name': 'Original.kdbx', 'selection': 'original'},
            2 => {'name': 'Candidate.kdbx', 'selection': 'candidate'},
            _ => null,
          };
        case 'syntheticLastOpened':
          return null;
        case 'closeSelection':
          expect((call.arguments as Map)['selection'], 'candidate');
          return true;
        default:
          return null;
      }
    });
    addTearDown(() => messenger.setMockMethodCallHandler(coreChannel, null));
    await tester.pumpWidget(macosVault());
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('open')).first);
    await tester.pumpAndSettle();
    expect(find.text('Original'), findsOneWidget);

    await tester.tap(find.byKey(const Key('vault-switch-trigger')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('打开其他密码库…'));
    await tester.pump();
    await nativeEvent(tester, const MethodCall('sourceInvalidated', {'selection': 'original', 'preserveTransfer': true}));
    pending.completeError(PlatformException(code: 'core_9', message: '候选文件超出限制'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('password')), findsNothing);

    await tester.tap(find.byKey(const Key('open')).first);
    await tester.pumpAndSettle();
    expect(selections, [null, 'original', null]);
  });

  testWidgets('lock discards a late unlock before requesting a page', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1120, 760);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final pending = Completer<Map<String, Object>>();
    var pages = 0;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(coreChannel, (call) async {
          switch (call.method) {
            case 'syntheticLastOpened':
              return null;
            case 'adoptSelection':
            case 'syntheticRemember':
              return true;
            case 'open':
              return {
                'name': 'synthetic',
                'selection': 'synthetic',
                'recovery': 0,
                'read_only': true,
              };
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
              expect(
                (call.arguments as Map)['password'] == 'synthetic-only',
                isTrue,
              );
              return pending.future;
            case 'lock':
              return true;
            case 'page':
              pages++;
              return null;
            default:
              return null;
          }
        });
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(coreChannel, null),
    );
    await tester.pumpWidget(macosVault());
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('open')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('password')), 'synthetic-only');
    await tester.tap(find.byKey(const Key('unlock')));
    await tester.pump();
    await sendSyntheticSystemLock();
    await tester.pumpAndSettle();
    expect(tester.widget<EditableText>(find.byType(EditableText)).controller.text, isEmpty);
    pending.complete({
      'host': 2,
      'handle': 1,
      'epoch': 1,
      'editable': true,
      'selection': 'synthetic',
    });
    await tester.pumpAndSettle();
    expect(pages, 0);
    expect(find.byKey(const Key('unlock')), findsOneWidget);
    expect(find.byKey(const Key('password')), findsOneWidget);
    expect(find.text('synthetic'), findsWidgets);
    expect(find.byKey(const Key('entry-0')), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });
  testWidgets('lock discards late write restrictions before querying entries', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1120, 760);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final delayed = Completer<String>();
    var pages = 0, writeQueries = 0;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(coreChannel, (call) async {
          switch (call.method) {
            case 'syntheticLastOpened':
              return null;
            case 'adoptSelection':
            case 'syntheticRemember':
              return true;
            case 'open':
              return {
                'name': 'synthetic',
                'selection': 'synthetic',
                'recovery': 0,
                'read_only': true,
              };
            case 'refreshRecoverySource': return true;
              case 'prepareRecoveryReadScope':
              return {'host': 2, 'source': 1, 'registration': 31, 'selection': 'synthetic'};
            case 'syntheticRecoveryState':
              return 0;
            case 'closeRecoveryReadScope':
            case 'endUnlockEditingScope':
            case 'lock':
              return true;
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
              return {
                'host': 2,
                'handle': 1,
                'epoch': 1,
                'editable': true,
                'selection': 'synthetic',
              };
            case 'writeStatus':
              writeQueries++;
              return delayed.future;
            case 'page':
              pages++;
              return null;
            default:
              return null;
          }
        });
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(coreChannel, null),
    );
    await tester.pumpWidget(macosVault());
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('open')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('password')), 'synthetic-only');
    await tester.tap(find.byKey(const Key('unlock')));
    await tester.pump();
    expect(writeQueries, 1);
    await sendSyntheticSystemLock();
    await tester.pumpAndSettle();
    expect(tester.widget<EditableText>(find.byType(EditableText)).controller.text, isEmpty);
    delayed.complete(
      '{"epoch":1,"revision":0,"can_save":false,"read_only_reasons":["writer_unavailable"]}',
    );
    await tester.pumpAndSettle();
    expect(pages, 0);
    expect(find.byKey(const Key('write-restrictions')), findsNothing);
    expect(find.byKey(const Key('unlock')), findsOneWidget);
    expect(find.byKey(const Key('password')), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
