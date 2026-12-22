import 'dart:async';

import 'package:flutter/foundation.dart'
    show TargetPlatform, debugDefaultTargetPlatformOverride;
import 'package:flutter/services.dart'
    show
        EventChannel,
        LogicalKeyboardKey,
        MethodCall,
        MethodChannel,
        StandardMethodCodec;
import 'package:flutter_test/flutter_test.dart';
import 'package:keeva/host/effect_errors.dart';
import 'package:keeva/host/effect_host.dart';
import 'package:keeva/host/multi_view_host.dart';
import 'package:keeva/src/rust/api/session_views.dart';
import 'package:keeva/src/rust/api/access.dart';
import 'package:keeva/src/rust/api/close.dart';
import 'package:keeva/src/rust/api/menu.dart';
import 'package:keeva/src/rust/api/session.dart';
import 'package:keeva/src/rust/frb_generated.dart';
import 'package:keeva/main.dart';
import 'package:keeva/pages/app_settings.dart';
import 'package:keeva/pages/unlock_page.dart';
import 'package:keeva/platform/platform_channel.dart';
import 'package:material_ui/material_ui.dart';

import 'support/structure_fixture.dart';
import 'support/multi_view_fixture.dart';

class _WindowsCloseFixture extends WorkspaceStructureFixture {
  final closeRequests = <(String, CloseScopeView, bool?)>[];
  bool approveWindowClose = false;

  @override
  CloseReplyView crateApiCloseRequestClose({
    required String requestId,
    required CloseScopeView scope,
    bool? unsubmitted,
  }) {
    closeRequests.add((requestId, scope, unsubmitted));
    if (approveWindowClose && scope == CloseScopeView.window) {
      final reply = crateApiSessionLock();
      return CloseReplyView.allow(
        reply: ReplyView(
          changed: reply.changed,
          effects: const [EffectView.hideWindow()],
          events: reply.events,
        ),
      );
    }
    return super.crateApiCloseRequestClose(
      requestId: requestId,
      scope: scope,
      unsubmitted: unsubmitted,
    );
  }
}

