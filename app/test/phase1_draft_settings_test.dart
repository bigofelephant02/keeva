import 'dart:async';

import 'package:flutter/foundation.dart'
    show TargetPlatform, debugDefaultTargetPlatformOverride;
import 'package:flutter/services.dart'
    show EventChannel, MethodCall, MethodChannel, SystemChannels;
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart'
    show PlatformInt64, PlatformInt64Util;
import 'package:flutter_test/flutter_test.dart';
import 'package:keeva/host/effect_host.dart';
import 'package:keeva/pages/app_settings.dart';
import 'package:keeva/pages/app_settings_coordinator.dart';
import 'package:keeva/pages/autofill_settings.dart';
import 'package:keeva/pages/diagnostics_settings.dart';
import 'package:keeva/pages/draft_editor_controller.dart';
import 'package:keeva/pages/remote_settings.dart';
import 'package:keeva/pages/shared/entry_visuals.dart';
import 'package:keeva/pages/shared/settings_feedback.dart';
import 'package:keeva/pages/shared/totp_preview_card.dart';
import 'package:keeva/pages/workspace_draft_editor.dart';
import 'package:keeva/pages/workspace_draft_fields.dart';
import 'package:keeva/pages/workspace_library_credential_bridge.dart';
import 'package:keeva/pages/workspace_library_credentials.dart';
import 'package:keeva/pages/workspace_library_settings.dart';
import 'package:keeva/pages/workspace_totp_setup.dart';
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
import 'package:keeva/src/rust/api/workspace_draft.dart';
import 'package:keeva/src/rust/api/workspace_save.dart';
import 'package:keeva/src/rust/frb_generated.dart';
import 'package:keeva/theme/theme.dart';
import 'package:keeva/ui/ui.dart';
import 'package:material_ui/material_ui.dart';

class _Phase1MockApi implements RustLibApi {
  static final emptyReply = CommandResultView(
    stateSeq: BigInt.zero,
    changed: false,
    events: [],
  );

  SettingsProjectionView settings = const SettingsProjectionView(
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
    canToggleQuickUnlock: false,
  );

  int settingsProjectionCalls = 0;
  int copyRedirectCalls = 0;
  CommandResultView? copyRedirectReply;
  Completer<CommandResultView>? setCustomDropboxCompleter;
  Object? setCustomDropboxError;
  final setCustomDropboxCalls = <String?>[];

  DiagnosticStatusView diagnostics = const DiagnosticStatusView(
    enabled: false,
    hasLogs: false,
    clearing: false,
    exportInProgress: false,
    canExport: false,
    canClear: false,
  );
  Completer<bool>? setDiagnosticCompleter;
  Object? setDiagnosticError;
  final setDiagnosticCalls = <bool>[];
  Completer<void>? clearDiagnosticCompleter;
  Object? clearDiagnosticError;
  int clearDiagnosticCalls = 0;

  AutofillView autofill = const AutofillView(
    enabled: false,
    listening: false,
    busy: false,
    clientIds: [],
  );
  Completer<CommandResultView>? autofillSetEnabledCompleter;
  Object? autofillSetEnabledError;
  final autofillSetEnabledCalls = <bool>[];
  Completer<CommandResultView>? autofillRevokeCompleter;
  Object? autofillRevokeError;
  final autofillRevokeCalls = <String>[];

  TotpPreviewView? totpManualPreview;
  Object? totpConfirmError;
  DraftView? totpConfirmedDraft;
  final totpConfirmCalls =
      <
        ({String session, String revision, BigInt operation, BigInt candidate})
      >[];
  final totpCancelledSessions = <String>[];

  List<DraftGroupView> draftGroups = const [
    DraftGroupView(id: 'root', name: '', depth: 0, isRoot: true),
    DraftGroupView(id: 'g-work', name: '工作', depth: 1, isRoot: false),
    DraftGroupView(id: 'g-deep', name: '深层子组', depth: 3, isRoot: false),
  ];
  int draftGroupsCalls = 0;
  int browseCalls = 0;
  DraftView? nextDraftUpdate;
  Object? nextDraftUpdateError;
  final draftUpdates =
      <
        ({
          String session,
          String revision,
          BigInt operation,
          DraftChangeView change,
        })
      >[];
  final discardedDrafts = <(String, String)>[];
  final filledPasswords = <(String, String, BigInt, BigInt)>[];

  final formatCountCalls = <PlatformInt64?>[];
  final parseCountCalls = <String>[];
  final previewedEdits = <LibrarySettingsEditView>[];
  final credentialValidations = <(String, CredentialChangeView)>[];
  final credentialChanges = <(String, CredentialChangeView)>[];
  int strengthScore = 3;

  AccessView access = const AccessView(
    phase: AccessPhase.welcome,
    recent: [],
    actions: [],
    autoQuickUnlockReady: false,
  );
  LibrarySettingsView librarySettings = const LibrarySettingsView(
    name: 'Synthetic Library',
    historyEnabled: true,
    historyMaxItems: 10,
    historyMaxSize: 6 * 1024 * 1024,
    recycleEnabled: true,
  );
  Completer<bool>? prefSetterCompleter;
  bool prefSetterResult = true;
  Object? prefSetterError;
  final prefSetterCalls = <String>[];
  final activeCloseRequests = <String>{};
  final closeRequests = <(String, CloseScopeView, bool?)>[];
  final closeDecisions = <(String, CloseDecisionView)>[];
  CloseReplyView Function(
    String requestId,
    CloseScopeView scope,
    bool? unsubmitted,
  )?
  onRequestClose;
  CloseReplyView Function(String requestId, CloseDecisionView decision)?
  onDecideClose;

  void reset() {
    settings = const SettingsProjectionView(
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
      canToggleQuickUnlock: false,
    );
    settingsProjectionCalls = 0;
    copyRedirectCalls = 0;
    copyRedirectReply = null;
    setCustomDropboxCompleter = null;
    setCustomDropboxError = null;
    setCustomDropboxCalls.clear();
    diagnostics = const DiagnosticStatusView(
      enabled: false,
      hasLogs: false,
      clearing: false,
      exportInProgress: false,
      canExport: false,
      canClear: false,
    );
    setDiagnosticCompleter = null;
    setDiagnosticError = null;
    setDiagnosticCalls.clear();
    clearDiagnosticCompleter = null;
    clearDiagnosticError = null;
    clearDiagnosticCalls = 0;
    autofill = const AutofillView(
      enabled: false,
      listening: false,
      busy: false,
      clientIds: [],
    );
    autofillSetEnabledCompleter = null;
    autofillSetEnabledError = null;
    autofillSetEnabledCalls.clear();
    autofillRevokeCompleter = null;
    autofillRevokeError = null;
    autofillRevokeCalls.clear();
    totpManualPreview = null;
    totpConfirmError = null;
    totpConfirmedDraft = null;
    totpConfirmCalls.clear();
    totpCancelledSessions.clear();
    draftGroups = const [
      DraftGroupView(id: 'root', name: '', depth: 0, isRoot: true),
      DraftGroupView(id: 'g-work', name: '工作', depth: 1, isRoot: false),
      DraftGroupView(id: 'g-deep', name: '深层子组', depth: 3, isRoot: false),
    ];
    draftGroupsCalls = 0;
    browseCalls = 0;
    nextDraftUpdate = null;
    nextDraftUpdateError = null;
    draftUpdates.clear();
    discardedDrafts.clear();
    filledPasswords.clear();
    formatCountCalls.clear();
    parseCountCalls.clear();
    previewedEdits.clear();
    credentialValidations.clear();
    nextValidateCredentialsError = null;
    credentialChanges.clear();
    strengthScore = 3;
    access = const AccessView(
      phase: AccessPhase.welcome,
      recent: [],
      actions: [],
      autoQuickUnlockReady: false,
    );
    librarySettings = const LibrarySettingsView(
      name: 'Synthetic Library',
      historyEnabled: true,
      historyMaxItems: 10,
      historyMaxSize: 6 * 1024 * 1024,
      recycleEnabled: true,
    );
    prefSetterCompleter = null;
    prefSetterResult = true;
    prefSetterError = null;
    prefSetterCalls.clear();
    activeCloseRequests.clear();
    closeRequests.clear();
    closeDecisions.clear();
    onRequestClose = null;
    onDecideClose = null;
  }

  @override
  SettingsProjectionView crateApiVaultSettingsProjection() {
    settingsProjectionCalls++;
    return settings;
  }

  @override
  String crateApiVaultDropboxRedirectUri() => 'keeva://auth/dropbox';

  @override
  CommandResultView crateApiVaultCopyDropboxRedirectUri() {
    copyRedirectCalls++;
    return copyRedirectReply ??
        CommandResultView(
          stateSeq: BigInt.zero,
          changed: false,
          events: [
            EventView.clipboardCopied(
              source: ClipboardSourceView.entry,
              field: const ClipboardFieldView.custom('Redirect URI'),
              clearAfterMs: BigInt.zero,
            ),
          ],
        );
  }

