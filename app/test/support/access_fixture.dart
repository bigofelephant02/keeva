import 'dart:async';

import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart'
    show PlatformInt64, PlatformInt64Util;
// Synthetic view and replies for page tests. Rust flow tests own file and KDBX behavior.
import 'package:keeva/src/rust/api/access.dart';
import 'package:keeva/src/rust/api/autofill.dart';
import 'package:keeva/src/rust/api/close.dart';
import 'package:keeva/src/rust/api/diagnostics.dart';
import 'package:keeva/src/rust/api/menu.dart';
import 'package:keeva/src/rust/api/passkey.dart';
import 'package:keeva/src/rust/api/remote.dart';
import 'package:keeva/src/rust/api/session_views.dart';
import 'package:keeva/src/rust/api/vault.dart';
import 'package:keeva/src/rust/api/workspace_save.dart';
import 'package:keeva/src/rust/frb_generated.dart';

import 'workspace_fixture.dart';

const unchanged = ReplyView(changed: false, effects: [], events: []);
const changed = ReplyView(changed: true, effects: [], events: []);

class AccessFixture with WorkspaceFixtureResponses implements RustLibApi {
  @override
  AutofillView crateApiAutofillAutofillView() => const AutofillView(
    enabled: false,
    listening: false,
    busy: false,
    clientIds: [],
  );

  @override
  Future<ReplyView> crateApiAutofillAutofillSetEnabled({
    required bool enabled,
  }) async => unchanged;

  @override
  Future<ReplyView> crateApiAutofillAutofillRevokeClient({
    required String id,
  }) async => unchanged;

  @override
  DiagnosticStatusView crateApiDiagnosticsDiagnosticStatus() =>
      const DiagnosticStatusView(
        enabled: false,
        hasLogs: false,
        clearing: false,
        exportInProgress: false,
        canExport: false,
        canClear: false,
      );

  @override
  Future<bool> crateApiDiagnosticsSetDiagnosticLoggingEnabled({
    required bool enabled,
  }) async => true;

  @override
  Future<void> crateApiDiagnosticsClearDiagnosticLogs() async {}

  @override
  ReplyView crateApiDiagnosticsExportDiagnosticLogs() => unchanged;

  @override
  WebPasskeyCreateView? crateApiPasskeyAutofillWebPasskeyCreateView() => null;

  // Web TOTP bind: tests supply the Rust projection. Phase, gate and match
  // rules stay in Rust. The mock only records the submitted intents.
  WebTotpBindView? webTotpBind;
  final webTotpConfirmations = <WebTotpBindConfirmInput>[];
  final webTotpCancels = <String>[];
  final webTotpDismisses = <String>[];
  final webTotpReadbackRetries = <({String session, String bindId})>[];
  ReplyView Function(WebTotpBindConfirmInput)? webTotpConfirm;
  ReplyView Function(String session, String bindId)? webTotpReadbackRetry;

  void resetWebTotp() {
    webTotpBind = null;
    webTotpConfirmations.clear();
    webTotpCancels.clear();
    webTotpDismisses.clear();
    webTotpReadbackRetries.clear();
    webTotpConfirm = null;
    webTotpReadbackRetry = null;
  }

  @override
  WebTotpBindView? crateApiAutofillAutofillWebTotpBindView() => webTotpBind;

  @override
  bool crateApiAutofillAutofillCanSaveWebTotpBind({
    required WebTotpBindConfirmInput input,
  }) {
    final view = webTotpBind;
    if (view == null ||
        view.bindId != input.bindId ||
        view.phase is! WebTotpBindPhaseView_PendingConfirm ||
        !view.canSave) {
      return false;
    }
    if (view.validUntilMs case final until?
        when until.toInt() <= DateTime.now().millisecondsSinceEpoch) {
      return false;
    }
    switch (input.target) {
      case WebTotpBindTargetInput_Existing(:final entryId):
        final entry = view.entries
            .where((e) => e.entryId == entryId)
            .firstOrNull;
        if (entry == null) return false;
        if ((view.crossSiteIframe || entry.requiresCrossSiteConfirm) &&
            !input.crossSiteConfirmed) {
          return false;
        }
        if (entry.requiresOverwriteConfirm && !input.overwriteConfirmed) {
          return false;
        }
        return true;
      case WebTotpBindTargetInput_NewLogin(:final title, :final url):
        if (title.trim().isEmpty || url.trim().isEmpty) return false;
        if (view.crossSiteIframe && !input.crossSiteConfirmed) return false;
        return true;
    }
  }

