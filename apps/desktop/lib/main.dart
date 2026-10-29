import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart'
    show defaultTargetPlatform, TargetPlatform, listEquals;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'application/action_registry.dart';
import 'application/window_navigation.dart';
import 'application/window_session.dart';
import 'application/draft_history.dart';
import 'application/draft_form.dart';
import 'application/draft_lifecycle.dart';
import 'application/draft_attachments.dart';
import 'password_generator.dart';
import 'history_dialog.dart';
import 'attachments_dialog.dart';
import 'credentials_dialog.dart';
import 'preferences_dialog.dart';
import 'help_dialog.dart';
import 'recovery_picker.dart';
import 'protected_clipboard.dart';
import 'secure_input.dart';
import 'entry_workspace.dart';
import 'entry_templates.dart';
import 'bridge/editing_state.dart';
import 'bridge/entry_page.dart';
import 'src/rust/api.dart'
    hide
        BridgeHostState,
        BridgeHostSession,
        BridgeEntryPage,
        BridgeEntrySummary;
import 'src/rust/frb_generated.dart';

import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart';

import 'bridge/host_state.dart';
import 'bridge/open_result.dart';
import 'keelune_theme.dart';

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
  WidgetsFlutterBinding.ensureInitialized();
  try {
    await RustLib.init(
      externalLibrary: ExternalLibrary.process(iKnowHowToUseIt: true),
    );
    await bridgeAbiVersion();
  } catch (_) {
    // The legacy Swift bridge remains the product path until A-05 completes.
  }
  ProtectedClipboardBinding();
  runApp(const KeepluneApp());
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
  Timer? timer, searchTimer;
  final Map<String, Timer> revealTimers = {};
  final Map<String, int> fieldRequests = {};
  String? name,
      vaultName,
      error,
      keyfile,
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
      selectedUsername;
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
  final Set<String> collapsedGroups = {};
  List<Map<String, dynamic>> recentVaults = [];
  String? recentError;
  int recentRequest = 0;

  List<TextEditingController> structureControllers = [];
  List<TextEditingController> historyControllers = [];
  bool dirty = false, authorized = false, editing = false, leaving = false;
  double sidebarWidth = 236;
  WindowNavigation get navigation => ref.read(windowNavigationProvider);
  WindowNavigationController get navigationController =>
      ref.read(windowNavigationProvider.notifier);
  bool creatingVault = false;
  String? reportedInterfaceState;
  TextEditingController? editorController, editorNameController;
  BuildContext? editorContext;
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
  bool busy = false, syncing = false, usePassword = true, loadingDetail = false;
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
  bool loadingFilteredEntries = false;
  bool batchSelecting = false;
  final Set<String> batchIDs = {};
  String? batchAnchorID;
  String? pointerEntryID;
  Future<Map<String, bool>?>? pointerModifiers;
  int entryActivationRequest = 0;
  Map<String, dynamic>? totp;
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
  bool get canEditEntry => canActOnEntry && token?['editable'] == true;
  bool get canActOnBatch =>
      mounted &&
      token != null &&
      batchSelecting &&
      batchIDs.isNotEmpty &&
      !busy &&
      !editing &&
      !leaving &&
      batchIDs.every((id) => entries.any((entry) => entry['id'] == id));
  bool get canMutateBatch => canActOnBatch && token?['editable'] == true;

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

  late final ActionRegistry commands =
      ActionRegistry({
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
          AppCommand.newVault: CommandBinding(
            enabled: () =>
                mounted && !busy && !editing && !leaving && !creatingVault,
            execute: newVault,
          ),
          AppCommand.saveAs: CommandBinding(
            enabled: () =>
                mounted &&
                token?['editable'] == true &&
                !busy &&
                !editing &&
                !leaving,
            execute: () => saveAs(),
          ),
          AppCommand.settings: CommandBinding(
            enabled: () =>
                mounted &&
                (defaultTargetPlatform == TargetPlatform.macOS ||
                    (!busy && !editing && !leaving)),
            execute: showPreferences,
          ),
          AppCommand.lock: CommandBinding(
            enabled: () => mounted,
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
                mounted &&
                token != null &&
                !busy &&
                !leaving &&
                (workspaceOpen
                    ? !workspaceSaving && !workspaceLoading
                    : !editing),
            execute: () async {
              if (workspaceOpen) {
                await saveEntryWorkspace();
              } else {
                await save();
              }
            },
          ),
        })
        ..registerArgument(
          groupEditorCommand,
          ArgumentBinding<GroupEditorRequest>(
            enabled: (request) =>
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
                return moveItem(group: group);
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

  @override
  void initState() {
    super.initState();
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
      if (call.method == 'backupListRequested' && mounted) {
        await showBackupList();
        return null;
      }
      if (call.method == 'recoveryRequested') {
        await showRecoveries();
        return null;
      }
      if (call.method == 'helpRequested') {
        await showHelp();
        return null;
      }
      final nativeCommand = switch (call.method) {
        'findRequested' => AppCommand.find,
        'newEntryRequested' => AppCommand.newEntry,
        'saveRequested' => AppCommand.save,
        'openRequested' => AppCommand.open,
        'newRequested' => AppCommand.newVault,
        'saveAsRequested' => AppCommand.saveAs,
        'settingsRequested' => AppCommand.settings,
        'toggleSidebarRequested' => AppCommand.toggleSidebar,
        _ => null,
      };
      if (nativeCommand != null) {
        await commands.invoke(nativeCommand);
        return null;
      }
      if (call.method == 'requestClose') return await mayLeave();
      if (call.method == 'locked' && mounted) {
        final currentName = name, selection = sourceSelection;
        final keepKeyfile = keyfile, keepUsePassword = usePassword;
        dismissEditor();
        setState(() {
          sessionController.advance();
          clearView();
          name = currentName;
          sourceSelection = selection;
          keyfile = keepKeyfile;
          usePassword = keepUsePassword;
          busy = false;
        });
        unawaited(refreshLockedRecovery());
      }
    });
    unawaited(loadRecentVaults());
    timer = Timer.periodic(const Duration(seconds: 1), (_) {
      unawaited(synchronize());
    });
  }

  @override
  void dispose() {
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
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(synchronize());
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
    totpTimer?.cancel();
    totpTimer = null;
    totp = null;
    totpRemaining = 0;
    totpRequest++;
    selected = null;
    selectedTitle = null;
    selectedUsername = null;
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
    openingURL = false;
    detailRevision = null;
  }

  void clearView() {
    retireWorkspace();
    protectedClipboard.invalidate();
    unawaited(protectedClipboard.refresh());
    editorController?.clear();
    editorNameController?.clear();
    for (final controller in structureControllers) {
      controller.clear();
    }
    sessionController.clearSession();
    vaultName = null;
    groups = [];
    collapsedGroups.clear();
    selectedGroup = null;
    favoriteIDs.clear();
    favoritesOnly = false;
    tagFilter = null;
    recentEntryIDs = [];
    recentOnly = false;
    loadingFilteredEntries = false;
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
    keyfile = null;
    usePassword = true;
  }

  Future<void> synchronize() async {
    if (syncing || token == null || busy) return;
    syncing = true;
    final started = operation;
    try {
      bool? valid;
      try {
        final snapshot = await hostStateTyped(
          hostHandle: BigInt.from(token?['host'] as int),
        );
        if (!mounted || started != operation) return;
        valid = BridgeHostState.containsTyped(
          snapshot,
          handle: token?['handle'] as int,
          epoch: token?['epoch'] as int,
        );
      } catch (_) {}
      if (valid == null) {
        final raw = await coreChannel.invokeMethod<String>('snapshot');
        if (!mounted || started != operation || raw == null) return;
        final snapshot = BridgeHostState.parse(jsonDecode(raw));
        valid =
            snapshot != null &&
            snapshot.contains(
              handle: token?['handle'] as int,
              epoch: token?['epoch'] as int,
            );
      }
      if (!valid) {
        dismissEditor();
        setState(() {
          sessionController.advance();
          clearView();
          name = null;
          error = '密码库已锁定，请重新打开。';
        });
      }
    } on PlatformException {
      if (mounted && started == operation) {
        dismissEditor();
        setState(() {
          sessionController.advance();
          clearView();
          name = null;
          error = '连接已中断，请重新打开密码库。';
        });
      }
    } finally {
      syncing = false;
    }
  }

  void failure(PlatformException e) {
    error = e.message ?? '无法完成操作，请重试';
  }

  void toggleSidebar() {
    navigationController.toggleSidebar(
      MediaQuery.sizeOf(context).width,
      hasSelection: selected != null,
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
    final started = operation;
    setState(() => editing = true);
    try {
      final raw = await coreChannel.invokeMethod<String>('backupList');
      if (!mounted || started != operation) return;
      final items = raw == null
          ? <Map<String, dynamic>>[]
          : (jsonDecode(raw) as List).cast<Map<String, dynamic>>();
      await showDialog<void>(
        context: context,
        builder: (dialog) => AlertDialog(
          key: const Key('backup-list-dialog'),
          title: const Text('密码库备份'),
          content: SizedBox(
            width: 520,
            height: 300,
            child: items.isEmpty
                ? const Center(child: Text('还没有自动备份。'))
                : ListView(
                    children: [
                      for (final item in items)
                        ListTile(
                          key: ValueKey('backup-${item['name']}'),
                          leading: const Icon(Icons.inventory_2_outlined),
                          title: Text(
                            DateTime.fromMillisecondsSinceEpoch(
                              (item['unixSeconds'] as num).toInt() * 1000,
                            ).toLocal().toString(),
                          ),
                          subtitle: Text(
                            '${item['kind'] == 'highRisk' ? '高风险操作前' : '每日自动'} · '
                            '${_backupSize(item['bytes'])} · ${item['name']}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          onTap: () => verifyBackup(item),
                        ),
                    ],
                  ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialog),
              child: const Text('关闭'),
            ),
          ],
        ),
      );
    } on PlatformException catch (e) {
      if (mounted) setState(() => failure(e));
    } finally {
      if (mounted && started == operation) setState(() => editing = false);
    }
  }

  String _backupSize(Object? value) {
    final bytes = value is num ? value.toInt() : 0;
    if (bytes >= 1024 * 1024)
      return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    if (bytes >= 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    return '$bytes 字节';
  }

  Future<void> verifyBackup(Map<String, dynamic> item) async {
    final controller = TextEditingController();
    final password = await showDialog<String>(
      context: context,
      builder: (dialog) => AlertDialog(
        key: const Key('backup-password-dialog'),
        title: const Text('校验备份'),
        content: TextField(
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
    Future<void>.delayed(const Duration(milliseconds: 400), controller.dispose);
    if (!mounted || password == null) return;
    try {
      final raw = await coreChannel.invokeMethod<String>('backupVerify', {
        'name': item['name'],
        'password': password,
      });
      if (!mounted || raw == null) return;
      final value = jsonDecode(raw) as Map<String, dynamic>;
      final restore = await showDialog<bool>(
        context: context,
        builder: (dialog) => AlertDialog(
          key: const Key('backup-verify-result'),
          title: const Text('备份可用'),
          content: Text(
            '库名：${(value['name'] as String?)?.trim().isNotEmpty == true ? value['name'] : '未命名'}\n'
            '条目数：${value['total']}',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialog, false),
              child: const Text('关闭'),
            ),
            FilledButton(
              key: const Key('backup-restore'),
              onPressed: () => Navigator.pop(dialog, true),
              child: const Text('恢复此备份…'),
            ),
          ],
        ),
      );
      if (restore == true && mounted) await restoreBackup(item, password);
    } on PlatformException catch (e) {
      if (!mounted) return;
      await showDialog<void>(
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

  Future<void> restoreBackup(Map<String, dynamic> item, String password) async {
    if (dirty || workspaceOpen) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('请先保存或放弃当前修改，再恢复备份')));
      return;
    }
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        key: const Key('backup-restore-confirm-dialog'),
        title: const Text('恢复此备份？'),
        content: const Text(
          '当前版本会先创建一份高风险安全快照，然后用此备份替换当前密码库文件。完成后应用会锁定，需要重新打开密码库。',
        ),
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
    if (confirmed != true || !mounted) return;
    try {
      final result = await coreChannel.invokeMapMethod<String, dynamic>(
        'backupRestore',
        {'name': item['name'], 'password': password},
      );
      if (!mounted || result?['name'] == null) return;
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
      if (!mounted) return;
      final changed = e.code == 'core_10';
      await showDialog<void>(
        context: context,
        builder: (dialog) => AlertDialog(
          key: const Key('backup-restore-error'),
          title: Text(changed ? '密码库文件已改变' : '无法恢复备份'),
          content: Text(
            changed
                ? '当前密码库在恢复前被其他程序修改，未执行替换。请重新打开并确认当前文件后再恢复。'
                : e.message ?? '备份写入失败，当前密码库未被替换',
          ),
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
    final id = await showDialog<String>(
      context: context,
      builder: (context) {
        editorContext = context;
        return RecoveryPicker(
          load: (offset) => coreChannel.invokeMapMethod<String, dynamic>(
            'recoveryDrafts',
            {'selection': selection, 'offset': offset},
          ),
        );
      },
    );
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
        'openRecovery',
        {'selection': selection, 'id': id},
      );
      if (!mounted || request != operation || opened == null) return;
      setState(() {
        clearView();
        name = opened['name'] as String?;
        sourceSelection = opened['selection'] as String?;
        recovery = opened['recovery'] as int? ?? 0;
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

  Future<void> loadRecentVaults() async {
    final request = ++recentRequest;
    try {
      final values = await coreChannel.invokeListMethod<dynamic>(
        'recentVaults',
      );
      if (!mounted || request != recentRequest) return;
      setState(() {
        recentVaults = (values ?? [])
            .take(10)
            .map((value) => Map<String, dynamic>.from(value as Map))
            .toList();
        recentError = null;
      });
    } catch (_) {
      if (mounted && request == recentRequest)
        setState(() {
          recentVaults = [];
          recentError = '无法读取最近记录，请重新打开密码库或清除记录。';
        });
    }
  }

  Future<void> clearRecentVaults() async {
    try {
      await coreChannel.invokeMethod<void>('clearRecentVaults');
      await loadRecentVaults();
    } on PlatformException catch (e) {
      if (mounted) setState(() => failure(e));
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
      } else {
        unawaited(open(recentID: id));
      }
    },
    itemBuilder: (_) => [
      if (recentError != null)
        PopupMenuItem(enabled: false, child: Text(recentError!)),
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
      if (recentVaults.isNotEmpty || recentError != null) ...[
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
    });
    try {
      final result = await coreChannel.invokeMapMethod<String, dynamic>(
        recentID == null ? 'open' : 'openRecent',
        {'selection': sourceSelection, if (recentID != null) 'id': recentID},
      );
      final opened = BridgeOpenResult.parse(result);
      if (mounted && started == operation)
        setState(() {
          if (opened != null) {
            clearView();
            name = opened.name;
            sourceSelection = opened.selection;
            recovery = opened.recovery;
            sourceNotice = opened.readOnlyNotice;
          } else if (result != null) {
            failure(PlatformException(code: 'invalid', message: '打开结果无效，请重试'));
          }
        });
    } on PlatformException catch (e) {
      if (mounted && started == operation) setState(() => failure(e));
    } finally {
      if (mounted && started == operation)
        setState(() {
          busy = false;
        });
      if (mounted) await loadRecentVaults();
    }
  }

  Future<void> chooseKeyfile() async {
    final started = operation;
    try {
      final value = await coreChannel.invokeMethod<String>('selectKeyfile');
      if (mounted && started == operation && value != null)
        setState(() {
          keyfile = value;
        });
    } on PlatformException catch (e) {
      if (mounted && started == operation) setState(() => failure(e));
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

  Future<void> unlockWithRecovery({String? suppliedSecret}) async {
    final opened = operation;
    bool restore = false, preserveCopy = false;
    String? copyTicket;
    if (recovery == 1 || recovery == 3 || recovery == 4) {
      final ticket = await coreChannel.invokeMethod<String>('prepareDiscard', {
        'selection': sourceSelection,
      });
      if (!mounted || opened != operation) return;
      final choice = await showDialog<String>(
        context: context,
        builder: (context) {
          editorContext = context;
          return AlertDialog(
            title: const Text('发现未保存的修改'),
            content: Text(
              recovery == 4
                  ? '这份修改可以恢复到新密码库。请使用最后一次设置的主密码和密钥文件验证。原文件不会被打开或替换。'
                  : recovery == 3
                  ? '原文件已改变。可以使用最后一次设置的主密码和密钥文件验证保留的修改，再另存为新密码库；也可以放弃修改并打开当前文件。'
                  : '上次修改已安全保留。恢复时请使用最后一次设置的主密码和密钥文件。是否恢复后继续？',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, 'cancel'),
                child: const Text('取消'),
              ),
              if (recovery != 4)
                TextButton(
                  onPressed: () => Navigator.pop(context, 'discard'),
                  child: const Text('放弃修改'),
                ),
              TextButton(
                onPressed: () => Navigator.pop(context, 'copy'),
                child: const Text('保留修改另存'),
              ),
              if (recovery == 1)
                FilledButton(
                  onPressed: () => Navigator.pop(context, 'restore'),
                  child: const Text('恢复修改'),
                ),
            ],
          );
        },
      );
      editorContext = null;
      if (!mounted ||
          opened != operation ||
          choice == null ||
          choice == 'cancel')
        return;
      if (choice == 'discard') {
        try {
          final selection = sourceSelection;
          await coreChannel.invokeMethod<void>('discard', {'ticket': ticket});
          if (!mounted || opened != operation) return;
          final reopened = await coreChannel.invokeMapMethod<String, dynamic>(
            'reload',
            {'selection': selection},
          );
          if (!mounted || opened != operation || reopened == null) return;
          setState(() {
            clearView();
            name = reopened['name'] as String?;
            sourceSelection = reopened['selection'] as String?;
            recovery = reopened['recovery'] as int? ?? 0;
            sourceNotice = reopened['readOnlyNotice'] as String?;
          });
          ScaffoldMessenger.of(context)
              .showSnackBar(const SnackBar(content: Text('已放弃修改，请解锁当前文件。')));
        } on PlatformException catch (e) {
          if (mounted && opened == operation) setState(() => failure(e));
        }
        return;
      } else if (choice == 'copy') {
        preserveCopy = true;
        copyTicket = ticket;
      } else {
        final allowed = await coreChannel.invokeMethod<bool>(
          'authorizeEditing',
          {'selection': sourceSelection},
        );
        if (allowed != true || !mounted || opened != operation) return;
        restore = true;
      }
    }
    final started = sessionController.advance(),
        secret = suppliedSecret ?? password.text;
    password.clear();
    setState(() {
      busy = true;
      error = null;
    });
    try {
      if (preserveCopy) {
        final prepared = await coreChannel.invokeMethod<bool>(
          'prepareRecoveryCopy',
          {
            if (usePassword) 'password': secret,
            'selection': sourceSelection,
            'ticket': copyTicket,
          },
        );
        if (!mounted || started != operation || prepared != true) return;
        setState(() {
          busy = false;
        });
        await runSaveAs('saveRecoveryCopy', {'selection': sourceSelection});
        return;
      }
      final result = await coreChannel.invokeMapMethod<String, dynamic>(
        'unlock',
        {
          if (usePassword) 'password': secret,
          'restore': restore,
          'selection': sourceSelection,
        },
      );
      if (!mounted || started != operation || result == null) return;
      if (BridgeUnlockState.parse(result) == null) {
        throw PlatformException(code: 'invalid', message: '解锁结果无效，请重试');
      }
      final raw = await coreChannel.invokeMethod<String>('writeStatus', result);
      if (!mounted || started != operation) return;
      if (raw == null || (jsonDecode(raw) as Map)['epoch'] != result['epoch']) {
        throw PlatformException(code: 'stale', message: '操作已失效，请重新打开');
      }
      setState(() {
        sessionController.publish(
          BridgeUnlockState.parse(result)!,
          operation: started,
        );
        vaultName = (result['vaultName'] as String?)?.trim();
      });
      await loadFavorites();
      await loadRecentEntries();
      await refreshEditingState();
      await loadGroups();
      await page(0, started: started);
    } on PlatformException catch (e) {
      if (mounted && started == operation)
        setState(() {
          sessionController.clearSession();
          failure(e);
        });
    } finally {
      if (mounted && started == operation)
        setState(() {
          busy = false;
        });
    }
  }

  void toggleBatchSelection(String id) {
    setState(() {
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
                const PopupMenuItem(
                  value: 'batch-move',
                  child: Text('移动所选条目…'),
                ),
              if (!recycledGroup)
                const PopupMenuItem(value: 'batch-copy', child: Text('复制所选条目')),
              const PopupMenuItem(
                value: 'batch-tags',
                child: Text('为所选条目添加标签…'),
              ),
              if (!recycledGroup) ...[
                const PopupMenuItem(
                  value: 'batch-favorite',
                  child: Text('收藏所选条目'),
                ),
                const PopupMenuItem(
                  value: 'batch-unfavorite',
                  child: Text('取消收藏所选条目'),
                ),
              ],
              PopupMenuItem(
                value: 'batch-recycle',
                child: Text(recycledGroup ? '恢复所选条目' : '移入回收站'),
              ),
            ]
          : [
              if (token?['editable'] == true && !selectedRecycled)
                const PopupMenuItem(value: 'edit', child: Text('编辑条目…')),
              PopupMenuItem(
                value: 'favorite',
                child: Text(favoriteIDs.contains(id) ? '取消收藏' : '收藏'),
              ),
              if (token?['editable'] == true) ...[
                if (!selectedRecycled)
                  const PopupMenuItem(value: 'move', child: Text('移动到…')),
                PopupMenuItem(
                  value: 'recycle',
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

  Future<void> batchMutate(
    List<Map<String, dynamic>> operations,
    String message,
  ) async {
    final started = operation;
    final ids = operations.map((item) => item['id']).toSet();
    if (token?['editable'] != true ||
        operations.isEmpty ||
        !batchSelecting ||
        ids.length != operations.length ||
        ids.length != batchIDs.length ||
        ids.any(
          (id) =>
              !batchIDs.contains(id) ||
              !entries.any((entry) => entry['id'] == id),
        )) {
      return;
    }
    if (!authorized) {
      await authorize();
      if (!mounted || started != operation || !authorized) return;
    }
    final current = token;
    if (current == null ||
        current['editable'] != true ||
        ids.any((id) => !batchIDs.contains(id)))
      return;
    setState(() => busy = true);
    try {
      final result = await coreChannel.invokeMapMethod<String, dynamic>(
        'mutate',
        {
          ...current,
          'mutation': jsonEncode({'kind': 'batch', 'operations': operations}),
        },
      );
      if (!mounted || result == null) return;
      setState(() {
        batchSelecting = false;
        batchIDs.clear();
        batchAnchorID = null;
      });
      await refreshEditingState();
      await page(offset);
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));
    } on PlatformException catch (e) {
      if (mounted) setState(() => failure(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> batchRecycle(String kind) async {
    if (batchIDs.isEmpty) return;
    final ids = batchIDs.toList();
    await batchMutate(
      [
        for (final id in ids) {'kind': kind, 'id': id},
      ],
      kind == 'trash_entry'
          ? '已将 ${ids.length} 个条目移入回收站，保存后生效'
          : '已恢复 ${ids.length} 个条目，保存后生效',
    );
  }

  Future<void> batchCopy() async {
    if (batchIDs.isEmpty || recycledGroup) return;
    final ids = batchIDs.toList();
    await batchMutate([
      for (final id in ids) {'kind': 'copy_entry', 'id': id},
    ], '已复制 ${ids.length} 个条目，保存后生效');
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
                      group['name'] as String,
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
    ], '已移动 ${ids.length} 个条目，保存后生效');
  }

  Future<void> batchAddTags() async {
    final current = token;
    if (current == null ||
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
        final raw = await coreChannel.invokeMethod<String>('detail', {
          ...current,
          'id': id,
        });
        if (!mounted ||
            started != operation ||
            pageRequest != searchRequest ||
            token?['epoch'] != current['epoch'] ||
            raw == null)
          return;
        final detail = jsonDecode(raw) as Map<String, dynamic>;
        if (detail['epoch'] != current['epoch']) return;
        final direct =
            (detail['tags'] as List?)?.cast<String>().toSet() ?? <String>{};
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
          ? '已为 ${ids.length} 个条目添加标签，保存后生效'
          : '已从 ${ids.length} 个条目移除标签，保存后生效',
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
      await coreChannel.invokeMethod<void>('discardStagedAttachment', {
        'token': attachmentToken,
      });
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

  Future<void> loadFavorites() async {
    if (token == null) return;
    try {
      final values = await coreChannel.invokeListMethod<String>('favorites');
      if (!mounted || token == null) return;
      setState(() {
        favoriteIDs
          ..clear()
          ..addAll(values ?? const []);
      });
    } on PlatformException {
      // Favorites are optional local metadata; never block unlock or browsing.
    }
  }

  Future<void> loadRecentEntries() async {
    if (token == null) return;
    try {
      final values = await coreChannel.invokeListMethod<String>(
        'recentEntries',
      );
      if (!mounted || token == null) return;
      setState(() {
        recentEntryIDs = values ?? const [];
      });
    } on PlatformException {
      // Recent entries are optional local metadata.
    }
  }

  Future<void> recordRecentEntry(String id) async {
    if (token == null) return;
    try {
      final values = await coreChannel.invokeListMethod<String>(
        'recordRecentEntry',
        {'id': id},
      );
      if (!mounted || token == null) return;
      setState(() {
        recentEntryIDs = values ?? const [];
      });
    } on PlatformException {
      // A failed recent update must never block opening the entry.
    }
  }

  Future<void> toggleFavorite(String id) async {
    if (token == null || busy) return;
    try {
      final values = await coreChannel.invokeListMethod<String>(
        'toggleFavorite',
        {'id': id},
      );
      if (!mounted || token == null) return;
      setState(() {
        favoriteIDs
          ..clear()
          ..addAll(values ?? const []);
      });
    } on PlatformException catch (e) {
      if (mounted) setState(() => failure(e));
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
    final started = operation;
    setState(() => busy = true);
    try {
      final values = await coreChannel.invokeListMethod<String>(
        'setFavorites',
        {'ids': ids, 'favorited': favorited},
      );
      if (!mounted || started != operation || token == null) return;
      setState(() {
        favoriteIDs
          ..clear()
          ..addAll(values ?? const []);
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

  Future<void> page(int next, {int? started}) async {
    final generation = started ?? operation,
        current = token,
        request = ++searchRequest,
        query = filter.text;
    if (current == null) return;
    if (favoritesOnly || recentOnly) {
      setState(() {
        loadingFilteredEntries = true;
        entries = [];
      });
    } else if (loadingFilteredEntries) {
      setState(() => loadingFilteredEntries = false);
    }
    try {
      if (favoritesOnly || recentOnly) {
        final wanted = recentOnly ? recentEntryIDs.toSet() : favoriteIDs;
        final matches = <Map<String, dynamic>>[];
        var scanned = 0;
        var sourceTotal = 0;
        if (wanted.isNotEmpty) {
          do {
            final raw = await coreChannel.invokeMethod<String>(
              query.isEmpty ? 'page' : 'search',
              {...current, 'offset': scanned, 'query': query},
            );
            if (!mounted ||
                generation != operation ||
                request != searchRequest ||
                token?['epoch'] != current['epoch'])
              return;
            final projection = raw == null
                ? null
                : BridgeEntryPage.parse(jsonDecode(raw));
            if (projection == null || projection.epoch != current['epoch'])
              return;
            sourceTotal = projection.total;
            for (final entry in projection.entries) {
              if (wanted.contains(entry['id'])) matches.add(entry);
            }
            if (projection.entries.isEmpty) break;
            scanned += projection.entries.length;
          } while (scanned < sourceTotal && matches.length < wanted.length);
        }
        if (recentOnly) {
          final positions = {
            for (var index = 0; index < recentEntryIDs.length; index++)
              recentEntryIDs[index]: index,
          };
          matches.sort(
            (a, b) => (positions[a['id']] ?? recentEntryIDs.length).compareTo(
              positions[b['id']] ?? recentEntryIDs.length,
            ),
          );
        }
        if (!mounted || generation != operation || request != searchRequest)
          return;
        setState(() {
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
      BridgeEntryPage? projection;
      if (query.isEmpty && tagFilter == null && selectedGroup == null) {
        try {
          final typed = await entryPage(
            hostHandle: BigInt.from(current['host'] as int),
            sessionHandle: BigInt.from(current['handle'] as int),
            epoch: BigInt.from(current['epoch'] as int),
            offset: BigInt.from(next),
          );
          if (!mounted ||
              generation != operation ||
              request != searchRequest ||
              token?['handle'] != current['handle'] ||
              token?['epoch'] != current['epoch']) {
            return;
          }
          projection = BridgeEntryPage.fromFrb(typed);
        } on BridgeReadError catch (failure) {
          if (!mounted ||
              generation != operation ||
              request != searchRequest ||
              token?['handle'] != current['handle'] ||
              token?['epoch'] != current['epoch']) {
            return;
          }
          throw PlatformException(
            code: failure.name,
            message: entryPageErrorMessage(failure),
          );
        } catch (_) {}
      }
      if (projection == null) {
        final raw = await coreChannel.invokeMethod<String>(
          query.isEmpty
              ? (tagFilter != null
                    ? 'tagPage'
                    : selectedGroup == null
                    ? 'page'
                    : 'groupPage')
              : 'search',
          {
            ...current,
            'offset': next,
            'query': query,
            if (tagFilter != null) 'tag': tagFilter,
            if (selectedGroup != null) 'group': selectedGroup,
          },
        );
        if (raw == null) return;
        projection = BridgeEntryPage.parse(jsonDecode(raw));
      }
      final resolved = projection;
      if (!mounted ||
          generation != operation ||
          request != searchRequest ||
          token?['handle'] != current['handle'] ||
          token?['epoch'] != current['epoch'] ||
          resolved == null ||
          resolved.epoch != current['epoch']) {
        return;
      }
      setState(() {
        entries = resolved.entries;
        total = resolved.total;
        offset = next;
        batchSelecting = false;
        batchIDs.clear();
        batchAnchorID = null;
        clearSelection();
      });
    } on PlatformException catch (e) {
      if (mounted && generation == operation && request == searchRequest)
        setState(() {
          entries = [];
          clearSelection();
          failure(e);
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
    if (current == null) return;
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
    final request = selectionRequest, id = selected;
    try {
      final raw = await coreChannel.invokeMethod<String>('detail', {
        ...current,
        'id': id,
      });
      if (!mounted ||
          generation != operation ||
          request != selectionRequest ||
          raw == null)
        return;
      final detail = jsonDecode(raw) as Map<String, dynamic>;
      if (detail['epoch'] != current['epoch']) return;
      final loaded = (detail['fields'] as List).cast<Map<String, dynamic>>();
      final icon = (detail['icon'] as Map?)?.cast<String, dynamic>();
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
        detailRevision = detail['revision'] as int?;
        final location = detail['location'] as Map?;
        selectedRecycled = location?['recycled'] == true;
        selectedEntryGroup = location?['group'] as String?;
        selectedEntryGroupName = location?['name'] as String?;
        selectedIcon = icon;
        selectedIconBytes = iconBytes;
        selectedTags = (detail['tags'] as List?)?.cast<String>() ?? [];
        selectedInheritedTags =
            (detail['inheritedTags'] as List?)?.cast<String>() ?? [];
      });
      if (id != null) unawaited(recordRecentEntry(id));
      if (!selectedRecycled && loaded.any((field) => field['name'] == 'otp')) {
        unawaited(loadTotp());
      }
    } on PlatformException catch (e) {
      if (mounted && generation == operation && request == selectionRequest)
        setState(() => failure(e));
    } finally {
      if (mounted && generation == operation && request == selectionRequest)
        setState(() {
          loadingDetail = false;
        });
    }
  }

  Future<void> loadTotp() async {
    final current = token, id = selected;
    if (current == null || id == null) return;
    final request = selectionRequest, generation = ++totpRequest;
    try {
      final raw = await coreChannel.invokeMethod<String>('totp', {
        ...current,
        'id': id,
      });
      if (!mounted ||
          request != selectionRequest ||
          generation != totpRequest ||
          raw == null)
        return;
      final value = jsonDecode(raw) as Map<String, dynamic>;
      if (value['epoch'] != current['epoch']) return;
      setState(() {
        totp = value;
        totpRemaining = (value['expires_in'] as num?)?.toInt() ?? 0;
      });
      totpTimer?.cancel();
      totpTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
        if (!mounted || totp == null || request != selectionRequest) {
          timer.cancel();
          return;
        }
        if (totpRemaining > 1) {
          setState(() => totpRemaining--);
        } else {
          timer.cancel();
          setState(() => totpRemaining = 0);
          unawaited(loadTotp());
        }
      });
    } on PlatformException {
      // A missing or malformed otp field is an optional capability, not a page error.
      if (mounted && request == selectionRequest && generation == totpRequest) {
        setState(() {
          totp = null;
          totpRemaining = 0;
        });
      }
    }
  }

  Future<void> copyTotp() async {
    final code = totp?['code'] as String?;
    if (code == null) return;
    final copied = await protectedClipboard.copy(code);
    if (!mounted) return;
    if (copied) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('已复制验证码，将自动清除'),
          duration: Duration(seconds: 2),
        ),
      );
    }
  }

  Future<void> openWebsite() async {
    final current = token, id = selected;
    if (current == null ||
        id == null ||
        busy ||
        editing ||
        leaving ||
        openingURL)
      return;
    final started = operation, request = selectionRequest;
    setState(() => openingURL = true);
    try {
      await coreChannel.invokeMethod<bool>('openURL', {...current, 'id': id});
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
        request = selectionRequest;
    if (current == null || id == null) return;
    final fieldRequest = (fieldRequests[field] ?? 0) + 1;
    if (!copy) {
      fieldRequests[field] = fieldRequest;
    }
    if (!copy && revealed.containsKey(field)) {
      setState(() {
        revealed.remove(field);
        revealTimers.remove(field)?.cancel();
      });
      return;
    }
    try {
      final raw = await coreChannel.invokeMethod<String>(
        copy ? 'copyField' : 'field',
        {...current, 'id': id, 'field': field},
      );
      if (!mounted || generation != operation || request != selectionRequest)
        return;
      if (copy) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('已复制，将自动清除'),
            duration: Duration(seconds: 2),
          ),
        );
        return;
      }
      if (raw == null || fieldRequests[field] != fieldRequest) return;
      final value = jsonDecode(raw) as Map<String, dynamic>;
      if (value['epoch'] != current['epoch']) return;
      setState(() {
        revealed[field] = value['value'] as String;
      });
      revealTimers.remove(field)?.cancel();
      revealTimers[field] = Timer(const Duration(seconds: 30), () {
        if (mounted &&
            request == selectionRequest &&
            fieldRequests[field] == fieldRequest) {
          setState(() {
            revealed.remove(field);
            revealTimers.remove(field);
          });
        }
      });
    } on PlatformException catch (e) {
      if (mounted && generation == operation && request == selectionRequest)
        setState(() => failure(e));
    }
  }

  Future<void> lock() async {
    final currentName = name, selection = sourceSelection;
    final keepKeyfile = keyfile, keepUsePassword = usePassword;
    dismissEditor();
    sessionController.advance();
    setState(() {
      clearView();
      name = currentName;
      sourceSelection = selection;
      keyfile = keepKeyfile;
      usePassword = keepUsePassword;
      busy = false;
      error = null;
    });
    try {
      await coreChannel.invokeMethod<void>('lock');
      await refreshLockedRecovery();
    } on PlatformException catch (e) {
      if (mounted) setState(() => failure(e));
    }
  }

  Future<void> refreshLockedRecovery() async {
    final selection = sourceSelection, started = operation;
    if (selection == null) return;
    try {
      final disposition = await coreChannel.invokeMethod<int>(
        'lockedRecovery',
        {'selection': selection},
      );
      if (mounted && started == operation && sourceSelection == selection) {
        setState(() => recovery = disposition ?? 0);
      }
    } on PlatformException catch (e) {
      if (mounted && started == operation && sourceSelection == selection) {
        setState(() => failure(e));
      }
    }
  }

  void dismissEditor() {
    retireWorkspace();
    for (final controller in structureControllers) {
      controller.clear();
    }
    editorController?.clear();
    editorNameController?.clear();
    editing = false;
    final dialog = editorContext;
    if (dialog != null && dialog.mounted) Navigator.of(dialog).pop();
    editorContext = null;
  }

  void retireWorkspace() {
    if (!workspaceOpen && workspaceFields.isEmpty) return;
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

  Future<void> openEntryWorkspace() async {
    final current = token, id = selected, started = operation;
    if (current == null ||
        id == null ||
        busy ||
        editing ||
        leaving ||
        selectedRecycled ||
        token?['editable'] != true)
      return;
    if (!authorized) {
      await authorize();
      if (!mounted || started != operation || !authorized) return;
    }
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
        final raw = await coreChannel.invokeMethod<String>('field', {
          ...current,
          'id': id,
          'field': fieldName,
        });
        if (!mounted ||
            started != operation ||
            !draftLifecycleController.accepts(instance) ||
            raw == null) {
          return;
        }
        final payload = jsonDecode(raw) as Map<String, dynamic>;
        if (payload['epoch'] != current['epoch'] ||
            (payload['revision'] != null &&
                payload['revision'] != detailRevision)) {
          throw PlatformException(code: 'stale', message: '条目已改变，请重新打开编辑器');
        }
        loaded.add(
          EntryDraftField(
            fieldName,
            field['protected'] == true,
            payload['value'] as String,
          ),
        );
      }
      final attachmentRaw = await coreChannel.invokeMethod<String>(
        'attachments',
        {...current, 'id': id, 'offset': 0},
      );
      if (!mounted ||
          started != operation ||
          !draftLifecycleController.accepts(instance))
        return;
      final attachmentData = attachmentRaw == null
          ? null
          : jsonDecode(attachmentRaw) as Map<String, dynamic>;
      setState(() {
        final existing = <DraftAttachment>[];
        for (final item
            in (attachmentData?['attachments'] as List? ?? const [])) {
          final attachment = DraftAttachment.parse(
            Map<String, dynamic>.from(item as Map),
          );
          if (attachment == null)
            throw PlatformException(code: 'invalid', message: '无法读取附件列表，请重试');
          existing.add(attachment);
        }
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

  Future<void> openCreateWorkspace() async {
    final started = operation;
    if (token?['editable'] != true ||
        busy ||
        editing ||
        leaving ||
        recycledGroup)
      return;
    if (!authorized) {
      await authorize();
      if (!mounted || started != operation || !authorized) return;
    }
    final instance = draftLifecycleController.begin(creating: true);
    draftAttachmentsController.begin(instance);
    setState(() {
      workspaceTemplate = EntryTemplate.login;
      workspaceFields = workspaceTemplate.fields
          .map((field) => EntryDraftField(field.name, field.protected, ''))
          .toList();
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
      workspaceFields = choice.fields
          .map((field) => EntryDraftField(field.name, field.protected, ''))
          .toList();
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
    final byId = {
      for (final item in groups)
        if (item['id'] is String) item['id'] as String: item,
    };
    String pathFor(Map<String, dynamic> group) {
      final names = <String>[];
      final visited = <String>{};
      Map<String, dynamic>? current = group;
      while (current != null && names.length < 256) {
        final id = current['id'] as String?;
        if (id == null || !visited.add(id)) break;
        if (current['parent'] == null) {
          names.insert(0, '密码库根目录');
        } else {
          names.insert(0, current['name'] as String);
        }
        current = byId[current['parent']];
      }
      return names.join(' › ');
    }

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
                                  for (final item in groups) {
                                    if (item['id'] is String)
                                      byId[item['id'] as String] = item;
                                  }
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

  void addWorkspaceTotp() {
    if (!workspaceOpen ||
        workspaceSaving ||
        workspaceStaged ||
        workspaceFields.any((field) => field.name == 'otp' && !field.removed)) {
      return;
    }
    setState(
      () => workspaceFields.add(EntryDraftField('otp', true, '', isNew: true)),
    );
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

  Future<bool> _validateTotp(String uri) async {
    try {
      final raw = await coreChannel.invokeMethod<String>('totpValidate', {
        'uri': uri,
      });
      if (raw == null) return false;
      return (jsonDecode(raw) as Map)['valid'] == true;
    } on PlatformException {
      return false;
    }
  }

  WorkspaceDraft _snapshotWorkspace() {
    // Controllers buffer platform input; publish immutable values before any
    // history or save operation consumes the current form.
    draftFormController.update(
      fields: [
        for (final field in workspaceFields)
          DraftFieldState(
            name: field.name,
            protected: field.protected,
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
    final draft = draftHistoryController.undo(_snapshotWorkspace());
    if (draft != null) _restoreWorkspaceDraft(draft);
  }

  void redoWorkspace() {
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

  Future<void> closeEntryWorkspace() async {
    if (!workspaceOpen || workspaceSaving) return;
    final started = operation, instance = workspaceInstance;
    if (!workspaceStaged &&
        (workspaceFields.any((field) => field.changed) ||
            workspaceGroup != workspaceInitialGroup ||
            !listEquals(workspaceTags, workspaceInitialTags) ||
            workspaceAddedAttachments.isNotEmpty ||
            workspaceRemovedAttachments.isNotEmpty)) {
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
        workspaceLoading ||
        current == null ||
        (!workspaceCreating && id == null))
      return;
    // Freeze the submitted values before asynchronous validation yields.
    final draft = _snapshotWorkspace();
    final addedAttachments = List.of(workspaceAddedAttachments);
    final removedAttachments = List.of(workspaceRemovedAttachments);
    final creating = workspaceCreating;
    final revision = detailRevision;
    final changed = draft.fields
        .where(
          (field) =>
              (field.isNew
                  ? !field.removed
                  : field.removed || field.value != field.original) &&
              !(field.name == 'otp' &&
                  field.isNew &&
                  field.value.trim().isEmpty),
        )
        .toList();
    final groupChanged = !creating && draft.group != workspaceInitialGroup;
    final tagsChanged =
        !creating && !listEquals(draft.tags, workspaceInitialTags);
    if (!creating &&
        !workspaceStaged &&
        changed.isEmpty &&
        !groupChanged &&
        !tagsChanged &&
        removedAttachments.isEmpty &&
        addedAttachments.isEmpty) {
      await closeEntryWorkspace();
      return;
    }
    if (!workspaceStaged &&
        draft.fields.any(
          (field) => !field.removed && utf8.encode(field.value).length > 8192,
        )) {
      setState(() => workspaceError = '内容过长，请缩短后重试');
      return;
    }
    if (!workspaceStaged &&
        draft.fields.any(
          (field) =>
              !field.removed &&
              field.name == 'Title' &&
              field.value.trim().isEmpty,
        )) {
      setState(() => workspaceError = '请输入标题');
      return;
    }
    if (!draftLifecycleController.beginSave(instance)) return;
    setState(() {
      workspaceError = null;
    });
    try {
      final otp = draft.fields
          .where((field) => field.name == 'otp' && !field.removed)
          .firstOrNull;
      if (!workspaceStaged && otp != null && otp.value.trim().isNotEmpty) {
        final valid = await _validateTotp(otp.value.trim());
        if (!mounted ||
            started != operation ||
            !draftLifecycleController.accepts(instance))
          return;
        if (!valid) {
          setState(() {
            draftLifecycleController.saveFailed(instance);
            workspaceError = '一次性密码 URI 无效，请粘贴标准 otpauth://totp/ 地址';
          });
          return;
        }
      }
      if (!workspaceStaged) {
        final rootGroup =
            groups.firstWhere(
                  (group) =>
                      group['parent'] == null && group['recycle_bin'] != true,
                  orElse: () => <String, dynamic>{'id': null},
                )['id']
                as String?;
        final destination = draft.group ?? rootGroup;
        final result = creating
            ? await coreChannel.invokeMapMethod<String, dynamic>(
                'createEntry',
                {
                  ...current,
                  'attachmentTokens': [
                    for (final attachment in addedAttachments)
                      attachment['token'],
                  ],
                  'mutation': jsonEncode({
                    'kind': 'create_entry',
                    'group': draft.group,
                    'tags': draft.tags,
                    'fields': [
                      for (final field in draft.fields)
                        if (!field.removed)
                          {
                            'name': field.name,
                            'value': field.value,
                            'protected': field.name == 'otp'
                                ? true
                                : field.protected
                                ? true
                                : null,
                          },
                    ],
                  }),
                },
              )
            : changed.isEmpty &&
                  groupChanged &&
                  !tagsChanged &&
                  removedAttachments.isEmpty &&
                  addedAttachments.isEmpty
            ? await coreChannel.invokeMapMethod<String, dynamic>('mutate', {
                ...current,
                'mutation': jsonEncode({
                  'kind': 'move_entry',
                  'id': id,
                  'group': destination,
                }),
              })
            : await coreChannel.invokeMapMethod<String, dynamic>('edit', {
                ...current,
                'id': id,
                'revision': revision,
                'attachmentTokens': [
                  for (final attachment in addedAttachments)
                    attachment['token'],
                ],
                if (groupChanged) 'group': destination,
                if (tagsChanged) 'tags': jsonEncode(draft.tags),
                if (removedAttachments.isNotEmpty)
                  'removeAttachments': removedAttachments.toList(),
                'fields': jsonEncode([
                  for (final field in changed)
                    {
                      'name': field.name,
                      'value': field.removed ? '' : field.value,
                      'protected': field.removed
                          ? null
                          : field.name == 'otp'
                          ? true
                          : field.isNew
                          ? field.protected
                          : null,
                      if (field.removed) 'remove': true,
                    },
                ]),
              });
        if (!mounted ||
            started != operation ||
            !draftLifecycleController.accepts(instance))
          return;
        if (result == null) {
          throw PlatformException(code: 'edit_pending', message: '尚未确认修改，请重试');
        }
        setState(() {
          draftLifecycleController.markStaged(instance);
          dirty = result['dirty'] == true;
        });
      }
      final saved = await coreChannel.invokeMapMethod<String, dynamic>(
        'save',
        current,
      );
      if (!mounted ||
          started != operation ||
          !draftLifecycleController.accepts(instance))
        return;
      if (saved?['dirty'] != false) {
        throw PlatformException(
          code: 'save_pending',
          message: '尚未确认写入磁盘，请重试保存',
        );
      }
      final created = workspaceCreating;
      setState(() {
        draftAttachmentsController.saved(instance);
        retireWorkspace();
        editing = false;
        dirty = false;
        clearSelection();
      });
      if (created) await loadGroups();
      await page(0);
      if (!created && mounted && started == operation)
        await selectRefreshedEntry(id);
    } on PlatformException catch (e) {
      if (!mounted ||
          started != operation ||
          !draftLifecycleController.accepts(instance))
        return;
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
              ? '修改已保留，但尚未写入密码库。${e.message ?? '请重试保存'}'
              : e.message ?? '无法保留修改，请重试';
        });
      }
    }
  }

  Future<void> refreshEditingState() async {
    final started = operation;
    final state = await coreChannel.invokeMapMethod<String, dynamic>(
      'editingState',
    );
    final parsed = BridgeEditingState.parse(state);
    if (mounted && started == operation && parsed != null)
      setState(() {
        dirty = parsed.dirty;
        authorized = parsed.authorized;
      });
  }

  Future<bool> save() async {
    if (busy || editing || token == null) return false;
    final started = operation;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await coreChannel.invokeMethod<void>('save', token);
      if (!mounted || started != operation) return false;
      await refreshEditingState();
      return !dirty;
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
    final selection = sourceSelection;
    String? ticket;
    try {
      ticket = await coreChannel.invokeMethod<String>('prepareDiscard', {
        'selection': selection,
      });
    } on PlatformException {
      // Copying current accepted contents does not require a retirement confirmation.
    }
    if (!mounted || started != operation || token == null) return;
    final choice = await showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (context) {
        editorContext = context;
        return AlertDialog(
          title: const Text('密码库文件已改变'),
          content: Text(
            '文件可能已被其他应用修改，当前修改尚未保存。可以保留当前修改另存为新文件，或放弃当前修改并重新载入磁盘上的文件。${ticket == null ? '\n暂时无法确认要放弃的修改，请先另存，或取消后重试。' : ''}',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, 'cancel'),
              child: const Text('取消'),
            ),
            TextButton(
              onPressed: ticket == null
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
    if (!mounted || started != operation) return;
    if (choice == 'copy') {
      setState(() {
        busy = false;
      });
      await saveAs(fromConflict: true);
    } else if (choice == 'reload' && ticket != null) {
      try {
        await coreChannel.invokeMethod<void>('discard', {'ticket': ticket});
        if (!mounted || started != operation) return;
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
  }

  Future<void> saveAs({bool fromConflict = false}) async {
    if (busy ||
        editing ||
        (leaving && !fromConflict) ||
        token?['editable'] != true)
      return;
    final arguments = {...token!, 'selection': sourceSelection};
    await runSaveAs('saveAs', arguments);
  }

  Future<void> runSaveAs(
    String initialMethod,
    Map<String, dynamic> arguments,
  ) async {
    final started = operation;
    setState(() {
      busy = true;
      error = null;
    });
    var method = initialMethod;
    var savedCopyAvailable = false;
    try {
      while (mounted && started == operation) {
        String? message;
        try {
          final result = await coreChannel.invokeMapMethod<String, dynamic>(
            method,
            arguments,
          );
          if (!mounted || started != operation) return;
          if (result != null) {
            setState(() {
              clearView();
              name = result['name'] as String?;
              sourceSelection = result['selection'] as String?;
              recovery = result['recovery'] as int? ?? 0;
              sourceNotice = result['readOnlyNotice'] as String?;
            });
            ScaffoldMessenger.of(context)
                .showSnackBar(const SnackBar(content: Text('副本已保存，请解锁后继续使用。')));
            return;
          }
          if (method == initialMethod) return;
          message = '尚未检查保存结果。可以重新选择刚才的文件夹，或取消另存。';
        } on PlatformException catch (e) {
          if (!mounted || started != operation) return;
          if (method == 'openSavedCopy') {
            setState(() => failure(e));
            return;
          }
          if (e.code != 'save_as_pending' &&
              e.code != 'save_as_saved' &&
              method == initialMethod) {
            setState(() => failure(e));
            return;
          }
          if (e.code == 'save_as_saved') savedCopyAvailable = true;
          message = e.message ?? '无法完成另存，请检查文件权限与可用空间。';
        }
        final choice = await showDialog<String>(
          context: context,
          barrierDismissible: false,
          builder: (context) {
            editorContext = context;
            return AlertDialog(
              title: const Text('检查另存结果'),
              content: Text('$message\n取消不会删除已经保存的文件。'),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(context, 'cancel'),
                  child: const Text('取消另存'),
                ),
                if (savedCopyAvailable)
                  TextButton(
                    onPressed: () => Navigator.pop(context, 'open'),
                    child: const Text('打开已保存副本'),
                  ),
                FilledButton(
                  onPressed: () => Navigator.pop(context, 'check'),
                  child: const Text('检查保存结果'),
                ),
              ],
            );
          },
        );
        editorContext = null;
        if (!mounted || started != operation) return;
        if (choice == 'open') {
          method = 'openSavedCopy';
          continue;
        }
        if (choice != 'check') {
          await coreChannel.invokeMethod<void>('cancelSaveAs', arguments);
          return;
        }
        method = 'checkSaveAs';
      }
    } on PlatformException catch (e) {
      if (mounted && started == operation) setState(() => failure(e));
    } finally {
      if (mounted && started == operation) {
        setState(() {
          busy = false;
        });
        await synchronize();
        await loadRecentVaults();
      }
    }
  }

  Future<bool> mayLeave() async {
    if (busy || editing || leaving) return false;
    setState(() {
      leaving = true;
    });
    final started = operation;
    try {
      await refreshEditingState();
      if (!mounted || started != operation) return false;
      if (!dirty) return true;
      final ticket = await coreChannel.invokeMethod<String>('prepareDiscard', {
        'selection': sourceSelection,
      });
      if (!mounted || started != operation) return false;
      final choice = await showDialog<String>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('保存对密码库的修改？'),
          content: const Text('保存会更新原文件。放弃后将打开或保留上次保存的内容。'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, 'cancel'),
              child: const Text('取消'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context, 'discard'),
              child: const Text('放弃修改'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, 'save'),
              child: const Text('保存'),
            ),
          ],
        ),
      );
      if (!mounted || started != operation) return false;
      if (choice == 'save') return await save();
      if (choice == 'discard') {
        await coreChannel.invokeMethod<void>('discard', {'ticket': ticket});
        if (!mounted || started != operation) return false;
        setState(() {
          clearView();
          name = null;
        });
        return true;
      }
      return false;
    } on PlatformException catch (e) {
      if (mounted && started == operation) setState(() => failure(e));
      return false;
    } finally {
      if (mounted)
        setState(() {
          leaving = false;
        });
    }
  }

  Future<void> authorize() async {
    if (busy || editing || leaving) return;
    final started = operation;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final granted = await coreChannel.invokeMethod<bool>(
        'authorizeEditing',
        token,
      );
      if (mounted && started == operation && granted == true)
        await refreshEditingState();
    } on PlatformException catch (e) {
      if (mounted && started == operation) setState(() => failure(e));
    } finally {
      if (mounted && started == operation)
        setState(() {
          busy = false;
        });
    }
  }

  Future<GeneratedPassword?> generatePassword(
    Map<String, dynamic> options,
  ) async {
    final current = token, started = operation;
    if (current == null) return null;
    final raw = await coreChannel.invokeMethod<String>('generatePassword', {
      ...current,
      ...options,
    });
    if (!mounted || started != operation || token != current || raw == null)
      return null;
    final result = jsonDecode(raw) as Map;
    if (result['epoch'] != current['epoch']) return null;
    final value = result['value'];
    final entropyBits = result['entropyBits'];
    if (value is! String ||
        entropyBits is! int ||
        entropyBits < 0 ||
        entropyBits > 1000 ||
        value.length > 128 ||
        (options['mode'] == 'phrase'
            ? value.split(' ').length != options['words']
            : value.length != options['length'])) {
      throw PlatformException(code: 'unavailable');
    }
    return GeneratedPassword(value, entropyBits);
  }

  Future<void> editField(String? field, {bool protected = false}) async {
    final current = token, id = selected, started = operation;
    if (current == null || id == null || editing || busy || leaving) return;
    if (!authorized) {
      await authorize();
      if (!authorized || !mounted || started != operation) return;
    }
    editing = true;
    final controller = TextEditingController(),
        nameController = TextEditingController(text: field ?? '');
    editorController = controller;
    editorNameController = nameController;
    bool conflictAfterEditor = false;
    try {
      if (field != null) {
        final raw = await coreChannel.invokeMethod<String>('field', {
          ...current,
          'id': id,
          'field': field,
        });
        if (!mounted || started != operation || raw == null) return;
        final payload = jsonDecode(raw) as Map<String, dynamic>;
        if (payload['epoch'] != current['epoch']) return;
        controller.text = payload['value'] as String;
      }
      if (!mounted || started != operation) return;
      bool applying = false,
          generating = false,
          concealed = field == null || protected || field == 'Password',
          protectNew = true,
          staged = false;
      String? problem;
      final route = DialogRoute<void>(
        context: context,
        barrierDismissible: false,
        builder: (context) {
          editorContext = context;
          return StatefulBuilder(
            builder: (context, update) => AlertDialog(
              title: Text(field == null ? '添加字段' : '编辑${fieldLabel(field)}'),
              content: SizedBox(
                width: 440,
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (field == null)
                        Semantics(
                          label: '字段名称',
                          child: TextField(
                            autofillHints: null,
                            enableIMEPersonalizedLearning: false,
                            enableSuggestions: false,
                            autocorrect: false,
                            smartDashesType: SmartDashesType.disabled,
                            smartQuotesType: SmartQuotesType.disabled,
                            spellCheckConfiguration:
                                const SpellCheckConfiguration.disabled(),
                            key: const Key('new-field-name'),
                            controller: nameController,
                            decoration: const InputDecoration(
                              label: ExcludeSemantics(child: Text('字段名称')),
                            ),
                            enabled: !applying && !generating && !staged,
                          ),
                        ),
                      Semantics(
                        label: '内容',
                        child: protectedTextField(
                          TextField(
                            autofillHints: null,
                            enableIMEPersonalizedLearning: false,
                            enableSuggestions: false,
                            autocorrect: false,
                            smartDashesType: SmartDashesType.disabled,
                            smartQuotesType: SmartQuotesType.disabled,
                            spellCheckConfiguration:
                                const SpellCheckConfiguration.disabled(),
                            key: const Key('field-editor'),
                            controller: controller,
                            obscureText: concealed,
                            maxLines: concealed ? 1 : 5,
                            minLines: concealed ? 1 : 2,
                            enabled: !applying && !generating && !staged,
                            onChanged: (_) {},
                            decoration: InputDecoration(
                              label: ExcludeSemantics(child: Text('内容')),
                              suffixIcon: const SizedBox(width: 48),
                            ),
                          ),
                          visibilityControl: IconButton(
                            tooltip: concealed ? '显示' : '隐藏',
                            onPressed: () => update(() {
                              concealed = !concealed;
                            }),
                            icon: Icon(
                              concealed
                                  ? Icons.visibility
                                  : Icons.visibility_off,
                              semanticLabel: concealed ? '显示内容' : '隐藏内容',
                            ),
                          ),
                        ),
                      ),
                      if (field == 'Password')
                        PasswordGenerator(
                          generate: generatePassword,
                          enabled: !applying && !staged,
                          onBusyChanged: (value) {
                            if (context.mounted &&
                                (ModalRoute.of(context)?.isCurrent ?? false))
                              update(() => generating = value);
                          },
                          onGenerated: (value) {
                            update(() {
                              controller.text = value;
                              concealed = true;
                            });
                          },
                        ),
                      if (field == null)
                        CheckboxListTile(
                          title: const Text('保护此字段'),
                          value: protectNew,
                          onChanged: applying || staged
                              ? null
                              : (value) => update(() {
                                  protectNew = value ?? true;
                                }),
                        ),
                      if (problem != null)
                        Padding(
                          padding: const EdgeInsets.only(top: 12),
                          child: Text(problem!),
                        ),
                    ],
                  ),
                ),
              ),
              actions: [
                TextButton(
                  onPressed: applying ? null : () => Navigator.pop(context),
                  child: Text(staged ? '保留修改并关闭' : '取消'),
                ),
                FilledButton(
                  key: const Key('apply-edit'),
                  onPressed: applying || generating
                      ? null
                      : () async {
                          if (!staged && nameController.text.isEmpty) {
                            update(() {
                              problem = '请输入字段名称';
                            });
                            return;
                          }
                          update(() {
                            applying = true;
                            problem = null;
                          });
                          try {
                            if (!staged) {
                              final result = await coreChannel
                                  .invokeMapMethod<String, dynamic>('edit', {
                                    ...current,
                                    'id': id,
                                    'fields': jsonEncode([
                                      {
                                        'name': nameController.text,
                                        'value': controller.text,
                                        'protected': field == null
                                            ? protectNew
                                            : null,
                                      },
                                    ]),
                                  });
                              if (!mounted ||
                                  started != operation ||
                                  !context.mounted)
                                return;
                              staged = true;
                              setState(() => dirty = result?['dirty'] == true);
                            }
                            final saved = await coreChannel
                                .invokeMapMethod<String, dynamic>(
                                  'save',
                                  current,
                                );
                            if (!mounted ||
                                started != operation ||
                                !context.mounted)
                              return;
                            if (saved?['dirty'] != false) {
                              throw PlatformException(
                                code: 'save_pending',
                                message: '尚未确认写入磁盘，请重试保存',
                              );
                            }
                            setState(() {
                              dirty = false;
                              clearSelection();
                            });
                            controller.clear();
                            Navigator.pop(context);
                          } on PlatformException catch (e) {
                            if (e.code == 'core_10' &&
                                staged &&
                                mounted &&
                                started == operation &&
                                context.mounted) {
                              conflictAfterEditor = true;
                              Navigator.pop(context);
                              return;
                            }
                            if (mounted &&
                                started == operation &&
                                context.mounted)
                              update(() {
                                problem = staged
                                    ? '修改已安全保留，但尚未写入密码库。${e.message ?? '请重试保存'}'
                                    : e.message ?? '无法应用修改，请重试';
                                applying = false;
                              });
                          }
                        },
                  child: Text(
                    applying
                        ? (staged ? '正在写入密码库…' : '正在保留修改…')
                        : staged
                        ? '重试保存'
                        : '保存',
                  ),
                ),
              ],
            ),
          );
        },
      );
      await Navigator.of(context).push(route);
      await route.completed;
      if (mounted && started == operation) {
        await page(0);
        if (mounted && started == operation) await selectRefreshedEntry(id);
      }
    } on PlatformException catch (e) {
      if (mounted && started == operation) setState(() => failure(e));
    } finally {
      editorContext = null;
      editorController = null;
      editorNameController = null;
      controller.clear();
      controller.dispose();
      nameController.clear();
      nameController.dispose();
      if (mounted) {
        setState(() => editing = false);
      } else {
        editing = false;
      }
    }
    if (conflictAfterEditor && mounted && started == operation) {
      await resolveSaveConflict(started);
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
    bool saving = false, withPassword = true, hidden = true, needsCheck = false;
    String? chosenKeyfile, dialogError;
    Map<String, dynamic>? created;
    final route = DialogRoute<Map<String, dynamic>>(
      context: context,
      barrierDismissible: false,
      builder: (dialog) {
        editorContext = dialog;
        return StatefulBuilder(
          builder: (dialog, update) {
            Future<void> submit({bool check = false}) async {
              if (title.text.trim().isEmpty) {
                update(() => dialogError = '请输入密码库名称');
                return;
              }
              if (utf8.encode(title.text).length > 4096) {
                update(() => dialogError = '名称过长，请缩短后重试');
                return;
              }
              if (!withPassword && chosenKeyfile == null) {
                update(() => dialogError = '请设置主密码或选择密钥文件');
                return;
              }
              if (withPassword &&
                  (secret.text != confirmation.text ||
                      (secret.text.isEmpty && chosenKeyfile == null))) {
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
                final result = await coreChannel
                    .invokeMapMethod<String, dynamic>(
                      check ? 'recoverCreation' : 'createVault',
                      {
                        'selection': sourceSelection,
                        'name': title.text,
                        if (withPassword) 'password': entered,
                        'useKeyfile': chosenKeyfile != null,
                      },
                    );
                if (!mounted || started != operation || !dialog.mounted) return;
                if (result == null) {
                  update(() => saving = false);
                  return;
                }
                for (final controller in controllers) {
                  controller.clear();
                }
                Navigator.pop(dialog, {
                  ...result,
                  'entered': entered,
                  'withPassword': withPassword,
                });
              } on PlatformException catch (e) {
                if (mounted && started == operation && dialog.mounted)
                  update(() {
                    saving = false;
                    needsCheck = e.code == 'core_14' || e.code == 'core_15';
                    dialogError = needsCheck
                        ? '创建结果尚未确认。请检查文件后再继续，现有文件不会被覆盖。'
                        : (e.message ?? '无法创建密码库，请重试');
                  });
              }
            }

            return AlertDialog(
              title: const Text('新建密码库'),
              content: SizedBox(
                width: 440,
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        defaultTargetPlatform == TargetPlatform.macOS
                            ? '设置主密码，再选择保存位置。主密码无法通过 Keeplune 找回，请妥善保管。'
                            : '设置解锁方式，再选择保存位置。请妥善保管主密码和密钥文件。',
                      ),
                      const SizedBox(height: 20),
                      Semantics(
                        label: '密码库名称',
                        child: TextField(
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
                          enabled: !saving,
                          autofocus: true,
                          decoration: const InputDecoration(
                            label: ExcludeSemantics(child: Text('密码库名称')),
                            border: OutlineInputBorder(),
                          ),
                        ),
                      ),
                      if (defaultTargetPlatform != TargetPlatform.macOS)
                        CheckboxListTile(
                          contentPadding: EdgeInsets.zero,
                          title: const Text('使用主密码'),
                          value: withPassword,
                          onChanged: saving
                              ? null
                              : (value) => update(() {
                                  withPassword = value!;
                                  secret.clear();
                                  confirmation.clear();
                                }),
                        ),
                      if (withPassword) ...[
                        Semantics(
                          label: '主密码',
                          child: protectedTextField(
                            TextField(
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
                              enabled: !saving,
                              obscureText: hidden,
                              decoration: InputDecoration(
                                label: ExcludeSemantics(child: Text('主密码')),
                                border: const OutlineInputBorder(),
                                suffixIcon: const SizedBox(width: 48),
                              ),
                            ),
                            visibilityControl: IconButton(
                              tooltip: hidden ? '显示密码' : '隐藏密码',
                              onPressed: saving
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
                        const SizedBox(height: 14),
                        Semantics(
                          label: '确认主密码',
                          child: protectedTextField(
                            TextField(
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
                              enabled: !saving,
                              obscureText: true,
                              decoration: const InputDecoration(
                                label: ExcludeSemantics(child: Text('确认主密码')),
                                border: OutlineInputBorder(),
                              ),
                            ),
                          ),
                        ),
                      ],
                      const SizedBox(height: 14),
                      if (defaultTargetPlatform != TargetPlatform.macOS)
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                chosenKeyfile ?? '未选择密钥文件',
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            TextButton(
                              onPressed: saving
                                  ? null
                                  : () async {
                                      try {
                                        final name = await coreChannel
                                            .invokeMethod<String>(
                                              'selectCreationKeyfile',
                                            );
                                        if (mounted &&
                                            started == operation &&
                                            dialog.mounted &&
                                            name != null)
                                          update(() => chosenKeyfile = name);
                                      } on PlatformException catch (e) {
                                        if (mounted &&
                                            started == operation &&
                                            dialog.mounted)
                                          update(() => dialogError = e.message);
                                      }
                                    },
                              child: const Text('选择密钥文件'),
                            ),
                            if (chosenKeyfile != null)
                              IconButton(
                                tooltip: '移除密钥文件',
                                onPressed: saving
                                    ? null
                                    : () async {
                                        await coreChannel.invokeMethod<void>(
                                          'clearCreationKeyfile',
                                        );
                                        if (mounted &&
                                            started == operation &&
                                            dialog.mounted)
                                          update(() => chosenKeyfile = null);
                                      },
                                icon: const Icon(
                                  Icons.close,
                                  semanticLabel: '移除密钥文件',
                                ),
                              ),
                          ],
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
                TextButton(
                  onPressed: saving
                      ? null
                      : () {
                          for (final c in controllers) {
                            c.clear();
                          }
                          Navigator.pop(dialog);
                        },
                  child: const Text('取消'),
                ),
                if (needsCheck)
                  TextButton(
                    key: const Key('check-created-vault'),
                    onPressed: saving ? null : () => submit(check: true),
                    child: const Text('检查并打开'),
                  ),
                FilledButton(
                  key: const Key('create-vault'),
                  onPressed: saving || needsCheck ? null : submit,
                  child: Text(saving ? '正在创建…' : '选择位置并创建'),
                ),
              ],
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
      try {
        await coreChannel.invokeMethod<void>('cancelCreate');
      } on PlatformException {
        /* Native disposal also revokes the request. */
      }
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
      keyfile = (created['keyfile'] as String?)?.isNotEmpty == true
          ? created['keyfile'] as String
          : null;
      usePassword = created['withPassword'] as bool;
      error = null;
    });
    await unlockWithRecovery(suppliedSecret: created['entered'] as String);
  }

  Future<void> loadGroups({bool more = false}) async {
    final current = token, started = operation, request = ++groupRequest;
    if (current == null) return;
    try {
      final raw = await coreChannel.invokeMethod<String>('groups', {
        ...current,
        'offset': more ? groups.length : 0,
      });
      if (!mounted ||
          started != operation ||
          request != groupRequest ||
          raw == null)
        return;
      final data = jsonDecode(raw) as Map<String, dynamic>;
      if (data['epoch'] != current['epoch']) return;
      setState(() {
        final items = (data['groups'] as List).cast<Map<String, dynamic>>();
        groups = more ? [...groups, ...items] : items;
        groupTotal = data['total'] as int;
      });
    } on PlatformException catch (e) {
      if (mounted && started == operation) setState(() => failure(e));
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
    if (!mounted || busy || editing || leaving || token?['editable'] != true)
      return false;
    final group = groups
        .where((group) => group['id'] == request.id)
        .firstOrNull;
    if (group == null) return false;
    return request.allowsTarget(
      root: group['parent'] == null,
      recycleBin: group['recycle_bin'] == true,
      recycled: group['recycled'] == true,
    );
  }

  Future<void> dispatchGroupOperation(
    String action,
    Map<String, dynamic> group,
  ) async {
    final operation = switch (action) {
      'move' => GroupOperation.move,
      'trash_group' => GroupOperation.trash,
      'restore_group' => GroupOperation.restore,
      'delete_group' => GroupOperation.delete,
      'empty_recycle_bin' => GroupOperation.emptyRecycleBin,
      _ => null,
    };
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
    bool saving = false, staged = false, conflict = false;
    String? dialogError;
    final route = DialogRoute<bool>(
      context: context,
      barrierDismissible: false,
      builder: (dialog) {
        editorContext = dialog;
        return StatefulBuilder(
          builder: (dialog, update) => AlertDialog(
            title: Text(group == null ? '新建分组' : '重命名分组'),
            content: SizedBox(
              width: 440,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Semantics(
                    label: '分组名称',
                    child: TextField(
                      key: const Key('new-name'),
                      controller: controller,
                      enabled: !saving && !staged,
                      autofocus: true,
                      autofillHints: null,
                      enableIMEPersonalizedLearning: false,
                      enableSuggestions: false,
                      autocorrect: false,
                      smartDashesType: SmartDashesType.disabled,
                      smartQuotesType: SmartQuotesType.disabled,
                      spellCheckConfiguration:
                          const SpellCheckConfiguration.disabled(),
                      decoration: const InputDecoration(
                        label: ExcludeSemantics(child: Text('分组名称')),
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ),
                  if (group != null) ...[
                    const SizedBox(height: 12),
                    TextField(
                      key: const Key('group-tags'),
                      controller: tagsController,
                      enabled: !saving && !staged,
                      autofillHints: null,
                      enableIMEPersonalizedLearning: false,
                      enableSuggestions: false,
                      autocorrect: false,
                      decoration: const InputDecoration(
                        labelText: '分组标签（逗号分隔）',
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ],
                  if (dialogError != null)
                    Text(
                      dialogError!,
                      key: const Key('create-error'),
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
                child: Text(staged ? '保留修改并关闭' : '取消'),
              ),
              FilledButton(
                key: const Key('apply-create'),
                onPressed: saving
                    ? null
                    : () async {
                        if (!staged &&
                            utf8.encode(controller.text).length > 8192) {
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
                          if (!staged) {
                            final state = await coreChannel
                                .invokeMapMethod<String, dynamic>('mutate', {
                                  ...current!,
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
                                });
                            if (!mounted ||
                                started != operation ||
                                !dialog.mounted)
                              return;
                            setState(() => dirty = state?['dirty'] == true);
                            staged = true;
                          }
                          final saved = await coreChannel
                              .invokeMapMethod<String, dynamic>(
                                'save',
                                current,
                              );
                          if (!mounted ||
                              started != operation ||
                              !dialog.mounted)
                            return;
                          if (saved?['dirty'] != false) {
                            throw PlatformException(
                              code: 'save_pending',
                              message: '尚未确认写入磁盘，请重试保存',
                            );
                          }
                          setState(() {
                            dirty = false;
                            clearSelection();
                          });
                          controller.clear();
                          Navigator.pop(dialog, true);
                        } on PlatformException catch (e) {
                          if (mounted &&
                              started == operation &&
                              dialog.mounted) {
                            if (e.code == 'core_10' && staged) {
                              conflict = true;
                              Navigator.pop(dialog, false);
                              return;
                            }
                            update(() {
                              saving = false;
                              dialogError = staged
                                  ? '修改已保留，但尚未写入密码库。${e.message ?? '请重试保存'}'
                                  : e.message ?? '无法保留修改，请重试';
                            });
                          }
                        }
                      },
                child: Text(
                  saving
                      ? '正在保存…'
                      : staged
                      ? '重试保存'
                      : '保存',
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

  Future<void> moveItem({Map<String, dynamic>? group}) async {
    if (busy || editing || leaving || token?['editable'] != true) return;
    final started = operation, current = token;
    final id = group?['id'] as String? ?? selected;
    if (id == null || (group != null && group['parent'] == null)) return;
    if (!authorized) {
      await authorize();
      if (!mounted || started != operation || !authorized) return;
    }
    editing = true;
    bool saving = false;
    String? destination, dialogError;
    bool allowed(Map<String, dynamic> candidate) {
      if (group == null) return candidate['id'] != selectedEntryGroup;
      String? ancestor = candidate['id'] as String;
      final seen = <String>{};
      while (ancestor != null && seen.add(ancestor)) {
        if (ancestor == id) return false;
        final matches = groups.where((g) => g['id'] == ancestor);
        ancestor = matches.isEmpty ? null : matches.first['parent'] as String?;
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
                              candidate['name'] as String,
                              overflow: TextOverflow.ellipsis,
                            ),
                            trailing: destination == candidate['id']
                                ? const Icon(Icons.check)
                                : null,
                            onTap: saving
                                ? null
                                : () => update(
                                    () =>
                                        destination = candidate['id'] as String,
                                  ),
                          ),
                        if (groups.length < groupTotal)
                          TextButton(
                            onPressed: saving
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
                child: const Text('取消'),
              ),
              FilledButton(
                key: const Key('apply-move'),
                onPressed: saving || destination == null
                    ? null
                    : () async {
                        update(() {
                          saving = true;
                          dialogError = null;
                        });
                        try {
                          final value = await coreChannel
                              .invokeMapMethod<String, dynamic>('mutate', {
                                ...current!,
                                'mutation': jsonEncode({
                                  'kind': group == null
                                      ? 'move_entry'
                                      : 'move_group',
                                  'id': id,
                                  group == null ? 'group' : 'parent':
                                      destination,
                                }),
                              });
                          if (!mounted ||
                              started != operation ||
                              !dialog.mounted)
                            return;
                          setState(() {
                            dirty = value?['dirty'] == true;
                            authorized = value?['authorized'] == true;
                          });
                          Navigator.pop(dialog, true);
                        } on PlatformException catch (e) {
                          if (mounted && started == operation && dialog.mounted)
                            update(() {
                              saving = false;
                              dialogError =
                                  e.code == 'core_1' || e.code == 'core_11'
                                  ? '目标分组不可用，请选择其他分组'
                                  : (e.message ?? '无法移动，请重试');
                            });
                        }
                      },
                child: Text(saving ? '正在移动…' : '移动'),
              ),
            ],
          ),
        );
      },
    );
    try {
      final accepted = await Navigator.of(context).push(route);
      await route.completed;
      if (accepted == true && mounted && started == operation) {
        setState(clearSelection);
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

  Future<void> changeRecycle(String kind, {Map<String, dynamic>? group}) async {
    if (busy || editing || leaving || token?['editable'] != true) return;
    final started = operation, current = token;
    final id = group?['id'] as String? ?? selected;
    if (kind != 'empty_recycle_bin' && id == null) return;
    if (!authorized) {
      await authorize();
      if (!mounted || started != operation || !authorized) return;
    }
    final permanent = kind.startsWith('delete_') || kind == 'empty_recycle_bin';
    final restoring = kind.startsWith('restore_');
    final label = kind == 'empty_recycle_bin'
        ? '清空回收站'
        : permanent
        ? '永久删除'
        : restoring
        ? '恢复'
        : '移入回收站';
    editing = true;
    bool saving = false;
    String? dialogError;
    final route = DialogRoute<bool>(
      context: context,
      barrierDismissible: false,
      builder: (dialog) {
        editorContext = dialog;
        return StatefulBuilder(
          builder: (dialog, update) => AlertDialog(
            title: Text(
              '$label${group == null
                  ? '条目'
                  : kind == 'empty_recycle_bin'
                  ? ''
                  : '分组'}？',
            ),
            content: SizedBox(
              width: 400,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    kind == 'empty_recycle_bin'
                        ? '将永久删除回收站中的全部分组和条目。此操作不能通过回收站撤销。'
                        : permanent
                        ? '将删除${group == null ? '此条目及其历史和附件' : '此分组及其全部子分组、条目、历史和附件'}。此操作不能通过回收站撤销。'
                        : restoring
                        ? '恢复到原分组；原分组不可用时，恢复到密码库根分组。'
                        : '可在回收站中恢复${group == null ? '此条目' : '此分组及其内容'}。',
                  ),
                  const SizedBox(height: 12),
                  const Text('修改后仍需保存密码库。'),
                  if (dialogError != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 12),
                      child: Text(
                        dialogError!,
                        style: TextStyle(
                          color: Theme.of(dialog).colorScheme.error,
                        ),
                      ),
                    ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: saving ? null : () => Navigator.pop(dialog, false),
                child: const Text('取消'),
              ),
              FilledButton(
                key: const Key('confirm-recycle'),
                style: permanent
                    ? FilledButton.styleFrom(
                        backgroundColor: Theme.of(dialog).colorScheme.error,
                      )
                    : null,
                onPressed: saving
                    ? null
                    : () async {
                        update(() {
                          saving = true;
                          dialogError = null;
                        });
                        try {
                          final value = await coreChannel
                              .invokeMapMethod<String, dynamic>('mutate', {
                                ...current!,
                                'mutation': jsonEncode({
                                  'kind': kind,
                                  if (kind != 'empty_recycle_bin') 'id': id,
                                }),
                              });
                          if (!mounted ||
                              started != operation ||
                              !dialog.mounted)
                            return;
                          setState(() {
                            dirty = value?['dirty'] == true;
                            authorized = value?['authorized'] == true;
                          });
                          Navigator.pop(dialog, true);
                        } on PlatformException catch (e) {
                          if (mounted && started == operation && dialog.mounted)
                            update(() {
                              saving = false;
                              dialogError =
                                  e.code == 'core_1' || e.code == 'core_11'
                                  ? '内容已改变或无法执行此操作，请取消后重新选择。'
                                  : (e.message ?? '无法完成操作，请重试');
                            });
                        }
                      },
                child: Text(saving ? '正在处理…' : label),
              ),
            ],
          ),
        );
      },
    );
    try {
      final accepted = await Navigator.of(context).push(route);
      await route.completed;
      if (accepted == true && mounted && started == operation) {
        setState(() {
          clearSelection();
          selectedGroup = null;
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

  Future<void> removeField(String field) async {
    final current = token, id = selected, revision = detailRevision;
    if (busy ||
        editing ||
        leaving ||
        current?['editable'] != true ||
        id == null ||
        revision == null ||
        selectedRecycled ||
        const {'Title', 'UserName', 'Password', 'URL', 'Notes'}.contains(field))
      return;
    final started = operation;
    if (!authorized) {
      await authorize();
      if (!mounted || started != operation || !authorized) return;
    }
    setState(() => editing = true);
    bool saving = false;
    String? problem;
    final route = DialogRoute<bool>(
      context: context,
      barrierDismissible: false,
      builder: (dialog) {
        editorContext = dialog;
        return StatefulBuilder(
          builder: (dialog, update) => AlertDialog(
            title: const Text('删除自定义字段？'),
            content: SizedBox(
              width: 400,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(field, maxLines: 3, overflow: TextOverflow.ellipsis),
                  const SizedBox(height: 12),
                  const Text('删除前的条目版本会保留在历史记录中。修改后仍需保存密码库。'),
                  if (problem != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 12),
                      child: Text(problem!),
                    ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: saving ? null : () => Navigator.pop(dialog, false),
                child: const Text('取消'),
              ),
              FilledButton(
                key: const Key('confirm-remove-field'),
                onPressed: saving
                    ? null
                    : () async {
                        update(() {
                          saving = true;
                          problem = null;
                        });
                        try {
                          final value = await coreChannel
                              .invokeMapMethod<String, dynamic>('mutate', {
                                ...current!,
                                'mutation': jsonEncode({
                                  'kind': 'remove_field',
                                  'id': id,
                                  'name': field,
                                  'revision': revision,
                                }),
                              });
                          if (!mounted ||
                              started != operation ||
                              !dialog.mounted)
                            return;
                          setState(() {
                            dirty = value?['dirty'] == true;
                            authorized = value?['authorized'] == true;
                            clearSelection();
                          });
                          Navigator.pop(dialog, true);
                        } on PlatformException catch (e) {
                          if (mounted && started == operation && dialog.mounted)
                            update(() {
                              saving = false;
                              problem =
                                  e.code == 'core_10' || e.code == 'core_11'
                                  ? '条目已改变，请取消后重新打开条目。'
                                  : (e.message ?? '无法删除字段，请重试');
                            });
                        }
                      },
                child: Text(saving ? '正在删除…' : '删除字段'),
              ),
            ],
          ),
        );
      },
    );
    try {
      final accepted = await Navigator.of(context).push(route);
      await route.completed;
      if (accepted == true && mounted && started == operation) {
        await page(0);
        if (mounted && started == operation) await selectRefreshedEntry(id);
      }
    } finally {
      if (started == operation) {
        editorContext = null;
        if (mounted) {
          setState(() => editing = false);
        } else {
          editing = false;
        }
      }
    }
  }

  Future<void> changeCredentials() async {
    final current = token, started = operation;
    if (current == null ||
        current['editable'] != true ||
        busy ||
        editing ||
        leaving)
      return;
    if (!authorized) {
      await authorize();
      if (!mounted || started != operation || !authorized) return;
    }
    bool valid() => mounted && started == operation && token == current;
    editing = true;
    final secret = TextEditingController(),
        confirmation = TextEditingController();
    structureControllers = [secret, confirmation];
    try {
      await coreChannel.invokeMethod<void>('clearCreationKeyfile');
      final state = await coreChannel.invokeMapMethod<String, dynamic>(
        'editingState',
      );
      if (!valid() || state == null) return;
      final revision = state['revision'];
      if (revision is! int || state['authorized'] != true) {
        throw PlatformException(
          code: 'authorization',
          message: '请重新授权编辑后再修改解锁凭据',
        );
      }
      final route = DialogRoute<bool>(
        context: context,
        barrierDismissible: false,
        builder: (dialog) {
          editorContext = dialog;
          return CredentialsDialog(
            password: secret,
            confirmation: confirmation,
            selectKeyfile: () =>
                coreChannel.invokeMethod<String>('selectCreationKeyfile'),
            clearKeyfile: () =>
                coreChannel.invokeMethod<void>('clearCreationKeyfile'),
            apply: (password, useKeyfile) async {
              if (!valid()) return false;
              final result = await coreChannel.invokeMapMethod<String, dynamic>(
                'changeCredentials',
                {
                  ...current,
                  'revision': revision,
                  if (password != null) 'password': password,
                  'useKeyfile': useKeyfile,
                },
              );
              if (!valid() || result == null) return false;
              setState(() {
                dirty = result['dirty'] == true;
                authorized = result['authorized'] == true;
              });
              return true;
            },
          );
        },
      );
      await Navigator.of(context).push(route);
      await route.completed;
    } on PlatformException catch (e) {
      if (valid()) setState(() => failure(e));
    } finally {
      editorContext = null;
      structureControllers = [];
      secret.clear();
      confirmation.clear();
      secret.dispose();
      confirmation.dispose();
      try {
        await coreChannel.invokeMethod<void>('clearCreationKeyfile');
      } on PlatformException {
        /* Session lifecycle independently revokes pending selections. */
      }
      if (mounted)
        setState(() => editing = false);
      else
        editing = false;
    }
  }

  Future<void> showAttachments() async {
    final current = token,
        id = selected,
        started = operation,
        selection = selectionRequest;
    if (current == null || id == null || busy || editing || leaving) return;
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
          request: (offset) async {
            if (!valid()) return null;
            final raw = await coreChannel.invokeMethod<String>('attachments', {
              ...current,
              'id': id,
              'offset': offset,
            });
            if (!valid() || raw == null) return null;
            final data = jsonDecode(raw) as Map<String, dynamic>;
            return data['epoch'] == current['epoch'] ? data : null;
          },
          action: (method, args) async {
            if (!valid()) return false;
            if (method == 'exportAttachment') {
              final exported = await coreChannel.invokeMethod<bool>(method, {
                ...current,
                'id': id,
                ...args,
              });
              return valid() && exported == true;
            }
            if (!authorized) {
              final granted = await coreChannel.invokeMethod<bool>(
                'authorizeEditing',
                current,
              );
              if (!valid() || granted != true) return false;
              await refreshEditingState();
              if (!valid() || !authorized) return false;
            }
            final result = await coreChannel.invokeMapMethod<String, dynamic>(
              method == 'addAttachment' ? method : 'mutate',
              {
                ...current,
                if (method == 'addAttachment') ...{
                  'id': id,
                  ...args,
                } else
                  'mutation': jsonEncode({
                    'kind': 'remove_attachment',
                    'id': id,
                    ...args,
                  }),
              },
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
    final current = token,
        id = selected,
        started = operation,
        selection = selectionRequest;
    if (current == null || id == null || busy || editing || leaving) return;
    editing = true;
    final controllers = List.generate(256, (_) => TextEditingController());
    historyControllers = controllers;
    structureControllers = controllers;
    bool valid() =>
        mounted &&
        started == operation &&
        selected == id &&
        selectionRequest == selection;
    final route = DialogRoute<bool>(
      context: context,
      barrierDismissible: false,
      builder: (dialog) {
        editorContext = dialog;
        return HistoryDialog(
          controllers: controllers,
          editable: current['editable'] == true,
          request: (method, args) async {
            if (!valid()) return null;
            final raw = await coreChannel.invokeMethod<String>(method, {
              ...current,
              'id': id,
              ...args,
            });
            if (!valid() || raw == null) return null;
            final data = jsonDecode(raw) as Map<String, dynamic>;
            return data['epoch'] == current['epoch'] ? data : null;
          },
          restore: (index, revision) async {
            if (!valid()) return false;
            if (!authorized) {
              final granted = await coreChannel.invokeMethod<bool>(
                'authorizeEditing',
                current,
              );
              if (!valid() || granted != true) return false;
              await refreshEditingState();
              if (!valid() || !authorized) return false;
            }
            final data = await coreChannel.invokeMapMethod<String, dynamic>(
              'mutate',
              {
                ...current,
                'mutation': jsonEncode({
                  'kind': 'restore_history',
                  'id': id,
                  'index': index,
                  'revision': revision,
                }),
              },
            );
            if (!valid()) return false;
            setState(() {
              dirty = data?['dirty'] == true;
              authorized = data?['authorized'] == true;
            });
            return true;
          },
        );
      },
    );
    try {
      final accepted = await Navigator.of(context).push(route);
      await route.completed;
      if (accepted == true && valid()) {
        await page(0);
        if (mounted && started == operation) await selectRefreshedEntry(id);
      }
    } finally {
      editorContext = null;
      historyControllers = [];
      structureControllers = [];
      for (final controller in controllers) {
        controller.clear();
        controller.dispose();
      }
      if (mounted) {
        setState(() => editing = false);
      } else {
        editing = false;
      }
    }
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
  Widget entryIcon() {
    final icon = selectedIcon;
    if (icon?['kind'] == 'custom_png') {
      final bytes = selectedIconBytes;
      if (bytes != null && bytes.isNotEmpty) {
        return Semantics(
          label: '条目图标',
          child: ClipRRect(
            key: const Key('selected-entry-icon'),
            borderRadius: BorderRadius.circular(6),
            child: Image.memory(
              bytes,
              width: 32,
              height: 32,
              fit: BoxFit.contain,
              errorBuilder: (_, _, _) =>
                  const Icon(Icons.key_outlined, size: 28),
            ),
          ),
        );
      }
    }
    final index = icon?['index'];
    final symbol = switch (index) {
      1 => Icons.public_outlined,
      2 => Icons.warning_amber_outlined,
      3 => Icons.dns_outlined,
      4 => Icons.folder_outlined,
      5 => Icons.person_outline,
      6 => Icons.language_outlined,
      7 => Icons.sticky_note_2_outlined,
      8 => Icons.code_outlined,
      9 => Icons.badge_outlined,
      10 => Icons.alternate_email,
      _ => Icons.key_outlined,
    };
    return Icon(symbol, size: 28, semanticLabel: '条目图标');
  }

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
      ? const Center(child: Text('选择条目查看详情'))
      : loadingDetail
      ? const Center(child: CircularProgressIndicator())
      : ListView(
          padding: const EdgeInsets.all(24),
          children: [
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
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
                Align(
                  alignment: Alignment.centerRight,
                  child: Wrap(
                    alignment: WrapAlignment.end,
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
                        if (token?['editable'] == true && !selectedRecycled)
                          TextButton.icon(
                            key: const Key('edit-entry-workspace'),
                            onPressed: commandHandler(AppCommand.editEntry),
                            icon: const Icon(Icons.edit_outlined),
                            label: const Text('编辑'),
                          ),
                        PopupMenuButton<String>(
                          tooltip: '更多条目操作',
                          enabled: !busy && !editing,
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
                            const PopupMenuItem(
                              value: 'attachments',
                              child: Text('附件…'),
                            ),
                            const PopupMenuItem(
                              value: 'history',
                              child: Text('历史记录…'),
                            ),
                            if (token?['editable'] == true) ...[
                              const PopupMenuDivider(),
                              if (!selectedRecycled)
                                const PopupMenuItem(
                                  value: 'move',
                                  child: Text('移动到…'),
                                ),
                              if (selectedRecycled)
                                const PopupMenuItem(
                                  value: 'restore',
                                  child: Text('恢复条目'),
                                ),
                              PopupMenuItem(
                                value: selectedRecycled ? 'delete' : 'trash',
                                child: Text(
                                  selectedRecycled ? '永久删除…' : '移入回收站',
                                ),
                              ),
                            ],
                          ],
                        ),
                      ] else ...[
                        IconButton(
                          tooltip: '附件',
                          onPressed: commandHandler(AppCommand.attachments),
                          icon: const Icon(
                            Icons.attach_file,
                            semanticLabel: '附件',
                          ),
                        ),
                        IconButton(
                          tooltip: '历史记录',
                          onPressed: commandHandler(AppCommand.history),
                          icon: const Icon(
                            Icons.history,
                            semanticLabel: '历史记录',
                          ),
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
                              semanticLabel: selectedRecycled
                                  ? '永久删除条目'
                                  : '移入回收站',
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
                        if (token?['editable'] == true)
                          TextButton.icon(
                            key: const Key('edit-entry-workspace'),
                            onPressed: commandHandler(AppCommand.editEntry),
                            icon: const Icon(Icons.edit_note_outlined),
                            label: const Text('编辑条目'),
                          ),
                        if (token?['editable'] == true)
                          TextButton.icon(
                            onPressed: busy ? null : () => editField(null),
                            icon: const Icon(Icons.add),
                            label: const Text('添加字段'),
                          ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
            if (selectedEntryGroupLabel case final groupLabel?) ...[
              const SizedBox(height: 4),
              Text(
                groupLabel,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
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
            if (totp != null && !selectedRecycled)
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
                          onPressed: busy || editing ? null : copyTotp,
                          icon: const Icon(
                            Icons.copy_outlined,
                            semanticLabel: '复制验证码',
                          ),
                        ),
                      ],
                    ),
                    SelectableText(
                      totp!['code'] as String,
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
            for (final field in fields)
              if (field['empty'] != true &&
                  field['name'] != 'otp' &&
                  (defaultTargetPlatform != TargetPlatform.macOS ||
                      field['name'] != 'Title'))
                Padding(
                  padding: const EdgeInsets.only(bottom: 20),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              fieldLabel(field['name'] as String),
                              style: Theme.of(context).textTheme.labelLarge,
                            ),
                          ),
                          if (defaultTargetPlatform != TargetPlatform.macOS &&
                              token?['editable'] == true)
                            IconButton(
                              tooltip: '编辑字段',
                              onPressed: busy
                                  ? null
                                  : () => editField(
                                      field['name'] as String,
                                      protected: field['protected'] == true,
                                    ),
                              icon: Icon(
                                Icons.edit_outlined,
                                semanticLabel:
                                    '编辑${fieldLabel(field['name'] as String)}',
                              ),
                            ),
                          if (field['name'] == 'URL')
                            IconButton(
                              key: const Key('open-entry-url'),
                              tooltip: '打开网址',
                              onPressed:
                                  busy || editing || leaving || openingURL
                                  ? null
                                  : openWebsite,
                              icon: const Icon(
                                Icons.open_in_new,
                                semanticLabel: '打开网址',
                              ),
                            ),
                          if (defaultTargetPlatform != TargetPlatform.macOS &&
                              token?['editable'] == true &&
                              !selectedRecycled &&
                              !const {
                                'Title',
                                'UserName',
                                'Password',
                                'URL',
                                'Notes',
                              }.contains(field['name']))
                            IconButton(
                              key: ValueKey('remove-field-${field['name']}'),
                              tooltip: '删除自定义字段',
                              onPressed:
                                  busy ||
                                      editing ||
                                      leaving ||
                                      detailRevision == null
                                  ? null
                                  : () => removeField(field['name'] as String),
                              icon: Icon(
                                Icons.delete_outline,
                                semanticLabel:
                                    '删除${fieldLabel(field['name'] as String)}',
                              ),
                            ),
                          if (defaultTargetPlatform != TargetPlatform.macOS ||
                              field['name'] != 'UserName' ||
                              field['protected'] == true)
                            IconButton(
                              tooltip: revealed.containsKey(field['name'])
                                  ? '隐藏'
                                  : '查看',
                              onPressed: () =>
                                  fieldAction(field['name'] as String),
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
                            onPressed: () => fieldAction(
                              field['name'] as String,
                              copy: true,
                            ),
                            icon: Icon(
                              Icons.copy_outlined,
                              semanticLabel:
                                  '复制${fieldLabel(field['name'] as String)}',
                            ),
                          ),
                        ],
                      ),
                      if (defaultTargetPlatform == TargetPlatform.macOS &&
                          field['name'] == 'UserName' &&
                          field['protected'] != true &&
                          selectedUsername != null)
                        SelectableText(selectedUsername!)
                      else if (revealed.containsKey(field['name']))
                        Text(revealed[field['name']]!)
                      else
                        Text(
                          field['protected'] == true ? '••••••••' : '点击查看',
                          style: TextStyle(
                            color: Theme.of(context)
                                .colorScheme
                                .onSurfaceVariant,
                          ),
                        ),
                      const Divider(),
                    ],
                  ),
                ),
          ],
        );
  @override
  Widget build(BuildContext context) {
    final navigation = ref.watch(windowNavigationProvider);
    ref.watch(windowSessionProvider);
    ref.watch(draftFormProvider);
    final draftHistory = ref.watch(draftHistoryProvider);
    ref.watch(draftLifecycleProvider);
    ref.watch(draftAttachmentsProvider);
    final draftSaveAvailable =
        workspaceOpen && commands.isEnabled(AppCommand.save);
    final interfaceState =
        '$sourceSelection/${busy || editing || leaving}/$draftSaveAvailable';
    if (interfaceState != reportedInterfaceState) {
      reportedInterfaceState = interfaceState;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || reportedInterfaceState != interfaceState) return;
        unawaited(
          coreChannel
              .invokeMethod<void>('interfaceState', {
                'selection': sourceSelection,
                'blocked': busy || editing || leaving,
                'draftSaveAvailable': draftSaveAvailable,
              })
              .catchError((Object _) {}),
        );
      });
    }
    final unlocked = token != null;
    final compactWindow = MediaQuery.sizeOf(context).width < 820;
    return CallbackShortcuts(
      bindings: {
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
        child: Scaffold(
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
                          switch (action) {
                            case 'preferences':
                              unawaited(commands.invoke(AppCommand.settings));
                            case 'new-vault':
                              unawaited(commands.invoke(AppCommand.newVault));
                            case 'open':
                              unawaited(commands.invoke(AppCommand.open));
                            case 'save':
                              unawaited(commands.invoke(AppCommand.save));
                            case 'authorize':
                              unawaited(authorize());
                            case 'save-as':
                              unawaited(commands.invoke(AppCommand.saveAs));
                            case 'credentials':
                              unawaited(changeCredentials());
                            case 'lock':
                              unawaited(commands.invoke(AppCommand.lock));
                          }
                        },
                        itemBuilder: (_) => [
                          PopupMenuItem(
                            value: 'preferences',
                            enabled: !busy && !editing && !leaving,
                            child: const Text('设置…'),
                          ),
                          PopupMenuItem(
                            value: 'new-vault',
                            enabled: !busy && !editing,
                            child: const Text('新建密码库…'),
                          ),
                          PopupMenuItem(
                            value: 'open',
                            enabled: !busy,
                            child: const Text('打开密码库…'),
                          ),
                          if (unlocked && token?['editable'] == true) ...[
                            PopupMenuItem(
                              value: 'save',
                              enabled: !busy && dirty && !editing,
                              child: const Text('保存'),
                            ),
                            PopupMenuItem(
                              value: 'authorize',
                              enabled: !busy,
                              child: Text(authorized ? '重新授权' : '允许编辑'),
                            ),
                            PopupMenuItem(
                              value: 'save-as',
                              enabled: !busy && !editing && !leaving,
                              child: const Text('另存为…'),
                            ),
                            PopupMenuItem(
                              value: 'credentials',
                              enabled: !busy && !editing && !leaving,
                              child: const Text('修改解锁凭据…'),
                            ),
                          ],
                          if (name != null || unlocked || busy)
                            const PopupMenuItem(
                              value: 'lock',
                              child: Text('锁定'),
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
                          enabled: !busy && !editing && !leaving,
                          onSelected: (value) {
                            if (value == 'save-as')
                              unawaited(commands.invoke(AppCommand.saveAs));
                            if (value == 'credentials')
                              unawaited(changeCredentials());
                          },
                          itemBuilder: (_) => [
                            const PopupMenuItem(
                              value: 'save-as',
                              child: Text('另存为…'),
                            ),
                            const PopupMenuItem(
                              value: 'credentials',
                              child: Text('修改解锁凭据…'),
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
                          onPressed:
                              dirty && commands.isEnabled(AppCommand.save)
                              ? () => commands.invoke(AppCommand.save)
                              : null,
                          icon: const Icon(Icons.save_outlined),
                          label: const Text('保存'),
                        ),
                      if (unlocked && token?['editable'] == true)
                        TextButton(
                          onPressed: busy ? null : authorize,
                          child: Text(authorized ? '重新授权' : '允许编辑'),
                        ),
                      if (name != null || unlocked || busy)
                        TextButton.icon(
                          key: const Key('lock'),
                          onPressed: () => commands.invoke(AppCommand.lock),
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
              if (sourceNotice != null)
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
              if (error != null)
                MaterialBanner(
                  key: const Key('error'),
                  content: Semantics(liveRegion: true, child: Text(error!)),
                  actions: [
                    TextButton(
                      onPressed: () => setState(() {
                        error = null;
                      }),
                      child: const Text('关闭'),
                    ),
                  ],
                ),
              Expanded(
                child: unlocked
                    ? LayoutBuilder(
                        builder: (context, constraints) {
                          if (workspaceOpen) {
                            return workspaceLoading
                                ? const Center(
                                    child: CircularProgressIndicator(),
                                  )
                                : EntryWorkspace(
                                    fields: workspaceFields,
                                    creating: workspaceCreating,
                                    saving: workspaceSaving,
                                    staged: workspaceStaged,
                                    error: workspaceError,
                                    onSave: () => unawaited(
                                      commands.invoke(AppCommand.save),
                                    ),
                                    onCancel: () =>
                                        unawaited(closeEntryWorkspace()),
                                    onAddField: (name, protected) {
                                      setState(
                                        () => workspaceFields.add(
                                          EntryDraftField(
                                            name,
                                            protected,
                                            '',
                                            isNew: true,
                                          ),
                                        ),
                                      );
                                      recordWorkspaceChange(immediate: true);
                                    },
                                    template: workspaceTemplate,
                                    onTemplateSelected: selectWorkspaceTemplate,
                                    generatePassword: generatePassword,
                                    groupName: workspaceGroupLabel,
                                    onChooseGroup: () =>
                                        unawaited(chooseWorkspaceGroup()),
                                    canUndo: draftHistory.canUndo,
                                    canRedo: draftHistory.canRedo,
                                    onUndo: undoWorkspace,
                                    onRedo: redoWorkspace,
                                    onDraftChanged: recordWorkspaceChange,
                                    onAddTotp: addWorkspaceTotp,
                                    onMoveField: moveWorkspaceField,
                                    attachments: workspaceAttachments,
                                    addedAttachments: workspaceAddedAttachments,
                                    onAddAttachment: stageWorkspaceAttachment,
                                    onRemoveAddedAttachment:
                                        removeWorkspaceAttachment,
                                    removedAttachments:
                                        workspaceRemovedAttachments,
                                    onToggleAttachmentRemoval: (name) =>
                                        draftAttachmentsController
                                            .toggleRemoval(
                                              workspaceInstance,
                                              name,
                                            ),
                                    tags: workspaceTags,
                                    onTagsChanged: setWorkspaceTags,
                                  );
                          }
                          final width = constraints.maxWidth;
                          final wide = width >= 1120;
                          final medium = width >= 820 && !wide;
                          final narrow = !wide && !medium;
                          final showSidebar = narrow
                              ? navigation.pane == NavigationPane.groups
                              : medium && selected != null
                              ? navigation.mediumSidebarRequested
                              : navigation.sidebarVisible;
                          final showList =
                              !narrow ||
                              navigation.pane == NavigationPane.entries;
                          final showDetail =
                              wide ||
                              (medium && !showSidebar) ||
                              (narrow &&
                                  navigation.pane == NavigationPane.detail);
                          return Row(
                            children: [
                              if (showSidebar)
                                Container(
                                  key: const Key('sidebar-pane'),
                                  width: narrow ? width : sidebarWidth,
                                  child: Material(
                                    color: Theme.of(context)
                                        .colorScheme
                                        .surfaceContainer,
                                    child: Padding(
                                      padding: const EdgeInsets.all(20),
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          if (narrow)
                                            Align(
                                              alignment: Alignment.centerLeft,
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
                                            contentPadding: EdgeInsets.zero,
                                            selected:
                                                selectedGroup == null &&
                                                !favoritesOnly,
                                            leading: const Icon(
                                              Icons.key_outlined,
                                            ),
                                            title: const Text('全部条目'),
                                            onTap: () => chooseGroup(null),
                                          ),
                                          ListTile(
                                            key: const Key('favorites-filter'),
                                            contentPadding: EdgeInsets.zero,
                                            selected: favoritesOnly,
                                            leading: const Icon(
                                              Icons.star_outline,
                                            ),
                                            title: const Text('收藏'),
                                            trailing: favoriteIDs.isEmpty
                                                ? null
                                                : Text('${favoriteIDs.length}'),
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
                                            key: const Key('recent-filter'),
                                            contentPadding: EdgeInsets.zero,
                                            selected: recentOnly,
                                            leading: const Icon(Icons.history),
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
                                                      recentOnly = !recentOnly;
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
                                            key: const Key('tag-filter'),
                                            contentPadding: EdgeInsets.zero,
                                            selected: tagFilter != null,
                                            leading: const Icon(
                                              Icons.label_outline,
                                            ),
                                            title: Text(
                                              tagFilter == null
                                                  ? '按标签筛选'
                                                  : '标签：$tagFilter',
                                              overflow: TextOverflow.ellipsis,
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
                                                  ListTile(
                                                    key: ValueKey(
                                                      'group-${group['id']}',
                                                    ),
                                                    dense: true,
                                                    selected:
                                                        selectedGroup ==
                                                        group['id'],
                                                    contentPadding:
                                                        EdgeInsets.only(
                                                          left: groupIndent(
                                                            group,
                                                          ),
                                                        ),
                                                    leading:
                                                        groupHasChildren(group)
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
                                                                  .add(id)) {
                                                                collapsedGroups
                                                                    .remove(id);
                                                              }
                                                            }),
                                                            icon: Icon(
                                                              collapsedGroups
                                                                      .contains(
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
                                                        overflow: TextOverflow
                                                            .ellipsis,
                                                      ),
                                                    ),
                                                    onTap: () => chooseGroup(
                                                      group['id'] as String,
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
                                                            tooltip: '分组操作',
                                                            icon: const Icon(
                                                              Icons.more_vert,
                                                              semanticLabel:
                                                                  '分组操作',
                                                            ),
                                                            enabled:
                                                                !busy &&
                                                                !editing,
                                                            itemBuilder: (_) => [
                                                              if (group['recycle_bin'] !=
                                                                      true &&
                                                                  group['recycled'] !=
                                                                      true)
                                                                const PopupMenuItem(
                                                                  value: 'new-child',
                                                                  child: Text(
                                                                    '新建子分组…',
                                                                  ),
                                                                ),
                                                              const PopupMenuItem(
                                                                value: 'rename',
                                                                child: Text(
                                                                  '重命名',
                                                                ),
                                                              ),
                                                              if (group['parent'] !=
                                                                      null &&
                                                                  group['recycle_bin'] !=
                                                                      true)
                                                                const PopupMenuItem(
                                                                  value: 'move',
                                                                  child: Text(
                                                                    '移动到…',
                                                                  ),
                                                                ),
                                                              if (group['recycle_bin'] ==
                                                                  true)
                                                                const PopupMenuItem(
                                                                  value: 'empty_recycle_bin',
                                                                  child: Text(
                                                                    '清空回收站…',
                                                                  ),
                                                                )
                                                              else if (group['parent'] !=
                                                                      null &&
                                                                  group['recycled'] ==
                                                                      true) ...[
                                                                const PopupMenuItem(
                                                                  value: 'restore_group',
                                                                  child: Text(
                                                                    '恢复分组',
                                                                  ),
                                                                ),
                                                                const PopupMenuItem(
                                                                  value: 'delete_group',
                                                                  child: Text(
                                                                    '永久删除…',
                                                                  ),
                                                                ),
                                                              ] else if (group['parent'] !=
                                                                  null)
                                                                const PopupMenuItem(
                                                                  value: 'trash_group',
                                                                  child: Text(
                                                                    '移入回收站',
                                                                  ),
                                                                ),
                                                            ],
                                                            onSelected: (action) =>
                                                                action ==
                                                                    'new-child'
                                                                ? dispatchGroupEditor(
                                                                    parent:
                                                                        group['id']
                                                                            as String,
                                                                  )
                                                                : action ==
                                                                      'move'
                                                                ? dispatchGroupOperation(
                                                                    'move',
                                                                    group,
                                                                  )
                                                                : action ==
                                                                      'rename'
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
                                                        token?['editable'] ==
                                                                true &&
                                                            !busy
                                                        ? () =>
                                                              dispatchGroupEditor(
                                                                group: group,
                                                              )
                                                        : null,
                                                  ),
                                                if (groups.length < groupTotal)
                                                  TextButton(
                                                    onPressed: () =>
                                                        loadGroups(more: true),
                                                    child: const Text('更多分组'),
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
                                                  busy ||
                                                      editing ||
                                                      recycledGroup
                                                  ? null
                                                  : () => dispatchGroupEditor(),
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
                              if (showSidebar && showList)
                                MouseRegion(
                                  cursor: SystemMouseCursors.resizeColumn,
                                  child: GestureDetector(
                                    key: const Key('sidebar-divider'),
                                    behavior: HitTestBehavior.opaque,
                                    onHorizontalDragUpdate: (details) =>
                                        setState(
                                          () => sidebarWidth =
                                              (sidebarWidth + details.delta.dx)
                                                  .clamp(180.0, 360.0)
                                                  .toDouble(),
                                        ),
                                    child: const VerticalDivider(width: 6),
                                  ),
                                ),
                              if (showList)
                                Container(
                                  width: wide
                                      ? 312
                                      : medium
                                      ? (showSidebar
                                            ? width - sidebarWidth - 6
                                            : 312)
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
                                              key: const Key('list-to-groups'),
                                              onPressed: () =>
                                                  navigationController.showPane(
                                                    NavigationPane.groups,
                                                  ),
                                              icon: const Icon(
                                                Icons.arrow_back,
                                              ),
                                              label: const Text('分组'),
                                            ),
                                          ),
                                        Padding(
                                          padding: const EdgeInsets.all(16),
                                          child: Row(
                                            children: [
                                              Expanded(
                                                child: Semantics(
                                                  label: '搜索条目',
                                                  child: TextField(
                                                    autofillHints: null,
                                                    enableIMEPersonalizedLearning:
                                                        false,
                                                    enableSuggestions: false,
                                                    autocorrect: false,
                                                    smartDashesType:
                                                        SmartDashesType
                                                            .disabled,
                                                    smartQuotesType:
                                                        SmartQuotesType
                                                            .disabled,
                                                    spellCheckConfiguration:
                                                        const SpellCheckConfiguration.disabled(),
                                                    key: const Key('filter'),
                                                    controller: filter,
                                                    focusNode: searchFocus,
                                                    onChanged: searchChanged,
                                                    decoration:
                                                        const InputDecoration(
                                                          prefixIcon: Icon(
                                                            Icons.search,
                                                          ),
                                                          hintText:
                                                              '搜索标题、用户名、网址或分组',
                                                          border:
                                                              OutlineInputBorder(),
                                                        ),
                                                  ),
                                                ),
                                              ),
                                              if (defaultTargetPlatform ==
                                                      TargetPlatform.macOS &&
                                                  !batchSelecting &&
                                                  token?['editable'] == true)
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
                                          padding: const EdgeInsets.symmetric(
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
                                                    onPressed: commandHandler(
                                                      AppCommand.batchMove,
                                                    ),
                                                    icon: const Icon(
                                                      Icons
                                                          .drive_file_move_outlined,
                                                      semanticLabel: '移动所选条目',
                                                    ),
                                                  ),
                                                if (batchIDs.isNotEmpty)
                                                  IconButton(
                                                    key: const Key(
                                                      'batch-tags',
                                                    ),
                                                    tooltip: '添加标签',
                                                    onPressed: commandHandler(
                                                      AppCommand.batchTags,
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
                                                          batchAnchorID = null;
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
                                                      LogicalKeyboardKey.keyA ||
                                                  !HardwareKeyboard
                                                      .instance
                                                      .isMetaPressed ||
                                                  token?['editable'] != true ||
                                                  busy ||
                                                  editing ||
                                                  entries.isEmpty) {
                                                return KeyEventResult.ignored;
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
                                                  itemCount: shown.length,
                                                  itemBuilder: (context, index) {
                                                    final entry = shown[index];
                                                    return GestureDetector(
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
                                                                      Object _,
                                                                    ) => null,
                                                                  );
                                                        },
                                                        child: ListTile(
                                                          key: Key(
                                                            'entry-$index',
                                                          ),
                                                          dense:
                                                              widget
                                                                  .listDensity ==
                                                              'compact',
                                                          minVerticalPadding:
                                                              widget.listDensity ==
                                                                  'compact'
                                                              ? 4
                                                              : 12,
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
                                                                      : (_) {
                                                                          pointerEntryID =
                                                                              null;
                                                                          pointerModifiers =
                                                                              null;
                                                                          toggleBatchSelection(
                                                                            entry['id']
                                                                                as String,
                                                                          );
                                                                        },
                                                                )
                                                              : Icon(
                                                                  favoriteIDs.contains(
                                                                        entry['id'],
                                                                      )
                                                                      ? Icons
                                                                            .star
                                                                      : Icons
                                                                            .key_outlined,
                                                                  semanticLabel:
                                                                      favoriteIDs
                                                                          .contains(
                                                                            entry['id'],
                                                                          )
                                                                      ? '已收藏'
                                                                      : '条目',
                                                                ),
                                                          title: Text(
                                                            entry['title']
                                                                    as String? ??
                                                                '条目',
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
                                                                  maxLines: 1,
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
                                                offset + entries.length < total)
                                              IconButton(
                                                onPressed: offset > 0
                                                    ? () => page(offset - 100)
                                                    : null,
                                                tooltip: '上一页条目',
                                                icon: const Icon(
                                                  Icons.chevron_left,
                                                  semanticLabel: '上一页条目',
                                                ),
                                              ),
                                            Expanded(
                                              child: Text(
                                                '$total 个条目',
                                                textAlign: TextAlign.center,
                                              ),
                                            ),
                                            if (offset > 0 ||
                                                offset + entries.length < total)
                                              IconButton(
                                                onPressed:
                                                    offset + entries.length <
                                                        total
                                                    ? () => page(offset + 100)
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
                              if (showList && showDetail)
                                const VerticalDivider(width: 1),
                              if (showDetail)
                                Expanded(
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
                                              key: const Key('detail-to-list'),
                                              onPressed: () =>
                                                  navigationController.showPane(
                                                    NavigationPane.entries,
                                                  ),
                                              icon: const Icon(
                                                Icons.arrow_back,
                                              ),
                                              label: const Text('条目'),
                                            ),
                                          ),
                                        Expanded(child: detailPanel()),
                                      ],
                                    ),
                                  ),
                                ),
                            ],
                          );
                        },
                      )
                    : Center(
                        child: SingleChildScrollView(
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 400),
                            child: Padding(
                              padding: const EdgeInsets.all(24),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Image.asset(
                                    'branding/keeplune-mark.png',
                                    width: 88,
                                    height: 88,
                                    excludeFromSemantics: true,
                                  ),
                                  const SizedBox(height: 20),
                                  Text(
                                    name == null
                                        ? '你的密码，安心收好'
                                        : recovery == 4
                                        ? '恢复保留的修改'
                                        : '解锁密码库',
                                    style: Theme.of(context)
                                        .textTheme
                                        .headlineSmall,
                                  ),
                                  const SizedBox(height: 12),
                                  if (name == null)
                                    Column(
                                      children: [
                                        const Text('创建密码库，或打开已有的本地密码库。'),
                                        const SizedBox(height: 20),
                                        FilledButton.icon(
                                          onPressed: busy || editing
                                              ? null
                                              : newVault,
                                          icon: const Icon(Icons.add),
                                          label: const Text('新建密码库'),
                                        ),
                                        const SizedBox(height: 12),
                                        OutlinedButton.icon(
                                          key:
                                              defaultTargetPlatform ==
                                                  TargetPlatform.macOS
                                              ? const Key('open')
                                              : null,
                                          onPressed:
                                              commands.isEnabled(
                                                AppCommand.open,
                                              )
                                              ? () => commands.invoke(
                                                  AppCommand.open,
                                                )
                                              : null,
                                          icon: const Icon(
                                            Icons.folder_open_outlined,
                                          ),
                                          label: const Text('打开密码库'),
                                        ),
                                        if (defaultTargetPlatform !=
                                            TargetPlatform.macOS) ...[
                                          const SizedBox(height: 12),
                                          TextButton.icon(
                                            key: const Key('recover-drafts'),
                                            onPressed: busy || editing
                                                ? null
                                                : showRecoveries,
                                            icon: const Icon(
                                              Icons.restore_outlined,
                                            ),
                                            label: const Text('恢复未保存的修改'),
                                          ),
                                        ],
                                      ],
                                    )
                                  else ...[
                                    Text(
                                      name!.replaceFirst(
                                        RegExp(
                                          r'\.kdbx$',
                                          caseSensitive: false,
                                        ),
                                        '',
                                      ),
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                    const SizedBox(height: 20),
                                    if (usePassword)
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
                                            controller: password,
                                            obscureText: true,
                                            onSubmitted: (_) {
                                              if (!busy) unlock();
                                            },
                                            decoration: const InputDecoration(
                                              label: ExcludeSemantics(
                                                child: Text('主密码'),
                                              ),
                                              border: OutlineInputBorder(),
                                            ),
                                          ),
                                        ),
                                      ),
                                    if (defaultTargetPlatform !=
                                        TargetPlatform.macOS) ...[
                                      const SizedBox(height: 8),
                                      Row(
                                        children: [
                                          Expanded(
                                            child: TextButton.icon(
                                              onPressed: busy
                                                  ? null
                                                  : chooseKeyfile,
                                              icon: const Icon(
                                                Icons.description_outlined,
                                              ),
                                              label: Text(
                                                keyfile ?? '选择密钥文件',
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                              ),
                                            ),
                                          ),
                                          if (keyfile != null)
                                            IconButton(
                                              tooltip: '移除密钥文件',
                                              onPressed: busy
                                                  ? null
                                                  : () async {
                                                      await coreChannel
                                                          .invokeMethod<void>(
                                                            'clearKeyfile',
                                                          );
                                                      if (mounted)
                                                        setState(() {
                                                          keyfile = null;
                                                          usePassword = true;
                                                        });
                                                    },
                                              icon: const Icon(
                                                Icons.close,
                                                semanticLabel: '移除密钥文件',
                                              ),
                                            ),
                                        ],
                                      ),
                                      if (keyfile != null)
                                        CheckboxListTile(
                                          contentPadding: EdgeInsets.zero,
                                          title: const Text('同时使用主密码'),
                                          value: usePassword,
                                          onChanged: busy
                                              ? null
                                              : (value) => setState(() {
                                                  usePassword = value ?? true;
                                                  password.clear();
                                                }),
                                        ),
                                    ],
                                    const SizedBox(height: 16),
                                    SizedBox(
                                      width: double.infinity,
                                      child: FilledButton(
                                        key: const Key('unlock'),
                                        onPressed: busy ? null : unlock,
                                        child: Text(
                                          busy
                                              ? '正在验证…'
                                              : recovery == 4
                                              ? '验证并恢复'
                                              : '解锁',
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
            ],
          ),
        ),
      ),
    );
  }
}
