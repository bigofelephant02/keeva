import '../bridge/group_queries.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../platform/composition.dart';
import '../preferences_dialog.dart';
import 'app_preferences.dart';
import '../password_generator.dart';
import '../bridge/entry_detail.dart' show decodeEntryIcon;
import '../entry_list_row.dart';
import '../group_labels.dart';
import '../group_editor_dialog.dart';
import '../entry_list_header.dart';
import '../vault_sidebar.dart';
import '../vault_settings_dialog.dart';
import '../credentials_dialog.dart';
import 'accepted_mutation_save.dart';
import 'entry_supplemental_flow.dart';
import 'history_mutation.dart';
import '../history_dialog.dart' show HistoryRestoreSaveResult;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:keeplune_ui/keeplune_ui.dart';

import '../entry_avatar.dart';
import '../entry_totp_view.dart';
import '../entry_detail_layout.dart';
import '../vault_detail_field.dart';
import '../src/rust/api.dart' as core;
import 'entry_order.dart';
import 'entry_shortcuts.dart';
import 'action_registry.dart';
import 'draft_dialogs.dart';
import 'mutation_save.dart';
import 'move_mutation_dialog.dart';
import 'recycle_mutation_dialog.dart';
import 'manual_backup_flow.dart';
import 'backup_browser_flow.dart';
import 'backup_verification_flow.dart';
import 'vault_workspace_access.dart';
import 'entry_website_action.dart';
import 'entry_field_copy_action.dart';
import 'document_entry_editor.dart';
import 'draft_history.dart';
import 'vault_navigation_location.dart';
import 'vault_workspace_layout.dart';
import 'window_navigation.dart';
import 'workspace_entry_query.dart';

/// One content tree: narrow navigation, two panes and three panes are selected
/// by available space. No platform-specific page or duplicate business model.
class VaultWorkspacePage extends ConsumerStatefulWidget {
  const VaultWorkspacePage({
    super.key,
    required this.access,
    required this.name,
    required this.windowCommands,
  });
  final VaultWorkspaceAccess access;
  final String name;
  final ActionRegistry windowCommands;
  @override
  ConsumerState<VaultWorkspacePage> createState() => _VaultWorkspacePageState();
}

class _VaultWorkspacePageState extends ConsumerState<VaultWorkspacePage> {
  final search = TextEditingController();
  final searchFocus = FocusNode(debugLabel: 'workspace-entry-search');
  Timer? debounce, idle;
  int idleMinutes = 0;
  void activityPointer(PointerEvent event) {
    if (event is PointerDownEvent || event is PointerScrollEvent) activity();
  }

  bool activityKey(KeyEvent event) {
    activity();
    return false;
  }

  void activity() {
    if (!widget.access.active) return;
    idle?.cancel();
    idle = Timer(
      Duration(minutes: ref.read(appPreferencesProvider).idleMinutes),
      () {
        if (mounted && widget.access.active) {
          unawaited(workspaceCommands.invoke(AppCommand.lock));
        }
      },
    );
  }

  int request = 0, offset = 0, total = 0;
  bool settingsOpen = false, backingUp = false, browsingBackups = false;
  bool editingEntry = false, creatingEntry = false;
  final groupDialogs = DraftDialogs();
  late final workspaceCommands = ActionRegistry({
    AppCommand.find: CommandBinding(
      enabled: () => workspaceCurrent && !editingEntry,
      execute: focusSearch,
    ),
    for (final command in [
      AppCommand.open,
      AppCommand.openRecent,
      AppCommand.newVault,
      AppCommand.lock,
    ])
      if (widget.windowCommands.bindings[command] case final binding?)
        command: binding.guardedBy(
          () => mounted && widget.access.active &&
              (command == AppCommand.lock ||
                  (!editingEntry && (command != AppCommand.open || workspaceCurrent))),
        ),
    AppCommand.newEntry: CommandBinding(
      enabled: () {
        final access = widget.access;
        return workspaceCurrent && !editingEntry &&
            access is RustVaultWorkspaceAccess && access.documentWriteAccess != null &&
            groupIndex[group]?.recycled != true && groupIndex[group]?.recycleBin != true;
      },
      execute: () => setState(() {
        editingEntry = true;
        creatingEntry = true;
      }),
    ),
    AppCommand.settings: CommandBinding(
      enabled: () => mounted && widget.access.active && !editingEntry &&
          ref.read(platformServicesProvider).preferences != null,
      execute: appSettings,
    ),
    AppCommand.vaultSettings: CommandBinding(
      enabled: () => mounted && widget.access.active && !editingEntry && !settingsOpen,
      execute: showSettings,
    ),
    AppCommand.toggleSidebar: CommandBinding(
      enabled: () => mounted && widget.access.active && !editingEntry,
      execute: toggleSidebar,
    ),
    AppCommand.backupList: CommandBinding(
      enabled: () {
        final access = widget.access;
        return mounted && !editingEntry && access is RustVaultWorkspaceAccess &&
            access.active && access.backupReadAccess != null && !browsingBackups;
      },
      execute: showBackupList,
    ),
    AppCommand.manualBackup: CommandBinding(
      enabled: () => mounted && widget.access.active && !editingEntry && !backingUp &&
          ref.read(platformServicesProvider).manualBackupAccess != null,
      execute: manualBackup,
    ),
  })..registerArgument(
    groupEditorCommand,
    ArgumentBinding<GroupEditorRequest>(
      enabled: canEditGroup,
      execute: editGroup,
    ),
  )..registerArgument(
    groupOperationCommand,
    ArgumentBinding<GroupOperationRequest>(
      enabled: canOperateGroup,
      execute: changeGroupStructure,
    ),
  );
  bool navigationChosen = false;
  Future<void> navigationWrite = Future.value();
  bool loading = true, recentOnly = false, favoritesOnly = false;
  WindowNavigationController get navigationController =>
      ref.read(windowNavigationProvider.notifier);
  String? error, entryListError, selected, group, tagFilter, savedVaultName;
  ({String id, Uint8List bytes})? selectedIcon;

  void updateSelectedIcon(String id, Uint8List? bytes) {
    if (!mounted || selected != id || !widget.access.active) return;
    final previous = selectedIcon;
    if (previous != null) unawaited(MemoryImage(previous.bytes).evict());
    setState(() => selectedIcon = bytes == null ? null : (id: id, bytes: bytes));
  }
  EntryListSort entrySort = const EntryListSort();
  String listDensity = 'standard';
  List<Map<String, dynamic>> entries = [];
  List<core.BridgeGroupSummary> groups = [];
  Map<String, core.BridgeGroupSummary> groupIndex = const {};
  final collapsedGroups = <String>{};
  List<String> recent = const [], displayedRecent = const [];
  List<String> favorites = const [];
  @override
  void initState() {
    super.initState();
    GestureBinding.instance.pointerRouter.addGlobalRoute(activityPointer);
    HardwareKeyboard.instance.addHandler(activityKey);
    activity();
    unawaited(initializeWorkspace());
  }

  Future<void> initializeWorkspace() async {
    final access = widget.access;
    final groupsLoaded = loadGroups();
    final metadataLoaded = refreshEntryMetadata();
    if (ref.read(appPreferencesProvider).restoreNavigation) {
      try {
        bool isCurrent() =>
            mounted &&
            access.active &&
            identical(access, widget.access) &&
            !navigationChosen &&
            search.text.isEmpty;
        final location = await restoreVaultNavigation(
          read: () async {
            final location = await access.navigationLocation();
            await groupsLoaded;
            return location;
          },
          isCurrent: isCurrent,
          hasGroup: (id) => groupIndex.containsKey(id),
        );
        if (isCurrent() && location != null) {
          setState(() {
            group = location.group;
            favoritesOnly = location.favorites;
            recentOnly = location.recent;
          });
        }
      } catch (_) {
        // Local presentation state is optional.
      }
    }
    await metadataLoaded;
    if (mounted && access.active && !navigationChosen) await load();
  }

