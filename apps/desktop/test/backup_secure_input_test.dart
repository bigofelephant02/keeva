import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'preferences_test.dart' show PreferencesBackend, setup, native;
import 'secure_input_test.dart' show InputHost;

class SecureBackupBackend extends PreferencesBackend {
  int verificationCalls = 0;
  @override
  Future<Object?> handle(MethodCall call) {
    if (call.method == 'syntheticBackupVerify') verificationCalls++;
    return super.handle(call);
  }
}

void main() {
  for (final action in ['submit', 'cancel', 'lock']) {
    testWidgets('backup password uses a named native secure input: $action', (
      tester,
    ) async {
      final input = InputHost()..install();
      addTearDown(input.uninstall);
      final backend = SecureBackupBackend();
      await setup(tester, backend);
      unawaited(native('backupListRequested'));
      await tester.pumpAndSettle();
      await tester.tap(find.textContaining('每日自动'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('backup-password-dialog')), findsOneWidget);
      final index = input.creationParameters.indexWhere(
        (parameters) => parameters['label'] == '该备份的主密码',
      );
      expect(index, greaterThanOrEqualTo(0));
      final slot = input.slots[index];
      expect(slot.type, 'dev.keeplune/secure-input');
      expect(
        find.descendant(
          of: find.byKey(const Key('backup-password-dialog')),
          matching: find.byType(EditableText),
        ),
        findsNothing,
        reason: 'concealed passwords must not use the generic Flutter editor',
      );
      await input.event(slot, 'changed', {
        'revision': 2,
        'value': 'synthetic-backup-password',
      });
      await tester.pump();
      if (action == 'submit') {
        await input.event(slot, 'submitted');
        await tester.pumpAndSettle();
        expect(backend.verificationCalls, 1);
        expect(find.byKey(const Key('backup-verify-result')), findsOneWidget);
      } else if (action == 'cancel') {
        await tester.tap(find.text('取消').last);
        await tester.pumpAndSettle();
        expect(backend.verificationCalls, 0);
      } else {
        await native('locked');
        await tester.pumpAndSettle();
        await input.event(slot, 'changed', {
          'revision': 3,
          'value': 'synthetic-late-input',
        });
        await input.event(slot, 'submitted');
        await tester.pumpAndSettle();
        expect(backend.verificationCalls, 0);
      }
      expect(find.byKey(const Key('backup-password-dialog')), findsNothing);
      expect(slot.disposed, isTrue);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));
  }
}
