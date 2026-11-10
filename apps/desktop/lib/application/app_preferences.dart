import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../platform/composition.dart';
import '../platform/contracts.dart';
import '../platform/preference_storage.dart';
import '../preferences_dialog.dart';
import '../src/rust/api.dart' show BridgeSafeSavePolicy;

final appPreferencesProvider =
    NotifierProvider<AppPreferencesController, AppPreferences>(
      AppPreferencesController.new,
    );

class AppPreferencesController extends Notifier<AppPreferences> {
  bool disposed = false;
  int revision = 0;
  late final Future<Object?> _loadFailure;

  @override
  AppPreferences build() {
    ref.onDispose(() => disposed = true);
    _loadFailure = Future<Object?>.microtask(_load);
    return const AppPreferences();
  }

  PreferenceStorage get _storage =>
      ref.read(platformServicesProvider).requirePreferenceStorage();

  Future<Object?> _load() async {
    if (disposed) return null;
    final started = revision;
    try {
      final value = AppPreferences.decodeStored(await ref.read(platformServicesProvider).requirePreferenceReader().read());
      if (!disposed && started == revision) state = value;
      return null;
    } on Exception {
      return PlatformException(
        code: 'preferences',
        message: '无法读取应用设置，请重新打开应用。',
      );
    } on UnimplementedError catch (error) {
      return error;
    }
  }

  Future<void> ensureLoaded() async {
    final failure = await _loadFailure;
    // A pushed snapshot can replace stale data, but cannot supply storage.
    if (failure is UnimplementedError) throw failure;
    if (failure != null && revision == 0) throw failure;
  }

  Future<bool> restoreRecentOnStartup() async {
    try {
      await ensureLoaded();
    } on PlatformException catch (failure) {
      throw PlatformFailure(
        failure.code,
        failure.message ?? '无法读取应用设置，请重新打开应用。',
      );
    }
    return !disposed && state.restoreRecentVault;
  }

  Future<int> readClipboardLifetime() async {
    await ensureLoaded();
    return state.clipboardSeconds;
  }

  Future<BridgeSafeSavePolicy> readSavePolicy() async {
    await ensureLoaded();
    return BridgeSafeSavePolicy(
      automaticEnabled: state.backupEnabled,
      retentionLimit: state.backupLimit,
    );
  }

  void acceptPlatformUpdate(Object? snapshot) {
    if (disposed) return;
    final value = AppPreferences.parseSnapshot(snapshot);
    if (value == null) {
      throw PlatformException(code: 'invalid_preferences_snapshot');
    }
    revision++;
    state = value;
  }

  Future<AppPreferences> save(AppPreferences value) async {
    await ensureLoaded();
    final port = _storage;
    final started = ++revision;
    final navigation = ref.read(platformServicesProvider).documentEntryMetadata;
    if (value.restoreNavigation && !state.restoreNavigation) {
      await navigation?.clearNavigation();
    }
    final saved = await AppPreferences.confirmSave(
      value,
      isCurrent: () => !disposed && started == revision,
      write: () => port.write(value.toMap()),
      readBack: port.read,
    );
    if (!disposed && started == revision) {
      state = saved;
      if (saved.clearSavedNavigation) await navigation?.clearNavigation();
    }
    return saved;
  }
}

Future<void> runAppPreferences({
  required BuildContext context,
  required WidgetRef ref,
  required bool Function() isCurrent,
  required bool Function() canOpenInline,
  required ValueChanged<bool> onOpenChanged,
  ValueChanged<BuildContext>? onDialogOpened,
}) async {
  final services = ref.read(platformServicesProvider);
  if (!isCurrent()) return;
  if (services.settingsPresentation.openWindow case final open?) {
    await open();
    return;
  }
  if (!canOpenInline()) return;
  services.requirePreferenceStorage();

  onOpenChanged(true);
  try {
    final preferences = ref.read(appPreferencesProvider.notifier);
    await preferences.ensureLoaded();
    if (!context.mounted || !isCurrent()) return;
    await showPreferencesAutosaveDialog(
      context: context,
      initial: ref.read(appPreferencesProvider),
      save: preferences.save,
      backupLocationAccess: services.backupLocationAccess,
      onDialogOpened: onDialogOpened,
    );
  } finally {
    onOpenChanged(false);
  }
}
