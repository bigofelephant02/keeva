import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:flutter_test/flutter_test.dart';
import 'package:keelune/theme/theme.dart';
import 'package:keelune/ui/ui.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('关闭确认将初始键盘焦点放在继续编辑，Escape 保留修改', (t) async {
    bool? discarded;
    await t.pumpWidget(_harness((value) => discarded = value));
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
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pumpAndSettle();
    expect(discarded, false);
    expect(find.byType(Dialog), findsNothing);
  });

  testWidgets('明确放弃才批准关闭', (t) async {
    bool? discarded;
    await t.pumpWidget(_harness((value) => discarded = value));
    await t.tap(find.text('关闭窗口'));
    await t.pumpAndSettle();
    await t.tap(find.text('放弃并关闭'));
    await t.pumpAndSettle();
    expect(discarded, true);
    expect(find.byType(Dialog), findsNothing);
  });

  testWidgets('可保存时保留三个独立决定，初始焦点仍在继续编辑', (t) async {
    t.view.physicalSize = const Size(390, 844);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    CloseConfirmationChoice? decision;
    await t.pumpWidget(
      MaterialApp(
        theme: keeluneTheme(brightness: Brightness.light),
        home: Scaffold(
          body: Builder(
            builder: (context) => KButton(
              '关闭窗口',
              onPressed: () async {
                decision = await confirmClose(
                  context,
                  title: '关闭窗口前保存修改？',
                  cancel: '继续编辑',
                  discard: '放弃并关闭',
                  save: '保存并关闭',
                );
              },
            ),
          ),
        ),
      ),
    );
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
    expect(t.getTopLeft(save).dy, lessThan(t.getTopLeft(discard).dy));
    expect(t.getTopLeft(discard).dy, lessThan(t.getTopLeft(keep).dy));
    await t.tap(find.widgetWithText(KButton, '保存并关闭'));
    await t.pumpAndSettle();
    expect(decision, CloseConfirmationChoice.save);
  });
}

Widget _harness(ValueChanged<bool> onDecide) {
  return MaterialApp(
    theme: keeluneTheme(brightness: Brightness.light),
    home: Scaffold(
      body: Builder(
        builder: (context) => KButton(
          '关闭窗口',
          onPressed: () async => onDecide(
            await confirmDiscard(
              context,
              title: '放弃修改并关闭窗口？',
              cancel: '继续编辑',
              discard: '放弃并关闭',
            ),
          ),
        ),
      ),
    ),
  );
}
