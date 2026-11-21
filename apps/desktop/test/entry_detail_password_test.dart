import 'package:keeplune/application/entry_order.dart';
import 'dart:async';

import 'package:keeplune/vault_sidebar.dart';
import 'package:keeplune/application/window_session.dart';
import 'package:keeplune/application/document_vaults.dart';
import 'package:keeplune/application/vault_open_flow.dart';
import 'package:keeplune/platform/contracts.dart' show PlatformServices, RecentVaultLocation;
import 'package:keeplune/platform/composition.dart' show platformServicesProvider;
import 'package:keeplune/platform/preference_storage.dart' show PreferenceReader;
import 'package:keeplune/main.dart' show VaultWindow;
import 'package:keeplune/bridge/entry_page.dart' as page;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:keeplune/bridge/editing_state.dart';
import 'package:keeplune/entry_workspace.dart';
import 'package:keeplune/totp_setup_dialog.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:keeplune/entry_presentation.dart';
import 'package:keeplune/vault_detail_field.dart';
import 'package:keeplune/application/vault_workspace_access.dart';
import 'package:keeplune/application/workspace_entry_detail.dart';
import 'package:keeplune/src/rust/api.dart';
import 'package:keeplune_ui/keeplune_ui.dart';

import 'flutter_test_config.dart' show SyntheticGroupPage;
import 'editing_test.dart' show SyntheticCore, prepare;
import 'synthetic_macos_host.dart' show SyntheticSecureInput;
import 'history_restore_save_test.dart' show nativeEvent;

class _UsernameOnlyAccess extends RustVaultWorkspaceAccess {
  _UsernameOnlyAccess({this.recycled = false, this.website = false}) : super(
    const BridgeUnlockState(
      host: 1, handle: 2, epoch: 1, editable: false, selection: 'synthetic',
    ),
    () => true,
  );

  @override
  bool get canCopy => true;

  String get entryId => recycled ? 'recycled-entry' : website ? 'entry' : 'synthetic-entry';

  @override
  Future<BridgeSessionWriteState> writeState({
    required bool Function() isCommandCurrent,
  }) async => BridgeSessionWriteState(
    epoch: BigInt.one, revision: BigInt.one, dirty: false, canSave: false,
    needsRecovery: false, readOnlyReasons: const [],
  );

  @override
  Future<page.BridgeEntryPage> entries(
    int offset, {
    String query = '', String? group, String? tag, List<String>? favorites,
    EntryOrder order = EntryOrder.title, bool descending = false,
  }) async => page.BridgeEntryPage(
    epoch: 1,
    total: 1,
    revision: 1,
    entries: [{'id': entryId, 'title': 'Synthetic entry'}],
  );

  Future<SyntheticGroupPage> groups(int offset) async => SyntheticGroupPage(
    epoch: BigInt.one, revision: BigInt.one, offset: BigInt.zero,
    total: BigInt.zero, groups: const [],
  );

  @override
  Future<BridgeGroupSlice> workspaceGroups({
    required int count,
    List<String> previousIDs = const [],
    BigInt? previousRevision,
    int? previousTotal,
  }) async {
    final page = await groups(previousIDs.length);
    return BridgeGroupSlice(
      groups: page.groups, revision: page.revision, total: page.total,
      append: previousIDs.isNotEmpty,
    );
  }

  final bool recycled, website;
  bool failDetail = false;
  final reads = <String>[];
  final copies = <(String, String, int)>[];
  final launches = <(String, int)>[];

  @override
  Future<bool> openWebsite(
    String id,
    int revision, {
    required bool Function() isSelected,
  }) async {
    if (!isSelected()) return false;
    launches.add((id, revision));
    return true;
  }

  @override
  Future<BridgeEntryDetail> detail(String id) async {
    if (failDetail) throw PlatformException(code: 'unavailable');
    return BridgeEntryDetail(
      contentMutationAllowed: !recycled,
      epoch: BigInt.one,
      revision: BigInt.one,
      id: id,
      fields: [
        const BridgeEntryField(name: 'UserName', protected: false, empty: false),
        const BridgeEntryField(name: 'Password', protected: true, empty: true),
        if (website)
          const BridgeEntryField(name: 'URL', protected: false, empty: false),
        const BridgeEntryField(name: entryTypeField, protected: false, empty: false),
        if (recycled)
          const BridgeEntryField(name: 'otp', protected: true, empty: false),
      ],
      location: recycled
          ? const BridgeEntryLocation(group: 'trash', name: '回收站', recycled: true)
          : null,
      tags: recycled ? const ['工作'] : const [],
    );
  }

