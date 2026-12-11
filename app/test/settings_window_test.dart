import 'package:keelune/src/rust/api/remote.dart';

import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart' show Key;
import 'package:flutter_test/flutter_test.dart';
import 'package:keelune/host/effect_host.dart';
import 'package:keelune/main.dart';
import 'package:keelune/platform/platform_channel.dart';
import 'package:keelune/src/rust/api/access.dart';
import 'package:keelune/src/rust/api/close.dart';
import 'package:keelune/src/rust/api/menu.dart';
import 'package:keelune/src/rust/api/session_views.dart';
import 'package:keelune/src/rust/frb_generated.dart';

import 'support/access_fixture.dart';

class _SettingsFixture extends AccessFixture {
  late MenuContextView menuContext;
  @override
  MenuSnapshotView crateApiMenuMenuSnapshot({
    required MenuContextView context,
  }) {
    menuContext = context;
    return const MenuSnapshotView(items: [], reply: unchanged);
  }

  @override
  MenuResultView crateApiMenuMenuExecute({
    required String reference,
    required MenuContextView context,
  }) {
    menuContext = context;
    return MenuResultView(
      action: reference == 'close-ref' ? 'closeWindow' : null,
      reply: unchanged,
    );
  }

  @override
  CloseReplyView crateApiCloseRequestClose({
    required String requestId,
    required CloseScopeView scope,
    bool? unsubmitted,
  }) => unsubmitted == true
      ? const CloseReplyView.confirm(canSave: false)
      : const CloseReplyView.allow(reply: unchanged);

  @override
  CloseReplyView crateApiCloseDecideClose({
    required String requestId,
    required CloseDecisionView decision,
  }) => decision == CloseDecisionView.discard
      ? const CloseReplyView.allow(reply: unchanged)
      : const CloseReplyView.cancel();

  late Completer<ReplyView> pending;

  @override
  Future<ReplyView> crateApiAccessSetQuickUnlock({
    required String id,
    required bool enabled,
    required BigInt nowMs,
  }) {
    pending = Completer<ReplyView>();
    return pending.future;
  }
}

