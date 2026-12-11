// 共享组件的布局关系测试（docs/testing.md「设计规范检查」）。
// 只断言控件之间的关系：等高、命中区下限、文字放大不溢出、焦点只随键盘显示。
// 不断言具体数值，调整 design/tokens.json 不需要改这里。

import 'dart:ui' show CheckedState, SemanticsAction, Tristate;

import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keelune/theme/theme.dart';
import 'package:keelune/ui/glyphs.dart';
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
      layout: KButtonLayout.form,
      onPressed: () {},
    ),
    KButton('取消', key: const Key('inline'), onPressed: () {}),
  ],
);

void main() {
  testWidgets('普通按钮的文字使用中等字重', (t) async {
    await t.pumpWidget(
      _host(
        Wrap(
          children: [
            for (final kind in KButtonKind.values)
              KButton(kind.name, kind: kind, onPressed: () {}),
          ],
        ),
      ),
    );
    for (final kind in KButtonKind.values) {
      expect(
        t.widget<Text>(find.text(kind.name)).style?.fontWeight,
        FontWeight.w500,
        reason: kind.name,
      );
    }
  });

  testWidgets('键盘弹出后仍可滚动弹窗正文并操作底栏', (t) async {
    var confirmed = false;
    await t.pumpWidget(
      MaterialApp(
        theme: keeluneTheme(brightness: Brightness.light),
        home: MediaQuery(
          data: const MediaQueryData(viewInsets: EdgeInsets.only(bottom: 180)),
          child: Scaffold(
            resizeToAvoidBottomInset: false,
            body: KDialogShell(
              compact: true,
              maxWidth: 520,
              maxHeight: 520,
              showClose: false,
              title: '选择分组',
              onClose: () {},
              footer: KButton('确定', onPressed: () => confirmed = true),
              child: Column(
                children: List.generate(
                  30,
                  (i) => SizedBox(height: 42, child: Text('分组 $i')),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    final footer = find.text('确定');
    final position = t.getCenter(footer);
    expect(position.dy, lessThan(600 - 180));
    await t.drag(find.byType(SingleChildScrollView), const Offset(0, -180));
    await t.pumpAndSettle();
    expect(t.getCenter(footer), position);
    await t.tap(footer);
    expect(confirmed, isTrue);
  });

  testWidgets('切换工作区高对比模式时保留输入和焦点', (t) async {
    final node = FocusNode();
    final controller = TextEditingController();
    addTearDown(node.dispose);
    addTearDown(controller.dispose);
    Widget host(bool highContrast) => MaterialApp(
      theme: keeluneTheme(
        brightness: Brightness.dark,
        highContrast: highContrast,
      ),
      themeAnimationDuration: Duration.zero,
      home: Scaffold(
        body: KAmbientCanvas.workspace(
          child: Builder(
            builder: (context) => KGlassSurface.workspaceSidebar(
              KUi.of(context),
              child: TextField(focusNode: node, controller: controller),
            ),
          ),
        ),
      ),
    );
    await t.pumpWidget(host(false));
    await t.enterText(find.byType(TextField), '测试分组');
    await t.pumpWidget(host(true));
    await t.pumpAndSettle();
    expect(node.hasFocus, isTrue);
    expect(controller.text, '测试分组');
    expect(KUi.of(t.element(find.byType(TextField))).liquid, isFalse);
    await t.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('开关支持整行、键盘及读屏切换；禁用时不提供切换操作', (t) async {
    bool on = false;
    Widget toggle({bool enabled = true}) => _host(
      StatefulBuilder(
        builder: (_, set) => KSwitchRow(
          title: '选项',
          subtitle: '说明',
          value: on,
          onChanged: enabled ? (value) => set(() => on = value) : null,
        ),
      ),
    );
    final semantics = find.semantics.byLabel('选项');
    await t.pumpWidget(toggle());
    expect(semantics, findsOne);
    expect(semantics.evaluate().single.hint, '说明');
    await t.tap(find.text('说明'));
    await t.pumpAndSettle();
    expect(on, isTrue);
    // 标签外的轨道端也属于这一个控件。
    final row = t.getRect(find.byType(KSwitchRow));
    await t.tapAt(Offset(row.right - KSpace.md, row.center.dy));
    await t.pumpAndSettle();
    expect(on, isFalse);
    await t.sendKeyEvent(LogicalKeyboardKey.tab);
    await t.pump();
    expect(
      semantics.evaluate().single.flagsCollection.isFocused,
      Tristate.isTrue,
    );
    await t.sendKeyEvent(LogicalKeyboardKey.space);
    await t.pumpAndSettle();
    expect(
      semantics.evaluate().single.flagsCollection.isToggled,
      Tristate.isTrue,
    );
    t.semantics.tap(semantics);
    await t.pumpAndSettle();
    expect(on, isFalse);
    await t.pumpWidget(toggle(enabled: false));
    await t.pumpAndSettle();
    expect(
      semantics.evaluate().single.flagsCollection.isEnabled,
      Tristate.isFalse,
    );
    expect(
      semantics.evaluate().single.getSemanticsData().hasAction(
        SemanticsAction.tap,
      ),
      isFalse,
    );
    await t.tap(find.text('选项'));
    await t.sendKeyEvent(LogicalKeyboardKey.space);
    expect(on, isFalse);
  });

  testWidgets('开关在减少动效时立即移动旋钮', (t) async {
    var on = false;
    await t.pumpWidget(
      _host(
        Builder(
          builder: (context) => MediaQuery(
            data: MediaQuery.of(context).copyWith(disableAnimations: true),
            child: StatefulBuilder(
              builder: (_, set) => KSwitchRow(
                title: '选项',
                value: on,
                onChanged: (value) => set(() => on = value),
              ),
            ),
          ),
        ),
      ),
    );
    final track = find.descendant(
      of: find.byType(KSwitchRow),
      matching: find.byType(AnimatedAlign),
    );
    final thumb = find.descendant(
      of: track,
      matching: find.byType(DecoratedBox),
    );
    expect(t.getTopLeft(thumb), t.getTopLeft(track));
    await t.tap(find.text('选项'));
    await t.pump();
    expect(t.getTopRight(thumb), t.getTopRight(track));
  });

  testWidgets('单选标记按状态绘制圆点，键盘选中后读屏报告状态', (t) async {
    var selected = false;
    await t.pumpWidget(
      _host(
        StatefulBuilder(
          builder: (_, set) => KChoice(
            label: '浅色',
            selected: selected,
            onPressed: () => set(() => selected = true),
          ),
        ),
      ),
    );
    final circles = find.descendant(
      of: find.byType(KChoice),
      matching: find.byWidgetPredicate(
        (w) =>
            w is DecoratedBox &&
            w.decoration is BoxDecoration &&
            (w.decoration as BoxDecoration).shape == BoxShape.circle,
      ),
    );
    final semantics = find.semantics.byLabel('浅色');
    expect(circles, findsOneWidget);
    final ring = t.getRect(circles);
    expect(ring.size, const Size.square(KControlShared.radioMark));
    expect(
      semantics.evaluate().single.flagsCollection.isChecked,
      CheckedState.isFalse,
    );
    await t.sendKeyEvent(LogicalKeyboardKey.tab);
    await t.pump();
    await t.sendKeyEvent(LogicalKeyboardKey.space);
    await t.pump();
    final flags = semantics.evaluate().single.flagsCollection;
    expect(flags.isInMutuallyExclusiveGroup, isTrue);
    expect(flags.isChecked, CheckedState.isTrue);
    expect(circles, findsNWidgets(2));
    expect(t.getRect(circles.first), ring);
    expect(t.getRect(circles.last), ring.deflate(KSpace.xs));
  });

  testWidgets('预览卡仅在选中时显示勾，键盘与读屏可以切换', (t) async {
    var selected = 0;
    await t.pumpWidget(
      _host(
        StatefulBuilder(
          builder: (_, set) => Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final (index, label) in ['甲', '乙'].indexed)
                KChoice(
                  label: label,
                  selected: index == selected,
                  onPressed: () => set(() => selected = index),
                  preview: Semantics(
                    label: '预览图',
                    child: const SizedBox(height: KSpace.xxl),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
    final first = find.semantics.byLabel('甲');
    final second = find.semantics.byLabel('乙');
    expect(find.semantics.byLabel('预览图'), findsNothing);
    expect(
      first.evaluate().single.flagsCollection.isChecked,
      CheckedState.isTrue,
    );
    final secondFlags = second.evaluate().single.flagsCollection;
    expect(secondFlags.isInMutuallyExclusiveGroup, isTrue);
    expect(secondFlags.isChecked, CheckedState.isFalse);

    await t.sendKeyEvent(LogicalKeyboardKey.tab);
    await t.sendKeyEvent(LogicalKeyboardKey.tab);
    await t.pump();
    expect(second.evaluate().single.flagsCollection.isFocused, Tristate.isTrue);
    await t.sendKeyEvent(LogicalKeyboardKey.space);
    await t.pump();
    expect(selected, 1);
    expect(
      first.evaluate().single.flagsCollection.isChecked,
      CheckedState.isFalse,
    );
    expect(
      second.evaluate().single.flagsCollection.isChecked,
      CheckedState.isTrue,
    );
    final mark = find.byWidgetPredicate(
      (w) => w is GlyphIcon && w.glyph == Glyph.check,
    );
    expect(mark, findsOneWidget);
    final label = t.getRect(find.text('乙'));
    final check = t.getRect(mark);
    expect(check.bottom, lessThan(label.top));
    expect(check.center.dx, greaterThan(label.center.dx));

    t.semantics.tap(first);
    await t.pump();
    expect(selected, 0);
  });

  testWidgets('设置分段用各项键定位读屏节点，键盘保留等宽热区', (t) async {
    const light = Key('light-option');
    const dark = Key('dark-option');
    var selected = 0;
    await t.pumpWidget(
      _host(
        StatefulBuilder(
          builder: (_, set) => KSegmentedChoice<int>(
            options: const {0: '浅色', 1: '深色'},
            optionKeys: const {0: light, 1: dark},
            settingsStyle: true,
            selected: selected,
            onSelected: (value) => set(() => selected = value),
          ),
        ),
        platform: TargetPlatform.iOS,
        scale: 1.3,
      ),
    );
    final lightOption = find.byKey(light);
    final darkOption = find.byKey(dark);
    final readDark = find.semantics.byLabel('深色');
    expect(t.getSemantics(darkOption), readDark.evaluate().single);
    expect(t.getSize(lightOption), t.getSize(darkOption));
    final ui = KUi.of(t.element(darkOption));
    expect(
      t.getSize(darkOption).height,
      greaterThanOrEqualTo(ui.metrics.target),
    );
    final flags = t.getSemantics(darkOption).flagsCollection;
    expect(flags.isInMutuallyExclusiveGroup, isTrue);
    expect(flags.isChecked, CheckedState.isFalse);

    await t.sendKeyEvent(LogicalKeyboardKey.tab);
    await t.sendKeyEvent(LogicalKeyboardKey.tab);
    await t.pump();
    expect(
      t.getSemantics(darkOption).flagsCollection.isFocused,
      Tristate.isTrue,
    );
    await t.sendKeyEvent(LogicalKeyboardKey.space);
    await t.pump();
    expect(selected, 1);
    expect(
      t.getSemantics(darkOption).flagsCollection.isChecked,
      CheckedState.isTrue,
    );
    expect(
      t.getSemantics(lightOption).flagsCollection.isChecked,
      CheckedState.isFalse,
    );

    t.semantics.tap(find.semantics.byLabel('浅色'));
    await t.pump();
    expect(selected, 0);
  });

  testWidgets('导航、菜单和提示使用指定图形，箭头反映方向', (t) async {
    Finder glyph(Glyph g) =>
        find.byWidgetPredicate((w) => w is GlyphIcon && w.glyph == g);
    for (final open in [false, true]) {
      await t.pumpWidget(
        _host(
          Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              KNavigationItem(
                label: '外观',
                glyph: IdentityGlyph.palette,
                iconFill: Colors.white,
                iconInk: Colors.black,
                drillIn: true,
                onPressed: () {},
              ),
              KSelectionTrigger(label: '时长', open: open, onPressed: () {}),
              KMenuRow(label: '5 分钟', selected: open, onPressed: () {}),
              const KStatusToast(message: '已保存'),
            ],
          ),
        ),
      );
      expect(
        t.widget<IdentityGlyphIcon>(find.byType(IdentityGlyphIcon)).glyph,
        IdentityGlyph.palette,
      );
      int turns(Type type) => t
          .widget<RotatedBox>(
            find.descendant(
              of: find.byType(type),
              matching: find.byWidgetPredicate(
                (w) =>
                    w is RotatedBox &&
                    w.child is GlyphIcon &&
                    (w.child as GlyphIcon).glyph == Glyph.chevron,
              ),
            ),
          )
          .quarterTurns;
      expect(turns(KNavigationItem), 3);
      expect(turns(KSelectionTrigger), open ? 2 : 0);
      expect(glyph(Glyph.check), open ? findsOneWidget : findsNothing);
      expect(glyph(Glyph.info), findsOneWidget);
    }
  });

  testWidgets('复选项点标签可切换，读屏报告勾选状态', (t) async {
    for (final tile in [false, true]) {
      var checked = false;
      await t.pumpWidget(
        _host(
          StatefulBuilder(
            builder: (_, set) {
              void change(bool value) => set(() => checked = value);
              return tile
                  ? KToggleChoice(
                      label: '选项',
                      value: checked,
                      onChanged: change,
                    )
                  : KCheckChoice(
                      label: '选项',
                      value: checked,
                      onChanged: change,
                    );
            },
          ),
        ),
      );
      final semantics = find.semantics.byLabel('选项');
      expect(
        semantics.evaluate().single.flagsCollection.isChecked,
        CheckedState.isFalse,
      );
      await t.tap(find.text('选项'));
      await t.pump();
      expect(
        semantics.evaluate().single.flagsCollection.isChecked,
        CheckedState.isTrue,
      );
      t.semantics.tap(semantics);
      await t.pump();
      expect(checked, isFalse);
    }
  });

  testWidgets('滑块报告整数读数，键盘与读屏按一步调整，拖动停在范围内', (t) async {
    var value = 3, starts = 0;
    final commits = <int>[];
    await t.pumpWidget(
      _host(
        StatefulBuilder(
          builder: (_, set) => KSlider(
            label: '长度',
            valueText: (n) => '$n 位',
            value: value,
            min: 2,
            max: 5,
            onChanged: (n) => set(() => value = n),
            onDragStart: () => starts++,
            onDragEnd: commits.add,
          ),
        ),
      ),
    );
    final semantics = find.semantics.byLabel('长度');
    expect(semantics.evaluate().single.value, '3 位');
    await t.sendKeyEvent(LogicalKeyboardKey.tab);
    await t.pump();
    await t.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await t.pumpAndSettle();
    expect(value, 4);
    t.semantics.increase(semantics);
    await t.pumpAndSettle();
    expect(semantics.evaluate().single.value, '5 位');
    await t.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await t.pump();
    expect(value, 5);
    final rect = t.getRect(find.byType(KSlider));
    final startCount = starts;
    await t.dragFrom(
      rect.centerRight - Offset(KControlShared.sliderThumb / 2, 0),
      Offset(-rect.width, 0),
    );
    await t.pumpAndSettle();
    expect(starts, startCount + 1);
    expect(commits.last, 2);
    expect(semantics.evaluate().single.value, '2 位');
  });

  testWidgets('密码强度在空输入时隐藏，五档分值各提供一个读屏状态', (t) async {
    final meter = find.byType(KStrengthMeter);
    final nodes = find.semantics.byLabel('密码强度');
    await t.pumpWidget(_host(const KStrengthMeter(empty: true, score: 0)));
    expect(t.getSize(meter).height, isZero);
    expect(nodes, findsNothing);
    for (final (score, level) in ['很弱', '较弱', '一般', '较强', '强'].indexed) {
      await t.pumpWidget(_host(KStrengthMeter(empty: false, score: score)));
      expect(find.text(level), findsOneWidget);
      expect(nodes, findsOne);
      expect(nodes.evaluate().single.value, level);
      expect(nodes.evaluate().single.flagsCollection.isLiveRegion, isTrue);
      final colors = KUi.of(t.element(meter)).colors;
      final expectedActive = switch (score) {
        0 || 1 => colors.error,
        2 => colors.orange,
        3 => colors.blue,
        _ => colors.teal,
      };
      final decorations = t
          .widgetList<DecoratedBox>(
            find.descendant(of: meter, matching: find.byType(DecoratedBox)),
          )
          .map((s) => s.decoration as ShapeDecoration)
          .toList();
      final active = score + 1;
      for (var i = 0; i < active; i++) {
        expect(decorations[i].color, expectedActive);
      }
      for (var i = active; i < 5; i++) {
        final border = decorations[i].shape as RoundedRectangleBorder;
        expect(border.side.style, BorderStyle.solid);
      }
    }
  });

  testWidgets('时长菜单内左右键保留焦点，Tab 关闭并继续遍历', (t) async {
    final before = FocusNode();
    final after = FocusNode();
    addTearDown(before.dispose);
    addTearDown(after.dispose);
    await t.pumpWidget(
      _host(
        Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            KIconAction(
              label: '前一项',
              glyph: Glyph.info,
              focusNode: before,
              onPressed: () {},
            ),
            KSelectRow(
              title: '时长',
              value: 5,
              options: const {1: '一分钟', 5: '五分钟'},
              onChanged: (_) => fail('Tab 不得提交选项'),
            ),
            KIconAction(
              label: '后一项',
              glyph: Glyph.info,
              focusNode: after,
              onPressed: () {},
            ),
          ],
        ),
      ),
    );
    for (final reverse in [false, true]) {
      await t.tap(find.byType(KSelectionTrigger));
      await t.pumpAndSettle();
      final rows = find.byType(KMenuRow);
      final current = t.widget<KMenuRow>(rows.last).focusNode!;
      for (final key in [
        LogicalKeyboardKey.arrowLeft,
        LogicalKeyboardKey.arrowRight,
      ]) {
        await t.sendKeyEvent(key);
        await t.pumpAndSettle();
        expect(current.hasPrimaryFocus, isTrue);
      }
      if (reverse) await t.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await t.sendKeyEvent(LogicalKeyboardKey.tab);
      if (reverse) await t.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await t.pumpAndSettle();
      expect(rows, findsNothing);
      expect((reverse ? before : after).hasPrimaryFocus, isTrue);
    }
  });

  testWidgets('下拉菜单先处理 Escape，关闭后可从原触发器再次打开', (t) async {
    var pageEscape = 0;
    await t.pumpWidget(
      _host(
        CallbackShortcuts(
          bindings: {
            const SingleActivator(LogicalKeyboardKey.escape): () =>
                pageEscape++,
          },
          child: KSelectRow(
            title: '清除时长',
            value: 1,
            options: const {1: '一分钟', 5: '五分钟'},
            onChanged: (_) {},
          ),
        ),
      ),
    );
    await t.tap(find.text('一分钟'));
    await t.pumpAndSettle();
    expect(find.text('五分钟').hitTestable(), findsOneWidget);

    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pumpAndSettle();
    expect(pageEscape, 0);
    expect(find.text('五分钟'), findsNothing);
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    await t.pumpAndSettle();
    expect(find.text('五分钟').hitTestable(), findsOneWidget);

    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pumpAndSettle();
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    expect(pageEscape, 1);
  });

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

  testWidgets('多行输入随内容增高，保持同一阅读轴', (t) async {
    final controller = TextEditingController();
    addTearDown(controller.dispose);
    await t.pumpWidget(
      _host(
        KInputSurface(controller: controller, grow: true),
        platform: TargetPlatform.iOS,
        scale: 1.3,
      ),
    );
    final surface = find.byKey(const Key('k-input-surface'));
    final input = find.byType(EditableText);
    await t.enterText(input, '合成备注');
    await t.pumpAndSettle();
    final singleLine = t.getRect(surface);
    final origin = t.getTopLeft(input);

    await t.enterText(input, '合成备注\n第二行\n第三行\n第四行');
    await t.pumpAndSettle();
    final multipleLines = t.getRect(surface);
    expect(multipleLines.height, greaterThan(singleLine.height));
    expect(multipleLines.width, singleLine.width);
    expect(t.getTopLeft(input).dx, origin.dx);
    expect(
      t.getTopLeft(input).dy - multipleLines.top,
      origin.dy - singleLine.top,
    );
    expect(t.takeException(), isNull);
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
          layout: KButtonLayout.form,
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
      layout: KButtonLayout.form,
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
          glyph: Glyph.copy,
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

  testWidgets('提示沿用主题浅色表面，读屏不重复读', (t) async {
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
    final theme = TooltipTheme.of(ctx);
    final deco = (tip.decoration ?? theme.decoration)! as BoxDecoration;
    final colors = KeeluneTokens.of(ctx).colors;
    expect(deco.color, colors.surface);
    expect(deco.border, Border.all(color: colors.outline));
    expect((tip.textStyle ?? theme.textStyle)?.color, colors.onSurface);
    expect(
      tip.padding ?? theme.padding,
      const EdgeInsets.symmetric(
        vertical: KControlShared.tooltipPadV,
        horizontal: KControlShared.tooltipPadH,
      ),
    );
    expect(deco.borderRadius, BorderRadius.circular(KRadius.tooltip));
    expect(tip.excludeFromSemantics, isTrue);
    expect(tip.waitDuration ?? theme.waitDuration, KDurations.tooltip);
  });

  testWidgets('手机窄屏下长标签 KSelectRow 将触发器对齐右侧且无溢出', (t) async {
    await t.pumpWidget(
      _host(
        KSelectRow<int>(
          title: '清除从本应用复制的敏感内容',
          value: 30,
          options: const {15: '15 秒后', 30: '30 秒后', 60: '60 秒后'},
          onChanged: (_) {},
        ),
        platform: TargetPlatform.android,
      ),
    );
    await t.pumpAndSettle();

    final titleRect = t.getRect(find.text('清除从本应用复制的敏感内容'));
    final triggerRect = t.getRect(find.byType(KSelectionTrigger));
    expect(triggerRect.right, greaterThanOrEqualTo(titleRect.right));
    expect(triggerRect.left, greaterThanOrEqualTo(titleRect.right));
    expect(t.takeException(), isNull);
  });

  testWidgets('深色模式下 KFileButton 使用高对比度 onPrimaryContainer 前景色', (t) async {
    await t.pumpWidget(
      MaterialApp(
        theme: keeluneTheme(brightness: Brightness.dark)
            .copyWith(platform: TargetPlatform.android),
        home: Scaffold(
          body: KFileButton(
            label: 'fixture.keyx',
            actionLabel: '选择密钥文件',
            identityGlyph: IdentityGlyph.key,
            onPressed: () {},
          ),
        ),
      ),
    );
    await t.pumpAndSettle();

    final context = t.element(find.byType(KFileButton));
    final expectedInk = KUi.of(context).colors.onPrimaryContainer;
    final icon = t.widget<IdentityGlyphIcon>(find.byType(IdentityGlyphIcon));
    final text = t.widget<KFileNameText>(find.byType(KFileNameText));
    expect(icon.color, expectedInk);
    expect(text.style.color, expectedInk);
  });

  testWidgets('紧凑宽度下 KAccessStage 内容够放时不产生多余滚动，舞台与表单页各自对齐边距', (t) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(390, 844);
    t.view.padding = const FakeViewPadding(top: 44, bottom: 34);
    t.view.viewPadding = const FakeViewPadding(top: 44, bottom: 34);
    addTearDown(t.view.reset);

    Future<void> mount({
      required bool withTopBar,
      required KSurfaceMaterial surfaceMaterial,
    }) async {
      await t.pumpWidget(
        MaterialApp(
          theme: keeluneTheme(
            brightness: Brightness.light,
            surfaceMaterial: surfaceMaterial,
          ).copyWith(platform: TargetPlatform.android),
          home: Scaffold(
            body: KAccessStage(
              centerVertically: !withTopBar,
              topBar: withTopBar
                  ? const KPageHeader(
                      key: Key('stage-header'),
                      compact: true,
                      title: '新建密码库',
                    )
                  : null,
              child: SizedBox(
                key: const Key('stage-body'),
                width: double.infinity,
                height: withTopBar ? 480 : 300,
              ),
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
    }

    for (final material in KSurfaceMaterial.values) {
      await mount(withTopBar: false, surfaceMaterial: material);
      final scroll = t.state<ScrollableState>(find.byType(Scrollable));
      expect(scroll.position.maxScrollExtent, 0);
      final ui = KUi.of(t.element(find.byKey(const Key('stage-body'))));
      final body = t.getRect(find.byKey(const Key('stage-body')));
      expect(body.left, greaterThanOrEqualTo(ui.metrics.stageInset));
      expect(390 - body.right, greaterThanOrEqualTo(ui.metrics.stageInset));

      await mount(withTopBar: true, surfaceMaterial: material);
      final formScroll = t.state<ScrollableState>(find.byType(Scrollable));
      expect(formScroll.position.maxScrollExtent, 0);
      final header = t.getRect(find.byKey(const Key('stage-header')));
      final formBody = t.getRect(find.byKey(const Key('stage-body')));
      expect(header.left, formBody.left);
      expect(header.right, formBody.right);
    }
  });

  testWidgets(
    'SettingsActionRow adapts between wide horizontal and compact stacked layouts',
    (t) async {
      Future<void> mountRow({
        required Size size,
        bool? compact,
        String? subtitle,
        List<Widget> actions = const [],
        Color? titleColor,
        double scale = 1.0,
      }) async {
        t.view
          ..devicePixelRatio = 1
          ..physicalSize = size;
        addTearDown(t.view.reset);
        await t.pumpWidget(
          MaterialApp(
            theme: keeluneTheme(brightness: Brightness.light),
            home: MediaQuery(
              data: MediaQueryData(
                size: size,
                textScaler: TextScaler.linear(scale),
              ),
              child: Scaffold(
                body: KFocusVisibility(
                  child: SettingsRows(
                    children: [
                      SettingsActionRow(
                        key: const Key('action-row'),
                        title: '诊断日志状态',
                        subtitle: subtitle,
                        compact: compact,
                        titleColor: titleColor,
                        actions: actions,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
        await t.pumpAndSettle();
      }

      // Wide: actions sit to the right of title/subtitle on the same band.
      await mountRow(
        size: const Size(800, 600),
        subtitle: '仅存于本机',
        actions: [
          KButton('导出…', key: const Key('act-1'), onPressed: () {}),
          KButton('清除', key: const Key('act-2'), onPressed: () {}),
        ],
      );
      expect(
        t.getTopRight(find.text('诊断日志状态')).dx,
        lessThan(t.getTopLeft(find.byKey(const Key('act-1'))).dx),
      );
      expect(
        t.getTopLeft(find.text('仅存于本机')).dy,
        greaterThan(t.getTopLeft(find.text('诊断日志状态')).dy),
      );

      // Compact (default from width < KBreakpoint.medium): actions stack below label.
      await mountRow(
        size: const Size(390, 844),
        subtitle: '支持系统自动填充与凭据管理器',
        scale: 1.3,
        actions: [KButton('系统设置…', key: const Key('act-1'), onPressed: () {})],
      );
      expect(
        t.getTopLeft(find.byKey(const Key('act-1'))).dy,
        greaterThanOrEqualTo(t.getBottomLeft(find.text('支持系统自动填充与凭据管理器')).dy),
      );
      expect(t.takeException(), isNull);

      // Label only + custom titleColor without actions.
      await mountRow(
        size: const Size(800, 600),
        titleColor: KColors.light.error,
      );
      expect(
        t.widget<Text>(find.text('诊断日志状态')).style?.color,
        KColors.light.error,
      );
    },
  );

  for (final platform in [TargetPlatform.macOS, TargetPlatform.iOS]) {
    testWidgets(
      '${platform.name}: KMenuRow reserveLeading aligns label with iconed row',
      (t) async {
        await t.pumpWidget(
          _host(
            Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                KMenuRow(
                  label: '新建子分组',
                  leading: const GlyphIcon(Glyph.folderAdd),
                  onPressed: () {},
                ),
                KMenuRow(label: '重命名', reserveLeading: true, onPressed: () {}),
                KMenuRow(label: '无留白', onPressed: () {}),
              ],
            ),
            platform: platform,
          ),
        );
        final iconedText = t.getTopLeft(find.text('新建子分组'));
        final reservedText = t.getTopLeft(find.text('重命名'));
        final plainText = t.getTopLeft(find.text('无留白'));
        expect(reservedText.dx, iconedText.dx);
        expect(plainText.dx, lessThan(reservedText.dx));
      },
    );
  }

  for (final material in KSurfaceMaterial.values) {
    testWidgets(
      '${material.name}: KButton danger capsule uses errorContainer while non-capsule danger stays transparent',
      (t) async {
        await t.pumpWidget(
          MaterialApp(
            theme: keeluneTheme(
              brightness: Brightness.light,
              surfaceMaterial: material,
            ).copyWith(platform: TargetPlatform.macOS),
            home: Scaffold(
              body: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  KButton(
                    '清空回收站',
                    key: const Key('danger-capsule'),
                    kind: KButtonKind.danger,
                    layout: KButtonLayout.compact,
                    capsule: true,
                    onPressed: () {},
                  ),
                  KButton(
                    '移除',
                    key: const Key('danger-plain'),
                    kind: KButtonKind.danger,
                    layout: KButtonLayout.form,
                    onPressed: () {},
                  ),
                ],
              ),
            ),
          ),
        );
        final c = KUi.of(t.element(find.byKey(const Key('danger-capsule'))))
            .colors;
        BoxDecoration surfaceOf(String key) =>
            t
                    .widget<DecoratedBox>(
                      find.descendant(
                        of: find.byKey(Key(key)),
                        matching: find.byKey(const Key('k-action-surface')),
                      ),
                    )
                    .decoration
                as BoxDecoration;

        final capsuleDeco = surfaceOf('danger-capsule');
        expect(capsuleDeco.color, c.errorContainer);
        expect(capsuleDeco.borderRadius, BorderRadius.circular(KRadius.pill));
        expect(capsuleDeco.border, isNotNull);
        expect(
          t.widget<Text>(find.text('清空回收站')).style?.color,
          c.onErrorContainer,
        );

        final plainDeco = surfaceOf('danger-plain');
        expect(plainDeco.color?.a, 0);
        expect(plainDeco.border, isNull);
        expect(t.widget<Text>(find.text('移除')).style?.color, c.error);
      },
    );
  }
}
