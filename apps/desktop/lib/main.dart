import 'workspace_group_picker.dart';
import 'vault_sidebar.dart';
import 'vault_info_popup.dart';
import 'entry_list_row.dart';
import 'dart:async';

import 'application/vault_session_surface.dart';
import 'vault_creation_fields.dart';
import 'save_conflict_dialog.dart';
import 'entry_avatar.dart';
import 'entry_detail_layout.dart';
import 'application/entry_order.dart';
import 'application/workspace_entry_query.dart';
import 'application/workspace_group_list.dart';
import 'application/workspace_entry_detail.dart';
import 'application/workspace_native_commands.dart';
import 'application/vault_open_flow.dart';
import 'application/vault_navigation_location.dart';
import 'application/vault_workspace_layout.dart';
import 'application/vault_workspace_access.dart';
import 'platform/composition.dart';
import 'platform/contracts.dart';
import 'platform/core_runtime.dart';
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart' show ExternalLibrary;

import 'package:keeplune_ui/keeplune_ui.dart';


import 'package:flutter/foundation.dart'
    show defaultTargetPlatform, listEquals, kDebugMode, debugPrint;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'bridge/editing_authorization.dart' as editing_authorization;
import 'bridge/recovery_state.dart';
import 'bridge/session_write_state.dart' show readCleanSessionWriteState;
import 'bridge/quick_unlock.dart' as quick_bridge;
import 'application/action_registry.dart';
import 'application/app_preferences.dart';
import 'application/entry_shortcuts.dart';
import 'application/window_navigation.dart';
import 'application/window_session.dart';
import 'application/draft_history.dart';
import 'application/draft_dialogs.dart';
import 'application/draft_form.dart';
import 'application/draft_submission.dart';
import 'application/draft_save.dart';
import 'application/mutation_save.dart';
import 'application/move_mutation_dialog.dart';
import 'application/recycle_mutation_dialog.dart';
import 'application/draft_lifecycle.dart';
import 'application/draft_attachments.dart';
import 'password_generator.dart';
import 'bridge/password_generation.dart' as password_tools;
import 'platform/content_actions.dart' show GuardedSensitiveClipboard;
import 'history_dialog.dart';
import 'application/entry_supplemental_flow.dart';
import 'application/history_mutation.dart';
import 'credentials_dialog.dart';
import 'preferences_dialog.dart';
import 'platform/settings_window_access.dart';
import 'settings_window.dart';
import 'vault_settings_dialog.dart';
import 'bridge/vault_unlock.dart';
import 'platform/protected_clipboard.dart';
import 'secure_input.dart';
import 'entry_workspace.dart';
import 'bridge/entry_workspace.dart' show requireEditorBaseRevision;
import 'group_editor_dialog.dart';
import 'group_labels.dart';
import 'entry_templates.dart';
import 'bridge/editing_state.dart';
import 'bridge/structural_undo.dart';
import 'application/structural_undo_save.dart';
import 'application/accepted_mutation_save.dart';
import 'platform/safe_write_access.dart' show SafeWriteAccess;
import 'src/rust/api.dart'
    hide
        executeStructuralHistory,
        BridgeHostState,
        BridgeHostSession,
        BridgeEntryPage,
        BridgeEntrySummary;

import 'application/app_entry.dart';
import 'application/document_vaults.dart'
    show bindDocumentVaultEntry, documentVaultFactoryProvider;
import 'application/vault_access_page.dart';
import 'application/vault_entry_binding.dart';
import 'application/scoped_vault_source.dart';
import 'keelune_theme.dart';
import 'vault_name_label.dart' show vaultFileLabel;

void main() {
  late final PlatformServices services;
  ProtectedClipboardBinding(
    () => services.clipboard,
    readLifetime: () async {
      final preferences = services.requirePreferenceReader();
      return AppPreferences.decodeStored(await preferences.read()).clipboardSeconds;
    },
  );
  services = createPlatformServices(defaultTargetPlatform);
  registerKeepluneFontLicenses();
  runApp(
    ProviderScope(
      overrides: [platformServicesProvider.overrideWithValue(services)],
      child: const KeepluneApp(),
    ),
  );
}

@pragma('vm:entry-point')
void settingsMain() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(SettingsWindowApp(
    access: const ChannelSettingsWindowAccess(),
    initializeRuntime: () => initializeRustRuntime(
      ExternalLibrary.process(iKnowHowToUseIt: true),
    ),
  ));
}

class KeepluneApp extends StatelessWidget {
  const KeepluneApp({
    super.key,
    this.home = const AppEntry(buildWindow: buildVaultWindow),
  });

  final Widget home;

  @override
  Widget build(BuildContext context) => ProviderScope(
    child: Consumer(
      builder: (context, ref, _) => KeeluneAppShell(
        themeMode: ref.watch(appPreferencesProvider).themeMode,
        secureInput: ref.watch(platformServicesProvider).secureInput,
        home: home,
      ),
    ),
  );
}

class _PreferenceVaultWindow extends ConsumerWidget {
  const _PreferenceVaultWindow();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return VaultWindow(
      listDensity: ref.watch(appPreferencesProvider).listDensity,
    );
  }
}

Widget buildVaultWindow() => const _PreferenceVaultWindow();

class VaultWindow extends StatelessWidget {
  final String listDensity;
  const VaultWindow({
    super.key,
    this.listDensity = 'standard',
  });
  @override
  Widget build(BuildContext context) => ProviderScope(
    overrides: [
      draftHistoryProvider.overrideWith(DraftHistoryController.new),
      draftFormProvider.overrideWith(DraftFormController.new),
      draftLifecycleProvider.overrideWith(DraftLifecycleController.new),
      draftAttachmentsProvider.overrideWith(DraftAttachmentsController.new),
    ],
    child: _VaultWindowBody(listDensity: listDensity),
  );
}

class _VaultWindowBody extends ConsumerStatefulWidget {
  const _VaultWindowBody({
    required this.listDensity,
  });
  final String listDensity;
  @override
  ConsumerState<_VaultWindowBody> createState() => _VaultWindowState();
}

class _VaultWindowState extends ConsumerState<_VaultWindowBody> {
  final password = TextEditingController(), filter = TextEditingController();
  final searchFocus = FocusNode();
  final entryListFocus = FocusNode();
  final inspectorActionFocus = FocusNode();
  Timer? timer;
  Timer? recycleNoticeTimer;
  ({BridgeUnlockState session, String message, VoidCallback? undo})? recycleNotice;
  String? error;
  final entrySelection = WorkspaceEntrySelection();
  String? get selected => entrySelection.id;
  String? get name => mounted ? sessionController.selectedFilename : null;
  String? get vaultTitle => mounted ? sessionController.vaultTitle : null;
  String? get sourceSelection => mounted ? sessionController.selectedSource : null;
  VaultRecoveryStatus recovery = VaultRecoveryStatus.none;
  int get groupTotal => groupList.total;
  String? get selectedGroup => sidebarLocation.group;
  final inspector = WorkspaceEntryDetailState();
  BridgeEntryDetail? get selectedDetail => inspector.snapshot?.detail;
  int? get detailRevision => selectedDetail?.revision.toInt();
  bool get selectedRecycled => selectedDetail?.location?.recycled == true;
  String? get selectedEntryGroup => selectedDetail?.location?.group;
  String? get selectedTitle => entrySelection.summary?['title'] as String?;
  Uint8List? get selectedIconBytes => entrySelection.icon;

  GroupLocation get selectedGroupLocation => entryGroupLocation(
    selectedEntryGroup,
    groupLocationNode,
    fallbackName: selectedDetail?.location?.name,
  );

  bool get recycledGroup =>
      groups.any((g) => g['id'] == selectedGroup && g['recycled'] == true);

  String get workspaceGroupLabel {
    final id = workspaceGroup;
    if (id == null) return '密码库根目录';
    final group = groups.where((group) => group['id'] == id).firstOrNull;
    for (final value in [group?['path'], group?['name']]) {
      if (value is String && value.trim().isNotEmpty) return value.trim();
    }
    if (id == selectedEntryGroup) {
      final label = selectedGroupLocation.label;
      if (label != null) return label;
    }
    return group != null && (group['depth'] == 0 || group['parent'] == null)
        ? '密码库根目录'
        : '当前分组';
  }

  final groupList = WorkspaceGroupList();
  List<Map<String, dynamic>> get groups => groupList.pickerGroups;
  Map<String, Map<String, dynamic>> get groupIndex => groupList.pickerIndex;
  GroupLocationNode? groupLocationNode(String id) => groupList.locationNode(id);

  VaultSelectionAccess<VaultLocation> get vaultLocations =>
      ref.read(platformServicesProvider).requireVaultFiles();
  late final vaultOpenFlow = VaultOpenFlow<VaultLocation>.forWindow(
    session: sessionController,
    isWindowActive: () => mounted,
    files: vaultLocations,
    history: ref.read(platformServicesProvider).recentHistory,
    resolveCreated: (created) async => created,
    prepareReplacement: prepareVaultReplacement,
    revokeSelectionCapabilities: invalidateClipboardPresentation,
    canOpen: canStartWindowEntryAction,
    onOpeningChanged: () {
      if (mounted) setState(() {});
    },
    onSelectionStarted: () => setState(() {
      error = null;
      vaultReselectionAvailable = false;
    }),
    onOpenFailure: (issue) => setState(() => failure(issue)),
    onReleaseFailure: (message) {
      if (mounted) setState(() => error = message);
    },
    onRememberFailure: (message) => setState(() => error = message),
  );

  List<TextEditingController> structureControllers = [];
  List<TextEditingController> historyControllers = [];
  bool dirty = false, authorized = false, editing = false, leaving = false;
  String? readOnlyReason;
  bool canEditGroupTags = false;
  WindowNavigation get navigation => ref.read(windowNavigationProvider);
  WindowNavigationController get navigationController =>
      ref.read(windowNavigationProvider.notifier);
  bool creatingVault = false;
  String? reportedInterfaceState;
  quick_bridge.QuickVaultStatus? quickStatus;
  QuickUnlockContext? quickActionContext;
  BridgeUnlockState? quickStatusSession;
  String? quickStatusSelection,
      quickQueryStamp,
      quickError,
      quickStatusError,
      quickActionPresentation;
  bool quickWorking = false;
  int quickIntent = 0, quickQuery = 0;

  bool get quickStatusCurrent =>
      !sessionController.connectionInterrupted &&
      quickStatusSelection == sourceSelection &&
      identical(quickStatusSession, token);
  bool get quickAuthenticationAvailable =>
      token == null &&
      quickStatusCurrent &&
      quickStatus?.available == true &&
      quickStatus?.state.canAuthenticate == true &&
      (recovery == VaultRecoveryStatus.none ||
          recovery == VaultRecoveryStatus.alreadySaved);

  QuickUnlockPresentation get quickPresentation => QuickUnlockPresentation(
    configured: quickStatusCurrent && quickStatus?.state.enabled == true,
    canEnable:
        quickStatusCurrent &&
        quickStatus?.available == true &&
        quickStatus?.state.canEnable == true &&
        token != null &&
        !busy &&
        !editing &&
        !leaving &&
        !quickWorking,
    canDisable:
        quickStatusCurrent &&
        quickStatus?.state.canDisable == true &&
        token != null &&
        !busy &&
        !editing &&
        !leaving &&
        !quickWorking,
    working: quickWorking,
    error: quickStatusError ?? quickError,
  );

  ReadQuickUnlockContext? get quickUnlockContext =>
      _vaultEntry.quickUnlockContext ??
      ref.read(platformServicesProvider).readQuickUnlockContext;

  Future<void> refreshQuickUnlock() async {
    if (!mounted || windowEntryBusy || editing || leaving || quickWorking ||
        sessionController.connectionInterrupted) return;
    final readContext = quickUnlockContext;
    if (readContext == null) return;
    final selection = sourceSelection,
        current = token,
        session = sessionController.value.session,
        started = operation,
        query = ++quickQuery;
    if (selection == null) return;
    bool valid() =>
        mounted &&
        query == quickQuery &&
        started == operation &&
        sourceSelection == selection &&
        identical(current, token) &&
        !quickWorking;
    try {
      final status = await quick_bridge.queryQuickUnlock(
        readContext: readContext,
        selection: selection,
        session: session,
        isCurrent: valid,
      );
      if (!valid()) return;
      setState(() {
        quickStatus = status;
        quickStatusSelection = selection;
        quickStatusSession = current;
        quickStatusError = null;

      });
    } on UnimplementedError {
      rethrow;
    } catch (_) {
      if (valid())
        setState(() {
          quickStatus = null;
          quickStatusSelection = selection;
          quickStatusSession = current;
          quickStatusError = '暂时无法读取快速解锁状态，请稍后重试。';
        });
    }
  }

  Future<void> changeQuickUnlock(bool enabled, {String? presentation}) async {
    if (!mounted || busy || editing || leaving || quickWorking) return;
    final readContext = quickUnlockContext;
    if (readContext == null) return;
    final selection = sourceSelection,
        current = token,
        session = sessionController.value.session,
        started = operation,
        intent = ++quickIntent;
    if (selection == null || session == null) return;
    bool valid() =>
        mounted &&
        intent == quickIntent &&
        started == operation &&
        selection == sourceSelection &&
        identical(current, token);
    setState(() {
      quickWorking = true;
      busy = true;
      quickError = null;
      quickActionPresentation = presentation;
    });
    try {
      final context = await readContext(selection);
      if (!valid()) return;
      quickActionContext = context;
      final result = await quick_bridge.configureQuickUnlock(
        context: context,
        session: session,
        enabled: enabled,
        operation: intent,
        isCurrent: valid,
      );
      if (!valid()) return;
      setState(() {
        quickStatus = quick_bridge.QuickVaultStatus(result, context.available);
        quickStatusSelection = selection;
        quickStatusSession = current;
        quickStatusError = null;
      });
    } on UnimplementedError {
      rethrow;
    } catch (issue) {
      final failure = quick_bridge.quickUnlockError(issue);
      if (valid() && failure.code != 'cancelled' && failure.code != 'core_4')
        setState(
          () => quickError = enabled
              ? '无法开启快速解锁，请使用主密码并稍后重试。'
              : '暂时无法关闭快速解锁，请稍后重试。',
        );
    } finally {
      if (valid()) {
        setState(() {
          quickWorking = false;
          busy = false;
          quickActionContext = null;
          quickActionPresentation = null;
          quickQueryStamp = null;
        });
        await refreshQuickUnlock();
      }
    }
  }

  Future<void> cancelQuickUnlockSetting(String presentation) async {
    if (!quickWorking ||
        quickActionPresentation == null ||
        quickActionPresentation != presentation)
      return;
    final status = quickActionContext,
        started = operation,
        current = token,
        selection = sourceSelection,
        canceledOperation = quickIntent;
    bool valid() =>
        mounted &&
        quickWorking &&
        canceledOperation == quickIntent &&
        started == operation &&
        identical(current, token) &&
        selection == sourceSelection;
    try {
      if (status != null)
        await quick_bridge.cancelQuickUnlock(status, canceledOperation);
    } on PlatformException {
      if (valid()) setState(() => quickError = '无法确认取消快速解锁，请等待当前操作完成。');
      return;
    }
    if (!valid()) return;
    setState(() {
      quickIntent++;
      quickWorking = false;
      busy = false;
      quickActionContext = null;
      quickActionPresentation = null;
      quickQueryStamp = null;
    });
    await refreshQuickUnlock();
  }

  Future<void> unlockWithBiometrics() async {
    if (!quickAuthenticationAvailable || windowEntryBusy || editing || leaving) return;
    try {
      final document = _vaultEntry.unlockQuick;
      if (document != null) {
        await document();
        return;
      }
      await unlockScopedVault(
        usingPassword: false,
        authenticate: (selection, isCurrent) => unlockVaultWithBiometrics(
          access: ref.read(platformServicesProvider).requireVaultUnlockAccess(),
          selection: selection,
          isCurrent: isCurrent,
        ),
        authenticateRecovery: null,
      );
    } on PlatformException catch (issue) {
      if (mounted && issue.code != 'cancelled') setState(() => failure(issue));
    } finally {
      if (mounted) {
        quickQueryStamp = null;
        unawaited(refreshQuickUnlock());
      }
    }
  }

  BuildContext? editorContext;
  final draftDialogs = DraftDialogs();
  final creationDialog = VaultCreationDialogFlow();
  List<EntryDraftField> workspaceFields = [];
  DraftAttachmentsController get draftAttachmentsController =>
      ref.read(draftAttachmentsProvider.notifier);
  DraftAttachments get draftAttachments => ref.read(draftAttachmentsProvider);
  List<Map<String, dynamic>> get workspaceAttachments =>
      List.unmodifiable(draftAttachments.existing.map((item) => item.toMap()));
  List<Map<String, dynamic>> get workspaceAddedAttachments =>
      List.unmodifiable(draftAttachments.added.map((item) => item.toMap()));
  Set<String> get workspaceRemovedAttachments => draftAttachments.removed;

  DraftLifecycleController get draftLifecycleController =>
      ref.read(draftLifecycleProvider.notifier);
  DraftLifecycle get draftLifecycle =>
      mounted ? ref.read(draftLifecycleProvider) : const DraftLifecycle();
  int get workspaceInstance => mounted ? draftLifecycle.instance : -1;
  bool get workspaceOpen => draftLifecycle.open;
  bool get workspaceLoading => draftLifecycle.loading;
  bool get workspaceSaving => draftLifecycle.saving;
  bool workspaceGenerating = false, selectingWorkspaceAttachment = false;
  bool get workspaceStaged => draftLifecycle.staged;
  int workspaceAttachmentTotal = 0;
  bool loadingMoreWorkspaceAttachments = false;
  int? workspaceBaseRevision;
  String? workspaceAcceptedEntryId;
  BridgeUnlockState? mutationBlockedSession;
  bool get mutationBlocked =>
      token != null && identical(token, mutationBlockedSession);
  void requireConfirmedMutationState() {
    if (mutationBlocked)
      throw PlatformException(
        code: 'mutation_unconfirmed',
        message: '无法确认上次修改结果，请关闭后重新打开密码库核对',
      );
  }

  MutationSaveCoordinator mutationCoordinator(
    BridgeUnlockState? current,
    int started,
  ) => MutationSaveCoordinator(
    onUnconfirmed: () {
      if (mounted &&
          started == operation &&
          current != null &&
          identical(current, token)) {
        setState(() {
          mutationBlockedSession = current;
          error = '无法确认修改结果，请关闭后重新打开密码库核对';
        });
      }
    },
  );
  bool publishMutationReceipt(
    AcceptedMutationSaveCoordinator receipt,
    BridgeUnlockState? current,
  ) {
    final revision = receipt.pendingRevision;
    if (!mounted || current == null || !identical(current, token) || revision == null) {
      return false;
    }
    // Keep the version even after clearing a saved receipt. A late response
    // from the same session cannot make an older mutation pending again.
    if (!recordNewerRevision(revision)) return false;
    pendingWorkspaceSave = receipt;
    return true;
  }

  bool recordNewerRevision(int revision) {
    final latest = latestKnownMutationRevision;
    if (latest != null && revision <= latest) return false;
    latestKnownMutationRevision = revision;
    return true;
  }

  void clearSavedMutation(AcceptedMutationSaveCoordinator? receipt) {
    if (identical(receipt, pendingWorkspaceSave)) pendingWorkspaceSave = null;
  }

  bool workspaceSubmissionBlocked = false;
  AcceptedMutationSaveCoordinator workspaceReceipt =
      AcceptedMutationSaveCoordinator();
  AcceptedMutationSaveCoordinator? pendingWorkspaceSave;
  int? latestKnownMutationRevision;

