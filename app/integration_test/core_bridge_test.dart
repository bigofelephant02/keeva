// 真实窗口验收：合成库经真实 Rust/FRB 与页面完成打开、错误密码、解锁、
// 浏览、显示、复制、锁定、二次打开。系统文件面板与剪贴板由测试平台代替。
// 合成库由 make test-ui 生成，字节以 base64 经 --dart-define=SYNTHETIC_VAULT_B64 传入
// （沙箱只允许读用户选择的文件）。

import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart'
    show ExternalLibrary;
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:keelune/host/effect_host.dart';
import 'package:keelune/main.dart';
import 'package:keelune/platform/platform_channel.dart';
import 'package:keelune/src/rust/api/session.dart' as session;
import 'package:keelune/src/rust/api/vault.dart' as vault;
import 'package:keelune/src/rust/frb_generated.dart';

const vaultB64 = String.fromEnvironment('SYNTHETIC_VAULT_B64');
const vaultPath = '/synthetic/synthetic.kdbx';

class TestPlatform implements PlatformChannel {
  @override
  Future<BiometricCapability> biometricCapability() async =>
      BiometricCapability.unavailable;

  @override
  Stream<void> settingsChanges() => const Stream.empty();

  @override
  Future<void> notifySettingsChanged() async {}

  final released = <String>[];
  String? clipboard;
  int _n = 0;

  @override
  Future<PickedFile?> pickOpenFile(List<String> allowedExtensions) async =>
      PickedFile('test-ref-${++_n}', vaultPath);

  @override
  Future<ResolvedReference> resolveReference(String reference) async =>
      const ResolvedReference(vaultPath, false);

  @override
  Stream<DroppedFile> fileDrops() => const Stream.empty();

  @override
  Future<PickedFile?> createReference(String handle) async => null;

  @override
  Future<void> revealInFileManager(String reference) async {}

  @override
  Future<void> releaseReference(String reference) async =>
      released.add(reference);

  @override
  Future<Uint8List> readFile(String reference) async => base64Decode(vaultB64);

  @override
  Future<String> clipboardWrite(String text) async {
    clipboard = text;
    return 'owner-${++_n}';
  }

  @override
  Future<bool> clipboardClearIfOwner(String owner) async {
    clipboard = null;
    return true;
  }

  @override
  Future<PickedFile?> pickSaveFile(String suggestedName) async =>
      PickedFile('test-ref-${++_n}', '/synthetic/$suggestedName');

  /// 验收项不覆盖新建；写入只记录，不改变 readFile 的合成库。
  final written = <String>[];

  @override
  Future<void> atomicReplace(String reference, Uint8List bytes) async =>
      written.add(reference);

  /// 验收项不覆盖快速解锁；Keychain 只做内存存取。
  final keychain = <String, Uint8List>{};

  @override
  Future<void> keychainPut(String account, Uint8List bytes) async =>
      keychain[account] = bytes;

  @override
  Future<Uint8List> keychainGet(String account) async =>
      keychain[account] ?? Uint8List(0);

  @override
  Future<void> keychainDelete(String account) async => keychain.remove(account);

  @override
  Future<List<String>> keychainList() async => keychain.keys.toList();

  @override
  Stream<String> menuSelections() => const Stream.empty();

  @override
  Future<void> openWindow(String main, String id) async {}

  @override
  Stream<String> systemEvents() => const Stream.empty();
}

/// 让 FRB 异步调用（KDF）真正完成：runAsync 推进真实时间，再 pump 刷新界面。
Future<void> settle(WidgetTester t) async {
  for (var i = 0; i < 20; i++) {
    await t.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await t.pump();
  }
}

/// 先点输入框取得焦点再输入；禁用后重新启用的输入框会失去焦点。
Future<void> typePassword(WidgetTester t, String text) async {
  final field = find.descendant(
    of: find.byKey(const Key('password')),
    matching: find.byType(EditableText),
  );
  await t.tap(field);
  await t.pump();
  await t.enterText(field, text);
  await t.pump();
  final controller = t.widget<EditableText>(field).controller;
  expect(controller.text.length, text.length, reason: '输入未写入');
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('合成库：打开、解锁、浏览、复制、锁定', (t) async {
    expect(vaultB64, isNotEmpty, reason: '用 make test-ui 运行');
    WidgetController.hitTestWarningShouldBeFatal = true;
    await RustLib.init(
      externalLibrary: ExternalLibrary.process(iKnowHowToUseIt: true),
    );
    final dir = await Directory.systemTemp.createTemp('keelune-ui-');
    vault.init(appDataDir: dir.path);
    final platform = TestPlatform();
    final host = EffectHost(platform);
    await t.pumpWidget(KeeluneApp(host: host, platform: platform));
    await settle(t);

    await t.tap(find.byKey(const Key('open')));
    await settle(t);
    expect(find.byKey(const Key('selected-vault')), findsOneWidget);

    await typePassword(t, 'wrong');
    await t.tap(find.byKey(const Key('unlock')));
    await settle(t);
    expect(find.text('主密码不正确，请重试。'), findsOneWidget);

    await typePassword(t, 'synthetic-fixture-only');
    await t.tap(find.byKey(const Key('unlock')));
    await settle(t);
    expect(session.sessionStatus()?.unlocked, isTrue);
    expect(find.byKey(const Key('group-Work')), findsOneWidget);
    expect(find.text('Synthetic mail'), findsOneWidget);
    expect(find.text('Synthetic VPN'), findsOneWidget);

    await t.tap(find.text('Synthetic mail'));
    await settle(t);
    expect(find.text('SYNTHETIC_SENTINEL'), findsNothing);
    await t.tap(find.byKey(const Key('reveal-Password')));
    await settle(t);
    expect(find.text('SYNTHETIC_SENTINEL'), findsOneWidget);
    await t.tap(find.byKey(const Key('copy-Password')));
    await settle(t);
    expect(platform.clipboard, 'SYNTHETIC_SENTINEL');

    await t.tap(find.byKey(const Key('group-Work')));
    await settle(t);
    expect(find.text('Synthetic mail'), findsNothing);

    await t.tap(find.byKey(const Key('lock')));
    await settle(t);
    expect(platform.clipboard, isNull);
    expect(find.byKey(const Key('unlock')), findsOneWidget);
    expect(find.text('SYNTHETIC_SENTINEL'), findsNothing);

    // 二次打开同一文件：最近列表不重复。已有库时「打开」在最近菜单里。
    await t.tap(find.byKey(const Key('vault-trigger')));
    await settle(t);
    await t.tap(find.byKey(const Key('open')).last);
    await settle(t);
    expect(vault.recentVaults().length, 1);
    await typePassword(t, 'synthetic-fixture-only');
    await t.tap(find.byKey(const Key('unlock')));
    await settle(t);
    expect(find.text('Synthetic mail'), findsOneWidget);
  });
}