  @override
  Future<CommandResultView> crateApiVaultSetCustomDropboxAppKey({
    String? appKey,
  }) async {
    setCustomDropboxCalls.add(appKey);
    if (setCustomDropboxCompleter case final completer?) {
      return completer.future;
    }
    if (setCustomDropboxError case final error?) throw error;
    return emptyReply;
  }

  @override
  DiagnosticStatusView crateApiDiagnosticsDiagnosticStatus() => diagnostics;

  @override
  Future<bool> crateApiDiagnosticsSetDiagnosticLoggingEnabled({
    required bool enabled,
  }) async {
    setDiagnosticCalls.add(enabled);
    if (setDiagnosticCompleter case final completer?) return completer.future;
    if (setDiagnosticError case final error?) throw error;
    diagnostics = DiagnosticStatusView(
      enabled: enabled,
      hasLogs: diagnostics.hasLogs,
      clearing: diagnostics.clearing,
      exportInProgress: diagnostics.exportInProgress,
      canExport: diagnostics.canExport,
      canClear: diagnostics.canClear,
      lastExport: diagnostics.lastExport,
    );
    return true;
  }

  @override
  Future<void> crateApiDiagnosticsClearDiagnosticLogs() async {
    clearDiagnosticCalls++;
    if (clearDiagnosticCompleter case final completer?) return completer.future;
    if (clearDiagnosticError case final error?) throw error;
    diagnostics = DiagnosticStatusView(
      enabled: diagnostics.enabled,
      hasLogs: false,
      clearing: false,
      exportInProgress: diagnostics.exportInProgress,
      canExport: false,
      canClear: false,
      lastExport: diagnostics.lastExport,
    );
  }

  @override
  AutofillView crateApiAutofillAutofillView() => autofill;

  @override
  Future<CommandResultView> crateApiAutofillAutofillSetEnabled({
    required bool enabled,
  }) async {
    autofillSetEnabledCalls.add(enabled);
    if (autofillSetEnabledCompleter case final completer?) {
      return completer.future;
    }
    if (autofillSetEnabledError case final error?) throw error;
    autofill = AutofillView(
      enabled: enabled,
      listening: enabled,
      busy: false,
      clientIds: autofill.clientIds,
    );
    return CommandResultView(stateSeq: BigInt.zero, changed: true, events: []);
  }

  @override
  Future<CommandResultView> crateApiAutofillAutofillRevokeClient({
    required String id,
  }) async {
    autofillRevokeCalls.add(id);
    if (autofillRevokeCompleter case final completer?) {
      return completer.future;
    }
    if (autofillRevokeError case final error?) throw error;
    autofill = AutofillView(
      enabled: autofill.enabled,
      listening: autofill.listening,
      busy: false,
      clientIds: [
        for (final other in autofill.clientIds)
          if (other != id) other,
      ],
    );
    return CommandResultView(stateSeq: BigInt.zero, changed: true, events: []);
  }

  @override
  TotpPreviewView crateApiWorkspaceDraftWorkspacePreviewDraftTotpManual({
    required String session,
    String? revision,
    required String input,
  }) => totpManualPreview!;

  @override
  TotpPreviewView crateApiWorkspaceDraftWorkspaceRefreshDraftTotpPreview({
    required String session,
    String? revision,
    required BigInt candidate,
  }) => totpManualPreview!;

  @override
  DraftView crateApiWorkspaceDraftWorkspaceConfirmDraftTotpCandidate({
    required String session,
    required String revision,
    required BigInt operation,
    required BigInt candidate,
  }) {
    totpConfirmCalls.add((
      session: session,
      revision: revision,
      operation: operation,
      candidate: candidate,
    ));
    if (totpConfirmError case final error?) throw error;
    return totpConfirmedDraft!;
  }

  @override
  CommandResultView crateApiWorkspaceDraftWorkspaceCancelDraftTotpSetup({
    required String session,
  }) {
    totpCancelledSessions.add(session);
    return emptyReply;
  }

  @override
  List<DraftGroupView> crateApiWorkspaceWorkspaceDraftGroups({
    required String session,
  }) {
    draftGroupsCalls++;
    return draftGroups;
  }

  @override
  BrowsePageView crateApiWorkspaceWorkspaceBrowse({
    required String session,
    required BrowseScopeView scope,
    required String query,
    required BrowseOrderView order,
    required bool descending,
    String? selectedId,
  }) {
    browseCalls++;
    throw StateError('DraftGroupPicker must not call workspaceBrowse');
  }

  @override
  DraftView crateApiWorkspaceDraftWorkspaceUpdateDraft({
    required String session,
    required String revision,
    required BigInt operation,
    required DraftChangeView change,
  }) {
    draftUpdates.add((
      session: session,
      revision: revision,
      operation: operation,
      change: change,
    ));
    if (nextDraftUpdateError case final error?) {
      nextDraftUpdateError = null;
      throw error;
    }
    return nextDraftUpdate!;
  }

  @override
  void crateApiWorkspaceDraftWorkspaceDiscardDraft({
    required String session,
    required String revision,
  }) {
    discardedDrafts.add((session, revision));
  }

  @override
  DraftView crateApiWorkspaceDraftWorkspaceFillDraftPassword({
    required String session,
    required String revision,
    required BigInt operation,
    required BigInt candidateId,
  }) {
    filledPasswords.add((session, revision, operation, candidateId));
    return nextDraftUpdate!;
  }

  @override
  String crateApiWorkspaceSaveFormatHistoryCount({PlatformInt64? count}) {
    formatCountCalls.add(count);
    if (count == null || count <= 0) return '';
    return count.toString();
  }

  @override
  PlatformInt64 crateApiWorkspaceSaveParseHistoryCount({
    required String input,
  }) {
    parseCountCalls.add(input);
    final trimmed = input.trim();
    final parsed = int.tryParse(trimmed);
    if (parsed == null || parsed <= 0) {
      throw DraftSaveIssueView.invalidHistoryLimit;
    }
    return PlatformInt64Util.from(parsed);
  }

  @override
  String crateApiWorkspaceSaveFormatHistorySizeMib({
    required PlatformInt64 bytes,
  }) => bytes <= 0 ? '' : '${bytes ~/ (1024 * 1024)}';

  @override
  PlatformInt64 crateApiWorkspaceSaveParseHistorySizeMib({
    required String text,
  }) {
    final parsed = int.tryParse(text.trim());
    if (parsed == null || parsed <= 0) {
      throw DraftSaveIssueView.invalidHistoryLimit;
    }
    return PlatformInt64Util.from(parsed * 1024 * 1024);
  }

  @override
  LibrarySettingsPreviewView
  crateApiWorkspaceSaveWorkspacePreviewLibrarySettings({
    required String session,
    required LibrarySettingsEditView edit,
  }) {
    previewedEdits.add(edit);
    return LibrarySettingsPreviewView(
      reference: BigInt.from(88),
      affectedEntries: BigInt.zero,
      removedVersions: BigInt.zero,
    );
  }

  @override
  Future<CommandResultView> crateApiWorkspaceSaveWorkspaceSaveLibrarySettings({
    required String session,
    required BigInt reference,
    required bool confirmed,
  }) async => CommandResultView(
    stateSeq: BigInt.zero,
    changed: true,
    events: [
      EventView.save(
        event: SaveEventView.librarySettingsSaved(reference: reference),
      ),
    ],
  );

  @override
  StrengthView crateApiVaultPasswordStrength({required String password}) =>
      StrengthView(score: strengthScore, guessesLog10: 4.0);

  DraftSaveIssueView? nextValidateCredentialsError;

  @override
  void crateApiWorkspaceSaveWorkspaceValidateCredentials({
    required String session,
    required CredentialChangeView change,
  }) {
    credentialValidations.add((session, change));
    if (nextValidateCredentialsError case final error?) throw error;
  }

  @override
  Future<CredentialSaveRequestView>
  crateApiWorkspaceSaveWorkspaceChangeCredentials({
    required String session,
    required CredentialChangeView change,
  }) async {
    credentialChanges.add((session, change));
    return CredentialSaveRequestView(
      reference: BigInt.from(99),
      result: CommandResultView(
        stateSeq: BigInt.zero,
        changed: true,
        events: [
          EventView.save(
            event: SaveEventView.credentialsSaved(reference: BigInt.from(99)),
          ),
        ],
      ),
    );
  }

  @override
  AccessView crateApiAccessAccessView() => access;

  @override
  WorkspaceStartView crateApiWorkspaceWorkspaceStart({int? navigationDepth}) =>
      const WorkspaceStartView(
        totpEntries: 0,
        session: 's-1',
        groups: GroupNodeView(
          id: 'root',
          name: '根目录',
          children: [],
          entryCount: 0,
          removeMenu: RemoveMenuKindView.moveToRecycle,
        ),
        recycleGroups: [],
        tags: [],
        scope: BrowseScopeView(kind: ScopeKindView.all),
        totalEntries: 0,
        favoriteEntries: 0,
      );

  @override
  LibrarySettingsView crateApiWorkspaceSaveWorkspaceLibrarySettings({
    required String session,
  }) => librarySettings;

  @override
  SaveBlockKindView? crateApiWorkspaceSaveSaveBlockKind() => null;

