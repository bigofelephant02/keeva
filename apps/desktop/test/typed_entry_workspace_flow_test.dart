import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keeplune_ui/keeplune_ui.dart';

import 'editing_test.dart' show SyntheticCore, prepare;
import 'flutter_test_config.dart' show syntheticRustApi;
import 'structural_undo_ui_test.dart' show UndoCore, undoMenu;
import 'history_restore_save_test.dart' show nativeEvent;

class UnconfirmedWorkspaceCore extends SyntheticCore {
  int attempts = 0;
  @override
  Future<Object?> handle(MethodCall call) async {
    if (call.method == 'syntheticCommitEntryWorkspace') {
      attempts++;
      return {
        'dirty': false,
      }; // Transport completed without an acceptance proof.
    }
    return super.handle(call);
  }
}

class UnconfirmedAttachmentCore extends SyntheticCore {
  int attempts = 0;
  @override
  Future<Object?> handle(MethodCall call) async {
    if (call.method == 'syntheticAddEntryAttachment') {
      attempts++;
      return {'dirty': false};
    }
    return super.handle(call);
  }
}

class CommittedLostSaveCore extends SyntheticCore {
  bool loseFirst = true;
  @override
  Future<Object?> handle(MethodCall call) async {
    final result = await super.handle(call);
    if (call.method == 'save' && loseFirst) {
      loseFirst = false;
      throw PlatformException(code: 'core_15');
    }
    return result;
  }
}

class LostWorkspaceThenUndoCore extends UndoCore {
  bool loseFirst = true;
  @override
  Future<Object?> handle(MethodCall call) async {
    final result = await super.handle(call);
    if (call.method == 'save' && loseFirst) {
      loseFirst = false;
      throw PlatformException(code: 'core_15');
    }
    return result;
  }
}

class RetryAttachmentCore extends SyntheticCore {
  int attempts = 0;
  final tokens = <String>[];
  @override
  Future<Object?> handle(MethodCall call) async {
    if (call.method == 'syntheticAddEntryAttachment') {
      attempts++;
      tokens.add((call.arguments as Map)['token'] as String);
      if (attempts == 1)
        throw PlatformException(code: 'core_13', message: 'PRIVATE_DIAGNOSTIC');
    }
    return super.handle(call);
  }
}

