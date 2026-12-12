import 'dart:async';

import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/services.dart'
    show KeyDownEvent, MissingPluginException, PlatformException;
import 'package:material_ui/material_ui.dart';

import '../platform/platform_channel.dart';
import '../src/rust/api/vault.dart' as vault;
import '../theme/theme.dart';
import '../ui/ui.dart';
import 'effect_host.dart';

typedef KeeluneAppearance = ({
  KColorStyle style,
  ThemeMode mode,
  KSurfaceMaterial material,
  KIconPack pack,
});

KeeluneAppearance readAppearance(vault.AppSettingsView settings) => (
  style: switch (settings.colorStyle) {
    vault.ColorStyleView.ocean => KColorStyle.ocean,
    vault.ColorStyleView.violet => KColorStyle.violet,
    vault.ColorStyleView.emerald => KColorStyle.emerald,
    vault.ColorStyleView.terracotta => KColorStyle.terracotta,
    vault.ColorStyleView.amber => KColorStyle.amber,
    vault.ColorStyleView.berry => KColorStyle.berry,
  },
  material: switch (settings.surfaceMaterial) {
    vault.SurfaceMaterialView.liquid => KSurfaceMaterial.liquid,
    vault.SurfaceMaterialView.standard => KSurfaceMaterial.standard,
  },
  pack: switch (settings.iconPack) {
    vault.IconPackView.mingcute => KIconPack.mingcute,
    vault.IconPackView.solar => KIconPack.solar,
    vault.IconPackView.phosphor => KIconPack.phosphor,
    vault.IconPackView.hugeicons => KIconPack.hugeicons,
  },
  mode: switch (settings.appearanceMode) {
    vault.AppearanceModeView.system => ThemeMode.system,
    vault.AppearanceModeView.light => ThemeMode.light,
    vault.AppearanceModeView.dark => ThemeMode.dark,
  },
);

({ThemeData light, ThemeData dark}) buildKeeluneThemes({
  required KeeluneAppearance appearance,
  required bool highContrast,
  required TargetPlatform platform,
}) {
  final font = platformFontFamily(platform);
  final fontFallback = platformFontFallback(platform);
  ThemeData build(Brightness brightness) => keeluneTheme(
    brightness: brightness,
    highContrast: highContrast,
    style: appearance.style,
    surfaceMaterial: appearance.material,
    iconPack: appearance.pack,
    fontFamily: font,
    fontFamilyFallback: fontFallback,
    platform: platform,
  );
  return (light: build(Brightness.light), dark: build(Brightness.dark));
}

class WindowPresentationSpec {
  const WindowPresentationSpec({
    required this.title,
    required this.initialWidth,
    required this.initialHeight,
    required this.minWidth,
    required this.minHeight,
    required this.backgroundArgb,
  });

  factory WindowPresentationSpec.forWindow({
    required bool settingsWindow,
    required KColors colors,
  }) => settingsWindow
      ? WindowPresentationSpec(
          title: '设置',
          initialWidth: KWindow.settingsWidth,
          initialHeight: KWindow.settingsHeight,
          minWidth: KWindow.settingsMinWidth,
          minHeight: KWindow.settingsMinHeight,
          backgroundArgb: colors.container.toARGB32(),
        )
      : WindowPresentationSpec(
          title: 'Keelune',
          initialWidth: KWindow.width,
          initialHeight: KWindow.height,
          minWidth: KWindow.minWidth,
          minHeight: KWindow.minHeight,
          backgroundArgb: colors.container.toARGB32(),
        );

  final String title;
  final double initialWidth;
  final double initialHeight;
  final double minWidth;
  final double minHeight;
  final int backgroundArgb;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is WindowPresentationSpec &&
          title == other.title &&
          initialWidth == other.initialWidth &&
          initialHeight == other.initialHeight &&
          minWidth == other.minWidth &&
          minHeight == other.minHeight &&
          backgroundArgb == other.backgroundArgb;

  @override
  int get hashCode => Object.hash(
    title,
    initialWidth,
    initialHeight,
    minWidth,
    minHeight,
    backgroundArgb,
  );
}

/// Pushes deduplicated native desktop window title, size bounds, and canvas color.
class WindowPresentationSync {
  WindowPresentationSpec? _lastSpec;
  PlatformChannel? _lastPlatform;

  void sync({
    required PlatformChannel platform,
    required bool enabled,
    required bool settingsWindow,
    required KeeluneAppearance appearance,
    required Brightness platformBrightness,
    required bool highContrast,
  }) {
    if (!enabled) return;
    final effectiveBrightness = switch (appearance.mode) {
      ThemeMode.light => Brightness.light,
      ThemeMode.dark => Brightness.dark,
      ThemeMode.system => platformBrightness,
    };
    final colors = keeluneColors(
      brightness: effectiveBrightness,
      highContrast: highContrast,
      style: appearance.style,
    );
    final spec = WindowPresentationSpec.forWindow(
      settingsWindow: settingsWindow,
      colors: colors,
    );
    if (spec == _lastSpec && identical(platform, _lastPlatform)) return;
    _lastSpec = spec;
    _lastPlatform = platform;
    unawaited(_apply(platform, spec));
  }

  Future<void> _apply(
    PlatformChannel platform,
    WindowPresentationSpec spec,
  ) async {
    try {
      await platform.setWindowPresentation(
        title: spec.title,
        initialWidth: spec.initialWidth,
        initialHeight: spec.initialHeight,
        minWidth: spec.minWidth,
        minHeight: spec.minHeight,
        backgroundArgb: spec.backgroundArgb,
      );
    } on MissingPluginException {
      // Desktop hosts without window presentation support ignore safely.
    } on PlatformException {
      // Presentation channel errors do not block Flutter UI rendering.
    } on Object {
      // Ignore unexpected presentation failures.
    }
  }
}

/// Tracks platform window chrome insets with stale-probe suppression.
class WindowInsetsTracker {
  WindowInsetsTracker(this._onChanged);

  final ValueChanged<WindowInsets> _onChanged;
  StreamSubscription<WindowInsets>? _changes;
  WindowInsets _insets = WindowInsets.zero;
  var _generation = 0;

  WindowInsets get current => _insets;

  Future<void> sync(PlatformChannel platform) async {
    final gen = ++_generation;
    final probed = await platform.probeWindowInsets();
    if (gen != _generation || probed == null) return;
    _changes ??= platform.windowInsetsChanges().listen((next) {
      _generation++;
      if (next == _insets) return;
      _insets = next;
      _onChanged(next);
    });
    if (probed != _insets) {
      _insets = probed;
      _onChanged(probed);
    }
  }

  void dispose() {
    _generation++;
    _changes?.cancel();
  }
}

Widget buildAppWindowChrome({
  required EffectHost host,
  required PlatformChannel platform,
  required WindowInsets insets,
  required Widget child,
}) => Listener(
  onPointerDown: (_) => host.activity(),
  child: Focus(
    onKeyEvent: (_, event) {
      if (event is KeyDownEvent) host.activity();
      return KeyEventResult.ignored;
    },
    canRequestFocus: false,
    child: KWindowChrome.host(
      insets: insets,
      onStartWindowDrag: platform.startWindowDrag,
      onTitlebarDoubleClick: platform.performTitlebarDoubleClick,
      onWindowControl: defaultTargetPlatform == TargetPlatform.windows
          ? platform.performWindowControl
          : null,
      child: defaultTargetPlatform == TargetPlatform.macOS
          ? KSecureInputScope(
              setActive: platform.setSecureInputActive,
              child: KFocusVisibility(child: child),
            )
          : KFocusVisibility(child: child),
    ),
  ),
);
