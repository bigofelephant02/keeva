import 'package:keeva/src/rust/api/remote.dart';
import 'package:flutter/foundation.dart'
    show debugDefaultTargetPlatformOverride;
// Flutter 交互测试（docs/testing.md §2）：欢迎页与解锁页。
// 只测 Flutter 负责的部分：给出哪些操作、提交哪个意图、焦点。不断言文案与布局。

import 'dart:async';

import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/services.dart'
    show
        EventChannel,
        LogicalKeyboardKey,
        MethodChannel,
        MethodCall,
        StandardMethodCodec,
        TextInputAction;
import 'package:flutter_test/flutter_test.dart';
import 'package:keeva/host/effect_host.dart';
import 'package:keeva/main.dart' show KeevaApp;
import 'package:keeva/pages/app_shell.dart';
import 'package:keeva/pages/app_settings.dart';
import 'package:keeva/ui/ui.dart';
import 'package:keeva/ui/glyphs.dart';
import 'package:keeva/platform/platform_channel.dart';
import 'package:keeva/src/rust/api/access.dart';
import 'package:keeva/src/rust/api/session_views.dart';
import 'package:keeva/src/rust/api/ui.dart';

import '../test/support/generator_fixture.dart';
import '../test/support/mobile_settings_flow.dart';

import 'package:keeva/src/rust/api/vault.dart';
import 'package:keeva/src/rust/frb_generated.dart';
import 'package:keeva/theme/theme.dart';
import 'package:material_ui/material_ui.dart';

class _SystemEventPlatform extends PlatformChannel {
  const _SystemEventPlatform();

  @override
  Stream<DroppedFile> fileDrops() => const Stream.empty();
}

VaultSummary _v(
  String ref, {
  bool unavailable = false,
  bool readOnly = false,
  UnavailableReasonView? reason,
}) {
  final effectiveReason =
      reason ?? (unavailable ? UnavailableReasonView.unreadable : null);
  return VaultSummary(
    sourceKind: VaultSourceKindView.local,
    id: ref,
    displayName: 'Vault $ref',
    fileName: '$ref.kdbx',
    directory: '~/Documents',
    kdbxMinor: 1,
    unavailableReason: effectiveReason,
    readOnly: readOnly,
    canRevealInFileManager: effectiveReason == null,
  );
}