  @override
  MenuSnapshotView crateApiMenuMenuSnapshot({
    required MenuContextView context,
  }) => MenuSnapshotView(items: const [], result: emptyReply);

  Future<bool> _runPrefSetter(String name, void Function() apply) async {
    prefSetterCalls.add(name);
    if (prefSetterCompleter case final completer?) return completer.future;
    if (prefSetterError case final error?) throw error;
    if (prefSetterResult) apply();
    return prefSetterResult;
  }

  SettingsProjectionView _copySettings({
    ColorStyleView? colorStyle,
    AppearanceModeView? appearanceMode,
    SurfaceMaterialView? surfaceMaterial,
    IconPackView? iconPack,
    IdleTimeoutView? idleTimeout,
    bool? lockOnScreenSleep,
    ClipboardTimeoutView? clipboardTimeout,
  }) => SettingsProjectionView(
    unlockLanding: UnlockLandingView.all,
    colorStyle: colorStyle ?? settings.colorStyle,
    appearanceMode: appearanceMode ?? settings.appearanceMode,
    surfaceMaterial: surfaceMaterial ?? settings.surfaceMaterial,
    iconPack: iconPack ?? settings.iconPack,
    idleTimeout: idleTimeout ?? settings.idleTimeout,
    lockOnScreenSleep: lockOnScreenSleep ?? settings.lockOnScreenSleep,
    clipboardTimeout: clipboardTimeout ?? settings.clipboardTimeout,
    diagnosticLoggingEnabled: settings.diagnosticLoggingEnabled,
    dropboxEnabled: settings.dropboxEnabled,
    hasBuiltinDropboxAppKey: settings.hasBuiltinDropboxAppKey,
    customDropboxAppKey: settings.customDropboxAppKey,
    canChangeDropboxAppKey: settings.canChangeDropboxAppKey,
    dropboxAppKeyBlockReason: settings.dropboxAppKeyBlockReason,
    canResetDropboxAppKey: settings.canResetDropboxAppKey,
    quickUnlockConfigured: settings.quickUnlockConfigured,
    canToggleQuickUnlock: settings.canToggleQuickUnlock,
  );

  @override
  Future<bool> crateApiVaultSetColorStyle({required ColorStyleView style}) =>
      _runPrefSetter('colorStyle:${style.name}', () {
        settings = _copySettings(colorStyle: style);
      });

  @override
  Future<bool> crateApiVaultSetAppearanceMode({
    required AppearanceModeView mode,
  }) => _runPrefSetter('appearanceMode:${mode.name}', () {
    settings = _copySettings(appearanceMode: mode);
  });

  @override
  Future<bool> crateApiVaultSetSurfaceMaterial({
    required SurfaceMaterialView material,
  }) => _runPrefSetter('surfaceMaterial:${material.name}', () {
    settings = _copySettings(surfaceMaterial: material);
  });

  @override
  Future<bool> crateApiVaultSetIconPack({required IconPackView pack}) =>
      _runPrefSetter('iconPack:${pack.name}', () {
        settings = _copySettings(iconPack: pack);
      });

  @override
  Future<bool> crateApiVaultSetIdleTimeout({
    required IdleTimeoutView timeout,
  }) => _runPrefSetter('idleTimeout:${timeout.name}', () {
    settings = _copySettings(idleTimeout: timeout);
  });

  @override
  Future<bool> crateApiVaultSetLockOnScreenSleep({required bool enabled}) =>
      _runPrefSetter('lockOnScreenSleep:$enabled', () {
        settings = _copySettings(lockOnScreenSleep: enabled);
      });

  @override
  Future<bool> crateApiVaultSetClipboardTimeout({
    required ClipboardTimeoutView timeout,
  }) => _runPrefSetter('clipboardTimeout:${timeout.name}', () {
    settings = _copySettings(clipboardTimeout: timeout);
  });

  @override
  bool crateApiCloseCloseRequestActive({required String requestId}) =>
      activeCloseRequests.contains(requestId);

  @override
  CloseReplyView crateApiCloseRequestClose({
    required String requestId,
    required CloseScopeView scope,
    bool? unsubmitted,
  }) {
    closeRequests.add((requestId, scope, unsubmitted));
    final reply =
        onRequestClose?.call(requestId, scope, unsubmitted) ??
        CloseReplyView.allow(result: emptyReply);
    if (reply is CloseReplyView_Allow || reply is CloseReplyView_Cancel) {
      activeCloseRequests.remove(requestId);
    } else {
      activeCloseRequests.add(requestId);
    }
    return reply;
  }

