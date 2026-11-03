import 'dart:async';
import 'dart:convert';

import 'welcome_page.dart';
import 'entry_theme.dart';
import 'entry_avatar.dart';
import 'entry_presentation.dart';
import 'application/entry_order.dart';
import 'workspace_header.dart';
import 'platform/composition.dart';
import 'platform/contracts.dart';

import 'package:keeplune_ui/keeplune_ui.dart';

import 'vault_switch_menu.dart';

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart'
    show defaultTargetPlatform, TargetPlatform, listEquals, kDebugMode;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'bridge/group_queries.dart';
import 'bridge/backup_browser.dart';
import 'bridge/backup_restore.dart' as backup_restore;
import 'bridge/attachment_export.dart' as attachment_export;
import 'bridge/editing_authorization.dart' as editing_authorization;
import 'bridge/recovery_cleanup.dart' as recovery_cleanup;
import 'bridge/recovery_discard.dart' as recovery_discard;
import 'bridge/vault_creation.dart' as vault_creation;
import 'bridge/recovery_copy.dart' as recovery_copy;
import 'bridge/recovery_state.dart' as recovery_state;
import 'bridge/recovery_catalog.dart' as recovery_catalog;
import 'bridge/manual_backup.dart' as manual_backup;
import 'bridge/session_copy.dart' as session_copy;
import 'bridge/quick_unlock.dart' as quick_bridge;
import 'bridge/reconcile_output.dart';
import 'backup_browser_dialog.dart';
import 'application/action_registry.dart';
import 'application/entry_shortcuts.dart';
import 'application/window_navigation.dart';
import 'application/window_session.dart';
import 'application/draft_history.dart';
import 'application/draft_form.dart';
import 'application/draft_submission.dart';
import 'application/draft_save.dart';
import 'application/mutation_save.dart';
import 'application/batch_mutation.dart';
import 'application/draft_lifecycle.dart';
import 'application/draft_attachments.dart';
import 'password_generator.dart';
import 'totp_setup_dialog.dart';
import 'history_dialog.dart';
import 'attachments_dialog.dart';
import 'credentials_dialog.dart';
import 'preferences_dialog.dart';
import 'settings_window.dart';
import 'vault_settings_dialog.dart';
import 'bridge/vault_settings.dart';
import 'bridge/vault_unlock.dart';
import 'help_dialog.dart';
import 'recovery_picker.dart';
import 'recent_vault_picker.dart';
import 'protected_clipboard.dart';
import 'secure_input.dart';
import 'entry_workspace.dart';
import 'group_editor_dialog.dart';
import 'group_labels.dart';
import 'entry_templates.dart';
import 'bridge/editing_state.dart';
import 'bridge/entry_queries.dart';
import 'bridge/entry_detail.dart';
import 'bridge/safe_save.dart';
import 'bridge/mutations.dart';
import 'bridge/structural_undo.dart';
import 'application/structural_undo_save.dart';
import 'application/accepted_mutation_save.dart';
import 'bridge/master_password.dart';
import 'bridge/entry_workspace.dart' as workspace_bridge;
import 'bridge/totp.dart' as totp_bridge;
import 'bridge/history.dart' as history_bridge;
import 'bridge/attachments.dart' as attachment_bridge;
import 'bridge/entry_field.dart' as field_bridge;
import 'bridge/password_generation.dart' as generator_bridge;
import 'bridge/website.dart' as website_bridge;
import 'bridge/session_write_state.dart' as state_bridge;
import 'bridge/local_entry_metadata.dart';
import 'src/rust/api.dart'
    hide
        executeStructuralHistory,
        BridgeHostState,
        BridgeHostSession,
        BridgeEntryPage,
        BridgeEntrySummary;

import 'bridge/host_state.dart';
import 'application/app_entry.dart';
import 'keelune_theme.dart';

typedef GroupDragData = ({String id, int operation, Object? session});

const coreChannel = MethodChannel('dev.keeplune/core');
void discardNativeAttachmentTokens(Iterable<String> tokens) {
  for (final token in tokens) {
    unawaited(
      coreChannel
          .invokeMethod<void>('discardStagedAttachment', {'token': token})
          .catchError((Object _) {}),
    );
  }
}

DraftAttachmentsController createDraftAttachmentsController() =>
    DraftAttachmentsController(discard: discardNativeAttachmentTokens);

Future<void> main() async {
  ProtectedClipboardBinding();
  registerKeepluneFontLicenses();
  final services = createPlatformServices(defaultTargetPlatform);
  runApp(
    ProviderScope(
      overrides: [platformServicesProvider.overrideWithValue(services)],
      child: const AppEntry(readyApplication: KeepluneApp()),
    ),
  );
}

@pragma('vm:entry-point')
void settingsMain() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const SettingsWindowApp());
}

class KeepluneApp extends StatefulWidget {
  const KeepluneApp({super.key});
  @override
  State<KeepluneApp> createState() => _KeepluneAppState();
}

class _KeepluneAppState extends State<KeepluneApp> with WidgetsBindingObserver {
  ThemeMode appearance = ThemeMode.system;
  String listDensity = 'standard';
  Color accent = KeepluneTheme.fallbackAccent;
  int appearanceRevision = 0;
  bool highContrast = false;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    highContrast = WidgetsBinding
        .instance
        .platformDispatcher
        .accessibilityFeatures
        .highContrast;
    refreshAccent();
    final revision = appearanceRevision;
    coreChannel
        .invokeMapMethod<String, dynamic>('preferences')
        .then((value) {
          if (mounted && revision == appearanceRevision)
            setState(() {
              final preferences = AppPreferences.fromMap(value);
              appearance = preferences.themeMode;
              listDensity = preferences.listDensity;
            });
        })
        .catchError((Object _) {});
  }

  Future<void> refreshAccent() async {
    if (defaultTargetPlatform != TargetPlatform.macOS) return;
    try {
      final value = await coreChannel.invokeMethod<int>('systemAccent');
      if (mounted && value != null) setState(() => accent = Color(value));
    } catch (_) {
      // Preview and widget tests have no macOS bridge.
    }
  }

  @override
  void didChangeAccessibilityFeatures() {
    final value = WidgetsBinding
        .instance
        .platformDispatcher
        .accessibilityFeatures
        .highContrast;
    if (mounted && value != highContrast) setState(() => highContrast = value);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) refreshAccent();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  void changePreferences(AppPreferences preferences) {
    if (!mounted) return;
    setState(() {
      appearanceRevision++;
      appearance = preferences.themeMode;
      listDensity = preferences.listDensity;
    });
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Keeplune · 月匣',
    debugShowCheckedModeBanner: false,
    scrollBehavior: const KeepluneScrollBehavior(),
    themeMode: appearance,
    locale: const Locale('zh', 'CN'),
    supportedLocales: const [Locale('zh', 'CN')],
    localizationsDelegates: GlobalMaterialLocalizations.delegates,
    theme: KeepluneTheme.create(
      Brightness.light,
      accent: accent,
      highContrast: highContrast,
    ),
    darkTheme: KeepluneTheme.create(
      Brightness.dark,
      accent: accent,
      highContrast: highContrast,
    ),
    home: VaultWindow(
      onPreferencesChanged: changePreferences,
      listDensity: listDensity,
    ),
  );
}

class VaultWindow extends StatelessWidget {
  final ValueChanged<AppPreferences>? onPreferencesChanged;
  final String listDensity;
  const VaultWindow({
    super.key,
    this.onPreferencesChanged,
    this.listDensity = 'standard',
  });
  @override
  Widget build(BuildContext context) => ProviderScope(
    overrides: [
      windowNavigationProvider.overrideWith(WindowNavigationController.new),
      windowSessionProvider.overrideWith(WindowSessionController.new),
      draftHistoryProvider.overrideWith(DraftHistoryController.new),
      draftFormProvider.overrideWith(DraftFormController.new),
      draftLifecycleProvider.overrideWith(DraftLifecycleController.new),
      draftAttachmentsProvider.overrideWith(createDraftAttachmentsController),
    ],
    child: _VaultWindowBody(
      onPreferencesChanged: onPreferencesChanged,
      listDensity: listDensity,
    ),
  );
}

class _VaultWindowBody extends ConsumerStatefulWidget {
  const _VaultWindowBody({
    this.onPreferencesChanged,
    required this.listDensity,
  });
  final ValueChanged<AppPreferences>? onPreferencesChanged;
  final String listDensity;
  @override
  ConsumerState<_VaultWindowBody> createState() => _VaultWindowState();
}