void main() {
  Finder commandGlyph(Glyph glyph) =>
      find.byWidgetPredicate((w) => w is GlyphIcon && w.glyph == glyph);
  final api = GeneratorFixture();
  RustLib.initMock(api: api);

  testWidgets('手机从设置返回，保留有效任务；期间锁定后回到当前库的解锁页', (t) async {
    await checkMobileSettingsReturn(
      t,
      api,
      keevaTheme(brightness: Brightness.light),
    );
  });

  /// 最近一次 pump 用的宿主；测试经它投递 Rust 事件（如 locked）。
  late EffectHost host;

  EffectHost testHost(PlatformChannel platform) {
    final host = EffectHost(platform);
    addTearDown(host.dispose);
    return host;
  }

  Future<void> pump(
    WidgetTester tester,
    List<VaultSummary> recent, {
    bool settle = true,
  }) async {
    api
      ..recent = recent
      ..startup = recent.isEmpty ? null : recent.first.id
      ..intents.clear()
      ..drops.clear()
      ..createRequests.clear()
      ..created.clear();
    tester.binding.defaultBinaryMessenger.setMockStreamHandler(
      const EventChannel('keeva/ui/events'),
      MockStreamHandler.inline(onListen: (_, _) {}),
    );
    const platform = PlatformChannel();
    host = EffectHost(platform);
    addTearDown(host.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: keevaTheme(brightness: Brightness.light),
        builder: (context, child) => KFocusVisibility(child: child!),
        home: AppShell(host: host, platform: platform),
      ),
    );
    if (settle) {
      await tester.pumpAndSettle();
    } else {
      // 自动快速解锁后假 API 保持 unlocking，不等待持续转圈结束。
      await tester.pump(const Duration(seconds: 1));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      await tester.pump();
    }
  }

  Future<void> pumpWith(
    WidgetTester tester,
    List<VaultSummary> recent, {
    required String? startup,
  }) async {
    await pump(tester, recent);
    api.startup = startup;
    // 重新挂载，让 initState 读取新的启动预选。
    await tester.pumpWidget(const SizedBox());
    const platform = PlatformChannel();
    await tester.pumpWidget(
      MaterialApp(
        theme: keevaTheme(brightness: Brightness.light),
        builder: (context, child) => KFocusVisibility(child: child!),
        home: AppShell(host: testHost(platform), platform: platform),
      ),
    );
    await tester.pumpAndSettle();
  }

  bool focused(WidgetTester tester, Key key) {
    final field = tester.widget<EditableText>(
      find.descendant(of: find.byKey(key), matching: find.byType(EditableText)),
    );
    return field.focusNode.hasFocus;
  }

  testWidgets('最近列表收在菜单里，打开菜单才给出各库', (tester) async {
    await pump(tester, [_v('a'), _v('b')]);
    expect(find.byKey(const Key('recent-b')), findsNothing);
    await tester.tap(find.byKey(const Key('vault-trigger')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('recent-b')), findsOneWidget);
  });

  testWidgets('从菜单选库后，解锁提交所选库，焦点回到密码框', (tester) async {
    await pump(tester, [_v('a'), _v('b')]);
    await tester.tap(find.byKey(const Key('vault-trigger')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('recent-b')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('recent-b')), findsNothing, reason: '选完关闭菜单');
    expect(focused(tester, const Key('password')), isTrue);
    await tester.enterText(find.byKey(const Key('password')), 'x');
    await tester.tap(find.byKey(const Key('unlock')));
    await tester.pumpAndSettle();
    expect(api.submitted(AccessIntentKind.unlockWithPassword), ['b']);
  });

  for (final platform in [TargetPlatform.macOS, TargetPlatform.android]) {
    testWidgets('$platform 移除最后一个不可读库后关闭菜单并显示欢迎页', (tester) async {
      debugDefaultTargetPlatformOverride = platform;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      if (platform == TargetPlatform.android) {
        tester.view
          ..devicePixelRatio = 1
          ..physicalSize = const Size(390, 850);
        addTearDown(tester.view.reset);
      }
      await pump(tester, [_v('a', unavailable: true)]);
      for (final key in ['vault-trigger', 'info-a', 'forget-a']) {
        await tester.tap(find.byKey(Key(key)));
        await tester.pumpAndSettle();
      }
      expect(api.submitted(AccessIntentKind.forgetRecent), ['a']);
      expect(find.byKey(const Key('recent-list')), findsNothing);
      expect(find.byKey(const Key('unavailable-reason')), findsNothing);
      expect(find.byKey(const Key('vault-trigger')), findsNothing);
      expect(find.byKey(const Key('open')), findsOneWidget);
    });
  }

  testWidgets('菜单里移除其他库，通过详情浮层提交移除意图且不改变当前库', (tester) async {
    await pump(tester, [_v('a'), _v('b')]);
    await tester.tap(find.byKey(const Key('vault-trigger')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('forget-b')), findsNothing);
    await tester.tap(find.byKey(const Key('info-b')));
    await tester.pumpAndSettle();
    final panel = find.byKey(const Key('vault-info-panel'));
    expect(panel, findsOneWidget);
    await tester.tap(
      find.descendant(of: panel, matching: find.byKey(const Key('forget-b'))),
    );
    await tester.pumpAndSettle();
    expect(api.submitted(AccessIntentKind.forgetRecent), ['b']);
    await tester.tapAt(Offset.zero);
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('password')), 'x');
    await tester.tap(find.byKey(const Key('unlock')));
    await tester.pumpAndSettle();
    expect(api.submitted(AccessIntentKind.unlockWithPassword), ['a']);
  });

  testWidgets('从菜单选库后，选中高亮移到所选库且不额外显示打勾图标', (tester) async {
    await pump(tester, [_v('a'), _v('b')]);
    bool isSelected(String ref) =>
        tester.widget<KMenuRow>(find.byKey(Key('recent-$ref'))).selected;
    Finder check(String ref) => find.descendant(
      of: find.byKey(Key('recent-$ref')),
      matching: commandGlyph(Glyph.check),
    );
    await tester.tap(find.byKey(const Key('vault-trigger')));
    await tester.pumpAndSettle();
    expect(isSelected('a'), isTrue, reason: '启动预选 a');
    expect(isSelected('b'), isFalse);
    expect(check('a'), findsNothing);
    expect(check('b'), findsNothing);
    await tester.tap(find.byKey(const Key('recent-b')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('vault-trigger')));
    await tester.pumpAndSettle();
    expect(isSelected('b'), isTrue);
    expect(isSelected('a'), isFalse);
    expect(check('b'), findsNothing);
  });

  testWidgets('菜单每项给出 ⓘ 信息入口', (tester) async {
    await pump(tester, [_v('a'), _v('b')]);
    await tester.tap(find.byKey(const Key('vault-trigger')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('info-a')), findsOneWidget);
    expect(find.byKey(const Key('info-b')), findsOneWidget);
  });

  testWidgets('启动预选来自 Rust：预选第二个库', (tester) async {
    await pumpWith(tester, [_v('a'), _v('b')], startup: 'b');
    await tester.enterText(find.byKey(const Key('password')), 'x');
    await tester.tap(find.byKey(const Key('unlock')));
    await tester.pumpAndSettle();
    expect(api.submitted(AccessIntentKind.unlockWithPassword), ['b']);
  });

  void stubSavePanel(WidgetTester tester, String? path) {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('keeva/ui'),
      (call) async => call.method == 'pickSaveFile' && path != null
          ? {'token': 'grant-new', 'displayName': 'New.kdbx', 'directory': '/s'}
          : null,
    );
  }

  Future<void> fillCreate(
    WidgetTester tester, {
    String confirm = 'pw',
    bool open = true,
  }) async {
    if (open) {
      await tester.tap(find.byKey(const Key('create')));
      await tester.pumpAndSettle();
    }
    await tester.enterText(find.byKey(const Key('create-name')), 'New');
    await tester.enterText(find.byKey(const Key('create-password')), 'pw');
    await tester.enterText(find.byKey(const Key('create-confirm')), confirm);
    await tester.pumpAndSettle();
    final submit = find.byKey(const Key('create-submit'));
    await tester.ensureVisible(submit);
    await tester.tap(submit);
    await tester.pumpAndSettle();
  }

  testWidgets('新建：两次密码不一致时不提交，更正后可提交', (tester) async {
    await pump(tester, const []);
    api.localCreateReply = (name, _) {
      api.created.add(('grant-new', name));
      return CommandResultView(
        stateSeq: BigInt.zero,
        changed: true,
        events: const [EventView.created()],
      );
    };
    addTearDown(() => api.localCreateReply = null);
    await fillCreate(tester, confirm: 'other');
    expect(api.created, isEmpty);
    expect(api.createRequests, isEmpty);
    // 表单仍在，输入保留；只更正确认密码即可提交。
    await fillCreate(tester, open: false);
    expect(api.createRequests, [(name: 'New', generateKeyFile: false)]);
    expect(api.created, [('grant-new', 'New')]);
  });

  testWidgets('新建：取消保存面板不提交', (tester) async {
    await pump(tester, const []);
    stubSavePanel(tester, null);
    await fillCreate(tester);
    expect(api.created, isEmpty);
  });

  testWidgets('新建等待保存面板时禁用密钥文件开关和取消', (tester) async {
    await pump(tester, const []);
    final panel = Completer<CommandResultView>();
    api.localCreateReply = (_, _) => panel.future;
    addTearDown(() => api.localCreateReply = null);
    final create = find.byKey(const Key('create'));
    final keyFile = find.byKey(const Key('create-key-file'));
    final cancel = find.byKey(const Key('create-cancel'));
    final submit = find.byKey(const Key('create-submit'));
    await tester.tap(create);
    await tester.pumpAndSettle();
    await tester.ensureVisible(keyFile);
    await tester.tap(keyFile);
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('create-name')), 'New');
    await tester.enterText(find.byKey(const Key('create-password')), 'pw');
    await tester.enterText(find.byKey(const Key('create-confirm')), 'pw');
    await tester.ensureVisible(submit);
    await tester.tap(submit);
    await tester.pump();

    expect(api.createRequests, [(name: 'New', generateKeyFile: true)]);
    expect(tester.widget<KSwitchRow>(keyFile).onChanged, isNull);
    expect(tester.widget<KButton>(cancel).onPressed, isNull);
    await tester.ensureVisible(keyFile);
    await tester.tap(keyFile);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    expect(tester.widget<KSwitchRow>(keyFile).value, isTrue);
    expect(create, findsNothing);

    panel.complete(
      CommandResultView(
        stateSeq: BigInt.zero,
        changed: false,
        events: const [],
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.widget<KSwitchRow>(keyFile).onChanged, isNotNull);
    expect(tester.widget<KSwitchRow>(keyFile).value, isTrue);
    expect(api.created, isEmpty);
    await tester.ensureVisible(cancel);
    await tester.tap(cancel);
    await tester.pumpAndSettle();
    expect(find.text('放弃新建密码库？'), findsOneWidget);
    await tester.tap(find.widgetWithText(KButton, '放弃'));
    await tester.pumpAndSettle();
    expect(create.hitTestable(), findsOneWidget);
  });

  testWidgets('新建逐项提示，焦点指向首个无效字段，强度取自桥接', (t) async {
    await pump(t, const []);
    await t.tap(find.byKey(const Key('create')));
    await t.pumpAndSettle();
    Finder field(String name) => find.byKey(Key('create-$name'));
    KStrengthMeter meter() =>
        t.widget<KStrengthMeter>(find.byType(KStrengthMeter));
    bool obscured(String name) => t.widget<KInputSurface>(field(name)).obscure;
    Future<void> submit() async {
      await t.ensureVisible(field('submit'));
      await t.tap(field('submit'));
      await t.pumpAndSettle();
    }

    expect(meter().empty, isTrue);
    await t.enterText(field('name'), '  ');
    await submit();
    expect(find.text('请输入名称'), findsOneWidget);
    expect(focused(t, const Key('create-name')), isTrue);

    await t.enterText(field('name'), '合成库');
    await submit();
    expect(find.text('请输入主密码'), findsOneWidget);
    expect(focused(t, const Key('create-password')), isTrue);
    api.strengthScore = 4;
    addTearDown(() => api.strengthScore = 2);
    await t.enterText(field('password'), 'x');
    await t.pumpAndSettle();
    expect(meter().empty, isFalse);
    expect(meter().score, 4);
    await t.enterText(field('confirm'), 'y');
    for (final name in ['password', 'confirm']) {
      await t.tap(find.byKey(Key('toggle-create-$name-visibility')));
      await t.pump();
    }
    await submit();
    expect(find.text('两次输入的主密码不一致'), findsOneWidget);
    expect(focused(t, const Key('create-confirm')), isTrue);
    expect(obscured('password'), isTrue);
    expect(obscured('confirm'), isTrue);
    expect(api.created, isEmpty);
    await t.enterText(field('confirm'), 'x');
    await t.pump();
    expect(find.text('两次输入的主密码不一致'), findsNothing);
    await t.enterText(field('password'), '');
    await t.pump();
    expect(meter().empty, isTrue);
  });

  testWidgets('新建：显示明文后提交，主密码与确认重新隐藏', (tester) async {
    await pump(tester, const []);
    stubSavePanel(tester, null);
    await tester.tap(find.byKey(const Key('create')));
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const Key('toggle-create-password-visibility')),
    );
    await tester.tap(find.byKey(const Key('toggle-create-confirm-visibility')));
    await tester.pumpAndSettle();
    bool obscured(String key) => tester
        .widget<TextField>(
          find.descendant(
            of: find.byKey(Key(key)),
            matching: find.byType(TextField),
          ),
        )
        .obscureText;
    expect(obscured('create-password'), isFalse);
    expect(obscured('create-confirm'), isFalse);

    await fillCreate(tester, open: false);
    expect(obscured('create-password'), isTrue);
    expect(obscured('create-confirm'), isTrue);
  });

  testWidgets('手机新建库显示校验反馈时保留输入与提交位置', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.reset);
    tester.platformDispatcher.textScaleFactorTestValue = 1.3;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await pump(tester, const []);
    stubSavePanel(tester, '/s/New.kdbx');
    await tester.tap(find.byKey(const Key('create')));
    await tester.pumpAndSettle();

    final name = find.byKey(const Key('create-name'));
    final submit = find.byKey(const Key('create-submit'));
    await tester.enterText(find.byKey(const Key('create-password')), 'pw');
    await tester.enterText(find.byKey(const Key('create-confirm')), 'other');
    await tester.ensureVisible(submit);
    await tester.pumpAndSettle();
    final fieldBefore = tester.getRect(name);
    final submitBefore = tester.getRect(submit);

    await tester.tap(submit);
    await tester.pumpAndSettle();
    expect(api.created, isEmpty);
    expect(tester.getRect(name), fieldBefore);
    expect(tester.getRect(submit).top, greaterThan(submitBefore.top));
    expect(submit.hitTestable(), findsOneWidget);
    final nameError = tester.getRect(find.text('请输入名称'));
    final locationLabel = tester.getRect(find.text('存储位置'));
    expect(locationLabel.top, greaterThan(nameError.bottom));
    final nameErrorGap = locationLabel.top - nameError.bottom;

    await tester.enterText(name, '合成库');
    await tester.ensureVisible(submit);
    await tester.tap(submit);
    await tester.pumpAndSettle();
    final confirmError = tester.getRect(find.text('两次输入的主密码不一致'));
    final keyFile = tester.getRect(find.byKey(const Key('create-key-file')));
    expect(keyFile.top - confirmError.bottom, closeTo(nameErrorGap, 1));
  });

  testWidgets('新建密码库字段紧凑无多余校验空白并采用统一字段间距', (tester) async {
    await pump(tester, const []);
    await tester.tap(find.byKey(const Key('create')));
    await tester.pumpAndSettle();
    final nameGroup = tester.getRect(
      find.ancestor(
        of: find.byKey(const Key('create-name')),
        matching: find.byType(KField),
      ),
    );
    final location = tester.getRect(find.byType(KCreateLocationField));
    final passwordGroup = tester.getRect(
      find.ancestor(
        of: find.byKey(const Key('create-password')),
        matching: find.byType(KField),
      ),
    );
    final confirmGroup = tester.getRect(
      find.ancestor(
        of: find.byKey(const Key('create-confirm')),
        matching: find.byType(KField),
      ),
    );
    expect(location.top - nameGroup.bottom, closeTo(KSpace.fieldGap, 1));
    expect(passwordGroup.top - location.bottom, closeTo(KSpace.fieldGap, 1));
    expect(
      confirmGroup.top - passwordGroup.bottom,
      closeTo(KSpace.fieldGap, 1),
    );
  });

  testWidgets('手机窄屏放大文字时无法找回提示可换行，仍可取消新建', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 740);
    addTearDown(tester.view.reset);
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await pump(tester, const []);
    await tester.tap(find.byKey(const Key('create')));
    await tester.pumpAndSettle();

    final notice = find.byKey(const Key('create-notice'));
    await tester.ensureVisible(notice);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    final cancel = find.byKey(const Key('create-cancel'));
    await tester.ensureVisible(cancel);
    await tester.pumpAndSettle();
    await tester.tap(cancel);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('create')), findsOneWidget);
    expect(api.created, isEmpty);
  });

  testWidgets('手机窄屏放大文字时可开启密钥文件并取消新建', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 740);
    addTearDown(tester.view.reset);
    tester.platformDispatcher.textScaleFactorTestValue = 1.3;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await pump(tester, const []);
    final create = find.byKey(const Key('create'));
    await tester.tap(create);
    await tester.pumpAndSettle();

    final keyFile = find.byKey(const Key('create-key-file'));
    final notice = find.byKey(const Key('create-notice'));
    String? reminder() => tester.widget<Text>(notice).data;
    expect(tester.widget<KSwitchRow>(keyFile).value, isFalse);
    expect(reminder(), '主密码无法找回，请妥善保管');
    await tester.ensureVisible(keyFile);
    await tester.tap(keyFile);
    await tester.pumpAndSettle();
    expect(tester.widget<KSwitchRow>(keyFile).value, isTrue);
    expect(reminder(), '主密码无法找回，请将密钥文件分开保管');
    await tester.ensureVisible(notice);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    final cancel = find.byKey(const Key('create-cancel'));
    await tester.ensureVisible(cancel);
    await tester.tap(cancel);
    await tester.pumpAndSettle();
    await tester.tap(find.text('放弃'));
    await tester.pumpAndSettle();
    await tester.tap(create);
    await tester.pumpAndSettle();
    expect(tester.widget<KSwitchRow>(keyFile).value, isFalse);
    expect(reminder(), '主密码无法找回，请妥善保管');
    expect(api.created, isEmpty);
  });

  for (final systemBack in [false, true]) {
    final action = systemBack ? '系统返回' : 'Escape';
    testWidgets('新建：$action 返回欢迎页，再打开时没有上次输入', (tester) async {
      if (systemBack) {
        debugDefaultTargetPlatformOverride = TargetPlatform.android;
        addTearDown(() => debugDefaultTargetPlatformOverride = null);
      }
      await pump(tester, const []);
      final create = find.byKey(const Key('create'));
      const name = Key('create-name');
      const master = Key('create-password');
      const confirmation = Key('create-confirm');
      await tester.tap(create);
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(name), '合成库');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump();
      expect(focused(tester, master), isTrue);
      await tester.enterText(find.byKey(master), 'synthetic creation fixture');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump();
      expect(focused(tester, confirmation), isTrue);
      await tester.enterText(
        find.byKey(confirmation),
        'synthetic creation fixture',
      );
      if (systemBack) {
        await tester.binding.handlePopRoute();
      } else {
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      }
      await tester.pumpAndSettle();
      await tester.tap(find.text('放弃'));
      await tester.pumpAndSettle();
      expect(create.hitTestable(), findsOneWidget);
      expect(api.created, isEmpty);

      await tester.tap(create);
      await tester.pumpAndSettle();
      for (final field in [name, master, confirmation]) {
        final input = find.descendant(
          of: find.byKey(field),
          matching: find.byType(EditableText),
        );
        expect(
          tester.widget<EditableText>(input).controller.text.isEmpty,
          isTrue,
        );
      }
    });
  }

  testWidgets('新建：选好位置后提交，成功后回到解锁并预选新库', (tester) async {
    await pump(tester, const []);
    api.localCreateReply = (name, _) {
      api.created.add(('grant-new', name));
      const row = VaultSummary(
        sourceKind: VaultSourceKindView.local,
        id: 'created',
        displayName: 'New',
        fileName: 'New.kdbx',
        directory: '/synthetic',
        readOnly: false,
        canRevealInFileManager: true,
      );
      api.recent = [...api.recent, row];
      api.startup = row.id;
      return CommandResultView(
        stateSeq: BigInt.zero,
        changed: true,
        events: const [EventView.created()],
      );
    };
    addTearDown(() => api.localCreateReply = null);
    await fillCreate(tester);
    expect(api.created, [('grant-new', 'New')]);
    expect(find.byKey(const Key('create-submit')), findsNothing);
    await tester.enterText(find.byKey(const Key('password')), 'pw');
    await tester.tap(find.byKey(const Key('unlock')));
    await tester.pumpAndSettle();
    expect(api.submitted(AccessIntentKind.unlockWithPassword), ['created']);
  });

  testWidgets('首次打开没有库：只给打开入口，不给解锁和选库', (tester) async {
    await pump(tester, const []);
    expect(find.byKey(const Key('open')), findsOneWidget);
    expect(find.byKey(const Key('unlock')), findsNothing);
    expect(find.byKey(const Key('vault-trigger')), findsNothing);
  });

  testWidgets('应用不显示 DEBUG 角标，标题为 Keeva（老版与 H5 均无角标）', (tester) async {
    await pump(tester, [_v('a')]);
    await tester.pumpWidget(const SizedBox());
    const platform = PlatformChannel();
    await tester.pumpWidget(
      KeevaApp(host: testHost(platform), platform: platform),
    );
    await tester.pumpAndSettle();
    final app = tester.widget<MaterialApp>(find.byType(MaterialApp));
    expect(app.debugShowCheckedModeBanner, isFalse);
    expect(app.title, 'Keeva');
  });

  testWidgets('设置窗口通知后，主窗口重读外观及唤醒时刻', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    api.quick = false;
    await pump(tester, [_v('a')]);
    await tester.pumpWidget(const SizedBox());
    const platform = PlatformChannel();
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('keeva/ui'),
      (_) async => null,
    );
    final appHost = EffectHost(platform);
    addTearDown(appHost.dispose);
    addTearDown(() {
      api.settingsStyle = ColorStyleView.ocean;
      api.settingsMode = AppearanceModeView.system;
      api.settingsMaterial = SurfaceMaterialView.liquid;
      api.settingsPack = IconPackView.mingcute;
      api.quick = false;
    });
    await tester.pumpWidget(KeevaApp(host: appHost, platform: platform));
    await tester.pumpAndSettle();
    final before = api.reschedules;
    final initialSyncs = api.appearanceSyncs;

    Future<void> notify() async {
      await appHost.notifyChanged();
      await tester.pumpAndSettle();
    }

    const darkPalettes = {
      ColorStyleView.ocean: KColors.dark,
      ColorStyleView.violet: KColors.violetDark,
      ColorStyleView.emerald: KColors.emeraldDark,
      ColorStyleView.terracotta: KColors.terracottaDark,
      ColorStyleView.amber: KColors.amberDark,
      ColorStyleView.berry: KColors.berryDark,
    };
    api.settingsMode = AppearanceModeView.dark;
    for (final MapEntry(key: style, value: colors) in darkPalettes.entries) {
      api.settingsStyle = style;
      await notify();

      final context = tester.element(find.byType(Scaffold).first);
      expect(Theme.of(context).brightness, Brightness.dark);
      expect(KeevaTokens.of(context).colors, same(colors), reason: style.name);
    }
    api.settingsMaterial = SurfaceMaterialView.standard;
    await notify();
    KeevaTokens tokens() =>
        KeevaTokens.of(tester.element(find.byType(Scaffold).first));
    expect(tokens().surfaceMaterial, KSurfaceMaterial.standard);
    for (final (pack, expected) in [
      (IconPackView.solar, KIconPack.solar),
      (IconPackView.phosphor, KIconPack.phosphor),
      (IconPackView.hugeicons, KIconPack.hugeicons),
      (IconPackView.mingcute, KIconPack.mingcute),
    ]) {
      api.settingsPack = pack;
      await notify();
      expect(tokens().iconPack, expected);
      expect(tokens().surfaceMaterial, KSurfaceMaterial.standard);
    }
    expect(api.reschedules, before);
    // Six palette changes, one material change, and four icon pack changes.
    expect(api.appearanceSyncs - initialSyncs, 11);
    expect(find.byKey(const Key('quick-unlock')), findsNothing);

    api.quick = true;
    await notify();
    expect(api.appearanceSyncs - initialSyncs, 11);
    expect(find.byKey(const Key('quick-unlock')), findsOneWidget);
    api
      ..paused = true
      ..fail(AccessIssueKind.requiresPassword);
    await notify();
    expect(find.byType(KStatusToast), findsOneWidget);
    await tester.pump(KDurations.errorToast);
    await tester.pumpAndSettle();
    await notify();
    expect(find.byType(KStatusToast), findsNothing);
    expect(
      tester.widget<KButton>(find.byKey(const Key('quick-unlock'))).onPressed,
      isNull,
    );
  });

  testWidgets('独立设置宿主不重复订阅 fileDrops', (tester) async {
    const platform = _SystemEventPlatform();
    final primary = EffectHost(platform, observeSystemEvents: false);
    final settings = EffectHost(
      platform,
      windowId: 'settings',
      observeSystemEvents: false,
      observeFileDrops: false,
    );
    addTearDown(() {
      settings.dispose();
      primary.dispose();
    });

    await tester.pump();
    expect(settings.windowId, 'settings');
  });

  for (final hasRecent in [false, true]) {
    final page = hasRecent ? '解锁' : '欢迎';
    testWidgets('$page页使用未解锁背景', (tester) async {
      await pump(tester, [if (hasRecent) _v('a')]);
      final action = find.byKey(Key(hasRecent ? 'unlock' : 'create'));
      expect(
        find.ancestor(of: action, matching: find.byType(KAmbientCanvas)),
        findsOneWidget,
      );
    });
  }

  testWidgets('从共享菜单表面可选择最近的密码库', (tester) async {
    await pump(tester, [_v('a'), _v('b')]);
    await tester.tap(find.byKey(const Key('vault-trigger')));
    await tester.pumpAndSettle();
    final menu = find.byWidgetPredicate(
      (w) => w is KGlassSurface && w.kind == KGlassKind.menu,
    );
    await tester.tap(
      find.descendant(of: menu, matching: find.byKey(const Key('recent-b'))),
    );
    await tester.pumpAndSettle();
    expect(api.submitted(AccessIntentKind.selectRecent), ['b']);
    expect(menu, findsNothing);
  });

  testWidgets('启动恢复：读文件期间显示加载，不给解锁', (tester) async {
    api
      ..recent = [_v('a')]
      ..startup = 'a'
      ..phase = AccessPhase.restoring;
    tester.binding.defaultBinaryMessenger.setMockStreamHandler(
      const EventChannel('keeva/ui/events'),
      MockStreamHandler.inline(onListen: (_, _) {}),
    );
    const platform = PlatformChannel();
    await tester.pumpWidget(
      MaterialApp(
        theme: keevaTheme(brightness: Brightness.light),
        builder: (context, child) => KFocusVisibility(child: child!),
        home: AppShell(host: testHost(platform), platform: platform),
      ),
    );
    // 首帧：Rust 读文件的结果还没交回。
    expect(find.byKey(const Key('splash')), findsOneWidget);
    expect(find.byKey(const Key('unlock')), findsNothing);
    api.phase = AccessPhase.locked;
    await tester.pumpWidget(const SizedBox());
    await pump(tester, [_v('a')]);
    expect(find.byKey(const Key('splash')), findsNothing);
    api.startup = null;
  });

  testWidgets('启动恢复：读完进入解锁', (tester) async {
    api.startup = 'a';
    await pump(tester, [_v('a')]);
    expect(find.byKey(const Key('restoring')), findsNothing);
    expect(find.byKey(const Key('unlock')), findsOneWidget);
    api.startup = null;
  });

  testWidgets('解锁中：显示进度，禁用密码框和库切换', (tester) async {
    api.hang = true;
    await pump(tester, [_v('a')]);
    await tester.enterText(find.byKey(const Key('password')), 'x');
    await tester.tap(find.byKey(const Key('unlock')));
    await tester.pump();
    expect(
      find.descendant(
        of: find.byKey(const Key('unlock')),
        matching: find.byType(CircularProgressIndicator),
      ),
      findsOneWidget,
    );
    expect(
      tester
          .widget<TextField>(
            find.descendant(
              of: find.byKey(const Key('password')),
              matching: find.byType(TextField),
            ),
          )
          .enabled,
      isFalse,
    );
    expect(
      tester
          .widget<KSelectionTrigger>(find.byKey(const Key('vault-trigger')))
          .onPressed,
      isNull,
    );
    api.hang = false;
  });

  testWidgets('解锁时文件失效：浮动提示，不报成密码错误', (tester) async {
    api.unlockError = OpenErrorView.notFound;
    await pump(tester, [_v('a')]);
    await tester.enterText(find.byKey(const Key('password')), 'x');
    await tester.tap(find.byKey(const Key('unlock')));
    await tester.pumpAndSettle();
    expect(find.byType(KStatusToast), findsOneWidget);
    expect(
      find.text(errorText(OpenErrorView.wrongPassword)),
      findsNothing,
      reason: '文件失效不报成密码错误',
    );
    api.unlockError = OpenErrorView.wrongPassword;
  });

  testWidgets('手机解锁失败与自动锁定在底部报告，避开键盘', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    tester.view.devicePixelRatio = 1;
    const height = 844.0;
    const keyboard = 300.0;
    tester.view.physicalSize = const Size(390, height);
    tester.view.padding = const FakeViewPadding(top: 44);
    tester.view.viewInsets = const FakeViewPadding(bottom: keyboard);
    addTearDown(tester.view.reset);
    api.unlockError = OpenErrorView.notFound;
    addTearDown(() => api.unlockError = OpenErrorView.wrongPassword);
    await pump(tester, [_v('a')]);
    await tester.enterText(find.byKey(const Key('password')), 'x');
    final unlock = find.byKey(const Key('unlock'));
    await tester.ensureVisible(unlock);
    await tester.tap(unlock);
    await tester.pumpAndSettle();

    final toast = find.byKey(const Key('k-toast'));
    expect(
      tester.getRect(toast).bottom,
      closeTo(height - keyboard - KSpace.lg, 1),
    );
    await host.run(
      CommandResultView(
        stateSeq: BigInt.zero,
        changed: true,
        events: [EventView.locked(reason: LockReasonView.idle)],
      ),
    );
    await tester.pumpAndSettle();
    expect(
      tester.getRect(toast).bottom,
      closeTo(height - keyboard - KSpace.lg, 1),
    );
  });

  testWidgets('空密码：Rust 返回字段错误，焦点留在密码框', (tester) async {
    await pump(tester, [_v('a')]);
    await tester.tap(find.byKey(const Key('unlock')));
    await tester.pump();
    expect(api.submitted(AccessIntentKind.unlockWithPassword), ['a']);
    expect(focused(tester, const Key('password')), isTrue);
  });

  testWidgets('凭据不匹配：原位报错，重新输入后清除', (tester) async {
    await pump(tester, [_v('a')]);
    expect(find.text(errorText(OpenErrorView.wrongPassword)), findsNothing);
    await tester.enterText(find.byKey(const Key('password')), 'x');
    await tester.tap(find.byKey(const Key('unlock')));
    await tester.pumpAndSettle();
    expect(find.text(errorText(OpenErrorView.wrongPassword)), findsOneWidget);
    await tester.enterText(find.byKey(const Key('password')), 'y');
    await tester.pumpAndSettle();
    expect(find.text(errorText(OpenErrorView.wrongPassword)), findsNothing);
  });

  testWidgets('浮动提示前带信息图标（H5 notice icon(info)）', (tester) async {
    await pump(tester, [_v('a')]);
    final context = tester.element(find.byKey(const Key('unlock')));
    showToast(context, '当前密码库已无法访问。');
    await tester.pump();
    final bar = find.byType(KStatusToast);
    expect(
      find.descendant(of: bar, matching: commandGlyph(Glyph.info)),
      findsOneWidget,
    );
    expect(
      find.descendant(of: bar, matching: find.text('当前密码库已无法访问。')),
      findsOneWidget,
    );
  });

  testWidgets('选库按钮收起和展开使用配对颜色', (tester) async {
    await pump(tester, [_v('a')]);
    final trigger = find.byKey(const Key('vault-trigger'));
    final colors = KeevaTokens.of(tester.element(trigger)).colors;
    Color? ink() => tester
        .widget<Text>(find.byKey(const Key('selected-vault')))
        .style
        ?.color;
    expect(ink(), colors.onSurface);
    await tester.tap(trigger);
    await tester.pumpAndSettle();
    expect(ink(), colors.onPrimaryContainer);
  });

  testWidgets('库多时菜单只滚动列表，底部操作始终可见（H5 .recent-list / .menu-actions）', (
    tester,
  ) async {
    await pump(tester, [for (var i = 0; i < 12; i++) _v('v$i')]);
    await tester.tap(find.byKey(const Key('vault-trigger')));
    await tester.pumpAndSettle();
    final view = tester.view.physicalSize / tester.view.devicePixelRatio;
    for (final k in ['open', 'create-menu', 'recent-count']) {
      final r = tester.getRect(find.byKey(Key(k)));
      expect(r.bottom <= view.height && r.top >= 0, isTrue, reason: k);
      expect(find.byKey(Key(k)).hitTestable(), findsOneWidget, reason: k);
    }
    // 滚动列表后，底部操作位置不变。
    final before = tester.getRect(find.byKey(const Key('open')));
    await tester.drag(
      find.byKey(const Key('recent-list')),
      const Offset(0, -200),
    );
    await tester.pumpAndSettle();
    expect(tester.getRect(find.byKey(const Key('open'))), before);
    expect(find.byKey(const Key('open')).hitTestable(), findsOneWidget);
  });

  testWidgets('1036×690 窗口四个库时每行都完整落在列表可视区内（H5 .window recent）', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1036, 690);
    addTearDown(tester.view.reset);
    await pump(tester, [for (var i = 0; i < 4; i++) _v('v$i')]);
    await tester.tap(find.byKey(const Key('vault-trigger')));
    await tester.pumpAndSettle();
    final list = tester.getRect(find.byKey(const Key('recent-list')));
    for (var i = 0; i < 4; i++) {
      final r = tester.getRect(find.byKey(Key('recent-v$i')));
      expect(
        r.top >= list.top - 0.5 && r.bottom <= list.bottom + 0.5,
        isTrue,
        reason: 'recent-v$i $r 不在 $list 内',
      );
    }
  });

  testWidgets('解锁中密码框呈禁用样式：无焦点描边，底色 navigation（H5 .field input:disabled）', (
    tester,
  ) async {
    api.hang = true;
    addTearDown(() => api.hang = false);
    await pump(tester, [_v('a')]);
    await tester.enterText(find.byKey(const Key('password')), 'x');
    await tester.tap(find.byKey(const Key('unlock')));
    await tester.pump();
    final c = KUi.of(tester.element(find.byKey(const Key('password')))).colors;
    final surface = find.descendant(
      of: find.byKey(const Key('password')),
      matching: find.byKey(const Key('k-input-surface')),
    );
    final box = tester.widget<Container>(surface).decoration! as BoxDecoration;
    // 禁用：底色 containerHigh（H5 navigation），描边保持常态 1px，无焦点描边。
    expect(box.color, c.containerHigh);
    final border = box.border! as Border;
    expect(border.top.color, c.outline);
    expect(border.top.width, KStroke.border);
  });

  testWidgets('提交解锁即清空密码框（H5 submit 清空 value），错误提示保留', (tester) async {
    await pump(tester, [_v('a')]);
    await tester.enterText(find.byKey(const Key('password')), 'secret');
    await tester.tap(find.byKey(const Key('unlock')));
    await tester.pumpAndSettle();
    final field = tester.widget<TextField>(
      find.descendant(
        of: find.byKey(const Key('password')),
        matching: find.byType(TextField),
      ),
    );
    expect(field.controller!.text, isEmpty);
    expect(find.text(errorText(OpenErrorView.wrongPassword)), findsOneWidget);
    expect(find.text(errorText(OpenErrorView.wrongPassword)), findsOneWidget);
  });

  testWidgets('ⓘ 打开库信息浮层：文件、目录、版本，可关闭', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1280, 800);
    addTearDown(tester.view.reset);
    await pump(tester, [_v('a'), _v('b')]);
    final vaultMark = find.byWidgetPredicate(
      (w) => w is IdentityGlyphIcon && w.glyph == IdentityGlyph.vault,
    );
    final trigger = find.byKey(const Key('vault-trigger'));
    expect(find.descendant(of: trigger, matching: vaultMark), findsOneWidget);
    await tester.tap(trigger);
    await tester.pumpAndSettle();
    expect(
      find.byWidgetPredicate(
        (w) => w is KTooltip && w.message == 'Vault a的密码库信息',
      ),
      findsOneWidget,
    );
    final panel = find.byKey(const Key('vault-info-panel'));
    expect(panel, findsNothing);
    final menu = tester.getRect(
      find.byWidgetPredicate(
        (widget) => widget is KGlassSurface && widget.kind == KGlassKind.menu,
      ),
    );

    await tester.tap(find.byKey(const Key('info-a')));
    await tester.pumpAndSettle();
    expect(find.descendant(of: panel, matching: vaultMark), findsNothing);
    expect(find.byKey(const Key('vault-info-close')), findsNothing);
    expect(
      tester.getRect(panel).left,
      closeTo(menu.right + KPopover.anchorGap, 1),
    );
    for (final t in ['a.kdbx', '~/Documents', 'KDBX 4.1']) {
      expect(
        find.descendant(of: panel, matching: find.text(t)),
        findsOneWidget,
      );
    }

    // 桌面浮层没有关闭按钮，Esc 关闭。
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(panel, findsNothing);

    // 再点同一个 ⓘ 关闭。
    await tester.tap(find.byKey(const Key('info-a')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('info-a')));
    await tester.pumpAndSettle();
    expect(panel, findsNothing);

    // Esc 只关浮层，菜单仍开着。
    await tester.tap(find.byKey(const Key('info-b')));
    await tester.pumpAndSettle();
    expect(panel, findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(panel, findsNothing);
    expect(find.byKey(const Key('recent-a')), findsOneWidget);
  });

  for (final platform in [TargetPlatform.macOS, TargetPlatform.windows]) {
    testWidgets('$platform 文件管理器入口仍将意图交给 Rust', (tester) async {
      debugDefaultTargetPlatformOverride = platform;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      await pump(tester, [_v('a'), _v('b')]);
      await tester.tap(find.byKey(const Key('vault-trigger')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('info-b')));
      await tester.pumpAndSettle();
      expect(find.text(fileManagerRevealLabel(platform)), findsOneWidget);
      await tester.tap(find.byKey(const Key('vault-info-reveal')));
      await tester.pumpAndSettle();
      expect(api.submitted(AccessIntentKind.revealRecent), ['b']);
      expect(find.byKey(const Key('vault-info-panel')), findsNothing);
    });
  }

  testWidgets('Android ⓘ 面板隐藏桌面显示入口，且空目录不展示目录行', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final noDir = VaultSummary(
      sourceKind: VaultSourceKindView.local,
      id: 'b',
      displayName: 'Vault b',
      fileName: 'b.kdbx',
      directory: '',
      kdbxMinor: 1,
      readOnly: false,
      canRevealInFileManager: true,
    );
    await pump(tester, [_v('a'), noDir]);
    await tester.tap(find.byKey(const Key('vault-trigger')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('info-b')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('vault-info-panel')), findsOneWidget);
    expect(find.byKey(const Key('vault-info-reveal')), findsNothing);
    expect(find.text('所在文件夹'), findsNothing);
  });

  testWidgets('拖入文件：签发引用后把检查意图交给 Rust', (tester) async {
    await pump(tester, [_v('a')]);
    final calls = <MethodCall>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('keeva/ui'),
      (call) async {
        calls.add(call);
        if (call.method == 'createReference') {
          return {
            'reference': 'ref-drop',
            'path': '/syn/drop.kdbx',
            'writable': false,
          };
        }
        return null;
      },
    );
    await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
      'keeva/ui/events',
      const StandardMethodCodec().encodeSuccessEnvelope({
        'event': 'fileDropped',
        'handle': 'h1',
        'path': '/syn/drop.kdbx',
      }),
      (_) {},
    );
    await tester.pumpAndSettle();
    expect(calls.where((c) => c.method == 'createReference'), isEmpty);
    expect(api.drops, ['h1']);
  });

  testWidgets('ⓘ 版本未知时标为未知', (tester) async {
    await pump(tester, [
      const VaultSummary(
        sourceKind: VaultSourceKindView.local,
        id: 'u',
        displayName: 'Vault u',
        fileName: 'u.kdbx',
        directory: '~/Documents',
        unavailableReason: UnavailableReasonView.unreadable,
        readOnly: false,
        canRevealInFileManager: false,
      ),
    ]);
    await tester.tap(find.byKey(const Key('vault-trigger')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('info-u')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('vault-info-version-unknown')), findsOneWidget);
  });

  bool hasFocus(WidgetTester tester, Key key) {
    final focus = FocusManager.instance.primaryFocus;
    final el = find.byKey(key).evaluate().single;
    var found = false;
    void visit(Element e) {
      if (found) return;
      if (e is StatefulElement &&
          e.widget is Focus &&
          (e.state as dynamic).focusNode == focus) {
        found = true;
        return;
      }
      e.visitChildren(visit);
    }

    visit(el);
    return found;
  }

  testWidgets('最近菜单键盘：焦点落在当前库，方向键移动，Esc 关闭并还焦点', (tester) async {
    await pump(tester, [_v('a'), _v('b'), _v('c')]);
    await tester.tap(find.byKey(const Key('vault-trigger')));
    await tester.pumpAndSettle();
    expect(hasFocus(tester, const Key('recent-a')), isTrue, reason: '打开落在当前库');
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    expect(hasFocus(tester, const Key('recent-b')), isTrue, reason: '↓');
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pump();
    expect(hasFocus(tester, const Key('recent-a')), isTrue, reason: '↑');
    await tester.sendKeyEvent(LogicalKeyboardKey.end);
    await tester.pump();
    expect(hasFocus(tester, const Key('create-menu')), isTrue, reason: 'End');
    await tester.sendKeyEvent(LogicalKeyboardKey.home);
    await tester.pump();
    expect(hasFocus(tester, const Key('recent-a')), isTrue, reason: 'Home');
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('recent-a')), findsNothing);
    expect(
      hasFocus(tester, const Key('vault-trigger')),
      isTrue,
      reason: 'Esc 还焦点',
    );
  });

  testWidgets('最近菜单焦点框：键盘焦点显示 2px 内描边，指针操作不显示（H5 :focus-visible）', (
    tester,
  ) async {
    // 焦点框画在整行（recent-*）上，按钮自身不描边。
    BorderSide side(Key key) {
      final ring = find.descendant(
        of: find.byKey(key),
        matching: find.byKey(const Key('k-focus-ring')),
      );
      if (ring.evaluate().isEmpty) return BorderSide.none;
      final d = tester.widget<DecoratedBox>(ring.first).decoration;
      return ((d as BoxDecoration).border! as Border).top;
    }

    addTearDown(
      () => FocusManager.instance.highlightStrategy =
          FocusHighlightStrategy.automatic,
    );
    FocusManager.instance.highlightStrategy =
        FocusHighlightStrategy.alwaysTouch;
    await pump(tester, [_v('a'), _v('b')]);
    await tester.tap(find.byKey(const Key('vault-trigger')));
    await tester.pumpAndSettle();
    expect(hasFocus(tester, const Key('recent-a')), isTrue);
    expect(side(const Key('recent-a')), BorderSide.none, reason: '指针不显示');

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    FocusManager.instance.highlightStrategy =
        FocusHighlightStrategy.alwaysTraditional;
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    await tester.pump();
    expect(hasFocus(tester, const Key('recent-a')), isTrue);
    expect(side(const Key('recent-a')).width, 2, reason: '键盘焦点 2px');
    expect(side(const Key('recent-b')), BorderSide.none, reason: '未聚焦行无框');
  });

  testWidgets('最近菜单：点外部关闭', (tester) async {
    await pump(tester, [_v('a'), _v('b')]);
    await tester.tap(find.byKey(const Key('vault-trigger')));
    await tester.pumpAndSettle();
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('recent-a')), findsNothing);
  });

  testWidgets('最近列表头部显示个数', (tester) async {
    await pump(tester, [_v('a'), _v('b')]);
    await tester.tap(find.byKey(const Key('vault-trigger')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('recent-count')), findsOneWidget);
  });

  testWidgets('快速解锁：未配置不显示按钮', (tester) async {
    await pump(tester, [_v('a')]);
    expect(find.byKey(const Key('quick-unlock')), findsNothing);
  });

  testWidgets('快速解锁：已配置自动提交一次，取消后保留主密码与手动快速解锁入口', (tester) async {
    api
      ..quick = true
      ..autoQuickUnlockReady = true
      ..onTryAutoQuickUnlock = (_) {
        api.autoQuickUnlockReady = false;
        return CommandResultView(
          stateSeq: BigInt.zero,
          changed: true,
          events: [],
        );
      };
    addTearDown(() {
      api
        ..quick = false
        ..autoQuickUnlockReady = false
        ..onTryAutoQuickUnlock = null;
    });
    await pump(tester, [_v('a')], settle: false);
    expect(api.autoQuickUnlockTries.length, 1);
    // 取消由 Rust 投影交回 locked，不因重建再次自动提交。
    api
      ..phase = AccessPhase.locked
      ..autoQuickUnlockReady = false
      ..fail(AccessIssueKind.quick, quickError: QuickUnlockErrorView.cancelled);
    await host.notifyChanged();
    await tester.pump();
    await tester.pump();
    expect(api.autoQuickUnlockTries.length, 1);
    final quickUnlock = find.byKey(const Key('quick-unlock'));
    expect(
      find.descendant(
        of: quickUnlock,
        matching: commandGlyph(Glyph.fingerprint),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(of: quickUnlock, matching: find.byType(Icon)),
      findsNothing,
    );
    expect(find.byKey(const Key('password')), findsOneWidget);
    await tester.tap(quickUnlock);
    // 解锁中转圈持续到 Rust 交回事件；假 API 不交回，只推进一帧。
    await tester.pump();
    // 不走主密码解锁；读 Keychain 与解锁由 Rust 决定。
    expect(api.submitted(AccessIntentKind.quickUnlock), ['a']);
    expect(api.submitted(AccessIntentKind.unlockWithPassword), isEmpty);
    // 进行中不能重复提交。
    final button = tester.widget<KButton>(
      find.byKey(const Key('quick-unlock')),
    );
    expect(button.onPressed, isNull);
  });

  testWidgets('当前库失效：Rust 给出重试时可重试，提交重试意图', (tester) async {
    api.recovery = const [AccessIntentKind.retry];
    addTearDown(() => api.recovery = const [AccessIntentKind.retry]);
    await pump(tester, [_v('a', unavailable: true)]);
    await tester.tap(find.byKey(const Key('retry')));
    await tester.pumpAndSettle();
    expect(api.submitted(AccessIntentKind.retry), ['a']);
  });

  void expectUnlockFormHidden() {
    for (final key in [
      'password',
      'unlock',
      'choose-key-file',
      'quick-unlock',
    ]) {
      expect(find.byKey(Key(key)), findsNothing);
    }
  }

  testWidgets('当前库失效且没有重试动作：重新选择是主按钮', (tester) async {
    api.recovery = const [];
    addTearDown(() => api.recovery = const [AccessIntentKind.retry]);
    await pump(tester, [_v('a', unavailable: true)]);
    expectUnlockFormHidden();
    final reselect = find.byKey(const Key('reselect'));
    expect(tester.widget<KButton>(reselect).kind, KButtonKind.primary);
    await tester.tap(reselect);
    await tester.pumpAndSettle();
    expect(api.intents, isEmpty);
    expect(find.byKey(const Key('remote-manager')), findsOneWidget);
    await tester.tap(find.byKey(const Key('open-local-file')));
    await tester.pumpAndSettle();
    expect(api.intents.map((intent) => (intent.kind, intent.id)), [
      (AccessIntentKind.openFile, null),
    ]);
  });

  // 比较恢复按钮的纵向位置。
  List<String> recoveryOrder(WidgetTester tester) {
    final keys = ['retry', 'reauthorize', 'reselect'];
    final shown = [
      for (final k in keys)
        if (find.byKey(Key(k)).evaluate().isNotEmpty) k,
    ];
    shown.sort(
      (a, b) => tester
          .getRect(find.byKey(Key(a)))
          .top
          .compareTo(tester.getRect(find.byKey(Key(b))).top),
    );
    return shown;
  }

  testWidgets('权限恢复页允许切换库，随后恢复主密码输入', (tester) async {
    api.recovery = const [AccessIntentKind.reauthorize];
    addTearDown(() => api.recovery = const [AccessIntentKind.retry]);
    api.quick = true;
    addTearDown(() => api.quick = false);
    await pump(tester, [
      _v('a', reason: UnavailableReasonView.permissionDenied),
      _v('b'),
    ]);
    expect(find.text('需要文件访问权限'), findsOneWidget);
    expect(find.text('Keeva 无权读取此密码库'), findsOneWidget);
    expect(find.text('a.kdbx'), findsOneWidget);
    expectUnlockFormHidden();
    expect(recoveryOrder(tester), ['reauthorize']);
    await tester.tap(find.byKey(const Key('vault-trigger')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('recent-b')));
    await tester.pumpAndSettle();
    expect(api.submitted(AccessIntentKind.selectRecent), ['b']);
    expect(focused(tester, const Key('password')), isTrue);
    expect(find.byKey(const Key('quick-unlock')).hitTestable(), findsOneWidget);
  });

  testWidgets('找不到文件：显示重试，顺序与 Rust 一致', (tester) async {
    api.recovery = const [AccessIntentKind.retry];
    addTearDown(() => api.recovery = const [AccessIntentKind.retry]);
    await pump(tester, [
      _v('a', unavailable: true, reason: UnavailableReasonView.notFound),
    ]);
    expect(find.byKey(const Key('reauthorize')), findsNothing);
    expect(recoveryOrder(tester), ['retry', 'reselect']);
    expect(find.text('找不到密码库文件'), findsOneWidget);
    expect(find.text('原文件可能已移动或删除'), findsOneWidget);
    expectUnlockFormHidden();
  });

  testWidgets('文件无法读取：显示原因和恢复操作，不显示解锁表单', (tester) async {
    await pump(tester, [_v('a', unavailable: true)]);
    expect(find.text('无法读取密码库'), findsOneWidget);
    expect(find.text('请检查文件位置或连接状态'), findsOneWidget);
    expectUnlockFormHidden();
  });

  for (final inSettings in [false, true]) {
    testWidgets('已锁定时收到系统锁屏，销毁未提交的密码草稿（设置开启 $inSettings）', (tester) async {
      await pump(tester, [_v('a')]);
      final field = find.byKey(const Key('password'));
      await tester.enterText(field, 'local draft');
      if (inSettings) {
        final settings = find.byKey(const Key('app-settings'));
        expect(
          find.descendant(of: settings, matching: commandGlyph(Glyph.settings)),
          findsOneWidget,
        );
        expect(
          find.descendant(of: settings, matching: find.byType(Icon)),
          findsNothing,
        );
        await tester.tap(settings);
        await tester.pumpAndSettle();
      }
      await host.run(
        CommandResultView(
          stateSeq: BigInt.zero,
          changed: false,
          events: [EventView.locked(reason: LockReasonView.screenLocked)],
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('settings-return')), findsNothing);
      final editable = tester.widget<EditableText>(
        find.descendant(of: field, matching: find.byType(EditableText)),
      );
      expect(editable.controller.text.isEmpty, isTrue);
      expect(
        tester.widget<Text>(find.byKey(const Key('selected-vault'))).data,
        'Vault a',
      );
    });
  }

  for (final (reason, text) in const [
    (LockReasonView.idle, '闲置已自动锁定'),
    (LockReasonView.screenLocked, '锁屏已自动锁定'),
    (LockReasonView.sleep, '睡眠已自动锁定'),
  ]) {
    testWidgets('自动锁定提示原因：$reason', (tester) async {
      await pump(tester, [_v('a')]);
      await host.run(
        CommandResultView(
          stateSeq: BigInt.zero,
          changed: true,
          events: [EventView.locked(reason: reason)],
        ),
      );
      await tester.pump();
      expect(
        find.descendant(
          of: find.byType(KStatusToast),
          matching: find.text(text),
        ),
        findsOneWidget,
      );
    });
  }

  for (final reason in const [LockReasonView.manual, LockReasonView.switched]) {
    testWidgets('手动锁定与切库不提示：$reason', (tester) async {
      await pump(tester, [_v('a')]);
      await host.run(
        CommandResultView(
          stateSeq: BigInt.zero,
          changed: true,
          events: [EventView.locked(reason: reason)],
        ),
      );
      await tester.pump();
      expect(find.byType(KStatusToast), findsNothing);
    });
  }

  testWidgets("只读库：最近列表标「只读」，仍可解锁", (tester) async {
    await pump(tester, [_v("a"), _v("b", readOnly: true)]);
    await tester.tap(find.byKey(const Key("vault-trigger")));
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: find.byKey(const Key("recent-b")),
        matching: find.text("只读"),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byKey(const Key("recent-a")),
        matching: find.text("只读"),
      ),
      findsNothing,
      reason: "可编辑不额外标状态",
    );
  });

  testWidgets("当前库只读：显示只读状态与选中高亮且不显示打勾（H5 row-status）", (tester) async {
    await pump(tester, [_v("a", readOnly: true)]);
    await tester.tap(find.byKey(const Key("vault-trigger")));
    await tester.pumpAndSettle();
    final row = find.byKey(const Key("recent-a"));
    expect(find.descendant(of: row, matching: find.text("只读")), findsOneWidget);
    expect(tester.widget<KMenuRow>(row).selected, isTrue);
    expect(
      find.descendant(of: row, matching: commandGlyph(Glyph.check)),
      findsNothing,
    );
  });

  testWidgets("当前库失效：最近列表标「不可用」与选中高亮且不显示打勾", (tester) async {
    await pump(tester, [_v("a", unavailable: true)]);
    await tester.tap(find.byKey(const Key("vault-trigger")));
    await tester.pumpAndSettle();
    final row = find.byKey(const Key("recent-a"));
    expect(
      find.descendant(of: row, matching: find.text("不可用")),
      findsOneWidget,
    );
    expect(tester.widget<KMenuRow>(row).selected, isTrue);
    expect(
      find.descendant(of: row, matching: commandGlyph(Glyph.check)),
      findsNothing,
    );
  });

  testWidgets("窄屏 ≤560：控件与最近行为 44 触控高度（H5 @media 560）", (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await pump(tester, [_v("a"), _v("b")]);
    double h(String key) => tester.getSize(find.byKey(Key(key))).height;
    expect(h("unlock"), greaterThanOrEqualTo(44));
    expect(h("password"), greaterThanOrEqualTo(44));
    expect(h("vault-trigger"), greaterThanOrEqualTo(44));
    await tester.tap(find.byKey(const Key("vault-trigger")));
    await tester.pumpAndSettle();
    expect(h("recent-b"), greaterThanOrEqualTo(44));
    expect(h("info-b"), greaterThanOrEqualTo(44));
  });

  testWidgets("窄屏 ≤560：表单左右留 16（H5 .window padding 32px 16px）", (tester) async {
    tester.view.physicalSize = const Size(340, 760);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await pump(tester, [_v("a")]);
    final r = tester.getRect(find.byKey(const Key("password")));
    expect(r.left, greaterThanOrEqualTo(16));
    expect(340 - r.right, greaterThanOrEqualTo(16));
  });

  Color? recentRowColor(WidgetTester tester, String id) {
    final row = find.byKey(Key('recent-$id'));
    final surface = find
        .descendant(
          of: row,
          matching: find.byKey(const Key('k-action-surface')),
        )
        .first;
    final surfaceColor =
        (tester.widget<DecoratedBox>(surface).decoration as BoxDecoration)
            .color;
    if (surfaceColor != null && surfaceColor.a > 0) return surfaceColor;
    final outer = find
        .descendant(of: row, matching: find.byType(DecoratedBox))
        .first;
    final outerDec = tester.widget<DecoratedBox>(outer).decoration;
    return outerDec is BoxDecoration ? outerDec.color : surfaceColor;
  }

  testWidgets('最近库仅徽标使用身份色，当前行保留选中色', (tester) async {
    await pump(tester, [_v('a'), _v('b'), _v('c')]);
    await tester.tap(find.byKey(const Key('vault-trigger')));
    await tester.pumpAndSettle();
    final colors = KeevaTokens.of(
      tester.element(find.byKey(const Key('recent-a'))),
    ).colors;
    KVaultBadge badge(String id) => tester.widget<KVaultBadge>(
      find.descendant(
        of: find.byKey(Key('recent-$id')),
        matching: find.byType(KVaultBadge),
      ),
    );
    expect(recentRowColor(tester, 'a'), colors.primaryContainer);
    expect(
      (badge('a').fill, badge('a').ink),
      (colors.primary, colors.onPrimary),
    );
    expect(badge('b').fill, isNot(badge('c').fill));
    expect(recentRowColor(tester, 'b'), recentRowColor(tester, 'c'));
    for (final id in ['b', 'c']) {
      expect(recentRowColor(tester, id), isNot(badge(id).fill));
    }
  });

  testWidgets('最近库整行悬停有反馈，移开后恢复', (tester) async {
    await pump(tester, [_v('a'), _v('b')]);
    await tester.tap(find.byKey(const Key('vault-trigger')));
    await tester.pumpAndSettle();
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(mouse.removePointer);
    await mouse.addPointer(location: Offset.zero);
    for (final id in ['b', 'a']) {
      final restingColor = recentRowColor(tester, id);
      await mouse.moveTo(tester.getCenter(find.byKey(Key('recent-$id'))));
      await tester.pumpAndSettle();
      expect(recentRowColor(tester, id), isNot(restingColor));
      await mouse.moveTo(Offset.zero);
      await tester.pumpAndSettle();
      expect(recentRowColor(tester, id), restingColor);
    }
  });

  testWidgets("最近菜单有无障碍标签「最近打开的密码库」（H5 aria-label）", (tester) async {
    final handle = tester.ensureSemantics();
    await pump(tester, [_v("a"), _v("b")]);
    await tester.tap(find.byKey(const Key("vault-trigger")));
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel("最近打开的密码库"), findsOneWidget);
    handle.dispose();
  });

  for (final platform in [TargetPlatform.macOS, TargetPlatform.iOS]) {
    testWidgets('窄屏最近菜单按内容限高，底部操作可见（$platform）', (tester) async {
      debugDefaultTargetPlatformOverride = platform;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      tester.view.physicalSize = const Size(390, 560);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await pump(tester, [for (var i = 0; i < 20; i++) _v('$i')]);
      final trigger = tester.getRect(find.byKey(const Key('vault-trigger')));
      if (platform == TargetPlatform.iOS) {
        final settings = tester.getRect(find.byKey(const Key('app-settings')));
        expect(trigger.top, greaterThanOrEqualTo(settings.bottom));
        expect(
          find.byKey(const Key('app-settings')).hitTestable(),
          findsOneWidget,
        );
      }
      await tester.tap(find.byKey(const Key('vault-trigger')));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      final sheet = tester.getRect(
        find.byWidgetPredicate(
          (w) => w is KGlassSurface && w.kind == KGlassKind.dialog,
        ),
      );
      final list = tester.getRect(find.byKey(const Key('recent-list')));
      final action = tester.getRect(find.byKey(const Key('create-menu')));
      expect(sheet.bottom, 560);
      expect(list.bottom, lessThan(action.top));
      expect(action.bottom, lessThanOrEqualTo(sheet.bottom));
      expect(find.text('新建密码库').hitTestable(), findsOneWidget);
    });
  }

  testWidgets("矮窗口：内容可滚动，不溢出", (tester) async {
    tester.view.physicalSize = const Size(390, 320);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await pump(tester, [_v("a")]);
    expect(tester.takeException(), isNull);
    await tester.scrollUntilVisible(
      find.byKey(const Key("unlock")),
      100,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.byKey(const Key("unlock")).hitTestable(), findsOneWidget);
  });

  testWidgets("宽屏：密码框为老版桌面高度 40", (tester) async {
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await pump(tester, [_v("a"), _v("b")]);
    expect(
      tester.getSize(find.byKey(const Key("password"))).height,
      greaterThanOrEqualTo(40),
    );
  });

  testWidgets("启动加载无转圈；减少动态效果：解锁转圈静止（H5 prefers-reduced-motion）", (
    tester,
  ) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    api
      ..recent = [_v("a")]
      ..startup = "a"
      ..phase = AccessPhase.restoring;
    const platform = PlatformChannel();
    await tester.pumpWidget(
      MaterialApp(
        theme: keevaTheme(brightness: Brightness.light),
        builder: (context, child) => KFocusVisibility(child: child!),
        home: AppShell(host: testHost(platform), platform: platform),
      ),
    );
    // 闪屏只有标志，无转圈。
    expect(find.byKey(const Key('splash')), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    await tester.pumpAndSettle();
    api.phase = AccessPhase.locked;
    await tester.pumpWidget(const SizedBox());
    await pump(tester, [_v('a')]);
    // 减少动态时，忙碌指示保持静止。
    api.hang = true;
    addTearDown(() => api.hang = false);
    await tester.enterText(find.byKey(const Key('password')), 'x');
    await tester.tap(find.byKey(const Key('unlock')));
    await tester.pump();
    final spinner = tester.widget<CircularProgressIndicator>(
      find.descendant(
        of: find.byKey(const Key('unlock')),
        matching: find.byType(CircularProgressIndicator),
      ),
    );
    expect(spinner.value, isNotNull, reason: "静止，不无限旋转");
  });

  testWidgets("最近列表状态为色块，失效库名置灰（H5 row-status）", (tester) async {
    await pump(tester, [
      _v("a"),
      _v("b", readOnly: true),
      _v("c", unavailable: true),
    ]);
    await tester.tap(find.byKey(const Key("vault-trigger")));
    await tester.pumpAndSettle();
    final ctx = tester.element(find.byKey(const Key("recent-a")));
    final c = KeevaTokens.of(ctx).colors;
    Color? chip(String key) =>
        (tester
                    .widget<DecoratedBox>(
                      find
                          .descendant(
                            of: find.byKey(Key(key)),
                            matching: find.byType(DecoratedBox),
                          )
                          .first,
                    )
                    .decoration
                as BoxDecoration)
            .color;
    expect(chip("status-b"), c.orangeC);
    expect(chip("status-c"), c.roseC);
    final lost = tester.widget<Text>(
      find.descendant(
        of: find.byKey(const Key("recent-c")),
        matching: find.text("Vault c"),
      ),
    );
    expect(lost.style?.color, c.onSurfaceVariant);
  });

  testWidgets('新建密码库页在强度条与确认主密码间保留标准字段间距', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = const Size(390, 850)
      ..padding = FakeViewPadding.zero
      ..viewInsets = FakeViewPadding.zero;
    addTearDown(tester.view.reset);

    await pump(tester, []);
    await tester.tap(find.byKey(const Key('create')));
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byKey(const Key('create-password')),
      'synthetic-secret-123',
    );
    await tester.pump();

    final meterRect = tester.getRect(find.byType(KStrengthMeter));
    final confirmGroupRect = tester.getRect(
      find.ancestor(
        of: find.byKey(const Key('create-confirm')),
        matching: find.byType(KField),
      ),
    );
    expect(
      confirmGroupRect.top - meterRect.bottom,
      greaterThanOrEqualTo(KSpace.fieldGap - 1),
    );
  });

  testWidgets('紧凑手机最近库行只留信息入口，移除动作收敛在带遮罩库信息浮层内', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = const Size(390, 850)
      ..padding = FakeViewPadding.zero
      ..viewInsets = FakeViewPadding.zero;
    addTearDown(tester.view.reset);

    await pump(tester, [_v('a'), _v('b')]);
    await tester.tap(find.byKey(const Key('vault-trigger')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('info-b')), findsOneWidget);
    expect(find.byKey(const Key('forget-b')), findsNothing);

    await tester.tap(find.byKey(const Key('info-b')));
    await tester.pumpAndSettle();

    final panel = find.byKey(const Key('vault-info-panel'));
    expect(panel, findsOneWidget);
    expect(
      find.descendant(of: panel, matching: find.byKey(const Key('forget-b'))),
      findsOneWidget,
    );
    expect(tester.getRect(panel).left, greaterThan(0));
    expect(tester.getRect(panel).right, lessThan(390));

    await tester.tap(find.byKey(const Key('forget-b')));
    await tester.pumpAndSettle();

    expect(api.submitted(AccessIntentKind.forgetRecent), ['b']);
    expect(panel, findsNothing);
  });

  testWidgets('触控端未解锁和欢迎页可打开独立密码生成器并支持返回关闭，新建和桌面不显示', (tester) async {
    Future<void> pumpTouch(
      TargetPlatform platform,
      List<VaultSummary> recent,
    ) async {
      debugDefaultTargetPlatformOverride = platform;
      api
        ..recent = recent
        ..startup = recent.isEmpty ? null : recent.first.id
        ..intents.clear()
        ..resetGenerator();
      tester.binding.defaultBinaryMessenger.setMockStreamHandler(
        const EventChannel('keeva/ui/events'),
        MockStreamHandler.inline(onListen: (_, _) {}),
      );
      const channel = PlatformChannel();
      final testEffectHost = EffectHost(channel);
      addTearDown(testEffectHost.dispose);
      await tester.pumpWidget(
        MaterialApp(
          theme: keevaTheme(brightness: Brightness.light),
          builder: (context, child) => KFocusVisibility(child: child!),
          home: AppShell(
            key: UniqueKey(),
            host: testEffectHost,
            platform: channel,
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = const Size(390, 844)
      ..padding = FakeViewPadding.zero
      ..viewInsets = FakeViewPadding.zero;
    addTearDown(tester.view.reset);
    addTearDown(() => debugDefaultTargetPlatformOverride = null);

    // 1. 欢迎态显示 app-generator，并可打开生成和复制。
    await pumpTouch(TargetPlatform.android, const []);
    expect(find.byKey(const Key('app-generator')), findsOneWidget);
    expect(find.byKey(const Key('app-settings')), findsOneWidget);
    await tester.tap(find.byKey(const Key('app-generator')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('password-generator')), findsOneWidget);
    await tester.tap(find.byKey(const Key('generator-regenerate')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('generator-copy')));
    await tester.pump();
    expect(api.random.length, greaterThanOrEqualTo(2));
    expect(api.copies, hasLength(1));

    // 返回手势关闭独立密码生成器而不退出。
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('password-generator')), findsNothing);
    expect(find.byKey(const Key('app-generator')), findsOneWidget);

    // 2. 锁定态同样显示 app-generator，进入新建页时隐藏。
    await pumpTouch(TargetPlatform.android, [_v('a')]);
    expect(find.byKey(const Key('app-generator')), findsOneWidget);
    await tester.tap(find.byKey(const Key('vault-trigger')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('create-menu')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('app-generator')), findsNothing);

    // 3. macOS 有系统菜单栏，不显示右上角入口。
    await pumpTouch(TargetPlatform.macOS, [_v('a')]);
    expect(find.byKey(const Key('app-generator')), findsNothing);
    expect(find.byKey(const Key('app-settings')), findsNothing);

    // 4. Windows 无系统菜单栏，未解锁与欢迎页显示右上角「生成密码」与「设置」。
    final calls = <MethodCall>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('keeva/ui'),
      (call) async {
        calls.add(call);
        if (call.method == 'openWindow') return null;
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('keeva/ui'),
        null,
      ),
    );
    tester.view.physicalSize = const Size(1120, 760);
    await pumpTouch(TargetPlatform.windows, [_v('a')]);
    expect(find.byKey(const Key('app-generator')), findsOneWidget);
    expect(find.byKey(const Key('app-settings')), findsOneWidget);
    await tester.tap(find.byKey(const Key('app-settings')));
    await tester.pumpAndSettle();
    final openCalls = calls.where((c) => c.method == 'openWindow').toList();
    expect(openCalls, hasLength(1));
    expect((openCalls.single.arguments as Map)['main'], 'settingsMain');
    expect((openCalls.single.arguments as Map)['id'], 'settings');
    expect(find.byType(AppSettingsPage), findsNothing);

    await tester.tap(find.byKey(const Key('vault-trigger')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('create-menu')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('app-generator')), findsNothing);
    expect(find.byKey(const Key('app-settings')), findsNothing);
  });

  for (final platform in [TargetPlatform.android, TargetPlatform.windows]) {
    testWidgets('$platform 恢复阶段与开场早期隐藏右上角生成器与设置按钮，展开后可见', (tester) async {
      debugDefaultTargetPlatformOverride = platform;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      if (platform == TargetPlatform.android) {
        tester.view
          ..devicePixelRatio = 1
          ..physicalSize = const Size(390, 844);
      } else {
        tester.view
          ..devicePixelRatio = 1
          ..physicalSize = const Size(1120, 760);
      }
      addTearDown(tester.view.reset);

      api
        ..recent = [_v('a')]
        ..startup = 'a'
        ..phase = AccessPhase.restoring;
      addTearDown(() {
        api.phase = AccessPhase.locked;
        api.startup = null;
      });
      tester.binding.defaultBinaryMessenger.setMockStreamHandler(
        const EventChannel('keeva/ui/events'),
        MockStreamHandler.inline(onListen: (_, _) {}),
      );
      const platformChannel = PlatformChannel();
      final appHost = testHost(platformChannel);

      // 1. restoring 阶段隐藏右上角按钮。
      await tester.pumpWidget(
        MaterialApp(
          theme: keevaTheme(
            brightness: Brightness.light,
            platform: platform,
          ).copyWith(platform: platform),
          builder: (context, child) => KFocusVisibility(child: child!),
          home: AppShell(host: appHost, platform: platformChannel),
        ),
      );
      expect(find.byKey(const Key('splash')), findsOneWidget);
      expect(find.byKey(const Key('app-generator')), findsNothing);
      expect(find.byKey(const Key('app-settings')), findsNothing);

      // 2. 进入 locked 后的 splashHold / 早段飞行期间仍隐藏右上角按钮。
      api.phase = AccessPhase.locked;
      await tester.pumpWidget(const SizedBox());
      final nextHost = testHost(platformChannel);
      await tester.pumpWidget(
        MaterialApp(
          theme: keevaTheme(
            brightness: Brightness.light,
            platform: platform,
          ).copyWith(platform: platform),
          builder: (context, child) => KFocusVisibility(child: child!),
          home: AppShell(host: nextHost, platform: platformChannel),
        ),
      );
      expect(find.byKey(const Key('app-generator')), findsNothing);
      expect(find.byKey(const Key('app-settings')), findsNothing);
      if (platform == TargetPlatform.windows) {
        await tester.pump(KDurations.splashHold);
        await tester.pump();
        expect(find.byKey(const Key('app-generator')), findsNothing);
        expect(find.byKey(const Key('app-settings')), findsNothing);
      }

      // 3. 表单展开完成后右上角按钮可见并可点击。
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('app-generator')).hitTestable(),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('app-settings')).hitTestable(),
        findsOneWidget,
      );
    });
  }
}
