import 'app_preferences.dart';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:keeplune_ui/keeplune_ui.dart';

import '../bridge_bootstrap.dart';
import 'document_vaults.dart';
import 'vault_entry_page.dart';
import 'window_session.dart';
import 'window_navigation.dart';
import '../platform/composition.dart';
import '../platform/contracts.dart';
import '../platform/content_actions.dart';
import '../platform/safe_write_access.dart';
import '../src/rust/api.dart' show BridgeSafeSavePolicy;
import '../welcome_page.dart';
import '../adaptive_page_surface.dart';

/// Shared entry routing by declared capability, never by operating system.
/// The welcome page for unsupported builds never initializes the runtime.
class AppEntry extends ConsumerWidget {
  const AppEntry({
    super.key,
    required this.readyWorkspace,
    this.clipboard,
  });
  final Widget readyWorkspace;
  final SensitiveClipboard? clipboard;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final services = ref.watch(platformServicesProvider);
    DocumentSafeWriteAccess Function(int)? bindSaveAccess(
      DocumentSaveAccessFactory? factory,
    ) {
      if (factory == null) return null;
      return (writer) => factory(writer, () {
        final current = ref.read(appPreferencesProvider);
        return BridgeSafeSavePolicy(
          automaticEnabled: current.backupEnabled,
          retentionLimit: current.backupLimit,
        );
      });
    }

    final files = services.documentFiles;
    if (services.supports(PlatformCapability.coreRuntime)) {
      final runtime = ref.watch(sharedCoreRuntimeProvider);
      return BridgeBootstrap(
        key: ObjectKey(runtime),
        initialize: runtime.initialize,
        child: ProviderScope(
          overrides: [
            windowSessionProvider.overrideWith((_) => WindowSessionController()),
            windowNavigationProvider.overrideWith(WindowNavigationController.new),
          ],
          child: files == null
            ? readyWorkspace
            : Consumer(
                builder: (context, windowRef, _) => VaultEntryPage(
                  systemLockEvents: services.systemLockEvents,
                  windowNavigation: windowRef.read(windowNavigationProvider.notifier),
                  useMetaForShortcuts: services.useMetaForShortcuts,
                  canCreate: services.supports(PlatformCapability.documentCreation),
                  createUseCase: () => DocumentVaults(
                    files,
                    runtime,
                    windowSession: windowRef.read(windowSessionProvider),
                    clipboard: clipboard ?? services.clipboard,
                    entryMetadataDirectory: services.entryMetadataDirectory,
                    websiteLauncher: services.websiteLauncher,
                    attachmentExportAccess: services.attachmentExportAccess,
                    creationAccess: services.vaultCreationAccess,
                    recoverySaveAccess: bindSaveAccess(
                      services.documentRecoverySaveAccess,
                    ),
                    editingSaveAccess: bindSaveAccess(services.documentEditingSaveAccess),
                    backupReadAccess: services.documentBackupReadAccess,
                    preferences: () => ref.read(appPreferencesProvider),
                    restoreRecentOnStartup: () => ref
                        .read(appPreferencesProvider.notifier)
                        .restoreRecentOnStartup(),
                  ),
                ),
              ),
        ),
      );
    }

    return AdaptivePageSurface(
      color: KDesign(
        profile: KProfile.desktop,
        brightness: Theme.of(context).brightness,
      ).surface,
      child: WelcomePage(
        onOpen: () => unavailable(context),
        onCreate: () => unavailable(context),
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
