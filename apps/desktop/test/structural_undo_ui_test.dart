import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'editing_test.dart' show SyntheticCore, prepare;
import 'history_restore_save_test.dart' show nativeEvent;
import 'synthetic_macos_host.dart';

class UndoCore extends SyntheticCore {
  bool canUndo = true, canRedo = false, pending = false, conflict = false;
  int cursor = 4, executions = 0, queries = 0;
  Completer<Object?>? inverseCompletion;
  String? failRefresh;
  bool failBackupSave = false;
  bool committedForRefresh = false;
  @override
  Future<Object?> handle(MethodCall call) async {
    if (committedForRefresh && call.method == failRefresh)
      throw PlatformException(
        code: 'core_13',
        message: 'PRIVATE_REFRESH_DIAGNOSTIC',
      );
    if (call.method == 'syntheticStructuralHistory') {
      queries++;
      return {
        'epoch': 1,
        'revision': historyRevision,
        'savedRevision': pending ? historyRevision - 1 : historyRevision,
        'cursor': cursor,
        'canUndo': canUndo,
        'canRedo': canRedo,
        'pending': pending,
      };
    }
    if (call.method == 'syntheticExecuteStructuralHistory') {
      executions++;
      final args = call.arguments as Map;
      expectSync(args['revision'], historyRevision);
      expectSync(args['cursor'], cursor);
      if (conflict)
        throw PlatformException(code: 'core_10', message: 'private diagnostic');
      if (inverseCompletion != null) return inverseCompletion!.future;
      pending = true;
      dirty = true;
      historyRevision++;
      return {
        'revision': historyRevision,
        'savedRevision': historyRevision - 1,
      };
    }
    if (call.method == 'save') {
      if (failBackupSave) {
        saves++;
        throw PlatformException(
          code: 'backup',
          message: 'PRIVATE_BACKUP_DIAGNOSTIC',
        );
      }

      final result = await super.handle(call);
      if (result != null && !dirty && pending) {
        pending = false;
        canUndo = !canUndo;
        canRedo = !canRedo;
        cursor++;
        committedForRefresh = true;
      }
      return result;
    }
    return super.handle(call);
  }
}

