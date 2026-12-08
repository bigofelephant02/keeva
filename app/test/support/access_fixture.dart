import 'dart:async';

import 'package:keelune/src/rust/api/remote.dart';
// Synthetic view and replies for page tests. Rust flow tests own file and KDBX behavior.
import 'package:keelune/src/rust/api/access.dart';
import 'package:keelune/src/rust/api/autofill.dart';
import 'package:keelune/src/rust/api/diagnostics.dart';
import 'package:keelune/src/rust/api/menu.dart';
import 'package:keelune/src/rust/api/session.dart';
import 'package:keelune/src/rust/api/vault.dart';
import 'package:keelune/src/rust/api/workspace_save.dart';
import 'package:keelune/src/rust/frb_generated.dart';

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
  DiagnosticStatusView crateApiDiagnosticsDiagnosticStatus() =>
      const DiagnosticStatusView(
        enabled: false,
        hasLogs: false,
        clearing: false,
        exportInProgress: false,
      );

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
      issue: issue,
      biometric: biometric,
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
  AppSettingsView crateApiVaultAppSettings() => AppSettingsView(
    colorStyle: settingsStyle,
    appearanceMode: settingsMode,
    surfaceMaterial: settingsMaterial,
    iconPack: settingsPack,
    idleTimeout: IdleTimeoutView.fiveMinutes,
    lockOnScreenSleep: true,
    clipboardTimeout: ClipboardTimeoutView.thirtySeconds,
    dropboxEnabled:
        dropboxEnabled ||
        hasBuiltinDropboxAppKey ||
        customDropboxAppKey.trim().isNotEmpty,
    hasBuiltinDropboxAppKey: hasBuiltinDropboxAppKey,
    customDropboxAppKey: customDropboxAppKey,
    canChangeDropboxAppKey: canChangeDropboxAppKey,
  );

  @override
  ReplyView crateApiVaultSetCustomDropboxAppKey({String? appKey}) {
    final trimmed = appKey?.trim() ?? '';
    customDropboxAppKey = trimmed;
    dropboxEnabled = hasBuiltinDropboxAppKey || customDropboxAppKey.isNotEmpty;
    return changed;
  }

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
  Future<ReplyView> crateApiSessionCreateVault({
    required String name,
    required String master,
    required bool generateKeyFile,
  }) async {
    createRequests.add((name: name, generateKeyFile: generateKeyFile));
    _pendingCreateName = name;
    return ReplyView(
      changed: false,
      events: const [],
      effects: [
        EffectView.pickSaveFile(
          token: BigInt.one,
          suggestedName: '$name.kdbx',
          extensions: const ['kdbx'],
        ),
      ],
    );
  }

  @override
  Future<ReplyView> crateApiSessionCreateVaultAt({
    required String name,
    required String master,
    required bool generateKeyFile,
    required CreateDestinationView destination,
  }) async {
    createDestinations.add(destination);
    if (destination is CreateDestinationView_Local) {
      return crateApiSessionCreateVault(
        name: name,
        master: master,
        generateKeyFile: generateKeyFile,
      );
    }
    createRequests.add((name: name, generateKeyFile: generateKeyFile));
    if (remoteCreateReply != null) {
      return await remoteCreateReply!(name, destination);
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

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
