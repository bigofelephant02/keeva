import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../host/effect_host.dart';
import '../platform/android_fill_bridge.dart';
import '../src/rust/api/access.dart';
import '../src/rust/api/vault.dart';
import '../theme/theme.dart';
import '../ui/ui.dart';
import 'access_feedback.dart';
import 'app_settings_appearance.dart';
import 'app_settings_coordinator.dart';
import 'app_settings_detail_pane.dart';
import 'app_settings_navigation.dart';
import 'autofill_settings.dart';
import 'diagnostics_settings.dart';
import 'shared/core_labels.dart';
import 'workspace_library_settings.dart';

export 'app_settings_appearance.dart';
export 'app_settings_detail_pane.dart' show SettingsNote;

const kIdleOptions = {
  IdleTimeoutView.oneMinute: '1 分钟',
  IdleTimeoutView.fiveMinutes: '5 分钟',
  IdleTimeoutView.fifteenMinutes: '15 分钟',
  IdleTimeoutView.thirtyMinutes: '30 分钟',
};

const kClipboardOptions = {
  ClipboardTimeoutView.fifteenSeconds: '15 秒后',
  ClipboardTimeoutView.thirtySeconds: '30 秒后',
  ClipboardTimeoutView.oneMinute: '1 分钟后',
};

class SecuritySettingsSection extends StatelessWidget {
  const SecuritySettingsSection({
    super.key,
    required this.projection,
    required this.access,
    required this.quickUnlockBusy,
    required this.preferencesBusy,
    required this.onToggleQuickUnlock,
    required this.onIdleTimeout,
    required this.onLockOnScreenSleep,
    required this.onClipboardTimeout,
  });

  final SettingsProjectionView projection;
  final AccessView access;
  final bool quickUnlockBusy;
  final bool preferencesBusy;
  final ValueChanged<bool> onToggleQuickUnlock;
  final ValueChanged<IdleTimeoutView> onIdleTimeout;
  final ValueChanged<bool> onLockOnScreenSleep;
  final ValueChanged<ClipboardTimeoutView> onClipboardTimeout;

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    final gap = SizedBox(height: ui.touch ? KSpace.xl : KSpace.lg);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SettingsSection(
          title: '快速解锁',
          child: SettingsRows(
            children: [
              QuickUnlockSettingRow(
                projection: projection,
                access: access,
                busy: quickUnlockBusy,
                onToggle: onToggleQuickUnlock,
              ),
            ],
          ),
        ),
        gap,
        SettingsSection(
          title: '自动锁定',
          child: SettingsRows(
            children: [
              IdleTimeoutSettingRow(
                value: projection.idleTimeout,
                busy: preferencesBusy,
                onChanged: onIdleTimeout,
              ),
              LockOnScreenSleepSettingRow(
                value: projection.lockOnScreenSleep,
                busy: preferencesBusy,
                onChanged: onLockOnScreenSleep,
              ),
            ],
          ),
        ),
        gap,
        SettingsSection(
          title: '剪贴板',
          child: SettingsRows(
            children: [
              ClipboardTimeoutSettingRow(
                value: projection.clipboardTimeout,
                busy: preferencesBusy,
                onChanged: onClipboardTimeout,
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class AdvancedSettingsSection extends StatelessWidget {
  const AdvancedSettingsSection({
    super.key,
    required this.host,
    required this.projection,
    required this.busy,
    required this.onOpenDropboxAppKey,
    required this.onApplicationBusyChanged,
  });

  final EffectHost host;
  final SettingsProjectionView projection;
  final bool busy;
  final VoidCallback onOpenDropboxAppKey;
  final ValueChanged<bool> onApplicationBusyChanged;

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        DiagnosticsSettings(
          host: host,
          onBusyChanged: onApplicationBusyChanged,
        ),
        SizedBox(height: ui.touch ? KSpace.xl : KSpace.lg),
        DropboxAppKeySettingsSection(
          projection: projection,
          busy: busy,
          onOpenDropboxAppKey: onOpenDropboxAppKey,
        ),
      ],
    );
  }
}

class QuickUnlockSettingRow extends StatelessWidget {
  const QuickUnlockSettingRow({
    super.key,
    required this.projection,
    required this.access,
    required this.busy,
    required this.onToggle,
  });

  final SettingsProjectionView projection;
  final AccessView access;
  final bool busy;
  final ValueChanged<bool> onToggle;

  @override
  Widget build(BuildContext context) {
    final target = access.target;
    final unlocked = access.phase == AccessPhase.unlocked;
    final method = biometricName(access.biometric);
    final loading = access.phase == AccessPhase.restoring;
    final configured = projection.quickUnlockConfigured;
    if (target == null) {
      final note = loading
          ? '正在检查快速解锁。'
          : method == null
          ? '此设备不能使用快速解锁。'
          : '请打开并解锁密码库。';
      return SettingsNote(note, key: const Key('quick-unlock-none'));
    }
    if (!configured && (loading || method == null)) {
      return SettingsNote(
        loading ? '正在检查快速解锁。' : '此设备不能使用快速解锁。',
        key: const Key('quick-unlock-unavailable'),
      );
    }
    final canToggle = !busy && projection.canToggleQuickUnlock;
    final name = fallbackVaultName(target.displayName, target.fileName);
    final subtitle = busy
        ? '正在更新…'
        : !configured && !unlocked
        ? '请先用主密码解锁「$name」。'
        : name;
    return KSwitchRow(
      key: const Key('quick-unlock-switch'),
      fill: Colors.transparent,
      title: quickUnlockSwitchTitle(access.biometric),
      subtitle: subtitle,
      value: configured,
      onChanged: canToggle ? onToggle : null,
    );
  }
}

class IdleTimeoutSettingRow extends StatelessWidget {
  const IdleTimeoutSettingRow({
    super.key,
    required this.value,
    required this.busy,
    required this.onChanged,
  });

  final IdleTimeoutView value;
  final bool busy;
  final ValueChanged<IdleTimeoutView> onChanged;

  @override
  Widget build(BuildContext context) => KSelectRow(
    key: const Key('settings-idle'),
    fill: Colors.transparent,
    title: '闲置后锁定',
    value: value,
    options: kIdleOptions,
    onChanged: (selected) {
      if (!busy) onChanged(selected);
    },
  );
}

class LockOnScreenSleepSettingRow extends StatelessWidget {
  const LockOnScreenSleepSettingRow({
    super.key,
    required this.value,
    required this.busy,
    required this.onChanged,
  });

  final bool value;
  final bool busy;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    return KSwitchRow(
      key: const Key('settings-lock-on-screen-sleep'),
      fill: Colors.transparent,
      title: ui.touch ? '锁屏时锁定' : '锁屏或睡眠时锁定',
      value: value,
      onChanged: busy ? null : onChanged,
    );
  }
}

class ClipboardTimeoutSettingRow extends StatelessWidget {
  const ClipboardTimeoutSettingRow({
    super.key,
    required this.value,
    required this.busy,
    required this.onChanged,
  });