  void rememberNavigation() {
    navigationChosen = true;
    if (!ref.read(appPreferencesProvider).restoreNavigation) return;
    final access = widget.access;
    final location = sidebarLocation;
    navigationWrite = navigationWrite.then((_) async {
      if (access.active) await access.rememberNavigation(location);
    }).catchError((Object _) {});
  }

  @override
  void dispose() {
    groupDialogs.close(afterFrame: true);
    request++;
    debounce?.cancel();
    idle?.cancel();
    GestureBinding.instance.pointerRouter.removeGlobalRoute(activityPointer);
    HardwareKeyboard.instance.removeHandler(activityKey);
    if (selectedIcon case final icon?) {
      unawaited(MemoryImage(icon.bytes).evict());
    }
    searchFocus.dispose();
    search.dispose();
    super.dispose();
  }

  bool current(int token) =>
      mounted && token == request && widget.access.active;
  int groupRequest = 0;

  Future<void> loadGroups() async {
    final access = widget.access;
    final request = ++groupRequest;
    bool current() => mounted && access.active &&
        identical(access, widget.access) && request == groupRequest;
    try {
      final result = await readWorkspaceGroups(
        read: access.groups,
        isCurrent: current,
        count: 50000,
        maximumTotal: 50000,
      );
      if (result == null || !current()) return;
      setState(() {
        groups = result.groups;
        groupIndex = {for (final group in groups) group.id: group};
      });
    } catch (_) {
      if (current()) setState(() => error = '无法读取分组，请重试。');
    }
  }

  Future<void> load([int next = 0]) async {
    debounce?.cancel();
    final token = ++request;
    final access = widget.access;
    final recentOrder = List<String>.of(recent);
    bool isCurrent() => current(token) && identical(access, widget.access);
    setState(() {
      loading = true;
      entryListError = null;
    });
    try {
      final page = await readWorkspaceEntryPage(
        read: access.entries,
        location: sidebarLocation,
        query: search.text,
        tag: tagFilter,
        favorites: favorites,
        isCurrent: isCurrent,
        order: entrySort.order,
        descending: entrySort.descending,
        recent: recentOrder,
        offset: next,
      );
      if (page == null) return;
      if (isCurrent()) {
        setState(() {
          entries = page.entries;
          total = page.total;
          offset = page.offset;
          displayedRecent = recentOrder;
          loading = false;
        });
      }
    } catch (failure) {
      if (isCurrent())
        setState(() {
          loading = false;
          entryListError = failure is PlatformException
              ? failure.message ?? '暂时无法加载条目，请重试。'
              : '暂时无法加载条目，请重试。';
        });
    }
  }