  @override
  Future<String> field(
    String id,
    String name,
    int revision, {
    bool Function()? isSelected,
  }) async {
    reads.add(name);
    return name == 'URL' ? 'https://example.invalid' : 'synthetic-user';
  }

  @override
  Future<bool> copyField(
    String id,
    String name,
    int revision, {
    required bool Function() isSelected,
  }) async {
    if (!isSelected()) return false;
    copies.add((id, name, revision));
    return true;
  }
}

class _DelayedDetailAccess extends _UsernameOnlyAccess {
  final oldSelection = Completer<void>();

  @override
  Future<BridgeEntryDetail> detail(String id) async {
    if (id == 'old') await oldSelection.future;
    return super.detail(id);
  }
}

class _FailedGroupReadAccess extends _UsernameOnlyAccess {
  int groupReads = 0;

  @override
  Future<SyntheticGroupPage> groups(int offset) {
    if (++groupReads == 1) throw StateError('Synthetic group read failure');
    return super.groups(offset);
  }
}

class _PagedGroupAccess extends _UsernameOnlyAccess {
  final offsets = <int>[];

  @override
  Future<SyntheticGroupPage> groups(int offset) async {
    offsets.add(offset);
    return SyntheticGroupPage(
      epoch: BigInt.one,
      revision: BigInt.one,
      total: BigInt.from(101),
      offset: BigInt.from(offset),
      groups: [
        for (var index = offset; index < (offset + 100).clamp(0, 101); index++)
          BridgeGroupSummary(
            id: 'synthetic-$index',
            parent: index == 0 ? null : 'synthetic-0',
            name: 'Group $index',
            path: 'Group $index',
            depth: index == 0 ? 0 : 1,
            hasChildren: index == 0,
            entries: BigInt.zero,
            recycleBin: false,
            recycled: false,
          ),
      ],
    );
  }
}

