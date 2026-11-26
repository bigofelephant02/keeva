import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../platform/composition.dart';
import '../platform/contracts.dart';
import '../platform/preference_storage.dart';
import '../preferences_dialog.dart';
import '../src/rust/api.dart'
    show BridgePreferenceWriteIdentity, BridgeSafeSavePolicy;

final appPreferencesProvider =
    NotifierProvider<AppPreferencesController, AppPreferences>(
      AppPreferencesController.new,
    );

class AppPreferencesController extends Notifier<AppPreferences> {
  bool disposed = false;
  int revision = 0;
  late final Future<Object?> _loadFailure;
  bool _startupConfirmed = true;
  final _policyChanges = _PolicyChanges();
  Listenable get policyChanges => _policyChanges;

  @override
  AppPreferences build() {
    ref.onDispose(() {
      disposed = true;
      _policyChanges.dispose();
    });
    _loadFailure = Future<Object?>.microtask(_load);
    return const AppPreferences();
  }

  PreferenceStorage get _storage =>
      ref.read(platformServicesProvider).requirePreferenceStorage();

  Future<Object?> _load() async {
    if (disposed) return null;
    final started = revision;
    try {
      final storage = ref
          .read(platformServicesProvider)
          .requirePreferenceReader();
      final ({Map<String, dynamic> value, bool confirmed}) snapshot;
      if (storage is RustPreferenceStorage) {
        await ref.read(sharedCoreRuntimeProvider).initialize();
        snapshot = await storage.readSnapshot();
      } else {
        snapshot = (value: await storage.read(), confirmed: true);
      }
      final value = AppPreferences.decodeStored(snapshot.value);
      if (!disposed && started == revision) {
        _startupConfirmed = snapshot.confirmed;
        state = value;
      }
      return null;
    } on UnimplementedError catch (error) {
      return error;
    } catch (_) {
      return PlatformException(
        code: 'preferences',
        message: '无法读取应用设置，请重新打开应用。',
      );
    }
  }

  Future<void> ensureLoaded() async {
    final failure = await _loadFailure;
    if (failure is UnimplementedError) throw failure;
    if (failure != null) throw failure;
  }

  Future<bool> restoreRecentOnStartup({VoidCallback? onUnconfirmed}) async {
    try {
      await ensureLoaded();
    } on PlatformException catch (failure) {
      throw PlatformFailure(
        failure.code,
        failure.message ?? '无法读取应用设置，请重新打开应用。',
      );
    }
    if (disposed) return false;
    if (!_startupConfirmed) onUnconfirmed?.call();
    return state.restoreRecentVault;
  }

  Future<int> readClipboardLifetime() async {
    await ensureLoaded();
    final storage = ref
        .read(platformServicesProvider)
        .requirePreferenceReader();
    return AppPreferences.decodeStored(await storage.read()).clipboardSeconds;
  }

  Future<BridgeSafeSavePolicy> readSavePolicy() async {
    await ensureLoaded();
    return _storage.readSavePolicy();
  }

  Future<int> idleLockRemainingMs(int elapsedMs) =>
      _storage.idleLockRemainingMs(elapsedMs);

  Future<AppPreferences> save(
    AppPreferences value, {
    BridgePreferenceWriteIdentity? settings,
  }) async {
    await ensureLoaded();
    final port = _storage;
    final started = ++revision;
    final receipt = await port.write(
      value.toMap(),
      settings: settings,
      onCommitted: () {
        if (!disposed) _policyChanges.notify();
      },
    );
    final saved = AppPreferences.decodeStored(receipt);
    if (!disposed && started == revision) {
      _startupConfirmed = true;
      state = saved;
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
    await ref.read(appPreferencesProvider.notifier).ensureLoaded();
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

class _PolicyChanges extends ChangeNotifier {
  void notify() => notifyListeners();
}
