import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:flutter_test/flutter_test.dart';
import 'package:keelune/pages/app_shell.dart';
import 'package:keelune/src/rust/api/session.dart';
import 'package:keelune/src/rust/frb_generated.dart';
import 'package:material_ui/material_ui.dart';

import 'support/reader_media_fixture.dart';
import 'support/workspace_harness.dart';

Future<void> _openImagePreview(WidgetTester t, Finder ready) async {
  await t.runAsync(() async {
    await tapWorkspace(t, 'workspace-attachment-preview');
    // The engine decodes outside the test clock.
    final deadline = DateTime.now().add(const Duration(seconds: 2));
    while (ready.evaluate().isEmpty && DateTime.now().isBefore(deadline)) {
      await Future<void>.delayed(const Duration(milliseconds: 1));
      await t.pump();
    }
  });
  await t.pumpAndSettle();
}

void main() {
  final api = ReaderMediaFixture();
  RustLib.initMock(api: api);
  setUp(api.resetReaderMedia);

  Finder versionField(String control) => find.descendant(
    of: workspaceKey('workspace-history-detail'),
    matching: workspaceKey(control),
  );

  testWidgets('历史版显示和复制转发所选版本，切换版本清除已显示值', (t) async {
    await mountWorkspace(t, api);
    await tapWorkspace(t, 'entry-synthetic');
    await tapWorkspace(t, 'workspace-history');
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

  testWidgets('手机先显示版本列表，返回版本列表仍能选择前一个版本', (t) async {
    await mountWorkspace(t, api, size: const Size(390, 844), textScale: 1.3);
    await tapWorkspace(t, 'entry-synthetic');
    await t.scrollUntilVisible(
      workspaceKey('workspace-history'),
      250,
      scrollable: find.descendant(
        of: find.byKey(const PageStorageKey('reader-synthetic')),
        matching: find.byType(Scrollable),
      ),
    );
    await tapWorkspace(t, 'workspace-history');
    expect(workspaceKey('history-version-0'), findsOneWidget);
    expect(workspaceKey('workspace-history-detail'), findsNothing);
    await tapWorkspace(t, 'history-version-1');
    expect(find.text('首次创建时的标题'), findsOneWidget);
    await tapWorkspace(t, 'workspace-history-back');
    expect(workspaceKey('history-version-1'), findsOneWidget);
    expect(workspaceKey('workspace-history-detail'), findsNothing);
    await tapWorkspace(t, 'history-version-0');
    expect(find.text('交接时使用的标题'), findsOneWidget);
  });

  testWidgets('只调用支持预览的当前附件，锁定卸载预览', (t) async {
    await mountWorkspace(t, api, readOnly: true);
    await tapWorkspace(t, 'entry-synthetic');
    expect(find.textContaining('_v2.txt'), findsOneWidget);
    final preview = workspaceKey('workspace-attachment-preview');
    expect(preview, findsOneWidget);
    expect(api.previewed, isEmpty);
    await tapWorkspace(t, 'workspace-attachment-preview');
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
    expect(error, findsOneWidget);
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

  testWidgets('0 个历史版本时不显示进入箭头，且点击不打开历史面板', (t) async {
    api.showMedia = false;
    await mountWorkspace(t, api);
    await tapWorkspace(t, 'entry-synthetic');
    final history = workspaceKey('workspace-history');
    expect(history, findsOneWidget);
    expect(
      find.descendant(of: history, matching: find.byType(RotatedBox)),
      findsNothing,
    );
    await tapWorkspace(t, 'workspace-history');
    expect(workspaceKey('workspace-history-detail'), findsNothing);
    expect(find.text('暂无历史版本'), findsNothing);
  });
}