class _PublishedEntry extends ChangeNotifier implements VaultEntryUseCase, VaultOpening {
  @override
  VaultOpening get vaultOpenFlow => this;
  @override
  List<RecentVaultLocation> get recentVaults => const [];
  @override
  Set<String> get unavailableRecentVaults => const {};
  @override
  Future<void> refreshRecent() async {}
  @override
  bool get opening => false;
  @override
  bool get selecting => false;
  @override
  bool get restoring => false;
  @override
  bool get busy => false;
  @override
  bool get canReselect => false;
  @override
  String? get error => null;
  @override
  Future<void> restore({
    required Future<bool> Function() readPreference,
    required bool Function() active,
    required void Function() changed,
    required bool Function() canReopen,
  }) async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _WorkspacePreferences implements PreferenceReader {
  const _WorkspacePreferences();
  @override
  Future<Map<String, dynamic>> read() async => {'restoreNavigation': false};
}

Widget productionWorkspace(RustVaultWorkspaceAccess access) {
  return ProviderScope(
    overrides: [
      platformServicesProvider.overrideWithValue(
        PlatformServices(
          preferences: const _WorkspacePreferences(),
          secureInput: const SyntheticSecureInput(),
        ),
      ),
      documentVaultFactoryProvider.overrideWithValue(
        (_, _, _, _) => _PublishedEntry(),
      ),
      windowSessionProvider.overrideWith((_) {
        final controller = WindowSessionController();
        controller.clearSession(selection: (id: access.session.selection, filename: 'Synthetic.kdbx'));
        controller.vaultTitle = 'Synthetic';
        controller.value = controller.value.withSession(access.session);
        controller.advance(createWorkspace: (_, _) => access);
        return controller;
      }),
    ],
    child: Theme(
      data: const KDesign(profile: KProfile.desktop, brightness: Brightness.light).theme(),
      child: const VaultWindow(),
    ),
  );
}

void main() {
  testWidgets('selected entry retains its summary and rejects an older icon for the same ID', (tester) async {
    final selection = WorkspaceEntrySelection();
    final bytes = Uint8List.fromList([1, 2]);
    selection.choose({'id': 'entry', 'title': 'Original', 'iconIndex': 0});
    final firstStamp = selection.stamp;
    selection.updateIcon(firstStamp, bytes);
    selection.refresh([{'id': 'other'}]);
    expect(selection.summary?['title'], 'Original');
    expect(selection.summary?['iconIndex'], 0);
    expect(selection.icon, same(bytes));

    selection.refresh([{'id': 'entry', 'title': 'Renamed', 'iconIndex': 0}]);
    expect(selection.summary?['title'], 'Renamed');
    expect(selection.stamp, firstStamp);

    selection.choose({'id': 'entry', 'title': 'Reopened'});
    selection.updateIcon(firstStamp, bytes);
    expect(selection.icon, isNull);
  });

  test('a superseded inspector read cannot publish fields over the new selection', () async {
    final inspector = WorkspaceEntryDetailState();
    final access = _DelayedDetailAccess();
    final published = <String>[];
    Future<void> load(String id) => inspector.load(
      access: access,
      id: id,
      isCurrent: () => true,
      update: (change) => change(),
      onLoaded: (result) => published.add(result.detail.id),
    );

    final old = load('old');
    await load('new');
    access.oldSelection.complete();
    await old;

    expect(inspector.snapshot?.detail.id, 'new');
    expect(inspector.loading, isFalse);
    expect(access.reads, ['UserName']);
    expect(published, ['new']);
  });

  testWidgets('changing entry sort retires the previous inspector selection', (tester) async {
    tester.view.physicalSize = const Size(1200, 760);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(ProviderScope(
      child: MaterialApp(
        theme: const KDesign(profile: KProfile.desktop, brightness: Brightness.light).theme(),
        home: productionWorkspace(_UsernameOnlyAccess()),
      ),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('entry-0')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('entry-more-actions')), findsOneWidget);

    await tester.tap(find.byTooltip('排序：标题'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('修改日期'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('排序：修改日期'), findsOneWidget);
    expect(find.byKey(const Key('entry-more-actions')), findsNothing);
    expect(find.text('选择条目查看详情'), findsOneWidget);
  });

  testWidgets('workspace errors remain visible when narrow navigation hides the list', (tester) async {
    tester.view.physicalSize = const Size(700, 760);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final access = _FailedGroupReadAccess();
    await tester.pumpWidget(ProviderScope(
      child: MaterialApp(
        theme: const KDesign(profile: KProfile.desktop, brightness: Brightness.light).theme(),
        home: productionWorkspace(access),
      ),
    ));
    await tester.pumpAndSettle();
    final notice = find.byKey(const Key('error'));
    expect(notice, findsOneWidget);
    await tester.tap(find.byKey(const Key('entry-0')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('entry-0')), findsNothing);
    expect(notice, findsOneWidget);
    await tester.tap(find.descendant(of: notice, matching: find.text('重试')));
    await tester.pumpAndSettle();
    expect(notice, findsNothing);
    expect(access.groupReads, 2);
  });

  testWidgets('workspace requests further groups only on demand', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 760);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final access = _PagedGroupAccess();
    await tester.pumpWidget(ProviderScope(
      child: MaterialApp(
        theme: const KDesign(
          profile: KProfile.desktop,
          brightness: Brightness.light,
        ).theme(),
        home: productionWorkspace(access),
      ),
    ));
    await tester.pumpAndSettle();
    expect(access.offsets, [0]);
    expect(find.text('Group 100'), findsNothing);
    final more = find.text('更多分组');
    await tester.scrollUntilVisible(
      more,
      450,
      scrollable: find.descendant(
        of: find.byType(VaultSidebarPane),
        matching: find.byType(Scrollable),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(more);
    await tester.pumpAndSettle();
    expect(access.offsets, [0, 100]);
    expect(find.text('Group 100'), findsOneWidget);
    expect(more, findsNothing);
  });

  testWidgets('unavailable detail exposes the shared retry before field actions', (
    tester,
  ) async {
    final access = _UsernameOnlyAccess()..failDetail = true;
    await tester.pumpWidget(MaterialApp(
      home: productionWorkspace(access),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('entry-0')));
    await tester.pumpAndSettle();
    expect(find.text('重试加载'), findsOneWidget);
    expect(access.reads, isEmpty);

    access.failDetail = false;
    await tester.tap(find.text('重试加载'));
    await tester.pumpAndSettle();
    expect(find.text('重试加载'), findsNothing);
    expect(find.text('synthetic-user'), findsOneWidget);
  });

  testWidgets('retiring a draft removes its TOTP route beneath another dialog', (
    tester,
  ) async {
    final core = SyntheticCore();
    await prepare(tester, core);
    await tester.tap(find.byKey(const Key('edit-entry-workspace')));
    await tester.pumpAndSettle();
    final editor = tester.widget<EntryWorkspace>(find.byType(EntryWorkspace));
    editor.onAddTotp();
    await tester.pumpAndSettle();
    expect(find.byType(TotpSetupDialog), findsOneWidget);
    expect(editor.fields.where((field) => field.name == 'otp'), isEmpty);

    final setupContext = tester.element(find.byType(TotpSetupDialog));
    final navigator = Navigator.of(setupContext);
    final overlay = showDialog<void>(
      context: setupContext,
      builder: (_) => const AlertDialog(title: Text('Separate dialog')),
    );
    await tester.pumpAndSettle();

    await nativeEvent(tester, MethodCall('lockRequested', core.reportedInterface));
    await tester.pumpAndSettle();
    expect(find.byType(TotpSetupDialog, skipOffstage: false), findsNothing);
    expect(find.text('Separate dialog'), findsOneWidget);
    navigator.pop();
    await tester.pumpAndSettle();
    await overlay;
  });

  testWidgets('document detail exposes copy and website on the same URL row', (
    tester,
  ) async {
    final access = _UsernameOnlyAccess(website: true);
    await tester.pumpWidget(MaterialApp(
      home: productionWorkspace(access),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('entry-0')));
    await tester.pumpAndSettle();
    expect(find.text('https://example.invalid'), findsOneWidget);
    await tester.tap(find.byKey(const Key('open-entry-url')));
    await tester.pumpAndSettle();
    expect(access.launches, [('entry', 1)]);

    final urlRow = find.ancestor(
      of: find.byKey(const Key('open-entry-url')),
      matching: find.byType(VaultDetailField),
    );
    await tester.tap(find.descendant(of: urlRow, matching: find.byWidgetPredicate((widget) => widget is KIconButton && widget.tooltip == '复制')));
    await tester.pump();
    expect(access.copies, [('entry', 'URL', 1)]);
  });

  testWidgets('omits an unfilled password without reading or offering actions', (
    tester,
  ) async {
    final access = _UsernameOnlyAccess();
    await tester.pumpWidget(
      MaterialApp(
        theme: const KDesign(
          profile: KProfile.desktop,
          brightness: Brightness.light,
        ).theme(),
        home: productionWorkspace(access),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('entry-0')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('edit-entry-workspace')), findsNothing);

    expect(find.text('synthetic-user'), findsOneWidget);
    expect(find.text(entryTypeField), findsNothing);
    expect(find.text('密码'), findsNothing);
    expect(access.reads, ['UserName']);

    await tester.tap(find.byWidgetPredicate((widget) => widget is KIconButton && widget.tooltip == '复制'));
    await tester.pumpAndSettle();
    expect(access.copies, [('synthetic-entry', 'UserName', 1)]);
  });

  testWidgets('reading menu uses the Mac baseline actions', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: productionWorkspace(_UsernameOnlyAccess()),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('entry-0')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('entry-more-actions')));
    await tester.pumpAndSettle();
    expect(find.text('附件…'), findsOneWidget);
    expect(find.text('历史记录…'), findsOneWidget);
    expect(find.text('生成密码'), findsNothing);
  });

  testWidgets('shows entry tags without loading TOTP for a recycled entry', (
    tester,
  ) async {
    final access = _UsernameOnlyAccess(recycled: true);
    await tester.pumpWidget(
      MaterialApp(
        theme: const KDesign(
          profile: KProfile.desktop,
          brightness: Brightness.light,
        ).theme(),
        home: productionWorkspace(access),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('entry-0')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('edit-entry-workspace')), findsNothing);

    expect(find.text('工作'), findsOneWidget);
    expect(find.text('无标签'), findsNothing);
    expect(find.text('暂时无法加载验证码。'), findsNothing);
    expect(access.reads, ['UserName']);
  });
}
