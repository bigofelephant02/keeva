import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:flutter_test/flutter_test.dart';
import 'package:keeva/pages/app_shell.dart';
import 'package:keeva/src/rust/api/session.dart';
import 'package:keeva/src/rust/api/session_views.dart';
import 'package:keeva/src/rust/api/ui.dart';
import 'package:keeva/src/rust/api/totp.dart';
import 'package:keeva/src/rust/api/vault.dart';
import 'package:keeva/src/rust/api/workspace.dart';
import 'package:keeva/src/rust/api/workspace_media.dart';
import 'package:keeva/src/rust/frb_generated.dart';
import 'package:keeva/theme/theme.dart';
import 'package:keeva/ui/glyphs.dart';
import 'package:keeva/ui/ui.dart';
import 'package:material_ui/material_ui.dart';

import 'support/reader_media_fixture.dart';
import 'support/structure_fixture.dart';
import 'support/workspace_fixture.dart';
import 'support/workspace_harness.dart';

Future<void> _openImagePreview(WidgetTester t, Finder ready) async {
  await t.runAsync(() async {
    final trigger = workspaceKey('workspace-attachment-preview');
    await t.ensureVisible(trigger);
    await t.tap(trigger);
    await t.pump();
    // The engine decodes outside the test clock.
    final deadline = DateTime.now().add(const Duration(seconds: 2));
    while (ready.evaluate().isEmpty && DateTime.now().isBefore(deadline)) {
      await Future<void>.delayed(const Duration(milliseconds: 1));
      await t.pump();
    }
  });
  await t.pumpAndSettle();
}

class _ReaderFixture extends WorkspaceStructureFixture {
  List<EventView> copyEvents = const [];
  bool largeAttachment = false;

  @override
  CommandResultView crateApiWorkspaceMediaWorkspaceHistoryCopy({
    required String session,
    required String entryId,
    required String versionId,
    required String key,
  }) {
    super.crateApiWorkspaceMediaWorkspaceHistoryCopy(
      session: session,
      entryId: entryId,
      versionId: versionId,
      key: key,
    );
    return CommandResultView(
      stateSeq: BigInt.zero,
      changed: false,
      events: copyEvents,
    );
  }

  @override
  List<WorkspaceAttachmentView> crateApiWorkspaceMediaWorkspaceAttachments({
    required String session,
    required String entryId,
    String? versionId,
  }) => [
    ...super.crateApiWorkspaceMediaWorkspaceAttachments(
      session: session,
      entryId: entryId,
      versionId: versionId,
    ),
    if (largeAttachment)
      attachmentView(
        id: 'large',
        name: '合成大附件.bin',
        size: BigInt.from(10 * 1024 * 1024),
        previewable: false,
        slowSaveWarning: true,
      ),
  ];
}

