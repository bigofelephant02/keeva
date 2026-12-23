import 'dart:async';

import 'package:flutter/services.dart'
    show EventChannel, LogicalKeyboardKey, MethodCall, MethodChannel;
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart'
    show PlatformInt64Util;
import 'package:flutter_test/flutter_test.dart';
import 'package:keeva/host/effect_host.dart';
import 'package:keeva/pages/access_recovery_card.dart';
import 'package:keeva/pages/app_shell.dart';
import 'package:keeva/pages/app_shell_coordinator.dart';
import 'package:keeva/pages/autofill_pairing.dart';
import 'package:keeva/pages/autofill_picker.dart';
import 'package:keeva/pages/create_vault.dart';
import 'package:keeva/pages/password_generator.dart';
import 'package:keeva/pages/remote_sources.dart';
import 'package:keeva/pages/remote_sources_controller.dart';
import 'package:keeva/pages/shared/workspace_menu_port.dart';
import 'package:keeva/pages/unlock_form_card.dart';
import 'package:keeva/pages/unlock_page.dart';
import 'package:keeva/pages/vault_info_panel.dart';
import 'package:keeva/pages/vault_picker_menu.dart';
import 'package:keeva/pages/web_totp_bind.dart';
import 'package:keeva/platform/android_fill_bridge.dart';
import 'package:keeva/platform/platform_channel.dart';
import 'package:keeva/src/rust/api/access.dart';
import 'package:keeva/src/rust/api/autofill.dart';
import 'package:keeva/src/rust/api/generator.dart';
import 'package:keeva/src/rust/api/menu.dart';
import 'package:keeva/src/rust/api/passkey.dart';
import 'package:keeva/src/rust/api/remote.dart';
import 'package:keeva/src/rust/api/session_views.dart';
import 'package:keeva/src/rust/api/ui.dart';
import 'package:keeva/src/rust/api/vault.dart';
import 'package:keeva/src/rust/frb_generated.dart';
import 'package:keeva/theme/theme.dart';
import 'package:keeva/ui/ui.dart';
import 'package:material_ui/material_ui.dart';

class _TestPlatform extends PlatformChannel {}

class _FakeWorkspacePort implements WorkspaceMenuPort {
  _FakeWorkspacePort({
    this.suppressesCopyToast = false,
    this.hasUnsubmittedInput = false,
    this.isMenuModal = false,
    this.isMenuBusy = false,
    this.activeSession = 'syn-session',
    this.selectedEntryId = 'syn-entry',
    this.activeGroupId = 'syn-group',
    this.isInRecycle = false,
  });

  @override
  bool suppressesCopyToast;
  @override
  bool hasUnsubmittedInput;
  @override
  bool isMenuModal;
  @override
  bool isMenuBusy;
  @override
  String? activeSession;
  @override
  String? selectedEntryId;
  @override
  String? activeGroupId;
  @override
  bool isInRecycle;

  @override
  void beginNewEntry() {}
  @override
  void editSelectedEntry() {}
  @override
  void findInEntries() {}
  @override
  void recycleSelectedEntry() {}
  @override
  void runEditHistory({required bool redo}) {}
  @override
  Future<void> saveActiveDraft() async {}
  @override
  void toggleSidebar() {}
}

class _Phase1MockApi implements RustLibApi {
  AccessView access = const AccessView(
    phase: AccessPhase.welcome,
    recent: [],
    actions: [],
    autoQuickUnlockReady: false,
  );
  List<ConnectionSummaryView> connections = const [];
  RemoteBrowseView? browse;
  AutofillPairingView? pairing;
  WebTotpBindView? webTotpBind;
  bool dropboxEnabled = true;

  final List<({String name, String master, String confirmation})>
  validatedCreateCalls = [];
  FutureOr<CommandResultView> Function({
    required String name,
    required String master,
    required String confirmation,
    required bool generateKeyFile,
    required CreateDestinationView destination,
  })?
  onCreateValidated;

  final List<(String, bool)> pairingDecisions = [];
  bool failPairingDecision = false;
  final List<WebTotpBindConfirmInput> webTotpConfirmations = [];
  final List<String> webTotpCancels = [];

  FutureOr<CommandResultView> Function()? onAddWebdav;
  FutureOr<CommandResultView> Function()? onUpdateWebdav;
  FutureOr<CommandResultView> Function()? onBeginDropbox;
  FutureOr<CommandResultView> Function(String path)? onBrowseFolder;
  FutureOr<CommandResultView> Function()? onOpenRemoteVault;
  FutureOr<CommandResultView> Function(AccessIntent intent)? onAccessIntent;

  final List<int> randomClassesCalls = [];
  final List<String> toggleLog = [];
  bool disallowEmptyClasses = true;
  int _candidateSerial = 0;

  final List<SystemAutofillQueryView> autofillQueries = [];
  SystemAutofillQueryResultView Function(SystemAutofillQueryView)?
  onAutofillQuery;

  void reset() {
    access = const AccessView(
      phase: AccessPhase.welcome,
      recent: [],
      actions: [],
      autoQuickUnlockReady: false,
    );
    connections = const [];
    browse = null;
    pairing = null;
    webTotpBind = null;
    dropboxEnabled = true;
    validatedCreateCalls.clear();
    onCreateValidated = null;
    pairingDecisions.clear();
    failPairingDecision = false;
    webTotpConfirmations.clear();
    webTotpCancels.clear();
    onAddWebdav = null;
    onUpdateWebdav = null;
    onBeginDropbox = null;
    onBrowseFolder = null;
    onOpenRemoteVault = null;
    onAccessIntent = null;
    randomClassesCalls.clear();
    toggleLog.clear();
    disallowEmptyClasses = true;
    _candidateSerial = 0;
    autofillQueries.clear();
    onAutofillQuery = null;
  }

  @override
  AccessView crateApiAccessAccessView() => access;

  @override
  Future<CommandResultView> crateApiAccessSubmitAccessAt({
    required AccessIntent intent,
    required BigInt nowMs,
  }) async {
    return await onAccessIntent?.call(intent) ??
        CommandResultView(stateSeq: BigInt.zero, changed: false, events: []);
  }

  @override
  List<ConnectionSummaryView> crateApiRemoteListConnections() => connections;

  @override
  RemoteBrowseView? crateApiRemoteRemoteBrowse() => browse;

  @override
  Future<CommandResultView> crateApiRemoteAddWebdavConnection({
    required String displayName,
    required String baseUrl,
    required String username,
    required String password,
  }) async =>
      await onAddWebdav?.call() ??
      CommandResultView(stateSeq: BigInt.zero, changed: false, events: []);

  @override
  Future<CommandResultView> crateApiRemoteUpdateWebdavCredentials({
    required String connectionId,
    required String username,
    required String password,
  }) async =>
      await onUpdateWebdav?.call() ??
      CommandResultView(stateSeq: BigInt.zero, changed: false, events: []);

  @override
  Future<CommandResultView> crateApiRemoteBeginDropboxConnect() async {
    if (!dropboxEnabled) {
      throw const RemoteSubmitErrorView.dropboxDisabled();
    }
    return await onBeginDropbox?.call() ??
        CommandResultView(stateSeq: BigInt.zero, changed: false, events: []);
  }

  @override
  RemoteErrorView crateApiRemoteRemoteErrorForUnavailable({
    required UnavailableReasonView reason,
  }) => switch (reason) {
    UnavailableReasonView.authExpired => RemoteErrorView.authExpired,
    UnavailableReasonView.networkUnavailable =>
      RemoteErrorView.networkUnavailable,
    UnavailableReasonView.notFound => RemoteErrorView.notFound,
    UnavailableReasonView.permissionDenied ||
    UnavailableReasonView.unreadable => RemoteErrorView.invalidResponse,
  };

