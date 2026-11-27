// 菜单类共享组件的布局关系测试（docs/dev/testing.md「设计规范检查」）。

import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keelune/theme/theme.dart';
import 'package:keelune/ui/ui.dart';
import 'package:material_ui/material_ui.dart';

Widget _host(Widget child, {TargetPlatform platform = TargetPlatform.macOS}) =>
    MaterialApp(
      theme: keeluneTheme(brightness: Brightness.light)
          .copyWith(platform: platform),
      home: Scaffold(
        body: KFocusVisibility(child: Center(child: child)),
      ),
    );

class _Menu extends StatefulWidget {
  const _Menu({this.onInfo, this.onChoose});
  final VoidCallback? onInfo, onChoose;
  @override
  State<_Menu> createState() => _MenuState();
}

class _MenuState extends State<_Menu> {
  final controller = MenuController();
  @override
  Widget build(BuildContext context) => KMenuAnchor(
    controller: controller,
    menuChildren: [
      const KMenuHeader(title: '最近打开', trailing: '2 个'),
      KMenuRow(
        key: const Key('row-a'),
        label: '个人',
        selected: true,
        onPressed: widget.onChoose,
        trailingAction: KIconAction(
          key: const Key('info-a'),
          icon: Icons.info_outline,
          label: '信息',
          onPressed: widget.onInfo,
        ),
      ),
      KMenuRow(key: const Key('row-b'), label: '团队', onPressed: () {}),
    ],
    builder: (context, c) => KSelectionTrigger(
      key: const Key('trigger'),
      label: '个人',
      open: c.isOpen,
      onPressed: () => c.isOpen ? c.close() : c.open(),
    ),
  );
}

void main() {
  for (final p in [TargetPlatform.macOS, TargetPlatform.iOS]) {
    testWidgets('${p.name}：菜单行不低于输入方式的命中区，行与行等高', (t) async {
      await t.pumpWidget(_host(const _Menu(), platform: p));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('trigger')));
      await t.pumpAndSettle();
      final a = t.getSize(find.byKey(const Key('row-a')));
      final b = t.getSize(find.byKey(const Key('row-b')));
      final info = t.getSize(find.byKey(const Key('info-a')));
      expect(a.height, b.height);
      expect(a.width, b.width, reason: '同一菜单的行等宽');
      expect(a.height, greaterThanOrEqualTo(info.height), reason: '尾部操作不撑高行');
    });
  }

  testWidgets('触屏菜单行比指针高', (t) async {
    Future<double> h(TargetPlatform p) async {
      await t.pumpWidget(_host(const _Menu(), platform: p));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('trigger')));
      await t.pumpAndSettle();
      final v = t.getSize(find.byKey(const Key('row-b'))).height;
      await t.tapAt(Offset.zero);
      await t.pumpAndSettle();
      return v;
    }

    expect(
      await h(TargetPlatform.iOS),
      greaterThan(await h(TargetPlatform.macOS)),
    );
  });

  testWidgets('点尾部操作不触发整行；点行触发选择', (t) async {
    var info = 0, choose = 0;
    await t.pumpWidget(
      _host(_Menu(onInfo: () => info++, onChoose: () => choose++)),
    );
    await t.tap(find.byKey(const Key('trigger')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('info-a')));
    await t.pump();
    expect((info, choose), (1, 0));
    await t.tap(find.text('个人').last);
    await t.pumpAndSettle();
    expect(choose, 1);
  });

  testWidgets('菜单行：悬停有反馈；键盘焦点描边，鼠标不显示；选中与焦点可同时区分', (t) async {
    await t.pumpWidget(_host(const _Menu()));
    await t.tap(find.byKey(const Key('trigger')));
    await t.pumpAndSettle();
    Color fill(String k) =>
        (t
                    .widget<DecoratedBox>(
                      find
                          .descendant(
                            of: find.byKey(Key(k)),
                            matching: find.byKey(const Key('k-action-surface')),
                          )
                          .first,
                    )
                    .decoration
                as BoxDecoration)
            .color!;
    bool ring(String k) => find
        .descendant(
          of: find.byKey(Key(k)),
          matching: find.byKey(const Key('k-focus-ring')),
        )
        .evaluate()
        .isNotEmpty;
    final rest = fill('row-b');
    expect(fill('row-a'), isNot(rest), reason: '选中有底色');
    final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    await mouse.moveTo(t.getCenter(find.byKey(const Key('row-b'))));
    await t.pump();
    expect(fill('row-b'), isNot(rest));
    await mouse.removePointer();
    expect(ring('row-a') || ring('row-b'), isFalse);
    await t.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await t.pump();
    expect(ring('row-a') || ring('row-b'), isTrue);
  });

  testWidgets('触发器：居中、限宽，展开时有底色', (t) async {
    await t.pumpWidget(_host(const SizedBox(width: 360, child: _Menu())));
    final r = t.getRect(find.byKey(const Key('trigger')));
    final box = t.getRect(find.byType(SizedBox).first);
    expect(r.center.dx, moreOrLessEquals(box.center.dx, epsilon: .5));
    Color fill() =>
        (t
                    .widget<DecoratedBox>(
                      find.descendant(
                        of: find.byKey(const Key('trigger')),
                        matching: find.byKey(const Key('k-action-surface')),
                      ),
                    )
                    .decoration
                as BoxDecoration)
            .color!;
    final closed = fill();
    await t.tap(find.byKey(const Key('trigger')));
    await t.pumpAndSettle();
    expect(fill(), isNot(closed));
  });
}
