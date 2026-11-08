import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../platform/composition.dart';
import '../preferences_dialog.dart';
import 'action_registry.dart';

final appPreferencesProvider =
    NotifierProvider<AppPreferencesController, AppPreferences>(
      AppPreferencesController.new,
    );

class AppPreferencesController extends Notifier<AppPreferences> {
  bool disposed = false;
  int revision = 0;
  late final Future<void> loaded;

  @override
  AppPreferences build() {
    ref.onDispose(() => disposed = true);
    loaded = Future<void>.microtask(_load);
    return const AppPreferences();
  }

  Future<void> _load() async {
    if (disposed) return;
    final port = ref.read(platformServicesProvider).preferences;
    if (port == null) return;
    final started = revision;
    try {
      final value = AppPreferences.fromMap(await port.read());
      if (!disposed && started == revision) state = value;
    } catch (_) {
      // Defaults remain usable; write failures are surfaced.
    }
  }

  Future<bool> restoreRecentOnStartup() async {
    await loaded;
    return !disposed && state.restoreRecentVault;
  }

  void acceptPlatformUpdate(AppPreferences value) {
    if (disposed) return;
    revision++;
    state = value;
  }

  Future<AppPreferences> save(AppPreferences value) async {
    final port = ref.read(platformServicesProvider).preferences;
    if (port == null) throw StateError('Preference storage unavailable');
    final started = ++revision;
    final saved = AppPreferences.fromMap(await port.write(value.toMap()));
    if (!disposed && started == revision) state = saved;
    return saved;
  }
}

/// Presents the same Flutter form from any in-window workspace.
Future<AppCommand?> openWorkspacePreferences({
  required BuildContext context,
  required WidgetRef ref,
  required Set<AppCommand> backupActions,
  required bool Function() isCurrent,
  required bool showRestoreNavigation,
  required bool showBackupOptions,
  bool useRootNavigator = true,
  ValueChanged<BuildContext>? onDialogOpened,
}) async {
  final preferences = ref.read(appPreferencesProvider.notifier);
  await preferences.loaded;
  if (!context.mounted || !isCurrent()) return null;

  AppCommand? requested;
  await showPreferencesAutosaveDialog(
    context: context,
    initial: ref.read(appPreferencesProvider),
    save: preferences.save,
    showRestoreNavigation: showRestoreNavigation,
    showBackupOptions: showBackupOptions,
    useRootNavigator: useRootNavigator,
    onDialogOpened: onDialogOpened,
    onManualBackup: backupActions.contains(AppCommand.manualBackup)
        ? () => requested = AppCommand.manualBackup
        : null,
    onBrowseBackups: backupActions.contains(AppCommand.backupList)
        ? () => requested = AppCommand.backupList
        : null,
  );
  return requested;
}
