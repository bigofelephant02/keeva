import 'package:keeva/src/rust/api/remote.dart';

import 'dart:async';
import 'dart:ui' show CheckedState, Tristate;

import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart'
    show PlatformInt64;

// 应用设置页交互测试（product.md §11、§2.5）。
// 验证布局变化与焦点，以及 Rust 设置状态在界面中的呈现。

import 'package:flutter/foundation.dart'
    show defaultTargetPlatform, debugDefaultTargetPlatformOverride;
import 'package:flutter/services.dart' show EventChannel, LogicalKeyboardKey;
import 'package:flutter_test/flutter_test.dart';
import 'package:keeva/host/effect_host.dart';
import 'package:keeva/pages/app_settings.dart';
import 'package:keeva/platform/platform_channel.dart';
import 'package:keeva/src/rust/api/access.dart';
import 'package:keeva/src/rust/api/autofill.dart';
import 'package:keeva/src/rust/api/close.dart';
import 'package:keeva/src/rust/api/diagnostics.dart';
import 'package:keeva/src/rust/api/menu.dart';
import 'package:keeva/src/rust/api/session_views.dart';
import 'package:keeva/src/rust/api/ui.dart';
import 'package:keeva/src/rust/api/vault.dart';
import 'package:keeva/src/rust/api/workspace.dart';
import 'package:keeva/src/rust/api/workspace_save.dart';
import 'package:keeva/src/rust/api/workspace_transfer.dart';
import 'package:keeva/src/rust/frb_generated.dart';
import 'package:keeva/theme/theme.dart';
import 'package:keeva/ui/glyphs.dart';
import 'package:keeva/ui/ui.dart';
import 'package:material_ui/material_ui.dart';

class _FakeApi implements RustLibApi {
  ColorStyleView style = ColorStyleView.ocean;
  AppearanceModeView mode = AppearanceModeView.system;
  SurfaceMaterialView material = SurfaceMaterialView.liquid;
  IconPackView pack = IconPackView.mingcute;
  bool screenLock = true, writeSucceeds = true;
  int screenLockWrites = 0;
  IdleTimeoutView idle = IdleTimeoutView.fiveMinutes;
  ClipboardTimeoutView clipboard = ClipboardTimeoutView.thirtySeconds;
  bool dropboxEnabled = false;
  bool hasBuiltinDropboxAppKey = false;
  String customDropboxAppKey = '';
  bool canChangeDropboxAppKey = true;
  DropboxSupportErrorView? dropboxError;
  Completer<void>? dropboxSaveGate;
  final dropboxCalls = <String?>[];
  List<ConnectionSummaryView> connections = [];
  int beginAuthCalls = 0;
  Completer<CommandResultView>? authReply;
  final reauthorizedIds = <String>[];
  final deletedIds = <String>[];
  final activeCloseRequests = <String>{};

  @override
  List<ConnectionSummaryView> crateApiRemoteListConnections() =>
      List.of(connections);

  @override
  Future<CommandResultView> crateApiRemoteReauthorizeDropboxConnection({
    required String connectionId,
  }) async {
    reauthorizedIds.add(connectionId);
    if (authReply case final pending?) return pending.future;
    return CommandResultView(
      stateSeq: BigInt.zero,
      changed: true,
      events: [EventView.connectionsChanged()],
    );
  }

  @override
  Future<CommandResultView> crateApiRemoteDeleteConnection({
    required String connectionId,
  }) async {
    deletedIds.add(connectionId);
    connections = [
      for (final item in connections)
        if (item.id != connectionId) item,
    ];
    return CommandResultView(
      stateSeq: BigInt.zero,
      changed: true,
      events: [EventView.connectionsChanged()],
    );
  }

  final saved = <ColorStyleView>[];

  @override
  String crateApiVaultDropboxRedirectUri() => 'keeva://auth/dropbox';

  @override
  String crateApiWorkspaceSaveFormatHistorySizeMib({
    required PlatformInt64 bytes,
  }) => bytes.toInt() <= 0 ? '' : '${bytes.toInt() ~/ (1024 * 1024)}';

  @override
  SettingsProjectionView crateApiVaultSettingsProjection() =>
      SettingsProjectionView(
        unlockLanding: UnlockLandingView.all,
        colorStyle: style,
        appearanceMode: mode,
        surfaceMaterial: material,
        iconPack: pack,
        idleTimeout: idle,
        lockOnScreenSleep: screenLock,
        clipboardTimeout: clipboard,
        diagnosticLoggingEnabled: false,
        dropboxEnabled:
            dropboxEnabled ||
            hasBuiltinDropboxAppKey ||
            customDropboxAppKey.trim().isNotEmpty,
        hasBuiltinDropboxAppKey: hasBuiltinDropboxAppKey,
        customDropboxAppKey: customDropboxAppKey.isEmpty
            ? null
            : customDropboxAppKey,
        canChangeDropboxAppKey: canChangeDropboxAppKey,
        dropboxAppKeyBlockReason: canChangeDropboxAppKey
            ? null
            : DropboxAppKeyBlockReasonView.activeDropboxVault,
        canResetDropboxAppKey:
            canChangeDropboxAppKey && customDropboxAppKey.trim().isNotEmpty,
        quickUnlockConfigured: configured,
        canToggleQuickUnlock:
            configured || (unlocked == true && biometric != null),
      );

  @override
  Future<CommandResultView> crateApiVaultSetCustomDropboxAppKey({
    String? appKey,
  }) async {
    dropboxCalls.add(appKey);
    await dropboxSaveGate?.future;
    if (dropboxError case final error?) throw error;
    final trimmed = appKey?.trim() ?? '';
    customDropboxAppKey = trimmed;
    dropboxEnabled = hasBuiltinDropboxAppKey || customDropboxAppKey.isNotEmpty;
    return CommandResultView(stateSeq: BigInt.zero, changed: true, events: []);
  }

  @override
  Future<bool> crateApiVaultSetColorStyle({
    required ColorStyleView style,
  }) async {
    saved.add(style);
    if (writeSucceeds) this.style = style;
    return writeSucceeds;
  }

  @override
  Future<bool> crateApiVaultSetAppearanceMode({
    required AppearanceModeView mode,
  }) async {
    if (writeSucceeds) this.mode = mode;
    return writeSucceeds;
  }

  @override
  Future<bool> crateApiVaultSetSurfaceMaterial({
    required SurfaceMaterialView material,
  }) async {
    if (writeSucceeds) this.material = material;
    return writeSucceeds;
  }

  @override
  Future<bool> crateApiVaultSetIconPack({required IconPackView pack}) async {
    if (writeSucceeds) this.pack = pack;
    return writeSucceeds;
  }