  @override
  ReplyView crateApiAutofillAutofillConfirmWebTotpBind({
    required WebTotpBindConfirmInput input,
  }) {
    webTotpConfirmations.add(input);
    return webTotpConfirm?.call(input) ?? changed;
  }

  @override
  ReplyView crateApiAutofillAutofillCancelWebTotpBind({
    required String bindId,
  }) {
    webTotpCancels.add(bindId);
    return changed;
  }

  @override
  ReplyView crateApiAutofillAutofillDismissWebTotpBind({
    required String bindId,
  }) {
    webTotpDismisses.add(bindId);
    return changed;
  }

  @override
  ReplyView crateApiWorkspaceSaveWorkspaceRetryWebTotpReadback({
    required String session,
    required String bindId,
  }) {
    webTotpReadbackRetries.add((session: session, bindId: bindId));
    return webTotpReadbackRetry?.call(session, bindId) ?? changed;
  }

  int appearanceSyncs = 0;

  @override
  ReplyView crateApiAutofillAutofillSyncAppearance() {
    appearanceSyncs++;
    return unchanged;
  }

  // Tests supply the Rust projection and resolution independently. Keep all
  // command policy, history selection and stale-reference checks in Rust.
  List<BoundMenuItemView> menuItems = const [];
  final menuContexts = <MenuContextView>[];
  final menuExecutions = <({String reference, MenuContextView context})>[];
  final menuResults = <String, MenuResultView Function()>{};

  void resetMenu() {
    menuItems = const [];
    menuContexts.clear();
    menuExecutions.clear();
    menuResults.clear();
  }

  @override
  MenuSnapshotView crateApiMenuMenuSnapshot({
    required MenuContextView context,
  }) {
    menuContexts.add(context);
    return MenuSnapshotView(items: menuItems, reply: unchanged);
  }

  @override
  MenuResultView crateApiMenuMenuExecute({
    required String reference,
    required MenuContextView context,
  }) {
    menuExecutions.add((reference: reference, context: context));
    return menuResults[reference]?.call() ??
        const MenuResultView(reply: unchanged);
  }

  List<VaultSummary> recent = const [];
  VaultSummary? target;
  AccessPhase phase = AccessPhase.welcome;
  BiometricMethod? biometric = BiometricMethod.touchId;
  AccessIssue? issue;
  final intents = <AccessIntent>[];
  final accessTimes = <BigInt>[];
  final drops = <String>[];
  final created = <(String, String)>[];
  final createRequests = <({String name, bool generateKeyFile})>[];
  final createDestinations = <CreateDestinationView>[];
  FutureOr<ReplyView> Function(String name, CreateDestinationView destination)?
  remoteCreateReply;
  CreateValidationErrorView? nextCreateValidationError;
  String? _pendingCreateName;
  SaveBlockKindView? saveBlock;
  final reloaded = <String>[];

  final systemReports = <SystemEventView>[];
  bool hang = false;
  bool quick = false;
  bool paused = false;
  int reschedules = 0;
  OpenErrorView? unlockError = OpenErrorView.wrongPassword;
  ColorStyleView settingsStyle = ColorStyleView.ocean;
  AppearanceModeView settingsMode = AppearanceModeView.system;
  SurfaceMaterialView settingsMaterial = SurfaceMaterialView.liquid;
  IconPackView settingsPack = IconPackView.mingcute;
  bool dropboxEnabled = false;
  bool hasBuiltinDropboxAppKey = false;
  String customDropboxAppKey = '';
  bool canChangeDropboxAppKey = true;
  List<AccessIntentKind> recovery = [AccessIntentKind.retry];
  int _serial = 0;

