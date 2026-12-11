// Capture the route selected by AppShell after unlock. The facade fixture
// contains synthetic projections. Screenshots never request a revealed value.
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart'
    show PointerDeviceKind, kSecondaryMouseButton;
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart'
    show FontLoader, LogicalKeyboardKey, MethodChannel, rootBundle;
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart'
    show PlatformInt64Util;
import 'package:flutter_test/flutter_test.dart';
import 'package:keelune/src/rust/api/session_views.dart';
import 'package:keelune/src/rust/api/totp.dart';
import 'package:keelune/src/rust/api/workspace.dart';
import 'package:keelune/src/rust/api/workspace_draft.dart';
import 'package:keelune/src/rust/api/workspace_structure.dart';
import 'package:keelune/src/rust/frb_generated.dart';
import 'package:keelune/theme/theme.dart';
import 'package:material_ui/material_ui.dart';

import '../test/support/draft_fixture.dart';
import '../test/support/credentials_fixture.dart';
import '../test/support/workspace_fixture.dart';
import '../test/support/workspace_harness.dart';
import 'settings_harness.dart';

const destination = String.fromEnvironment('SHOTS_DIR');
const variants = [
  ('light', Brightness.light, false, KColorStyle.ocean),
  ('dark', Brightness.dark, false, KColorStyle.ocean),
  ('violet-light', Brightness.light, false, KColorStyle.violet),
  ('violet-dark', Brightness.dark, false, KColorStyle.violet),
  ('hc-light', Brightness.light, true, KColorStyle.ocean),
  ('hc-dark', Brightness.dark, true, KColorStyle.ocean),
];

