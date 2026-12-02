import 'dart:async';
import 'dart:ui' show Tristate;

import 'package:flutter/services.dart' show LogicalKeyboardKey, TextInputAction;
import 'package:flutter_test/flutter_test.dart';
import 'package:keelune/src/rust/api/session.dart';
import 'package:keelune/src/rust/api/workspace.dart';
import 'package:keelune/src/rust/api/workspace_save.dart';
import 'package:keelune/src/rust/frb_generated.dart';
import 'package:keelune/ui/ui.dart';
import 'package:material_ui/material_ui.dart' show EditableText, Size, Text;

import 'support/structure_fixture.dart';
import 'support/workspace_harness.dart';

Future<void> edit(WidgetTester tester, String field, String text) async {
  final target = find.descendant(
    of: workspaceKey(field),
    matching: find.byType(EditableText),
  );
  await tester.ensureVisible(target);
  await tester.enterText(target, text);
  await tester.pumpAndSettle();
}

class _SettingsFixture extends WorkspaceStructureFixture {
  Future<void>? saveBarrier;
  int? historyBytes;

  @override
  LibrarySettingsView crateApiWorkspaceSaveWorkspaceLibrarySettings({
    required String session,
  }) => LibrarySettingsView(
    name: '个人密码库',
    historyEnabled: historyBytes != 0,
    historyMaxItems: 10,
    historyMaxSize: historyBytes,
    recycleEnabled: true,
    pendingSettingsReadback: pendingSettingsReadback,
    pendingCredentialsReadback: pendingCredentialsReadback,
  );

  @override
  void resetStructure() {
    super.resetStructure();
    saveBarrier = null;
    historyBytes = null;
  }

  @override
  Future<ReplyView> crateApiWorkspaceSaveWorkspaceSaveLibrarySettings({
    required String session,
    required BigInt reference,
    required bool confirmed,
  }) async {
    await saveBarrier;
    return super.crateApiWorkspaceSaveWorkspaceSaveLibrarySettings(
      session: session,
      reference: reference,
      confirmed: confirmed,
    );
  }
}

