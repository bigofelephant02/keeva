import 'dart:async';

import 'package:flutter/foundation.dart'
    show TargetPlatform, debugDefaultTargetPlatformOverride;
import 'package:flutter/services.dart'
    show EventChannel, MethodCall, MethodChannel, StandardMethodCodec;
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart'
    show PlatformInt64, PlatformInt64Util;
import 'package:flutter_test/flutter_test.dart';
import 'package:keeva/host/effect_host.dart';
import 'package:keeva/main.dart' show bindSettingsWindow;
import 'package:keeva/pages/app_settings.dart';
import 'package:keeva/pages/app_settings_appearance.dart';
import 'package:keeva/pages/app_settings_choice_grid.dart';
import 'package:keeva/pages/app_settings_close_guard.dart';
import 'package:keeva/pages/app_settings_coordinator.dart';
import 'package:keeva/pages/app_settings_detail_pane.dart';
import 'package:keeva/pages/app_settings_navigation.dart';
import 'package:keeva/pages/autofill_settings.dart';
import 'package:keeva/pages/diagnostics_settings.dart';
import 'package:keeva/pages/shared/settings_feedback.dart';
import 'package:keeva/pages/workspace_library_credentials.dart';
import 'package:keeva/pages/workspace_library_credentials_views.dart';
import 'package:keeva/pages/workspace_library_settings.dart';
import 'package:keeva/pages/workspace_library_settings_views.dart';
import 'package:keeva/platform/platform_channel.dart';
import 'package:keeva/src/rust/api/access.dart';
import 'package:keeva/src/rust/api/autofill.dart';
import 'package:keeva/src/rust/api/close.dart';
import 'package:keeva/src/rust/api/diagnostics.dart';
import 'package:keeva/src/rust/api/menu.dart';
import 'package:keeva/src/rust/api/remote.dart';
import 'package:keeva/src/rust/api/session_views.dart';
import 'package:keeva/src/rust/api/ui.dart';
import 'package:keeva/src/rust/api/vault.dart';
import 'package:keeva/src/rust/api/workspace.dart';
import 'package:keeva/src/rust/api/workspace_save.dart';
import 'package:keeva/src/rust/frb_generated.dart';
import 'package:keeva/theme/theme.dart';
import 'package:keeva/ui/glyphs.dart';
import 'package:keeva/ui/ui.dart';
import 'package:material_ui/material_ui.dart';

class _SettingsPageApi extends Fake implements RustLibApi {
  DiagnosticStatusView status = const DiagnosticStatusView(
    enabled: false,
    hasLogs: false,
    clearing: false,
    exportInProgress: false,
    canExport: false,
    canClear: false,
  );
  final closeRequests = <(String, CloseScopeView, bool?)>[];
  Completer<CloseReplyView>? pendingClose;
  bool unlocked = false;
  bool canToggleQuickUnlock = false;
  BiometricMethod? biometric;
  String session = 'session-1';
  Future<CommandResultView> Function(String id, bool enabled)? onSetQuickUnlock;
  LibrarySettingsView library = const LibrarySettingsView(
    name: '个人密码库',
    historyEnabled: true,
    historyMaxItems: 10,
    historyMaxSize: 6 * 1024 * 1024,
    recycleEnabled: true,
  );
  int previewCalls = 0;
  int saveCalls = 0;
  final List<(String session, BigInt reference)> clearedKeyFiles = [];

  void resetUnlocked() {
    unlocked = false;
    canToggleQuickUnlock = false;
    biometric = null;
    onSetQuickUnlock = null;
    session = 'session-1';
    library = const LibrarySettingsView(
      name: '个人密码库',
      historyEnabled: true,
      historyMaxItems: 10,
      historyMaxSize: 6 * 1024 * 1024,
      recycleEnabled: true,
    );
    previewCalls = 0;
    saveCalls = 0;
    clearedKeyFiles.clear();
  }

  @override
  SettingsProjectionView crateApiVaultSettingsProjection() =>
      _projection(canToggleQuickUnlock: canToggleQuickUnlock);

  @override
  DiagnosticStatusView crateApiDiagnosticsDiagnosticStatus() => status;

  @override
  AutofillView crateApiAutofillAutofillView() => const AutofillView(
    enabled: false,
    listening: false,
    busy: false,
    clientIds: [],
  );

  @override
  AccessView crateApiAccessAccessView() => unlocked
      ? AccessView(
          biometric: biometric,
          phase: AccessPhase.unlocked,
          target: const VaultSummary(
            id: 'v-1',
            sourceKind: VaultSourceKindView.local,
            displayName: '个人密码库',
            fileName: 'personal.kdbx',
            directory: '/synthetic',
            readOnly: false,
            canRevealInFileManager: false,
          ),
          recent: const [],
          actions: const [],
          autoQuickUnlockReady: false,
        )
      : AccessView(
          biometric: biometric,
          phase: AccessPhase.welcome,
          recent: const [],
          actions: const [],
          autoQuickUnlockReady: false,
        );

  @override
  Future<CommandResultView> crateApiAccessSetQuickUnlock({
    required String id,
    required bool enabled,
    required BigInt nowMs,
  }) =>
      onSetQuickUnlock?.call(id, enabled) ??
      Future.value(
        CommandResultView(stateSeq: BigInt.zero, changed: false, events: []),
      );

  @override
  WorkspaceStartView crateApiWorkspaceWorkspaceStart({int? navigationDepth}) =>
      WorkspaceStartView(
        totpEntries: 0,
        session: session,
        groups: const GroupNodeView(
          id: 'root',
          name: '',
          children: [],
          entryCount: 0,
          removeMenu: RemoveMenuKindView.moveToRecycle,
        ),
        recycleGroups: const [],
        tags: const [],
        scope: const BrowseScopeView(kind: ScopeKindView.all),
        totalEntries: 0,
        favoriteEntries: 0,
      );

  @override
  LibrarySettingsView crateApiWorkspaceSaveWorkspaceLibrarySettings({
    required String session,
  }) => library;

  @override
  SaveBlockKindView? crateApiWorkspaceSaveSaveBlockKind() => null;

  @override
  String crateApiWorkspaceSaveFormatHistoryCount({PlatformInt64? count}) =>
      count?.toString() ?? '';

  @override
  String crateApiWorkspaceSaveFormatHistorySizeMib({
    required PlatformInt64 bytes,
  }) => (bytes ~/ (1024 * 1024)).toString();

  @override
  PlatformInt64 crateApiWorkspaceSaveParseHistoryCount({
    required String input,
  }) {
    final parsed = int.tryParse(input);
    if (parsed == null || parsed <= 0) {
      throw DraftSaveIssueView.invalidHistoryLimit;
    }
    return PlatformInt64Util.from(parsed);
  }

  @override
  PlatformInt64 crateApiWorkspaceSaveParseHistorySizeMib({
    required String text,
  }) => PlatformInt64Util.from((int.tryParse(text) ?? 6) * 1024 * 1024);

  @override
  LibrarySettingsPreviewView
  crateApiWorkspaceSaveWorkspacePreviewLibrarySettings({
    required String session,
    required LibrarySettingsEditView edit,
  }) {
    previewCalls += 1;
    library = LibrarySettingsView(
      name: edit.name ?? library.name,
      historyEnabled: edit.historyEnabled ?? library.historyEnabled,
      historyMaxItems: edit.historyMaxItems ?? library.historyMaxItems,
      historyMaxSize: edit.historyMaxSize ?? library.historyMaxSize,
      recycleEnabled: edit.recycleEnabled ?? library.recycleEnabled,
    );
    return LibrarySettingsPreviewView(
      reference: BigInt.one,
      affectedEntries: BigInt.zero,
      removedVersions: BigInt.zero,
    );
  }