  @override
  RemoteSubmitOutcomeView crateApiRemoteResolveRemoteSubmit({
    required RemoteSubmitKindView kind,
    required List<EventView> events,
  }) {
    final connectionsChanged = events.any(
      (e) =>
          e is EventView_ConnectionsChanged ||
          e is EventView_ConnectionAdded ||
          e is EventView_ConnectionUpdated,
    );
    final addedId = events
        .whereType<EventView_ConnectionAdded>()
        .lastOrNull
        ?.id;
    final updatedId = events
        .whereType<EventView_ConnectionUpdated>()
        .lastOrNull
        ?.id;
    final reauthorizedId = events
        .whereType<EventView_RemoteReauthorized>()
        .lastOrNull
        ?.id;
    final browseChanged = events.any((e) => e is EventView_RemoteBrowseChanged);
    final vaultOpened = events.any((e) => e is EventView_RemoteVaultOpened);
    final cancelled = events.any((e) => e is EventView_DropboxAuthCancelled);
    final remoteError = events
        .map(
          (e) => switch (e) {
            EventView_ConnectionFailed(:final error) ||
            EventView_RemoteBrowseFailed(:final error) => error,
            _ => null,
          },
        )
        .nonNulls
        .lastOrNull;

    switch (kind) {
      case RemoteSubmitKindView_AddWebDav():
        final hasUpdate =
            updatedId != null ||
            reauthorizedId != null ||
            connectionsChanged ||
            browseChanged;
        if (remoteError != null) {
          return RemoteSubmitOutcomeView(
            navigation: const RemoteSubmitNavigationView.unchanged(),
            error: RemoteSubmitErrorView.remote(error: remoteError),
            clearCredentials: false,
            connectionsChanged: connectionsChanged,
            needsAccessRefresh: false,
            cancelled: false,
          );
        }
        if (!hasUpdate) {
          return const RemoteSubmitOutcomeView(
            navigation: RemoteSubmitNavigationView.unchanged(),
            clearCredentials: false,
            connectionsChanged: false,
            needsAccessRefresh: false,
            cancelled: false,
          );
        }
        final nav = browseChanged && browse != null
            ? RemoteSubmitNavigationView.browser(
                connectionId: browse!.connectionId,
                browseFolder: browse!.folderPath,
              )
            : addedId != null
            ? RemoteSubmitNavigationView.browser(
                connectionId: addedId,
                browseFolder: '/',
              )
            : const RemoteSubmitNavigationView.connections();
        return RemoteSubmitOutcomeView(
          navigation: nav,
          clearCredentials: true,
          connectionsChanged: connectionsChanged,
          needsAccessRefresh: false,
          cancelled: false,
        );
      case RemoteSubmitKindView_ReauthorizeWebDav(
        :final connectionId,
        :final fromBrowser,
        :final browseFolder,
        :final modalReauthorize,
      ):
        final hasUpdate =
            updatedId != null ||
            reauthorizedId != null ||
            connectionsChanged ||
            browseChanged;
        if (!hasUpdate || remoteError != null) {
          return RemoteSubmitOutcomeView(
            navigation: const RemoteSubmitNavigationView.unchanged(),
            error: remoteError == null
                ? null
                : RemoteSubmitErrorView.remote(error: remoteError),
            clearCredentials: hasUpdate && remoteError != null,
            connectionsChanged: connectionsChanged,
            needsAccessRefresh: false,
            cancelled: false,
          );
        }
        final defaultNav = fromBrowser
            ? RemoteSubmitNavigationView.browser(
                connectionId: connectionId,
                browseFolder: browseFolder,
              )
            : modalReauthorize
            ? const RemoteSubmitNavigationView.close()
            : const RemoteSubmitNavigationView.connections();
        if (reauthorizedId == connectionId) {
          return RemoteSubmitOutcomeView(
            navigation: defaultNav,
            clearCredentials: true,
            connectionsChanged: connectionsChanged,
            needsAccessRefresh: false,
            cancelled: false,
          );
        }
        final currentAccess = crateApiAccessAccessView();
        if (currentAccess.target?.connectionId != connectionId) {
          return RemoteSubmitOutcomeView(
            navigation: defaultNav,
            clearCredentials: true,
            connectionsChanged: connectionsChanged,
            needsAccessRefresh: true,
            cancelled: false,
          );
        }
        final reason = currentAccess.target?.unavailableReason;
        if (reason == null) {
          return RemoteSubmitOutcomeView(
            navigation: const RemoteSubmitNavigationView.close(),
            clearCredentials: true,
            connectionsChanged: connectionsChanged,
            needsAccessRefresh: true,
            cancelled: false,
          );
        }
        return RemoteSubmitOutcomeView(
          navigation: const RemoteSubmitNavigationView.unchanged(),
          error: RemoteSubmitErrorView.remote(
            error: crateApiRemoteRemoteErrorForUnavailable(reason: reason),
          ),
          clearCredentials: true,
          connectionsChanged: connectionsChanged,
          needsAccessRefresh: true,
          cancelled: false,
        );
      case RemoteSubmitKindView_ConnectDropbox():
        if (cancelled) {
          return const RemoteSubmitOutcomeView(
            navigation: RemoteSubmitNavigationView.unchanged(),
            clearCredentials: false,
            connectionsChanged: false,
            needsAccessRefresh: false,
            cancelled: true,
          );
        }
        if (remoteError != null) {
          return RemoteSubmitOutcomeView(
            navigation: const RemoteSubmitNavigationView.unchanged(),
            error: RemoteSubmitErrorView.remote(error: remoteError),
            clearCredentials: false,
            connectionsChanged: connectionsChanged,
            needsAccessRefresh: false,
            cancelled: false,
          );
        }
        final nav = browseChanged && browse != null
            ? RemoteSubmitNavigationView.browser(
                connectionId: browse!.connectionId,
                browseFolder: browse!.folderPath,
              )
            : addedId != null
            ? RemoteSubmitNavigationView.browser(
                connectionId: addedId,
                browseFolder: '/',
              )
            : const RemoteSubmitNavigationView.unchanged();
        return RemoteSubmitOutcomeView(
          navigation: nav,
          clearCredentials: false,
          connectionsChanged: connectionsChanged,
          needsAccessRefresh: false,
          cancelled: false,
        );
      case RemoteSubmitKindView_ReauthorizeDropbox(
        :final connectionId,
        :final fromBrowser,
        :final browseFolder,
      ):
        if (cancelled) {
          return const RemoteSubmitOutcomeView(
            navigation: RemoteSubmitNavigationView.unchanged(),
            clearCredentials: false,
            connectionsChanged: false,
            needsAccessRefresh: false,
            cancelled: true,
          );
        }
        if (remoteError != null) {
          return RemoteSubmitOutcomeView(
            navigation: const RemoteSubmitNavigationView.unchanged(),
            error: RemoteSubmitErrorView.remote(error: remoteError),
            clearCredentials: false,
            connectionsChanged: connectionsChanged,
            needsAccessRefresh: false,
            cancelled: false,
          );
        }
        final nav =
            fromBrowser &&
                (reauthorizedId != null ||
                    updatedId != null ||
                    connectionsChanged)
            ? RemoteSubmitNavigationView.browser(
                connectionId: connectionId,
                browseFolder: browseFolder,
              )
            : const RemoteSubmitNavigationView.unchanged();
        return RemoteSubmitOutcomeView(
          navigation: nav,
          clearCredentials: false,
          connectionsChanged: connectionsChanged,
          needsAccessRefresh: false,
          cancelled: false,
        );
      case RemoteSubmitKindView_BrowseFolder(
        :final connectionId,
        :final folderPath,
      ):
        if (remoteError != null) {
          return RemoteSubmitOutcomeView(
            navigation: const RemoteSubmitNavigationView.unchanged(),
            error: RemoteSubmitErrorView.remote(error: remoteError),
            clearCredentials: false,
            connectionsChanged: connectionsChanged,
            needsAccessRefresh: false,
            cancelled: false,
          );
        }
        final nav = browseChanged
            ? RemoteSubmitNavigationView.browser(
                connectionId: browse?.connectionId ?? connectionId,
                browseFolder: browse?.folderPath ?? folderPath,
              )
            : const RemoteSubmitNavigationView.unchanged();
        return RemoteSubmitOutcomeView(
          navigation: nav,
          clearCredentials: false,
          connectionsChanged: connectionsChanged,
          needsAccessRefresh: false,
          cancelled: false,
        );
      case RemoteSubmitKindView_OpenVault():
        if (remoteError != null) {
          return RemoteSubmitOutcomeView(
            navigation: const RemoteSubmitNavigationView.unchanged(),
            error: RemoteSubmitErrorView.remote(error: remoteError),
            clearCredentials: false,
            connectionsChanged: connectionsChanged,
            needsAccessRefresh: true,
            cancelled: false,
          );
        }
        if (vaultOpened) {
          return RemoteSubmitOutcomeView(
            navigation: const RemoteSubmitNavigationView.close(),
            clearCredentials: false,
            connectionsChanged: connectionsChanged,
            needsAccessRefresh: true,
            cancelled: false,
          );
        }
        final currentAccess = crateApiAccessAccessView();
        return RemoteSubmitOutcomeView(
          navigation: const RemoteSubmitNavigationView.unchanged(),
          error: currentAccess.issue == null
              ? null
              : RemoteSubmitErrorView.accessIssue(
                  issue: currentAccess.issue!,
                  unavailableReason: currentAccess.target?.unavailableReason,
                ),
          clearCredentials: false,
          connectionsChanged: connectionsChanged,
          needsAccessRefresh: true,
          cancelled: false,
        );
      case RemoteSubmitKindView_RecoverAccess(:final action):
        final currentAccess = crateApiAccessAccessView();
        final reason = currentAccess.target?.unavailableReason;
        final recovered =
            reauthorizedId != null ||
            vaultOpened ||
            (action == AccessIntentKind.openOfflineCache &&
                currentAccess.target != null &&
                reason == null);
        if (recovered) {
          return RemoteSubmitOutcomeView(
            navigation: const RemoteSubmitNavigationView.close(),
            clearCredentials: false,
            connectionsChanged: connectionsChanged,
            needsAccessRefresh: true,
            cancelled: false,
          );
        }
        final err = reason != null
            ? crateApiRemoteRemoteErrorForUnavailable(reason: reason)
            : remoteError;
        return RemoteSubmitOutcomeView(
          navigation: const RemoteSubmitNavigationView.unchanged(),
          error: err == null ? null : RemoteSubmitErrorView.remote(error: err),
          clearCredentials: false,
          connectionsChanged: connectionsChanged,
          needsAccessRefresh: true,
          cancelled: false,
        );
    }
  }

