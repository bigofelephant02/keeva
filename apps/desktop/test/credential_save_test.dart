import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keeplune/credentials_dialog.dart';
import 'package:keeplune/main.dart' show coreChannel;

import 'editing_test.dart' show SyntheticCore, prepare, openCredentials;

class CredentialCore extends SyntheticCore {
  String? credentialError, saveError;
  bool unconfirmedSave = false;
  int keyfileClears = 0;
  Completer<Object?>? keyfileCompletion;
  @override
  Future<Object?> handle(MethodCall call) async {
    if (call.method == 'clearCreationKeyfile') {
      keyfileClears++;
      return null;
    }
    if (call.method == 'selectCreationKeyfile' && keyfileCompletion != null) {
      return keyfileCompletion!.future;
    }
    if (call.method == 'changeCredentials' && credentialError != null) {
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
    'accepted credentials clear both inputs before a pending safe save and reject duplicate submit',
    (tester) async {
      final core = CredentialCore()..saveCompletion = Completer<Object?>();
      await prepare(tester, core);
      await openCredentials(tester);
      final inputs = await fillCredentials(tester);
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

  for (final code in ['backup', 'unexpected']) {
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
      expect(find.text('新凭据已保留，尚未写入密码库，请重试保存'), findsOneWidget);
      await tester.tap(find.widgetWithText(TextButton, '关闭'));
      await tester.pumpAndSettle();
      expect(core.dirty, isTrue);
      expect(core.credentialChanges, 1);
      expect(core.saves, 1);
      expect(core.keyfileClears, greaterThanOrEqualTo(2));
      await finish(tester);
    },
  );

  testWidgets(
    'cancel clears proposed secrets and pending keyfile without saving',
    (tester) async {
      final core = CredentialCore();
      await prepare(tester, core);
      await openCredentials(tester);
      final inputs = await fillCredentials(tester);
      await tester.tap(find.widgetWithText(TextButton, '取消'));
      await tester.pumpAndSettle();
      expect(inputs.every((controller) => controller.text.isEmpty), isTrue);
      expect(core.credentialChanges, 0);
      expect(core.saves, 0);
      expect(core.keyfileClears, greaterThanOrEqualTo(2));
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
      expect(find.text('密码库文件已改变'), findsOneWidget);
      expect(core.credentialChanges, 1);
      expect(core.saves, 1);
      expect(core.dirty, isTrue);
      await tester.tap(find.widgetWithText(TextButton, '取消'));
      await tester.pumpAndSettle();
      expect(core.credentialChanges, 1);
      expect(core.saves, 1);
      await finish(tester);
    },
  );

  testWidgets(
    'nonempty password plus keyfile is saved in one confirmed action',
    (tester) async {
      final core = CredentialCore();
      await prepare(tester, core);
      await openCredentials(tester);
      await fillCredentials(tester);
      await tester.tap(find.text('选择密钥文件…'));
      await tester.pumpAndSettle();
      await submit(tester);
      expect(
        core.credentialArguments!['password'] is String &&
            (core.credentialArguments!['password'] as String).isNotEmpty,
        isTrue,
      );
      expect(core.credentialArguments!['useKeyfile'], isTrue);
      expect(core.credentialChanges, 1);
      expect(core.saves, 1);
      expect(core.dirty, isFalse);
      await finish(tester);
    },
  );

  testWidgets(
    'pending keyfile selection is revoked on lock and does not repopulate a closed dialog',
    (tester) async {
      final core = CredentialCore()..keyfileCompletion = Completer<Object?>();
      await prepare(tester, core);
      await openCredentials(tester);
      final inputs = await fillCredentials(tester);
      await tester.tap(find.text('选择密钥文件…'));
      await tester.pump();
      await nativeEvent(tester, const MethodCall('locked'));
      expect(inputs.every((controller) => controller.text.isEmpty), isTrue);
      core.keyfileCompletion!.complete('synthetic-late.keyx');
      await tester.pumpAndSettle();
      expect(find.text('synthetic-late.keyx'), findsNothing);
      expect(core.credentialChanges, 0);
      expect(core.saves, 0);
      expect(tester.takeException(), isNull);
      await finish(tester);
    },
  );
}