  @override
  Future<bool> crateApiVaultSetIdleTimeout({
    required IdleTimeoutView timeout,
  }) async {
    if (writeSucceeds) idle = timeout;
    return writeSucceeds;
  }

  @override
  Future<bool> crateApiVaultSetLockOnScreenSleep({
    required bool enabled,
  }) async {
    screenLockWrites++;
    if (writeSucceeds) screenLock = enabled;
    return writeSucceeds;
  }

  @override
  Future<bool> crateApiVaultSetClipboardTimeout({
    required ClipboardTimeoutView timeout,
  }) async {
    if (writeSucceeds) clipboard = timeout;
    return writeSucceeds;
  }

  bool? unlocked;
  String session = 'session-a';
  int workspaceReads = 0;
  final settingsReads = <String>[];

  @override
  String crateApiWorkspaceSaveFormatHistoryCount({PlatformInt64? count}) =>
      count == null || count <= 0 ? '' : count.toString();

  @override
  WorkspaceStartView crateApiWorkspaceWorkspaceStart({int? navigationDepth}) {
    workspaceReads++;
    return WorkspaceStartView(
      totpEntries: 0,
      session: session,
      groups: const GroupNodeView(
        id: 'root',
        name: '合成库',
        entryCount: 0,
        children: [],
        removeMenu: RemoveMenuKindView.moveToRecycle,
      ),
      recycleGroups: const [],
      tags: const [],
      scope: const BrowseScopeView(kind: ScopeKindView.all),
      totalEntries: 0,
      favoriteEntries: 0,
    );
  }

  @override
  LibrarySettingsView crateApiWorkspaceSaveWorkspaceLibrarySettings({
    required String session,
  }) {
    settingsReads.add(session);
    return const LibrarySettingsView(
      name: '合成库',
      historyEnabled: true,
      recycleEnabled: true,
    );
  }

  @override
  SaveBlockKindView? crateApiWorkspaceSaveSaveBlockKind() => null;

  @override
  void crateApiWorkspaceSaveWorkspaceValidateCredentials({
    required String session,
    required CredentialChangeView change,
  }) {
    if (change.newPassword != change.confirmation) {
      throw DraftSaveIssueView.credentialConfirmationMismatch;
    }
    if (change.newPassword.isEmpty &&
        change.keyFile == CredentialKeyFileChangeView.keep) {
      throw DraftSaveIssueView.emptyCredential;
    }
    if (change.keyFile == CredentialKeyFileChangeView.replace &&
        change.pickedReference == null) {
      throw DraftSaveIssueView.credentialKeyFileFailed;
    }
    if (change.currentPassword.isEmpty) {
      throw DraftSaveIssueView.currentCredentialRequired;
    }
  }

  BiometricMethod? biometric;
  bool configured = false;
  final enabled = <BigInt>[];
  final disabled = <String>[];
  EventView? enableEvent;

  @override
  AccessView crateApiAccessAccessView() {
    const vault = VaultSummary(
      sourceKind: VaultSourceKindView.local,
      id: 'a',
      displayName: 'Keeva-acceptance',
      fileName: 'synthetic.kdbx',
      directory: '',
      readOnly: false,
      canRevealInFileManager: false,
    );
    return AccessView(
      phase: switch (unlocked) {
        true => AccessPhase.unlocked,
        false => AccessPhase.locked,
        null => AccessPhase.welcome,
      },
      target: unlocked == null ? null : vault,
      recent: const [],
      biometric: biometric,
      actions: [
        if (configured)
          const AccessAction(
            kind: AccessIntentKind.quickUnlock,
            id: 'a',
            enabled: false,
          ),
      ],
      autoQuickUnlockReady: false,
    );
  }

  DiagnosticStatusView diagnosticsStatus = const DiagnosticStatusView(
    enabled: false,
    hasLogs: false,
    clearing: false,
    exportInProgress: false,
    canExport: false,
    canClear: false,
  );

  @override
  DiagnosticStatusView crateApiDiagnosticsDiagnosticStatus() =>
      diagnosticsStatus;

  @override
  AutofillView crateApiAutofillAutofillView() => const AutofillView(
    enabled: false,
    listening: false,
    busy: false,
    clientIds: [],
  );

  @override
  TransferStatusView crateApiWorkspaceTransferWorkspaceTransferStatus({
    required String session,
  }) => const TransferStatusView(
    importPhase: ImportPhaseView.idle(),
    exportPhase: ExportPhaseView.idle,
    canImport: true,
    canExport: true,
    exportBusy: false,
  );

  @override
  bool crateApiCloseCloseRequestActive({required String requestId}) =>
      activeCloseRequests.contains(requestId);

  @override
  CloseReplyView crateApiCloseRequestClose({
    required String requestId,
    required CloseScopeView scope,
    bool? unsubmitted,
  }) {
    if (unsubmitted == true) {
      activeCloseRequests.add(requestId);
      return const CloseReplyView.confirm(canSave: false);
    }
    activeCloseRequests.remove(requestId);
    return CloseReplyView.allow(
      result: CommandResultView(
        stateSeq: BigInt.zero,
        changed: false,
        events: [],
      ),
    );
  }

  @override
  CloseReplyView crateApiCloseDecideClose({
    required String requestId,
    required CloseDecisionView decision,
  }) {
    activeCloseRequests.remove(requestId);
    return decision == CloseDecisionView.discard
        ? CloseReplyView.allow(
            result: CommandResultView(
              stateSeq: BigInt.zero,
              changed: false,
              events: [],
            ),
          )
        : const CloseReplyView.cancel();
  }

  @override
  Future<CommandResultView> crateApiAccessSetQuickUnlock({
    required String id,
    required bool enabled,
    required BigInt nowMs,
  }) async {
    if (enabled) {
      this.enabled.add(nowMs);
      final event = enableEvent;
      if (event == null) return Completer<CommandResultView>().future;
      return CommandResultView(
        stateSeq: BigInt.zero,
        changed: true,
        events: [event],
      );
    }
    disabled.add(id);
    configured = false;
    return CommandResultView(
      stateSeq: BigInt.zero,
      changed: true,
      events: [EventView.quickUnlockDisabled()],
    );
  }

  @override
  MenuSnapshotView crateApiMenuMenuSnapshot({
    required MenuContextView context,
  }) => MenuSnapshotView(
    items: [],
    result: CommandResultView(
      stateSeq: BigInt.zero,
      changed: false,
      events: [],
    ),
  );

  @override
  MenuResultView crateApiMenuMenuExecute({
    required String reference,
    required MenuContextView context,
  }) => MenuResultView(
    result: CommandResultView(
      stateSeq: BigInt.zero,
      changed: false,
      events: [],
    ),
  );

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('fake api: ${invocation.memberName}');
}

