import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keeplune/history_dialog.dart';

import 'editing_test.dart' show SyntheticCore, openEntryAction, prepare;
import 'synthetic_macos_host.dart';

class HistoryCore extends SyntheticCore {
  String? restoreError, saveError;
  bool unconfirmedSave = false;
  int historyRequests = 0;
  @override
  Future<Object?> handle(MethodCall call) async {
    if (call.method == 'syntheticHistoryPage') {
      historyRequests++;
      final data = jsonDecode(await super.handle(call) as String) as Map;
      data['history'] = (data['history'] as List).take(100).toList();
      return jsonEncode(data);
    }
    if (call.method == 'mutate' && restoreError != null) {
      mutations++;
      throw PlatformException(
        code: restoreError!,
        message: 'PRIVATE_DIAGNOSTIC_DO_NOT_SHOW',
      );
    }
    if (call.method == 'save' && (saveError != null || unconfirmedSave)) {
      saves++;
      if (unconfirmedSave) return null;
      throw PlatformException(
        code: saveError!,
        message: 'PRIVATE_DIAGNOSTIC_DO_NOT_SHOW',
      );
    }
    return super.handle(call);
  }
}

Future<void> openHistory(WidgetTester tester, {int index = 0}) async {
  await openEntryAction(tester, '历史记录…');
  await tester.tap(find.byKey(ValueKey('history-$index')));
  await tester.pumpAndSettle();
}

Future<TextEditingController> revealHistory(WidgetTester tester) async {
  await tester.tap(find.byKey(const ValueKey('history-field-1')));
  await tester.pumpAndSettle();
  return tester.widget<TextField>(find.byType(TextField).last).controller!;
}

Future<void> confirmRestore(WidgetTester tester, {bool settle = true}) async {
  await tester.tap(find.byKey(const Key('restore-history')));
  await tester.pumpAndSettle();
  await tester.tap(find.text('确认恢复'));
  if (settle) {
    await tester.pumpAndSettle();
  } else {
    await tester.pump();
  }
}

Future<void> nativeEvent(WidgetTester tester, MethodCall event) async {
  await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .handlePlatformMessage(
        coreChannel.name,
        const StandardMethodCodec().encodeMethodCall(event),
        (_) {},
      );
  await tester.pumpAndSettle();
}

Future<void> finish(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pumpAndSettle();
}

Finder nextHistoryPage() => find.byWidgetPredicate(
  (widget) => widget is IconButton && widget.tooltip == '下一页历史',
);

