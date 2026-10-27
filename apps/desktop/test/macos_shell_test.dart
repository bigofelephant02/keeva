import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keeplune/main.dart';

void main() {
  testWidgets('macOS welcome uses native titlebar and two vault actions', (
    tester,
  ) async {
    await tester.pumpWidget(const KeepluneApp());
    await tester.pump();
    expect(find.byType(AppBar), findsNothing);
    expect(find.text('新建密码库'), findsOneWidget);
    expect(find.text('打开密码库'), findsOneWidget);
    expect(find.text('恢复未保存的修改'), findsNothing);
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));
}