Future<void> undoMenu(
  WidgetTester tester, {
  bool redo = false,
  Map<String, dynamic>? stamp,
}) async {
  unawaited(
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .handlePlatformMessage(
          coreChannel.name,
          const StandardMethodCodec().encodeMethodCall(
            MethodCall(
              redo ? 'redoRequested' : 'undoRequested',
              stamp ??
                  {'selection': 'synthetic-source', 'handle': 1, 'epoch': 1},
            ),
          ),
          (_) {},
        ),
  );
  await tester.pump();
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('native menu undo and redo each execute then persist once', (
    tester,
  ) async {
    final core = UndoCore();
    await prepare(tester, core);
    expect((core.reportedInterface?['commandAvailability'] as Map?)?['undoRequested'], true);
    expect(core.reportedInterface?['selection'], 'synthetic-source');
    expect(core.reportedInterface?['handle'], 1);
    await undoMenu(tester);
    expect(core.executions, 1);
    expect(core.saves, 1);
    expect(core.canRedo, true);
    await undoMenu(tester, redo: true);
    expect(core.executions, 2);
    expect(core.saves, 2);
    expect(core.canUndo, true);
  });
  testWidgets(
    'failure retries the same inverse receipt without executing again',
    (tester) async {
      final core = UndoCore()..failSave = true;
      await prepare(tester, core);
      await undoMenu(tester);
      expect(core.executions, 1);
      expect(core.saves, 1);
      expect(find.text('撤销尚未保存'), findsOneWidget);
      expect(find.text('修改已保留，尚未写入密码库。请检查空间与权限后重试保存。'), findsOneWidget);
      expect(find.textContaining('请检查备份位置、磁盘连接'), findsNothing);
      core.failSave = false;
      await tester.tap(find.text('重试保存'));
      await tester.pumpAndSettle();
      expect(core.executions, 1);
      expect(core.saves, 2);
      expect(core.canRedo, true);
      core.failBackupSave = true;
      await undoMenu(tester, redo: true);
      expect(core.executions, 2);
      expect(core.saves, 3);
      expect(find.textContaining('无法创建备份，修改已保留'), findsOneWidget);
      expect(find.textContaining('请检查备份位置、磁盘连接、空间与权限后重试保存'), findsOneWidget);
      expect(find.textContaining('PRIVATE_BACKUP_DIAGNOSTIC'), findsNothing);
      core.failBackupSave = false;
      await tester.tap(find.text('重试保存'));
      await tester.pumpAndSettle();
      expect(core.executions, 2);
      expect(core.saves, 4);
      expect(core.dirty, false);
    },
  );
  testWidgets('old menu stamp after switching session is ignored', (
    tester,
  ) async {
    final core = UndoCore();
    await prepare(tester, core);
    await undoMenu(
      tester,
      stamp: {'selection': 'wrong', 'handle': 1, 'epoch': 1},
    );
    expect(core.executions, 0);
    expect(core.saves, 0);
  });
  testWidgets('external conflict before inverse does not save or retry', (
    tester,
  ) async {
    final core = UndoCore()..conflict = true;
    await prepare(tester, core);
    await undoMenu(tester);
    expect(core.executions, 1);
    expect(core.saves, 0);
    expect(find.textContaining('private diagnostic'), findsNothing);
  });
  testWidgets('input text undo does not execute a vault inverse', (
    tester,
  ) async {
    final core = UndoCore();
    await prepare(tester, core);
    await tester.tap(find.byKey(const Key('edit-entry-workspace')));
    await tester.pumpAndSettle();
    final input = find.byKey(const Key('workspace-Title'));
    await tester.tap(input);
    await tester.enterText(input, 'synthetic new title');
    await tester.pumpAndSettle();
    await undoMenu(tester);
    expect(core.executions, 0);
    expect(core.saves, 0);
  });
  testWidgets('lock while inverse pending cannot save late state', (
    tester,
  ) async {
    final core = UndoCore()..inverseCompletion = Completer<Object?>();
    await prepare(tester, core);
    unawaited(
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .handlePlatformMessage(
            coreChannel.name,
            const StandardMethodCodec().encodeMethodCall(
              const MethodCall('undoRequested', {
                'selection': 'synthetic-source',
                'handle': 1,
                'epoch': 1,
              }),
            ),
            (_) {},
          ),
    );
    await tester.pump();
    await nativeEvent(tester, const MethodCall('locked'));
    core.inverseCompletion!.complete({'revision': 1, 'savedRevision': 0});
    await tester.pumpAndSettle();
    expect(core.saves, 0);
    expect(find.byKey(const Key('password')), findsOneWidget);
  });
  testWidgets('same source with old epoch menu stamp is ignored', (
    tester,
  ) async {
    final core = UndoCore();
    await prepare(tester, core);
    await undoMenu(
      tester,
      stamp: {'selection': 'synthetic-source', 'handle': 1, 'epoch': 0},
    );
    expect(core.executions, 0);
    expect(core.saves, 0);
  });
  testWidgets('pending Core availability disables undo without fallthrough', (
    tester,
  ) async {
    final core = UndoCore()
      ..pending = true
      ..historyRevision = 1;
    await prepare(tester, core);
    await undoMenu(tester);
    expect(core.executions, 0);
    expect(core.saves, 0);
  });
  testWidgets('keyboard and native menu route to the same persisted command', (
    tester,
  ) async {
    final core = UndoCore();
    await prepare(tester, core);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyZ);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
    await tester.pumpAndSettle();
    expect(core.executions, 1);
    expect(core.saves, 1);
    await undoMenu(tester, redo: true);
    expect(core.executions, 2);
    expect(core.saves, 2);
  });
  testWidgets(
    'explicit draft toolbar keeps its target even while input has focus',
    (tester) async {
      final core = UndoCore();
      await prepare(tester, core);
      await tester.tap(find.byKey(const Key('edit-entry-workspace')));
      await tester.pumpAndSettle();
      final title = find.byKey(const Key('workspace-Title'));
      final original = tester.widget<TextField>(title).controller!.text;
      await tester.tap(title);
      await tester.enterText(title, 'synthetic toolbar draft');
      await tester.pump(const Duration(seconds: 1));
      await tester.tap(find.byKey(const Key('workspace-undo')));
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(title).controller!.text, original);
      expect(core.executions, 0);
      expect(core.saves, 0);
      await tester.tap(find.byKey(const Key('workspace-redo')));
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextField>(title).controller!.text,
        'synthetic toolbar draft',
      );
      expect(core.executions, 0);
    },
  );
  testWidgets(
    'plain search text undo never falls through to persisted history',
    (tester) async {
      final core = UndoCore();
      await prepare(tester, core);
      final search = find.byKey(const Key('filter'));
      await tester.tap(search);
      await tester.enterText(search, 'synthetic search');
      await tester.pump(const Duration(seconds: 1));
      await undoMenu(tester);
      expect(core.executions, 0);
      expect(core.saves, 0);
      expect(tester.widget<TextField>(search).controller!.text, isEmpty);
    },
  );
  testWidgets(
    'unavailable text undo is consumed without invoking a vault inverse',
    (tester) async {
      final core = UndoCore();
      await prepare(tester, core);
      await tester.tap(find.byKey(const Key('filter')));
      await tester.pumpAndSettle();
      await undoMenu(tester);
      expect(core.executions, 0);
      expect(core.saves, 0);
    },
  );
  for (final method in ['groups', 'page', 'detail']) {
    testWidgets(
      'committed undo with failed $method refresh remains saved without retry',
      (tester) async {
        final core = UndoCore()..failRefresh = method;
        await prepare(tester, core);
        await undoMenu(tester);
        expect(core.executions, 1);
        expect(core.saves, 1);
        expect(core.dirty, false);
        expect(core.pending, false);
        expect(find.text('修改已保存，但暂时无法加载内容。'), findsOneWidget);
        expect(find.text('重试保存'), findsNothing);
        expect(find.textContaining('PRIVATE_REFRESH_DIAGNOSTIC'), findsNothing);
        core.failRefresh = null;
        await tester.tap(find.text('重新加载'));
        await tester.pumpAndSettle();
        expect(find.text('修改已保存，但暂时无法加载内容。'), findsNothing);
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
        expect(core.executions, 1);
        expect(core.saves, 1);
      },
    );
  }
}