  List<String> submitted(AccessIntentKind kind) => [
    for (final i in intents)
      if (i.kind == kind) i.id!,
  ];

  set startup(String? id) {
    target = recent.where((v) => v.id == id).firstOrNull;
    phase = target == null ? AccessPhase.welcome : AccessPhase.locked;
    issue = null;
    paused = false;
  }

  // A bridge projection, not a second implementation of the strength estimator.
  int strengthScore = 2;

  @override
  StrengthView crateApiVaultPasswordStrength({required String password}) =>
      StrengthView(score: strengthScore, guessesLog10: 0);

  AccessRecoveryView? _buildRecoveryView(VaultSummary vault, bool interactive) {
    final reason = vault.unavailableReason;
    if (reason == null) return null;
    RecoveryActionKindView? mapKind(AccessIntentKind kind) => switch (kind) {
      AccessIntentKind.retry => const RecoveryActionKindView.retry(),
      AccessIntentKind.reauthorize => switch (vault.sourceKind) {
        VaultSourceKindView.local =>
          const RecoveryActionKindView.pickOriginalFile(),
        VaultSourceKindView.dropbox =>
          const RecoveryActionKindView.reauthorizeDropbox(),
        VaultSourceKindView.webDav => RecoveryActionKindView.reauthorizeWebDav(
          connectionId: vault.connectionId ?? '',
        ),
      },
      AccessIntentKind.openOfflineCache =>
        const RecoveryActionKindView.openOfflineCache(),
      AccessIntentKind.openFile => const RecoveryActionKindView.chooseAnother(),
      _ => null,
    };
    final includeChooseAnother =
        !(vault.sourceKind == VaultSourceKindView.local &&
            reason == UnavailableReasonView.permissionDenied) &&
        !recovery.contains(AccessIntentKind.openFile);
    final kinds = <(AccessIntentKind, RecoveryActionKindView)>[
      for (final kind in recovery)
        if (mapKind(kind) case final mapped?) (kind, mapped),
      if (includeChooseAnother)
        (
          AccessIntentKind.openFile,
          const RecoveryActionKindView.chooseAnother(),
        ),
    ];
    return AccessRecoveryView(
      reason: reason,
      actions: [
        for (var i = 0; i < kinds.length; i++)
          RecoveryActionView(
            kind: kinds[i].$2,
            id: kinds[i].$1 == AccessIntentKind.openFile ? null : vault.id,
            enabled: interactive,
            isPrimary: i == 0,
          ),
      ],
    );
  }

  bool autoQuickUnlockReady = false;
  final visibilityReports = <(WindowVisibilityView, bool)>[];
  int autoQuickUnlockInputReports = 0;
  int autoQuickUnlockAutofillArms = 0;
  final autoQuickUnlockTries = <UnlockPresentationView>[];
  ReplyView Function(WindowVisibilityView visibility, bool pageUnobstructed)?
  onReportWindowVisibility;
  ReplyView Function()? onReportAutoQuickUnlockInput;
  ReplyView Function()? onArmAutoQuickUnlockForAutofill;
  FutureOr<ReplyView> Function(UnlockPresentationView presentation)?
  onTryAutoQuickUnlock;

  @override
  ReplyView crateApiAccessReportWindowVisibility({
    required WindowVisibilityView visibility,
    required bool pageUnobstructed,
  }) {
    visibilityReports.add((visibility, pageUnobstructed));
    return onReportWindowVisibility?.call(visibility, pageUnobstructed) ??
        const ReplyView(changed: false, effects: [], events: []);
  }

  @override
  ReplyView crateApiAccessReportAutoQuickUnlockInput() {
    autoQuickUnlockInputReports++;
    return onReportAutoQuickUnlockInput?.call() ??
        const ReplyView(changed: false, effects: [], events: []);
  }

