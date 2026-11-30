// 共享组件的布局关系测试（docs/dev/testing.md「设计规范检查」）。
// 只断言控件之间的关系：等高、命中区下限、文字放大不溢出、焦点只随键盘显示。
// 不断言具体数值，调整 design/tokens.json 不需要改这里。

import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keelune/theme/theme.dart';
import 'package:keelune/ui/ui.dart';
import 'package:material_ui/material_ui.dart';

Widget _host(
  Widget child, {
  TargetPlatform platform = TargetPlatform.macOS,
  double scale = 1,
}) => MaterialApp(
  theme: keeluneTheme(brightness: Brightness.light)
      .copyWith(platform: platform),
  home: MediaQuery(
    data: MediaQueryData(
      size: const Size(800, 600),
      textScaler: TextScaler.linear(scale),
    ),
    child: Scaffold(
      body: Center(
        child: SizedBox(width: 360, child: KFocusVisibility(child: child)),
      ),
    ),
  ),
);

Widget _form() => Column(
  mainAxisSize: MainAxisSize.min,
  crossAxisAlignment: CrossAxisAlignment.stretch,
  children: [
    KField(
      key: const Key('field'),
      label: '主密码',
      controller: TextEditingController(),
      obscure: true,
    ),
    KButton(
      '解锁',
      key: const Key('primary'),
      kind: KButtonKind.primary,
      form: true,
      onPressed: () {},
    ),
    KButton('取消', key: const Key('inline'), onPressed: () {}),
  ],
);

