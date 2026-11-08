import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../platform/composition.dart';
import '../preferences_dialog.dart';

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
