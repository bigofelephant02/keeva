import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keeplune/main.dart' show coreChannel, KeepluneApp;
import 'package:keeplune/application/action_registry.dart';
import 'package:keeplune/application/entry_shortcuts.dart';

import 'editing_test.dart' show SyntheticCore, prepare;
import 'confirmed_mutation_save_test.dart' show selectBatch;
import 'history_restore_save_test.dart' show nativeEvent;
import 'secure_input_test.dart' show InputHost;

Map<String, dynamic> stamp(SyntheticCore core) => {
  for (final key in ['selection', 'handle', 'epoch', 'entryActionStamp'])
    key: core.reportedInterface?[key],
};
Future<void> menu(
  WidgetTester tester,
  SyntheticCore core,
  String method, {
  Map<String, dynamic>? captured,
}) async {
  unawaited(
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .handlePlatformMessage(
          coreChannel.name,
          const StandardMethodCodec().encodeMethodCall(
            MethodCall(method, captured ?? stamp(core)),
          ),
          (_) {},
        ),
  );
  await tester.pump();
  await tester.pumpAndSettle();
}

Future<void> recycleKey(WidgetTester tester) async {
  await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
  await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
  await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
  await tester.pumpAndSettle();
}

class HeldDetailCore extends SyntheticCore {
  Completer<Object?>? pendingDetail;
  @override
  Future<Object?> handle(MethodCall call) async {
    if (call.method == 'detail' && pendingDetail != null)
      return pendingDetail!.future;
    return super.handle(call);
  }
}

class DeferredRecycleSelectionCore extends SyntheticCore {
  Completer<Object?>? pointerPending;
  Completer<void>? settingsPending;
  int heldSettingsReads = 0;
  @override
  Future<Object?> handle(MethodCall call) async {
    if (call.method == 'pointerModifiers' && pointerPending != null)
      return pointerPending!.future;
    if (call.method == 'syntheticVaultSettings' && settingsPending != null) {
      heldSettingsReads++;
      final result = await super.handle(call);
      await settingsPending!.future;
      return result;
    }
    return super.handle(call);
  }
}

