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
