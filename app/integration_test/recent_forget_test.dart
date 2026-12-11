// 真实窗口验收：最近列表「从最近打开中移除」。
// 经真实 Rust/FRB 打开两个合成库，点第二个库的 ×，核对 Rust 最近列表与磁盘记录。
// 文件面板由测试平台代替；数据目录为临时目录，不碰用户的 recent.json。
// 由 make test-ui 运行（需要 SYNTHETIC_VAULT_B64）。

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:keelune/host/effect_host.dart';
import 'package:keelune/main.dart';

import 'support/synthetic_platform.dart';
import 'support/actions.dart';

import 'package:keelune/src/rust/api/access.dart' as access;
import 'package:material_ui/material_ui.dart';

const vaultB64 = String.fromEnvironment('SYNTHETIC_VAULT_B64');

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('最近菜单：移除一项，Rust 与磁盘都只剩另一项', (t) async {
    expect(vaultB64, isNotEmpty, reason: '用 make test-ui 运行');
    WidgetController.hitTestWarningShouldBeFatal = true;
    await initTestRustLib();
    final dir = await Directory.systemTemp.createTemp('keelune-ui-forget-');
    addTearDown(() => dir.delete(recursive: true));
    final a = File('${dir.path}/fixture.kdbx');
    final b = File('${dir.path}/Dropbox.kdbx');
    final bytes = base64Decode(vaultB64);
    await a.writeAsBytes(bytes);
    await b.writeAsBytes(bytes);
    final data = Directory('${dir.path}/prefs');
    final platform = SyntheticPlatform([a, b]);
    final host = EffectHost(platform);
    await host.run(access.startAccess(supportDir: data.path));
    addTearDown(host.dispose);
    await t.pumpWidget(KeeluneApp(host: host, platform: platform));
    await settle(t);

    // 先后打开两个库，得到两条最近记录。
    await t.tap(find.byKey(const Key('open')));
    await settle(t);
    await t.tap(find.byKey(const Key('open-local-file')));
    await settle(t);
    await t.tap(find.byKey(const Key('vault-trigger')));
    await settle(t);
    await t.tap(find.byKey(const Key('open')).last);
    await settle(t);
    await t.tap(find.byKey(const Key('open-local-file')));
    await settle(t);

    final before = access.accessView().recent;
    expect(before.map((v) => v.fileName).toSet(), {
      'fixture.kdbx',
      'Dropbox.kdbx',
    });
    final dropbox = before.firstWhere((v) => v.fileName == 'Dropbox.kdbx');
    final fixture = before.firstWhere((v) => v.fileName == 'fixture.kdbx');

    // 打开菜单，宽屏点行内移除按钮；紧凑手机通过库信息浮层移除。
    await t.tap(find.byKey(const Key('vault-trigger')));
    await settle(t);
    final forgetDropbox = find.byKey(Key('forget-${dropbox.id}'));
    if (forgetDropbox.evaluate().isEmpty) {
      await t.tap(find.byKey(Key('info-${dropbox.id}')));
      await settle(t);
    }
    expect(forgetDropbox, findsOneWidget);
    await t.tap(forgetDropbox);
    await settle(t);

    // Rust 侧只剩 fixture。
    expect(access.accessView().recent.map((v) => v.id), [fixture.id]);

    // 界面：Dropbox 行消失，fixture 行保留。
    expect(find.byKey(Key('recent-${dropbox.id}')), findsNothing);
    expect(find.byKey(Key('recent-${fixture.id}')), findsOneWidget);

    // 磁盘：记录里不再有 Dropbox，仍有 fixture。
    final disk = await File('${data.path}/keelune/access-v2.json')
        .readAsString();
    expect(disk.contains('Dropbox.kdbx'), isFalse);
    expect(disk.contains('fixture.kdbx'), isTrue);

    await t.tap(find.byKey(const Key('vault-trigger')));
    await settle(t);
    expect(access.accessView().target?.id, dropbox.id);
    await typePassword(t, syntheticPassword);
    await t.tap(find.byKey(const Key('unlock')));
    await settle(t);
    expect(access.accessView().phase, access.AccessPhase.unlocked);
    expect(access.accessView().target?.id, dropbox.id);
  });
}