  Future<void> refreshEntryMetadata({String? record, String? toggle}) async {
    final access = widget.access;
    if (!access.canManageEntryMetadata) return;
    try {
      final value = await access.entryMetadata(record: record, toggle: toggle);
      if (!mounted || !access.active || !identical(access, widget.access)) return;
      setState(() {
        recent = value.recent;
        favorites = value.favorites;
        if (favoritesOnly && selected != null && !favorites.contains(selected)) {
          selected = null;
          navigationController.showPane(NavigationPane.entries);
        }
      });
      if (favoritesOnly || recentOnly || entrySort.order == EntryOrder.recent) await load(offset);
    } catch (_) {
      if (toggle != null && mounted && access.active && identical(access, widget.access)) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          const KToast(content: Text('无法更新收藏，请重试。')),
        );
      }
    }
  }

  void select(String id) {
    if (editingEntry) return;
    setState(() {
      selected = id;
      if (!widget.access.canManageEntryMetadata) {
        recent = [id, ...recent.where((value) => value != id)].take(50).toList();
      }
      navigationController.showContent(NavigationPane.detail);
    });
    unawaited(refreshEntryMetadata(record: id));
  }

  void chooseGroup(String? id) => applySidebarLocation(
    VaultNavigationLocation.forGroup(id),
    clearSearch: true,
  );

  VaultNavigationLocation get sidebarLocation => VaultNavigationLocation.fromView(
    group: group,
    favorites: favoritesOnly,
    recent: recentOnly,
  );

  void chooseSection(VaultNavigationSection section) =>
      applySidebarLocation(sidebarLocation.selectSection(section));

  void applySidebarLocation(
    VaultNavigationLocation location, {
    bool clearSearch = false,
  }) {
    setState(() {
      group = location.group;
      recentOnly = location.recent;
      favoritesOnly = location.favorites;
      tagFilter = null;
      selected = null;
      if (clearSearch) {
        search.clear();
        navigationController.showContent(NavigationPane.entries);
      } else {
        navigationController.showPane(NavigationPane.entries);
      }
    });
    rememberNavigation();
    unawaited(load());
  }

  Future<void> filterByTag() async {
    final access = widget.access;
    final tag = await chooseVaultTag(context, tagFilter);
    if (!mounted || !access.active || !identical(access, widget.access) || tag == null) {
      return;
    }
    navigationChosen = true;
    setState(() {
      tagFilter = tag.isEmpty ? null : tag;
      group = null;
      recentOnly = false;
      favoritesOnly = false;
      selected = null;
      search.clear();
      navigationController.showPane(NavigationPane.entries);
    });
    await load();
  }

  void sort(EntryOrder next) {
    setState(() => entrySort = entrySort.select(next));
    unawaited(load());
  }

  void changePage(int next) {
    setState(() => selected = null);
    unawaited(load(next));
  }

  Future<void> appSettings() async {
    final access = widget.access;
    final preferences = ref.read(appPreferencesProvider.notifier);
    await preferences.loaded;
    if (!workspaceCurrent || !identical(access, widget.access)) return;
    final canBackup = workspaceCommands.isEnabled(AppCommand.manualBackup);
    final canBrowse = workspaceCommands.isEnabled(AppCommand.backupList);
    AppCommand? requested;
    await showDialog<void>(
      context: context,
      useRootNavigator: false,
      barrierDismissible: false,
      builder: (dialog) => PreferencesAutosaveDialog(
        initial: ref.read(appPreferencesProvider),
        showRestoreNavigation: access.canManageEntryMetadata,
        save: preferences.save,
        onManualBackup: canBackup
            ? () {
                requested = AppCommand.manualBackup;
                Navigator.pop(dialog);
              }
            : null,
        onBrowseBackups: canBrowse
            ? () {
                requested = AppCommand.backupList;
                Navigator.pop(dialog);
              }
            : null,
      ),
    );
    if (requested case final command? when mounted && identical(access, widget.access)) {
      await workspaceCommands.invoke(command);
    }
  }

  Future<void> showSettings() async {
    final access = widget.access;
    if (settingsOpen || !access.active) return;
    setState(() {
      settingsOpen = true;
      editingEntry = true;
    });
    bool current() => mounted && identical(access, widget.access) && access.active;
    try {
      final snapshot = await access.settings();
      if (!current()) return;
      final inputs = VaultSettingsInputs(snapshot);
      final writable = access is RustVaultWorkspaceAccess &&
          access.documentWriteAccess != null ? access : null;
      final coordinator = MutationSaveCoordinator(onUnconfirmed: writable?.blockDocumentWrites);
      bool staged() => coordinator.receipt.pendingRevision != null;
      try {
        final exit = await groupDialogs.show<VaultSettingsExit>(context, (dialog) {
          bool dialogCurrent() => current() && dialog.mounted;
          return VaultSettingsDialog(
            snapshot: snapshot,
            inputs: inputs,
            readOnly: writable == null,
            canChangeCredentials: writable != null,
            allowCloseWhileStaged: false,
            apply: (mutation) async {
              if (writable == null || !dialogCurrent()) {
                return VaultSettingsSaveResult(saved: false, staged: staged());
              }
              try {
                final result = await coordinator.run(
                  staged: staged(),
                  method: 'mutate',
                  arguments: const {},
                  isCurrent: dialogCurrent,
                  invoke: (method, arguments) async {
                    if (method == 'mutate') {
                      if (await writable.documentCleanRevision() != BigInt.from(snapshot.revision)) {
                        throw PlatformException(code: 'core_10');
                      }
                      return writable.mutateDocumentStructure(
                        mutation, snapshot.revision, isCurrent: dialogCurrent,
                      );
                    }
                    await writable.saveDocument(BigInt.from(arguments['expectedRevision'] as int));
                    return {'dirty': false};
                  },
                  onStaged: (_) {},
                );
                final saved = result == MutationSaveResult.saved && dialogCurrent();
                if (saved) {
                  setState(() {
                    if (mutation['name'] case final String name) savedVaultName = name;
                    selected = null;
                  });
                  navigationController.showPane(NavigationPane.entries);
                  unawaited(loadGroups());
                  unawaited(load());
                }
                return VaultSettingsSaveResult(
                  saved: saved,
                  staged: staged(),
                  retryBlocked: coordinator.retryBlocked,
                );
              } on PlatformException catch (failure) {
                final conflict = staged() && failure.code == 'core_10';
                if (conflict) writable.blockDocumentWrites();
                return VaultSettingsSaveResult(
                  saved: false,
                  staged: staged(),
                  retryBlocked: conflict || coordinator.retryBlocked,
                  error: conflict
                      ? '文件已改变，请锁定并重新打开密码库核对。'
                      : failure.message ?? '无法保存密码库设置，请重试。',
                );
              } catch (_) {
                return VaultSettingsSaveResult(
                  saved: false,
                  staged: staged(),
                  retryBlocked: coordinator.retryBlocked,
                  error: '无法保存密码库设置，请重试。',
                );
              }
            },
          );
        });
        if (exit == VaultSettingsExit.credentials && writable != null && current()) {
          await changeDocumentCredentials(writable, current);
        }
      } finally {
        inputs.dispose();
      }
    } on PlatformException catch (failure) {
      if (current()) {
        setState(() => error = failure.message ?? '无法读取密码库设置，请重试。');
      }
    } catch (_) {
      if (current()) setState(() => error = '无法读取密码库设置，请重试。');
    } finally {
      if (mounted) setState(() {
        settingsOpen = false;
        editingEntry = false;
      });
    }
  }

  Future<void> changeDocumentCredentials(
    RustVaultWorkspaceAccess access,
    bool Function() current,
  ) async {
    final password = TextEditingController(), confirmation = TextEditingController();
    final receipt = AcceptedMutationSaveCoordinator();
    bool staged() => receipt.pendingRevision != null;
    try {
      final state = await access.documentCredentialState();
      if (!current()) return;
      if (state.phase != core.BridgeSavePhase.clean || state.revision != state.savedRevision) {
        throw PlatformException(code: state.phase == core.BridgeSavePhase.uncertain ? 'core_15' : 'dirty');
      }
      final saved = await groupDialogs.show<bool>(context, (dialog) {
        bool dialogCurrent() => current() && dialog.mounted;
        return PopScope(
          canPop: false,
          child: CredentialsDialog(
            password: password,
            confirmation: confirmation,
            allowCloseWhileStaged: false,
            apply: (secret) async {
              var proposed = secret;
              secret = '';
              try {
                final saved = await receipt.run(
                  isCurrent: dialogCurrent,
                  execute: () => access.changeDocumentMasterPassword(
                    state, proposed, isSelected: dialogCurrent,
                  ),
                  onAccepted: (_) {
                    proposed = '';
                    password.clear();
                    confirmation.clear();
                  },
                  save: (revision) => access.saveDocument(BigInt.from(revision)),
                );
                return CredentialsSaveResult(saved: saved, staged: staged());
              } on PlatformException catch (failure) {
                final conflict = staged() && failure.code == 'core_10';
                final blocked = conflict || ['credential_unconfirmed', 'core_14', 'core_15'].contains(failure.code);
                if (blocked && dialogCurrent()) {
                  access.blockDocumentWrites();
                  password.clear();
                  confirmation.clear();
                }
                return CredentialsSaveResult(
                  saved: false,
                  staged: staged(),
                  canRetry: !blocked,
                  error: conflict
                      ? '文件已改变，请锁定并重新打开密码库核对。'
                      : credentialsErrorMessage(failure, staged: staged()),
                );
              } catch (_) {
                final accepted = staged();
                if (!accepted && dialogCurrent()) {
                  access.blockDocumentWrites();
                  password.clear();
                  confirmation.clear();
                }
                return CredentialsSaveResult(
                  saved: false,
                  staged: accepted,
                  canRetry: accepted,
                  error: accepted
                      ? '新主密码已保留，尚未写入密码库，请重试保存'
                      : '无法确认主密码修改结果，请重新打开密码库核对。',
                );
              } finally {
                proposed = '';
              }
            },
          ),
        );
      });
      if (saved == true && current()) {
        setState(() => selected = null);
        navigationController.showPane(NavigationPane.entries);
        await load();
      }
    } on PlatformException catch (failure) {
      if (current()) setState(() => error = credentialsErrorMessage(failure));
    } catch (_) {
      if (current()) setState(() => error = '无法打开主密码设置，请重试。');
    } finally {
      password.dispose();
      confirmation.dispose();
    }
  }

  Future<void> showBackupList() async {
    final access = widget.access;
    if (access is! RustVaultWorkspaceAccess || browsingBackups || !access.active) return;
    final transport = access.backupReadAccess;
    if (transport == null) return;
    bool current() => mounted && access.active && identical(access, widget.access);
    Future<T?> present<T>(WidgetBuilder builder) => showDialog<T>(
      context: context,
      useRootNavigator: false,
      barrierDismissible: false,
      builder: builder,
    );
    final restored = access.onBackupRestored;
    final canRestore = access.documentWriteAccess != null && restored != null;
    setState(() => browsingBackups = true);
    try {
      await browseBackups(
        access: transport,
        selection: access.session.selection,
        session: access.session,
        isCurrent: current,
        present: present,
        restore: canRestore
            ? (read, verification, password) async {
                try {
                  final revision = await access.documentCleanRevision();
                  if (!current()) return;
                  final confirmed = await present<bool>(backupRestoreConfirmation);
                  if (confirmed != true || !current()) return;
                  await access.restoreDocumentBackup(read, verification, password, revision);
                  if (!current()) return;
                  final messenger = ScaffoldMessenger.maybeOf(context);
                  if (await restored(uncertain: false) && messenger?.mounted == true) {
                    messenger!.showSnackBar(
                      const KToast(content: Text('备份已恢复，请使用该备份密码解锁')),
                    );
                  }
                } on PlatformException catch (failure) {
                  if (!current()) return;
                  if (failure.code == 'core_15') {
                    await restored(uncertain: true);
                  } else {
                    await present<void>((dialog) => KAlertDialog(
                      key: const Key('backup-restore-error'),
                      title: const Text('无法恢复备份'),
                      content: Text(failure.message ?? '无法恢复备份，请重新校验。'),
                      actions: [
                        KTextAction(
                          onPressed: () => Navigator.pop(dialog),
                          child: const Text('关闭'),
                        ),
                      ],
                    ));
                  }
                }
              }
            : null,
        unavailableRestoreHint: canRestore ? null : '可以校验备份内容。',
      );
    } on PlatformException catch (failure) {
      if (current()) setState(() => error = failure.message ?? '无法读取备份，请重试。');
    } finally {
      if (mounted) setState(() => browsingBackups = false);
    }
  }

  Future<void> manualBackup() async {
    final transport = ref.read(platformServicesProvider).manualBackupAccess;
    final access = widget.access;
    if (transport == null || backingUp || !access.active) return;
    bool current() => mounted && access.active && identical(access, widget.access);
    setState(() => backingUp = true);
    try {
      await runManualBackupFlow(
        context: context,
        prepare: () => access.prepareBackup(transport),
        isCurrent: current,
        presentRetry: (builder) => showDialog<bool>(
          context: context,
          useRootNavigator: false,
          barrierDismissible: false,
          builder: builder,
        ),
      );
    } on PlatformException catch (failure) {
      if (current()) {
        setState(() => error = failure.message ?? '无法创建备份，请重试。');
      }
    } finally {
      if (current()) setState(() => backingUp = false);
    }
  }

  bool get workspaceCurrent => mounted && widget.access.active &&
      (ModalRoute.of(context)?.isCurrent ?? false);

  void focusSearch() {
    navigationController.showContent(NavigationPane.entries);
    searchFocus.requestFocus();
    search.selection = TextSelection(baseOffset: 0, extentOffset: search.text.length);
  }

  final workspaceBodyKey = GlobalKey();

  void toggleSidebar() {
    final width = workspaceBodyKey.currentContext?.size?.width;
    if (width == null) return;
    navigationController.toggleSidebar(
      VaultWorkspaceLayout(width).mode,
      hasSelection: selected != null,
    );
  }

  Widget navigationPane(VaultWorkspaceLayout layout) {
    final access = widget.access;
    return VaultSidebarPane(
      onEntries: layout.narrow
          ? () => navigationController.showPane(NavigationPane.entries)
          : null,
      sections: VaultSidebarSections(
        section: sidebarLocation.section,
        tag: tagFilter,
        favoriteCount: widget.access.canManageEntryMetadata ? favorites.length : null,
        recentCount: recent.length,
        onAll: () => chooseGroup(null),
        onFavorites: () => chooseSection(VaultNavigationSection.favorites),
        onRecent: () => chooseSection(VaultNavigationSection.recent),
        onTags: filterByTag,
      ),
      groups: [
        for (final item in visibleSidebarGroups(
          groups,
          depthOf: (item) => item.depth,
          collapsed: (item) => collapsedGroups.contains(item.id),
        ))
          VaultSidebarGroup(
            id: item.id,
            name: item.name,
            path: item.path,
            depth: item.depth,
            sidebarWidth: layout.sidebarPaneWidth,
            root: item.parent == null,
            recycleBin: item.recycleBin,
            collapsed: collapsedGroups.contains(item.id),
            selected: group == item.id,
            onSelect: () => chooseGroup(item.id),
            trailing: vaultSidebarGroupActions(
              commands: workspaceCommands,
              id: item.id,
              root: item.parent == null,
              recycleBin: item.recycleBin,
              recycled: item.recycled,
              writable: access is RustVaultWorkspaceAccess && access.documentWriteAccess != null,
              depth: item.depth,
              selected: group == item.id,
            ),
            onToggle: item.hasChildren
                ? () => setState(() {
                    if (!collapsedGroups.add(item.id)) {
                      collapsedGroups.remove(item.id);
                    }
                  })
                : null,
          ),
        const Divider(height: 32),
        if (ref.watch(platformServicesProvider).preferences != null)
          KItem(
            leading: const Icon(Icons.settings_outlined),
            title: const Text('设置'),
            onTap: workspaceCommands.callback(AppCommand.settings),
          ),
        KItem(
          leading: const Icon(Icons.info_outline),
          title: const Text('当前密码库设置'),
          onTap: workspaceCommands.callback(AppCommand.vaultSettings),
        ),
        KItem(
          leading: const Icon(Icons.folder_open_outlined),
          title: const Text('切换密码库'),
          onTap: workspaceCommands.callback(AppCommand.openRecent),
        ),
      ],
    );
  }

  bool canEditGroup(GroupEditorRequest request) {
    final access = widget.access;
    if (!mounted || !access.active || editingEntry ||
        access is! RustVaultWorkspaceAccess || access.documentWriteAccess == null) {
      return false;
    }
    final item = groupIndex[request.id ?? request.parent ?? group];
    return item == null
        ? request.id == null && request.parent == null
        : !item.recycleBin && !item.recycled;
  }

  Future<void> editGroup(GroupEditorRequest request) async {
    final access = widget.access as RustVaultWorkspaceAccess;
    final item = groupIndex[request.id];
    final parent = groupIndex[request.parent ?? group];
    final name = TextEditingController(text: item?.name ?? '');
    final tags = TextEditingController(text: item?.tags.join(', ') ?? '');
    bool current() => mounted && access.active && identical(access, widget.access);
    setState(() => editingEntry = true);
    try {
      final revision = (await access.documentCleanRevision()).toInt();
      if (!current()) return;
      final coordinator = MutationSaveCoordinator(onUnconfirmed: access.blockDocumentWrites);
      bool staged() => coordinator.receipt.pendingRevision != null;
      final dialog = groupEditorMutation(
        id: item?.id,
        parent: parent?.id,
        name: name,
        tags: tags,
        allowCloseWhileStaged: false,
        isCurrent: current,
        isStaged: staged,
        retryBlocked: () => coordinator.retryBlocked,
        confirm: (mutation, isCurrent) => coordinator.run(
          staged: staged(),
          method: 'mutate',
          arguments: const {},
          isCurrent: isCurrent,
          invoke: (method, arguments) async {
            if (method == 'mutate') {
              return access.mutateDocumentStructure(mutation, revision, isCurrent: isCurrent);
            }
            await access.saveDocument(BigInt.from(arguments['expectedRevision'] as int));
            return {'dirty': false};
          },
          onStaged: (_) {},
        ),
        onSaved: () {},
        onConflict: () {
          access.blockDocumentWrites();
          setState(() => error = '文件已改变，请锁定并重新打开密码库核对。');
        },
      );
      final saved = await groupDialogs.show<bool>(
        context,
        (_) => PopScope(canPop: false, child: dialog),
      );
      if (saved == true && current()) {
        setState(() => selected = null);
        navigationController.showPane(NavigationPane.entries);
        await loadGroups();
        if (current()) await load();
      }
    } on PlatformException catch (failure) {
      if (current()) setState(() => error = failure.message ?? '无法保存分组，请重试。');
    } finally {
      name.dispose();
      tags.dispose();
      if (mounted) setState(() => editingEntry = false);
    }
  }

  bool canOperateGroup(GroupOperationRequest request) {
    final access = widget.access, item = groupIndex[request.id];
    return mounted && access.active && !editingEntry &&
        access is RustVaultWorkspaceAccess && access.documentWriteAccess != null &&
        request.destination == null && item != null &&
        request.allowsTarget(
          root: item.parent == null,
          recycleBin: item.recycleBin,
          recycled: item.recycled,
        );
  }

  Future<void> changeGroupStructure(GroupOperationRequest request) async {
    final id = request.id;
    final access = widget.access as RustVaultWorkspaceAccess;
    final item = groupIndex[id]!;
    bool current() => mounted && access.active && identical(access, widget.access);
    setState(() => editingEntry = true);
    try {
      final revision = (await access.documentCleanRevision()).toInt();
      if (!current()) return;
      final candidates = draftGroups();
      final byId = {for (final candidate in candidates) candidate['id'] as String: candidate};
      final coordinator = MutationSaveCoordinator(onUnconfirmed: access.blockDocumentWrites);
      bool staged() => coordinator.receipt.pendingRevision != null;
      final disabled = request.operation == GroupOperation.trash &&
          (await access.settings()).recycleBinEnabled == false;
      if (!current()) return;
      final kind = switch (request.operation) {
        GroupOperation.move => 'move_group',
        GroupOperation.trash => disabled ? 'delete_group' : 'trash_group',
        GroupOperation.restore => 'restore_group',
        GroupOperation.delete => 'delete_group',
        GroupOperation.emptyRecycleBin => 'empty_recycle_bin',
      };
      final empty = request.operation == GroupOperation.emptyRecycleBin;
      final permanent = empty || kind == 'delete_group';
      final restoring = kind == 'restore_group';
      final label = empty
          ? '清空回收站'
          : permanent
          ? '永久删除'
          : restoring
          ? '恢复'
          : '移入回收站';

      void conflict() {
        access.blockDocumentWrites();
        setState(() => error = '文件已改变，请锁定并重新打开密码库核对。');
      }

      Future<MutationSaveResult> confirm(bool Function() isCurrent, {String? destination}) =>
          coordinator.run(
            staged: staged(),
            method: 'mutate',
            arguments: const {},
            isCurrent: isCurrent,
            invoke: (method, arguments) async {
              if (method == 'mutate') {
                return access.mutateDocumentStructure(
                  {
                    'kind': kind,
                    if (!empty) 'id': id,
                    if (destination != null)
                      'parent': byId[destination]?['parent'] == null ? null : destination,
                  },
                  revision,
                  isCurrent: isCurrent,
                );
              }
              await access.saveDocument(BigInt.from(arguments['expectedRevision'] as int));
              return {'dirty': false};
            },
            onStaged: (_) {},
          );

      final dialog = request.operation == GroupOperation.move
          ? moveMutationDialog(
              title: '移动分组',
              groups: () => candidates,
              allowed: (target) => canMoveGroupTo(id, item.parent, target, (id) => byId[id]),
              isCurrent: current,
              isStaged: staged,
              retryBlocked: () => coordinator.retryBlocked,
              allowCloseWhileStaged: false,
              onSaved: (_) {},
              onConflict: conflict,
              confirm: (destination, isCurrent) => confirm(isCurrent, destination: destination),
            )
          : recycleMutationDialog(
              title: empty ? '$label？' : '${label}分组？',
              label: label,
              emptyBin: empty,
              permanent: permanent,
              restoring: restoring,
              group: true,
              recycleDisabled: disabled,
              batchCount: null,
              allowCloseWhileStaged: false,
              isCurrent: current,
              isStaged: staged,
              retryBlocked: () => coordinator.retryBlocked,
              confirm: confirm,
              onSaved: () {},
              onConflict: conflict,
            );
      final saved = await groupDialogs.show<bool>(
        context,
        (_) => PopScope(canPop: false, child: dialog),
      );
      if (saved == true && current()) {
        setState(() {
          selected = null;
          if (request.operation != GroupOperation.move) group = null;
        });
        navigationController.showPane(NavigationPane.entries);
        await loadGroups();
        if (current()) await load();
      }
    } on PlatformException catch (failure) {
      if (current()) setState(() => error = failure.message ?? '无法完成分组操作，请重试。');
    } finally {
      if (mounted) setState(() => editingEntry = false);
    }
  }

  Widget listPane({required bool narrow}) {
    return EntryListPane(
      onGroups: narrow
          ? () => navigationController.showPane(NavigationPane.groups)
          : null,
      header: EntryListHeader(
        section: sidebarLocation.section,
        tag: tagFilter,
        search: search,
        searchFocus: searchFocus,
        onSearch: (_) {
          debounce?.cancel();
          request++;
          setState(() {
            tagFilter = null;
            selected = null;
            entries = [];
            offset = total = 0;
            loading = true;
            entryListError = null;
          });
          debounce = Timer(workspaceSearchDelay, load);
        },
        onNavigate: (delta) {
          if (!workspaceCurrent || loading) return;
          final entry = adjacentWorkspaceEntry(entries, selected, delta);
          if (entry != null) select(entry['id'] as String);
        },
        sort: entrySort,
        onSort: loading ? null : sort,
      ),
      commands: error == null
          ? null
          : Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                children: [
                  Text(error!),
                  KTextAction(
                    onPressed: () {
                      setState(() => error = null);
                      unawaited(load());
                      unawaited(loadGroups());
                    },
                    child: const Text('重试'),
                  ),
                ],
              ),
            ),
      content: EntryListContent(
        loading: loading,
        section: sidebarLocation.section,
        error: entryListError,
        onRetry: () => unawaited(load()),
        entries: entries,
        order: entrySort.order,
        recent: displayedRecent,
        buildRow: (_, entry) => EntryListRow(
          entry: entry,
          selected: selected == entry['id'],
          iconBytes: selected == entry['id'] && selectedIcon?.id == selected
              ? selectedIcon?.bytes
              : null,
          compact: listDensity == 'compact',
          onTap: () => select(entry['id'] as String),
        ),
      ),
      footer: EntryListFooter(
        total: total,
        offset: offset,
        visibleCount: entries.length,
        onPage: loading ? null : changePage,
      ),
    );
  }

  GroupLocationNode? groupLocationNode(String id) {
    final group = groupIndex[id];
    if (group == null) return null;
    return (
      parent: group.parent,
      name: group.name,
      path: group.path,
      depth: group.depth,
    );
  }

  List<Map<String, dynamic>> draftGroups() => [
        for (final item in groups)
          {
            'id': item.id,
            'name': item.name,
            'path': item.path,
            'parent': item.parent,
            'recycle_bin': item.recycleBin,
            'recycled': item.recycled,
          },
  ];

  Widget detailPane() {
    final access = widget.access;
    if (creatingEntry && access is RustVaultWorkspaceAccess) {
      void close() => setState(() {
        creatingEntry = false;
        editingEntry = false;
      });
      return ProviderScope(
        key: const Key('new-document-entry'),
        overrides: [draftHistoryProvider.overrideWith(DraftHistoryController.new)],
        child: DocumentEntryEditor(
          access: access,
          initialGroupId: group,
          groups: draftGroups(),
          groupLocationNode: groupLocationNode,
          isSelected: () => mounted && creatingEntry && identical(access, widget.access),
          onClose: (_) => close(),
          onCreated: (id) {
            close();
            select(id);
            unawaited(load(offset));
          },
        ),
      );
    }
    final id = selected;
    if (id == null) return const Center(child: Text('选择条目查看详情'));
    final summary = entries.where((entry) => entry['id'] == id).firstOrNull;
    return VaultEntryDetailPane(
      key: ValueKey(id),
      access: widget.access,
      id: id,
      onIconLoaded: (bytes) => updateSelectedIcon(id, bytes),
      onSaved: () => unawaited(load(offset)),
      onStructureChanged: () {
        setState(() => selected = null);
        navigationController.showPane(NavigationPane.entries);
        unawaited(load());
      },
      onEditingChanged: (editing) => setState(() => editingEntry = editing),
      isSelected: () => mounted && selected == id,
      title: summary?['title'] as String? ?? '条目',
      groupLocationNode: groupLocationNode,
      draftGroups: draftGroups,
      favorite: favorites.contains(id),
      onToggleFavorite: widget.access.canManageEntryMetadata
          ? () => unawaited(refreshEntryMetadata(toggle: id))
          : null,
      username: summary?['username'] as String?,
      entryType: summary?['entryType'] as String?,
      modifiedAt: summary?['modifiedAt'] as int?,
    );
  }

  Widget navigationWhileEditing(Widget child) => ExcludeFocus(
    excluding: editingEntry,
    child: IgnorePointer(ignoring: editingEntry, child: child),
  );

  @override
  Widget build(BuildContext context) {
    final preferences = ref.watch(appPreferencesProvider);
    final navigation = ref.watch(windowNavigationProvider);
    listDensity = preferences.listDensity;
    if (preferences.idleMinutes != idleMinutes) {
      idleMinutes = preferences.idleMinutes;
      activity();
    }
    return CallbackShortcuts(
      bindings: workspaceShortcutBindings(workspaceCommands, useMeta: false),
      child: Focus(
        autofocus: true,
        child: VaultWorkspaceBody(
          key: workspaceBodyKey,
          navigation: navigation,
          hasSelection: selected != null,
          editorOpen: editingEntry,
          onBack: () => navigationController.showPane(NavigationPane.entries),
          toolbarTitle: savedVaultName ?? widget.name,
          toolbarCommands: workspaceCommands,
          sidebar: (_, layout) => navigationWhileEditing(navigationPane(layout)),
          entries: (_, layout) => navigationWhileEditing(listPane(narrow: layout.narrow)),
          detail: (_, _) => detailPane(),
        ),
      ),
    );
  }
}

