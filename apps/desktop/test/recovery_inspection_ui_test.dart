import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keeplune/main.dart';

import 'editing_test.dart' show SyntheticCore;

class InspectionFailureCore extends SyntheticCore {
  bool failInspection = true;
  @override
  Future<Object?> handle(MethodCall call) async {
    if (call.method == 'syntheticRecoveryState' && failInspection) {
      throw PlatformException(
        code: 'core_13',
        message: 'private storage detail',
      );
    }
    return super.handle(call);
  }
}

void main() {
  testWidgets(
    'failed recovery inspection blocks unlock and preserves password for retry',
    (tester) async {
      final core = InspectionFailureCore();
      tester.view.physicalSize = const Size(1120, 760);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(coreChannel, core.handle);
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(coreChannel, null),
      );
      await tester.pumpWidget(const KeepluneApp());
      await tester.tap(find.byKey(const Key('open')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('password')),
        'synthetic-only',
      );
      await tester.tap(find.byKey(const Key('unlock')));
      await tester.pumpAndSettle();
      expect(core.unlocks, 0);
      expect(find.text('暂时无法检查此前保留的修改，请重新打开密码库后重试'), findsOneWidget);
      expect(find.textContaining('private storage detail'), findsNothing);
      expect(
        tester
            .widget<TextField>(find.byKey(const Key('password')))
            .controller!
            .text,
        'synthetic-only',
      );
      core.failInspection = false;
      await tester.tap(find.byKey(const Key('unlock')));
      await tester.pumpAndSettle();
      expect(core.unlocks, 1);
      expect(find.byKey(const Key('password')), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    },
  );
}
