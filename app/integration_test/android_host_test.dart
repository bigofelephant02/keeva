import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:keeva/platform/android_fill_bridge.dart';
import 'package:keeva/src/rust/api/access.dart' as access;
import 'package:keeva/src/rust/api/ui.dart' as ui;

import 'support/actions.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Android 真实宿主边界：FRB 挂载与 keeva/system_fill 状态查询', (t) async {
    await initTestRustLib();
    final sub = ui.attachUi(windowId: 'integration-android').listen((_) {});
    try {
      final bootstrap = ui.takeUiBootstrap(windowId: 'integration-android');
      expect(bootstrap.stateSeq, greaterThanOrEqualTo(BigInt.zero));
      expect(access.accessView().phase, isA<access.AccessPhase>());
    } finally {
      ui.detachUi(windowId: 'integration-android');
      await sub.cancel();
    }

    const bridge = AndroidFillBridge();
    final status = await bridge.getSystemFillStatus();
    expect(status, isNotNull);
  }, skip: !Platform.isAndroid);
}