  bool get workspaceCreating => draftLifecycle.creating;
  DraftForm get draftForm => ref.read(draftFormProvider);
  DraftFormController get draftFormController =>
      ref.read(draftFormProvider.notifier);
  List<String> get workspaceTags => draftForm.tags;
  set workspaceTags(List<String> value) =>
      draftFormController.update(tags: value);
  List<String> get workspaceInitialTags => draftForm.initialTags;
  set workspaceInitialTags(List<String> value) =>
      draftFormController.update(initialTags: value);
  EntryTemplate get workspaceTemplate => draftForm.template;
  set workspaceTemplate(EntryTemplate value) =>
      draftFormController.update(template: value);
  String? get workspaceGroup => draftForm.group;
  set workspaceGroup(String? value) =>
      draftFormController.update(group: () => value);
  String? get workspaceInitialGroup => draftForm.initialGroup;
  set workspaceInitialGroup(String? value) =>
      draftFormController.update(initialGroup: () => value);
  String? get workspaceError => draftForm.error;
  set workspaceError(String? value) =>
      draftFormController.update(error: () => value);
  bool _busy = false;
  bool get busy => _busy || openingFlow.selecting;
  set busy(bool value) => _busy = value;
  bool get loadingDetail => inspector.loading;
  int selectionRequest = 0;
  final entryList = WorkspaceEntryListState();
  int get offset => entryList.offset;
  int get total => entryList.total;
  WindowSessionController get sessionController =>
      ref.read(windowSessionProvider);
  // Late callbacks may inspect these after unmount; never read a disposed ref.
  int get operation => mounted ? sessionController.value.operation : -1;
  BridgeUnlockState? get token =>
      mounted ? sessionController.value.session : null;
  RustVaultWorkspaceAccess createWorkspaceAccess(
    BridgeUnlockState session,
    bool Function() current, {
    required SafeWriteAccess Function()? writeAccess,
  }) {
    final services = ref.read(platformServicesProvider);
    final preferences = ref.read(appPreferencesProvider.notifier);
    return RustVaultWorkspaceAccess(
      session,
      current,
      content: VaultWorkspaceContent.fromServices(
        services,
        preferences.readClipboardLifetime,
        clipboardEntryTitle: (id) => selected == id ? selectedTitle : null,
      ),
      platformEntryMetadata: services.entryMetadataStore,
      vaultNavigationStore: services.vaultNavigationStore,
      writeAccess: writeAccess,
      authorizeWrite: () => authorizeSelectedEditing(
        selection: session.selection,
        session: session,
        isCommandCurrent: current,
      ),
      onWriteAuthorizationChanged: (canSave) {
        if (mounted && current()) {
          setState(() {
            authorized = canSave;
            readOnlyReason = canSave ? null : '当前会话无法安全保存到原文件。';
          });
        }
      },
    );
  }

  late final VaultEntryBinding _vaultEntry;
  VaultOpening get openingFlow => _vaultEntry.opening;
  bool get windowEntryBusy => busy || openingFlow.opening || _vaultEntry.busy();
  bool get entryRestoring => openingFlow.restoring;
  bool navigationChosen = false;
  bool groupReadFailed = false;

  RustVaultWorkspaceAccess? get workspaceAccess =>
      mounted ? sessionController.workspace : null;

  bool get canWriteVault => authorized && workspaceAccess?.writeAccess != null;

  List<Map<String, dynamic>> get entries => entryList.entries;
  final Set<String> favoriteIDs = {};
  bool get favoritesOnly => sidebarLocation.favorites;
  String? get tagFilter => navigation.tagFilter;
  EntryListSort get entrySort => ref.read(windowNavigationProvider).entrySort;
  bool get loadingFilteredEntries => entryList.loading;
  String? get entryListError => entryList.error;
  DraftHistoryController get draftHistoryController =>
      ref.read(draftHistoryProvider.notifier);
  final workspaceReplay = EntryDraftReplay();
  bool get canActOnEntry =>
      mounted &&
      token != null &&
      selected != null &&
      !busy &&
      !editing &&
      !leaving;
  bool get canEditEntry =>
      !mutationBlocked && canActOnEntry && canWriteVault;
  bool entrySelectionShortcutContext({bool activation = false}) {
    if (!mounted ||
        token == null ||
        busy ||
        editing ||
        leaving ||
        workspaceOpen ||
        focusSnapshotPending ||
        textUndoFocus ||
        secureUndoFocus ||
        searchFocus.hasFocus ||
        ModalRoute.of(context)?.isCurrent == false)
      return false;
    return workspaceEntrySelectionHasFocus(
      search: searchFocus,
      entries: entryListFocus,
      inspector: inspectorActionFocus,
      activation: activation,
    );
  }

  bool get canActivateEntrySelection =>
      entrySelectionShortcutContext(activation: true) &&
      canEditEntry &&
      !loadingDetail &&
      detailRevision != null &&
      !selectedRecycled;
  bool get canRecycleEntrySelection =>
      entrySelectionShortcutContext() &&
      !recycledGroup &&
      canEditEntry &&
      !loadingDetail &&
      detailRevision != null &&
      !selectedRecycled;

  VoidCallback? commandHandler(AppCommand command) => commands.callback(command);

  late final nativeCommands = WorkspaceNativeCommands(commands);

  BridgeStructuralHistory? structuralHistory;
  BridgeUnlockState? structuralHistorySession;
  int structuralQuery = 0;
  TextEditingController? focusedUndoTextController;

  BuildContext? undoFocus;
  bool focusSnapshotPending = false;
  bool textUndoFocus = false,
      secureUndoFocus = false,
      textCanUndo = false,
      textCanRedo = false;
  bool undoEnabled(bool redo) {
    if (mutationBlocked) return false;
    if (focusSnapshotPending) return false;
    if (secureUndoFocus) return false;
    if (workspaceOpen && (workspaceSaving || workspaceStaged)) return false;
    if (textUndoFocus) return redo ? textCanRedo : textCanUndo;
    if (workspaceOpen) {
      final history = ref.read(draftHistoryProvider);
      return !workspaceSaving &&
          !workspaceStaged &&
          (redo ? history.canRedo : history.canUndo);
    }
    final state = structuralHistory;
    return canWriteVault &&
        !busy &&
        !editing &&
        !leaving &&
        !dirty &&
        pendingWorkspaceSave == null &&
        identical(structuralHistorySession, token) &&
        state != null &&
        !state.pending &&
        state.blocked == BridgeStructuralHistoryBlocked.none &&
        (redo ? state.canRedo : state.canUndo);
  }

  String undoTitle(bool redo) {
    final prefix = redo ? '重做' : '撤销';
    if (textUndoFocus || workspaceOpen || secureUndoFocus) return prefix;
    if (!identical(structuralHistorySession, token)) return prefix;
    final kind = redo
        ? structuralHistory?.redoKind
        : structuralHistory?.undoKind;
    final name = structuralActionTitle(kind);
    return name.isEmpty ? prefix : '$prefix$name';
  }

  void undoFocusChanged() {
    releaseUndoTextFocus();
    undoTextChanged();
  }

  void releaseUndoTextFocus() {
    focusedUndoTextController?.removeListener(undoTextChanged);
    focusedUndoTextController = null;
    focusSnapshotPending = true;
    undoFocus = null;
    textUndoFocus = false;
    secureUndoFocus = false;
    textCanUndo = false;
    textCanRedo = false;
  }

