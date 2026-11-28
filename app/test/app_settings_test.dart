// 应用设置页交互测试（product.md §11、§2.5）。
// 只测 Flutter 负责的部分：按 Rust 状态给出哪些操作、提交哪个意图。不断言文案与布局。

import 'package:flutter/services.dart' show EventChannel;
import 'package:flutter_test/flutter_test.dart';
import 'package:keelune/host/effect_host.dart';
import 'package:keelune/pages/app_settings.dart';
import 'package:keelune/platform/platform_channel.dart';
import 'package:keelune/src/rust/api/session.dart';
import 'package:keelune/src/rust/api/vault.dart';
import 'package:keelune/src/rust/frb_generated.dart';
import 'package:keelune/theme/theme.dart';
import 'package:keelune/ui/ui.dart';
import 'package:material_ui/material_ui.dart';

const _empty = ReplyView(effects: [], events: []);

class _FakeApi implements RustLibApi {
  ColorStyleView style = ColorStyleView.standard;
  final saved = <ColorStyleView>[];

  @override
  ColorStyleView crateApiVaultColorStyle() => style;

  @override
  bool crateApiVaultSetColorStyle({required ColorStyleView style}) {
    saved.add(style);
    this.style = style;
    return true;
  }

  SessionStatusView? status;
  bool configured = false;
  final enabled = <BigInt>[];
  final disabled = <String>[];

  /// enable 交回的事件；null 表示不交回（停在进行中）。
  EventView? enableEvent;

  @override
  SessionStatusView? crateApiSessionSessionStatus() => status;

  @override
  bool crateApiVaultQuickUnlockConfigured({required String reference}) =>
      configured;

  @override
  List<RecentVaultView> crateApiVaultRecentVaults() => const [];

  @override
  ReplyView crateApiSessionEnableQuickUnlock({required BigInt nowMs}) {
    enabled.add(nowMs);
    final e = enableEvent;
    return e == null ? _empty : ReplyView(effects: const [], events: [e]);
  }

  @override
  ReplyView crateApiSessionDisableQuickUnlock({required String reference}) {
    disabled.add(reference);
    configured = false;
    return const ReplyView(
      effects: [],
      events: [EventView(kind: EventKind.quickUnlockDisabled)],
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('fake api: ${invocation.memberName}');
}

SessionStatusView _status({required bool unlocked}) =>
    SessionStatusView(reference: 'a', unlocked: unlocked, unlocking: false);

void main() {
  final api = _FakeApi();
  RustLib.initMock(api: api);

  Future<void> pump(WidgetTester tester, {VoidCallback? onStyleChanged}) async {
    tester.binding.defaultBinaryMessenger.setMockStreamHandler(
      const EventChannel('keelune/platform/events'),
      MockStreamHandler.inline(onListen: (_, _) {}),
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: keeluneTheme(brightness: Brightness.light),
        builder: (context, child) => KFocusVisibility(child: child!),
        home: AppSettingsPage(
          host: EffectHost(const PlatformChannel()),
          onStyleChanged: onStyleChanged,
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  setUp(() {
    api
      ..status = null
      ..configured = false
      ..enableEvent = null
      ..enabled.clear()
      ..disabled.clear();
  });

  KSwitchRow row(WidgetTester t) =>
      t.widget<KSwitchRow>(find.byKey(const Key('quick-unlock-switch')));

  setUp(
    () => api
      ..style = ColorStyleView.standard
      ..saved.clear(),
  );

  testWidgets('鲜艳配色开关：反映 Rust 当前风格，切换后保存并通知窗口', (tester) async {
    api.style = ColorStyleView.vibrant;
    var notified = 0;
    await pump(tester, onStyleChanged: () => notified++);
    final sw = find.byKey(const Key('vibrant-switch'));
    expect(tester.widget<KSwitchRow>(sw).value, isTrue);
    await tester.tap(sw);
    await tester.pump();
    expect(api.saved, [ColorStyleView.standard]);
    expect(tester.widget<KSwitchRow>(sw).value, isFalse);
    expect(notified, 1);
  });

  testWidgets('没有会话：不给开关，只给说明', (tester) async {
    await pump(tester);
    expect(find.byKey(const Key('quick-unlock-switch')), findsNothing);
    expect(find.byKey(const Key('quick-unlock-none')), findsOneWidget);
  });

  testWidgets('已锁定且未开启：开关关闭且不可用', (tester) async {
    api.status = _status(unlocked: false);
    await pump(tester);
    expect(row(tester).value, isFalse);
    expect(row(tester).onChanged, isNull);
  });

  testWidgets('已锁定且已开启：可以关闭，提交关闭意图', (tester) async {
    api
      ..status = _status(unlocked: false)
      ..configured = true;
    await pump(tester);
    expect(row(tester).value, isTrue);
    expect(row(tester).onChanged, isNotNull);
    await tester.tap(find.byKey(const Key('quick-unlock-switch')));
    await tester.pumpAndSettle();
    expect(api.disabled, ['a']);
    expect(row(tester).value, isFalse);
  });

  testWidgets('已解锁：打开开关提交开启意图，进行中不可再点', (tester) async {
    api.status = _status(unlocked: true);
    await pump(tester);
    expect(row(tester).onChanged, isNotNull);
    await tester.tap(find.byKey(const Key('quick-unlock-switch')));
    await tester.pump();
    expect(api.enabled, hasLength(1));
    expect(row(tester).onChanged, isNull);
  });

  testWidgets('开启成功：开关随 Rust 状态变为开', (tester) async {
    api
      ..status = _status(unlocked: true)
      ..enableEvent = const EventView(kind: EventKind.quickUnlockEnabled);
    await pump(tester);
    api.configured = true; // Rust 写入成功后登记。
    await tester.tap(find.byKey(const Key('quick-unlock-switch')));
    await tester.pumpAndSettle();
    expect(row(tester).value, isTrue);
    expect(row(tester).onChanged, isNotNull);
  });

  testWidgets('开启失败：开关回到关，可以重试', (tester) async {
    api
      ..status = _status(unlocked: true)
      ..enableEvent = const EventView(
        kind: EventKind.quickUnlockEnableFailed,
        quickError: QuickUnlockErrorView.unavailable,
      );
    await pump(tester);
    await tester.tap(find.byKey(const Key('quick-unlock-switch')));
    await tester.pumpAndSettle();
    expect(row(tester).value, isFalse);
    expect(row(tester).onChanged, isNotNull);
  });
}