void main() {
  testWidgets('指针设置行比条目列表紧凑，触屏保留完整命中区', (t) async {
    final toggle = KSwitchRow(title: '启用', value: false, onChanged: (_) {});
    final select = KSelectRow(
      title: '闲置后锁定',
      value: Brightness.dark,
      options: const {Brightness.dark: '5 分钟'},
      onChanged: (_) {},
    );
    for (final platform in [TargetPlatform.macOS, TargetPlatform.iOS]) {
      await t.pumpWidget(
        _host(
          Column(mainAxisSize: MainAxisSize.min, children: [toggle, select]),
          platform: platform,
        ),
      );
      await t.pumpAndSettle();
      final metrics = KUi.of(t.element(find.byWidget(toggle))).metrics;
      for (final row in [toggle, select]) {
        final height = t.getSize(find.byWidget(row)).height;
        expect(height, greaterThanOrEqualTo(metrics.target));
        if (platform == TargetPlatform.macOS) {
          expect(height, lessThan(metrics.row));
        } else {
          expect(height, greaterThanOrEqualTo(metrics.row));
        }
      }
    }
  });

  for (final platform in [TargetPlatform.macOS, TargetPlatform.iOS]) {
    for (final scale in [1.0, 1.3]) {
      testWidgets('${platform.name} ×$scale：表单主按钮与输入框等高、等宽，不溢出', (t) async {
        await t.pumpWidget(_host(_form(), platform: platform, scale: scale));
        expect(t.takeException(), isNull);
        final input = t.getRect(find.byKey(const Key('k-input-surface')));
        final primary = t.getRect(find.byKey(const Key('primary')));
        expect(primary.height, moreOrLessEquals(input.height, epsilon: .5));
        expect(primary.left, moreOrLessEquals(input.left, epsilon: .5));
        expect(primary.right, moreOrLessEquals(input.right, epsilon: .5));
      });
    }
  }

  testWidgets('触屏的命中区与字段都比指针大；窗口宽度不改变控件高度', (t) async {
    Future<(double, double)> measure(TargetPlatform p, double width) async {
      t.view.physicalSize = Size(width, 700);
      t.view.devicePixelRatio = 1;
      await t.pumpWidget(_host(_form(), platform: p));
      await t.pumpAndSettle();
      return (
        t.getSize(find.byKey(const Key('inline'))).height,
        t.getSize(find.byKey(const Key('k-input-surface'))).height,
      );
    }

    addTearDown(t.view.reset);
    final wide = await measure(TargetPlatform.macOS, 1400);
    final narrow = await measure(TargetPlatform.macOS, 420);
    final touch = await measure(TargetPlatform.iOS, 1400);
    expect(narrow, wide, reason: '窗口变窄不应切换到触屏尺寸');
    expect(touch.$1, greaterThan(wide.$1));
    expect(touch.$2, greaterThan(wide.$2));
    expect(wide.$1, lessThanOrEqualTo(wide.$2), reason: '行内按钮不高于字段');
  });

  testWidgets('错误出现时下方按钮不跳动', (t) async {
    Widget form(String? error) => Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        KField(label: '主密码', controller: TextEditingController(), error: error),
        KButton(
          '解锁',
          key: const Key('primary'),
          kind: KButtonKind.primary,
          form: true,
          onPressed: () {},
        ),
      ],
    );
    await t.pumpWidget(_host(form(null)));
    final before = t.getRect(find.byKey(const Key('primary')));
    await t.pumpWidget(_host(form('主密码不正确，请重试。')));
    expect(t.getRect(find.byKey(const Key('primary'))), before);
  });

  testWidgets('忙碌时按钮尺寸不变且不响应点击', (t) async {
    var taps = 0;
    Widget b(bool busy) => KButton(
      '解锁',
      key: const Key('primary'),
      kind: KButtonKind.primary,
      form: true,
      busy: busy,
      onPressed: () => taps++,
    );
    await t.pumpWidget(_host(b(false)));
    final idle = t.getSize(find.byKey(const Key('primary')));
    await t.pumpWidget(_host(b(true)));
    expect(t.getSize(find.byKey(const Key('primary'))), idle);
    await t.tap(find.byKey(const Key('primary')), warnIfMissed: false);
    expect(taps, 0);
  });

  testWidgets('悬停与按下有可见反馈，禁用时没有', (t) async {
    Color fill(Key k) {
      final box = t.widget<DecoratedBox>(
        find.descendant(
          of: find.byKey(k),
          matching: find.byKey(const Key('k-action-surface')),
        ),
      );
      return (box.decoration as BoxDecoration).color ?? const Color(0x00000000);
    }

    await t.pumpWidget(
      _host(
        Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            KButton('取消', key: const Key('a'), onPressed: () {}),
            const KButton('停用', key: Key('d')),
          ],
        ),
      ),
    );
    final rest = fill(const Key('a'));
    final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    await mouse.moveTo(t.getCenter(find.byKey(const Key('a'))));
    await t.pump();
    final hover = fill(const Key('a'));
    expect(hover, isNot(rest));
    await mouse.down(t.getCenter(find.byKey(const Key('a'))));
    await t.pump();
    expect(fill(const Key('a')), isNot(hover));
    await mouse.up();
    final disabledRest = fill(const Key('d'));
    await mouse.moveTo(t.getCenter(find.byKey(const Key('d'))));
    await t.pump();
    expect(fill(const Key('d')), disabledRest);
    await mouse.removePointer();
  });

  testWidgets('键盘聚焦显示焦点描边，鼠标按下、修饰键和快捷键不显示', (t) async {
    bool ring() =>
        t.widgetList(find.byKey(const Key('k-focus-ring'))).isNotEmpty;
    await t.pumpWidget(
      _host(KButton('取消', key: const Key('a'), onPressed: () {})),
    );
    await t.tap(find.byKey(const Key('a')));
    await t.pump();
    expect(ring(), isFalse, reason: '鼠标点击不显示焦点');
    await t.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
    await t.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await t.sendKeyEvent(LogicalKeyboardKey.digit4);
    await t.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await t.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
    await t.pump();
    expect(ring(), isFalse, reason: '系统快捷键和修饰键不显示焦点');
    await t.sendKeyEvent(LogicalKeyboardKey.tab);
    await t.pump();
    expect(ring(), isTrue, reason: '键盘聚焦显示焦点');
  });

  testWidgets('图标按钮 250ms 内只执行一次，提示文字可被读屏', (t) async {
    var n = 0;
    await t.pumpWidget(
      _host(
        KIconAction(
          icon: Icons.copy,
          label: '复制',
          preventRepeat: true,
          onPressed: () => n++,
        ),
      ),
    );
    await t.tap(find.byType(KIconAction));
    await t.tap(find.byType(KIconAction));
    expect(n, 1);
    await t.pump(const Duration(milliseconds: 300));
    await t.tap(find.byType(KIconAction));
    expect(n, 2);
    expect(find.bySemanticsLabel('复制'), findsOneWidget);
    await t.pump(const Duration(milliseconds: 300));
  });

  testWidgets('输入框：聚焦加粗描边时文字位置不跳；放大文字时输入框变高', (t) async {
    final text = TextEditingController();
    addTearDown(text.dispose);
    Future<(Rect, Rect)> measure(double scale) async {
      await t.pumpWidget(
        MaterialApp(
          theme: keeluneTheme(brightness: Brightness.light),
          home: MediaQuery(
            data: MediaQueryData(textScaler: TextScaler.linear(scale)),
            child: Scaffold(
              body: KFocusVisibility(
                child: Center(
                  child: SizedBox(
                    width: 300,
                    child: KInputSurface(controller: text, hint: '主密码'),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      return (
        t.getRect(find.byKey(const Key('k-input-surface'))),
        t.getRect(find.byType(EditableText)),
      );
    }

    final (box, before) = await measure(1);
    await t.tap(find.byType(EditableText));
    await t.pump();
    final after = t.getRect(find.byType(EditableText));
    expect(after.left, moreOrLessEquals(before.left, epsilon: .5));
    final (big, _) = await measure(2);
    expect(big.height, greaterThan(box.height));
  });

  testWidgets('提示：反色底、tooltip 圆角，读屏不重复读', (t) async {
    await t.pumpWidget(
      MaterialApp(
        theme: keeluneTheme(brightness: Brightness.light),
        home: const Scaffold(
          body: Center(
            child: KTooltip(
              message: '信息',
              excludeFromSemantics: true,
              child: SizedBox.square(dimension: 40),
            ),
          ),
        ),
      ),
    );
    final tip = t.widget<Tooltip>(find.byType(Tooltip));
    final ctx = t.element(find.byType(Tooltip));
    final deco = tip.decoration! as BoxDecoration;
    expect(deco.color, KeeluneTokens.of(ctx).colors.inverse);
    expect(deco.borderRadius, BorderRadius.circular(KRadius.tooltip));
    expect(tip.excludeFromSemantics, isTrue);
    expect(tip.waitDuration, KDurations.tooltip);
  });
}
