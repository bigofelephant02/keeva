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
  bool authorized = false,
  bool listening = false,
  bool busy = false,
  List<String> clients = const [],
  AutofillIssueView? issue,
}) => AutofillView(
  enabled: enabled,
  authorized: authorized,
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
  ReplyView crateApiAutofillAutofillAuthorizeDirectory() => _reply('authorize');
  @override
  ReplyView crateApiAutofillAutofillRevokeDirectory() =>
      _reply('revoke directory');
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

  testWidgets('开关、目录授权和撤销均采用 Rust 回执', (t) async {
    await open(t);
    final path = find.textContaining('NativeMessagingHosts');
    final action = settingsKey('autofill-directory');
    expect(t.getTopRight(path).dx, lessThan(t.getTopLeft(action).dx));
    expect(
      t.widget<KButton>(settingsKey('autofill-directory')).onPressed,
      isNull,
    );
    api.replyView = _view(enabled: true);
    await tapSettings(t, 'autofill-enabled');
    expect(api.calls, ['enable true']);
    expect(t.widget<KSwitchRow>(settingsKey('autofill-enabled')).value, isTrue);
    await tapSettings(t, 'autofill-directory');
    await choose(t, '取消');
    expect(api.calls, ['enable true']);
    await tapSettings(t, 'autofill-directory');
    await choose(t, '授权此目录');
    expect(api.calls.last, 'authorize');
    expect(find.text('授权目录'), findsOneWidget);
    expect(find.textContaining('已授权'), findsNothing);
    api.replyView = _view(enabled: true, authorized: true, listening: true);
    await tapSettings(t, 'autofill-directory');
    await choose(t, '授权此目录');
    expect(find.text('暂无已配对的客户端。'), findsOneWidget);
    await tapSettings(t, 'autofill-directory');
    await choose(t, '取消');
    expect(api.calls.where((c) => c == 'revoke directory'), isEmpty);
    api.replyView = _view();
    await tapSettings(t, 'autofill-directory');
    await choose(t, '撤销授权');
    expect(api.calls.last, 'revoke directory');
    expect(
      t.widget<KSwitchRow>(settingsKey('autofill-enabled')).value,
      isFalse,
    );
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  testWidgets('已关闭自动填充时撤销目录后，回车启用自动填充', (t) async {
    api.view = _view(authorized: true);
    await open(t);
    final directory = t.widget<KButton>(settingsKey('autofill-directory'));
    directory.focusNode!.requestFocus();
    await t.pumpAndSettle();
    Future<void> press(LogicalKeyboardKey key) async {
      await t.sendKeyEvent(key);
      await t.pumpAndSettle();
    }

    await press(LogicalKeyboardKey.enter);
    await press(LogicalKeyboardKey.escape);
    await press(LogicalKeyboardKey.enter);
    expect(find.byType(KConfirmation), findsOneWidget);
    api.replyView = _view();
    await press(LogicalKeyboardKey.tab);
    await press(LogicalKeyboardKey.enter);
    await press(LogicalKeyboardKey.enter);
    expect(api.calls, ['revoke directory', 'enable true']);
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  testWidgets('目录授权失败后可重选，操作期间阻止重复请求', (t) async {
    api.view = _view(
      enabled: true,
      issue: const AutofillIssueView.directory(
        error: FileErrorView.permissionDenied,
      ),
    );
    final host = await open(t);
    expect(find.text('没有权限访问 Chrome 清单目录。'), findsOneWidget);
    await tapSettings(t, 'autofill-retry');
    api.replyView = _view(enabled: true, busy: true);
    await choose(t, '授权此目录');
    expect(api.calls, ['authorize']);
    expect(
      t.widget<KButton>(settingsKey('autofill-directory')).onPressed,
      isNull,
    );
    expect(
      t.widget<KSwitchRow>(settingsKey('autofill-enabled')).onChanged,
      isNull,
    );
    api.view = _view(enabled: true);
    await host.notifyChanged();
    await t.pumpAndSettle();
    expect(
      t.widget<KButton>(settingsKey('autofill-directory')).onPressed,
      isNotNull,
    );
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  testWidgets('设置显示平台错误，收到重试回执后更新服务状态', (t) async {
    api.view = _view(
      enabled: true,
      authorized: true,
      issue: const AutofillIssueView.connection(),
    );
    await open(t);
    expect(find.text('无法连接自动填充服务。'), findsOneWidget);
    api.replyView = _view(enabled: true, authorized: true, listening: true);
    await tapSettings(t, 'autofill-retry');
    expect(find.text('暂无已配对的客户端。'), findsOneWidget);
    expect(settingsKey('autofill-retry'), findsNothing);
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  testWidgets('撤销单个客户端须确认，跨窗刷新保留当前分类', (t) async {
    const first = 'client01-synthetic';
    const other = 'client02-synthetic';
    api.view = _view(enabled: true, authorized: true, listening: true);
    final host = await open(t);
    expect(find.text('暂无已配对的客户端。'), findsOneWidget);
    api.view = _view(
      enabled: true,
      authorized: true,
      listening: true,
      clients: [first, other],
    );
    await host.notifyChanged();
    await t.pumpAndSettle();
    await tapSettings(t, 'autofill-revoke-$first');
    await choose(t, '取消');
    expect(api.calls, isEmpty);
    api.replyView = _view(
      enabled: true,
      authorized: true,
      listening: true,
      clients: [other],
    );
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    await t.pumpAndSettle();
    await t.sendKeyEvent(LogicalKeyboardKey.tab);
    await t.pumpAndSettle();
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    await t.pumpAndSettle();
    expect(api.calls, ['revoke $first']);
    expect(settingsKey('autofill-revoke-$other'), findsOneWidget);
    expect(settingsKey('autofill-revoke-$first'), findsNothing);
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    await t.pumpAndSettle();
    await t.sendKeyEvent(LogicalKeyboardKey.tab);
    await t.pumpAndSettle();
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    await t.pumpAndSettle();
    expect(api.calls, ['revoke $first', 'revoke directory']);
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  testWidgets('撤销配对后目录不可用时聚焦自动填充开关', (t) async {
    const id = 'client01-synthetic';
    api.view = _view(clients: [id]);
    await open(t);
    final sidebar = t.widget<KNavigationItem>(
      settingsKey('settings-category-autofill'),
    );
    sidebar.focusNode!.requestFocus();
    await t.pumpAndSettle();
    t.semantics.tap(find.semantics.byLabel('撤销配对'));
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
    expect(find.text('Chrome 清单目录'), findsOneWidget);
    expect(find.text('扩展客户端'), findsOneWidget);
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