void main() {
  final api = _SettingsFixture();
  RustLib.initMock(api: api);

  Future<Object?> requestClose(WidgetTester t, String scope) async {
    const codec = StandardMethodCodec();
    Object? reply;
    await t.binding.defaultBinaryMessenger.handlePlatformMessage(
      'keelune/platform',
      codec.encodeMethodCall(
        MethodCall('requestClose', {'id': 'close-1', 'scope': scope}),
      ),
      (data) => reply = data == null ? null : codec.decodeEnvelope(data),
    );
    return reply;
  }

  late MockStreamHandlerEventSink events;

  Future<List<MethodCall>> mount(
    WidgetTester t, {
    String? initialArgument,
  }) async {
    const channel = MethodChannel('keelune/platform');
    const platform = PlatformChannel();
    final calls = <MethodCall>[];
    final messenger = t.binding.defaultBinaryMessenger;
    messenger.setMockStreamHandler(
      const EventChannel('keelune/platform/events'),
      MockStreamHandler.inline(
        onListen: (_, sink) {
          events = sink;
          if (initialArgument != null) {
            sink.success({
              'event': 'windowArgument',
              'argument': initialArgument,
            });
          }
        },
      ),
    );
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final host = EffectHost(platform, observeSystemEvents: false);
    addTearDown(host.dispose);
    final window = bindSettingsWindow(host, platform);
    expect(await requestClose(t, 'window'), isFalse);
    await t.idle();
    await t.pumpWidget(window);
    await t.pumpAndSettle();
    return calls;
  }

  setUp(() {
    api.phase = AccessPhase.welcome;
    api.target = null;
  });

  void unlockFixture() {
    api.phase = AccessPhase.unlocked;
    api.target = const VaultSummary(
      sourceKind: VaultSourceKindView.local,
      id: 'synthetic',
      displayName: 'Synthetic',
      fileName: 's.kdbx',
      directory: '',
      readOnly: false,
      canRevealInFileManager: false,
    );
  }

  testWidgets('设置窗挂载前保留当前库参数', (t) async {
    unlockFixture();
    await mount(t, initialArgument: 'vault-general');
    expect(find.byKey(const Key('library-settings-recycle')), findsOneWidget);
  });

  testWidgets('已有设置窗切换到常规，普通打开保留当前分类', (t) async {
    unlockFixture();
    await mount(t);
    await t.tap(find.byKey(const Key('settings-category-security')));
    await t.pumpAndSettle();
    events.success({'event': 'windowArgument', 'argument': ''});
    await t.pumpAndSettle();
    await t.ensureVisible(find.byKey(const Key('settings-clipboard-time')));
    await t.pumpAndSettle();
    expect(find.text('30 秒后'), findsOneWidget);
    events.success({'event': 'windowArgument', 'argument': 'vault-general'});
    await t.pumpAndSettle();
    expect(find.byKey(const Key('library-settings-recycle')), findsOneWidget);
  });

  testWidgets('原生关闭请求询问设置页，拒绝进程退出', (t) async {
    final calls = await mount(t);
    expect(await requestClose(t, 'window'), isTrue);
    expect(await requestClose(t, 'process'), isFalse);
    expect(calls.where((c) => c.method == 'closeWindow'), isEmpty);
  });

  testWidgets('设置窗的 Esc 先收起菜单，再关闭调用窗口', (t) async {
    final calls = await mount(t);
    final closes = calls.where((c) => c.method == 'closeWindow');
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pumpAndSettle();
    expect(closes.length, 1);
    expect(closes.single.arguments, isNull);
    await t.tap(find.byKey(const Key('settings-category-security')));
    await t.pumpAndSettle();
    await t.ensureVisible(find.byKey(const Key('settings-clipboard-time')));
    await t.pumpAndSettle();
    await t.tap(find.text('30 秒后'));
    await t.pumpAndSettle();
    expect(await requestClose(t, 'window'), isFalse);
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pumpAndSettle();
    expect(find.text('15 秒后'), findsNothing);
    expect(closes.length, 1);
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pumpAndSettle();
    expect(closes.length, 2);
  });

  testWidgets('设置前台菜单提交本窗状态并执行关闭', (t) async {
    unlockFixture();
    final calls = await mount(t);
    expect(api.menuContext.window, 'settings');
    expect(api.menuContext.session, isNotNull);
    await t.tap(find.byKey(const Key('settings-category-security')));
    await t.pumpAndSettle();
    await t.ensureVisible(find.byKey(const Key('settings-clipboard-time')));
    await t.pumpAndSettle();
    await t.tap(find.text('30 秒后'));
    events.success({'event': 'menuSelected', 'item': 'menuOpened'});
    await t.pumpAndSettle();
    expect(api.menuContext.modal, isTrue);
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pumpAndSettle();
    events.success({'event': 'menuSelected', 'item': 'close-ref'});
    await t.pumpAndSettle();
    expect(api.menuContext.modal, isFalse);
    expect(calls.where((call) => call.method == 'closeWindow'), hasLength(1));
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  testWidgets('设置操作完成前，Esc 保留设置窗口', (t) async {
    api.phase = AccessPhase.unlocked;
    api.target = const VaultSummary(
      sourceKind: VaultSourceKindView.local,
      id: 's',
      displayName: 'Synthetic',
      fileName: 's.kdbx',
      directory: '',
      readOnly: false,
      canRevealInFileManager: false,
    );
    final calls = await mount(t);
    await t.tap(find.byKey(const Key('settings-category-security')));
    await t.pumpAndSettle();
    final toggle = find.byKey(const Key('quick-unlock-switch'));
    await t.ensureVisible(toggle);
    await t.tap(toggle);
    await t.pump();
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pump();
    final closes = calls.where((call) => call.method == 'closeWindow');
    expect(closes, isEmpty);
    expect(await requestClose(t, 'window'), isFalse);
    api.pending.complete(unchanged);
    await t.pumpAndSettle();
    expect(await requestClose(t, 'window'), isTrue);
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pumpAndSettle();
    expect(closes.length, 1);
  });
}
