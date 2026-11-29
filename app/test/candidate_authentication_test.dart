import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:flutter_test/flutter_test.dart';
import 'package:keelune/pages/unlock_page.dart';
import 'package:keelune/theme/theme.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  final password = find.byKey(const Key('candidate-password'));
  final submit = find.byKey(const Key('verify-candidate'));
  final choose = find.byKey(const Key('choose-key-file'));

  Future<void> mount(
    WidgetTester tester,
    Widget page, {
    bool phone = false,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: keeluneTheme(
          brightness: Brightness.light,
        ).copyWith(platform: phone ? TargetPlatform.iOS : TargetPlatform.macOS),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(phone ? 1.3 : 1)),
          child: child!,
        ),
        home: Scaffold(body: SafeArea(child: page)),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('发送本次新主密码，清空输入，忙时保留布局', (t) async {
    final busy = ValueNotifier(false);
    addTearDown(busy.dispose);
    final submitted = <String>[];
    await mount(
      t,
      ValueListenableBuilder(
        valueListenable: busy,
        builder: (_, verifying, _) => CandidateAuthentication(
          vaultName: '合成密码库',
          busy: verifying,
          onSubmit: (secret) {
            submitted.add(secret);
            busy.value = true;
          },
          onCancel: () {},
        ),
      ),
    );
    final field = find.descendant(
      of: password,
      matching: find.byType(EditableText),
    );
    expect(t.widget<EditableText>(field).obscureText, isTrue);
    final originalBounds = t.getRect(password);
    expect(choose, findsNothing);
    await t.enterText(password, 'synthetic-new-factor');
    await t.testTextInput.receiveAction(TextInputAction.done);
    await t.pump();
    expect(submitted, ['synthetic-new-factor']);
    expect(t.widget<EditableText>(field).controller.text, isEmpty);
    expect(t.getRect(password), originalBounds);
    await t.tap(submit);
    expect(submitted, hasLength(1));
  });

  testWidgets('按原位置选和重选密钥；取消后不上交凭据', (t) async {
    final keyName = ValueNotifier<String?>(null);
    addTearDown(keyName.dispose);
    var picked = 0;
    var cancelled = 0;
    await mount(
      t,
      ValueListenableBuilder(
        valueListenable: keyName,
        builder: (_, name, _) => CandidateAuthentication(
          vaultName: '合成密码库',
          keyFile: (
            name: name,
            error: null,
            onChoose: () {
              picked++;
              keyName.value = '合成密钥.keyx';
            },
            onClear: () => keyName.value = null,
          ),
          onSubmit: (_) => fail('取消不能提交凭据'),
          onCancel: () => cancelled++,
        ),
      ),
    );
    final originalBounds = t.getRect(submit);
    await t.tap(choose);
    await t.pump();
    expect(find.text('合成密钥.keyx'), findsOneWidget);
    expect(t.getRect(submit), originalBounds);
    await t.tap(choose);
    expect(picked, 2);
    await t.tap(find.byKey(const Key('clear-key-file')));
    await t.pump();
    expect(find.text('密钥文件'), findsOneWidget);
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    expect(cancelled, 1);
  });

  testWidgets('手机错误提示保持表单位置，系统返回取消验证', (t) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(320, 570);
    addTearDown(t.view.reset);
    final invalid = ValueNotifier(false);
    addTearDown(invalid.dispose);
    var cancelled = 0;
    await mount(
      t,
      ValueListenableBuilder(
        valueListenable: invalid,
        builder: (_, error, _) => CandidateAuthentication(
          vaultName: '合成密码库',
          passwordError: error ? '凭据不正确。' : null,
          keyFile: (
            name: '合成密钥.keyx',
            error: error ? '无法读取密钥文件。' : null,
            onChoose: () {},
            onClear: () {},
          ),
          onSubmit: (_) {},
          onCancel: () => cancelled++,
        ),
      ),
      phone: true,
    );
    final before = t.getRect(submit);
    invalid.value = true;
    await t.pumpAndSettle();
    expect(t.getRect(submit), before);
    expect(find.text('凭据不正确。'), findsOneWidget);
    await t.enterText(password, 'synthetic-retry');
    await t.pump();
    expect(find.text('凭据不正确。'), findsNothing);
    await t.binding.handlePopRoute();
    expect(cancelled, 1);
  });
}