Future<void> loadFonts() async {
  for (final (family, path) in const [
    ('ShotLatin', String.fromEnvironment('FONT_LATIN')),
    ('ShotHan', String.fromEnvironment('FONT_HAN')),
    ('Menlo', '/System/Library/Fonts/Menlo.ttc'),
  ]) {
    final bytes = await File(path).readAsBytes();
    await (FontLoader(
      family,
    )..addFont(Future.value(ByteData.sublistView(bytes)))).load();
  }
  await (FontLoader(
    'MaterialIcons',
  )..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'))).load();
}

Future<void> capture(
  WidgetTester tester,
  GlobalKey boundary,
  String name, {
  String prefix = 'workspace-',
}) async {
  await tester.runAsync(() async {
    for (final element in find.byType(Image).evaluate()) {
      await precacheImage((element.widget as Image).image, element);
    }
  });
  await tester.pump();
  await tester.runAsync(() async {
    final render =
        boundary.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final image = await render.toImage(pixelRatio: 2);
    try {
      final png = await image.toByteData(format: ui.ImageByteFormat.png);
      await File('$destination/$prefix$name.png')
          .writeAsBytes(png!.buffer.asUint8List());
    } finally {
      image.dispose();
    }
  });
}

ThemeData appearance(
  Brightness brightness,
  bool contrast,
  KColorStyle style, {
  KSurfaceMaterial material = KSurfaceMaterial.liquid,
  KIconPack iconPack = KIconPack.mingcute,
}) => keeluneTheme(
  brightness: brightness,
  highContrast: contrast,
  style: style,
  surfaceMaterial: material,
  iconPack: iconPack,
  fontFamily: 'ShotLatin',
  fontFamilyFallback: const ['ShotHan'],
);

void main() {
  final api = _WorkspaceShotFixture();
  RustLib.initMock(api: api);
  setUpAll(() {
    if (destination.isEmpty) throw StateError('请用 make shots 运行');
    Directory(destination).createSync(recursive: true);
  });
  setUp(() {
    api.resetCredentials();
    api.workspaceWriteRestriction =
        WriteRestrictionView.safePublicationUnavailable;
    api.resetReaderMedia();
    api.showMedia = false;
    api.browseReply = null;
    api.totpReply = null;
    api.initialWorkspaceScope = const BrowseScopeView(kind: ScopeKindView.all);
  });
  for (final (name, brightness, contrast, style) in variants) {
    testWidgets('收起侧栏仍呈现只读库身份 / $name', (t) async {
      await t.runAsync(loadFonts);
      final boundary = await mountWorkspace(
        t,
        api,
        size: const Size(1120, 760),
        theme: appearance(brightness, contrast, style),
      );
      await tapWorkspace(t, 'entry-synthetic');
      await capture(t, boundary, 'read-only-rail-$name');
      await tapWorkspace(t, 'workspace-library-info');
      await capture(t, boundary, 'read-only-rail-info-$name');
    });
  }
  for (final (name, brightness, contrast, style) in variants.take(4)) {
    testWidgets('全库计数、分组列表和共享库信息卡 / $name', (t) async {
      await t.runAsync(loadFonts);
      api.browseReply = (call) => call.scope.value == 'work'
          ? workspacePage(
              groups: workspaceRoot.children.first.children.take(1).toList(),
              entries: [workspaceRows.first, workspaceRows[2]],
              scopeName: '工作',
            )
          : workspacePage();
      for (final (surface, size) in const [
        ('desktop', Size(1280, 800)),
        ('phone', Size(390, 844)),
      ]) {
        final boundary = await mountWorkspace(
          t,
          api,
          size: size,
          theme: appearance(brightness, contrast, style),
          inputPlatform: surface == 'phone' && name == 'violet-dark'
              ? TargetPlatform.android
              : null,
        );
        if (surface == 'phone') await tapWorkspace(t, 'workspace-drawer');
        expect(find.text('5'), findsOneWidget);
        expect(find.text('2'), findsOneWidget);
        await capture(t, boundary, 'sidebar-counts-$surface-$name');
        await tapWorkspace(t, 'workspace-library-info');
        await capture(t, boundary, 'shared-info-$surface-$name');
        if (surface == 'phone') {
          await tapWorkspace(t, 'vault-info-close');
        } else {
          await t.sendKeyEvent(LogicalKeyboardKey.escape);
        }
        await t.pumpAndSettle();
        await tapWorkspace(t, 'group-work');
        expect(workspaceKey('workspace-section-A'), findsNothing);
        expect(workspaceKey('workspace-section-B'), findsNothing);
        await capture(t, boundary, 'group-no-sections-$surface-$name');
        await t.pumpWidget(const SizedBox());
        await t.pumpAndSettle();
      }
    });

    testWidgets('工作区移动、撤销和库设置 / $name', (t) async {
      await t.runAsync(loadFonts);
      api.workspaceWriteRestriction = null;
      final theme = appearance(brightness, contrast, style);
      for (final (surface, size) in const [
        ('desktop', Size(1280, 800)),
        ('phone', Size(390, 844)),
      ]) {
        api.resetStructure();
        api.showMedia = true;
        final mobile = surface == 'phone';
        final settings = await mountSettingsShot(
          t,
          api,
          mobile: mobile,
          size: mobile ? size : settingsWindowSize,
          brightness: brightness,
          highContrast: contrast,
          style: style,
        );
        await selectSettingsCategory(t, 'general');
        await capture(t, settings, 'library-settings-$surface-$name');
        await selectSettingsCategory(t, 'credentials');
        await t.ensureVisible(workspaceKey('library-credentials-save'));
        await t.pumpAndSettle();
        await capture(t, settings, 'credentials-$surface-$name');
        await selectSettingsCategory(t, 'general');
        final count = find.descendant(
          of: workspaceKey('library-settings-history-count'),
          matching: find.byType(EditableText),
        );
        await t.ensureVisible(count);
        await t.enterText(count, '1');
        await t.testTextInput.receiveAction(TextInputAction.done);
        await t.pumpAndSettle();
        await capture(t, settings, 'history-prune-$surface-$name');
        final boundary = await mountWorkspace(t, api, size: size, theme: theme);
        await tapWorkspace(t, 'entry-synthetic');
        if (surface == 'desktop' && name == 'light') {
          await t.tap(
            workspaceKey('entry-aurora'),
            kind: PointerDeviceKind.mouse,
            buttons: kSecondaryMouseButton,
          );
          await t.pumpAndSettle();
          expect(workspaceKey('workspace-entry-move'), findsOneWidget);
          await capture(t, boundary, 'context-menu-desktop-light');
          await t.sendKeyEvent(LogicalKeyboardKey.escape);
          await t.pumpAndSettle();
        }
        await tapWorkspace(t, 'workspace-entry-actions');
        await tapWorkspace(t, 'workspace-entry-move');
        await capture(t, boundary, 'move-target-$surface-$name');
        if (name == 'light') {
          await tapWorkspace(t, 'workspace-structure-target-ops');
          expect(api.committed, isEmpty);
          await capture(t, boundary, 'move-selected-$surface-$name');
        }
        await tapWorkspace(t, 'workspace-structure-cancel');
        await tapWorkspace(t, 'workspace-history');
        await tapWorkspace(t, 'history-version-0');
        await tapWorkspace(t, 'workspace-history-actions');
        await tapWorkspace(t, 'workspace-history-delete');
        await capture(t, boundary, 'history-delete-$surface-$name');
        await t.tap(find.text('取消'));
        await t.pumpAndSettle();
        await tapWorkspace(t, 'workspace-media-close');
        await tapWorkspace(t, 'workspace-entry-actions');
        await tapWorkspace(t, 'workspace-entry-remove');
        await capture(t, boundary, 'recycle-undo-$surface-$name');
        await t.pumpWidget(const SizedBox());
        await t.pumpAndSettle();
      }
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

    testWidgets('正式编辑器附件替换桌面和手机 / $name', (t) async {
      await t.runAsync(loadFonts);
      api.workspaceWriteRestriction = null;
      api.initialAttachments = [
        DraftAttachmentView(
          name: '合成交接清单_v2.txt',
          size: BigInt.from(148),
          state: DraftAttachmentStateView.saved,
          slowSaveWarning: false,
        ),
      ];
      final theme = appearance(brightness, contrast, style);
      const channel = MethodChannel('keelune/platform');
      final messenger = t.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(
        channel,
        (call) async => call.method == 'pickOpenFile'
            ? {
                'reference': 'fixture-attachment',
                'displayName': '合成交接清单_v2.txt',
              }
            : null,
      );
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      api.attachmentRequest = () => attachmentReply(
        effects: [
          EffectView.pickOpenFile(token: BigInt.from(71), extensions: const []),
        ],
      );
      api.attachmentReceipt = (_) => attachmentReply(
        status: DraftAttachmentStatusView.confirmReplacement(
          token: BigInt.from(72),
          name: '合成交接清单_v2.txt',
        ),
      );
      api.attachmentDecision = (replace) => attachmentReply(
        status: replace
            ? DraftAttachmentStatusView.accepted(
                draft: api.attachmentView(
                  DraftAttachmentView(
                    name: '合成交接清单_v2.txt',
                    size: BigInt.from(168),
                    state: DraftAttachmentStateView.replacement,
                    slowSaveWarning: false,
                  ),
                ),
              )
            : null,
      );
      for (final (surface, size) in const [
        ('desktop', Size(1280, 800)),
        ('phone', Size(390, 844)),
      ]) {
        api.current = null;
        final boundary = await mountWorkspace(t, api, size: size, theme: theme);
        await tapWorkspace(t, 'entry-synthetic');
        await tapWorkspace(t, 'workspace-edit-entry');
        final attach = workspaceKey('workspace-draft-add-attachment');
        await t.scrollUntilVisible(
          attach,
          280,
          scrollable: find
              .descendant(
                of: workspaceKey('workspace-draft-editor'),
                matching: find.byType(Scrollable),
              )
              .first,
        );
        await tapWorkspace(t, 'workspace-draft-add-attachment');
        await capture(t, boundary, 'draft-attachment-confirm-$surface-$name');
        await t.tap(find.text('替换'));
        await t.pumpAndSettle();
        await t.ensureVisible(find.text('168 B · 待替换'));
        await t.pumpAndSettle();
        await capture(t, boundary, 'draft-attachment-pending-$surface-$name');
      }
    });
  }
  for (final (name, brightness, contrast, style) in variants.take(4)) {
    testWidgets('正式工作区草稿桌面和手机 / $name', (t) async {
      await t.runAsync(loadFonts);
      api.workspaceWriteRestriction = null;
      final theme = appearance(brightness, contrast, style);
      for (final (surface, size) in const [
        ('desktop', Size(1280, 800)),
        ('phone', Size(390, 844)),
      ]) {
        final boundary = await mountWorkspace(t, api, size: size, theme: theme);
        await tapWorkspace(t, 'entry-synthetic');
        await capture(t, boundary, 'alignment-reader-$surface-$name');
        await tapWorkspace(t, 'workspace-edit-entry');
        await capture(t, boundary, 'alignment-editor-$surface-$name');
        final title = find.descendant(
          of: workspaceKey('workspace-draft-title'),
          matching: find.byType(EditableText),
        );
        await t.enterText(title, '合成评审账号');
        await t.pumpAndSettle();
        await capture(t, boundary, 'draft-$surface-$name');
        await tapWorkspace(t, 'workspace-draft-cancel');
        await capture(t, boundary, 'draft-discard-$surface-$name');
        await t.tap(find.text('放弃修改'));
        await t.pumpAndSettle();
      }
    });
  }
  for (final (name, brightness, contrast, style) in variants.take(2)) {
    testWidgets('版本与附件桌面和手机 / $name', (t) async {
      await t.runAsync(loadFonts);
      api.showMedia = true;
      final theme = appearance(brightness, contrast, style);
      final desktop = await mountWorkspace(t, api, theme: theme);
      await tapWorkspace(t, 'entry-synthetic');
      await capture(t, desktop, 'attachments-desktop-$name');
      await tapWorkspace(t, 'workspace-attachment-preview');
      await capture(t, desktop, 'attachment-preview-desktop-$name');
      await tapWorkspace(t, 'workspace-media-close');
      await tapWorkspace(t, 'workspace-history');
      await capture(t, desktop, 'history-desktop-$name');
      final phone = await mountWorkspace(
        t,
        api,
        size: const Size(390, 844),
        theme: theme,
      );
      await tapWorkspace(t, 'entry-synthetic');
      await capture(t, phone, 'attachments-phone-$name');
      await tapWorkspace(t, 'workspace-attachment-preview');
      await capture(t, phone, 'attachment-preview-phone-$name');
      await tapWorkspace(t, 'workspace-media-close');
      await tapWorkspace(t, 'workspace-history');
      await capture(t, phone, 'history-list-phone-$name');
      await tapWorkspace(t, 'history-version-0');
      await capture(t, phone, 'history-version-phone-$name');
    });
  }
  for (final (name, brightness, contrast, style) in variants) {
    testWidgets('独立密码生成器桌面和手机 / $name', (t) async {
      await t.runAsync(loadFonts);
      final theme = appearance(brightness, contrast, style);
      final desktop = await mountWorkspace(t, api, theme: theme);
      await tapWorkspace(t, 'workspace-generator');
      await capture(t, desktop, 'generator-desktop-random-$name');
      await t.tap(find.text('易记密码短语'));
      await t.pumpAndSettle();
      await capture(t, desktop, 'generator-desktop-phrase-$name');
      final phone = await mountWorkspace(
        t,
        api,
        size: const Size(390, 844),
        theme: theme,
      );
      await tapWorkspace(t, 'workspace-drawer');
      await tapWorkspace(t, 'workspace-generator');
      await capture(t, phone, 'generator-phone-random-$name');
      await t.tap(find.text('易记密码短语'));
      await t.pumpAndSettle();
      await capture(t, phone, 'generator-phone-phrase-$name');
    });

    testWidgets('正式工作区桌面和手机 / $name', (t) async {
      await t.runAsync(loadFonts);
      final theme = appearance(brightness, contrast, style);
      final desktop = await mountWorkspace(t, api, theme: theme);
      await capture(t, desktop, 'desktop-list-$name');
      await tapWorkspace(t, 'entry-synthetic');
      await capture(t, desktop, 'desktop-reader-$name');
      final phone = await mountWorkspace(
        t,
        api,
        size: const Size(390, 844),
        theme: theme,
      );
      await capture(t, phone, 'phone-list-$name');
      await tapWorkspace(t, 'workspace-drawer');
      await capture(t, phone, 'phone-drawer-$name');
      await tapWorkspace(t, 'workspace-favorites');
      await tapWorkspace(t, 'entry-synthetic');
      await capture(t, phone, 'phone-reader-$name');
    });
  }

  for (final (pack, material, brightness, contrast) in const [
    (KIconPack.mingcute, KSurfaceMaterial.standard, Brightness.dark, false),
    (KIconPack.solar, KSurfaceMaterial.liquid, Brightness.dark, false),
    (KIconPack.phosphor, KSurfaceMaterial.standard, Brightness.light, true),
    (KIconPack.hugeicons, KSurfaceMaterial.standard, Brightness.dark, true),
  ]) {
    testWidgets('三栏阅读与编辑外观 / ${pack.name}', (t) async {
      await t.runAsync(loadFonts);
      api.workspaceWriteRestriction = null;
      final boundary = await mountWorkspace(
        t,
        api,
        theme: appearance(
          brightness,
          contrast,
          KColorStyle.ocean,
          material: material,
          iconPack: pack,
        ),
      );
      final mode = '${contrast ? 'hc-' : ''}${brightness.name}';
      final name = 'desktop-${pack.name}-${material.name}-$mode';
      await tapWorkspace(t, 'entry-synthetic');
      await capture(t, boundary, 'reader-$name');
      await tapWorkspace(t, 'workspace-edit-entry');
      await capture(t, boundary, 'editor-$name');
    });
  }

  testWidgets('最小窗口的放大字号阅读与编辑', (t) async {
    await t.runAsync(loadFonts);
    api.workspaceWriteRestriction = null;
    final boundary = await mountWorkspace(
      t,
      api,
      size: const Size(700, 600),
      textScale: 1.3,
      theme: appearance(Brightness.light, false, KColorStyle.ocean),
    );
    await tapWorkspace(t, 'entry-synthetic');
    await capture(t, boundary, 'minimum-reader-text130');
    await tapWorkspace(t, 'workspace-edit-entry');
    await capture(t, boundary, 'minimum-editor-text130');
  });

  for (final (surface, size) in const [
    ('desktop', Size(1280, 800)),
    ('phone', Size(390, 844)),
  ]) {
    testWidgets('草稿生成器填入与编辑面板 / $surface', (t) async {
      await t.runAsync(loadFonts);
      api.workspaceWriteRestriction = null;
      api.browseReply = (call) => call.scope.value == 'work'
          ? workspacePage(
              groups: workspaceRoot.children.first.children,
              entries: [workspaceRows.first, workspaceRows[2]],
              scopeName: '工作',
            )
          : workspacePage(selectedMatches: call.selectedId != null);
      final boundary = await mountWorkspace(
        t,
        api,
        size: size,
        theme: appearance(Brightness.light, false, KColorStyle.ocean),
      );
      await tapWorkspace(t, 'entry-synthetic');
      await tapWorkspace(t, 'workspace-edit-entry');
      await tapWorkspace(t, 'workspace-draft-group');
      expect(find.text('选定此分组'), findsOneWidget);
      await capture(t, boundary, 'draft-group-$surface');
      await t.sendKeyEvent(LogicalKeyboardKey.escape);
      await t.pumpAndSettle();
      await tapWorkspace(t, 'draft-generate-password');
      expect(workspaceKey('generator-use').hitTestable(), findsOneWidget);
      await capture(t, boundary, 'draft-generator-$surface');
      await tapWorkspace(t, 'generator-use');
      expect(api.filled, hasLength(1));
      await capture(t, boundary, 'draft-generator-filled-$surface');
      for (final (name, visible) in [
        ('tags', workspaceKey('draft-tag-团队')),
        ('totp', workspaceKey('workspace-draft-prompt-input')),
      ]) {
        final key = 'workspace-draft-$name';
        await t.scrollUntilVisible(
          workspaceKey(key),
          280,
          scrollable: find
              .descendant(
                of: workspaceKey('workspace-draft-editor'),
                matching: find.byType(Scrollable),
              )
              .first,
        );
        await tapWorkspace(t, key);
        if (name == 'totp' &&
            workspaceKey('workspace-totp-manual').evaluate().isNotEmpty) {
          await tapWorkspace(t, 'workspace-totp-manual');
        }
        expect(visible, findsOneWidget);
        await capture(t, boundary, 'draft-$name-$surface');
        await t.sendKeyEvent(LogicalKeyboardKey.escape);
        await t.pumpAndSettle();
      }
    });

    testWidgets('分组重命名、恢复选址与永久删除 / $surface', (t) async {
      await t.runAsync(loadFonts);
      api.workspaceWriteRestriction = null;
      final theme = appearance(Brightness.light, false, KColorStyle.ocean);
      api.initialWorkspaceScope = const BrowseScopeView(
        kind: ScopeKindView.group,
        value: 'work',
      );
      api.browseReply = (_) => workspacePage(
        groups: workspaceRoot.children.first.children,
        entries: [workspaceRows.first, workspaceRows[2]],
        scopeName: '工作',
      );
      final group = await mountWorkspace(t, api, size: size, theme: theme);
      await tapWorkspace(t, 'workspace-group-actions');
      await t.tap(find.text('重命名'));
      await t.pumpAndSettle();
      await t.enterText(workspaceKey('workspace-structure-name'), '项目资料');
      await t.pumpAndSettle();
      await capture(t, group, 'rename-group-$surface');
      await tapWorkspace(t, 'workspace-structure-cancel');

      api.initialWorkspaceScope = const BrowseScopeView(
        kind: ScopeKindView.recycle,
      );
      api.browseReply = (_) =>
          workspacePage(entries: [recycledWorkspaceEntry], inRecycle: true);
      final recycle = await mountWorkspace(t, api, size: size, theme: theme);
      await tapWorkspace(t, 'entry-retired');
      await tapWorkspace(t, 'workspace-entry-restore');
      await tapWorkspace(t, 'workspace-structure-target-work');
      expect(
        workspaceKey('workspace-structure-select').hitTestable(),
        findsOneWidget,
      );
      expect(api.committed, isEmpty);
      await capture(t, recycle, 'restore-selected-$surface');
      await tapWorkspace(t, 'workspace-structure-cancel');
      await tapWorkspace(t, 'workspace-entry-actions');
      await tapWorkspace(t, 'workspace-entry-remove');
      expect(find.text('永久删除？'), findsOneWidget);
      await capture(t, recycle, 'delete-permanently-$surface');
    });

    testWidgets('图片附件与删除最后一个历史版本 / $surface', (t) async {
      await t.runAsync(loadFonts);
      api.workspaceWriteRestriction = null;
      api.showMedia = true;
      // Use a bundled brand mark as a recognizable synthetic attachment.
      api.imagePreviewBytes = File('assets/branding/keelune-mark.png')
          .readAsBytesSync();
      api.deleted.add(('synthetic', 'older', true));
      final boundary = await mountWorkspace(
        t,
        api,
        size: size,
        theme: appearance(Brightness.light, false, KColorStyle.ocean),
      );
      await tapWorkspace(t, 'entry-synthetic');
      final image = workspaceKey('workspace-attachment-image');
      await t.runAsync(() async {
        await tapWorkspace(t, 'workspace-attachment-preview');
        // Engine image decoding uses the real clock.
        final deadline = DateTime.now().add(const Duration(seconds: 5));
        while (image.evaluate().isEmpty && DateTime.now().isBefore(deadline)) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
          await t.pump();
        }
      });
      expect(image, findsOneWidget);
      await capture(t, boundary, 'attachment-image-$surface');
      await tapWorkspace(t, 'workspace-media-close');
      await tapWorkspace(t, 'workspace-history');
      await tapWorkspace(t, 'history-version-0');
      await tapWorkspace(t, 'workspace-history-actions');
      await tapWorkspace(t, 'workspace-history-delete');
      await t.tap(find.text('永久删除'));
      await t.pumpAndSettle();
      expect(find.text('暂无历史版本'), findsOneWidget);
      await capture(t, boundary, 'history-empty-$surface');
    });
  }

  testWidgets('真实详情中的验证码使用固定宽度的倒计时', (t) async {
    await t.runAsync(loadFonts);
    api.totpReply = (id) => id == 'synthetic'
        ? TotpCodeView(
            code: '482619',
            validUntilMs: PlatformInt64Util.from(
              DateTime.now().millisecondsSinceEpoch + 9000,
            ),
          )
        : null;
    for (final (surface, size) in const [
      ('desktop', Size(1280, 800)),
      ('phone', Size(390, 844)),
    ]) {
      final boundary = await mountWorkspace(
        t,
        api,
        size: size,
        theme: appearance(Brightness.light, false, KColorStyle.ocean),
      );
      await tapWorkspace(t, 'entry-synthetic');
      await t.ensureVisible(workspaceKey('workspace-copy-totp'));
      expect(find.text('482 619'), findsOneWidget);
      await capture(t, boundary, '$surface-otp');
    }
  });

  testWidgets('正式工作区折叠侧栏和中等宽度，放大字体及长内容', (t) async {
    await t.runAsync(loadFonts);
    for (final (name, size) in const [
      ('medium', Size(740, 800)),
      ('expanded', Size(1024, 768)),
    ]) {
      final boundary = await mountWorkspace(
        t,
        api,
        size: size,
        theme: appearance(Brightness.light, false, KColorStyle.ocean),
        textScale: 1.3,
      );
      await tapWorkspace(t, 'entry-synthetic');
      await capture(t, boundary, '$name-reader-text130');
    }
  });

  testWidgets('正式工作区空库、读取失败、搜索、只读', (t) async {
    await t.runAsync(loadFonts);
    final theme = appearance(Brightness.light, false, KColorStyle.ocean);
    for (final (surface, size) in const [
      ('desktop', Size(1280, 800)),
      ('phone', Size(390, 844)),
    ]) {
      api.browseReply = (_) => workspacePage(entries: []);
      final empty = await mountWorkspace(t, api, size: size, theme: theme);
      await capture(t, empty, '$surface-empty');
      api.browseReply = (_) => throw OpenErrorView.permissionDenied;
      final error = await mountWorkspace(t, api, size: size, theme: theme);
      await capture(t, error, '$surface-error');
      api.browseReply = (call) => switch (call.query) {
        '' => workspacePage(),
        '部署' => workspacePage(entries: [workspaceRows[3]]),
        _ => workspacePage(entries: [workspaceRows.first, atlasNamesake]),
      };
      final search = await mountWorkspace(
        t,
        api,
        size: size,
        theme: theme,
        readOnly: true,
      );
      await searchWorkspace(t, 'atlas');
      await capture(t, search, '$surface-search');
      await tapWorkspace(t, 'workspace-sort');
      await capture(t, search, '$surface-sort');
      await t.sendKeyEvent(LogicalKeyboardKey.escape);
      await t.pumpAndSettle();
      await searchWorkspace(t, '部署');
      await capture(t, search, '$surface-note-search');
      await searchWorkspace(t, 'atlas');
      if (surface == 'phone') {
        await tapWorkspace(t, 'workspace-drawer');
      } else {
        await tapWorkspace(t, 'entry-synthetic');
      }
      await capture(t, search, '$surface-readonly');
      await tapWorkspace(t, 'workspace-tags');
      expect(workspaceKey('workspace-tag-团队'), findsOneWidget);
      await capture(t, search, '$surface-tag-filter');
    }
  });
  testWidgets('分组下钻、标签、收藏及回收站阅读', (t) async {
    await t.runAsync(loadFonts);
    final theme = appearance(Brightness.light, false, KColorStyle.ocean);
    final prod = workspaceRoot.children.first.children.first.children.first;
    const cases = [
      ('group', BrowseScopeView(kind: ScopeKindView.group, value: 'prod')),
      ('tag', BrowseScopeView(kind: ScopeKindView.tag, value: '团队')),
      ('favorites', BrowseScopeView(kind: ScopeKindView.favorites)),
      ('recycle', BrowseScopeView(kind: ScopeKindView.recycle)),
      (
        'recycle-group',
        BrowseScopeView(kind: ScopeKindView.group, value: 'archive'),
      ),
    ];
    for (final (surface, size) in const [
      ('desktop', Size(1280, 800)),
      ('phone', Size(390, 844)),
    ]) {
      for (final (scene, scope) in cases) {
        api.initialWorkspaceScope = scope;
        api.browseReply = (_) => switch (scope) {
          BrowseScopeView(kind: ScopeKindView.group, value: 'archive') =>
            workspacePage(
              entries: [recycledWorkspaceEntry],
              scopeName: recycledWorkspaceEntry.groupName,
              inRecycle: true,
              parentScope: const BrowseScopeView(kind: ScopeKindView.recycle),
            ),
          BrowseScopeView(kind: ScopeKindView.group) => workspacePage(
            groups: prod.children,
            entries: [workspaceRows[3]],
            scopeName: prod.name,
            parentScope: const BrowseScopeView(
              kind: ScopeKindView.group,
              value: 'ops',
            ),
          ),
          BrowseScopeView(kind: ScopeKindView.tag) => workspacePage(
            entries: [workspaceRows[0], workspaceRows[1]],
            scopeName: '团队',
          ),
          BrowseScopeView(kind: ScopeKindView.favorites) => workspacePage(
            entries: [workspaceRows[0], workspaceRows[2]],
          ),
          BrowseScopeView(kind: ScopeKindView.recycle) => workspacePage(
            inRecycle: true,
            entries: [recycledWorkspaceEntry],
          ),
          _ => workspacePage(),
        };
        final screen = await mountWorkspace(t, api, size: size, theme: theme);
        await capture(t, screen, '$surface-$scene');
        if (scene == 'recycle') {
          await tapWorkspace(t, 'entry-retired');
          await capture(t, screen, '$surface-recycle-reader');
        }
        if (scene == 'group') {
          await tapWorkspace(t, 'entry-brief');
          await capture(t, screen, '$surface-note');
        }
      }
    }
  });
}

class _WorkspaceShotFixture extends CredentialsFixture {
  @override
  StructurePreviewView crateApiWorkspaceStructureWorkspacePreviewStructure({
    required String session,
    required StructureIntentView intent,
  }) {
    final preview = super.crateApiWorkspaceStructureWorkspacePreviewStructure(
      session: session,
      intent: intent,
    );
    if (intent.kind == StructureIntentKindView.remove &&
        intent.object?.id == recycledWorkspaceEntry.id) {
      return StructurePreviewView(
        reference: preview.reference,
        action: StructureActionView.deletePermanently,
        destination: StructureDestinationKindView.none,
        needsConfirmation: true,
        name: recycledWorkspaceEntry.title,
      );
    }
    return preview;
  }
}
