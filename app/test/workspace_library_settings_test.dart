import 'dart:async';

import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/services.dart';
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart'
    show PlatformInt64, PlatformInt64Util;
import 'package:flutter_test/flutter_test.dart';
import 'package:keeva/pages/workspace_library_settings.dart';
import 'package:keeva/src/rust/api/access.dart';
import 'package:keeva/src/rust/api/ui.dart';
import 'package:keeva/src/rust/api/workspace_save.dart';
import 'package:keeva/ui/ui.dart';
import 'package:keeva/src/rust/frb_generated.dart';
import 'package:material_ui/material_ui.dart'
    show EditableText, FontWeight, Size, SizedBox, Text, TextAlign;

import 'support/library_settings_harness.dart';
import 'support/structure_fixture.dart';

Finder field(String setting) => find.descendant(
  of: settingsKey('library-settings-$setting'),
  matching: find.byType(EditableText),
);

Future<void> submit(WidgetTester t, String setting, String text) async {
  await t.ensureVisible(field(setting));
  await t.enterText(field(setting), text);
  await t.testTextInput.receiveAction(TextInputAction.done);
  await t.pumpAndSettle();
}

class _SettingsFixture extends WorkspaceStructureFixture {
  String name = '个人密码库';
  bool enabled = true;
  int count = 10;
  int bytes = 6 * 1024 * 1024;
  bool recycle = true;
  final formatCountCalls = <PlatformInt64?>[];
  final parseCountCalls = <String>[];
  bool failPreview = false;
  bool failSave = false;

  @override
  void resetStructure() {
    super.resetStructure();
    name = '个人密码库';
    enabled = true;
    count = 10;
    bytes = 6 * 1024 * 1024;
    recycle = true;
    saveBlock = null;
    formatCountCalls.clear();
    parseCountCalls.clear();
    failPreview = false;
    failSave = false;
  }

  @override
  LibrarySettingsPreviewView
  crateApiWorkspaceSaveWorkspacePreviewLibrarySettings({
    required String session,
    required LibrarySettingsEditView edit,
  }) {
    if (failPreview) throw StateError('synthetic');
    return super.crateApiWorkspaceSaveWorkspacePreviewLibrarySettings(
      session: session,
      edit: edit,
    );
  }

  @override
  String crateApiWorkspaceSaveFormatHistoryCount({PlatformInt64? count}) {
    formatCountCalls.add(count);
    return count == null || count <= 0 ? '' : count.toString();
  }

  @override
  PlatformInt64 crateApiWorkspaceSaveParseHistoryCount({
    required String input,
  }) {
    parseCountCalls.add(input);
    final trimmed = input.trim();
    final parsed = BigInt.tryParse(trimmed, radix: 10);
    final max = (BigInt.one << 63) - BigInt.one;
    if (parsed == null || parsed < BigInt.one || parsed > max) {
      throw DraftSaveIssueView.invalidHistoryLimit;
    }
    return PlatformInt64Util.from(parsed.toInt());
  }

  @override
  LibrarySettingsView crateApiWorkspaceSaveWorkspaceLibrarySettings({
    required String session,
  }) => LibrarySettingsView(
    name: name,
    historyMaxItems: count,
    historyMaxSize: bytes,
    historyEnabled: enabled,
    recycleEnabled: recycle,
    pendingSettingsReadback: pendingSettingsReadback,
    pendingCredentialsReadback: pendingCredentialsReadback,
  );

  @override
  Future<CommandResultView> crateApiWorkspaceSaveWorkspaceSaveLibrarySettings({
    required String session,
    required BigInt reference,
    required bool confirmed,
  }) async {
    final issue = nextSettingsIssue;
    final previousPending = pendingSettingsReadback;
    if (failSave) throw StateError('synthetic');
    final reply = await super.crateApiWorkspaceSaveWorkspaceSaveLibrarySettings(
      session: session,
      reference: reference,
      confirmed: confirmed,
    );
    if (issue == DraftSaveIssueView.busy) {
      pendingSettingsReadback = previousPending;
    }
    if (issue == null && settingsEdits.isNotEmpty) {
      final edit = settingsEdits.last;
      name = edit.name ?? name;
      enabled = edit.historyEnabled ?? enabled;
      count = edit.historyMaxItems ?? count;
      bytes = edit.historyMaxSize ?? bytes;
      recycle = edit.recycleEnabled ?? recycle;
    }
    return reply;
  }
}