  @override
  CloseReplyView crateApiCloseDecideClose({
    required String requestId,
    required CloseDecisionView decision,
  }) {
    closeDecisions.add((requestId, decision));
    final reply =
        onDecideClose?.call(requestId, decision) ??
        CloseReplyView.allow(result: emptyReply);
    if (reply is CloseReplyView_Allow || reply is CloseReplyView_Cancel) {
      activeCloseRequests.remove(requestId);
    } else {
      activeCloseRequests.add(requestId);
    }
    return reply;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('mock api: ${invocation.memberName}');
}

void main() {
  final api = _Phase1MockApi();
  RustLib.initMock(api: api);

  const platformChannel = MethodChannel('keeva/ui');

  setUp(api.reset);

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(platformChannel, null);
  });

  group('Slice 1: RemoteSettings (DropboxAppKeyDialog)', () {
    testWidgets(
      'uses settingsProjection enablement, copies redirect via copyDropboxRedirectUri + EffectHost, and guards awaited setCustomDropboxAppKey',
      (t) async {
        final clipboardCalls = <MethodCall>[];
        final platformCalls = <MethodCall>[];
        t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          (call) async {
            clipboardCalls.add(call);
            return null;
          },
        );
        addTearDown(() {
          t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
            SystemChannels.platform,
            null,
          );
        });
        t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          platformChannel,
          (call) async {
            platformCalls.add(call);
            if (call.method == 'clipboardWrite') return 'clip-tok-1';
            return null;
          },
        );

        api.settings = const SettingsProjectionView(
          unlockLanding: UnlockLandingView.all,
          colorStyle: ColorStyleView.ocean,
          appearanceMode: AppearanceModeView.system,
          surfaceMaterial: SurfaceMaterialView.liquid,
          iconPack: IconPackView.mingcute,
          idleTimeout: IdleTimeoutView.fiveMinutes,
          lockOnScreenSleep: true,
          clipboardTimeout: ClipboardTimeoutView.thirtySeconds,
          diagnosticLoggingEnabled: false,
          dropboxEnabled: true,
          hasBuiltinDropboxAppKey: false,
          customDropboxAppKey: 'synthetic-key-1234',
          canChangeDropboxAppKey: true,
          dropboxAppKeyBlockReason: null,
          canResetDropboxAppKey: false,
          quickUnlockConfigured: false,
          canToggleQuickUnlock: false,
        );

        final host = EffectHost(
          const PlatformChannel(),
          observeSystemEvents: false,
        );
        addTearDown(host.dispose);

        var closed = <bool>[];
        await t.pumpWidget(
          MaterialApp(
            theme: keevaTheme(brightness: Brightness.light),
            home: Scaffold(
              body: DropboxAppKeyDialog(host: host, onClose: closed.add),
            ),
          ),
        );
        await t.pumpAndSettle();

        expect(api.settingsProjectionCalls, greaterThan(0));

        // Even though customDropboxAppKey is non-empty and canChangeDropboxAppKey is true,
        // canResetDropboxAppKey == false from Core must disable the reset button.
        final resetButton = t.widget<KButton>(
          find.byKey(const Key('dropbox-app-key-reset')),
        );
        expect(resetButton.onPressed, isNull);

        // Copy redirect URI must flow through copyDropboxRedirectUri() -> host.run -> PlatformChannel.
        await t.tap(find.byKey(const Key('dropbox-copy-redirect')));
        await t.pumpAndSettle();
        expect(api.copyRedirectCalls, 1);
        expect(
          clipboardCalls.where((c) => c.method == 'Clipboard.setData'),
          isEmpty,
        );
        expect(find.text('已复制回调地址'), findsOneWidget);

        // Copy failure event must show failure feedback, not false success.
        api.copyRedirectReply = CommandResultView(
          stateSeq: BigInt.zero,
          changed: false,
          events: [EventView.clipboardCopyFailed()],
        );
        await t.tap(find.byKey(const Key('dropbox-copy-redirect')));
        await t.pumpAndSettle();
        expect(find.text('已复制回调地址'), findsNothing);
        expect(
          find.byKey(const Key('dropbox-app-key-feedback')),
          findsOneWidget,
        );

        // Awaited setCustomDropboxAppKey handles unmount mid-flight without throwing.
        final completer = Completer<CommandResultView>();
        api.setCustomDropboxCompleter = completer;
        await t.enterText(
          find.byKey(const Key('dropbox-app-key-input')),
          'synthetic-updated-key',
        );
        await t.tap(find.byKey(const Key('dropbox-app-key-save')));
        await t.pump();
        expect(api.setCustomDropboxCalls, ['synthetic-updated-key']);
        expect(
          t.widget<KButton>(find.byKey(const Key('dropbox-app-key-save'))).busy,
          isTrue,
        );
        await t.pumpWidget(const SizedBox.shrink());
        completer.complete(_Phase1MockApi.emptyReply);
        await t.pumpAndSettle();
        expect(closed, isEmpty);
        expect(t.takeException(), isNull);
      },
    );
  });

  group('Slice 2: DiagnosticsSettings & AutofillSettings async guards', () {
    testWidgets(
      'DiagnosticsSettings consumes canExport/canClear from Core and guards setDiagnosticLoggingEnabled & clearDiagnosticLogs',
      (t) async {
        // Core sets hasLogs=true yet canExport=false, canClear=true: UI must obey Core flags directly.
        api.diagnostics = const DiagnosticStatusView(
          enabled: false,
          hasLogs: true,
          clearing: false,
          exportInProgress: false,
          canExport: false,
          canClear: true,
        );
        final host = EffectHost(
          const PlatformChannel(),
          observeSystemEvents: false,
        );
        addTearDown(host.dispose);
        final busyHistory = <bool>[];
        await t.pumpWidget(
          MaterialApp(
            theme: keevaTheme(brightness: Brightness.light),
            home: Scaffold(
              body: SingleChildScrollView(
                child: DiagnosticsSettings(
                  host: host,
                  onBusyChanged: busyHistory.add,
                ),
              ),
            ),
          ),
        );
        await t.pumpAndSettle();

        expect(
          t
              .widget<KButton>(find.byKey(const Key('diagnostics-export')))
              .onPressed,
          isNull,
        );
        expect(
          t
              .widget<KButton>(find.byKey(const Key('diagnostics-clear')))
              .onPressed,
          isNotNull,
        );

        // Awaited setDiagnosticLoggingEnabled keeps busy while in-flight and prevents duplicate calls.
        final toggleCompleter = Completer<bool>();
        api.setDiagnosticCompleter = toggleCompleter;
        await t.tap(find.byKey(const Key('diagnostics-enabled')));
        await t.pump();
        expect(api.setDiagnosticCalls, [true]);
        expect(busyHistory, [true]);
        expect(
          t
              .widget<KSwitchRow>(find.byKey(const Key('diagnostics-enabled')))
              .onChanged,
          isNull,
        );
        toggleCompleter.complete(false);
        await t.pumpAndSettle();
        expect(busyHistory, [true, false]);
        expect(find.text('无法更新记录日志开关，请稍后重试'), findsOneWidget);

        // Unmount during awaited clearDiagnosticLogs must not throw.
        final clearCompleter = Completer<void>();
        api.clearDiagnosticCompleter = clearCompleter;
        api.setDiagnosticCompleter = null;
        await t.tap(find.byKey(const Key('diagnostics-clear')));
        await t.pumpAndSettle();
        await t.tap(
          find.descendant(
            of: find.byType(KConfirmation),
            matching: find.text('清除日志'),
          ),
        );
        await t.pump();
        expect(api.clearDiagnosticCalls, 1);
        expect(busyHistory.last, isTrue);
        await t.pumpWidget(const SizedBox.shrink());
        clearCompleter.complete();
        await t.pumpAndSettle();
        expect(busyHistory.last, isFalse);
        expect(t.takeException(), isNull);
      },
    );

    testWidgets(
      'AutofillSettings awaits autofillSetEnabled & autofillRevokeClient with mounted/busy/error guards',
      (t) async {
        debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
        addTearDown(() => debugDefaultTargetPlatformOverride = null);

        t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          platformChannel,
          (_) async => null,
        );
        t.binding.defaultBinaryMessenger.setMockStreamHandler(
          const EventChannel('keeva/ui/events'),
          MockStreamHandler.inline(onListen: (_, _) {}),
        );
        addTearDown(() {
          t.binding.defaultBinaryMessenger.setMockStreamHandler(
            const EventChannel('keeva/ui/events'),
            null,
          );
        });

        api.autofill = const AutofillView(
          enabled: false,
          listening: false,
          busy: false,
          clientIds: ['client-a-1234'],
        );
        final host = EffectHost(
          const PlatformChannel(),
          observeSystemEvents: false,
        );
        addTearDown(host.dispose);
        final busyHistory = <bool>[];
        await t.pumpWidget(
          MaterialApp(
            theme: keevaTheme(brightness: Brightness.light),
            home: Scaffold(
              body: SingleChildScrollView(
                child: AutofillSettings(
                  host: host,
                  onBusyChanged: busyHistory.add,
                ),
              ),
            ),
          ),
        );
        await t.pumpAndSettle();

        // Pending autofillSetEnabled holds busy and ignores repeat taps.
        final enableCompleter = Completer<CommandResultView>();
        api.autofillSetEnabledCompleter = enableCompleter;
        await t.tap(find.byKey(const Key('autofill-enabled')));
        await t.pump();
        expect(api.autofillSetEnabledCalls, [true]);
        expect(busyHistory, [true]);
        expect(
          t
              .widget<KSwitchRow>(find.byKey(const Key('autofill-enabled')))
              .onChanged,
          isNull,
        );
        enableCompleter.complete(
          CommandResultView(stateSeq: BigInt.zero, changed: true, events: []),
        );
        await t.pumpAndSettle();
        expect(busyHistory, [true, false]);

        // Thrown error during revoke is surfaced (not swallowed) and restores idle.
        api.autofillRevokeError = StateError('synthetic revoke failure');
        await t.tap(find.byKey(const Key('autofill-revoke-client-a-1234')));
        await t.pumpAndSettle();
        await t.tap(
          find.descendant(
            of: find.byType(KConfirmation),
            matching: find.text('撤销授权'),
          ),
        );
        await t.pumpAndSettle();
        expect(api.autofillRevokeCalls, ['client-a-1234']);
        expect(busyHistory.last, isFalse);
        expect(
          find.byKey(const Key('autofill-settings-feedback')),
          findsOneWidget,
        );

        // Unmount while autofillSetEnabled is pending does not throw.
        final unmountCompleter = Completer<CommandResultView>();
        api.autofillSetEnabledCompleter = unmountCompleter;
        await t.tap(find.byKey(const Key('autofill-enabled')));
        await t.pump();
        await t.pumpWidget(const SizedBox.shrink());
        unmountCompleter.complete(_Phase1MockApi.emptyReply);
        await t.pumpAndSettle();
        expect(busyHistory.last, isFalse);
        expect(t.takeException(), isNull);
      },
    );
  });

  group('Slice 3: TotpSetupDialog standalone & Core token validation', () {
    testWidgets(
      'renders shared TotpPreviewCard, keeps visual countdown, and lets Core decide token validity even when remainingMs <= 0',
      (t) async {
        final expiredAt = DateTime.now().millisecondsSinceEpoch - 5000;
        final candidate = BigInt.from(777);
        api.totpManualPreview = TotpPreviewView(
          candidate: candidate,
          source: TotpSetupSourceView.manual,
          issuer: 'Synthetic Issuer',
          account: 'synthetic@example.invalid',
          digits: 6,
          period: 30,
          code: '123456',
          validUntilMs: PlatformInt64Util.from(expiredAt),
          replacesExisting: false,
        );
        const expectedDraft = DraftView(
          draftId: 'd-1',
          revision: 'rev-2',
          groupId: 'root',
          glyph: EntryGlyphKindView.key,
          toneSlot: 0,
          fields: [],
          orderedFields: [],
          tags: [],
          hasTotp: true,
          supportsTotp: true,
          attachments: [],
          dirty: true,
          canUndo: true,
          canRedo: false,
          availableStandardFields: [],
          removedFields: [],
        );
        api.totpConfirmedDraft = expectedDraft;

        final host = EffectHost(
          const PlatformChannel(),
          observeSystemEvents: false,
        );
        addTearDown(host.dispose);
        var op = BigInt.zero;
        final applied = <DraftView>[];
        var closed = 0;

        await t.pumpWidget(
          MaterialApp(
            theme: keevaTheme(brightness: Brightness.light),
            home: Scaffold(
              body: TotpSetupDialog(
                session: 's-1',
                revision: 'rev-1',
                host: host,
                hasTotp: false,
                nextOperation: () => op += BigInt.one,
                onApplied: applied.add,
                onClose: () => closed++,
              ),
            ),
          ),
        );
        await t.pumpAndSettle();

        await t.tap(find.byKey(const Key('workspace-totp-manual')));
        await t.pumpAndSettle();
        await t.enterText(
          find.byKey(const Key('workspace-draft-prompt-input')),
          'JBSWY3DPEHPK3PXP',
        );
        await t.pump();
        await t.tap(find.byKey(const Key('workspace-totp-manual-preview')));
        await t.pump();

        // Uses shared TotpPreviewCard and keeps visual expired display ('—' & '剩 0 秒').
        expect(find.byType(TotpPreviewCard), findsOneWidget);
        expect(
          t.widget<Text>(find.byKey(const Key('workspace-totp-code'))).data,
          '—',
        );
        expect(
          t
              .widget<Text>(find.byKey(const Key('workspace-totp-countdown')))
              .data,
          '等待刷新',
        );

        // Confirm button must NOT be blocked by _remainingMs <= 0; Core owns token validity.
        final confirmButton = t.widget<KButton>(
          find.byKey(const Key('workspace-totp-confirm')),
        );
        expect(confirmButton.onPressed, isNotNull);

        await t.tap(find.byKey(const Key('workspace-totp-confirm')));
        await t.pumpAndSettle();
        expect(api.totpConfirmCalls, [
          (
            session: 's-1',
            revision: 'rev-1',
            operation: BigInt.one,
            candidate: candidate,
          ),
        ]);
        expect(applied, [expectedDraft]);
        expect(closed, 1);
      },
    );
  });

  group('Slice 4: WorkspaceDraftEditor / Fields / Panels', () {
    testWidgets(
      'consumes DraftOrderedFieldView order, FieldRoleView, Draft glyph/toneSlot, Core slowSaveWarning, workspaceDraftGroups, and exposes Group2 public interface',
      (t) async {
        // Deliberately order 'Notes' BEFORE 'Custom' and give 'CustomPin' FieldRoleView.password
        // to prove UI obeys Core orderedFields + FieldRoleView without UI fieldRank or name heuristics.
        final initialDraft = DraftView(
          draftId: 'draft-1',
          revision: 'rev-0',
          groupId: 'root',
          template: DraftTemplateView.server,
          glyph: EntryGlyphKindView.terminal,
          toneSlot: 2,
          fields: [
            DraftFieldView(
              name: 'Title',
              role: FieldRoleView.title,
              value: 'Synthetic Host',
              isProtected: false,
              isSecret: false,
              fixedName: true,
            ),
            DraftFieldView(
              name: 'Notes',
              role: FieldRoleView.notes,
              value: 'Memo',
              isProtected: false,
              isSecret: false,
              fixedName: true,
            ),
            DraftFieldView(
              name: 'CustomPin',
              role: FieldRoleView.password,
              value: 'secret',
              isProtected: false,
              isSecret: true,
              fixedName: false,
            ),
          ],
          orderedFields: [
            DraftOrderedFieldView(
              name: 'Title',
              role: FieldRoleView.title,
              isRemoved: false,
              value: 'Synthetic Host',
              isProtected: false,
              isSecret: false,
              fixedName: true,
            ),
            DraftOrderedFieldView(
              name: 'Notes',
              role: FieldRoleView.notes,
              isRemoved: false,
              value: 'Memo',
              isProtected: false,
              isSecret: false,
              fixedName: true,
            ),
            DraftOrderedFieldView(
              name: 'CustomPin',
              role: FieldRoleView.password,
              isRemoved: false,
              value: 'secret',
              isProtected: false,
              isSecret: true,
              fixedName: false,
            ),
            DraftOrderedFieldView(
              name: 'OldUser',
              role: FieldRoleView.username,
              isRemoved: true,
              isProtected: false,
              isSecret: false,
              fixedName: true,
              removedIndex: 0,
            ),
          ],
          tags: [],
          hasTotp: false,
          supportsTotp: false,
          attachments: [
            DraftAttachmentView(
              name: 'tiny-but-core-warned.bin',
              size: BigInt.from(128),
              state: DraftAttachmentStateView.added,
              slowSaveWarning: true,
            ),
            DraftAttachmentView(
              name: 'huge-but-core-unwarned.bin',
              size: BigInt.from(20 * 1024 * 1024),
              state: DraftAttachmentStateView.saved,
              slowSaveWarning: false,
            ),
          ],
          dirty: false,
          canUndo: false,
          canRedo: false,
          availableStandardFields: [],
          removedFields: [
            DraftRemovedFieldView(
              name: 'OldUser',
              role: FieldRoleView.username,
              fixedName: true,
              index: 0,
            ),
          ],
        );

        final host = EffectHost(
          const PlatformChannel(),
          observeSystemEvents: false,
        );
        addTearDown(host.dispose);
        final editorKey = GlobalKey<WorkspaceDraftEditorState>();
        final closed = <DraftView>[];
        final saved = <DraftView>[];

        await t.pumpWidget(
          MaterialApp(
            theme: keevaTheme(brightness: Brightness.light),
            home: Scaffold(
              body: WorkspaceDraftEditor(
                key: editorKey,
                session: 's-1',
                host: host,
                draft: initialDraft,
                tags: const ['tag-a'],
                compact: false,
                single: false,
                onClose: (draft, {restoreFocus = true}) => closed.add(draft),
                onOpenGenerator: (_) {},
                onSave: (draft) async => saved.add(draft),
                onReloadLatest: () {},
                onHistoryChanged: () {},
              ),
            ),
          ),
        );
        await t.pumpAndSettle();

        final state = editorKey.currentState!;
        expect(state.hasUnsubmittedInput, isFalse);
        expect(state.hasDirtyOrUnaccepted, isFalse);
        expect(state.isBusy, isFalse);
        expect(state.hasModalPrompt, isFalse);
        expect(state.historyActions.undo, isNull);
        expect(state.historyActions.redo, isNull);

        // EntryBadge consumes Draft glyph (terminal) & toneSlot (2).
        final badge = t.widget<EntryBadge>(find.byType(EntryBadge));
        expect(badge.glyphKind, EntryGlyphKindView.terminal);
        expect(badge.toneSlot, 2);

        // orderedFields preserves Core's exact order: Notes -> CustomPin -> removed OldUser.
        expect(find.byType(DraftFieldRow), findsNWidgets(2));
        final notesTop = t
            .getTopLeft(find.byKey(const Key('draft-field-Notes')))
            .dy;
        final customPinTop = t
            .getTopLeft(find.byKey(const Key('draft-field-CustomPin')))
            .dy;
        final removedTop = t
            .getTopLeft(find.byKey(const Key('draft-removed-OldUser')))
            .dy;
        expect(notesTop, lessThan(customPinTop));
        expect(customPinTop, lessThan(removedTop));

        // FieldRoleView.password enables reveal + generator even on non-'Password' name.
        expect(find.byKey(const Key('draft-reveal-CustomPin')), findsOneWidget);
        expect(
          find.byKey(const Key('draft-generate-password')),
          findsOneWidget,
        );

        // Attachment slowSaveWarning obeys Core boolean, not UI byte threshold.
        expect(find.text('128 B · 较大附件，保存可能较慢'), findsOneWidget);
        expect(find.text('20.0 MB'), findsOneWidget);
        expect(find.text('20.0 MB · 较大附件，保存可能较慢'), findsNothing);

        // Root group empty name falls back to '根目录' via workspaceDraftGroups without workspaceBrowse.
        expect(
          find.descendant(
            of: find.byKey(const Key('workspace-draft-group')),
            matching: find.text('密码库根目录'),
          ),
          findsOneWidget,
        );
        expect(api.browseCalls, 0);

        // Open DraftGroupPicker: uses workspaceDraftGroups, shows deep group, updates via Core.
        await t.tap(find.byKey(const Key('workspace-draft-group')));
        await t.pumpAndSettle();
        expect(state.hasModalPrompt, isTrue);
        expect(api.browseCalls, 0);
        expect(api.draftGroupsCalls, greaterThan(0));
        expect(find.text('深层子组'), findsOneWidget);

        api.nextDraftUpdate = DraftView(
          draftId: 'draft-1',
          revision: 'rev-1',
          groupId: 'g-deep',
          template: DraftTemplateView.server,
          glyph: EntryGlyphKindView.terminal,
          toneSlot: 2,
          fields: initialDraft.fields,
          orderedFields: initialDraft.orderedFields,
          tags: [],
          hasTotp: false,
          supportsTotp: false,
          attachments: initialDraft.attachments,
          dirty: true,
          canUndo: true,
          canRedo: false,
          availableStandardFields: [],
          removedFields: initialDraft.removedFields,
        );
        await t.tap(find.text('深层子组'));
        await t.pumpAndSettle();
        await t.tap(find.text('选择分组'));
        await t.pumpAndSettle();
        expect(state.hasModalPrompt, isFalse);
        expect(
          api.draftUpdates.single.change.kind,
          DraftChangeKindView.setGroup,
        );
        expect(api.draftUpdates.single.change.text, 'g-deep');
        expect(state.hasDirtyOrUnaccepted, isTrue);
        expect(state.historyActions.undo, isNotNull);

        // Rejected Core validation marks unaccepted input (no UI validation duplication).
        api.nextDraftUpdateError = const DraftIssueView(
          kind: DraftIssueKindView.titleRequired,
          fields: ['Title'],
        );
        await t.enterText(
          find.descendant(
            of: find.byKey(const Key('workspace-draft-title')),
            matching: find.byType(EditableText),
          ),
          '',
        );
        await t.pumpAndSettle();
        expect(state.hasUnsubmittedInput, isTrue);
        expect(state.historyActions.undo, isNull);
        expect(find.text('请输入条目标题'), findsOneWidget);

        // saveDraft / cancel / confirmLeave work through public interface.
        await state.saveDraft();
        expect(saved, isEmpty); // blocked while unaccepted input exists.

        await state.cancel();
        await t.pumpAndSettle();
        expect(find.text('放弃修改？'), findsOneWidget);
        await t.tap(find.text('继续编辑'));
        await t.pumpAndSettle();
        expect(closed, isEmpty);

        // confirmLeave asks confirmation and discards via Core on confirm.
        final leaveFuture = state.confirmLeave();
        await t.pumpAndSettle();
        await t.tap(find.text('放弃修改'));
        await t.pumpAndSettle();
        expect(await leaveFuture, isTrue);
        expect(api.discardedDrafts, [('s-1', 'rev-1')]);
        expect(closed, hasLength(1));
      },
    );
  });

  group('Slice 5: LibrarySettingsDetail & LibraryCredentialsForm', () {
    testWidgets(
      'uses Rust formatHistoryCount/parseHistoryCount, shared LibraryKeyFilePolicy, preflight credential validation without UI empty/mismatch duplication, and exposes hasUnsubmittedInput',
      (t) async {
        final host = EffectHost(
          const PlatformChannel(),
          observeSystemEvents: false,
        );
        addTearDown(host.dispose);
        final detailKey = GlobalKey<LibrarySettingsDetailState>();
        const settings = LibrarySettingsView(
          name: 'Synthetic Vault',
          historyEnabled: true,
          historyMaxItems: 10,
          historyMaxSize: 6 * 1024 * 1024,
          recycleEnabled: true,
        );

        await t.pumpWidget(
          MaterialApp(
            theme: keevaTheme(brightness: Brightness.light),
            home: Scaffold(
              body: LibrarySettingsDetail(
                key: detailKey,
                compact: false,
                contentPadding: const EdgeInsetsDirectional.all(KSpace.md),
                session: 's-1',
                settings: settings,
                section: LibrarySettingsSection.general,
                writable: true,
                host: host,
                keyFileName: null,
                fileName: 'synthetic.kdbx',
                onRefresh: () {},
              ),
            ),
          ),
        );
        await t.pumpAndSettle();

        expect(api.formatCountCalls, contains(10));
        expect(detailKey.currentState!.hasUnsubmittedInput, isFalse);

        // Count parsing delegates to Rust parseHistoryCount and rejects invalid input cleanly.
        final countInput = find.descendant(
          of: find.byKey(const Key('library-settings-history-count')),
          matching: find.byType(EditableText),
        );
        await t.enterText(countInput, 'invalid-count');
        await t.testTextInput.receiveAction(TextInputAction.done);
        await t.pumpAndSettle();
        expect(api.parseCountCalls, isNotEmpty);
        expect(api.parseCountCalls, everyElement('invalid-count'));
        expect(api.previewedEdits, isEmpty);
        expect(detailKey.currentState!.hasUnsubmittedInput, isTrue);
        expect(
          find.text('请输入有效的历史版本上限（保留个数为正整数，大小上限为正数，留空表示不限）'),
          findsOneWidget,
        );

        api.parseCountCalls.clear();
        await t.enterText(countInput, '25');
        await t.testTextInput.receiveAction(TextInputAction.done);
        await t.pumpAndSettle();
        expect(api.parseCountCalls, contains('25'));
        expect(api.previewedEdits.last.historyMaxItems, 25);

        // Standalone LibraryCredentialsForm uses shared LibraryKeyFilePolicy & live preflight validation.
        final credKey = GlobalKey<LibraryCredentialsFormState>();
        DraftSaveIssueView? nextPreflightError =
            DraftSaveIssueView.credentialConfirmationMismatch;
        await t.pumpWidget(
          MaterialApp(
            theme: keevaTheme(brightness: Brightness.light),
            home: Scaffold(
              body: SingleChildScrollView(
                child: LibraryCredentialsForm(
                  key: credKey,
                  compact: false,
                  enabled: true,
                  verifying: false,
                  existingKeyFileName: null,
                  onStateChanged: ({
                    required bool busy,
                    required String? issue,
                  }) {},
                  onPickKeyFile: () async => null,
                  onGenerateKeyFile: () async => null,
                  onReleaseKeyFile: (_) async {},
                  onValidate:
                      ({
                        required String currentPassword,
                        required String newPassword,
                        required String confirmation,
                        required LibraryKeyFilePolicy keyFilePolicy,
                        required BigInt? pickedReference,
                      }) {
                        api.credentialValidations.add((
                          's-1',
                          CredentialChangeView(
                            currentPassword: currentPassword,
                            newPassword: newPassword,
                            confirmation: confirmation,
                            keyFile: CredentialKeyFileChangeView.keep,
                            pickedReference: pickedReference,
                          ),
                        ));
                        return nextPreflightError;
                      },
                  onSubmit: ({
                    required String currentPassword,
                    required String newPassword,
                    required String confirmation,
                    required LibraryKeyFilePolicy keyFilePolicy,
                    required BigInt? pickedReference,
                  }) async => (issue: null, verify: false),
                  onVerify: () async => (issue: null, verify: false),
                  onSaved: () {},
                ),
              ),
            ),
          ),
        );
        await t.pumpAndSettle();

        // Save button is disabled whenever preflight validation fails.
        final saveButton = find.byKey(const Key('library-credentials-save'));
        expect(t.widget<KButton>(saveButton).onPressed, isNull);
        expect(credKey.currentState!.hasUnsubmittedInput, isFalse);

        // Typing mismatched confirmation displays Core issue inline without tapping save.
        await t.enterText(
          find.descendant(
            of: find.byKey(const Key('library-new-password')),
            matching: find.byType(EditableText),
          ),
          'synthetic-new',
        );
        await t.enterText(
          find.descendant(
            of: find.byKey(const Key('library-confirm-password')),
            matching: find.byType(EditableText),
          ),
          'synthetic-mismatch',
        );
        await t.pumpAndSettle();
        expect(credKey.currentState!.hasUnsubmittedInput, isTrue);
        expect(api.credentialValidations, isNotEmpty);
        expect(t.widget<KButton>(saveButton).onPressed, isNull);
        expect(find.byType(KConfirmation), findsNothing);
        expect(find.text('两次输入的新主密码不一致，请重新输入'), findsOneWidget);

        // When preflight passes, save button enables, confirmation dialog appears, and submits to Core.
        nextPreflightError = null;
        var submittedCount = 0;
        await t.pumpWidget(
          MaterialApp(
            theme: keevaTheme(brightness: Brightness.light),
            home: Scaffold(
              body: SingleChildScrollView(
                child: LibraryCredentialsForm(
                  key: credKey,
                  compact: false,
                  enabled: true,
                  verifying: false,
                  existingKeyFileName: null,
                  onStateChanged: ({
                    required bool busy,
                    required String? issue,
                  }) {},
                  onPickKeyFile: () async => null,
                  onGenerateKeyFile: () async => null,
                  onReleaseKeyFile: (_) async {},
                  onValidate: ({
                    required String currentPassword,
                    required String newPassword,
                    required String confirmation,
                    required LibraryKeyFilePolicy keyFilePolicy,
                    required BigInt? pickedReference,
                  }) => null,
                  onSubmit:
                      ({
                        required String currentPassword,
                        required String newPassword,
                        required String confirmation,
                        required LibraryKeyFilePolicy keyFilePolicy,
                        required BigInt? pickedReference,
                      }) async {
                        submittedCount++;
                        return (issue: null, verify: false);
                      },
                  onVerify: () async => (issue: null, verify: false),
                  onSaved: () {},
                ),
              ),
            ),
          ),
        );
        await t.pumpAndSettle();
        await t.tap(saveButton);
        await t.pumpAndSettle();
        expect(find.byType(KConfirmation), findsOneWidget);
        await t.tap(
          find.descendant(
            of: find.byType(KConfirmation),
            matching: find.text('确认更新'),
          ),
        );
        await t.pumpAndSettle();
        expect(submittedCount, 1);

        // LibrarySettingsDetail wires workspaceValidateCredentials directly from FRB.
        api.credentialValidations.clear();
        api.credentialChanges.clear();
        api.nextValidateCredentialsError =
            DraftSaveIssueView.credentialConfirmationMismatch;
        await t.pumpWidget(
          MaterialApp(
            theme: keevaTheme(brightness: Brightness.light),
            home: Scaffold(
              body: LibrarySettingsDetail(
                compact: false,
                contentPadding: const EdgeInsetsDirectional.all(KSpace.md),
                session: 's-cred',
                settings: settings,
                section: LibrarySettingsSection.credentials,
                writable: true,
                host: host,
                keyFileName: null,
                fileName: 'synthetic.kdbx',
                onRefresh: () {},
              ),
            ),
          ),
        );
        await t.pumpAndSettle();
        await t.enterText(
          find.descendant(
            of: find.byKey(const Key('library-confirm-password')),
            matching: find.byType(EditableText),
          ),
          'synthetic-mismatch',
        );
        await t.pumpAndSettle();
        expect(api.credentialValidations, isNotEmpty);
        expect(api.credentialValidations.last.$1, 's-cred');
        expect(api.credentialChanges, isEmpty);
        expect(
          t
              .widget<KButton>(
                find.byKey(const Key('library-credentials-save')),
              )
              .onPressed,
          isNull,
        );
        expect(find.byType(KConfirmation), findsNothing);
        expect(find.text('两次输入的新主密码不一致，请重新输入'), findsOneWidget);
      },
    );

    testWidgets(
      'LibraryCredentialBridge.selectKeyFile awaits delayed Future results',
      (t) async {
        final host = EffectHost(
          const PlatformChannel(),
          observeSystemEvents: false,
        );
        addTearDown(host.dispose);
        BuildContext? captured;
        await t.pumpWidget(
          MaterialApp(
            theme: keevaTheme(brightness: Brightness.light),
            home: Builder(
              builder: (context) {
                captured = context;
                return const SizedBox.shrink();
              },
            ),
          ),
        );
        final bridge = LibraryCredentialBridge(
          host: host,
          session: 's-cred',
          isMounted: () => true,
          onRefresh: () {},
          toastContext: () => captured!,
        );

        final pickedCompleter = Completer<CommandResultView>();
        final pickedFuture = bridge.selectKeyFile(pickedCompleter.future);
        pickedCompleter.complete(
          CommandResultView(
            stateSeq: BigInt.from(1),
            changed: false,
            events: [
              EventView.save(
                event: SaveEventView.credentialKeyFilePicked(
                  selection: CredentialKeyFileSelectionView(
                    reference: BigInt.from(77),
                    displayName: 'synthetic.keyx',
                  ),
                ),
              ),
            ],
          ),
        );
        final picked = await pickedFuture;
        expect(picked, isNotNull);
        expect(picked!.reference, BigInt.from(77));
        expect(picked.name, 'synthetic.keyx');

        final failedCompleter = Completer<CommandResultView>();
        final failedFuture = bridge.selectKeyFile(failedCompleter.future);
        failedCompleter.complete(
          CommandResultView(
            stateSeq: BigInt.from(2),
            changed: false,
            events: const [
              EventView.save(
                event: SaveEventView.credentialKeyFileFailed(
                  issue: DraftSaveIssueView.credentialSameFile,
                ),
              ),
            ],
          ),
        );
        await expectLater(
          failedFuture,
          throwsA(DraftSaveIssueView.credentialSameFile),
        );

        final cancelCompleter = Completer<CommandResultView>();
        final cancelFuture = bridge.selectKeyFile(cancelCompleter.future);
        cancelCompleter.complete(_Phase1MockApi.emptyReply);
        expect(await cancelFuture, isNull);
      },
    );
  });

  group(
    'Slice 6: AppSettingsCoordinator, pure sections, & SecondaryWindow close',
    () {
      testWidgets(
        'AppSettingsCoordinator awaits all 7 preference setters with busy/mounted guards and surfaces failures',
        (t) async {
          t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
            platformChannel,
            (_) async => null,
          );
          t.binding.defaultBinaryMessenger.setMockStreamHandler(
            const EventChannel('keeva/ui/events'),
            MockStreamHandler.inline(onListen: (_, _) {}),
          );
          addTearDown(() {
            t.binding.defaultBinaryMessenger.setMockStreamHandler(
              const EventChannel('keeva/ui/events'),
              null,
            );
          });

          final host = EffectHost(
            const PlatformChannel(),
            observeSystemEvents: false,
          );
          addTearDown(host.dispose);
          final coordinator = AppSettingsCoordinator(host: host);
          var failures = 0;

          // Awaits in-flight preference setter and prevents concurrent duplicate writes.
          final pendingColor = Completer<bool>();
          api.prefSetterCompleter = pendingColor;
          final first = coordinator.changeColorStyle(
            ColorStyleView.emerald,
            onFailure: () => failures++,
          );
          expect(coordinator.isBusy, isTrue);
          await coordinator.changeAppearanceMode(
            AppearanceModeView.dark,
            onFailure: () => failures++,
          );
          expect(api.prefSetterCalls, ['colorStyle:emerald']);
          pendingColor.complete(false);
          await first;
          expect(coordinator.isBusy, isFalse);
          expect(failures, 1);

          // All remaining 6 async setters succeed when awaited and update snapshot.
          api.prefSetterCompleter = null;
          api.prefSetterCalls.clear();
          await coordinator.changeAppearanceMode(
            AppearanceModeView.dark,
            onFailure: () => failures++,
          );
          await coordinator.changeSurfaceMaterial(
            SurfaceMaterialView.standard,
            onFailure: () => failures++,
          );
          await coordinator.changeIconPack(
            IconPackView.solar,
            onFailure: () => failures++,
          );
          await coordinator.changeIdleTimeout(
            IdleTimeoutView.fifteenMinutes,
            onFailure: () => failures++,
          );
          await coordinator.changeLockOnScreenSleep(
            false,
            onFailure: () => failures++,
          );
          await coordinator.changeClipboardTimeout(
            ClipboardTimeoutView.oneMinute,
            onFailure: () => failures++,
          );
          expect(api.prefSetterCalls, [
            'appearanceMode:dark',
            'surfaceMaterial:standard',
            'iconPack:solar',
            'idleTimeout:fifteenMinutes',
            'lockOnScreenSleep:false',
            'clipboardTimeout:oneMinute',
          ]);
          expect(failures, 1);
          expect(
            coordinator.snapshot.projection.appearanceMode,
            AppearanceModeView.dark,
          );
          expect(
            coordinator.snapshot.projection.surfaceMaterial,
            SurfaceMaterialView.standard,
          );
          expect(coordinator.snapshot.projection.iconPack, IconPackView.solar);
          expect(
            coordinator.snapshot.projection.idleTimeout,
            IdleTimeoutView.fifteenMinutes,
          );
          expect(coordinator.snapshot.projection.lockOnScreenSleep, isFalse);
          expect(
            coordinator.snapshot.projection.clipboardTimeout,
            ClipboardTimeoutView.oneMinute,
          );

          // Thrown exception triggers onFailure (never swallowed) and resets busy.
          api.prefSetterError = StateError('disk full');
          await coordinator.changeColorStyle(
            ColorStyleView.berry,
            onFailure: () => failures++,
          );
          expect(failures, 2);
          expect(coordinator.isBusy, isFalse);

          // Disposing coordinator mid-flight prevents post-dispose crash/callbacks.
          api.prefSetterError = null;
          final unmountCompleter = Completer<bool>();
          api.prefSetterCompleter = unmountCompleter;
          final afterDispose = coordinator.changeColorStyle(
            ColorStyleView.violet,
            onFailure: () => failures++,
          );
          coordinator.dispose();
          unmountCompleter.complete(false);
          await afterDispose;
          expect(failures, 2);
        },
      );

      testWidgets(
        'AppSettingsPageState consumes SettingsProjectionView quickUnlock flags, exposes canRequestClose/hasUnsubmittedInput, and routes pop via SecondaryWindow close with static _closeSeq',
        (t) async {
          debugDefaultTargetPlatformOverride = TargetPlatform.android;
          addTearDown(() => debugDefaultTargetPlatformOverride = null);
          t.view.devicePixelRatio = 1;
          t.view.physicalSize = const Size(390, 844);
          addTearDown(t.view.reset);
          t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
            platformChannel,
            (_) async => null,
          );
          t.binding.defaultBinaryMessenger.setMockStreamHandler(
            const EventChannel('keeva/ui/events'),
            MockStreamHandler.inline(onListen: (_, _) {}),
          );
          addTearDown(() {
            t.binding.defaultBinaryMessenger.setMockStreamHandler(
              const EventChannel('keeva/ui/events'),
              null,
            );
          });

          // Core projects quickUnlockConfigured=true & canToggleQuickUnlock=false even though
          // AccessView.actions is empty and phase is unlocked -> proves UI uses Core projection directly.
          api.access = const AccessView(
            biometric: BiometricMethod.fingerprint,
            phase: AccessPhase.unlocked,
            target: VaultSummary(
              id: 'v-1',
              sourceKind: VaultSourceKindView.local,
              displayName: 'Synthetic Vault',
              fileName: 'synthetic.kdbx',
              directory: '/syn',
              readOnly: false,
              canRevealInFileManager: false,
            ),
            recent: [],
            actions: [],
            autoQuickUnlockReady: false,
          );
          api.settings = const SettingsProjectionView(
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
            quickUnlockConfigured: true,
            canToggleQuickUnlock: false,
          );

          final host = EffectHost(
            const PlatformChannel(),
            observeSystemEvents: false,
          );
          addTearDown(host.dispose);
          final pageKey = GlobalKey<AppSettingsPageState>();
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
                builder: (_) => AppSettingsPage(key: pageKey, host: host),
              ),
            ),
          );
          await t.pumpAndSettle();

          final pageState = pageKey.currentState!;
          expect(pageState.canRequestClose, isTrue);
          expect(pageState.hasUnsubmittedInput, isFalse);

          // Quick unlock switch obeys Core SettingsProjectionView directly.
          await t.tap(find.byKey(const Key('settings-category-security')));
          await t.pumpAndSettle();
          final quickSwitch = t.widget<KSwitchRow>(
            find.byKey(const Key('quick-unlock-switch')),
          );
          expect(quickSwitch.value, isTrue);
          expect(quickSwitch.onChanged, isNull);
          await t.tap(find.byKey(const Key('settings-back')));
          await t.pumpAndSettle();

          // Enter unsubmitted input in LibraryCredentialsForm and verify hasUnsubmittedInput propagates.
          await t.tap(find.byKey(const Key('settings-category-credentials')));
          await t.pumpAndSettle();
          await t.enterText(
            find.descendant(
              of: find.byKey(const Key('library-current-password')),
              matching: find.byType(EditableText),
            ),
            'synthetic-unsubmitted',
          );
          await t.pumpAndSettle();
          expect(pageState.hasUnsubmittedInput, isTrue);

          // Navigate back to categories list and attempt route leave via Core SecondaryWindow close.
          await t.tap(find.byKey(const Key('settings-back')));
          await t.pumpAndSettle();

          api.onRequestClose = (requestId, scope, unsubmitted) {
            expect(scope, CloseScopeView.secondaryWindow);
            expect(unsubmitted, isTrue);
            return const CloseReplyView.confirm(canSave: false);
          };
          api.onDecideClose = (requestId, decision) {
            return decision == CloseDecisionView.discard
                ? CloseReplyView.allow(result: _Phase1MockApi.emptyReply)
                : const CloseReplyView.cancel();
          };

          await t.tap(find.byKey(const Key('settings-return')));
          await t.pumpAndSettle();
          expect(find.byKey(const Key('close-confirmation')), findsOneWidget);
          await t.tap(find.text('继续编辑'));
          await t.pumpAndSettle();
          expect(find.byType(AppSettingsPage), findsOneWidget);

          await t.tap(find.byKey(const Key('settings-return')));
          await t.pumpAndSettle();
          await t.tap(find.text('放弃并关闭'));
          await t.pumpAndSettle();
          expect(find.byType(AppSettingsPage), findsNothing);
          final firstReqId = api.closeRequests.first.$1;
          final secondReqId = api.closeRequests.last.$1;
          expect(firstReqId, isNot(secondReqId));

          // Mount a second AppSettingsPage instance and verify _closeSeq keeps advancing (no duplicate requestId).
          final pageKey2 = GlobalKey<AppSettingsPageState>();
          unawaited(
            navKey.currentState!.push(
              MaterialPageRoute<void>(
                builder: (_) => AppSettingsPage(key: pageKey2, host: host),
              ),
            ),
          );
          await t.pumpAndSettle();
          api.onRequestClose = (requestId, scope, unsubmitted) =>
              CloseReplyView.allow(result: _Phase1MockApi.emptyReply);
          await t.tap(find.byKey(const Key('settings-return')));
          await t.pumpAndSettle();
          expect(api.closeRequests.last.$1, isNot(firstReqId));
          expect(api.closeRequests.last.$1, isNot(secondReqId));
          expect(find.byType(AppSettingsPage), findsNothing);
        },
      );

      test('DraftEditorController tracks only local UI state and delegates Core validation', () {
        const draft = DraftView(
          draftId: 'd-ctrl',
          revision: 'rev-0',
          groupId: 'root',
          glyph: EntryGlyphKindView.key,
          toneSlot: 0,
          fields: [],
          orderedFields: [
            DraftOrderedFieldView(
              name: 'Title',
              role: FieldRoleView.title,
              isRemoved: false,
              value: 'Initial',
              isProtected: false,
              isSecret: false,
              fixedName: true,
            ),
            DraftOrderedFieldView(
              name: 'CustomSecret',
              role: FieldRoleView.password,
              isRemoved: false,
              value: '',
              isProtected: true,
              isSecret: true,
              fixedName: false,
            ),
          ],
          tags: [],
          hasTotp: false,
          supportsTotp: true,
          attachments: [],
          dirty: false,
          canUndo: false,
          canRedo: false,
          availableStandardFields: [],
          removedFields: [],
        );
        final controller = DraftEditorController(
          session: 's-ctrl',
          initialDraft: draft,
        );
        addTearDown(controller.dispose);

        expect(controller.hasUnsubmittedInput, isFalse);
        expect(controller.hasDirtyOrUnaccepted, isFalse);
        expect(controller.nextOperation(), BigInt.one);
        expect(controller.nextEditGroup(), BigInt.one);

        controller.setLocalInput('title-key', true);
        expect(controller.hasUnsubmittedInput, isTrue);
        expect(controller.hasDirtyOrUnaccepted, isTrue);

        api.nextDraftUpdate = DraftView(
          draftId: 'd-ctrl',
          revision: 'rev-1',
          groupId: 'root',
          glyph: EntryGlyphKindView.key,
          toneSlot: 0,
          fields: [],
          orderedFields: draft.orderedFields,
          tags: [],
          hasTotp: false,
          supportsTotp: true,
          attachments: [],
          dirty: true,
          canUndo: true,
          canRedo: false,
          availableStandardFields: [],
          removedFields: [],
        );
        final pwIdentity = controller.identityForField('CustomSecret');
        controller.setLocalInput((pwIdentity, false), true);
        expect(controller.fillPassword(BigInt.from(42)), isTrue);
        expect(api.filledPasswords.single.$4, BigInt.from(42));
        expect(
          controller.hasUnsubmittedInput,
          isTrue,
        ); // title-key still unaccepted
        controller.setLocalInput('title-key', false);
        expect(controller.hasUnsubmittedInput, isFalse);
        expect(controller.hasDirtyOrUnaccepted, isTrue);
      });

      testWidgets(
        'AppSettingsCoordinator reflects DiagnosticStatus canExport/canClear and DiagnosticsSettings surfaces clear errors without swallowing',
        (t) async {
          api.diagnostics = const DiagnosticStatusView(
            enabled: true,
            hasLogs: true,
            clearing: false,
            exportInProgress: false,
            canExport: false,
            canClear: true,
          );
          final host = EffectHost(
            const PlatformChannel(),
            observeSystemEvents: false,
          );
          addTearDown(host.dispose);
          final coordinator = AppSettingsCoordinator(host: host);
          addTearDown(coordinator.dispose);
          expect(coordinator.snapshot.diagnostics.canExport, isFalse);
          expect(coordinator.snapshot.diagnostics.canClear, isTrue);

          api.clearDiagnosticError = DiagnosticClearErrorView.busy;
          await t.pumpWidget(
            MaterialApp(
              theme: keevaTheme(brightness: Brightness.light),
              home: Scaffold(
                body: SingleChildScrollView(
                  child: DiagnosticsSettings(host: host, onBusyChanged: (_) {}),
                ),
              ),
            ),
          );
          await t.pumpAndSettle();
          await t.tap(find.byKey(const Key('diagnostics-clear')));
          await t.pumpAndSettle();
          await t.tap(
            find.descendant(
              of: find.byType(KConfirmation),
              matching: find.text('清除日志'),
            ),
          );
          await t.pumpAndSettle();
          expect(find.text('正在处理日志，请稍后重试'), findsOneWidget);
        },
      );

      testWidgets(
        'WorkspaceDraftEditor does not invoke onHistoryChanged synchronously during build',
        (t) async {
          const initialDraft = DraftView(
            draftId: 'draft-history',
            revision: 'rev-0',
            groupId: 'root',
            glyph: EntryGlyphKindView.key,
            toneSlot: 0,
            fields: [
              DraftFieldView(
                name: 'Title',
                role: FieldRoleView.title,
                value: 'Synthetic',
                isProtected: false,
                isSecret: false,
                fixedName: true,
              ),
            ],
            orderedFields: [
              DraftOrderedFieldView(
                name: 'Title',
                role: FieldRoleView.title,
                isRemoved: false,
                value: 'Synthetic',
                isProtected: false,
                isSecret: false,
                fixedName: true,
              ),
            ],
            tags: [],
            hasTotp: false,
            supportsTotp: true,
            attachments: [],
            dirty: false,
            canUndo: false,
            canRedo: false,
            availableStandardFields: [],
            removedFields: [],
          );
          final host = EffectHost(
            const PlatformChannel(),
            observeSystemEvents: false,
          );
          addTearDown(host.dispose);
          var historyTicks = 0;

          await t.pumpWidget(
            MaterialApp(
              theme: keevaTheme(brightness: Brightness.light),
              home: Scaffold(
                body: StatefulBuilder(
                  builder: (context, setParentState) => WorkspaceDraftEditor(
                    session: 's-1',
                    host: host,
                    draft: initialDraft,
                    tags: const [],
                    compact: false,
                    single: false,
                    onClose: (_, {restoreFocus = true}) {},
                    onOpenGenerator: (_) {},
                    onSave: (_) async {},
                    onReloadLatest: () {},
                    onHistoryChanged: () =>
                        setParentState(() => historyTicks++),
                  ),
                ),
              ),
            ),
          );
          await t.pumpAndSettle();
          expect(t.takeException(), isNull);
          expect(historyTicks, greaterThan(0));

          final settledTicks = historyTicks;
          // Opening custom field (modal state change) notifies onHistoryChanged outside build.
          await t.tap(find.byKey(const Key('workspace-draft-add-field')));
          await t.pumpAndSettle();
          expect(historyTicks, greaterThan(settledTicks));
        },
      );
    },
  );
}
