import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keeplune/main.dart';

import 'editing_test.dart' show SyntheticCore, prepare;

class RetryBackupCore extends SyntheticCore {
  final attempts = <String>[];
  final calls = <String>[];
  bool cancelCheck = false;
  @override
  Future<Object?> handle(MethodCall call) async {
    calls.add(call.method);
    if (call.method == 'prepareManualBackupCheckScope' && cancelCheck)
      return null;
    if (call.method == 'syntheticRunManualBackup') {
      final args = call.arguments as Map;
      expectSync(args['revision'], historyRevision);
      if (args['reconcile'] == true) {
        attempts.add('check');
        if (cancelCheck && args['registration'] == 69)
          throw PlatformException(code: 'core_13');
        return {'readyToCreate': true};
      }
      attempts.add('create');
      if (attempts.length == 1) throw PlatformException(code: 'core_13');
      return {'backedUp': true};
    }
    return super.handle(call);
  }
}

Future<void> begin(WidgetTester tester, SyntheticCore core) async {
  unawaited(
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .handlePlatformMessage(
          coreChannel.name,
          const StandardMethodCodec().encodeMethodCall(
            MethodCall('manualBackupRequested', core.reportedInterface),
          ),
          (_) {},
        ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
    'confirmed missing backup requires explicit retry and keeps source open',
    (tester) async {
      final core = RetryBackupCore();
      await prepare(tester, core);
      await begin(tester, core);
      expect(find.text('保存未完成'), findsOneWidget);
      expect(find.textContaining('如果已有同名文件'), findsOneWidget);
      expect(core.attempts, ['create', 'check'], reason: core.calls.join(', '));
      expect(core.saveAsChecks, 0);
      expect(find.text('重试保存'), findsOneWidget);
      expect(core.attempts, ['create', 'check']);
      expect(find.text('备份已保存，当前密码库保持打开。'), findsNothing);
      await tester.tap(find.text('重试保存'));
      await tester.pumpAndSettle();
      expect(core.attempts, ['create', 'check', 'check', 'create']);
      expect(find.text('备份已保存，当前密码库保持打开。'), findsOneWidget);
      expect(find.text('Synthetic title'), findsWidgets);
      expect(
        core.mutations + core.saves + core.saveAsCalls + core.savedCopyOpens,
        0,
      );
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    },
  );
  testWidgets(
    'canceling check panel keeps uncertainty and never creates again',
    (tester) async {
      final core = RetryBackupCore()..cancelCheck = true;
      await prepare(tester, core);
      await begin(tester, core);
      await tester.tap(find.text('重试保存'));
      await tester.pumpAndSettle();
      expect(core.attempts, ['create', 'check']);
      expect(find.textContaining('备份暂时无法完成'), findsOneWidget);
      await tester.tap(find.text('稍后'));
      await tester.pumpAndSettle();
      expect(core.attempts, ['create', 'check']);
      expect(find.text('Synthetic title'), findsWidgets);
      expect(find.text('备份已保存，当前密码库保持打开。'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    },
  );
}