  @override
  Future<CommandResultView> crateApiWorkspaceSaveWorkspaceSaveLibrarySettings({
    required String session,
    required BigInt reference,
    required bool confirmed,
  }) async {
    saveCalls += 1;
    return CommandResultView(
      stateSeq: BigInt.zero,
      changed: true,
      events: [
        EventView.save(
          event: SaveEventView.librarySettingsSaved(reference: reference),
        ),
      ],
    );
  }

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

  @override
  Future<CommandResultView>
  crateApiWorkspaceSaveWorkspacePickCredentialKeyFile({
    required String session,
  }) async =>
      CommandResultView(stateSeq: BigInt.zero, changed: false, events: []);

  @override
  CommandResultView crateApiWorkspaceSaveWorkspaceClearCredentialKeyFile({
    required String session,
    required BigInt reference,
  }) {
    clearedKeyFiles.add((session, reference));
    return CommandResultView(stateSeq: BigInt.zero, changed: true, events: []);
  }

  @override
  CommandResultView crateApiSessionReportActivity({required BigInt nowMs}) =>
      CommandResultView(stateSeq: BigInt.zero, changed: false, events: []);

  @override
  bool crateApiCloseCloseRequestActive({required String requestId}) => true;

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
  StrengthView crateApiVaultPasswordStrength({required String password}) =>
      const StrengthView(score: 2, guessesLog10: 6.0);

  @override
  CloseReplyView crateApiCloseRequestClose({
    required String requestId,
    required CloseScopeView scope,
    bool? unsubmitted,
  }) {
    closeRequests.add((requestId, scope, unsubmitted));
    return const CloseReplyView.confirm(canSave: false);
  }

  @override
  CloseReplyView crateApiCloseDecideClose({
    required String requestId,
    required CloseDecisionView decision,
  }) => decision == CloseDecisionView.discard
      ? CloseReplyView.allow(
          result: CommandResultView(
            stateSeq: BigInt.zero,
            changed: false,
            events: [],
          ),
        )
      : const CloseReplyView.cancel();
}

SettingsProjectionView _projection({bool canToggleQuickUnlock = false}) =>
    SettingsProjectionView(
      unlockLanding: UnlockLandingView.all,
      colorStyle: ColorStyleView.ocean,
      appearanceMode: AppearanceModeView.system,
      surfaceMaterial: SurfaceMaterialView.liquid,
      iconPack: IconPackView.mingcute,
      idleTimeout: IdleTimeoutView.fiveMinutes,
      lockOnScreenSleep: true,
      clipboardTimeout: ClipboardTimeoutView.thirtySeconds,
      diagnosticLoggingEnabled: false,
      dropboxEnabled: false,
      hasBuiltinDropboxAppKey: false,
      customDropboxAppKey: null,
      canChangeDropboxAppKey: true,
      dropboxAppKeyBlockReason: null,
      canResetDropboxAppKey: false,
      quickUnlockConfigured: false,
      canToggleQuickUnlock: canToggleQuickUnlock,
    );

Widget _themed(Widget child, {double textScale = 1.0}) {
  return MaterialApp(
    theme: keevaTheme(brightness: Brightness.light),
    builder: (context, inner) => MediaQuery(
      data: MediaQuery.of(context)
          .copyWith(textScaler: TextScaler.linear(textScale)),
      child: KFocusVisibility(child: inner!),
    ),
    home: Scaffold(body: child),
  );
}

class _LibraryBodyHost extends StatefulWidget {
  const _LibraryBodyHost({
    super.key,
    required this.initialSection,
    required this.initialSession,
    required this.credentialsKey,
    this.onPickKeyFile,
    this.onReleaseKeyFile,
  });

  final LibrarySettingsSection initialSection;
  final String initialSession;
  final GlobalKey<LibraryCredentialsFormState> credentialsKey;
  final Future<LibraryKeyFile?> Function(String session)? onPickKeyFile;
  final Future<void> Function(String session, BigInt reference)?
  onReleaseKeyFile;

  @override
  State<_LibraryBodyHost> createState() => _LibraryBodyHostState();
}

enum _TestLibraryField { name, count, size }

class _LibraryBodyHostState extends State<_LibraryBodyHost> {
  late LibrarySettingsSection _section = widget.initialSection;
  late String _session = widget.initialSession;
  final _inputs = {
    for (final f in _TestLibraryField.values) f: TextEditingController(),
  };
  final _focusNodes = {
    for (final f in _TestLibraryField.values) f: FocusNode(),
  };
  final _historySwitch = FocusScopeNode();

  @override
  void dispose() {
    for (final c in _inputs.values) {
      c.dispose();
    }
    for (final f in _focusNodes.values) {
      f.dispose();
    }
    _historySwitch.dispose();
    super.dispose();
  }

  void setStateForTest({LibrarySettingsSection? section, String? session}) {
    setState(() {
      if (section != null) _section = section;
      if (session != null) _session = session;
    });
  }

  @override
  Widget build(BuildContext context) {
    final activeSession = _session;
    return LibrarySettingsBody(
      compact: false,
      contentPadding: const EdgeInsetsDirectional.all(KSpace.md),
      session: activeSession,
      section: _section,
      verifyingCredentials: false,
      credentialsEnabled: true,
      keyFileName: null,
      credentialsKey: widget.credentialsKey,
      buildGeneral: (_) => LibraryGeneralSection(
        compact: false,
        fileName: 'synthetic.kdbx',
        nameController: _inputs[_TestLibraryField.name]!,
        nameFocusNode: _focusNodes[_TestLibraryField.name]!,
        editable: true,
        recycleEnabled: true,
        onNameSubmitted: () {},
        onNameChanged: () {},
        onRecycleChanged: (_) {},
      ),
      buildHistory: (_) => LibraryHistorySection(
        historyEnabled: true,
        editable: true,
        historySwitchFocus: _historySwitch,
        countController: _inputs[_TestLibraryField.count]!,
        sizeController: _inputs[_TestLibraryField.size]!,
        countFocusNode: _focusNodes[_TestLibraryField.count]!,
        sizeFocusNode: _focusNodes[_TestLibraryField.size]!,
        onHistoryEnabledChanged: (_) {},
        onCountSubmitted: () {},
        onSizeSubmitted: () {},
        onInputChanged: () {},
      ),
      credentials: LibraryCredentialsCallbacks(
        onStateChanged: ({required bool busy, required String? issue}) {},
        onSaved: () {},
        onPickKeyFile: () =>
            widget.onPickKeyFile?.call(activeSession) ?? Future.value(),
        onGenerateKeyFile: () async => null,
        onReleaseKeyFile: (reference) =>
            widget.onReleaseKeyFile?.call(activeSession, reference) ??
            Future.value(),
        onValidate: null,
        onSubmit: ({
          required String currentPassword,
          required String newPassword,
          required String confirmation,
          required LibraryKeyFilePolicy keyFilePolicy,
          required BigInt? pickedReference,
        }) async => (issue: null, verify: false),
        onVerify: () async => (issue: null, verify: false),
      ),
    );
  }
}