class VaultEntryDetailPane extends StatefulWidget {
  const VaultEntryDetailPane({
    super.key,
    required this.access,
    required this.id,
    required this.title,
    this.entryType,
    this.onIconLoaded,
    this.onSaved,
    this.onStructureChanged,
    this.onEditingChanged,
    this.isSelected,
    this.username,
    this.groupLocationNode,
    this.draftGroups,
    this.favorite = false,
    this.onToggleFavorite,
    this.modifiedAt,
  });
  final VaultWorkspaceAccess access;
  final String id, title;
  final String? entryType, username;
  final ValueChanged<Uint8List?>? onIconLoaded;
  final bool Function()? isSelected;
  final GroupLocationNode? Function(String)? groupLocationNode;
  final List<Map<String, dynamic>> Function()? draftGroups;
  final bool favorite;
  final VoidCallback? onToggleFavorite, onSaved, onStructureChanged;
  final ValueChanged<bool>? onEditingChanged;
  final int? modifiedAt;
  @override
  State<VaultEntryDetailPane> createState() => _VaultEntryDetailPaneState();
}

class _VaultEntryDetailPaneState extends State<VaultEntryDetailPane> {
  core.BridgeEntryDetail? detail;
  Uint8List? iconBytes;
  String? error;
  final Map<String, String> values = {};
  final Set<String> reading = {};
  final Map<String, Timer> timers = {};
  bool busy = true, editing = false;
  final websiteAction = EntryWebsiteAction();
  final fieldCopyAction = EntryFieldCopyAction();
  int detailRequest = 0;

