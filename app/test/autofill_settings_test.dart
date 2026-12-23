import 'package:flutter/services.dart'
    show LogicalKeyboardKey, MethodCall, MethodChannel;
import 'package:flutter_test/flutter_test.dart';
import 'package:keeva/host/effect_host.dart';
import 'package:keeva/pages/app_settings.dart';
import 'package:keeva/pages/app_settings_detail_pane.dart' show SettingsNote;
import 'package:keeva/platform/platform_channel.dart';
import 'package:keeva/src/rust/api/autofill.dart';
import 'package:keeva/src/rust/api/session_views.dart';
import 'package:keeva/src/rust/frb_generated.dart';
import 'package:keeva/ui/ui.dart';
import 'package:keeva/theme/theme.dart';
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

  Future<ReplyView> _reply(String call) async {
    calls.add(call);
    view = replyView ?? view;
    return changed;
  }

  @override
  AutofillView crateApiAutofillAutofillView() => view;
  @override
  Future<ReplyView> crateApiAutofillAutofillSetEnabled({
    required bool enabled,
  }) => _reply('enable $enabled');
  @override
  Future<ReplyView> crateApiAutofillAutofillRevokeClient({
    required String id,
  }) => _reply('revoke $id');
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
        theme: keevaTheme(brightness: Brightness.light),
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

  testWidgets(
    '启用期间禁止重复操作，停用失败按停用意图重试',
    (t) async {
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
    },
    variant: TargetPlatformVariant({
      TargetPlatform.macOS,
      TargetPlatform.windows,
      TargetPlatform.linux,
    }),
  );

  testWidgets(
    '设置显示平台错误，收到重试回执后更新服务状态',
    (t) async {
      api.view = _view(enabled: true, issue: AutofillIssueView.connection);
      await open(t);
      expect(find.text('无法连接自动填充服务'), findsOneWidget);
      api.replyView = _view(enabled: true, listening: true);
      await tapSettings(t, 'autofill-retry');
      expect(api.calls, ['enable true']);
      expect(find.text('暂无已授权扩展'), findsOneWidget);
      expect(settingsKey('autofill-retry'), findsNothing);
    },
    variant: TargetPlatformVariant({
      TargetPlatform.macOS,
      TargetPlatform.windows,
      TargetPlatform.linux,
    }),
  );

  testWidgets(
    '撤销单个客户端须确认，跨窗刷新保留当前分类',
    (t) async {
      const first = 'client01-synthetic';
      const other = 'client02-synthetic';
      api.view = _view(enabled: true, listening: true);
      final host = await open(t);
      expect(find.text('暂无已授权扩展'), findsOneWidget);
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
        t
            .widget<KSwitchRow>(settingsKey('autofill-enabled'))
            .focusNode!
            .hasFocus,
        isTrue,
      );
    },
    variant: TargetPlatformVariant({
      TargetPlatform.macOS,
      TargetPlatform.windows,
      TargetPlatform.linux,
    }),
  );

  testWidgets(
    '撤销浏览器授权后聚焦自动填充开关',
    (t) async {
      const id = 'client01-synthetic';
      api.view = _view(clients: [id]);
      await open(t);
      final sidebar = t.widget<KNavigationItem>(
        settingsKey('settings-category-autofill'),
      );
      sidebar.focusNode!.requestFocus();
      await t.pumpAndSettle();
      t.semantics.tap(find.semantics.byLabel('撤销'));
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
    },
    variant: TargetPlatformVariant({
      TargetPlatform.macOS,
      TargetPlatform.windows,
      TargetPlatform.linux,
    }),
  );

  testWidgets(
    'macOS 在应用设置中提供自动填充分类',
    (tester) async {
      await mount(tester);
      expect(settingsKey('settings-category-autofill'), findsOneWidget);
      await tapSettings(tester, 'settings-category-autofill');
      expect(find.text('Chrome 扩展'), findsOneWidget);
      expect(find.text('已授权浏览器'), findsOneWidget);
      expect(find.byType(SettingsNote), findsOneWidget);
    },
    variant: TargetPlatformVariant({
      TargetPlatform.macOS,
      TargetPlatform.windows,
      TargetPlatform.linux,
    }),
  );

  testWidgets(
    'macOS 授权浏览器与重试行使用 SettingsActionRow 且按钮为胶囊中性样式',
    (t) async {
      api.view = _view(
        enabled: true,
        issue: AutofillIssueView.connection,
        clients: const ['client01-synthetic'],
      );
      await open(t);
      expect(find.byType(SettingsActionRow), findsNWidgets(2));
      final retry = t.widget<KButton>(settingsKey('autofill-retry'));
      expect(retry.label, '重试');
      expect(retry.kind, KButtonKind.neutral);
      expect(retry.capsule, isTrue);

      final revoke = t.widget<KButton>(
        settingsKey('autofill-revoke-client01-synthetic'),
      );
      expect(revoke.label, '撤销');
      expect(revoke.kind, KButtonKind.neutral);
      expect(revoke.capsule, isTrue);
    },
    variant: TargetPlatformVariant({
      TargetPlatform.macOS,
      TargetPlatform.windows,
      TargetPlatform.linux,
    }),
  );

  testWidgets('Android 在应用设置中显示系统自动填充状态并可跳转系统设置', (tester) async {
    var enabled = false;
    final channelCalls = <MethodCall>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('keeva/system_fill'),
      (call) async {
        channelCalls.add(call);
        if (call.method == 'getSystemFillStatus') {
          return {
            'autofillEnabled': enabled,
            'autofillSupported': true,
            'credentialProviderSupported': true,
          };
        }
        if (call.method == 'openSystemFillSettings') {
          enabled = true;
          return true;
        }
        return null;
      },
    );
    addTearDown(() {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('keeva/system_fill'),
        null,
      );
    });

    await mount(tester);
    expect(settingsKey('settings-category-autofill'), findsOneWidget);
    await tapSettings(tester, 'settings-category-autofill');
    expect(find.text('系统自动填充'), findsOneWidget);
    expect(find.text('说明'), findsNothing);
    expect(find.byType(SettingsSection), findsOneWidget);
    expect(find.byType(SettingsActionRow), findsOneWidget);
    expect(settingsKey('android-autofill-status'), findsOneWidget);
    expect(find.text('未开启'), findsOneWidget);
    expect(find.text('仅响应系统自动填充请求'), findsOneWidget);
    final openBtn = tester.widget<KButton>(
      settingsKey('android-autofill-open-settings'),
    );
    expect(openBtn.label, '打开系统设置');
    expect(openBtn.kind, KButtonKind.neutral);
    expect(openBtn.capsule, isTrue);

    await tapSettings(tester, 'android-autofill-open-settings');
    expect(
      channelCalls.where((c) => c.method == 'openSystemFillSettings'),
      hasLength(1),
    );

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(find.text('已开启'), findsOneWidget);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('Android 检测到 Chrome 第三方填充未开启时展示引导并可跳转 Chrome 设置', (tester) async {
    var chromeState = 'disabled';
    final channelCalls = <MethodCall>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('keeva/system_fill'),
      (call) async {
        channelCalls.add(call);
        if (call.method == 'getSystemFillStatus') {
          return {
            'autofillEnabled': true,
            'chromeThirdPartyAutofill': chromeState,
            'chromePackage': 'com.android.chrome',
          };
        }
        if (call.method == 'openSystemFillSettings') {
          if (call.arguments case {'target': 'chrome'}) {
            chromeState = 'enabled';
          }
          return true;
        }
        return null;
      },
    );
    addTearDown(() {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('keeva/system_fill'),
        null,
      );
    });

    await mount(tester);
    await tapSettings(tester, 'settings-category-autofill');
    expect(settingsKey('android-chrome-autofill-status'), findsOneWidget);
    expect(find.text('Chrome 第三方自动填充未开启'), findsOneWidget);
    expect(
      settingsKey('android-chrome-autofill-open-settings'),
      findsOneWidget,
    );

    await tapSettings(tester, 'android-chrome-autofill-open-settings');
    final chromeCall = channelCalls.lastWhere(
      (c) => c.method == 'openSystemFillSettings',
    );
    expect(chromeCall.arguments, {
      'target': 'chrome',
      'packageName': 'com.android.chrome',
    });

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(find.text('Chrome 第三方自动填充已开启'), findsOneWidget);
    expect(settingsKey('android-chrome-autofill-open-settings'), findsNothing);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('其他平台隐藏自动填充分类', (tester) async {
    await mount(tester);
    expect(settingsKey('settings-category-autofill'), findsNothing);
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));
}