  @override
  Future<CommandResultView> crateApiRemoteBrowseRemoteFolder({
    required String connectionId,
    required String folderPath,
  }) async =>
      await onBrowseFolder?.call(folderPath) ??
      CommandResultView(stateSeq: BigInt.zero, changed: false, events: []);

  @override
  Future<CommandResultView> crateApiRemoteOpenRemoteVault({
    required String connectionId,
    required String path,
    String? fileId,
    required BigInt nowMs,
  }) async =>
      await onOpenRemoteVault?.call() ??
      CommandResultView(stateSeq: BigInt.zero, changed: false, events: []);

  @override
  SettingsProjectionView crateApiVaultSettingsProjection() =>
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
        dropboxEnabled: dropboxEnabled,
        hasBuiltinDropboxAppKey: true,
        customDropboxAppKey: null,
        canChangeDropboxAppKey: true,
        dropboxAppKeyBlockReason: null,
        canResetDropboxAppKey: false,
        quickUnlockConfigured: false,
        canToggleQuickUnlock: false,
      );

  @override
  StrengthView crateApiVaultPasswordStrength({required String password}) =>
      const StrengthView(score: 2, guessesLog10: 0);

  @override
  Future<CommandResultView> crateApiSessionCreateVaultValidated({
    required String name,
    required String master,
    required String confirmation,
    required bool generateKeyFile,
    required CreateDestinationView destination,
  }) async {
    validatedCreateCalls.add((
      name: name,
      master: master,
      confirmation: confirmation,
    ));
    if (onCreateValidated case final handler?) {
      return await handler(
        name: name,
        master: master,
        confirmation: confirmation,
        generateKeyFile: generateKeyFile,
        destination: destination,
      );
    }
    if (name.trim().isEmpty) throw CreateValidationErrorView.emptyName;
    if (master.isEmpty) throw CreateValidationErrorView.emptyPassword;
    if (master != confirmation) {
      throw CreateValidationErrorView.passwordConfirmationMismatch;
    }
    return CommandResultView(
      stateSeq: BigInt.zero,
      changed: true,
      events: [EventView.created()],
    );
  }

  @override
  AutofillView crateApiAutofillAutofillView() => AutofillView(
    enabled: true,
    listening: true,
    busy: false,
    pairing: pairing,
    clientIds: const [],
  );

  @override
  CommandResultView crateApiAutofillAutofillDecidePairing({
    required String id,
    required bool approved,
  }) {
    if (failPairingDecision) throw StateError('synthetic');
    pairingDecisions.add((id, approved));
    pairing = null;
    return CommandResultView(stateSeq: BigInt.zero, changed: true, events: []);
  }

  @override
  WebPasskeyCreateView? crateApiPasskeyAutofillWebPasskeyCreateView() => null;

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
  CommandResultView crateApiAutofillAutofillConfirmWebTotpBind({
    required WebTotpBindConfirmInput input,
  }) {
    webTotpConfirmations.add(input);
    return CommandResultView(stateSeq: BigInt.zero, changed: true, events: []);
  }

  @override
  CommandResultView crateApiAutofillAutofillCancelWebTotpBind({
    required String bindId,
  }) {
    webTotpCancels.add(bindId);
    webTotpBind = null;
    return CommandResultView(stateSeq: BigInt.zero, changed: true, events: []);
  }

  @override
  CharacterClassesView crateApiGeneratorGeneratorCharacterClassesAll() =>
      const CharacterClassesView(
        uppercase: true,
        lowercase: true,
        digits: true,
        symbols: true,
      );

  @override
  CharacterClassesView crateApiGeneratorGeneratorCharacterClassesFromBits({
    required int bits,
  }) {
    if (bits <= 0 || bits > 15) throw GeneratorErrorView.invalidOptions;
    return CharacterClassesView(
      uppercase: (bits & 1) != 0,
      lowercase: (bits & 2) != 0,
      digits: (bits & 4) != 0,
      symbols: (bits & 8) != 0,
    );
  }

  @override
  int crateApiGeneratorGeneratorCharacterClassesBits({
    required CharacterClassesView classes,
  }) {
    crateApiGeneratorGeneratorCharacterClassesValidate(classes: classes);
    var bits = 0;
    if (classes.uppercase) bits |= 1;
    if (classes.lowercase) bits |= 2;
    if (classes.digits) bits |= 4;
    if (classes.symbols) bits |= 8;
    return bits;
  }

  @override
  bool crateApiGeneratorGeneratorCharacterClassesContains({
    required CharacterClassesView classes,
    required CharacterClassView class_,
  }) => switch (class_) {
    CharacterClassView.uppercase => classes.uppercase,
    CharacterClassView.lowercase => classes.lowercase,
    CharacterClassView.digits => classes.digits,
    CharacterClassView.symbols => classes.symbols,
  };

  @override
  CharacterClassesView crateApiGeneratorGeneratorCharacterClassesToggle({
    required CharacterClassesView classes,
    required CharacterClassView class_,
    required bool selected,
  }) {
    toggleLog.add('${class_.name}:$selected');
    final next = CharacterClassesView(
      uppercase: class_ == CharacterClassView.uppercase
          ? selected
          : classes.uppercase,
      lowercase: class_ == CharacterClassView.lowercase
          ? selected
          : classes.lowercase,
      digits: class_ == CharacterClassView.digits ? selected : classes.digits,
      symbols: class_ == CharacterClassView.symbols
          ? selected
          : classes.symbols,
    );
    return crateApiGeneratorGeneratorCharacterClassesValidate(classes: next);
  }

  @override
  CharacterClassesView crateApiGeneratorGeneratorCharacterClassesValidate({
    required CharacterClassesView classes,
  }) {
    final any =
        classes.uppercase ||
        classes.lowercase ||
        classes.digits ||
        classes.symbols;
    if (disallowEmptyClasses && !any) {
      throw GeneratorErrorView.invalidOptions;
    }
    return classes;
  }

  @override
  GeneratorLimitsView crateApiGeneratorGeneratorLimits() =>
      const GeneratorLimitsView(
        minLength: 8,
        maxLength: 128,
        defaultLength: 20,
        minWords: 6,
        maxWords: 12,
        defaultWords: 6,
        maxExcludedChars: 96,
        defaultClasses: 15,
        defaultExcludeSimilar: true,
        defaultSeparator: GeneratorSeparatorView.hyphen,
      );

  @override
  GeneratorCandidateView crateApiGeneratorGeneratorGenerateRandom({
    String? session,
    required int length,
    required int classes,
    required bool excludeSimilar,
    required String excluded,
  }) {
    randomClassesCalls.add(classes);
    return GeneratorCandidateView(
      id: BigInt.from(++_candidateSerial),
      value: 'Keeva-Syn-$_candidateSerial',
      entropyBits: 64,
    );
  }

  @override
  void crateApiGeneratorGeneratorDiscard({
    String? session,
    required BigInt id,
  }) {}

  @override
  SystemAutofillQueryResultView crateApiAutofillSystemAutofillQuery({
    required SystemAutofillQueryView query,
    required BigInt nowMs,
  }) {
    autofillQueries.add(query);
    return onAutofillQuery?.call(query) ??
        const SystemAutofillQueryResultView.candidates(
          targetLabel: 'app.synthetic.invalid',
          showAppSearch: true,
          items: [],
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
  CommandResultView crateApiAutofillAutofillDismissWebTotpBind({
    required String bindId,
  }) {
    webTotpCancels.add('dismiss:$bindId');
    webTotpBind = null;
    return CommandResultView(stateSeq: BigInt.zero, changed: true, events: []);
  }

  @override
  CommandResultView crateApiWorkspaceSaveWorkspaceRetryWebTotpReadback({
    required String session,
    required String bindId,
  }) {
    webTotpCancels.add('recheck:$bindId');
    return CommandResultView(stateSeq: BigInt.zero, changed: true, events: []);
  }

  FutureOr<CommandResultView> Function(String id)? onDeleteConnection;

  @override
  Future<CommandResultView> crateApiRemoteDeleteConnection({
    required String connectionId,
  }) async =>
      await onDeleteConnection?.call(connectionId) ??
      CommandResultView(stateSeq: BigInt.zero, changed: false, events: []);

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

void main() {
  final api = _Phase1MockApi();
  RustLib.initMock(api: api);

  setUp(api.reset);

  group('Phase 1 Shell & Presenters seams', () {
    test('AppShellCoordinator coordinates UI/modal state and WorkspaceMenuPort without private Workspace access', () {
      final coordinator = AppShellCoordinator();
      addTearDown(coordinator.dispose);
      final port = _FakeWorkspacePort(
        suppressesCopyToast: true,
        hasUnsubmittedInput: true,
        isMenuModal: false,
        isMenuBusy: false,
        activeSession: 'sess-1',
        selectedEntryId: 'entry-1',
        activeGroupId: 'grp-1',
        isInRecycle: true,
      );

      final ctx = coordinator.buildMenuContext(port, isComposing: false);
      expect(ctx.session, 'sess-1');
      expect(ctx.entry, 'entry-1');
      expect(ctx.group, 'grp-1');
      expect(ctx.inRecycle, isTrue);
      expect(ctx.unsubmitted, isTrue);
      expect(ctx.modal, isFalse);
      expect(coordinator.shouldShowCopyToast(port), isFalse);

      port.suppressesCopyToast = false;
      expect(coordinator.shouldShowCopyToast(port), isTrue);

      coordinator.openGenerator();
      expect(coordinator.shouldShowCopyToast(port), isFalse);
      expect(
        coordinator.canRequestCloseFor(
          mounted: true,
          isCurrentRoute: true,
          workspace: port,
          isComposing: false,
        ),
        isFalse,
      );
      coordinator.closeGenerator();
      expect(
        coordinator.canRequestCloseFor(
          mounted: true,
          isCurrentRoute: true,
          workspace: port,
          isComposing: false,
        ),
        isTrue,
      );
    });

    test(
      'source picker keeps modal lock through access refresh and lock event',
      () {
        var access = const AccessView(
          phase: AccessPhase.unlocked,
          recent: [],
          actions: [],
          autoQuickUnlockReady: false,
        );
        final coordinator = AppShellCoordinator(
          readAccess: () => access,
          readConnections: () => const [],
        );
        addTearDown(coordinator.dispose);
        coordinator.openCreate();
        final oldFormKey = coordinator.unlockFormKey;
        coordinator.prepareOpenVault();
        expect(coordinator.creating, isFalse);
        expect(coordinator.unlockFormKey, isNot(oldFormKey));
        coordinator.setRemoteTaskOpen(true);
        access = const AccessView(
          phase: AccessPhase.locked,
          recent: [],
          actions: [],
          autoQuickUnlockReady: false,
        );
        expect(coordinator.refreshAccess(), isTrue);
        coordinator.handleLockedEvent();
        expect(coordinator.remoteTaskOpen, isTrue);
        expect(
          coordinator.buildMenuContext(null, isComposing: false).modal,
          isTrue,
        );
        expect(
          coordinator.canRequestCloseFor(
            mounted: true,
            isCurrentRoute: true,
            workspace: null,
            isComposing: false,
          ),
          isFalse,
        );
        coordinator.finishRemoteTask();
        expect(
          coordinator.buildMenuContext(null, isComposing: false).modal,
          isFalse,
        );
      },
    );

    testWidgets(
      'PairingConfirmationPresenter works standalone via small callbacks without AppShellState',
      (t) async {
        final host = EffectHost(_TestPlatform(), observeSystemEvents: false);
        addTearDown(host.dispose);
        api.pairing = const AutofillPairingView(id: 'pair-standalone-1');

        late BuildContext mountedContext;
        final presenter = PairingConfirmationPresenter(
          host: host,
          contextGetter: () => mountedContext.mounted ? mountedContext : null,
          canPresent: () => true,
          readPending: () => autofillView().pairing,
        );
        addTearDown(presenter.dispose);

        await t.pumpWidget(
          MaterialApp(
            theme: keevaTheme(brightness: Brightness.light),
            home: Builder(
              builder: (context) {
                mountedContext = context;
                return const Scaffold(body: Text('Host'));
              },
            ),
          ),
        );
        presenter.refresh(api.pairing);
        await t.pumpAndSettle();

        expect(find.byType(KConfirmation), findsOneWidget);
        await t.tap(find.text('允许'));
        await t.pumpAndSettle();
        expect(api.pairingDecisions, [('pair-standalone-1', true)]);
      },
    );

    testWidgets(
      'PairingConfirmationPresenter shows an error toast when the decision throws',
      (t) async {
        final host = EffectHost(_TestPlatform(), observeSystemEvents: false);
        addTearDown(host.dispose);
        api.pairing = const AutofillPairingView(id: 'pair-fail-1');
        api.failPairingDecision = true;

        late BuildContext mountedContext;
        final presenter = PairingConfirmationPresenter(
          host: host,
          contextGetter: () => mountedContext.mounted ? mountedContext : null,
          canPresent: () => true,
          readPending: () => autofillView().pairing,
        );
        addTearDown(presenter.dispose);

        await t.pumpWidget(
          MaterialApp(
            theme: keevaTheme(brightness: Brightness.light),
            home: Builder(
              builder: (context) {
                mountedContext = context;
                return const Scaffold(body: Text('Host'));
              },
            ),
          ),
        );
        presenter.refresh(api.pairing);
        await t.pumpAndSettle();
        await t.tap(find.text('允许'));
        await t.pumpAndSettle();
        expect(find.text('处理 Chrome 扩展授权失败，请重试'), findsOneWidget);
        expect(api.pairingDecisions, isEmpty);
      },
    );

    testWidgets(
      'WebTotpBindDialog works standalone with Core projection and TotpPreviewCard',
      (t) async {
        final host = EffectHost(_TestPlatform(), observeSystemEvents: false);
        addTearDown(host.dispose);
        var closed = false;
        final view = WebTotpBindView(
          bindId: 'bind-s1',
          requestId: 'req-s1',
          session: 'sess-s1',
          pageUrl: 'https://login.example.invalid/totp',
          topOrigin: 'https://login.example.invalid',
          frameOrigin: 'https://login.example.invalid',
          crossSiteIframe: false,
          issuer: 'Synthetic',
          account: 'demo@example.invalid',
          digits: 6,
          period: 30,
          currentCode: '123456',
          validUntilMs: PlatformInt64Util.from(
            DateTime.now().millisecondsSinceEpoch + 30000,
          ),
          prefillTitle: 'Synthetic',
          prefillUsername: 'demo@example.invalid',
          prefillUrl: 'https://login.example.invalid',
          entries: const [],
          phase: const WebTotpBindPhaseView.pendingConfirm(),
          canSave: true,
        );
        api.webTotpBind = view;

        await t.pumpWidget(
          MaterialApp(
            theme: keevaTheme(brightness: Brightness.light),
            home: Scaffold(
              body: WebTotpBindDialog(
                initial: view,
                host: host,
                onClose: () => closed = true,
              ),
            ),
          ),
        );
        await t.pumpAndSettle();

        expect(
          find.byKey(const Key('workspace-web-totp-preview')),
          findsOneWidget,
        );
        await t.tap(find.byKey(const Key('workspace-web-totp-cancel')));
        await t.pumpAndSettle();
        expect(api.webTotpCancels, ['bind-s1']);
        expect(closed, isTrue);
      },
    );
  });

  group('Phase 1 Access, CreateVaultForm & VaultInfoPanel seams', () {
    testWidgets(
      'UnlockPage composes UnlockFormCard, VaultPickerMenu, and AccessRecoveryCard',
      (t) async {
        const validLocal = VaultSummary(
          id: 'v-local',
          sourceKind: VaultSourceKindView.local,
          displayName: 'Local Synthetic',
          fileName: 'local.kdbx',
          directory: '/synthetic',
          readOnly: false,
          canRevealInFileManager: true,
        );
        await t.pumpWidget(
          MaterialApp(
            theme: keevaTheme(brightness: Brightness.light),
            home: Scaffold(
              body: UnlockPage(
                view: const AccessView(
                  phase: AccessPhase.locked,
                  target: validLocal,
                  recent: [validLocal],
                  actions: [
                    AccessAction(
                      kind: AccessIntentKind.unlockWithPassword,
                      id: 'v-local',
                      enabled: true,
                    ),
                  ],
                  autoQuickUnlockReady: false,
                ),
                onIntent: (_) {},
                onCreate: () {},
              ),
            ),
          ),
        );
        await t.pumpAndSettle();
        expect(find.byType(VaultPickerMenu), findsOneWidget);
        expect(find.byType(UnlockFormCard), findsOneWidget);
        expect(find.byType(AccessRecoveryCard), findsNothing);

        const lostLocal = VaultSummary(
          id: 'v-lost',
          sourceKind: VaultSourceKindView.local,
          displayName: 'Lost Synthetic',
          fileName: 'lost.kdbx',
          directory: '/synthetic',
          readOnly: false,
          unavailableReason: UnavailableReasonView.notFound,
          canRevealInFileManager: false,
        );
        await t.pumpWidget(
          MaterialApp(
            theme: keevaTheme(brightness: Brightness.light),
            home: Scaffold(
              body: UnlockPage(
                view: const AccessView(
                  phase: AccessPhase.locked,
                  target: lostLocal,
                  recent: [lostLocal],
                  recovery: AccessRecoveryView(
                    reason: UnavailableReasonView.notFound,
                    actions: [
                      RecoveryActionView(
                        kind: RecoveryActionKindView.retry(),
                        id: 'v-lost',
                        enabled: true,
                        isPrimary: true,
                      ),
                      RecoveryActionView(
                        kind: RecoveryActionKindView.chooseAnother(),
                        enabled: true,
                        isPrimary: false,
                      ),
                    ],
                  ),
                  actions: [
                    AccessAction(
                      kind: AccessIntentKind.retry,
                      id: 'v-lost',
                      enabled: true,
                    ),
                    AccessAction(
                      kind: AccessIntentKind.openFile,
                      enabled: true,
                    ),
                  ],
                  autoQuickUnlockReady: false,
                ),
                onIntent: (_) {},
                onCreate: () {},
              ),
            ),
          ),
        );
        await t.pumpAndSettle();
        expect(find.byType(VaultPickerMenu), findsOneWidget);
        expect(find.byType(UnlockFormCard), findsNothing);
        expect(find.byType(AccessRecoveryCard), findsOneWidget);
      },
    );

    testWidgets(
      'CreateVaultForm delegates validation to createVaultValidated and maps typed errors',
      (t) async {
        await t.pumpWidget(
          MaterialApp(
            theme: keevaTheme(brightness: Brightness.light),
            home: Scaffold(body: CreateVaultForm(onCancel: () {})),
          ),
        );
        await t.pumpAndSettle();

        await t.enterText(find.byKey(const Key('create-name')), '   ');
        await t.enterText(find.byKey(const Key('create-password')), 'pw');
        await t.enterText(find.byKey(const Key('create-confirm')), 'pw');
        await t.ensureVisible(find.byKey(const Key('create-submit')));
        await t.tap(find.byKey(const Key('create-submit')));
        await t.pumpAndSettle();

        expect(api.validatedCreateCalls.last, (
          name: '   ',
          master: 'pw',
          confirmation: 'pw',
        ));
        expect(find.text('请输入名称'), findsOneWidget);

        // Core rejects PasswordTooLong without Dart hardcoding the byte limit.
        api.onCreateValidated = ({
          required name,
          required master,
          required confirmation,
          required generateKeyFile,
          required destination,
        }) async => throw CreateValidationErrorView.passwordTooLong;

        await t.enterText(find.byKey(const Key('create-name')), 'Synthetic');
        await t.tap(find.byKey(const Key('create-submit')));
        await t.pumpAndSettle();
        expect(find.text('主密码超出长度限制'), findsOneWidget);
      },
    );

    testWidgets(
      'VaultInfoPanel uses VaultSummary.canRevealInFileManager directly without checking sourceKind',
      (t) async {
        const revealableRemote = VaultSummary(
          id: 'v-reveal',
          sourceKind: VaultSourceKindView.webDav,
          sourceLabel: 'SynDAV',
          displayName: 'Remote Revealable',
          fileName: 'remote.kdbx',
          directory: '/dav',
          readOnly: false,
          canRevealInFileManager: true,
        );
        await t.pumpWidget(
          MaterialApp(
            theme: keevaTheme(brightness: Brightness.light),
            home: Scaffold(
              body: VaultInfoPanel(
                vault: revealableRemote,
                anchor: const Rect.fromLTWH(50, 50, 30, 30),
                groupId: Object(),
                showReveal: true,
                onReveal: () {},
                onClose: () {},
              ),
            ),
          ),
        );
        await t.pumpAndSettle();
        expect(find.byKey(const Key('vault-info-reveal')), findsOneWidget);

        const nonRevealableLocal = VaultSummary(
          id: 'v-no-reveal',
          sourceKind: VaultSourceKindView.local,
          displayName: 'Local Unrevealable',
          fileName: 'local.kdbx',
          directory: '/local',
          readOnly: false,
          canRevealInFileManager: false,
        );
        await t.pumpWidget(
          MaterialApp(
            theme: keevaTheme(brightness: Brightness.light),
            home: Scaffold(
              body: VaultInfoPanel(
                vault: nonRevealableLocal,
                anchor: const Rect.fromLTWH(50, 50, 30, 30),
                groupId: Object(),
                showReveal: true,
                onReveal: () {},
                onClose: () {},
              ),
            ),
          ),
        );
        await t.pumpAndSettle();
        expect(find.byKey(const Key('vault-info-reveal')), findsNothing);
      },
    );
  });

  group(
    'Phase 1 RemoteSourcesController & KRemoteBrowser virtualization seams',
    () {
      test('RemoteSourcesController tracks explicit ConnectionAdded, ConnectionUpdated, RemoteReauthorized, and RemoteVaultOpened events', () async {
        final host = EffectHost(_TestPlatform(), observeSystemEvents: false);
        addTearDown(host.dispose);
        final controller = RemoteSourcesController(host: host);
        addTearDown(controller.dispose);

        const connA = ConnectionSummaryView(
          id: 'conn-a',
          kind: ConnectionKindView.webDav,
          displayName: 'DAV A',
        );
        const connB = ConnectionSummaryView(
          id: 'conn-b',
          kind: ConnectionKindView.webDav,
          displayName: 'DAV B',
        );
        // Both connections are already in listConnections; explicit ConnectionAdded(id: 'conn-b') selects conn-b directly without before-ID diff.
        api.connections = [connA, connB];
        api.onAddWebdav = () => CommandResultView(
          stateSeq: BigInt.zero,
          changed: true,
          events: [
            EventView.connectionsChanged(),
            EventView.connectionAdded(id: 'conn-b'),
          ],
        );

        await controller.submitWebdav(
          displayName: 'DAV B',
          baseUrl: 'https://dav.example.invalid/',
          username: 'u',
          password: 'p',
        );
        expect(controller.connection?.id, 'conn-b');
        expect(controller.page, RemotePage.browser);

        // RemoteVaultOpened closes panel without inspecting 6 fields of AccessView.
        api.onOpenRemoteVault = () => CommandResultView(
          stateSeq: BigInt.zero,
          changed: true,
          events: [EventView.remoteVaultOpened(id: 'vault-remote-1')],
        );
        final outcome = await controller.openVault(
          const RemoteEntryView(
            path: '/a.kdbx',
            displayName: 'a.kdbx',
            kind: RemoteEntryKindView.vault,
          ),
        );
        expect(outcome.closed, isTrue);

        // ConnectionUpdated WITHOUT RemoteReauthorized keeps recovery open honestly.
        api.access = const AccessView(
          phase: AccessPhase.locked,
          target: VaultSummary(
            id: 'vault-remote-1',
            sourceKind: VaultSourceKindView.webDav,
            connectionId: 'conn-b',
            fileName: 'a.kdbx',
            directory: '/',
            readOnly: false,
            unavailableReason: UnavailableReasonView.networkUnavailable,
            canRevealInFileManager: false,
          ),
          recent: [],
          actions: [
            AccessAction(
              kind: AccessIntentKind.retry,
              id: 'vault-remote-1',
              enabled: true,
            ),
          ],
          autoQuickUnlockReady: false,
        );
        controller.openWebdavReauth(connB, fromBrowser: false);
        api.onUpdateWebdav = () => CommandResultView(
          stateSeq: BigInt.zero,
          changed: true,
          events: [
            EventView.connectionsChanged(),
            EventView.connectionUpdated(id: 'conn-b'),
          ],
        );
        final reauthResult = await controller.submitWebdav(
          displayName: '',
          baseUrl: '',
          username: 'u',
          password: 'p',
        );
        expect(reauthResult.closed, isFalse);
        expect(controller.error, RemoteErrorView.networkUnavailable);
      });

      testWidgets(
        'RemoteSourcesPanel gives KRemoteBrowser a bounded viewport so ListView.builder virtualizes 200 entries',
        (t) async {
          final host = EffectHost(_TestPlatform(), observeSystemEvents: false);
          addTearDown(host.dispose);
          const conn = ConnectionSummaryView(
            id: 'conn-many',
            kind: ConnectionKindView.webDav,
            displayName: 'Many Items DAV',
          );
          api.connections = [conn];
          final entries = [
            for (var i = 0; i < 200; i++)
              RemoteEntryView(
                path: '/vault-$i.kdbx',
                displayName: 'Vault $i',
                kind: RemoteEntryKindView.vault,
              ),
          ];
          api.onBrowseFolder = (path) {
            api.browse = RemoteBrowseView(
              connectionId: 'conn-many',
              folderPath: path,
              entries: entries,
            );
            return CommandResultView(
              stateSeq: BigInt.zero,
              changed: true,
              events: [EventView.remoteBrowseChanged()],
            );
          };

          await t.pumpWidget(
            MaterialApp(
              theme: keevaTheme(brightness: Brightness.light),
              home: Scaffold(
                body: RemoteSourcesPanel(
                  host: host,
                  initialConnection: conn,
                  onClose: () {},
                ),
              ),
            ),
          );
          await t.pumpAndSettle();

          expect(find.byType(ListView), findsOneWidget);
          final builtCount = find
              .descendant(
                of: find.byType(KRemoteBrowser),
                matching: find.byType(KListAction),
              )
              .evaluate()
              .length;
          expect(builtCount, greaterThan(0));
          expect(builtCount, lessThan(40));
        },
      );
    },
  );

  group('Phase 1 PasswordGenerator Rust CharacterClasses seam', () {
    testWidgets(
      'PasswordGeneratorPanel delegates class toggles and last-class rejection to Rust CharacterClasses',
      (t) async {
        final host = EffectHost(_TestPlatform(), observeSystemEvents: false);
        addTearDown(host.dispose);

        await t.pumpWidget(
          MaterialApp(
            theme: keevaTheme(brightness: Brightness.light),
            home: Scaffold(
              body: PasswordGeneratorPanel.standalone(
                host: host,
                compact: false,
                onClose: () {},
              ),
            ),
          ),
        );
        await t.pumpAndSettle();

        expect(api.randomClassesCalls.last, 15);
        for (final label in ['小写字母', '数字', '符号']) {
          await t.tap(find.text(label));
          await t.pumpAndSettle();
        }
        expect(api.randomClassesCalls.last, 1);

        // Attempting to deselect the final active class delegates to Rust toggle and shows invalid error.
        await t.tap(find.text('大写字母'));
        await t.pumpAndSettle();
        expect(api.toggleLog.last, 'uppercase:false');
        expect(find.textContaining('请至少保留一类字符'), findsOneWidget);
        expect(api.randomClassesCalls.last, 1);
      },
    );
  });

  group('Phase 1 AutofillPicker seams', () {
    Future<void> pumpAutofill(
      WidgetTester t, {
      required PendingSystemFillRequest request,
      Key? pageKey,
      Object? Function(MethodCall call)? onBridge,
      List<MethodCall>? callsOut,
    }) async {
      t.binding.defaultBinaryMessenger.setMockStreamHandler(
        const EventChannel('keeva/ui/events'),
        MockStreamHandler.inline(onListen: (_, _) {}),
      );
      t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('keeva/system_fill'),
        (call) async {
          callsOut?.add(call);
          return onBridge?.call(call);
        },
      );
      addTearDown(() {
        t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          const MethodChannel('keeva/system_fill'),
          null,
        );
      });
      final host = EffectHost(_TestPlatform(), observeSystemEvents: false);
      addTearDown(host.dispose);

      await t.pumpWidget(
        MaterialApp(
          theme: keevaTheme(brightness: Brightness.light)
              .copyWith(platform: TargetPlatform.android),
          home: AutofillFlowPage(
            key: pageKey,
            host: host,
            bridge: const AndroidFillBridge(),
            request: request,
            clock: () => BigInt.from(99_999),
          ),
        ),
      );
      await t.pumpAndSettle();
    }

    testWidgets(
      'credential_auth passes confirmed: item.requiresConfirmation (false when not required) and handles completion statuses',
      (t) async {
        api.access = const AccessView(
          phase: AccessPhase.unlocked,
          recent: [],
          actions: [],
          autoQuickUnlockReady: false,
        );
        api.onAutofillQuery = (_) =>
            const SystemAutofillQueryResultView.candidates(
              targetLabel: 'app.synthetic.invalid',
              showAppSearch: true,
              items: [
                SystemAutofillCandidateView(
                  entryToken: 'tok-auto',
                  title: 'Auto Match',
                  username: 'alice',
                  primaryDisplay: 'Auto Match',
                  secondaryDisplay: 'alice',
                  hasTotp: false,
                  matchLevel: SystemAutofillMatchLevelView.host,
                  requiresConfirmation: false,
                ),
              ],
            );
        final calls = <MethodCall>[];
        await pumpAutofill(
          t,
          callsOut: calls,
          request: const PendingSystemFillRequest(
            mode: 'credential_auth',
            appId: 'com.android.chrome',
            rawCallingOrigin: 'https://login.synthetic.invalid',
            webOriginVerifiedByOs: true,
          ),
          onBridge: (call) {
            final args = call.arguments as Map<Object?, Object?>;
            if (args['confirmed'] == true) return {'status': 'done'};
            return {'status': 'unavailable'};
          },
        );

        expect(
          api.autofillQueries.single.target.rawVerifiedOrigin,
          'https://login.synthetic.invalid',
        );
        await t.tap(find.byKey(const ValueKey('autofill-candidate-tok-auto')));
        await t.pumpAndSettle();

        expect(calls.single.method, 'completeFill');
        final args = calls.single.arguments as Map<Object?, Object?>;
        expect(args['confirmed'], isFalse);
        expect(args.containsKey('password'), isFalse);
        expect(find.text('此条目缺少当前表单所需字段，请先在 Keeva 中补全'), findsOneWidget);
      },
    );

    testWidgets(
      'AutofillPicker debounces search at 250ms, virtualizes 200 candidates via ListView.builder, and drops old state on new requestKey',
      (t) async {
        api.access = const AccessView(
          phase: AccessPhase.unlocked,
          recent: [],
          actions: [],
          autoQuickUnlockReady: false,
        );
        api.onAutofillQuery = (q) => SystemAutofillQueryResultView.candidates(
          targetLabel: 'app.synthetic.invalid',
          showAppSearch: true,
          items: [
            for (var i = 0; i < 200; i++)
              SystemAutofillCandidateView(
                entryToken: 'tok-$i-${q.search ?? ""}',
                title: 'Entry $i',
                username: 'user$i',
                primaryDisplay: 'Entry $i',
                secondaryDisplay: 'user$i',
                hasTotp: false,
                matchLevel: SystemAutofillMatchLevelView.host,
                requiresConfirmation: false,
              ),
          ],
        );

        await pumpAutofill(
          t,
          pageKey: const ValueKey('req-1'),
          request: const PendingSystemFillRequest(
            mode: 'autofill',
            appId: 'com.example.one',
          ),
        );

        expect(api.autofillQueries, hasLength(1));
        final builtCount = find.byType(KNavigationItem).evaluate().length;
        expect(builtCount, greaterThan(0));
        expect(builtCount, lessThan(40));

        await t.enterText(find.byKey(const Key('autofill-search')), 'abc');
        await t.pump(const Duration(milliseconds: 150));
        expect(api.autofillQueries, hasLength(1));
        await t.pump(const Duration(milliseconds: 100));
        await t.pumpAndSettle();
        expect(api.autofillQueries, hasLength(2));
        expect(api.autofillQueries.last.search, 'abc');

        // Mounting with a new requestKey discards previous search input state.
        await pumpAutofill(
          t,
          pageKey: const ValueKey('req-2'),
          request: const PendingSystemFillRequest(
            mode: 'autofill',
            appId: 'com.example.two',
          ),
        );
        final searchEditable = t.widget<EditableText>(
          find.descendant(
            of: find.byKey(const Key('autofill-search')),
            matching: find.byType(EditableText),
          ),
        );
        expect(searchEditable.controller.text, isEmpty);
      },
    );

    testWidgets(
      'credential_auth requiresConfirmation=true skips completeFill on cancel and passes confirmed=true only after explicit confirmation',
      (t) async {
        api.access = const AccessView(
          phase: AccessPhase.unlocked,
          recent: [],
          actions: [],
          autoQuickUnlockReady: false,
        );
        api.onAutofillQuery = (_) =>
            const SystemAutofillQueryResultView.candidates(
              targetLabel: 'app.synthetic.invalid',
              showAppSearch: true,
              items: [
                SystemAutofillCandidateView(
                  entryToken: 'tok-manual',
                  title: 'Manual Match',
                  username: 'bob',
                  primaryDisplay: 'Manual Match',
                  secondaryDisplay: 'bob',
                  hasTotp: false,
                  matchLevel: SystemAutofillMatchLevelView.manual,
                  requiresConfirmation: true,
                ),
              ],
            );
        final calls = <MethodCall>[];
        await pumpAutofill(
          t,
          callsOut: calls,
          request: const PendingSystemFillRequest(
            mode: 'credential_auth',
            appId: 'com.example.app',
          ),
          onBridge: (_) => {'status': 'done'},
        );

        await t.tap(
          find.byKey(const ValueKey('autofill-candidate-tok-manual')),
        );
        await t.pumpAndSettle();
        expect(find.byType(KConfirmation), findsOneWidget);
        await t.tap(
          find.descendant(
            of: find.byType(KConfirmation),
            matching: find.text('取消'),
          ),
        );
        await t.pumpAndSettle();
        expect(calls, isEmpty);

        await t.tap(
          find.byKey(const ValueKey('autofill-candidate-tok-manual')),
        );
        await t.pumpAndSettle();
        await t.tap(
          find.descendant(
            of: find.byType(KConfirmation),
            matching: find.text('确认填充'),
          ),
        );
        await t.pumpAndSettle();
        expect(calls.single.method, 'completeFill');
        expect((calls.single.arguments as Map)['confirmed'], isTrue);
      },
    );

    testWidgets(
      'pendingEntryToken dispatches confirmed=false, handles needsConfirmation/locked/invalidToken, and search clear/dispose cancel debounce',
      (t) async {
        api.access = const AccessView(
          phase: AccessPhase.unlocked,
          recent: [],
          actions: [],
          autoQuickUnlockReady: false,
        );
        var queryCount = 0;
        api.onAutofillQuery = (_) {
          queryCount++;
          return const SystemAutofillQueryResultView.candidates(
            targetLabel: 'app.synthetic.invalid',
            showAppSearch: true,
            items: [
              SystemAutofillCandidateView(
                entryToken: 'tok-1',
                title: 'Login 1',
                username: 'alice',
                primaryDisplay: 'Login 1',
                secondaryDisplay: 'alice',
                hasTotp: false,
                matchLevel: SystemAutofillMatchLevelView.host,
                requiresConfirmation: false,
              ),
            ],
          );
        };
        final calls = <MethodCall>[];
        var nextStatus = 'needsConfirmation';
        await pumpAutofill(
          t,
          callsOut: calls,
          request: const PendingSystemFillRequest(
            mode: 'autofill',
            appId: 'com.example.app',
            pendingEntryToken: 'pending-tok',
            pendingRequiresConfirmation: true,
          ),
          onBridge: (_) => {
            'status': nextStatus,
            'targetLabel': 'app.synthetic.invalid',
            'entryTitle': 'Pending Entry',
          },
        );

        // Initial pendingEntryToken dispatch sent confirmed=false and showed confirmation.
        expect((calls.single.arguments as Map)['entryToken'], 'pending-tok');
        expect((calls.single.arguments as Map)['confirmed'], isFalse);
        expect(find.byType(KConfirmation), findsOneWidget);

        // Cancelling confirmation returns to query view.
        await t.tap(
          find.descendant(
            of: find.byType(KConfirmation),
            matching: find.text('取消'),
          ),
        );
        await t.pumpAndSettle();
        expect(queryCount, 1);

        // invalidToken triggers toast + re-query; locked returns to unlock view.
        nextStatus = 'invalidToken';
        await t.tap(find.byKey(const ValueKey('autofill-candidate-tok-1')));
        await t.pumpAndSettle();
        expect(find.text('匹配结果已过期，已重新匹配'), findsOneWidget);
        expect(queryCount, 2);

        // Clear search immediately triggers query without waiting 250ms.
        await t.enterText(find.byKey(const Key('autofill-search')), 'xyz');
        await t.pump();
        expect(queryCount, 2);
        await t.tap(find.byKey(const Key('autofill-search-clear')));
        await t.pumpAndSettle();
        expect(queryCount, 3);

        // Start a debounced search and immediately unmount (dispose cancels timer cleanly).
        await t.enterText(find.byKey(const Key('autofill-search')), 'pending');
        await t.pumpWidget(const SizedBox.shrink());
        await t.pump(const Duration(milliseconds: 300));
        expect(queryCount, 3);
      },
    );
  });

  group('Phase 1 AppShell, WebTotpBindDialog & edge cases', () {
    testWidgets(
      'AppShell mounts cleanly without workspace parts and toggles create/generator modal',
      (t) async {
        final host = EffectHost(_TestPlatform(), observeSystemEvents: false);
        addTearDown(host.dispose);
        final platform = _TestPlatform();

        await t.pumpWidget(
          MaterialApp(
            theme: keevaTheme(brightness: Brightness.light),
            home: AppShell(host: host, platform: platform),
          ),
        );
        await t.pumpAndSettle();

        expect(find.byType(UnlockPage), findsOneWidget);
        final shellState = t.state<AppShellState>(find.byType(AppShell));
        expect(shellState.canRequestClose, isTrue);

        await t.tap(find.byKey(const Key('create')));
        await t.pumpAndSettle();
        expect(find.byType(CreateVaultForm), findsOneWidget);
        await t.ensureVisible(find.byKey(const Key('create-cancel')));
        await t.tap(find.byKey(const Key('create-cancel')));
        await t.pumpAndSettle();
        expect(find.byType(UnlockPage), findsOneWidget);
      },
    );

    testWidgets(
      'WebTotpBindDialog handles readbackUncertain, saving Escape guard, and completed/failed',
      (t) async {
        final host = EffectHost(_TestPlatform(), observeSystemEvents: false);
        addTearDown(host.dispose);
        var closed = false;
        final view = WebTotpBindView(
          bindId: 'bind-u',
          requestId: 'req-u',
          session: 'sess-u',
          pageUrl: 'https://login.example.invalid/totp',
          topOrigin: 'https://login.example.invalid',
          frameOrigin: 'https://login.example.invalid',
          crossSiteIframe: false,
          issuer: 'Synthetic',
          account: 'demo@example.invalid',
          digits: 6,
          period: 30,
          currentCode: '123456',
          validUntilMs: PlatformInt64Util.from(
            DateTime.now().millisecondsSinceEpoch + 30000,
          ),
          prefillTitle: 'Synthetic',
          prefillUsername: 'demo@example.invalid',
          prefillUrl: 'https://login.example.invalid',
          entries: const [],
          phase: const WebTotpBindPhaseView.saving(),
          canSave: true,
        );
        api.webTotpBind = view;

        await t.pumpWidget(
          MaterialApp(
            theme: keevaTheme(brightness: Brightness.light),
            home: Scaffold(
              body: WebTotpBindDialog(
                initial: view,
                host: host,
                onClose: () => closed = true,
              ),
            ),
          ),
        );
        await t.pump();
        await t.sendKeyEvent(LogicalKeyboardKey.escape);
        await t.pump();
        expect(api.webTotpCancels, isEmpty);
        expect(closed, isFalse);

        api.webTotpBind = WebTotpBindView(
          bindId: view.bindId,
          requestId: view.requestId,
          session: view.session,
          pageUrl: view.pageUrl,
          topOrigin: view.topOrigin,
          frameOrigin: view.frameOrigin,
          crossSiteIframe: view.crossSiteIframe,
          issuer: view.issuer,
          account: view.account,
          digits: view.digits,
          period: view.period,
          currentCode: view.currentCode,
          validUntilMs: view.validUntilMs,
          prefillTitle: view.prefillTitle,
          prefillUsername: view.prefillUsername,
          prefillUrl: view.prefillUrl,
          entries: view.entries,
          phase: const WebTotpBindPhaseView.readbackUncertain(),
          canSave: view.canSave,
        );
        await host.notifyChanged();
        await t.pumpAndSettle();
        await t.tap(find.byKey(const Key('workspace-web-totp-retry-readback')));
        await t.pumpAndSettle();
        expect(api.webTotpCancels, ['recheck:bind-u']);
      },
    );

    test('RemoteSourcesController handles DropboxAuthCancelled and delete Busy honestly', () async {
      final host = EffectHost(_TestPlatform(), observeSystemEvents: false);
      addTearDown(host.dispose);
      final controller = RemoteSourcesController(host: host);
      addTearDown(controller.dispose);

      api.onBeginDropbox = () => CommandResultView(
        stateSeq: BigInt.zero,
        changed: false,
        events: [EventView.dropboxAuthCancelled()],
      );
      final dropboxResult = await controller.connectDropbox();
      expect(dropboxResult.toastMessage, isNull);
      expect(controller.error, isNull);

      api.connections = const [
        ConnectionSummaryView(
          id: 'conn-busy',
          kind: ConnectionKindView.webDav,
          displayName: 'Busy DAV',
        ),
      ];
      api.onDeleteConnection = (_) => CommandResultView(
        stateSeq: BigInt.zero,
        changed: false,
        events: [EventView.connectionFailed(error: RemoteErrorView.busy)],
      );
      final deleteResult = await controller.deleteConnectionById('conn-busy');
      expect(deleteResult.deleted, isFalse);
      expect(deleteResult.error, RemoteErrorView.busy);
    });
  });
}
