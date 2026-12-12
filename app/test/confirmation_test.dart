import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:flutter_test/flutter_test.dart';
import 'package:keelune/host/close_flow.dart';
import 'package:keelune/src/rust/api/close.dart';
import 'package:keelune/theme/theme.dart';
import 'package:keelune/ui/ui.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('关闭确认将初始键盘焦点放在继续编辑，Escape 保留修改', (t) async {
    CloseDecisionView? decision;
    await t.pumpWidget(_harness((value) => decision = value));
    await t.tap(find.text('关闭窗口'));
    await t.pumpAndSettle();
    final cancellation = find.descendant(
      of: find.widgetWithText(KButton, '继续编辑'),
      matching: find.byType(FocusableActionDetector),
    );
    expect(
      t.widget<FocusableActionDetector>(cancellation).focusNode?.hasFocus,
      isTrue,
    );
    final backdrop = find.byType(KModalScrim);
    expect(t.widget<KModalScrim>(backdrop).dismissible, isFalse);
    expect(
      find.descendant(of: backdrop, matching: find.byType(BackdropFilter)),
      findsOneWidget,
    );
    await t.tapAt(const Offset(4, 4));
    await t.pumpAndSettle();
    expect(decision, isNull);
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pumpAndSettle();
    expect(decision, CloseDecisionView.continueEditing);
    expect(find.byType(Dialog), findsNothing);
  });

  testWidgets('遮罩模糊不进入弹窗淡入层', (t) async {
    await t.pumpWidget(_harness((_) {}));
    await t.tap(find.text('关闭窗口'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 50));
    final scrim = find.byType(KModalScrim);
    expect(scrim, findsOneWidget);
    expect(t.widget<KModalScrim>(scrim).progress, inExclusiveRange(0, 1));
    expect(
      find.ancestor(of: scrim, matching: find.byType(FadeTransition)),
      findsNothing,
    );
    expect(
      t
          .widget<BackdropFilter>(
            find.descendant(of: scrim, matching: find.byType(BackdropFilter)),
          )
          .enabled,
      isTrue,
    );
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pumpAndSettle();
  });

  testWidgets('普通任务点击外部返回安全取消值', (t) async {
    bool? result;
    await t.pumpWidget(
      MaterialApp(
        theme: keeluneTheme(brightness: Brightness.light),
        home: Scaffold(
          body: Builder(
            builder: (context) => KButton(
              '打开任务',
              onPressed: () async {
                result = await Navigator.of(context).push(
                  confirmationRoute<bool>(
                    context,
                    cancelled: false,
                    barrierDismissible: true,
                    builder: (close) => KDialogShell(
                      title: '选择文件',
                      onClose: () => close(false),
                      child: const Text('合成内容'),
                    ),
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );
    await t.tap(find.text('打开任务'));
    await t.pumpAndSettle();
    await t.tapAt(const Offset(4, 4));
    await t.pumpAndSettle();
    expect(result, isFalse);
    expect(find.byType(KDialogShell), findsNothing);
  });

  testWidgets('路由确认框只扣除一次左右安全区', (t) async {
    const size = Size(390, 844);
    const padding = FakeViewPadding(left: 60, right: 32);
    t.view
      ..devicePixelRatio = 1
      ..physicalSize = size
      ..padding = padding
      ..viewPadding = padding;
    addTearDown(t.view.reset);
    CloseDecisionView? decision;
    await t.pumpWidget(_harness((value) => decision = value));
    await t.tap(find.text('关闭窗口'));
    await t.pumpAndSettle();
    final bounds = t.getRect(find.byType(KGlassSurface));
    expect(bounds.left, padding.left + KSpace.xl);
    expect(size.width - bounds.right, padding.right + KSpace.xl);
    expect(t.getRect(find.byType(KModalScrim)), Offset.zero & size);
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    await t.pumpAndSettle();
    expect(decision, CloseDecisionView.continueEditing);
  });

  testWidgets('明确放弃才批准关闭', (t) async {
    CloseDecisionView? decision;
    await t.pumpWidget(_harness((value) => decision = value));
    await t.tap(find.text('关闭窗口'));
    await t.pumpAndSettle();
    await t.tap(find.text('放弃并关闭'));
    await t.pumpAndSettle();
    expect(decision, CloseDecisionView.discard);
    expect(find.byType(Dialog), findsNothing);
  });

  testWidgets('可保存时保留三个独立决定，初始焦点仍在继续编辑', (t) async {
    t.view.physicalSize = const Size(390, 844);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    CloseDecisionView? decision;
    await t.pumpWidget(_harness((value) => decision = value, canSave: true));
    await t.tap(find.text('关闭窗口'));
    await t.pumpAndSettle();
    final cancellation = find.descendant(
      of: find.widgetWithText(KButton, '继续编辑'),
      matching: find.byType(FocusableActionDetector),
    );
    expect(
      t.widget<FocusableActionDetector>(cancellation).focusNode?.hasFocus,
      isTrue,
    );
    expect(find.widgetWithText(KButton, '放弃并关闭'), findsOneWidget);
    final discard = find.widgetWithText(KButton, '放弃并关闭');
    final save = find.widgetWithText(KButton, '保存并关闭');
    final keep = find.widgetWithText(KButton, '继续编辑');
    expect(t.getSize(save).width, t.getSize(discard).width);
    expect(t.getSize(save).width, t.getSize(keep).width);
    expect(t.getTopLeft(save).dy, lessThan(t.getTopLeft(discard).dy));
    expect(t.getTopLeft(discard).dy, lessThan(t.getTopLeft(keep).dy));
    await t.tap(find.widgetWithText(KButton, '保存并关闭'));
    await t.pumpAndSettle();
    expect(decision, CloseDecisionView.save);
  });

  for (final material in KSurfaceMaterial.values) {
    for (final highContrast in [false, true]) {
      testWidgets('${material.name} 增强对比=$highContrast：确认框和操作使用对应材质', (
        t,
      ) async {
        final theme = keeluneTheme(
          brightness: Brightness.light,
          surfaceMaterial: material,
          highContrast: highContrast,
        );
        await t.pumpWidget(_harness((_) {}, theme: theme, canSave: true));
        await t.tap(find.text('关闭窗口'));
        await t.pumpAndSettle();
        final glass = material == KSurfaceMaterial.liquid && !highContrast;
        final scrim = find.byType(KModalScrim);
        expect(
          find.descendant(
            of: scrim,
            matching: find.byWidgetPredicate(
              (w) => w is BackdropFilter && w.enabled,
            ),
          ),
          glass ? findsOneWidget : findsNothing,
        );
        final c = KeeluneTokens.of(t.element(find.byType(KConfirmation)))
            .colors;
        for (final label in ['继续编辑', '放弃并关闭', '保存并关闭']) {
          final finder = find.descendant(
            of: find.widgetWithText(KButton, label),
            matching: find.byKey(const Key('k-action-surface')),
          );
          final face =
              t.widget<DecoratedBox>(finder).decoration as BoxDecoration;
          expect(face.gradient != null, glass);
          if (label == '放弃并关闭') {
            expect(face.color, c.errorContainer);
            expect(
              t.widget<Text>(find.text(label)).style?.color,
              c.onErrorContainer,
            );
          }
        }
      });
    }
  }

  for (final compact in [false, true]) {
    testWidgets('确认框按窗口宽度选择间距和按钮布局（紧凑 $compact）', (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = Size(compact ? 390 : 850, 700);
      addTearDown(t.view.resetDevicePixelRatio);
      addTearDown(t.view.resetPhysicalSize);
      // 刻意搭配宽触屏与窄指针窗口，覆盖输入方式和宽度独立的情况。
      await t.pumpWidget(
        MaterialApp(
          theme: keeluneTheme(brightness: Brightness.light).copyWith(
            platform: compact ? TargetPlatform.macOS : TargetPlatform.iOS,
          ),
          home: Scaffold(
            body: KConfirmation(
              title: '保存修改？',
              subject: '演示条目',
              detail: '修改后可继续编辑。',
              action: '保存',
              onAction: () {},
              cancel: '取消',
              onCancel: () {},
              alternative: (label: '放弃', onPressed: () {}),
            ),
          ),
        ),
      );
      final surface = t.getRect(find.byType(KGlassSurface));
      final title = t.getRect(find.text('保存修改？'));
      final subject = t.getRect(find.text('演示条目'));
      final detail = t.getRect(find.text('修改后可继续编辑。'));
      final save = t.getRect(find.widgetWithText(KButton, '保存'));
      final cancel = t.getRect(find.widgetWithText(KButton, '取消'));
      final expectedWidth = compact ? 390 - 2 * KSpace.xl : KLayout.dialogMax;
      expect(surface.width, expectedWidth);
      expect(
        title.left - surface.left,
        compact ? KControlMetrics.touch.pageInset : KSpace.xl,
      );
      expect(subject.top - title.bottom, KSpace.md);
      expect(detail.top - subject.bottom, KSpace.xs);
      expect(save.top - detail.bottom, compact ? KSpace.lg : KSpace.xl);
      expect(cancel.top, compact ? greaterThan(save.bottom) : equals(save.top));
    });
  }

  testWidgets('桌面三个操作分居两侧，字号增大时自动换行', (t) async {
    const cancel = '继续编辑';
    const discard = '放弃并关闭窗口';
    const save = '保存并关闭窗口';
    final theme = keeluneTheme(brightness: Brightness.light)
        .copyWith(platform: TargetPlatform.macOS);
    Future<void> show(double scale) async {
      await t.pumpWidget(
        MaterialApp(
          theme: theme,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(scale)),
            child: child!,
          ),
          home: Scaffold(
            body: KConfirmation(
              title: '关闭窗口前保存修改？',
              subject: '演示条目',
              detail: '未保存的修改将丢失。',
              action: save,
              onAction: () {},
              cancel: cancel,
              onCancel: () {},
              alternative: (label: discard, onPressed: () {}),
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
    }

    Rect button(String text) => t.getRect(find.widgetWithText(KButton, text));
    await show(1);
    final subject = find.text('演示条目');
    final description = find.text('未保存的修改将丢失。');
    final detail = t.widget<Text>(description).style!;
    expect(detail.fontSize, KTypeTokens.entrySubtitle.size);
    expect(
      detail.color,
      KUi.of(t.element(description)).colors.onSurfaceVariant,
    );
    for (final action in [cancel, save, discard]) {
      expect(
        t.widget<Text>(find.text(action)).style?.fontWeight,
        KUi.of(t.element(subject)).type.confirmAction.weight,
      );
    }
    expect(
      t.widget<Text>(subject).style?.fontWeight,
      KTypeTokens.confirmSubject.weight,
    );
    expect(
      t.getTopLeft(subject).dy,
      greaterThan(t.getTopLeft(find.text('关闭窗口前保存修改？')).dy),
    );
    expect(
      t.getTopLeft(subject).dy,
      lessThan(t.getTopLeft(find.text('未保存的修改将丢失。')).dy),
    );
    expect(button(cancel).top, button(save).top);
    expect(button(save).left - button(discard).right, KSpace.sm);
    expect(button(discard).left - button(cancel).right, greaterThan(KSpace.sm));
    await show(1.3);
    expect(button(cancel).bottom, lessThan(button(discard).top));
    expect(button(discard).top, button(save).top);
    expect(
      button(save).right,
      lessThanOrEqualTo(t.getRect(find.byType(KGlassSurface)).right),
    );
  });

  testWidgets('紧凑宽度双按钮确认框采用双列等宽并排，字号放大超宽时自动堆叠', (t) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(390, 700);
    addTearDown(t.view.resetDevicePixelRatio);
    addTearDown(t.view.resetPhysicalSize);
    Future<void> show(double scale, String actionLabel) async {
      await t.pumpWidget(
        MaterialApp(
          theme: keeluneTheme(brightness: Brightness.light)
              .copyWith(platform: TargetPlatform.iOS),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(scale)),
            child: child!,
          ),
          home: Scaffold(
            body: KConfirmation(
              title: '移入回收站？',
              subject: '演示条目',
              detail: '可在回收站中恢复。',
              action: actionLabel,
              danger: true,
              onAction: () {},
              cancel: '取消',
              onCancel: () {},
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
    }

    await show(1, '移入回收站');
    final surface = t.getRect(find.byType(KGlassSurface));
    final cancel = t.getRect(find.widgetWithText(KButton, '取消'));
    final confirm = t.getRect(find.widgetWithText(KButton, '移入回收站'));
    expect(cancel.top, confirm.top);
    expect(cancel.width, closeTo(confirm.width, 0.5));
    expect(cancel.left - surface.left, KControlMetrics.touch.pageInset);
    expect(surface.right - confirm.right, KControlMetrics.touch.pageInset);

    await show(2.0, '移入回收站并保留历史记录');
    final bigCancel = t.getRect(find.widgetWithText(KButton, '取消'));
    final bigConfirm = t.getRect(find.widgetWithText(KButton, '移入回收站并保留历史记录'));
    expect(bigCancel.top, greaterThan(bigConfirm.bottom));
  });
}

Widget _harness(
  ValueChanged<CloseDecisionView?> onDecide, {
  ThemeData? theme,
  bool canSave = false,
}) {
  return MaterialApp(
    theme: theme ?? keeluneTheme(brightness: Brightness.light),
    home: Scaffold(
      body: Builder(
        builder: (context) => KButton(
          '关闭窗口',
          onPressed: () async => onDecide(
            await Navigator.of(context).push(
              closeConfirmationRoute(
                context,
                scope: CloseScopeView.window,
                canSave: canSave,
              ),
            ),
          ),
        ),
      ),
    ),
  );
}
