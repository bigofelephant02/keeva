import 'app_preferences.dart';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:keeplune_ui/keeplune_ui.dart';

import '../bridge_bootstrap.dart';
import '../entry_theme.dart';
import 'document_vaults.dart';
import 'vault_entry_page.dart';
import 'window_session.dart';
import 'vault_window_scope.dart';
import '../platform/composition.dart';
import '../platform/contracts.dart';
import '../welcome_page.dart';
import '../adaptive_page_surface.dart';

/// Shared entry routing by declared capability, never by operating system.
/// The welcome page for unsupported builds never initializes the runtime.
class AppEntry extends ConsumerWidget {
  const AppEntry({
    super.key,
    required this.readyWorkspace,
    required this.buildWorkspace,
  });
  final Widget readyWorkspace;
  final UnlockedVaultBuilder buildWorkspace;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final services = ref.watch(platformServicesProvider);
    final files = services.documentFiles;
    if (services.supports(PlatformCapability.coreRuntime)) {
      final runtime = ref.watch(sharedCoreRuntimeProvider);
      return BridgeBootstrap(
        key: ObjectKey(runtime),
        initialize: runtime.initialize,
        child: VaultWindowScope(
          child: files == null
            ? readyWorkspace
            : Consumer(
                builder: (context, windowRef, _) => VaultEntryPage(
                  buildWorkspace: buildWorkspace,
                  systemLockEvents: services.systemLockEvents,
                  idleLockAfter: Duration(
                    minutes: windowRef.watch(appPreferencesProvider).idleMinutes,
                  ),
                  useMetaForShortcuts: services.useMetaForShortcuts,
                  canCreate: services.supports(PlatformCapability.documentCreation),
                  createUseCase: () => DocumentVaults.forWindow(
                    files: files,
                    services: services,
                    runtime: runtime,
                    windowSession: windowRef.read(windowSessionProvider),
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
      color: entryDesign(context).surface,
      child: WelcomePage(
        onOpen: () => unavailable(context),
        onCreate: () => unavailable(context),
      ),
    );
  }

  void unavailable(BuildContext context) {
    final d = entryDesign(context);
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