void main() {
  group('Wave E3 Red -> Green', () {
    testWidgets(
      'SettingsNavigationPane uses single KSpace.lg spacing in compact mode (unlocked & locked)',
      (t) async {
        debugDefaultTargetPlatformOverride = TargetPlatform.android;
        addTearDown(() => debugDefaultTargetPlatformOverride = null);
        t.view
          ..devicePixelRatio = 1
          ..physicalSize = const Size(390, 844);
        addTearDown(t.view.reset);

        final navFocus = {
          for (final category in SettingsCategory.values) category: FocusNode(),
        };
        addTearDown(() {
          for (final node in navFocus.values) {
            node.dispose();
          }
        });

        Widget buildNav({required bool unlocked}) {
          return _themed(
            SettingsNavigationPane(
              compact: true,
              selected: SettingsCategory.appearance,
              busy: false,
              canLeaveRoute: true,
              projection: _projection(),
              diagnostics: const DiagnosticStatusView(
                enabled: false,
                hasLogs: false,
                clearing: false,
                exportInProgress: false,
                canExport: false,
                canClear: false,
              ),
              accessTarget: unlocked
                  ? const VaultSummary(
                      id: 'v-1',
                      sourceKind: VaultSourceKindView.local,
                      displayName: '个人密码库',
                      fileName: 'personal.kdbx',
                      directory: '/synthetic',
                      readOnly: false,
                      canRevealInFileManager: false,
                    )
                  : null,
              library: unlocked
                  ? const LibrarySettingsView(
                      name: '个人密码库',
                      historyEnabled: true,
                      recycleEnabled: true,
                    )
                  : null,
              writable: true,
              navFocus: navFocus,
              onSelectCategory: (_) {},
              onLeaveRoute: () {},
            ),
          );
        }

        // Unlocked: single KSpace.lg between 应用 and 当前密码库.
        await t.pumpWidget(buildNav(unlocked: true));
        await t.pumpAndSettle();
        final unlockedAppCard = t.getRect(
          find
              .ancestor(
                of: find.byKey(const Key('settings-category-appearance')),
                matching: find.byType(SettingsRows),
              )
              .first,
        );
        final libraryHeading = t.getTopLeft(find.text('当前密码库 · 个人密码库'));
        expect(
          libraryHeading.dy - unlockedAppCard.bottom,
          closeTo(KSpace.lg, 0.01),
        );
        expect(
          find.byKey(const Key('settings-category-security')),
          findsOneWidget,
        );

        // Locked: only 应用 group renders (with 安全与剪贴板 inside), no 当前密码库 group.
        await t.pumpWidget(buildNav(unlocked: false));
        await t.pumpAndSettle();
        expect(find.text('应用'), findsOneWidget);
        expect(
          find.byKey(const Key('settings-category-security')),
          findsOneWidget,
        );
        expect(find.text('当前密码库 · 个人密码库'), findsNothing);
      },
    );

    test('SettingsRouteLeaveGuard enforces PopScope.canPop and reentrancy without blocking canRequestClose', () async {
      // PopScope.canPop must be false whenever routeCanPop is true (even when _librarySection == null).
      expect(
        SettingsRouteLeaveGuard.canPopRoute(
          detailOnly: false,
          busy: false,
          routeCanPop: true,
        ),
        isFalse,
      );
      expect(
        SettingsRouteLeaveGuard.canPopRoute(
          detailOnly: true,
          busy: false,
          routeCanPop: false,
        ),
        isFalse,
      );
      expect(
        SettingsRouteLeaveGuard.canPopRoute(
          detailOnly: false,
          busy: true,
          routeCanPop: false,
        ),
        isFalse,
      );
      expect(
        SettingsRouteLeaveGuard.canPopRoute(
          detailOnly: false,
          busy: false,
          routeCanPop: false,
        ),
        isTrue,
      );

      final guard = SettingsRouteLeaveGuard();
      final pending = Completer<bool>();
      var closeCalls = 0;
      bool canRequestClose() => true;

      final first = guard.leave(
        routeCanPop: true,
        canRequestClose: canRequestClose,
        requestClose: () {
          closeCalls++;
          expect(canRequestClose(), isTrue);
          return pending.future;
        },
      );
      expect(guard.isLeaving, isTrue);
      // Reentrant call while confirmation/close is active must be ignored.
      final second = await guard.leave(
        routeCanPop: true,
        canRequestClose: canRequestClose,
        requestClose: () async {
          closeCalls++;
          return true;
        },
      );
      expect(second, isFalse);
      expect(closeCalls, 1);
      // Confirming discard still observes canRequestClose() == true.
      expect(canRequestClose(), isTrue);

      pending.complete(true);
      expect(await first, isTrue);
      expect(guard.isLeaving, isFalse);
    });

    testWidgets(
      'LibrarySettingsBody lazy-mounts LibraryCredentialsForm only when credentials is visited and preserves draft in session',
      (t) async {
        final credKey = GlobalKey<LibraryCredentialsFormState>();
        final hostKey = GlobalKey<_LibraryBodyHostState>();
        await t.pumpWidget(
          _themed(
            _LibraryBodyHost(
              key: hostKey,
              initialSection: LibrarySettingsSection.general,
              initialSession: 'session-1',
              credentialsKey: credKey,
            ),
          ),
        );
        await t.pumpAndSettle();

        expect(
          find.byType(LibraryCredentialsForm, skipOffstage: false),
          findsNothing,
        );

        // Switching to transfer still does not mount credentials.
        hostKey.currentState!.setStateForTest(
          section: LibrarySettingsSection.transfer,
        );
        await t.pumpAndSettle();
        expect(
          find.byType(LibraryCredentialsForm, skipOffstage: false),
          findsNothing,
        );

        // Selecting credentials mounts the form.
        hostKey.currentState!.setStateForTest(
          section: LibrarySettingsSection.credentials,
        );
        await t.pumpAndSettle();
        expect(find.byType(LibraryCredentialsForm), findsOneWidget);

        await t.enterText(
          find.descendant(
            of: find.byKey(const Key('library-current-password')),
            matching: find.byType(EditableText),
          ),
          'synthetic-draft',
        );
        await t.pumpAndSettle();
        expect(credKey.currentState!.hasUnsubmittedInput, isTrue);

        // Switching back to general keeps draft offstage in the same session.
        hostKey.currentState!.setStateForTest(
          section: LibrarySettingsSection.general,
        );
        await t.pumpAndSettle();
        expect(find.byType(LibraryCredentialsForm), findsNothing);
        expect(
          find.byType(LibraryCredentialsForm, skipOffstage: false),
          findsOneWidget,
        );
        expect(credKey.currentState!.hasUnsubmittedInput, isTrue);

        // Changing session resets lazy mount state.
        hostKey.currentState!.setStateForTest(
          section: LibrarySettingsSection.general,
          session: 'session-2',
        );
        await t.pumpAndSettle();
        expect(
          find.byType(LibraryCredentialsForm, skipOffstage: false),
          findsNothing,
        );
      },
    );

    testWidgets(
      'AppearanceSettingsSection removes IntrinsicHeight and aligns row card heights at textScale 2.0',
      (t) async {
        for (final compact in [true, false]) {
          t.view
            ..devicePixelRatio = 1
            ..physicalSize = compact
                ? const Size(390, 844)
                : const Size(640, 800);
          addTearDown(t.view.reset);

          await t.pumpWidget(
            _themed(
              SingleChildScrollView(
                child: AppearanceSettingsSection(
                  onUnlockLanding: (_) {},
                  projection: _projection(),
                  compact: compact,
                  busy: false,
                  onColorStyle: (_) {},
                  onAppearanceMode: (_) {},
                  onSurfaceMaterial: (_) {},
                  onIconPack: (_) {},
                ),
              ),
              textScale: 2.0,
            ),
          );
          await t.pumpAndSettle();

          expect(find.byType(IntrinsicHeight), findsNothing);
          final columns = compact ? 2 : 3;
          final palettes = [
            for (final style in ColorStyleView.values)
              t.getRect(find.byKey(Key('settings-palette-${style.name}'))),
          ];
          for (var i = 0; i < palettes.length; i++) {
            final rowFirst = palettes[i - i % columns];
            expect(palettes[i].top, closeTo(rowFirst.top, 0.01));
            expect(palettes[i].height, closeTo(rowFirst.height, 0.01));
            expect(palettes[i].width, closeTo(palettes.first.width, 0.01));
          }

          final solar = t.getRect(find.byKey(const Key('settings-pack-solar')));
          final phosphor = t.getRect(
            find.byKey(const Key('settings-pack-phosphor')),
          );
          final mingcute = t.getRect(
            find.byKey(const Key('settings-pack-mingcute')),
          );
          final hugeicons = t.getRect(
            find.byKey(const Key('settings-pack-hugeicons')),
          );
          expect(solar.top, closeTo(phosphor.top, 0.01));
          expect(solar.height, closeTo(phosphor.height, 0.01));
          expect(mingcute.top, closeTo(hugeicons.top, 0.01));
          expect(mingcute.height, closeTo(hugeicons.height, 0.01));
          expect(t.takeException(), isNull);
        }
      },
    );
  });

  group('Wave E3 Structural Migrations (补测试，未先失败)', () {
    testWidgets(
      'SettingsDetailHeader renders only top-left back on compact detail and respects busy',
      (t) async {
        final titleFocus = FocusNode();
        final backFocus = FocusNode();
        addTearDown(() {
          titleFocus.dispose();
          backFocus.dispose();
        });

        await t.pumpWidget(
          _themed(
            SettingsDetailHeader(
              compact: true,
              showBack: true,
              canLeaveRoute: true,
              busy: false,
              title: '外观',
              titleKey: const Key('settings-detail-appearance'),
              titleFocusNode: titleFocus,
              backFocusNode: backFocus,
              onBack: () {},
              onLeaveRoute: () {},
            ),
          ),
        );
        expect(find.byKey(const Key('settings-back')), findsOneWidget);
        expect(find.byKey(const Key('settings-return')), findsNothing);
        expect(
          t.widget<KIconAction>(find.byKey(const Key('settings-back'))).glyph,
          Glyph.back,
        );

        await t.pumpWidget(
          _themed(
            SettingsDetailHeader(
              compact: true,
              showBack: true,
              canLeaveRoute: true,
              busy: true,
              title: '外观',
              titleKey: const Key('settings-detail-appearance'),
              titleFocusNode: titleFocus,
              backFocusNode: backFocus,
              onBack: () {},
              onLeaveRoute: () {},
            ),
          ),
        );
        expect(
          t
              .widget<KIconAction>(find.byKey(const Key('settings-back')))
              .onPressed,
          isNull,
        );
      },
    );

    testWidgets(
      'LibraryCredentialsForm displays fallbackFileName for blank/nullable keyfiles without breaking pickedReference',
      (t) async {
        final credKey = GlobalKey<LibraryCredentialsFormState>();
        BigInt? submittedReference;

        await t.pumpWidget(
          _themed(
            SingleChildScrollView(
              child: LibraryCredentialsForm(
                key: credKey,
                compact: false,
                enabled: true,
                verifying: false,
                existingKeyFileName: '   ',
                onStateChanged: ({
                  required bool busy,
                  required String? issue,
                }) {},
                onPickKeyFile: () async =>
                    (reference: BigInt.from(42), name: '   '),
                onGenerateKeyFile: () async => null,
                onReleaseKeyFile: (_) async {},
                onSubmit:
                    ({
                      required String currentPassword,
                      required String newPassword,
                      required String confirmation,
                      required LibraryKeyFilePolicy keyFilePolicy,
                      required BigInt? pickedReference,
                    }) async {
                      submittedReference = pickedReference;
                      return (issue: null, verify: false);
                    },
                onVerify: () async => (issue: null, verify: false),
                onSaved: () {},
              ),
            ),
          ),
        );
        await t.pumpAndSettle();

        // Existing non-null blank name displays fallback without disabling remove policy.
        expect(find.byType(KFileNameText), findsOneWidget);
        expect(
          t.widget<KFileNameText>(find.byType(KFileNameText)).name,
          '未命名文件',
        );
        await t.tap(
          find.descendant(
            of: find.byKey(const Key('library-credentials-key-policy')),
            matching: find.byType(KSelectionTrigger),
          ),
        );
        await t.pumpAndSettle();
        expect(find.text('移除'), findsOneWidget);
        await t.tap(find.text('更换'));
        await t.pumpAndSettle();

        final button = t.widget<KFileButton>(
          find.byKey(const Key('library-credentials-key-file')),
        );
        expect(button.label, '未命名文件');
        expect(button.actionLabel, '更换 · 未命名文件');

        await t.tap(find.byKey(const Key('library-credentials-save')));
        await t.pumpAndSettle();
        await t.tap(
          find.descendant(
            of: find.byType(KConfirmation),
            matching: find.text('确认更新'),
          ),
        );
        await t.pumpAndSettle();
        expect(submittedReference, BigInt.from(42));
      },
    );

    testWidgets(
      'LibraryGeneralSection displays fallbackFileName when fileName is null or blank',
      (t) async {
        final nameController = TextEditingController();
        final nameFocus = FocusNode();
        addTearDown(() {
          nameController.dispose();
          nameFocus.dispose();
        });

        await t.pumpWidget(
          _themed(
            LibraryGeneralSection(
              compact: false,
              fileName: null,
              nameController: nameController,
              nameFocusNode: nameFocus,
              editable: true,
              recycleEnabled: true,
              onNameSubmitted: () {},
              onNameChanged: () {},
              onRecycleChanged: (_) {},
            ),
          ),
        );
        expect(find.text('未命名文件'), findsOneWidget);

        await t.pumpWidget(
          _themed(
            LibraryGeneralSection(
              compact: false,
              fileName: '   ',
              nameController: nameController,
              nameFocusNode: nameFocus,
              editable: true,
              recycleEnabled: true,
              onNameSubmitted: () {},
              onNameChanged: () {},
              onRecycleChanged: (_) {},
            ),
          ),
        );
        expect(find.text('未命名文件'), findsOneWidget);

        await t.pumpWidget(
          _themed(
            LibraryGeneralSection(
              compact: false,
              fileName: 'synthetic.kdbx',
              nameController: nameController,
              nameFocusNode: nameFocus,
              editable: true,
              recycleEnabled: true,
              onNameSubmitted: () {},
              onNameChanged: () {},
              onRecycleChanged: (_) {},
            ),
          ),
        );
        expect(find.text('synthetic.kdbx'), findsOneWidget);
      },
    );
  });

  group(
    'Integrated Widget Verification: DiagnosticsSettings & AppSettingsPage',
    () {
      final pageApi = _SettingsPageApi();
      setUpAll(() => RustLib.initMock(api: pageApi));

      void mockPlatform(WidgetTester t) {
        final messenger = t.binding.defaultBinaryMessenger;
        messenger.setMockMethodCallHandler(
          const MethodChannel('keeva/ui'),
          (_) async => null,
        );
        messenger.setMockStreamHandler(
          const EventChannel('keeva/ui/events'),
          MockStreamHandler.inline(onListen: (_, _) {}),
        );
        addTearDown(() {
          messenger.setMockMethodCallHandler(
            const MethodChannel('keeva/ui'),
            null,
          );
          messenger.setMockStreamHandler(
            const EventChannel('keeva/ui/events'),
            null,
          );
        });
      }

      testWidgets(
        'DiagnosticsSettings handles nullable hasLogs and Core canExport/canClear/in-progress flags',
        (t) async {
          mockPlatform(t);
          pageApi.status = const DiagnosticStatusView(
            enabled: true,
            hasLogs: null,
            clearing: false,
            exportInProgress: true,
            canExport: false,
            canClear: true,
          );
          final host = EffectHost(
            const PlatformChannel(),
            observeSystemEvents: false,
          );
          addTearDown(host.dispose);

          await t.pumpWidget(
            _themed(DiagnosticsSettings(host: host, onBusyChanged: (_) {})),
          );
          await t.pump();

          expect(find.text('无法读取日志状态'), findsOneWidget);
          final exportBtn = t.widget<KButton>(
            find.byKey(const Key('diagnostics-export')),
          );
          final clearBtn = t.widget<KButton>(
            find.byKey(const Key('diagnostics-clear')),
          );
          expect(exportBtn.onPressed, isNull);
          expect(exportBtn.busy, isTrue);
          expect(clearBtn.onPressed, isNotNull);
        },
      );

      testWidgets(
        'AppSettingsPage enforces PopScope.canPop when _librarySection == null, phone detail back-only, and _leaveRoute reentrancy',
        (t) async {
          mockPlatform(t);
          pageApi.closeRequests.clear();
          pageApi.status = const DiagnosticStatusView(
            enabled: false,
            hasLogs: false,
            clearing: false,
            exportInProgress: false,
            canExport: false,
            canClear: false,
          );
          debugDefaultTargetPlatformOverride = TargetPlatform.android;
          addTearDown(() => debugDefaultTargetPlatformOverride = null);
          t.view
            ..devicePixelRatio = 1
            ..physicalSize = const Size(390, 844);
          addTearDown(t.view.reset);

          final host = EffectHost(
            const PlatformChannel(),
            observeSystemEvents: false,
          );
          addTearDown(host.dispose);
          final navKey = GlobalKey<NavigatorState>();

          await t.pumpWidget(
            MaterialApp(
              navigatorKey: navKey,
              theme: keevaTheme(brightness: Brightness.light),
              home: const Scaffold(body: Text('home')),
            ),
          );
          unawaited(
            navKey.currentState!.push(
              MaterialPageRoute<void>(
                builder: (_) => AppSettingsPage(host: host),
              ),
            ),
          );
          await t.pumpAndSettle();

          // Phone detail: top-left back only, no trailing close button.
          await t.tap(find.byKey(const Key('settings-category-appearance')));
          await t.pumpAndSettle();
          expect(find.byKey(const Key('settings-back')), findsOneWidget);
          expect(find.byKey(const Key('settings-return')), findsNothing);

          // Return to categories while _librarySection is still null, then system back must invoke Rust requestClose (not bypass PopScope).
          await t.tap(find.byKey(const Key('settings-back')));
          await t.pumpAndSettle();
          await t.binding.handlePopRoute();
          await t.pumpAndSettle();

          expect(pageApi.closeRequests, hasLength(1));
          expect(find.byKey(const Key('close-confirmation')), findsOneWidget);

          // Dismiss confirmation via system back, then double-tap settings-return to verify _leaveRoute reentrancy guard.
          await t.binding.handlePopRoute();
          await t.pumpAndSettle();
          expect(find.byKey(const Key('close-confirmation')), findsNothing);

          await t.tap(find.byKey(const Key('settings-return')));
          await t.pump();
          await t.tap(
            find.byKey(const Key('settings-return')),
            warnIfMissed: false,
          );
          await t.pumpAndSettle();
          expect(pageApi.closeRequests, hasLength(2));
          expect(find.byKey(const Key('close-confirmation')), findsOneWidget);

          await t.tap(find.text('放弃并关闭'));
          await t.pumpAndSettle();
          expect(find.byType(AppSettingsPage), findsNothing);
        },
      );

      testWidgets(
        'QA-4/5a: settings-return suppresses blur auto-commit before close confirmation and restores ordinary blur commit after cancel',
        (t) async {
          mockPlatform(t);
          pageApi.resetUnlocked();
          pageApi.unlocked = true;
          pageApi.closeRequests.clear();
          addTearDown(pageApi.resetUnlocked);
          t.view
            ..devicePixelRatio = 1
            ..physicalSize = const Size(1100, 800);
          addTearDown(t.view.reset);

          final host = EffectHost(
            const PlatformChannel(),
            observeSystemEvents: false,
          );
          addTearDown(host.dispose);
          final navKey = GlobalKey<NavigatorState>();

          await t.pumpWidget(
            MaterialApp(
              navigatorKey: navKey,
              theme: keevaTheme(brightness: Brightness.light),
              home: const Scaffold(body: Text('home')),
            ),
          );
          unawaited(
            navKey.currentState!.push(
              MaterialPageRoute<void>(
                builder: (_) => AppSettingsPage(host: host),
              ),
            ),
          );
          await t.pumpAndSettle();

          await t.tap(find.byKey(const Key('settings-category-general')));
          await t.pumpAndSettle();
          await t.enterText(
            find.byKey(const Key('library-settings-name')),
            '待确认修改的库名',
          );
          await t.pump();
          expect(pageApi.previewCalls, 0);

          // Tapping settings-return steals focus from library-settings-name:
          // must NOT auto-commit before confirmation and must preserve unsubmitted=true.
          await t.tap(find.byKey(const Key('settings-return')));
          await t.pumpAndSettle();

          expect(pageApi.previewCalls, 0);
          expect(pageApi.saveCalls, 0);
          expect(find.byKey(const Key('close-confirmation')), findsOneWidget);
          expect(pageApi.closeRequests.last.$3, isTrue);

          // Dismiss confirmation (stay in settings) -> restores ordinary blur commit.
          await t.binding.handlePopRoute();
          await t.pumpAndSettle();
          expect(find.byKey(const Key('close-confirmation')), findsNothing);

          await t.tap(find.byKey(const Key('library-settings-name')));
          await t.pump();
          FocusManager.instance.primaryFocus?.nextFocus();
          await t.pumpAndSettle();
          expect(pageApi.previewCalls, 1);
          expect(pageApi.saveCalls, 1);
        },
      );

      testWidgets(
        'QA-4/5b: finishFieldEditing blocks category and phone back navigation when _issue != null or invalid dirty input lacks focus',
        (t) async {
          mockPlatform(t);
          pageApi.resetUnlocked();
          pageApi.unlocked = true;
          addTearDown(pageApi.resetUnlocked);
          t.view
            ..devicePixelRatio = 1
            ..physicalSize = const Size(1100, 800);
          addTearDown(t.view.reset);

          final host = EffectHost(
            const PlatformChannel(),
            observeSystemEvents: false,
          );
          addTearDown(host.dispose);
          final navKey = GlobalKey<NavigatorState>();

          await t.pumpWidget(
            MaterialApp(
              navigatorKey: navKey,
              theme: keevaTheme(brightness: Brightness.light),
              home: const Scaffold(body: Text('home')),
            ),
          );
          unawaited(
            navKey.currentState!.push(
              MaterialPageRoute<void>(
                builder: (_) => AppSettingsPage(host: host),
              ),
            ),
          );
          await t.pumpAndSettle();

          // Desktop: enter invalid count '0', blur so tap-down steals focus and _issue is set,
          // then tap appearance category -> must stay on general with error visible.
          await t.tap(find.byKey(const Key('settings-category-general')));
          await t.pumpAndSettle();
          await t.ensureVisible(
            find.byKey(const Key('library-settings-history-count')),
          );
          await t.enterText(
            find.byKey(const Key('library-settings-history-count')),
            '0',
          );
          await t.pump();
          FocusManager.instance.primaryFocus?.nextFocus();
          await t.pumpAndSettle();
          expect(
            find.text('请输入有效的历史版本上限（保留个数为正整数，大小上限为正数，留空表示不限）'),
            findsOneWidget,
          );

          await t.tap(find.byKey(const Key('settings-category-appearance')));
          await t.pumpAndSettle();
          expect(
            find.byKey(const Key('settings-detail-general')),
            findsOneWidget,
          );
          expect(
            find.text('请输入有效的历史版本上限（保留个数为正整数，大小上限为正数，留空表示不限）'),
            findsOneWidget,
          );

          // Compact phone: enter invalid count '0' in general detail, blur, tap settings-back -> blocked.
          debugDefaultTargetPlatformOverride = TargetPlatform.android;
          addTearDown(() => debugDefaultTargetPlatformOverride = null);
          t.view.physicalSize = const Size(390, 844);
          await t.pumpWidget(
            MaterialApp(
              navigatorKey: navKey,
              theme: keevaTheme(brightness: Brightness.light),
              home: const Scaffold(body: Text('home')),
            ),
          );
          unawaited(
            navKey.currentState!.push(
              MaterialPageRoute<void>(
                builder: (_) => AppSettingsPage(host: host),
              ),
            ),
          );
          await t.pumpAndSettle();
          await t.tap(find.byKey(const Key('settings-category-general')));
          await t.pumpAndSettle();
          await t.ensureVisible(
            find.byKey(const Key('library-settings-history-count')),
          );
          await t.enterText(
            find.byKey(const Key('library-settings-history-count')),
            '0',
          );
          await t.pump();
          FocusManager.instance.primaryFocus?.nextFocus();
          await t.pumpAndSettle();
          await t.tap(find.byKey(const Key('settings-back')));
          await t.pumpAndSettle();
          expect(find.byKey(const Key('settings-back')), findsOneWidget);
          expect(
            find.text('请输入有效的历史版本上限（保留个数为正整数，大小上限为正数，留空表示不限）'),
            findsOneWidget,
          );
        },
      );

      testWidgets(
        'QA-6: changing session while credentials stays selected resets passwords, picked keyfile, and policy in LibrarySettingsDetail and LibrarySettingsBody',
        (t) async {
          mockPlatform(t);
          pageApi.resetUnlocked();
          pageApi.unlocked = true;
          addTearDown(pageApi.resetUnlocked);

          final host = EffectHost(
            const PlatformChannel(),
            observeSystemEvents: false,
          );
          addTearDown(host.dispose);
          final detailKey = GlobalKey<LibrarySettingsDetailState>();
          var currentSession = 'session-1';
          late StateSetter rebuildDetail;

          await t.pumpWidget(
            StatefulBuilder(
              builder: (context, setState) {
                rebuildDetail = setState;
                return _themed(
                  LibrarySettingsDetail(
                    key: detailKey,
                    compact: false,
                    contentPadding: const EdgeInsetsDirectional.all(KSpace.md),
                    session: currentSession,
                    settings: pageApi.library,
                    section: LibrarySettingsSection.credentials,
                    writable: true,
                    host: host,
                    keyFileName: null,
                    fileName: 'personal.kdbx',
                    onRefresh: () {},
                  ),
                );
              },
            ),
          );
          await t.pumpAndSettle();

          await t.enterText(
            find.byKey(const Key('library-current-password')),
            'cur-pw',
          );
          await t.enterText(
            find.byKey(const Key('library-new-password')),
            'new-pw',
          );
          await t.enterText(
            find.byKey(const Key('library-confirm-password')),
            'new-pw',
          );
          await t.tap(
            find.descendant(
              of: find.byKey(const Key('library-credentials-key-policy')),
              matching: find.byType(KSelectionTrigger),
            ),
          );
          await t.pumpAndSettle();
          await t.tap(find.text('选择已有文件'));
          await t.pumpAndSettle();
          expect(detailKey.currentState!.hasUnsubmittedInput, isTrue);

          // Switch session while LibrarySettingsSection.credentials stays selected.
          rebuildDetail(() => currentSession = 'session-2');
          await t.pumpAndSettle();

          String fieldText(Key key) => t
              .widget<EditableText>(
                find.descendant(
                  of: find.byKey(key),
                  matching: find.byType(EditableText),
                ),
              )
              .controller
              .text;

          expect(fieldText(const Key('library-current-password')), isEmpty);
          expect(fieldText(const Key('library-new-password')), isEmpty);
          expect(fieldText(const Key('library-confirm-password')), isEmpty);
          expect(find.text('保持不变'), findsOneWidget);
          expect(detailKey.currentState!.hasUnsubmittedInput, isFalse);

          // Also verify LibrarySettingsBody with shared credentialsKey resets on session change and releases _picked.
          final bodyHostKey = GlobalKey<_LibraryBodyHostState>();
          final credKey = GlobalKey<LibraryCredentialsFormState>();
          final released = <(String, BigInt)>[];
          await t.pumpWidget(
            _themed(
              _LibraryBodyHost(
                key: bodyHostKey,
                initialSection: LibrarySettingsSection.credentials,
                initialSession: 'body-s1',
                credentialsKey: credKey,
                onPickKeyFile: (_) async =>
                    (name: 'picked.keyx', reference: BigInt.from(99)),
                onReleaseKeyFile: (s, r) async => released.add((s, r)),
              ),
            ),
          );
          await t.pumpAndSettle();
          await t.enterText(
            find.byKey(const Key('library-current-password')),
            'body-pw',
          );
          await t.tap(
            find.descendant(
              of: find.byKey(const Key('library-credentials-key-policy')),
              matching: find.byType(KSelectionTrigger),
            ),
          );
          await t.pumpAndSettle();
          await t.tap(find.text('选择已有文件'));
          await t.pumpAndSettle();
          expect(credKey.currentState!.hasUnsubmittedInput, isTrue);
          expect(find.text('picked.keyx'), findsOneWidget);

          bodyHostKey.currentState!.setStateForTest(session: 'body-s2');
          await t.pumpAndSettle();

          expect(released, [('body-s1', BigInt.from(99))]);
          expect(fieldText(const Key('library-current-password')), isEmpty);
          expect(find.text('picked.keyx'), findsNothing);
          expect(find.text('保持不变'), findsOneWidget);
          expect(credKey.currentState!.hasUnsubmittedInput, isFalse);
        },
      );

      testWidgets(
        'QA-7a: EqualChoiceRow honors positive minWidth and bounded tight child width under horizontal unbounded KChoice children',
        (t) async {
          await t.pumpWidget(
            _themed(
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minWidth: 520),
                  child: EqualChoiceRow(
                    key: const Key('unbounded-choice-row'),
                    columns: 2,
                    spacing: KSpace.sm,
                    textDirection: TextDirection.ltr,
                    children: [
                      KChoice(
                        key: const Key('choice-a'),
                        label: '选项 A',
                        selected: true,
                        onPressed: () {},
                      ),
                      KChoice(
                        key: const Key('choice-b'),
                        label: '选项 B',
                        selected: false,
                        onPressed: () {},
                      ),
                    ],
                  ),
                ),
              ),
            ),
          );
          await t.pumpAndSettle();

          final rowSize = t.getSize(
            find.byKey(const Key('unbounded-choice-row')),
          );
          final aSize = t.getSize(find.byKey(const Key('choice-a')));
          final bSize = t.getSize(find.byKey(const Key('choice-b')));
          expect(rowSize.width, greaterThanOrEqualTo(520));
          expect(aSize.width, closeTo(bSize.width, 0.01));
          expect(aSize.width * 2 + KSpace.sm, closeTo(rowSize.width, 0.01));
        },
      );

      testWidgets(
        'QA-7b: EqualChoiceRow with PaletteChoicePreview(compact: true) lays out under horizontal unbounded scroll',
        (t) async {
          final ocean = keevaColors(
            brightness: Brightness.light,
            highContrast: false,
            style: KColorStyle.ocean,
          );
          final emerald = keevaColors(
            brightness: Brightness.light,
            highContrast: false,
            style: KColorStyle.emerald,
          );
          await t.pumpWidget(
            _themed(
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: EqualChoiceRow(
                  columns: 2,
                  spacing: KSpace.sm,
                  textDirection: TextDirection.ltr,
                  children: [
                    KChoice(
                      label: '蔚蓝星海',
                      selected: true,
                      onPressed: () {},
                      preview: PaletteChoicePreview(
                        compact: true,
                        colors: ocean,
                      ),
                    ),
                    KChoice(
                      label: '翡翠森境',
                      selected: false,
                      onPressed: () {},
                      preview: PaletteChoicePreview(
                        compact: true,
                        colors: emerald,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
          await t.pumpAndSettle();
          expect(find.byType(EqualChoiceRow), findsOneWidget);
        },
      );

      testWidgets(
        'QA-7c: EqualChoiceRow with PaletteChoicePreview(compact: false) under horizontal unbounded scroll',
        (t) async {
          final ocean = keevaColors(
            brightness: Brightness.light,
            highContrast: false,
            style: KColorStyle.ocean,
          );
          final emerald = keevaColors(
            brightness: Brightness.light,
            highContrast: false,
            style: KColorStyle.emerald,
          );
          await t.pumpWidget(
            _themed(
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: EqualChoiceRow(
                  columns: 2,
                  spacing: KSpace.sm,
                  textDirection: TextDirection.ltr,
                  children: [
                    KChoice(
                      label: '蔚蓝星海',
                      selected: true,
                      onPressed: () {},
                      preview: PaletteChoicePreview(
                        compact: false,
                        colors: ocean,
                      ),
                    ),
                    KChoice(
                      label: '翡翠森境',
                      selected: false,
                      onPressed: () {},
                      preview: PaletteChoicePreview(
                        compact: false,
                        colors: emerald,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
          await t.pumpAndSettle();
          final choices = find.byType(KChoice);
          expect(choices, findsNWidgets(2));
          final firstSize = t.getSize(choices.at(0));
          final secondSize = t.getSize(choices.at(1));
          expect(firstSize.width, greaterThan(0));
          expect(firstSize.width, closeTo(secondSize.width, 0.01));

          final rowBox = t.renderObject<RenderBox>(find.byType(EqualChoiceRow));
          expect(rowBox.getMinIntrinsicWidth(double.infinity).isFinite, isTrue);
          expect(rowBox.getMaxIntrinsicWidth(double.infinity).isFinite, isTrue);
          expect(
            rowBox.getMinIntrinsicHeight(double.infinity).isFinite,
            isTrue,
          );
          expect(
            rowBox.getMaxIntrinsicHeight(double.infinity).isFinite,
            isTrue,
          );

          // Bounded width splits leading and trailing by exact fraction pixels.
          await t.pumpWidget(
            _themed(
              Center(
                child: SizedBox(
                  width: 200,
                  child: PaletteChoicePreview(compact: false, colors: ocean),
                ),
              ),
            ),
          );
          await t.pumpAndSettle();
          final leadingRect = t.getRect(
            find.byWidgetPredicate(
              (w) => w is ColoredBox && w.color == ocean.container,
            ),
          );
          final trailingRect = t.getRect(
            find.byWidgetPredicate(
              (w) => w is ColoredBox && w.color == ocean.surface,
            ),
          );
          final expectedLeading = 200 * KLayout.settingsPaletteRailFraction;
          expect(leadingRect.width, closeTo(expectedLeading, 0.001));
          expect(trailingRect.width, closeTo(200 - expectedLeading, 0.001));
          expect(
            leadingRect.height,
            closeTo(KLayout.settingsPalettePreviewHeight, 0.001),
          );
          expect(
            trailingRect.height,
            closeTo(KLayout.settingsPalettePreviewHeight, 0.001),
          );
        },
      );

      testWidgets(
        'QA-standalone-close: bindSettingsWindow native requestClose(window) with dirty focused library field opens confirmation without preview/save and continueEditing preserves input & restores ordinary blur commit',
        (t) async {
          mockPlatform(t);
          pageApi.resetUnlocked();
          pageApi.unlocked = true;
          pageApi.closeRequests.clear();
          addTearDown(pageApi.resetUnlocked);
          t.view
            ..devicePixelRatio = 1
            ..physicalSize = const Size(1100, 800);
          addTearDown(t.view.reset);

          final messenger = t.binding.defaultBinaryMessenger;
          const platform = PlatformChannel();
          final host = EffectHost(platform, observeSystemEvents: false);
          addTearDown(host.dispose);

          await t.pumpWidget(bindSettingsWindow(host, platform));
          await t.pumpAndSettle();

          await t.tap(find.byKey(const Key('settings-category-general')));
          await t.pumpAndSettle();
          await t.tap(find.byKey(const Key('library-settings-name')));
          await t.enterText(
            find.byKey(const Key('library-settings-name')),
            '独立窗口未提交库名',
          );
          await t.pump();
          expect(pageApi.previewCalls, 0);
          expect(pageApi.saveCalls, 0);

          const codec = StandardMethodCodec();
          Future<Object?> sendCloseWindow() async {
            Object? reply;
            await messenger.handlePlatformMessage(
              'keeva/ui',
              codec.encodeMethodCall(
                const MethodCall('requestClose', {
                  'id': 'win-close-1',
                  'scope': 'window',
                }),
              ),
              (data) =>
                  reply = data == null ? null : codec.decodeEnvelope(data),
            );
            return reply;
          }

          final closeFuture = sendCloseWindow();
          await t.pumpAndSettle();

          expect(find.byKey(const Key('close-confirmation')), findsOneWidget);
          expect(pageApi.previewCalls, 0);
          expect(pageApi.saveCalls, 0);
          expect(pageApi.closeRequests.last.$2, CloseScopeView.secondaryWindow);
          expect(pageApi.closeRequests.last.$3, isTrue);

          await t.tap(find.text('继续编辑'));
          await t.pumpAndSettle();
          expect(await closeFuture, isFalse);
          expect(find.byKey(const Key('close-confirmation')), findsNothing);
          final nameText = t
              .widget<EditableText>(
                find.descendant(
                  of: find.byKey(const Key('library-settings-name')),
                  matching: find.byType(EditableText),
                ),
              )
              .controller
              .text;
          expect(nameText, '独立窗口未提交库名');
          expect(pageApi.previewCalls, 0);
          expect(pageApi.saveCalls, 0);

          // Nested suppression counter: two increments require two decrements, clamped at 0.
          final detailState = t.state<LibrarySettingsDetailState>(
            find.byType(LibrarySettingsDetail),
          );
          detailState.setBlurCommitSuppressed(false);
          detailState.setBlurCommitSuppressed(true);
          detailState.setBlurCommitSuppressed(true);
          detailState.setBlurCommitSuppressed(false);
          await t.tap(find.byKey(const Key('library-settings-name')));
          await t.pump();
          FocusManager.instance.primaryFocus?.nextFocus();
          await t.pumpAndSettle();
          expect(pageApi.previewCalls, 0);

          detailState.setBlurCommitSuppressed(false);
          await t.tap(find.byKey(const Key('library-settings-name')));
          await t.pump();
          FocusManager.instance.primaryFocus?.nextFocus();
          await t.pumpAndSettle();
          expect(pageApi.previewCalls, 1);
          expect(pageApi.saveCalls, 1);
        },
      );

      testWidgets(
        'AppSettingsCoordinator omits notice on QuickUnlockEnableFailed(cancelled) and maps busy/invalidated notices',
        (t) async {
          mockPlatform(t);
          pageApi
            ..resetUnlocked()
            ..unlocked = true
            ..canToggleQuickUnlock = true
            ..biometric = BiometricMethod.touchId;
          addTearDown(pageApi.resetUnlocked);

          final host = EffectHost(
            const PlatformChannel(),
            observeSystemEvents: false,
          );
          addTearDown(host.dispose);
          final notices = <String>[];
          final coordinator = AppSettingsCoordinator(
            host: host,
            onQuickUnlockNotice: notices.add,
          );
          addTearDown(coordinator.dispose);

          pageApi.onSetQuickUnlock = (_, _) async => CommandResultView(
            stateSeq: BigInt.zero,
            changed: false,
            events: [
              EventView.quickUnlockEnableFailed(
                error: QuickUnlockErrorView.cancelled,
              ),
            ],
          );
          await coordinator.toggleQuickUnlock(true);
          expect(notices, isEmpty);
          expect(coordinator.isUpdatingQuickUnlock, isFalse);

          pageApi.onSetQuickUnlock = (_, _) async => CommandResultView(
            stateSeq: BigInt.zero,
            changed: false,
            events: [
              EventView.quickUnlockEnableFailed(
                error: QuickUnlockErrorView.busy,
              ),
            ],
          );
          await coordinator.toggleQuickUnlock(true);
          expect(notices, ['正在更新快速解锁，请稍候']);
          expect(coordinator.isUpdatingQuickUnlock, isFalse);

          pageApi.onSetQuickUnlock = (_, _) async => CommandResultView(
            stateSeq: BigInt.zero,
            changed: false,
            events: [
              EventView.quickUnlockEnableFailed(
                error: QuickUnlockErrorView.invalidated,
              ),
            ],
          );
          await coordinator.toggleQuickUnlock(true);
          expect(notices, ['正在更新快速解锁，请稍候', '快速解锁已失效，请重新开启']);
          expect(coordinator.isUpdatingQuickUnlock, isFalse);
        },
      );

      testWidgets(
        'AppSettingsCoordinator toggleQuickUnlock notifies on thrown Object and resets loading in finally',
        (t) async {
          mockPlatform(t);
          pageApi
            ..resetUnlocked()
            ..unlocked = true
            ..canToggleQuickUnlock = true
            ..biometric = BiometricMethod.touchId;
          addTearDown(pageApi.resetUnlocked);

          final host = EffectHost(
            const PlatformChannel(),
            observeSystemEvents: false,
          );
          addTearDown(host.dispose);
          final notices = <String>[];
          var notifications = 0;
          final coordinator = AppSettingsCoordinator(
            host: host,
            onQuickUnlockNotice: notices.add,
          )..addListener(() => notifications++);
          addTearDown(coordinator.dispose);

          final pending = Completer<CommandResultView>();
          pageApi.onSetQuickUnlock = (_, _) => pending.future;
          final future = coordinator.toggleQuickUnlock(true);
          expect(coordinator.isUpdatingQuickUnlock, isTrue);

          pending.completeError(StateError('unexpected toggle failure'));
          await future;
          expect(notices, ['开启快速解锁失败，请稍后重试']);
          expect(coordinator.isUpdatingQuickUnlock, isFalse);
          expect(notifications, greaterThanOrEqualTo(2));
        },
      );

      testWidgets(
        'Android AutofillSettings shows error note when openSystemFillSettings returns false and clears on retry success',
        (t) async {
          mockPlatform(t);
          var openResult = false;
          t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
            const MethodChannel('keeva/system_fill'),
            (call) async {
              if (call.method == 'getSystemFillStatus') {
                return {
                  'autofillEnabled': false,
                  'autofillSupported': true,
                  'credentialProviderSupported': true,
                };
              }
              if (call.method == 'openSystemFillSettings') {
                return openResult;
              }
              return null;
            },
          );
          addTearDown(() {
            t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
              const MethodChannel('keeva/system_fill'),
              null,
            );
          });

          final host = EffectHost(
            const PlatformChannel(),
            observeSystemEvents: false,
          );
          addTearDown(host.dispose);

          await t.pumpWidget(
            _themed(AutofillSettings(host: host, onBusyChanged: (_) {})),
          );
          await t.pumpAndSettle();

          await t.tap(find.byKey(const Key('android-autofill-open-settings')));
          await t.pumpAndSettle();

          final toast = find.byType(KStatusToast);
          expect(toast, findsOneWidget);
          expect(
            find.descendant(of: toast, matching: find.text('无法打开，请在系统设置中开启')),
            findsOneWidget,
          );
          final button = t.widget<KButton>(
            find.byKey(const Key('android-autofill-open-settings')),
          );
          expect(button.busy, isFalse);
          expect(button.onPressed, isNotNull);

          // Dismiss the transient toast before retrying.
          await t.tap(find.byKey(const Key('k-toast-close')));
          await t.pumpAndSettle();
          expect(toast, findsNothing);

          openResult = true;
          await t.tap(find.byKey(const Key('android-autofill-open-settings')));
          await t.pumpAndSettle();
          expect(toast, findsNothing);
        },
        variant: TargetPlatformVariant.only(TargetPlatform.android),
      );
    },
  );
}