class _VaultWindowState extends ConsumerState<_VaultWindowBody>
    with WidgetsBindingObserver {
  final password = TextEditingController(), filter = TextEditingController();
  final searchFocus = FocusNode();
  final entryListFocus = FocusNode();
  final inspectorActionFocus = FocusNode();
  Timer? timer, searchTimer;
  final Map<String, Timer> revealTimers = {};
  final Map<String, int> fieldRequests = {};
  int fieldCopyRequest = 0;
  String? name,
      lockedVaultName,
      vaultName,
      error,
      selected,
      sourceSelection,
      sourceNotice;
  int recovery = 0;
  int groupTotal = 0, groupRequest = 0;
  String? selectedGroup;
  bool selectedRecycled = false;
  bool openingURL = false;
  int? detailRevision;
  String? selectedEntryGroup,
      selectedEntryGroupName,
      selectedTitle,
      selectedUsername,
      selectedURL;
  Map<String, dynamic>? selectedIcon;
  Uint8List? selectedIconBytes;

  String? get selectedEntryGroupLabel {
    final id = selectedEntryGroup;
    if (id == null && selectedEntryGroupName == null) return null;
    final group = groups.where((group) => group['id'] == id).firstOrNull;
    final path = (group?['path'] as String?)?.trim();
    if (path != null && path.isNotEmpty) return path;
    final name = ((group?['name'] as String?) ?? selectedEntryGroupName)
        ?.trim();
    if (name != null && name.isNotEmpty) return name;
    return group?['depth'] == 0 ? '密码库根目录' : '未命名分组';
  }

  bool get recycledGroup =>
      groups.any((g) => g['id'] == selectedGroup && g['recycled'] == true);

  String get workspaceGroupLabel {
    final id = workspaceGroup;
    if (id == null) return '密码库根目录';
    final group = groups.where((group) => group['id'] == id).firstOrNull;
    for (final value in [group?['path'], group?['name']]) {
      if (value is String && value.trim().isNotEmpty) return value.trim();
    }
    if (id == selectedEntryGroup && selectedEntryGroupLabel != null) {
      return selectedEntryGroupLabel!;
    }
    return group != null && (group['depth'] == 0 || group['parent'] == null)
        ? '密码库根目录'
        : '当前分组';
  }

  List<Map<String, dynamic>> groups = [];
  BigInt? groupRevision;
  List<Map<String, dynamic>>? indexedGroupSource;
  Map<String, Map<String, dynamic>> cachedGroupIndex = const {};
  Map<String, Map<String, dynamic>> get groupIndex {
    if (!identical(indexedGroupSource, groups)) {
      cachedGroupIndex = {
        for (final group in groups) group['id'] as String: group,
      };
      indexedGroupSource = groups;
    }
    return cachedGroupIndex;
  }

  final Set<String> collapsedGroups = {};
  List<Map<String, dynamic>> recentVaults = [];
  String? recentError;
  int recentRequest = 0;

  List<TextEditingController> structureControllers = [];
  List<TextEditingController> historyControllers = [];
  bool dirty = false, authorized = false, editing = false, leaving = false;
  double sidebarWidth = 236, entryListWidth = 312;
  int paneWidthRevision = 0;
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
    error: quickError,
  );

  Future<void> refreshQuickUnlock() async {
    if (!mounted || busy || editing || leaving || quickWorking) return;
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
        channel: coreChannel,
        selection: selection,
        session: current,
        isCurrent: valid,
      );
      if (!valid()) return;
      setState(() {
        quickStatus = status;
        quickStatusSelection = selection;
        quickStatusSession = current;
        if (quickDesiredState != null) {
          if (status.state.enabled == quickDesiredState) {
            quickError = null;
          } else {
            quickError ??= '暂时无法更改快速解锁，请稍后重试。';
          }
          quickDesiredState = null;
        }
      });
    } catch (_) {
      if (valid())
        setState(() {
          quickStatus = null;
          quickStatusSelection = selection;
          quickStatusSession = current;
        });
    }
  }

  Future<void> changeQuickUnlock(bool enabled, {String? presentation}) async {
    if (!mounted || busy || editing || leaving || quickWorking) return;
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
        channel: coreChannel,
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
        canceledOperation = quickIntent,
        intent = ++quickIntent;
    quickDesiredState = null;
    if (status != null)
      await quick_bridge.cancelQuickUnlock(status, canceledOperation);
    if (!mounted ||
        intent != quickIntent ||
        started != operation ||
        !identical(current, token) ||
        selection != sourceSelection)
      return;
    setState(() {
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
        (recovery != 0 && recovery != 2) ||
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
  final Set<Route<dynamic>> backupDialogs = {};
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
  void publishMutationReceipt(
    MutationSaveCoordinator coordinator,
    Map<String, dynamic>? current,
  ) {
    pendingStructuralUndo = null;
    pendingCredentialSave = null;
    pendingCredentialSession = null;
    pendingWorkspaceSave = coordinator.receipt;
    pendingWorkspaceSession = current;
  }

  bool workspaceSubmissionBlocked = false;
  AcceptedMutationSaveCoordinator workspaceReceipt =
      AcceptedMutationSaveCoordinator();
  AcceptedMutationSaveCoordinator? pendingWorkspaceSave;
  Map<String, dynamic>? pendingWorkspaceSession;

  bool get workspaceCreating => draftLifecycle.creating;
  List<String> selectedTags = [], selectedInheritedTags = [];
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
  bool busy = false, syncing = false, loadingDetail = false;
  String? detailError;
  int offset = 0, total = 0, searchRequest = 0, selectionRequest = 0;
  WindowSessionController get sessionController =>
      ref.read(windowSessionProvider.notifier);
  // Late callbacks may inspect these after unmount; never read a disposed ref.
  int get operation => mounted ? ref.read(windowSessionProvider).operation : -1;
  Map<String, dynamic>? get token =>
      mounted ? ref.read(windowSessionProvider).arguments : null;
  List<Map<String, dynamic>> entries = [], fields = [];
  final Set<String> favoriteIDs = {};
  bool favoritesOnly = false;
  String? tagFilter;
  List<String> recentEntryIDs = [];
  bool recentOnly = false;
  EntryOrder entryOrder = EntryOrder.title;
  bool orderDescending = false;
  List<String> displayedRecentOrder = [];
  bool loadingFilteredEntries = false;
  String? entryListError;
  bool batchSelecting = false;
  final Set<String> batchIDs = {};
  String? batchAnchorID;
  String? pointerEntryID;
  Future<Map<String, bool>?>? pointerModifiers;
  int entryActivationRequest = 0;
  totp_bridge.EntryTotp? totp;
  bool copyingTotp = false, totpCopyFailed = false;
  String? totpError;
  Timer? totpTimer;
  int totpRemaining = 0, totpRequest = 0;
  DraftHistoryController get draftHistoryController =>
      ref.read(draftHistoryProvider.notifier);
  bool workspaceRestoring = false;
  final Map<String, String> revealed = {};
  bool get canActOnEntry =>
      mounted &&
      token != null &&
      selected != null &&
      !batchSelecting &&
      !busy &&
      !editing &&
      !leaving;
  bool get canEditEntry =>
      !mutationBlocked && canActOnEntry && token?['editable'] == true;
  bool get canActOnBatch =>
      mounted &&
      token != null &&
      batchSelecting &&
      batchIDs.isNotEmpty &&
      !busy &&
      !editing &&
      !leaving &&
      batchIDs.every((id) => entries.any((entry) => entry['id'] == id));
  bool get canMutateBatch =>
      !mutationBlocked && canActOnBatch && token?['editable'] == true;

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
    final focused = FocusManager.instance.primaryFocus?.context;
    try {
      if (focused != null &&
          (!focused.mounted ||
              focused.widget is EditableText ||
              focused.findAncestorStateOfType<EditableTextState>() != null ||
              nativeSecureInputHasFocus(focused)))
        return false;
    } on FlutterError {
      return false;
    }
    return activation
        ? (entryListFocus.hasPrimaryFocus ||
              inspectorActionFocus.hasPrimaryFocus)
        : (entryListFocus.hasFocus || inspectorActionFocus.hasFocus);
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
      (batchSelecting
          ? canMutateBatch
          : canEditEntry &&
                !loadingDetail &&
                detailRevision != null &&
                !selectedRecycled);

  VoidCallback? commandHandler(AppCommand command) =>
      commands.isEnabled(command)
      ? () => unawaited(commands.invoke(command))
      : null;

  AppCommand? entryMenuCommand(String action) => switch (action) {
    'edit' => AppCommand.editEntry,
    'favorite' => AppCommand.favoriteEntry,
    'move' => AppCommand.moveEntry,
    'attachments' => AppCommand.attachments,
    'history' => AppCommand.history,
    'restore' => AppCommand.restoreEntry,
    'trash' => AppCommand.trashEntry,
    'delete' => AppCommand.deleteEntry,
    'recycle' =>
      selectedRecycled ? AppCommand.restoreEntry : AppCommand.trashEntry,
    'batch-move' => AppCommand.batchMove,
    'batch-copy' => AppCommand.batchCopy,
    'batch-tags' => AppCommand.batchTags,
    'batch-favorite' => AppCommand.batchFavorite,
    'batch-unfavorite' => AppCommand.batchUnfavorite,
    'batch-recycle' =>
      recycledGroup ? AppCommand.batchRestore : AppCommand.batchTrash,
    _ => null,
  };

  static const nativeCommands = <String, AppCommand>{
    'helpRequested': AppCommand.help,
    'recoveryRequested': AppCommand.recoveries,
    'undoRequested': AppCommand.undo,
    'redoRequested': AppCommand.redo,
    'findRequested': AppCommand.find,
    'newEntryRequested': AppCommand.newEntry,
    'saveRequested': AppCommand.save,
    'openRequested': AppCommand.open,
    'openRecentRequested': AppCommand.openRecent,
    'newRequested': AppCommand.newVault,
    'saveAsRequested': AppCommand.saveAs,
    'settingsRequested': AppCommand.settings,
    'vaultSettingsRequested': AppCommand.vaultSettings,
    'toggleSidebarRequested': AppCommand.toggleSidebar,
    'lockRequested': AppCommand.lock,
    'closeVaultRequested': AppCommand.closeVault,
    'manualBackupRequested': AppCommand.manualBackup,
    'backupListRequested': AppCommand.backupList,
  };

  bool entryMenuEnabled(String action) {
    final command = entryMenuCommand(action);
    return command != null && commands.isEnabled(command);
  }

  AppCommand? compactMenuCommand(String action) => switch (action) {
    'preferences' => AppCommand.settings,
    'new-vault' => AppCommand.newVault,
    'open' => AppCommand.open,
    'save' => AppCommand.save,
    'save-as' => AppCommand.saveAs,
    'vault-settings' => AppCommand.vaultSettings,
    'lock' => AppCommand.lock,
    'close-vault' => AppCommand.closeVault,
    _ => null,
  };
  bool compactMenuEnabled(String action) {
    final command = compactMenuCommand(action);
    return command != null && commands.isEnabled(command);
  }

  GroupOperation? groupOperationForAction(String action) => switch (action) {
    'move' => GroupOperation.move,
    'trash_group' => GroupOperation.trash,
    'restore_group' => GroupOperation.restore,
    'delete_group' => GroupOperation.delete,
    'empty_recycle_bin' => GroupOperation.emptyRecycleBin,
    _ => null,
  };
  bool groupMenuEnabled(String action, Map<String, dynamic> group) {
    if (action == 'new-child')
      return commands.isArgumentEnabled(
        groupEditorCommand,
        GroupEditorRequest(parent: group['id'] as String),
      );
    if (action == 'rename')
      return commands.isArgumentEnabled(
        groupEditorCommand,
        GroupEditorRequest(id: group['id'] as String),
      );
    final operation = groupOperationForAction(action);
    return operation != null &&
        commands.isArgumentEnabled(
          groupOperationCommand,
          GroupOperationRequest(group['id'] as String, operation),
        );
  }

  List<String> visibleGroupMenuActions(Map<String, dynamic> group) => [
    if (group['recycle_bin'] != true && group['recycled'] != true) 'new-child',
    'rename',
    if (group['parent'] != null && group['recycle_bin'] != true) 'move',
    if (group['recycle_bin'] == true)
      'empty_recycle_bin'
    else if (group['parent'] != null && group['recycled'] == true) ...[
      'restore_group',
      'delete_group',
    ] else if (group['parent'] != null)
      'trash_group',
  ];
  bool groupMenuAvailable(Map<String, dynamic> group) =>
      visibleGroupMenuActions(group)
          .any((action) => groupMenuEnabled(action, group));

  BridgeStructuralHistory? structuralHistory;
  Map<String, dynamic>? structuralHistorySession;
  StructuralUndoSaveCoordinator? pendingStructuralUndo;
  AcceptedMutationSaveCoordinator? pendingCredentialSave;
  Map<String, dynamic>? pendingCredentialSession;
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
    return token?['editable'] == true &&
        !busy &&
        !editing &&
        !leaving &&
        !dirty &&
        pendingStructuralUndo == null &&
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
          secureUndoFocus = nativeSecureInputHasFocus(context);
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
    final session = BridgeUnlockState.parse(current);
    if (session == null || !session.editable) {
      if (mounted) setState(() => structuralHistory = null);
      return;
    }
    bool valid() =>
        mounted &&
        started == operation &&
        identical(current, token) &&
        request == structuralQuery;
    try {
      final state = await readStructuralHistory(session, isCurrent: valid);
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
    final session = BridgeUnlockState.parse(current);
    if (current == null || session == null || state == null) return;
    bool valid() =>
        mounted && started == operation && identical(current, token);
    final coordinator = StructuralUndoSaveCoordinator();
    pendingStructuralUndo = coordinator;
    setState(() {
      busy = true;
      error = null;
    });
    var committed = false;
    try {
      while (valid()) {
        try {
          final saved = await coordinator.run(
            isCurrent: valid,
            execute: () async {
              if (!authorized) {
                final granted = await authorizeSelectedEditing(current);
                if (!valid() || granted != true)
                  throw PlatformException(code: 'undo_cancelled');
                await refreshEditingState();
                if (!valid() || !authorized)
                  throw PlatformException(code: 'undo_cancelled');
              }
              final revision = await executeStructuralHistory(
                session,
                state,
                redo
                    ? BridgeStructuralHistoryDirection.redo
                    : BridgeStructuralHistoryDirection.undo,
                isCurrent: valid,
              );
              if (valid())
                setState(() {
                  pendingWorkspaceSave = null;
                  pendingWorkspaceSession = null;
                  pendingCredentialSave = null;
                  pendingCredentialSession = null;
                  dirty = true;
                });
              return revision;
            },
            save: (revision) async {
              await saveCurrentSession(
                session,
                expectedRevision: revision,
                isCurrent: valid,
              );
            },
          );
          if (!valid() || !saved) return;
          committed = true;
          pendingStructuralUndo = null;
          setState(() => dirty = false);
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
            setState(() => selectedGroup = null);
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
            pendingStructuralUndo = null;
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
              return AlertDialog(
                title: Text(redo ? '重做尚未保存' : '撤销尚未保存'),
                content: Text(
                  ['backup', 'core_16'].contains(failure.code)
                      ? '无法创建备份，修改已保留，尚未写入密码库。请检查备份位置、磁盘连接、空间与权限后重试保存。'
                      : '修改已保留，尚未写入密码库。请检查空间与权限后重试保存。',
                ),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.pop(dialog, false),
                    child: const Text('保留并关闭'),
                  ),
                  FilledButton(
                    onPressed: () => Navigator.pop(dialog, true),
                    child: const Text('重试保存'),
                  ),
                ],
              );
            },
          );
          if (valid()) editorContext = previous;
          if (!valid() || retry != true) return;
        }
      }
    } finally {
      if (valid()) {
        if (coordinator.pendingRevision == null) pendingStructuralUndo = null;
        setState(() => busy = false);
      }
    }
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
              execute: () => batchSelecting
                  ? batchRecycle('trash_entry', trashOnly: true)
                  : changeRecycle('trash_entry', trashOnly: true),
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
            AppCommand.batchMove: CommandBinding(
              enabled: () => canMutateBatch && !recycledGroup,
              execute: batchMove,
            ),
            AppCommand.batchCopy: CommandBinding(
              enabled: () => canMutateBatch && !recycledGroup,
              execute: batchCopy,
            ),
            AppCommand.batchTags: CommandBinding(
              enabled: () => canMutateBatch,
              execute: batchAddTags,
            ),
            AppCommand.batchFavorite: CommandBinding(
              enabled: () => canActOnBatch && !recycledGroup,
              execute: () => setBatchFavorites(true),
            ),
            AppCommand.batchUnfavorite: CommandBinding(
              enabled: () => canActOnBatch && !recycledGroup,
              execute: () => setBatchFavorites(false),
            ),
            AppCommand.batchTrash: CommandBinding(
              enabled: () => canMutateBatch && !recycledGroup,
              execute: () => batchRecycle('trash_entry'),
            ),
            AppCommand.batchRestore: CommandBinding(
              enabled: () => canMutateBatch && recycledGroup,
              execute: () => batchRecycle('restore_entry'),
            ),
            AppCommand.open: CommandBinding(
              enabled: () => mounted && !busy && !leaving,
              execute: () => open(),
            ),
            AppCommand.closeVault: CommandBinding(
              enabled: () =>
                  mounted &&
                  sourceSelection != null &&
                  !busy &&
                  !leaving &&
                  !creatingVault &&
                  (!editing || workspaceOpen),
              execute: closeCurrentVault,
            ),
            AppCommand.openRecent: CommandBinding(
              enabled: () => mounted && !busy && !editing && !leaving,
              execute: chooseRecentVault,
            ),
            AppCommand.newVault: CommandBinding(
              enabled: () =>
                  mounted && !busy && !editing && !leaving && !creatingVault,
              execute: newVault,
            ),
            AppCommand.saveAs: CommandBinding(
              enabled: () =>
                  !mutationBlocked &&
                  mounted &&
                  token?['editable'] == true &&
                  !busy &&
                  !editing &&
                  !leaving,
              execute: () => saveAs(),
            ),
            AppCommand.backupList: CommandBinding(
              enabled: () => mounted && !busy && !editing && !leaving,
              execute: showBackupList,
            ),
            AppCommand.manualBackup: CommandBinding(
              enabled: () =>
                  mounted && token != null && !busy && !editing && !leaving,
              execute: manualBackup,
            ),
            AppCommand.help: CommandBinding(
              enabled: () => mounted && !busy && !editing && !leaving,
              execute: showHelp,
            ),
            AppCommand.recoveries: CommandBinding(
              enabled: () => mounted && !busy && !editing && !leaving,
              execute: showRecoveries,
            ),
            AppCommand.settings: CommandBinding(
              enabled: () =>
                  mounted &&
                  (defaultTargetPlatform == TargetPlatform.macOS ||
                      (!busy && !editing && !leaving)),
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
            AppCommand.lock: CommandBinding(
              enabled: () => mounted && (token != null || busy),
              execute: lock,
            ),
            AppCommand.toggleSidebar: CommandBinding(
              enabled: () =>
                  mounted && token != null && !busy && !editing && !leaving,
              execute: toggleSidebar,
            ),
            AppCommand.find: CommandBinding(
              enabled: () =>
                  mounted && token != null && !busy && !editing && !leaving,
              execute: focusSearch,
            ),
            AppCommand.newEntry: CommandBinding(
              enabled: () =>
                  !mutationBlocked &&
                  mounted &&
                  token?['editable'] == true &&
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
                  token?['editable'] == true &&
                  !busy &&
                  !leaving &&
                  (workspaceOpen
                      ? !workspaceSaving &&
                            !workspaceLoading &&
                            !workspaceSubmissionBlocked
                      : dirty && !editing),
              execute: () async {
                if (workspaceOpen) {
                  await saveEntryWorkspace();
                } else {
                  await save();
                }
              },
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
                token?['editable'] == true &&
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

  Future<void> restorePaneWidths() async {
    final revision = paneWidthRevision;
    try {
      final values = await coreChannel.invokeMapMethod<String, dynamic>(
        'windowPaneWidths',
      );
      if (!mounted || revision != paneWidthRevision || values == null) return;
      final sidebar = values['sidebar'], entries = values['entries'];
      if (sidebar is! num ||
          entries is! num ||
          !sidebar.isFinite ||
          !entries.isFinite)
        return;
      setState(() {
        sidebarWidth = sidebar.toDouble().clamp(180.0, 360.0).toDouble();
        entryListWidth = entries.toDouble().clamp(260.0, 480.0).toDouble();
      });
    } catch (_) {
      /* Window preferences do not block opening a vault. */
    }
  }

  Future<void> rememberPaneWidths() async {
    try {
      await coreChannel.invokeMethod<bool>('setWindowPaneWidths', {
        'sidebar': sidebarWidth,
        'entries': entryListWidth,
      });
    } catch (_) {
      /* Retain current-window geometry if preferences are unavailable. */
    }
  }

  @override
  void initState() {
    super.initState();
    unawaited(restorePaneWidths());
    FocusManager.instance.addListener(undoFocusChanged);
    WidgetsBinding.instance.addObserver(this);
    protectedClipboard.invalidate();
    unawaited(protectedClipboard.refresh());
    protectedClipboard.onFailure = () {
      if (mounted)
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('未能复制内容。若使用了剪切，可撤销后重试。')));
    };
    coreChannel.setMethodCallHandler((call) async {
      if (call.method == 'quickUnlockRequested' && mounted) {
        final args = call.arguments;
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
        }
        return null;
      }
      if (call.method == 'quickUnlockRefreshRequested' && mounted) {
        unawaited(refreshQuickUnlock());
        return null;
      }
      if (call.method == 'quickUnlockCancelRequested' && mounted) {
        final args = call.arguments;
        if (args is Map &&
            args.length == 1 &&
            args['presentation'] is String &&
            (args['presentation'] as String).isNotEmpty &&
            (args['presentation'] as String).length <= 128)
          await cancelQuickUnlockSetting(args['presentation'] as String);
        return null;
      }
      if (call.method == 'editingCommand') {
        final args = call.arguments;
        if (args is Map && protectedClipboard.accepts(args['context'])) {
          if (args['action'] == 'selectAll' && entryListFocus.hasFocus) {
            selectAllVisibleEntries();
            return null;
          }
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
      if (call.method == 'clipboardContextChanged') {
        protectedClipboard.invalidate();
        if (mounted) setState(() => reportedInterfaceState = null);
        unawaited(protectedClipboard.refresh());
        return null;
      }
      if (call.method == 'sourceChanging' && mounted) {
        if (call.arguments is String)
          sourceSelection = call.arguments as String;
        if (!creatingVault) dismissEditor();
        setState(() {
          clearView();
          name = null;
        });
        return null;
      }
      if (call.method == 'sessionRevoked' && mounted && token != null) {
        dismissEditor();
        setState(() {
          clearView();
          name = null;
        });
        return null;
      }
      if (call.method == 'preferencesChanged' &&
          mounted &&
          call.arguments is Map) {
        widget.onPreferencesChanged?.call(
          AppPreferences.fromMap(
            Map<String, dynamic>.from(call.arguments as Map),
          ),
        );
        return null;
      }
      if (call.method == 'entryEditRequested' ||
          call.method == 'recycleSelectionRequested') {
        final stamp = call.arguments;
        if (token == null ||
            stamp is! Map ||
            stamp['selection'] != sourceSelection ||
            stamp['handle'] != token?['handle'] ||
            stamp['epoch'] != token?['epoch'] ||
            stamp['entryActionStamp'] != selectionRequest)
          return null;
      }
      if (call.method == 'undoRequested' || call.method == 'redoRequested') {
        final stamp = call.arguments;
        if (stamp is! Map ||
            stamp['selection'] != sourceSelection ||
            stamp['handle'] != token?['handle'] ||
            stamp['epoch'] != token?['epoch'])
          return null;
        if (!textUndoFocus && !secureUndoFocus && token == null) return null;
      }
      final nativeCommand = switch (call.method) {
        'entryEditRequested' => AppCommand.entryEditSelection,
        'recycleSelectionRequested' => AppCommand.recycleSelection,
        _ => nativeCommands[call.method],
      };
      if (nativeCommand != null) {
        await commands.invoke(nativeCommand);
        return null;
      }
      if (call.method == 'requestClose') {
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
      if (call.method == 'locked' && mounted) {
        retireToAuthentication();
        unawaited(refreshLockedRecovery());
      }
    });
    unawaited(restoreStartupVault());
    timer = Timer.periodic(const Duration(seconds: 1), (_) {
      unawaited(synchronize());
    });
  }

  @override
  void dispose() {
    FocusManager.instance.removeListener(undoFocusChanged);
    focusedUndoTextController?.removeListener(undoTextChanged);
    timer?.cancel();
    searchTimer?.cancel();
    totpTimer?.cancel();
    for (final timer in revealTimers.values) {
      timer.cancel();
    }
    revealTimers.clear();
    coreChannel.setMethodCallHandler(null);
    WidgetsBinding.instance.removeObserver(this);
    protectedClipboard.invalidate();
    protectedClipboard.onFailure = null;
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

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(synchronize());
      unawaited(refreshQuickUnlock());
      if (totp != null) unawaited(loadTotp());
    }
    if (state == AppLifecycleState.detached)
      unawaited(coreChannel.invokeMethod<void>('lock'));
  }

  void clearSelection() {
    for (final controller in historyControllers) {
      controller.clear();
    }
    selectionRequest++;
    fieldRequests.clear();
    fieldCopyRequest++;
    totpTimer?.cancel();
    totpTimer = null;
    totp = null;
    totpError = null;
    totpCopyFailed = false;
    copyingTotp = false;
    totpRemaining = 0;
    totpRequest++;
    selected = null;
    selectedTitle = null;
    selectedUsername = null;
    selectedURL = null;
    selectedIcon = null;
    if (selectedIconBytes case final bytes?) {
      unawaited(MemoryImage(bytes).evict());
    }
    selectedIconBytes = null;
    selectedRecycled = false;
    selectedEntryGroup = null;
    selectedEntryGroupName = null;
    selectedTags = [];
    selectedInheritedTags = [];
    fields = [];
    revealed.clear();
    for (final timer in revealTimers.values) {
      timer.cancel();
    }
    revealTimers.clear();
    loadingDetail = false;
    detailError = null;
    openingURL = false;
    detailRevision = null;
  }

  ({String selection, VaultSettingsDraft draft})? pendingVaultSettingsDraft;
  final settingsDialogRoutes = <Route<dynamic>>{};

  Future<T?> showSettingsSubdialog<T>(WidgetBuilder builder) async {
    final route = DialogRoute<T>(
      context: context,
      barrierDismissible: false,
      builder: builder,
    );
    settingsDialogRoutes.add(route);
    try {
      final value = await Navigator.of(context).push(route);
      await route.completed;
      return value;
    } finally {
      settingsDialogRoutes.remove(route);
    }
  }

  void dismissSettingsDialogs() {
    final routes = settingsDialogRoutes.toList().reversed.toList();
    settingsDialogRoutes.clear();
    final editor = editorContext;
    if (editor != null &&
        editor.mounted &&
        routes.contains(ModalRoute.of(editor))) {
      editorContext = null;
    }
    for (final route in routes) {
      if (route.isActive) route.navigator?.removeRoute(route);
    }
  }

  void clearView() {
    vaultReselectionAvailable = false;
    savedContentReloadAvailable = false;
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
    pendingVaultSettingsDraft = null;
    mutationBlockedSession = null;
    releaseUndoTextFocus();
    structuralHistory = null;
    structuralHistorySession = null;
    pendingStructuralUndo = null;
    pendingCredentialSave = null;
    pendingCredentialSession = null;
    pendingWorkspaceSave = null;
    pendingWorkspaceSession = null;
    structuralQuery++;
    retireWorkspace();
    protectedClipboard.invalidate();
    unawaited(protectedClipboard.refresh());
    for (final controller in structureControllers) {
      controller.clear();
    }
    sessionController.clearSession();
    vaultName = null;
    lockedVaultName = null;
    groups = [];
    groupRevision = null;
    indexedGroupSource = null;
    cachedGroupIndex = const {};
    collapsedGroups.clear();
    selectedGroup = null;
    favoriteIDs.clear();
    favoritesOnly = false;
    tagFilter = null;
    recentEntryIDs = [];
    displayedRecentOrder = [];
    recentOnly = false;
    loadingFilteredEntries = false;
    entryListError = null;
    batchSelecting = false;
    batchIDs.clear();
    batchAnchorID = null;
    navigationController.resetSession();
    groupTotal = 0;
    groupRequest++;
    dirty = false;
    authorized = false;
    recovery = 0;
    sourceNotice = null;
    entries = [];
    total = 0;
    offset = 0;
    searchRequest++;
    searchTimer?.cancel();
    clearSelection();
    password.clear();
    filter.clear();
  }

  Future<void> synchronize() async {
    if (syncing || token == null || busy) return;
    syncing = true;
    final started = operation;
    try {
      final snapshot = await hostStateTyped(
        hostHandle: BigInt.from(token?['host'] as int),
      );
      if (!mounted || started != operation) return;
      final valid = BridgeHostState.containsTyped(
        snapshot,
        handle: token?['handle'] as int,
        epoch: token?['epoch'] as int,
      );
      if (!valid) retireToAuthentication();
    } catch (failure) {
      if (mounted && started == operation) {
        if (failure is BridgeReadError &&
            const {
              BridgeReadError.invalidHandle,
              BridgeReadError.locked,
              BridgeReadError.staleEpoch,
            }.contains(failure)) {
          retireToAuthentication();
        } else {
          dismissEditor();
          setState(() {
            sessionController.advance();
            clearView();
            name = null;
            error = '连接已中断，请重新打开密码库。';
          });
        }
      }
    } finally {
      syncing = false;
    }
  }

  int presentationFailureGeneration = 0;
  bool savedContentReloadAvailable = false;
  bool vaultReselectionAvailable = false;
  bool get showPasswordError =>
      token == null && name != null && error == '无法解锁，请检查主密码。';

  void failure(PlatformException e) {
    vaultReselectionAvailable = false;
    presentationFailureGeneration++;
    savedContentReloadAvailable = false;
    error = e.message ?? '无法完成操作，请重试';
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
        setState(() => selectedGroup = null);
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

  void toggleSidebar() {
    navigationController.toggleSidebar(
      MediaQuery.sizeOf(context).width,
      hasSelection: selected != null,
      threeColumnMin: sidebarWidth + 260 + 320 + 12,
    );
  }

  void focusSearch() {
    if (token == null || editing || leaving || busy) return;
    navigationController.showContent(
      NavigationPane.entries,
      MediaQuery.sizeOf(context).width,
    );
    searchFocus.requestFocus();
    filter.selection = TextSelection(
      baseOffset: 0,
      extentOffset: filter.text.length,
    );
  }

  Future<void> showPreferences() async {
    if (defaultTargetPlatform == TargetPlatform.macOS) {
      try {
        await coreChannel.invokeMethod<bool>('showSettingsWindow');
      } on PlatformException catch (e) {
        if (mounted) setState(() => failure(e));
      }
      return;
    }
    if (busy || editing || leaving) return;
    final started = operation;
    setState(() {
      editing = true;
    });
    try {
      final initial = await coreChannel.invokeMapMethod<String, dynamic>(
        'preferences',
      );
      if (!mounted || started != operation) return;
      final saved = await showDialog<AppPreferences>(
        context: context,
        barrierDismissible: false,
        builder: (context) {
          editorContext = context;
          return PreferencesDialog(
            initial: AppPreferences.fromMap(initial),
            save: (value) async {
              final result = await coreChannel.invokeMapMethod<String, dynamic>(
                'setPreferences',
                value.toMap(),
              );
              if (result == null)
                throw PlatformException(
                  code: 'preferences',
                  message: '无法保存设置，请重试',
                );
              return AppPreferences.fromMap(result);
            },
          );
        },
      );
      editorContext = null;
      if (mounted && started == operation && saved != null)
        widget.onPreferencesChanged?.call(saved);
    } on PlatformException catch (e) {
      if (mounted && started == operation) setState(() => failure(e));
    } finally {
      if (mounted && started == operation)
        setState(() {
          editing = false;
        });
    }
  }

  Future<void> showBackupList() async {
    if (busy || editing || leaving) return;
    final started = operation, selection = sourceSelection;
    final session = token;
    BackupReadScope? scope;
    bool isCurrent() =>
        mounted &&
        started == operation &&
        selection == sourceSelection &&
        identical(session, token);
    setState(() => editing = true);
    try {
      final unlocked = BridgeUnlockState.parse(session);
      if (unlocked != null) {
        while (isCurrent()) {
          var retryPreparation = false;
          setState(() {
            busy = true;
            error = null;
          });
          try {
            requireConfirmedMutationState();
            var state = await state_bridge.readSessionWriteState(
              unlocked,
              isCurrent: isCurrent,
            );
            if (!isCurrent()) return;
            if (state.needsRecovery)
              throw PlatformException(
                code: 'core_14',
                message: '请重新打开密码库以完成上次保存，再恢复备份。',
              );
            final revision = state.revision;
            if (state.dirty) {
              if (!state.canSave) {
                final granted = await authorizeSelectedEditing({
                  ...session!,
                  'selection': selection,
                });
                if (!isCurrent() || !granted) return;
                state = await state_bridge.readSessionWriteState(
                  unlocked,
                  isCurrent: isCurrent,
                );
                if (!isCurrent()) return;
                if (!state.canSave ||
                    state.needsRecovery ||
                    state.revision != revision)
                  throw PlatformException(
                    code: 'core_10',
                    message: '密码库状态已改变，请重新确认恢复。',
                  );
              }
              await saveBoundSession(
                session!,
                expectedRevision: revision.toInt(),
              );
              if (!isCurrent()) return;
              setState(() => dirty = false);
              state = await state_bridge.readSessionWriteState(
                unlocked,
                isCurrent: isCurrent,
              );
              if (!isCurrent()) return;
              if (state.dirty ||
                  state.needsRecovery ||
                  state.revision != revision)
                throw PlatformException(
                  code: 'core_10',
                  message: '密码库状态已改变，请重新确认恢复。',
                );
            }
          } on PlatformException catch (e) {
            if (!isCurrent()) return;
            final retry = await showBackupDialog<bool>(
              context: context,
              builder: (dialog) => AlertDialog(
                key: const Key('backup-browse-preparation-error'),
                title: const Text('暂时无法打开备份列表'),
                content: Text(
                  '${e.message ?? '无法保存当前修改，请稍后重试。'}\n当前修改仍保留，请修复保存问题后重试。',
                ),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.pop(dialog, false),
                    child: const Text('取消'),
                  ),
                  FilledButton(
                    key: const Key('backup-browse-preparation-retry'),
                    onPressed: () => Navigator.pop(dialog, true),
                    child: const Text('重试'),
                  ),
                ],
              ),
            );
            if (retry != true || !isCurrent()) return;
            retryPreparation = true;
          } finally {
            if (isCurrent()) setState(() => busy = false);
          }
          if (!isCurrent()) return;
          if (!retryPreparation) break;
        }
      }
      if (!isCurrent()) return;
      final identity = await coreChannel.invokeMapMethod<String, dynamic>(
        'backupReadScopeIdentity',
        {
          'selection': selection,
          'handle': session?['handle'],
          'epoch': session?['epoch'],
        },
      );
      scope = BackupReadScope.parse(identity, session);
      if (!isCurrent()) return;
      final currentScope = scope;
      final first = currentScope == null
          ? BridgeBackupList(
              registration: BigInt.zero,
              sourceEpoch: BigInt.zero,
              total: BigInt.zero,
              offset: BigInt.zero,
              items: const [],
            )
          : await currentScope.page(0);
      if (!isCurrent()) return;
      await showBackupDialog<void>(
        context: context,
        builder: (dialog) => BackupBrowserDialog(
          initial: first,
          loadPage: (offset) async {
            if (!isCurrent() || currentScope == null)
              throw PlatformException(code: 'stale', message: '密码库已改变，请重新浏览备份');
            final next = await currentScope.page(offset);
            if (!isCurrent())
              throw PlatformException(code: 'stale', message: '密码库已改变，请重新浏览备份');
            return next;
          },
          onOpen: (item) {
            if (isCurrent() && currentScope != null)
              unawaited(verifyBackup(currentScope, item));
          },
        ),
      );
    } on PlatformException catch (e) {
      if (isCurrent()) setState(() => failure(e));
    } finally {
      if (scope != null) {
        try {
          await coreChannel.invokeMethod<void>('closeBackupReadScope', {
            'registration': scope.request.registration.toInt(),
          });
        } catch (_) {}
      }
      if (mounted && started == operation) setState(() => editing = false);
    }
  }

  Future<T?> showBackupDialog<T>({
    required BuildContext context,
    required WidgetBuilder builder,
  }) async {
    Route<dynamic>? tracked;
    try {
      return await showDialog<T>(
        context: context,
        builder: (dialog) {
          tracked = ModalRoute.of(dialog);
          if (tracked != null) backupDialogs.add(tracked!);
          return builder(dialog);
        },
      );
    } finally {
      backupDialogs.remove(tracked);
    }
  }

  void dismissBackupDialogs() {
    final routes = backupDialogs.toList().reversed;
    backupDialogs.clear();
    for (final route in routes) {
      if (route.isActive) route.navigator?.removeRoute(route);
    }
  }

  Future<void> verifyBackup(
    BackupReadScope scope,
    BridgeBackupItem item,
  ) async {
    final request = operation, selection = sourceSelection;
    final session = token;
    final controller = TextEditingController();
    final password = await showBackupDialog<String>(
      context: context,
      builder: (dialog) => AlertDialog(
        key: const Key('backup-password-dialog'),
        title: const Text('校验备份'),
        content: protectedTextField(
          TextField(
            key: const Key('backup-password'),
            controller: controller,
            obscureText: true,
            autofocus: true,
            autofillHints: null,
            enableIMEPersonalizedLearning: false,
            enableSuggestions: false,
            autocorrect: false,
            smartDashesType: SmartDashesType.disabled,
            smartQuotesType: SmartQuotesType.disabled,
            decoration: const InputDecoration(
              labelText: '该备份的主密码',
              border: OutlineInputBorder(),
            ),
            onSubmitted: (value) => Navigator.pop(dialog, value),
          ),
          semanticLabel: '该备份的主密码',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog),
            child: const Text('取消'),
          ),
          FilledButton(
            key: const Key('backup-verify'),
            onPressed: () => Navigator.pop(dialog, controller.text),
            child: const Text('校验'),
          ),
        ],
      ),
    );
    controller.clear();
    Future<void>.delayed(const Duration(milliseconds: 400), controller.dispose);
    if (!mounted ||
        password == null ||
        request != operation ||
        selection != sourceSelection ||
        !identical(session, token))
      return;
    try {
      final value = await scope.verify(item, password);
      if (!mounted ||
          request != operation ||
          selection != sourceSelection ||
          !identical(session, token))
        return;
      final restore = await showBackupDialog<bool>(
        context: context,
        builder: (dialog) => AlertDialog(
          key: const Key('backup-verify-result'),
          title: const Text('备份可用'),
          content: Text(
            '库名：${value.name?.trim().isNotEmpty == true ? value.name : '未命名'}\n'
            '条目数：${value.total}'
            '${token == null ? '\n解锁当前密码库后，可重新浏览并恢复备份。' : ''}',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialog, false),
              child: const Text('关闭'),
            ),
            if (token != null)
              FilledButton(
                key: const Key('backup-restore'),
                onPressed: () => Navigator.pop(dialog, true),
                child: const Text('恢复此备份…'),
              ),
          ],
        ),
      );
      if (restore == true && mounted)
        await restoreBackup(scope, value, password);
    } on PlatformException catch (e) {
      if (!mounted ||
          request != operation ||
          selection != sourceSelection ||
          !identical(session, token))
        return;
      await showBackupDialog<void>(
        context: context,
        builder: (dialog) => AlertDialog(
          title: const Text('无法校验备份'),
          content: Text(e.message ?? '密码不正确或备份已损坏'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialog),
              child: const Text('关闭'),
            ),
          ],
        ),
      );
    }
  }

  Future<void> restoreBackup(
    BackupReadScope scope,
    BridgeBackupVerification verification,
    String password,
  ) async {
    if (busy || leaving || workspaceOpen) return;
    final request = operation, selection = sourceSelection, session = token;
    final unlocked = BridgeUnlockState.parse(session);
    if (unlocked == null) return;
    bool isCurrent() =>
        mounted &&
        request == operation &&
        selection == sourceSelection &&
        identical(session, token);
    BigInt observedRevision;
    try {
      requireConfirmedMutationState();
      final state = await state_bridge.readSessionWriteState(
        unlocked,
        isCurrent: isCurrent,
      );
      if (!isCurrent()) return;
      if (state.dirty || state.needsRecovery)
        throw PlatformException(
          code: 'core_10',
          message: '当前密码库状态已改变，请重新浏览备份。',
        );
      observedRevision = state.revision;
    } on PlatformException catch (e) {
      if (isCurrent()) setState(() => failure(e));
      dismissBackupDialogs();
      return;
    }
    final confirmed = await showBackupDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        key: const Key('backup-restore-confirm-dialog'),
        title: const Text('恢复此备份？'),
        content: const Text('当前版本会先备份，再替换为所选备份。完成后请使用该备份的主密码解锁。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog, false),
            child: const Text('取消'),
          ),
          FilledButton(
            key: const Key('backup-restore-confirm'),
            onPressed: () => Navigator.pop(dialog, true),
            child: const Text('恢复'),
          ),
        ],
      ),
    );
    if (confirmed != true ||
        !mounted ||
        request != operation ||
        sourceSelection != selection ||
        token == null)
      return;
    if (!isCurrent()) return;
    setState(() => busy = true);
    bool restored = false;
    try {
      var state = await state_bridge.readSessionWriteState(
        unlocked,
        isCurrent: isCurrent,
      );
      if (!isCurrent()) return;
      if (state.dirty ||
          state.needsRecovery ||
          state.revision != observedRevision)
        throw PlatformException(code: 'core_10', message: '密码库状态已改变，请重新确认恢复');
      if (!state.canSave) {
        final granted = await authorizeSelectedEditing({
          ...session!,
          'selection': selection,
        });
        if (!isCurrent() || granted != true) return;
        state = await state_bridge.readSessionWriteState(
          unlocked,
          isCurrent: isCurrent,
        );
        if (!isCurrent()) return;
        if (state.dirty ||
            state.needsRecovery ||
            state.revision != observedRevision)
          throw PlatformException(
            code: 'core_10',
            message: '授权期间密码库状态已改变，请重新确认恢复',
          );
      }
      await backup_restore.restoreVerifiedBackup(
        session: unlocked,
        read: scope,
        verification: verification,
        expectedRevision: observedRevision,
        password: password,
        isCurrent: isCurrent,
      );
      restored = true;
      if (!isCurrent()) return;
      dismissBackupDialogs();
      setState(() {
        clearView();
        name = null;
      });
      Map<String, dynamic>? result;
      try {
        result = await coreChannel.invokeMapMethod<String, dynamic>('reload', {
          'selection': selection,
        });
        if (result?['name'] is! String || result?['selection'] is! String)
          throw PlatformException(code: 'core_15');
      } catch (_) {
        throw PlatformException(
          code: 'core_15',
          message: '文件可能已恢复，但无法重新打开。请重新打开密码库并核对内容。',
        );
      }
      if (!mounted || request != operation || result?['name'] == null) return;
      dismissBackupDialogs();
      setState(() {
        clearView();
        name = result?['name'] as String?;
        sourceSelection = result?['selection'] as String?;
        recovery = result?['recovery'] as int? ?? 0;
        sourceNotice = result?['readOnlyNotice'] as String?;
        busy = false;
      });
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('备份已恢复，请使用该备份密码解锁')));
    } on PlatformException catch (e) {
      if (!mounted || request != operation) return;
      final uncertain = restored || e.code == 'core_15';
      if (uncertain) {
        try {
          await coreChannel.invokeMethod<bool>('closeSelection', {
            'selection': sourceSelection,
          });
        } catch (_) {
          /* Reopening may already have reset the platform source. */
        }
        if (!mounted || request != operation) return;
      }
      if (!uncertain && (token == null || sourceSelection != selection)) return;
      if (uncertain) {
        dismissBackupDialogs();
        setState(() {
          clearView();
          name = null;
          sourceSelection = null;
          busy = false;
        });
      }
      final changed = e.code == 'core_10';
      await showBackupDialog<void>(
        context: context,
        builder: (dialog) => AlertDialog(
          key: const Key('backup-restore-error'),
          title: Text(
            uncertain
                ? '恢复结果需要确认'
                : changed
                ? '密码库或备份状态已改变'
                : '无法恢复备份',
          ),
          content: Text(
            uncertain
                ? '文件可能已恢复，已关闭密码库。请重新打开并核对内容。'
                : changed
                ? '恢复前检测到密码库、备份文件或备份位置发生变化，未执行替换。请重新打开密码库并重新浏览、校验备份。'
                : e.message ?? '无法完成恢复，请检查备份位置与文件权限后重试',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialog),
              child: const Text('关闭'),
            ),
          ],
        ),
      );
    } finally {
      if (mounted && request == operation) setState(() => busy = false);
    }
  }

  Future<void> showHelp() async {
    if (busy || editing || leaving) return;
    final started = operation;
    setState(() {
      editing = true;
    });
    await showDialog<void>(
      context: context,
      builder: (context) {
        editorContext = context;
        return const HelpDialog();
      },
    );
    editorContext = null;
    if (mounted && started == operation)
      setState(() {
        editing = false;
      });
  }

  Future<void> showRecoveries() async {
    if (busy || editing || leaving || !await mayLeave() || !mounted) return;
    final started = operation, selection = sourceSelection;
    setState(() {
      editing = true;
    });
    var dialogOpen = true;
    final String? id;
    try {
      id = await showDialog<String>(
        context: context,
        builder: (context) {
          editorContext = context;
          return RecoveryPicker(
            load: (offset) => recovery_catalog.readRecoveryCatalog(
              selection: selection,
              offset: offset,
              isCurrent: () =>
                  mounted &&
                  dialogOpen &&
                  context.mounted &&
                  started == operation &&
                  sourceSelection == selection,
            ),
          );
        },
      );
    } finally {
      dialogOpen = false;
    }
    if (!mounted || started != operation) return;
    editorContext = null;
    setState(() {
      editing = false;
    });
    if (id == null) return;
    final request = sessionController.advance();
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final opened = await coreChannel.invokeMapMethod<String, dynamic>(
        'selectRecoveryLocation',
        {'selection': selection, 'id': id},
      );
      if (!mounted || request != operation || opened == null) return;
      setState(() {
        clearView();
        name = opened['name'] as String?;
        sourceSelection = opened['selection'] as String?;
        // This is the selected recovery screen, not a validity judgment.
        // Rust authenticates the record before any recovery or output.
        recovery = 4;
      });
    } on PlatformException catch (e) {
      if (mounted && request == operation) setState(() => failure(e));
    } finally {
      if (mounted && request == operation)
        setState(() {
          busy = false;
        });
    }
  }

  Future<void> restoreStartupVault() async {
    final started = operation;
    await loadRecentVaults();
    if (!mounted ||
        started != operation ||
        name != null ||
        busy ||
        editing ||
        leaving)
      return;
    if (recentVaults.isEmpty) return;
    final id = recentVaults.first['id'];
    if (id is String && id.isNotEmpty) await open(recentID: id);
  }

  // Temporary translation at the legacy application boundary. New pages use
  // PlatformFailure directly; transport types stay inside the adapter.
  Future<T> platformCall<T>(Future<T> Function(VaultLocations) action) async {
    try {
      return await action(ref.read(platformServicesProvider).locations);
    } on PlatformFailure catch (e) {
      throw PlatformException(
        code: e.code,
        message: e.message,
        details: e.details,
      );
    }
  }

  Future<void> loadRecentVaults() async {
    final request = ++recentRequest;
    try {
      final values = await platformCall((locations) => locations.recent());
      if (!mounted || request != recentRequest) return;
      setState(() {
        recentVaults = [
          for (final value in values) {'id': value.id, 'name': value.name},
        ];
        recentError = null;
      });
    } catch (_) {
      if (mounted && request == recentRequest)
        setState(() {
          recentVaults = [];
          recentError = '暂时无法读取最近记录。';
        });
    }
  }

  Future<void> forgetRecentVault(String id) async {
    if (busy || editing || leaving) return;
    try {
      final removedCurrent = await platformCall(
        (locations) => locations.forgetRecent(id),
      );
      await loadRecentVaults();
      if (removedCurrent && mounted) {
        await closeCurrentVault();
        if (mounted && sourceSelection == null && recentVaults.isNotEmpty) {
          await open(recentID: recentVaults.first['id'] as String);
        }
      }
    } on PlatformException catch (e) {
      if (mounted) setState(() => failure(e));
    }
  }

  Future<void> clearRecentVaults() async {
    try {
      await platformCall((locations) => locations.clearRecent());
      await loadRecentVaults();
    } on PlatformException catch (e) {
      if (mounted) setState(() => failure(e));
    }
  }

  Future<void> chooseRecentVault() async {
    if (!mounted || busy || editing || leaving) return;
    final started = operation;
    RecentVaultChoice? choice;
    setState(() => busy = true);
    try {
      await loadRecentVaults();
      if (!mounted || started != operation) return;
      var vaults = [
        for (final item in recentVaults)
          (id: item['id'] as String, name: item['name'] as String),
      ];
      choice = await showDialog<RecentVaultChoice>(
        context: context,
        builder: (context) {
          editorContext = context;
          var failed = recentError != null;
          var reloading = false;
          return StatefulBuilder(
            builder: (dialogContext, updateDialog) => RecentVaultPicker(
              vaults: vaults,
              failed: failed,
              loading: reloading,
              onRetry: () async {
                if (reloading) return;
                updateDialog(() => reloading = true);
                await loadRecentVaults();
                if (!mounted || started != operation || !dialogContext.mounted)
                  return;
                updateDialog(() {
                  reloading = false;
                  failed = recentError != null;
                  vaults = [
                    for (final item in recentVaults)
                      (id: item['id'] as String, name: item['name'] as String),
                  ];
                });
              },
            ),
          );
        },
      );
    } finally {
      editorContext = null;
      if (mounted && started == operation) setState(() => busy = false);
    }
    if (!mounted || started != operation || choice == null) return;
    if (choice.chooseFile) {
      await open();
    } else if (choice.retry) {
      await chooseRecentVault();
    } else if (choice.id case final id?) {
      await open(recentID: id);
    }
  }

  Widget recentMenu() => PopupMenuButton<String>(
    key: const Key('recent-vaults'),
    tooltip: '最近打开',
    enabled: !busy && !editing && !leaving,
    icon: const Icon(Icons.history, semanticLabel: '最近打开'),
    onSelected: (id) {
      if (id == 'clear') {
        unawaited(clearRecentVaults());
      } else if (id == 'retry-recent') {
        unawaited(chooseRecentVault());
      } else {
        unawaited(open(recentID: id));
      }
    },
    itemBuilder: (_) => [
      if (recentError != null) ...[
        PopupMenuItem(enabled: false, child: Text(recentError!)),
        const PopupMenuItem(value: 'retry-recent', child: Text('重试…')),
      ],
      if (recentVaults.isEmpty && recentError == null)
        const PopupMenuItem(enabled: false, child: Text('尚无最近打开的密码库')),
      for (final vault in recentVaults)
        PopupMenuItem(
          value: vault['id'] as String,
          child: Text(
            vault['name'] as String,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      if (recentVaults.isNotEmpty && recentError == null) ...[
        const PopupMenuDivider(),
        const PopupMenuItem(value: 'clear', child: Text('清除最近记录')),
      ],
    ],
  );

  Future<void> open({String? recentID}) async {
    if (!await mayLeave() || !mounted) return;
    final started = sessionController.advance();
    setState(() {
      busy = true;
      error = null;
      vaultReselectionAvailable = false;
    });
    try {
      final opened = await platformCall(
        (locations) => recentID == null
            ? locations.choose(currentSelection: sourceSelection)
            : locations.reopen(recentID, currentSelection: sourceSelection),
      );
      if (mounted && started == operation)
        setState(() {
          if (opened != null) {
            clearView();
            name = opened.name;
            sourceSelection = opened.selection;
            recovery = opened.recovery;
            sourceNotice = opened.readOnlyNotice;
          }
        });
    } on PlatformException catch (e) {
      if (mounted && started == operation)
        setState(() {
          failure(e);
          if (e.code == 'file_access' &&
              e.details is Map &&
              e.details['canReselect'] == true) {
            vaultReselectionAvailable = true;
            error = '文件访问已失效，请重新选择密码库。';
          }
        });
    } finally {
      if (mounted && started == operation)
        setState(() {
          busy = false;
        });
      if (mounted) await loadRecentVaults();
    }
  }

  Future<void> unlock() async {
    if (busy || editing) return;
    try {
      await unlockWithRecovery();
    } on PlatformException catch (e) {
      if (mounted) setState(() => failure(e));
    }
  }

  Future<void> unlockWithRecovery({
    String? suppliedSecret,
    bool recheckedConflict = false,
    bool quick = false,
  }) async {
    recovery_discard.RecoveryDiscardRequest? discardConfirmation;
    final initialOperation = operation;
    try {
      final opened = operation;
      // The hint is not a disk-write permission: typed restore and safeSave
      // still re-read the original and enforce their source/revision gates.
      if (recovery != 4) {
        setState(() {
          busy = true;
          error = null;
        });
        try {
          await refreshLockedRecovery(requireResult: true);
        } finally {
          if (mounted && opened == operation) setState(() => busy = false);
        }
        if (!mounted || opened != operation) return;
      }
      final selection = sourceSelection;
      bool openedCurrent() =>
          mounted && opened == operation && sourceSelection == selection;
      if (recovery == 2) {
        setState(() {
          busy = true;
          error = null;
        });
        try {
          await recovery_cleanup.cleanupSavedRecovery(
            selection: selection,
            isCurrent: openedCurrent,
          );
          if (!openedCurrent()) return;
          setState(() => recovery = 0);
        } on PlatformException {
          if (openedCurrent()) {
            setState(() {
              busy = false;
              error = '暂时无法确认上次修改是否已保存，请重新打开密码库后重试。';
            });
          }
          return;
        }
      }
      if (!openedCurrent()) return;
      setState(() => busy = true);
      final resumeSubmittedSave = recovery == 1;
      var restore = false, preserveCopy = recovery == 4;
      if (resumeSubmittedSave) {
        // The user already submitted these changes. Resume that save without
        // asking them to choose how to handle an internal recovery record.
        final allowed = await authorizeSelectedEditing({
          'selection': selection,
        });
        if (!openedCurrent() || allowed != true) return;
        restore = true;
      } else if (recovery == 3) {
        // Only a real external-file conflict needs a content decision. Bind a
        // discard witness before the explicit reload choice, never for case 1.
        try {
          discardConfirmation = await recovery_discard.prepareRecoveryDiscard(
            selection: selection,
            isCurrent: openedCurrent,
          );
        } on PlatformException {
          // Preserving a copy and canceling do not require a discard witness.
        }
        if (!openedCurrent()) return;
        final choice = await showDialog<String>(
          context: context,
          builder: (dialog) {
            editorContext = dialog;
            return AlertDialog(
              title: const Text('密码库文件已改变'),
              content: const Text(
                '文件已被其他应用更新。可以将本次修改另存为副本，保留两边的内容；重新载入会放弃本次修改，打开磁盘上的文件。',
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(dialog, 'cancel'),
                  child: const Text('取消'),
                ),
                TextButton(
                  onPressed: discardConfirmation == null
                      ? null
                      : () => Navigator.pop(dialog, 'reload'),
                  child: const Text('重新载入'),
                ),
                FilledButton(
                  onPressed: () => Navigator.pop(dialog, 'copy'),
                  child: const Text('保留修改另存'),
                ),
              ],
            );
          },
        );
        editorContext = null;
        if (!openedCurrent() || choice == null || choice == 'cancel') return;
        if (choice == 'reload') {
          try {
            await discardConfirmation!.execute();
            if (!openedCurrent()) return;
            final reopened = await coreChannel.invokeMapMethod<String, dynamic>(
              'reload',
              {'selection': selection},
            );
            if (!mounted || opened != operation || reopened == null) return;
            final reloadedSelection = reopened['selection'];
            if (reloadedSelection is! String ||
                reloadedSelection.isEmpty ||
                (sourceSelection != selection &&
                    sourceSelection != reloadedSelection)) {
              throw PlatformException(
                code: 'core_4',
                message: '文件位置已改变，请重新打开密码库',
              );
            }
            setState(() {
              clearView();
              name = reopened['name'] as String?;
              sourceSelection = reopened['selection'] as String?;
              recovery = reopened['recovery'] as int? ?? 0;
              sourceNotice = reopened['readOnlyNotice'] as String?;
            });
            ScaffoldMessenger.of(context)
                .showSnackBar(const SnackBar(content: Text('已重新载入，请解锁后继续。')));
          } on PlatformException catch (error) {
            if (openedCurrent()) setState(() => failure(error));
          }
          return;
        }
        preserveCopy = choice == 'copy';
      }
      if (quick && recovery != 0) {
        throw PlatformException(
          code: 'quick_unlock',
          message: '请使用主密码解锁，以完成上次修改。',
        );
      }
      int? copyTicket;
      if (preserveCopy) {
        discardConfirmation ??= await recovery_discard.prepareRecoveryDiscard(
          selection: selection,
          isCurrent: openedCurrent,
        );
        if (!openedCurrent()) return;
        copyTicket = discardConfirmation.ticket;
      }
      final started = sessionController.advance(),
          secret = quick ? '' : suppliedSecret ?? password.text;
      bool current() =>
          mounted && started == operation && sourceSelection == selection;
      if (!quick) password.clear();
      setState(() {
        busy = true;
        error = null;
      });
      Map<String, dynamic>? acceptedUnlock, restoredReference;
      var keepRestoredSession = false, resumedSaved = false;
      var resumedSaveConflict = false;
      PlatformException? resumeIssue;
      String resumedMessage(PlatformException issue) {
        if (resumedSaved)
          return '上次修改已保存，但暂时无法刷新界面。${issue.message ?? '请稍后重试。'}';
        if (issue.code == 'core_10')
          return '已找回上次修改，但文件随后被其他应用更新，未覆盖原文件。修改仍保留。';
        if (issue.code == 'core_15' || issue.code == 'save_unconfirmed') {
          return '已找回上次修改，但暂时无法确认保存结果。内容仍保留，请稍后重试。';
        }
        return '已找回上次修改，但暂时无法保存。${issue.message ?? '请稍后重试。'} 内容仍保留。';
      }

      try {
        if (preserveCopy) {
          if (selection == null || copyTicket == null) {
            throw PlatformException(code: 'core_4', message: '操作已失效，请重新打开密码库');
          }
          final prepared = await recovery_copy.prepareSelectedRecoveryCopy(
            channel: coreChannel,
            selection: selection,
            confirmationTicket: copyTicket,
            password: secret,
            isCurrent: current,
          );
          if (!current()) {
            await prepared.close();
            return;
          }
          setState(() => busy = false);
          await runRecoveryCopy(prepared);
          return;
        }
        final result = await unlockSelectedVault(
          channel: coreChannel,
          selection: selection,
          password: secret,
          restore: restore,
          quick: quick,
          isCurrent: current,
        );
        if (!current()) return;
        final session = BridgeUnlockState.parse(result);
        if (session == null)
          throw PlatformException(code: 'invalid', message: '解锁结果无效，请重试');
        acceptedUnlock = result;
        if (quick) password.clear();
        if (!resumeSubmittedSave) {
          await state_bridge.readSessionWriteState(session, isCurrent: current);
          if (!current()) return;
        }
        setState(() {
          sessionController.publish(session, operation: started);
          vaultName = (result['vaultName'] as String?)?.trim();
          if (resumeSubmittedSave) {
            dirty = true;
            authorized = false;
          }
        });
        if (resumeSubmittedSave) {
          keepRestoredSession = true;
          restoredReference = token;
          bool sameRestoredSession() =>
              current() && identical(token, restoredReference);
          try {
            final state = await state_bridge.readSessionWriteState(
              session,
              isCurrent: sameRestoredSession,
            );
            if (!sameRestoredSession()) return;
            await saveBoundSession(
              restoredReference!,
              expectedRevision: state.revision.toInt(),
            );
            if (!sameRestoredSession()) return;
            resumedSaved = true;
            setState(() {
              dirty = false;
              recovery = 0;
            });
          } on PlatformException catch (issue) {
            if (!sameRestoredSession()) return;
            resumeIssue = issue;
            resumedSaveConflict = issue.code == 'core_10';
          }
        }
        if (!current()) return;
        await loadEntryMetadata();
        try {
          await refreshEditingState();
        } on PlatformException catch (issue) {
          if (!keepRestoredSession) rethrow;
          resumeIssue ??= issue;
        }
        if (!current()) return;
        await loadGroups();
        await restoreNavigationLocation(started);
        await page(0, started: started);
        if (current() && resumeIssue != null) {
          setState(() => error = resumedMessage(resumeIssue!));
        }
      } on PlatformException catch (issue) {
        if (keepRestoredSession) {
          // A submitted save has already been recovered. Keep its sole live
          // model on IO/view failure; lock/source changes revoke it separately.
          if (current() && identical(token, restoredReference)) {
            setState(() => error = resumedMessage(issue));
          }
        } else if (resumeSubmittedSave &&
            acceptedUnlock == null &&
            issue.code == 'core_10' &&
            !recheckedConflict &&
            current()) {
          // Re-read the actual file after the restore gate refused the hint.
          // Only a proved AlreadySaved result may clean up and unlock normally;
          // a different original must enter the real external-conflict choice.
          await refreshLockedRecovery(requireResult: true);
          if (!current()) return;
          if (recovery == 2 || recovery == 3) {
            setState(() => busy = false);
            await unlockWithRecovery(
              suppliedSecret: secret,
              recheckedConflict: true,
            );
            return;
          }
          setState(() => failure(issue));
        } else {
          if (acceptedUnlock != null)
            await revokeVaultUnlockResult(coreChannel, acceptedUnlock);
          if (current()) {
            setState(() {
              sessionController.clearSession();
              if (issue.code != 'cancelled') failure(issue);
            });
          }
        }
      } finally {
        if (current()) setState(() => busy = false);
      }
      if (current() &&
          keepRestoredSession &&
          identical(token, restoredReference) &&
          resumedSaveConflict) {
        await resolveSaveConflict(started);
      }
      // This tuple is populated only by an unstaged settings-copy conflict. It
      // represents form input that was never submitted to Rust, not the accepted
      // candidate just saved above. Reopen it for editing, never apply it here.
      final retained = pendingVaultSettingsDraft;
      if (mounted &&
          started == operation &&
          token != null &&
          retained != null &&
          retained.selection == sourceSelection &&
          token?['selection'] == retained.selection) {
        pendingVaultSettingsDraft = null;
        await showVaultSettings(initialDraft: retained.draft);
      }
    } finally {
      await discardConfirmation?.close();
      if (mounted && initialOperation == operation)
        setState(() => busy = false);
    }
  }

  void toggleBatchSelection(String id) {
    setState(() {
      selectionRequest++;
      if (!batchIDs.remove(id)) batchIDs.add(id);
      if (batchIDs.isEmpty) batchAnchorID = null;
    });
  }

  void beginBatchSelection() {
    if (token?['editable'] != true || busy || editing) return;
    setState(() {
      batchSelecting = true;
      batchIDs.clear();
      batchAnchorID = selected;
      clearSelection();
    });
  }

  void selectAllVisibleEntries() {
    if (token?['editable'] != true || busy || editing || entries.isEmpty)
      return;
    setState(() {
      batchSelecting = true;
      batchIDs
        ..clear()
        ..addAll(entries.map((entry) => entry['id'] as String));
      batchAnchorID = entries.first['id'] as String;
      clearSelection();
    });
  }

  Future<void> activateEntry(
    Map<String, dynamic> entry,
    List<Map<String, dynamic>> visible,
  ) async {
    entryListFocus.requestFocus();
    final id = entry['id'] as String;
    final started = operation;
    final pageRequest = searchRequest;
    final activation = ++entryActivationRequest;
    final pointer = pointerEntryID == id ? pointerModifiers : null;
    pointerEntryID = null;
    pointerModifiers = null;
    final nativeModifiers = await pointer;
    if (!mounted ||
        started != operation ||
        pageRequest != searchRequest ||
        activation != entryActivationRequest ||
        token == null ||
        !entries.any((item) => item['id'] == id))
      return;
    final keyboard = HardwareKeyboard.instance;
    final metaPressed =
        nativeModifiers?['meta'] == true || keyboard.isMetaPressed;
    final shiftPressed =
        nativeModifiers?['shift'] == true || keyboard.isShiftPressed;
    if (token?['editable'] == true &&
        !busy &&
        !editing &&
        (metaPressed || shiftPressed)) {
      setState(() {
        final anchor = batchAnchorID ?? selected ?? id;
        if (!batchSelecting) {
          batchSelecting = true;
          if (selected != null) batchIDs.add(selected!);
          clearSelection();
        }
        if (shiftPressed) {
          final start = visible.indexWhere((item) => item['id'] == anchor);
          final end = visible.indexWhere((item) => item['id'] == id);
          if (start >= 0 && end >= 0) {
            for (final item in visible.sublist(
              start < end ? start : end,
              (start > end ? start : end) + 1,
            )) {
              batchIDs.add(item['id'] as String);
            }
          } else {
            batchIDs.add(id);
          }
        } else if (!batchIDs.remove(id)) {
          batchIDs.add(id);
        }
        batchAnchorID = id;
        selectionRequest++;
      });
      return;
    }
    if (batchSelecting) {
      setState(() {
        batchSelecting = false;
        batchIDs.clear();
      });
    }
    batchAnchorID = id;
    unawaited(selectEntry(entry));
  }

  Future<void> showEntryContextMenu(
    Map<String, dynamic> entry,
    Offset globalPosition,
  ) async {
    if (busy || editing || leaving || token == null) return;
    final started = operation;
    final id = entry['id'] as String;
    pointerEntryID = null;
    pointerModifiers = null;
    entryListFocus.requestFocus();
    final retainedBatch = batchSelecting && batchIDs.contains(id);
    if (!retainedBatch && (batchSelecting || selected != id)) {
      if (batchSelecting) {
        setState(() {
          batchSelecting = false;
          batchIDs.clear();
          batchAnchorID = null;
        });
      }
      await selectEntry(entry);
    }
    if (!mounted || token == null || busy || editing) return;
    final overlay = Overlay.of(context).context.findRenderObject() as RenderBox;
    final point = overlay.globalToLocal(globalPosition);
    final action = await showMenu<String>(
      context: context,
      position: RelativeRect.fromLTRB(
        point.dx,
        point.dy,
        overlay.size.width - point.dx,
        overlay.size.height - point.dy,
      ),
      items: retainedBatch
          ? [
              if (!recycledGroup)
                PopupMenuItem<String>(
                  value: 'batch-move',
                  enabled: entryMenuEnabled('batch-move'),
                  child: Text('移动所选条目…'),
                ),
              if (!recycledGroup)
                PopupMenuItem<String>(
                  value: 'batch-copy',
                  enabled: entryMenuEnabled('batch-copy'),
                  child: Text('复制所选条目'),
                ),
              PopupMenuItem<String>(
                value: 'batch-tags',
                enabled: entryMenuEnabled('batch-tags'),
                child: Text('为所选条目添加标签…'),
              ),
              if (!recycledGroup) ...[
                PopupMenuItem<String>(
                  value: 'batch-favorite',
                  enabled: entryMenuEnabled('batch-favorite'),
                  child: Text('收藏所选条目'),
                ),
                PopupMenuItem<String>(
                  value: 'batch-unfavorite',
                  enabled: entryMenuEnabled('batch-unfavorite'),
                  child: Text('取消收藏所选条目'),
                ),
              ],
              PopupMenuItem<String>(
                value: 'batch-recycle',
                enabled: entryMenuEnabled('batch-recycle'),
                child: Text(recycledGroup ? '恢复所选条目' : '移入回收站'),
              ),
            ]
          : [
              if (token?['editable'] == true && !selectedRecycled)
                PopupMenuItem<String>(
                  value: 'edit',
                  enabled: entryMenuEnabled('edit'),
                  child: Text('编辑条目…'),
                ),
              PopupMenuItem<String>(
                value: 'favorite',
                enabled: entryMenuEnabled('favorite'),
                child: Text(favoriteIDs.contains(id) ? '取消收藏' : '收藏'),
              ),
              if (token?['editable'] == true) ...[
                if (!selectedRecycled)
                  PopupMenuItem<String>(
                    value: 'move',
                    enabled: entryMenuEnabled('move'),
                    child: Text('移动到…'),
                  ),
                PopupMenuItem<String>(
                  value: 'recycle',
                  enabled: entryMenuEnabled('recycle'),
                  child: Text(selectedRecycled ? '恢复条目' : '移入回收站'),
                ),
              ],
            ],
    );
    if (!mounted ||
        started != operation ||
        token == null ||
        action == null ||
        (retainedBatch ? !batchIDs.contains(id) : selected != id))
      return;
    final command = entryMenuCommand(action);
    if (command != null) await commands.invoke(command);
  }

  Future<Map<String, dynamic>?> saveConfirmedMutation(
    Map<String, dynamic> current,
    String mutation, {
    required bool Function() isCurrent,
    String method = 'mutate',
    Map<String, dynamic>? arguments,
  }) async {
    final coordinator = mutationCoordinator(current, operation);
    var staged = false;
    while (isCurrent()) {
      String? problem;
      try {
        final result = await coordinator.run(
          staged: staged,
          method: method,
          arguments: arguments ?? {'mutation': mutation},
          isCurrent: isCurrent,
          invoke: (method, arguments) =>
              invokeSessionCommand(current, method, arguments),
          onStaged: (candidateDirty) {
            publishMutationReceipt(coordinator, current);
            staged = true;
            setState(() => dirty = candidateDirty);
          },
        );
        if (!isCurrent() || result == MutationSaveResult.revoked) return null;
        if (result == MutationSaveResult.saved) {
          setState(() => dirty = false);
          return {'dirty': false, 'authorized': true};
        }
        if (result == MutationSaveResult.editUnconfirmed &&
            method == 'addAttachment')
          return null;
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
        if (!staged) {
          if (method == 'addAttachment')
            throw PlatformException(
              code: error.code,
              message: '无法添加附件，请检查文件与保存权限后重试',
            );
          rethrow;
        }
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
          return AlertDialog(
            title: const Text('尚未保存'),
            content: Text(problem!),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialog, false),
                child: const Text('保留并关闭'),
              ),
              FilledButton(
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

  Future<void> batchMutate(
    List<Map<String, dynamic>> operations,
    String message,
  ) async {
    final started = operation, pageRequest = searchRequest;
    final current = token;
    if (busy || editing || leaving || current?['editable'] != true) return;
    final submission = BatchMutation(operations);
    bool isCurrent() =>
        mounted &&
        started == operation &&
        identical(token, current) &&
        pageRequest == searchRequest;
    bool matchesSelection() => submission.matches(
      selecting: batchSelecting,
      selected: batchIDs,
      visible: entries.map((entry) => entry['id'] as String),
    );
    try {
      if (!await mayLeave() || !isCurrent() || !matchesSelection()) return;
      final accepted = await const BatchMutationCoordinator().run(
        isCurrent: isCurrent,
        matchesSelection: matchesSelection,
        isAuthorized: () => authorized,
        authorize: authorize,
        onStart: () => setState(() => busy = true),
        mutate: () => saveConfirmedMutation(
          current!,
          submission.encoded,
          isCurrent: () => isCurrent() && matchesSelection(),
        ),
      );
      if (!isCurrent() || !matchesSelection() || !accepted) return;
      setState(() {
        batchSelecting = false;
        batchIDs.clear();
        batchAnchorID = null;
      });
      if (!isCurrent()) return;
      await page(offset);
      if (!mounted || started != operation) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));
    } on PlatformException catch (e) {
      if (mounted && started == operation) setState(() => failure(e));
    } finally {
      if (mounted && started == operation) setState(() => busy = false);
    }
  }

  Future<void> batchRecycle(String kind, {bool trashOnly = false}) async {
    if (batchIDs.isEmpty) return;
    await changeRecycle(
      kind,
      batch: List<String>.unmodifiable(batchIDs),
      trashOnly: trashOnly,
    );
  }

  Future<void> batchCopy() async {
    if (batchIDs.isEmpty || recycledGroup) return;
    final ids = batchIDs.toList();
    await batchMutate([
      for (final id in ids) {'kind': 'copy_entry', 'id': id},
    ], '已复制 ${ids.length} 个条目');
  }

  Future<void> batchMove() async {
    if (batchIDs.isEmpty) return;
    final candidates = groups
        .where(
          (group) => group['recycled'] != true && group['recycle_bin'] != true,
        )
        .toList();
    String? destination;
    final chosen = await showDialog<String>(
      context: context,
      builder: (dialog) => StatefulBuilder(
        builder: (dialog, update) => AlertDialog(
          key: const Key('batch-move-dialog'),
          title: Text('移动 ${batchIDs.length} 个条目'),
          content: SizedBox(
            width: 360,
            child: DropdownButtonFormField<String>(
              key: const Key('batch-move-target'),
              initialValue: destination,
              decoration: const InputDecoration(labelText: '目标分组'),
              items: [
                for (final group in candidates)
                  DropdownMenuItem(
                    value: group['id'] as String,
                    child: Text(
                      groupChoiceLabel(group, groups),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
              ],
              onChanged: (value) => update(() => destination = value),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialog),
              child: const Text('取消'),
            ),
            FilledButton(
              key: const Key('batch-move-confirm'),
              onPressed: destination == null
                  ? null
                  : () => Navigator.pop(dialog, destination),
              child: const Text('移动'),
            ),
          ],
        ),
      ),
    );
    if (!mounted || chosen == null) return;
    final ids = batchIDs.toList();
    await batchMutate([
      for (final id in ids) {'kind': 'move_entry', 'id': id, 'group': chosen},
    ], '已移动 ${ids.length} 个条目');
  }

  Future<void> batchAddTags() async {
    final current = token;
    final session = BridgeUnlockState.parse(current);
    if (current == null ||
        session == null ||
        busy ||
        batchIDs.isEmpty ||
        !batchSelecting ||
        recycledGroup)
      return;
    final ids = batchIDs.toList();
    if (ids.any((id) => !entries.any((entry) => entry['id'] == id))) return;
    final started = operation, pageRequest = searchRequest;
    final counts = <String, int>{};
    setState(() => busy = true);
    try {
      for (final id in ids) {
        final detail = await readEntryDetail(session, id);
        if (!mounted ||
            started != operation ||
            pageRequest != searchRequest ||
            token != current)
          return;
        final direct = detail.tags.toSet();
        for (final tag in direct) {
          counts.update(tag, (count) => count + 1, ifAbsent: () => 1);
        }
      }
    } on PlatformException catch (e) {
      if (mounted && started == operation) setState(() => failure(e));
      return;
    } on Object catch (_) {
      if (mounted && started == operation) {
        setState(() => error = '无法读取所选条目的标签，请重新打开密码库');
      }
      return;
    } finally {
      if (mounted && started == operation) setState(() => busy = false);
    }
    if (!mounted ||
        started != operation ||
        pageRequest != searchRequest ||
        !batchSelecting ||
        ids.any((id) => !batchIDs.contains(id)))
      return;
    final controller = TextEditingController();
    String? tagError;
    final sortedTags = counts.keys.toList()..sort();
    final choice = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (dialog) => StatefulBuilder(
        builder: (dialog, update) => AlertDialog(
          key: const Key('batch-tags-dialog'),
          title: Text('管理 ${ids.length} 个条目的标签'),
          content: SizedBox(
            width: 400,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final tag in sortedTags)
                    CheckboxListTile(
                      key: Key('batch-tag-$tag'),
                      contentPadding: EdgeInsets.zero,
                      tristate: true,
                      value: counts[tag] == ids.length ? true : null,
                      title: Text(tag),
                      subtitle: Text(
                        counts[tag] == ids.length
                            ? '全部拥有'
                            : '部分拥有（${counts[tag]}/${ids.length}）',
                      ),
                      onChanged: (_) => Navigator.pop(dialog, {
                        'kind': counts[tag] == ids.length
                            ? 'remove_tags'
                            : 'add_tags',
                        'tags': [tag],
                      }),
                      secondary: counts[tag] == ids.length
                          ? null
                          : PopupMenuButton<String>(
                              tooltip: '更多标签操作',
                              onSelected: (action) => Navigator.pop(dialog, {
                                'kind': action,
                                'tags': [tag],
                              }),
                              itemBuilder: (_) => const [
                                PopupMenuItem(
                                  value: 'remove_tags',
                                  child: Text('从所选全部移除'),
                                ),
                              ],
                            ),
                    ),
                  if (sortedTags.isNotEmpty) const Divider(height: 24),
                  TextField(
                    key: const Key('batch-tags'),
                    controller: controller,
                    autofocus: sortedTags.isEmpty,
                    onChanged: (_) => update(() {}),
                    enableIMEPersonalizedLearning: false,
                    decoration: InputDecoration(
                      labelText: '添加标签，用逗号分隔',
                      helperText:
                          controller.text.trim().isNotEmpty &&
                              !counts.containsKey(controller.text.trim()) &&
                              !controller.text.contains(RegExp(r'[,，]'))
                          ? '全部未拥有'
                          : null,
                      errorText: tagError,
                      border: const OutlineInputBorder(),
                    ),
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialog),
              child: const Text('取消'),
            ),
            FilledButton(
              key: const Key('batch-tags-confirm'),
              onPressed: () {
                final values = controller.text
                    .split(RegExp(r'[,，]'))
                    .map((value) => value.trim())
                    .where((value) => value.isNotEmpty)
                    .toList();
                final unique = values.toSet();
                if (unique.isEmpty ||
                    unique.length > 64 ||
                    unique.any(
                      (value) =>
                          utf8.encode(value).length > 128 ||
                          value.contains(';') ||
                          value.codeUnits.any(
                            (unit) => unit < 32 || unit == 127,
                          ),
                    )) {
                  update(() => tagError = '请输入 1–64 个有效标签，单个不超过 128 字节');
                  return;
                }
                Navigator.pop(dialog, {
                  'kind': 'add_tags',
                  'tags': unique.toList(),
                });
              },
              child: const Text('添加到全部'),
            ),
          ],
        ),
      ),
    );
    Future<void>.delayed(const Duration(milliseconds: 400), controller.dispose);
    if (!mounted ||
        choice == null ||
        started != operation ||
        pageRequest != searchRequest ||
        !batchSelecting ||
        ids.any(
          (id) =>
              !batchIDs.contains(id) ||
              !entries.any((entry) => entry['id'] == id),
        ))
      return;
    final kind = choice['kind'] as String;
    final tags = (choice['tags'] as List).cast<String>();
    await batchMutate(
      [
        for (final id in ids) {'kind': kind, 'id': id, 'tags': tags},
      ],
      kind == 'add_tags'
          ? '已为 ${ids.length} 个条目添加标签'
          : '已从 ${ids.length} 个条目移除标签',
    );
  }

  Future<void> stageWorkspaceAttachment() async {
    final current = token, id = selected, started = operation;
    final instance = workspaceInstance;
    if (current == null ||
        (!workspaceCreating && id == null) ||
        workspaceSaving ||
        workspaceStaged) {
      return;
    }
    try {
      final value = await coreChannel.invokeMapMethod<String, dynamic>(
        'stageAttachment',
        {'handle': current['handle'], 'epoch': current['epoch']},
      );
      if (value == null) return;
      if (!mounted ||
          started != operation ||
          instance != workspaceInstance ||
          !workspaceOpen ||
          selected != id ||
          token != current) {
        unawaited(
          coreChannel
              .invokeMethod<void>('discardStagedAttachment', {
                'token': value['token'],
              })
              .catchError((Object _) {}),
        );
        return;
      }
      final attachment = DraftAttachment.parse(value, staged: true);
      if (attachment == null ||
          !draftAttachmentsController.add(instance, attachment)) {
        final rejectedToken = value['token'];
        if (rejectedToken is String &&
            !draftAttachments.added.any(
              (item) => item.token == rejectedToken,
            )) {
          discardNativeAttachmentTokens([rejectedToken]);
        }
        if (attachment == null)
          throw PlatformException(code: 'invalid', message: '无法读取附件信息，请重新选择文件');
      }
    } on PlatformException catch (e) {
      if (mounted &&
          started == operation &&
          instance == workspaceInstance &&
          workspaceOpen) {
        setState(() => workspaceError = e.message ?? '无法添加附件');
      }
    }
  }

  Future<void> removeWorkspaceAttachment(String attachmentToken) async {
    if (workspaceSaving || workspaceStaged) return;
    final started = operation, instance = workspaceInstance;
    try {
      final current = token;
      final session = BridgeUnlockState.parse(current);
      if (session == null) return;
      await workspace_bridge.discardWorkspaceAttachmentTokens(
        session,
        [attachmentToken],
        isCurrent: () =>
            mounted &&
            started == operation &&
            identical(current, token) &&
            draftLifecycleController.accepts(instance),
      );
      if (!mounted ||
          started != operation ||
          !draftLifecycleController.accepts(instance))
        return;
      draftAttachmentsController.remove(instance, attachmentToken);
    } on PlatformException catch (e) {
      if (mounted &&
          started == operation &&
          draftLifecycleController.accepts(instance)) {
        setState(() => workspaceError = e.message ?? '无法移除暂存附件，请重试');
      }
    }
  }

  Future<void> filterByTag() async {
    final controller = TextEditingController(text: tagFilter ?? '');
    final tag = await showDialog<String>(
      context: context,
      builder: (dialog) => AlertDialog(
        key: const Key('tag-filter-dialog'),
        title: const Text('按标签筛选'),
        content: TextField(
          key: const Key('tag-filter-input'),
          controller: controller,
          autofocus: true,
          autofillHints: null,
          enableIMEPersonalizedLearning: false,
          decoration: const InputDecoration(
            labelText: '标签',
            border: OutlineInputBorder(),
          ),
          onSubmitted: (value) => Navigator.pop(dialog, value.trim()),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog),
            child: const Text('取消'),
          ),
          FilledButton(
            key: const Key('tag-filter-apply'),
            onPressed: () => Navigator.pop(dialog, controller.text.trim()),
            child: const Text('筛选'),
          ),
        ],
      ),
    );
    Future<void>.delayed(const Duration(milliseconds: 400), controller.dispose);
    if (!mounted || tag == null) return;
    setState(() {
      tagFilter = tag.isEmpty ? null : tag;
      selectedGroup = null;
      favoritesOnly = false;
      recentOnly = false;
      filter.clear();
      clearSelection();
    });
    await page(0);
  }

  final entryMetadata = LocalEntryMetadataRepository(
    const PlatformEntryMetadataStore(coreChannel),
  );
  Future<void> loadEntryMetadata() async {
    final current = token, started = operation;
    final session = BridgeUnlockState.parse(current);
    if (session == null) return;
    bool isCurrent() =>
        mounted && started == operation && identical(current, token);
    try {
      final value = await entryMetadata.read(session, isCurrent);
      if (!isCurrent()) return;
      setState(() {
        favoriteIDs
          ..clear()
          ..addAll(value.favorites);
        recentEntryIDs = value.recent;
      });
    } on PlatformException {
      /* Optional local metadata must not block browsing. */
    }
  }

  Future<void> recordRecentEntry(String id) async {
    final current = token, started = operation;
    final session = BridgeUnlockState.parse(current);
    if (session == null) return;
    bool isCurrent() =>
        mounted && started == operation && identical(current, token);
    try {
      final value = await entryMetadata.change(session, isCurrent, record: id);
      if (isCurrent()) setState(() => recentEntryIDs = value.recent);
    } on PlatformException {
      /* Optional recent metadata. */
    }
  }

  Future<void> toggleFavorite(String id) async {
    final current = token, started = operation;
    final session = BridgeUnlockState.parse(current);
    if (session == null || busy) return;
    bool isCurrent() =>
        mounted && started == operation && identical(current, token);
    try {
      final value = await entryMetadata.change(session, isCurrent, toggle: id);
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

  Future<void> setBatchFavorites(bool favorited) async {
    if (token == null ||
        busy ||
        !batchSelecting ||
        recycledGroup ||
        batchIDs.isEmpty)
      return;
    final ids = batchIDs.toList();
    if (ids.any((id) => !entries.any((entry) => entry['id'] == id))) return;
    final started = operation, current = token;
    final session = BridgeUnlockState.parse(current);
    if (session == null) return;
    bool isCurrent() =>
        mounted && started == operation && identical(current, token);
    setState(() => busy = true);
    try {
      final value = await entryMetadata.change(
        session,
        isCurrent,
        favoriteIDs: ids,
        favorited: favorited,
      );
      if (!isCurrent()) return;
      setState(() {
        favoriteIDs
          ..clear()
          ..addAll(value.favorites);
      });
      if (favoritesOnly) await page(0);
      if (!mounted || started != operation) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            favorited ? '已收藏 ${ids.length} 个条目' : '已取消收藏 ${ids.length} 个条目',
          ),
        ),
      );
    } on PlatformException catch (e) {
      if (mounted && started == operation) setState(() => failure(e));
    } finally {
      if (mounted && started == operation) setState(() => busy = false);
    }
  }

  Future<void> restoreNavigationLocation(int started) async {
    final session = token;
    if (session == null || started != operation) return;
    try {
      final location = await coreChannel.invokeMapMethod<String, dynamic>(
        'navigationLocation',
        session,
      );
      if (!mounted || started != operation || location == null) return;
      final section = location['section'];
      final group = location['group'];
      if (section == 'group' && group is String) {
        // Group pages remain Rust projections. Find the saved UUID in the
        // current tree before applying it; deleted groups fall back to All.
        while (!groups.any((item) => item['id'] == group) &&
            groups.length < groupTotal) {
          final previous = groups.length;
          await loadGroups(more: true);
          if (!mounted || started != operation) return;
          if (groups.length <= previous) break;
        }
      }
      if (!mounted || started != operation) return;
      setState(() {
        selectedGroup =
            section == 'group' &&
                group is String &&
                groups.any((item) => item['id'] == group)
            ? group
            : null;
        favoritesOnly = section == 'favorites';
        recentOnly = section == 'recent';
      });
    } on PlatformException {
      // Optional presentation metadata must never block authentication.
    }
  }

  Future<void> rememberNavigationLocation(Map<String, dynamic> session) async {
    try {
      await coreChannel.invokeMethod<void>('rememberNavigation', {
        ...session,
        'location': {
          'section': selectedGroup != null
              ? 'group'
              : favoritesOnly
              ? 'favorites'
              : recentOnly
              ? 'recent'
              : 'all',
          if (selectedGroup != null) 'group': selectedGroup,
        },
      });
    } on PlatformException {
      // Browsing remains available when optional local metadata cannot be saved.
    }
  }

  Future<void> page(int next, {int? started, bool retryChanged = true}) async {
    if (!mounted) return;
    final generation = started ?? operation,
        current = token,
        request = ++searchRequest,
        query = filter.text;
    final session = ref.read(windowSessionProvider).session;
    if (current == null || session == null) return;
    if (generation != operation) return;
    unawaited(rememberNavigationLocation(current));
    unawaited(refreshStructuralHistory());
    setState(() {
      loadingFilteredEntries = true;
      entryListError = null;
      entries = [];
      batchSelecting = false;
      batchIDs.clear();
      batchAnchorID = null;
    });
    try {
      {
        final recentOrder = List<String>.of(recentEntryIDs);
        final wanted = recentOnly ? recentOrder.toSet() : favoritesOnly ? favoriteIDs.toSet() : null;
        int? scanRevision, scanTotal;
        final seen = <String>{};
        final matches = <Map<String, dynamic>>[];
        var scanned = 0;
        var sourceTotal = 0;
        if (wanted == null || wanted.isNotEmpty) {
          do {
            final projection = await readEntryPage(
              session,
              scanned,
              query: query,
              tag: favoritesOnly || recentOnly ? null : tagFilter,
              group: favoritesOnly || recentOnly ? null : selectedGroup,
            );
            if (!mounted ||
                generation != operation ||
                request != searchRequest ||
                token?['epoch'] != current['epoch'])
              return;
            if (projection.epoch != current['epoch']) return;
            if (projection.revision == null ||
                (scanRevision != null && scanRevision != projection.revision) ||
                (scanTotal != null && scanTotal != projection.total)) {
              throw PlatformException(
                code: 'core_10',
                message: '条目列表已改变，请重试加载',
              );
            }
            scanRevision = projection.revision;
            scanTotal = projection.total;
            sourceTotal = projection.total;
            if (sourceTotal > 50000) throw PlatformException(code: 'list_limit', message: '条目较多，请先缩小搜索或分组范围');
            for (final entry in projection.entries) {
              if (!seen.add(entry['id'] as String)) {
                throw PlatformException(
                  code: 'core_10',
                  message: '条目列表已改变，请重试加载',
                );
              }
              if (wanted == null || wanted.contains(entry['id'])) matches.add(entry);
            }
            if (projection.entries.isEmpty) break;
            scanned += projection.entries.length;
          } while (scanned < sourceTotal && (wanted == null || matches.length < wanted.length));
        }
        orderEntries(matches, entryOrder, orderDescending, recentOrder);
        if (!mounted || generation != operation || request != searchRequest)
          return;
        setState(() {
          displayedRecentOrder = recentOrder;
          entries = matches.skip(next).take(100).toList();
          total = matches.length;
          offset = next;
          batchSelecting = false;
          batchIDs.clear();
          batchAnchorID = null;
          clearSelection();
        });
        return;
      }
    } on PlatformException catch (e) {
      if (mounted &&
          generation == operation &&
          request == searchRequest &&
          retryChanged &&
          (e.code == 'core_10' || e.code == 'conflict')) {
        await page(0, started: generation, retryChanged: false);
        return;
      }
      if (mounted && generation == operation && request == searchRequest)
        setState(() {
          entries = [];
          total = 0;
          offset = 0;
          batchSelecting = false;
          batchIDs.clear();
          batchAnchorID = null;
          clearSelection();
          presentationFailureGeneration++;
          savedContentReloadAvailable = false;
          entryListError = e.message ?? '暂时无法加载条目，请重试。';
        });
    } finally {
      if (mounted &&
          generation == operation &&
          request == searchRequest &&
          loadingFilteredEntries) {
        setState(() => loadingFilteredEntries = false);
      }
    }
  }

  void searchChanged(String _) {
    searchTimer?.cancel();
    if (tagFilter != null) tagFilter = null;
    searchRequest++;
    setState(() {
      entries = [];
      total = 0;
      loadingFilteredEntries = true;
      entryListError = null;
      clearSelection();
    });
    searchTimer = Timer(
      const Duration(milliseconds: 250),
      () => unawaited(page(0)),
    );
  }

  Future<void> selectRefreshedEntry(String? id) async {
    if (id == null) return;
    final refreshed = entries.where((entry) => entry['id'] == id).firstOrNull;
    await selectEntry(refreshed ?? {'id': id});
  }

  void moveSelectionBy(int delta) {
    if (token == null || busy || editing || batchSelecting || entries.isEmpty)
      return;
    final focused = FocusManager.instance.primaryFocus?.context?.widget;
    if (focused is EditableText) return;
    final index = entries.indexWhere((entry) => entry['id'] == selected);
    final next = index < 0
        ? (delta > 0 ? 0 : entries.length - 1)
        : (index + delta).clamp(0, entries.length - 1);
    if (next == index) return;
    unawaited(selectEntry(entries[next]));
  }

  Future<void> selectEntry(Map<String, dynamic> entry) async {
    final current = token, generation = operation;
    final session = BridgeUnlockState.parse(current);
    if (current == null || session == null) return;
    setState(() {
      clearSelection();
      selected = entry['id'] as String;
      selectedTitle = entry['title'] as String?;
      selectedUsername = entry['username'] as String?;
      loadingDetail = true;
      error = null;
      navigationController.showContent(
        NavigationPane.detail,
        MediaQuery.sizeOf(context).width,
      );
    });
    final request = selectionRequest, id = entry['id'] as String;
    try {
      final detail = await readEntryDetail(session, id);
      if (!mounted ||
          generation != operation ||
          request != selectionRequest ||
          token != current)
        return;
      final loaded = <Map<String, dynamic>>[
        for (final field in detail.fields)
          {
            'name': field.name,
            'protected': field.protected,
            'empty': field.empty,
          },
      ];
      String? publicURL;
      if (loaded.any(
        (field) =>
            field['name'] == 'URL' &&
            field['protected'] != true &&
            field['empty'] != true,
      )) {
        publicURL = await field_bridge.readEntryField(
          session,
          id,
          'URL',
          detail.revision.toInt(),
          isCurrent: () =>
              mounted &&
              generation == operation &&
              request == selectionRequest &&
              identical(current, token),
        );
        if (!mounted ||
            generation != operation ||
            request != selectionRequest ||
            !identical(current, token))
          return;
      }
      final typedIcon = detail.icon;
      final Map<String, dynamic>? icon = typedIcon == null
          ? null
          : switch (typedIcon.kind) {
              BridgeEntryIconKind.builtIn => {
                'kind': 'built_in',
                'index': typedIcon.index,
              },
              BridgeEntryIconKind.customPng => {
                'kind': 'custom_png',
                'base64': typedIcon.base64,
              },
            };
      Uint8List? iconBytes;
      final source = icon?['base64'];
      if (icon?['kind'] == 'custom_png' &&
          source is String &&
          source.isNotEmpty &&
          source.length <= 176 * 1024) {
        try {
          iconBytes = base64Decode(source);
        } on FormatException {
          // A damaged icon must not hide the rest of the selected entry.
        }
      }
      setState(() {
        fields = loaded;
        selectedURL = publicURL;
        detailRevision = detail.revision.toInt();
        final location = detail.location;
        selectedRecycled = location?.recycled == true;
        selectedEntryGroup = location?.group;
        selectedEntryGroupName = location?.name;
        selectedIcon = icon;
        selectedIconBytes = iconBytes;
        selectedTags = detail.tags;
        selectedInheritedTags = detail.inheritedTags;
      });
      unawaited(recordRecentEntry(id));
      if (!selectedRecycled && loaded.any((field) => field['name'] == 'otp')) {
        unawaited(loadTotp());
      }
    } on PlatformException catch (e) {
      if (mounted && generation == operation && request == selectionRequest)
        setState(() {
          presentationFailureGeneration++;
          savedContentReloadAvailable = false;
          detailError = e.message ?? '暂时无法加载条目详情，请重试。';
        });
    } finally {
      if (mounted && generation == operation && request == selectionRequest)
        setState(() {
          loadingDetail = false;
        });
    }
  }

  int get totpUnixNow => clock.now().millisecondsSinceEpoch ~/ 1000;

  Future<void> loadTotp({bool retryExpired = true}) async {
    final current = token,
        id = selected,
        started = operation,
        revision = detailRevision;
    final session = BridgeUnlockState.parse(current);
    if (session == null || id == null || revision == null || selectedRecycled)
      return;
    final request = selectionRequest, generation = ++totpRequest;
    bool valid() =>
        mounted &&
        started == operation &&
        identical(current, token) &&
        id == selected &&
        request == selectionRequest &&
        generation == totpRequest &&
        detailRevision == revision;
    totpTimer?.cancel();
    setState(() {
      totp = null;
      totpError = null;
      totpCopyFailed = false;
      totpRemaining = 0;
    });
    try {
      final value = await totp_bridge.readEntryTotp(
        session,
        id,
        revision,
        isCurrent: valid,
      );
      if (!valid()) return;
      final now = totpUnixNow;
      setState(() {
        totp = value?.validAt(now) == true ? value : null;
        totpRemaining = totp?.remainingAt(now) ?? 0;
      });
      if (totp == null) {
        if (value != null && retryExpired)
          unawaited(loadTotp(retryExpired: false));
        return;
      }
      totpTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
        if (!valid() || totp == null) {
          timer.cancel();
          return;
        }
        final now = totpUnixNow;
        final remaining = totp!.remainingAt(now);
        if (!totp!.validAt(now)) {
          timer.cancel();
          setState(() {
            totp = null;
            totpRemaining = 0;
          });
          unawaited(loadTotp());
        } else {
          setState(() => totpRemaining = remaining);
        }
      });
    } on PlatformException {
      // An absent or invalid optional OTP must not hide the entry itself.
      if (valid())
        setState(() {
          totp = null;
          totpRemaining = 0;
          totpCopyFailed = false;
          totpError = '暂时无法加载验证码。';
        });
    }
  }

  Future<void> copyTotp() async {
    final current = token,
        id = selected,
        started = operation,
        request = selectionRequest,
        revision = detailRevision;
    final session = BridgeUnlockState.parse(current);
    if (session == null ||
        id == null ||
        revision == null ||
        selectedRecycled ||
        copyingTotp ||
        busy ||
        editing ||
        totp?.validAt(totpUnixNow) != true)
      return;
    bool valid() =>
        mounted &&
        started == operation &&
        identical(current, token) &&
        id == selected &&
        request == selectionRequest &&
        detailRevision == revision;
    setState(() {
      copyingTotp = true;
      totpError = null;
      totpCopyFailed = false;
    });
    try {
      // Re-read at the gesture: a delayed timer or a resumed window cannot copy
      // the code from a previous period. Clipboard ownership remains Native.
      final fresh = await totp_bridge.readEntryTotp(
        session,
        id,
        revision,
        isCurrent: valid,
      );
      if (!valid()) return;
      if (fresh == null || !fresh.validAt(totpUnixNow)) {
        setState(() {
          totp = null;
          totpRemaining = 0;
        });
        unawaited(loadTotp());
        return;
      }
      final copied = await protectedClipboard.copy(
        fresh.code,
        notBeforeUnixSeconds: fresh.periodStart,
        notAfterUnixSeconds: fresh.validUntil,
      );
      if (!valid() || !fresh.validAt(totpUnixNow)) return;
      if (!copied) {
        setState(() {
          totpCopyFailed = true;
          totpError = '未能复制验证码，请重试。';
        });
      }
      if (copied)
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('已复制验证码，将自动清除'),
            duration: Duration(seconds: 2),
          ),
        );
    } on PlatformException {
      if (valid())
        setState(() {
          totpCopyFailed = true;
          totpError = '暂时无法复制验证码，请重试。';
        });
    } finally {
      if (valid()) setState(() => copyingTotp = false);
    }
  }

  Future<void> openWebsite() async {
    final current = token, id = selected, revision = detailRevision;
    final session = BridgeUnlockState.parse(current);
    if (current == null ||
        session == null ||
        id == null ||
        revision == null ||
        busy ||
        editing ||
        leaving ||
        openingURL)
      return;
    final started = operation, request = selectionRequest;
    setState(() => openingURL = true);
    try {
      bool isCurrent() =>
          mounted &&
          started == operation &&
          request == selectionRequest &&
          identical(token, current) &&
          selected == id &&
          detailRevision == revision;
      final launchToken = await website_bridge.prepareWebsite(
        session,
        id,
        revision,
        isCurrent: isCurrent,
      );
      if (!isCurrent()) return;
      await coreChannel.invokeMethod<bool>('openPreparedWebsite', {
        'handle': session.handle,
        'epoch': session.epoch,
        'launchToken': launchToken,
      });
    } on PlatformException catch (e) {
      if (mounted && started == operation && request == selectionRequest)
        setState(() => failure(e));
    } finally {
      if (mounted && started == operation && request == selectionRequest)
        setState(() => openingURL = false);
    }
  }

  Future<void> fieldAction(String field, {bool copy = false}) async {
    final current = token,
        id = selected,
        generation = operation,
        request = selectionRequest,
        revision = detailRevision;
    final session = BridgeUnlockState.parse(current);
    if (session == null || id == null || revision == null) return;
    final fieldRequest = copy
        ? ++fieldCopyRequest
        : (fieldRequests[field] ?? 0) + 1;
    if (!copy) fieldRequests[field] = fieldRequest;
    bool valid() =>
        mounted &&
        generation == operation &&
        request == selectionRequest &&
        identical(current, token) &&
        selected == id &&
        detailRevision == revision &&
        (copy
            ? fieldCopyRequest == fieldRequest
            : fieldRequests[field] == fieldRequest);
    if (!copy && revealed.containsKey(field)) {
      setState(() {
        revealed.remove(field);
        revealTimers.remove(field)?.cancel();
      });
      return;
    }
    final clipboardRevision = protectedClipboard.revision;
    String? clipboardContext;
    if (copy) {
      clipboardContext = await protectedClipboard.contextForInput();
      if (!valid() ||
          clipboardContext == null ||
          clipboardRevision != protectedClipboard.revision ||
          !protectedClipboard.accepts(clipboardContext))
        return;
    }
    bool clipboardCurrent() =>
        clipboardRevision == protectedClipboard.revision &&
        protectedClipboard.accepts(clipboardContext);
    try {
      final value = await field_bridge.readEntryField(
        session,
        id,
        field,
        revision,
        isCurrent: valid,
      );
      if (!valid()) return;
      if (copy) {
        if (!clipboardCurrent()) return;
        final copied = await protectedClipboard.copy(value);
        if (valid() && clipboardCurrent() && copied)
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('已复制，将自动清除'),
              duration: Duration(seconds: 2),
            ),
          );
        return;
      }
      setState(() => revealed[field] = value);
      revealTimers.remove(field)?.cancel();
      revealTimers[field] = Timer(const Duration(seconds: 30), () {
        if (valid())
          setState(() {
            revealed.remove(field);
            revealTimers.remove(field);
          });
      });
    } on PlatformException catch (e) {
      if (valid()) setState(() => failure(e));
    }
  }

  void retireToAuthentication() {
    final currentName = name, selection = sourceSelection;
    final currentDisplayName = vaultName?.isNotEmpty == true
        ? vaultName
        : lockedVaultName;
    dismissEditor();
    sessionController.advance();
    setState(() {
      clearView();
      name = currentName;
      lockedVaultName = currentDisplayName;
      sourceSelection = selection;
      busy = false;
      error = null;
    });
  }

  Future<void> lock() async {
    retireToAuthentication();
    final started = operation;
    try {
      await coreChannel.invokeMethod<void>('lock');
      await refreshLockedRecovery();
    } on PlatformException catch (e) {
      if (mounted && started == operation) setState(() => failure(e));
    }
  }

  Future<void> refreshLockedRecovery({bool requireResult = false}) async {
    final selection = sourceSelection, started = operation;
    if (selection == null || token != null || recovery == 4) return;
    bool isCurrent() =>
        mounted &&
        started == operation &&
        sourceSelection == selection &&
        token == null;
    try {
      final disposition = await recovery_state.readRecoveryState(
        selection: selection,
        isCurrent: isCurrent,
      );
      if (isCurrent()) {
        setState(() => recovery = disposition);
      }
    } on PlatformException catch (e) {
      if (requireResult) rethrow;
      if (isCurrent()) {
        setState(() => failure(e));
      }
    }
  }

  void dismissEditor() {
    dismissSettingsDialogs();
    releaseUndoTextFocus();
    dismissBackupDialogs();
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
    workspaceRestoring = false;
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
      final state = await readSaveState(session, isCurrent: valid);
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
    if (current == null ||
        id == null ||
        busy ||
        editing ||
        leaving ||
        selectedRecycled ||
        token?['editable'] != true)
      return;
    final selectionStamp = selectionRequest;
    bool valid() =>
        mounted &&
        started == operation &&
        identical(current, token) &&
        selected == id &&
        selectionRequest == selectionStamp;
    if (!await mayLeave() || !valid()) return;
    if (!authorized) {
      await authorize();
      if (!valid() || !authorized) return;
    }
    if (!await prepareWorkspaceRevision(
      current,
      started,
      observed: detailRevision,
    ))
      return;
    if (!valid()) return;
    final instance = draftLifecycleController.begin(creating: false);
    final metadata = List<Map<String, dynamic>>.from(fields);
    setState(() {
      editing = true;
      workspaceError = null;
      draftAttachmentsController.begin(instance);
    });
    final loaded = <EntryDraftField>[];
    try {
      for (final field in metadata) {
        final fieldName = field['name'] as String;
        final value = await field_bridge.readEntryField(
          BridgeUnlockState.parse(current)!,
          id,
          fieldName,
          workspaceBaseRevision!,
          isCurrent: () =>
              mounted &&
              started == operation &&
              identical(current, token) &&
              draftLifecycleController.accepts(instance),
        );
        if (!mounted ||
            started != operation ||
            !draftLifecycleController.accepts(instance))
          return;
        loaded.add(
          EntryDraftField(fieldName, field['protected'] == true, value),
        );
      }
      final session = BridgeUnlockState.parse(current)!;
      final attachmentData = await attachment_bridge.readEntryAttachments(
        session,
        id,
        workspaceBaseRevision!,
        0,
        isCurrent: () =>
            mounted &&
            started == operation &&
            identical(current, token) &&
            draftLifecycleController.accepts(instance),
      );
      if (!mounted ||
          started != operation ||
          !draftLifecycleController.accepts(instance))
        return;
      setState(() {
        final existing = <DraftAttachment>[];
        for (final item in attachmentData.attachments) {
          existing.add(
            DraftAttachment(name: item.name, bytes: item.bytes.toInt()),
          );
        }
        workspaceAttachmentTotal = attachmentData.total.toInt();
        draftAttachmentsController.load(instance, existing);
        workspaceFields = loaded;
        workspaceGroup = selectedEntryGroup;
        workspaceInitialGroup = selectedEntryGroup;
        workspaceTags = List.of(selectedTags);
        workspaceInitialTags = List.of(selectedTags);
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
    } finally {
      if (!identical(workspaceFields, loaded)) {
        for (final field in loaded) {
          field.dispose();
        }
      }
    }
  }

  Future<void> loadMoreWorkspaceAttachments() async {
    final current = token,
        id = selected,
        started = operation,
        instance = workspaceInstance,
        revision = workspaceBaseRevision;
    final session = BridgeUnlockState.parse(current);
    if (session == null ||
        id == null ||
        revision == null ||
        workspaceCreating ||
        workspaceSaving ||
        workspaceStaged ||
        workspaceSubmissionBlocked ||
        loadingMoreWorkspaceAttachments)
      return;
    final offset = draftAttachments.existing.length;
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
      final page = await attachment_bridge.readEntryAttachments(
        session,
        id,
        revision,
        offset,
        isCurrent: valid,
      );
      if (!valid()) return;
      if (page.total.toInt() != workspaceAttachmentTotal ||
          page.attachments.any(
            (item) => draftAttachments.existing.any(
              (existing) => existing.name == item.name,
            ),
          ))
        throw PlatformException(
          code: 'core_10',
          message: '附件列表已改变，请关闭后重新打开编辑器',
        );
      draftAttachmentsController.load(instance, [
        ...draftAttachments.existing,
        for (final item in page.attachments)
          DraftAttachment(name: item.name, bytes: item.bytes.toInt()),
      ]);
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
    if (token?['editable'] != true ||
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
      workspaceFields = [
        ...workspaceTemplate.fields.map((field) => EntryDraftField(field.name, field.protected, '')),
        EntryDraftField(entryTypeField, false, workspaceTemplate.name, isNew: true),
      ];
      workspaceGroup = selectedGroup;
      workspaceInitialGroup = selectedGroup;
      workspaceTags = [];
      workspaceInitialTags = [];
      workspaceError = null;
      editing = true;
      _resetWorkspaceHistory();
    });
  }

  Future<void> selectWorkspaceTemplate(EntryTemplate choice) async {
    if (!workspaceOpen ||
        !workspaceCreating ||
        workspaceSaving ||
        workspaceStaged ||
        choice == workspaceTemplate)
      return;
    final started = operation, instance = workspaceInstance;
    if (workspaceFields.any((field) => field.changed)) {
      final confirmed = await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (dialog) {
          editorContext = dialog;
          return AlertDialog(
            title: const Text('切换模板？'),
            content: const Text('当前草稿中的输入会被丢弃。'),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialog, false),
                child: const Text('继续编辑'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(dialog, true),
                child: const Text('切换模板'),
              ),
            ],
          );
        },
      );
      editorContext = null;
      if (!mounted ||
          started != operation ||
          !draftLifecycleController.accepts(instance) ||
          confirmed != true)
        return;
    }
    if (!workspaceOpen || !workspaceCreating || workspaceSaving) return;
    final retired = workspaceFields;
    _pushWorkspaceDraft();
    setState(() {
      workspaceTemplate = choice;
      workspaceFields = [
        ...choice.fields.map((field) => EntryDraftField(field.name, field.protected, '')),
        EntryDraftField(entryTypeField, false, choice.name, isNew: true),
      ];
    });
    _pushWorkspaceDraft();
    for (final field in retired) {
      field.controller.clear();
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      for (final field in retired) {
        field.dispose();
      }
    });
  }

  Future<void> chooseWorkspaceGroup() async {
    final started = operation, instance = workspaceInstance;
    if (!workspaceOpen || workspaceSaving || workspaceStaged) return;
    String? destination = workspaceGroup;
    String? dialogError;
    String pathFor(Map<String, dynamic> group) =>
        groupChoiceLabel(group, groups);

    final accepted = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (dialog) {
        editorContext = dialog;
        return StatefulBuilder(
          builder: (dialog, update) => AlertDialog(
            title: const Text('选择分组'),
            content: SizedBox(
              width: 440,
              height: 360,
              child: Column(
                children: [
                  Expanded(
                    child: ListView(
                      children: [
                        ListTile(
                          key: const Key('workspace-group-root'),
                          title: const Text('密码库根目录'),
                          leading: const Icon(Icons.folder_outlined),
                          selected: destination == null,
                          trailing: destination == null
                              ? const Icon(Icons.check)
                              : null,
                          onTap: () => update(() => destination = null),
                        ),
                        for (final group in groups)
                          if (group['parent'] != null &&
                              group['recycled'] != true &&
                              group['recycle_bin'] != true)
                            Tooltip(
                              message: pathFor(group),
                              child: ListTile(
                                key: Key('workspace-group-${group['id']}'),
                                title: Text(
                                  group['name'] as String,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                subtitle: Text(
                                  pathFor(group),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                leading: const Icon(Icons.folder_outlined),
                                selected: destination == group['id'],
                                trailing: destination == group['id']
                                    ? const Icon(Icons.check)
                                    : null,
                                onTap: () => update(
                                  () => destination = group['id'] as String,
                                ),
                              ),
                            ),
                        if (groups.length < groupTotal)
                          TextButton(
                            onPressed: () async {
                              final before = groups.length;
                              await loadGroups(more: true);
                              if (dialog.mounted && started == operation) {
                                update(() {
                                  if (groups.length == before) {
                                    dialogError = '无法加载更多分组，请重试';
                                  } else {
                                    dialogError = null;
                                  }
                                });
                              }
                            },
                            child: const Text('更多分组'),
                          ),
                      ],
                    ),
                  ),
                  if (dialogError != null)
                    Text(
                      dialogError!,
                      style: TextStyle(
                        color: Theme.of(dialog).colorScheme.error,
                      ),
                    ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialog, false),
                child: const Text('取消'),
              ),
              FilledButton(
                key: const Key('workspace-group-apply'),
                onPressed: () => Navigator.pop(dialog, true),
                child: const Text('选择'),
              ),
            ],
          ),
        );
      },
    );
    editorContext = null;
    if (accepted == true &&
        mounted &&
        started == operation &&
        draftLifecycleController.accepts(instance)) {
      setState(() => workspaceGroup = destination);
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

  Future<void> addWorkspaceTotp() async {
    if (!workspaceOpen ||
        workspaceSaving ||
        workspaceStaged ||
        workspaceFields.any((field) => field.name == 'otp' && !field.removed)) {
      return;
    }
    final started = operation, instance = workspaceInstance;
    final uri = await showDialog<String>(
      context: context,
      builder: (dialog) {
        editorContext = dialog;
        return TotpSetupDialog(
          inspect: totp_bridge.inspectTotpUri,
          readQrImage: defaultTargetPlatform == TargetPlatform.macOS
              ? () => coreChannel.invokeMethod<String>('selectTotpQrImage')
              : null,
          pasteQrImage: defaultTargetPlatform == TargetPlatform.macOS
              ? () => coreChannel.invokeMethod<String>('pasteTotpQrImage')
              : null,
        );
      },
    );
    editorContext = null;
    if (!mounted ||
        started != operation ||
        !draftLifecycleController.accepts(instance) ||
        uri == null ||
        workspaceSaving ||
        workspaceStaged ||
        workspaceSubmissionBlocked ||
        workspaceFields.any((field) => field.name == 'otp' && !field.removed))
      return;
    final removedIndex = workspaceFields.indexWhere(
      (field) => field.name == 'otp' && field.removed,
    );
    EntryDraftField? retired;
    setState(() {
      if (removedIndex >= 0) {
        retired = workspaceFields[removedIndex];
        workspaceFields[removedIndex] = EntryDraftField(
          'otp',
          true,
          uri,
          original: retired!.original,
          originalProtected: retired!.originalProtected,
          isNew: retired!.isNew,
        );
      } else {
        workspaceFields.add(EntryDraftField('otp', true, uri, isNew: true));
      }
    });
    if (retired != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => retired!.dispose());
    }
    recordWorkspaceChange(immediate: true);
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

  Future<bool> _validateTotp(String uri) => totp_bridge.validateTotpUri(uri);

  WorkspaceDraft _snapshotWorkspace() {
    // Controllers buffer platform input; publish immutable values before any
    // history or save operation consumes the current form.
    draftFormController.update(
      fields: [
        for (final field in workspaceFields)
          DraftFieldState(
            name: field.name,
            protected: field.protected,
            originalProtected: field.originalProtected,
            originalName: field.originalName,
            value: field.controller.text,
            original: field.original,
            removed: field.removed,
            isNew: field.isNew,
          ),
      ],
    );
    return draftForm.snapshot;
  }

  void _resetWorkspaceHistory() {
    draftHistoryController.reset(_snapshotWorkspace());
    workspaceRestoring = false;
  }

  void _pushWorkspaceDraft() {
    if (!workspaceOpen || workspaceRestoring) return;
    draftHistoryController.flush(_snapshotWorkspace());
  }

  void recordWorkspaceChange({bool immediate = false}) {
    if (!workspaceOpen || workspaceRestoring || workspaceSaving) return;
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
    final retired = workspaceFields;
    workspaceRestoring = true;
    setState(() {
      workspaceFields = [
        for (final field in draft.fields)
          EntryDraftField(
            field.name,
            field.protected,
            field.value,
            original: field.original,
            originalProtected: field.originalProtected,
            originalName: field.originalName,
            isNew: field.isNew,
          )..removed = field.removed,
      ];
      workspaceGroup = draft.group;
      workspaceTemplate = draft.template;
      workspaceTags = List.of(draft.tags);
      workspaceError = null;
      draftFormController.update(fields: draft.fields);
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      for (final field in retired) {
        field.dispose();
      }
      workspaceRestoring = false;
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

  Future<void> closeEntryWorkspace() async {
    if (!workspaceOpen || workspaceSaving) return;
    final started = operation, instance = workspaceInstance;
    if (!workspaceStaged && !workspaceSubmissionBlocked && hasWorkspaceEdits) {
      final discard = await showDialog<bool>(
        context: context,
        builder: (dialog) {
          editorContext = dialog;
          return AlertDialog(
            title: const Text('放弃未保存的草稿？'),
            content: const Text('输入的修改尚未写入密码库。'),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialog, false),
                child: const Text('继续编辑'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(dialog, true),
                child: const Text('放弃草稿'),
              ),
            ],
          );
        },
      );
      editorContext = null;
      if (!mounted ||
          started != operation ||
          !draftLifecycleController.accepts(instance) ||
          discard != true)
        return;
    }
    final showStagedCreation = workspaceCreating && workspaceStaged;
    setState(() {
      retireWorkspace();
      editing = false;
    });
    if (showStagedCreation && mounted && started == operation) {
      await loadGroups();
      if (mounted && started == operation) await page(0);
    }
  }

  Future<void> saveEntryWorkspace() async {
    final current = token,
        id = selected,
        started = operation,
        instance = workspaceInstance;
    if (!workspaceOpen ||
        workspaceSaving ||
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
      final session = BridgeUnlockState.parse(current);
      final expected = workspaceBaseRevision;
      if (session == null || expected == null)
        throw PlatformException(code: 'core_1', message: '编辑状态已失效，请重新打开编辑器');
      bool valid() =>
          mounted &&
          started == operation &&
          draftLifecycleController.accepts(instance) &&
          identical(current, token);
      final result = await const DraftSaveCoordinator().run(
        submission: submission,
        receipt: workspaceReceipt,
        isCurrent: valid,
        validateTotp: _validateTotp,
        accept: (draft) async {
          if (kDebugMode) debugPrint('[save] stage=accept begin');
          final accepted = await workspace_bridge.commitEntryWorkspace(
            session,
            expected,
            draft,
            isCurrent: valid,
          );
          if (kDebugMode) debugPrint('[save] stage=accept completed');
          workspaceAcceptedEntryId = accepted.entryId;
          return accepted.revision;
        },
        onAccepted: (_) => setState(() {
          pendingStructuralUndo = null;
          pendingCredentialSave = null;
          pendingCredentialSession = null;
          pendingWorkspaceSave = workspaceReceipt;
          pendingWorkspaceSession = current;
          draftLifecycleController.markStaged(instance);
          draftAttachmentsController.accepted(instance);
          dirty = true;
        }),
        save: (revision) async {
          await saveCurrentSession(
            session,
            expectedRevision: revision,
            isCurrent: valid,
          );
        },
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
      pendingWorkspaceSave = null;
      pendingWorkspaceSession = null;
      setState(() {
        draftAttachmentsController.saved(instance);
        retireWorkspace();
        editing = false;
        dirty = false;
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
      if (workspaceReceipt.pendingRevision == null &&
          ['workspace_unconfirmed', 'core_14', 'core_15'].contains(e.code)) {
        setState(() {
          draftLifecycleController.saveFailed(instance);
          workspaceSubmissionBlocked = true;
          workspaceError = '无法确认提交结果，请关闭后重新打开密码库核对';
        });
        return;
      }
      if (e.code == 'core_10' && workspaceStaged) {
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
          workspaceError = workspaceStaged
              ? ['core_15', 'save_unconfirmed'].contains(e.code)
                    ? '修改已保留，但无法确认是否完成保存，请重试保存'
                    : '修改已保留，但尚未写入密码库。${e.message ?? '请重试保存'}'
              : e.message ?? '无法保留修改，请重试';
        });
      }
    }
  }

  Future<void> refreshEditingState() async {
    final current = token, started = operation;
    final session = BridgeUnlockState.parse(current);
    if (session == null) return;
    bool isCurrent() =>
        mounted && started == operation && identical(current, token);
    final state = await state_bridge.readSessionWriteState(
      session,
      isCurrent: isCurrent,
    );
    if (isCurrent())
      setState(() {
        dirty = state.dirty;
        authorized = state.canSave && !state.needsRecovery;
      });
  }

  Future<Map<String, dynamic>?> invokeSessionCommand(
    Map<String, dynamic> current,
    String method,
    Map<String, dynamic> arguments,
  ) async {
    if (method == 'save' || method == 'mutate') requireConfirmedMutationState();
    if (method == 'save')
      return saveBoundSession(
        current,
        expectedRevision: arguments['expectedRevision'] as int?,
      );
    if (method == 'mutate') {
      final started = operation;
      final session = BridgeUnlockState.parse(current);
      final raw = arguments['mutation'];
      if (session == null || raw is! String)
        throw PlatformException(code: 'core_1', message: '修改参数无效，请重新打开后重试');
      final Object? decoded;
      try {
        decoded = jsonDecode(raw);
      } catch (_) {
        throw PlatformException(code: 'core_1', message: '修改参数无效，请重新打开后重试');
      }
      if (decoded is! Map<String, dynamic>)
        throw PlatformException(code: 'core_1', message: '修改参数无效，请重新打开后重试');
      final accepted = await mutateVault(
        session,
        decoded,
        isCurrent: () =>
            mounted && started == operation && identical(current, token),
      );
      if (mounted && started == operation && identical(current, token)) {
        pendingStructuralUndo = null;
        pendingCredentialSave = null;
        pendingCredentialSession = null;
        pendingWorkspaceSave = null;
        pendingWorkspaceSession = null;
      }
      return accepted;
    }
    return coreChannel.invokeMapMethod<String, dynamic>(method, {
      ...current,
      ...arguments,
    });
  }

  Future<BridgeSaveState> saveCurrentSession(
    BridgeUnlockState session, {
    required bool Function() isCurrent,
    int? expectedRevision,
  }) {
    return safeSaveVault(
      session,
      expectedRevision: expectedRevision,
      isCurrent: isCurrent,
      renewAuthorization: (revision) async {
        final current = token;
        final active = BridgeUnlockState.parse(current);
        if (!isCurrent() ||
            active == null ||
            active.host != session.host ||
            active.handle != session.handle ||
            active.epoch != session.epoch ||
            active.selection != session.selection) {
          throw PlatformException(code: 'core_4', message: '保存操作已失效');
        }
        final before = await state_bridge.readSessionWriteState(
          session,
          isCurrent: isCurrent,
        );
        if (before.needsRecovery) {
          throw PlatformException(
            code: 'core_14',
            message: '上次保存尚未完成，修改仍保留，请重新打开密码库。',
          );
        }
        if (before.revision != BigInt.from(revision)) {
          throw PlatformException(code: 'core_10', message: '密码库已改变，修改仍保留。');
        }
        if (!await authorizeSelectedEditing(current)) return false;
        if (!isCurrent()) {
          throw PlatformException(code: 'core_4', message: '保存操作已失效');
        }
        final after = await state_bridge.readSessionWriteState(
          session,
          isCurrent: isCurrent,
        );
        if (after.needsRecovery) {
          throw PlatformException(
            code: 'core_14',
            message: '上次保存尚未完成，修改仍保留，请重新打开密码库。',
          );
        }
        if (after.revision != BigInt.from(revision)) {
          throw PlatformException(code: 'core_10', message: '密码库已改变，修改仍保留。');
        }
        if (isCurrent()) setState(() => authorized = after.canSave);
        return after.canSave;
      },
    );
  }

  Future<Map<String, dynamic>> saveBoundSession(
    Map<String, dynamic> current, {
    int? expectedRevision,
  }) async {
    requireConfirmedMutationState();
    final started = operation;
    final session = BridgeUnlockState.parse(current);
    if (session == null)
      throw PlatformException(code: 'core_1', message: '保存会话无效，请重新打开密码库');
    final saved = await saveCurrentSession(
      session,
      isCurrent: () =>
          mounted && started == operation && identical(current, token),
      expectedRevision:
          expectedRevision ??
          (identical(current, pendingWorkspaceSession)
              ? pendingWorkspaceSave?.pendingRevision
              : null) ??
          (identical(current, pendingCredentialSession)
              ? pendingCredentialSave?.pendingRevision
              : null) ??
          pendingStructuralUndo?.pendingRevision,
    );
    pendingStructuralUndo = null;
    if (identical(current, pendingWorkspaceSession)) {
      pendingWorkspaceSave = null;
      pendingWorkspaceSession = null;
    }
    if (identical(current, pendingCredentialSession)) {
      pendingCredentialSave = null;
      pendingCredentialSession = null;
    }
    unawaited(refreshStructuralHistory());
    return {
      'dirty': false,
      'authorized': true,
      'revision': saved.revision.toInt(),
    };
  }

  Future<void> saveSubmittedChangesForTask(
    Map<String, dynamic> current,
    int observedRevision,
    bool Function() isCurrent,
  ) async {
    requireConfirmedMutationState();
    final session = BridgeUnlockState.parse(current);
    if (session == null)
      throw PlatformException(code: 'core_4', message: '请重新解锁密码库');
    final state = await state_bridge.readSessionWriteState(
      session,
      isCurrent: isCurrent,
    );
    setState(() {
      dirty = state.dirty;
      authorized = state.canSave && !state.needsRecovery;
    });
    if (state.revision != BigInt.from(observedRevision))
      throw PlatformException(code: 'core_10', message: '条目已改变，请刷新后重试');
    if (!state.dirty) return;
    await saveBoundSession(current, expectedRevision: observedRevision);
    if (!isCurrent()) throw PlatformException(code: 'core_4', message: '操作已失效');
    setState(() => dirty = false);
  }

  Future<bool> save() async {
    if (busy || editing || token == null) return false;
    final started = operation;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await saveBoundSession(token!);
      if (!mounted || started != operation) return false;
      setState(() => dirty = false);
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

  Future<void> resolveSaveConflict(int started) async {
    recovery_discard.RecoveryDiscardRequest? discardConfirmation;
    try {
      final selection = sourceSelection;
      try {
        discardConfirmation = await recovery_discard.prepareRecoveryDiscard(
          selection: selection,
          isCurrent: () =>
              mounted && started == operation && sourceSelection == selection,
        );
      } on PlatformException {
        // Copying current accepted contents does not require a retirement confirmation.
      }
      if (!mounted ||
          started != operation ||
          sourceSelection != selection ||
          token == null)
        return;
      final choice = await showDialog<String>(
        context: context,
        barrierDismissible: false,
        builder: (context) {
          editorContext = context;
          return AlertDialog(
            title: const Text('密码库文件已改变'),
            content: Text(
              '文件可能已被其他应用修改，当前修改尚未保存。可以保留当前修改另存为新文件，或放弃当前修改并重新载入磁盘上的文件。${discardConfirmation == null ? '\n暂时无法确认要放弃的修改，请先另存，或取消后重试。' : ''}',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, 'cancel'),
                child: const Text('取消'),
              ),
              TextButton(
                onPressed: discardConfirmation == null
                    ? null
                    : () => Navigator.pop(context, 'reload'),
                child: const Text('重新载入'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, 'copy'),
                child: const Text('保留修改另存'),
              ),
            ],
          );
        },
      );
      editorContext = null;
      if (!mounted || started != operation || sourceSelection != selection)
        return;
      if (choice == 'copy') {
        setState(() {
          busy = false;
        });
        await saveAs(fromConflict: true);
      } else if (choice == 'reload' && discardConfirmation != null) {
        try {
          await discardConfirmation.execute();
          if (!mounted || started != operation || sourceSelection != selection)
            return;
          final reopened = await coreChannel.invokeMapMethod<String, dynamic>(
            'reload',
            {'selection': selection},
          );
          if (!mounted || started != operation || reopened == null) return;
          setState(() {
            clearView();
            name = reopened['name'] as String?;
            sourceSelection = reopened['selection'] as String?;
            recovery = reopened['recovery'] as int? ?? 0;
            sourceNotice = reopened['readOnlyNotice'] as String?;
          });
        } on PlatformException catch (e) {
          if (mounted && started == operation) setState(() => failure(e));
        }
      }
    } finally {
      await discardConfirmation?.close();
    }
  }

  Future<void> manualBackup() async {
    final current = token, started = operation, selection = sourceSelection;
    final session = BridgeUnlockState.parse(current);
    if (busy || editing || leaving || session == null) return;
    bool isCurrent() =>
        mounted &&
        started == operation &&
        identical(current, token) &&
        selection == sourceSelection;
    manual_backup.ManualBackupRequest? request;
    try {
      var state = await state_bridge.readSessionWriteState(
        session,
        isCurrent: isCurrent,
      );
      if (!isCurrent() || busy || editing || leaving) return;
      requireConfirmedMutationState();
      if (state.needsRecovery)
        throw PlatformException(
          code: 'backup',
          message: '暂时无法创建备份，请重新打开密码库以完成上次保存。',
        );
      setState(() {
        busy = true;
        error = null;
      });
      if (state.dirty) {
        final revision = state.revision;
        if (!state.canSave) {
          final granted = await authorizeSelectedEditing(current);
          if (!isCurrent() || !granted) return;
          state = await state_bridge.readSessionWriteState(
            session,
            isCurrent: isCurrent,
          );
          if (!isCurrent()) return;
          if (!state.canSave ||
              state.needsRecovery ||
              state.revision != revision)
            throw PlatformException(
              code: 'backup',
              message: '密码库状态已改变，修改仍保留，请稍后重试备份。',
            );
        }
        await saveBoundSession(current!, expectedRevision: revision.toInt());
        if (!isCurrent()) return;
        setState(() => dirty = false);
        state = await state_bridge.readSessionWriteState(
          session,
          isCurrent: isCurrent,
        );
        if (!isCurrent()) return;
        if (state.dirty || state.needsRecovery || state.revision != revision)
          throw PlatformException(
            code: 'backup',
            message: '修改已保存，但暂时无法创建备份，请稍后重试。',
          );
      }
      request = await manual_backup.prepareManualBackup(
        session: session,
        expectedRevision: state.revision,
        isCurrent: isCurrent,
      );
      if (request == null || !isCurrent()) return;
      var execute = true, explicitRetry = false;
      var message = '';
      while (isCurrent()) {
        if (execute) {
          try {
            final outcome = await runOutputWithReconciliation(
              run: (check) => request!.run(reconcile: check),
              reconcile: false,
              explicitRetry: explicitRetry,
              readyToCreate: (value) =>
                  value == BridgeManualBackupOutcome.readyToCreate,
              isCurrent: isCurrent,
            );
            if (!isCurrent()) return;
            if (outcome == BridgeManualBackupOutcome.created) {
              ScaffoldMessenger.of(
                context,
              ).showSnackBar(const SnackBar(content: Text('备份已保存，当前密码库保持打开。')));
              return;
            }
            message = '尚未生成备份。可以在刚才选择的位置重试保存。';
          } on PlatformException catch (e) {
            if (!isCurrent()) return;
            if (e.code != 'manual_backup_pending') rethrow;
            message = '暂时无法完成备份，可以重试保存。';
          }
          execute = false;
        }
        final choice = await showSettingsSubdialog<String>((prompt) {
          editorContext = prompt;
          return AlertDialog(
            title: const Text('保存未完成'),
            content: Text('$message\n结束备份不会删除已经保存的文件。'),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(prompt, 'end'),
                child: const Text('稍后'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(prompt, 'retry'),
                child: const Text('重试保存'),
              ),
            ],
          );
        });
        editorContext = null;
        if (!isCurrent() || choice == null || choice == 'end') return;
        try {
          if (await request.selectCheckScope()) {
            explicitRetry = true;
            execute = true;
          } else {
            message = '备份暂时无法完成，可以重试保存或稍后处理。';
          }
        } on PlatformException catch (e) {
          if (!isCurrent()) return;
          if (e.code != 'manual_backup_pending') rethrow;
          message = e.message ?? '暂时无法完成备份，请检查保存位置的连接和权限后重试。';
        }
      }
    } on PlatformException catch (e) {
      if (isCurrent()) setState(() => failure(e));
    } finally {
      editorContext = null;
      await request?.close();
      if (isCurrent()) {
        setState(() => busy = false);
        await synchronize();
      }
    }
  }

  Future<void> saveAs({bool fromConflict = false}) async {
    if (mutationBlocked) {
      setState(() => error = '无法确认上次修改结果，请关闭后重新打开密码库核对');
      return;
    }
    if (busy ||
        editing ||
        (leaving && !fromConflict) ||
        token?['editable'] != true)
      return;
    final arguments = {...token!, 'selection': sourceSelection};
    await runSessionCopy(arguments);
  }

  Future<void> runSessionCopy(
    Map<String, dynamic> arguments, {
    void Function(String selection)? onCopied,
  }) async {
    final session = BridgeUnlockState.parse(arguments), started = operation;
    if (session == null) return;
    bool isCurrent() =>
        mounted && started == operation && sourceSelection == session.selection;
    session_copy.SessionCopyRequest? request;
    setState(() {
      busy = true;
      error = null;
    });
    Future<void> openCopy() async {
      final result = await request!.openSavedCopy();
      if (!mounted || started != operation) return;
      final selection = result['selection'] as String;
      if (sourceSelection != session.selection && sourceSelection != selection)
        throw PlatformException(
          code: 'saved_not_opened',
          message: '无法确认副本位置，请重新打开密码库核对',
        );
      setState(() {
        clearView();
        name = result['name'] as String;
        sourceSelection = selection;
        recovery = result['recovery'] as int? ?? 0;
        sourceNotice = result['readOnlyNotice'] as String?;
      });
      onCopied?.call(selection);
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('副本已保存，请解锁后继续使用。')));
    }

    try {
      final state = await state_bridge.readSessionWriteState(
        session,
        isCurrent: () =>
            isCurrent() &&
            token?['handle'] == session.handle &&
            token?['epoch'] == session.epoch,
      );
      if (!isCurrent()) return;
      request = await session_copy.prepareSessionCopy(
        session: session,
        expectedRevision: state.revision,
        isCurrent: isCurrent,
      );
      if (request == null || !isCurrent()) return;
      var execute = true,
          explicitRetry = false,
          created = false,
          readyToCreate = false;
      var message = '';
      var presentationClosed = false;
      while (isCurrent()) {
        if (execute) {
          try {
            if (!created) {
              final outcome = await runOutputWithReconciliation(
                run: (check) => request!.run(reconcile: check),
                reconcile: false,
                explicitRetry: explicitRetry,
                readyToCreate: (value) =>
                    value == BridgeSessionCopyOutcome.readyToCreate,
                isCurrent: isCurrent,
              );
              if (!isCurrent()) return;
              created = outcome == BridgeSessionCopyOutcome.created;
              readyToCreate = outcome == BridgeSessionCopyOutcome.readyToCreate;
              if (readyToCreate) message = '尚未生成副本。可以在刚才选择的位置重试保存。';
            }
            if (created) {
              await finishOutputWithRetry(
                finish: () => request!.finish(
                  onClosing: () {
                    if (!presentationClosed && isCurrent()) {
                      presentationClosed = true;
                      setState(clearView);
                    }
                  },
                ),
                isCurrent: isCurrent,
              );
              if (!isCurrent()) return;
              await openCopy();
              return;
            }
          } on PlatformException catch (e) {
            // Opening transfers the platform location and changes the source
            // before the file read completes. Its terminal failure belongs to
            // this operation even though the original selection has retired.
            if (e.code == 'saved_not_opened') {
              if (mounted && started == operation) setState(() => failure(e));
              return;
            }
            if (!isCurrent()) return;
            if (e.code == 'core_4') {
              setState(() => failure(e));
              return;
            }
            message = created
                ? '副本已保存，暂时无法打开。可以重试打开或稍后处理；原文件不会被覆盖。'
                : '暂时无法完成保存，可以重试；原文件不会被覆盖。';
          }
        }
        execute = false;
        final choice = await showSettingsSubdialog<String>((context) {
          editorContext = context;
          return AlertDialog(
            title: Text(created ? '副本已保存但暂时无法打开' : '保存未完成'),
            content: Text('$message\n取消不会删除已经保存的文件。'),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, 'cancel'),
                child: Text(created ? '稍后' : '取消另存'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(
                  context,
                  request!.copyAvailable ? 'open' : 'retry',
                ),
                child: Text(
                  request!.copyAvailable
                      ? '打开已保存副本'
                      : created
                      ? '重试打开'
                      : '重试保存',
                ),
              ),
            ],
          );
        });
        editorContext = null;
        if (!isCurrent()) return;
        if (choice == 'open') {
          await openCopy();
          return;
        }
        if (choice != 'retry') return;
        try {
          if (await request.selectCheckScope()) {
            execute = true;
            explicitRetry = true;
          } else {
            message = '保存暂时无法完成，可以重试保存或稍后处理。';
          }
        } on PlatformException catch (error) {
          if (!isCurrent()) return;
          if (error.code == 'core_4') {
            setState(() => failure(error));
            return;
          }
          message = '保存暂时无法完成，请检查保存位置的连接和权限后重试。';
        }
      }
    } on PlatformException catch (e) {
      if (mounted && started == operation) setState(() => failure(e));
    } finally {
      await request?.close();
      if (mounted && started == operation) {
        setState(() => busy = false);
        await synchronize();
        await loadRecentVaults();
      }
    }
  }

  Future<void> runRecoveryCopy(
    recovery_copy.RecoveryCopyRequest request,
  ) async {
    final started = operation, originalSelection = request.selection;
    bool isCurrent() =>
        mounted && started == operation && sourceSelection == originalSelection;
    setState(() {
      busy = true;
      error = null;
    });
    Future<void> openCopy() async {
      final result = await request.openSavedCopy();
      if (!mounted || started != operation) return;
      final selection = result['selection'] as String;
      if (sourceSelection != originalSelection && sourceSelection != selection)
        throw PlatformException(
          code: 'saved_not_opened',
          message: '无法确认副本位置，请重新打开密码库核对',
        );
      setState(() {
        clearView();
        name = result['name'] as String;
        sourceSelection = selection;
        recovery = result['recovery'] as int? ?? 0;
        sourceNotice = result['readOnlyNotice'] as String?;
      });
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('副本已保存，请解锁后继续使用。')));
    }

    try {
      if (!isCurrent() || !await request.selectDestination() || !isCurrent())
        return;
      var execute = true,
          explicitRetry = false,
          created = false,
          readyToCreate = false,
          presentationClosed = false;
      var message = '';
      while (isCurrent()) {
        if (execute) {
          try {
            if (!created) {
              final outcome = await runOutputWithReconciliation(
                run: (check) => request.run(reconcile: check),
                reconcile: false,
                explicitRetry: explicitRetry,
                readyToCreate: (value) =>
                    value == BridgeRecoveryCopyOutcome.readyToCreate,
                isCurrent: isCurrent,
              );
              if (!isCurrent()) return;
              created = outcome == BridgeRecoveryCopyOutcome.created;
              readyToCreate =
                  outcome == BridgeRecoveryCopyOutcome.readyToCreate;
              if (readyToCreate) message = '尚未生成副本。可以在刚才选择的位置重试保存。';
            }
            if (created) {
              await finishOutputWithRetry(
                finish: () => request.finish(
                  onClosing: () {
                    if (!presentationClosed && isCurrent()) {
                      presentationClosed = true;
                      setState(clearView);
                    }
                  },
                ),
                isCurrent: isCurrent,
              );
              if (!isCurrent()) return;
              await openCopy();
              return;
            }
          } on PlatformException catch (e) {
            // Opening transfers the platform location and changes the source
            // before the file read completes. Its terminal failure belongs to
            // this operation even though the original selection has retired.
            if (e.code == 'saved_not_opened') {
              if (mounted && started == operation) setState(() => failure(e));
              return;
            }
            if (!isCurrent()) return;
            if (e.code == 'core_4') {
              setState(() => failure(e));
              return;
            }
            message = created
                ? '副本已保存，暂时无法打开。可以重试打开或稍后处理；原文件不会被覆盖。'
                : '暂时无法完成保存，可以重试；原文件不会被覆盖。';
          }
        }
        execute = false;
        final choice = await showSettingsSubdialog<String>((context) {
          editorContext = context;
          return AlertDialog(
            title: Text(created ? '副本已保存但暂时无法打开' : '保存未完成'),
            content: Text('$message\n取消不会删除已经保存的文件。'),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, 'cancel'),
                child: Text(created ? '稍后' : '取消另存'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(
                  context,
                  request.copyAvailable ? 'open' : 'retry',
                ),
                child: Text(
                  request.copyAvailable
                      ? '打开已保存副本'
                      : created
                      ? '重试打开'
                      : '重试保存',
                ),
              ),
            ],
          );
        });
        editorContext = null;
        if (!isCurrent()) return;
        if (choice == 'open') {
          await openCopy();
          return;
        }
        if (choice != 'retry') return;
        try {
          if (await request.selectCheckScope()) {
            execute = true;
            explicitRetry = true;
          } else {
            message = '保存暂时无法完成，可以重试保存或稍后处理。';
          }
        } on PlatformException catch (e) {
          if (!isCurrent()) return;
          if (e.code == 'core_4') {
            setState(() => failure(e));
            return;
          }
          // A lost regrant ACK never means the pinned copy was absent or
          // created. Keep this request for a task retry or cancellation.
          message = e.message ?? '保存暂时无法完成，请检查保存位置的连接和权限后重试。';
        }
      }
    } on PlatformException catch (e) {
      if (mounted && started == operation) setState(() => failure(e));
    } finally {
      await request.close();
      if (mounted && started == operation) {
        setState(() => busy = false);
        await synchronize();
        await loadRecentVaults();
      }
    }
  }

  Future<void> closeCurrentVault() async {
    if (busy || leaving || creatingVault || sourceSelection == null) return;
    if (workspaceOpen) {
      await closeEntryWorkspace();
      if (!mounted || workspaceOpen) return;
    }
    if (editing || !await mayLeave() || !mounted) return;
    final selection = sourceSelection;
    if (selection == null) return;
    final started = sessionController.advance();
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final closed = await platformCall(
        (locations) => locations.close(selection),
      );
      if (!mounted || started != operation) return;
      if (closed != true) {
        throw PlatformException(code: 'stale', message: '密码库已改变，请重试');
      }
      setState(() {
        clearView();
        name = null;
        sourceSelection = null;
        error = null;
      });
    } on PlatformException catch (e) {
      if (mounted && started == operation) setState(() => failure(e));
    } finally {
      if (mounted && started == operation) setState(() => busy = false);
    }
  }

  Future<bool> mayLeave() async {
    if (busy || editing || leaving) return false;
    final started = operation, selection = sourceSelection, current = token;
    bool isCurrent() =>
        mounted &&
        started == operation &&
        selection == sourceSelection &&
        identical(current, token);
    setState(() => leaving = true);
    try {
      requireConfirmedMutationState();
      await refreshEditingState();
      if (!isCurrent()) return false;
      if (!dirty) return true;
      // These edits were already submitted by the user. Complete the existing
      // Rust safe-save task before navigating; unsubmitted forms stay separate.
      // Failure or conflict keeps this navigation canceled and retains content.
      final saved = await save();
      return saved && isCurrent();
    } on PlatformException catch (e) {
      if (isCurrent()) setState(() => failure(e));
      return false;
    } finally {
      if (mounted) setState(() => leaving = false);
    }
  }

  Future<bool> authorizeSelectedEditing(Map<String, dynamic>? args) async {
    if (args == null || args['selection'] != sourceSelection) return false;
    final started = operation, selection = sourceSelection;
    final hasSession =
        args.containsKey('handle') ||
        args.containsKey('epoch') ||
        args.containsKey('host');
    final session = BridgeUnlockState.parse(args);
    if (hasSession && session == null)
      throw PlatformException(code: 'core_4', message: '操作已失效，请重新解锁密码库');
    bool current() =>
        mounted &&
        started == operation &&
        selection == sourceSelection &&
        (session == null
            ? token == null
            : token?['host'] == session.host &&
                  token?['handle'] == session.handle &&
                  token?['epoch'] == session.epoch);
    return editing_authorization.authorizeVaultEditing(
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
      final granted = await authorizeSelectedEditing(token);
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
    if (busy || editing || creatingVault || !await mayLeave() || !mounted)
      return;
    final started = sessionController.advance();
    final title = TextEditingController(text: '我的密码库'),
        secret = TextEditingController(),
        confirmation = TextEditingController();
    final controllers = [title, secret, confirmation];
    structureControllers = controllers;
    creatingVault = true;
    editing = true;
    bool saving = false, hidden = true, renewScope = false;
    bool selectAnother = false, createdNotOpened = false;
    vault_creation.VaultCreationRequest? creation;
    final originalSelection = sourceSelection;
    bool valid() =>
        mounted && started == operation && sourceSelection == originalSelection;
    String? dialogError;
    Map<String, dynamic>? created;
    final route = DialogRoute<Map<String, dynamic>>(
      context: context,
      barrierDismissible: false,
      builder: (dialog) {
        editorContext = dialog;
        return StatefulBuilder(
          builder: (dialog, update) {
            Future<void> submit() async {
              if (title.text.trim().isEmpty) {
                update(() => dialogError = '请输入密码库名称');
                return;
              }
              if (utf8.encode(title.text).length > 4096) {
                update(() => dialogError = '名称过长，请缩短后重试');
                return;
              }
              if (secret.text != confirmation.text || secret.text.isEmpty) {
                update(
                  () => dialogError = secret.text.isEmpty
                      ? '请输入主密码'
                      : '两次输入的密码不一致',
                );
                return;
              }
              final entered = secret.text;
              update(() {
                saving = true;
                dialogError = null;
              });
              try {
                creation ??= await vault_creation.prepareVaultCreation(
                  selection: originalSelection,
                  title: title.text,
                  password: entered,
                  isCurrent: valid,
                );
                if (!valid() || !dialog.mounted) return;
                if (creation == null) {
                  update(() => saving = false);
                  return;
                }
                if (renewScope) {
                  await creation!.renewScope();
                  renewScope = false;
                }
                final written = await creation!.createOrCheck();
                if (!valid() || !dialog.mounted) return;
                if (!written) {
                  update(() {
                    saving = false;
                    dialogError = '文件尚未创建，可以重试。现有文件不会被覆盖。';
                  });
                  return;
                }
                final result = await creation!.openCreated();
                if (!mounted ||
                    started != operation ||
                    !dialog.mounted ||
                    (sourceSelection != originalSelection &&
                        sourceSelection != result['selection']))
                  return;
                for (final controller in controllers) {
                  controller.clear();
                }
                Navigator.pop(dialog, {...result, 'entered': entered});
              } on PlatformException catch (e) {
                if (e.code == 'core_10' && creation?.created != true) {
                  await creation?.close();
                  creation = null;
                  selectAnother = true;
                }
                if (e.code == 'core_13' || e.code == 'file_access') {
                  renewScope = true;
                }
                if (e.code == 'created_not_opened') {
                  createdNotOpened = true;
                  secret.clear();
                  confirmation.clear();
                }
                if (mounted && started == operation && dialog.mounted) {
                  update(() {
                    saving = false;
                    dialogError = e.code == 'cancelled'
                        ? null
                        : e.message ?? '无法创建密码库，请重试';
                  });
                }
              }
            }

            return EntryTheme(
              child: AlertDialog(
                shape: RoundedSuperellipseBorder(
                  borderRadius: BorderRadius.circular(KRadius.dialog),
                ),
                constraints: const BoxConstraints(maxWidth: 420),
                title: const Text('新建密码库'),
                titlePadding: const EdgeInsets.fromLTRB(24, 24, 24, 16),
                contentPadding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
                actionsPadding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
                buttonPadding: EdgeInsets.zero,
                actionsOverflowButtonSpacing: 8,
                actionsAlignment: MainAxisAlignment.end,
                content: SizedBox(
                  width: 372,
                  child: SingleChildScrollView(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          '主密码无法找回，请妥善保管。',
                          style: entryDesign(dialog).typography.body
                              .copyWith(color: entryDesign(dialog).secondary),
                        ),
                        const SizedBox(height: 20),
                        const EntryFieldLabel('密码库名称'),
                        Semantics(
                          label: '密码库名称',
                          child: TextField(
                            style: entryDesign(dialog).typography.body,
                            textAlignVertical: TextAlignVertical.center,
                            autofillHints: null,
                            enableIMEPersonalizedLearning: false,
                            enableSuggestions: false,
                            autocorrect: false,
                            smartDashesType: SmartDashesType.disabled,
                            smartQuotesType: SmartQuotesType.disabled,
                            spellCheckConfiguration:
                                const SpellCheckConfiguration.disabled(),
                            key: const Key('vault-name'),
                            controller: title,
                            enabled: !saving && creation == null,
                            autofocus: true,
                            decoration: const InputDecoration(),
                          ),
                        ),
                        const SizedBox(height: 16),
                        const EntryFieldLabel('主密码'),
                        Semantics(
                          label: '主密码',
                          child: protectedTextField(
                            TextField(
                              style: entryDesign(dialog).typography.body,
                              textAlignVertical: TextAlignVertical.center,
                              autofillHints: null,
                              enableIMEPersonalizedLearning: false,
                              enableSuggestions: false,
                              autocorrect: false,
                              smartDashesType: SmartDashesType.disabled,
                              smartQuotesType: SmartQuotesType.disabled,
                              spellCheckConfiguration:
                                  const SpellCheckConfiguration.disabled(),
                              key: const Key('vault-password'),
                              controller: secret,
                              enabled: !saving && creation == null,
                              obscureText: hidden,
                              decoration: InputDecoration(
                                suffixIcon: const SizedBox(width: 34),
                                suffixIconConstraints:
                                    const BoxConstraints.tightFor(
                                      width: 34,
                                      height: 20,
                                    ),
                              ),
                            ),
                            visibilityControl: IconButton(
                              tooltip: hidden ? '显示密码' : '隐藏密码',
                              onPressed: saving || creation != null
                                  ? null
                                  : () => update(() => hidden = !hidden),
                              icon: Icon(
                                hidden
                                    ? Icons.visibility_outlined
                                    : Icons.visibility_off_outlined,
                                semanticLabel: hidden ? '显示密码' : '隐藏密码',
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(height: 16),
                        const EntryFieldLabel('确认主密码'),
                        Semantics(
                          label: '确认主密码',
                          child: protectedTextField(
                            TextField(
                              style: entryDesign(dialog).typography.body,
                              textAlignVertical: TextAlignVertical.center,
                              autofillHints: null,
                              enableIMEPersonalizedLearning: false,
                              enableSuggestions: false,
                              autocorrect: false,
                              smartDashesType: SmartDashesType.disabled,
                              smartQuotesType: SmartQuotesType.disabled,
                              spellCheckConfiguration:
                                  const SpellCheckConfiguration.disabled(),
                              key: const Key('vault-confirmation'),
                              controller: confirmation,
                              enabled: !saving && creation == null,
                              obscureText: true,
                              decoration: const InputDecoration(),
                            ),
                          ),
                        ),
                        if (dialogError != null)
                          Padding(
                            padding: const EdgeInsets.only(top: 12),
                            child: Text(
                              dialogError!,
                              key: const Key('new-vault-error'),
                              style: TextStyle(
                                color: Theme.of(dialog).colorScheme.error,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
                actions: [
                  KButton(
                    createdNotOpened ? '关闭' : '取消',
                    onPressed: saving
                        ? null
                        : () {
                            for (final c in controllers) {
                              c.clear();
                            }
                            Navigator.pop(dialog);
                          },
                  ),
                  if (!createdNotOpened) const SizedBox(width: 8),
                  if (!createdNotOpened)
                    KButton(
                      creation?.created == true
                          ? '打开密码库'
                          : creation != null
                          ? '重试'
                          : selectAnother
                          ? '选择其他位置'
                          : '创建',
                      key: const Key('create-vault'),
                      kind: KButtonKind.primary,
                      busy: saving,
                      onPressed: saving ? null : submit,
                    ),
                ],
              ),
            );
          },
        );
      },
    );
    try {
      created = await Navigator.of(context).push(route);
      await route.completed;
    } finally {
      editorContext = null;
      structureControllers = [];
      for (final controller in controllers) {
        controller.clear();
        controller.dispose();
      }
      await creation?.close();
      creatingVault = false;
      if (mounted) await loadRecentVaults();
      if (mounted) {
        setState(() => editing = false);
      } else {
        editing = false;
      }
    }
    if (!mounted || started != operation || created == null) return;
    setState(() {
      clearView();
      name = created!['name'] as String;
      sourceSelection = created['selection'] as String;
      error = null;
    });
    await unlockWithRecovery(suppliedSecret: created['entered'] as String);
  }

  Future<void> loadGroups({
    bool more = false,
    bool retryChanged = true,
    int? keepCount,
  }) async {
    if (!mounted) return;
    final session = ref.read(windowSessionProvider).session;
    final started = operation, request = ++groupRequest;
    if (session == null) return;
    try {
      final previousCount = groups.length;
      final data = await readGroupPage(session, more ? previousCount : 0);
      if (!mounted || started != operation || request != groupRequest) return;
      if (more &&
          (groupRevision != data.revision ||
              data.total.toInt() != groupTotal ||
              data.groups.any((item) => groupIndex.containsKey(item.id)))) {
        if (retryChanged) {
          await loadGroups(retryChanged: false, keepCount: previousCount + 100);
          return;
        }
        throw PlatformException(code: 'core_10', message: '分组已改变，请重试加载');
      }
      final loaded = [...data.groups];
      final loadedIDs = data.groups.map((item) => item.id).toSet();
      if (!more) {
        final desired =
            keepCount ?? (previousCount < 100 ? 100 : previousCount);
        final wanted = desired < data.total.toInt()
            ? desired
            : data.total.toInt();
        while (loaded.length < wanted) {
          final next = await readGroupPage(session, loaded.length);
          if (!mounted || started != operation || request != groupRequest)
            return;
          if (next.revision != data.revision ||
              next.total != data.total ||
              next.groups.isEmpty ||
              next.groups.any((item) => loadedIDs.contains(item.id))) {
            throw PlatformException(code: 'core_10', message: '分组已改变，请重试加载');
          }
          loaded.addAll(next.groups);
          loadedIDs.addAll(next.groups.map((item) => item.id));
        }
      }
      final items = [
        for (final group in loaded)
          <String, dynamic>{
            'id': group.id,
            'parent': group.parent,
            'name': group.name,
            'path': group.path,
            'tags': group.tags,
            'depth': group.depth,
            'has_children': group.hasChildren,
            'entries': group.entries.toInt(),
            'recycle_bin': group.recycleBin,
            'recycled': group.recycled,
          },
      ];
      setState(() {
        groups = more ? [...groups, ...items] : items;
        groupTotal = data.total.toInt();
        groupRevision = data.revision;
      });
    } on PlatformException catch (e) {
      if (mounted && started == operation && request == groupRequest) {
        if (retryChanged && (e.code == 'core_10' || e.code == 'conflict')) {
          await loadGroups(retryChanged: false, keepCount: keepCount);
        } else {
          setState(() => failure(e));
        }
      }
    }
  }

  void expandGroupAncestors(String? id) {
    final seen = <String>{};
    while (id != null && seen.add(id)) {
      collapsedGroups.remove(id);
      final group = groupIndex[id];
      id = group?['parent'] as String?;
    }
  }

  Iterable<Map<String, dynamic>> visibleGroups() sync* {
    final hiddenAtDepth = <bool>[];
    for (final group in groups) {
      final depth = (group['depth'] as int?) ?? 0;
      while (hiddenAtDepth.length > depth) {
        hiddenAtDepth.removeLast();
      }
      final hidden = hiddenAtDepth.isNotEmpty && hiddenAtDepth.last;
      if (!hidden) yield group;
      hiddenAtDepth.add(hidden || collapsedGroups.contains(group['id']));
    }
  }

  bool groupHasChildren(Map<String, dynamic> group) {
    if (group['has_children'] is bool) return group['has_children'] as bool;
    // Older synthetic projections can omit the new field.
    return groups.any((candidate) => candidate['parent'] == group['id']);
  }

  double groupIndent(Map<String, dynamic> group) =>
      (((group['depth'] as int?) ?? 0) * 4.0)
          .clamp(0.0, sidebarWidth * 0.1)
          .toDouble();

  Future<void> chooseGroup(String? id) async {
    if (busy || editing || leaving) return;
    setState(() {
      selectedGroup = id;
      favoritesOnly = false;
      recentOnly = false;
      tagFilter = null;
      filter.clear();
      clearSelection();
      navigationController.showContent(
        NavigationPane.entries,
        MediaQuery.sizeOf(context).width,
      );
    });
    await page(0);
  }

  bool canPerformGroupOperation(GroupOperationRequest request) {
    if (mutationBlocked) return false;
    if (!mounted || busy || editing || leaving || token?['editable'] != true)
      return false;
    final group = groupIndex[request.id];
    if (group == null) return false;
    if (request.destination case final targetID?) {
      if (request.operation != GroupOperation.move) return false;
      final target = groupIndex[targetID];
      if (target == null ||
          target['recycled'] == true ||
          target['recycle_bin'] == true ||
          targetID == group['parent'])
        return false;
      String? ancestor = targetID;
      final seen = <String>{};
      while (ancestor != null) {
        if (!seen.add(ancestor) || ancestor == request.id) return false;
        final parent = groupIndex[ancestor];
        if (parent == null) return false;
        ancestor = parent['parent'] as String?;
      }
    }
    return request.allowsTarget(
      root: group['parent'] == null,
      recycleBin: group['recycle_bin'] == true,
      recycled: group['recycled'] == true,
    );
  }

  Widget groupDragSurface(Map<String, dynamic> group, Widget child) {
    final targetID = group['id'] as String;
    bool accepts(GroupDragData data) =>
        data.operation == operation &&
        identical(data.session, token) &&
        commands.isArgumentEnabled(
          groupOperationCommand,
          GroupOperationRequest(
            data.id,
            GroupOperation.move,
            destination: targetID,
          ),
        );
    return DragTarget<GroupDragData>(
      onWillAcceptWithDetails: (details) => accepts(details.data),
      onAcceptWithDetails: (details) {
        if (accepts(details.data))
          commands.invokeArgument(
            groupOperationCommand,
            GroupOperationRequest(
              details.data.id,
              GroupOperation.move,
              destination: targetID,
            ),
          );
      },
      builder: (context, candidates, rejected) => DecoratedBox(
        decoration: BoxDecoration(
          color: candidates.isEmpty
              ? null
              : Theme.of(context).colorScheme.secondaryContainer,
        ),
        child: Draggable<GroupDragData>(
          data: (id: targetID, operation: operation, session: token),
          maxSimultaneousDrags: groupMenuEnabled('move', group) ? 1 : 0,
          feedback: Material(
            elevation: 4,
            borderRadius: BorderRadius.circular(8),
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Text(group['name'] as String),
            ),
          ),
          childWhenDragging: Opacity(opacity: 0.45, child: child),
          child: child,
        ),
      ),
    );
  }

  Future<void> dispatchGroupOperation(
    String action,
    Map<String, dynamic> group,
  ) async {
    final operation = groupOperationForAction(action);
    if (operation != null)
      await commands.invokeArgument(
        groupOperationCommand,
        GroupOperationRequest(group['id'] as String, operation),
      );
  }

  Future<void> dispatchGroupEditor({
    Map<String, dynamic>? group,
    String? parent,
  }) => commands.invokeArgument(
    groupEditorCommand,
    GroupEditorRequest(id: group?['id'] as String?, parent: parent),
  );

  Future<void> editGroup({Map<String, dynamic>? group, String? parent}) async {
    if (busy ||
        editing ||
        leaving ||
        recycledGroup ||
        token?['editable'] != true)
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
    bool saving = false, staged = false, conflict = false;
    String? dialogError;
    final route = DialogRoute<bool>(
      context: context,
      barrierDismissible: false,
      builder: (dialog) {
        editorContext = dialog;
        return StatefulBuilder(
          builder: (dialog, update) => GroupEditorDialog(
            creating: group == null,
            name: controller,
            tags: tagsController,
            saving: saving,
            staged: staged,
            error: dialogError,
            onCancel: () => Navigator.pop(dialog, false),
            onSave: coordinator.retryBlocked
                ? null
                : () async {
                    if (!staged && utf8.encode(controller.text).length > 8192) {
                      update(() => dialogError = '内容过长，请缩短后重试');
                      return;
                    }
                    if (!staged && controller.text.trim().isEmpty) {
                      update(() => dialogError = '请输入分组名称');
                      return;
                    }
                    update(() {
                      saving = true;
                      dialogError = null;
                    });
                    try {
                      final result = await coordinator.run(
                        staged: staged,
                        method: 'mutate',
                        arguments: {
                          'mutation': jsonEncode({
                            'kind': group == null
                                ? 'create_group'
                                : 'rename_group',
                            if (group == null) 'parent': parentID,
                            if (group != null) 'id': group['id'],
                            'name': controller.text,
                            if (group != null)
                              'tags': tagsController.text
                                  .split(RegExp(r'[,，]'))
                                  .map((value) => value.trim())
                                  .where((value) => value.isNotEmpty)
                                  .toSet()
                                  .toList(),
                          }),
                        },
                        isCurrent: () =>
                            mounted && started == operation && dialog.mounted,
                        invoke: (method, arguments) =>
                            invokeSessionCommand(current!, method, arguments),
                        onStaged: (candidateDirty) {
                          publishMutationReceipt(coordinator, current);
                          setState(() => dirty = candidateDirty);
                          staged = true;
                        },
                      );
                      if (!mounted || started != operation || !dialog.mounted)
                        return;
                      switch (result) {
                        case MutationSaveResult.revoked:
                          return;
                        case MutationSaveResult.editUnconfirmed:
                          throw PlatformException(
                            code: 'mutation_unconfirmed',
                            message: '无法确认修改结果，请关闭后重新打开密码库核对',
                          );
                        case MutationSaveResult.saveUnconfirmed:
                          throw PlatformException(
                            code: 'save_pending',
                            message: '尚未确认写入磁盘，请重试保存',
                          );
                        case MutationSaveResult.saved:
                          break;
                      }
                      setState(() {
                        dirty = false;
                        clearSelection();
                      });
                      controller.clear();
                      Navigator.pop(dialog, true);
                    } on PlatformException catch (e) {
                      if (mounted && started == operation && dialog.mounted) {
                        if (e.code == 'core_10' && staged) {
                          conflict = true;
                          Navigator.pop(dialog, false);
                          return;
                        }
                        update(() {
                          saving = false;
                          dialogError = coordinator.retryBlocked
                              ? '无法确认修改结果，请关闭后重新打开密码库核对'
                              : staged
                              ? '修改已保留，但尚未写入密码库。${e.message ?? '请重试保存'}'
                              : e.message ?? '无法保留修改，请重试';
                        });
                      }
                    }
                  },
          ),
        );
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
    if (busy || editing || leaving || token?['editable'] != true) return;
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
          jsonEncode({
            'kind': 'move_group',
            'id': id,
            'parent': target['parent'] == null ? null : dropTarget,
          }),
          isCurrent: valid,
        );
        if (!valid() || result == null) return;
        setState(() {
          dirty = false;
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
    bool saving = false, staged = false, conflict = false;
    String? destination, dialogError;
    bool allowed(Map<String, dynamic> candidate) {
      if (candidate['recycle_bin'] == true || candidate['recycled'] == true)
        return false;
      if (group == null) return candidate['id'] != selectedEntryGroup;
      String? ancestor = candidate['id'] as String;
      final seen = <String>{};
      while (ancestor != null && seen.add(ancestor)) {
        if (ancestor == id) return false;
        ancestor = groupIndex[ancestor]?['parent'] as String?;
      }
      return candidate['id'] != group['parent'];
    }

    final route = DialogRoute<bool>(
      context: context,
      barrierDismissible: false,
      builder: (dialog) {
        editorContext = dialog;
        return StatefulBuilder(
          builder: (dialog, update) => AlertDialog(
            title: Text(group == null ? '移动条目' : '移动分组'),
            content: SizedBox(
              width: 440,
              height: 320,
              child: Column(
                children: [
                  const Text('选择目标分组'),
                  const SizedBox(height: 12),
                  Expanded(
                    child: ListView(
                      children: [
                        for (final candidate in groups.where(allowed))
                          ListTile(
                            key: ValueKey('move-target-${candidate['id']}'),
                            selected: destination == candidate['id'],
                            leading: const Icon(Icons.folder_outlined),
                            title: Text(
                              groupChoiceLabel(candidate, groups),
                              overflow: TextOverflow.ellipsis,
                            ),
                            trailing: destination == candidate['id']
                                ? const Icon(Icons.check)
                                : null,
                            onTap: saving || staged
                                ? null
                                : () => update(
                                    () =>
                                        destination = candidate['id'] as String,
                                  ),
                          ),
                        if (groups.length < groupTotal)
                          TextButton(
                            onPressed: saving || staged
                                ? null
                                : () async {
                                    await loadGroups(more: true);
                                    if (dialog.mounted && started == operation)
                                      update(() {});
                                  },
                            child: const Text('更多分组'),
                          ),
                      ],
                    ),
                  ),
                  if (dialogError != null)
                    Text(
                      dialogError!,
                      style: TextStyle(
                        color: Theme.of(dialog).colorScheme.error,
                      ),
                    ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: saving ? null : () => Navigator.pop(dialog, false),
                child: Text(staged ? '保留并关闭' : '取消'),
              ),
              FilledButton(
                key: const Key('apply-move'),
                onPressed:
                    saving || coordinator.retryBlocked || destination == null
                    ? null
                    : () async {
                        update(() {
                          saving = true;
                          dialogError = null;
                        });
                        try {
                          final result = await coordinator.run(
                            staged: staged,
                            method: 'mutate',
                            arguments: {
                              'mutation': jsonEncode({
                                'kind': group == null
                                    ? 'move_entry'
                                    : 'move_group',
                                'id': id,
                                group == null ? 'group' : 'parent': destination,
                              }),
                            },
                            isCurrent: () =>
                                mounted &&
                                started == operation &&
                                dialog.mounted,
                            invoke: (method, arguments) => invokeSessionCommand(
                              current!,
                              method,
                              arguments,
                            ),
                            onStaged: (candidateDirty) {
                              publishMutationReceipt(coordinator, current);
                              staged = true;
                              setState(() => dirty = candidateDirty);
                            },
                          );
                          if (!mounted ||
                              started != operation ||
                              !dialog.mounted)
                            return;
                          if (result == MutationSaveResult.saved) {
                            setState(() => dirty = false);
                            Navigator.pop(dialog, true);
                          } else {
                            update(() {
                              saving = false;
                              dialogError = coordinator.retryBlocked
                                  ? '无法确认修改结果，请关闭后重新打开密码库核对'
                                  : staged
                                  ? '移动已保留，尚未写入密码库，请重试保存'
                                  : '无法确认移动结果，请重新打开密码库核对';
                            });
                          }
                        } on PlatformException catch (e) {
                          if (mounted &&
                              started == operation &&
                              dialog.mounted &&
                              e.code == 'core_10') {
                            conflict = true;
                            Navigator.pop(dialog, false);
                            return;
                          }
                          if (mounted && started == operation && dialog.mounted)
                            update(() {
                              saving = false;
                              dialogError =
                                  e.code == 'core_1' || e.code == 'core_11'
                                  ? '目标分组不可用，请选择其他分组'
                                  : staged
                                  ? '移动已保留，尚未写入密码库，请重试保存'
                                  : '无法移动，请重试';
                            });
                        }
                      },
                child: Text(
                  saving
                      ? '正在保存…'
                      : staged
                      ? '重试保存'
                      : '移动',
                ),
              ),
            ],
          ),
        );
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
    List<String>? batch,
    bool trashOnly = false,
  }) async {
    if (trashOnly &&
        (kind != 'trash_entry' ||
            group != null ||
            selectedRecycled ||
            recycledGroup))
      return;
    if (busy || editing || leaving || token?['editable'] != true) return;
    final started = operation, current = token;
    final session = BridgeUnlockState.parse(current);
    if (session == null) return;
    final id = group?['id'] as String? ?? selected;
    if (batch == null && kind != 'empty_recycle_bin' && id == null) return;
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
        (batch == null
            ? group != null || kind == 'empty_recycle_bin' || selected == id
            : BatchMutation([
                for (final id in batch) {'id': id},
              ]).matches(
                selecting: batchSelecting,
                selected: batchIDs,
                visible: entries.map((entry) => entry['id'] as String),
              ));
    if (!await mayLeave() || !valid() || !matchesSelection()) return;
    setState(() => editing = true);
    try {
      bool disabled = false;
      if (kind.startsWith('trash_')) {
        final settings = await readVaultSettings(session);
        if (!valid() || !settings.matches(session) || !matchesSelection())
          return;
        disabled = settings.recycleBinEnabled == false;
        if (disabled && trashOnly)
          throw PlatformException(
            code: 'recycle_disabled',
            message: '回收站已关闭，无法移入回收站。请先在当前密码库设置中启用回收站。',
          );
        if (disabled)
          kind = kind == 'trash_group' ? 'delete_group' : 'delete_entry';
      }
      if (!authorized) {
        final granted = await authorizeSelectedEditing(current);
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
      final target = batch != null
          ? ' ${batch.length} 个条目'
          : kind == 'empty_recycle_bin'
          ? ''
          : group == null
          ? '条目'
          : '分组';
      final mutation = batch == null
          ? {'kind': kind, if (kind != 'empty_recycle_bin') 'id': id}
          : {
              'kind': 'batch',
              'operations': [
                for (final id in batch) {'kind': kind, 'id': id},
              ],
            };
      bool saving = false;
      String? dialogError;
      final route = DialogRoute<bool>(
        context: context,
        barrierDismissible: false,
        builder: (dialog) {
          editorContext = dialog;
          return StatefulBuilder(
            builder: (dialog, update) => AlertDialog(
              title: Text('$label$target？'),
              content: SizedBox(
                width: 400,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (disabled) ...[
                      const Text('此密码库已停用回收站，删除内容将无法从回收站恢复。'),
                      const SizedBox(height: 12),
                    ],
                    Text(
                      kind == 'empty_recycle_bin'
                          ? '将永久删除回收站中的全部分组和条目。此操作不能通过回收站撤销。'
                          : permanent
                          ? '将删除${batch != null
                                ? '这 ${batch.length} 个条目及其历史和附件'
                                : group == null
                                ? '此条目及其历史和附件'
                                : '此分组及其全部子分组、条目、历史和附件'}。此操作不能通过回收站撤销。'
                          : restoring
                          ? '恢复到原分组；原分组不可用时，恢复到密码库根分组。'
                          : '可在回收站中恢复${batch != null
                                ? '这些条目'
                                : group == null
                                ? '此条目'
                                : '此分组及其内容'}。',
                    ),
                    const SizedBox(height: 12),
                    Text(
                      staged
                          ? '修改已保留，尚未写入密码库。重试保存不会再次执行删除或恢复。'
                          : permanent
                          ? '操作前会创建安全备份，确认后安全保存。备份失败时不会删除内容。'
                          : '确认后安全保存到密码库。',
                    ),
                    if (dialogError != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 12),
                        child: Semantics(
                          liveRegion: true,
                          child: Text(
                            dialogError!,
                            style: TextStyle(
                              color: Theme.of(dialog).colorScheme.error,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: saving ? null : () => Navigator.pop(dialog, false),
                  child: Text(staged ? '保留修改并关闭' : '取消'),
                ),
                FilledButton(
                  key: const Key('confirm-recycle'),
                  style: permanent
                      ? FilledButton.styleFrom(
                          backgroundColor: Theme.of(dialog).colorScheme.error,
                        )
                      : null,
                  onPressed: saving || coordinator.retryBlocked
                      ? null
                      : () async {
                          if (!valid() || !matchesSelection()) return;
                          update(() {
                            saving = true;
                            dialogError = null;
                          });
                          try {
                            if (trashOnly && !staged) {
                              final settings = await readVaultSettings(session);
                              if (!valid() ||
                                  !dialog.mounted ||
                                  !matchesSelection() ||
                                  !settings.matches(session))
                                return;
                              if (settings.recycleBinEnabled == false)
                                throw PlatformException(
                                  code: 'recycle_disabled',
                                  message: '回收站已关闭，无法移入回收站。请先在当前密码库设置中启用回收站。',
                                );
                            }
                            final result = await coordinator.run(
                              staged: staged,
                              method: 'mutate',
                              arguments: {'mutation': jsonEncode(mutation)},
                              isCurrent: () =>
                                  valid() &&
                                  dialog.mounted &&
                                  matchesSelection(),
                              invoke: (method, arguments) =>
                                  invokeSessionCommand(
                                    current!,
                                    method,
                                    arguments,
                                  ),
                              onStaged: (candidateDirty) {
                                publishMutationReceipt(coordinator, current);
                                staged = true;
                                setState(() => dirty = candidateDirty);
                              },
                            );
                            if (!valid() || !dialog.mounted) return;
                            if (result == MutationSaveResult.saved) {
                              setState(() => dirty = false);
                              Navigator.pop(dialog, true);
                            } else {
                              update(() {
                                saving = false;
                                dialogError = coordinator.retryBlocked
                                    ? '无法确认修改结果，请关闭后重新打开密码库核对'
                                    : staged
                                    ? '修改已保留，尚未写入密码库，请重试保存'
                                    : '无法确认修改结果，请关闭后重新打开密码库核对';
                              });
                            }
                          } on PlatformException catch (e) {
                            if (!valid() || !dialog.mounted) return;
                            if (staged && e.code == 'core_10') {
                              conflict = true;
                              Navigator.pop(dialog, false);
                            } else {
                              update(() {
                                saving = false;
                                dialogError = coordinator.retryBlocked
                                    ? '无法确认修改结果，请关闭后重新打开密码库核对'
                                    : staged
                                    ? e.message ?? '修改已保留，尚未写入密码库，请重试保存'
                                    : e.code == 'core_1' || e.code == 'core_11'
                                    ? '内容或回收站配置已改变，请取消后重新选择。'
                                    : e.message ?? '无法完成操作，请重试';
                              });
                            }
                          }
                        },
                  child: Text(
                    saving
                        ? '正在保存…'
                        : staged
                        ? '重试保存'
                        : label,
                  ),
                ),
              ],
            ),
          );
        },
      );
      await Navigator.of(context).push(route);
      await route.completed;
      if (valid() && staged) {
        setState(() {
          clearSelection();
          selectedGroup = null;
          if (batch != null) {
            batchSelecting = false;
            batchIDs.clear();
            batchAnchorID = null;
          }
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

  Future<void> showVaultSettings({VaultSettingsDraft? initialDraft}) async {
    recovery_discard.RecoveryDiscardRequest? reloadRetirement;
    try {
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
      setState(() => editing = true);
      final coordinator = mutationCoordinator(current, started);
      bool staged = false, conflict = false;
      VaultSettingsExit? exit;
      bool reloadRequested = false;
      final originalSelection = sourceSelection;
      VaultSettingsDraft? capturedDraft = initialDraft;
      TextEditingController? nameController, itemsController, sizeController;
      try {
        await refreshEditingState();
        if (!valid()) return;
        final snapshot = await readVaultSettings(session);
        if (!valid() || !snapshot.matches(BridgeUnlockState.parse(token)!))
          return;
        nameController = TextEditingController(text: snapshot.name ?? '');
        itemsController = TextEditingController(
          text: snapshot.historyMaxItems?.toString() ?? '',
        );
        sizeController = TextEditingController(
          text: snapshot.historyMaxSize?.toString() ?? '',
        );
        structureControllers = [
          nameController,
          itemsController,
          sizeController,
        ];
        late final DialogRoute<VaultSettingsExit> route;
        route = DialogRoute<VaultSettingsExit>(
          context: context,
          barrierDismissible: false,
          builder: (dialog) {
            editorContext = dialog;
            return VaultSettingsDialog(
              snapshot: snapshot,
              initialDraft: initialDraft,
              onDraftCaptured: (value) => capturedDraft = value,
              name: nameController!,
              items: itemsController!,
              size: sizeController!,
              readOnly: !session.editable,
              apply: (mutation) async {
                if (mutationBlocked)
                  return const VaultSettingsSaveResult(
                    saved: false,
                    staged: false,
                    error: '无法确认修改结果，请关闭后重新打开密码库核对',
                  );
                if (!valid() || !dialog.mounted)
                  return VaultSettingsSaveResult(saved: false, staged: staged);
                try {
                  // Directory access may be revoked by the previous save. Read
                  // Rust's current qualification before retrying the same draft.
                  await refreshEditingState();
                  if (!valid() || !dialog.mounted)
                    return VaultSettingsSaveResult(
                      saved: false,
                      staged: staged,
                    );
                  if (!authorized) {
                    final granted = await authorizeSelectedEditing(current);
                    if (!valid() || !dialog.mounted)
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
                  if (!valid() || !dialog.mounted)
                    return VaultSettingsSaveResult(
                      saved: false,
                      staged: staged,
                    );
                  final result = await coordinator.run(
                    staged: staged,
                    method: 'mutate',
                    arguments: {'mutation': jsonEncode(mutation)},
                    isCurrent: () => valid() && dialog.mounted,
                    invoke: (method, arguments) =>
                        invokeSessionCommand(current!, method, arguments),
                    onStaged: (candidateDirty) {
                      publishMutationReceipt(coordinator, current);
                      staged = true;
                      setState(() {
                        dirty = candidateDirty;
                        if (mutation['name'] is String)
                          vaultName = mutation['name'] as String;
                      });
                    },
                  );
                  if (!valid() || !dialog.mounted)
                    return VaultSettingsSaveResult(
                      saved: false,
                      staged: staged,
                    );
                  if (result == MutationSaveResult.saved) {
                    setState(() => dirty = false);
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
                  if (valid() &&
                      dialog.mounted &&
                      !staged &&
                      e.code == 'core_10') {
                    final choice = await showSettingsSubdialog<String>(
                      (prompt) => AlertDialog(
                        key: const Key('settings-preaccept-conflict'),
                        title: const Text('密码库文件已改变'),
                        content: const Text(
                          '这些设置尚未应用。取消会保留表单输入；重新载入会放弃本次输入。另存只复制当前已加载内容，解锁副本后可继续编辑这些设置并明确保存。',
                        ),
                        actions: [
                          TextButton(
                            onPressed: () => Navigator.pop(prompt, 'cancel'),
                            child: const Text('取消'),
                          ),
                          TextButton(
                            onPressed: () => Navigator.pop(prompt, 'reload'),
                            child: const Text('重新载入'),
                          ),
                          FilledButton(
                            onPressed: () => Navigator.pop(prompt, 'copy'),
                            child: const Text('另存副本后继续'),
                          ),
                        ],
                      ),
                    );
                    if (!valid() || !dialog.mounted)
                      return const VaultSettingsSaveResult(
                        saved: false,
                        staged: false,
                      );
                    if (choice == 'reload') {
                      final discard = await showSettingsSubdialog<bool>(
                        (prompt) => AlertDialog(
                          key: const Key('settings-reload-confirm'),
                          title: const Text('放弃这些设置输入？'),
                          content: const Text('尚未应用的设置输入将被丢弃，然后重新载入磁盘上的密码库。'),
                          actions: [
                            TextButton(
                              onPressed: () => Navigator.pop(prompt, false),
                              child: const Text('继续编辑'),
                            ),
                            FilledButton(
                              onPressed: () => Navigator.pop(prompt, true),
                              child: const Text('放弃并重新载入'),
                            ),
                          ],
                        ),
                      );
                      if (!valid() || !dialog.mounted)
                        return const VaultSettingsSaveResult(
                          saved: false,
                          staged: false,
                        );
                      if (discard == true) {
                        try {
                          final state = await state_bridge
                              .readSessionWriteState(session, isCurrent: valid);
                          if (!valid() || !dialog.mounted)
                            return const VaultSettingsSaveResult(
                              saved: false,
                              staged: false,
                            );
                          if (state.dirty ||
                              state.revision !=
                                  BigInt.from(snapshot.revision)) {
                            return const VaultSettingsSaveResult(
                              saved: false,
                              staged: false,
                              error: '密码库中出现了其他未保存的修改，请先处理这些修改。设置输入已保留。',
                            );
                          }
                          // A prior successful save may still have a receipt.
                          // Observe its exact fingerprint before the confirmed
                          // reload; no record is an ordinary clean-reader case.
                          try {
                            reloadRetirement = await recovery_discard
                                .prepareRecoveryDiscard(
                                  selection: originalSelection,
                                  isCurrent: () =>
                                      mounted &&
                                      started == operation &&
                                      sourceSelection == originalSelection,
                                );
                          } on PlatformException catch (failure) {
                            if (failure.code != 'core_11') rethrow;
                            reloadRetirement = null;
                          }
                          if (!valid() || !dialog.mounted)
                            return const VaultSettingsSaveResult(
                              saved: false,
                              staged: false,
                            );
                          final rechecked = await state_bridge
                              .readSessionWriteState(session, isCurrent: valid);
                          if (!valid() ||
                              !dialog.mounted ||
                              rechecked.dirty ||
                              rechecked.revision != state.revision)
                            return const VaultSettingsSaveResult(
                              saved: false,
                              staged: false,
                              error: '密码库状态已改变，设置输入已保留。请重试。',
                            );
                          reloadRequested = true;
                          Navigator.pop(dialog, VaultSettingsExit.close);
                        } on PlatformException {
                          return const VaultSettingsSaveResult(
                            saved: false,
                            staged: false,
                            error: '无法确认重新载入，请保留输入并重试',
                          );
                        }
                      }
                    } else if (choice == 'copy' && capturedDraft != null) {
                      final draft = capturedDraft!;
                      await runSessionCopy(
                        {...current!, 'selection': originalSelection},
                        onCopied: (selection) {
                          // Only this successful, operation-bound copy may carry the
                          // non-secret intent to its exact new selection.
                          if (!mounted ||
                              started != operation ||
                              sourceSelection != selection)
                            return;
                          pendingVaultSettingsDraft = (
                            selection: selection,
                            draft: draft,
                          );
                          if (route.isActive)
                            route.navigator?.removeRoute(route);
                        },
                      );
                    }
                    if (valid() && dialog.mounted) editorContext = dialog;
                    return const VaultSettingsSaveResult(
                      saved: false,
                      staged: false,
                      error: '设置尚未应用，表单输入已保留',
                    );
                  }
                  if (valid() &&
                      dialog.mounted &&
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
        settingsDialogRoutes.add(route);
        try {
          exit = await Navigator.of(context).push(route);
          await route.completed;
        } finally {
          settingsDialogRoutes.remove(route);
        }
        if (valid() && staged) {
          await loadGroups();
          if (valid()) await page(offset);
        }
      } on PlatformException catch (e) {
        if (valid()) setState(() => failure(e));
      } finally {
        editorContext = null;
        structureControllers = [];
        for (final controller in [
          nameController,
          itemsController,
          sizeController,
        ]) {
          controller?.clear();
          controller?.dispose();
        }
        if (mounted) {
          setState(() => editing = false);
        } else {
          editing = false;
        }
      }
      if (mounted &&
          started == operation &&
          sourceSelection == originalSelection &&
          identical(token, current) &&
          reloadRequested) {
        try {
          if (reloadRetirement != null) {
            await reloadRetirement!.execute();
            if (!mounted ||
                started != operation ||
                sourceSelection != originalSelection)
              return;
          }
          final reopened = await coreChannel.invokeMapMethod<String, dynamic>(
            'reload',
            {'selection': originalSelection},
          );
          if (!mounted || started != operation || reopened == null) return;
          setState(() {
            clearView();
            name = reopened['name'] as String?;
            sourceSelection = reopened['selection'] as String?;
            recovery = reopened['recovery'] as int? ?? 0;
            sourceNotice = reopened['readOnlyNotice'] as String?;
          });
        } on PlatformException catch (e) {
          if (mounted && started == operation) setState(() => failure(e));
        }
      }
      if (valid() && conflict) await resolveSaveConflict(started);
      if (valid() && exit == VaultSettingsExit.credentials)
        await changeCredentials();
    } finally {
      await reloadRetirement?.close();
    }
  }

  Future<void> changeCredentials() async {
    if (mutationBlocked) {
      setState(() => error = '无法确认上次修改结果，请关闭后重新打开密码库核对');
      return;
    }
    final current = token, started = operation;
    if (current == null ||
        current['editable'] != true ||
        busy ||
        editing ||
        leaving)
      return;
    final session = BridgeUnlockState.parse(current);
    if (session == null) return;
    bool valid() =>
        mounted && started == operation && identical(token, current);
    if (!authorized) {
      setState(() => busy = true);
      try {
        final granted = await authorizeSelectedEditing(current);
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
      var state = await readSaveState(session, isCurrent: valid);
      if (!valid()) return;
      if (state.phase == BridgeSavePhase.uncertain)
        throw PlatformException(code: 'core_15');
      if (state.phase == BridgeSavePhase.dirty &&
          state.revision > state.savedRevision) {
        final revision = state.revision;
        await saveSubmittedChangesForTask(current, revision.toInt(), valid);
        if (!valid()) return;
        state = await readSaveState(session, isCurrent: valid);
        if (!valid()) return;
        if (state.revision != revision ||
            state.phase != BridgeSavePhase.clean ||
            state.savedRevision != revision)
          throw PlatformException(code: 'credential_state_unavailable');
      }
      if (state.phase != BridgeSavePhase.clean ||
          state.revision != state.savedRevision) {
        setState(() => dirty = true);
        throw PlatformException(code: 'dirty');
      }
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
              try {
                final saved = await coordinator.run(
                  isCurrent: () => valid() && dialog.mounted,
                  execute: () => changeMasterPasswordCandidate(
                    session,
                    state,
                    proposed,
                    isCurrent: () => valid() && dialog.mounted,
                  ),
                  onAccepted: (_) {
                    staged = true;
                    pendingStructuralUndo = null;
                    pendingWorkspaceSave = null;
                    pendingWorkspaceSession = null;
                    pendingCredentialSave = coordinator;
                    pendingCredentialSession = current;
                    proposed = '';
                    secret.clear();
                    confirmation.clear();
                    setState(() => dirty = true);
                  },
                  save: (accepted) async {
                    await saveCurrentSession(
                      session,
                      expectedRevision: accepted,
                      isCurrent: () => valid() && dialog.mounted,
                    );
                  },
                );
                if (!valid() || !dialog.mounted) {
                  return CredentialsSaveResult(saved: false, staged: staged);
                }
                if (saved) {
                  credentialsSaved = true;
                  pendingCredentialSave = null;
                  pendingCredentialSession = null;
                  setState(() => dirty = false);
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
      if (valid()) setState(() => this.error = credentialsErrorMessage(error));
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

  Future<Map<String, dynamic>?> addAttachmentAndSave(
    Map<String, dynamic> current,
    String id,
    int revision,
    bool Function() isCurrent,
  ) async {
    final session = BridgeUnlockState.parse(current);
    if (session == null) return null;
    String? ownedToken;
    final receipt = AcceptedMutationSaveCoordinator();
    try {
      final state = await readSaveState(session, isCurrent: isCurrent);
      if (!isCurrent()) return null;
      if (state.phase != BridgeSavePhase.clean ||
          state.revision != state.savedRevision)
        throw PlatformException(code: 'dirty', message: '密码库状态已改变，请刷新附件列表后重试');
      if (state.revision != BigInt.from(revision))
        throw PlatformException(code: 'core_10', message: '条目已改变，请刷新附件列表后重试');
      Map<String, dynamic>? raw;
      try {
        raw = await coreChannel.invokeMapMethod<String, dynamic>(
          'stageAttachment',
          {'handle': session.handle, 'epoch': session.epoch},
        );
      } catch (_) {
        throw PlatformException(
          code: 'attachment_unavailable',
          message: '无法读取所选附件，请重新选择文件后重试',
        );
      }
      if (raw == null) return null;
      final attachment = DraftAttachment.parse(raw, staged: true);
      if (attachment == null)
        throw PlatformException(
          code: 'attachment_unavailable',
          message: '无法读取附件信息，请重新选择文件',
        );
      ownedToken = attachment.token;
      if (!isCurrent()) return null;
      while (isCurrent()) {
        try {
          final saved = await receipt.run(
            isCurrent: isCurrent,
            execute: () => workspace_bridge.addEntryAttachment(
              session,
              revision,
              id,
              ownedToken!,
              isCurrent: isCurrent,
            ),
            onAccepted: (_) {
              ownedToken = null;
              pendingStructuralUndo = null;
              pendingCredentialSave = null;
              pendingCredentialSession = null;
              pendingWorkspaceSave = receipt;
              pendingWorkspaceSession = current;
              setState(() => dirty = true);
            },
            save: (accepted) async {
              await saveCurrentSession(
                session,
                expectedRevision: accepted,
                isCurrent: isCurrent,
              );
            },
          );
          if (!saved || !isCurrent()) return null;
          pendingWorkspaceSave = null;
          pendingWorkspaceSession = null;
          setState(() => dirty = false);
          unawaited(refreshStructuralHistory());
          return {'dirty': false, 'authorized': true};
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
              return AlertDialog(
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
                  TextButton(
                    onPressed: () => Navigator.pop(dialog, false),
                    child: Text(staged ? '保留并关闭' : '取消'),
                  ),
                  FilledButton(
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
    } finally {
      final token = ownedToken;
      if (token != null) {
        if (isCurrent()) {
          try {
            await workspace_bridge.discardWorkspaceAttachmentTokens(session, [
              token,
            ], isCurrent: isCurrent);
          } catch (_) {}
        } else {
          discardNativeAttachmentTokens([token]);
        }
      }
    }
    return null;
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
    final session = BridgeUnlockState.parse(current)!;
    final initialRevision = detailRevision!;
    bool valid() =>
        mounted &&
        started == operation &&
        selected == id &&
        selectionRequest == selection;
    bool changed = false;
    editing = true;
    final route = DialogRoute<void>(
      context: context,
      barrierDismissible: false,
      builder: (dialog) {
        editorContext = dialog;
        return AttachmentsDialog(
          editable: current['editable'] == true && !selectedRecycled,
          initialRevision: initialRevision,
          preview: (name, revision) async {
            if (!valid()) return null;
            return attachment_bridge.previewEntryAttachmentText(
              session,
              id,
              revision,
              name,
              isCurrent: valid,
            );
          },
          refreshRevision: () async {
            final detail = await readEntryDetail(session, id);
            return valid() ? detail.revision.toInt() : null;
          },
          request: (offset, revision) async {
            if (!valid()) return null;
            return attachment_bridge.readEntryAttachments(
              session,
              id,
              revision,
              offset,
              isCurrent: valid,
            );
          },
          action: (method, args) async {
            if (!valid()) return false;
            if (method == 'exportAttachment') {
              final unlocked = BridgeUnlockState.parse(current);
              if (unlocked == null) return false;
              final exported = await attachment_export.exportEntryAttachment(
                session: unlocked,
                entryId: id,
                attachmentName: args['name'] as String,
                expectedRevision: BigInt.from(args['revision'] as int),
                isCurrent: valid,
              );
              return valid() && exported == true;
            }
            await saveSubmittedChangesForTask(
              current,
              args['revision'] as int,
              valid,
            );
            if (!valid()) return false;
            if (!authorized) {
              final granted = await authorizeSelectedEditing(current);
              if (!valid() || granted != true) return false;
              await refreshEditingState();
              if (!valid() || !authorized) return false;
            }
            final result = method == 'addAttachment'
                ? await addAttachmentAndSave(
                    current,
                    id,
                    args['revision'] as int,
                    valid,
                  )
                : await saveConfirmedMutation(
                    current,
                    jsonEncode({
                      'kind': 'remove_attachment',
                      'id': id,
                      ...args,
                    }),
                    isCurrent: valid,
                  );
            if (!valid() || result == null) return false;
            setState(() {
              dirty = result['dirty'] == true;
              authorized = result['authorized'] == true;
            });
            changed = true;
            return true;
          },
        );
      },
    );
    try {
      await Navigator.of(context).push(route);
      await route.completed;
      if (changed && valid()) {
        await page(0);
        if (mounted && started == operation) await selectRefreshedEntry(id);
      }
    } finally {
      editorContext = null;
      if (mounted)
        setState(() => editing = false);
      else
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
    final session = BridgeUnlockState.parse(current)!;
    final initialRevision = detailRevision!;
    final receipt = AcceptedMutationSaveCoordinator();
    editing = true;
    bool staged = false, conflict = false;
    (bool, int, int)? stagedHistory;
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
        Future<HistoryRestoreSaveResult> applyHistory(
          int index,
          int revision, {
          bool deleting = false,
        }) async {
          HistoryRestoreSaveResult failed([
            String? error,
            bool retryBlocked = false,
          ]) => HistoryRestoreSaveResult(
            saved: false,
            staged: staged,
            error: error,
            retryBlocked: retryBlocked,
          );
          if (!valid() || !dialog.mounted) return failed();
          if (staged && stagedHistory != (deleting, index, revision))
            return failed('上次历史修改尚未完成，请重试保存');
          try {
            if (!staged) {
              await saveSubmittedChangesForTask(
                current,
                revision,
                () => valid() && dialog.mounted,
              );
              if (!valid() || !dialog.mounted) return failed();
            }
            if (!authorized) {
              final granted = await authorizeSelectedEditing(current);
              if (!valid() || !dialog.mounted) return failed();
              if (granted != true)
                return failed(deleting ? '尚未授权保存，未删除历史版本' : '尚未授权保存，未恢复历史版本');
              await refreshEditingState();
              if (!valid() || !dialog.mounted || !authorized)
                return failed(deleting ? '尚未授权保存，未删除历史版本' : '尚未授权保存，未恢复历史版本');
            }
            final saved = await receipt.run(
              isCurrent: () => valid() && dialog.mounted,
              execute: () => history_bridge.mutateHistoryVersion(
                session,
                id,
                revision,
                index,
                deleting: deleting,
                isCurrent: () => valid() && dialog.mounted,
              ),
              onAccepted: (_) {
                staged = true;
                stagedHistory = (deleting, index, revision);
                for (final controller in controllers) {
                  controller.clear();
                }
                pendingStructuralUndo = null;
                pendingCredentialSave = null;
                pendingCredentialSession = null;
                pendingWorkspaceSave = receipt;
                pendingWorkspaceSession = current;
                setState(() => dirty = true);
              },
              save: (accepted) async {
                await saveCurrentSession(
                  session,
                  expectedRevision: accepted,
                  isCurrent: () => valid() && dialog.mounted,
                );
              },
            );
            if (!valid() || !dialog.mounted) return failed();
            if (saved) {
              pendingWorkspaceSave = null;
              pendingWorkspaceSession = null;
              setState(() => dirty = false);
              return const HistoryRestoreSaveResult(saved: true, staged: true);
            }
            return failed(staged ? '修改已保留，尚未写入密码库，请重试保存' : '尚未确认修改，请重试');
          } on PlatformException catch (error) {
            if (receipt.pendingRevision == null &&
                [
                  'mutation_unconfirmed',
                  'core_14',
                  'core_15',
                ].contains(error.code)) {
              return failed('无法确认历史修改结果，请关闭后重新打开密码库核对', true);
            }
            if (valid() &&
                dialog.mounted &&
                staged &&
                error.code == 'core_10') {
              conflict = true;
              Navigator.pop(dialog, false);
            }
            return failed(
              historyErrorMessage(error, staged: staged, deleting: deleting),
            );
          } catch (error) {
            return failed(
              historyErrorMessage(error, staged: staged, deleting: deleting),
            );
          }
        }

        return HistoryDialog(
          controllers: controllers,
          editable: current['editable'] == true,
          initialRevision: initialRevision,
          refreshRevision: () async {
            final detail = await readEntryDetail(session, id);
            return valid() ? detail.revision.toInt() : null;
          },
          page: (offset, revision) async {
            if (!valid()) return null;
            return history_bridge.readHistoryPage(
              session,
              id,
              revision,
              offset,
              isCurrent: valid,
            );
          },
          detail: (index, revision) async {
            if (!valid()) return null;
            return history_bridge.readHistoryDetail(
              session,
              id,
              revision,
              index,
              isCurrent: valid,
            );
          },
          field: (index, revision, name) async {
            if (!valid()) return null;
            return history_bridge.readHistoryField(
              session,
              id,
              revision,
              index,
              name,
              isCurrent: valid,
            );
          },
          restore: (index, revision) => applyHistory(index, revision),
          remove: (index, revision) =>
              applyHistory(index, revision, deleting: true),
        );
      },
    );
    try {
      await Navigator.of(context).push(route);
      await route.completed;
      if (staged && valid() && !conflict) {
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

  String fieldLabel(String key) =>
      const {
        'Title': '标题',
        'UserName': '用户名',
        'Password': '密码',
        'URL': '网址',
        'Notes': '备注',
      }[key] ??
      key;
  Widget entryIcon() => EntryAvatar(
    title: selectedTitle ?? '',
    bytes: selectedIconBytes,
    size: 48,
  );

  Widget contextPane(Widget child) => ExcludeFocus(
    excluding: workspaceOpen,
    child: IgnorePointer(ignoring: workspaceOpen, child: child),
  );

  Widget entryEditor() => workspaceLoading
      ? const Center(child: CircularProgressIndicator())
      : EntryWorkspace(
          fields: workspaceFields,
          onPresentationChanged: (name, value) {
            _pushWorkspaceDraft();
            setState(() {
              final existing = workspaceFields.where((field) => field.name == name).firstOrNull;
              if (existing != null) {
                existing.controller.text = value;
                existing.protected = false;
                existing.removed = false;
              } else {
                workspaceFields = [...workspaceFields, EntryDraftField(name, false, value, isNew: true)];
              }
            });
            recordWorkspaceChange(immediate: true);
          },
          creating: workspaceCreating,
          saving: workspaceSaving,
          staged: workspaceStaged,
          submissionBlocked: workspaceSubmissionBlocked,
          error: workspaceError,
          onSave: () => unawaited(commands.invoke(AppCommand.save)),
          onCancel: () => unawaited(closeEntryWorkspace()),
          onAddField: (name, protected) {
            setState(
              () => workspaceFields.add(
                EntryDraftField(name, protected, '', isNew: true),
              ),
            );
            recordWorkspaceChange(immediate: true);
          },
          template: workspaceTemplate,
          onTemplateSelected: selectWorkspaceTemplate,
          generatePassword: generatePassword,
          groupName: workspaceGroupLabel,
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
          onAddAttachment: stageWorkspaceAttachment,
          onRemoveAddedAttachment: removeWorkspaceAttachment,
          removedAttachments: workspaceRemovedAttachments,
          onToggleAttachmentRemoval: (name) =>
              draftAttachmentsController.toggleRemoval(workspaceInstance, name),
          tags: workspaceTags,
          onTagsChanged: setWorkspaceTags,
        );

  Widget detailPanel() => batchSelecting
      ? Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('已选择 ${batchIDs.length} 个条目'),
              if (batchIDs.isNotEmpty && !recycledGroup) ...[
                const SizedBox(height: 16),
                Wrap(
                  alignment: WrapAlignment.center,
                  spacing: 8,
                  children: [
                    TextButton.icon(
                      key: const Key('batch-copy'),
                      onPressed: commandHandler(AppCommand.batchCopy),
                      icon: const Icon(Icons.copy_outlined),
                      label: const Text('复制所选'),
                    ),
                    if (batchIDs.any((id) => !favoriteIDs.contains(id)))
                      TextButton.icon(
                        key: const Key('batch-favorite'),
                        onPressed: commandHandler(AppCommand.batchFavorite),
                        icon: const Icon(Icons.star_border),
                        label: const Text('收藏所选'),
                      ),
                    if (batchIDs.any(favoriteIDs.contains))
                      TextButton.icon(
                        key: const Key('batch-unfavorite'),
                        onPressed: commandHandler(AppCommand.batchUnfavorite),
                        icon: const Icon(Icons.star_outline),
                        label: const Text('取消收藏'),
                      ),
                  ],
                ),
              ],
            ],
          ),
        )
      : selected == null
      ? Center(
          child: Text('选择条目查看详情', style: Theme.of(context).textTheme.bodySmall),
        )
      : loadingDetail
      ? const Center(child: CircularProgressIndicator())
      : detailError != null
      ? Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(detailError!, textAlign: TextAlign.center),
                const SizedBox(height: 8),
                TextButton(
                  onPressed: busy || editing || leaving || selected == null
                      ? null
                      : () => selectEntry({
                          'id': selected,
                          'title': selectedTitle,
                          'username': selectedUsername,
                        }),
                  child: const Text('重试加载'),
                ),
              ],
            ),
          ),
        )
      : ListView(
          padding: const EdgeInsets.all(24),
          children: [
            WorkspaceHeader(
              title: Row(
                children: [
                  entryIcon(),
                  const SizedBox(width: 12),
                  Expanded(
                    child: SelectableText(
                      defaultTargetPlatform == TargetPlatform.macOS
                          ? (selectedTitle?.isNotEmpty == true
                                ? selectedTitle!
                                : '条目')
                          : '条目详情',
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                  ),
                ],
              ),
              actions: Wrap(
                alignment: WrapAlignment.end,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  IconButton(
                    key: const Key('favorite-entry'),
                    tooltip: favoriteIDs.contains(selected) ? '取消收藏' : '收藏',
                    onPressed: commandHandler(AppCommand.favoriteEntry),
                    icon: Icon(
                      favoriteIDs.contains(selected)
                          ? Icons.star
                          : Icons.star_border,
                      semanticLabel: favoriteIDs.contains(selected)
                          ? '取消收藏'
                          : '收藏',
                    ),
                  ),
                  if (defaultTargetPlatform == TargetPlatform.macOS) ...[
                    if (!selectedRecycled)
                      Tooltip(
                        message: token?['editable'] == true
                            ? '编辑条目'
                            : (sourceNotice ?? '当前密码库为只读，无法编辑条目'),
                        child: KButton(
                          '编辑',
                          kind: KButtonKind.quiet,
                          key: const Key('edit-entry-workspace'),
                          onPressed: commandHandler(AppCommand.editEntry),
                          icon: Icons.edit_outlined,
                        ),
                      ),
                    PopupMenuButton<String>(
                      key: const Key('entry-more-actions'),
                      tooltip: '更多条目操作',
                      enabled: [
                        'attachments',
                        'history',
                        'move',
                        'restore',
                        'trash',
                        'delete',
                      ].any(entryMenuEnabled),
                      icon: const Icon(
                        Icons.more_horiz,
                        semanticLabel: '更多条目操作',
                      ),
                      onSelected: (action) {
                        final command = entryMenuCommand(action);
                        if (command != null)
                          unawaited(commands.invoke(command));
                      },
                      itemBuilder: (_) => [
                        PopupMenuItem<String>(
                          value: 'attachments',
                          enabled: entryMenuEnabled('attachments'),
                          child: Text('附件…'),
                        ),
                        PopupMenuItem<String>(
                          value: 'history',
                          enabled: entryMenuEnabled('history'),
                          child: Text('历史记录…'),
                        ),
                        if (token?['editable'] == true) ...[
                          const PopupMenuDivider(),
                          if (!selectedRecycled)
                            PopupMenuItem<String>(
                              value: 'move',
                              enabled: entryMenuEnabled('move'),
                              child: Text('移动到…'),
                            ),
                          if (selectedRecycled)
                            PopupMenuItem<String>(
                              value: 'restore',
                              enabled: entryMenuEnabled('restore'),
                              child: Text('恢复条目'),
                            ),
                          PopupMenuItem(
                            value: selectedRecycled ? 'delete' : 'trash',
                            enabled: commands.isEnabled(
                              selectedRecycled
                                  ? AppCommand.deleteEntry
                                  : AppCommand.trashEntry,
                            ),
                            child: Text(selectedRecycled ? '永久删除…' : '移入回收站'),
                          ),
                        ],
                      ],
                    ),
                  ] else ...[
                    IconButton(
                      tooltip: '附件',
                      onPressed: commandHandler(AppCommand.attachments),
                      icon: const Icon(Icons.attach_file, semanticLabel: '附件'),
                    ),
                    IconButton(
                      tooltip: '历史记录',
                      onPressed: commandHandler(AppCommand.history),
                      icon: const Icon(Icons.history, semanticLabel: '历史记录'),
                    ),
                    if (token?['editable'] == true && selectedRecycled)
                      IconButton(
                        tooltip: '恢复条目',
                        onPressed: commandHandler(AppCommand.restoreEntry),
                        icon: const Icon(
                          Icons.restore_outlined,
                          semanticLabel: '恢复条目',
                        ),
                      ),
                    if (token?['editable'] == true)
                      IconButton(
                        tooltip: selectedRecycled ? '永久删除条目' : '移入回收站',
                        onPressed: commandHandler(
                          selectedRecycled
                              ? AppCommand.deleteEntry
                              : AppCommand.trashEntry,
                        ),
                        icon: Icon(
                          Icons.delete_outline,
                          semanticLabel: selectedRecycled ? '永久删除条目' : '移入回收站',
                        ),
                      ),
                    if (token?['editable'] == true)
                      IconButton(
                        tooltip: '移动条目',
                        onPressed: commandHandler(AppCommand.moveEntry),
                        icon: const Icon(
                          Icons.drive_file_move_outlined,
                          semanticLabel: '移动条目',
                        ),
                      ),
                    Tooltip(
                      message: token?['editable'] == true
                          ? '编辑条目'
                          : (sourceNotice ?? '当前密码库为只读，无法编辑条目'),
                      child: TextButton.icon(
                        key: const Key('edit-entry-workspace'),
                        onPressed: commandHandler(AppCommand.editEntry),
                        icon: const Icon(Icons.edit_note_outlined),
                        label: const Text('编辑条目'),
                      ),
                    ),
                  ],
                ],
              ),
            ),
            if (selectedEntryGroupLabel case final groupLabel?) ...[
              const SizedBox(height: 16),
              Row(children: [
                Tooltip(message: entryTypeInfo(entries.where((entry) => entry['id'] == selected).firstOrNull?['entryType'] as String?).$1, child: Icon(entryTypeInfo(entries.where((entry) => entry['id'] == selected).firstOrNull?['entryType'] as String?).$2, size: 14, color: entryDesign(context).secondary)),
                const SizedBox(width: 8),
                Expanded(child: Text(
                groupLabel,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              )),
              ]),
            ],
            if (selectedTags.isNotEmpty ||
                selectedInheritedTags.isNotEmpty) ...[
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 4,
                children: [
                  for (final tag in selectedTags)
                    Chip(
                      key: Key('tag-$tag'),
                      label: Text(tag),
                      visualDensity: VisualDensity.compact,
                    ),
                  for (final tag in selectedInheritedTags)
                    Chip(
                      key: Key('inherited-tag-$tag'),
                      avatar: const Icon(
                        Icons.subdirectory_arrow_right,
                        size: 16,
                      ),
                      label: Text('$tag · 继承'),
                      visualDensity: VisualDensity.compact,
                      side: BorderSide(
                        color: Theme.of(context).colorScheme.outline,
                      ),
                    ),
                ],
              ),
            ],
            if (revealed.isNotEmpty) ...[
              const SizedBox(height: 8),
              const Text('已显示的字段将在 30 秒后隐藏'),
            ],
            const SizedBox(height: 16),
            if (totpError != null && !selectedRecycled)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Row(
                  children: [
                    Expanded(child: Text(totpError!)),
                    TextButton(
                      onPressed: busy || editing || copyingTotp
                          ? null
                          : totpCopyFailed && totp?.validAt(totpUnixNow) == true
                          ? copyTotp
                          : loadTotp,
                      child: Text(
                        totpCopyFailed && totp?.validAt(totpUnixNow) == true
                            ? '重试复制'
                            : '重试加载',
                      ),
                    ),
                  ],
                ),
              ),
            if (totp?.validAt(totpUnixNow) == true && !selectedRecycled)
              Padding(
                key: const Key('totp-panel'),
                padding: const EdgeInsets.only(bottom: 20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Text(
                          '验证码',
                          style: Theme.of(context).textTheme.labelLarge,
                        ),
                        const Spacer(),
                        IconButton(
                          key: const Key('copy-totp'),
                          tooltip: '复制验证码',
                          onPressed:
                              busy ||
                                  editing ||
                                  copyingTotp ||
                                  totp?.validAt(totpUnixNow) != true
                              ? null
                              : copyTotp,
                          icon: const Icon(
                            Icons.copy_outlined,
                            semanticLabel: '复制验证码',
                          ),
                        ),
                      ],
                    ),
                    Text(
                      totp!.code,
                      semanticsLabel: '验证码 ${totp!.code.split('').join(' ')}',
                      style: Theme.of(context).textTheme.headlineSmall
                          ?.copyWith(
                            letterSpacing: 2,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      totpRemaining > 5
                          ? '$totpRemaining 秒后更新'
                          : totpRemaining > 0
                          ? '$totpRemaining 秒后更新 · 即将更新'
                          : '正在更新…',
                      style: TextStyle(
                        color: totpRemaining > 0 && totpRemaining <= 5
                            ? Theme.of(context).colorScheme.error
                            : Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                    ),
                    const Divider(),
                  ],
                ),
              ),
            detailFieldGroups(),
          ],
        );
  Widget detailField(Map<String, dynamic> field) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                fieldLabel(field['name'] as String),
                style: Theme.of(context).textTheme.bodySmall
                    ?.copyWith(color: Theme.of(context).colorScheme.primary),
              ),
            ),
            if (field['name'] == 'URL')
              IconButton(
                key: const Key('open-entry-url'),
                tooltip: '打开网址',
                onPressed: busy || editing || leaving || openingURL
                    ? null
                    : openWebsite,
                icon: const Icon(Icons.open_in_new, semanticLabel: '打开网址'),
              ),
            if (field['protected'] == true ||
                (field['name'] != 'URL' &&
                    (defaultTargetPlatform != TargetPlatform.macOS ||
                        field['name'] != 'UserName')))
              IconButton(
                tooltip: revealed.containsKey(field['name']) ? '隐藏' : '查看',
                onPressed: () => fieldAction(field['name'] as String),
                icon: Icon(
                  revealed.containsKey(field['name'])
                      ? Icons.visibility_off_outlined
                      : Icons.visibility_outlined,
                  semanticLabel:
                      '${revealed.containsKey(field['name']) ? '隐藏' : '查看'}${fieldLabel(field['name'] as String)}',
                ),
              ),
            IconButton(
              tooltip: '复制',
              onPressed: () => fieldAction(field['name'] as String, copy: true),
              icon: Icon(
                Icons.copy_outlined,
                semanticLabel: '复制${fieldLabel(field['name'] as String)}',
              ),
            ),
          ],
        ),
        if (defaultTargetPlatform == TargetPlatform.macOS &&
            field['name'] == 'UserName' &&
            field['protected'] != true &&
            selectedUsername != null)
          SelectableText(selectedUsername!)
        else if (field['name'] == 'URL' &&
            field['protected'] != true &&
            selectedURL != null)
          SelectableText(selectedURL!)
        else if (revealed.containsKey(field['name']))
          Text(revealed[field['name']]!)
        else
          Text(
            field['protected'] == true ? '••••••••' : '点击查看',
            style: TextStyle(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
      ],
    ),
  );

  Widget detailFieldGroups() {
    final visible = fields
        .where(
          (field) =>
              field['empty'] != true &&
              field['name'] != 'otp' &&
              !isEntryPresentationField(field['name'] as String) &&
              (defaultTargetPlatform != TargetPlatform.macOS ||
                  field['name'] != 'Title'),
        )
        .toList();
    final credentials = visible
        .where(
          (field) => field['name'] == 'UserName' || field['name'] == 'Password',
        )
        .toList();
    final other = visible
        .where(
          (field) => field['name'] != 'UserName' && field['name'] != 'Password',
        )
        .toList();
    final d = KDesign.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (credentials.isNotEmpty) ...[
          DecoratedBox(
            decoration: ShapeDecoration(
              color: d.surface,
              shape: RoundedSuperellipseBorder(
                borderRadius: BorderRadius.circular(KRadius.notice),
                side: BorderSide(color: d.separator),
              ),
            ),
            child: Column(
              children: [
                for (var i = 0; i < credentials.length; i++) ...[
                  if (i > 0) Divider(height: 1, color: d.separator),
                  detailField(credentials[i]),
                ],
              ],
            ),
          ),
          const SizedBox(height: 16),
        ],
        for (final field in other) detailField(field),
      ],
    );
  }

  Widget? entryFeedback() {
    final message = error ?? sourceNotice;
    if (message == null) return null;
    return KNotice(
      message,
      key: const Key('entry-feedback'),
      kind: error != null ? KNoticeKind.error : KNoticeKind.info,
      action: vaultReselectionAvailable
          ? KButton(
              '重新选择',
              kind: KButtonKind.quiet,
              onPressed: commandHandler(AppCommand.open),
            )
          : null,
    );
  }

  @override
  Widget build(BuildContext context) {
    final showQuickUnlock =
        quickStatusCurrent &&
        quickStatus?.available == true &&
        quickStatus?.state.canAuthenticate == true &&
        (recovery == 0 || recovery == 2);
    final quickStamp =
        '$operation/$sourceSelection/${token?['handle']}/${token?['epoch']}/$dirty/$mutationBlocked/$busy/$editing/$leaving';
    if (quickQueryStamp != quickStamp) {
      quickQueryStamp = quickStamp;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && quickQueryStamp == quickStamp)
          unawaited(refreshQuickUnlock());
      });
    }
    final navigation = ref.watch(windowNavigationProvider);
    ref.watch(windowSessionProvider);
    ref.watch(draftFormProvider);
    ref.watch(draftHistoryProvider);
    ref.watch(draftLifecycleProvider);
    ref.watch(draftAttachmentsProvider);
    final draftSaveAvailable =
        workspaceOpen && commands.isEnabled(AppCommand.save);
    final commandAvailability = <String, bool>{
      for (final entry in nativeCommands.entries)
        entry.key: commands.isEnabled(entry.value),
    };
    final presentationToken = token, presentationSelection = sourceSelection;
    final presentationOperation = operation;
    final documentEdited = token != null && (dirty || hasWorkspaceEdits);
    final interfaceState =
        '$presentationOperation/$documentEdited/$sourceSelection/${token?['handle']}/${token?['epoch']}/${busy || editing || leaving}/$draftSaveAvailable/${token == null}/${undoEnabled(false)}/${undoEnabled(true)}/${undoTitle(false)}/${undoTitle(true)}/${textUndoFocus || secureUndoFocus}/$selectionRequest/$canActivateEntrySelection/$canRecycleEntrySelection/$commandAvailability/${quickPresentation.toMap()}';
    if (interfaceState != reportedInterfaceState) {
      reportedInterfaceState = interfaceState;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted ||
            reportedInterfaceState != interfaceState ||
            !identical(presentationToken, token) ||
            presentationSelection != sourceSelection ||
            presentationOperation != operation)
          return;
        unawaited(
          coreChannel
              .invokeMethod<void>('interfaceState', {
                'selection': presentationSelection,
                'quickUnlock': quickPresentation.toMap(),
                'documentEdited': documentEdited,
                'commandAvailability': commandAvailability,
                'blocked': busy || editing || leaving,
                'draftSaveAvailable': draftSaveAvailable,
                'handle': presentationToken?['handle'],
                'epoch': presentationToken?['epoch'],
                'entryActionStamp': selectionRequest,
                'entryEditAvailable': commands.isEnabled(
                  AppCommand.entryEditSelection,
                ),
                'recycleSelectionAvailable': commands.isEnabled(
                  AppCommand.recycleSelection,
                ),
                'undoAvailable': undoEnabled(false),
                'redoAvailable': undoEnabled(true),
                'undoTitle': undoTitle(false),
                'redoTitle': undoTitle(true),
                'undoContext': textUndoFocus || secureUndoFocus
                    ? 'input'
                    : workspaceOpen
                    ? 'draft'
                    : token == null
                    ? 'blocked'
                    : 'vault',
              })
              .catchError((Object _) {}),
        );
      });
    }
    final unlocked = token != null;
    final compactWindow = MediaQuery.sizeOf(context).width < 820;
    return CallbackShortcuts(
      bindings: {
        EntrySelectionActivator(
          LogicalKeyboardKey.enter,
          enabled: () => canActivateEntrySelection,
        ): () =>
            unawaited(commands.invoke(AppCommand.entryEditSelection)),
        EntrySelectionActivator(
          LogicalKeyboardKey.numpadEnter,
          enabled: () => canActivateEntrySelection,
        ): () =>
            unawaited(commands.invoke(AppCommand.entryEditSelection)),
        EntrySelectionActivator(
          LogicalKeyboardKey.backspace,
          meta: true,
          enabled: () => canRecycleEntrySelection,
        ): () =>
            unawaited(commands.invoke(AppCommand.recycleSelection)),
        const SingleActivator(LogicalKeyboardKey.keyZ, meta: true): () =>
            unawaited(commands.invoke(AppCommand.undo)),
        const SingleActivator(
          LogicalKeyboardKey.keyZ,
          meta: true,
          shift: true,
        ): () =>
            unawaited(commands.invoke(AppCommand.redo)),
        const SingleActivator(LogicalKeyboardKey.arrowDown): () {
          moveSelectionBy(1);
        },
        const SingleActivator(LogicalKeyboardKey.arrowUp): () {
          moveSelectionBy(-1);
        },
        const SingleActivator(LogicalKeyboardKey.escape): () {
          if (workspaceOpen) {
            unawaited(closeEntryWorkspace());
          } else if (editing) {
            dismissEditor();
          }
        },
        const SingleActivator(LogicalKeyboardKey.keyF, meta: true): () {
          unawaited(commands.invoke(AppCommand.find));
        },
        const SingleActivator(LogicalKeyboardKey.comma, meta: true): () {
          unawaited(commands.invoke(AppCommand.settings));
        },
        const SingleActivator(LogicalKeyboardKey.keyN, meta: true): () {
          unawaited(commands.invoke(AppCommand.newEntry));
        },
        const SingleActivator(
          LogicalKeyboardKey.keyN,
          meta: true,
          shift: true,
        ): () {
          unawaited(commands.invoke(AppCommand.newVault));
        },
        const SingleActivator(
          LogicalKeyboardKey.keyS,
          meta: true,
          shift: true,
        ): () {
          unawaited(commands.invoke(AppCommand.saveAs));
        },
        const SingleActivator(LogicalKeyboardKey.keyS, meta: true): () {
          unawaited(commands.invoke(AppCommand.save));
        },
        const SingleActivator(LogicalKeyboardKey.keyO, meta: true): () {
          unawaited(commands.invoke(AppCommand.open));
        },
        const SingleActivator(LogicalKeyboardKey.keyL, meta: true): () {
          unawaited(commands.invoke(AppCommand.lock));
        },
      },
      child: Focus(
        autofocus: true,
        child: Theme(
          data: token == null
              ? entryDesign(context).theme()
              : Theme.of(context),
          child: Scaffold(
            backgroundColor: KDesign.of(context).surface,
            appBar: defaultTargetPlatform == TargetPlatform.macOS
                ? null
                : AppBar(
                    title: defaultTargetPlatform == TargetPlatform.macOS
                        ? null
                        : Text(
                            '${token == null ? (name ?? 'Keeplune') : (vaultName?.isNotEmpty == true ? vaultName! : '密码库')}${dirty ? ' · 未保存' : ''}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                    actions: [
                      if (compactWindow)
                        PopupMenuButton<String>(
                          key: const Key('compact-actions'),
                          tooltip: '更多操作',
                          onSelected: (action) {
                            final command = compactMenuCommand(action);
                            if (command != null)
                              unawaited(commands.invoke(command));
                          },
                          itemBuilder: (_) => [
                            PopupMenuItem(
                              value: 'preferences',
                              enabled: compactMenuEnabled('preferences'),
                              child: const Text('设置…'),
                            ),
                            PopupMenuItem(
                              value: 'new-vault',
                              enabled: compactMenuEnabled('new-vault'),
                              child: const Text('新建密码库…'),
                            ),
                            PopupMenuItem(
                              value: 'open',
                              enabled: compactMenuEnabled('open'),
                              child: const Text('打开密码库…'),
                            ),
                            if (unlocked && token?['editable'] == true) ...[
                              PopupMenuItem(
                                value: 'save',
                                enabled: compactMenuEnabled('save'),
                                child: const Text('保存'),
                              ),
                              PopupMenuItem(
                                value: 'save-as',
                                enabled: compactMenuEnabled('save-as'),
                                child: const Text('另存为…'),
                              ),
                              PopupMenuItem(
                                value: 'vault-settings',
                                enabled: compactMenuEnabled('vault-settings'),
                                child: const Text('当前密码库设置…'),
                              ),
                            ],
                            if (name != null || unlocked || busy)
                              PopupMenuItem(
                                value: 'lock',
                                enabled: compactMenuEnabled('lock'),
                                child: Text('锁定'),
                              ),
                            if (sourceSelection != null)
                              PopupMenuItem(
                                value: 'close-vault',
                                enabled: compactMenuEnabled('close-vault'),
                                child: const Text('关闭密码库'),
                              ),
                          ],
                        ),
                      if (compactWindow) recentMenu(),
                      if (!compactWindow) ...[
                        IconButton(
                          key: const Key('preferences'),
                          tooltip: '设置',
                          onPressed: commands.isEnabled(AppCommand.settings)
                              ? () => commands.invoke(AppCommand.settings)
                              : null,
                          icon: const Icon(
                            Icons.settings_outlined,
                            semanticLabel: '设置',
                          ),
                        ),
                        IconButton(
                          key: const Key('new-vault'),
                          tooltip: '新建密码库',
                          onPressed: commands.isEnabled(AppCommand.newVault)
                              ? () => commands.invoke(AppCommand.newVault)
                              : null,
                          icon: const Icon(
                            Icons.note_add_outlined,
                            semanticLabel: '新建密码库',
                          ),
                        ),
                        if (unlocked && token?['editable'] == true)
                          PopupMenuButton<String>(
                            tooltip: '密码库操作',
                            icon: const Icon(
                              Icons.more_vert,
                              semanticLabel: '密码库操作',
                            ),
                            enabled:
                                commands.isEnabled(AppCommand.saveAs) ||
                                commands.isEnabled(AppCommand.vaultSettings),
                            onSelected: (value) {
                              if (value == 'save-as')
                                unawaited(commands.invoke(AppCommand.saveAs));
                              if (value == 'vault-settings')
                                unawaited(
                                  commands.invoke(AppCommand.vaultSettings),
                                );
                            },
                            itemBuilder: (_) => [
                              PopupMenuItem(
                                value: 'save-as',
                                enabled: commands.isEnabled(AppCommand.saveAs),
                                child: Text('另存为…'),
                              ),
                              PopupMenuItem(
                                value: 'vault-settings',
                                enabled: commands.isEnabled(
                                  AppCommand.vaultSettings,
                                ),
                                child: Text('当前密码库设置…'),
                              ),
                            ],
                          ),
                        if (unlocked && token?['editable'] == true)
                          TextButton.icon(
                            key: const Key('new-entry'),
                            onPressed: commands.isEnabled(AppCommand.newEntry)
                                ? () => commands.invoke(AppCommand.newEntry)
                                : null,
                            icon: const Icon(Icons.add),
                            label: const Text('新建条目'),
                          ),
                        if (unlocked && token?['editable'] == true)
                          TextButton.icon(
                            key: const Key('save'),
                            onPressed: commands.isEnabled(AppCommand.save)
                                ? () => commands.invoke(AppCommand.save)
                                : null,
                            icon: const Icon(Icons.save_outlined),
                            label: const Text('保存'),
                          ),
                        if (name != null || unlocked || busy)
                          TextButton.icon(
                            key: const Key('lock'),
                            onPressed: commandHandler(AppCommand.lock),
                            icon: const Icon(Icons.lock_outline),
                            label: const Text('锁定'),
                          ),
                        TextButton.icon(
                          key: const Key('open'),
                          onPressed: commands.isEnabled(AppCommand.open)
                              ? () => commands.invoke(AppCommand.open)
                              : null,
                          icon: const Icon(Icons.folder_open),
                          label: const Text('打开密码库'),
                        ),
                        recentMenu(),
                        const SizedBox(width: 16),
                      ],
                    ],
                  ),
            body: Column(
              children: [
                if (sourceNotice != null && token != null)
                  MaterialBanner(
                    key: const Key('read-only-notice'),
                    content: Text(sourceNotice!),
                    actions: [
                      TextButton(
                        onPressed: commands.isEnabled(AppCommand.open)
                            ? () => commands.invoke(AppCommand.open)
                            : null,
                        child: const Text('重新打开'),
                      ),
                    ],
                  ),
                if (error != null && !showPasswordError && token != null)
                  MaterialBanner(
                    key: const Key('error'),
                    content: Semantics(liveRegion: true, child: Text(error!)),
                    actions: [
                      if (vaultReselectionAvailable)
                        TextButton(
                          onPressed: commands.isEnabled(AppCommand.open)
                              ? () =>
                                    unawaited(commands.invoke(AppCommand.open))
                              : null,
                          child: const Text('重新选择密码库'),
                        ),
                      if (savedContentReloadAvailable)
                        TextButton(
                          onPressed: busy || editing || token == null
                              ? null
                              : () => unawaited(reloadSavedContent()),
                          child: const Text('重新加载'),
                        ),
                      TextButton(
                        onPressed: () => setState(() {
                          error = null;
                          vaultReselectionAvailable = false;
                          savedContentReloadAvailable = false;
                        }),
                        child: const Text('关闭'),
                      ),
                    ],
                  ),
                Expanded(
                  child: unlocked
                      ? LayoutBuilder(
                          builder: (context, constraints) {
                            final width = constraints.maxWidth;
                            final wide = width >= sidebarWidth + 260 + 320 + 12;
                            final medium = width >= 820 && !wide;
                            final narrow = !wide && !medium;
                            final showSidebar = workspaceOpen && narrow
                                ? false
                                : narrow
                                ? navigation.pane == NavigationPane.groups
                                : medium && selected != null
                                ? navigation.mediumSidebarRequested
                                : navigation.sidebarVisible;
                            final showList =
                                (!workspaceOpen || !narrow) &&
                                (!narrow ||
                                    navigation.pane == NavigationPane.entries);
                            final showDetail =
                                workspaceOpen ||
                                wide ||
                                (medium && !showSidebar) ||
                                (narrow &&
                                    navigation.pane == NavigationPane.detail);
                            final maxListWidth =
                                (width -
                                        (showSidebar ? sidebarWidth + 6 : 0) -
                                        6 -
                                        320)
                                    .clamp(260.0, 480.0)
                                    .toDouble();
                            final effectiveListWidth = entryListWidth
                                .clamp(260.0, maxListWidth)
                                .toDouble();
                            return Row(
                              children: [
                                if (showSidebar)
                                  contextPane(
                                    Container(
                                      key: const Key('sidebar-pane'),
                                      width: narrow ? width : sidebarWidth,
                                      child: Material(
                                        color: Theme.of(context)
                                            .colorScheme
                                            .surfaceContainer,
                                        child: Padding(
                                          padding: const EdgeInsets.all(12),
                                          child: Column(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            children: [
                                              if (narrow)
                                                Align(
                                                  alignment:
                                                      Alignment.centerLeft,
                                                  child: TextButton.icon(
                                                    key: const Key(
                                                      'groups-to-list',
                                                    ),
                                                    onPressed: () =>
                                                        navigationController
                                                            .showPane(
                                                              NavigationPane
                                                                  .entries,
                                                            ),
                                                    icon: const Icon(
                                                      Icons.arrow_back,
                                                    ),
                                                    label: const Text('条目'),
                                                  ),
                                                ),
                                              ListTile(
                                                minTileHeight: 38,
                                                selectedTileColor: KDesign.of(
                                                  context,
                                                ).navigationSelection,
                                                selectedColor: KDesign.of(
                                                  context,
                                                ).onNavigationSelection,
                                                minVerticalPadding: 0,
                                                visualDensity:
                                                    VisualDensity.standard,
                                                contentPadding:
                                                    const EdgeInsets.symmetric(
                                                      horizontal: 12,
                                                    ),
                                                selected:
                                                    selectedGroup == null &&
                                                    !favoritesOnly &&
                                                    !recentOnly &&
                                                    tagFilter == null,
                                                leading: const Icon(
                                                  Icons.key_outlined,
                                                ),
                                                title: const Text('全部条目'),
                                                onTap: () => chooseGroup(null),
                                              ),
                                              ListTile(
                                                minTileHeight: 38,
                                                selectedTileColor: KDesign.of(
                                                  context,
                                                ).navigationSelection,
                                                selectedColor: KDesign.of(
                                                  context,
                                                ).onNavigationSelection,
                                                minVerticalPadding: 0,
                                                visualDensity:
                                                    VisualDensity.standard,
                                                key: const Key(
                                                  'favorites-filter',
                                                ),
                                                contentPadding:
                                                    const EdgeInsets.symmetric(
                                                      horizontal: 12,
                                                    ),
                                                selected: favoritesOnly,
                                                leading: const Icon(
                                                  Icons.star_outline,
                                                ),
                                                title: const Text('收藏'),
                                                trailing: favoriteIDs.isEmpty
                                                    ? null
                                                    : Text(
                                                        '${favoriteIDs.length}',
                                                      ),
                                                onTap: busy || editing
                                                    ? null
                                                    : () async {
                                                        setState(() {
                                                          selectedGroup = null;
                                                          favoritesOnly =
                                                              !favoritesOnly;
                                                          recentOnly = false;
                                                          tagFilter = null;
                                                          clearSelection();
                                                          navigationController
                                                              .showPane(
                                                                NavigationPane
                                                                    .entries,
                                                              );
                                                        });
                                                        await page(0);
                                                      },
                                              ),
                                              ListTile(
                                                minTileHeight: 38,
                                                selectedTileColor: KDesign.of(
                                                  context,
                                                ).navigationSelection,
                                                selectedColor: KDesign.of(
                                                  context,
                                                ).onNavigationSelection,
                                                minVerticalPadding: 0,
                                                visualDensity:
                                                    VisualDensity.standard,
                                                key: const Key('recent-filter'),
                                                contentPadding:
                                                    const EdgeInsets.symmetric(
                                                      horizontal: 12,
                                                    ),
                                                selected: recentOnly,
                                                leading: const Icon(
                                                  Icons.history,
                                                ),
                                                title: const Text('最近使用'),
                                                trailing: recentEntryIDs.isEmpty
                                                    ? null
                                                    : Text(
                                                        '${recentEntryIDs.length}',
                                                      ),
                                                onTap: busy || editing
                                                    ? null
                                                    : () async {
                                                        setState(() {
                                                          selectedGroup = null;
                                                          recentOnly =
                                                              !recentOnly;
                                                          favoritesOnly = false;
                                                          tagFilter = null;
                                                          clearSelection();
                                                          navigationController
                                                              .showPane(
                                                                NavigationPane
                                                                    .entries,
                                                              );
                                                        });
                                                        await page(0);
                                                      },
                                              ),
                                              ListTile(
                                                minTileHeight: 38,
                                                selectedTileColor: KDesign.of(
                                                  context,
                                                ).navigationSelection,
                                                selectedColor: KDesign.of(
                                                  context,
                                                ).onNavigationSelection,
                                                minVerticalPadding: 0,
                                                visualDensity:
                                                    VisualDensity.standard,
                                                key: const Key('tag-filter'),
                                                contentPadding:
                                                    const EdgeInsets.symmetric(
                                                      horizontal: 12,
                                                    ),
                                                selected: tagFilter != null,
                                                leading: const Icon(
                                                  Icons.label_outline,
                                                ),
                                                title: Text(
                                                  tagFilter == null
                                                      ? '按标签筛选'
                                                      : '标签：$tagFilter',
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                ),
                                                onTap: busy || editing
                                                    ? null
                                                    : filterByTag,
                                              ),
                                              Expanded(
                                                child: ListView(
                                                  children: [
                                                    for (final group
                                                        in visibleGroups())
                                                      groupDragSurface(
                                                        group,
                                                        ListTile(
                                                          minTileHeight: 38,
                                                          selectedTileColor:
                                                              KDesign.of(
                                                                context,
                                                              ).navigationSelection,
                                                          selectedColor: KDesign.of(
                                                            context,
                                                          ).onNavigationSelection,
                                                          minVerticalPadding: 0,
                                                          visualDensity:
                                                              VisualDensity
                                                                  .standard,
                                                          key: ValueKey(
                                                            'group-${group['id']}',
                                                          ),
                                                          dense: true,
                                                          selected:
                                                              selectedGroup ==
                                                              group['id'],
                                                          contentPadding:
                                                              EdgeInsets.only(
                                                                right: 12,
                                                                left:
                                                                    12 +
                                                                    groupIndent(
                                                                      group,
                                                                    ),
                                                              ),
                                                          leading:
                                                              groupHasChildren(
                                                                group,
                                                              )
                                                              ? IconButton(
                                                                  key: Key(
                                                                    'group-disclosure-${group['id']}',
                                                                  ),
                                                                  tooltip:
                                                                      collapsedGroups
                                                                          .contains(
                                                                            group['id'],
                                                                          )
                                                                      ? '展开分组'
                                                                      : '折叠分组',
                                                                  onPressed: () => setState(() {
                                                                    final id =
                                                                        group['id']
                                                                            as String;
                                                                    if (!collapsedGroups
                                                                        .add(
                                                                          id,
                                                                        )) {
                                                                      collapsedGroups
                                                                          .remove(
                                                                            id,
                                                                          );
                                                                    }
                                                                  }),
                                                                  icon: Icon(
                                                                    collapsedGroups.contains(
                                                                          group['id'],
                                                                        )
                                                                        ? Icons
                                                                              .chevron_right
                                                                        : Icons
                                                                              .expand_more,
                                                                    size: 18,
                                                                  ),
                                                                )
                                                              : Icon(
                                                                  group['recycle_bin'] ==
                                                                          true
                                                                      ? Icons
                                                                            .delete_outline
                                                                      : Icons
                                                                            .folder_outlined,
                                                                  size: 18,
                                                                ),
                                                          title: Tooltip(
                                                            message:
                                                                '${group['path'] ?? group['name']} · 第 ${group['depth']} 层',
                                                            child: Text(
                                                              (group['name']
                                                                          as String)
                                                                      .isEmpty
                                                                  ? '密码库'
                                                                  : group['name']
                                                                        as String,
                                                              overflow:
                                                                  TextOverflow
                                                                      .ellipsis,
                                                            ),
                                                          ),
                                                          onTap: () =>
                                                              chooseGroup(
                                                                group['id']
                                                                    as String,
                                                              ),
                                                          trailing:
                                                              token?['editable'] ==
                                                                      true &&
                                                                  (((group['depth']
                                                                                  as int?) ??
                                                                              0) <=
                                                                          1 ||
                                                                      selectedGroup ==
                                                                          group['id'])
                                                              ? PopupMenuButton<
                                                                  String
                                                                >(
                                                                  tooltip:
                                                                      '分组操作',
                                                                  icon: const Icon(
                                                                    Icons
                                                                        .more_vert,
                                                                    semanticLabel:
                                                                        '分组操作',
                                                                  ),
                                                                  enabled:
                                                                      groupMenuAvailable(
                                                                        group,
                                                                      ),
                                                                  itemBuilder: (_) => [
                                                                    if (group['recycle_bin'] !=
                                                                            true &&
                                                                        group['recycled'] !=
                                                                            true)
                                                                      PopupMenuItem(
                                                                        value: 'new-child',
                                                                        enabled:
                                                                            groupMenuEnabled(
                                                                              'new-child',
                                                                              group,
                                                                            ),
                                                                        child:
                                                                            Text(
                                                                              '新建子分组…',
                                                                            ),
                                                                      ),
                                                                    PopupMenuItem(
                                                                      value: 'rename',
                                                                      enabled:
                                                                          groupMenuEnabled(
                                                                            'rename',
                                                                            group,
                                                                          ),
                                                                      child:
                                                                          Text(
                                                                            '重命名',
                                                                          ),
                                                                    ),
                                                                    if (group['parent'] !=
                                                                            null &&
                                                                        group['recycle_bin'] !=
                                                                            true)
                                                                      PopupMenuItem(
                                                                        value: 'move',
                                                                        enabled:
                                                                            groupMenuEnabled(
                                                                              'move',
                                                                              group,
                                                                            ),
                                                                        child:
                                                                            Text(
                                                                              '移动到…',
                                                                            ),
                                                                      ),
                                                                    if (group['recycle_bin'] ==
                                                                        true)
                                                                      PopupMenuItem(
                                                                        value: 'empty_recycle_bin',
                                                                        enabled:
                                                                            groupMenuEnabled(
                                                                              'empty_recycle_bin',
                                                                              group,
                                                                            ),
                                                                        child:
                                                                            Text(
                                                                              '清空回收站…',
                                                                            ),
                                                                      )
                                                                    else if (group['parent'] !=
                                                                            null &&
                                                                        group['recycled'] ==
                                                                            true) ...[
                                                                      PopupMenuItem(
                                                                        value: 'restore_group',
                                                                        enabled:
                                                                            groupMenuEnabled(
                                                                              'restore_group',
                                                                              group,
                                                                            ),
                                                                        child:
                                                                            Text(
                                                                              '恢复分组',
                                                                            ),
                                                                      ),
                                                                      PopupMenuItem(
                                                                        value: 'delete_group',
                                                                        enabled:
                                                                            groupMenuEnabled(
                                                                              'delete_group',
                                                                              group,
                                                                            ),
                                                                        child:
                                                                            Text(
                                                                              '永久删除…',
                                                                            ),
                                                                      ),
                                                                    ] else if (group['parent'] !=
                                                                        null)
                                                                      PopupMenuItem(
                                                                        value: 'trash_group',
                                                                        enabled:
                                                                            groupMenuEnabled(
                                                                              'trash_group',
                                                                              group,
                                                                            ),
                                                                        child:
                                                                            Text(
                                                                              '移入回收站',
                                                                            ),
                                                                      ),
                                                                  ],
                                                                  onSelected: (action) =>
                                                                      action ==
                                                                          'new-child'
                                                                      ? dispatchGroupEditor(
                                                                          parent:
                                                                              group['id'] as String,
                                                                        )
                                                                      : action == 'move'
                                                                      ? dispatchGroupOperation(
                                                                          'move',
                                                                          group,
                                                                        )
                                                                      : action == 'rename'
                                                                      ? dispatchGroupEditor(
                                                                          group:
                                                                              group,
                                                                        )
                                                                      : dispatchGroupOperation(
                                                                          action,
                                                                          group,
                                                                        ),
                                                                  iconSize: 16,
                                                                )
                                                              : null,
                                                          onLongPress:
                                                              groupMenuEnabled(
                                                                'rename',
                                                                group,
                                                              )
                                                              ? () =>
                                                                    dispatchGroupEditor(
                                                                      group:
                                                                          group,
                                                                    )
                                                              : null,
                                                        ),
                                                      ),
                                                    if (groups.length <
                                                        groupTotal)
                                                      TextButton(
                                                        onPressed: () =>
                                                            loadGroups(
                                                              more: true,
                                                            ),
                                                        child: const Text(
                                                          '更多分组',
                                                        ),
                                                      ),
                                                  ],
                                                ),
                                              ),
                                              if (token?['editable'] == true &&
                                                  defaultTargetPlatform !=
                                                      TargetPlatform.macOS)
                                                TextButton.icon(
                                                  key: const Key('new-group'),
                                                  onPressed:
                                                      commands.isArgumentEnabled(
                                                        groupEditorCommand,
                                                        const GroupEditorRequest(),
                                                      )
                                                      ? () =>
                                                            dispatchGroupEditor()
                                                      : null,
                                                  icon: const Icon(
                                                    Icons
                                                        .create_new_folder_outlined,
                                                  ),
                                                  label: const Text('新建分组'),
                                                ),
                                              if (dirty ||
                                                  token?['editable'] != true)
                                                Text(dirty ? '有未保存的修改' : '只读'),
                                            ],
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                if (showSidebar && showList)
                                  MouseRegion(
                                    cursor: SystemMouseCursors.resizeColumn,
                                    child: GestureDetector(
                                      key: const Key('sidebar-divider'),
                                      behavior: HitTestBehavior.opaque,
                                      onHorizontalDragUpdate: (details) =>
                                          setState(() {
                                            paneWidthRevision++;
                                            sidebarWidth =
                                                (sidebarWidth +
                                                        details.delta.dx)
                                                    .clamp(180.0, 360.0)
                                                    .toDouble();
                                          }),
                                      onHorizontalDragEnd: (_) =>
                                          unawaited(rememberPaneWidths()),
                                      child: const VerticalDivider(width: 6),
                                    ),
                                  ),
                                if (showList)
                                  contextPane(
                                    Container(
                                      width: wide
                                          ? effectiveListWidth
                                          : medium
                                          ? (showSidebar
                                                ? width - sidebarWidth - 6
                                                : effectiveListWidth)
                                          : width,
                                      child: Material(
                                        color: Theme.of(context)
                                            .colorScheme
                                            .surface,
                                        child: Column(
                                          children: [
                                            if (narrow)
                                              Align(
                                                alignment: Alignment.centerLeft,
                                                child: TextButton.icon(
                                                  key: const Key(
                                                    'list-to-groups',
                                                  ),
                                                  onPressed: () =>
                                                      navigationController
                                                          .showPane(
                                                            NavigationPane
                                                                .groups,
                                                          ),
                                                  icon: const Icon(
                                                    Icons.arrow_back,
                                                  ),
                                                  label: const Text('分组'),
                                                ),
                                              ),
                                            Padding(
                                              padding: const EdgeInsets.fromLTRB(20, 24, 20, 4),
                                              child: Align(
                                                alignment: Alignment.centerLeft,
                                                child: Text(
                                                  filter.text.isNotEmpty ? '搜索结果' : favoritesOnly ? '收藏' : recentOnly ? '最近使用' : tagFilter != null ? '标签条目' : selectedGroup != null ? '分组条目' : '全部条目',
                                                  style: entryDesign(context).typography.title,
                                                ),
                                              ),
                                            ),
                                            Padding(
                                              padding: const EdgeInsets.all(16),
                                              child: Row(
                                                children: [
                                                  Expanded(
                                                    child: platformSearchField(
                                                      TextField(
                                                        autofillHints: null,
                                                        enableIMEPersonalizedLearning:
                                                            false,
                                                        enableSuggestions:
                                                            false,
                                                        autocorrect: false,
                                                        smartDashesType:
                                                            SmartDashesType
                                                                .disabled,
                                                        smartQuotesType:
                                                            SmartQuotesType
                                                                .disabled,
                                                        spellCheckConfiguration:
                                                            const SpellCheckConfiguration.disabled(),
                                                        key: const Key(
                                                          'filter',
                                                        ),
                                                        controller: filter,
                                                        focusNode: searchFocus,
                                                        onChanged:
                                                            searchChanged,
                                                        decoration:
                                                            const InputDecoration(
                                                              prefixIcon: Icon(
                                                                Icons.search,
                                                              ),
                                                              hintText: '搜索标题、用户名、网址或分组',
                                                              border:
                                                                  OutlineInputBorder(),
                                                            ),
                                                      ),
                                                      onNavigate:
                                                          moveSelectionBy,
                                                    ),
                                                  ),
                                                  const SizedBox(width: 8),
                                                  PopupMenuButton<String>(
                                                    tooltip: '排序：${entryOrder.label}',
                                                    icon: const Icon(Icons.sort),
                                                    enabled: !busy && !editing && !loadingFilteredEntries,
                                                    onSelected: (value) {
                                                      setState(() {
                                                        if (value == entryOrder.name) {
                                                          orderDescending = !orderDescending;
                                                        } else {
                                                          entryOrder = EntryOrder.values.byName(value);
                                                          orderDescending = entryOrder != EntryOrder.title;
                                                        }
                                                      });
                                                      unawaited(page(0));
                                                    },
                                                    itemBuilder: (_) => [
                                                      for (final order in EntryOrder.values)
                                                        CheckedPopupMenuItem(
                                                          value: order.name,
                                                          checked: entryOrder == order,
                                                          child: Row(children: [
                                                            Expanded(child: Text(order.label)),
                                                            if (entryOrder == order)
                                                              Icon(orderDescending ? Icons.arrow_downward : Icons.arrow_upward,
                                                                size: 16, semanticLabel: orderDescending ? '倒序，再次选择切换正序' : '正序，再次选择切换倒序'),
                                                          ]),
                                                        ),
                                                    ],
                                                  ),
                                                  if (defaultTargetPlatform ==
                                                          TargetPlatform
                                                              .macOS &&
                                                      !batchSelecting &&
                                                      token?['editable'] ==
                                                          true)
                                                    IconButton(
                                                      key: const Key(
                                                        'batch-select-toggle',
                                                      ),
                                                      tooltip: '选择多个条目',
                                                      onPressed: busy || editing
                                                          ? null
                                                          : beginBatchSelection,
                                                      icon: const Icon(
                                                        Icons.checklist,
                                                        semanticLabel: '选择多个条目',
                                                      ),
                                                    ),
                                                ],
                                              ),
                                            ),
                                            Padding(
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                    horizontal: 16,
                                                  ),
                                              child: Row(
                                                children: [
                                                  if (!batchSelecting &&
                                                      defaultTargetPlatform !=
                                                          TargetPlatform.macOS)
                                                    TextButton.icon(
                                                      key: const Key(
                                                        'batch-select-toggle',
                                                      ),
                                                      onPressed:
                                                          token?['editable'] !=
                                                                  true ||
                                                              busy ||
                                                              editing
                                                          ? null
                                                          : beginBatchSelection,
                                                      icon: const Icon(
                                                        Icons.checklist,
                                                      ),
                                                      label: const Text('批量选择'),
                                                    )
                                                  else if (batchSelecting) ...[
                                                    Text(
                                                      batchIDs.isEmpty
                                                          ? '选择条目'
                                                          : '已选 ${batchIDs.length}',
                                                    ),
                                                    const Spacer(),
                                                    if (batchIDs.isNotEmpty &&
                                                        !recycledGroup)
                                                      IconButton(
                                                        key: const Key(
                                                          'batch-move',
                                                        ),
                                                        tooltip: '移动所选条目',
                                                        onPressed:
                                                            commandHandler(
                                                              AppCommand
                                                                  .batchMove,
                                                            ),
                                                        icon: const Icon(
                                                          Icons
                                                              .drive_file_move_outlined,
                                                          semanticLabel:
                                                              '移动所选条目',
                                                        ),
                                                      ),
                                                    if (batchIDs.isNotEmpty)
                                                      IconButton(
                                                        key: const Key(
                                                          'batch-tags',
                                                        ),
                                                        tooltip: '添加标签',
                                                        onPressed:
                                                            commandHandler(
                                                              AppCommand
                                                                  .batchTags,
                                                            ),
                                                        icon: const Icon(
                                                          Icons.label_outline,
                                                          semanticLabel:
                                                              '为所选条目添加标签',
                                                        ),
                                                      ),
                                                    if (batchIDs.isNotEmpty)
                                                      IconButton(
                                                        key: const Key(
                                                          'batch-recycle',
                                                        ),
                                                        tooltip: recycledGroup
                                                            ? '恢复所选条目'
                                                            : '移入回收站',
                                                        onPressed: commandHandler(
                                                          recycledGroup
                                                              ? AppCommand
                                                                    .batchRestore
                                                              : AppCommand
                                                                    .batchTrash,
                                                        ),
                                                        icon: Icon(
                                                          recycledGroup
                                                              ? Icons
                                                                    .restore_outlined
                                                              : Icons
                                                                    .delete_outline,
                                                          semanticLabel:
                                                              recycledGroup
                                                              ? '恢复所选条目'
                                                              : '移入回收站',
                                                        ),
                                                      ),
                                                    TextButton(
                                                      key: const Key(
                                                        'batch-cancel',
                                                      ),
                                                      onPressed: busy
                                                          ? null
                                                          : () => setState(() {
                                                              batchSelecting =
                                                                  false;
                                                              batchIDs.clear();
                                                              batchAnchorID =
                                                                  null;
                                                              selectionRequest++;
                                                            }),
                                                      child: const Text('取消'),
                                                    ),
                                                  ],
                                                ],
                                              ),
                                            ),
                                            Expanded(
                                              child: Focus(
                                                focusNode: entryListFocus,
                                                onKeyEvent: (node, event) {
                                                  if (event is! KeyDownEvent ||
                                                      event.logicalKey !=
                                                          LogicalKeyboardKey
                                                              .keyA ||
                                                      !HardwareKeyboard
                                                          .instance
                                                          .isMetaPressed ||
                                                      token?['editable'] !=
                                                          true ||
                                                      busy ||
                                                      editing ||
                                                      entries.isEmpty) {
                                                    return KeyEventResult
                                                        .ignored;
                                                  }
                                                  selectAllVisibleEntries();
                                                  return KeyEventResult.handled;
                                                },
                                                child: Builder(
                                                  builder: (context) {
                                                    if (loadingFilteredEntries) {
                                                      return const Center(
                                                        child:
                                                            CircularProgressIndicator(),
                                                      );
                                                    }
                                                    if (entryListError !=
                                                        null) {
                                                      return Center(
                                                        child: Padding(
                                                          padding:
                                                              const EdgeInsets.all(
                                                                20,
                                                              ),
                                                          child: Column(
                                                            mainAxisSize:
                                                                MainAxisSize
                                                                    .min,
                                                            children: [
                                                              Text(
                                                                entryListError!,
                                                                textAlign:
                                                                    TextAlign
                                                                        .center,
                                                              ),
                                                              const SizedBox(
                                                                height: 8,
                                                              ),
                                                              TextButton(
                                                                onPressed:
                                                                    busy ||
                                                                        editing ||
                                                                        leaving
                                                                    ? null
                                                                    : () =>
                                                                          page(
                                                                            0,
                                                                          ),
                                                                child:
                                                                    const Text(
                                                                      '重试加载',
                                                                    ),
                                                              ),
                                                            ],
                                                          ),
                                                        ),
                                                      );
                                                    }
                                                    final shown = entries;
                                                    if (shown.isEmpty)
                                                      return Center(
                                                        child: Text(
                                                          recentOnly
                                                              ? '没有最近使用的条目'
                                                              : favoritesOnly
                                                              ? '没有收藏条目'
                                                              : '没有匹配的条目',
                                                        ),
                                                      );
                                                    return ListView.builder(
                                                      padding:
                                                          const EdgeInsets.symmetric(
                                                            horizontal: 12,
                                                          ),
                                                      itemCount: shown.length,
                                                      itemBuilder: (context, index) {
                                                        final entry =
                                                            shown[index];
                                                        final section = entryOrderGroup(entry, entryOrder, displayedRecentOrder);
                                                        final beginsSection = index == 0 || section != entryOrderGroup(shown[index - 1], entryOrder, displayedRecentOrder);
                                                        return Column(
                                                          crossAxisAlignment: CrossAxisAlignment.stretch,
                                                          children: [
                                                            if (beginsSection) Padding(
                                                              padding: const EdgeInsets.fromLTRB(16, 20, 16, 8),
                                                              child: Text(section, style: entryDesign(context).typography.caption.copyWith(color: entryDesign(context).secondary, fontWeight: FontWeight.w500)),
                                                            ),
                                                            GestureDetector(
                                                          onSecondaryTapDown:
                                                              (
                                                                details,
                                                              ) => unawaited(
                                                                showEntryContextMenu(
                                                                  entry,
                                                                  details
                                                                      .globalPosition,
                                                                ),
                                                              ),
                                                          child: Listener(
                                                            onPointerDown: (_) {
                                                              pointerEntryID =
                                                                  entry['id']
                                                                      as String;
                                                              pointerModifiers =
                                                                  coreChannel
                                                                      .invokeMapMethod<
                                                                        String,
                                                                        bool
                                                                      >(
                                                                        'pointerModifiers',
                                                                      )
                                                                      .catchError(
                                                                        (
                                                                          Object
                                                                          _,
                                                                        ) =>
                                                                            null,
                                                                      );
                                                            },
                                                            child: ListTile(
                                                              key: Key(
                                                                'entry-$index',
                                                              ),
                                                              dense: false,
                                                              minTileHeight: widget.listDensity == 'compact' ? 56 : 64,
                                                              horizontalTitleGap: 14,
                                                              contentPadding: const EdgeInsets.symmetric(horizontal: 16),
                                                              minVerticalPadding:
                                                                  widget.listDensity ==
                                                                      'compact'
                                                                  ? 4
                                                                  : 6,
                                                              selected:
                                                                  selected ==
                                                                  entry['id'],
                                                              leading:
                                                                  batchSelecting
                                                                  ? Checkbox(
                                                                      key: Key(
                                                                        'batch-check-${entry['id']}',
                                                                      ),
                                                                      value: batchIDs
                                                                          .contains(
                                                                            entry['id'],
                                                                          ),
                                                                      onChanged:
                                                                          busy
                                                                          ? null
                                                                          : (
                                                                              _,
                                                                            ) {
                                                                              pointerEntryID = null;
                                                                              pointerModifiers = null;
                                                                              toggleBatchSelection(
                                                                                entry['id'] as String,
                                                                              );
                                                                            },
                                                                    )
                                                                  : EntryAvatar(
                                                                      title: entry['title'] as String? ?? '',
                                                                      size: 40,
                                                                    ),
                                                              title: Text(
                                                                entry['title']
                                                                        as String? ??
                                                                    '条目',
                                                                style: entryDesign(context).typography.entryTitle,
                                                                maxLines: 1,
                                                                overflow:
                                                                    TextOverflow
                                                                        .ellipsis,
                                                              ),
                                                              subtitle:
                                                                  (entry['username']
                                                                              as String?)
                                                                          ?.isNotEmpty ==
                                                                      true
                                                                  ? Text(
                                                                      entry['username']
                                                                          as String,
                                                                      style: entryDesign(context).typography.entrySubtitle.copyWith(color: entryDesign(context).secondary),
                                                                      maxLines:
                                                                          1,
                                                                      overflow:
                                                                          TextOverflow
                                                                              .ellipsis,
                                                                    )
                                                                  : null,
                                                              onTap: busy
                                                                  ? null
                                                                  : () => unawaited(
                                                                      activateEntry(
                                                                        entry,
                                                                        shown,
                                                                      ),
                                                                    ),
                                                            ),
                                                          ),
                                                        ),
                                                          ],
                                                        );
                                                      },
                                                    );
                                                  },
                                                ),
                                              ),
                                            ),
                                            Row(
                                              children: [
                                                if (offset > 0 ||
                                                    offset + entries.length <
                                                        total)
                                                  IconButton(
                                                    onPressed: offset > 0
                                                        ? () =>
                                                              page(offset - 100)
                                                        : null,
                                                    tooltip: '上一页条目',
                                                    icon: const Icon(
                                                      Icons.chevron_left,
                                                      semanticLabel: '上一页条目',
                                                    ),
                                                  ),
                                                Expanded(
                                                  child: Padding(
                                                    padding:
                                                        const EdgeInsets.symmetric(
                                                          horizontal: 16,
                                                          vertical: 8,
                                                        ),
                                                    child: Text(
                                                      '$total 个条目',
                                                      textAlign: TextAlign.left,
                                                      style: Theme.of(context)
                                                          .textTheme
                                                          .bodySmall,
                                                    ),
                                                  ),
                                                ),
                                                if (offset > 0 ||
                                                    offset + entries.length <
                                                        total)
                                                  IconButton(
                                                    onPressed:
                                                        offset +
                                                                entries.length <
                                                            total
                                                        ? () =>
                                                              page(offset + 100)
                                                        : null,
                                                    tooltip: '下一页条目',
                                                    icon: const Icon(
                                                      Icons.chevron_right,
                                                      semanticLabel: '下一页条目',
                                                    ),
                                                  ),
                                              ],
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                  ),
                                if (showList && showDetail)
                                  MouseRegion(
                                    cursor: SystemMouseCursors.resizeColumn,
                                    child: GestureDetector(
                                      key: const Key('entry-detail-divider'),
                                      behavior: HitTestBehavior.opaque,
                                      onHorizontalDragUpdate: (details) =>
                                          setState(() {
                                            paneWidthRevision++;
                                            entryListWidth =
                                                (effectiveListWidth +
                                                        details.delta.dx)
                                                    .clamp(260.0, maxListWidth)
                                                    .toDouble();
                                          }),
                                      onHorizontalDragEnd: (_) =>
                                          unawaited(rememberPaneWidths()),
                                      child: const VerticalDivider(width: 6),
                                    ),
                                  ),
                                if (showDetail)
                                  Expanded(
                                    child: Material(
                                      color: Theme.of(context)
                                          .colorScheme
                                          .surface,
                                      child: Column(
                                        children: [
                                          if (narrow && !workspaceOpen)
                                            Align(
                                              alignment: Alignment.centerLeft,
                                              child: TextButton.icon(
                                                key: const Key(
                                                  'detail-to-list',
                                                ),
                                                onPressed: () =>
                                                    navigationController
                                                        .showPane(
                                                          NavigationPane
                                                              .entries,
                                                        ),
                                                icon: const Icon(
                                                  Icons.arrow_back,
                                                ),
                                                label: const Text('条目'),
                                              ),
                                            ),
                                          Expanded(
                                            child: Focus(
                                              focusNode: inspectorActionFocus,
                                              child: GestureDetector(
                                                behavior:
                                                    HitTestBehavior.translucent,
                                                onTap: workspaceOpen
                                                    ? null
                                                    : () => inspectorActionFocus
                                                          .requestFocus(),
                                                child: workspaceOpen
                                                    ? entryEditor()
                                                    : Align(
                                                        alignment:
                                                            Alignment.topLeft,
                                                        child: ConstrainedBox(
                                                          constraints:
                                                              const BoxConstraints(
                                                                maxWidth: 720,
                                                              ),
                                                          child: detailPanel(),
                                                        ),
                                                      ),
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                              ],
                            );
                          },
                        )
                      : name == null
                      ? WelcomePage(
                          feedback: entryFeedback(),
                          onCreate: commandHandler(AppCommand.newVault),
                          onOpen: commands.isEnabled(AppCommand.open)
                              ? () => commands.invoke(AppCommand.open)
                              : null,
                        )
                      : Center(
                          child: SingleChildScrollView(
                            child: ConstrainedBox(
                              constraints: const BoxConstraints(maxWidth: 368),
                              child: Padding(
                                padding: const EdgeInsets.all(24),
                                child: FocusScope(
                                  key: ValueKey(
                                    name == null
                                        ? 'welcome-focus'
                                        : 'authentication-focus-$sourceSelection',
                                  ),
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Image.asset(
                                        'branding/keeplune-mark.png',
                                        width: 64,
                                        height: 64,
                                        excludeFromSemantics: true,
                                      ),
                                      const SizedBox(height: 24),
                                      Text(
                                        recovery == 4 ? '恢复保留的修改' : '解锁密码库',
                                        style: entryDesign(context)
                                            .typography
                                            .title,
                                      ),
                                      const SizedBox(height: 4),
                                      ...[
                                        VaultSwitchMenu(
                                          key: const Key('locked-vault-menu'),
                                          name:
                                              lockedVaultName ??
                                              name!.replaceFirst(
                                                RegExp(
                                                  r'\.kdbx$',
                                                  caseSensitive: false,
                                                ),
                                                '',
                                              ),
                                          enabled: !busy && !leaving,
                                          recent: [
                                            for (final item in recentVaults)
                                              RecentLocation(
                                                id: item['id'] as String,
                                                name: item['name'] as String,
                                              ),
                                          ],
                                          onOpenRecent: (id) =>
                                              open(recentID: id),
                                          onForgetRecent: forgetRecentVault,
                                          canCreate: commands.isEnabled(
                                            AppCommand.newVault,
                                          ),

                                          canSwitch: commands.isEnabled(
                                            AppCommand.open,
                                          ),
                                          canClose: commands.isEnabled(
                                            AppCommand.closeVault,
                                          ),
                                          onSelected: (action) => unawaited(
                                            commands.invoke(
                                              action ==
                                                      VaultMenuAction
                                                          .switchVault
                                                  ? AppCommand.open
                                                  : action ==
                                                        VaultMenuAction
                                                            .createVault
                                                  ? AppCommand.newVault
                                                  : AppCommand.closeVault,
                                            ),
                                          ),
                                        ),
                                        const SizedBox(height: 24),
                                        if (!showPasswordError &&
                                            entryFeedback() != null) ...[
                                          entryFeedback()!,
                                          const SizedBox(height: 16),
                                        ],
                                        const EntryFieldLabel('主密码'),
                                        Semantics(
                                          label: '主密码',
                                          child: protectedTextField(
                                            TextField(
                                              autofillHints: null,
                                              enableIMEPersonalizedLearning:
                                                  false,
                                              enableSuggestions: false,
                                              autocorrect: false,
                                              smartDashesType:
                                                  SmartDashesType.disabled,
                                              smartQuotesType:
                                                  SmartQuotesType.disabled,
                                              spellCheckConfiguration:
                                                  const SpellCheckConfiguration.disabled(),
                                              key: const Key('password'),
                                              style: entryDesign(context)
                                                  .typography
                                                  .body,
                                              textAlignVertical:
                                                  TextAlignVertical.center,
                                              autofocus: true,
                                              controller: password,
                                              obscureText: true,
                                              onSubmitted: (_) {
                                                if (!busy) unlock();
                                              },
                                              onChanged: (_) {
                                                if (showPasswordError)
                                                  setState(() => error = null);
                                              },
                                              decoration: InputDecoration(
                                                errorText: showPasswordError
                                                    ? error
                                                    : null,
                                                errorMaxLines: 2,
                                              ),
                                            ),
                                          ),
                                        ),
                                        const SizedBox(height: 16),
                                        SizedBox(
                                          width: double.infinity,
                                          child: KButton(
                                            recovery == 4 ? '验证并恢复' : '解锁',
                                            key: const Key('unlock'),
                                            kind: KButtonKind.primary,
                                            busy: busy,
                                            onPressed: busy ? null : unlock,
                                          ),
                                        ),

                                        Visibility(
                                          visible: showQuickUnlock,
                                          maintainSize: false,
                                          maintainState: false,
                                          maintainAnimation: false,
                                          child: ExcludeFocus(
                                            excluding: !showQuickUnlock,
                                            child: Padding(
                                              padding: const EdgeInsets.only(
                                                top: 12,
                                              ),
                                              child: KButton(
                                                '使用 Touch ID',
                                                key: const Key('quick-unlock'),
                                                onPressed:
                                                    !showQuickUnlock || busy
                                                    ? null
                                                    : unlockWithTouchId,
                                                icon: Icons.fingerprint,
                                              ),
                                            ),
                                          ),
                                        ),
                                      ],
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
