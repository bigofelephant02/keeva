import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keelune/platform/platform_channel.dart';
import 'package:keelune/theme/theme.dart';
import 'package:keelune/ui/ui.dart';
import 'package:material_ui/material_ui.dart';

Widget _host(Widget child) => MaterialApp(
  theme: keeluneTheme(brightness: Brightness.light),
  home: Scaffold(body: child),
);

void main() {
  testWidgets('敏感字段间移焦和切换遮挡不会中断保护', (t) async {
    final calls = <bool>[];
    Future<void> setActive(bool active) async => calls.add(active);
    final controllers = List.generate(3, (_) => TextEditingController());
    final nodes = List.generate(3, (_) => FocusNode());
    Widget form(bool obscure) => _host(
      KSecureInputScope(
        setActive: setActive,
        child: Column(
          children: [
            for (var i = 0; i < nodes.length; i++)
              KField(
                label: '',
                controller: controllers[i],
                focusNode: nodes[i],
                sensitive: i < 2,
                obscure: obscure,
              ),
          ],
        ),
      ),
    );
    await t.pumpWidget(form(true));
    nodes.first.requestFocus();
    await t.pump();
    expect(calls, [true]);
    await t.pumpWidget(form(false));
    nodes[1].requestFocus();
    await t.pump();
    expect(calls, [true]);
    nodes.last.requestFocus();
    await t.pump();
    expect(calls, [true, false]);
    await t.pumpWidget(const SizedBox());
    for (final node in nodes) {
      node.dispose();
    }
    for (final controller in controllers) {
      controller.dispose();
    }
  });

  testWidgets('只读、禁用、更换焦点节点及销毁会更新保护', (t) async {
    final calls = <bool>[];
    Future<void> setActive(bool active) async => calls.add(active);
    final controller = TextEditingController();
    final first = FocusNode();
    final second = FocusNode();
    Widget form(
      FocusNode node, {
      bool enabled = true,
      bool readOnly = false,
      bool sensitive = true,
    }) => _host(
      KSecureInputScope(
        setActive: setActive,
        child: KInputSurface(
          controller: controller,
          focusNode: node,
          sensitive: sensitive,
          enabled: enabled,
          readOnly: readOnly,
          grow: true,
        ),
      ),
    );
    await t.pumpWidget(form(first));
    first.requestFocus();
    await t.pump();
    await t.pumpWidget(form(first, readOnly: true));
    expect(calls, [true, false]);
    await t.pumpWidget(form(first));
    await t.pumpWidget(form(first, sensitive: false));
    expect(calls, [true, false, true, false]);
    await t.pumpWidget(form(first));
    await t.pumpWidget(form(first, enabled: false));
    expect(calls, [true, false, true, false, true, false]);
    await t.pumpWidget(form(first));
    first.requestFocus();
    await t.pump();
    expect(calls.last, true);
    await t.pumpWidget(form(second));
    expect(calls.last, false);
    second.requestFocus();
    await t.pump();
    expect(calls.last, true);
    await t.pumpWidget(const SizedBox());
    expect(calls.last, false);
    first.dispose();
    second.dispose();
    controller.dispose();
  });

  testWidgets('移动已聚焦字段时将保护转交给当前作用域', (t) async {
    final first = <bool>[];
    final second = <bool>[];
    Future<void> setFirst(bool active) async => first.add(active);
    Future<void> setSecond(bool active) async => second.add(active);
    final controller = TextEditingController();
    final node = FocusNode();
    final field = KInputSurface(
      key: GlobalKey(),
      controller: controller,
      focusNode: node,
      sensitive: true,
    );
    Widget form(bool moved) => _host(
      Column(
        children: [
          KSecureInputScope(
            setActive: setFirst,
            child: moved ? const SizedBox() : field,
          ),
          KSecureInputScope(
            setActive: setSecond,
            child: moved ? field : const SizedBox(),
          ),
        ],
      ),
    );
    await t.pumpWidget(form(false));
    node.requestFocus();
    await t.pump();
    await t.pumpWidget(form(true));
    expect(first, [true, false]);
    expect(second, [true]);
    await t.pumpWidget(const SizedBox());
    expect(second, [true, false]);
    controller.dispose();
    node.dispose();
  });

  testWidgets('平台端口仅传布尔状态并传播平台错误', (t) async {
    final messenger = t.binding.defaultBinaryMessenger;
    const channel = MethodChannel('keelune/platform');
    final calls = <MethodCall>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      if (calls.length == 2) throw PlatformException(code: 'unavailable');
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    const platform = PlatformChannel();
    await platform.setSecureInputActive(true);
    await expectLater(
      platform.setSecureInputActive(false),
      throwsA(isA<PlatformException>()),
    );
    expect(calls.map((call) => call.method), [
      'setSecureInputActive',
      'setSecureInputActive',
    ]);
    expect(calls.map((call) => call.arguments), [
      {'active': true},
      {'active': false},
    ]);
  });
}
