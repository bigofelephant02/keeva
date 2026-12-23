import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:keeva/platform/platform_channel.dart';
import 'package:keeva/src/rust/api/access.dart' as access;
import 'package:keeva/src/rust/api/ui.dart' as ui;

import 'support/actions.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await Future<void>.delayed(const Duration(milliseconds: 500));
  });

  testWidgets('macOS 真实宿主边界：FRB 挂载、keeva/ui 内边距与窗口控制', (t) async {
    await initTestRustLib();
    final sub = ui.attachUi(windowId: 'integration-macos').listen((_) {});
    try {
      final bootstrap = ui.takeUiBootstrap(windowId: 'integration-macos');
      expect(bootstrap.stateSeq, greaterThanOrEqualTo(BigInt.zero));
      expect(access.accessView().phase, isA<access.AccessPhase>());
    } finally {
      ui.detachUi(windowId: 'integration-macos');
      await sub.cancel();
    }

    const channel = PlatformChannel();
    final insets = await channel.probeWindowInsets();
    expect(insets, isNotNull);
    expect(insets!.topInset, greaterThanOrEqualTo(0));

    await channel.setSecureInputActive(false);
    await channel.setMenuItems(const {});

    await expectLater(
      channel.performWindowControl('invalid'),
      throwsA(
        isA<PlatformException>().having(
          (e) => e.code,
          'code',
          'invalidArgument',
        ),
      ),
    );
  }, skip: !Platform.isMacOS);
}