  @override
  ReplyView crateApiAccessArmAutoQuickUnlockForAutofill() {
    autoQuickUnlockAutofillArms++;
    return onArmAutoQuickUnlockForAutofill?.call() ??
        const ReplyView(changed: false, effects: [], events: []);
  }

  @override
  Future<ReplyView> crateApiAccessTryAutoQuickUnlock({
    required UnlockPresentationView presentation,
  }) async {
    autoQuickUnlockTries.add(presentation);
    return await onTryAutoQuickUnlock?.call(presentation) ??
        const ReplyView(changed: false, effects: [], events: []);
  }

  @override
  AccessView crateApiAccessAccessView() {
    final vault = target;
    final unavailable = vault?.unavailableReason != null;
    final interactive =
        phase == AccessPhase.locked || phase == AccessPhase.welcome;
    return AccessView(
      phase: phase,
      target: vault,
      recent: recent,
      recovery: vault != null && unavailable
          ? _buildRecoveryView(vault, interactive)
          : null,
      issue: issue,
      biometric: biometric,
      autoQuickUnlockReady: autoQuickUnlockReady,
      actions: [
        AccessAction(kind: AccessIntentKind.openFile, enabled: interactive),
        for (final row in recent)
          for (final kind in [
            AccessIntentKind.selectRecent,
            AccessIntentKind.revealRecent,
            AccessIntentKind.forgetRecent,
          ])
            AccessAction(kind: kind, id: row.id, enabled: interactive),
        if (vault != null) ...[
          AccessAction(
            kind: AccessIntentKind.unlockWithPassword,
            id: vault.id,
            enabled: interactive && !unavailable,
          ),
          if (quick)
            AccessAction(
              kind: AccessIntentKind.quickUnlock,
              id: vault.id,
              enabled: interactive && !unavailable && !paused,
            ),
          AccessAction(
            kind: AccessIntentKind.chooseKeyFile,
            id: vault.id,
            enabled: interactive && !unavailable,
          ),
          if (vault.keyFileName != null)
            AccessAction(
              kind: AccessIntentKind.clearKeyFile,
              id: vault.id,
              enabled: interactive,
            ),
          if (unavailable)
            for (final kind in recovery)
              AccessAction(kind: kind, id: vault.id, enabled: interactive),
        ],
      ],
    );
  }

  void fail(
    AccessIssueKind kind, {
    OpenErrorView? error,
    QuickUnlockErrorView? quickError,
  }) {
    issue = AccessIssue(
      kind: kind,
      id: target?.id,
      serial: BigInt.from(++_serial),
      openError: error,
      quickError: quickError,
    );
  }

  @override
  Future<ReplyView> crateApiAccessSubmitAccessAt({
    required AccessIntent intent,
    required BigInt nowMs,
  }) async {
    accessTimes.add(nowMs);
    // Record the target and kind only. An assertion failure must not print credentials.
    intents.add(AccessIntent(kind: intent.kind, id: intent.id));
    switch (intent.kind) {
      case AccessIntentKind.quickUnlock:
        phase = AccessPhase.unlocking;
      case AccessIntentKind.selectRecent:
        startup = intent.id;
      case AccessIntentKind.forgetRecent:
        recent = recent.where((v) => v.id != intent.id).toList();
        if (target?.id == intent.id) startup = recent.firstOrNull?.id;
      case AccessIntentKind.unlockWithPassword:
        if (hang) {
          phase = AccessPhase.unlocking;
        } else if (intent.secret?.isEmpty ?? true) {
          fail(AccessIssueKind.password, error: OpenErrorView.emptyPassword);
        } else if (unlockError == OpenErrorView.notFound ||
            unlockError == OpenErrorView.permissionDenied) {
          fail(AccessIssueKind.unavailable, error: unlockError);
        } else if (unlockError != null) {
          fail(AccessIssueKind.password, error: unlockError);
        }
      case AccessIntentKind.openFile:
        fail(AccessIssueKind.open, error: OpenErrorView.permissionDenied);
      default:
        break;
    }
    return changed;
  }

