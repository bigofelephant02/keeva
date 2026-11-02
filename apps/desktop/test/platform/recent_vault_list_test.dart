import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keeplune/welcome_page.dart';
import 'package:keeplune/platform/contracts.dart';

void main() {
  testWidgets(
    'welcome exposes independent open and forget targets on narrow screens',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      String? opened, forgotten;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: WelcomePage(
              recent: const [
                RecentLocation(id: 'synthetic-a', name: 'Synthetic.kdbx'),
              ],
              onOpenRecent: (id) => opened = id,
              onForgetRecent: (id) => forgotten = id,
            ),
          ),
        ),
      );
      await tester.ensureVisible(find.text('Synthetic.kdbx'));
      await tester.tap(find.text('Synthetic.kdbx'));
      expect(opened, 'synthetic-a');
      expect(forgotten, isNull);
      opened = null;
      await tester.tap(find.byTooltip('移除记录'));
      expect(forgotten, 'synthetic-a');
      expect(opened, isNull);
      expect(tester.takeException(), isNull);
    },
  );
}