void main() {
  final api = _FakeApi();
  RustLib.initMock(api: api);

  Finder keyed(String key) => find.byKey(Key(key));

  void expectHorizontalCategory(
    WidgetTester tester,
    String category,
    String label,
    IdentityGlyph glyph,
  ) {
    final item = keyed('settings-category-$category');
    final mark = find.descendant(
      of: item,
      matching: find.byWidgetPredicate(
        (w) => w is IdentityGlyphIcon && w.glyph == glyph,
      ),
    );
    final name = find.descendant(of: item, matching: find.text(label));
    expect(tester.getTopRight(mark).dx, lessThan(tester.getTopLeft(name).dx));
    expect(tester.getCenter(mark).dy, tester.getCenter(name).dy);
  }

  Future<void> resize(WidgetTester tester, double width, double height) async {
    tester.view.physicalSize = Size(width, height);
    await tester.pumpAndSettle();
  }

  Future<void> select(WidgetTester tester, String category) async {
    final target = keyed('settings-category-$category');
    await tester.ensureVisible(target);
    await tester.pumpAndSettle();
    await tester.tap(target);
    await tester.pumpAndSettle();
  }

  Future<void> pump(
    WidgetTester tester, {
    VoidCallback? onSettingsChanged,
    bool openSecurity = false,
    bool pushSettings = false,
    Size size = const Size(900, 600),
    String? quickUnlockMethod = 'Touch ID',
    TargetPlatform platform = TargetPlatform.macOS,
    double textScale = 1,
    WindowInsets insets = WindowInsets.zero,
    String? initialArgument,
  }) async {
    api.biometric = switch (quickUnlockMethod) {
      'Touch ID' => BiometricMethod.touchId,
      'Face ID' => BiometricMethod.faceId,
      null => null,
      _ => BiometricMethod.device,
    };
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    addTearDown(tester.view.reset);
    tester.binding.defaultBinaryMessenger.setMockStreamHandler(
      const EventChannel('keeva/ui/events'),
      MockStreamHandler.inline(onListen: (_, _) {}),
    );
    final host = EffectHost(
      const PlatformChannel(),
      observeSystemEvents: false,
    );
    addTearDown(host.dispose);
    if (onSettingsChanged != null) {
      host.changes.listen((_) => onSettingsChanged());
    }
    final settings = AppSettingsPage(
      host: host,
      initialArgument: initialArgument,
    );
    final navigator = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: navigator,
        theme: keevaTheme(brightness: Brightness.light)
            .copyWith(platform: platform),
        builder: (context, child) => KFocusVisibility(
          child: MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(textScale)),
            child: KWindowChrome.host(insets: insets, child: child!),
          ),
        ),
        home: pushSettings ? const SizedBox.shrink() : settings,
      ),
    );
    if (pushSettings) {
      unawaited(
        navigator.currentState!.push<void>(
          MaterialPageRoute<void>(builder: (_) => settings),
        ),
      );
    }
    await tester.pumpAndSettle();
    if (openSecurity) await select(tester, 'security');
  }

  setUp(() {
    api
      ..unlocked = null
      ..workspaceReads = 0
      ..settingsReads.clear()
      ..session = 'session-a'
      ..configured = false
      ..enableEvent = null
      ..enabled.clear()
      ..disabled.clear()
      ..activeCloseRequests.clear()
      ..diagnosticsStatus = const DiagnosticStatusView(
        enabled: false,
        hasLogs: false,
        clearing: false,
        exportInProgress: false,
        canExport: false,
        canClear: false,
      );
  });

  KSwitchRow row(WidgetTester t) =>
      t.widget<KSwitchRow>(find.byKey(const Key('quick-unlock-switch')));

  setUp(
    () => api
      ..style = ColorStyleView.ocean
      ..mode = AppearanceModeView.system
      ..material = SurfaceMaterialView.liquid
      ..pack = IconPackView.mingcute
      ..screenLockWrites = 0
      ..screenLock = true
      ..writeSucceeds = true
      ..idle = IdleTimeoutView.fiveMinutes
      ..clipboard = ClipboardTimeoutView.thirtySeconds
      ..dropboxEnabled = false
      ..hasBuiltinDropboxAppKey = false
      ..customDropboxAppKey = ''
      ..canChangeDropboxAppKey = true
      ..dropboxError = null
      ..dropboxCalls.clear()
      ..connections = []
      ..beginAuthCalls = 0
      ..authReply = null
      ..reauthorizedIds.clear()
      ..deletedIds.clear()
      ..saved.clear(),
  );

  testWidgets('Windows 在应用设置中显示自动填充与高级分类', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    await pump(
      tester,
      platform: TargetPlatform.windows,
      quickUnlockMethod: null,
    );
    expect(keyed('settings-category-autofill'), findsOneWidget);
    expect(keyed('settings-category-advanced'), findsOneWidget);
    await select(tester, 'advanced');
    expect(tester.takeException(), isNull);
  });

  for (final compact in [false, true]) {
    testWidgets('六套主题卡片对齐且深浅色保持同一行（窄屏 $compact）', (tester) async {
      await pump(
        tester,
        size: compact ? const Size(390, 650) : const Size(640, 480),
        platform: compact ? TargetPlatform.android : TargetPlatform.macOS,
        textScale: 1.3,
      );
      if (compact) await select(tester, 'appearance');
      final cards = [
        for (final style in ColorStyleView.values)
          tester.getRect(keyed('settings-palette-${style.name}')),
      ];
      if (compact) {
        expect(
          tester.getTopLeft(keyed('settings-back')).dx,
          closeTo(cards.first.left, 1),
        );
      }
      final columns = compact ? 2 : 3;
      for (final (index, card) in cards.indexed) {
        final firstInRow = cards[index - index % columns];
        expect(card.top, firstInRow.top);
        expect(card.left, closeTo(cards[index % columns].left, 0.01));
        expect(card.size.width, closeTo(cards.first.width, 0.01));
        expect(card.size.height, closeTo(cards.first.height, 0.01));
        if (index >= columns) {
          expect(card.top, greaterThan(cards[index - columns].bottom));
        }
      }
      expect(find.text('配色主题'), findsOneWidget);
      final modeRow = [
        for (final mode in AppearanceModeView.values)
          tester.getRect(keyed('settings-mode-${mode.name}')),
      ];
      for (final segment in modeRow) {
        expect(segment.top, closeTo(modeRow.first.top, 0.01));
      }
      expect(modeRow.first.top, greaterThan(cards.last.bottom));
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('双栏关闭按钮在详情标题右侧', (tester) async {
    const controls = Rect.fromLTWH(780, 0, 120, 48);
    await pump(
      tester,
      pushSettings: true,
      insets: const WindowInsets(
        topInset: 48,
        extendsIntoTitlebar: true,
        controlRects: [controls],
      ),
    );
    final back = keyed('settings-return');
    final heading = keyed('settings-detail-appearance');
    expect(tester.getCenter(back).dy, tester.getCenter(heading).dy);
    expect(
      tester.getTopLeft(back).dx,
      greaterThanOrEqualTo(tester.getTopRight(heading).dx),
    );
    expect(tester.getRect(back).overlaps(controls), isFalse);
    expect(tester.getRect(back).top, greaterThanOrEqualTo(controls.bottom));
    await tester.tap(back);
    await tester.pumpAndSettle();
    expect(find.byType(AppSettingsPage), findsNothing);
  });

  testWidgets('配色与深浅色各自保存并通知窗口', (tester) async {
    api.style = ColorStyleView.violet;
    var notified = 0;
    await pump(tester, onSettingsChanged: () => notified++);
    final violet = keyed('settings-palette-violet');
    final ocean = keyed('settings-palette-ocean');
    expect(tester.widget<KChoice>(violet).selected, isTrue);
    await tester.tap(ocean);
    await tester.pumpAndSettle();
    expect(api.saved, [ColorStyleView.ocean]);
    expect(tester.widget<KChoice>(ocean).selected, isTrue);
    await tester.tap(keyed('settings-mode-dark'));
    await tester.pumpAndSettle();
    expect(api.mode, AppearanceModeView.dark);
    expect(tester.widget<KChoice>(ocean).selected, isTrue);
    expect(notified, 2);
  });

  testWidgets('保存失败后保留原值并显示错误', (tester) async {
    api.writeSucceeds = false;
    var notified = 0;
    await pump(tester, onSettingsChanged: () => notified++);
    final dark = keyed('settings-mode-dark');
    await tester.tap(dark);
    await tester.pump();
    expect(
      tester.getSemantics(dark).flagsCollection.isChecked,
      CheckedState.isFalse,
    );
    expect(find.text('无法保存此设置，已恢复原值，请稍后重试'), findsOneWidget);
    expect(notified, 0);
  });

  testWidgets('材质和图标选择分别提交并通知窗口', (tester) async {
    var notified = 0;
    await pump(tester, onSettingsChanged: () => notified++);
    final standard = keyed('settings-material-standard');
    await tester.ensureVisible(standard);
    await tester.tap(standard);
    await tester.pumpAndSettle();
    expect(api.material, SurfaceMaterialView.standard);
    for (final pack in [
      IconPackView.solar,
      IconPackView.phosphor,
      IconPackView.hugeicons,
      IconPackView.mingcute,
    ]) {
      final choice = keyed('settings-pack-${pack.name}');
      await tester.ensureVisible(choice);
      await tester.tap(choice);
      await tester.pumpAndSettle();
      expect(api.pack, pack);
      expect(tester.widget<KChoice>(choice).selected, isTrue);
    }
    expect(notified, 5);
  });

  testWidgets('解锁时读取库设置，换会话和锁定时返回外观', (tester) async {
    await pump(tester);
    final host = tester
        .widget<AppSettingsPage>(find.byType(AppSettingsPage))
        .host;
    expect(api.workspaceReads, 0);
    expect(api.settingsReads, isEmpty);
    api.unlocked = true;
    host.notifyChanged();
    await tester.pumpAndSettle();
    expect(api.settingsReads, ['session-a']);
    await select(tester, 'credentials');
    final field = keyed('library-current-password');
    await tester.enterText(
      find.descendant(of: field, matching: find.byType(EditableText)),
      'fixture',
    );
    await select(tester, 'general');
    api.session = 'session-b';
    host.notifyChanged();
    await tester.pumpAndSettle();
    expect(keyed('settings-detail-appearance'), findsOneWidget);
    expect(api.settingsReads.last, 'session-b');
    await select(tester, 'credentials');
    expect(tester.widget<KInputSurface>(field).controller.text.isEmpty, isTrue);
    final reads = api.workspaceReads;
    api.unlocked = false;
    host.notifyChanged();
    await tester.pumpAndSettle();
    expect(api.workspaceReads, reads);
    expect(keyed('settings-detail-appearance'), findsOneWidget);
    expect(
      find.byKey(
        const Key('settings-category-credentials'),
        skipOffstage: false,
      ),
      findsNothing,
    );
  });

  testWidgets('手机离开设置前处理跨分类保留的凭据草稿', (tester) async {
    api.unlocked = true;
    await pump(
      tester,
      pushSettings: true,
      size: const Size(390, 650),
      platform: TargetPlatform.iOS,
    );
    await select(tester, 'credentials');
    final field = keyed('library-current-password');
    final card = tester.getRect(
      find.ancestor(of: field, matching: find.byType(SettingsRows)).first,
    );
    final label = tester.getRect(find.text('当前主密码'));
    expect(label.top - card.top, closeTo(label.left - card.left, 1));
    await tester.enterText(
      find.descendant(of: field, matching: find.byType(EditableText)),
      'fixture',
    );
    await tester.tap(keyed('settings-back'));
    await tester.pumpAndSettle();
    await select(tester, 'appearance');
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      keyed('settings-return'),
      -200,
      scrollable: find.descendant(
        of: find.byKey(const PageStorageKey('settings-category-scroll')),
        matching: find.byType(Scrollable),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(keyed('settings-return'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('继续编辑'));
    await tester.pumpAndSettle();
    await select(tester, 'credentials');
    expect(
      tester.widget<KInputSurface>(field).controller.text.isNotEmpty,
      isTrue,
    );
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tester.tap(find.text('放弃并关闭'));
    await tester.pumpAndSettle();
    expect(find.byType(AppSettingsPage), findsNothing);
  });

  testWidgets('桌面可用 Tab 从分类进入安全设置并返回', (tester) async {
    await pump(tester, openSecurity: true);
    final trigger = tester.widget<KSelectionTrigger>(
      find.descendant(
        of: keyed('settings-idle'),
        matching: find.byType(KSelectionTrigger),
      ),
    );
    final focus = FocusManager.instance;
    Future<void> tabUntil(bool Function() reached) async {
      final visited = <FocusNode?>{};
      while (!reached() && visited.add(focus.primaryFocus)) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pumpAndSettle();
      }
      expect(reached(), isTrue, reason: 'Tab 应跨越分类与详情的边界');
    }

    await tabUntil(() => trigger.focusNode!.hasPrimaryFocus);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    try {
      await tabUntil(
        () =>
            focus.primaryFocus?.context
                ?.findAncestorWidgetOfExactType<KNavigationItem>() !=
            null,
      );
    } finally {
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    }
  });

  testWidgets('分类随宽度重排，保留详情、选择和焦点', (tester) async {
    await pump(tester, size: const Size(599, 600));
    expect(keyed('settings-category-list'), findsOneWidget);
    expect(keyed('settings-detail-appearance'), findsNothing);
    await select(tester, 'appearance');
    expect(keyed('settings-category-list'), findsNothing);
    expect(keyed('settings-detail-appearance'), findsOneWidget);
    expect(
      FocusManager.instance.primaryFocus?.debugLabel,
      'settings-detail-heading',
    );

    await resize(tester, 600, 600);
    expect(keyed('settings-category-sidebar'), findsOneWidget);
    expect(keyed('settings-detail-appearance'), findsOneWidget);
    final category = keyed('settings-category-appearance');
    final focus = tester.widget<KNavigationItem>(category).focusNode!;
    focus.requestFocus();
    await tester.pump();

    await resize(tester, 840, 600);
    expect(keyed('settings-category-sidebar'), findsOneWidget);
    expect(tester.widget<KNavigationItem>(category).selected, isTrue);
    expect(focus.hasFocus, isTrue);

    await resize(tester, 560, 400);
    expect(keyed('settings-detail-appearance'), findsOneWidget);
    expect(
      FocusManager.instance.primaryFocus?.debugLabel,
      'settings-detail-heading',
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(keyed('settings-category-list'), findsOneWidget);
    expect(focus.hasFocus, isTrue);
  });

  testWidgets('窄屏可通过系统返回回到分类', (tester) async {
    await pump(
      tester,
      size: const Size(390, 650),
      platform: TargetPlatform.android,
    );
    await select(tester, 'appearance');
    expect(keyed('settings-detail-appearance'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(keyed('settings-category-list'), findsOneWidget);
    expect(keyed('settings-detail-appearance'), findsNothing);
  });

  testWidgets('缩小窗口并放大文字后，滚动详情仍可辨认分类并返回', (tester) async {
    api.unlocked = true;
    await pump(tester, size: const Size(560, 400), textScale: 2);
    await select(tester, 'appearance');
    await resize(tester, 360, 320);
    final heading = keyed('settings-detail-appearance');
    final back = keyed('settings-back');
    final headingBefore = tester.getRect(heading);
    final lastOption = keyed('settings-pack-hugeicons');
    final optionBefore = tester.getTopLeft(lastOption);
    await tester.ensureVisible(lastOption);
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(lastOption).dy, lessThan(optionBefore.dy));
    expect(tester.getRect(heading), headingBefore);
    expect(headingBefore.center.dy, tester.getCenter(back).dy);
    await tester.tap(lastOption);
    await tester.pumpAndSettle();
    expect(api.pack, IconPackView.hugeicons);
    await tester.tap(back);
    await tester.pumpAndSettle();
    expect(keyed('settings-category-list'), findsOneWidget);
  });

  testWidgets('默认桌面窗口可完整显示分类和已解锁的安全选项', (tester) async {
    api.unlocked = true;
    const size = Size(KWindow.settingsWidth, KWindow.settingsHeight);
    await pump(tester, size: size);
    expect(keyed('settings-detail-appearance'), findsOneWidget);
    expect(keyed('settings-category-sidebar'), findsOneWidget);
    expectHorizontalCategory(tester, 'appearance', '外观', IdentityGlyph.palette);
    expect(
      tester.getBottomRight(keyed('settings-category-advanced')).dy,
      lessThanOrEqualTo(size.height),
    );
    await select(tester, 'security');
    expect(
      tester.getBottomRight(keyed('settings-lock-on-screen-sleep')).dy,
      lessThanOrEqualTo(size.height),
    );
    expect(keyed('settings-clipboard-time'), findsOneWidget);
  });

  testWidgets('切换外观、安全与剪贴板和高级时，首张卡片顶部对齐', (tester) async {
    api.unlocked = true;
    await pump(tester);
    double firstCardTop(String key) => tester.getTopLeft(keyed(key)).dy;

    final appearanceTop = firstCardTop('settings-palette-ocean');
    await select(tester, 'security');
    expect(firstCardTop('quick-unlock-switch'), appearanceTop);

    await select(tester, 'advanced');
    expect(firstCardTop('diagnostics-enabled'), appearanceTop);
  });

  testWidgets('手机横屏仍逐级返回，旋转保留分类', (tester) async {
    await pump(
      tester,
      size: const Size(768, 390),
      platform: TargetPlatform.android,
      textScale: 2,
    );
    expect(keyed('settings-category-list'), findsOneWidget);
    expect(keyed('settings-detail-appearance'), findsNothing);
    await select(tester, 'appearance');
    await resize(tester, 390, 768);
    expect(keyed('settings-detail-appearance'), findsOneWidget);
    expect(keyed('settings-category-appearance'), findsNothing);
    await resize(tester, 768, 390);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(keyed('settings-category-list'), findsOneWidget);
    expect(
      FocusManager.instance.primaryFocus?.debugLabel,
      'settings-category-appearance',
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('平板在 600 宽展开横向分类，放大文字仍可切换', (tester) async {
    await pump(
      tester,
      size: const Size(600, 768),
      platform: TargetPlatform.iOS,
      textScale: 2,
    );
    expect(keyed('settings-category-sidebar'), findsOneWidget);
    expectHorizontalCategory(tester, 'appearance', '外观', IdentityGlyph.palette);
    await select(tester, 'security');
    expect(keyed('settings-detail-security'), findsOneWidget);
    expect(keyed('settings-category-security'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  for (final activation in [
    LogicalKeyboardKey.enter,
    LogicalKeyboardKey.space,
  ]) {
    testWidgets(
      '闲置时长菜单拦截方向键与 ${activation.keyLabel}',
      (tester) async {
        api.idle = IdleTimeoutView.fifteenMinutes;
        await pump(tester, openSecurity: true, platform: defaultTargetPlatform);
        final trigger = find.descendant(
          of: keyed('settings-idle'),
          matching: find.byType(KSelectionTrigger),
        );
        await tester.tap(trigger);
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(activation);
        await tester.pumpAndSettle();
        expect(api.screenLockWrites, 0);
        expect(api.screenLock, isTrue);
        expect(api.idle, IdleTimeoutView.thirtyMinutes);
        expect(find.byType(KMenuRow), findsNothing);
        expect(
          Focus.of(tester.element(find.text('30 分钟'))).hasPrimaryFocus,
          isTrue,
        );
      },
      variant: TargetPlatformVariant({
        TargetPlatform.macOS,
        TargetPlatform.android,
      }),
    );
  }

  testWidgets('时长触发器支持上下键展开，取消后回焦', (t) async {
    api.idle = IdleTimeoutView.fifteenMinutes;
    await pump(t, openSecurity: true);
    final trigger = find.descendant(
      of: keyed('settings-idle'),
      matching: find.byType(KSelectionTrigger),
    );
    final focus = t.widget<KSelectionTrigger>(trigger).focusNode!;
    focus.requestFocus();
    await t.pumpAndSettle();
    for (final arrow in [
      LogicalKeyboardKey.arrowUp,
      LogicalKeyboardKey.arrowDown,
    ]) {
      await t.sendKeyEvent(arrow);
      await t.pumpAndSettle();
      expect(t.widget<KSelectionTrigger>(trigger).open, isTrue);
      final rows = find.byType(KMenuRow);
      expect(t.widget<KMenuRow>(rows.at(2)).focusNode!.hasPrimaryFocus, isTrue);
      expect(
        t.getSemantics(rows.at(2)).flagsCollection.isSelected,
        Tristate.isTrue,
      );
      expect(
        t.getSemantics(rows.first).flagsCollection.isSelected,
        Tristate.isFalse,
      );
      await t.sendKeyEvent(LogicalKeyboardKey.home);
      await t.pumpAndSettle();
      await t.sendKeyEvent(LogicalKeyboardKey.escape);
      await t.pumpAndSettle();
      expect(rows, findsNothing);
      expect(focus.hasPrimaryFocus, isTrue);
      expect(api.idle, IdleTimeoutView.fifteenMinutes);
    }
  });

  testWidgets('锁定和剪贴板设置提交实际意图', (tester) async {
    var notified = 0;
    await pump(tester, openSecurity: true, onSettingsChanged: () => notified++);
    await tester.tap(find.text('5 分钟'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('15 分钟'));
    await tester.pumpAndSettle();
    expect(api.idle, IdleTimeoutView.fifteenMinutes);
    await tester.tap(keyed('settings-lock-on-screen-sleep'));
    await tester.pumpAndSettle();
    expect(api.screenLock, isFalse);

    await tester.ensureVisible(keyed('settings-clipboard-time'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('30 秒'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('15 秒'));
    await tester.pumpAndSettle();
    expect(api.clipboard, ClipboardTimeoutView.fifteenSeconds);

    expect(keyed('settings-category-startup'), findsNothing);
    expect(notified, 3);
  });

  testWidgets('设备不可用时隐藏开关，仍可移除已有登记', (tester) async {
    api.unlocked = true;
    await pump(tester, openSecurity: true, quickUnlockMethod: null);
    expect(keyed('quick-unlock-unavailable'), findsOneWidget);
    expect(keyed('quick-unlock-switch'), findsNothing);
    api.configured = true;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(row(tester).onChanged, isNotNull);
    await tester.tap(keyed('quick-unlock-switch'));
    await tester.pumpAndSettle();
    expect(api.disabled, ['a']);
    expect(keyed('quick-unlock-unavailable'), findsOneWidget);
  });

  testWidgets('Esc 先关闭底部时长菜单，再从子页返回分类', (tester) async {
    await pump(tester, size: const Size(560, 400));
    await select(tester, 'security');
    expect(keyed('settings-detail-security'), findsOneWidget);
    await tester.tap(find.text('5 分钟'));
    await tester.pumpAndSettle();
    expect(find.text('15 分钟'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text('15 分钟'), findsNothing);
    expect(keyed('settings-detail-security'), findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(keyed('settings-category-list'), findsOneWidget);
  });

  testWidgets('桌面设置中的 Esc 先关闭下拉菜单，再关闭设置', (tester) async {
    var notified = 0;
    await pump(tester, pushSettings: true, onSettingsChanged: () => notified++);
    await select(tester, 'security');
    await tester.ensureVisible(keyed('settings-clipboard-time'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('30 秒'));
    await tester.pumpAndSettle();
    final option = find.text('15 秒');
    expect(option.hitTestable(), findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(option, findsNothing);
    expect(keyed('settings-clipboard-time').hitTestable(), findsOneWidget);
    expect(api.clipboard, ClipboardTimeoutView.thirtySeconds);
    expect(notified, 0);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byType(AppSettingsPage), findsNothing);
  });

  testWidgets('没有会话：不给开关，只给说明', (tester) async {
    await pump(tester, openSecurity: true);
    expect(find.byKey(const Key('quick-unlock-switch')), findsNothing);
    expect(find.byKey(const Key('quick-unlock-none')), findsOneWidget);
  });

  testWidgets('已锁定且未开启：开关关闭且不可用', (tester) async {
    api.unlocked = false;
    await pump(tester, openSecurity: true);
    expect(row(tester).value, isFalse);
    expect(row(tester).onChanged, isNull);
  });

  testWidgets('已锁定且已开启：可以关闭，提交关闭意图', (tester) async {
    api
      ..unlocked = false
      ..configured = true;
    await pump(tester, openSecurity: true);
    expect(row(tester).value, isTrue);
    expect(row(tester).onChanged, isNotNull);
    await tester.tap(find.byKey(const Key('quick-unlock-switch')));
    await tester.pumpAndSettle();
    expect(api.disabled, ['a']);
    expect(row(tester).value, isFalse);
  });

  testWidgets('已解锁：打开开关提交开启意图，进行中不可再点', (tester) async {
    api.unlocked = true;
    await pump(tester, openSecurity: true);
    expect(row(tester).onChanged, isNotNull);
    await tester.tap(find.byKey(const Key('quick-unlock-switch')));
    await tester.pump();
    expect(api.enabled, hasLength(1));
    expect(row(tester).onChanged, isNull);
  });

  testWidgets('开启成功：开关随 Rust 状态变为开', (tester) async {
    api
      ..unlocked = true
      ..enableEvent = const EventView.quickUnlockEnabled();
    var notified = 0;
    await pump(tester, openSecurity: true, onSettingsChanged: () => notified++);
    api.configured = true; // Rust 写入成功后登记。
    await tester.tap(find.byKey(const Key('quick-unlock-switch')));
    await tester.pumpAndSettle();
    expect(row(tester).value, isTrue);
    expect(row(tester).onChanged, isNotNull);
    expect(notified, 1);
  });

  testWidgets('开启失败：开关回到关，可以重试', (tester) async {
    api
      ..unlocked = true
      ..enableEvent = const EventView.quickUnlockEnableFailed(
        error: QuickUnlockErrorView.unavailable,
      );
    await pump(tester, openSecurity: true);
    await tester.tap(find.byKey(const Key('quick-unlock-switch')));
    await tester.pumpAndSettle();
    expect(row(tester).value, isFalse);
    expect(row(tester).onChanged, isNotNull);
  });

  testWidgets('手机设置首页统一分组、图标入口与实时摘要，安全二级页支持底部选择器', (tester) async {
    api.unlocked = true;
    await pump(
      tester,
      size: const Size(390, 844),
      platform: TargetPlatform.iOS,
    );
    expect(keyed('settings-category-list'), findsOneWidget);
    expect(keyed('settings-category-security'), findsOneWidget);
    expect(keyed('settings-category-clipboard'), findsNothing);
    expect(keyed('settings-category-history'), findsNothing);
    expect(keyed('settings-category-remote'), findsNothing);
    expect(keyed('settings-category-diagnostics'), findsNothing);
    expect(keyed('settings-idle'), findsNothing);
    expect(keyed('settings-clipboard-time'), findsNothing);
    expect(find.text('应用'), findsOneWidget);
    expect(find.text('其他'), findsNothing);
    expect(find.text('安全与剪贴板'), findsOneWidget);
    expect(find.text('海蓝 · 跟随系统'), findsOneWidget);
    expect(find.text('闲置 5 分钟 · 剪贴板 30 秒'), findsOneWidget);
    expect(
      find.descendant(
        of: keyed('settings-category-general'),
        matching: find.text('常规'),
      ),
      findsOneWidget,
    );
    expect(find.text('常规与条目历史'), findsNothing);
    expect(keyed('settings-category-advanced'), findsOneWidget);

    final appGroup = find
        .descendant(
          of: keyed('settings-category-list'),
          matching: find.text('应用'),
        )
        .first;
    final libraryGroup = find
        .descendant(
          of: keyed('settings-category-list'),
          matching: find.textContaining('当前密码库 ·'),
        )
        .first;
    expect(
      tester.getTopLeft(appGroup).dx,
      closeTo(tester.getTopLeft(libraryGroup).dx, 1),
    );
    expect(tester.widget<Text>(appGroup).style?.fontWeight, FontWeight.w500);

    await select(tester, 'security');
    expect(keyed('settings-detail-security'), findsOneWidget);
    expect(keyed('settings-idle'), findsOneWidget);
    expect(keyed('settings-clipboard-time'), findsOneWidget);
    await tester.tap(find.text('5 分钟'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('15 分钟'));
    await tester.pumpAndSettle();
    expect(api.idle, IdleTimeoutView.fifteenMinutes);

    await tester.tap(keyed('settings-back'));
    await tester.pumpAndSettle();
    expect(find.text('闲置 15 分钟 · 剪贴板 30 秒'), findsOneWidget);
  });

  testWidgets('手机设置二级详情页不显示关闭按钮，返回后可在首页退回且未保存触发放弃确认', (tester) async {
    api.unlocked = true;
    await pump(
      tester,
      pushSettings: true,
      size: const Size(390, 844),
      platform: TargetPlatform.android,
    );
    expect(keyed('settings-return'), findsOneWidget);
    expect(
      tester.widget<KIconAction>(keyed('settings-return')).glyph,
      Glyph.back,
    );
    await select(tester, 'credentials');
    expect(keyed('settings-detail-close'), findsNothing);
    expect(keyed('settings-return'), findsNothing);
    expect(keyed('settings-back'), findsOneWidget);

    await tester.enterText(
      find.descendant(
        of: keyed('library-current-password'),
        matching: find.byType(EditableText),
      ),
      'fixture',
    );
    await tester.tap(keyed('settings-back'));
    await tester.pumpAndSettle();
    expect(keyed('settings-return'), findsOneWidget);

    await tester.tap(keyed('settings-return'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('继续编辑'));
    await tester.pumpAndSettle();
    expect(find.byType(AppSettingsPage), findsOneWidget);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tester.tap(find.text('放弃并关闭'));
    await tester.pumpAndSettle();
    expect(find.byType(AppSettingsPage), findsNothing);
  });

  testWidgets('紧凑宽度设置二级详情页使用图标返回且标题居中对称', (tester) async {
    api.unlocked = true;
    await pump(
      tester,
      pushSettings: true,
      size: const Size(390, 844),
      platform: TargetPlatform.android,
    );
    await select(tester, 'appearance');
    expect(keyed('settings-back'), findsOneWidget);
    expect(keyed('settings-return'), findsNothing);
    expect(
      find.descendant(of: keyed('settings-back'), matching: find.text('返回')),
      findsNothing,
    );
    expect(keyed('settings-detail-close'), findsNothing);
    final title = tester.widget<Text>(
      find.descendant(
        of: keyed('settings-detail-appearance'),
        matching: find.byType(Text),
      ),
    );
    expect(title.textAlign, TextAlign.center);
  });

  testWidgets('Dropbox App Key 保存期间拦住遮罩与 Escape 取消', (tester) async {
    api.canChangeDropboxAppKey = true;
    api.dropboxSaveGate = Completer<void>();
    final gate = api.dropboxSaveGate!;
    addTearDown(() {
      if (!gate.isCompleted) gate.complete();
      api.dropboxSaveGate = null;
    });
    await pump(
      tester,
      size: const Size(900, 600),
      platform: TargetPlatform.macOS,
    );
    await select(tester, 'advanced');
    await tester.ensureVisible(keyed('settings-dropbox-app-key-open'));
    await tester.pumpAndSettle();
    await tester.tap(keyed('settings-dropbox-app-key-open'));
    await tester.pumpAndSettle();
    await tester.enterText(
      keyed('dropbox-app-key-input'),
      'synthetic-pending-key',
    );
    await tester.tap(keyed('dropbox-app-key-save'));
    await tester.pump();
    await tester.tapAt(const Offset(4, 4));
    await tester.pump(KDurations.press);
    await tester.pump();
    expect(keyed('dropbox-app-key-dialog'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump(KDurations.press);
    await tester.pump();
    expect(keyed('dropbox-app-key-dialog'), findsOneWidget);
    gate.complete();
    await tester.pumpAndSettle();
    expect(keyed('dropbox-app-key-dialog'), findsNothing);
    expect(api.customDropboxAppKey, 'synthetic-pending-key');
    expect(keyed('settings-detail-advanced'), findsOneWidget);
  });

  testWidgets('设置页可配置自定义 Dropbox App Key 并支持恢复默认和锁定提示', (tester) async {
    for (final (compact, size, platform) in [
      (true, const Size(390, 844), TargetPlatform.android),
      (false, const Size(900, 600), TargetPlatform.macOS),
    ]) {
      api
        ..dropboxEnabled = false
        ..hasBuiltinDropboxAppKey = false
        ..customDropboxAppKey = ''
        ..canChangeDropboxAppKey = true
        ..dropboxCalls.clear();
      await pump(tester, size: size, platform: platform);
      await select(tester, 'advanced');
      expect(keyed('settings-detail-advanced'), findsOneWidget);
      await tester.ensureVisible(keyed('settings-dropbox-app-key-open'));
      await tester.pumpAndSettle();
      await tester.tap(keyed('settings-dropbox-app-key-open'));
      await tester.pumpAndSettle();
      expect(keyed('dropbox-app-key-dialog'), findsOneWidget);
      await tester.enterText(
        keyed('dropbox-app-key-input'),
        'synthetic-custom-app-key',
      );
      await tester.tap(keyed('dropbox-app-key-save'));
      await tester.pumpAndSettle();
      expect(api.customDropboxAppKey, 'synthetic-custom-app-key');
      expect(keyed('dropbox-app-key-dialog'), findsNothing);

      api.hasBuiltinDropboxAppKey = true;
      await tester.ensureVisible(keyed('settings-dropbox-app-key-open'));
      await tester.pumpAndSettle();
      await tester.tap(keyed('settings-dropbox-app-key-open'));
      await tester.pumpAndSettle();
      expect(keyed('dropbox-app-key-reset'), findsOneWidget);
      await tester.tap(keyed('dropbox-app-key-reset'));
      await tester.pumpAndSettle();
      expect(api.customDropboxAppKey, isEmpty);

      api.canChangeDropboxAppKey = false;
      await tester.ensureVisible(keyed('settings-dropbox-app-key-open'));
      await tester.pumpAndSettle();
      await tester.tap(keyed('settings-dropbox-app-key-open'));
      await tester.pumpAndSettle();
      expect(keyed('dropbox-app-key-locked-notice'), findsOneWidget);
      expect(
        tester.widget<KButton>(keyed('dropbox-app-key-save')).onPressed,
        isNull,
      );
      if (compact) {
        await tester.binding.handlePopRoute();
      } else {
        await tester.tap(keyed('dropbox-app-key-close'));
      }
      await tester.pumpAndSettle();
    }
  });

  testWidgets('initialArgument 为 vault-general 时打开常规库设置', (tester) async {
    api.unlocked = true;
    await pump(tester, initialArgument: 'vault-general');
    expect(find.byKey(const Key('library-settings-name')), findsOneWidget);
  });

  testWidgets('跨断点收缩保留常规与条目历史详情并聚焦，卸载后不触发帧后同步', (tester) async {
    api.unlocked = true;
    await pump(tester, size: const Size(900, 600));
    await select(tester, 'general');
    expect(keyed('settings-detail-general'), findsOneWidget);
    expect(keyed('library-settings-history-enabled'), findsOneWidget);

    await resize(tester, 560, 400);
    expect(keyed('settings-detail-general'), findsOneWidget);
    expect(keyed('settings-back'), findsOneWidget);
    expect(keyed('library-settings-history-enabled'), findsOneWidget);

    // Resize back across breakpoint and unmount before postframe callback runs.
    tester.view.physicalSize = const Size(900, 600);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('侧栏精确显示 4 个应用分类与 3 个当前密码库分类，无独立剪贴板/远端/历史/诊断分类', (tester) async {
    api.unlocked = true;
    await pump(
      tester,
      size: const Size(900, 700),
      platform: TargetPlatform.macOS,
    );
    final sidebar = keyed('settings-category-sidebar');
    expect(
      find.descendant(of: sidebar, matching: find.byType(KNavigationItem)),
      findsNWidgets(7),
    );
    for (final id in [
      'appearance',
      'security',
      'autofill',
      'advanced',
      'general',
      'credentials',
      'transfer',
    ]) {
      expect(
        find.descendant(of: sidebar, matching: keyed('settings-category-$id')),
        findsOneWidget,
      );
    }
    for (final removed in ['clipboard', 'remote', 'history', 'diagnostics']) {
      expect(keyed('settings-category-$removed'), findsNothing);
    }
  });

  testWidgets('高级分类显示诊断日志与 Dropbox App Key，并在紧凑首页动态显示摘要', (tester) async {
    await pump(
      tester,
      size: const Size(390, 844),
      platform: TargetPlatform.android,
    );
    expect(find.text('日志未开启'), findsOneWidget);

    api
      ..diagnosticsStatus = const DiagnosticStatusView(
        enabled: true,
        hasLogs: false,
        clearing: false,
        exportInProgress: false,
        canExport: false,
        canClear: false,
      )
      ..customDropboxAppKey = 'custom-key-1';
    final host = tester
        .widget<AppSettingsPage>(find.byType(AppSettingsPage))
        .host;
    await host.notifyChanged();
    await tester.pumpAndSettle();
    expect(find.text('日志已开启 · 自定义 Dropbox App Key'), findsOneWidget);

    api.diagnosticsStatus = const DiagnosticStatusView(
      enabled: true,
      hasLogs: true,
      clearing: false,
      exportInProgress: false,
      canExport: true,
      canClear: true,
    );
    await host.notifyChanged();
    await tester.pumpAndSettle();
    expect(find.text('日志已开启 · 已有日志 · 自定义 Dropbox App Key'), findsOneWidget);

    await select(tester, 'advanced');
    expect(keyed('settings-detail-advanced'), findsOneWidget);
    expect(keyed('diagnostics-enabled'), findsOneWidget);
    expect(keyed('settings-dropbox-app-key-open'), findsOneWidget);
    expect(find.text('自定义'), findsOneWidget);
  });

  testWidgets('紧凑首页所有分类均以图标入口呈现并进入二级详情页，且常规包含条目历史', (tester) async {
    api
      ..unlocked = true
      ..configured = true;
    await pump(
      tester,
      size: const Size(390, 844),
      platform: TargetPlatform.android,
    );
    expect(keyed('settings-idle'), findsNothing);
    expect(keyed('settings-clipboard-time'), findsNothing);
    expect(
      find.descendant(
        of: keyed('settings-category-list'),
        matching: find.byType(KSwitchRow),
      ),
      findsNothing,
    );
    expect(
      find.descendant(
        of: keyed('settings-category-list'),
        matching: find.text('快速解锁 · 闲置 5 分钟 · 剪贴板 30 秒'),
      ),
      findsOneWidget,
    );

    for (final (id, title) in [
      ('appearance', '外观'),
      ('security', '安全与剪贴板'),
      ('autofill', '自动填充'),
      ('advanced', '高级'),
      ('general', '常规'),
      ('credentials', '密码与密钥'),
      ('transfer', '导入与导出'),
    ]) {
      final item = keyed('settings-category-$id');
      expect(
        find.descendant(of: item, matching: find.byType(IdentityGlyphIcon)),
        findsOneWidget,
      );
      await select(tester, id);
      expect(keyed('settings-detail-$id'), findsOneWidget);
      expect(
        find.descendant(
          of: keyed('settings-detail-$id'),
          matching: find.text(title),
        ),
        findsOneWidget,
      );
      if (id == 'security') {
        expect(keyed('settings-idle'), findsOneWidget);
        expect(keyed('settings-clipboard-time'), findsOneWidget);
      }
      if (id == 'general') {
        expect(keyed('library-settings-name'), findsOneWidget);
        expect(keyed('library-settings-recycle'), findsOneWidget);
        expect(keyed('library-settings-history-enabled'), findsOneWidget);
      }
      await tester.tap(keyed('settings-back'));
      await tester.pumpAndSettle();
    }
  });
}