void main() {
  final api = _SettingsFixture();
  RustLib.initMock(api: api);
  setUp(api.resetStructure);

  Future<void> open(WidgetTester t, {Size size = const Size(1280, 800)}) async {
    await mountWorkspace(t, api, size: size, textScale: 1.3);
    if (size.width < 600) await tapWorkspace(t, 'workspace-drawer');
    await tapWorkspace(t, 'workspace-library-info');
    await tapWorkspace(t, 'workspace-library-settings');
  }

  String state(WidgetTester t) =>
      t.widget<Text>(workspaceKey('library-settings-state')).data!;

  testWidgets('手机缩减历史须确认，取消保留表单修改', (tester) async {
    await mountWorkspace(tester, api, size: const Size(390, 844));
    await tapWorkspace(tester, 'workspace-drawer');
    await tapWorkspace(tester, 'workspace-library-info');
    await tapWorkspace(tester, 'workspace-library-settings');
    await edit(tester, 'library-settings-history-count', '1');
    await tapWorkspace(tester, 'library-settings-save');
    expect(find.text('将永久删除 2 个条目的 3 个版本。'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(api.settingsCommits, isEmpty);
    expect(api.settingsCancelled, [BigInt.from(85)]);
    await tapWorkspace(tester, 'library-settings-save');
    expect(api.settingsEdits.last.historyMaxItems, 1);
    await tester.tap(find.text('删除并保存'));
    await tester.pumpAndSettle();
    expect(api.settingsCommits, [(BigInt.from(85), true)]);
    expect(find.text('已保存库设置'), findsOneWidget);
  });

  testWidgets('读回未定时用同一命令核对，不重新预览', (tester) async {
    api.nextSettingsIssue = DraftSaveIssueView.readbackUnavailable;
    await mountWorkspace(tester, api);
    await tapWorkspace(tester, 'workspace-library-info');
    await tapWorkspace(tester, 'workspace-library-settings');
    await edit(tester, 'library-settings-name', '合成库');
    await tapWorkspace(tester, 'library-settings-save');
    expect(find.text('重新核对'), findsOneWidget);
    await tapWorkspace(tester, 'library-settings-save');
    expect(api.settingsEdits.single.name, '合成库');
    expect(api.settingsCommits, [
      (BigInt.from(85), false),
      (BigInt.from(85), true),
    ]);
    expect(find.text('已保存库设置'), findsOneWidget);
  });

  testWidgets('关闭再打开会核对原设置保存，不取消也不重新预览', (tester) async {
    api.nextSettingsIssue = DraftSaveIssueView.readbackUnavailable;
    await mountWorkspace(tester, api);
    await tapWorkspace(tester, 'workspace-library-info');
    await tapWorkspace(tester, 'workspace-library-settings');
    await edit(tester, 'library-settings-name', '合成库');
    await tapWorkspace(tester, 'library-settings-save');
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(workspaceKey('library-settings-name'), findsNothing);
    expect(api.settingsCancelled, isEmpty);
    await tapWorkspace(tester, 'workspace-library-info');
    await tapWorkspace(tester, 'workspace-library-settings');
    await tapWorkspace(tester, 'library-settings-save');
    expect(api.settingsEdits.single.name, '合成库');
    expect(api.settingsCommits, [
      (BigInt.from(85), false),
      (BigInt.from(85), true),
    ]);
  });

  testWidgets('取消放弃确认后保留未提交的库名', (tester) async {
    await mountWorkspace(tester, api);
    await tapWorkspace(tester, 'workspace-library-info');
    await tapWorkspace(tester, 'workspace-library-settings');
    await edit(tester, 'library-settings-name', '合成库');
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text('放弃修改？'), findsOneWidget);
    expect(workspaceKey('library-settings-name').hitTestable(), findsNothing);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    await tapWorkspace(tester, 'library-settings-save');
    expect(api.settingsEdits.single.name, '合成库');
  });

  testWidgets('库设置保存期间关闭按钮不可用', (tester) async {
    final barrier = Completer<void>();
    api.saveBarrier = barrier.future;
    final semantics = tester.ensureSemantics();
    await mountWorkspace(tester, api);
    await tapWorkspace(tester, 'workspace-library-info');
    await tapWorkspace(tester, 'workspace-library-settings');
    await edit(tester, 'library-settings-name', '合成库');
    await tester.tap(workspaceKey('library-settings-save'));
    await tester.pump();
    final close = find.semantics.byLabel('返回工作区');
    final enabled = close.evaluate().single.flagsCollection.isEnabled;
    semantics.dispose();
    expect(enabled, Tristate.isFalse);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    expect(workspaceKey('library-settings-name'), findsOneWidget);
    barrier.complete();
    await tester.pumpAndSettle();
    expect(api.settingsCommits, [(BigInt.from(85), false)]);
  });

  testWidgets('待核对遇到忙碌，仍以原引用核对', (t) async {
    await open(t);
    expect(state(t), '未修改');
    await edit(t, 'library-settings-name', '合成库');
    expect(state(t), '已修改');
    api.nextSettingsIssue = DraftSaveIssueView.readbackUnavailable;
    await tapWorkspace(t, 'library-settings-save');
    expect(state(t), '待核对');
    api.nextSettingsIssue = DraftSaveIssueView.busy;
    await tapWorkspace(t, 'library-settings-save');
    expect(state(t), '待核对');
    await tapWorkspace(t, 'library-settings-save');
    expect(api.settingsEdits, hasLength(1));
    expect(api.settingsCommits, [
      (BigInt.from(85), false),
      (BigInt.from(85), true),
      (BigInt.from(85), true),
    ]);
  });

  testWidgets('原始 MiB 非整倍数时，改库名不改原字节', (t) async {
    api.historyBytes = 9007199254740993;
    await open(t);
    expect(
      t
          .widget<KInputSurface>(workspaceKey('library-settings-history-size'))
          .controller
          .text,
      '8589934592.00000095367431640625',
    );
    await edit(t, 'library-settings-name', '合成库');
    await tapWorkspace(t, 'library-settings-save');
    expect(api.settingsEdits.single.historyMaxSize, isNull);
  });

  for (final (input, expected) in <(String, int)>[
    ('0.000000476837158203125', 1),
    ('0.000000476837158203124', 0),
    ('0', 0),
    ('', -1),
    ('2.5e0', 2621440),
    ('8796093022207.99999904632568359375', 9223372036854775807),
  ]) {
    testWidgets('转换 MiB 输入 $input', (t) async {
      api.historyBytes = 6 * 1024 * 1024;
      await open(t);
      await edit(t, 'library-settings-history-size', input);
      await tapWorkspace(t, 'library-settings-save');
      expect(api.settingsEdits.single.historyMaxSize, expected);
    });
  }

  testWidgets('拒绝无法传入桥接的 MiB 值，并保留输入', (t) async {
    await open(t);
    final field = workspaceKey('library-settings-history-size');
    for (final input in ['Infinity', 'NaN', '-1', '8796093022208', '1e9999']) {
      await edit(t, 'library-settings-history-size', input);
      await tapWorkspace(t, 'library-settings-save');
      expect(api.settingsEdits, isEmpty);
      expect(t.widget<KInputSurface>(field).controller.text, input);
    }
  });

  for (final (width, wide, narrow) in [
    (1120.0, true, false),
    (700.0, false, false),
    (390.0, false, true),
  ]) {
    testWidgets('在 $width 宽度和 1.3 倍字号放置标题与操作', (t) async {
      await open(t, size: Size(width, 700));
      final section = find.text('常规');
      final name = workspaceKey('library-settings-name');
      final count = workspaceKey('library-settings-history-count');
      final size = workspaceKey('library-settings-history-size');
      final save = workspaceKey('library-settings-save');
      final body = workspaceKey('library-settings-scroll');
      if (wide) {
        expect(t.getTopRight(section).dx, lessThan(t.getTopLeft(name).dx));
      } else {
        expect(t.getBottomLeft(section).dy, lessThan(t.getTopLeft(name).dy));
      }
      if (narrow) {
        expect(t.getBottomLeft(save).dy, lessThan(t.getTopLeft(body).dy));
        expect(workspaceKey('library-settings-cancel'), findsNothing);
        expect(t.getBottomLeft(count).dy, lessThan(t.getTopLeft(size).dy));
      } else {
        expect(t.getTopLeft(save).dy, greaterThan(t.getBottomLeft(body).dy));
        expect(workspaceKey('library-settings-cancel'), findsOneWidget);
        expect(t.getBottomLeft(count).dy, t.getBottomLeft(size).dy);
      }
      expect(find.textContaining('workspace.kdbx'), findsOneWidget);
      expect(t.takeException(), isNull);
    });
  }

  testWidgets('四张设置卡共用文字左轴，开关与折叠行等高', (t) async {
    await open(t, size: const Size(1120, 760));
    final labels = [
      for (final label in ['库名', '每个条目的版本上限', '启用回收站', '修改主密码或密钥文件'])
        t.getTopLeft(find.text(label)).dx,
    ];
    expect(labels.toSet(), hasLength(1));
    final recycle = find.widgetWithText(KSwitchRow, '启用回收站');
    final credentials = workspaceKey('library-credentials-open');
    final row = KUi.of(t.element(recycle)).metrics.settingsRow;
    expect(t.getSize(recycle).height, greaterThanOrEqualTo(row));
    expect(t.getSize(credentials).height, t.getSize(recycle).height);
  });

  testWidgets('全页隔离工作区，返回保留详情和查询', (t) async {
    await mountWorkspace(t, api);
    await searchWorkspace(t, 'Atlas');
    await tapWorkspace(t, 'entry-synthetic');
    final reader = workspaceKey('copy-URL');
    expect(reader.hitTestable(), findsOneWidget);
    await tapWorkspace(t, 'workspace-library-info');
    await tapWorkspace(t, 'workspace-library-settings');
    expect(reader.hitTestable(), findsNothing);
    expect(workspaceKey('workspace-search').hitTestable(), findsNothing);
    await tapWorkspace(t, 'library-settings-back');
    expect(reader.hitTestable(), findsOneWidget);
    final search = find.descendant(
      of: workspaceKey('workspace-search'),
      matching: find.byType(EditableText),
    );
    expect(t.widget<EditableText>(search).controller.text, 'Atlas');
  });

  testWidgets('库设置聚焦库名，提交输入推进到历史上限', (tester) async {
    await mountWorkspace(tester, api);
    await tapWorkspace(tester, 'workspace-library-info');
    await tapWorkspace(tester, 'workspace-library-settings');
    EditableText field(String key) => tester.widget<EditableText>(
      find.descendant(
        of: workspaceKey(key),
        matching: find.byType(EditableText),
      ),
    );
    expect(field('library-settings-name').focusNode.hasFocus, isTrue);
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(field('library-settings-history-count').focusNode.hasFocus, isTrue);
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(field('library-settings-history-size').focusNode.hasFocus, isTrue);
    expect(api.settingsEdits, isEmpty);
  });

  testWidgets('只读库不显示当前库设置入口', (tester) async {
    api.workspaceWriteRestriction =
        WriteRestrictionView.safePublicationUnavailable;
    await mountWorkspace(tester, api);
    await tapWorkspace(tester, 'workspace-library-info');
    expect(workspaceKey('workspace-library-settings'), findsNothing);
  });
}