  bool get detailCurrent =>
      mounted && detail != null && widget.access.active &&
      (widget.isSelected?.call() ?? true);

  final structureDialogs = DraftDialogs();
  bool changingStructure = false;
  bool get canWrite => detailCurrent &&
      widget.access is RustVaultWorkspaceAccess &&
      (widget.access as RustVaultWorkspaceAccess).documentWriteAccess != null;
  bool get recycled => detail?.location?.recycled == true;
  bool get canEdit => canWrite && !recycled && !changingStructure;

  late final detailCommands = ActionRegistry({
    AppCommand.editEntry: CommandBinding(
      enabled: () => canEdit && !editing,
      execute: () {
        setState(() => editing = true);
        widget.onEditingChanged?.call(true);
      },
    ),
    AppCommand.favoriteEntry: CommandBinding(
      enabled: () => detailCurrent && !editing && widget.onToggleFavorite != null,
      execute: () => widget.onToggleFavorite?.call(),
    ),
    if (widget.draftGroups != null)
      AppCommand.moveEntry: CommandBinding(
        enabled: () => canEdit && !editing,
        execute: () => changeEntryStructure('move_entry'),
      ),
    AppCommand.trashEntry: CommandBinding(
      enabled: () => canEdit && !editing,
      execute: () => changeEntryStructure('trash_entry'),
    ),
    AppCommand.restoreEntry: CommandBinding(
      enabled: () => canWrite && recycled && !editing && !changingStructure,
      execute: () => changeEntryStructure('restore_entry'),
    ),
    AppCommand.deleteEntry: CommandBinding(
      enabled: () => canWrite && recycled && !editing && !changingStructure,
      execute: () => changeEntryStructure('delete_entry'),
    ),
    AppCommand.attachments: CommandBinding(
      enabled: () => detailCurrent,
      execute: () => supplemental(false),
    ),
    AppCommand.history: CommandBinding(
      enabled: () => detailCurrent,
      execute: () => supplemental(true),
    ),
    AppCommand.generatePassword: CommandBinding(
      enabled: () => detailCurrent,
      execute: generator,
    ),
  });
  @override
  void initState() {
    super.initState();
    load();
  }

