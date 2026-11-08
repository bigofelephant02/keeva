import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keeplune/main.dart';

void main() {
  testWidgets('macOS welcome uses native titlebar and two vault actions', (
    tester,
  ) async {
    const channel = MethodChannel('dev.keeplune/core');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'recentVaults') return <Object>[];
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await tester.pumpWidget(const KeepluneApp());
    await tester.pumpAndSettle();
    expect(find.byType(AppBar), findsNothing);
    expect(find.text('新建密码库'), findsOneWidget);
    expect(find.text('打开密码库'), findsOneWidget);
    expect(find.text('恢复未保存的修改'), findsNothing);
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));
}