void main() {
  test('桌面展示与浏览器自动填充平台矩阵一致', () {
    for (final platform in TargetPlatform.values) {
      expect(hasSystemMenuBar(platform), platform == TargetPlatform.macOS);
      expect(
        supportsBrowserAutofill(platform),
        platform == TargetPlatform.macOS ||
            platform == TargetPlatform.windows ||
            platform == TargetPlatform.linux,
      );
      expect(
        supportsSystemAutofillSettings(platform),
        platform == TargetPlatform.macOS ||
            platform == TargetPlatform.windows ||
            platform == TargetPlatform.linux ||
            platform == TargetPlatform.android,
      );
    }
    expect(usesDesktopWindows(TargetPlatform.windows), isTrue);
    expect(usesDesktopWindows(TargetPlatform.linux), isTrue);
    for (final platform in TargetPlatform.values) {
      expect(
        usesSeparateSettingsWindow(platform),
        platform == TargetPlatform.macOS ||
            platform == TargetPlatform.windows ||
            platform == TargetPlatform.linux,
      );
    }
  });

  final api = _WindowsCloseFixture();
  RustLib.initMock(api: api);
  const channel = MethodChannel('keeva/platform');

  Future<
    ({
      EffectHost host,
      GlobalKey<NavigatorState> navigator,
      List<MethodCall> calls,
      MockStreamHandlerEventSink events,
      MultiViewWindowRegistry? windows,
    })
  >
  mount(
    WidgetTester tester,
    TargetPlatform platform, {
    bool unlocked = true,
  }) async {
    api.resetStructure();
    api.closeRequests.clear();
    api.approveWindowClose = false;
    api.phase = unlocked ? AccessPhase.unlocked : AccessPhase.locked;
    api.menuItems = const [
      BoundMenuItemView(
        id: 'appSettings',
        action: MenuItemActionView.appSettings,
        visible: true,
        enabled: true,
        reference: 'R-settings',
      ),
    ];
    api.menuResults['R-settings'] = () => const MenuResultView(
      command: MenuItemActionView.appSettings,
      reply: ReplyView(changed: false, effects: [], events: []),
    );
    debugDefaultTargetPlatformOverride = platform;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = const Size(1280, 800);
    addTearDown(tester.view.reset);
    final calls = <MethodCall>[];
    late MockStreamHandlerEventSink events;
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      if (platform == TargetPlatform.windows ||
          platform == TargetPlatform.linux) {
        if (call.method == 'openWindow') return 100;
        if (call.method == 'closeWindow') {
          final approved = await dispatchWindowCall(tester, 'requestClose', {
            'id': 'settings-key-close',
            'scope': 'secondaryWindow',
            'windowId': 'settings',
          });
          if (approved != true) return null;
        }
        if (call.method == 'closeWindow' ||
            call.method == 'closeSecondaryWindows') {
          await dispatchWindowCall(tester, 'windowWillClose', {
            'windowId': 'settings',
            'viewId': 100,
          });
        }
      }
      return null;
    });
    messenger.setMockStreamHandler(
      const EventChannel('keeva/platform/events'),
      MockStreamHandler.inline(
        onListen: (_, sink) {
          events = sink;
        },
      ),
    );
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    const native = PlatformChannel();
    final host = EffectHost(native, observeSystemEvents: false);
    addTearDown(host.dispose);
    MultiViewWindowRegistry? windows;
    if (platform == TargetPlatform.windows ||
        platform == TargetPlatform.linux) {
      windows = MultiViewWindowRegistry(
        host: host,
        platform: native,
        settingsBuilder: (entry) => KeevaApp.settings(
          key: entry.appKey,
          host: host,
          platform: entry.platform,
          navigatorKey: entry.navigator,
          settingsPageKey: entry.page,
          windowArguments: entry.arguments,
          initialArgument: entry.initialArgument,
        ),
      );
      addTearDown(windows.dispose);
    }
    final app = bindMainWindow(host, native, windows: windows);
    final navigator = app.navigatorKey!;
    if (windows != null) {
      final dispatcher = MultiViewTestDispatcher(tester.platformDispatcher);
      dispatcher.currentViews.add(SecondaryTestView(tester.view));
      await tester.pumpWidget(
        MultiViewAppHost(
          registry: windows,
          mainView: tester.view,
          mainApp: app,
          dispatcher: dispatcher,
        ),
        wrapWithView: false,
      );
    } else {
      await tester.pumpWidget(app);
    }
    await tester.pumpAndSettle();
    return (
      host: host,
      navigator: navigator,
      calls: calls,
      events: events,
      windows: windows,
    );
  }

  Future<Object?> requestNativeClose(WidgetTester tester, String id) async {
    const codec = StandardMethodCodec();
    Object? reply;
    await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
      channel.name,
      codec.encodeMethodCall(
        MethodCall('requestClose', {'id': id, 'scope': 'window'}),
      ),
      (data) => reply = codec.decodeEnvelope(data!),
    );
    return reply;
  }

  testWidgets('Windows 锁定只请求一次附加窗口排空', (tester) async {
    final mounted = await mount(tester, TargetPlatform.windows);
    await mounted.host.run(lock());
    await mounted.host.notifyChanged();
    await tester.pumpAndSettle();
    expect(
      mounted.calls.where((call) => call.method == 'closeSecondaryWindows'),
      hasLength(1),
    );
    expect(find.byType(UnlockPage), findsOneWidget);
  });

  testWidgets('Windows 迟到开窗回执不能复活已关闭View', (tester) async {
    final mounted = await mount(tester, TargetPlatform.windows);
    final delayedOpen = Completer<int>();
    var opens = 0;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      call,
    ) async {
      mounted.calls.add(call);
      if (call.method == 'openWindow') {
        opens++;
        return opens == 1 ? delayedOpen.future : 101;
      }
      return null;
    });
    final mainNavigator = mounted.navigator.currentState;
    mounted.events.success({'event': 'menuSelected', 'item': 'R-settings'});
    await tester.pump();
    expect(opens, 1);
    expect(mounted.windows!.entries, isEmpty);
    expect(
      await dispatchWindowCall(tester, 'windowWillClose', {
        'windowId': 'settings',
        'viewId': 100,
      }),
      isTrue,
    );
    delayedOpen.complete(100);
    await tester.pumpAndSettle();
    expect(mounted.windows!.entries, isEmpty);
    mounted.events.success({'event': 'menuSelected', 'item': 'R-settings'});
    await tester.pumpAndSettle();
    expect(mounted.windows!.entries['settings']!.viewId, 101);
    expect(mounted.navigator.currentState, same(mainNavigator));
    expect(tester.takeException(), isNull);
  });

  testWidgets('Windows 旧View关闭不能撤销在途新View回执', (tester) async {
    final mounted = await mount(tester, TargetPlatform.windows);
    mounted.events.success({'event': 'menuSelected', 'item': 'R-settings'});
    await tester.pumpAndSettle();
    expect(mounted.windows!.entries['settings']!.viewId, 100);
    final delayedOpen = Completer<int>();
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      call,
    ) async {
      mounted.calls.add(call);
      if (call.method == 'openWindow') return delayedOpen.future;
      return null;
    });
    mounted.events.success({'event': 'menuSelected', 'item': 'R-settings'});
    await tester.pump();
    expect(
      await dispatchWindowCall(tester, 'windowWillClose', {
        'windowId': 'settings',
        'viewId': 100,
      }),
      isTrue,
    );
    expect(mounted.windows!.entries, isEmpty);
    final dispatcher =
        tester
                .widget<MultiViewAppHost>(find.byType(MultiViewAppHost))
                .dispatcher!
            as MultiViewTestDispatcher;
    dispatcher.currentViews.add(SecondaryTestView(tester.view, viewId: 101));
    delayedOpen.complete(101);
    await tester.pumpAndSettle();
    final reopened = mounted.windows!.entries['settings']!;
    expect(reopened.viewId, 101);
    expect(reopened.page.currentState, isNotNull);
    await dispatchWindowCall(tester, 'windowWillClose', {
      'windowId': 'settings',
      'viewId': 100,
    });
    expect(mounted.windows!.entries['settings'], same(reopened));
    expect(reopened.page.currentState, isNotNull);
  });

  testWidgets('Windows 设置关闭只协商附加窗口并保留主状态', (tester) async {
    final mounted = await mount(tester, TargetPlatform.windows);
    final mainNavigator = mounted.navigator.currentState;
    mounted.events.success({'event': 'menuSelected', 'item': 'R-settings'});
    await tester.pumpAndSettle();
    final entry = mounted.windows!.entries['settings']!;
    expect(entry.page.currentState, isNotNull);
    expect(
      await dispatchWindowCall(tester, 'requestClose', {
        'id': 'secondary-close',
        'scope': 'secondaryWindow',
        'windowId': 'settings',
      }),
      isTrue,
    );
    expect(api.closeRequests, [
      ('secondary-close', CloseScopeView.secondaryWindow, false),
    ]);
    expect(entry.page.currentState, isNotNull);
    expect(
      await dispatchWindowCall(tester, 'windowWillClose', {
        'windowId': 'settings',
        'viewId': 100,
      }),
      isTrue,
    );
    expect(entry.page.currentState, isNull);
    expect(mounted.navigator.currentState, same(mainNavigator));
    expect(api.phase, AccessPhase.unlocked);
    await mounted.host.run(
      const ReplyView(changed: true, effects: [], events: []),
    );
    await tester.pumpAndSettle();
    expect(mounted.navigator.currentState, same(mainNavigator));
    expect(find.byType(AppSettingsPage), findsNothing);
    expect(mounted.calls.where((call) => call.method == 'hideWindow'), isEmpty);
  });

  testWidgets('Windows 设置浮层拒绝附加窗口协商', (tester) async {
    final mounted = await mount(tester, TargetPlatform.windows);
    mounted.events.success({'event': 'menuSelected', 'item': 'R-settings'});
    await tester.pumpAndSettle();
    final settings = mounted.windows!.entries['settings']!;
    unawaited(
      showDialog<void>(
        context: settings.navigator.currentContext!,
        builder: (_) => const AlertDialog(title: Text('Secondary overlay')),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      await dispatchWindowCall(tester, 'requestClose', {
        'id': 'secondary-modal',
        'scope': 'secondaryWindow',
        'windowId': 'settings',
      }),
      isFalse,
    );
    expect(api.closeRequests, isEmpty);
    expect(settings.page.currentState, isNotNull);
  });

  testWidgets('Windows 设置允许宿主关闭并执行锁定隐藏回执', (tester) async {
    final mounted = await mount(tester, TargetPlatform.windows);
    mounted.events.success({'event': 'menuSelected', 'item': 'R-settings'});
    await tester.pumpAndSettle();
    expect(find.byType(AppSettingsPage), findsOneWidget);
    api.approveWindowClose = true;
    expect(await requestNativeClose(tester, 'settings-host-close'), isTrue);
    await tester.pumpAndSettle();
    expect(api.closeRequests, [
      ('settings-host-close', CloseScopeView.window, false),
    ]);
    expect(find.byType(AppSettingsPage), findsNothing);
    expect(find.byType(UnlockPage), findsOneWidget);
    expect(
      mounted.calls.where((call) => call.method == 'hideWindow'),
      hasLength(1),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('Windows 设置上方浮层拒绝宿主关闭', (tester) async {
    final mounted = await mount(tester, TargetPlatform.windows);
    mounted.events.success({'event': 'menuSelected', 'item': 'R-settings'});
    await tester.pumpAndSettle();
    unawaited(
      showDialog<void>(
        context: mounted.navigator.currentContext!,
        builder: (_) =>
            const AlertDialog(title: Text('Synthetic close overlay')),
      ),
    );
    await tester.pumpAndSettle();
    api.approveWindowClose = true;
    expect(await requestNativeClose(tester, 'modal-host-close'), isFalse);
    expect(api.closeRequests, isEmpty);
    expect(find.byType(AppSettingsPage, skipOffstage: false), findsOneWidget);
    expect(find.text('Synthetic close overlay'), findsOneWidget);
    expect(mounted.calls.where((call) => call.method == 'hideWindow'), isEmpty);
  });

  for (final platform in [TargetPlatform.windows, TargetPlatform.linux]) {
    testWidgets('$platform Ctrl+W 经设置协商返回', (tester) async {
      final mounted = await mount(tester, platform);
      mounted.events.success({'event': 'menuSelected', 'item': 'R-settings'});
      await tester.pumpAndSettle();
      expect(find.byType(AppSettingsPage), findsOneWidget);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyW);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();
      expect(api.closeRequests, hasLength(1));
      expect(api.closeRequests.single.$2, CloseScopeView.secondaryWindow);
      expect(find.byType(AppSettingsPage), findsNothing);
      expect(mounted.navigator.currentState!.canPop(), isFalse);
      expect(
        mounted.calls.where((call) => call.method == 'closeWindow'),
        hasLength(1),
      );
    });
  }

  for (final platform in [TargetPlatform.windows, TargetPlatform.android]) {
    for (final event in [true, false]) {
      testWidgets('$platform 锁定关闭设置及受阻浮层 event=$event', (tester) async {
        final mounted = await mount(tester, platform);
        if (platform == TargetPlatform.windows) {
          mounted.events.success({
            'event': 'menuSelected',
            'item': 'R-settings',
          });
          await tester.pumpAndSettle();
        } else {
          unawaited(
            mounted.navigator.currentState!.push(
              MaterialPageRoute<void>(
                builder: (_) => AppSettingsPage(host: mounted.host),
              ),
            ),
          );
          await tester.pumpAndSettle();
        }
        expect(find.byType(AppSettingsPage), findsOneWidget);
        expect(
          mounted.calls.where((call) => call.method == 'openWindow'),
          platform == TargetPlatform.windows ? hasLength(1) : isEmpty,
        );
        unawaited(
          showDialog<void>(
            context: mounted.navigator.currentContext!,
            builder: (_) => const PopScope(
              canPop: false,
              child: AlertDialog(title: Text('Synthetic overlay')),
            ),
          ),
        );
        await tester.pumpAndSettle();
        if (event) {
          await mounted.host.run(lock());
        } else {
          api.phase = AccessPhase.locked;
          await mounted.host.notifyChanged();
        }
        await tester.pumpAndSettle();
        expect(find.byType(AppSettingsPage), findsNothing);
        expect(find.text('Synthetic overlay'), findsNothing);
        expect(find.byType(UnlockPage), findsOneWidget);
        expect(mounted.navigator.currentState!.canPop(), isFalse);
        expect(
          mounted.calls.where((call) => call.method == 'closeSecondaryWindows'),
          platform == TargetPlatform.windows ? hasLength(1) : isEmpty,
        );
        expect(tester.takeException(), isNull);
      });
    }
  }

  testWidgets('Windows 已锁定可打开设置并用 Esc 返回', (tester) async {
    final mounted = await mount(
      tester,
      TargetPlatform.windows,
      unlocked: false,
    );
    mounted.events.success({'event': 'menuSelected', 'item': 'R-settings'});
    await tester.pumpAndSettle();
    expect(find.byType(AppSettingsPage), findsOneWidget);
    mounted.events.success({'event': 'menuSelected', 'item': 'R-settings'});
    await tester.pumpAndSettle();
    expect(find.byType(AppSettingsPage), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byType(AppSettingsPage), findsNothing);
    expect(find.byType(UnlockPage), findsOneWidget);
    expect(
      mounted.calls.where((call) => call.method == 'openWindow'),
      hasLength(2),
    );
  });

  testWidgets('macOS 设置保留独立窗口且锁定请求关闭一次', (tester) async {
    final mounted = await mount(tester, TargetPlatform.macOS);
    mounted.events.success({'event': 'menuSelected', 'item': 'R-settings'});
    await tester.pumpAndSettle();
    expect(
      mounted.calls.where((call) => call.method == 'openWindow'),
      hasLength(1),
    );
    await mounted.host.run(lock());
    await tester.pumpAndSettle();
    expect(
      mounted.calls.where((call) => call.method == 'closeSecondaryWindows'),
      hasLength(1),
    );
    expect(find.byType(UnlockPage), findsOneWidget);
  });

  test('Windows 错误回执只接受白名单域与有符号整数码', () {
    for (final name in ['win32', 'h_result', 'hresult']) {
      final error = systemErrorView({'domain': name, 'code': -2147024891});
      expect(
        error?.domain,
        name == 'win32'
            ? SystemErrorDomainView.win32
            : SystemErrorDomainView.hResult,
      );
      expect(error?.code, -2147024891);
    }
    for (final details in [
      {'domain': 'h_result', 'code': 0x80000000},
      {'domain': 'win32', 'code': -0x80000001},
      {'domain': 'unknown', 'code': 5},
      {'domain': 'win32', 'code': '5'},
    ]) {
      expect(systemErrorView(details), isNull);
    }
  });
}
