import 'app_preferences.dart';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:keeplune_ui/keeplune_ui.dart';

import '../bridge_bootstrap.dart';
import '../keelune_theme.dart';
import 'document_vaults.dart';
import 'vault_entry_page.dart';
import '../platform/composition.dart';
import '../platform/contracts.dart';
import '../welcome_page.dart';
import '../adaptive_page_surface.dart';

/// Shared entry routing by declared capability, never by operating system.
/// Welcome rendering requires no database or native runtime initialization.
class AppEntry extends ConsumerWidget {
  const AppEntry({super.key, required this.readyApplication});
  final Widget readyApplication;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final services = ref.watch(platformServicesProvider);
    if (services.supports(PlatformCapability.coreRuntime) &&
        services.documentFiles == null) {
      return BridgeBootstrap(
        initialize: services.runtime.initialize,
        child: readyApplication,
      );
    }
    final preferences = ref.watch(appPreferencesProvider);
    return MaterialApp(
      title: 'Keelune · 月匣',
      scrollBehavior: const KeepluneScrollBehavior(),
      themeMode: preferences.themeMode,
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
      home: Builder(
        builder: (context) => services.documentFiles != null
            ? VaultEntryPage(
                systemLockEvents: services.systemLockEvents,
                canCreate: services.supports(PlatformCapability.documentCreation),
                createUseCase: () => DocumentVaults(
                  services.documentFiles!,
                  services.runtime,
                  clipboard: services.clipboard,
                  entryMetadataDirectory: services.entryMetadataDirectory,
                  websiteLauncher: services.websiteLauncher,
                  attachmentExportAccess: services.attachmentExportAccess,
                  creationAccess: services.vaultCreationAccess,
                  recoverySaveAccess: services.documentRecoverySaveAccess,
                  preferences: () => ref.read(appPreferencesProvider),
                  restoreRecentOnStartup: () => ref
                      .read(appPreferencesProvider.notifier)
                      .restoreRecentOnStartup(),
                ),
              )
            : AdaptivePageSurface(
                color: KDesign(
                  profile: KProfile.desktop,
                  brightness: Theme.of(context).brightness,
                ).surface,
                child: WelcomePage(
                  onOpen: () => unavailable(context),
                  onCreate: () => unavailable(context),
                ),
              ),
      ),
    );
  }

  void unavailable(BuildContext context) {
    final d = KDesign(
      profile: switch (Theme.of(context).platform) {
        TargetPlatform.iOS => KProfile.ios,
        TargetPlatform.android => KProfile.android,
        _ => KProfile.desktop,
      },
      brightness: Theme.of(context).brightness,
    );
    ScaffoldMessenger.of(context).hideCurrentSnackBar();
    ScaffoldMessenger.of(context).showSnackBar(
      KToast(
        content: Text(
          '此版本暂不支持密码库操作。',
          style: d.typography.body.copyWith(color: d.surface),
        ),
        backgroundColor: d.text,
        behavior: SnackBarBehavior.floating,
      ),
    );
  }
}
