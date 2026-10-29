import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keeplune/recent_vault_picker.dart';

void main() {
  testWidgets(
    'recent chooser scrolls long names at doubled text in compact window',
    (tester) async {
      tester.view.physicalSize = const Size(520, 652);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        MaterialApp(
          home: MediaQuery(
            data: const MediaQueryData(
              size: Size(520, 652),
              textScaler: TextScaler.linear(2),
            ),
            child: Scaffold(
              body: RecentVaultPicker(
                vaults: [
                  for (var i = 0; i < 12; i++)
                    (id: '$i', name: '很长的个人密码库名称与工作项目 $i.kdbx'),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('取消'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.drag(
        find.byType(SingleChildScrollView),
        const Offset(0, -1800),
      );
      await tester.pumpAndSettle();
      expect(find.text('很长的个人密码库名称与工作项目 11.kdbx'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