void main() {
  final api = _SettingsFixture();
  RustLib.initMock(api: api);
  setUp(api.resetStructure);

  testWidgets('常规详情逐项保存库名和回收站', (t) async {
    await mountLibrarySettings(t, api);
    final filename = find.text('文件名');
    final colors = KUi.of(t.element(filename)).colors;
    expect(t.widget<Text>(filename).style?.fontWeight, FontWeight.w400);
    final value = find.descendant(
      of: find.byType(LibrarySettingsDetail),
      matching: find.text('workspace.kdbx'),
    );
    expect(t.widget<Text>(value).style?.color, colors.onSurfaceVariant);
    await submit(t, 'name', '合成库');
    expect(
      api.settingsEdits.single,
      const LibrarySettingsEditView(name: '合成库'),
    );
    await tapSettings(t, 'library-settings-recycle');
    expect(
      api.settingsEdits.last,
      const LibrarySettingsEditView(recycleEnabled: false),
    );
    expect(api.settingsCommits, [
      (BigInt.from(85), false),
      (BigInt.from(85), false),
    ]);
  });

  testWidgets('手机结束编辑时，只预览当前上限。取消裁剪恢复原值和焦点', (t) async {
    await mountLibrarySettings(
      t,
      api,
      section: 'general',
      size: const Size(390, 844),
      textScale: 1.3,
    );
    final countInput = settingsKey('library-settings-history-count');
    await t.ensureVisible(countInput);
    await t.pumpAndSettle();
    expect(
      t.getSize(countInput).width,
      t.getSize(settingsKey('library-settings-history-size')).width,
    );
    expect(t.getCenter(countInput).dy, t.getCenter(find.text('最多保留')).dy);
    expect(
      t.widget<EditableText>(field('history-count')).textAlign,
      TextAlign.end,
    );
    await submit(t, 'history-count', '1');
    expect(find.text('将删除 2 个条目中的 3 个旧版本，不可撤销'), findsOneWidget);
    expect(api.settingsCommits, isEmpty);
    expect(find.byType(KModalScrim), findsOneWidget);
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pumpAndSettle();
    final input = t.widget<EditableText>(field('history-count'));
    expect(input.controller.text, '10');
    expect(input.focusNode.hasFocus, isTrue);
    expect(api.settingsCancelled, [BigInt.from(85)]);
    await submit(t, 'history-count', '1');
    await t.tap(find.text('删除旧版本'));
    await t.pumpAndSettle();
    expect(api.settingsCommits, [(BigInt.from(85), true)]);
    expect(
      api.settingsEdits.last,
      const LibrarySettingsEditView(historyMaxItems: 1),
    );
    expect(t.takeException(), isNull);
  });

  testWidgets('窄屏放大字体后历史上限单位完整显示在一行', (t) async {
    await mountLibrarySettings(
      t,
      api,
      section: 'general',
      size: const Size(320, 640),
      textScale: 1.3,
    );
    for (final unit in ['个', 'MB']) {
      final paragraph = t.renderObject<RenderParagraph>(find.text(unit));
      expect(paragraph.textScaler.scale(10), 13);
      final boxes = paragraph.getBoxesForSelection(
        TextSelection(baseOffset: 0, extentOffset: unit.length),
      );
      expect(boxes.map((box) => box.top).toSet(), hasLength(1), reason: unit);
      expect(
        paragraph.size.width,
        greaterThanOrEqualTo(paragraph.getMaxIntrinsicWidth(double.infinity)),
      );
    }
    expect(t.takeException(), isNull);
  });

  testWidgets('切换分类时结算正在编辑的历史字段，取消裁剪留在原分类', (t) async {
    await mountLibrarySettings(t, api, section: 'general');
    await t.ensureVisible(field('history-count'));
    await t.enterText(field('history-count'), '1');
    await tapSettings(t, 'settings-category-security');
    expect(find.text('永久删除旧版本？'), findsOneWidget);
    await t.tap(find.text('取消'));
    await t.pumpAndSettle();
    expect(settingsKey('settings-detail-general'), findsOneWidget);
    expect(
      t.widget<EditableText>(field('history-count')).focusNode.hasFocus,
      isTrue,
    );
  });

  testWidgets('历史开关只提交开关，按最新投影显示上限', (t) async {
    await mountLibrarySettings(t, api, section: 'general');
    await tapSettings(t, 'library-settings-history-enabled');
    expect(
      api.settingsEdits.single,
      const LibrarySettingsEditView(historyEnabled: false),
    );
    expect(field('history-count'), findsNothing);
    await tapSettings(t, 'library-settings-history-enabled');
    expect(
      api.settingsEdits.last,
      const LibrarySettingsEditView(historyEnabled: true),
    );
    expect(field('history-count'), findsOneWidget);
    expect(find.text('永久删除旧版本？'), findsNothing);
  });

  testWidgets('失焦写回小数 MiB，大整数容量可无损显示', (t) async {
    api.bytes = 9007199254740993;
    await mountLibrarySettings(t, api, section: 'general');
    await t.ensureVisible(field('history-size'));
    expect(
      t.widget<EditableText>(field('history-size')).controller.text,
      '8589934592.00000095367431640625',
    );
    final colors = KUi.of(t.element(field('history-size'))).colors;
    for (final unit in ['个', 'MB']) {
      expect(
        t.widget<Text>(find.text(unit)).style?.color,
        colors.onSurfaceVariant,
      );
    }
    await t.enterText(field('history-size'), '2.5');
    await t.tap(field('history-count'));
    await t.pumpAndSettle();
    expect(
      api.settingsEdits.single,
      const LibrarySettingsEditView(historyMaxSize: 2621440),
    );
    await submit(t, 'history-size', '8796093022207.99999904632568359375');
    expect(api.settingsEdits.last.historyMaxSize, 9223372036854775807);
  });

  testWidgets('无效的正数上限保留输入，未预览或写入', (t) async {
    await mountLibrarySettings(t, api, section: 'general');
    for (final (name, invalid) in [
      ('history-count', '0'),
      ('history-count', '1.5'),
      ('history-size', '0'),
      ('history-size', '-1'),
      ('history-size', ''),
      ('history-size', 'Infinity'),
      ('history-size', '8796093022208'),
      ('history-size', '0.000000476837158203124'),
    ]) {
      await submit(t, name, invalid);
      expect(t.widget<EditableText>(field(name)).controller.text, invalid);
      expect(
        find.text('请输入有效的历史版本上限（保留个数为正整数，大小上限为正数，留空表示不限）'),
        findsOneWidget,
      );
    }
    expect(api.settingsEdits, isEmpty);
    expect(api.settingsCommits, isEmpty);
    expect(api.formatCountCalls, contains(10));
    expect(api.parseCountCalls, containsAll(['0', '1.5']));
  });

  testWidgets('预览或保存抛出未预期错误时显示失败提示', (t) async {
    api.failPreview = true;
    await mountLibrarySettings(t, api);
    await submit(t, 'name', '合成库');
    expect(find.text('操作失败，请稍后重试'), findsOneWidget);
  });

  testWidgets('保存抛出未预期错误时显示失败提示', (t) async {
    api.failSave = true;
    await mountLibrarySettings(t, api);
    await submit(t, 'name', '合成库');
    expect(find.text('操作失败，请稍后重试'), findsOneWidget);
  });

  testWidgets('空间恢复后重试同一设置，保留输入', (t) async {
    api.nextSettingsIssue = DraftSaveIssueView.writeFailed;
    await mountLibrarySettings(t, api);
    await submit(t, 'name', '合成库');
    expect(t.widget<EditableText>(field('name')).controller.text, '合成库');
    await tapSettings(t, 'library-settings-retry-save');
    expect(api.settingsEdits, [
      const LibrarySettingsEditView(name: '合成库'),
      const LibrarySettingsEditView(name: '合成库'),
    ]);
    expect(find.text('重试保存'), findsNothing);
  });

  testWidgets('重开设置按 Core 投影核对原写入，忙碌后可再核对', (t) async {
    api.nextSettingsIssue = DraftSaveIssueView.readbackUnavailable;
    await mountLibrarySettings(t, api);
    await submit(t, 'name', '合成库');
    final ref = api.pendingSettingsReadback;
    expect(ref, isNotNull);
    await t.pumpWidget(const SizedBox());
    await t.pumpAndSettle();
    await mountLibrarySettings(t, api);
    api.nextSettingsIssue = DraftSaveIssueView.busy;
    await tapSettings(t, 'library-settings-retry');
    await tapSettings(t, 'library-settings-retry');
    expect(api.settingsEdits, hasLength(1));
    expect(api.settingsCommits, [(ref, false), (ref, true), (ref, true)]);
    expect(find.text('重新确认'), findsNothing);
  });

  testWidgets('锁定时撤销待确认的裁剪，关闭原会话对话框', (t) async {
    final host = await mountLibrarySettings(t, api, section: 'general');
    await submit(t, 'history-count', '1');
    api.phase = AccessPhase.locked;
    await host.notifyChanged();
    await t.pumpAndSettle();
    expect(api.settingsCancelled, [BigInt.from(85)]);
    expect(api.settingsCommits, isEmpty);
    expect(find.text('永久删除旧版本？'), findsNothing);
    expect(t.takeException(), isNull);
  });

  testWidgets('只读库可查看设置，无法调整历史和回收站', (t) async {
    await mountLibrarySettings(t, api, readOnly: true);
    expect(
      t.widget<KInputSurface>(settingsKey('library-settings-name')).enabled,
      isFalse,
    );
    expect(
      t.widget<KSwitchRow>(settingsKey('library-settings-recycle')).onChanged,
      isNull,
    );
    await t.ensureVisible(settingsKey('library-settings-history-enabled'));
    expect(
      t
          .widget<KSwitchRow>(settingsKey('library-settings-history-enabled'))
          .onChanged,
      isNull,
    );
    expect(
      t
          .widget<KInputSurface>(settingsKey('library-settings-history-size'))
          .enabled,
      isFalse,
    );
    expect(api.settingsEdits, isEmpty);
  });

  testWidgets('外部修改禁写，调用原会话的重新加载入口', (t) async {
    api.saveBlock = SaveBlockKindView.externalModification;
    await mountLibrarySettings(t, api);
    expect(
      t.widget<KSwitchRow>(settingsKey('library-settings-recycle')).onChanged,
      isNull,
    );
    final feedback = find
        .ancestor(
          of: find.textContaining('密码库已被其他应用修改'),
          matching: find.byType(KNotice),
        )
        .first;
    final reloadRect = t.getRect(settingsKey('library-settings-reload'));
    final feedbackRect = t.getRect(feedback);
    expect(reloadRect.top, greaterThanOrEqualTo(feedbackRect.top));
    expect(reloadRect.bottom, lessThanOrEqualTo(feedbackRect.bottom));
    expect(
      feedbackRect.top,
      greaterThan(t.getRect(settingsKey('library-settings-recycle')).bottom),
    );
    await tapSettings(t, 'library-settings-reload');
    expect(api.reloaded, ['fixture-session']);
    expect(api.settingsEdits, isEmpty);
  });

  testWidgets('库名为空时常规设置输入框显示「未设置名称」占位提示', (t) async {
    api.name = '';
    await mountLibrarySettings(t, api);
    final nameField = t.widget<KInputSurface>(
      settingsKey('library-settings-name'),
    );
    expect(nameField.hint, '未设置名称');
    expect(find.text('未设置名称'), findsOneWidget);
  });

  testWidgets('保存库设置进行中显示加载指示器，完成后消失', (t) async {
    await mountLibrarySettings(t, api);
    api.librarySettingsSaveGate = Completer<void>();
    await t.ensureVisible(field('name'));
    await t.enterText(field('name'), '新合成库');
    await t.testTextInput.receiveAction(TextInputAction.done);
    await t.pump();
    await t.pump(const Duration(milliseconds: 50));
    expect(
      settingsKey('workspace-library-settings-saving-spinner'),
      findsOneWidget,
    );
    expect(find.text('正在保存…'), findsOneWidget);
    api.librarySettingsSaveGate!.complete();
    await t.pumpAndSettle();
    expect(
      settingsKey('workspace-library-settings-saving-spinner'),
      findsNothing,
    );
  });
}
