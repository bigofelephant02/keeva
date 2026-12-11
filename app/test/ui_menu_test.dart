// 菜单类共享组件的布局关系测试（docs/testing.md「设计规范检查」）。

import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keelune/theme/theme.dart';
import 'package:keelune/ui/ui.dart';
import 'package:keelune/ui/glyphs.dart';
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
        trailingActions: [
          KIconAction(
            key: const Key('info-a'),
            glyph: Glyph.info,
            label: '信息',
            onPressed: widget.onInfo,
          ),
        ],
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
  testWidgets('排序菜单对齐两行标签，勾标保留在标签前', (t) async {
    await t.pumpWidget(
      _host(
        KMenuAnchor(
          outerWidth: KPopover.sortWidth,
          builder: (_, menu) => KButton('排序', onPressed: menu.open),
          menuChildren: [
            KMenuRow(
              label: '名称',
              leadingCheck: true,
              selected: true,
              onPressed: () {},
            ),
            KMenuRow(label: '日期', leadingCheck: true, onPressed: () {}),
          ],
        ),
      ),
    );
    await t.tap(find.text('排序'));
    await t.pumpAndSettle();
    final first = t.getRect(find.text('名称'));
    final second = t.getRect(find.text('日期'));
    final check = t.getRect(
      find.byWidgetPredicate((w) => w is GlyphIcon && w.glyph == Glyph.check),
    );
    expect(first.left, second.left);
    expect(check.right, lessThan(first.left));
    expect(t.getSize(find.byType(KGlassSurface)).width, KPopover.sortWidth);
    expect(
      t.getRect(find.byType(KGlassSurface)).top -
          t.getRect(find.widgetWithText(KButton, '排序')).bottom,
      KSpace.sm,
    );
  });

  for (final platform in [TargetPlatform.macOS, TargetPlatform.iOS]) {
    testWidgets('${platform.name} 紧凑选择器填满栏宽，外缘可按', (t) async {
      var presses = 0;
      const width = 400.0;
      await t.pumpWidget(
        _host(
          SizedBox(
            width: width,
            child: KSelectionTrigger(
              style: KSelectionTriggerStyle.compactField,
              fullWidth: true,
              label: '选项',
              onPressed: () => presses++,
            ),
          ),
          platform: platform,
        ),
      );
      final trigger = find.byType(KSelectionTrigger);
      final ui = KUi.of(t.element(trigger));
      final target = t.getRect(
        find.descendant(of: trigger, matching: find.byType(GestureDetector)),
      );
      final surface = t.getRect(find.byKey(const Key('k-action-surface')));
      expect(target.width, width);
      expect(target.height, greaterThanOrEqualTo(ui.metrics.target));
      expect(surface.height, lessThan(target.height));
      await t.tapAt(Offset(target.center.dx, (target.top + surface.top) / 2));
      await t.pumpAndSettle();
      expect(presses, 1);
    });
  }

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

  Widget rowWith(List<Widget> actions, {Widget? status}) => KMenuAnchor(
    controller: MenuController(),
    menuChildren: [
      KMenuRow(
        key: const Key('row'),
        label: '个人',
        status: status,
        onPressed: () {},
        trailingActions: actions,
      ),
      KMenuRow(key: const Key('plain'), label: '团队', onPressed: () {}),
    ],
    builder: (context, c) => KSelectionTrigger(
      key: const Key('trigger'),
      label: '个人',
      onPressed: c.open,
    ),
  );

  for (final p in [TargetPlatform.macOS, TargetPlatform.iOS]) {
    testWidgets('${p.name}：两个尾部操作并排、贴右缘、各自正方且等于行高', (t) async {
      await t.pumpWidget(
        _host(
          rowWith([
            KIconAction(
              key: const Key('a1'),
              glyph: Glyph.info,
              label: '信息',
              onPressed: () {},
            ),
            KIconAction(
              key: const Key('a2'),
              glyph: Glyph.close,
              label: '移除',
              onPressed: () {},
            ),
          ]),
          platform: p,
        ),
      );
      await t.tap(find.byKey(const Key('trigger')));
      await t.pumpAndSettle();
      final row = t.getRect(find.byKey(const Key('row')));
      final plain = t.getRect(find.byKey(const Key('plain')));
      final a1 = t.getRect(find.byKey(const Key('a1')));
      final a2 = t.getRect(find.byKey(const Key('a2')));
      expect(row.height, plain.height, reason: '尾部操作不撑高行');
      expect(a1.height, row.height);
      expect(a1.width, a1.height);
      expect(a2.size, a1.size);
      expect(a1.right, moreOrLessEquals(a2.left, epsilon: .5));
      expect(a2.right, moreOrLessEquals(row.right, epsilon: .5));
    });
  }

  testWidgets('图标按钮接受外部 focusNode', (t) async {
    final node = FocusNode();
    addTearDown(node.dispose);
    await t.pumpWidget(
      _host(
        KIconAction(
          key: const Key('i'),
          glyph: Glyph.info,
          label: '信息',
          focusNode: node,
          onPressed: () {},
        ),
      ),
    );
    node.requestFocus();
    await t.pump();
    expect(node.hasFocus, isTrue);
  });

  testWidgets('状态色块：在行内垂直居中，比行矮，用 chip 圆角', (t) async {
    await t.pumpWidget(
      _host(
        rowWith(
          const [],
          status: const KStatusChip(
            key: Key('chip'),
            label: '只读',
            tone: KStatusTone.warning,
          ),
        ),
      ),
    );
    await t.tap(find.byKey(const Key('trigger')));
    await t.pumpAndSettle();
    final row = t.getRect(find.byKey(const Key('row')));
    final chip = t.getRect(find.byKey(const Key('chip')));
    expect(chip.center.dy, moreOrLessEquals(row.center.dy, epsilon: .5));
    expect(chip.height, lessThan(row.height));
    final deco =
        t
                .widget<DecoratedBox>(
                  find.descendant(
                    of: find.byKey(const Key('chip')),
                    matching: find.byType(DecoratedBox),
                  ),
                )
                .decoration
            as BoxDecoration;
    expect(deco.borderRadius, BorderRadius.circular(KRadius.chip));
  });

  testWidgets('图标按钮 autofocus：出现即获得焦点', (t) async {
    await t.pumpWidget(
      _host(
        KIconAction(
          key: const Key('i'),
          glyph: Glyph.close,
          label: '关闭',
          autofocus: true,
          onPressed: () {},
        ),
      ),
    );
    await t.pump();
    expect(Focus.of(t.element(find.byType(GlyphIcon))).hasFocus, isTrue);
  });

  testWidgets('紧凑宽度下 KOptionMenu 自动以底部面板打开且选项文字左对齐', (t) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(390, 700);
    addTearDown(t.view.resetDevicePixelRatio);
    addTearDown(t.view.resetPhysicalSize);
    var picked = 0;
    await t.pumpWidget(
      _host(
        KOptionMenu<int>(
          value: 1,
          leadingCheck: true,
          sheetTitle: '排序方式',
          options: const {1: '标题', 2: '创建时间', 3: '修改时间'},
          onChanged: (v) => picked = v,
          builder: (_, menu, focus) => KButton(
            '排序',
            focusNode: focus,
            onPressed: () => menu.isOpen ? menu.close() : menu.open(),
          ),
        ),
        platform: TargetPlatform.iOS,
      ),
    );
    await t.tap(find.text('排序'));
    await t.pumpAndSettle();
    expect(find.byType(KDialogShell), findsOneWidget);
    final shell = t.getRect(find.byType(KDialogShell));
    expect(shell.width, 390);
    final first = t.getRect(find.text('标题'));
    final second = t.getRect(find.text('创建时间'));
    expect(first.left, second.left);
    expect(first.left, lessThan(40));
    await t.tap(find.text('修改时间'));
    await t.pumpAndSettle();
    expect(picked, 3);
    expect(find.byType(KDialogShell), findsNothing);
  });

  testWidgets('紧凑宽度下 KMenuAnchor(adaptiveSheet: true) 以底部面板打开并响应选择', (t) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(390, 700);
    addTearDown(t.view.resetDevicePixelRatio);
    addTearDown(t.view.resetPhysicalSize);
    var tapped = false;
    await t.pumpWidget(
      _host(
        KMenuAnchor(
          adaptiveSheet: true,
          sheetTitle: '操作',
          menuChildren: [
            KMenuRow(label: '移动条目…', onPressed: () => tapped = true),
          ],
          builder: (_, menu) => KButton(
            '更多',
            onPressed: () => menu.isOpen ? menu.close() : menu.open(),
          ),
        ),
        platform: TargetPlatform.iOS,
      ),
    );
    await t.tap(find.text('更多'));
    await t.pumpAndSettle();
    expect(find.byType(KDialogShell), findsOneWidget);
    await t.tap(find.text('移动条目…'));
    await t.pumpAndSettle();
    expect(tapped, isTrue);
    expect(find.byType(KDialogShell), findsNothing);
  });
}