void main() {
  final api = _ReaderFixture();
  RustLib.initMock(api: api);
  setUp(() {
    api
      ..resetStructure()
      ..resetReaderMedia()
      ..totpReply = null
      ..largeAttachment = false
      ..copyEvents = const [];
  });

  Finder versionField(String control) => find.descendant(
    of: workspaceKey('workspace-history-detail'),
    matching: workspaceKey(control),
  );

  Finder mediaSurface() => find
      .descendant(
        of: find.byType(KDialogShell),
        matching: find.byType(KGlassSurface),
      )
      .first;

  void expectBottomSheetMedia(WidgetTester t) {
    final bounds = t.getRect(find.byType(KDialogShell));
    final panel = t.getRect(mediaSurface());
    expect(panel.left, closeTo(bounds.left, 1));
    expect(panel.right, closeTo(bounds.right, 1));
    expect(panel.width, closeTo(bounds.width, 1));
    expect(panel.bottom, closeTo(bounds.bottom, 1));
  }

  testWidgets('指针输入下缩窄窗口仍可从相同行高打开历史', (t) async {
    await mountWorkspace(t, api, inputPlatform: TargetPlatform.macOS);
    await tapWorkspace(t, 'entry-synthetic');
    final history = workspaceKey('workspace-history');
    final wideHeight = t.getSize(history).height;
    t.view.physicalSize = const Size(390, 800);
    await t.pumpAndSettle();
    await t.scrollUntilVisible(
      history,
      250,
      scrollable: find.descendant(
        of: find.byKey(const PageStorageKey('reader-synthetic')),
        matching: find.byType(Scrollable),
      ),
    );
    expect(t.getSize(history).height, wideHeight);
    await tapWorkspace(t, 'workspace-history');
    expect(workspaceKey('history-version-0').hitTestable(), findsOneWidget);
  });

  testWidgets('历史版显示和复制转发所选版本，切换版本清除已显示值', (t) async {
    await mountWorkspace(t, api);
    await tapWorkspace(t, 'entry-synthetic');
    await tapWorkspace(t, 'workspace-history');
    expect(t.getSize(mediaSurface()).width, KReadMedia.historyWidth);
    final dialog = find.byType(KDialogShell);
    final versionList = find.byKey(
      const PageStorageKey('workspace-history-version-list'),
    );
    final divider = find
        .descendant(of: dialog, matching: find.byType(Divider))
        .first;
    expect(
      t.getTopLeft(divider).dy,
      greaterThan(t.getBottomLeft(workspaceKey('workspace-media-close')).dy),
    );
    expect(
      t.getBottomLeft(divider).dy,
      closeTo(t.getTopLeft(versionList).dy, 1),
    );
    final details = workspaceKey('workspace-history-detail');
    final fieldCard = find.descendant(
      of: details,
      matching: workspaceKey('workspace-field-card'),
    );
    expect(
      t.getTopRight(workspaceKey('workspace-history-actions')).dx,
      closeTo(t.getTopRight(fieldCard).dx, 1),
    );
    expect(find.text('交接时使用的标题'), findsOneWidget);
    await t.ensureVisible(versionField('reveal-Password'));
    await t.tap(versionField('reveal-Password'));
    await t.pumpAndSettle();
    expect(api.revealed.single.version, 'newer');
    expect(find.text(ReaderMediaFixture.revealedHistoryValue), findsOneWidget);
    await tapWorkspace(t, 'history-version-1');
    expect(find.text('首次创建时的标题'), findsOneWidget);
    expect(find.text(ReaderMediaFixture.revealedHistoryValue), findsNothing);
    await t.ensureVisible(versionField('copy-Password'));
    await t.tap(versionField('copy-Password'));
    await t.pumpAndSettle();
    expect(api.copied.single.entry, 'synthetic');
    expect(api.copied.single.version, 'older');

    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pumpAndSettle();
    expect(workspaceKey('workspace-history-detail'), findsNothing);
    final origin = find.descendant(
      of: workspaceKey('workspace-history'),
      matching: find.byType(FocusableActionDetector),
    );
    expect(
      t.widget<FocusableActionDetector>(origin).focusNode?.hasFocus,
      isTrue,
    );
  });

  testWidgets('历史复制只在成功回执后显示对勾，并按时还原', (t) async {
    await mountWorkspace(t, api);
    await tapWorkspace(t, 'entry-synthetic');
    await tapWorkspace(t, 'workspace-history');
    final copy = versionField('copy-Password');
    await t.ensureVisible(copy);
    await t.tap(copy);
    await t.pump();
    expect(t.widget<KIconAction>(copy).glyph, Glyph.copy);
    await t.pump(KDurations.repeatGuard);
    api.copyEvents = [
      EventView.clipboardCopied(
        source: ClipboardSourceView.history,
        field: const ClipboardFieldView.password(),
        clearAfterMs: BigInt.from(15000),
      ),
    ];
    await t.tap(copy);
    await t.pump();
    expect(t.widget<KIconAction>(copy).glyph, Glyph.check);
    expect(find.text('已复制历史版本 · 密码'), findsOneWidget);
    expect(find.text('15 秒后清除'), findsOneWidget);
    await t.pump(KDurations.fieldCopied - const Duration(milliseconds: 1));
    expect(t.widget<KIconAction>(copy).glyph, Glyph.check);
    await t.pump(const Duration(milliseconds: 1));
    expect(t.widget<KIconAction>(copy).glyph, Glyph.copy);
  });

  testWidgets('验证码和附件同卡分行，大附件显示体积和保存提示', (t) async {
    api.largeAttachment = true;
    api.totpReply = (_) => TotpCodeView(
      digits: 6,
      nextCode: '654321',
      period: 30,
      code: '12345678',
      validUntilMs: DateTime.now().millisecondsSinceEpoch + 60000,
    );
    await mountWorkspace(t, api);
    await tapWorkspace(t, 'entry-synthetic');
    final related = workspaceKey('workspace-related-card');
    Finder inside(Finder item) => find.descendant(of: related, matching: item);
    expect(inside(find.text('1234 5678')), findsOneWidget);
    expect(
      inside(workspaceKey('workspace-attachment-export')),
      findsNWidgets(3),
    );
    expect(inside(find.byType(Divider)), findsNWidgets(3));
    expect(inside(find.text('148 B')), findsOneWidget);
    expect(inside(find.text('9.6 KB')), findsOneWidget);
    expect(inside(find.text('10.0 MB · 较大附件，保存可能较慢')), findsOneWidget);
  });

  testWidgets('删除末个历史版本后收缩对话框并显示空态', (t) async {
    api.deleted.add(('synthetic', 'older', true));
    await mountWorkspace(t, api);
    await tapWorkspace(t, 'entry-synthetic');
    await tapWorkspace(t, 'workspace-history');
    final surface = mediaSurface();
    final fullHeight = t.getSize(surface).height;
    await tapWorkspace(t, 'workspace-history-actions');
    await tapWorkspace(t, 'workspace-history-delete');
    expect(
      t.widget<KConfirmation>(find.byType(KConfirmation)).subject,
      isNotEmpty,
    );
    await t.tap(find.text('永久删除'));
    await t.pumpAndSettle();
    expect(find.text('暂无历史版本'), findsOneWidget);
    expect(t.getSize(surface).height, lessThan(fullHeight));
    final divider = find.descendant(
      of: surface,
      matching: find.byType(Divider),
    );
    expect(
      t.getBottomLeft(surface).dy - t.getBottomLeft(divider).dy,
      closeTo(KLayout.historyEmptyHeight, 1),
    );
    final close = find.descendant(
      of: workspaceKey('workspace-media-close'),
      matching: find.byType(FocusableActionDetector),
    );
    expect(
      t.widget<FocusableActionDetector>(close).focusNode?.hasFocus,
      isTrue,
    );
    expect(workspaceKey('workspace-history-detail'), findsNothing);
    await tapWorkspace(t, 'workspace-media-close');
    expect(find.byType(KDialogShell), findsNothing);
  });

  testWidgets('长标题可完整查看且首个历史版本可选', (t) async {
    final title = '${'甲' * 767}乙';
    api.browseReply = (call) => workspacePage(
      selectedMatches: call.selectedId != null,
      entries: [
        BrowseEntryView(
          id: 'synthetic',
          title: title,
          groupId: 'root',
          titleSection: 'J',
          groupName: '合成分组',
          favorite: false,
          recycled: false,
          safeNote: false,
          glyph: EntryGlyphKindView.key,
          toneSlot: 0,
          removeMenu: RemoveMenuKindView.moveToRecycle,
        ),
      ],
    );
    await mountWorkspace(t, api, size: const Size(700, 600), textScale: 1.3);
    await tapWorkspace(t, 'entry-synthetic');
    await t.scrollUntilVisible(
      workspaceKey('workspace-history'),
      320,
      scrollable: find
          .descendant(
            of: find.byKey(const PageStorageKey('reader-synthetic')),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tapWorkspace(t, 'workspace-history');
    expect(workspaceKey('history-version-0').hitTestable(), findsOneWidget);
    final preview = find.descendant(
      of: find.byType(KDialogShell),
      matching: find.byWidgetPredicate(
        (w) => w is Text && w.data == title && w.maxLines == 2,
      ),
    );
    final previewHeight = t.getSize(preview).height;
    await t.tap(find.text('查看完整标题'));
    await t.pumpAndSettle();
    final fullTitle = find.descendant(
      of: find.byType(KDialogShell),
      matching: find.byWidgetPredicate(
        (w) => w is Text && w.data == title && w.maxLines == null,
      ),
    );
    final scrollable = Scrollable.of(t.element(fullTitle));
    expect(scrollable.position.maxScrollExtent, greaterThan(0));
    final titleViewport = find
        .ancestor(of: fullTitle, matching: find.byType(SingleChildScrollView))
        .first;
    expect(t.getSize(titleViewport).height, greaterThan(previewHeight));
    expect(t.takeException(), isNull);
    await t.drag(titleViewport, const Offset(0, -2000));
    await t.pumpAndSettle();
    expect(scrollable.position.extentAfter, 0);
    expect(workspaceKey('history-version-0').hitTestable(), findsOneWidget);
    await t.tap(find.text('收起标题'));
    await t.pumpAndSettle();
    await tapWorkspace(t, 'history-version-1');
    final firstVersion = workspaceKey('history-version-0').hitTestable();
    expect(t.widget<KListAction>(firstVersion).selected, isFalse);
    await t.tap(firstVersion);
    await t.pumpAndSettle();
    expect(t.widget<KListAction>(firstVersion).selected, isTrue);
  });

  testWidgets('手机先显示版本列表，返回版本列表仍能选择前一个版本', (t) async {
    await mountWorkspace(
      t,
      api,
      size: const Size(390, 844),
      inputPlatform: TargetPlatform.iOS,
      textScale: 1.3,
    );
    await tapWorkspace(t, 'entry-synthetic');
    await t.scrollUntilVisible(
      workspaceKey('workspace-history'),
      250,
      scrollable: find.descendant(
        of: find.byKey(const PageStorageKey('reader-synthetic')),
        matching: find.byType(Scrollable),
      ),
    );
    expect(
      t.getSize(workspaceKey('workspace-history')).height,
      greaterThanOrEqualTo(KControlMetrics.touch.target),
    );
    await tapWorkspace(t, 'workspace-history');
    expectBottomSheetMedia(t);
    expect(workspaceKey('history-version-0'), findsOneWidget);
    expect(workspaceKey('workspace-history-detail'), findsNothing);
    await tapWorkspace(t, 'history-version-1');
    expect(find.text('首次创建时的标题'), findsOneWidget);
    await tapWorkspace(t, 'workspace-history-back');
    expect(workspaceKey('history-version-1'), findsOneWidget);
    expect(workspaceKey('workspace-history-detail'), findsNothing);
    await tapWorkspace(t, 'history-version-0');
    expect(find.text('交接时使用的标题'), findsOneWidget);
    expect(workspaceKey('workspace-media-close'), findsOneWidget);
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    await tapWorkspace(t, 'workspace-attachment-preview');
    expectBottomSheetMedia(t);
  });

  testWidgets('只调用支持预览的当前附件，锁定卸载预览', (t) async {
    await mountWorkspace(t, api, readOnly: true);
    await tapWorkspace(t, 'entry-synthetic');
    expect(find.textContaining('_v2.txt'), findsOneWidget);
    final preview = workspaceKey('workspace-attachment-preview');
    expect(preview, findsOneWidget);
    expect(api.previewed, isEmpty);
    await tapWorkspace(t, 'workspace-attachment-preview');
    expect(t.getSize(mediaSurface()).width, KReadMedia.historyWidth);
    expect(api.previewed.single.attachment, 'current-note');
    expect(api.previewed.single.version, isNull);
    expect(workspaceKey('workspace-attachment-content'), findsOneWidget);
    final host = t.widget<AppShell>(find.byType(AppShell)).host;
    await host.run(lock());
    await t.pumpAndSettle();
    expect(workspaceKey('workspace-attachment-content'), findsNothing);
    expect(workspaceKey('password'), findsOneWidget);
  });

  for (final lockPreview in [false, true]) {
    testWidgets('图片预览显示首帧并在${lockPreview ? '锁定' : '关闭'}时释放', (t) async {
      api.showPngPreview();
      await mountWorkspace(t, api, readOnly: true);
      await tapWorkspace(t, 'entry-synthetic');
      final preview = workspaceKey('workspace-attachment-image');
      // Finish loading the workspace's non-sensitive assets before sampling.
      await t.runAsync(() async {
        for (final element in find.byType(Image).evaluate()) {
          await precacheImage((element.widget as Image).image, element);
        }
      });
      await t.pumpAndSettle();
      final cache = PaintingBinding.instance.imageCache;
      final cachedBefore = (cache.currentSize, cache.liveImageCount);
      await _openImagePreview(t, preview);
      final image = t.widget<RawImage>(preview).image!;
      final frame = find
          .ancestor(of: preview, matching: find.byType(ColoredBox))
          .first;
      final frameBounds = t.getRect(frame);
      final imageBounds = t.getRect(preview);
      expect(imageBounds.left - frameBounds.left, KSpace.md);
      expect(frameBounds.right - imageBounds.right, KSpace.md);
      expect((image.width, image.height), (2, 1));
      expect(api.imagePreviewBytes, everyElement(0));
      expect((cache.currentSize, cache.liveImageCount), cachedBefore);
      if (lockPreview) {
        final host = t.widget<AppShell>(find.byType(AppShell)).host;
        await host.run(lock());
        await t.pumpAndSettle();
      } else {
        await tapWorkspace(t, 'workspace-media-close');
      }
      expect(preview, findsNothing);
      expect(image.debugDisposed, isTrue);
      expect(image.debugGetOpenHandleStackTraces(), isEmpty);
      expect(api.previewed.single.attachment, 'current-note');
    });
  }

  testWidgets('损坏的图片不能解码，清理字节后仍可关闭', (t) async {
    api.showPngPreview(damaged: true);
    await mountWorkspace(t, api);
    await tapWorkspace(t, 'entry-synthetic');
    final error = workspaceKey('workspace-attachment-decode-error');
    await _openImagePreview(t, error);
    expect(find.text('无法显示此图片，文件可能已损坏或格式不受支持'), findsOneWidget);
    expect(workspaceKey('workspace-attachment-image'), findsNothing);
    expect(api.imagePreviewBytes, everyElement(0));
    expect(t.takeException(), isNull);
    await tapWorkspace(t, 'workspace-media-close');
    expect(error, findsNothing);
    expect(
      workspaceKey('workspace-attachment-preview').hitTestable(),
      findsOneWidget,
    );
  });

  testWidgets('当前和历史同名附件保存到不同的版本引用', (t) async {
    await mountWorkspace(t, api);
    await tapWorkspace(t, 'entry-synthetic');
    final current = workspaceKey('workspace-attachment-export').first;
    await t.ensureVisible(current);
    await t.tap(current);
    await t.pumpAndSettle();
    expect(api.exported.single.attachment, 'current-note');
    expect(api.exported.single.version, isNull);

    await tapWorkspace(t, 'workspace-history');
    final historyExport = versionField('workspace-attachment-export');
    await t.ensureVisible(historyExport);
    await t.tap(historyExport);
    await t.pumpAndSettle();
    final exported = api.exported.last;
    expect(exported.entry, api.exported.first.entry);
    expect(exported.attachment, 'old-note');
    expect(exported.version, 'newer');
    expect(versionField('workspace-attachment-preview'), findsNothing);
  });

  testWidgets('附件保存抛出未预期错误时显示失败提示', (t) async {
    api.failExport = true;
    await mountWorkspace(t, api);
    await tapWorkspace(t, 'entry-synthetic');
    final current = workspaceKey('workspace-attachment-export').first;
    await t.ensureVisible(current);
    await t.tap(current);
    await t.pumpAndSettle();
    expect(find.text('附件保存失败，请重试'), findsOneWidget);
  });

  testWidgets('0 个历史版本时不显示条目历史行，且不打开历史面板', (t) async {
    api.showMedia = false;
    await mountWorkspace(t, api);
    await tapWorkspace(t, 'entry-synthetic');
    final history = workspaceKey('workspace-history');
    expect(history, findsNothing);
    expect(workspaceKey('workspace-related-card'), findsNothing);
    expect(workspaceKey('workspace-history-detail'), findsNothing);
    expect(find.text('暂无历史版本'), findsNothing);
  });
}
