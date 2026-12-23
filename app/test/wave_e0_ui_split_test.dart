import 'package:flutter_test/flutter_test.dart';
import 'package:keeva/src/rust/api/remote.dart';
import 'package:keeva/theme/theme.dart';
import 'package:keeva/ui/glyphs.dart';
import 'package:keeva/ui/ui.dart';
import 'package:material_ui/material_ui.dart';

Widget _app(
  Widget child, {
  KSurfaceMaterial material = KSurfaceMaterial.liquid,
  bool highContrast = false,
  TargetPlatform platform = TargetPlatform.macOS,
}) {
  return MaterialApp(
    theme: keevaTheme(
      brightness: Brightness.light,
      surfaceMaterial: material,
      highContrast: highContrast,
    ).copyWith(platform: platform),
    builder: (context, inner) => MediaQuery(
      data: MediaQuery.of(context).copyWith(highContrast: highContrast),
      child: inner!,
    ),
    home: Scaffold(body: child),
  );
}

Finder _backdropIn(Finder root) =>
    find.descendant(of: root, matching: find.byType(BackdropFilter));

void main() {
  group('nested modal BackdropFilter suppression', () {
    testWidgets(
      'in-tree nested KGlassSurface, KInputSurface(pill), and KModalScrim suppress BackdropFilter',
      (t) async {
        final topController = TextEditingController();
        final nestedController = TextEditingController();
        addTearDown(topController.dispose);
        addTearDown(nestedController.dispose);

        await t.pumpWidget(
          _app(
            KAmbientCanvas.workspace(
              child: Stack(
                children: [
                  Column(
                    children: [
                      KInputSurface(
                        key: const Key('top-pill'),
                        pill: true,
                        controller: topController,
                      ),
                      KGlassSurface(
                        key: const Key('outer-dialog-glass'),
                        kind: KGlassKind.dialog,
                        child: SizedBox(
                          width: 280,
                          height: 220,
                          child: Stack(
                            children: [
                              Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  KGlassSurface(
                                    key: const Key('nested-card-glass'),
                                    kind: KGlassKind.card,
                                    child: KInputSurface(
                                      key: const Key('nested-pill'),
                                      pill: true,
                                      controller: nestedController,
                                    ),
                                  ),
                                ],
                              ),
                              const KModalScrim(
                                key: Key('nested-inline-scrim'),
                                dismissible: false,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        );

        expect(_backdropIn(find.byKey(const Key('top-pill'))), findsOneWidget);
        expect(
          _backdropIn(find.byKey(const Key('outer-dialog-glass'))),
          findsOneWidget,
        );
        expect(
          _backdropIn(find.byKey(const Key('nested-card-glass'))),
          findsNothing,
        );
        expect(_backdropIn(find.byKey(const Key('nested-pill'))), findsNothing);
        expect(
          _backdropIn(find.byKey(const Key('nested-inline-scrim'))),
          findsNothing,
        );
        expect(
          find.descendant(
            of: find.byKey(const Key('nested-inline-scrim')),
            matching: find.byType(ModalBarrier),
          ),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'KModalScrim renders ModalBarrier directly without BackdropFilter in standard/high-contrast mode',
      (t) async {
        for (final (material, hc) in [
          (KSurfaceMaterial.standard, false),
          (KSurfaceMaterial.liquid, true),
        ]) {
          await t.pumpWidget(
            _app(
              const KModalScrim(key: Key('scrim'), dismissible: false),
              material: material,
              highContrast: hc,
            ),
          );
          final scrim = find.byKey(const Key('scrim'));
          expect(_backdropIn(scrim), findsNothing);
          expect(
            find.descendant(of: scrim, matching: find.byType(ModalBarrier)),
            findsOneWidget,
          );
        }
      },
    );

    testWidgets(
      'first modal opened from inside KGlassSurface.workspaceSidebar STILL blurs',
      (t) async {
        final sidebarController = TextEditingController();
        addTearDown(sidebarController.dispose);
        bool? sidebarModalScope;
        bool? firstSheetModalScope;

        await t.pumpWidget(
          _app(
            KAmbientCanvas.workspace(
              child: Builder(
                builder: (context) => KGlassSurface.workspaceSidebar(
                  KUi.of(context),
                  child: Builder(
                    builder: (sidebarContext) {
                      sidebarModalScope = KModalBlurScope.of(sidebarContext);
                      return Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          KInputSurface(
                            key: const Key('sidebar-pill'),
                            pill: true,
                            controller: sidebarController,
                          ),
                          KButton(
                            '打开底部面板',
                            key: const Key('open-sheet-from-sidebar'),
                            onPressed: () => showKBottomSheet<void>(
                              sidebarContext,
                              title: '一级面板',
                              builder: (sheetCtx, _) {
                                firstSheetModalScope = KModalBlurScope.of(
                                  sheetCtx,
                                );
                                return const Text('一级内容');
                              },
                            ),
                          ),
                          KButton(
                            '打开确认框',
                            key: const Key('open-confirm-from-sidebar'),
                            onPressed: () => Navigator.of(sidebarContext).push(
                              confirmationRoute<bool>(
                                sidebarContext,
                                cancelled: false,
                                builder: (close) => KConfirmation(
                                  title: '确认操作',
                                  action: '确定',
                                  cancel: '取消',
                                  onCancel: () => close(false),
                                  onAction: () => close(true),
                                ),
                              ),
                            ),
                          ),
                        ],
                      );
                    },
                  ),
                ),
              ),
            ),
          ),
        );

        expect(sidebarModalScope, isFalse);
        // Inline pill inside workspaceSidebar is suppressed by _KGlassBlurScope.
        expect(
          _backdropIn(find.byKey(const Key('sidebar-pill'))),
          findsNothing,
        );

        // Open first modal (showKBottomSheet) from sidebar -> STILL blurs!
        await t.tap(find.byKey(const Key('open-sheet-from-sidebar')));
        await t.pumpAndSettle();

        expect(firstSheetModalScope, isTrue);
        expect(_backdropIn(find.byType(KModalScrim)), findsOneWidget);
        expect(_backdropIn(find.byType(KDialogShell)), findsOneWidget);

        await t.tapAt(const Offset(4, 4));
        await t.pumpAndSettle();

        // Open first modal (confirmationRoute) from sidebar -> STILL blurs!
        await t.tap(find.byKey(const Key('open-confirm-from-sidebar')));
        await t.pumpAndSettle();

        expect(_backdropIn(find.byType(KModalScrim)), findsOneWidget);
        expect(_backdropIn(find.byType(KConfirmation)), findsOneWidget);
      },
    );

    testWidgets(
      'showKBottomSheet opening nested showKBottomSheet suppresses nested BackdropFilter via sheetContext and child context',
      (t) async {
        final nestedPillController = TextEditingController();
        addTearDown(nestedPillController.dispose);

        await t.pumpWidget(
          _app(
            KAmbientCanvas.workspace(
              child: Builder(
                builder: (rootContext) => KButton(
                  '打开一级抽屉',
                  key: const Key('open-first-sheet'),
                  onPressed: () => showKBottomSheet<void>(
                    rootContext,
                    title: '一级抽屉',
                    builder: (sheetContext, _) => Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        KButton(
                          '用 sheetContext 打开二级抽屉',
                          key: const Key('open-nested-via-sheet-ctx'),
                          onPressed: () => showKBottomSheet<void>(
                            sheetContext,
                            title: '二级抽屉',
                            builder: (_, _) => KInputSurface(
                              key: const Key('nested-sheet-pill'),
                              pill: true,
                              controller: nestedPillController,
                            ),
                          ),
                        ),
                        Builder(
                          builder: (childCtx) => KButton(
                            '用 childContext 打开二级抽屉',
                            key: const Key('open-nested-via-child-ctx'),
                            onPressed: () => showKBottomSheet<void>(
                              childCtx,
                              title: '二级抽屉 B',
                              builder: (_, _) => const Text('二级内容 B'),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        );

        await t.tap(find.byKey(const Key('open-first-sheet')));
        await t.pumpAndSettle();

        expect(find.byType(KModalScrim), findsOneWidget);
        expect(find.byType(KDialogShell), findsOneWidget);
        expect(_backdropIn(find.byType(KModalScrim)), findsOneWidget);
        expect(_backdropIn(find.byType(KDialogShell)), findsOneWidget);

        // Case 1: nested sheet opened via builder's `sheetContext`.
        await t.tap(find.byKey(const Key('open-nested-via-sheet-ctx')));
        await t.pumpAndSettle();

        expect(find.byType(KModalScrim), findsNWidgets(2));
        expect(find.byType(KDialogShell), findsNWidgets(2));
        expect(_backdropIn(find.byType(KModalScrim).first), findsOneWidget);
        expect(_backdropIn(find.byType(KModalScrim).last), findsNothing);
        expect(
          find.descendant(
            of: find.byType(KModalScrim).last,
            matching: find.byType(ModalBarrier),
          ),
          findsOneWidget,
        );
        expect(_backdropIn(find.byType(KDialogShell).first), findsOneWidget);
        expect(_backdropIn(find.byType(KDialogShell).last), findsNothing);
        expect(
          _backdropIn(find.byKey(const Key('nested-sheet-pill'))),
          findsNothing,
        );

        // Dismiss nested sheet and re-open via descendant childContext.
        await t.tapAt(const Offset(4, 4));
        await t.pumpAndSettle();

        await t.tap(find.byKey(const Key('open-nested-via-child-ctx')));
        await t.pumpAndSettle();

        expect(find.byType(KModalScrim), findsNWidgets(2));
        expect(_backdropIn(find.byType(KModalScrim).first), findsOneWidget);
        expect(_backdropIn(find.byType(KModalScrim).last), findsNothing);
        expect(_backdropIn(find.byType(KDialogShell).first), findsOneWidget);
        expect(_backdropIn(find.byType(KDialogShell).last), findsNothing);
      },
    );

    testWidgets(
      'showKBottomSheet opening nested confirmationRoute suppresses nested BackdropFilter',
      (t) async {
        await t.pumpWidget(
          _app(
            KAmbientCanvas.workspace(
              child: Builder(
                builder: (rootContext) => KButton(
                  '打开抽屉',
                  key: const Key('open-sheet'),
                  onPressed: () => showKBottomSheet<void>(
                    rootContext,
                    title: '抽屉',
                    builder: (sheetCtx, _) => KButton(
                      '打开确认',
                      key: const Key('open-nested-confirm'),
                      onPressed: () => Navigator.of(sheetCtx).push(
                        confirmationRoute<bool>(
                          sheetCtx,
                          cancelled: false,
                          builder: (close) => KConfirmation(
                            title: '确认删除？',
                            action: '删除',
                            danger: true,
                            cancel: '取消',
                            onCancel: () => close(false),
                            onAction: () => close(true),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );

        await t.tap(find.byKey(const Key('open-sheet')));
        await t.pumpAndSettle();
        await t.tap(find.byKey(const Key('open-nested-confirm')));
        await t.pumpAndSettle();

        expect(find.byType(KModalScrim), findsNWidgets(2));
        expect(_backdropIn(find.byType(KModalScrim).first), findsOneWidget);
        expect(_backdropIn(find.byType(KModalScrim).last), findsNothing);
        expect(_backdropIn(find.byType(KDialogShell)), findsOneWidget);
        expect(_backdropIn(find.byType(KConfirmation)), findsNothing);
      },
    );

    testWidgets(
      'confirmationRoute opening nested showKBottomSheet suppresses nested BackdropFilter',
      (t) async {
        await t.pumpWidget(
          _app(
            KAmbientCanvas.workspace(
              child: Builder(
                builder: (rootContext) => KButton(
                  '打开任务弹窗',
                  key: const Key('open-first-confirm'),
                  onPressed: () => Navigator.of(rootContext).push(
                    confirmationRoute<void>(
                      rootContext,
                      cancelled: null,
                      builder: (close) => KDialogShell(
                        title: '任务',
                        onClose: () => close(null),
                        child: Builder(
                          builder: (dialogBodyCtx) => KButton(
                            '打开子菜单',
                            key: const Key('open-nested-sheet'),
                            onPressed: () => showKBottomSheet<void>(
                              dialogBodyCtx,
                              title: '子选项',
                              builder: (_, _) => const Text('子项'),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );

        await t.tap(find.byKey(const Key('open-first-confirm')));
        await t.pumpAndSettle();
        expect(_backdropIn(find.byType(KModalScrim)), findsOneWidget);
        expect(_backdropIn(find.byType(KDialogShell)), findsOneWidget);

        await t.tap(find.byKey(const Key('open-nested-sheet')));
        await t.pumpAndSettle();

        expect(find.byType(KModalScrim), findsNWidgets(2));
        expect(find.byType(KDialogShell), findsNWidgets(2));
        expect(_backdropIn(find.byType(KModalScrim).first), findsOneWidget);
        expect(_backdropIn(find.byType(KModalScrim).last), findsNothing);
        expect(_backdropIn(find.byType(KDialogShell).first), findsOneWidget);
        expect(_backdropIn(find.byType(KDialogShell).last), findsNothing);
      },
    );

    testWidgets(
      'KModalBlurScope.of reflects modal dialog scope and not card scope',
      (t) async {
        bool? rootScope;
        bool? cardScope;
        bool? dialogGlassScope;

        await t.pumpWidget(
          _app(
            Builder(
              builder: (rootCtx) {
                rootScope = KModalBlurScope.of(rootCtx);
                return Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    KGlassSurface(
                      kind: KGlassKind.card,
                      child: Builder(
                        builder: (cardCtx) {
                          cardScope = KModalBlurScope.of(cardCtx);
                          return const Text('卡片');
                        },
                      ),
                    ),
                    KGlassSurface(
                      kind: KGlassKind.dialog,
                      child: Builder(
                        builder: (dialogCtx) {
                          dialogGlassScope = KModalBlurScope.of(dialogCtx);
                          return const Text('弹窗');
                        },
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        );

        expect(rootScope, isFalse);
        expect(cardScope, isFalse);
        expect(dialogGlassScope, isTrue);
      },
    );
  });

  group('split UI modules render and interact cleanly', () {
    testWidgets(
      'k_surface, k_ambient_canvas, k_dialog_shell, k_button, and k_icon_action work across canvases and states',
      (t) async {
        var primaryClicks = 0;
        var iconClicks = 0;
        var closed = false;

        await t.pumpWidget(
          _app(
            KAmbientCanvas.settings(
              child: KDialogShell(
                title: '标题',
                subtitle: const Text('副标题'),
                headerDivider: true,
                footerDivider: true,
                onClose: () => closed = true,
                closeKey: const Key('shell-close'),
                footer: KButton(
                  '确定',
                  key: const Key('footer-btn'),
                  kind: KButtonKind.primary,
                  glyph: Glyph.check,
                  onPressed: () => primaryClicks++,
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    KButton(
                      '忙碌',
                      key: const Key('busy-btn'),
                      kind: KButtonKind.tealTonal,
                      busy: true,
                      reserveLabel: '很长的预留标签',
                      onPressed: () => primaryClicks++,
                    ),
                    KIconAction(
                      key: const Key('star-action'),
                      glyph: Glyph.star,
                      label: '收藏',
                      selected: true,
                      style: KIconActionStyle.liquidToolbar,
                      onPressed: () => iconClicks++,
                    ),
                  ],
                ),
              ),
            ),
          ),
        );

        expect(find.byType(KAmbientCanvas), findsOneWidget);
        expect(find.text('标题'), findsOneWidget);
        expect(find.text('副标题'), findsOneWidget);
        expect(find.byType(KSpinner), findsOneWidget);

        await t.tap(find.byKey(const Key('footer-btn')));
        await t.tap(find.byKey(const Key('busy-btn')), warnIfMissed: false);
        await t.tap(find.byKey(const Key('star-action')));
        await t.tap(find.byKey(const Key('shell-close')));
        expect(primaryClicks, 1);
        expect(iconClicks, 1);
        expect(closed, isTrue);
      },
    );

    testWidgets(
      'k_menu, k_menu_rows, and k_selection_trigger handle option menu selection',
      (t) async {
        var current = 'a';
        await t.pumpWidget(
          _app(
            StatefulBuilder(
              builder: (context, setState) => KOptionMenu<String>(
                value: current,
                options: const {'a': '甲', 'b': '乙'},
                openOnArrow: true,
                selectedStatus: const KStatusChip(
                  label: '当前',
                  tone: KStatusTone.warning,
                ),
                footer: const KMenuHeader(title: '尾注', trailing: '2'),
                onChanged: (next) => setState(() => current = next),
                builder: (_, menu, focus) => KSelectionTrigger(
                  key: const Key('opt-trigger'),
                  label: current == 'a' ? '甲' : '乙',
                  open: menu.isOpen,
                  focusNode: focus,
                  leadingGlyph: IdentityGlyph.vault,
                  onPressed: () => menu.isOpen ? menu.close() : menu.open(),
                ),
              ),
            ),
          ),
        );

        expect(find.byType(KVaultBadge), findsOneWidget);
        await t.tap(find.byKey(const Key('opt-trigger')));
        await t.pumpAndSettle();
        expect(find.byType(KStatusChip), findsOneWidget);
        expect(find.byType(KMenuHeader), findsOneWidget);
        await t.tap(find.text('乙'));
        await t.pumpAndSettle();
        expect(current, 'b');
      },
    );

    testWidgets(
      'k_remote_browser, k_remote_inputs, and k_remote_status render all states',
      (t) async {
        expect(sourceKindLabel(VaultSourceKindView.local), '本机');
        expect(
          connectionSourceKind(ConnectionKindView.webDav),
          VaultSourceKindView.webDav,
        );
        expect(
          formatRemoteSourceLabel(ConnectionKindView.dropbox, '工作'),
          '工作 · Dropbox',
        );
        expect(
          hasDistinctRemoteDisplayName(ConnectionKindView.webDav, 'WebDAV'),
          isFalse,
        );

        const connection = ConnectionSummaryView(
          id: 'c1',
          kind: ConnectionKindView.dropbox,
          displayName: '个人云盘',
        );
        String? tappedFolder;
        RemoteEntryView? tappedVault;
        var copied = false;
        var locationTapped = false;

        await t.pumpWidget(
          _app(
            SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  KRemoteCopyBar(
                    value: 'https://example.invalid/callback',
                    copyKey: const Key('copy-btn'),
                    helper: '回调地址',
                    onCopy: () => copied = true,
                  ),
                  KCreateLocationField(
                    label: '保存位置',
                    valueLabel: '个人云盘',
                    leadingGlyph: Glyph.providerDropbox,
                    triggerKey: const Key('loc-trigger'),
                    onPressed: () => locationTapped = true,
                  ),
                  const KRemoteInlineMark(kind: VaultSourceKindView.dropbox),
                  const KNotice(
                    tone: KNoticeTone.warning,
                    body: '离线缓存（只读）· 无法连接远端，暂不可编辑',
                  ),
                  KRemoteGroup(
                    children: [
                      KRemoteBrowser(
                        connection: connection,
                        view: const RemoteBrowseView(
                          connectionId: 'c1',
                          folderPath: '/Work',
                          entries: [
                            RemoteEntryView(
                              path: '/Work/Team',
                              displayName: 'Team',
                              kind: RemoteEntryKindView.folder,
                            ),
                            RemoteEntryView(
                              path: '/Work/secrets.kdbx',
                              displayName: 'secrets.kdbx',
                              kind: RemoteEntryKindView.vault,
                            ),
                          ],
                        ),
                        onFolder: (path) => tappedFolder = path,
                        onVault: (entry) => tappedVault = entry,
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        );

        await t.tap(find.byKey(const Key('copy-btn')));
        await t.tap(find.byKey(const Key('loc-trigger')));
        await t.tap(find.byKey(const Key('remote-root')));
        await t.tap(find.byKey(const Key('remote-entry-/Work/Team')));
        expect(tappedFolder, '/Work/Team');
        await t.tap(find.byKey(const Key('remote-entry-/Work/secrets.kdbx')));
        expect(copied, isTrue);
        expect(locationTapped, isTrue);
        expect(tappedVault?.path, '/Work/secrets.kdbx');

        // Empty + error + loading states.
        var retried = false;
        var reauthed = false;
        var created = false;
        await t.pumpWidget(
          _app(
            KRemoteBrowser(
              connection: connection,
              view: const RemoteBrowseView(
                connectionId: 'c1',
                folderPath: '/',
                entries: [],
              ),
              error: '连接超时',
              onRetry: () => retried = true,
              onReauthorize: () => reauthed = true,
              onCreateHere: () => created = true,
              onFolder: (_) {},
              onVault: (_) {},
            ),
          ),
        );

        expect(find.byType(KRemoteStatus), findsOneWidget);
        await t.tap(find.byKey(const Key('remote-retry')));
        await t.tap(find.byKey(const Key('reauthorize')));
        expect(retried, isTrue);
        expect(reauthed, isTrue);

        await t.pumpWidget(
          _app(
            KRemoteBrowser(
              connection: connection,
              view: const RemoteBrowseView(
                connectionId: 'c1',
                folderPath: '/',
                entries: [],
              ),
              onCreateHere: () => created = true,
              onFolder: (_) {},
              onVault: (_) {},
            ),
          ),
        );
        await t.tap(find.byKey(const Key('remote-create-here')));
        expect(created, isTrue);
      },
    );
  });
}
