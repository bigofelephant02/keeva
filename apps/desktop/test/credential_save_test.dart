import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keeplune_ui/keeplune_ui.dart';
import 'package:keeplune/save_conflict_dialog.dart';
import 'package:keeplune/credentials_dialog.dart';
import 'package:keeplune/main.dart' show coreChannel;

import 'flutter_test_config.dart' show syntheticRustApi;

import 'structural_undo_ui_test.dart' show UndoCore, undoMenu;
import 'editing_test.dart' show SyntheticCore, prepare, openCredentials;

class CredentialCore extends SyntheticCore {
  String? credentialError, saveError;
  bool unconfirmedSave = false;
  int keyfileCalls = 0, structuralReads = 0;
  final List<Map<String, dynamic>> saveArguments = [];
  @override
  Future<Object?> handle(MethodCall call) async {
    if (call.method == 'syntheticStructuralHistory') structuralReads++;
    if (call.method == 'clearCreationKeyfile' ||
        call.method == 'selectCreationKeyfile') {
      keyfileCalls++;
      throw StateError(
        'master-password reset must not touch keyfile selection',
      );
    }
    if (call.method == 'save')
      saveArguments.add(Map<String, dynamic>.from(call.arguments as Map));
    if (call.method == 'syntheticChangeMasterPassword' &&
        credentialError != null) {
      credentialChanges++;
      throw PlatformException(
        code: credentialError!,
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

/// The file is already committed, but the UI never received that clean receipt.
class CleanReceiptLostUndoCore extends UndoCore {
  int committedCredentialDetailReads = 0;
  bool loseFirstSaveReceipt = true;
  @override
  Future<Object?> handle(MethodCall call) async {
    if (call.method == 'detail' && credentialChanges > 0)
      committedCredentialDetailReads++;
    if (call.method == 'save' && loseFirstSaveReceipt) {
      loseFirstSaveReceipt = false;
      await super.handle(call);
      throw PlatformException(code: 'core_15', message: 'PRIVATE_LOST_RECEIPT');
    }
    return super.handle(call);
  }
}

class SavedCredentialRefreshFailureCore extends CredentialCore {
  @override
  Future<Object?> handle(MethodCall call) async {
    if (call.method == 'detail' && credentialChanges > 0)
      throw PlatformException(
        code: 'core_13',
        message: 'PRIVATE_REFRESH_DIAGNOSTIC',
      );
    return super.handle(call);
  }
}

Future<List<TextEditingController>> fillCredentials(WidgetTester tester) async {
  await tester.enterText(
    find.byKey(const Key('new-master-password')),
    'synthetic proposed credential',
  );
  await tester.enterText(
    find.byKey(const Key('confirm-master-password')),
    'synthetic proposed credential',
  );
  return [
    tester
        .widget<TextField>(find.byKey(const Key('new-master-password')))
        .controller!,
    tester
        .widget<TextField>(find.byKey(const Key('confirm-master-password')))
        .controller!,
  ];
}

Future<void> submit(WidgetTester tester, {bool settle = true}) async {
  await tester.ensureVisible(find.byKey(const Key('apply-credentials')));
  await tester.tap(find.byKey(const Key('apply-credentials')));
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

void main() {
  testWidgets(
    'a saved master password stays successful if the inspector refresh fails',
    (tester) async {
      final core = SavedCredentialRefreshFailureCore();
      await prepare(tester, core);
      await openCredentials(tester);
      await fillCredentials(tester);
      await submit(tester);
      expect(core.credentialChanges, 1);
      expect(core.saves, 1);
      expect(core.dirty, false);
      expect(find.text('修改已保存，但暂时无法加载内容。'), findsOneWidget);
      expect(find.textContaining('PRIVATE_REFRESH_DIAGNOSTIC'), findsNothing);
      expect(find.byType(CredentialsDialog), findsNothing);
      await finish(tester);
    },
  );

  testWidgets(
    'accepted credentials clear both inputs before a pending safe save and reject duplicate submit',
    (tester) async {
      final core = CredentialCore()..saveCompletion = Completer<Object?>();
      await prepare(tester, core);
      await openCredentials(tester);
      final inputs = await fillCredentials(tester);
      final before = core.structuralReads;
      await submit(tester, settle: false);
      expect(core.credentialChanges, 1);
      expect(core.saves, 1);
      expect(inputs.every((controller) => controller.text.isEmpty), isTrue);
      expect(
        tester
            .widget<FilledButton>(find.byKey(const Key('apply-credentials')))
            .onPressed,
        isNull,
      );
      core.saveCompletion!.complete(null);
      await tester.pumpAndSettle();
      expect(find.byType(CredentialsDialog), findsNothing);
      expect(core.dirty, isFalse);
      expect(core.saves, 1);
      expect(core.structuralReads, greaterThan(before));
      await finish(tester);
    },
  );

  testWidgets(
    'save failure freezes credentials and retry saves without another rekey',
    (tester) async {
      final core = CredentialCore()..failSave = true;
      await prepare(tester, core);
      await openCredentials(tester);
      final inputs = await fillCredentials(tester);
      await submit(tester);
      expect(core.credentialChanges, 1);
      expect(core.saves, 1);
      expect(core.dirty, isTrue);
      expect(inputs.every((controller) => controller.text.isEmpty), isTrue);
      expect(find.byKey(const Key('new-master-password')), findsNothing);
      expect(find.text('重试保存'), findsOneWidget);
      core.failSave = false;
      await submit(tester);
      expect(core.credentialChanges, 1);
      expect(core.saves, 2);
      expect(core.dirty, isFalse);
      expect(find.byType(CredentialsDialog), findsNothing);
      await finish(tester);
    },
  );

  testWidgets(
    'unconfirmed save keeps the accepted state and retries only persistence',
    (tester) async {
      final core = CredentialCore()..unconfirmedSave = true;
      await prepare(tester, core);
      await openCredentials(tester);
      await fillCredentials(tester);
      await submit(tester);
      expect(core.credentialChanges, 1);
      expect(core.saves, 1);
      expect(find.text('重试保存'), findsOneWidget);
      core.unconfirmedSave = false;
      await submit(tester);
      expect(core.credentialChanges, 1);
      expect(core.saves, 2);
      expect(core.dirty, isFalse);
      await finish(tester);
    },
  );

  for (final code in [
    'backup',
    'unexpected',
    'unsupported_credentials',
    'master_password_required',
  ]) {
    testWidgets(
      '$code mutation failure preserves input and sanitizes private diagnostics',
      (tester) async {
        final core = CredentialCore()..credentialError = code;
        await prepare(tester, core);
        await openCredentials(tester);
        final inputs = await fillCredentials(tester);
        await submit(tester);
        expect(core.saves, 0);
        expect(core.dirty, isFalse);
        expect(
          inputs.every((controller) => controller.text.isNotEmpty),
          isTrue,
        );
        expect(find.textContaining('PRIVATE_DIAGNOSTIC'), findsNothing);
        if (code == 'backup')
          expect(find.textContaining('无法创建安全备份'), findsOneWidget);
        if (code == 'unsupported_credentials') {
          expect(find.text('当前密码库不支持修改主密码'), findsOneWidget);
        }
        if (code == 'master_password_required') {
          expect(find.text('请输入有效的新主密码'), findsOneWidget);
        }
        core.credentialError = null;
        await submit(tester);
        expect(core.credentialChanges, 2);
        expect(core.saves, 1);
        expect(core.dirty, isFalse);
        await finish(tester);
      },
    );
  }

  testWidgets(
    'save errors are sanitized and closing retains the recoverable accepted state',
    (tester) async {
      final core = CredentialCore()..saveError = 'unexpected';
      await prepare(tester, core);
      await openCredentials(tester);
      await fillCredentials(tester);
      await submit(tester);
      expect(find.textContaining('PRIVATE_DIAGNOSTIC'), findsNothing);
      expect(find.text('新主密码已保留，尚未写入密码库，请重试保存'), findsOneWidget);
      await tester.tap(find.widgetWithText(KTextAction, '关闭'));
      await tester.pumpAndSettle();
      expect(core.dirty, isTrue);
      expect(core.credentialChanges, 1);
      expect(core.saves, 1);
      expect(core.keyfileCalls, 0);
      await finish(tester);
    },
  );

  testWidgets(
    'cancel clears proposed secrets without touching keyfile state or saving',
    (tester) async {
      final core = CredentialCore();
      await prepare(tester, core);
      await openCredentials(tester);
      final inputs = await fillCredentials(tester);
      await tester.tap(find.widgetWithText(KTextAction, '取消'));
      await tester.pumpAndSettle();
      expect(inputs.every((controller) => controller.text.isEmpty), isTrue);
      expect(core.credentialChanges, 0);
      expect(core.saves, 0);
      expect(core.keyfileCalls, 0);
      await finish(tester);
    },
  );

  testWidgets(
    'source change revokes a pending rekey and cannot start saving in another vault',
    (tester) async {
      final core = CredentialCore()
        ..credentialCompletion = Completer<Object?>();
      await prepare(tester, core);
      await openCredentials(tester);
      final inputs = await fillCredentials(tester);
      await submit(tester, settle: false);
      await nativeEvent(
        tester,
        const MethodCall('sourceChanging', 'replacement-selection'),
      );
      expect(inputs.every((controller) => controller.text.isEmpty), isTrue);
      core.credentialCompletion!.complete({
        'dirty': true,
        'authorized': true,
        'revision': 1,
      });
      await tester.pumpAndSettle();
      expect(core.saves, 0);
      expect(find.byType(CredentialsDialog), findsNothing);
      expect(tester.takeException(), isNull);
      await finish(tester);
    },
  );

  testWidgets('lock during persistence ignores a late save completion', (
    tester,
  ) async {
    final core = CredentialCore()..saveCompletion = Completer<Object?>();
    await prepare(tester, core);
    await openCredentials(tester);
    final inputs = await fillCredentials(tester);
    await submit(tester, settle: false);
    await nativeEvent(tester, const MethodCall('locked'));
    expect(inputs.every((controller) => controller.text.isEmpty), isTrue);
    core.saveCompletion!.complete(null);
    await tester.pumpAndSettle();
    expect(core.credentialChanges, 1);
    expect(core.saves, 1);
    expect(find.byType(CredentialsDialog), findsNothing);
    expect(find.byKey(const Key('password')), findsOneWidget);
    expect(tester.takeException(), isNull);
    await finish(tester);
  });

  testWidgets(
    'application disposal wipes proposed inputs before a late mutation result',
    (tester) async {
      final core = CredentialCore()
        ..credentialCompletion = Completer<Object?>();
      await prepare(tester, core);
      await openCredentials(tester);
      final inputs = await fillCredentials(tester);
      await submit(tester, settle: false);
      await finish(tester);
      expect(inputs.every((controller) => controller.text.isEmpty), isTrue);
      core.credentialCompletion!.complete({
        'dirty': true,
        'authorized': true,
        'revision': 1,
      });
      await tester.pumpAndSettle();
      expect(core.saves, 0);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'credential save conflict clears input and uses the existing explicit conflict flow',
    (tester) async {
      final core = CredentialCore()..conflictSave = true;
      await prepare(tester, core);
      await openCredentials(tester);
      final inputs = await fillCredentials(tester);
      await submit(tester);
      expect(inputs.every((controller) => controller.text.isEmpty), isTrue);
      expect(find.byType(CredentialsDialog), findsNothing);
      expect(find.byType(SaveConflictDialog), findsOneWidget);
      expect(core.credentialChanges, 1);
      expect(core.saves, 1);
      expect(core.dirty, isTrue);
      await tester.tap(find.descendant(of: find.byType(SaveConflictDialog), matching: find.text('取消')));
      await tester.pumpAndSettle();
      expect(core.credentialChanges, 1);
      expect(core.saves, 1);
      await finish(tester);
    },
  );

  testWidgets(
    'master password form stays scrollable with errors and save at 700x600 and double-size text',
    (tester) async {
      final core = CredentialCore()
        ..credentialError = 'unsupported_credentials';
      await prepare(tester, core);
      await openCredentials(tester);
      tester.view.physicalSize = const Size(700, 600);
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await tester.pumpAndSettle();
      for (final key in ['new-master-password', 'confirm-master-password']) {
        await tester.ensureVisible(find.byKey(Key(key)));
        await tester.enterText(
          find.byKey(Key(key)),
          'synthetic large text only',
        );
      }
      await submit(tester);
      final feedback = find.text('当前密码库不支持修改主密码');
      await tester.ensureVisible(feedback);
      await tester.pumpAndSettle();
      expect(feedback.hitTestable(), findsOneWidget);
      expect(
        find.byKey(const Key('apply-credentials')).hitTestable(),
        findsOneWidget,
      );
      expect(find.text('选择密钥文件…'), findsNothing);
      expect(tester.takeException(), isNull);
      core.credentialError = null;
      await submit(tester);
      expect(core.credentialChanges, 2);
      expect(core.saves, 1);
      expect(find.byType(CredentialsDialog), findsNothing);
      expect(tester.takeException(), isNull);
      await finish(tester);
    },
  );

  testWidgets(
    'master password reset sends only necessary session, revision and required password fields',
    (tester) async {
      final core = CredentialCore();
      await prepare(tester, core);
      await openCredentials(tester);
      await fillCredentials(tester);
      await submit(tester);
      expect(core.credentialArguments!.keys.toSet(), {
        'handle',
        'epoch',
        'revision',
        'password',
      });
      expect(
        core.credentialArguments!['password'] is String &&
            (core.credentialArguments!['password'] as String).isNotEmpty,
        isTrue,
      );
      expect(core.saveArguments.single.keys.toSet(), {'handle', 'epoch'});
      expect(core.keyfileCalls, 0);
      expect(core.credentialChanges, 1);
      expect(core.saves, 1);
      expect(core.dirty, isFalse);
      await finish(tester);
    },
  );

  testWidgets(
    'reset exposes no alternate mode and never selects or clears a creation keyfile',
    (tester) async {
      final core = CredentialCore();
      await prepare(tester, core);
      await openCredentials(tester);
      expect(find.text('选择密钥文件…'), findsNothing);
      expect(find.text('使用新的主密码'), findsNothing);
      expect(find.byType(CheckboxListTile), findsNothing);
      await tester.tap(find.widgetWithText(KTextAction, '取消'));
      await tester.pumpAndSettle();
      expect(core.keyfileCalls, 0);
      await openCredentials(tester);
      await fillCredentials(tester);
      await submit(tester);
      expect(core.keyfileCalls, 0);
      expect(core.credentialChanges, 1);
      expect(core.saves, 1);
      await finish(tester);
    },
  );
  testWidgets(
    'accepted password receipt is retained when a later revision appears before save retry',
    (tester) async {
      final api = syntheticRustApi;
      final before = api.safeSaveExpectedRevisions.length;
      final core = CredentialCore()..failSave = true;
      await prepare(tester, core);
      await openCredentials(tester);
      await fillCredentials(tester);
      await submit(tester);
      core.historyRevision = 99;
      core.failSave = false;
      await submit(tester);
      expect(core.credentialChanges, 1);
      expect(api.safeSaveExpectedRevisions.skip(before).toList(), [
        BigInt.one,
        BigInt.one,
      ]);
      await finish(tester);
    },
  );
  testWidgets(
    'unknown stage reply wipes inputs and blocks all duplicate password submissions',
    (tester) async {
      final core = CredentialCore()
        ..credentialCompletion = Completer<Object?>();
      await prepare(tester, core);
      await openCredentials(tester);
      final inputs = await fillCredentials(tester);
      await submit(tester, settle: false);
      core.credentialCompletion!.complete(null);
      await tester.pumpAndSettle();
      expect(core.credentialChanges, 1);
      expect(core.saves, 0);
      expect(find.text('关闭'), findsOneWidget);
      expect(find.text('取消'), findsNothing);
      expect(inputs.every((controller) => controller.text.isEmpty), true);
      expect(
        tester
            .widget<FilledButton>(find.byKey(const Key('apply-credentials')))
            .onPressed,
        isNull,
      );
      expect(find.textContaining('请关闭后重新打开密码库核对'), findsOneWidget);
      await finish(tester);
    },
  );
  testWidgets(
    'commit uncertainty never stages or saves again from the credential form',
    (tester) async {
      final core = CredentialCore()..saveError = 'core_15';
      await prepare(tester, core);
      await openCredentials(tester);
      await fillCredentials(tester);
      await submit(tester);
      expect(core.credentialChanges, 1);
      expect(core.saves, 1);
      expect(
        tester
            .widget<FilledButton>(find.byKey(const Key('apply-credentials')))
            .onPressed,
        isNull,
      );
      expect(find.textContaining('保存结果需要检查'), findsOneWidget);
      await finish(tester);
    },
  );
  testWidgets(
    'accepted master password clears an older committed undo receipt before later save retry',
    (tester) async {
      final core = CleanReceiptLostUndoCore();
      final before = syntheticRustApi.safeSaveExpectedRevisions.length;
      await prepare(tester, core);
      await undoMenu(tester);
      expect(core.executions, 1);
      expect(core.saves, 1);
      expect(core.dirty, false);
      expect(core.historyRevision, 1);
      await openCredentials(tester);
      await fillCredentials(tester);
      await submit(tester);
      expect(core.credentialChanges, 1);
      expect(core.saves, 2);
      expect(core.dirty, false);
      expect(core.historyRevision, 2);
      expect(core.committedCredentialDetailReads, 1);
      core.failSave = true;
      await tester.tap(find.byKey(const Key('entry-more-actions')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('附件…'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('add-attachment')));
      // The attachment page remains busy beneath its save-retry confirmation.
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(core.attachmentAdds, 1);
      expect(core.saves, 3);
      expect(core.historyRevision, 3);
      expect(find.text('重试保存'), findsOneWidget);
      core.failSave = false;
      await tester.tap(find.text('重试保存'));
      await tester.pumpAndSettle();
      expect(core.executions, 1);
      expect(core.credentialChanges, 1);
      expect(core.attachmentAdds, 1);
      expect(core.saves, 4);
      expect(core.dirty, false);
      expect(syntheticRustApi.safeSaveExpectedRevisions.skip(before).toList(), [
        BigInt.one,
        BigInt.from(2),
        BigInt.from(3),
        BigInt.from(3),
      ]);
      await finish(tester);
    },
  );
}