  void undoTextChanged() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final context = FocusManager.instance.primaryFocus?.context;
      try {
        if (context == null || !context.mounted) {
          releaseUndoTextFocus();
          focusSnapshotPending = false;
        } else {
          final editable = context
              .findAncestorStateOfType<EditableTextState>()
              ?.widget;
          final widget = context.widget;
          final controller = widget is EditableText
              ? widget.controller
              : editable?.controller;
          if (!identical(controller, focusedUndoTextController)) {
            focusedUndoTextController?.removeListener(undoTextChanged);
            focusedUndoTextController = controller;
            controller?.addListener(undoTextChanged);
          }
          undoFocus = context;
          textUndoFocus = controller != null;
          secureUndoFocus = protectedInputHasFocus(context);
          textCanUndo =
              textUndoFocus &&
              Actions.handler(
                    context,
                    const UndoTextIntent(SelectionChangedCause.keyboard),
                  ) !=
                  null;
          textCanRedo =
              textUndoFocus &&
              Actions.handler(
                    context,
                    const RedoTextIntent(SelectionChangedCause.keyboard),
                  ) !=
                  null;
          focusSnapshotPending = false;
        }
      } on FlutterError {
        // Focus can briefly refer to a route removed in this frame. Do not
        // traverse its deactivated element or fall through to vault history.
        releaseUndoTextFocus();
      }
      setState(() => reportedInterfaceState = null);
    });
  }

  Future<void> refreshStructuralHistory() async {
    final current = token, started = operation, request = ++structuralQuery;
    final workspace = workspaceAccess;
    if (workspace == null || !canWriteVault) {
      if (mounted) setState(() => structuralHistory = null);
      return;
    }
    bool valid() =>
        mounted &&
        started == operation &&
        identical(current, token) &&
        request == structuralQuery;
    try {
      final state = await workspace.structuralHistory(isCommandCurrent: valid);
      if (valid())
        setState(() {
          structuralHistory = state;
          structuralHistorySession = current;
        });
    } on UnimplementedError {
      rethrow;
    } catch (_) {
      if (valid()) setState(() => structuralHistory = null);
    }
  }

  Future<void> dispatchUndoRedo(bool redo, {BridgeStructuralHistory? expected}) async {
    if (expected != null &&
        (textUndoFocus || secureUndoFocus || workspaceOpen ||
          !identical(structuralHistorySession, token) || structuralHistory != expected)) return;
    if (!undoEnabled(redo)) return;
    if (textUndoFocus) {
      if (redo) {
        Actions.maybeInvoke(
          undoFocus!,
          const RedoTextIntent(SelectionChangedCause.keyboard),
        );
      } else {
        Actions.maybeInvoke(
          undoFocus!,
          const UndoTextIntent(SelectionChangedCause.keyboard),
        );
      }
      return;
    }
    if (workspaceOpen) {
      if (redo) {
        await commands.invoke(AppCommand.redoDraft);
      } else {
        await commands.invoke(AppCommand.undoDraft);
      }
      return;
    }
    final current = token,
        state = structuralHistory,
        started = operation,
        retainedSelection = selected;
    final workspace = workspaceAccess;
    if (current == null || workspace == null || state == null) return;
    bool valid() =>
        mounted && started == operation && identical(current, token);
    final coordinator = StructuralUndoSaveCoordinator();
    setState(() {
      busy = true;
      error = null;
    });
    (Object, StackTrace)? attemptFailure;
    try {
      final outcome = await coordinator.retryConfirmed(
        context: BridgeSaveFailureContext.structuralUndo,
        isCurrent: valid,
        attempt: () async {
          attemptFailure = null;
          try {
            final saved = await workspace.applyStructuralHistory(
              expected: state,
              redo: redo,
              coordinator: coordinator,
              isCommandCurrent: valid,
              saveRevision: (revision) => saveBoundSession(
                current,
                expectedRevision: revision,
                isCommandCurrent: valid,
                refreshHistory: false,
              ),
              onAccepted: (_) => setState(() {
                if (publishMutationReceipt(coordinator, current)) dirty = true;
              }),
            );
            return BridgeConfirmedMutationAttempt(saved: saved, revoked: !saved);
          } catch (issue, trace) {
            attemptFailure = (issue, trace);
            return BridgeConfirmedMutationAttempt(
              saved: false,
              revoked: false,
              failure: issue is PlatformException ? issue.code : 'workspace_unconfirmed',
            );
          }
        },
        confirmRetry: (notice) async {
          final previous = editorContext;
          final retry = await showDialog<bool>(
            context: context,
            barrierDismissible: false,
            builder: (dialog) {
              editorContext = dialog;
              return structuralHistoryRetryDialog(
                dialog,
                redo: redo,
                backupFailed: notice.backupFailed,
              );
            },
          );
          if (valid()) editorContext = previous;
          return retry == true;
        },
      );
      if (!valid() || outcome == BridgeConfirmedMutationOutcome.revoked) return;
      if (outcome == BridgeConfirmedMutationOutcome.conflict) {
        await resolveSaveConflict(started);
        return;
      }
      if (outcome == BridgeConfirmedMutationOutcome.failed) {
        if (attemptFailure case (final issue, final trace)) {
          if (issue is! PlatformException) Error.throwWithStackTrace(issue, trace);
          if (issue.code != 'undo_cancelled') setState(() => failure(issue));
        }
        if (coordinator.pendingRevision == null) await refreshStructuralHistory();
        return;
      }
      try {
        final refreshGeneration = presentationFailureGeneration;
        Future<bool> refreshSucceeded() async {
          if (!valid()) return false;
          if (presentationFailureGeneration != refreshGeneration) {
            await reloadSavedContent(allowBusy: true);
            return false;
          }
          return true;
        }

        await loadGroups();
        if (!await refreshSucceeded()) return;
        if (selectedGroup != null &&
            groups.length == groupTotal &&
            !groups.any((group) => group['id'] == selectedGroup)) {
          navigationController.clearGroup();
        }
        await page(0);
        if (!await refreshSucceeded()) return;
        if (entries.any((entry) => entry['id'] == retainedSelection)) {
          await selectRefreshedEntry(retainedSelection);
          if (!await refreshSucceeded()) return;
        }
        await refreshStructuralHistory();
      } on PlatformException {
        if (valid()) await reloadSavedContent(allowBusy: true);
      }
    } finally {
      if (valid()) {
        setState(() => busy = false);
      }
    }
  }

  bool canStartWindowEntryAction() =>
      mounted && !windowEntryBusy && !editing && !leaving && !creatingVault;

  bool canChangeVaultFromWindow() =>
      canStartWindowEntryAction() && !workspaceOpen;

  Map<AppCommand, CommandBinding> windowEntryBindings() {
    return vaultEntryCommands(
      canChangeSelection: canChangeVaultFromWindow,
      open: open,
      hasOpenFeedback: () => vaultAccessFeedback.message != null ||
          openingFlow.candidateFileFailure != null,
      create: newVault,
      canLock: () => mounted && (token != null || windowEntryBusy),
      lock: lock,
    );
  }

  late final ActionRegistry commands =
      ActionRegistry(
          {
            AppCommand.undoDraft: CommandBinding(
              enabled: () =>
                  workspaceOpen &&
                  !workspaceSaving &&
                  !workspaceStaged &&
                  !workspaceSubmissionBlocked &&
                  ref.read(draftHistoryProvider).canUndo,
              execute: undoWorkspace,
            ),
            AppCommand.redoDraft: CommandBinding(
              enabled: () =>
                  workspaceOpen &&
                  !workspaceSaving &&
                  !workspaceStaged &&
                  !workspaceSubmissionBlocked &&
                  ref.read(draftHistoryProvider).canRedo,
              execute: redoWorkspace,
            ),
            AppCommand.undo: CommandBinding(
              enabled: () => undoEnabled(false),
              execute: () => dispatchUndoRedo(false),
            ),
            AppCommand.redo: CommandBinding(
              enabled: () => undoEnabled(true),
              execute: () => dispatchUndoRedo(true),
            ),
            AppCommand.entryEditSelection: CommandBinding(
              enabled: () => canActivateEntrySelection,
              execute: () => commands.invoke(AppCommand.editEntry),
            ),
            AppCommand.recycleSelection: CommandBinding(
              enabled: () => canRecycleEntrySelection,
              execute: () => changeRecycle('trash_entry', trashOnly: true),
            ),
            AppCommand.editEntry: CommandBinding(
              enabled: () => canEditEntry && !selectedRecycled,
              execute: openEntryWorkspace,
            ),
            AppCommand.favoriteEntry: CommandBinding(
              enabled: () => canActOnEntry,
              execute: () => toggleFavorite(selected!),
            ),
            AppCommand.moveEntry: CommandBinding(
              enabled: () => canEditEntry && !selectedRecycled,
              execute: () => moveItem(),
            ),
            AppCommand.trashEntry: CommandBinding(
              enabled: () => canEditEntry && !selectedRecycled,
              execute: () => changeRecycle('trash_entry'),
            ),
            AppCommand.restoreEntry: CommandBinding(
              enabled: () => canEditEntry && selectedRecycled,
              execute: () => changeRecycle('restore_entry'),
            ),
            AppCommand.deleteEntry: CommandBinding(
              enabled: () => canEditEntry && selectedRecycled,
              execute: () => changeRecycle('delete_entry'),
            ),
            AppCommand.attachments: CommandBinding(
              enabled: () => canActOnEntry,
              execute: showAttachments,
            ),
            AppCommand.history: CommandBinding(
              enabled: () => canActOnEntry,
              execute: showHistory,
            ),
            ...windowEntryBindings(),
            AppCommand.settings: CommandBinding(
              enabled: () {
                if (!mounted) return false;
                return ref.read(platformServicesProvider).settingsPresentation.openWindow != null ||
                    canOpenInlinePreferences();
              },
              execute: showPreferences,
            ),
            AppCommand.vaultSettings: CommandBinding(
              enabled: () =>
                  !mutationBlocked &&
                  mounted &&
                  token != null &&
                  !busy &&
                  !editing &&
                  !leaving,
              execute: showVaultSettings,
            ),
            ...workspaceNavigationCommands.bindings(
              navigation: () => navigationController,
              canFind: canNavigateWorkspace,
              canToggleSidebar: canNavigateWorkspace,
              hasSelection: () => selected != null,
              searchFocus: searchFocus,
              search: filter,
            ),
            AppCommand.newEntry: CommandBinding(
              enabled: () =>
                  !mutationBlocked &&
                  mounted &&
                  canWriteVault &&
                  !busy &&
                  !editing &&
                  !leaving &&
                  !recycledGroup,
              execute: openCreateWorkspace,
            ),
            AppCommand.save: CommandBinding(
              enabled: () =>
                  !mutationBlocked &&
                  mounted &&
                  canWriteVault &&
                  !busy &&
                  !leaving &&
                  workspaceOpen &&
                  !workspaceSaving &&
                  !draftDialogs.isOpen &&
                  !workspaceGenerating &&
                  !selectingWorkspaceAttachment &&
                  !workspaceLoading &&
                  !workspaceSubmissionBlocked &&
                  (workspaceCreating || workspaceStaged || hasWorkspaceEdits),
              execute: saveEntryWorkspace,
            ),
          },
          captureContext: () => (operation, token, selectionRequest),
          isContextCurrent: (stamp) =>
              mounted && stamp == (operation, token, selectionRequest),
          onResult: (result) {
            if (result.disposition == CommandDisposition.failed && mounted) {
              setState(() => error = '无法完成此操作，请重试。');
            }
          },
        )
        ..registerArgument(
          groupEditorCommand,
          ArgumentBinding<GroupEditorRequest>(
            enabled: (request) =>
                !mutationBlocked &&
                mounted &&
                !busy &&
                !editing &&
                !leaving &&
                !recycledGroup &&
                canWriteVault &&
                (request.id == null ||
                    groups.any(
                      (group) =>
                          group['id'] == request.id &&
                          group['recycle_bin'] != true &&
                          group['recycled'] != true,
                    )) &&
                (request.parent == null ||
                    groups.any(
                      (group) =>
                          group['id'] == request.parent &&
                          group['recycle_bin'] != true &&
                          group['recycled'] != true,
                    )),
            execute: (request) => editGroup(
              group: request.id == null
                  ? null
                  : groups.firstWhere((group) => group['id'] == request.id),
              parent: request.parent,
            ),
          ),
        )
        ..registerArgument(
          groupOperationCommand,
          ArgumentBinding<GroupOperationRequest>(
            enabled: canPerformGroupOperation,
            execute: (request) {
              final group = groups.firstWhere(
                (group) => group['id'] == request.id,
              );
              if (request.operation == GroupOperation.move)
                return moveItem(group: group, dropTarget: request.destination);
              return changeRecycle(switch (request.operation) {
                GroupOperation.trash => 'trash_group',
                GroupOperation.restore => 'restore_group',
                GroupOperation.delete => 'delete_group',
                GroupOperation.emptyRecycleBin => 'empty_recycle_bin',
                GroupOperation.move => throw StateError('handled above'),
              }, group: group);
            },
          ),
        );

  late final ClipboardContext? clipboardContext =
      switch (ref.read(platformServicesProvider).clipboard) {
        ClipboardContext context => context,
        _ => null,
      };
  late final WorkspaceWindow? workspaceWindow =
      ref.read(platformServicesProvider).windowForPresentation;
  void Function()? _detachWindowEvents;

  Future<void> initializePublishedWorkspace(
    RustVaultWorkspaceAccess access, {
    void Function(PlatformException)? onEditingReadFailure,
  }) async {
    return sessionController.initializeWorkspaceOnce(access, (sessionIsCurrent) {
      final started = operation;
      bool current() => mounted && sessionIsCurrent();
      if (current()) password.clear();
      if (current()) unawaited(openingFlow.refreshRecent());
      return navigationController.initializeWorkspace(
        access: access,
        groups: groupList,
        isCurrent: current,
        prepare: () async {
          await loadEntryMetadata();
          if (!current()) return;
          try {
            await refreshEditingState();
          } on PlatformException catch (failure) {
            if (!current()) return;
            if (onEditingReadFailure == null) rethrow;
            onEditingReadFailure(failure);
          }
        },
        loadGroups: loadGroups,
        loadEntries: () => page(0, started: started),
        restoreEnabled: () => ref.read(appPreferencesProvider).restoreNavigation,
        hasExplicitNavigation: () => navigationChosen || filter.text.isNotEmpty,
      );
    });
  }

  ProviderSubscription<int>? _sessionViewSubscription;

  Future<void> initializeRetainedWorkspace(RustVaultWorkspaceAccess access) async {
    final started = operation;
    void report(PlatformException issue) {
      if (mounted && started == operation && identical(access, workspaceAccess)) {
        setState(() => failure(issue));
      }
    }
    try {
      await initializePublishedWorkspace(access, onEditingReadFailure: report);
    } on PlatformException catch (issue) {
      report(issue);
    }
  }

  void _onVaultEntryChanged() {
    if (mounted) setState(() {});
  }

  @override
  void initState() {
    super.initState();
    final entry = ref.read(documentVaultFactoryProvider)?.call(
      sessionController,
      runWindowSaveConflict,
      initializePublishedWorkspace,
      prepareVaultReplacement,
    );
    _vaultEntry = entry == null
        ? bindScopedVaultEntry(
            opening: vaultOpenFlow,
            session: sessionController,
            services: () => ref.read(platformServicesProvider),
            isWindowActive: () => mounted,
            revokePresentation: invalidateClipboardPresentation,
            unlock: _unlockScopedWithPassword,
            onCreationFailure: (issue) => setState(() => failure(issue)),
          )
        : bindDocumentVaultEntry(entry);
    FocusManager.instance.addListener(undoFocusChanged);
    if (workspaceAccess case final access?) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && identical(workspaceAccess, access)) {
          unawaited(initializeRetainedWorkspace(access));
        }
      });
    }
    timer = Timer.periodic(const Duration(seconds: 1), (_) {
      unawaited(synchronize());
    });
    _sessionViewSubscription = ref.listenManual(
      windowSessionProvider.select((controller) => controller.viewRevision),
      (_, _) {
        if (!mounted) return;
        dismissEditor(closeCreation: false);
        setState(() {
          resetSessionView(clearCreation: !creatingVault);
          busy = false;
          leaving = false;
          error = null;
        });
      },
    );
    _vaultEntry.listen?.call(_onVaultEntryChanged);
    clipboardContext?.invalidate();
    unawaited(clipboardContext?.refresh());
    clipboardContext?.onFailure = () {
      if (mounted)
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const KToast(content: Text('未能复制内容。若使用了剪切，可撤销后重试。')));
    };
    _detachWindowEvents = workspaceWindow?.handleEvents(
      onTextAction: (action, context) {
        if (!mounted || clipboardContext?.accepts(context) != true) return;
        if (action == WindowTextAction.selectAll && entryListFocus.hasFocus) return;
        final focus = FocusManager.instance.primaryFocus?.context;
        if (focus == null) return;
        final intent = switch (action) {
          WindowTextAction.copy => CopySelectionTextIntent.copy,
          WindowTextAction.cut => const CopySelectionTextIntent.cut(
            SelectionChangedCause.keyboard,
          ),
          WindowTextAction.selectAll => const SelectAllTextIntent(
            SelectionChangedCause.keyboard,
          ),
        };
        Actions.maybeInvoke(focus, intent);
      },
      onClipboardContextChanged: () {
        clipboardContext?.invalidate();
        if (mounted) setState(() => reportedInterfaceState = null);
        unawaited(clipboardContext?.refresh());
    }, onQuickUnlockChange: (enabled, presentation) {
      if (!mounted || quickWorking) return false;
      unawaited(changeQuickUnlock(enabled, presentation: presentation));
      return quickWorking;
    }, onQuickUnlockRefresh: () {
      if (mounted) unawaited(refreshQuickUnlock());
    }, onQuickUnlockCancel: (presentation) async {
      if (mounted) await cancelQuickUnlockSetting(presentation);
    }, onCommand: (requested, context) async {
      if (!mounted) return;
      final command = nativeCommands.resolve(
        requested,
        context,
        selection: sourceSelection,
        session: sessionController.value.session,
        entryStamp: selectionRequest,
        textUndoFocused: textUndoFocus || secureUndoFocus,
      );
      if (command != null) await commands.invoke(command);
    }, onSourceInvalidated: (retiredSelection, preserveTransfer) {
      if (!mounted) return;
      final retired = sessionController.invalidateSelection(
        retiredSelection,
        preserveTransfer: preserveTransfer,
        revokeCapabilities: invalidateClipboardPresentation,
      );
      if (retired) clearAuthenticationForm();
    }, onSavePreferences: (snapshot) async {
      final next = AppPreferences.parseSnapshot(snapshot);
      if (!mounted || next == null) throw PlatformException(code: 'preferences');
      final saved = await ref.read(appPreferencesProvider.notifier).save(next);
      return saved.toMap();
    }, onCloseRequested: requestWindowClose);
    unawaited(openingFlow.restore(
      readPreference: ref.read(appPreferencesProvider.notifier).restoreRecentOnStartup,
      active: () => mounted,
      changed: () => setState(() {}),
      canReopen: canStartWindowEntryAction,
    ));
  }

  Future<bool> requestWindowClose(bool conflictExit) =>
      sessionController.approveWindowClose(
        conflictExit: conflictExit,
        isWindowActive: () => mounted,
        prepareClose: (current) async {
          final presentation = quickActionPresentation;
          if (quickWorking && presentation != null) {
            await cancelQuickUnlockSetting(presentation);
            if (!current()) return false;
          }
          if (workspaceOpen) await closeEntryWorkspace();
          if (!current() || workspaceOpen) return false;
          return mayLeave(selectionIsCurrent: current, reportFailure: true);
        },
      );

  @override
  void dispose() {
    _sessionViewSubscription?.close();
    _vaultEntry.dispose?.call(_onVaultEntryChanged);
    draftDialogs.close(afterFrame: true);
    creationDialog.close(afterFrame: true);
    settingsDialogs.close(afterFrame: true);
    standaloneGeneratorDialogs.close(afterFrame: true);
    FocusManager.instance.removeListener(undoFocusChanged);
    focusedUndoTextController?.removeListener(undoTextChanged);
    timer?.cancel();
    recycleNoticeTimer?.cancel();
    entryList.reset();
    entrySelection.clear();
    inspector.reset();
    _detachWindowEvents?.call();
    clipboardContext?.invalidate();
    clipboardContext?.onFailure = null;
    for (final field in workspaceFields) {
      field.dispose();
    }
    workspaceFields = [];
    password.dispose();
    filter.dispose();
    searchFocus.dispose();
    entryListFocus.dispose();
    inspectorActionFocus.dispose();
    super.dispose();
  }

  void clearSelection() {
    for (final controller in historyControllers) {
      controller.clear();
    }
    selectionRequest++;
    entrySelection.clear();
    inspector.reset();
  }

  final settingsDialogs = DraftDialogs(allowNested: true);

  void dismissSettingsDialogs() {
    final editor = editorContext;
    if (editor != null && editor.mounted &&
        settingsDialogs.owns(ModalRoute.of(editor))) {
      editorContext = null;
    }
    settingsDialogs.close();
  }

  void invalidateClipboardPresentation() {
    clipboardContext?.invalidate();
    unawaited(clipboardContext?.refresh());
  }

  void resetSessionView({required bool clearCreation}) {
    vaultReselectionAvailable = false;
    savedContentReloadAvailable = false;
    groupReadFailed = false;
    quickIntent++;
    quickQuery++;
    quickStatus = null;
    quickStatusSession = null;
    quickStatusSelection = null;
    quickQueryStamp = null;
    quickWorking = false;
    quickActionContext = null;
    quickActionPresentation = null;
    quickError = null;
    quickStatusError = null;
    mutationBlockedSession = null;
    releaseUndoTextFocus();
    structuralHistory = null;
    structuralHistorySession = null;
    pendingWorkspaceSave = null;
    latestKnownMutationRevision = null;
    structuralQuery++;
    retireWorkspace();
    if (clearCreation) creationDialog.clear();
    for (final controller in structureControllers) {
      controller.clear();
    }
    groupList.reset();
    favoriteIDs.clear();

    dirty = false;
    authorized = false;
    readOnlyReason = null;
    canEditGroupTags = false;
    recovery = VaultRecoveryStatus.none;
    entryList.reset();
    clearSelection();
    password.clear();
    navigationChosen = false;
    filter.clear();
  }

  Future<void> synchronize() => sessionController.checkConnection(
    isWindowActive: () => mounted && !windowEntryBusy,
    onLoss: (loss) => dispatchWindowEvent(switch (loss) {
      SessionConnectionLoss.retired => VaultWindowEvent.sessionRetired,
      SessionConnectionLoss.interrupted => VaultWindowEvent.connectionInterrupted,
    }),
  );

  void dispatchWindowEvent(VaultWindowEvent event) {
    if (!mounted) return;
    if (event == VaultWindowEvent.connectionInterrupted ||
        event == VaultWindowEvent.lockUnconfirmed) {
      sessionController.requireReopeningAfterConnectionLoss();
    }
    switch (event) {
      case VaultWindowEvent.systemLock:
        unawaited(_lockWindow(inspectRecovery: true));
      case VaultWindowEvent.sessionRetired:
      case VaultWindowEvent.connectionInterrupted:
        retireToAuthentication();
      case VaultWindowEvent.lockUnconfirmed:
        retireToAuthentication();
        setState(() => error = sessionController.unconfirmedLock().message);
      case VaultWindowEvent.detach:
        unawaited(lock(inspectRecovery: false));
      case VaultWindowEvent.background:
        // Backgrounding cancels pending authentication without locking an open vault.
        if (sessionController.hasPendingAuthentication) {
          unawaited(lock(inspectRecovery: false));
        } else if (token == null) {
          password.clear();
        }
    }
  }

  int presentationFailureGeneration = 0;
  bool savedContentReloadAvailable = false;
  bool vaultReselectionAvailable = false;
  String? _blockedAccessSelection;
  ({String? selection, String message})? _lastAccessToast;

  void showFileAccessToast(String message) {
    ScaffoldMessenger.maybeOf(context)
      ?..clearSnackBars()
      ..showSnackBar(KToast(
        behavior: SnackBarBehavior.floating,
        width: MediaQuery.sizeOf(context).width >= 392 ? 360 : null,
        content: Text(message),
      ));
  }

  ({String? message, bool canReselect}) get vaultAccessFeedback {
    final feedback = _vaultEntry.feedback();
    if (feedback != null && feedback.message != null) return feedback;
    return (message: error, canReselect: error != null && vaultReselectionAvailable);
  }

  bool get showPasswordError =>
      token == null && name != null &&
      error == invalidVaultPassword;

  void failure(Object issue) {
    final feedback = vaultFileFailureFeedback(issue) ?? (throw issue);
    vaultReselectionAvailable = feedback.canReselect;
    groupReadFailed = false;
    presentationFailureGeneration++;
    savedContentReloadAvailable = false;
    error = feedback.message ?? '无法完成操作，请重试';
  }

  Future<void> reloadSavedContent({bool allowBusy = false}) async {
    if ((!allowBusy && busy) || editing || workspaceOpen || token == null)
      return;
    final current = token, started = operation, retained = selected;
    final previousBusy = _busy;
    bool currentSession() =>
        mounted && started == operation && identical(current, token);
    final failures = presentationFailureGeneration;
    setState(() {
      busy = true;
      error = null;
      savedContentReloadAvailable = false;
    });
    try {
      await loadGroups();
      if (!currentSession()) return;
      if (presentationFailureGeneration != failures) return;
      if (selectedGroup != null &&
          groups.length == groupTotal &&
          !groups.any((group) => group['id'] == selectedGroup)) {
        navigationController.clearGroup();
      }
      await page(0);
      if (!currentSession()) return;
      if (presentationFailureGeneration != failures) return;
      if (retained != null && entries.any((entry) => entry['id'] == retained)) {
        await selectRefreshedEntry(retained);
      }
    } on UnimplementedError {
      rethrow;
    } catch (_) {
      if (currentSession()) presentationFailureGeneration++;
    } finally {
      if (currentSession()) {
        setState(() {
          busy = previousBusy;
          if (presentationFailureGeneration != failures) {
            savedContentReloadAvailable = true;
            error = '修改已保存，但暂时无法加载内容。';
          }
        });
      }
    }
  }

  VaultNavigationLocation get sidebarLocation =>
      ref.read(windowNavigationProvider).location;

  Future<void> selectSidebarSection(VaultNavigationSection section) =>
      applySidebarLocation(sidebarLocation.selectSection(section));

  Future<void> applySidebarLocation(
    VaultNavigationLocation location, {
    bool clearSearch = false,
  }) async {
    if (busy || editing || leaving) return;
    navigationChosen = true;
    await navigationController.navigateToLocation(
      location: location,
      update: setState,
      clearSelection: clearSelection,
      clearSearch: clearSearch ? filter.clear : null,
      showContent: clearSearch,
      load: page,
    );
  }

  final workspaceNavigationCommands = WorkspaceNavigationCommands();

  bool canNavigateWorkspace() =>
      mounted && token != null && !busy && !editing && !leaving;

  bool canOpenInlinePreferences() =>
      canStartWindowEntryAction() && !entryRestoring;

  Future<void> showPreferences() async {
    final started = operation;
    bool current() => mounted && started == operation;
    try {
      await runAppPreferences(
        context: context,
        ref: ref,
        isCurrent: current,
        canOpenInline: canOpenInlinePreferences,
        onDialogOpened: (dialog) => editorContext = dialog,
        onOpenChanged: (open) {
          if (!current()) return;
          if (!open) editorContext = null;
          setState(() => editing = open);
        },
      );
    } on PlatformException catch (e) {
      if (current()) setState(() => failure(e));
    }
  }

  Future<bool> open() => openSelection(openingFlow.requestOpen);

  Future<bool> openSelection(Future<bool> Function() request) async {
    if (!canChangeVaultFromWindow()) return false;
    if (error != null) setState(() => error = null);
    final opened = await request();
    if (mounted) {
      if (opened) password.clear();
      final message = openingFlow.candidateFileFailure;
      if (!opened && message != null) {
        showFileAccessToast(message);
      }
    }
    return opened;
  }

  Future<void> unlock(String secret) async {
    if (windowEntryBusy || editing) return;
    await sessionController.submitPassword(() => _vaultEntry.unlock(secret));
  }

  Future<void> _unlockScopedWithPassword(String password) {
    late final access = ref.read(platformServicesProvider).requireVaultUnlockAccess();
    return unlockScopedVault(
      usingPassword: true,
      authenticate: (selection, isCurrent) => unlockVaultWithPassword(
        access: access,
        selection: selection,
        password: password,
        isCurrent: isCurrent,
      ),
      authenticateRecovery: (selection, isCurrent) => unlockVaultForRecovery(
        access: access,
        selection: selection,
        password: password,
        isCurrent: isCurrent,
      ),
    );
  }

  Future<void> unlockScopedVault({
    required bool usingPassword,
    required VaultAuthentication authenticate,
    required VaultAuthentication? authenticateRecovery,
  }) async {
    if (!sessionController.canAuthenticateSelection) return;
    final selection = sourceSelection;
    final started = sessionController.advanceKeepingWorkspace();
    try {
      bool current() =>
          mounted && started == operation && sourceSelection == selection;
      setState(() {
        busy = true;
        error = null;
      });
      final services = ref.read(platformServicesProvider);
      final preferences = ref.read(appPreferencesProvider.notifier);
      PlatformException? recoveryEditingReadFailure;

      try {
        final result = await sessionController.unlockWorkspace(
          usingPassword: usingPassword,
          isCurrent: current,
          prepareSource: (selected, _) => bindScopedUnlockSource(
            services: services,
            isCurrent: () => sourceSelection == selected,
            readSavePolicy: preferences.readSavePolicy,
            bindWorkspace: (receipt, current, writeAccess) => createWorkspaceAccess(
              receipt.session,
              () => mounted && current(),
              writeAccess: writeAccess,
            ),
            authenticate: authenticate,
            authenticateRecovery: authenticateRecovery,
            authorizeRecovery: (selection, isCurrent) => authorizeSelectedEditing(
              selection: selection,
              session: null,
              isCommandCurrent: isCurrent,
            ),
          ),
          onConflict: (current) =>
              resolveSaveConflict(started, isCommandCurrent: current),
          onRecoveryStatus: (status) => setState(() => recovery = status),
          onRecoverySaveStarted: () {
            setState(() {
              dirty = true;
              authorized = false;
            });
            requireConfirmedMutationState();
          },
          onRecoveredSave: (resume) {
            if (resume.saved) {
              unawaited(refreshStructuralHistory());
              setState(() {
                dirty = false;
                recovery = VaultRecoveryStatus.none;
              });
            }
          },
          initialize: (access, recoveredSave) => initializePublishedWorkspace(
            access,
            onEditingReadFailure: recoveredSave != null
                ? (issue) => recoveryEditingReadFailure ??= issue
                : null,
          ),
        );
        if (result == null) return;
        final message = result.recoveredSave
            ?.messageAfterInitialization(recoveryEditingReadFailure);
        if (result.isCurrent() && message != null) {
          setState(() => error = message);
        }
      } on RecoveredWorkspaceInitializationFailure catch (issue) {
        if (issue.isCurrent()) setState(() => error = issue.message);
      } on PlatformException catch (issue) {
        if (current() && issue.code != 'cancelled') {
          setState(() => failure(issue));
        }
      }
    } finally {
      if (mounted && started == operation)
        setState(() => busy = false);
    }
  }

  void activateEntry(Map<String, dynamic> entry) {
    if (busy || editing || leaving || token == null) return;
    entryListFocus.requestFocus();
    if (selected == entry['id'] &&
        (inspector.snapshot != null || inspector.loading)) {
      if (navigation.pane != NavigationPane.detail) {
        navigationController.showContent(NavigationPane.detail);
      }
      return;
    }
    unawaited(selectEntry(entry));
  }

  final _entryContextMenus = KContextMenuController();

  Future<void> showEntryContextMenu(
    Map<String, dynamic> entry,
    Offset globalPosition,
  ) async {
    if (busy || editing || leaving || token == null) return;
    final started = operation;
    final id = entry['id'] as String;
    entryListFocus.requestFocus();
    if (selected != id) await selectEntry(entry);
    if (!mounted ||
        started != operation ||
        token == null ||
        busy ||
        editing ||
        selected != id) {
      return;
    }
    final stamp = selectionRequest;
    final action = await showEntryContextActions(
      context: context,
      position: globalPosition,
      commands: commands,
      actions: entryContextActions(
        writable: canWriteVault,
        recycled: selectedRecycled,
        favorite: favoriteIDs.contains(id),
      ),
    );
    if (!mounted ||
        started != operation ||
        token == null ||
        stamp != selectionRequest ||
        action == null ||
        selected != id)
      return;
    unawaited(commands.invoke(action));
  }

  Future<bool?> saveConfirmedMutation(
    BridgeUnlockState current,
    Future<BridgeSaveState> Function(void Function(BridgeSaveState)) submit, {
    required bool Function() isCurrent,
  }) async {
    final coordinator = mutationCoordinator(current, operation);
    var staged = false;
    void onStaged(bool _) {
      staged = true;
      if (publishMutationReceipt(coordinator.receipt, current)) {
        setState(() => dirty = true);
      }
    }
    (Object, StackTrace)? failure;
    Future<bool> confirmRetry() async {
      final previousEditor = editorContext;
      BuildContext? retryContext;
      final retry = await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (dialog) {
          retryContext = dialog;
          editorContext = dialog;
          return KAlertDialog(
            title: const Text('尚未保存'),
            content: const Text('修改已保留，尚未写入密码库。请检查空间与权限后重试保存。'),
            actions: [
              KTextAction(
                onPressed: () => Navigator.pop(dialog, false),
                child: const Text('保留并关闭'),
              ),
              KPrimaryAction(
                onPressed: () => Navigator.pop(dialog, true),
                child: const Text('重试保存'),
              ),
            ],
          );
        },
      );
      if (identical(editorContext, retryContext))
        editorContext = previousEditor;
      if (!isCurrent() &&
          previousEditor != null &&
          previousEditor.mounted &&
          (ModalRoute.of(previousEditor)?.isCurrent ?? false)) {
        Navigator.of(previousEditor).pop();
      }
      return retry == true;
    }

    final outcome = await coordinator.receipt.retryConfirmed(
      isCurrent: isCurrent,
      confirmRetry: (_) => confirmRetry(),
      attempt: () async {
        failure = null;
        try {
          final result = await coordinator.run(
            staged: staged,
            isCurrent: isCurrent,
            submit: () => submit((result) {
              coordinator.recordAccepted(result, onStaged);
            }),
            save: (revision) => saveBoundSession(
              current,
              expectedRevision: revision,
              isCommandCurrent: isCurrent,
            ),
            onStaged: onStaged,
          );
          return BridgeConfirmedMutationAttempt(
            saved: result == MutationSaveResult.saved,
            revoked: result == MutationSaveResult.revoked,
          );
        } catch (error, trace) {
          failure = (error, trace);
          return BridgeConfirmedMutationAttempt(
            saved: false,
            revoked: false,
            failure: error is PlatformException ? error.code : 'save_unconfirmed',
          );
        }
      },
    );
    switch (outcome) {
      case BridgeConfirmedMutationOutcome.saved:
        return true;
      case BridgeConfirmedMutationOutcome.revoked:
        return null;
      case BridgeConfirmedMutationOutcome.conflict:
        await resolveSaveConflict(operation);
        return null;
      case BridgeConfirmedMutationOutcome.failed:
        if (failure case (final error, final trace)) {
          Error.throwWithStackTrace(error, trace);
        }
        throw PlatformException(
          code: 'save_unconfirmed',
          message: '无法确认保存结果，请重新打开密码库核对',
        );
    }
  }

  Future<void> stageWorkspaceAttachment() async {
    final current = token, id = selected, started = operation;
    final instance = workspaceInstance, access = workspaceAccess;
    if (current == null || access == null ||
        (!workspaceCreating && id == null) ||
        workspaceSaving || workspaceStaged || selectingWorkspaceAttachment) return;
    bool currentDraft() =>
        mounted &&
        started == operation &&
        draftLifecycleController.accepts(instance) &&
        workspaceOpen &&
        selected == id &&
        identical(token, current);
    setState(() => selectingWorkspaceAttachment = true);
    try {
      final staging = await draftAttachmentsController.staging(
        instance, access.session, access.writeAccess,
      );
      if (!currentDraft()) return;
      if (staging == null) {
        throw PlatformException(code: 'attachment_unavailable', message: '无法添加附件');
      }
      await draftAttachmentsController.pick(instance, isCurrent: currentDraft);
    } on PlatformException catch (e) {
      if (currentDraft()) setState(() => workspaceError = e.message ?? '无法添加附件');
    } finally {
      if (currentDraft()) setState(() => selectingWorkspaceAttachment = false);
    }
  }

  Future<void> removeWorkspaceAttachment(String attachmentToken) async {
    if (workspaceSaving || workspaceStaged || selectingWorkspaceAttachment) return;
    final started = operation, instance = workspaceInstance;
    final current = token;
    if (current == null) return;
    bool currentDraft() =>
        mounted &&
        started == operation &&
        identical(current, token) &&
        draftLifecycleController.accepts(instance);
    setState(() => selectingWorkspaceAttachment = true);
    try {
      await draftAttachmentsController.remove(
        instance,
        attachmentToken,
        isCurrent: currentDraft,
      );
    } on PlatformException catch (e) {
      if (currentDraft()) {
        setState(() => workspaceError = e.message ?? '无法移除暂存附件，请重试');
      }
    } finally {
      if (currentDraft()) setState(() => selectingWorkspaceAttachment = false);
    }
  }

  Future<void> filterByTag(BuildContext anchorContext) async {
    final access = workspaceAccess;
    if (access == null || !access.active || busy || editing || leaving) return;
    final started = operation;
    final locationRevision = navigationController.locationRevision;
    final trigger = anchorContext.findRenderObject()! as RenderBox;
    final overlay = Navigator.of(context).overlay!.context.findRenderObject()! as RenderBox;
    final anchor = trigger.localToGlobal(Offset.zero, ancestor: overlay) & trigger.size;
    final compact = overlay.size.width <= 620;
    final tag = await draftDialogs.show<String>(
      context,
      (_) => VaultTagPicker(
        current: tagFilter,
        load: access.tags,
        anchor: compact ? null : anchor,
      ),
      barrierDismissible: true,
      barrierColor: compact ? KDesign.of(context).text.withValues(alpha: .20) : Colors.transparent,
    );
    if (!mounted || !access.active || started != operation || tag == null ||
        busy || editing || leaving ||
        navigationController.locationRevision != locationRevision) return;
    await navigationController.navigateToLocation(
      location: const VaultNavigationLocation(VaultNavigationSection.all),
      update: setState,
      clearSelection: clearSelection,
      clearSearch: filter.clear,
      tagFilter: tag.isEmpty ? null : tag,
      load: page,
    );
  }

  Future<void> loadEntryMetadata() async {
    final current = token, started = operation;
    final access = workspaceAccess;
    if (access == null || !access.canManageEntryMetadata) return;
    bool isCurrent() =>
        mounted && started == operation && identical(current, token);
    try {
      final value = await access.entryMetadata();
      if (!isCurrent()) return;
      setState(() {
        favoriteIDs
          ..clear()
          ..addAll(value.favorites);
      });
    } on PlatformException catch (failure) {
      if (isCurrent()) setState(() => error ??= failure.message ?? '无法读取收藏状态，请重试。');
    }
  }

  Future<void> toggleFavorite(String id) async {
    final current = token, started = operation;
    final access = workspaceAccess;
    if (access == null || busy) return;
    bool isCurrent() =>
        mounted && started == operation && identical(current, token);
    try {
      final value = await access.entryMetadata(toggle: id);
      if (isCurrent())
        setState(() {
          favoriteIDs
            ..clear()
            ..addAll(value.favorites);
        });
    } on PlatformException catch (e) {
      if (isCurrent()) setState(() => failure(e));
    }
  }

  Future<void> page(int next, {int? started}) async {
    if (!mounted) return;
    final generation = started ?? operation;
    final access = workspaceAccess;
    if (access == null || generation != operation) return;
    unawaited(refreshStructuralHistory());

    await entryList.loadForSession(
      access: access,
      navigation: navigationController,
      query: filter.text,
      favorites: favoriteIDs,
      offset: next,
      sessionIsCurrent: () => mounted && generation == operation,
      rememberNavigation: () => ref.read(appPreferencesProvider).restoreNavigation,
      update: setState,
      onPublished: clearSelection,
      onFailure: () {
        clearSelection();
        presentationFailureGeneration++;
        savedContentReloadAvailable = false;
      },
    );
  }

  void searchChanged(String value) => entryList.searchChanged(
    update: setState,
    clearSelection: clearSelection,
    reload: () => page(0),
    immediate: value.isEmpty,
  );

  Future<void> selectRefreshedEntry(String? id) async {
    if (id == null) return;
    final refreshed = entries.where((entry) => entry['id'] == id).firstOrNull;
    await selectEntry(refreshed ?? {'id': id});
  }

  bool get canMoveEntrySelection =>
      token != null && !busy && !editing && entries.isNotEmpty;

  void moveSelectionBy(int delta) {
    if (!canMoveEntrySelection) return;
    final entry = adjacentWorkspaceEntry(entries, selected, delta);
    if (entry != null) unawaited(selectEntry(entry));
  }

  Future<void> selectEntry(Map<String, dynamic> entry) async {
    final current = token, generation = operation;
    final access = workspaceAccess;
    if (current == null || access == null) return;
    final id = entry['id'] as String;
    late final int request;
    await inspector.load(
      access: access,
      id: id,
      isCurrent: () => mounted && generation == operation &&
          request == selectionRequest && identical(token, current),
      update: setState,
      onBegin: () {
        clearSelection();
        request = selectionRequest;
        entrySelection.choose(entry);
        if (!groupReadFailed) error = null;
        navigationController.showContent(NavigationPane.detail);
      },
      onFailure: () {
        presentationFailureGeneration++;
        savedContentReloadAvailable = false;
      },
      onLoaded: (result) {
        final stamp = entrySelection.stamp;
        setState(() => entrySelection.updateIcon(stamp, result.icon));
      },
    );
  }

  PlatformException? retireToAuthentication() {
    try {
      return _vaultEntry.retirement.retire(retainSelection: true);
    } finally {
      clearAuthenticationForm();
    }
  }

  void clearAuthenticationForm() {
    standaloneGeneratorDialogs.close();
    password.clear();
    creationDialog.close();
  }

  Future<void> lock({bool inspectRecovery = true}) =>
      _lockWindow(
        inspectRecovery: inspectRecovery,
        revoke: _vaultEntry.retirement.confirmHost,
      );

  Future<void> _lockWindow({
    required bool inspectRecovery,
    Future<void> Function()? revoke,
  }) async {
    await sessionController.finishLock(
      retire: retireToAuthentication,
      isWindowActive: () => mounted,
      revoke: revoke,
      onRevoking: (revoking) => setState(() => busy = revoking),
      onFailure: (issue) => setState(() => failure(issue)),
      inspectRecovery: inspectRecovery ? refreshLockedRecovery : null,
    );
    if (mounted) await openingFlow.refreshRecent();
  }

  Future<void> refreshLockedRecovery() async {
    final read = _vaultEntry.retirement.readLockedRecovery?.call();
    if (read == null) return;
    await sessionController.inspectLockedRecovery(
      readAccess: read,
      isWindowActive: () => mounted,
      onStatus: (status) => setState(() => recovery = status),
      onFailure: (issue) => setState(() => failure(issue)),
    );
  }

  void dismissEditor({bool closeCreation = true}) {
    if (closeCreation) creationDialog.close();
    dismissSettingsDialogs();
    releaseUndoTextFocus();
    retireWorkspace();
    for (final controller in structureControllers) {
      controller.clear();
    }
    editing = false;
    final dialog = editorContext;
    if (dialog != null &&
        dialog.mounted &&
        (ModalRoute.of(dialog)?.isActive ?? false))
      Navigator.of(dialog).pop();
    editorContext = null;
  }

  void retireWorkspace() {
    draftDialogs.close();
    workspaceGenerating = false;
    selectingWorkspaceAttachment = false;
    if (!workspaceOpen && workspaceFields.isEmpty) return;
    releaseUndoTextFocus();
    draftLifecycleController.close();
    final retired = workspaceFields;
    for (final field in retired) {
      field.controller.clear();
    }
    workspaceFields = [];
    draftAttachmentsController.clear();
    draftFormController.clear();
    draftHistoryController.clear();
    workspaceReplay.reset();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      for (final field in retired) {
        field.dispose();
      }
    });
  }

  Future<bool> prepareWorkspaceRevision(
    BridgeUnlockState current,
    int started, {
    int? observed,
  }) async {
    bool valid() =>
        mounted && started == operation && identical(current, token);
    try {
      final access = workspaceAccess;
      if (access == null) return false;
      final state = await access.credentialState(isCommandCurrent: valid);
      if (!valid()) return false;
      workspaceBaseRevision = requireEditorBaseRevision(
        current,
        state,
        observed: observed,
        dirtyMessage: '密码库状态已改变，请重试打开编辑器',
        changedMessage: '条目已改变，请重新选择条目后编辑',
      );
      workspaceAttachmentTotal = 0;
      loadingMoreWorkspaceAttachments = false;
      workspaceReceipt = AcceptedMutationSaveCoordinator();
      workspaceAcceptedEntryId = null;
      workspaceSubmissionBlocked = false;
      return true;
    } on PlatformException catch (error) {
      if (valid()) setState(() => failure(error));
      return false;
    }
  }

  Future<void> openEntryWorkspace() async {
    if (mutationBlocked) {
      setState(() => error = '无法确认上次修改结果，请关闭后重新打开密码库核对');
      return;
    }
    final current = token, id = selected, started = operation;
    final detail = selectedDetail;
    if (current == null ||
        id == null ||
        detail == null ||
        busy ||
        editing ||
        leaving ||
        selectedRecycled ||
        !canWriteVault)
      return;
    final selectionStamp = selectionRequest;
    bool valid() =>
        mounted &&
        started == operation &&
        identical(current, token) &&
        selected == id &&
        selectionRequest == selectionStamp &&
        identical(detail, selectedDetail);
    if (!await mayLeave() || !valid()) return;
    if (!authorized) {
      await authorize();
      if (!valid() || !authorized) return;
    }
    if (!await prepareWorkspaceRevision(
      current,
      started,
      observed: detail.revision.toInt(),
    ))
      return;
    if (!valid()) return;
    final access = workspaceAccess;
    if (access == null) return;
    final instance = draftLifecycleController.begin(creating: false);
    setState(() {
      editing = true;
      workspaceError = null;
      draftAttachmentsController.begin(instance);
    });
    try {
      final draft = await access.readEntryDraft(
        detail,
        isSelected: () => valid() && draftLifecycleController.accepts(instance),
      );
      if (draft == null || !valid() || !draftLifecycleController.accepts(instance)) {
        if (mounted && started == operation && draftLifecycleController.accepts(instance)) {
          setState(() {
            retireWorkspace();
            editing = false;
          });
        }
        return;
      }
      setState(() {
        workspaceAttachmentTotal = draft.attachmentTotal;
        draftAttachmentsController.load(instance, draft.attachments);
        workspaceFields = [
          for (final field in draft.fields)
            EntryDraftField(field.name, field.protected, field.value),
          if (!draft.fields.any((field) => field.name == 'Title'))
            EntryDraftField('Title', false, '', isNew: true),
        ];
        workspaceGroup = detail.location?.group;
        workspaceInitialGroup = workspaceGroup;
        workspaceTags = List.of(detail.tags);
        workspaceInitialTags = List.of(detail.tags);
        draftLifecycleController.loaded(instance);
        _resetWorkspaceHistory();
      });
    } on PlatformException catch (e) {
      if (mounted &&
          started == operation &&
          draftLifecycleController.accepts(instance)) {
        setState(() {
          retireWorkspace();
          editing = false;
          failure(e);
        });
      }
    }
  }

  Future<void> loadMoreWorkspaceAttachments() async {
    final current = token,
        id = selected,
        started = operation,
        instance = workspaceInstance,
        revision = workspaceBaseRevision;
    final access = workspaceAccess;
    if (access == null ||
        id == null ||
        revision == null ||
        workspaceCreating ||
        workspaceSaving ||
        workspaceStaged ||
        workspaceSubmissionBlocked ||
        loadingMoreWorkspaceAttachments)
      return;
    bool valid() =>
        mounted &&
        started == operation &&
        identical(current, token) &&
        draftLifecycleController.accepts(instance) &&
        workspaceBaseRevision == revision &&
        !workspaceStaged &&
        !workspaceSubmissionBlocked;
    setState(() => loadingMoreWorkspaceAttachments = true);
    try {
      final items = await readMoreDraftAttachments(
        existing: draftAttachments.existing,
        revision: revision,
        total: workspaceAttachmentTotal,
        read: (offset) => access.attachments(id, revision, offset),
        isCurrent: valid,
      );
      if (items != null && valid()) draftAttachmentsController.load(instance, items);
    } on PlatformException catch (e) {
      if (valid()) setState(() => workspaceError = e.message ?? '无法读取更多附件，请重试');
    } finally {
      if (mounted && instance == workspaceInstance)
        setState(() => loadingMoreWorkspaceAttachments = false);
    }
  }

  Future<void> openCreateWorkspace() async {
    if (mutationBlocked) {
      setState(() => error = '无法确认上次修改结果，请关闭后重新打开密码库核对');
      return;
    }
    final started = operation, current = token;
    if (!canWriteVault ||
        busy ||
        editing ||
        leaving ||
        recycledGroup ||
        draftDialogs.isOpen)
      return;
    if (!await mayLeave() ||
        !mounted ||
        started != operation ||
        !identical(current, token))
      return;
    final template = await draftDialogs.show<EntryTemplate>(
      context,
      (_) => const EntryTemplatePicker(),
      barrierDismissible: true,
    );
    if (template == null ||
        !mounted ||
        started != operation ||
        !identical(current, token) ||
        editing ||
        busy ||
        leaving ||
        !canWriteVault) {
      return;
    }
    if (!authorized) {
      await authorize();
      if (!mounted || started != operation || !authorized) return;
    }
    if (current == null || !await prepareWorkspaceRevision(current, started))
      return;
    final instance = draftLifecycleController.begin(creating: true);
    draftAttachmentsController.begin(instance);
    setState(() {
      workspaceTemplate = template;
      workspaceFields = newEntryDraftFields(workspaceTemplate);
      workspaceGroup = selectedGroup;
      workspaceInitialGroup = selectedGroup;
      workspaceTags = [];
      workspaceInitialTags = [];
      workspaceError = null;
      editing = true;
      _resetWorkspaceHistory();
    });
  }

  Future<void> chooseWorkspaceGroup() async {
    final started = operation, instance = workspaceInstance;
    if (!workspaceOpen || workspaceSaving || workspaceStaged) return;
    final accepted = await draftDialogs.show<WorkspaceGroupChoice>(
      context,
      (_) => workspaceGroupPicker(
        initial: workspaceGroup,
        groups: () => groups,
        isCurrent: () => mounted && started == operation,
        hasMore: () => groupList.hasMore,
        loadMore: () => loadGroups(more: true),
      ),
    );
    if (accepted != null &&
        mounted &&
        started == operation &&
        draftLifecycleController.accepts(instance)) {
      setState(() => workspaceGroup = accepted.group);
      recordWorkspaceChange(immediate: true);
    }
  }

  void setWorkspaceTags(List<String> tags) {
    if (listEquals(workspaceTags, tags)) return;
    setState(() => workspaceTags = List.of(tags));
    recordWorkspaceChange(immediate: true);
  }

  Future<void> addWorkspaceTotp() {
    final started = operation, instance = workspaceInstance;
    final fields = workspaceFields;
    final services = ref.read(platformServicesProvider);
    return configureDraftTotp(
      context: context,
      dialogs: draftDialogs,
      fields: fields,
      requireImages: services.requireTotpQrImages,
      dropTarget: services.totpQrImages?.dropTarget,
      isCurrent: () => mounted &&
          started == operation &&
          draftLifecycleController.accepts(instance) &&
          identical(workspaceFields, fields) &&
          !workspaceSaving &&
          !workspaceStaged &&
          !workspaceSubmissionBlocked,
      update: setState,
      onChanged: () => recordWorkspaceChange(immediate: true),
    );
  }

  WorkspaceDraft _snapshotWorkspace() {
    // Controllers buffer platform input; publish immutable values before any
    // history or save operation consumes the current form.
    draftFormController.update(
      fields: [
        for (final field in workspaceFields) field.snapshot(),
      ],
    );
    return draftForm.snapshot;
  }

  void _resetWorkspaceHistory() {
    draftHistoryController.reset(_snapshotWorkspace());
    workspaceReplay.reset();
  }

  void recordWorkspaceChange({bool immediate = false}) {
    if (!workspaceOpen || workspaceReplay.active || workspaceSaving) return;
    draftHistoryController.record(_snapshotWorkspace(), immediate: immediate);
  }

  void undoWorkspace() {
    if (workspaceSubmissionBlocked) return;
    final draft = draftHistoryController.undo(_snapshotWorkspace());
    if (draft != null) _restoreWorkspaceDraft(draft);
  }

  void redoWorkspace() {
    if (workspaceSubmissionBlocked) return;
    final draft = draftHistoryController.redo();
    if (draft != null) _restoreWorkspaceDraft(draft);
  }

  void _restoreWorkspaceDraft(WorkspaceDraft draft) {
    workspaceReplay.restore(draft, workspaceFields, (fields) {
      setState(() {
        workspaceFields = fields;
        workspaceGroup = draft.group;
        workspaceTemplate = draft.template;
        workspaceTags = List.of(draft.tags);
        workspaceError = null;
        draftFormController.update(fields: draft.fields);
      });
    });
  }

  bool get hasWorkspaceEdits =>
      workspaceOpen &&
      !workspaceLoading &&
      (workspaceFields.any((field) => field.changed) ||
          workspaceGroup != workspaceInitialGroup ||
          !listEquals(workspaceTags, workspaceInitialTags) ||
          workspaceAddedAttachments.isNotEmpty ||
          workspaceRemovedAttachments.isNotEmpty);

  Future<void> closeEntryWorkspace() {
    final started = operation, instance = workspaceInstance;
    return closeEntryDraft(
      context: context,
      dialogs: draftDialogs,
      canClose: () => mounted &&
          started == operation &&
          draftLifecycleController.accepts(instance) &&
          !workspaceSaving,
      hasUnsubmittedChanges: () =>
          !workspaceStaged && !workspaceSubmissionBlocked && hasWorkspaceEdits,
      onClose: () async {
        final showStagedCreation = workspaceCreating && workspaceStaged;
        setState(() {
          retireWorkspace();
          editing = false;
        });
        if (showStagedCreation && mounted && started == operation) {
          await loadGroups();
          if (mounted && started == operation) await page(0);
        }
      },
    );
  }

  Future<void> saveEntryWorkspace() async {
    final current = token,
        id = selected,
        started = operation,
        instance = workspaceInstance;
    if (!workspaceOpen ||
        workspaceSaving ||
        draftDialogs.isOpen ||
        workspaceGenerating ||
        selectingWorkspaceAttachment ||
        workspaceSubmissionBlocked ||
        workspaceLoading ||
        current == null ||
        (!workspaceCreating && id == null))
      return;
    // Freeze the submitted values before asynchronous validation yields.
    final draft = _snapshotWorkspace();
    final submission = DraftSubmission(
      draft: draft,
      creating: workspaceCreating,
      id: id,
      revision: detailRevision,
      initialGroup: workspaceInitialGroup,
      initialTags: workspaceInitialTags,
      rootGroup:
          groups
                  .where(
                    (group) =>
                        group['parent'] == null && group['recycle_bin'] != true,
                  )
                  .firstOrNull?['id']
              as String?,
      attachmentTokens: [
        for (final attachment in workspaceAddedAttachments)
          if (attachment['token'] is String) attachment['token'] as String,
      ],
      removedAttachments: workspaceRemovedAttachments.toList(),
    );
    if (!workspaceStaged && !submission.hasChanges) {
      await closeEntryWorkspace();
      return;
    }
    final validationError = submission.validationError;
    if (!workspaceStaged && validationError != null) {
      setState(() => workspaceError = validationError);
      return;
    }
    if (!draftLifecycleController.beginSave(instance)) return;
    setState(() {
      workspaceError = null;
    });
    try {
      final access = workspaceAccess;
      final expected = workspaceBaseRevision;
      if (access == null || expected == null)
        throw PlatformException(code: 'core_1', message: '编辑状态已失效，请重新打开编辑器');
      bool valid() =>
          mounted &&
          started == operation &&
          draftLifecycleController.accepts(instance) &&
          identical(current, token);
      final result = await access.saveDraft(
        revision: expected,
        submission: submission,
        receipt: workspaceReceipt,
        isCurrent: valid,
        saveRevision: (accepted) => saveBoundSession(
          current,
          expectedRevision: accepted,
          isCommandCurrent: valid,
          refreshHistory: false,
        ),
        attachmentGrant: draftAttachmentsController.submissionGrant,
        onCommit: (accepted) => workspaceAcceptedEntryId = accepted.entryId,
        onAccepted: (_) => setState(() {
          if (publishMutationReceipt(workspaceReceipt, current)) dirty = true;
          draftLifecycleController.markStaged(instance);
          draftAttachmentsController.accepted(instance);
        }),
      );
      // Awaiting the coordinator itself yields once more to platform events.
      if (!mounted ||
          started != operation ||
          !draftLifecycleController.accepts(instance))
        return;
      switch (result) {
        case DraftSaveResult.revoked:
          return;
        case DraftSaveResult.saved:
          break;
      }
      final created = workspaceCreating, acceptedId = workspaceAcceptedEntryId;
      setState(() {
        draftAttachmentsController.saved(instance);
        retireWorkspace();
        editing = false;
        clearSelection();
      });
      if (created) await loadGroups();
      await page(0);
      if (mounted && started == operation)
        await selectRefreshedEntry(acceptedId ?? id);
    } on PlatformException catch (e) {
      if (!mounted ||
          started != operation ||
          !draftLifecycleController.accepts(instance))
        return;
      if (kDebugMode) {
        debugPrint('[save] stage=editor error=${e.code} staged=$workspaceStaged');
      }
      final kind = classifyDraftSaveFailure(e, accepted: workspaceStaged);
      if (kind == DraftSaveFailureKind.submissionUnconfirmed ||
          kind == DraftSaveFailureKind.recoveryRequired) {
        setState(() {
          draftLifecycleController.saveFailed(instance);
          workspaceSubmissionBlocked = true;
          workspaceError = draftSaveFailureMessage(kind, e);
        });
        return;
      }
      if (kind == DraftSaveFailureKind.sourceConflict) {
        final created = workspaceCreating;
        setState(() {
          retireWorkspace();
          editing = false;
        });
        if (created) {
          await loadGroups();
          if (mounted && started == operation) await page(0);
        }
        if (!mounted || started != operation) return;
        await resolveSaveConflict(started);
      } else {
        setState(() {
          draftLifecycleController.saveFailed(instance);
          workspaceError = draftSaveFailureMessage(kind, e);
        });
      }
    }
  }

  Future<void> refreshEditingState() async {
    final access = workspaceAccess;
    if (access == null) return;
    bool isCurrent() => identical(workspaceAccess, access);
    final state = await access.writeState(isCommandCurrent: isCurrent);
    if (!isCurrent()) return;
    observeWriteState(state);
    final receipt = pendingWorkspaceSave;
    final revision = receipt?.pendingRevision;
    if (revision == null || state.dirty || state.needsRecovery) return;
    // A lost reply can leave a receipt visible after Rust has saved it.
    bool receiptIsCurrent() => isCurrent() && identical(receipt, pendingWorkspaceSave);
    try {
      final confirmed = await readCleanSessionWriteState(
        access.session,
        isCurrent: receiptIsCurrent,
        expectedRevision: BigInt.from(revision),
        conflictMessage: '修改版本已更新，请刷新后重试',
      );
      if (!receiptIsCurrent()) return;
      clearSavedMutation(receipt);
      observeWriteState(confirmed);
      await refreshStructuralHistory();
    } on PlatformException {
      // A failed read cannot retire an unconfirmed receipt.
    }
  }

  Future<BridgeSaveState> submitEntryMutation(
    BridgeUnlockState current,
    BridgeEntryMutation mutation, {
    int? expectedRevision,
    bool Function()? isCommandCurrent,
    void Function(BridgeSaveState)? onCommitted,
  }) => submitVaultMutation(
    current,
    (workspace, isCurrent) => workspace.mutateEntry(
      mutation,
      expectedRevision: expectedRevision,
      isCurrent: isCurrent,
      isCommandCurrent: isCommandCurrent,
      onCommitted: onCommitted,
    ),
    isCommandCurrent: isCommandCurrent,
  );

  Future<BridgeSaveState> submitGroupMutation(
    BridgeUnlockState current,
    BridgeGroupMutation mutation, {
    int? expectedRevision,
    bool Function()? isCommandCurrent,
    void Function(BridgeSaveState)? onCommitted,
  }) => submitVaultMutation(
    current,
    (workspace, isCurrent) => workspace.mutateGroup(
      mutation,
      expectedRevision: expectedRevision,
      isCurrent: isCurrent,
      isCommandCurrent: isCommandCurrent,
      onCommitted: onCommitted,
    ),
    isCommandCurrent: isCommandCurrent,
  );

  Future<BridgeSaveState> submitVaultMutation(
    BridgeUnlockState current,
    Future<BridgeSaveState> Function(RustVaultWorkspaceAccess, bool Function()) submit, {
    bool Function()? isCommandCurrent,
  }) async {
    requireConfirmedMutationState();
    final workspace = workspaceAccess;
    bool stillCurrent() =>
        identical(current, token) && identical(workspaceAccess, workspace);
    if (workspace == null || !stillCurrent() || isCommandCurrent?.call() == false) {
      throw PlatformException(code: 'core_4', message: '修改操作已失效');
    }
    return submit(workspace, stillCurrent);
  }

  Future<void> saveBoundSession(
    BridgeUnlockState current, {
    required int expectedRevision,
    bool Function()? isCommandCurrent,
    bool refreshHistory = true,
  }) async {
    requireConfirmedMutationState();
    final access = workspaceAccess;
    bool stillCurrent() =>
        identical(current, token) && identical(workspaceAccess, access) &&
        (isCommandCurrent?.call() ?? true);
    if (access == null || !stillCurrent()) {
      throw PlatformException(code: 'core_4', message: '保存操作已失效');
    }
    final receipt = pendingWorkspaceSave;
    final pendingRevision = receipt?.pendingRevision;
    final latest = latestKnownMutationRevision;
    if ((pendingRevision != null && pendingRevision != expectedRevision) ||
        (latest != null && expectedRevision < latest)) {
      throw PlatformException(
        code: 'core_4',
        message: '修改版本已更新，请刷新后重试',
      );
    }
    final saved = await access.saveWorkspace(
      isCommandCurrent: stillCurrent,
      expectedRevision: expectedRevision,
    );
    if (!stillCurrent()) {
      throw PlatformException(code: 'core_4', message: '保存操作已失效');
    }
    recordNewerRevision(saved.savedRevision.toInt());
    setState(() {
      clearSavedMutation(receipt);
      dirty = pendingWorkspaceSave != null;
    });
    if (refreshHistory) unawaited(refreshStructuralHistory());
  }

  void observeWriteState(BridgeSessionWriteState state) {
    setState(() {
      dirty = state.dirty;
      authorized = state.canSave && !state.needsRecovery;
      readOnlyReason = writeAccessExplanation(state);
      canEditGroupTags = state.canEditGroupTags;
    });
  }

  String? writeAccessExplanation(BridgeSessionWriteState state) {
    if (state.needsRecovery) return '上次保存尚待恢复，请重新打开密码库。';
    if (state.canSave) return null;
    if (state.readOnlyReasons.any(const {
      BridgeReadOnlyReason.formatNotFullyValidated,
      BridgeReadOnlyReason.unmodeledData,
      BridgeReadOnlyReason.ambiguousKeys,
      BridgeReadOnlyReason.unresolvedReferences,
    }.contains)) {
      return '当前密码库包含暂不支持安全写入的内容。';
    }
    if (state.readOnlyReasons.contains(BridgeReadOnlyReason.writePermissionRequired)) {
      return '当前会话没有将修改安全保存到原文件的权限。';
    }
    return '当前密码库无法安全保存到原文件。';
  }

  Future<void> saveSubmittedChangesForTask(
    BridgeUnlockState current,
    int observedRevision,
    bool Function() isCurrent,
  ) async {
    requireConfirmedMutationState();
    final access = workspaceAccess;
    bool stillCurrent() =>
        isCurrent() && identical(current, token) && identical(workspaceAccess, access);
    if (access == null || !stillCurrent())
      throw PlatformException(code: 'core_4', message: '请重新解锁密码库');
    final finished = await sessionController.finishSubmittedChanges(
      isCurrent: stillCurrent,
      expectedRevision: observedRevision,
      onObserved: observeWriteState,
      saveRevision: (revision) async {
        await saveBoundSession(
          current,
          expectedRevision: revision,
          isCommandCurrent: stillCurrent,
        );
        return stillCurrent();
      },
    );
    if (!finished) throw PlatformException(code: 'core_4', message: '操作已失效');
  }

  Future<bool> confirmConflictExitForWindow(bool Function() isCurrent) async {
    BuildContext? opened;
    try {
      return await confirmSaveConflictExit(
        context,
        isCurrent: isCurrent,
        sessionChanges: sessionController,
        onOpened: (dialog) {
          opened = dialog;
          editorContext = dialog;
        },
      );
    } finally {
      if (opened != null && identical(editorContext, opened)) {
        editorContext = null;
      }
    }
  }

  Future<void> resolveSaveConflict(int started, {bool Function()? isCommandCurrent}) async {
    bool current() =>
        mounted && started == operation && (isCommandCurrent?.call() ?? true);
    try {
      await runWindowSaveConflict(current);
    } on PlatformException catch (error) {
      if (current()) setState(() => failure(error));
    }
  }

  Future<void> runWindowSaveConflict(bool Function() isCurrent) =>
      sessionController.resolveSaveConflict(
        isCurrent: () => mounted && isCurrent(),
        confirmExit: confirmConflictExitForWindow,
        exit: ref.read(platformServicesProvider).applicationExit,
        retirement: _vaultEntry.retirement,
      );

  Future<bool> prepareVaultReplacement(bool Function() isCurrent) =>
      mayLeave(selectionIsCurrent: isCurrent);

  Future<bool> mayLeave({
    bool Function()? selectionIsCurrent,
    bool reportFailure = false,
  }) async {
    if (busy || editing || leaving || selectionIsCurrent?.call() == false) return false;
    final started = operation, selection = sourceSelection, current = token;
    bool isCurrent() =>
        mounted &&
        started == operation &&
        selection == sourceSelection &&
        identical(current, token) &&
        (selectionIsCurrent?.call() ?? true);
    setState(() => leaving = true);
    try {
      requireConfirmedMutationState();
      return await sessionController.finishSubmittedChanges(
        isCurrent: isCurrent,
        onSaveConflict: (current) => resolveSaveConflict(started, isCommandCurrent: current),
        onObserved: observeWriteState,
        saveRevision: (revision) async {
          if (current == null || !isCurrent()) return false;
          setState(() {
            busy = true;
            error = null;
          });
          try {
            await saveBoundSession(
              current,
              expectedRevision: revision,
              isCommandCurrent: isCurrent,
            );
            return isCurrent();
          } finally {
            if (mounted && started == operation) setState(() => busy = false);
          }
        },
      );
    } on PlatformException catch (e) {
      if (isCurrent()) {
        // The active open or creation flow owns its operation feedback.
        if (selectionIsCurrent != null && !reportFailure) rethrow;
        setState(() => failure(e));
      }
      return false;
    } finally {
      if (mounted) setState(() => leaving = false);
    }
  }

  Future<bool> authorizeWorkspaceEditing(BridgeUnlockState? expected) async {
    if (expected == null || !identical(token, expected)) return false;
    final authorizeWrite = workspaceAccess?.authorizeWrite;
    if (authorizeWrite == null) {
      throw PlatformException(
        code: 'file_access',
        message: '写入授权已失效，请锁定并重新解锁密码库。',
      );
    }
    return authorizeWrite();
  }

  Future<bool> authorizeSelectedEditing({
    required String? selection,
    required BridgeUnlockState? session,
    required bool Function() isCommandCurrent,
  }) async {
    if (!mounted || !isCommandCurrent()) return false;
    final window = sessionController.value;
    bool current() =>
        mounted &&
        isCommandCurrent() &&
        identical(sessionController.value, window) &&
        selection == sourceSelection &&
        identical(window.session, session);
    if (!current()) return false;
    final access = ref.read(platformServicesProvider).editingAuthorizationAccess;
    if (access == null) {
      // TODO: Supply editing authorization when bringing up each host.
      throw UnimplementedError(
        'EditingAuthorizationAccess is not configured for this host',
      );
    }
    return editing_authorization.authorizeVaultEditing(
      access: access,
      selection: selection,
      session: session,
      isCurrent: current,
    );
  }

  Future<bool> authorize() async {
    if (busy || editing || leaving) return false;
    final started = operation;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final granted = await authorizeWorkspaceEditing(token);
      if (mounted && started == operation && granted == true) {
        await refreshEditingState();
        return mounted && started == operation && authorized;
      }
    } on PlatformException catch (e) {
      if (mounted && started == operation) setState(() => failure(e));
    } finally {
      if (mounted && started == operation)
        setState(() {
          busy = false;
        });
    }
    return false;
  }

  final standaloneGeneratorDialogs = DraftDialogs();

  Future<void> showStandaloneGenerator() async {
    if (token == null || standaloneGeneratorDialogs.isOpen) return;
    final started = operation;
    final clipboard = ref.read(platformServicesProvider).clipboard;
    final preferences = ref.read(appPreferencesProvider.notifier);
    bool current() => mounted && token != null && started == operation && standaloneGeneratorDialogs.isOpen;
    await standaloneGeneratorDialogs.show<void>(
      context,
      (dialog) => KDialog(
        insetPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 16),
        child: PasswordGenerator(
          inline: true,
          showUseAction: false,
          generate: (options) async {
            if (!current()) return null;
            final value = await password_tools.generateStandalonePassword(options);
            return current() ? value : null;
          },
          onGenerated: (_) {},
          onBusyChanged: (_) {},
          onClose: () => Navigator.of(dialog).pop(),
          copy: clipboard is GuardedSensitiveClipboard ? (value, previewIsCurrent) async {
            final lifetime = await preferences.readClipboardLifetime();
            if (!current() || !previewIsCurrent()) return false;
            return await clipboard.withCopyAuthority((authorized) async {
              if (!authorized() || !current() || !previewIsCurrent()) return false;
              return clipboard is ClipboardRelay
                  ? clipboard.copy(value, lifetimeSeconds: lifetime,
                      noticeSource: (entry: null, field: '生成的密码'))
                  : clipboard.copy(value, lifetimeSeconds: lifetime);
            }) == true;
          } : null,
        ),
      ),
      barrierDismissible: true,
      barrierColor: KDesign.of(context).text.withValues(alpha: .20),
    );
  }

  Future<GeneratedPassword?> generatePassword(
    Map<String, dynamic> options,
  ) async {
    final current = token,
        started = operation,
        lifecycle = draftLifecycle,
        revision = workspaceBaseRevision;
    final access = workspaceAccess;
    if (access == null ||
        revision == null ||
        lifecycle.phase != DraftPhase.editing ||
        workspaceSubmissionBlocked)
      return null;
    bool valid() =>
        mounted &&
        started == operation &&
        identical(current, token) &&
        identical(access, workspaceAccess) &&
        draftLifecycleController.accepts(lifecycle.instance) &&
        identical(lifecycle, draftLifecycle) &&
        workspaceBaseRevision == revision &&
        !workspaceSubmissionBlocked;
    try {
      if (!valid()) return null;
      final generated = await access.generate(revision, options);
      return valid() ? generated : null;
    } on PlatformException {
      if (!valid()) return null;
      rethrow;
    }
  }

  Future<void> newVault() async {
    if (!canChangeVaultFromWindow()) return;
    password.clear();
    setState(() => creatingVault = true);
    var started = operation;
    bool current() => mounted && started == operation;
    try {
      final form = await _vaultEntry.prepareCreation();
      if (form == null) return;
      started = operation;
      try {
        if (mounted) await showCreationForm(form.submit);
      } finally {
        await form.close();
      }
    } on PlatformFailure catch (issue) {
      if (current()) setState(() => failure(issue));
    } on PlatformException catch (issue) {
      if (current()) setState(() => failure(issue));
    } finally {
      creatingVault = false;
      if (mounted) setState(() {});
    }
  }

  Future<void> showCreationForm(VaultCreationSubmit submit) =>
      creationDialog.show(context, (title, password, formCurrent) async {
        bool current() => mounted && formCurrent();
        if (!current()) return null;
        final result = await submit(title, password, current);
        return current() ? result : null;
      });

  Future<void> loadGroups({bool more = false}) async {
    if (!mounted) return;
    final access = workspaceAccess;
    final started = operation;
    if (access == null) return;
    await groupList.load(
      access: access,
      more: more,
      sessionIsCurrent: () => mounted && started == operation && access.active,
      update: setState,
      onFailure: (error) {
        failure(error is PlatformException
            ? error
            : PlatformException(code: 'groups', message: '无法读取分组，请重试。'));
        groupReadFailed = true;
      },
    );
  }

  Future<void> retryGroups() async {
    if (!groupReadFailed || busy || editing || leaving) return;
    setState(() {
      groupReadFailed = false;
      error = null;
    });
    await loadGroups();
  }

  void expandGroupAncestors(String? id) {
    final seen = <String>{};
    while (id != null && seen.add(id)) {
      final group = groupIndex[id];
      id = group?['parent'] as String?;
    }
    navigationController.expandGroups(seen);
  }

  Future<void> chooseGroup(String? id) => applySidebarLocation(
    VaultNavigationLocation.forGroup(id),
    clearSearch: true,
  );

  bool canPerformGroupOperation(GroupOperationRequest request) {
    if (mutationBlocked) return false;
    if (!mounted || busy || editing || leaving || !canWriteVault)
      return false;
    final group = groupIndex[request.id];
    if (group == null) return false;
    if (request.destination case final targetID?) {
      if (request.operation != GroupOperation.move) return false;
      if (!eligibleGroupMoveTargets(request.id, groupIndex.values).contains(targetID)) {
        return false;
      }
    }
    return request.allowsTarget(
      root: group['parent'] == null,
      recycleBin: group['recycle_bin'] == true,
      recycled: group['recycled'] == true,
    );
  }

  Future<void> dispatchGroupEditor() => commands.invokeArgument(
    groupEditorCommand,
    const GroupEditorRequest(),
  );

  Future<void> editGroup({Map<String, dynamic>? group, String? parent}) async {
    if (busy ||
        editing ||
        leaving ||
        recycledGroup ||
        !canWriteVault)
      return;
    final started = operation, current = token;
    final parentID = parent ?? selectedGroup;
    if (!authorized) {
      await authorize();
      if (!mounted || started != operation || !authorized) return;
    }
    editing = true;
    final controller = TextEditingController(
      text: group?['name'] as String? ?? '',
    );
    final tagsController = TextEditingController(
      text: ((group?['tags'] as List?)?.cast<String>() ?? []).join(', '),
    );
    structureControllers = [controller, tagsController];
    final coordinator = mutationCoordinator(current, started);
    bool staged = false, conflict = false;
    void onStaged(bool _) {
      staged = true;
      if (publishMutationReceipt(coordinator.receipt, current)) {
        setState(() => dirty = true);
      }
    }
    late final DialogRoute<bool> route;
    final confirmation = groupEditorMutation(
      id: group?['id'] as String?,
      parent: parentID,
      name: controller,
      tags: tagsController,
      canEditTags: canEditGroupTags,
      isCurrent: () => mounted && started == operation && route.isActive,
      isStaged: () => staged,
      retryBlocked: () => coordinator.retryBlocked,
      confirm: (mutation, isCurrent) => coordinator.run(
        staged: staged,
        isCurrent: isCurrent,
        submit: () => submitGroupMutation(
          current!,
          mutation,
          isCommandCurrent: isCurrent,
          onCommitted: (result) {
            coordinator.recordAccepted(result, onStaged);
          },
        ),
        save: (revision) => saveBoundSession(
          current!,
          expectedRevision: revision,
          isCommandCurrent: isCurrent,
        ),
        onStaged: onStaged,
      ),
      onSaved: () {
        setState(clearSelection);
        controller.clear();
      },
      onConflict: () => conflict = true,
    );
    final design = KDesign.of(context);
    route = DialogRoute<bool>(
      context: context,
      barrierDismissible: false,
      barrierColor: group != null
          ? Colors.black54
          : design.dark || design.highContrast
          ? design.scrim
          : design.text.withValues(alpha: .20),
      builder: (dialog) {
        editorContext = dialog;
        return confirmation;
      },
    );
    try {
      final accepted = await Navigator.of(context).push(route);
      await route.completed;
      if ((accepted == true || staged) && mounted && started == operation) {
        await loadGroups();
        await page(0);
      }
    } finally {
      editorContext = null;
      structureControllers = [];
      controller.clear();
      controller.dispose();
      tagsController.clear();
      tagsController.dispose();
      if (mounted) {
        setState(() => editing = false);
      } else {
        editing = false;
      }
    }
    if (conflict && mounted && started == operation) {
      await resolveSaveConflict(started);
    }
  }

  Future<void> moveItem({
    Map<String, dynamic>? group,
    String? dropTarget,
  }) async {
    if (busy || editing || leaving || !canWriteVault) return;
    final started = operation, current = token;
    final id = group?['id'] as String? ?? selected;
    if (id == null || (group != null && group['parent'] == null)) return;
    final selectionStamp = selectionRequest;
    bool valid() =>
        mounted &&
        started == operation &&
        identical(token, current) &&
        (group != null ||
            (selected == id && selectionStamp == selectionRequest));
    if (!await mayLeave() || !valid()) return;
    if (!authorized) {
      await authorize();
      if (!valid() || !authorized) return;
    }
    if (group != null && dropTarget != null) {
      final request = GroupOperationRequest(
        id,
        GroupOperation.move,
        destination: dropTarget,
      );
      if (!canPerformGroupOperation(request)) return;
      final target = groups.firstWhere((item) => item['id'] == dropTarget);
      setState(() => busy = true);
      try {
        final result = await saveConfirmedMutation(
          current!,
          (onCommitted) => submitGroupMutation(current, BridgeGroupMutation(
            kind: BridgeGroupMutationKind.move,
            id: id,
            parent: target['parent'] == null ? null : dropTarget,
          ), isCommandCurrent: valid, onCommitted: onCommitted),
          isCurrent: valid,
        );
        if (!valid() || result == null) return;
        setState(() {
          clearSelection();
          expandGroupAncestors(dropTarget);
        });
        await loadGroups();
        if (valid()) await page(0);
      } on PlatformException catch (e) {
        if (valid()) setState(() => failure(e));
      } finally {
        if (valid()) setState(() => busy = false);
      }
      return;
    }
    editing = true;
    final coordinator = mutationCoordinator(current, started);
    bool staged = false, conflict = false;
    String? destination;
    Set<String> targets = const {};

    late final DialogRoute<bool> route;
    final confirmation = moveMutationDialog(
      title: group == null ? '移动条目' : '移动分组',
      groups: () {
        targets = group == null
            ? eligibleEntryMoveTargets(selectedEntryGroup, groupIndex.values)
            : eligibleGroupMoveTargets(id, groupIndex.values);
        return groups;
      },
      allowed: (candidate) => targets.contains(candidate['id']),
      hasMore: () => groupList.hasMore,
      loadMore: () => loadGroups(more: true),
      isCurrent: () => valid() && route.isActive,
      isStaged: () => staged,
      retryBlocked: () => coordinator.retryBlocked,
      onSaved: (target) => destination = target,
      onConflict: () => conflict = true,
      confirm: (target, isCurrent) {
        void onStaged(bool _) {
          staged = true;
          if (publishMutationReceipt(coordinator.receipt, current)) {
            setState(() => dirty = true);
          }
        }
        void onCommitted(BridgeSaveState result) {
          coordinator.recordAccepted(result, onStaged);
        }
        return coordinator.run(
          staged: staged,
          isCurrent: isCurrent,
          submit: () => group == null
              ? submitEntryMutation(current!, BridgeEntryMutation(
                  kind: BridgeEntryMutationKind.move,
                  id: id,
                  targetGroup: target,
                  tags: const [],
                ), isCommandCurrent: isCurrent, onCommitted: onCommitted)
              : submitGroupMutation(current!, BridgeGroupMutation(
                  kind: BridgeGroupMutationKind.move,
                  id: id,
                  parent: target,
                ), isCommandCurrent: isCurrent, onCommitted: onCommitted),
          save: (revision) => saveBoundSession(
            current!,
            expectedRevision: revision,
            isCommandCurrent: isCurrent,
          ),
          onStaged: onStaged,
        );
      },
    );
    route = DialogRoute<bool>(
      context: context,
      barrierDismissible: false,
      builder: (dialog) {
        editorContext = dialog;
        return confirmation;
      },
    );
    try {
      final accepted = await Navigator.of(context).push(route);
      await route.completed;
      if (conflict && mounted && started == operation)
        await resolveSaveConflict(started);
      if (accepted == true && mounted && started == operation) {
        setState(() {
          clearSelection();
          if (group != null) expandGroupAncestors(destination);
        });
        await loadGroups();
        await page(0);
      }
    } finally {
      editorContext = null;
      if (mounted) {
        setState(() => editing = false);
      } else {
        editing = false;
      }
    }
  }

  Future<void> changeRecycle(
    String kind, {
    Map<String, dynamic>? group,
    bool trashOnly = false,
  }) async {
    if (trashOnly &&
        (kind != 'trash_entry' ||
            group != null ||
            selectedRecycled ||
            recycledGroup))
      return;
    if (busy || editing || leaving || !canWriteVault) return;
    final started = operation, current = token;
    final access = workspaceAccess;
    if (current == null || access == null) return;
    final id = group?['id'] as String? ?? selected;
    if (kind != 'empty_recycle_bin' && id == null) return;
    final selectionStamp = selectionRequest;
    final coordinator = mutationCoordinator(current, started);
    bool staged = false, conflict = false;
    bool sameSession() =>
        mounted && started == operation && identical(token, current);
    bool valid() =>
        sameSession() &&
        (!trashOnly || staged || selectionStamp == selectionRequest);
    bool matchesSelection() =>
        staged ||
        group != null ||
        kind == 'empty_recycle_bin' ||
        selected == id;
    if (!await mayLeave() || editing || busy || !valid() || !matchesSelection()) return;
    final requestedTrash = kind.startsWith('trash_');
    setState(() => editing = true);
    try {
      bool disabled = false;
      final int confirmedRevision;
      if (requestedTrash) {
        final state = await readRecycleBinPolicy(
          session: current,
          isCurrent: () => valid() && matchesSelection(),
          trashOnly: trashOnly,
        );
        if (state == null) return;
        disabled = state.disposition == BridgeTrashDisposition.confirmPermanentDeletion;
        confirmedRevision = state.revision.toInt();
        if (disabled) kind = kind == 'trash_group' ? 'delete_group' : 'delete_entry';
      } else {
        confirmedRevision = (await access.documentCleanRevision()).toInt();
        if (!valid() || !matchesSelection()) return;
      }
      if (!authorized) {
        final granted = await authorizeWorkspaceEditing(current);
        if (!valid() || granted != true || !matchesSelection()) return;
        await refreshEditingState();
        if (!valid() || !authorized || !matchesSelection()) return;
      }
      final permanent =
          kind.startsWith('delete_') || kind == 'empty_recycle_bin';
      final restoring = kind.startsWith('restore_');
      final itemTitle = group?['name'] as String? ?? selectedTitle ?? '条目';
      String? restoreDestination;
      String? restorePath;
      if (restoring) {
        bool currentRestore() => valid() && matchesSelection();
        Future<BridgeRecycleRestorePlan> plan([WorkspaceGroupChoice? choice]) async {
          try {
            return await planRecycleRestore(
              hostHandle: BigInt.from(current.host),
              sessionHandle: BigInt.from(current.handle),
              epoch: BigInt.from(current.epoch),
              expectedRevision: BigInt.from(confirmedRevision),
              id: id!,
              group: group != null,
              choice: choice == null ? null : BridgeRecycleRestoreChoice(group: choice.group),
            );
          } on BridgeReadError catch (failure) {
            throw switch (failure) {
              BridgeReadError.conflict => PlatformException(
                code: 'core_10', message: '密码库已改变，请重新选择条目或分组。',
              ),
              BridgeReadError.invalidHandle || BridgeReadError.locked || BridgeReadError.staleEpoch =>
                PlatformException(code: 'core_4', message: '密码库已锁定或切换，请重新解锁。'),
              _ => PlatformException(
                code: 'restore_origin', message: '无法读取恢复位置，请刷新后重试。',
              ),
            };
          }
        }
        var restore = await plan();
        if (!currentRestore()) return;
        if (restore.chooseDestination) {
          if (!groupList.isAtRevision(confirmedRevision)) await loadGroups();
          if (!currentRestore()) return;
          final choice = await draftDialogs.show<WorkspaceGroupChoice>(
            context,
            (_) => workspaceGroupPicker(
              initial: null,
              groups: () => groups,
              isCurrent: currentRestore,
              hasMore: () => groupList.hasMore,
              loadMore: () => loadGroups(more: true),
              restoreItem: itemTitle,
            ),
          );
          if (choice == null || !currentRestore()) return;
          restore = await plan(choice);
          if (!currentRestore()) return;
        }
        restoreDestination = restore.targetGroup;
        restorePath = restore.root ? '密码库根目录' : restore.path;
      }
      final label = kind == 'empty_recycle_bin'
          ? '清空回收站'
          : permanent
          ? '永久删除'
          : restoring
          ? '恢复'
          : '移入回收站';
      final target = kind == 'empty_recycle_bin'
          ? ''
          : group == null
          ? '条目'
          : '分组';
      Future<MutationSaveResult> commit(bool Function() isCurrent) async {
        void onStaged(bool _) {
          staged = true;
          if (publishMutationReceipt(coordinator.receipt, current)) {
            setState(() => dirty = true);
          }
        }
        void onCommitted(BridgeSaveState result) {
          coordinator.recordAccepted(result, onStaged);
        }
        return coordinator.run(
          staged: staged,
          isCurrent: isCurrent,
          submit: () => kind == 'empty_recycle_bin'
              ? submitVaultMutation(current, (workspace, sessionCurrent) =>
                  workspace.emptyRecycleBin(
                    expectedRevision: confirmedRevision,
                    isCurrent: sessionCurrent,
                    isCommandCurrent: isCurrent,
                    onCommitted: onCommitted,
                  ), isCommandCurrent: isCurrent)
              : group == null
              ? submitEntryMutation(current, BridgeEntryMutation(
                  kind: switch (kind) {
                    'trash_entry' => BridgeEntryMutationKind.trash,
                    'restore_entry' => BridgeEntryMutationKind.restore,
                    'delete_entry' => BridgeEntryMutationKind.delete,
                    _ => throw StateError('Unsupported entry operation: $kind'),
                  },
                  id: id!,
                  targetGroup: restoreDestination,
                  tags: const [],
                ), expectedRevision: confirmedRevision,
                  isCommandCurrent: isCurrent, onCommitted: onCommitted)
              : submitGroupMutation(current, BridgeGroupMutation(
                  kind: switch (kind) {
                    'trash_group' => BridgeGroupMutationKind.trash,
                    'restore_group' => BridgeGroupMutationKind.restore,
                    'delete_group' => BridgeGroupMutationKind.delete,
                    _ => throw StateError('Unsupported group operation: $kind'),
                  },
                  id: id,
                  parent: restoreDestination,
                ), expectedRevision: confirmedRevision,
                  isCommandCurrent: isCurrent, onCommitted: onCommitted),
          save: (revision) => saveBoundSession(
            current,
            expectedRevision: revision,
            isCommandCurrent: isCurrent,
          ),
          onStaged: onStaged,
        );
      }

      final direct = restoring || group == null && !permanent;
      var saved = false;
      if (direct) {
        try {
          saved = await commit(() => valid() && matchesSelection()) == MutationSaveResult.saved;
        } on PlatformException {
          if (!staged) rethrow;
        }
      }
      if (!saved && (!direct || staged) && valid()) {
        late final DialogRoute<bool> route;
        final confirmation = recycleMutationDialog(
          title: '$label$target？',
          subject: kind == 'empty_recycle_bin' ? null : itemTitle,
          label: label,
          emptyBin: kind == 'empty_recycle_bin',
          recycledEntryCount: kind == 'empty_recycle_bin'
              ? groupList.recycledEntryCountAt(confirmedRevision)
              : null,
          permanent: permanent,
          restoring: restoring,
          group: group != null,
          recycleDisabled: disabled,
          isCurrent: () => valid() && matchesSelection() && route.isActive,
          isStaged: () => staged,
          retryBlocked: () => coordinator.retryBlocked,
          onConflict: () => conflict = true,
          confirm: commit,
        );
        route = DialogRoute<bool>(
          context: context,
          barrierDismissible: false,
          builder: (dialog) {
            editorContext = dialog;
            return confirmation;
          },
        );
        saved = await Navigator.of(context).push(route) ?? false;
        await route.completed;
      }
      if (valid() && staged) {
        setState(() {
          clearSelection();
        });
        await loadGroups();
        if (valid()) await page(0);
      }
      if (saved && valid()) {
        await refreshStructuralHistory();
        if (valid()) {
          final history = structuralHistory;
          final undo = group == null && !restoring && !permanent &&
              history?.canUndo == true &&
              history?.undoKind == BridgeStructuralActionKind.entryTrash;
          recycleNoticeTimer?.cancel();
          setState(() {
            recycleNotice = (
              session: current,
              message: kind == 'empty_recycle_bin' ? '回收站已清空' :
                  restoring ? (restorePath == null
                      ? '已恢复「$itemTitle」'
                      : '已将「$itemTitle」恢复到 $restorePath') :
                  permanent ? '已永久删除「$itemTitle」' : '已将「$itemTitle」移入回收站',
              undo: undo ? () {
                if (!sameSession()) return;
                setState(() => recycleNotice = null);
                unawaited(dispatchUndoRedo(false, expected: history));
              } : null,
            );
          });
          recycleNoticeTimer = Timer(Duration(seconds: undo ? 8 : 3), () {
            if (mounted) setState(() => recycleNotice = null);
          });
        }
      }
    } on PlatformException catch (e) {
      if (valid()) setState(() => failure(e));
    } finally {
      if (sameSession()) {
        editorContext = null;
        setState(() => editing = false);
      } else if (!mounted) {
        editing = false;
      }
    }
    if (valid() && conflict) await resolveSaveConflict(started);
  }

  Future<void> showVaultSettings() async {
    if (mutationBlocked) {
      setState(() => error = '无法确认上次修改结果，请关闭后重新打开密码库核对');
      return;
    }
    final current = token, started = operation;
    final session = sessionController.value.session;
    if (session == null || busy || editing || leaving) return;
    bool valid() => mounted && operation == started && token == current;
    // Finish previously submitted changes before taking the settings snapshot.
    // Failed/conflicting saves retain content and cancel this open attempt.
    if (!await mayLeave() || !valid()) return;
    final access = workspaceAccess;
    if (access == null) return;
    setState(() => editing = true);
    final coordinator = mutationCoordinator(current, started);
    bool staged = false, conflict = false;
    VaultSettingsExit? exit;
    VaultSettingsInputs? inputs;
    try {
      await refreshEditingState();
      if (!valid()) return;
      final snapshot = await access.settings();
      if (!valid() || !snapshot.matches(session))
        return;
      final form = inputs = VaultSettingsInputs(snapshot);
      structureControllers = form.controllers;
      exit = await settingsDialogs.show<VaultSettingsExit>(
        context,
        (dialog) {
          editorContext = dialog;
          bool currentDialog() =>
              valid() && dialog.mounted && ModalRoute.of(dialog)?.isActive == true;
          return VaultSettingsDialog(
            snapshot: snapshot,
            inputs: form,
            readOnly: !canWriteVault,
            apply: (mutation) async {
              if (mutationBlocked)
                return const VaultSettingsSaveResult(
                  saved: false,
                  staged: false,
                  error: '无法确认修改结果，请关闭后重新打开密码库核对',
                );
              if (!currentDialog())
                return VaultSettingsSaveResult(saved: false, staged: staged);
              try {
                // Directory access may be revoked by the previous save. Read
                // Rust's current qualification before retrying the same draft.
                await refreshEditingState();
                if (!currentDialog())
                  return VaultSettingsSaveResult(
                    saved: false,
                    staged: staged,
                  );
                if (!authorized) {
                  final granted = await authorizeWorkspaceEditing(current);
                  if (!currentDialog())
                    return VaultSettingsSaveResult(
                      saved: false,
                      staged: staged,
                    );
                  if (granted != true)
                    return VaultSettingsSaveResult(
                      saved: false,
                      staged: staged,
                      error: '尚未授权保存，设置更改已保留',
                    );
                  await refreshEditingState();
                }
                if (!currentDialog())
                  return VaultSettingsSaveResult(
                    saved: false,
                    staged: staged,
                  );
                final result = await access.saveVaultSettings(
                  snapshot: snapshot,
                  mutation: mutation,
                  coordinator: coordinator,
                  staged: staged,
                  isSessionCurrent: valid,
                  isCommandCurrent: currentDialog,
                  saveRevision: (revision) async {
                    await saveBoundSession(
                      current!,
                      expectedRevision: revision,
                      isCommandCurrent: currentDialog,
                    );
                  },
                  onStaged: (_) {
                    staged = true;
                    if (!publishMutationReceipt(coordinator.receipt, current)) return;
                    setState(() {
                      if (mutation.name case final name?) {
                        sessionController.updateVaultTitle(current!, name);
                      }
                      dirty = true;
                    });
                  },
                );
                if (!currentDialog())
                  return VaultSettingsSaveResult(
                    saved: false,
                    staged: staged,
                  );
                if (result == MutationSaveResult.saved) {
                  return const VaultSettingsSaveResult(
                    saved: true,
                    staged: true,
                  );
                }
                return VaultSettingsSaveResult(
                  saved: false,
                  staged: staged,
                  error: staged
                      ? '修改已保留，尚未写入密码库，请重试保存'
                      : '无法确认修改结果，请关闭后重新打开密码库核对',
                );
              } on PlatformException catch (e) {
                if (currentDialog() &&
                    staged &&
                    e.code == 'external_modification') {
                  conflict = true;
                  Navigator.pop(dialog);
                }
                return VaultSettingsSaveResult(
                  saved: false,
                  staged: staged,
                  error: e.message ?? '无法保存设置，请重试',
                );
              } on UnimplementedError {
                rethrow;
              } catch (_) {
                return VaultSettingsSaveResult(
                  saved: false,
                  staged: staged,
                  error: '无法保存设置，请重新打开密码库后重试',
                );
              }
            },
          );
        },
      );
      if (valid() && staged) {
        await loadGroups();
        if (valid()) await page(offset);
      }
    } on PlatformException catch (e) {
      if (valid()) setState(() => failure(e));
    } finally {
      editorContext = null;
      structureControllers = [];
      inputs?.dispose();
      if (mounted) {
        setState(() => editing = false);
      } else {
        editing = false;
      }
    }
    if (valid() && conflict) await resolveSaveConflict(started);
    if (valid() && exit == VaultSettingsExit.credentials)
      await changeCredentials();
  }

  Future<void> changeCredentials() async {
    if (mutationBlocked) {
      setState(() => error = '无法确认上次修改结果，请关闭后重新打开密码库核对');
      return;
    }
    final current = token, started = operation;
    if (current == null ||
        !canWriteVault ||
        busy ||
        editing ||
        leaving)
      return;
    final access = workspaceAccess;
    if (access == null) return;
    bool valid() =>
        mounted && started == operation && identical(token, current);
    if (!authorized) {
      setState(() => busy = true);
      try {
        final granted = await authorizeWorkspaceEditing(current);
        if (!valid() || granted != true) return;
        await refreshEditingState();
      } on PlatformException catch (error) {
        if (valid())
          setState(() => this.error = credentialsErrorMessage(error));
        return;
      } on UnimplementedError {
        rethrow;
      } catch (_) {
        if (valid()) setState(() => error = '无法授权保存，主密码未更改，请重试');
        return;
      } finally {
        if (valid()) setState(() => busy = false);
      }
      if (!valid() || !authorized) return;
    }
    editing = true;
    bool staged = false, conflict = false, credentialsSaved = false;
    final secret = TextEditingController(),
        confirmation = TextEditingController();
    final controllers = [secret, confirmation];
    BuildContext? credentialContext;
    structureControllers = controllers;
    try {
      final state = await access.prepareCredentialChange(
        isCommandCurrent: valid,
        save: (revision) => saveSubmittedChangesForTask(
          current,
          revision.toInt(),
          valid,
        ),
      );
      if (state == null || !valid()) return;
      final coordinator = AcceptedMutationSaveCoordinator();
      final route = DialogRoute<bool>(
        context: context,
        barrierDismissible: false,
        builder: (dialog) {
          credentialContext = dialog;
          editorContext = dialog;
          return CredentialsDialog(
            password: secret,
            confirmation: confirmation,
            apply: (password) async {
              if (!valid() || !dialog.mounted) {
                return CredentialsSaveResult(saved: false, staged: staged);
              }
              var proposed = password;
              password = '';
              void onAccepted(int _) {
                staged = true;
                final published = publishMutationReceipt(coordinator, current);
                proposed = '';
                secret.clear();
                confirmation.clear();
                if (published) setState(() => dirty = true);
              }
              try {
                final saved = await coordinator.run(
                  isCurrent: () => valid() && dialog.mounted,
                  execute: () => access.changeMasterPassword(
                    state,
                    proposed,
                    isSelected: () => valid() && dialog.mounted,
                    onAccepted: (revision) =>
                        coordinator.recordAccepted(revision, onAccepted: onAccepted),
                  ),
                  onAccepted: onAccepted,
                  save: (accepted) => saveBoundSession(
                    current,
                    expectedRevision: accepted,
                    isCommandCurrent: () => valid() && dialog.mounted,
                  ),
                );
                if (!valid() || !dialog.mounted) {
                  return CredentialsSaveResult(saved: false, staged: staged);
                }
                if (saved) {
                  credentialsSaved = true;
                  return const CredentialsSaveResult(saved: true, staged: true);
                }
                return CredentialsSaveResult(
                  saved: false,
                  staged: staged,
                  error: staged ? '新主密码已保留，尚未写入密码库，请重试保存' : '尚未确认修改，请重试',
                );
              } on PlatformException catch (error) {
                final retryBlocked = credentialRetryBlocked(code: error.code);
                if (retryBlocked) {
                  proposed = '';
                  secret.clear();
                  confirmation.clear();
                }

                if (valid() &&
                    dialog.mounted &&
                    staged &&
                    error.code == 'external_modification') {
                  conflict = true;
                  Navigator.pop(dialog, false);
                }
                return CredentialsSaveResult(
                  saved: false,
                  staged: staged,
                  error: credentialsErrorMessage(error, staged: staged),
                  canRetry: !retryBlocked,
                );
              } on UnimplementedError {
                rethrow;
              } catch (_) {
                return CredentialsSaveResult(
                  saved: false,
                  staged: staged,
                  error: staged ? '新主密码已保留，尚未写入密码库，请重试保存' : '无法修改主密码，请重试',
                );
              } finally {
                proposed = '';
              }
            },
          );
        },
      );
      await Navigator.of(context).push(route);
      await route.completed;
    } on PlatformException catch (error) {
      if (valid()) setState(() {
        if (error.code == 'dirty') dirty = true;
        this.error = credentialsErrorMessage(error);
      });
    } on UnimplementedError {
      rethrow;
    } catch (_) {
      if (valid()) setState(() => error = '无法打开主密码设置，请重试');
    } finally {
      if (identical(editorContext, credentialContext)) editorContext = null;
      if (identical(structureControllers, controllers))
        structureControllers = [];
      secret.clear();
      confirmation.clear();
      secret.dispose();
      confirmation.dispose();
      if (valid())
        setState(() => editing = false);
      else if (!mounted)
        editing = false;
    }
    if (valid() && credentialsSaved && selected != null) {
      final id = selected!,
          request = selectionRequest + 1,
          refreshGeneration = presentationFailureGeneration;
      await selectRefreshedEntry(id);
      if (valid() &&
          selected == id &&
          selectionRequest == request &&
          presentationFailureGeneration != refreshGeneration) {
        await reloadSavedContent();
      }
    }
    if (valid() && conflict) await resolveSaveConflict(started);
  }

  Future<bool?> addAttachmentAndSave(
    BridgeUnlockState current,
    String id,
    int revision,
    bool Function() isCurrent,
  ) async {
    final workspace = workspaceAccess;
    if (workspace == null || !isCurrent()) return null;
    final receipt = AcceptedMutationSaveCoordinator();
    final state = await workspace.credentialState(isCommandCurrent: isCurrent);
    if (!isCurrent()) return null;
    requireEditorBaseRevision(
      current,
      state,
      observed: revision,
      dirtyMessage: '密码库状态已改变，请刷新附件列表后重试',
      changedMessage: '条目已改变，请刷新附件列表后重试',
    );
    void onAccepted(int _) {
      if (publishMutationReceipt(receipt, current)) {
        setState(() => dirty = true);
      }
    }
    return workspace.withStagedEntryAttachment<bool>(
      id,
      revision,
      isSelected: isCurrent,
      onAccepted: (revision) => receipt.recordAccepted(revision, onAccepted: onAccepted),
      use: (accept) async {
        (Object, StackTrace)? failure;
        final result = await receipt.retryConfirmed(
          context: BridgeSaveFailureContext.attachment,
          isCurrent: isCurrent,
          attempt: () async {
            failure = null;
            try {
              final saved = await receipt.run(
                isCurrent: isCurrent,
                execute: accept,
                onAccepted: onAccepted,
                save: (accepted) => saveBoundSession(
                  current,
                  expectedRevision: accepted,
                  isCommandCurrent: isCurrent,
                ),
              );
              return BridgeConfirmedMutationAttempt(saved: saved, revoked: !saved);
            } catch (error, trace) {
              failure = (error, trace);
              return BridgeConfirmedMutationAttempt(
                saved: false,
                revoked: false,
                failure: error is PlatformException ? error.code : 'workspace_unconfirmed',
              );
            }
          },
          confirmRetry: (notice) async {
            final uncertain = notice.unconfirmed, staged = notice.accepted;
            final previous = editorContext;
            BuildContext? retryContext;
            final retry = await showDialog<bool>(
              context: context,
              barrierDismissible: false,
              builder: (dialog) {
                retryContext = dialog;
                editorContext = dialog;
                return KAlertDialog(
                  title: Text(
                    uncertain
                        ? '尚未确认保存结果'
                        : staged
                        ? '尚未保存'
                        : '尚未添加附件',
                  ),
                  content: Text(
                    uncertain
                        ? '附件修改已保留，但无法确认是否完成保存，请重试保存。'
                        : staged
                        ? '附件修改已保留，尚未写入密码库。请检查备份位置、磁盘连接、空间与权限后重试保存。'
                        : '无法保留附件修改，请检查密码库与存储空间后重试。',
                  ),
                  actions: [
                    KTextAction(
                      onPressed: () => Navigator.pop(dialog, false),
                      child: Text(staged ? '保留并关闭' : '取消'),
                    ),
                    KPrimaryAction(
                      onPressed: () => Navigator.pop(dialog, true),
                      child: Text(staged ? '重试保存' : '重试添加'),
                    ),
                  ],
                );
              },
            );
            if (identical(editorContext, retryContext)) editorContext = previous;
            if (!isCurrent() &&
                previous != null &&
                previous.mounted &&
                (ModalRoute.of(previous)?.isCurrent ?? false))
              Navigator.of(previous).pop();
            return retry == true;
          },
        );
        if (result == BridgeConfirmedMutationOutcome.saved) return true;
        if (result == BridgeConfirmedMutationOutcome.revoked) return null;
        if (failure case (final error, final trace)) {
          Error.throwWithStackTrace(error, trace);
        }
        return null;
      },
    );
  }

  Future<void> showAttachments() async {
    final current = token,
        id = selected,
        started = operation,
        selection = selectionRequest;
    if (current == null ||
        id == null ||
        detailRevision == null ||
        busy ||
        editing ||
        leaving)
      return;
    final access = workspaceAccess;
    if (access == null) return;
    final initialRevision = detailRevision!;
    bool sameSession() => mounted && started == operation && identical(token, current);
    bool valid() => sameSession() && selected == id && selectionRequest == selection;
    var attachmentsOpen = true;
    BuildContext? attachmentsContext;
    bool currentDialog() {
      final dialog = attachmentsContext;
      return attachmentsOpen && valid() && dialog != null && dialog.mounted &&
          ModalRoute.of(dialog)?.isActive == true;
    }
    bool changed = false;
    editing = true;
    Future<bool> mutateAttachment(
      int revision,
      Future<bool?> Function() submit,
    ) async {
      if (!currentDialog()) return false;
      await saveSubmittedChangesForTask(current, revision, currentDialog);
      if (!currentDialog()) return false;
      if (!authorized) {
        final granted = await authorizeWorkspaceEditing(current);
        if (!currentDialog() || granted != true) return false;
        await refreshEditingState();
        if (!currentDialog() || !authorized) return false;
      }
      final result = await submit();
      if (!currentDialog() || result != true) return false;
      changed = true;
      return true;
    }

    Future<bool> add(int revision) => mutateAttachment(
      revision,
      () => addAttachmentAndSave(current, id, revision, currentDialog),
    );

    Future<bool> remove(String name, int revision) => mutateAttachment(
      revision,
      () => saveConfirmedMutation(
        current,
        (onCommitted) => submitVaultMutation(
          current,
          (workspace, isCurrent) => workspace.mutateEntryContent(
            BridgeEntryContentMutation(
              kind: BridgeEntryContentMutationKind.removeAttachment,
              id: id,
              name: name,
            ),
            revision,
            isCurrent: isCurrent,
            isCommandCurrent: currentDialog,
            onCommitted: onCommitted,
          ),
          isCommandCurrent: currentDialog,
        ),
        isCurrent: currentDialog,
      ),
    );

    final editable = canWriteVault && !selectedRecycled;
    final route = entryAttachmentsRoute(
      context,
      access: access,
      id: id,
      revision: initialRevision,
      isCurrent: currentDialog,
      onOpen: (dialog) {
        attachmentsContext = dialog;
        editorContext = dialog;
      },
      add: editable ? add : null,
      remove: editable ? remove : null,
    );
    try {
      await Navigator.of(context).push(route);
      attachmentsOpen = false;
      await route.completed;
      if (changed && valid()) {
        await page(0);
        if (mounted && started == operation) await selectRefreshedEntry(id);
      }
    } finally {
      if (identical(editorContext, attachmentsContext)) editorContext = null;
      if (sameSession())
        setState(() => editing = false);
      else if (!mounted)
        editing = false;
    }
  }

  Future<void> showHistory() async {
    if (mutationBlocked) {
      setState(() => error = '无法确认上次修改结果，请关闭后重新打开密码库核对');
      return;
    }
    final current = token,
        id = selected,
        started = operation,
        selection = selectionRequest;
    if (current == null ||
        id == null ||
        detailRevision == null ||
        busy ||
        editing ||
        leaving)
      return;
    final workspace = workspaceAccess;
    if (workspace == null) return;
    final initialRevision = detailRevision!;
    final history = HistoryMutation();
    editing = true;
    bool conflict = false;
    var historyOpen = true;
    BuildContext? historyContext;
    final controllers = List.generate(256, (_) => TextEditingController());
    historyControllers = controllers;
    structureControllers = controllers;
    bool sameSession() => mounted && started == operation && token == current;
    bool valid() =>
        sameSession() && selected == id && selectionRequest == selection;
    final route = DialogRoute<bool>(
      context: context,
      barrierDismissible: false,
      builder: (dialog) {
        historyContext = dialog;
        editorContext = dialog;
        bool currentHistory() => historyOpen && valid() && dialog.mounted;
        Future<HistoryRestoreSaveResult> applyHistory(
          int index,
          int revision, {
          bool deleting = false,
        }) => workspace.applyHistoryMutation(
          mutation: history,
          id: id,
          index: index,
          revision: revision,
          deleting: deleting,
          isCommandCurrent: currentHistory,
          prepare: (staged) async {
            if (!staged) {
              await saveSubmittedChangesForTask(current, revision, currentHistory);
              if (!currentHistory()) return null;
            }
            if (!authorized) {
              final granted = await authorizeWorkspaceEditing(current);
              if (!currentHistory()) return null;
              if (granted == true) {
                await refreshEditingState();
                if (!currentHistory()) return null;
              }
              if (granted != true || !authorized) {
                return deleting ? '尚未授权保存，未删除历史版本' : '尚未授权保存，未恢复历史版本';
              }
            }
            return null;
          },
          onAccepted: () {
            for (final controller in controllers) {
              controller.clear();
            }
            if (publishMutationReceipt(history.receipt, current)) {
              setState(() => dirty = true);
            }
          },
          saveRevision: (accepted) => saveBoundSession(
            current,
            expectedRevision: accepted,
            isCommandCurrent: currentHistory,
          ),
          onConflict: () {
            conflict = true;
            Navigator.pop(dialog, false);
          },
        );

        final editable = canWriteVault;
        return entryHistoryDialog(
          access: workspace,
          id: id,
          revision: initialRevision,
          controllers: controllers,
          isCurrent: currentHistory,
          restore: editable ? (index, revision) => applyHistory(index, revision) : null,
          remove: editable
              ? (index, revision) => applyHistory(index, revision, deleting: true)
              : null,
        );
      },
    );
    try {
      await Navigator.of(context).push(route);
      historyOpen = false;
      await route.completed;
      if (history.staged && valid() && !conflict) {
        await page(0);
        if (sameSession()) await selectRefreshedEntry(id);
      }
    } finally {
      if (identical(editorContext, historyContext)) editorContext = null;
      if (identical(historyControllers, controllers)) historyControllers = [];
      if (identical(structureControllers, controllers))
        structureControllers = [];
      for (final controller in controllers) {
        controller.clear();
        controller.dispose();
      }
      if (sameSession()) {
        setState(() => editing = false);
      } else if (!mounted) {
        editing = false;
      }
    }
    if (sameSession() && conflict) await resolveSaveConflict(started);
  }

  Map<String, dynamic>? get selectedEntrySummary =>
      entrySelection.summary;

  Widget entryIcon({double size = 40}) => EntryAvatar(
    title: selectedTitle ?? '',
    entryId: selected,
    bytes: selectedIconBytes,
    size: size,
    entryType: selectedEntrySummary?['entryType'] as String?,
    iconIndex: selectedEntrySummary?['iconIndex'] as int?,
    username: selectedEntrySummary?['username'] as String?,
  );

  Widget entryEditor() {
    if (workspaceLoading) return const Center(child: CircularProgressIndicator());
    final instance = workspaceInstance;
    final access = workspaceAccess;
    final location = entryGroupLocation(workspaceGroup, groupLocationNode);
    return EntryWorkspace(
          fields: workspaceFields,
          leading: workspaceCreating
              ? EntryAvatar(
                  title: workspaceTemplate.label,
                  entryType: workspaceTemplate.name,
                  size: 56,
                )
              : entryIcon(size: 56),
          creating: workspaceCreating,
          saving: workspaceSaving,
          staged: workspaceStaged,
          submissionBlocked: workspaceSubmissionBlocked,
          error: workspaceError,
          hasEdits: () => hasWorkspaceEdits,
          onSave: selectingWorkspaceAttachment
              ? null
              : () => unawaited(commands.invoke(AppCommand.save)),
          onCancel: () => unawaited(closeEntryWorkspace()),
          onAddField: (name, protected) {
            setState(
              () => workspaceFields.add(
                EntryDraftField(name, protected, '', isNew: true),
              ),
            );
            recordWorkspaceChange(immediate: true);
          },
          generatePassword: generatePassword,
          copyGeneratedPassword: access != null && access.canCopy
              ? (value, previewIsCurrent) => access.copyGenerated(
                  value,
                  isCurrent: () => mounted && workspaceOpen &&
                      workspaceInstance == instance && previewIsCurrent(),
                )
              : null,
          onGeneratingChanged: (value) {
            if (mounted && workspaceOpen && workspaceInstance == instance) {
              setState(() => workspaceGenerating = value);
            }
          },
          groupName: workspaceGroupLabel,
          locationSegments: location.segments,
          onChooseGroup: () => unawaited(chooseWorkspaceGroup()),
          canUndo: commands.isEnabled(AppCommand.undoDraft),
          canRedo: commands.isEnabled(AppCommand.redoDraft),
          onUndo: () => unawaited(commands.invoke(AppCommand.undoDraft)),
          onRedo: () => unawaited(commands.invoke(AppCommand.redoDraft)),
          onDraftChanged: recordWorkspaceChange,
          onAddTotp: addWorkspaceTotp,
          offerTotp: workspaceCreating
              ? workspaceTemplate == EntryTemplate.login
              : switch (selectedEntrySummary?['entryType']) {
                  'login' => true,
                  null => selectedEntrySummary?['iconIndex'] == 0 ||
                      (selectedEntrySummary?['iconIndex'] == null &&
                          workspaceFields.any((field) => field.name == 'Password')),
                  _ => false,
                },
          attachments: workspaceAttachments,
          attachmentTotal: workspaceAttachmentTotal,
          loadingMoreAttachments: loadingMoreWorkspaceAttachments,
          onLoadMoreAttachments: loadMoreWorkspaceAttachments,
          addedAttachments: workspaceAddedAttachments,
          onAddAttachment: !selectingWorkspaceAttachment &&
                  access?.writeAccess != null
              ? stageWorkspaceAttachment
              : null,
          onRemoveAddedAttachment: removeWorkspaceAttachment,
          removedAttachments: workspaceRemovedAttachments,
          onToggleAttachmentRemoval: (name) =>
              draftAttachmentsController.toggleRemoval(workspaceInstance, name),
          tags: workspaceTags,
          loadTags: access?.tags,
          dialogs: draftDialogs,
          scrollIdentity: workspaceCreating ? null : ('entry-content', selected),
          onTagsChanged: setWorkspaceTags,
        );
  }

  Widget selectedReadingPane() {
    final current = token, id = selected, detail = selectedDetail;
    final request = selectionRequest, started = operation;
    final access = workspaceAccess;
    bool isCurrent() => mounted && started == operation &&
        identical(token, current) && request == selectionRequest &&
        selected == id && identical(selectedDetail, detail);
    return EntryDetailReadingPane.forSession(
      title: selectedTitle ?? '',
      groupLocationNode: groupLocationNode,
      username: selectedEntrySummary?['username'] as String?,
      iconIndex: selectedEntrySummary?['iconIndex'] as int?,
      favorite: favoriteIDs.contains(id),
      commands: commands,
      editable: canWriteVault,
      editTooltip: canWriteVault
          ? '编辑条目'
          : readOnlyReason ?? '当前密码库为只读，无法编辑条目',
      inspector: inspector,
      access: access,
      entryId: id,
      onRetry: busy || editing || leaving || selectedEntrySummary == null
          ? null
          : () {
              final summary = selectedEntrySummary;
              if (summary != null) unawaited(selectEntry(summary));
            },
      selectionStamp: request,
      isCurrent: isCurrent,
      canRunActions: () => !busy && !editing && !leaving,
      update: setState,
      onFailure: failure,
      entryType: selectedEntrySummary?['entryType'] as String?,
      modifiedAt: selectedEntrySummary?['modifiedAt'] as int?,
    );
  }

  Widget sidebarPane(
    VaultWorkspaceLayout layout,
    Set<String> collapsedGroups,
    VoidCallback? onEntries,
    String title,
    bool showAppActions,
  ) {
    final writable = canWriteVault;
    final groupActionSize = layout.narrow
        ? 44.0
        : layout.sidebarCollapsed
        ? 36.0
        : 28.0;
    final palette = KDesign.of(context).palette;
    final lockButton = DecoratedBox(
      decoration: BoxDecoration(
        color: palette[KColorRole.workspaceSky],
        shape: BoxShape.circle,
      ),
      child: SizedBox(
        width: 36,
        height: 36,
        child: KIconButton(
          key: const Key('lock'),
          tooltip: '锁定密码库',
          icon: const Icon(Icons.lock_outline, size: 18),
          color: palette[KColorRole.onWorkspaceSky],
          onPressed: commands.callback(AppCommand.lock),
        ),
      ),
    );
    return VaultSidebarPane.workspace(
      location: sidebarLocation,
      tag: tagFilter,
      favoriteCount: favoriteIDs.length,
      onEntries: onEntries,
      onFavorites: busy || editing
          ? null
          : () => selectSidebarSection(VaultNavigationSection.favorites),
      onTags: busy || editing ? null : filterByTag,
      groups: groupList.groups,
      width: layout.sidebarPaneWidth,
      collapsed: collapsedGroups,
      writable: writable,
      commands: commands,
      onSelect: chooseGroup,
      onToggle: navigationController.toggleGroup,
      dragScope: () => (operation: operation, session: token),
      onLoadMore: groupList.hasMore ? () => loadGroups(more: true) : null,
      compact: layout.sidebarCollapsed,
      heading: VaultSidebarIdentity(
        title: title,
        writable: writable,
        accessExplanation: writable ? null : readOnlyReason,
        filename: name,
        location: openingFlow.recentVaults.where((item) => item.current).firstOrNull,
        compact: layout.sidebarCollapsed,
      ),
      onGenerate: showStandaloneGenerator,
      groupAction: writable
          ? KIconButton(
              key: const Key('new-group'),
              tooltip: '新建分组',
              constraints: BoxConstraints.tightFor(
                width: groupActionSize,
                height: groupActionSize,
              ),
              padding: EdgeInsets.zero,
              icon: const Icon(Icons.create_new_folder_outlined, size: 17),
              onPressed: commands.isArgumentEnabled(
                groupEditorCommand,
                const GroupEditorRequest(),
              )
                  ? () => dispatchGroupEditor()
                  : null,
            )
          : null,
      footer: [
        if (dirty)
          if (layout.sidebarCollapsed)
            const KTooltip(
              message: '有未保存的修改',
              child: Icon(Icons.edit_outlined, size: 18),
            )
          else
            const Text('有未保存的修改'),
        if (layout.sidebarCollapsed) ...[
          if (showAppActions)
            VaultAppActions(commands: commands, inWorkspace: true, compact: true),
          Center(child: lockButton),
        ] else if (!layout.narrow)
          Row(
            children: [
              lockButton,
              const Spacer(),
              if (showAppActions)
                VaultAppActions(
                  commands: commands,
                  inWorkspace: true,
                  compact: true,
                ),
            ],
          ),
      ],
    );
  }

  void navigateEntries({EntryOrder? order, int offset = 0}) {
    if (busy || editing || leaving || loadingFilteredEntries || token == null)
      return;
    unawaited(
      navigationController.navigateEntries(
        clearSelection: () => setState(clearSelection),
        load: page,
        order: order,
        offset: offset,
      ),
    );
  }

  Widget entryListPane(VaultWorkspaceLayout layout, VoidCallback? onGroups) {
    final shown = entries;
    final group = groupList.index[selectedGroup];
    final atRecycleRoot = group?.recycleBin == true;
    final inRecycleBin = atRecycleRoot || group?.recycled == true;
    final hasGroupContents = group != null &&
        (group.entries > BigInt.zero || group.hasChildren);
    final emptyRequest = atRecycleRoot && hasGroupContents && group != null
        ? GroupOperationRequest(group.id, GroupOperation.emptyRecycleBin)
        : null;
    final groupTitle = group == null || atRecycleRoot
        ? null
        : groupDisplayName(group.name);
    return EntryListPane.workspace(
      inRecycleBin: inRecycleBin,
      recycleBinEmpty: atRecycleRoot && !hasGroupContents,
      groupName: groupTitle,
      groupPath: groupTitle == null ? null : entryGroupLocation(
        group?.id,
        groupLocationNode,
        recycled: inRecycleBin,
      ).label,
      onEmptyRecycle: emptyRequest != null && canPerformGroupOperation(emptyRequest)
          ? () => unawaited(commands.invokeArgument(groupOperationCommand, emptyRequest))
          : null,
      onGroups: onGroups,
      leading: layout.narrow
          ? null
          : KIconButton(
              key: const Key('workspace-sidebar'),
              tooltip: layout.sidebarCollapsed ? '展开侧栏' : '收起侧栏',
              constraints: const BoxConstraints.tightFor(width: 32, height: 36),
              padding: EdgeInsets.zero,
              icon: const Icon(Icons.view_sidebar_outlined, size: 20),
              onPressed: commands.callback(AppCommand.toggleSidebar),
            ),
      onCreate: commands.callback(AppCommand.newEntry),
      section: sidebarLocation.section,
      tag: tagFilter,
      search: filter,
      searchFocus: searchFocus,
      onSearch: searchChanged,
      onNavigate: moveSelectionBy,
      sort: entrySort,
      onSort: busy || editing || loadingFilteredEntries
          ? null
          : (value) => navigateEntries(order: value),
      loading: loadingFilteredEntries,
      error: entryListError,
      onRetry: busy || editing || leaving ? null : () => unawaited(page(0)),
      entries: shown,
      favorites: favoriteIDs,
      scrollIdentity: (sidebarLocation.section, sidebarLocation.group, tagFilter,
        filter.text, entrySort.order, entrySort.descending, offset),
      onAll: busy || editing || leaving ? null : () => chooseGroup(null),
      onFavorites: busy || editing || leaving
          ? null
          : () => unawaited(selectSidebarSection(VaultNavigationSection.favorites)),
      selected: selected,
      iconAccess: workspaceAccess,
      compact: widget.listDensity == 'compact',
      onSelect: busy ? null : activateEntry,
      wrapRow: (entry, row) => KContextMenuTarget(
        controller: _entryContextMenus,
        onOpen: (position) => showEntryContextMenu(entry, position),
        child: row,
      ),
      wrapContent: (content) => Focus(focusNode: entryListFocus, child: content),
      total: total,
      offset: offset,
      onPage: busy || editing || loadingFilteredEntries
          ? null
          : (next) => navigateEntries(offset: next),
    );
  }

  Widget unlockedWorkspace(
    WindowNavigation navigation,
    PlatformServices services,
    String title,
  ) => VaultWorkspaceBody.session(
    key: workspaceNavigationCommands.bodyKey,
    navigation: navigation,
    navigationController: navigationController,
    hasSelection: selected != null,
    editorOpen: workspaceOpen,
    title: title,
    commands: commands,
    notices: [
      if (recycleNotice case (session: final session, message: final message, undo: final undo)
          when identical(session, token))
        VaultWorkspaceNotice(
          message,
          inlineAction: undo == null ? null : (label: '撤销', run: undo),
        ),
      if (_vaultEntry.feedback()
          case (message: final String message, canReselect: final canReselect))
        VaultWorkspaceNotice(
          message,
          key: Key(error == null || showPasswordError ? 'error' : 'vault-access-error'),
          error: true,
          actions: [
            if (canReselect)
              (label: '重新选择密码库', run: commands.callback(AppCommand.open)),
          ],
        ),
      if (error != null && !showPasswordError)
        VaultWorkspaceNotice(
          error!,
          key: const Key('error'),
          error: true,
          actions: [
            if (vaultReselectionAvailable)
              (label: '重新选择密码库', run: commandHandler(AppCommand.open)),
            if (groupReadFailed)
              (label: '重试', run: busy || editing || leaving ? null : retryGroups),
            if (savedContentReloadAvailable)
              (
                label: '重新加载',
                run: busy || editing ? null : () => unawaited(reloadSavedContent()),
              ),
            (
              label: '关闭',
              run: () => setState(() {
                error = null;
                groupReadFailed = false;
                vaultReselectionAvailable = false;
                savedContentReloadAvailable = false;
              }),
            ),
          ],
        ),
    ],
    useMetaForShortcuts: services.useMetaForShortcuts,
    moveEntries: (
      enabled: () => canMoveEntrySelection,
      move: moveSelectionBy,
    ),
    dismiss: (
      enabled: () => workspaceOpen || editing,
      run: () {
        if (workspaceOpen) {
          unawaited(closeEntryWorkspace());
        } else if (editing) {
          dismissEditor();
        }
      },
    ),
    showAppActions: !services.hasSystemAppMenu,
    toolbarVaultInfo: VaultInfoButton(
      name: title,
      filename: name,
      location: openingFlow.recentVaults.where((item) => item.current).firstOrNull,
    ),
    paneWidthStorage: services.paneWidthStorage,
    onEditorBack: () => unawaited(closeEntryWorkspace()),
    sidebar: (_, layout, onEntries) => sidebarPane(
      layout, navigation.collapsedGroups, onEntries, title, !services.hasSystemAppMenu,
    ),
    entries: (_, layout, onGroups) => entryListPane(layout, onGroups),
    inspectorFocus: inspectorActionFocus,
    inspector: (_) => workspaceOpen ? entryEditor() : selectedReadingPane(),
  );

  @override
  Widget build(BuildContext context) {
    final navigation = ref.watch(windowNavigationProvider);
    final services = ref.watch(platformServicesProvider);
    ref.watch(windowSessionProvider);
    ref.watch(draftFormProvider);
    ref.watch(draftHistoryProvider);
    ref.watch(draftLifecycleProvider);
    ref.watch(draftAttachmentsProvider);
    if (quickUnlockContext != null) {
      final quickStamp =
          '$operation/$sourceSelection/${token?.handle}/${token?.epoch}/$dirty/$mutationBlocked/$windowEntryBusy/$editing/$leaving';
      if (quickQueryStamp != quickStamp) {
        quickQueryStamp = quickStamp;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && quickQueryStamp == quickStamp)
            unawaited(refreshQuickUnlock());
        });
      }
    }
    final window = workspaceWindow;
    if (window != null) {
      final presentationToken = token;
      final presentationOperation = operation;
      final session = sessionController.value.session;
      final WorkspaceWindowPresentation presentation = (
        selection: sourceSelection,
        session: session == null ? null : (handle: session.handle, epoch: session.epoch),
        blocked: windowEntryBusy || editing || leaving,
        documentEdited: session != null && (dirty || hasWorkspaceEdits),
        vaultName: session == null ? null : (vaultTitle ?? vaultFileLabel(name ?? '密码库')),
        commandAvailability: nativeCommands.availability(),
        quickUnlock: quickPresentation.toMap(),
        entryActionStamp: selectionRequest,
        undoTitle: undoTitle(false),
        redoTitle: undoTitle(true),
      );
      final interfaceState = '$presentationOperation/$presentation';
      if (interfaceState != reportedInterfaceState) {
        reportedInterfaceState = interfaceState;
        bool current() =>
            mounted &&
            reportedInterfaceState == interfaceState &&
            identical(presentationToken, token) &&
            presentation.selection == sourceSelection &&
            presentationOperation == operation;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!current()) return;
          unawaited(window.present(presentation).onError<PlatformException>((_, _) {
            if (!current()) return;
            ScaffoldMessenger.of(context).showSnackBar(
              const KToast(content: Text('暂时无法更新窗口菜单，请切回应用后重试。')),
            );
          }));
        });
      }
    }
    final unlocked = workspaceAccess != null;
    final feedback = vaultAccessFeedback;
    final selection = sourceSelection;
    if (_blockedAccessSelection != selection) _blockedAccessSelection = null;
    if (!unlocked && feedback.canReselect) _blockedAccessSelection = selection;
    final notice = !unlocked && !creatingVault && !entryRestoring && feedback.canReselect
        ? (selection: selection, message: feedback.message!)
        : null;
    if (notice != _lastAccessToast) {
      _lastAccessToast = notice;
      if (notice != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && _lastAccessToast == notice) showFileAccessToast(notice.message);
        });
      }
    }
    final access = VaultAccessPresentation(
      selection: sourceSelection,
      name: name,
      vaultTitle: vaultTitle,
      restoring: entryRestoring,
      busy: windowEntryBusy,
      error: creatingVault ? null : feedback.message,
      canReselect: !creatingVault && (feedback.canReselect ||
          (selection != null && _blockedAccessSelection == selection)),
      password: password,
      unlock: editing ? null : unlock,
      canSwitchSelection: !leaving,
      recent: openingFlow.recentVaults,
      onRemoveRecent: openingFlow.removeRecent,
      unavailableRecent: openingFlow.unavailableRecentVaults,
      onRecent: (id) => unawaited(
        openSelection(() => openingFlow.requestRecent(id)),
      ),
      quickUnlock: quickUnlockContext != null &&
              services.vaultUnlockAccess != null
          ? unlockWithBiometrics
          : null,
      showQuickUnlock: quickAuthenticationAvailable,
    );
    final activitySession = sessionController.value.session;
    final clipboard = services.clipboard;
    final surface = VaultSessionSurface(
      clipboardNotice: clipboard is ClipboardRelay ? clipboard.notice : null,
      appBar: unlocked || services.hasSystemAppMenu
          ? null
          : PreferredSize(
              preferredSize: const Size.fromHeight(48),
              child: SafeArea(
                bottom: false,
                child: SizedBox(
                  height: 48,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: KSpace.sm),
                    child: Align(
                      alignment: AlignmentDirectional.centerEnd,
                      child: VaultAppActions(commands: commands),
                    ),
                  ),
                ),
              ),
            ),
      commands: commands,
      workspaceBusy: unlocked && (windowEntryBusy || leaving),
      systemLockEvents: services.systemLockEvents,
      inputActivity: workspaceWindow?.inputActivity,
      activitySession: activitySession == null
          ? null
          : (
              selection: activitySession.selection,
              handle: activitySession.handle,
              epoch: activitySession.epoch,
            ),
      idleLockAfter: Duration(minutes: ref.watch(appPreferencesProvider).idleMinutes),
      onWindowEvent: dispatchWindowEvent,
      onResume: () {
        unawaited(synchronize());
        if (workspaceWindow != null) setState(() => reportedInterfaceState = null);
        unawaited(refreshQuickUnlock());
      },
      useMetaForShortcuts: services.useMetaForShortcuts,
      workspaceSessionKey: unlocked ? ObjectKey(activitySession) : null,
      workspace: unlocked
          ? unlockedWorkspace(
              navigation,
              services,
              access.vaultTitle ?? vaultFileLabel(access.name ?? '密码库'),
            )
          : null,
      accessPage: (_) => access.buildPage(
        commands,
        requireReopen: sessionController.connectionInterrupted,
      ),
    );
    return PopScope(
      canPop: !creatingVault && !windowEntryBusy,
      child: surface,
    );
  }
}
