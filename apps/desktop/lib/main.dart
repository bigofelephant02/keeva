import 'workspace_group_picker.dart';
import 'vault_sidebar.dart';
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

import 'package:keeplune_ui/keeplune_ui.dart';


import 'package:flutter/foundation.dart'
    show defaultTargetPlatform, listEquals, kDebugMode, debugPrint;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'bridge/editing_authorization.dart' as editing_authorization;
import 'bridge/vault_creation.dart' as vault_creation;
import 'bridge/recovery_state.dart';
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
import 'history_dialog.dart';
import 'application/entry_supplemental_flow.dart';
import 'application/history_mutation.dart';
import 'credentials_dialog.dart';
import 'preferences_dialog.dart';
import 'platform/settings_window_access.dart';
import 'settings_window.dart';
import 'vault_settings_dialog.dart';
import 'bridge/vault_settings.dart';
import 'bridge/vault_unlock.dart';
import 'platform/protected_clipboard.dart';
import 'secure_input.dart';
import 'entry_workspace.dart';
import 'group_editor_dialog.dart';
import 'group_labels.dart';
import 'entry_templates.dart';
import 'bridge/editing_state.dart';
import 'bridge/structural_undo.dart';
import 'application/structural_undo_save.dart';
import 'application/accepted_mutation_save.dart';
import 'bridge/entry_workspace.dart' as workspace_bridge;
import 'bridge/password_generation.dart' as generator_bridge;
import 'bridge/session_write_state.dart' as state_bridge;
import 'bridge/local_entry_metadata.dart';
import 'src/rust/api.dart'
    hide
        executeStructuralHistory,
        BridgeHostState,
        BridgeHostSession,
        BridgeEntryPage,
        BridgeEntrySummary;

import 'application/app_entry.dart';
import 'application/document_vaults.dart' show VaultEntryUseCase, documentVaultFactoryProvider;
import 'application/vault_access_page.dart';
import 'application/vault_entry_interaction.dart';
import 'application/vault_window_scope.dart';
import 'keelune_theme.dart';

void main() {
  late final PlatformServices services;
  ProtectedClipboardBinding(
    () => services.clipboard,
    readLifetime: () async {
      final storage = services.requirePreferenceStorage();
      return AppPreferences.decodeStored(await storage.read()).clipboardSeconds;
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
  runApp(const SettingsWindowApp(access: ChannelSettingsWindowAccess()));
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
      inheritSession: true,
    );
  }
}

Widget buildVaultWindow() => const _PreferenceVaultWindow();

class VaultWindow extends StatelessWidget {
  final String listDensity;
  final bool inheritSession;
  final VaultEntryPresentation? entryPresentation;
  final VaultEntryUseCase Function()? createEntry;
  const VaultWindow({
    super.key,
    this.listDensity = 'standard',
    this.inheritSession = false,
    this.entryPresentation,
    this.createEntry,
  });
  @override
  Widget build(BuildContext context) {
    final content = ProviderScope(
      overrides: [
        draftHistoryProvider.overrideWith(DraftHistoryController.new),
        draftFormProvider.overrideWith(DraftFormController.new),
        draftLifecycleProvider.overrideWith(DraftLifecycleController.new),
        draftAttachmentsProvider.overrideWith(DraftAttachmentsController.new),
      ],
      child: _VaultWindowBody(
        listDensity: listDensity,
        entryPresentation: entryPresentation,
        createEntry: createEntry,
      ),
    );
    return inheritSession ? content : VaultWindowScope(child: content);
  }
}

class _VaultWindowBody extends ConsumerStatefulWidget {
  const _VaultWindowBody({
    required this.listDensity,
    this.entryPresentation,
    this.createEntry,
  });
  final String listDensity;
  final VaultEntryPresentation? entryPresentation;
  final VaultEntryUseCase Function()? createEntry;
  @override
  ConsumerState<_VaultWindowBody> createState() => _VaultWindowState();
}

class _VaultWindowState extends ConsumerState<_VaultWindowBody> {
  final password = TextEditingController(), filter = TextEditingController();
  final searchFocus = FocusNode();
  final entryListFocus = FocusNode();
  final inspectorActionFocus = FocusNode();
  Timer? timer;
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
  late final vaultOpenFlow = VaultOpenFlow<VaultLocation>(
    files: vaultLocations,
    prepareReplacement: (current) => mayLeave(selectionIsCurrent: current),
    adopt: adoptLocation,
    windowOperation: () => operation,
    canOpen: canChangeLocalVault,
    advanceSelection: advanceKeepingWorkspace,
    onSelectingChanged: (selecting) => setState(() {
      busy = selecting;
      if (selecting) {
        error = null;
        vaultReselectionAvailable = false;
      }
    }),
    onOpenFailure: (issue) {
      final failure = switch (issue) {
        PlatformFailure() => PlatformException(
          code: issue.code, message: issue.message, details: issue.details,
        ),
        PlatformException() => issue,
        _ => throw issue,
      };
      setState(() => this.failure(failure));
    },
    currentSelection: () => sourceSelection,
    retainedSelection: () => mounted && name != null ? sourceSelection : null,
    onReleased: clearReleasedLocation,
    onReleaseFailure: (message) {
      if (mounted) setState(() => error = message);
    },
    onRememberFailure: (message) => setState(() => error = message),
  );

  List<TextEditingController> structureControllers = [];
  List<TextEditingController> historyControllers = [];
  bool dirty = false, authorized = false, editing = false, leaving = false;
  WindowNavigation get navigation => ref.read(windowNavigationProvider);
  WindowNavigationController get navigationController =>
      ref.read(windowNavigationProvider.notifier);
  bool creatingVault = false;
  String? reportedInterfaceState;
  quick_bridge.QuickVaultStatus? quickStatus, quickActionStatus;
  Map<String, dynamic>? quickStatusSession;
  String? quickStatusSelection,
      quickQueryStamp,
      quickError,
      quickStatusError,
      quickActionPresentation;
  bool quickWorking = false;
  bool? quickDesiredState;
  int quickIntent = 0, quickQuery = 0;

  bool get quickStatusCurrent =>
      quickStatusSelection == sourceSelection &&
      identical(quickStatusSession, token);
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

