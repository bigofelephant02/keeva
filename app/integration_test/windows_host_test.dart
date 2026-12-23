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

  testWidgets('Windows 真实宿主边界：FRB 挂载、keeva/ui 内边距与 unsupported 边界', (t) async {
    await initTestRustLib();
    final sub = ui.attachUi(windowId: 'integration-windows').listen((_) {});
    try {
      final bootstrap = ui.takeUiBootstrap(windowId: 'integration-windows');
      expect(bootstrap.stateSeq, greaterThanOrEqualTo(BigInt.zero));
      expect(access.accessView().phase, isA<access.AccessPhase>());
    } finally {
      ui.detachUi(windowId: 'integration-windows');
      await sub.cancel();
    }

    const channel = PlatformChannel();
    final insets = await channel.probeWindowInsets();
    expect(insets, isNotNull);
    expect(insets!.topInset, greaterThanOrEqualTo(0));

    for (final call in <Future<Object?> Function()>[
      () => channel.setMenuItems(const {}),
      () => channel.setSecureInputActive(true),
    ]) {
      await expectLater(
        call(),
        throwsA(
          isA<PlatformException>().having((e) => e.code, 'code', 'unsupported'),
        ),
      );
    }
  }, skip: !Platform.isWindows);
}