void main() {
  testWidgets('recycled entry history is readable without mutation actions', (tester) async {
    final core = HistoryCore()..entryRecycled = true;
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
    await openHistory(tester);
    expect(find.byType(HistoryDialog), findsOneWidget);
    expect(find.byKey(const Key('restore-history')), findsNothing);
    expect(find.byKey(const Key('delete-history')), findsNothing);
    expect(core.mutations, 0);
    await finish(tester);
  });

  testWidgets(
    'restore confirmation saves once before closing and clears revealed history immediately',
    (tester) async {
      final core = HistoryCore()..saveCompletion = Completer<Object?>();
      await prepare(tester, core);
      await openHistory(tester);
      final input = await revealHistory(tester);
      expect(input.text.isNotEmpty, isTrue);
      await confirmRestore(tester, settle: false);
      expect(core.mutations, 1);
      expect(core.saves, 1);
      expect(core.historyTotal, 3);
      expect(input.text.isEmpty, isTrue);
      expect(find.byType(HistoryDialog), findsOneWidget);
      expect(
        tester
            .widget<FilledButton>(find.byKey(const Key('restore-history')))
            .onPressed,
        isNull,
      );
      core.saveCompletion!.complete(null);
      await tester.pumpAndSettle();
      expect(find.byType(HistoryDialog), findsNothing);
      expect(core.dirty, isFalse);
      expect(core.saves, 1);
      await finish(tester);
    },
  );

  testWidgets(
    'save failure freezes the selected version and retries only save without adding history',
    (tester) async {
      final core = HistoryCore()..failSave = true;
      await prepare(tester, core);
      await openHistory(tester);
      final input = await revealHistory(tester);
      await confirmRestore(tester);
      expect(core.mutations, 1);
      expect(core.saves, 1);
      expect(core.historyTotal, 3);
      expect(input.text.isEmpty, isTrue);
      expect(find.text('重试保存'), findsOneWidget);
      expect(
        tester.widget<ListTile>(find.byKey(const ValueKey('history-1'))).onTap,
        isNull,
      );
      expect(find.text('重试加载'), findsNothing);
      expect(
        tester
            .widget<IconButton>(find.byKey(const ValueKey('history-field-1')))
            .onPressed,
        isNull,
      );
      core.failSave = false;
      await tester.tap(find.text('重试保存'));
      await tester.pumpAndSettle();
      expect(core.mutations, 1);
      expect(core.saves, 2);
      expect(core.historyTotal, 3);
      expect(core.dirty, isFalse);
      expect(find.byType(HistoryDialog), findsNothing);
      await finish(tester);
    },
  );

  testWidgets(
    'an unconfirmed save result never reports a completed restore or repeats mutation',
    (tester) async {
      final core = HistoryCore()..unconfirmedSave = true;
      await prepare(tester, core);
      await openHistory(tester);
      await confirmRestore(tester);
      expect(find.byType(HistoryDialog), findsOneWidget);
      expect(find.text('重试保存'), findsOneWidget);
      expect(core.mutations, 1);
      expect(core.historyTotal, 3);
      expect(core.dirty, isTrue);
      core.unconfirmedSave = false;
      await tester.tap(find.text('重试保存'));
      await tester.pumpAndSettle();
      expect(core.mutations, 1);
      expect(core.saves, 2);
      expect(core.historyTotal, 3);
      await finish(tester);
    },
  );

  testWidgets(
    'unknown restore acknowledgement preserves the version and blocks duplicate mutation',
    (tester) async {
      final core = HistoryCore()..restoreError = 'unexpected';
      await prepare(tester, core);
      await openHistory(tester);
      await confirmRestore(tester);
      expect(core.mutations, 1);
      expect(core.saves, 0);
      expect(core.historyTotal, 2);
      expect(find.textContaining('PRIVATE_DIAGNOSTIC'), findsNothing);
      expect(find.text('确认恢复'), findsOneWidget);
      core.restoreError = null;
      await tester.tap(find.text('确认恢复'));
      await tester.pumpAndSettle();
      expect(core.mutations, 1);
      expect(core.saves, 0);
      expect(core.historyTotal, 2);
      expect(core.dirty, isFalse);
      await finish(tester);
    },
  );

  testWidgets(
    'accepted restore disables paging until persistence is resolved',
    (tester) async {
      final core = HistoryCore()
        ..historyTotal = 150
        ..failSave = true;
      await prepare(tester, core);
      await openHistory(tester, index: 149);
      expect(tester.widget<IconButton>(nextHistoryPage()).onPressed, isNotNull);
      await confirmRestore(tester);
      expect(tester.widget<IconButton>(nextHistoryPage()).onPressed, isNull);
      expect(core.mutations, 1);
      expect(core.historyTotal, 151);
      await tester.tap(find.text('关闭'));
      await tester.pumpAndSettle();
      expect(core.saves, 1);
      expect(core.dirty, isTrue);
      await finish(tester);
    },
  );

  testWidgets(
    'a late historical secret cannot repopulate the dialog after restore starts',
    (tester) async {
      final core = HistoryCore()..failSave = true;
      await prepare(tester, core);
      await openHistory(tester);
      final readsBeforeReveal = core.historyReads;
      core.historyCompletion = Completer<Object?>();
      await tester.tap(find.byKey(const ValueKey('history-field-1')));
      await tester.pump();
      await confirmRestore(tester);
      core.historyCompletion!.complete(
        jsonEncode({
          'epoch': 1,
          'revision': 0,
          'value': 'synthetic late history only',
        }),
      );
      await tester.pumpAndSettle();
      expect(find.byType(TextField), findsOneWidget); // Background search only.
      expect(core.historyReads, readsBeforeReveal + 1);
      expect(core.mutations, 1);
      expect(core.saves, 1);
      expect(tester.takeException(), isNull);
      await finish(tester);
    },
  );

  testWidgets(
    'lock during restore rejects a late accepted mutation and prevents save',
    (tester) async {
      final core = HistoryCore()..mutationCompletion = Completer<Object?>();
      await prepare(tester, core);
      await openHistory(tester);
      final input = await revealHistory(tester);
      await confirmRestore(tester, settle: false);
      await sendSyntheticSystemLock();
      await tester.pumpAndSettle();
      expect(input.text.isEmpty, isTrue);
      core.mutationCompletion!.complete({'dirty': true, 'authorized': true});
      await tester.pumpAndSettle();
      expect(core.saves, 0);
      expect(find.byType(HistoryDialog), findsNothing);
      expect(tester.takeException(), isNull);
      await finish(tester);
    },
  );

  testWidgets(
    'switching source during save cannot publish restoration into the replacement vault',
    (tester) async {
      final core = HistoryCore()..saveCompletion = Completer<Object?>();
      await prepare(tester, core);
      await openHistory(tester);
      await confirmRestore(tester, settle: false);
      await nativeEvent(
        tester,
        MethodCall('sourceInvalidated', {'selection': core.expectedSource, 'preserveTransfer': true}),
      );
      core.saveCompletion!.complete(null);
      await tester.pumpAndSettle();
      expect(core.mutations, 1);
      expect(core.saves, 1);
      expect(find.byType(HistoryDialog), findsNothing);
      expect(find.byKey(const Key('unlock')), findsNothing);
      expect(tester.takeException(), isNull);
      await finish(tester);
    },
  );

  testWidgets(
    'disposal clears revealed historical contents before a pending restore completes',
    (tester) async {
      final core = HistoryCore()..mutationCompletion = Completer<Object?>();
      await prepare(tester, core);
      await openHistory(tester);
      final input = await revealHistory(tester);
      await confirmRestore(tester, settle: false);
      await finish(tester);
      expect(input.text.isEmpty, isTrue);
      core.mutationCompletion!.complete({'dirty': true, 'authorized': true});
      await tester.pumpAndSettle();
      expect(core.saves, 0);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'save conflict retains one accepted restoration and enters explicit conflict handling',
    (tester) async {
      final core = HistoryCore()..conflictSave = true;
      await prepare(tester, core);
      await openHistory(tester);
      await confirmRestore(tester);
      expect(find.byType(HistoryDialog), findsNothing);
      expect(find.text('密码库文件已改变'), findsOneWidget);
      expect(core.mutations, 1);
      expect(core.saves, 1);
      expect(core.historyTotal, 3);
      expect(core.dirty, isTrue);
      expect(core.mutations, 1);
      expect(core.saves, 1);
      await finish(tester);
    },
  );

  testWidgets(
    'cancelling authorization preserves confirmation without mutation or save',
    (tester) async {
      final core = HistoryCore()..cancelAuthorization = true;
      await prepare(tester, core);
      await openHistory(tester);
      core.authorized = false;
      await confirmRestore(tester);
      expect(find.text('尚未授权保存，未恢复历史版本'), findsOneWidget);
      expect(core.mutations, 0);
      expect(core.saves, 0);
      expect(core.historyTotal, 2);
      core.cancelAuthorization = false;
      await tester.tap(find.text('确认恢复'));
      await tester.pumpAndSettle();
      expect(core.mutations, 1);
      expect(core.saves, 1);
      expect(core.dirty, isFalse);
      await finish(tester);
    },
  );

  testWidgets(
    'history restoration automatically saves submitted changes first',
    (tester) async {
      final core = HistoryCore();
      await prepare(tester, core);
      await openHistory(tester);
      core.dirty = true;
      await confirmRestore(tester);
      expect(core.mutations, 1);
      expect(core.saves, 2);
      expect(core.historyTotal, 3);
      expect(core.dirty, isFalse);
      await finish(tester);
    },
  );
}
