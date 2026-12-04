import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:flutter_test/flutter_test.dart';
import 'package:keelune/host/effect_host.dart';
import 'package:keelune/pages/app_settings.dart';
import 'package:keelune/platform/platform_channel.dart';
import 'package:keelune/src/rust/api/autofill.dart';
import 'package:keelune/src/rust/api/session.dart';
import 'package:keelune/src/rust/frb_generated.dart';
import 'package:keelune/ui/ui.dart';
import 'package:keelune/theme/theme.dart';
import 'package:material_ui/material_ui.dart';

import 'support/access_fixture.dart';
import 'support/library_settings_harness.dart';

AutofillView _view({
  bool enabled = false,
  bool listening = false,
  bool busy = false,
  List<String> clients = const [],
  AutofillIssueView? issue,
}) => AutofillView(
  enabled: enabled,
  listening: listening,
  busy: busy,
  clientIds: clients,
  issue: issue,
);

class _Settings extends AccessFixture {
  var view = _view();
  AutofillView? replyView;
  final calls = <String>[];
  void reset() {
    view = _view();
    replyView = null;
    calls.clear();
  }

  ReplyView _reply(String call) {
    calls.add(call);
    view = replyView ?? view;
    return changed;
  }

  @override
  AutofillView crateApiAutofillAutofillView() => view;
  @override
  ReplyView crateApiAutofillAutofillSetEnabled({required bool enabled}) =>
      _reply('enable $enabled');
  @override
  ReplyView crateApiAutofillAutofillRevokeClient({required String id}) =>
      _reply('revoke $id');
}

class _Platform extends PlatformChannel {
  @override
  Stream<void> stateChanges() => const Stream.empty();

  @override
  Future<void> notifyStateChanged() async {}
}

void main() {
  final api = _Settings();
  setUp(api.reset);
  RustLib.initMock(api: api);

  Future<EffectHost> mount(WidgetTester tester) async {
    final host = EffectHost(_Platform(), observeSystemEvents: false);
    addTearDown(host.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: keeluneTheme(brightness: Brightness.light),
        home: AppSettingsPage(host: host),
      ),
    );
    await tester.pumpAndSettle();
    return host;
  }

  Future<EffectHost> open(WidgetTester t) async {
    final host = await mount(t);
    await tapSettings(t, 'settings-category-autofill');
    return host;
  }

  Future<void> choose(WidgetTester t, String label) async {
    await t.tap(
      find.descendant(
        of: find.byType(KConfirmation),
        matching: find.text(label),
      ),
    );
    await t.pumpAndSettle();
  }

  testWidgets('启用期间禁止重复操作，停用失败按停用意图重试', (t) async {
    final host = await open(t);
    api.replyView = _view(enabled: true, busy: true);
    await tapSettings(t, 'autofill-enabled');
    expect(api.calls, ['enable true']);
    expect(
      t.widget<KSwitchRow>(settingsKey('autofill-enabled')).onChanged,
      isNull,
    );
    api.view = _view(enabled: true, listening: true);
    await host.notifyChanged();
    await t.pumpAndSettle();
    api.replyView = _view(issue: AutofillIssueView.connection);
    await tapSettings(t, 'autofill-enabled');
    api.replyView = _view();
    await tapSettings(t, 'autofill-retry');
    expect(api.calls, ['enable true', 'enable false', 'enable false']);
    expect(settingsKey('autofill-retry'), findsNothing);
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  testWidgets('设置显示平台错误，收到重试回执后更新服务状态', (t) async {
    api.view = _view(enabled: true, issue: AutofillIssueView.connection);
    await open(t);
    expect(find.text('无法连接自动填充服务。'), findsOneWidget);
    api.replyView = _view(enabled: true, listening: true);
    await tapSettings(t, 'autofill-retry');
    expect(api.calls, ['enable true']);
    expect(find.text('暂无已授权的浏览器。'), findsOneWidget);
    expect(settingsKey('autofill-retry'), findsNothing);
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  testWidgets('撤销单个客户端须确认，跨窗刷新保留当前分类', (t) async {
    const first = 'client01-synthetic';
    const other = 'client02-synthetic';
    api.view = _view(enabled: true, listening: true);
    final host = await open(t);
    expect(find.text('暂无已授权的浏览器。'), findsOneWidget);
    api.view = _view(enabled: true, listening: true, clients: [first, other]);
    await host.notifyChanged();
    await t.pumpAndSettle();
    await tapSettings(t, 'autofill-revoke-$first');
    await choose(t, '取消');
    expect(api.calls, isEmpty);
    api.replyView = _view(enabled: true, listening: true, clients: [other]);
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    await t.pumpAndSettle();
    await t.sendKeyEvent(LogicalKeyboardKey.tab);
    await t.pumpAndSettle();
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    await t.pumpAndSettle();
    expect(api.calls, ['revoke $first']);
    expect(settingsKey('autofill-revoke-$other'), findsOneWidget);
    expect(settingsKey('autofill-revoke-$first'), findsNothing);
    expect(
      t.widget<KSwitchRow>(settingsKey('autofill-enabled')).focusNode!.hasFocus,
      isTrue,
    );
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  testWidgets('撤销浏览器授权后聚焦自动填充开关', (t) async {
    const id = 'client01-synthetic';
    api.view = _view(clients: [id]);
    await open(t);
    final sidebar = t.widget<KNavigationItem>(
      settingsKey('settings-category-autofill'),
    );
    sidebar.focusNode!.requestFocus();
    await t.pumpAndSettle();
    t.semantics.tap(find.semantics.byLabel('撤销授权'));
    await t.pumpAndSettle();
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pumpAndSettle();
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    await t.pumpAndSettle();
    expect(find.byType(KConfirmation), findsOneWidget);
    api.replyView = _view();
    await t.sendKeyEvent(LogicalKeyboardKey.tab);
    await t.pumpAndSettle();
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    await t.pumpAndSettle();
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    await t.pumpAndSettle();
    expect(api.calls, ['revoke $id', 'enable true']);
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  testWidgets('macOS 在应用设置中提供自动填充分类', (tester) async {
    await mount(tester);
    expect(settingsKey('settings-category-autofill'), findsOneWidget);
    await tapSettings(tester, 'settings-category-autofill');
    expect(find.text('已授权的浏览器'), findsOneWidget);
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  testWidgets(
    '其他平台隐藏自动填充分类',
    (tester) async {
      await mount(tester);
      expect(settingsKey('settings-category-autofill'), findsNothing);
    },
    variant: TargetPlatformVariant({
      TargetPlatform.windows,
      TargetPlatform.iOS,
    }),
  );
}
