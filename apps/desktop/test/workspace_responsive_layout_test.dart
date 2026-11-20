import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keeplune/application/action_registry.dart';
import 'package:keeplune/application/entry_shortcuts.dart';
import 'package:keeplune/application/vault_session_surface.dart';
import 'package:keeplune/application/vault_workspace_layout.dart';
import 'package:keeplune/application/vault_navigation_location.dart';
import 'package:keeplune/application/window_navigation.dart';
import 'package:keeplune/entry_list_row.dart';
import 'package:keeplune/entry_avatar.dart';
import 'package:keeplune/application/workspace_entry_query.dart';
import 'package:keeplune/application/entry_order.dart';
import 'package:keeplune/entry_list_header.dart';
import 'package:keeplune/keelune_theme.dart';
import 'package:keeplune/vault_sidebar.dart';
import 'package:keeplune_ui/keeplune_ui.dart';

const sidebar = Key('test-sidebar');
const entries = Key('test-entries');
const detail = Key('test-detail');

void main() {
  test('layout profiles leave host interaction platform independent', () {
    for (final platform in [TargetPlatform.macOS, TargetPlatform.linux]) {
      for (final profile in KProfile.values) {
        final design = KDesign(profile: profile, brightness: Brightness.light);
        expect(design.theme().platform, ThemeData().platform);
        final theme = design.theme(platform: platform);
        expect(theme.platform, platform);
        expect(theme.extension<KDesign>()?.profile, profile);
      }
    }
  });

  testWidgets('idle lock is owned by the current workspace session', (tester) async {
    var locks = 0;
    final commands = ActionRegistry({
      AppCommand.lock: CommandBinding(enabled: () => true, execute: () { locks++; }),
    });
    Future<void> show(String? session) => tester.pumpWidget(MaterialApp(
      home: VaultSessionSurface(
        commands: commands,
        useMetaForShortcuts: false,
        accessPage: (_) => const Text('解锁密码库'),
        workspaceSessionKey: session == null ? null : ValueKey(session),
        workspace: session == null ? null : const Center(child: Text('工作区')),
        readIdleRemainingMs: (elapsed) async =>
            (5000 - elapsed).clamp(0, 5000).toInt(),
      ),
    ));

    await show('first');
    await tester.pump(const Duration(seconds: 4));
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: tester.getCenter(find.text('工作区')));
    addTearDown(mouse.removePointer);
    await mouse.moveBy(const Offset(8, 0));
    await tester.pump(const Duration(seconds: 4));
    expect(locks, 0);

    await show('second');
    await tester.pump(const Duration(seconds: 4));
    expect(locks, 0);
    await tester.pump(const Duration(seconds: 1));
    expect(locks, 1);

    await show(null);
    await tester.pump(const Duration(seconds: 5));
    expect(locks, 1);
  });

  testWidgets('changing idle preference preserves time since activity', (tester) async {
    var locks = 0;
    final commands = ActionRegistry({
      AppCommand.lock: CommandBinding(enabled: () => true, execute: () { locks++; }),
    });
    final timeout = ValueNotifier(10000);
    addTearDown(timeout.dispose);
    Future<int> remaining(int elapsed) async =>
        (timeout.value - elapsed).clamp(0, timeout.value).toInt();
    await tester.pumpWidget(MaterialApp(
      home: VaultSessionSurface(
        commands: commands,
        useMetaForShortcuts: false,
        accessPage: (_) => const Text('解锁密码库'),
        workspaceSessionKey: const ValueKey('selected'),
        workspace: const Text('工作区'),
        readIdleRemainingMs: remaining,
        idlePolicyChanges: timeout,
      ),
    ));

    await tester.pump(const Duration(seconds: 4));
    timeout.value = 5000;
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(locks, 1);
  });

  testWidgets('deep group indentation uses the actual sidebar pane width', (
    tester,
  ) async {
    await tester.pumpWidget(MaterialApp(
      theme: KeepluneTheme.create(Brightness.light),
      home: Scaffold(
        body: VaultSidebarGroup(
          id: 'deep',
          name: 'Synthetic group',
          path: '/Synthetic group',
          depth: 20,
          sidebarWidth: 360,
          root: false,
          recycleBin: false,
          collapsed: false,
          selected: false,
          onSelect: () {},
        ),
      ),
    ));

    final row = tester.widget<VaultSidebarItem>(find.byKey(const Key('group-deep')));
    expect(row.groupIndent, 90);
  });

  testWidgets('a busy session keeps content mounted and suspends workspace input', (
    tester,
  ) async {
    final focus = FocusNode();
    addTearDown(focus.dispose);
    final key = GlobalKey();
    var presses = 0, locks = 0, opens = 0;
    final button = TextButton(
      key: key,
      focusNode: focus,
      onPressed: () => presses++,
      child: const Text('操作'),
    );
    Future<void> show({required bool busy}) => tester.pumpWidget(MaterialApp(
      home: VaultSessionSurface(
        commands: ActionRegistry({
          AppCommand.lock: CommandBinding(enabled: () => true, execute: () => locks++),
          AppCommand.open: CommandBinding(enabled: () => true, execute: () => opens++),
        }),
        useMetaForShortcuts: false,
        accessPage: (_) => const SizedBox.shrink(),
        workspace: Center(child: button),
        workspaceBusy: busy,
      ),
    ));
    await show(busy: false);
    final mountedButton = key.currentContext;
    focus.requestFocus();
    await tester.pump();
    expect(focus.hasFocus, isTrue);

    await show(busy: true);
    await tester.pumpAndSettle();
    expect(focus.canRequestFocus, isFalse);
    await tester.tap(find.byKey(key), warnIfMissed: false);
    expect(presses, 0);
    expect(key.currentContext, same(mountedButton));
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyO);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyL);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    expect(opens, 0);
    expect(locks, 1);

    await show(busy: false);
    await tester.pump();
    expect(focus.hasFocus, isTrue);
    await tester.tap(find.byKey(key));
    expect(presses, 1);
  });

  testWidgets('workspace dialogs retire when switching or locking a vault', (tester) async {
    final surface = GlobalKey<VaultSessionSurfaceState>();
    Future<void> show(String? session) => tester.pumpWidget(MaterialApp(
      home: VaultSessionSurface(
        key: surface,
        commands: ActionRegistry({}),
        useMetaForShortcuts: false,
        accessPage: (_) => const Text('解锁密码库'),
        workspaceSessionKey: session == null ? null : ValueKey(session),
        workspace: session == null ? null : TextButton(
          onPressed: () => showDialog<void>(
            context: surface.currentState!.workspaceRouteContext!,
            useRootNavigator: false,
            builder: (_) => const Center(child: Text('当前库的对话框')),
          ),
          child: Text(session),
        ),
      ),
    ));

    await show('第一库');
    await tester.tap(find.text('第一库'));
    await tester.pumpAndSettle();
    expect(find.text('当前库的对话框'), findsOneWidget);

    await show('第二库');
    await tester.pumpAndSettle();
    expect(find.text('当前库的对话框'), findsNothing);
    await tester.tap(find.text('第二库'));
    await tester.pumpAndSettle();
    expect(find.text('当前库的对话框'), findsOneWidget);

    await show(null);
    await tester.pumpAndSettle();
    expect(find.text('当前库的对话框'), findsNothing);
    expect(find.text('解锁密码库'), findsOneWidget);
    expect(surface.currentState!.workspaceRouteContext, isNull);
  });

  for (final brightness in Brightness.values) {
    testWidgets('session surface and login avatar agree in ${brightness.name}', (
      tester,
    ) async {
      final baseline = KDesign(
        profile: KProfile.desktop,
        brightness: brightness,
        colorway: KColorway.keelune,
      );
      for (final platform in [
        TargetPlatform.macOS,
        TargetPlatform.linux,
        TargetPlatform.android,
      ]) {
        await tester.pumpWidget(MaterialApp(
          theme: KeepluneTheme.create(brightness, platform: platform),
          home: VaultSessionSurface(
            commands: ActionRegistry({}),
            useMetaForShortcuts: platform == TargetPlatform.macOS,
            accessPage: (_) => const SizedBox.shrink(),
            workspace: const Column(
              children: [
                EntryListRow(entry: {'id': 'entry', 'username': 'synthetic'}),
                EntryListRow(entry: {'id': 'legacy', 'title': '旧条目', 'iconIndex': 0}),
              ],
            ),
          ),
        ));
        await tester.pumpAndSettle();

        final row = tester.element(find.byType(EntryListRow).first);
        expect(Theme.of(row).platform, platform);
        final design = KDesign.of(row);
        expect(design.colorway, KColorway.keelune);
        expect(design.selection, baseline.selection);
        expect(design.text, baseline.text);
        expect(tester.widget<Scaffold>(find.byType(Scaffold)).backgroundColor,
            baseline.surface);
        expect(find.text('未命名条目'), findsOneWidget);
        expect(find.text('synthetic'), findsOneWidget);
        expect(
          tester.widgetList<KEntryIcon>(find.byType(KEntryIcon)).map((icon) => icon.glyph),
          [KEntryGlyph.generic, KEntryGlyph.login],
        );
        expect(find.descendant(of: find.byType(KEntryIcon),
          matching: find.byType(CustomPaint)), findsNWidgets(2));
      }
    });
  }

  testWidgets('an invalid custom icon keeps the baseline login key', (tester) async {
    final bytes = Uint8List.fromList([0, 1, 2, 3]);
    await tester.runAsync(() async {
      await tester.pumpWidget(MaterialApp(
        theme: KeepluneTheme.create(Brightness.light, platform: TargetPlatform.linux),
        home: Scaffold(
          body: EntryAvatar(title: '电子邮件', entryType: 'login', bytes: bytes),
        ),
      ));
      final image = tester.widget<Image>(find.byType(Image));
      final provider = image.image;
      final decoded = provider.resolve(ImageConfiguration.empty);
      final failed = Completer<void>();
      final listener = ImageStreamListener(
        (_, _) => failed.completeError(StateError('invalid bytes decoded')),
        onError: (_, _) => failed.complete(),
      );
      decoded.addListener(listener);
      try {
        await failed.future;
      } finally {
        decoded.removeListener(listener);
      }
    });
    await tester.pump();
    final fallback = tester.widget<KEntryIcon>(find.byType(KEntryIcon));
    expect(fallback.glyph, KEntryGlyph.login);
    expect(fallback.image, isNull);
    expect(find.descendant(of: find.byType(KEntryIcon),
      matching: find.byType(CustomPaint)), findsOneWidget);
    expect(find.text('电子'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('search arrow keys use the shared result selection boundaries', (
    tester,
  ) async {
    final entries = <Map<String, dynamic>>[{'id': 'first'}, {'id': 'last'}];
    String? selected;
    var workspaceMoves = 0;
    final search = TextEditingController();
    addTearDown(search.dispose);
    final listFocus = FocusNode();
    addTearDown(listFocus.dispose);
    void move(int delta) {
      final entry = adjacentWorkspaceEntry(entries, selected, delta);
      if (entry != null) selected = entry['id'] as String;
    }

    await tester.pumpWidget(MaterialApp(
      theme: KeepluneTheme.create(Brightness.light),
      home: Scaffold(body: CallbackShortcuts(
        bindings: workspaceEntryNavigationBindings(
          enabled: () => true,
          move: (delta) {
            workspaceMoves++;
            move(delta);
          },
        ),
        child: Column(children: [
          EntryListHeader(
            section: VaultNavigationSection.all,
            search: search,
            onSearch: (_) {},
            sort: const EntryListSort(),
            onSort: null,
            onNavigate: move,
          ),
          Focus(focusNode: listFocus, child: const SizedBox()),
        ]),
      )),
    ));
    await tester.tap(find.byType(TextField));
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    expect(selected, 'first');
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    expect(selected, 'last');
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    expect(selected, 'last');
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    expect(selected, 'first');
    expect(workspaceMoves, 0);

    listFocus.requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    expect(workspaceMoves, 1);
    expect(selected, 'last');
  });

  testWidgets('compact app menu leaves the shared lock action in place', (
    tester,
  ) async {
    var settingsOpened = 0;
    final commands = ActionRegistry({
      AppCommand.settings: CommandBinding(
        enabled: () => true,
        execute: () { settingsOpened++; },
      ),
      AppCommand.lock: CommandBinding(enabled: () => true, execute: () {}),
    });
    Future<void> show({required bool fallbackMenu}) => tester.pumpWidget(
      MaterialApp(
        theme: KeepluneTheme.create(Brightness.light),
        home: Scaffold(
          body: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: 320,
              child: VaultWorkspaceToolbar(
                title: 'Synthetic',
                commands: commands,
                compact: true,
                showAppActions: fallbackMenu,
              ),
            ),
          ),
        ),
      ),
    );

    await show(fallbackMenu: false);
    final lock = find.byKey(const Key('lock'));
    expect(lock, findsOneWidget);
    expect(find.byTooltip('更多操作'), findsNothing);

    await show(fallbackMenu: true);
    expect(lock, findsOneWidget);
    expect(find.byTooltip('设置'), findsNothing);
    await tester.tap(find.byTooltip('更多操作'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('设置…'));
    await tester.pumpAndSettle();
    expect(settingsOpened, 1);
  });

  testWidgets('toolbar returns from a narrow detail and uses shared commands',
      (tester) async {
    const navigation = WindowNavigation(pane: NavigationPane.detail);
    final invoked = <AppCommand>[];
    final commands = ActionRegistry({
      for (final command in [AppCommand.toggleSidebar, AppCommand.lock])
        command: CommandBinding(
          enabled: () => true,
          execute: () => invoked.add(command),
        ),
    });
    var returned = false;

    Future<void> show(double width, {bool editorOpen = false}) async {
      final returnFrom = VaultWorkspaceLayout(width).returnFrom(
        navigation,
        editorOpen: editorOpen,
      );
      await tester.pumpWidget(MaterialApp(
        theme: KeepluneTheme.create(Brightness.light),
        home: Scaffold(
          appBar: VaultWorkspaceToolbar(
            title: '密码库',
            returnFrom: returnFrom,
            onBack: returnFrom == null ? null : () => returned = true,
            commands: commands,
          ),
        ),
      ));
    }

    await show(600);
    await tester.tap(find.byTooltip('返回'));
    expect(returned, isTrue);
    expect(invoked, isEmpty);
    await show(600, editorOpen: true);
    expect(find.byTooltip('返回'), findsNothing);
    await show(850);
    await tester.tap(find.byTooltip('显示或隐藏侧边栏'));
    await tester.tap(find.byTooltip('锁定密码库'));
    await tester.pump();
    expect(invoked, [AppCommand.toggleSidebar, AppCommand.lock]);
  });

  testWidgets('shared list keeps the groups action above its content', (
    tester,
  ) async {
    var groupsOpened = false;
    await tester.pumpWidget(KeeluneAppShell(
      home: Scaffold(
        body: EntryListPane(
          header: const Text('搜索'),
          content: const Text('条目内容'),
          footer: const Text('共 1 个条目'),
          onGroups: () => groupsOpened = true,
        ),
      ),
    ));
    final groups = find.byKey(const Key('list-to-groups'));
    expect(tester.getTopLeft(groups).dy, lessThan(tester.getTopLeft(find.text('搜索')).dy));
    await tester.tap(groups);
    expect(groupsOpened, isTrue);
  });

  testWidgets('short sidebar scrolls and keeps the entries action available', (
    tester,
  ) async {
    var returned = false;
    await tester.pumpWidget(KeeluneAppShell(
      home: Scaffold(
        body: Align(
          alignment: Alignment.topLeft,
          child: SizedBox(
            height: 180,
            width: 236,
            child: VaultSidebarPane(
              onEntries: () => returned = true,
              sections: const VaultSidebarSections(
                section: VaultNavigationSection.all,
                tag: null,
                favoriteCount: 0,
                onAll: null,
                onFavorites: null,
                onTags: null,
              ),
              groups: const [Text('测试分组')],
            ),
          ),
        ),
      ),
    ));
    expect(tester.takeException(), isNull);
    await tester.tap(find.byKey(const Key('groups-to-list')));
    expect(returned, isTrue);
    await tester.scrollUntilVisible(
      find.text('测试分组'),
      75,
      scrollable: find.byType(Scrollable),
    );
    await tester.pumpAndSettle();
    expect(find.text('测试分组').hitTestable(), findsOneWidget);
  });

  testWidgets('narrow toolbar, Escape and system back share one action', (
    tester,
  ) async {
    var returned = 0;
    final navigator = GlobalKey<NavigatorState>();
    await tester.pumpWidget(MaterialApp(
      navigatorKey: navigator,
      theme: KeepluneTheme.create(Brightness.light),
      home: const Scaffold(),
    ));
    navigator.currentState!.push<void>(MaterialPageRoute(
      builder: (_) => Scaffold(
        body: Center(
          child: SizedBox(
            width: 600,
            child: VaultWorkspaceBody(
              navigation: const WindowNavigation(pane: NavigationPane.detail),
              hasSelection: true,
              onBack: () => returned++,
              toolbarTitle: 'Synthetic',
              toolbarCommands: ActionRegistry({}),
              sidebar: (_, _) => const SizedBox(),
              entries: (_, _) => const SizedBox(),
              detail: (_, _) => const Focus(autofocus: true, child: SizedBox()),
            ),
          ),
        ),
      ),
    ));
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    expect(returned, 1);
    await navigator.currentState!.maybePop();
    expect(returned, 2);
    expect(navigator.currentState!.canPop(), isTrue);
    await tester.tap(find.byTooltip('返回'));
    expect(returned, 3);
  });

  testWidgets('editor back takes precedence over leaving the narrow pane', (
    tester,
  ) async {
    var editorBack = 0;
    var paneBack = 0;
    final navigator = GlobalKey<NavigatorState>();
    await tester.pumpWidget(MaterialApp(
      navigatorKey: navigator,
      theme: KeepluneTheme.create(Brightness.light),
      home: const Scaffold(),
    ));
    navigator.currentState!.push<void>(MaterialPageRoute(
      builder: (_) => Scaffold(
        body: VaultWorkspaceBody(
          navigation: const WindowNavigation(pane: NavigationPane.detail),
          hasSelection: true,
          editorOpen: true,
          onBack: () => paneBack++,
          onEditorBack: () => editorBack++,
          sidebar: (_, _) => const SizedBox(),
          entries: (_, _) => const SizedBox(),
          detail: (_, _) => const Focus(autofocus: true, child: SizedBox()),
        ),
      ),
    ));
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await navigator.currentState!.maybePop();
    expect(editorBack, 2);
    expect(paneBack, 0);
    expect(navigator.currentState!.canPop(), isTrue);
  });

  testWidgets('active detail keeps its mounted element across pane changes', (
    tester,
  ) async {
    const editor = Key('active-editor');
    const navigation = WindowNavigation(pane: NavigationPane.detail);
    final width = ValueNotifier<double>(1100);
    addTearDown(width.dispose);
    tester.view.physicalSize = const Size(1200, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(KeeluneAppShell(
      home: Scaffold(
        body: ValueListenableBuilder<double>(
          valueListenable: width,
          builder: (_, value, _) => Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: value,
              height: 450,
              child: VaultWorkspaceBody(
                navigation: navigation,
                hasSelection: true,
                editorOpen: value != 600,
                onBack: () {},
                sidebar: (_, _) => const SizedBox(key: sidebar),
                entries: (_, _) => const SizedBox(key: entries),
                detail: (_, _) => const TextField(key: editor),
              ),
            ),
          ),
        ),
      ),
    ));
    final element = tester.element(find.byKey(editor));
    await tester.enterText(find.byKey(editor), 'synthetic unsaved draft');
    for (final value in [850.0, 600.0, 1100.0]) {
      width.value = value;
      await tester.pumpAndSettle();
      expect(tester.element(find.byKey(editor)), same(element));
      expect(find.text('synthetic unsaved draft'), findsOneWidget);
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('medium detail keeps the same navigation rail without a new toolbar', (tester) async {
    tester.view.physicalSize = const Size(960, 760);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final commands = ActionRegistry({});
    await tester.pumpWidget(MaterialApp(
      home: VaultWorkspaceBody(
        navigation: const WindowNavigation(),
        hasSelection: true,
        toolbarTitle: 'Synthetic vault',
        toolbarCommands: commands,
        sidebar: (_, layout) {
          expect(layout.sidebarCollapsed, isTrue);
          return const SizedBox(key: sidebar);
        },
        entries: (_, _) => const SizedBox(key: entries),
        detail: (_, _) => const SizedBox(key: detail),
      ),
    ));
    expect(find.byType(VaultWorkspaceToolbar), findsNothing);
    expect(tester.getSize(find.byKey(sidebar)).width, 76);
    expect(tester.getSize(find.byKey(entries)).width, 368);
    expect(tester.getSize(find.byKey(detail)).width, 504);
    expect(tester.getTopLeft(find.byKey(entries)).dy, tester.getTopLeft(find.byKey(detail)).dy);
    expect(tester.takeException(), isNull);
  });

  testWidgets('shared divider updates widths within the medium layout', (tester) async {
    tester.view.physicalSize = const Size(1100, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final body = GlobalKey<VaultWorkspaceBodyState>();
    await tester.pumpWidget(MaterialApp(
      home: Center(
        child: SizedBox(
          width: 900,
          height: 450,
          child: VaultWorkspaceBody(
            key: body,
            navigation: const WindowNavigation(),
            hasSelection: false,
            sidebar: (_, _) => const SizedBox(key: sidebar),
            entries: (_, _) => const SizedBox(key: entries),
            detail: (_, _) => const SizedBox(key: detail),
          ),
        ),
      ),
    ));
    expect(body.currentState?.paneMode, WorkspacePaneMode.medium);
    expect(tester.getSize(find.byKey(sidebar)).width, 220);
    expect(find.byKey(detail), findsNothing);

    await tester.drag(find.byKey(const Key('sidebar-divider')), const Offset(115, 0));
    await tester.pumpAndSettle();
    expect(tester.getSize(find.byKey(sidebar)).width, greaterThan(308));
    expect(body.currentState?.paneMode, WorkspacePaneMode.medium);
    expect(find.byKey(detail), findsNothing);
    expect(tester.takeException(), isNull);
  });

  for (final brightness in Brightness.values) {
    testWidgets('shared panes fit their constraints in ${brightness.name}', (
      tester,
    ) async {
      Future<void> show(
        double width, {
        NavigationPane pane = NavigationPane.entries,
        bool editor = false,
      }) async {
        await tester.pumpWidget(MaterialApp(
          theme: KeepluneTheme.create(brightness),
          home: Builder(builder: (context) {
            return Theme(
              data: KeepluneTheme.workspace(context),
              child: Center(
                child: SizedBox(
                  width: width,
                  height: 450,
                  child: VaultWorkspaceBody(
                    navigation: WindowNavigation(
                      pane: pane,
                      mediumSidebarRequested: true,
                    ),
                    sidebarWidth: 300,
                    hasSelection: true,
                    editorOpen: editor,
                    sidebar: (_, _) => const SizedBox(key: sidebar),
                    entries: (_, _) => const SizedBox(key: entries),
                    detail: (_, _) => const SizedBox(key: detail),
                  ),
                ),
              ),
            );
          }),
        ));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      }

      tester.view.physicalSize = const Size(1200, 700);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await show(600, pane: NavigationPane.groups);
      expect(tester.getSize(find.byKey(sidebar)).width, 600);
      expect(find.byKey(entries), findsNothing);
      await show(600, pane: NavigationPane.detail);
      expect(tester.getSize(find.byKey(detail)).width, 600);

      await show(850);
      expect(find.byKey(detail), findsNothing);
      expect(tester.getSize(find.byKey(entries)).width, 544);
      await show(850, editor: true);
      expect(find.byKey(sidebar), findsNothing);
      expect(tester.getSize(find.byKey(entries)).width, 368);
      expect(tester.getSize(find.byKey(detail)).width, 476);

      await show(1200);
      expect(tester.getSize(find.byKey(sidebar)).width, 300);
      expect(tester.getSize(find.byKey(entries)).width, 368);
      expect(tester.getSize(find.byKey(detail)).width, 520);
      final theme = KDesign.of(tester.element(find.byKey(detail)));
      expect(theme.colorway, KColorway.keelune);
      expect(theme.brightness, brightness);
    });
  }
}