  @override
  void dispose() {
    structureDialogs.close(afterFrame: true);
    for (final timer in timers.values) {
      timer.cancel();
    }
    values.clear();
    super.dispose();
  }

  Future<void> changeEntryStructure(String kind) async {
    final access = widget.access;
    final metadata = detail;
    if (!canWrite || metadata == null || access is! RustVaultWorkspaceAccess) {
      return;
    }
    final id = widget.id, revision = metadata.revision.toInt();
    bool current() => detailCurrent && identical(access, widget.access) &&
        identical(metadata, detail) && widget.id == id;

    setState(() => changingStructure = true);
    widget.onEditingChanged?.call(true);
    final coordinator = MutationSaveCoordinator(onUnconfirmed: access.blockDocumentWrites);
    try {
      final disabled = kind == 'trash_entry' &&
          (await access.settings()).recycleBinEnabled == false;
      if (!current()) return;
      if (disabled) kind = 'delete_entry';
      final permanent = kind == 'delete_entry', restoring = kind == 'restore_entry';
      final label = permanent ? '永久删除' : restoring ? '恢复' : '移入回收站';
      bool staged() => coordinator.receipt.pendingRevision != null;
      void conflict() {
        access.blockDocumentWrites();
        setState(() => error = '文件已改变，请锁定并重新打开密码库核对。');
      }

      Future<MutationSaveResult> confirm(
        bool Function() isCurrent, {String? destination}
      ) => coordinator.run(
        staged: staged(),
        method: 'mutate',
        arguments: const {},
        isCurrent: isCurrent,
        invoke: (method, arguments) async {
          if (method == 'mutate') {
            return access.mutateDocumentEntry(
              id, revision, kind, destination: destination, isSelected: isCurrent,
            );
          }
          await access.saveDocument(BigInt.from(arguments['expectedRevision'] as int));
          return {'dirty': false};
        },
        onStaged: (_) {},
      );

      final dialog = kind == 'move_entry'
          ? moveMutationDialog(
              title: '移动条目',
              groups: widget.draftGroups!,
              allowed: (group) => canMoveEntryTo(group, metadata.location?.group),
              allowCloseWhileStaged: false,
              isCurrent: current,
              isStaged: staged,
              retryBlocked: () => coordinator.retryBlocked,
              onSaved: (_) {},
              onConflict: conflict,
              confirm: (target, isCurrent) => confirm(isCurrent, destination: target),
            )
          : recycleMutationDialog(
              title: '${label}条目？',
              label: label,
              emptyBin: false,
              permanent: permanent,
              restoring: restoring,
              group: false,
              recycleDisabled: disabled,
              batchCount: null,
              allowCloseWhileStaged: false,
              isCurrent: current,
              isStaged: staged,
              retryBlocked: () => coordinator.retryBlocked,
              onSaved: () {},
              onConflict: conflict,
              confirm: (isCurrent) => confirm(isCurrent),
            );
      final saved = await structureDialogs.show<bool>(
        context,
        (_) => PopScope(canPop: false, child: dialog),
      );
      if (saved == true && current()) {
        final onStructureChanged = widget.onStructureChanged;
        if (onStructureChanged != null) {
          onStructureChanged();
        } else {
          await load();
        }
      }
    } on PlatformException catch (failure) {
      if (current()) setState(() => error = failure.message ?? '无法完成操作，请重试。');
    } finally {
      if (mounted) {
        setState(() => changingStructure = false);
        widget.onEditingChanged?.call(false);
      }
    }
  }

