// 浮动提示共享组件的布局关系测试（docs/dev/testing.md「设计规范检查」）。

import 'package:flutter_test/flutter_test.dart';
import 'package:keelune/theme/theme.dart';
import 'package:keelune/ui/ui.dart';
import 'package:material_ui/material_ui.dart';

Widget _host({TargetPlatform platform = TargetPlatform.macOS}) => MaterialApp(
  theme: keeluneTheme(brightness: Brightness.light)
      .copyWith(platform: platform),
  home: Scaffold(
    body: Builder(
      builder: (context) => Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextButton(
              key: const Key('a'),
              onPressed: () => KStatusToast.show(context, '第一条'),
              child: const Text('a'),
            ),
            TextButton(
              key: const Key('b'),
              onPressed: () => KStatusToast.show(
                context,
                '第二条，很长很长很长很长很长很长很长很长很长很长很长很长很长很长很长很长很长很长',
              ),
              child: const Text('b'),
            ),
          ],
        ),
      ),
    ),
  ),
);

void main() {
  for (final platform in [TargetPlatform.iOS, TargetPlatform.macOS]) {
    testWidgets('浮动提示跟随平台安全区，显示和消失都保持表单位置 $platform', (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(390, 844);
      t.view.padding = const FakeViewPadding(top: 44);
      t.view.viewInsets = const FakeViewPadding(bottom: 300);
      addTearDown(t.view.reset);
      await t.pumpWidget(_host(platform: platform));
      final trigger = find.byKey(const Key('a'));
      final before = t.getRect(trigger);
      await t.tap(trigger);
      await t.pumpAndSettle();
      final toast = t.getRect(find.byKey(const Key('k-toast')));
      expect(t.getRect(trigger), before);
      if (platform == TargetPlatform.iOS) {
        expect(toast.top, greaterThanOrEqualTo(44));
        expect(toast.bottom, lessThan(before.top));
      } else {
        expect(toast.top, greaterThan(before.bottom));
      }
      await t.pump(const Duration(seconds: 6));
      await t.pumpAndSettle();
      expect(find.byType(KStatusToast), findsNothing);
      expect(t.getRect(trigger), before);
    });
  }

  testWidgets('浮动提示：限宽、新一条替换旧一条、图标与首行文字居中对齐', (t) async {
    t.view.physicalSize = const Size(1200, 800);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(_host());
    await t.tap(find.byKey(const Key('a')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('b')));
    await t.pumpAndSettle();
    expect(find.byType(KStatusToast), findsOneWidget, reason: '只显示最新一条');
    expect(find.text('第一条'), findsNothing);
    final box = t.getRect(find.byKey(const Key('k-toast')));
    expect(box.width, lessThanOrEqualTo(KLayout.toastMax));
    final icon = t.getRect(find.byKey(const Key('k-toast-icon')));
    final text = t.getRect(find.byKey(const Key('k-toast-text')));
    expect(icon.left - box.left, KControlShared.toastPadH);
    expect(text.left - icon.right, KControlShared.toastGap);
    expect(icon.top, greaterThanOrEqualTo(text.top));
  });

  testWidgets('浮动提示：窄窗口两侧留边，不贴边', (t) async {
    t.view.physicalSize = const Size(360, 700);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(_host());
    await t.tap(find.byKey(const Key('b')));
    await t.pumpAndSettle();
    final box = t.getRect(find.byKey(const Key('k-toast')));
    expect(box.left, greaterThanOrEqualTo(KSpace.lg));
    expect(360 - box.right, greaterThanOrEqualTo(KSpace.lg));
  });
}
