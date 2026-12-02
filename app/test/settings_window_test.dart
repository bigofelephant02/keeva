import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart' show Key;
import 'package:flutter_test/flutter_test.dart';
import 'package:keelune/host/effect_host.dart';
import 'package:keelune/main.dart';
import 'package:keelune/platform/platform_channel.dart';
import 'package:keelune/src/rust/api/access.dart';
import 'package:keelune/src/rust/api/session.dart';
import 'package:keelune/src/rust/frb_generated.dart';

import 'support/access_fixture.dart';

class _PendingQuickUnlock extends AccessFixture {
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
  final api = _PendingQuickUnlock();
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

  Future<List<MethodCall>> mount(WidgetTester t) async {
    const channel = MethodChannel('keelune/platform');
    const platform = PlatformChannel();
    final calls = <MethodCall>[];
    final messenger = t.binding.defaultBinaryMessenger;
    messenger.setMockStreamHandler(
      const EventChannel('keelune/platform/events'),
      MockStreamHandler.inline(onListen: (_, _) {}),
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
    await t.pumpWidget(window);
    await t.pumpAndSettle();
    return calls;
  }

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
    await t.tap(find.byKey(const Key('settings-category-clipboard')));
    await t.pumpAndSettle();
    await t.tap(find.text('30 秒后'));
    await t.pumpAndSettle();
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pumpAndSettle();
    expect(find.text('15 秒后'), findsNothing);
    expect(closes.length, 1);
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pumpAndSettle();
    expect(closes.length, 2);
  });

  testWidgets('设置操作完成前，Esc 保留设置窗口', (t) async {
    api.phase = AccessPhase.unlocked;
    api.target = const VaultSummary(
      id: 's',
      displayName: 'Synthetic',
      fileName: 's.kdbx',
      directory: '',
      readOnly: false,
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
