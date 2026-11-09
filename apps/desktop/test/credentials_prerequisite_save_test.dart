import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keeplune/main.dart' show coreChannel;
import 'package:keeplune_ui/keeplune_ui.dart' show KTextAction;

import 'editing_test.dart' show SyntheticCore, prepare;

class PostSaveStateCore extends SyntheticCore {
  PostSaveStateCore(this.unavailable);
  final bool unavailable;
  @override
  Future<Object?> handle(MethodCall call) async {
    if (call.method == 'syntheticSaveState' && saves > 0) {
      if (unavailable) return null;
      return {
        'epoch': 1,
        'revision': historyRevision + 1,
        'savedRevision': historyRevision + 1,
        'dirty': false,
      };
    }
    return super.handle(call);
  }
}

Future<void> settings(WidgetTester tester, SyntheticCore core) async {
  await prepare(tester, core);
  await tester.tap(find.byKey(const Key('workspace-vault-actions')));
  await tester.pumpAndSettle();
  await tester.tap(find.text('当前密码库设置…'));
  await tester.pumpAndSettle();
}

Future<void> credentials(WidgetTester tester) async {
  await tester.tap(find.text('修改主密码…'));
  await tester.pumpAndSettle();
}

Future<void> finish(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
    'master password task completes submitted save before opening an empty form',
    (tester) async {
      final core = SyntheticCore();
      await settings(tester, core);
      core.historyRevision = 4;
      core.dirty = true;
      await credentials(tester);
      expect(core.saves, 1);
      expect(core.credentialChanges, 0);
      expect(core.dirty, isFalse);
      expect(find.byKey(const Key('new-master-password')), findsOneWidget);
      expect(
        tester
            .widget<TextField>(find.byKey(const Key('new-master-password')))
            .controller!
            .text,
        isEmpty,
      );
      expect(find.textContaining('请先保存或处理'), findsNothing);
      await finish(tester);
    },
  );

  for (final conflict in [false, true]) {
    testWidgets(
      'failed submitted save preserves content and does not open password form: conflict=$conflict',
      (tester) async {
        final core = SyntheticCore();
        await settings(tester, core);
        core.historyRevision = 4;
        core.dirty = true;
        core.failSave = !conflict;
        core.conflictSave = conflict;
        await credentials(tester);
        expect(core.saves, 1);
        expect(core.credentialChanges, 0);
        expect(core.dirty, isTrue);
        expect(find.byKey(const Key('new-master-password')), findsNothing);
        expect(find.text('Synthetic title'), findsWidgets);
        expect(find.byKey(const Key('error')), findsOneWidget);
        await finish(tester);
      },
    );
  }

  for (final unavailable in [false, true]) {
    testWidgets(
      'post-save exact state must be verified before password form: unavailable=$unavailable',
      (tester) async {
        final core = PostSaveStateCore(unavailable);
        await settings(tester, core);
        core.historyRevision = 4;
        core.dirty = true;
        await credentials(tester);
        expect(core.saves, 1);
        expect(core.credentialChanges, 0);
        expect(core.dirty, isFalse);
        expect(find.byKey(const Key('new-master-password')), findsNothing);
        expect(find.byKey(const Key('error')), findsOneWidget);
        expect(find.text('Synthetic title'), findsWidgets);
        await finish(tester);
      },
    );
  }

  testWidgets('lock during prerequisite save prevents a late password form', (
    tester,
  ) async {
    final core = SyntheticCore();
    await settings(tester, core);
    core.historyRevision = 4;
    core.dirty = true;
    core.saveCompletion = Completer<Object?>();
    await credentials(tester);
    expect(core.saves, 1);
    await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .handlePlatformMessage(
          coreChannel.name,
          const StandardMethodCodec().encodeMethodCall(
            const MethodCall('locked'),
          ),
          (_) {},
        );
    await tester.pumpAndSettle();
    core.saveCompletion!.complete(null);
    await tester.pumpAndSettle();
    expect(core.saves, 1);
    expect(core.credentialChanges, 0);
    expect(find.byKey(const Key('new-master-password')), findsNothing);
    expect(find.text('Synthetic title'), findsNothing);
    await finish(tester);
  });

  testWidgets(
    'unsubmitted settings input is not automatically saved or used for password changes',
    (tester) async {
      final core = SyntheticCore();
      await settings(tester, core);
      await tester.enterText(
        find.byKey(const Key('vault-settings-name')),
        'Unsubmitted name',
      );
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<KTextAction>(find.widgetWithText(KTextAction, '修改主密码…'))
            .onPressed,
        isNull,
      );
      expect(core.saves + core.mutations + core.credentialChanges, 0);
      expect(find.byKey(const Key('new-master-password')), findsNothing);
      await finish(tester);
    },
  );
}
