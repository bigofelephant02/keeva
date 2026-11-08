import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:keeplune_ui/keeplune_ui.dart';

/// Product density follows the same width boundary as the workspace panes.
KProfile keeluneProfile(BuildContext context) {
  final media = MediaQuery.maybeOf(context);
  if (media == null) return KProfile.desktop;
  final width = media.size.width - media.padding.horizontal;
  return width < KLayout.medium ? KProfile.compact : KProfile.desktop;
}

/// Common application frame for startup, vault access and workspace routes.
class KeeluneAppShell extends StatelessWidget {
  const KeeluneAppShell({
    super.key,
    required this.home,
    this.themeMode = ThemeMode.system,
  });

  final Widget home;
  final ThemeMode themeMode;

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Keelune · 月匣',
    scrollBehavior: const KeepluneScrollBehavior(),
    themeMode: themeMode,
    debugShowCheckedModeBanner: false,
    localizationsDelegates: GlobalMaterialLocalizations.delegates,
    supportedLocales: const [Locale('zh', 'CN'), Locale('en')],
    locale: const Locale('zh', 'CN'),
    theme: KeepluneTheme.create(Brightness.light),
    darkTheme: KeepluneTheme.create(Brightness.dark),
    highContrastTheme: KeepluneTheme.create(
      Brightness.light,
      highContrast: true,
    ),
    highContrastDarkTheme: KeepluneTheme.create(
      Brightness.dark,
      highContrast: true,
    ),
    builder: (context, child) {
      final host = Theme.of(context);
      return Theme(
        data: KeepluneTheme.create(
          host.brightness,
          highContrast: MediaQuery.highContrastOf(context),
          platform: host.platform,
          profile: keeluneProfile(context),
        ),
        child: child!,
      );
    },
    home: home,
  );
}

/// Product theme; native accent preferences do not replace the brand palette.
abstract final class KeepluneTheme {
  static const spacing = (xs: 4.0, sm: 8.0, md: 12.0, lg: 16.0, xl: 24.0);
  static const fallbackAccent = Color(0xFF4F5BD5);

  static ThemeData workspace(BuildContext context) => create(
    Theme.of(context).brightness,
    highContrast: MediaQuery.highContrastOf(context),
    colorway: KColorway.slateDraft,
    platform: Theme.of(context).platform,
    profile: keeluneProfile(context),
  );

  static ThemeData create(
    Brightness brightness, {
    Color accent = fallbackAccent,
    bool highContrast = false,
    KColorway colorway = KColorway.slateDraft,
    TargetPlatform? platform,
    KProfile profile = KProfile.desktop,
  }) {
    final hostPlatform = platform ?? defaultTargetPlatform;
    final d = KDesign(
      profile: profile,
      typographyPlatform: hostPlatform,
      brightness: brightness,
      highContrast: highContrast,
      colorway: colorway,
    );
    final base = d.theme();
    final shape = RoundedSuperellipseBorder(
      borderRadius: BorderRadius.circular(KRadius.controlFor(d.profile)),
    );
    final button = ButtonStyle(
      minimumSize: WidgetStatePropertyAll(Size(64, d.metrics.target)),
      padding: WidgetStatePropertyAll(d.metrics.buttonPadding),
      textStyle: WidgetStatePropertyAll(d.typography.control),
      visualDensity: VisualDensity.standard,
      shape: WidgetStatePropertyAll(shape),
    );
    return base.copyWith(
      platform: hostPlatform,
      colorScheme: base.colorScheme.copyWith(
        surfaceContainer: d.navigation,
        surfaceContainerLow: d.background,
        surfaceContainerHigh: d.navigation,
      ),
      listTileTheme: ListTileThemeData(
        dense: false,
        minTileHeight: d.metrics.rowHeight,
        minLeadingWidth: 20,
        horizontalTitleGap: 12,
        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
        titleTextStyle: (colorway == KColorway.slateDraft
                ? d.typography.workspaceNavigation
                : d.typography.body)
            .copyWith(color: d.text),
        subtitleTextStyle: d.typography.caption.copyWith(color: d.secondary),
        iconColor: d.secondary,
        selectedColor: d.onSelection,
        selectedTileColor: d.selection,
        shape: RoundedSuperellipseBorder(
          borderRadius: BorderRadius.circular(KRadius.rowFor(d.profile)),
        ),
      ),
      iconButtonTheme: IconButtonThemeData(
        style: ButtonStyle(
          minimumSize: WidgetStatePropertyAll(Size.square(d.metrics.target)),
          iconSize: WidgetStatePropertyAll(d.metrics.icon),
          foregroundColor: WidgetStateProperty.resolveWith(
            (states) => states.contains(WidgetState.disabled)
                ? d.disabled
                : d.secondary,
          ),
          shape: WidgetStatePropertyAll(shape),
        ),
      ),
      textButtonTheme: TextButtonThemeData(style: button),
      outlinedButtonTheme: OutlinedButtonThemeData(style: button),
      filledButtonTheme: FilledButtonThemeData(style: button),
      appBarTheme: AppBarTheme(
        backgroundColor: d.surface,
        foregroundColor: d.text,
        elevation: 0,
        titleTextStyle: d.typography.section.copyWith(color: d.text),
      ),
    );
  }
}

/// The workspace uses a flat thumb in wide layouts.
class KeepluneScrollBehavior extends MaterialScrollBehavior {
  const KeepluneScrollBehavior();

  @override
  Widget buildScrollbar(BuildContext context, Widget child, ScrollableDetails details) {
    if (axisDirectionToAxis(details.direction) != Axis.vertical ||
        keeluneProfile(context).touch) {
      return child;
    }
    return RawScrollbar(
      controller: details.controller,
      thickness: 4,
      radius: const Radius.circular(2),
      crossAxisMargin: 4,
      thumbColor: Theme.of(context).colorScheme.onSurfaceVariant.withValues(alpha: .5),
      child: child,
    );
  }
}