  final ClipboardTimeoutView value;
  final bool busy;
  final ValueChanged<ClipboardTimeoutView> onChanged;

  @override
  Widget build(BuildContext context) => KSelectRow(
    key: const Key('settings-clipboard-time'),
    fill: Colors.transparent,
    title: '清除复制的敏感内容',
    value: value,
    options: kClipboardOptions,
    onChanged: (selected) {
      if (!busy) onChanged(selected);
    },
  );
}

List<Widget> buildSecuritySettingRows({
  required AppSettingsSnapshot snapshot,
  required AppSettingsCoordinator coordinator,
  required VoidCallback onFailure,
}) {
  final projection = snapshot.projection;
  return [
    QuickUnlockSettingRow(
      projection: projection,
      access: snapshot.access,
      busy: coordinator.isUpdatingQuickUnlock,
      onToggle: (on) => unawaited(coordinator.toggleQuickUnlock(on)),
    ),
    IdleTimeoutSettingRow(
      value: projection.idleTimeout,
      busy: coordinator.isSavingPreference,
      onChanged: (v) =>
          unawaited(coordinator.changeIdleTimeout(v, onFailure: onFailure)),
    ),
    LockOnScreenSleepSettingRow(
      value: projection.lockOnScreenSleep,
      busy: coordinator.isSavingPreference,
      onChanged: (v) => unawaited(
        coordinator.changeLockOnScreenSleep(v, onFailure: onFailure),
      ),
    ),
    ClipboardTimeoutSettingRow(
      value: projection.clipboardTimeout,
      busy: coordinator.isSavingPreference,
      onChanged: (v) => unawaited(
        coordinator.changeClipboardTimeout(v, onFailure: onFailure),
      ),
    ),
  ];
}

Widget buildPreferenceSettingsSection({
  required SettingsCategory category,
  required bool compact,
  required AppSettingsSnapshot snapshot,
  required AppSettingsCoordinator coordinator,
  required VoidCallback onFailure,
}) {
  final projection = snapshot.projection;
  return switch (category) {
    SettingsCategory.appearance => AppearanceSettingsSection(
      projection: projection,
      compact: compact,
      busy: coordinator.isSavingPreference,
      onColorStyle: (v) =>
          unawaited(coordinator.changeColorStyle(v, onFailure: onFailure)),
      onAppearanceMode: (v) =>
          unawaited(coordinator.changeAppearanceMode(v, onFailure: onFailure)),
      onSurfaceMaterial: (v) =>
          unawaited(coordinator.changeSurfaceMaterial(v, onFailure: onFailure)),
      onIconPack: (v) =>
          unawaited(coordinator.changeIconPack(v, onFailure: onFailure)),
    ),
    SettingsCategory.security => SecuritySettingsSection(
      projection: projection,
      access: snapshot.access,
      quickUnlockBusy: coordinator.isUpdatingQuickUnlock,
      preferencesBusy: coordinator.isSavingPreference,
      onToggleQuickUnlock: (v) => unawaited(coordinator.toggleQuickUnlock(v)),
      onIdleTimeout: (v) =>
          unawaited(coordinator.changeIdleTimeout(v, onFailure: onFailure)),
      onLockOnScreenSleep: (v) => unawaited(
        coordinator.changeLockOnScreenSleep(v, onFailure: onFailure),
      ),
      onClipboardTimeout: (v) => unawaited(
        coordinator.changeClipboardTimeout(v, onFailure: onFailure),
      ),
    ),
    _ => throw StateError('Expected a preference settings category'),
  };
}

/// Builds the active non-library detail pane content for [category].
Widget buildApplicationSettingsSection({
  required SettingsCategory category,
  required bool compact,
  required AppSettingsSnapshot snapshot,
  required AppSettingsCoordinator coordinator,
  required EffectHost host,
  required AndroidFillBridge androidBridge,
  required bool busy,
  required VoidCallback onPreferenceFailure,
  required VoidCallback onOpenDropboxAppKey,
  required ValueChanged<bool> onApplicationBusyChanged,
}) => switch (category) {
  SettingsCategory.appearance ||
  SettingsCategory.security => buildPreferenceSettingsSection(
    category: category,
    compact: compact,
    snapshot: snapshot,
    coordinator: coordinator,
    onFailure: onPreferenceFailure,
  ),
  SettingsCategory.autofill => AutofillSettings(
    host: host,
    onBusyChanged: onApplicationBusyChanged,
    androidBridge: androidBridge,
  ),
  SettingsCategory.advanced => AdvancedSettingsSection(
    host: host,
    projection: snapshot.projection,
    busy: busy,
    onOpenDropboxAppKey: onOpenDropboxAppKey,
    onApplicationBusyChanged: onApplicationBusyChanged,
  ),
  _ => throw StateError('Expected an application category'),
};

/// Builds the active library settings pane when a vault session is open.
Widget? buildLibrarySettingsPane({
  required GlobalKey<LibrarySettingsDetailState> libraryKey,
  required LibrarySettingsSection? section,
  required SettingsCategory selected,
  required bool compact,
  required bool showBack,
  required EdgeInsetsDirectional contentPadding,
  required AppSettingsSnapshot snapshot,
  required EffectHost host,
  required VoidCallback onRefresh,
  required VoidCallback onOpenCredentials,
  required ValueChanged<bool> onBusyChanged,
}) {
  final session = snapshot.session;
  final library = snapshot.library;
  final target = snapshot.access.target;
  if (section == null || session == null || library == null || target == null) {
    return null;
  }
  return Offstage(
    offstage: selected.section == null,
    child: ExcludeFocus(
      excluding: selected.section == null,
      child: LibrarySettingsDetail(
        compact: compact,
        contentPadding: contentPadding,
        key: libraryKey,
        session: session,
        settings: library,
        section: section,
        active: selected.section != null && (!compact || showBack),
        writable: snapshot.writable,
        saveBlock: snapshot.saveBlock,
        host: host,
        fileName: fallbackFileName(target.fileName),
        keyFileName: target.keyFileName,
        onRefresh: onRefresh,
        onOpenCredentials: onOpenCredentials,
        onBusyChanged: onBusyChanged,
      ),
    ),
  );
}
