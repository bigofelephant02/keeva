// 真实窗口验收：最近列表「从最近打开中移除」。
// 经真实 Rust/FRB 打开两个合成库，点第二个库的 ×，核对 Rust 最近列表与磁盘记录。
// 文件面板由测试平台代替；数据目录为临时目录，不碰用户的 recent.json。
// 由 make test-ui 运行（需要 SYNTHETIC_VAULT_B64）。

import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart'
    show ExternalLibrary;
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:keelune/host/effect_host.dart';
import 'package:keelune/main.dart';
import 'package:keelune/platform/platform_channel.dart';
import 'package:keelune/src/rust/api/vault.dart' as vault;
import 'package:keelune/src/rust/frb_generated.dart';
import 'package:material_ui/material_ui.dart';

const vaultB64 = String.fromEnvironment('SYNTHETIC_VAULT_B64');

/// 每次打开给出下一个合成路径；引用与路径一一对应。
class TwoVaultPlatform implements PlatformChannel {
  @override
  Future<BiometricCapability> biometricCapability() async =>
      BiometricCapability.unavailable;

  @override
  Stream<void> settingsChanges() => const Stream.empty();

  @override
  Future<void> notifySettingsChanged() async {}

  final paths = <String, String>{};
  final picks = ['/synthetic/fixture.kdbx', '/synthetic/Dropbox.kdbx'];
  int _n = 0;

  @override
  Future<PickedFile?> pickOpenFile(List<String> allowedExtensions) async {
    final path = picks[_n % picks.length];
    final ref = 'test-ref-${++_n}';
    paths[ref] = path;
    return PickedFile(ref, path);
  }

  @override
  Future<ResolvedReference> resolveReference(String reference) async =>
      ResolvedReference(paths[reference] ?? '/synthetic/missing.kdbx', false);

  @override
  Stream<DroppedFile> fileDrops() => const Stream.empty();

  @override
  Future<PickedFile?> createReference(String handle) async => null;

  @override
  Future<void> revealInFileManager(String reference) async {}

  @override
  Future<void> releaseReference(String reference) async {}

  @override
  Future<Uint8List> readFile(String reference) async => base64Decode(vaultB64);

  @override
  Future<String> clipboardWrite(String text) async => 'owner';

  @override
  Future<bool> clipboardClearIfOwner(String owner) async => true;

  @override
  Future<PickedFile?> pickSaveFile(String suggestedName) async => null;

  @override
  Future<void> atomicReplace(String reference, Uint8List bytes) async {}

  /// 不覆盖快速解锁；Keychain 只做内存存取。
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

Future<void> settle(WidgetTester t) async {
  for (var i = 0; i < 20; i++) {
    await t.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await t.pump();
  }
}

/// 数据目录下所有文件内容拼起来，用来核对落盘的最近记录。
Future<String> persisted(Directory dir) async {
  final buf = StringBuffer();
  await for (final f in dir.list(recursive: true)) {
    if (f is File) {
      try {
        buf.writeln(await f.readAsString());
      } catch (_) {}
    }
  }
  return buf.toString();
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('最近菜单：移除一项，Rust 与磁盘都只剩另一项', (t) async {
    expect(vaultB64, isNotEmpty, reason: '用 make test-ui 运行');
    WidgetController.hitTestWarningShouldBeFatal = true;
    await RustLib.init(
      externalLibrary: ExternalLibrary.process(iKnowHowToUseIt: true),
    );
    final dir = await Directory.systemTemp.createTemp('keelune-ui-forget-');
    vault.init(appDataDir: dir.path);
    final platform = TwoVaultPlatform();
    await t.pumpWidget(
      KeeluneApp(host: EffectHost(platform), platform: platform),
    );
    await settle(t);

    // 先后打开两个库，得到两条最近记录。
    await t.tap(find.byKey(const Key('open')));
    await settle(t);
    await t.tap(find.byKey(const Key('vault-trigger')));
    await settle(t);
    await t.tap(find.byKey(const Key('open')).last);
    await settle(t);

    final before = vault.recentVaults();
    expect(before.map((v) => v.fileName).toSet(), {
      'fixture.kdbx',
      'Dropbox.kdbx',
    });
    final dropbox = before.firstWhere((v) => v.fileName == 'Dropbox.kdbx');
    final fixture = before.firstWhere((v) => v.fileName == 'fixture.kdbx');

    // 打开菜单，按 Key 点 Dropbox 行的 ×，不靠坐标。
    await t.tap(find.byKey(const Key('vault-trigger')));
    await settle(t);
    expect(find.byKey(Key('forget-${dropbox.reference}')), findsOneWidget);
    expect(find.byKey(Key('forget-${fixture.reference}')), findsOneWidget);
    await t.tap(find.byKey(Key('forget-${dropbox.reference}')));
    await settle(t);

    // Rust 侧只剩 fixture。
    expect(vault.recentVaults().map((v) => v.reference), [fixture.reference]);

    // 界面：Dropbox 行消失，fixture 行保留。
    expect(find.byKey(Key('recent-${dropbox.reference}')), findsNothing);
    expect(find.byKey(Key('recent-${fixture.reference}')), findsOneWidget);

    // 磁盘：记录里不再有 Dropbox，仍有 fixture。
    final disk = await persisted(dir);
    expect(disk, isNot(contains('Dropbox.kdbx')));
    expect(disk, contains('fixture.kdbx'));
  });
}