  Future<void> load() async {
    if (!busy) {
      for (final timer in timers.values) {
        timer.cancel();
      }
      setState(() {
        busy = true;
        error = null;
        detail = null;
        iconBytes = null;
        values.clear();
        reading.clear();
        timers.clear();
      });
    }
    final access = widget.access;
    final id = widget.id;
    final request = ++detailRequest;
    bool current() =>
        mounted && access.active && identical(access, widget.access) &&
        request == detailRequest && id == widget.id && (widget.isSelected?.call() ?? true);
    try {
      final result = await access.detail(id);
      if (!current()) return;
      final bytes = decodeEntryIcon(result.icon);
      setState(() {
        detail = result;
        iconBytes = bytes;
        busy = false;
        error = null;
      });
      widget.onIconLoaded?.call(bytes);
      for (final field in result.fields.where(
        (f) => !f.empty && showsEntryFieldByDefault(f.name, protected: f.protected),
      )) {
        unawaited(read(field));
      }
    } catch (_) {
      if (current()) {
        setState(() {
          busy = false;
          error = '暂时无法加载条目详情，请重试。';
        });
      }
    }
  }

  Future<void> read(core.BridgeEntryField field) async {
    final metadata = detail;
    if (reading.contains(field.name) || metadata == null || !detailCurrent) return;
    final access = widget.access;
    bool current() =>
        detailCurrent && identical(access, widget.access) &&
        identical(metadata, detail);
    setState(() => reading.add(field.name));
    try {
      final value = await access.field(widget.id, field.name, metadata.revision.toInt());
      if (!current()) return;
      setState(() => values[field.name] = value);
      if (!showsEntryFieldByDefault(field.name, protected: field.protected)) {
        timers[field.name]?.cancel();
        timers[field.name] = Timer(entryFieldRevealDuration, () {
          if (current()) {
            setState(() {
              values.remove(field.name);
              timers.remove(field.name);
            });
          }
        });
      }
    } catch (_) {
      if (current()) setState(() => error = '无法读取字段，请重试。');
    } finally {
      if (mounted && identical(metadata, detail)) {
        setState(() => reading.remove(field.name));
      }
    }
  }

  Future<void> copy(core.BridgeEntryField field) async {
    final metadata = detail;
    if (metadata == null || !detailCurrent) return;
    final access = widget.access;
    final id = widget.id;
    await fieldCopyAction.run(
      context: context,
      isCurrent: () =>
          detailCurrent &&
          id == widget.id &&
          identical(access, widget.access) &&
          identical(metadata, detail),
      copy: (current) => access.copyField(
        id,
        field.name,
        metadata.revision.toInt(),
        isSelected: current,
      ),
      onFailure: (failure) =>
          setState(() => error = failure.message ?? '未能复制，请重试。'),
    );
  }