void main() {
  testWidgets(
    'selection changing during recycle settings read cancels intent and releases only its session UI lock',
    (tester) async {
      final core = DeferredRecycleSelectionCore();
      core.created.add({
        'id': 'second',
        'title': 'Synthetic second entry',
        'username': 'synthetic',
      });
      await prepare(tester, core);
      core.pointerPending = Completer<Object?>();
      core.settingsPending = Completer<void>();
      await tester.tap(find.byKey(const Key('entry-1')));
      await tester.pump();
      await menu(tester, core, 'recycleSelectionRequested');
      expect(core.heldSettingsReads, 1);
      core.pointerPending!.complete({'meta': false, 'shift': false});
      await tester.pumpAndSettle();
      core.settingsPending!.complete();
      await tester.pumpAndSettle();
      expect(core.mutations, 0);
      expect(core.saves, 0);
      expect(find.byKey(const Key('confirm-recycle')), findsNothing);
      expect(core.reportedInterface?['blocked'], false);
      expect(core.reportedInterface?['entryEditAvailable'], true);
    },
  );

  testWidgets(
    'entry shortcuts remain disabled until the selected inspector projection is ready',
    (tester) async {
      final core = HeldDetailCore();
      await prepare(tester, core, selectEntry: false);
      core.pendingDetail = Completer<Object?>();
      await tester.tap(find.byKey(const Key('entry-0')));
      await tester.pump();
      await tester.pump();
      expect(core.reportedInterface?['entryEditAvailable'], false);
      expect(core.reportedInterface?['recycleSelectionAvailable'], false);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      await tester.pump();
      expect(find.byKey(const Key('workspace-save')), findsNothing);
      expect(find.byKey(const Key('confirm-recycle')), findsNothing);
      core.pendingDetail!.complete(
        jsonEncode({
          'epoch': 1,
          'revision': 0,
          'fields': [
            {'name': 'Title', 'protected': false},
            {'name': 'Password', 'protected': true},
          ],
        }),
      );
      await tester.pumpAndSettle();
      expect(core.reportedInterface?['entryEditAvailable'], true);
    },
  );

  testWidgets('workspace shortcut uses the host modifier and current command', (
    tester,
  ) async {
    var enabled = true;
    var calls = 0;
    final commands = ActionRegistry({
      AppCommand.find: CommandBinding(
        enabled: () => enabled,
        execute: () { calls++; },
      ),
    });
    for (final useMeta in [false, true]) {
      await tester.pumpWidget(Directionality(
        textDirection: TextDirection.ltr,
        child: CallbackShortcuts(
          bindings: workspaceShortcutBindings(commands, useMeta: useMeta),
          child: const Focus(autofocus: true, child: SizedBox.shrink()),
        ),
      ));
      await tester.pump();
      final modifier = useMeta ? LogicalKeyboardKey.metaLeft : LogicalKeyboardKey.controlLeft;
      final other = useMeta ? LogicalKeyboardKey.controlLeft : LogicalKeyboardKey.metaLeft;
      final previous = calls;
      await tester.sendKeyDownEvent(other);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
      await tester.sendKeyUpEvent(other);
      expect(calls, previous);
      await tester.sendKeyDownEvent(modifier);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
      expect(calls, previous + 1);
      enabled = false;
      await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
      await tester.sendKeyUpEvent(modifier);
      expect(calls, previous + 1);
      enabled = true;
    }
  });

  test('a blocked dynamic shortcut does not consume input key handling', () {
    var allowed = false;
    final key = EntrySelectionActivator(
      LogicalKeyboardKey.enter,
      enabled: () => allowed,
    );
    final event = KeyDownEvent(
      physicalKey: PhysicalKeyboardKey.enter,
      logicalKey: LogicalKeyboardKey.enter,
      timeStamp: Duration.zero,
    );
    expect(key.accepts(event, HardwareKeyboard.instance), false);
    allowed = true;
    expect(key.accepts(event, HardwareKeyboard.instance), true);
  });
  testWidgets(
    'Return activates the selected entry editor through the registry',
    (tester) async {
      final core = SyntheticCore();
      await prepare(tester, core);
      expect(core.reportedInterface?['entryEditAvailable'], true);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('workspace-save')), findsOneWidget);
      expect(core.mutations, 0);
    },
  );
  testWidgets(
    'native edit menu uses the same selection command and rejects stale stamps',
    (tester) async {
      final core = SyntheticCore();
      await prepare(tester, core);
      final old = stamp(core);
      await tester.tap(find.byKey(const Key('entry-0')));
      await tester.pumpAndSettle();
      await menu(tester, core, 'entryEditRequested', captured: old);
      expect(find.byKey(const Key('workspace-save')), findsNothing);
      await menu(tester, core, 'entryEditRequested');
      expect(find.byKey(const Key('workspace-save')), findsOneWidget);
    },
  );
  testWidgets(
    'CmdBackspace confirms trash and persists one selected entry once',
    (tester) async {
      final core = SyntheticCore();
      await prepare(tester, core);
      await recycleKey(tester);
      expect(find.byKey(const Key('confirm-recycle')), findsOneWidget);
      expect(core.mutations, 0);
      await tester.tap(find.byKey(const Key('confirm-recycle')));
      await tester.pumpAndSettle();
      expect(core.lastMutation, {'kind': 'trash_entry', 'id': 'synthetic-id'});
      expect(core.entryDeleted, false);
      expect(core.saves, 1);
    },
  );
  testWidgets(
    'batch selection suppresses Return and recycles only the captured batch',
    (tester) async {
      final core = SyntheticCore();
      await selectBatch(tester, core);
      expect(core.reportedInterface?['entryEditAvailable'], false);
      expect(core.reportedInterface?['recycleSelectionAvailable'], true);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('workspace-save')), findsNothing);
      await recycleKey(tester);
      await tester.tap(find.byKey(const Key('confirm-recycle')));
      await tester.pumpAndSettle();
      expect(core.batchOperations, isNotEmpty);
      expect(
        core.batchOperations.every((x) => x['kind'] == 'trash_entry'),
        true,
      );
      expect(core.saves, 1);
      expect(core.entryDeleted, false);
    },
  );
  for (final batch in [false, true]) {
    testWidgets(
      'disabled recycle bin never upgrades ${batch ? 'batch' : 'single'} keyboard intent to permanent delete',
      (tester) async {
        final core = SyntheticCore()..recycleBinEnabled = false;
        if (batch) {
          await selectBatch(tester, core);
        } else {
          await prepare(tester, core);
        }
        await recycleKey(tester);
        expect(find.textContaining('回收站已关闭'), findsOneWidget);
        expect(find.byKey(const Key('confirm-recycle')), findsNothing);
        expect(find.textContaining('永久删除'), findsNothing);
        expect(core.mutations, 0);
        expect(core.saves, 0);
      },
    );
  }
  testWidgets(
    'disabling recycling while confirmation is open blocks the trash-only commit',
    (tester) async {
      final core = SyntheticCore();
      await prepare(tester, core);
      await recycleKey(tester);
      core.recycleBinEnabled = false;
      await tester.tap(find.byKey(const Key('confirm-recycle')));
      await tester.pumpAndSettle();
      expect(find.textContaining('回收站已关闭'), findsOneWidget);
      expect(core.mutations, 0);
      expect(core.entryDeleted, false);
    },
  );
  for (final readOnly in [true, false]) {
    testWidgets(
      'readonly or recycled selection cannot activate edit or keyboard deletion: $readOnly',
      (tester) async {
        final core = SyntheticCore()
          ..readOnly = readOnly
          ..entryRecycled = !readOnly;
        if (!readOnly)
          core.groupItems.add({
            'id': 'bin',
            'parent': 'root',
            'name': '回收站',
            'depth': 1,
            'entries': 1,
            'recycle_bin': true,
            'recycled': true,
          });
        await prepare(tester, core);
        expect(core.reportedInterface?['entryEditAvailable'], false);
        expect(core.reportedInterface?['recycleSelectionAvailable'], false);
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await recycleKey(tester);
        await menu(tester, core, 'recycleSelectionRequested');
        expect(find.byKey(const Key('workspace-save')), findsNothing);
        expect(find.byKey(const Key('confirm-recycle')), findsNothing);
        expect(core.mutations, 0);
      },
    );
  }
  testWidgets(
    'search input owns Return and CmdBackspace and cannot fall through from native messages',
    (tester) async {
      final core = SyntheticCore();
      await prepare(tester, core);
      await tester.tap(find.byKey(const Key('filter')));
      await tester.pumpAndSettle();
      expect(core.reportedInterface?['entryEditAvailable'], false);
      expect(core.reportedInterface?['recycleSelectionAvailable'], false);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await recycleKey(tester);
      await menu(tester, core, 'entryEditRequested');
      await menu(tester, core, 'recycleSelectionRequested');
      expect(find.byKey(const Key('workspace-save')), findsNothing);
      expect(find.byKey(const Key('confirm-recycle')), findsNothing);
      expect(core.mutations, 0);
    },
  );
  testWidgets(
    'focused buttons retain their own Return activation instead of opening the editor',
    (tester) async {
      final core = SyntheticCore();
      await prepare(tester, core);
      Focus.of(
        tester.element(
          find.descendant(
            of: find.byKey(const Key('favorite-entry')),
            matching: find.byType(Icon),
          ),
        ),
      ).requestFocus();
      await tester.pumpAndSettle();
      expect(core.reportedInterface?['entryEditAvailable'], false);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('workspace-save')), findsNothing);
    },
  );
  testWidgets(
    'modal content and a locked session reject old entry menu requests',
    (tester) async {
      final core = SyntheticCore();
      await prepare(tester, core);
      final old = stamp(core);
      await tester.tap(find.byKey(const Key('entry-more-actions')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('附件…'));
      await tester.pumpAndSettle();
      await menu(tester, core, 'entryEditRequested', captured: old);
      await menu(tester, core, 'recycleSelectionRequested', captured: old);
      expect(find.byKey(const Key('workspace-save')), findsNothing);
      expect(find.byKey(const Key('confirm-recycle')), findsNothing);
      await nativeEvent(tester, const MethodCall('locked'));
      await menu(tester, core, 'recycleSelectionRequested', captured: old);
      expect(core.mutations, 0);
      expect(find.byKey(const Key('confirm-recycle')), findsNothing);
    },
  );
  testWidgets(
    'native entry menu stamps reject every stale identity component',
    (tester) async {
      final core = SyntheticCore();
      await prepare(tester, core);
      final current = stamp(core);
      for (final bad in [
        {'selection': 'other'},
        {'handle': 2},
        {'epoch': 2},
        {'entryActionStamp': -1},
      ]) {
        final stale = {...current, ...bad};
        await menu(tester, core, 'entryEditRequested', captured: stale);
        await menu(tester, core, 'recycleSelectionRequested', captured: stale);
      }
      expect(find.byKey(const Key('workspace-save')), findsNothing);
      expect(find.byKey(const Key('confirm-recycle')), findsNothing);
      expect(core.mutations, 0);
    },
  );
  testWidgets('settings modal keeps both entry commands suppressed', (
    tester,
  ) async {
    final core = SyntheticCore();
    await prepare(tester, core);
    await tester.tap(find.byTooltip('密码库操作'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('当前密码库设置…'));
    await tester.pumpAndSettle();
    expect(core.reportedInterface?['entryEditAvailable'], false);
    expect(core.reportedInterface?['recycleSelectionAvailable'], false);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await recycleKey(tester);
    await menu(tester, core, 'recycleSelectionRequested');
    expect(core.mutations, 0);
    expect(find.byKey(const Key('confirm-recycle')), findsNothing);
  });
  testWidgets(
    'changing selected checkboxes invalidates a same-session old batch stamp',
    (tester) async {
      final core = SyntheticCore();
      await selectBatch(tester, core);
      final old = stamp(core);
      await tester.tap(find.byKey(const Key('batch-check-batch-one')));
      await tester.pumpAndSettle();
      expect(stamp(core)['entryActionStamp'], isNot(old['entryActionStamp']));
      await menu(tester, core, 'recycleSelectionRequested', captured: old);
      expect(find.byKey(const Key('confirm-recycle')), findsNothing);
      expect(core.mutations, 0);
    },
  );
  testWidgets(
    'native search first responder never falls through to entry actions',
    (tester) async {
      final host = InputHost()..install();
      addTearDown(host.uninstall);
      final core = SyntheticCore();
      tester.view.physicalSize = const Size(1120, 760);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(coreChannel, core.handle);
      await tester.pumpWidget(const KeepluneApp());
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('open')));
      await tester.pumpAndSettle();
      final password = host.slots.lastWhere(
        (s) => s.type == 'dev.keeplune/secure-input',
      );
      await host.event(password, 'changed', {
        'revision': 2,
        'value': 'synthetic-only',
      });
      await host.event(password, 'submitted');
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('entry-0')));
      await tester.pumpAndSettle();
      final search = host.slots.lastWhere(
        (s) => s.type == 'dev.keeplune/search-input',
      );
      await host.event(search, 'focus', true);
      await tester.pumpAndSettle();
      expect(core.reportedInterface?['entryEditAvailable'], false);
      expect(core.reportedInterface?['recycleSelectionAvailable'], false);
      await menu(tester, core, 'entryEditRequested');
      await menu(tester, core, 'recycleSelectionRequested');
      expect(find.byKey(const Key('workspace-save')), findsNothing);
      expect(find.byKey(const Key('confirm-recycle')), findsNothing);
      expect(core.mutations, 0);
      await host.event(search, 'focus', false);
      await tester.tap(find.byKey(const Key('entry-0')));
      await tester.pumpAndSettle();
      await menu(tester, core, 'entryEditRequested');
      expect(find.byKey(const Key('workspace-save')), findsOneWidget);
      final secret = host.slots.lastWhere(
        (s) => s.type == 'dev.keeplune/secure-input' && !s.disposed,
      );
      await host.event(secret, 'focus', true);
      await tester.pumpAndSettle();
      expect(core.reportedInterface?['entryEditAvailable'], false);
      expect(core.reportedInterface?['recycleSelectionAvailable'], false);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await recycleKey(tester);
      await menu(tester, core, 'recycleSelectionRequested');
      expect(core.fieldEdits, 0);
      expect(core.saves, 0);
      expect(find.byKey(const Key('confirm-recycle')), findsNothing);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );
}