  @override
  ReplyView crateApiAccessFileDropped({
    required String handle,
    DropContextView? context,
  }) {
    drops.add(handle);
    return unchanged;
  }

  @override
  Future<ReplyView> crateApiAccessSetQuickUnlock({
    required String id,
    required bool enabled,
    required BigInt nowMs,
  }) async {
    quick = enabled;
    return changed;
  }

  @override
  SettingsProjectionView crateApiVaultSettingsProjection() {
    final custom = customDropboxAppKey.trim();
    final enabled =
        dropboxEnabled || hasBuiltinDropboxAppKey || custom.isNotEmpty;
    return SettingsProjectionView(
      colorStyle: settingsStyle,
      appearanceMode: settingsMode,
      surfaceMaterial: settingsMaterial,
      iconPack: settingsPack,
      idleTimeout: IdleTimeoutView.fiveMinutes,
      lockOnScreenSleep: true,
      clipboardTimeout: ClipboardTimeoutView.thirtySeconds,
      diagnosticLoggingEnabled: false,
      dropboxEnabled: enabled,
      hasBuiltinDropboxAppKey: hasBuiltinDropboxAppKey,
      customDropboxAppKey: custom.isEmpty ? null : custom,
      canChangeDropboxAppKey: canChangeDropboxAppKey,
      dropboxAppKeyBlockReason: canChangeDropboxAppKey
          ? null
          : DropboxAppKeyBlockReasonView.activeDropboxVault,
      canResetDropboxAppKey: canChangeDropboxAppKey && custom.isNotEmpty,
      quickUnlockConfigured: quick,
      canToggleQuickUnlock:
          !paused &&
          (quick || (phase == AccessPhase.unlocked && biometric != null)),
    );
  }

  @override
  Future<ReplyView> crateApiVaultSetCustomDropboxAppKey({
    String? appKey,
  }) async {
    final trimmed = appKey?.trim() ?? '';
    customDropboxAppKey = trimmed;
    dropboxEnabled = hasBuiltinDropboxAppKey || customDropboxAppKey.isNotEmpty;
    return changed;
  }

  @override
  Future<bool> crateApiVaultSetColorStyle({
    required ColorStyleView style,
  }) async {
    settingsStyle = style;
    return true;
  }

  @override
  Future<bool> crateApiVaultSetAppearanceMode({
    required AppearanceModeView mode,
  }) async {
    settingsMode = mode;
    return true;
  }

  @override
  Future<bool> crateApiVaultSetSurfaceMaterial({
    required SurfaceMaterialView material,
  }) async {
    settingsMaterial = material;
    return true;
  }

  @override
  Future<bool> crateApiVaultSetIconPack({required IconPackView pack}) async {
    settingsPack = pack;
    return true;
  }

  @override
  Future<bool> crateApiVaultSetIdleTimeout({
    required IdleTimeoutView timeout,
  }) async => true;

  @override
  Future<bool> crateApiVaultSetLockOnScreenSleep({
    required bool enabled,
  }) async => true;

  @override
  Future<bool> crateApiVaultSetClipboardTimeout({
    required ClipboardTimeoutView timeout,
  }) async => true;

  @override
  List<ConnectionSummaryView> crateApiRemoteListConnections() => const [];

  @override
  ReplyView crateApiVaultRescheduleSettingsTimers() {
    reschedules++;
    return unchanged;
  }

  @override
  ReplyView crateApiSessionReportSystemEvent({required SystemEventView event}) {
    systemReports.add(event);
    return unchanged;
  }

  @override
  ReplyView crateApiSessionLock() {
    phase = AccessPhase.locked;
    return const ReplyView(
      changed: true,
      effects: [],
      events: [EventView.locked(reason: LockReasonView.manual)],
    );
  }

  @override
  ReplyView crateApiSessionReportActivity({required BigInt nowMs}) => unchanged;

