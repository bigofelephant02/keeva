// 真实窗口验收：合成库经真实 Rust/FRB 与页面完成打开、错误密码、解锁、
// 浏览、显示、复制、锁定、二次打开。系统文件面板与剪贴板由测试平台代替。
// 合成库由 make test-ui 生成，字节以 base64 经 --dart-define=SYNTHETIC_VAULT_B64 传入
// （沙箱只允许读用户选择的文件）。

import 'dart:convert';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart'
    show ExternalLibrary;
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:keelune/host/effect_host.dart';
import 'package:keelune/main.dart';

import 'support/synthetic_platform.dart';
import 'support/actions.dart';

import 'package:keelune/src/rust/api/access.dart' as access;
import 'package:keelune/src/rust/api/workspace.dart';
import 'package:keelune/src/rust/frb_generated.dart';
import 'package:keelune/theme/theme.dart' show KDurations;
import 'package:keelune/ui/glyphs.dart' show IdentityGlyph, IdentityGlyphIcon;

const vaultB64 = String.fromEnvironment('SYNTHETIC_VAULT_B64');

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('合成库：打开、解锁、浏览、复制、锁定', (t) async {
    expect(vaultB64, isNotEmpty, reason: '用 make test-ui 运行');
    WidgetController.hitTestWarningShouldBeFatal = true;
    await RustLib.init(
      externalLibrary: ExternalLibrary.process(iKnowHowToUseIt: true),
    );
    final dir = await Directory.systemTemp.createTemp('keelune-ui-');
    addTearDown(() => dir.delete(recursive: true));
    final file = File('${dir.path}/fixture.kdbx');
    await file.writeAsBytes(base64Decode(vaultB64));
    final platform = SyntheticPlatform([file]);
    final host = EffectHost(platform);
    await host.run(access.startAccess(appDataDir: dir.path));
    addTearDown(host.dispose);
    await t.pumpWidget(KeeluneApp(host: host, platform: platform));
    await settle(t);

    await t.tap(find.byKey(const Key('open')));
    await settle(t);
    expect(find.byKey(const Key('selected-vault')), findsOneWidget);

    await typePassword(t, 'wrong');
    await t.tap(find.byKey(const Key('unlock')));
    await settle(t);
    expect(find.text('请检查主密码和密钥文件。密码库文件也可能已更改。'), findsOneWidget);

    await typePassword(t, syntheticPassword);
    await t.tap(find.byKey(const Key('unlock')));
    await settle(t);
    expect(access.accessView().phase, access.AccessPhase.unlocked);
    expect(access.accessView().target?.kdbxMinor, 1);
    final start = workspaceStart();
    expect(start.writeRestriction, isNull);
    expect(find.byKey(const Key('workspace-new-entry')), findsOneWidget);
    expect(find.byKey(const Key('workspace-vault-read-only')), findsNothing);
    final info = find.byKey(const Key('workspace-library-info'));
    if (info.hitTestable().evaluate().isEmpty) {
      await t.tap(find.byKey(const Key('workspace-drawer')));
      await settle(t);
    }
    expect(info.hitTestable(), findsOneWidget);
    await t.tap(info);
    await settle(t);
    final card = find.byKey(const Key('vault-info-panel'));
    expect(card, findsOneWidget);
    expect(
      find.descendant(of: card, matching: find.text('此位置无法安全写入')),
      findsNothing,
    );
    expect(
      find.descendant(
        of: card,
        matching: find.byKey(const Key('workspace-library-settings')),
      ),
      findsOneWidget,
    );
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await settle(t);
    expect(card, findsNothing);
    final work = start.groups.children.singleWhere(
      (group) => group.name == 'Work',
    );
    final workButton = find.byKey(Key('group-${work.id}'));
    expect(workButton, findsOneWidget);
    expect(find.text('Synthetic mail'), findsOneWidget);
    expect(find.text('Synthetic VPN'), findsOneWidget);
    final allCount = find.bySemanticsLabel('全部，${start.totalEntries} 个条目');
    void expectTotalCount() {
      final semantics = t.ensureSemantics();
      try {
        expect(allCount, findsOneWidget);
      } finally {
        semantics.dispose();
      }
    }

    expect(start.totalEntries, 3);
    expectTotalCount();

    await t.tap(find.text('Synthetic mail'));
    await settle(t);
    expect(find.byKey(const Key('workspace-edit-entry')), findsOneWidget);
    expect(find.text('SYNTHETIC_SENTINEL'), findsNothing);
    expect(find.byKey(const Key('field-otp')), findsNothing);
    await t.tap(find.byKey(const Key('reveal-Password')));
    await settle(t);
    expect(find.text('SYNTHETIC_SENTINEL'), findsOneWidget);
    await t.tap(find.byKey(const Key('copy-Password')));
    await settle(t);
    expect(platform.clipboard == 'SYNTHETIC_SENTINEL', isTrue);

    final fieldCard = find.byKey(const Key('workspace-field-card'));
    await t.ensureVisible(fieldCard);
    await settle(t);
    final readerRect = t.getRect(fieldCard);
    const badges = {
      'UserName': IdentityGlyph.identity,
      'Password': IdentityGlyph.lock,
    };
    double badgeLeft(String prefix, String field, IdentityGlyph glyph) => t
        .getTopLeft(
          find.descendant(
            of: find.byKey(Key('$prefix$field')),
            matching: find.byWidgetPredicate(
              (widget) => widget is IdentityGlyphIcon && widget.glyph == glyph,
            ),
          ),
        )
        .dx;
    final readerBadgeLeft = {
      for (final badge in badges.entries)
        badge.key: badgeLeft('field-', badge.key, badge.value),
    };
    final edit = find.byKey(const Key('workspace-edit-entry'));
    await t.ensureVisible(edit);
    await t.tap(edit);
    await settle(t);
    final editor = find.byKey(const Key('workspace-draft-editor'));
    expect(editor, findsOneWidget);
    // Only the horizontal coordinates matter. Do not scroll the taller card
    // into view: that can unmount the title in a short window.
    final editorRect = t.getRect(fieldCard);
    expect(editorRect.left, readerRect.left, reason: '字段卡左边缘');
    expect(editorRect.right, readerRect.right, reason: '字段卡右边缘');
    for (final badge in badges.entries) {
      expect(
        badgeLeft('draft-field-', badge.key, badge.value),
        readerBadgeLeft[badge.key],
        reason: '${badge.key} 图标左边缘',
      );
    }

    final titleInput = find.descendant(
      of: find.byKey(const Key('workspace-draft-title')),
      matching: find.byType(EditableText),
    );
    await t.ensureVisible(titleInput);
    await t.tap(titleInput);
    await settle(t);
    expect(t.widget<EditableText>(titleInput).focusNode.hasFocus, isTrue);
    final cancel = find.byKey(const Key('workspace-draft-cancel'));
    await t.ensureVisible(cancel);
    await t.tap(cancel);
    await settle(t);
    expect(editor, findsNothing);
    expect(edit, findsOneWidget);

    final history = find.byKey(const Key('workspace-history'));
    await t.ensureVisible(history);
    await t.tap(history);
    await settle(t);
    final version = find.byKey(const Key('history-version-0'));
    expect(version, findsOneWidget);
    await t.tap(version);
    await settle(t);
    final historicalExport = find.descendant(
      of: find.byKey(const Key('workspace-history-detail')),
      matching: find.byKey(const Key('workspace-attachment-export')),
    );
    await t.ensureVisible(historicalExport);
    platform.chooseExport = true;
    await t.tap(historicalExport);
    await settle(t);
    expect(
      listEquals(platform.exported, utf8.encode('synthetic old attachment')),
      isTrue,
    );
    await t.tap(find.byKey(const Key('workspace-media-close')));
    await settle(t);

    final search = find.descendant(
      of: find.byKey(const Key('workspace-search')),
      matching: find.byType(EditableText),
    );
    await t.enterText(search, 'sync-east');
    await t.pump(KDurations.searchDebounce);
    await settle(t);
    expect(find.text('同步服务'), findsOneWidget);
    expect(find.text('SYNTHETIC_SENTINEL'), findsNothing);
    await t.tap(workButton);
    await settle(t);
    expect(t.widget<EditableText>(search).controller.text, 'sync-east');
    expect(find.text('同步服务'), findsOneWidget);
    expectTotalCount();
    await t.tap(find.byKey(const Key('workspace-search-clear')));
    await settle(t);
    expect(find.text('Synthetic VPN'), findsOneWidget);
    expect(find.text('Synthetic mail'), findsNothing);
    expect(find.text('同步服务'), findsNothing);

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
    expect(access.accessView().recent.length, 1);
    await typePassword(t, syntheticPassword);
    await t.tap(find.byKey(const Key('unlock')));
    await settle(t);
    expect(find.text('Synthetic VPN'), findsOneWidget);
    expect(find.text('Synthetic mail'), findsNothing);
    await t.tap(find.byKey(const Key('group-all')));
    await settle(t);
    expect(find.text('Synthetic mail'), findsOneWidget);
    final unchanged = listEquals(
      await file.readAsBytes(),
      base64Decode(vaultB64),
    );
    expect(unchanged, isTrue, reason: '浏览和复制保持源库字节');
  });
}