Future<void> openAttachments(WidgetTester tester) async {
  await tester.tap(find.byKey(const Key('entry-more-actions')));
  await tester.pumpAndSettle();
  await tester.tap(find.text('附件…'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('native workspace stops retrying an accepted save that requires recovery', (
    tester,
  ) async {
    final core = SyntheticCore()..forcedSaveError = 'core_14';
    await prepare(tester, core);
    await tester.tap(find.byKey(const Key('edit-entry-workspace')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('workspace-Title')),
      'Synthetic recovery candidate',
    );
    await tester.pump();
    await tester.tap(find.byKey(const Key('workspace-save')));
    await tester.pumpAndSettle();

    expect(find.textContaining('完成上次保存的恢复'), findsOneWidget);
    expect(find.text('Synthetic recovery candidate'), findsOneWidget);
    expect(tester.widget<KButton>(find.byKey(const Key('workspace-save'))).onPressed, isNull);
    await nativeEvent(tester, MethodCall('saveRequested', core.reportedInterface));
    expect(core.fieldEdits, 1);
    expect(core.saves, 1);
  });

  testWidgets(
    'accepted structural undo retires a committed workspace receipt before later saves',
    (tester) async {
      final core = LostWorkspaceThenUndoCore();
      final start = syntheticRustApi.safeSaveExpectedRevisions.length;
      await prepare(tester, core);
      await tester.tap(find.byKey(const Key('edit-entry-workspace')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('workspace-Title')),
        'Synthetic committed workspace',
      );
      await tester.pump();
      await tester.tap(find.byKey(const Key('workspace-save')));
      await tester.pumpAndSettle();
      expect(core.saves, 1);
      expect(core.dirty, false);
      expect(core.historyRevision, 1);
      await tester.tap(find.text('保留修改并关闭'));
      await tester.pumpAndSettle();
      // An unrelated read of current settings refreshes the clean authority state
      // without saving or replacing the UI receipt retained after the lost ack.
      await tester.tap(find.byKey(const Key('workspace-vault-actions')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('当前密码库设置…'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('关闭'));
      await tester.pumpAndSettle();
      await tester.tap(find.descendant(
        of: find.byKey(const Key('sidebar-pane')),
        matching: find.text('全部条目'),
      ));
      await tester.pumpAndSettle();
      await undoMenu(tester);
      expect(core.executions, 1);
      expect(core.saves, 2);
      expect(core.historyRevision, 2);
      await nativeEvent(tester, MethodCall('saveRequested', core.reportedInterface));
      expect(core.saves, 2);
      expect(
        core.reportedInterface!['commandAvailability'],
        isNot(contains('saveRequested')),
      );
      expect(syntheticRustApi.safeSaveExpectedRevisions.sublist(start), [
        BigInt.one,
        BigInt.two,
      ]);
      await tester.tap(find.text('Synthetic title'));
      await tester.pumpAndSettle();
      core.failSave = true;
      await openAttachments(tester);
      await tester.tap(find.byKey(const Key('add-attachment')));
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(find.text('重试保存'), findsOneWidget);
      core.failSave = false;
      await tester.tap(find.text('重试保存'));
      await tester.pumpAndSettle();
      expect(core.fieldEdits, 1);
      expect(core.executions, 1);
      expect(core.attachmentAdds, 1);
      expect(core.stagedAttachmentSequence, 1);
      expect(syntheticRustApi.safeSaveExpectedRevisions.sublist(start), [
        BigInt.one,
        BigInt.two,
        BigInt.from(3),
        BigInt.from(3),
      ]);
      expect(core.dirty, false);
    },
  );

  for (final attachment in [false, true]) {
    testWidgets(
      'accepted ${attachment ? 'attachment' : 'workspace'} retries exact revision after a lost committed save acknowledgement',
      (tester) async {
        final core = CommittedLostSaveCore();
        final start = syntheticRustApi.safeSaveExpectedRevisions.length;
        await prepare(tester, core);
        if (attachment) {
          await openAttachments(tester);
          await tester.tap(find.byKey(const Key('add-attachment')));
          for (var i = 0; i < 10; i++) {
            await tester.pump(const Duration(milliseconds: 100));
          }
          expect(find.text('重试保存'), findsOneWidget);
          await tester.tap(find.text('重试保存'));
          await tester.pumpAndSettle();
          expect(core.attachmentAdds, 1);
          expect(core.stagedAttachmentSequence, 1);
        } else {
          await tester.tap(find.byKey(const Key('edit-entry-workspace')));
          await tester.pumpAndSettle();
          await tester.enterText(
            find.byKey(const Key('workspace-Title')),
            'Synthetic lost acknowledgement',
          );
          await tester.pump();
          await tester.tap(find.byKey(const Key('workspace-save')));
          await tester.pumpAndSettle();
          expect(find.text('修改已保留，但无法确认是否完成保存，请重试保存'), findsOneWidget);
          expect(
            tester
                .widget<KButton>(find.byKey(const Key('workspace-save')))
                .onPressed,
            isNotNull,
          );
          await tester.pump();
          await tester.tap(find.byKey(const Key('workspace-save')));
          await tester.pumpAndSettle();
          expect(core.fieldEdits, 1);
        }
        expect(core.saves, 2);
        expect(core.dirty, false);
        expect(syntheticRustApi.safeSaveExpectedRevisions.sublist(start), [
          BigInt.one,
          BigInt.one,
        ]);
      },
    );
  }

  testWidgets(
    'unknown workspace acceptance preserves visible draft and blocks resubmission',
    (tester) async {
      final core = UnconfirmedWorkspaceCore();
      await prepare(tester, core);
      await tester.tap(find.byKey(const Key('edit-entry-workspace')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('workspace-Title')),
        'Synthetic uncertain draft',
      );
      await tester.pump();
      await tester.tap(find.byKey(const Key('workspace-save')));
      await tester.pumpAndSettle();
      expect(find.text('无法确认提交结果，请关闭后重新打开密码库核对'), findsOneWidget);
      expect(
        tester
            .widget<TextField>(find.byKey(const Key('workspace-Title')))
            .controller!
            .text,
        'Synthetic uncertain draft',
      );
      expect(
        tester
            .widget<KButton>(find.byKey(const Key('workspace-save')))
            .onPressed,
        isNull,
      );
      expect(core.attempts, 1);
      expect(core.saves, 0);
      await tester.tap(find.text('关闭'));
      await tester.pumpAndSettle();
      expect(find.text('放弃尚未保存的修改？'), findsNothing);
      expect(core.attempts, 1);
    },
  );
  testWidgets(
    'unknown attachment acceptance blocks further mutations until reopening',
    (tester) async {
      final core = UnconfirmedAttachmentCore();
      await prepare(tester, core);
      await openAttachments(tester);
      await tester.tap(find.byKey(const Key('add-attachment')));
      await tester.pumpAndSettle();
      expect(find.text('无法确认提交结果，请关闭后重新打开密码库核对'), findsOneWidget);
      expect(
        tester
            .widget<TextButton>(find.byKey(const Key('add-attachment')))
            .onPressed,
        isNull,
      );
      expect(
        tester
            .widget<IconButton>(
              find.byWidgetPredicate(
                (w) => w is IconButton && w.tooltip == '删除附件',
              ),
            )
            .onPressed,
        isNull,
      );
      expect(core.attempts, 1);
      expect(core.saves, 0);
      await tester.tap(find.text('关闭'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('add-attachment')), findsNothing);
    },
  );
  testWidgets(
    'definite attachment rejection retains token and retries without another picker',
    (tester) async {
      final core = RetryAttachmentCore();
      final start = syntheticRustApi.safeSaveExpectedRevisions.length;
      await prepare(tester, core);
      await openAttachments(tester);
      await tester.tap(find.byKey(const Key('add-attachment')));
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(find.text('尚未添加附件'), findsOneWidget);
      expect(find.textContaining('PRIVATE_DIAGNOSTIC'), findsNothing);
      expect(core.stagedAttachmentTokens, ['staged-token']);
      expect(core.saves, 0);
      await tester.tap(find.text('重试添加'));
      await tester.pumpAndSettle();
      expect(core.attempts, 2);
      expect(core.tokens, ['staged-token', 'staged-token']);
      expect(core.stagedAttachmentSequence, 1);
      expect(core.stagedAttachmentTokens, isEmpty);
      expect(core.saves, 1);
      expect(syntheticRustApi.safeSaveExpectedRevisions.sublist(start), [
        BigInt.one,
      ]);
    },
  );
}