  final activeCloseRequests = <String>{};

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
    return const CloseReplyView.allow(reply: unchanged);
  }

  @override
  CloseReplyView crateApiCloseDecideClose({
    required String requestId,
    required CloseDecisionView decision,
  }) {
    activeCloseRequests.remove(requestId);
    return switch (decision) {
      CloseDecisionView.continueEditing => const CloseReplyView.cancel(),
      CloseDecisionView.discard ||
      CloseDecisionView.save => const CloseReplyView.allow(reply: unchanged),
    };
  }

  @override
  LibrarySettingsView crateApiWorkspaceSaveWorkspaceLibrarySettings({
    required String session,
  }) => LibrarySettingsView(
    name: target?.displayName,
    historyEnabled: true,
    historyMaxItems: 10,
    historyMaxSize: 6 * 1024 * 1024,
    recycleEnabled: true,
  );

  @override
  void crateApiWorkspaceSaveWorkspaceValidateCredentials({
    required String session,
    required CredentialChangeView change,
  }) {}

  @override
  SaveBlockKindView? crateApiWorkspaceSaveSaveBlockKind() => saveBlock;

  @override
  ReplyView crateApiWorkspaceSaveWorkspaceReloadAfterSaveBlock({
    required String session,
  }) {
    reloaded.add(session);
    saveBlock = null;
    return crateApiSessionLock();
  }

  @override
  Future<ReplyView> crateApiSessionCreateVaultValidated({
    required String name,
    required String master,
    required String confirmation,
    required bool generateKeyFile,
    required CreateDestinationView destination,
  }) async {
    if (nextCreateValidationError case final error?) {
      nextCreateValidationError = null;
      throw error;
    }
    if (name.trim().isEmpty) {
      throw CreateValidationErrorView.emptyName;
    }
    if (master.isEmpty) {
      throw CreateValidationErrorView.emptyPassword;
    }
    if (master != confirmation) {
      throw CreateValidationErrorView.passwordConfirmationMismatch;
    }
    final normalizedDestination = switch (destination) {
      CreateDestinationView_Local() => destination,
      CreateDestinationView_Remote(:final connectionId, :final folderPath) =>
        CreateDestinationView.remote(
          connectionId: connectionId,
          folderPath: folderPath.trim().isEmpty ? '/' : folderPath,
        ),
    };
    final trimmedName = name.trim();
    createDestinations.add(normalizedDestination);
    if (normalizedDestination is CreateDestinationView_Local) {
      createRequests.add((name: trimmedName, generateKeyFile: generateKeyFile));
      _pendingCreateName = trimmedName;
      return ReplyView(
        changed: false,
        events: const [],
        effects: [
          EffectView.pickSaveFile(
            token: BigInt.one,
            suggestedName: '$trimmedName.kdbx',
            extensions: const ['kdbx'],
          ),
        ],
      );
    }
    createRequests.add((name: trimmedName, generateKeyFile: generateKeyFile));
    if (remoteCreateReply != null) {
      return await remoteCreateReply!(trimmedName, normalizedDestination);
    }
    return const ReplyView(
      changed: true,
      effects: [],
      events: [EventView.created()],
    );
  }

  @override
  Future<ReplyView> crateApiSessionRunHttpTask({
    required BigInt token,
    required BigInt nowMs,
  }) async => unchanged;

  @override
  Future<ReplyView> crateApiSessionReportEffect({
    required OutcomeInput outcome,
    required BigInt nowMs,
  }) async {
    if (outcome is! OutcomeInput_SaveFilePicked) return unchanged;
    final name = _pendingCreateName;
    _pendingCreateName = null;
    final grant = outcome.grant;
    if (grant == null || name == null) return unchanged;
    created.add((grant.token, name));
    final row = VaultSummary(
      sourceKind: VaultSourceKindView.local,
      id: 'created',
      displayName: name,
      fileName: 'New.kdbx',
      directory: '/synthetic',
      readOnly: false,
      canRevealInFileManager: true,
    );
    recent = [...recent, row];
    startup = row.id;
    return const ReplyView(
      changed: true,
      effects: [],
      events: [EventView.created()],
    );
  }

  @override
  Future<ReplyView> crateApiAutofillAutofillLocalMessage({
    required String connectionId,
    required List<int> bytes,
    required BigInt nowMs,
  }) async => unchanged;

  SystemAutofillQueryResultView Function(SystemAutofillQueryView query)?
  onSystemAutofillQuery;
  final systemAutofillQueries = <SystemAutofillQueryView>[];

  @override
  String crateApiVaultDropboxRedirectUri() => 'keeva://auth/dropbox';

  @override
  ReplyView crateApiVaultCopyDropboxRedirectUri() => unchanged;

  @override
  String crateApiWorkspaceSaveFormatHistoryCount({PlatformInt64? count}) {
    if (count == null || count <= 0) return '';
    return count.toString();
  }

  @override
  PlatformInt64 crateApiWorkspaceSaveParseHistoryCount({
    required String input,
  }) {
    final parsed = int.tryParse(input.trim());
    if (parsed == null || parsed <= 0) {
      throw DraftSaveIssueView.invalidHistoryLimit;
    }
    return PlatformInt64Util.from(parsed);
  }

  @override
  String crateApiWorkspaceSaveFormatHistorySizeMib({
    required PlatformInt64 bytes,
  }) {
    final v = BigInt.from(bytes.toInt());
    if (v <= BigInt.zero) return '';
    final mib = BigInt.from(1024 * 1024);
    final whole = v ~/ mib;
    final rem = v % mib;
    if (rem == BigInt.zero) return whole.toString();
    final frac = (rem * BigInt.from(5).pow(20))
        .toString()
        .padLeft(20, '0')
        .replaceFirst(RegExp(r'0+$'), '');
    return '$whole.$frac';
  }

  @override
  PlatformInt64 crateApiWorkspaceSaveParseHistorySizeMib({
    required String text,
  }) {
    final trimmed = text.trim();
    final match = RegExp(r'^[+]?([0-9]*)(?:\.([0-9]*))?(?:[eE]([+-]?[0-9]+))?$')
        .firstMatch(trimmed);
    if (match == null) throw DraftSaveIssueView.invalidHistoryLimit;
    final whole = match[1]!;
    final frac = match[2] ?? '';
    if (whole.isEmpty && frac.isEmpty) {
      throw DraftSaveIssueView.invalidHistoryLimit;
    }
    final digits = '$whole$frac'.replaceFirst(RegExp(r'^0+'), '');
    if (digits.isEmpty) throw DraftSaveIssueView.invalidHistoryLimit;
    final exp = BigInt.parse(match[3] ?? '0');
    final pos = BigInt.from(digits.length - frac.length) + exp;
    if (pos > BigInt.from(13) || pos < BigInt.from(-6)) {
      throw DraftSaveIssueView.invalidHistoryLimit;
    }
    final scale = digits.length - pos.toInt();
    final bytes = BigInt.parse(digits) * BigInt.from(1024 * 1024);
    final ten = BigInt.from(10);
    final rounded = scale > 0
        ? (bytes + (ten.pow(scale) >> 1)) ~/ ten.pow(scale)
        : bytes * ten.pow(-scale);
    final max = (BigInt.one << 63) - BigInt.one;
    if (rounded < BigInt.one || rounded > max) {
      throw DraftSaveIssueView.invalidHistoryLimit;
    }
    return PlatformInt64Util.from(rounded.toInt());
  }

  @override
  SystemAutofillQueryResultView crateApiAutofillSystemAutofillQuery({
    required SystemAutofillQueryView query,
    required BigInt nowMs,
  }) {
    systemAutofillQueries.add(query);
    if (onSystemAutofillQuery case final cb?) return cb(query);
    return const SystemAutofillQueryResultView.locked(hasTargetVault: false);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