  Future<void> refreshQuickUnlock() async {
    if (!mounted || busy || editing || leaving || quickWorking ||
        sessionController.connectionInterrupted) return;
    final readContext = ref.read(platformServicesProvider).readQuickUnlockContext;
    if (readContext == null) return;
    final selection = sourceSelection,
        current = token,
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
        session: current,
        isCurrent: valid,
      );
      if (!valid()) return;
      setState(() {
        quickStatus = status;
        quickStatusSelection = selection;
        quickStatusSession = current;
        quickStatusError = null;
        if (quickDesiredState != null) {
          if (status.state.enabled == quickDesiredState) {
            quickError = null;
          } else {
            quickError ??= '暂时无法更改快速解锁，请稍后重试。';
          }
          quickDesiredState = null;
        }
      });
    } on UnimplementedError {
      if (valid()) rethrow;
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
    final readContext = ref.read(platformServicesProvider).readQuickUnlockContext;
    if (readContext == null) {
      // TODO: Supply biometric context before enabling quick unlock on a host.
      throw UnimplementedError('Quick unlock context is not configured for this host');
    }
    final selection = sourceSelection,
        current = token,
        session = BridgeUnlockState.parse(token),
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
      quickDesiredState = enabled;
      quickActionPresentation = presentation;
    });
    try {
      final status = await quick_bridge.queryQuickUnlock(
        readContext: readContext,
        selection: selection,
        session: current,
        isCurrent: valid,
      );
      if (!valid()) return;
      quickActionStatus = status;
      if (enabled
          ? !status.available || !status.state.canEnable
          : !status.state.canDisable)
        throw PlatformException(
          code: 'quick_unlock',
          message: '请先用主密码解锁当前密码库，再更改快速解锁。',
        );
      await quick_bridge.configureQuickUnlock(
        status: status,
        session: session,
        enabled: enabled,
        operation: intent,
        isCurrent: valid,
      );
      if (!valid()) return;
    } on UnimplementedError {
      if (valid()) rethrow;
    } catch (issue) {
      final failure = quick_bridge.quickUnlockError(issue);
      if (valid() && (failure.code == 'cancelled' || failure.code == 'core_4'))
        quickDesiredState = null;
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
          quickActionStatus = null;
          quickActionPresentation = null;
          quickQueryStamp = null;
        });
        await refreshQuickUnlock();
        if (valid() &&
            quickStatusCurrent &&
            quickStatus?.state.enabled == enabled)
          setState(() => quickError = null);
      }
    }
  }

  Future<void> cancelQuickUnlockSetting(String presentation) async {
    if (!quickWorking ||
        quickActionPresentation == null ||
        quickActionPresentation != presentation)
      return;
    final status = quickActionStatus,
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
      quickDesiredState = null;
      quickWorking = false;
      busy = false;
      quickActionStatus = null;
      quickActionPresentation = null;
      quickQueryStamp = null;
    });
    await refreshQuickUnlock();
  }

  Future<void> unlockWithTouchId() async {
    if (!quickStatusCurrent ||
        quickStatus?.available != true ||
        quickStatus?.state.canAuthenticate != true ||
        token != null ||
        (recovery != VaultRecoveryStatus.none && recovery != VaultRecoveryStatus.alreadySaved) ||
        busy ||
        editing)
      return;
    try {
      await unlockWithRecovery(quick: true);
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
  Map<String, dynamic>? mutationBlockedSession;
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
    Map<String, dynamic>? current,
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
    Map<String, dynamic>? current,
  ) {
    final revision = receipt.pendingRevision;
    if (!mounted || current == null || !identical(current, token) || revision == null) {
      return false;
    }
    // Keep the version even after clearing a saved receipt. A late response
    // from the same session cannot make an older mutation pending again.
    final latest = latestKnownMutationRevision;
    if (latest != null && revision <= latest) return false;
    latestKnownMutationRevision = revision;
    pendingWorkspaceSave = receipt;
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
  bool busy = false;
  bool get loadingDetail => inspector.loading;
  int selectionRequest = 0;
  final entryList = WorkspaceEntryListState();
  int get offset => entryList.offset;
  int get total => entryList.total;
  int get searchRequest => entryList.request;
  WindowSessionController get sessionController =>
      ref.read(windowSessionProvider);
  // Late callbacks may inspect these after unmount; never read a disposed ref.
  int get operation => mounted ? sessionController.value.operation : -1;
  Map<String, dynamic>? get token =>
      mounted ? sessionController.value.arguments : null;
  RustVaultWorkspaceAccess createWorkspaceAccess(
    BridgeUnlockState session,
    bool Function() current,
  ) {
    final services = ref.read(platformServicesProvider);
    final preferences = ref.read(appPreferencesProvider.notifier);
    final makeWriteAccess = services.safeWriteAccess;
    return RustVaultWorkspaceAccess(
      session,
      current,
      clipboard: services.clipboard,
      clipboardSeconds: () => ref.read(appPreferencesProvider).clipboardSeconds,
      platformEntryMetadata: entryMetadataRepository,
      vaultNavigationStore: services.vaultNavigationStore,
      websiteLauncher: services.websiteLauncher,
      attachmentExportAccess: services.attachmentExportAccess,
      writeAccess: session.editable && makeWriteAccess != null
          ? () => makeWriteAccess(preferences.readSavePolicy)
          : null,
      authorizeWrite: () => authorizeSelectedEditing(
        selection: session.selection,
        session: session,
        isCommandCurrent: current,
      ),
      onWriteAuthorizationChanged: (canSave) {
        if (mounted) setState(() => authorized = canSave);
      },
    );
  }

  VaultEntryInteraction? documentEntry;
  bool get ownsSession => documentEntry == null && widget.entryPresentation == null;
  bool get entryBusy => documentEntry?.model.busy ?? (widget.entryPresentation?.busy == true);
  bool navigationChosen = false;
  bool groupReadFailed = false;

  RustVaultWorkspaceAccess? get workspaceAccess {
    if (!mounted) return null;
    final published = sessionController.workspace;
    return published?.active == true ? published : null;
  }

  int advanceKeepingWorkspace() => sessionController.advance(
    createWorkspace: (session, current) =>
        createWorkspaceAccess(session, () => mounted && current()),
  );

  bool get canWriteVault => workspaceAccess?.writeAccess != null;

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
  Map<String, dynamic>? structuralHistorySession;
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
    } catch (_) {
      if (valid()) setState(() => structuralHistory = null);
    }
  }

  Future<void> dispatchUndoRedo(bool redo) async {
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
    var committed = false;
    try {
      while (valid()) {
        try {
          final saved = await workspace.applyStructuralHistory(
            expected: state,
            redo: redo,
            coordinator: coordinator,
            isCommandCurrent: valid,
            beforeExecute: () async {
              if (!authorized) {
                final granted = await authorizeWorkspaceEditing(current);
                if (!valid() || granted != true)
                  throw PlatformException(code: 'undo_cancelled');
                await refreshEditingState();
                if (!valid() || !authorized)
                  throw PlatformException(code: 'undo_cancelled');
              }
            },
            onAccepted: (_) => setState(() {
              if (publishMutationReceipt(coordinator, current)) dirty = true;
            }),
          );
          if (!valid() || !saved) return;
          committed = true;
          clearSavedMutation(coordinator);
          setState(() => dirty = pendingWorkspaceSave != null);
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
          return;
        } on PlatformException catch (failure) {
          if (!valid()) return;
          if (committed) {
            await reloadSavedContent(allowBusy: true);
            return;
          }
          if (coordinator.pendingRevision == null) {
            if (failure.code != 'undo_cancelled')
              setState(() => this.failure(failure));
            await refreshStructuralHistory();
            return;
          }
          if (failure.code == 'core_10') {
            await resolveSaveConflict(started);
            return;
          }
          if ([
            'core_2',
            'core_3',
            'core_4',
            'core_14',
            'core_15',
            'save_unconfirmed',
          ].contains(failure.code)) {
            setState(() => this.failure(failure));
            return;
          }
          final previous = editorContext;
          final retry = await showDialog<bool>(
            context: context,
            barrierDismissible: false,
            builder: (dialog) {
              editorContext = dialog;
              return structuralHistoryRetryDialog(
                dialog,
                redo: redo,
                backupFailed: ['backup', 'core_16'].contains(failure.code),
              );
            },
          );
          if (valid()) editorContext = previous;
          if (!valid() || retry != true) return;
        }
      }
    } finally {
      if (valid()) {
        setState(() => busy = false);
      }
    }
  }

  bool canChangeLocalVault() => mounted && !busy && !editing && !leaving;

  bool canChangeVaultFromWindow() =>
      canChangeLocalVault() && !creatingVault && (ownsSession || !workspaceOpen);

  Map<AppCommand, CommandBinding> windowEntryBindings() {
    final supplied = widget.entryPresentation?.commands;
    if (supplied != null) {
      return vaultSelectionBindings(
        supplied,
        canChangeSelection: canChangeVaultFromWindow,
        canLock: () => mounted,
      );
    }
    final entry = documentEntry;
    return vaultEntryCommands(
      canChangeSelection: () => canChangeVaultFromWindow() &&
          (entry?.canChangeVault ?? true),
      open: entry?.open ?? open,
      hasOpenFeedback: () => (entry == null ? error : entry.model.error) != null,
      canCreate: () => entry?.canCreate ?? true,
      create: entry?.createVault ?? newVault,
      canLock: () => mounted && (entry?.canLock ?? (token != null || busy)),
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
                return switch (appPreferencesPlacement(ref.read(platformServicesProvider))) {
                  AppPreferencesPlacement.window => true,
                  AppPreferencesPlacement.inline => canOpenInlinePreferences(),
                  AppPreferencesPlacement.unavailable => false,
                };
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
                  !workspaceSubmissionBlocked,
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
      ref.read(platformServicesProvider).workspaceWindow;
  void Function()? _detachWindowEvents;

  Future<void> initializePublishedWorkspace(
    RustVaultWorkspaceAccess access, {
    void Function(PlatformException)? onEditingReadFailure,
  }) async {
    final sessionIsCurrent = sessionController.beginWorkspaceInitialization(access);
    if (sessionIsCurrent == null) return;
    final started = operation;
    bool current() => mounted && sessionIsCurrent();
    await navigationController.initializeWorkspace(
      access: access,
      groups: groupList,
      isCurrent: current,
      prepare: () async {
        await loadEntryMetadata();
        if (!current() || (access.writeAccess == null && access.authorizeWrite == null)) return;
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
  }

  ProviderSubscription<BridgeUnlockState?>? _inheritedSessionSubscription;
  bool _entryInitializationScheduled = false;

  void scheduleEntryWorkspaceInitialization() {
    if (ownsSession || _entryInitializationScheduled) return;
    _entryInitializationScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _entryInitializationScheduled = false;
      if (mounted) initializeEntryWorkspace();
    });
  }

  void initializeEntryWorkspace() {
    if (entryBusy) return;
    final access = workspaceAccess;
    if (access == null) return;
    unawaited(initializePublishedWorkspace(
      access,
      onEditingReadFailure: (issue) => setState(() => failure(issue)),
    ));
  }

  @override
  void didUpdateWidget(_VaultWindowBody oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.entryPresentation?.busy == true) scheduleEntryWorkspaceInitialization();
  }

  VaultEntryInteraction? _createDocumentEntry() {
    final services = ref.read(platformServicesProvider);
    final createEntry = widget.createEntry;
    final model = createEntry?.call() ??
        (widget.entryPresentation == null
            ? ref.read(documentVaultFactoryProvider)?.call(
                sessionController,
                confirmConflictExitForWindow,
              )
            : null);
    if (model == null) return null;
    return VaultEntryInteraction(
      model: model,
      context: context,
      password: password,
      creationDialog: creationDialog,
      isCreating: () => creatingVault,
      setCreating: (creating) => creatingVault = creating,
      canCreate: createEntry != null || services.vaultCreationAccess != null,
      changed: () {
        if (!mounted) return;
        setState(() {});
        if (!entryBusy) scheduleEntryWorkspaceInitialization();
      },
    );
  }

  @override
  void initState() {
    super.initState();
    documentEntry = _createDocumentEntry();
    FocusManager.instance.addListener(undoFocusChanged);
    scheduleEntryWorkspaceInitialization();
    timer = Timer.periodic(const Duration(seconds: 1), (_) {
      unawaited(synchronize());
    });
    if (!ownsSession) {
      _inheritedSessionSubscription = ref.listenManual(
        windowSessionProvider.select((controller) => controller.value.session),
        (previous, current) {
          if (identical(previous, current)) return;
          dismissEditor(closeCreation: false);
          setState(() {
            resetSessionView(() {}, clearCreation: false);
            busy = false;
            leaving = false;
            error = null;
          });
          if (current != null) scheduleEntryWorkspaceInitialization();
        },
      );
      documentEntry?.start();
      return;
    }
    clipboardContext?.invalidate();
    unawaited(clipboardContext?.refresh());
    clipboardContext?.onFailure = () {
      if (mounted)
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const KToast(content: Text('未能复制内容。若使用了剪切，可撤销后重试。')));
    };
    _detachWindowEvents = workspaceWindow?.handleEvents((method, arguments) async {
      if (method == 'quickUnlockRequested' && mounted) {
        if (quickWorking) return false;
        final args = arguments;
        if (args is Map &&
            args.length == 2 &&
            (args['action'] == 'enable' || args['action'] == 'disable') &&
            args['presentation'] is String &&
            (args['presentation'] as String).isNotEmpty &&
            (args['presentation'] as String).length <= 128) {
          unawaited(
            changeQuickUnlock(
              args['action'] == 'enable',
              presentation: args['presentation'] as String,
            ),
          );
          return quickWorking;
        }
        return false;
      }
      if (method == 'quickUnlockRefreshRequested' && mounted) {
        unawaited(refreshQuickUnlock());
        return null;
      }
      if (method == 'quickUnlockCancelRequested' && mounted) {
        final args = arguments;
        if (args is Map &&
            args.length == 1 &&
            args['presentation'] is String &&
            (args['presentation'] as String).isNotEmpty &&
            (args['presentation'] as String).length <= 128)
          await cancelQuickUnlockSetting(args['presentation'] as String);
        return null;
      }
      if (method == 'editingCommand') {
        final args = arguments;
        if (args is Map && clipboardContext?.accepts(args['context']) == true) {
          if (args['action'] == 'selectAll' && entryListFocus.hasFocus) return null;
          final focus = FocusManager.instance.primaryFocus?.context;
          if (focus != null) {
            final Intent? intent = switch (args['action']) {
              'copy' => CopySelectionTextIntent.copy,
              'cut' => const CopySelectionTextIntent.cut(
                SelectionChangedCause.keyboard,
              ),
              'selectAll' => const SelectAllTextIntent(
                SelectionChangedCause.keyboard,
              ),
              _ => null,
            };
            if (intent != null) Actions.maybeInvoke(focus, intent);
          }
        }
        return null;
      }
      if (method == 'clipboardContextChanged') {
        clipboardContext?.invalidate();
        if (mounted) setState(() => reportedInterfaceState = null);
        unawaited(clipboardContext?.refresh());
        return null;
      }
      if (!mounted) return null;
      final command = nativeCommands.resolve(
        method,
        arguments,
        selection: sourceSelection,
        session: sessionController.value.session,
        entryStamp: selectionRequest,
        textUndoFocused: textUndoFocus || secureUndoFocus,
      );
      if (command != null) {
        await commands.invoke(command);
        return null;
      }
      return null;
    }, onSourceChanging: (selection) {
      if (!mounted) return;
      if (!creatingVault) dismissEditor();
      setState(() => resetSessionView(() => sessionController.beginSelectionTransfer(
        selection,
        revokeCapabilities: invalidateClipboardPresentation,
      )));
    }, onSelectionReleased: (selection) {
      if (!mounted || token == null || selection != sourceSelection) return;
      dispatchWindowEvent(VaultWindowEvent.selectionReleased);
    }, onCloseRequested: requestWindowClose, onPreferencesChanged: (snapshot) {
      if (mounted) {
        ref.read(appPreferencesProvider.notifier).acceptPlatformUpdate(snapshot);
      }
    });
    unawaited(restoreStartupVault());
  }

  Future<bool> requestWindowClose(bool conflictExit) async {
    if (!mounted) return false;
    if (conflictExit) {
      return sessionController.consumeConflictExitApproval();
    }
    final started = operation;
    final presentation = quickActionPresentation;
    if (quickWorking && presentation != null) {
      await cancelQuickUnlockSetting(presentation);
      if (!mounted || started != operation) return false;
    }
    if (workspaceOpen) await closeEntryWorkspace();
    if (!mounted || started != operation || workspaceOpen) return false;
    return await mayLeave();
  }

  @override
  void dispose() {
    _inheritedSessionSubscription?.close();
    documentEntry?.dispose();
    draftDialogs.close(afterFrame: true);
    creationDialog.close(afterFrame: true);
    settingsDialogs.close(afterFrame: true);
    FocusManager.instance.removeListener(undoFocusChanged);
    focusedUndoTextController?.removeListener(undoTextChanged);
    timer?.cancel();
    entryList.reset();
    entrySelection.clear();
    inspector.reset();
    if (ownsSession) {
      _detachWindowEvents?.call();
      clipboardContext?.invalidate();
      clipboardContext?.onFailure = null;
    }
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

  void resetSessionView(VoidCallback retireSession, {bool clearCreation = true}) {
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
    quickActionStatus = null;
    quickActionPresentation = null;
    quickDesiredState = null;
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
    retireSession();
    groupList.reset();
    favoriteIDs.clear();

    dirty = false;
    authorized = false;
    recovery = VaultRecoveryStatus.none;
    entryList.reset();
    clearSelection();
    password.clear();
    navigationChosen = false;
    filter.clear();
  }

  Future<void> synchronize() => sessionController.checkConnection(
    isWindowActive: () => mounted && !busy && !entryBusy,
    onLoss: (loss) => dispatchWindowEvent(switch (loss) {
      SessionConnectionLoss.retired => VaultWindowEvent.sessionRetired,
      SessionConnectionLoss.interrupted => VaultWindowEvent.connectionInterrupted,
    }),
  );

  void dispatchWindowEvent(VaultWindowEvent event) {
    if (!mounted) return;
    if (event == VaultWindowEvent.connectionInterrupted) {
      sessionController.requireReopeningAfterConnectionLoss();
    }
    final supplied = widget.entryPresentation?.onWindowEvent;
    if (supplied != null) {
      supplied(event);
      return;
    }
    switch (event) {
      case VaultWindowEvent.systemLock:
        retireToAuthentication();
        if (ownsSession) unawaited(refreshLockedRecovery());
      case VaultWindowEvent.sessionRetired:
      case VaultWindowEvent.connectionInterrupted:
        retireToAuthentication();
      case VaultWindowEvent.selectionReleased:
        retireToAuthentication(retainSelection: false);
      case VaultWindowEvent.detach:
        unawaited(lock(inspectRecovery: false));
      case VaultWindowEvent.background:
        // A system picker can hide the window while a file operation runs.
        retireToAuthentication(cancelFileWork: false);
    }
  }

  int presentationFailureGeneration = 0;
  bool savedContentReloadAvailable = false;
  bool vaultReselectionAvailable = false;
  bool get showPasswordError =>
      token == null && name != null &&
      error == invalidVaultPassword;

  void failure(PlatformException e) {
    vaultReselectionAvailable = vaultAccessCanReselect(e.code, e.details);
    groupReadFailed = false;
    presentationFailureGeneration++;
    savedContentReloadAvailable = false;
    error = vaultReselectionAvailable
        ? vaultReselectionMessage
        : e.message ?? '无法完成操作，请重试';
  }

  Future<void> reloadSavedContent({bool allowBusy = false}) async {
    if ((!allowBusy && busy) || editing || workspaceOpen || token == null)
      return;
    final current = token, started = operation, retained = selected;
    final previousBusy = busy;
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
      mounted &&
      (documentEntry?.canOpenSettings ?? widget.entryPresentation?.canOpenSettings ?? true) &&
      !busy && !editing && !leaving && !creatingVault;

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

  Future<void> restoreStartupVault() => vaultOpenFlow.restore(
      readPreference: ref.read(appPreferencesProvider.notifier).restoreRecentOnStartup,
      active: () => mounted,
      changed: () => setState(() {}),
      onFailure: (failure) => error = failure.message,
      canReopen: () => !busy && !editing && !leaving,
    );

  void adoptLocation(
    VaultLocation location,
    bool Function() isCurrent,
    void Function() committing,
    bool _,
  ) {
    if (!isCurrent()) return;
    setState(() {
      committing();
      resetSessionView(() => sessionController.publishSelection(
        location,
        revokeCapabilities: invalidateClipboardPresentation,
      ));
      error = null;
    });
  }

  void clearReleasedLocation(String selection) {
    if (mounted) sessionController.clearReleasedCandidate(selection);
  }

  Future<bool> open() => vaultOpenFlow.requestOpen();

  Future<void> unlock(String secret) async {
    if (busy || editing) return;
    await unlockWithRecovery(suppliedSecret: secret);
  }

  Future<void> unlockWithRecovery({
    String? suppliedSecret,
    bool quick = false,
  }) async {
    final selection = sourceSelection;
    final started = advanceKeepingWorkspace();
    final secret = quick ? '' : suppliedSecret ?? '';
    try {
      bool current() =>
          mounted && started == operation && sourceSelection == selection;
      setState(() {
        busy = true;
        error = null;
      });
      final services = ref.read(platformServicesProvider);
      late final unlockAccess = services.requireVaultUnlockAccess();
      Future<void> revokePresentation(VaultUnlockReceipt receipt) =>
          revokePlatformVaultUnlock(unlockAccess, receipt);
      VaultUnlockReceipt? acceptedUnlock;
      bool Function()? restoredSessionIsCurrent;
      var keepRestoredSession = false, resumedSaved = false;
      var resumedSaveConflict = false;
      PlatformException? resumeIssue;

      try {
        final result = await sessionController.unlockAndPublish(
          readAccess: services.recoveryReadAccess,
          cleanupAccess: services.recoveryCleanupAccess,
          isCurrent: current,
          onConflict: () => resolveSaveConflict(started),
          onRecoveryStatus: (status) => setState(() => recovery = status),
          authorizeRecovery: (selection, isCurrent) => authorizeSelectedEditing(
            selection: selection,
            session: null,
            isCommandCurrent: isCurrent,
          ),
          quick: quick,
          authenticate: (selection, restoring, isCurrent) async {
            final receipt = await unlockSelectedVault(
              access: unlockAccess,
              selection: selection,
              password: secret,
              restore: restoring,
              quick: quick,
              isCurrent: isCurrent,
            );
            if (quick && isCurrent()) password.clear();
            return receipt;
          },
          createWorkspace: (receipt, isCurrent, _) =>
              createWorkspaceAccess(receipt.session, isCurrent),
          onRejected: revokePresentation,
          onRecoverySaveStarted: (isCurrent) {
            restoredSessionIsCurrent = isCurrent;
            keepRestoredSession = true;
            setState(() {
              dirty = true;
              authorized = false;
            });
            requireConfirmedMutationState();
          },
        );
        if (result == null) return;
        final receipt = result.receipt;
        acceptedUnlock = receipt;
        if (!result.isCurrent()) {
          await sessionController.rejectUnlock(receipt, revokePresentation);
          return;
        }
        if (result.recoveredSave case final resume?) {
          resumeIssue = resume.failure;
          resumedSaveConflict = resume.conflict;
          if (resume.saved) {
            resumedSaved = true;
            unawaited(refreshStructuralHistory());
            setState(() {
              dirty = false;
              recovery = VaultRecoveryStatus.none;
            });
          }
        }
        if (!result.isCurrent()) return;
        await initializePublishedWorkspace(
          result.workspace,
          onEditingReadFailure: keepRestoredSession
              ? (issue) => resumeIssue ??= issue
              : null,
        );
        if (result.isCurrent() && resumeIssue != null) {
          setState(() => error = state_bridge.submittedSaveFailureMessage(
            resumeIssue!,
            saved: resumedSaved,
          ));
        }
      } on PlatformException catch (issue) {
        if (keepRestoredSession) {
          // A submitted save has already been recovered. Keep its sole live
          // model on IO/view failure; lock/source changes revoke it separately.
          if (restoredSessionIsCurrent?.call() == true) {
            setState(() => error = state_bridge.submittedSaveFailureMessage(
              issue,
              saved: resumedSaved,
            ));
          }
        } else {
          if (acceptedUnlock != null) {
            await sessionController.rejectUnlock(acceptedUnlock, revokePresentation);
          }
          if (current() && issue.code != 'cancelled') {
            setState(() => failure(issue));
          }
        }
      } finally {
        if (current()) setState(() => busy = false);
      }
      if (restoredSessionIsCurrent?.call() == true && resumedSaveConflict) {
        await resolveSaveConflict(started);
      }
    } finally {
      if (mounted && started == operation)
        setState(() => busy = false);
    }
  }

  void activateEntry(Map<String, dynamic> entry) {
    if (busy || editing || leaving || token == null) return;
    entryListFocus.requestFocus();
    unawaited(selectEntry(entry));
  }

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
    await commands.invoke(action);
  }

  Future<bool?> saveConfirmedMutation(
    Map<String, dynamic> current,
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
    while (isCurrent()) {
      String? problem;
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
        if (!isCurrent() || result == MutationSaveResult.revoked) return null;
        if (result == MutationSaveResult.saved) {
          setState(() => dirty = pendingWorkspaceSave != null);
          return true;
        }
        throw PlatformException(
          code: 'save_unconfirmed',
          message: '无法确认保存结果，请重新打开密码库核对',
        );
      } on PlatformException catch (error) {
        if (!isCurrent()) return null;
        if (error.code == 'core_10') {
          await resolveSaveConflict(operation);
          return null;
        }
        if ([
          'core_2',
          'core_3',
          'core_4',
          'core_14',
          'core_15',
          'save_unconfirmed',
        ].contains(error.code)) {
          rethrow;
        }
        if (!staged) rethrow;
        problem = '修改已保留，尚未写入密码库。请检查空间与权限后重试保存。';
      }
      if (!isCurrent()) return null;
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
            content: Text(problem!),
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
      if (!isCurrent() || retry != true) return null;
    }
    return null;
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
    bool ownsToken(String token) => mounted &&
        draftAttachments.added.any((item) => item.token == token);
    setState(() => selectingWorkspaceAttachment = true);
    try {
      final staging = await draftAttachmentsController.staging(
        instance, access.session, access.writeAccess,
      );
      if (!currentDraft()) return;
      if (staging == null) {
        throw PlatformException(code: 'attachment_unavailable', message: '无法添加附件');
      }
      final attachment = await stageDraftAttachment(
        access: staging,
        session: access.session,
        isCurrent: currentDraft,
        alreadyOwned: ownsToken,
      );
      if (attachment == null) return;
      if (!currentDraft() || !draftAttachmentsController.add(instance, attachment)) {
        final token = attachment.token!;
        if (!ownsToken(token)) {
          await staging.discard(token);
        }
      }
    } on PlatformException catch (e) {
      if (currentDraft()) setState(() => workspaceError = e.message ?? '无法添加附件');
    } finally {
      if (currentDraft()) setState(() => selectingWorkspaceAttachment = false);
    }
  }

  Future<void> removeWorkspaceAttachment(String attachmentToken) async {
    if (workspaceSaving || workspaceStaged || selectingWorkspaceAttachment) return;
    final started = operation, instance = workspaceInstance;
    final current = token, access = workspaceAccess;
    final writer = draftAttachmentsController.writer;
    if (access == null || writer == null) return;
    bool currentDraft() =>
        mounted &&
        started == operation &&
        identical(current, token) &&
        draftLifecycleController.accepts(instance);
    setState(() => selectingWorkspaceAttachment = true);
    try {
      await workspace_bridge.discardWorkspaceAttachmentTokens(
        access.session,
        [attachmentToken],
        access: writer,
        isCurrent: currentDraft,
      );
      if (currentDraft()) draftAttachmentsController.remove(instance, attachmentToken);
    } on PlatformException catch (e) {
      if (currentDraft()) {
        setState(() => workspaceError = e.message ?? '无法移除暂存附件，请重试');
      }
    } finally {
      if (currentDraft()) setState(() => selectingWorkspaceAttachment = false);
    }
  }

  Future<void> filterByTag() async {
    final started = operation;
    final locationRevision = navigationController.locationRevision;
    final tag = await chooseVaultTag(context, tagFilter);
    if (!mounted || started != operation || tag == null ||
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

  late final LocalEntryMetadataRepository? entryMetadataRepository =
      switch (ref.read(platformServicesProvider).entryMetadataStore) {
        final store? => LocalEntryMetadataRepository(store),
        null => null,
      };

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
    if (access == null || !access.canManageEntryMetadata || busy) return;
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

  void searchChanged(String _) => entryList.searchChanged(
    navigation: navigationController,
    update: setState,
    clearSelection: clearSelection,
    reload: () => page(0),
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

  void retireToAuthentication({
    bool retainSelection = true,
    bool cancelFileWork = true,
  }) {
    final entry = documentEntry;
    if (entry != null) {
      entry.revokeSession(cancelFileWork: cancelFileWork);
      return;
    }
    if (!cancelFileWork) return;
    dismissEditor();
    setState(() {
      resetSessionView(() => sessionController.retireSession(
        retainSelection: retainSelection,
        revokeCapabilities: invalidateClipboardPresentation,
      ));
      if (!retainSelection) navigationController.resetSession();
      busy = false;
      error = null;
    });
  }

  Future<void> lock({bool inspectRecovery = true}) async {
    retireToAuthentication();
    if (documentEntry != null) return;
    final started = operation;
    bool current() => mounted && started == operation;
    setState(() => busy = true);
    try {
      await ref.read(platformServicesProvider).revokeScopedVaultSessions();
    } on PlatformException catch (e) {
      if (current()) {
        setState(() {
          sessionController.requireReopeningAfterConnectionLoss();
          failure(PlatformException(
            code: e.code,
            message: '无法确认密码库已锁定，请重新打开密码库。',
          ));
        });
      }
      return;
    } on UnimplementedError {
      if (current()) setState(sessionController.requireReopeningAfterConnectionLoss);
      rethrow;
    } finally {
      if (current()) setState(() => busy = false);
    }
    if (inspectRecovery && current()) await refreshLockedRecovery();
  }

  Future<void> refreshLockedRecovery() => sessionController.inspectLockedRecovery(
    readAccess: ref.read(platformServicesProvider).recoveryReadAccess,
    isWindowActive: () => mounted,
    onStatus: (status) => setState(() => recovery = status),
    onFailure: (issue) => setState(() => failure(issue)),
  );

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
    Map<String, dynamic> current,
    int started, {
    int? observed,
  }) async {
    final session = BridgeUnlockState.parse(current);
    if (session == null) return false;
    bool valid() =>
        mounted && started == operation && identical(current, token);
    try {
      final access = workspaceAccess;
      if (access == null) return false;
      final state = await access.credentialState(isCommandCurrent: valid);
      if (!valid()) return false;
      if (state.phase != BridgeSavePhase.clean ||
          state.revision != state.savedRevision)
        throw PlatformException(code: 'dirty', message: '密码库状态已改变，请重试打开编辑器');
      if (observed != null && state.revision != BigInt.from(observed))
        throw PlatformException(code: 'core_10', message: '条目已改变，请重新选择条目后编辑');
      workspaceBaseRevision = state.revision.toInt();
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
        recycledGroup)
      return;
    if (!await mayLeave() ||
        !mounted ||
        started != operation ||
        !identical(current, token))
      return;
    if (!authorized) {
      await authorize();
      if (!mounted || started != operation || !authorized) return;
    }
    if (current == null || !await prepareWorkspaceRevision(current, started))
      return;
    final instance = draftLifecycleController.begin(creating: true);
    draftAttachmentsController.begin(instance);
    setState(() {
      workspaceTemplate = EntryTemplate.login;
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

  void addWorkspaceTag(String raw) {
    final tag = raw.trim();
    if (tag.isEmpty ||
        tag.length > 128 ||
        tag.contains(';') ||
        workspaceTags.contains(tag) ||
        workspaceTags.length >= 64) {
      return;
    }
    setState(() => workspaceTags = [...workspaceTags, tag]);
    recordWorkspaceChange(immediate: true);
  }

  void removeWorkspaceTag(String tag) {
    if (!workspaceTags.contains(tag)) return;
    setState(
      () => workspaceTags = workspaceTags.where((item) => item != tag).toList(),
    );
    recordWorkspaceChange(immediate: true);
  }

  Future<void> addWorkspaceTotp() {
    final started = operation, instance = workspaceInstance;
    final fields = workspaceFields;
    return configureDraftTotp(
      context: context,
      dialogs: draftDialogs,
      fields: fields,
      images: ref.read(platformServicesProvider).totpQrImages,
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

  void moveWorkspaceField(int index, int delta) {
    final next = index + delta;
    if (index < 0 ||
        index >= workspaceFields.length ||
        next < 0 ||
        next >= workspaceFields.length) {
      return;
    }
    setState(() {
      final field = workspaceFields.removeAt(index);
      workspaceFields.insert(next, field);
    });
    recordWorkspaceChange(immediate: true);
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

  void _pushWorkspaceDraft() {
    if (!workspaceOpen || workspaceReplay.active) return;
    draftHistoryController.flush(_snapshotWorkspace());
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
        attachmentAccess: draftAttachmentsController.writer,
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
        case DraftSaveResult.invalidTotp:
          setState(() {
            draftLifecycleController.saveFailed(instance);
            workspaceError = '一次性密码 URI 无效，请粘贴标准 otpauth://totp/ 地址';
          });
          return;
        case DraftSaveResult.saved:
          break;
      }
      final created = workspaceCreating, acceptedId = workspaceAcceptedEntryId;
      clearSavedMutation(workspaceReceipt);
      setState(() {
        draftAttachmentsController.saved(instance);
        retireWorkspace();
        editing = false;
        dirty = pendingWorkspaceSave != null;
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
    if (isCurrent())
      setState(() {
        dirty = state.dirty;
        authorized = state.canSave && !state.needsRecovery;
      });
  }

  Future<BridgeSaveState> submitEntryMutation(
    Map<String, dynamic> current,
    BridgeEntryMutation mutation, {
    bool Function()? isCommandCurrent,
    void Function(BridgeSaveState)? onCommitted,
  }) => submitVaultMutation(
    current,
    (workspace, isCurrent) => workspace.mutateEntry(
      mutation,
      isCurrent: isCurrent,
      isCommandCurrent: isCommandCurrent,
      onCommitted: onCommitted,
    ),
    isCommandCurrent: isCommandCurrent,
  );

  Future<BridgeSaveState> submitGroupMutation(
    Map<String, dynamic> current,
    BridgeGroupMutation mutation, {
    bool Function()? isCommandCurrent,
    void Function(BridgeSaveState)? onCommitted,
  }) => submitVaultMutation(
    current,
    (workspace, isCurrent) => workspace.mutateGroup(
      mutation,
      isCurrent: isCurrent,
      isCommandCurrent: isCommandCurrent,
      onCommitted: onCommitted,
    ),
    isCommandCurrent: isCommandCurrent,
  );

  Future<BridgeSaveState> submitVaultMutation(
    Map<String, dynamic> current,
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
    Map<String, dynamic> current, {
    int? expectedRevision,
    bool Function()? isCommandCurrent,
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
    if (expectedRevision != null &&
        ((pendingRevision != null && pendingRevision != expectedRevision) ||
            (latest != null && expectedRevision < latest))) {
      throw PlatformException(
        code: 'core_4',
        message: '修改版本已更新，请刷新后重试',
      );
    }
    final saved = await access.saveWorkspace(
      isCommandCurrent: stillCurrent,
      expectedRevision: expectedRevision ?? pendingRevision,
    );
    if (!stillCurrent()) {
      throw PlatformException(code: 'core_4', message: '保存操作已失效');
    }
    final savedRevision = saved.savedRevision.toInt();
    final latestAfterSave = latestKnownMutationRevision;
    if (latestAfterSave == null || savedRevision > latestAfterSave) {
      latestKnownMutationRevision = savedRevision;
    }
    clearSavedMutation(receipt);
    unawaited(refreshStructuralHistory());
  }

  Future<void> saveSubmittedChangesForTask(
    Map<String, dynamic> current,
    int observedRevision,
    bool Function() isCurrent,
  ) async {
    requireConfirmedMutationState();
    final access = workspaceAccess;
    bool stillCurrent() =>
        isCurrent() && identical(current, token) && identical(workspaceAccess, access);
    if (access == null || !stillCurrent())
      throw PlatformException(code: 'core_4', message: '请重新解锁密码库');
    final state = await access.writeState(isCommandCurrent: stillCurrent);
    if (!stillCurrent()) throw PlatformException(code: 'core_4', message: '操作已失效');
    setState(() {
      dirty = state.dirty;
      authorized = state.canSave && !state.needsRecovery;
    });
    if (state.revision != BigInt.from(observedRevision))
      throw PlatformException(code: 'core_10', message: '条目已改变，请刷新后重试');
    if (!state.dirty) return;
    await saveBoundSession(
      current,
      expectedRevision: observedRevision,
      isCommandCurrent: stillCurrent,
    );
    if (!stillCurrent()) throw PlatformException(code: 'core_4', message: '操作已失效');
    setState(() => dirty = pendingWorkspaceSave != null);
  }

  Future<bool> save({int? expectedRevision}) async {
    if (busy || editing || token == null) return false;
    final started = operation;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await saveBoundSession(token!, expectedRevision: expectedRevision);
      if (!mounted || started != operation) return false;
      setState(() => dirty = pendingWorkspaceSave != null);
      return true;
    } on PlatformException catch (e) {
      if (mounted && started == operation) {
        if (e.code == 'core_10') {
          await resolveSaveConflict(started);
        } else {
          setState(() => failure(e));
        }
      }
      return false;
    } finally {
      if (mounted && started == operation)
        setState(() {
          busy = false;
        });
    }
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

  Future<void> resolveSaveConflict(int started) async {
    try {
      await sessionController.resolveSaveConflict(
        isCurrent: () => mounted && started == operation,
        confirmExit: confirmConflictExitForWindow,
        exit: () => ref.read(platformServicesProvider).requestApplicationExit(),
      );
    } on PlatformException catch (error) {
      if (mounted && started == operation) setState(() => failure(error));
    }
  }

  Future<bool> mayLeave({bool Function()? selectionIsCurrent}) async {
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
        onObserved: (state) => setState(() {
          dirty = state.dirty;
          authorized = state.canSave && !state.needsRecovery;
        }),
        saveRevision: (revision) => save(expectedRevision: revision),
      );
    } on PlatformException catch (e) {
      if (isCurrent()) setState(() => failure(e));
      return false;
    } finally {
      if (mounted) setState(() => leaving = false);
    }
  }

  Future<bool> authorizeWorkspaceEditing(Map<String, dynamic>? expected) async {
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

  Future<GeneratedPassword?> generatePassword(
    Map<String, dynamic> options,
  ) async {
    final current = token,
        started = operation,
        lifecycle = draftLifecycle,
        revision = workspaceBaseRevision;
    final session = BridgeUnlockState.parse(current);
    if (session == null ||
        revision == null ||
        lifecycle.phase != DraftPhase.editing ||
        workspaceSubmissionBlocked)
      return null;
    bool valid() =>
        mounted &&
        started == operation &&
        identical(current, token) &&
        draftLifecycleController.accepts(lifecycle.instance) &&
        identical(lifecycle, draftLifecycle) &&
        workspaceBaseRevision == revision &&
        !workspaceSubmissionBlocked;
    try {
      return await generator_bridge.generateDraftPassword(
        session,
        revision,
        options,
        isCurrent: valid,
      );
    } on PlatformException {
      if (!valid()) return null;
      rethrow;
    }
  }

  Future<void> newVault() async {
    final access = ref.read(platformServicesProvider).vaultCreationAccess;
    if (access == null) {
      // TODO: Implement the create-only destination contract on remaining hosts.
      throw UnimplementedError('VaultCreationAccess is not configured for this host');
    }
    if (!canChangeLocalVault() || creatingVault) return;
    final openFlow = vaultOpenFlow;
    var started = operation;
    final currentIntent = await openFlow.prepareSelectionChange(
      isCurrent: () => mounted && started == operation,
    );
    if (currentIntent == null || !currentIntent()) return;
    started = advanceKeepingWorkspace();
    creatingVault = true;
    editing = true;
    final originalSelection = sourceSelection;
    bool valid() => currentIntent() && sourceSelection == originalSelection;
    final creation = vault_creation.VaultCreationAttempt(
      access: access,
      selection: originalSelection,
      isCurrent: valid,
    );
    VaultCreationNeedsInput<({VaultLocation location, String password})> retry([
      PlatformException? failure,
    ]) {
      final outcome = vault_creation.nextVaultCreationOutcome(creation, failure: failure);
      return VaultCreationNeedsInput(VaultCreationFormResult.fromOutcome(
        outcome,
        error: failure == null || failure.code == 'cancelled'
            ? null
            : failure.message ?? '无法创建密码库，请重试',
      ));
    }

    VaultLocation? openedCandidate;
    var transferring = false;
    try {
      final result = await creationDialog.show<({VaultLocation location, String password})>(
        context,
        (dialog, title, entered) async {
          bool formCurrent() =>
              dialog.mounted && ModalRoute.of(dialog)?.isActive == true;
          try {
            final result = await creation.run(
              title: title,
              password: entered,
              canOpen: formCurrent,
            );
            if (result == null) return valid() && formCurrent() ? retry() : null;
            if (!currentIntent() ||
                !formCurrent() ||
                (sourceSelection != originalSelection &&
                    sourceSelection != result.selection)) {
              await openFlow.releaseUnretained(result);
              return null;
            }
            openedCandidate = result;
            return VaultCreationCompleted((location: result, password: entered));
          } on PlatformException catch (e) {
            if (!currentIntent() || !formCurrent()) return null;
            return retry(e);
          }
        },
      );
      if (result == null || !currentIntent()) return;
      final selection = result.location.selection;
      transferring = true;
      openedCandidate = null; // The shared flow now owns this grant.
      setState(() => busy = true);
      try {
        await openFlow.adoptSelection(
          result.location,
          isCurrent: () => currentIntent() &&
              (sourceSelection == originalSelection || sourceSelection == selection),
          finishTransfer: creation.close,
          afterAdoption: (_) {
            setState(() => editing = false);
            return unlockWithRecovery(suppliedSecret: result.password);
          },
        );
      } on PlatformFailure {
        if (currentIntent()) setState(() => failure(vault_creation.vaultCreatedNotOpened()));
      } on PlatformException {
        if (currentIntent()) setState(() => failure(vault_creation.vaultCreatedNotOpened()));
      }
    } finally {
      try {
        await creation.close();
      } on PlatformException catch (error) {
        if (currentIntent()) setState(() => failure(error));
      } finally {
        final abandoned = openedCandidate;
        try {
          if (abandoned != null) {
            await openFlow.releaseUnretained(abandoned);
          }
        } finally {
          creatingVault = false;
          if (mounted) {
            setState(() {
              if (operation != started) return;
              editing = false;
              if (transferring) busy = false;
            });
          }
        }
      }
    }
  }

  Future<void> loadGroups({bool more = false}) async {
    if (!mounted) return;
    final access = workspaceAccess;
    final started = operation;
    if (access == null) return;
    await groupList.load(
      read: access.groups,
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
      final target = groupIndex[targetID];
      if (target == null ||
          !canMoveGroupTo(request.id, group['parent'] as String?, target,
              (id) => groupIndex[id])) return false;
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
        setState(() {
          dirty = pendingWorkspaceSave != null;
          clearSelection();
        });
        controller.clear();
      },
      onConflict: () => conflict = true,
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
          (onCommitted) => submitGroupMutation(current!, BridgeGroupMutation(
            kind: BridgeGroupMutationKind.move,
            id: id,
            parent: target['parent'] == null ? null : dropTarget,
          ), isCommandCurrent: valid, onCommitted: onCommitted),
          isCurrent: valid,
        );
        if (!valid() || result == null) return;
        setState(() {
          dirty = pendingWorkspaceSave != null;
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
    bool allowed(Map<String, dynamic> candidate) => group == null
        ? canMoveEntryTo(candidate, selectedEntryGroup)
        : canMoveGroupTo(
            id, group['parent'] as String?, candidate, (id) => groupIndex[id],
          );

    late final DialogRoute<bool> route;
    final confirmation = moveMutationDialog(
      title: group == null ? '移动条目' : '移动分组',
      groups: () => groups,
      allowed: allowed,
      hasMore: () => groupList.hasMore,
      loadMore: () => loadGroups(more: true),
      isCurrent: () => valid() && route.isActive,
      isStaged: () => staged,
      retryBlocked: () => coordinator.retryBlocked,
      onSaved: (target) {
        destination = target;
        setState(() => dirty = pendingWorkspaceSave != null);
      },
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
    final session = BridgeUnlockState.parse(current);
    if (session == null) return;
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
    if (!await mayLeave() || !valid() || !matchesSelection()) return;
    setState(() => editing = true);
    try {
      bool disabled = false;
      if (kind.startsWith('trash_')) {
        final state = await readRecycleBinDisabled(
          session: session,
          read: () => readVaultSettings(session),
          isCurrent: () => valid() && matchesSelection(),
          trashOnly: trashOnly,
        );
        if (state == null) return;
        disabled = state;
        if (disabled) kind = kind == 'trash_group' ? 'delete_group' : 'delete_entry';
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
      late final DialogRoute<bool> route;
      final confirmation = recycleMutationDialog(
        title: '$label$target？',
        label: label,
        emptyBin: kind == 'empty_recycle_bin',
        permanent: permanent,
        restoring: restoring,
        group: group != null,
        recycleDisabled: disabled,
        isCurrent: () => valid() && matchesSelection() && route.isActive,
        isStaged: () => staged,
        retryBlocked: () => coordinator.retryBlocked,
        onSaved: () => setState(() => dirty = pendingWorkspaceSave != null),
        onConflict: () => conflict = true,
        confirm: (isCurrent) async {
          if (trashOnly && !staged) {
            final state = await readRecycleBinDisabled(
              session: session,
              read: () => readVaultSettings(session),
              isCurrent: isCurrent,
              trashOnly: true,
            );
            if (state == null) return MutationSaveResult.revoked;
          }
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
                ? submitVaultMutation(current!, (workspace, sessionCurrent) =>
                    workspace.emptyRecycleBin(
                      isCurrent: sessionCurrent,
                      isCommandCurrent: isCurrent,
                      onCommitted: onCommitted,
                    ), isCommandCurrent: isCurrent)
                : group == null
                ? submitEntryMutation(current!, BridgeEntryMutation(
                    kind: switch (kind) {
                      'trash_entry' => BridgeEntryMutationKind.trash,
                      'restore_entry' => BridgeEntryMutationKind.restore,
                      'delete_entry' => BridgeEntryMutationKind.delete,
                      _ => throw StateError('Unsupported entry operation: $kind'),
                    },
                    id: id!,
                    tags: const [],
                  ), isCommandCurrent: isCurrent, onCommitted: onCommitted)
                : submitGroupMutation(current!, BridgeGroupMutation(
                    kind: switch (kind) {
                      'trash_group' => BridgeGroupMutationKind.trash,
                      'restore_group' => BridgeGroupMutationKind.restore,
                      'delete_group' => BridgeGroupMutationKind.delete,
                      _ => throw StateError('Unsupported group operation: $kind'),
                    },
                    id: id,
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
      await Navigator.of(context).push(route);
      await route.completed;
      if (valid() && staged) {
        setState(() {
          clearSelection();
          navigationController.clearGroup();
        });
        await loadGroups();
        if (valid()) await page(0);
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
    final session = BridgeUnlockState.parse(current);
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
      if (!valid() || !snapshot.matches(BridgeUnlockState.parse(token)!))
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
                      dirty = true;
                      if (mutation.name case final name?)
                        sessionController.vaultTitle = name;
                    });
                  },
                );
                if (!currentDialog())
                  return VaultSettingsSaveResult(
                    saved: false,
                    staged: staged,
                  );
                if (result == MutationSaveResult.saved) {
                  setState(() => dirty = pendingWorkspaceSave != null);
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
                    e.code == 'core_10') {
                  conflict = true;
                  Navigator.pop(dialog);
                }
                return VaultSettingsSaveResult(
                  saved: false,
                  staged: staged,
                  error: e.message ?? '无法保存设置，请重试',
                );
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
        setState(() => authorized = true);
      } on PlatformException catch (error) {
        if (valid())
          setState(() => this.error = credentialsErrorMessage(error));
        return;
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
                  save: (accepted) => access.saveDocument(
                    BigInt.from(accepted),
                    isCommandCurrent: () => valid() && dialog.mounted,
                  ),
                );
                if (!valid() || !dialog.mounted) {
                  return CredentialsSaveResult(saved: false, staged: staged);
                }
                if (saved) {
                  credentialsSaved = true;
                  clearSavedMutation(coordinator);
                  setState(() => dirty = pendingWorkspaceSave != null);
                  unawaited(refreshStructuralHistory());
                  return const CredentialsSaveResult(saved: true, staged: true);
                }
                return CredentialsSaveResult(
                  saved: false,
                  staged: staged,
                  error: staged ? '新主密码已保留，尚未写入密码库，请重试保存' : '尚未确认修改，请重试',
                );
              } on PlatformException catch (error) {
                final retryBlocked = [
                  'credential_unconfirmed',
                  'core_14',
                  'core_15',
                ].contains(error.code);
                if (retryBlocked) {
                  proposed = '';
                  secret.clear();
                  confirmation.clear();
                }

                if (valid() &&
                    dialog.mounted &&
                    staged &&
                    error.code == 'core_10') {
                  conflict = true;
                  Navigator.pop(dialog, false);
                }
                return CredentialsSaveResult(
                  saved: false,
                  staged: staged,
                  error: credentialsErrorMessage(error, staged: staged),
                  canRetry: !retryBlocked,
                );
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
    Map<String, dynamic> current,
    String id,
    int revision,
    bool Function() isCurrent,
  ) async {
    final workspace = workspaceAccess;
    if (workspace == null || !isCurrent()) return null;
    final receipt = AcceptedMutationSaveCoordinator();
    final state = await workspace.credentialState(isCommandCurrent: isCurrent);
    if (!isCurrent()) return null;
    if (state.phase != BridgeSavePhase.clean ||
        state.revision != state.savedRevision)
      throw PlatformException(code: 'dirty', message: '密码库状态已改变，请刷新附件列表后重试');
    if (state.revision != BigInt.from(revision))
      throw PlatformException(code: 'core_10', message: '条目已改变，请刷新附件列表后重试');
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
        while (isCurrent()) {
          try {
            final saved = await receipt.run(
              isCurrent: isCurrent,
              execute: accept,
              onAccepted: onAccepted,
              save: (accepted) => workspace.saveDocument(
                BigInt.from(accepted),
                isCommandCurrent: isCurrent,
              ),
            );
            if (!saved || !isCurrent()) return null;
            clearSavedMutation(receipt);
            setState(() => dirty = pendingWorkspaceSave != null);
            unawaited(refreshStructuralHistory());
            return true;
          } on PlatformException catch (error) {
            if (!isCurrent()) return null;
            if (['core_2', 'core_3', 'core_4', 'core_10'].contains(error.code) ||
                (receipt.pendingRevision == null &&
                    [
                      'workspace_unconfirmed',
                      'core_14',
                      'core_15',
                    ].contains(error.code))) {
              rethrow;
            }
            final staged = receipt.pendingRevision != null;
            final uncertain =
                staged && ['core_15', 'save_unconfirmed'].contains(error.code);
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
            if (!isCurrent() || retry != true) return null;
          }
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
          onSaved: () {
            clearSavedMutation(history.receipt);
            setState(() => dirty = pendingWorkspaceSave != null);
          },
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
    return EntryWorkspace(
          fields: workspaceFields,
          leading: workspaceCreating ? null : entryIcon(size: 40),
          onPresentationChanged: (name, value) {
            _pushWorkspaceDraft();
            setState(() {
              workspaceFields = updateEntryDraftPresentation(workspaceFields, name, value);
            });
            recordWorkspaceChange(immediate: true);
          },
          creating: workspaceCreating,
          saving: workspaceSaving,
          staged: workspaceStaged,
          submissionBlocked: workspaceSubmissionBlocked,
          error: workspaceError,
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
              ? (value) => access.copyGenerated(
                  value,
                  isCurrent: () => mounted && workspaceOpen &&
                      workspaceInstance == instance,
                )
              : null,
          onGeneratingChanged: (value) {
            if (mounted && workspaceOpen && workspaceInstance == instance) {
              setState(() => workspaceGenerating = value);
            }
          },
          groupName: workspaceGroupLabel,
          locationSegments: entryGroupLocation(workspaceGroup, groupLocationNode).segments,
          onChooseGroup: () => unawaited(chooseWorkspaceGroup()),
          canUndo: commands.isEnabled(AppCommand.undoDraft),
          canRedo: commands.isEnabled(AppCommand.redoDraft),
          onUndo: () => unawaited(commands.invoke(AppCommand.undoDraft)),
          onRedo: () => unawaited(commands.invoke(AppCommand.redoDraft)),
          onDraftChanged: recordWorkspaceChange,
          onAddTotp: addWorkspaceTotp,
          onMoveField: moveWorkspaceField,
          attachments: workspaceAttachments,
          attachmentTotal: workspaceAttachmentTotal,
          loadingMoreAttachments: loadingMoreWorkspaceAttachments,
          onLoadMoreAttachments: loadMoreWorkspaceAttachments,
          addedAttachments: workspaceAddedAttachments,
          onAddAttachment: !selectingWorkspaceAttachment &&
                  workspaceAccess?.canStageDocumentAttachment == true
              ? stageWorkspaceAttachment
              : null,
          onRemoveAddedAttachment: removeWorkspaceAttachment,
          removedAttachments: workspaceRemovedAttachments,
          onToggleAttachmentRemoval: (name) =>
              draftAttachmentsController.toggleRemoval(workspaceInstance, name),
          tags: workspaceTags,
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
          : '当前密码库为只读，无法编辑条目',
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
  ) {
    final writable = canWriteVault;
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
      onLoadMore: groupList.hasMore
          ? () => loadGroups(more: true)
          : null,
      footer: [
        if (writable)
          KTextAction.icon(
            key: const Key('new-group'),
            onPressed: commands.isArgumentEnabled(
              groupEditorCommand,
              const GroupEditorRequest(),
            )
                ? () => dispatchGroupEditor()
                : null,
            icon: const Icon(Icons.create_new_folder_outlined),
            label: const Text('新建分组'),
          ),
        if (dirty || !writable) Text(dirty ? '有未保存的修改' : '只读'),
      ],
    );
  }

  void navigateEntries({EntryOrder? order, int offset = 0}) {
    if (busy || editing || leaving || loadingFilteredEntries || token == null) return;
    unawaited(navigationController.navigateEntries(
      clearSelection: () => setState(clearSelection),
      load: page,
      order: order,
      offset: offset,
    ));
  }

  Widget entryListPane(VoidCallback? onGroups) {
    final shown = entries;
    return EntryListPane.workspace(
      onGroups: onGroups,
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
      selected: selected,
      selectedIcon: selectedIconBytes,
      compact: widget.listDensity == 'compact',
      onSelect: busy ? null : activateEntry,
      wrapRow: (entry, row) => GestureDetector(
        onSecondaryTapDown: (details) => unawaited(
          showEntryContextMenu(entry, details.globalPosition),
        ),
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
    paneWidthStorage: services.paneWidthStorage,
    onEditorBack: () => unawaited(closeEntryWorkspace()),
    sidebar: (_, layout, onEntries) => sidebarPane(
      layout, navigation.collapsedGroups, onEntries,
    ),
    entries: (_, _, onGroups) => entryListPane(onGroups),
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
    final entry = documentEntry?.presentation(commands) ?? widget.entryPresentation;
    final showQuickUnlock =
        ownsSession && quickStatusCurrent &&
        quickStatus?.available == true &&
        quickStatus?.state.canAuthenticate == true &&
        (recovery == VaultRecoveryStatus.none || recovery == VaultRecoveryStatus.alreadySaved);
    if (ownsSession) {
      final quickStamp =
          '$operation/$sourceSelection/${token?['handle']}/${token?['epoch']}/$dirty/$mutationBlocked/$busy/$editing/$leaving';
      if (quickQueryStamp != quickStamp) {
        quickQueryStamp = quickStamp;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && quickQueryStamp == quickStamp)
            unawaited(refreshQuickUnlock());
        });
      }
      final commandAvailability = nativeCommands.availability();
      final presentationToken = token, presentationSelection = sourceSelection;
      final presentationOperation = operation;
      final documentEdited = token != null && (dirty || hasWorkspaceEdits);
      final interfaceState =
          '$presentationOperation/$documentEdited/$sourceSelection/${token?['handle']}/${token?['epoch']}/${busy || editing || leaving}/${token == null}/${undoTitle(false)}/${undoTitle(true)}/$selectionRequest/$commandAvailability/${quickPresentation.toMap()}';
      final window = workspaceWindow;
      if (window != null && interfaceState != reportedInterfaceState) {
        reportedInterfaceState = interfaceState;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted ||
              reportedInterfaceState != interfaceState ||
              !identical(presentationToken, token) ||
              presentationSelection != sourceSelection ||
              presentationOperation != operation)
            return;
          unawaited(
            window
                .present({
                  'selection': presentationSelection,
                  'quickUnlock': quickPresentation.toMap(),
                  'documentEdited': documentEdited,
                  'commandAvailability': commandAvailability,
                  'blocked': busy || editing || leaving,
                  'handle': presentationToken?['handle'],
                  'epoch': presentationToken?['epoch'],
                  'entryActionStamp': selectionRequest,
                  'undoTitle': undoTitle(false),
                  'redoTitle': undoTitle(true),
                })
                .onError<PlatformException>((_, _) {
                  if (mounted &&
                      reportedInterfaceState == interfaceState &&
                      kDebugMode) {
                    debugPrint('[window] presentation rejected');
                  }
                }),
          );
        });
      }
    }
    final unlocked = workspaceAccess != null;
    final presentation = entry ?? VaultEntryPresentation(
      commands: commands,
      access: VaultAccessPresentation(
        selection: sourceSelection,
        name: name,
        vaultTitle: vaultTitle,
        restoring: vaultOpenFlow.restoring,
        busy: busy,
        error: error,
        canReselect: vaultReselectionAvailable,
        password: password,
        unlock: editing ? null : unlock,
        canSwitchSelection: !leaving,
        quickUnlock: services.readQuickUnlockContext == null ? null : unlockWithTouchId,
        showQuickUnlock: showQuickUnlock,
      ),
      busy: unlocked && (busy || leaving),
      canOpenSettings: !busy && !editing && !leaving,
      notices: const [],
    );
    final activitySession = sessionController.value.session;
    final surface = VaultSessionSurface(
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
      workspaceBusy: presentation.busy,
      workspaceNotices: presentation.notices,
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
        if (ownsSession) unawaited(refreshQuickUnlock());
      },
      useMetaForShortcuts: services.useMetaForShortcuts,
      workspaceSessionKey: unlocked ? ObjectKey(activitySession) : null,
      workspace: unlocked
          ? unlockedWorkspace(navigation, services, presentation.title)
          : null,
      accessPage: (_) => presentation.access.buildPage(
        commands,
        requireReopen: sessionController.connectionInterrupted,
      ),
    );
    final interaction = documentEntry;
    return PopScope(
      canPop: interaction?.canPop ?? !creatingVault,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) interaction?.back();
      },
      child: surface,
    );
  }
}
