import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:keeplune/platform/composition.dart';
import 'package:keeplune/main.dart';

import 'synthetic_macos_host.dart' show stubSyntheticSystemLockSubscription;

void main() {
  testWidgets('native window capability retains both welcome actions', (
    tester,
  ) async {
    const channel = MethodChannel('dev.keeplune/core');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      return null;
    });
    stubSyntheticSystemLockSubscription();
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          platformServicesProvider.overrideWithValue(
            createPlatformServices(TargetPlatform.macOS),
          ),
        ],
        child: KeepluneApp(home: buildVaultWindow()),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(AppBar), findsNothing);
    expect(find.text('新建密码库'), findsOneWidget);
    expect(find.text('打开密码库'), findsOneWidget);
    expect(find.text('恢复未保存的修改'), findsNothing);
  });
}