  void generator() {
    final metadata = detail;
    if (metadata == null) return;
    showDialog<void>(
      context: context,
      builder: (_) => KDialog(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: PasswordGenerator(
            inline: true,
            showUseAction: false,
            generate: (options) =>
                widget.access.generate(metadata.revision.toInt(), options),
            copy: widget.access.canCopy ? widget.access.copyGenerated : null,
            onGenerated: (_) {},
            onBusyChanged: (_) {},
          ),
        ),
      ),
    );
  }

  Future<void> openWebsite() async {
    final metadata = detail;
    if (metadata == null || !detailCurrent) return;
    final access = widget.access;
    final id = widget.id;
    await websiteAction.open(
      access: access,
      id: id,
      revision: metadata.revision.toInt(),
      isCurrent: () =>
          detailCurrent &&
          !editing &&
          id == widget.id &&
          identical(access, widget.access) &&
          identical(metadata, detail),
      onChanged: () => setState(() {}),
      onFailure: (failure) => setState(() => error = failure.message),
    );
  }

  Widget fieldRow(core.BridgeEntryField field) {
    final name = field.name;
    final value = values[name];
    final public = showsEntryFieldByDefault(name, protected: field.protected);
    return VaultDetailField(
      name: name,
      protected: field.protected,
      publicValue: public ? value : null,
      revealedValue: public ? null : value,
      onToggle: reading.contains(name)
          ? null
          : () {
              if (value == null) {
                read(field);
              } else {
                timers.remove(name)?.cancel();
                setState(() => values.remove(name));
              }
            },
      showWebsite: name == 'URL' && widget.access.canOpenWebsite,
      onOpenWebsite: websiteAction.busy ? null : openWebsite,
      onCopy: widget.access.canCopy ? () => copy(field) : null,
    );
  }

  Future<void> showEntryAttachments(
    VaultWorkspaceAccess access, String id, int revision,
  ) async {
    final writable = canEdit && access is RustVaultWorkspaceAccess ? access : null;
    var coordinator = MutationSaveCoordinator(onUnconfirmed: writable?.blockDocumentWrites);
    final metadata = detail;
    (String, String?, int)? pendingAttachment;
    bool changed = false, blocked = false;
    bool current() => detailCurrent && identical(access, widget.access) &&
        identical(metadata, detail) && widget.id == id;
    widget.onEditingChanged?.call(true);
    try {
      await structureDialogs.show<void>(context, (dialog) {
        bool dialogCurrent() => current() && dialog.mounted;
        Future<bool> apply(String method, Map<String, dynamic> arguments) async {
          final adding = method == 'addAttachment';
          if ((!adding && method != 'removeAttachment') || !dialogCurrent() || blocked) {
            return false;
          }
          final name = arguments['name'] as String?;
          final expected = arguments['revision'] as int;
          if (pendingAttachment != null && pendingAttachment != (method, name, expected)) return false;
          try {
            final result = await coordinator.run(
              staged: pendingAttachment != null,
              method: 'mutate',
              arguments: const {},
              isCurrent: dialogCurrent,
              invoke: (command, arguments) async {
                if (command == 'mutate') {
                  if (await writable!.documentCleanRevision() != BigInt.from(expected)) {
                    throw PlatformException(code: 'core_10');
                  }
                  if (adding) {
                    final accepted = await writable.addDocumentAttachment(
                      id, expected, isSelected: dialogCurrent,
                    );
                    if (accepted == null) throw PlatformException(code: 'attachment_cancelled');
                    return {'dirty': true, 'revision': accepted};
                  }
                  return writable.mutateDocumentStructure(
                    {'kind': 'remove_attachment', 'id': id, 'name': name, 'revision': expected},
                    expected,
                    isCurrent: dialogCurrent,
                  );
                }
                await writable!.saveDocument(BigInt.from(arguments['expectedRevision'] as int));
                return {'dirty': false};
              },
              onStaged: (_) => pendingAttachment = (method, name, expected),
            );
            if (result == MutationSaveResult.saved && dialogCurrent()) {
              pendingAttachment = null;
              coordinator = MutationSaveCoordinator(onUnconfirmed: writable?.blockDocumentWrites);
              changed = true;
              return true;
            }
            if (result == MutationSaveResult.editUnconfirmed) {
              throw PlatformException(code: 'workspace_unconfirmed');
            }
            return false;
          } on PlatformException catch (failure) {
            if (failure.code == 'attachment_cancelled') return false;
            if (coordinator.retryBlocked || (pendingAttachment != null && failure.code == 'core_10')) {
              blocked = true;
              writable!.blockDocumentWrites();
              throw PlatformException(code: 'workspace_unconfirmed');
            }
            if (pendingAttachment != null) {
              throw PlatformException(
                code: 'save_pending',
                message: failure.message ?? '附件修改已保留，请重试保存。',
              );
            }
            rethrow;
          }
        }
        return PopScope(
          canPop: writable == null,
          child: entryAttachmentsDialog(
            access: access,
            id: id,
            revision: revision,
            allowAdd: writable?.canStageDocumentAttachment ?? false,
            isSavePending: () => pendingAttachment != null && !blocked,
            action: writable == null ? null : apply,
          ),
        );
      });
      if (changed && current()) {
        widget.onSaved?.call();
        await load();
      }
    } finally {
      if (mounted) widget.onEditingChanged?.call(false);
    }
  }

  Future<void> supplemental(bool history) async {
    final metadata = detail;
    if (metadata == null) return;
    final access = widget.access;
    final id = widget.id;
    final revision = metadata.revision.toInt();
    if (!history) {
      await showEntryAttachments(access, id, revision);
      return;
    }
    final controllers = List.generate(256, (_) => TextEditingController());
    final mutation = HistoryMutation();
    final writable = canEdit && access is RustVaultWorkspaceAccess ? access : null;
    bool current() => detailCurrent && identical(access, widget.access) &&
        identical(metadata, detail) && widget.id == id;
    widget.onEditingChanged?.call(true);
    try {
      final saved = await structureDialogs.show<bool>(context, (dialog) {
        bool dialogCurrent() => current() && dialog.mounted;
        Future<HistoryRestoreSaveResult> apply(int index, int revision, {bool deleting = false}) =>
            mutation.apply(
              index: index,
              revision: revision,
              deleting: deleting,
              isCurrent: dialogCurrent,
              prepare: (staged) async {
                if (!staged && await writable!.documentCleanRevision() != BigInt.from(revision)) {
                  throw PlatformException(code: 'core_10');
                }
                return null;
              },
              execute: () => writable!.mutateDocumentHistory(
                id, revision, index, deleting: deleting, isSelected: dialogCurrent,
              ),
              save: (revision) => writable!.saveDocument(BigInt.from(revision)),
              onAccepted: () {
                for (final controller in controllers) {
                  controller.clear();
                }
              },
              onSaved: () {},
              onUnconfirmed: () => writable!.blockDocumentWrites(),
              onConflict: () {
                writable!.blockDocumentWrites();
                setState(() => error = '文件已改变，请锁定并重新打开密码库核对。');
                Navigator.pop(dialog, false);
              },
            );
        return PopScope(
          canPop: writable == null,
          child: entryHistoryDialog(
            access: access, id: id, revision: revision, controllers: controllers,
            allowCloseWhileStaged: false,
            restore: writable == null ? null : apply,
            remove: writable == null ? null : (index, revision) => apply(index, revision, deleting: true),
          ),
        );
      });
      if (saved == true && current()) {
        widget.onSaved?.call();
        await load();
      }
    } finally {
      for (final controller in controllers) {
        controller.dispose();
      }
      if (mounted) widget.onEditingChanged?.call(false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final metadata = detail;
    if (busy || metadata == null) {
      return EntryDetailLoadStatus(loading: busy, error: error, onRetry: load);
    }
    final location = metadata.location;
    final groupLocation = entryGroupLocation(
      location?.group,
      widget.groupLocationNode ?? (_) => null,
      fallbackName: location?.name,
    );
    final avatar = EntryAvatar(
      title: widget.title,
      username: widget.username,
      entryType: widget.entryType,
      bytes: iconBytes,
      size: 40,
    );
    final access = widget.access;
    if (editing && canEdit && access is RustVaultWorkspaceAccess) {
      return ProviderScope(
        overrides: [draftHistoryProvider.overrideWith(DraftHistoryController.new)],
        child: DocumentEntryEditor(
          access: access,
          detail: metadata,
          leading: avatar,
          groups: widget.draftGroups?.call() ?? const [],
          groupLocationNode: widget.groupLocationNode ?? (_) => null,
          isSelected: () => detailCurrent && identical(metadata, detail),
          onClose: (saved) {
            setState(() => editing = false);
            widget.onEditingChanged?.call(false);
            if (saved) {
              widget.onSaved?.call();
              unawaited(load());
            }
          },
        ),
      );
    }
    return EntryDetailReadingPane(
      header: EntryDetailHeader(
        title: widget.title,
        subtitle: groupLocation.label,
        locationSegments: groupLocation.segments,
        leading: avatar,
        commands: detailCommands,
        editable: canWrite,
        recycled: location?.recycled == true,
        editTooltip: canEdit ? '编辑条目' : '当前密码库为只读，无法编辑条目',
        favorite: widget.favorite,
        showFavorite: widget.onToggleFavorite != null,
        showGenerator: true,
      ),
      tags: metadata.tags,
      inheritedTags: metadata.inheritedTags,
      hasRevealedFields: timers.isNotEmpty,
      notice: switch (error) {
        final message? => KNotice(
          message,
          kind: KNoticeKind.error,
          action: KButton('重试', kind: KButtonKind.quiet, onPressed: load),
        ),
        null => null,
      },
      totp: EntryTotpView.forEntry(
        key: ValueKey((widget.id, metadata.revision)),
        access: access,
        id: widget.id,
        revision: metadata.revision.toInt(),
        fields: metadata.fields,
        recycled: location?.recycled == true,
        isCurrent: () => detailCurrent && identical(metadata, detail),
      ),
      fields: metadata.fields,
      buildField: fieldRow,
      isLogin: widget.entryType == 'login',
      modifiedAt: widget.modifiedAt,
    );
  }
}
