import 'app_preferences.dart';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../bridge_bootstrap.dart';
import '../save_conflict_dialog.dart';
import 'document_vaults.dart';
import 'vault_entry_page.dart';
import 'window_session.dart';
import 'vault_window_scope.dart';
import '../platform/composition.dart';
import '../platform/contracts.dart';

/// Shared entry routing by declared capability, never by operating system.
class AppEntry extends ConsumerWidget {
  const AppEntry({
    super.key,
    required this.buildWindow,
  });
  final Widget Function(VaultEntryPresentation?) buildWindow;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final services = ref.watch(platformServicesProvider);
    final files = services.documentFiles;
    if (!services.supports(PlatformCapability.coreRuntime)) {
      // TODO: Add runtime and platform services when bringing up a new host.
      throw UnimplementedError(
        'Keelune core runtime is not implemented for this host',
      );
    }
    final runtime = ref.watch(sharedCoreRuntimeProvider);
    return BridgeBootstrap(
      key: ObjectKey(runtime),
      initialize: runtime.initialize,
      child: VaultWindowScope(
        child: files == null
          ? buildWindow(null)
          : Consumer(
              builder: (context, windowRef, _) => VaultEntryPage(
                buildWindow: buildWindow,
                canCreate: services.vaultCreationAccess != null,
                createUseCase: () => DocumentVaults.forWindow(
                  files: files,
                  services: services,
                  runtime: runtime,
                  windowSession: windowRef.read(windowSessionProvider),
                  onSaveConflict: (isCurrent) async {
                    final confirmed = await confirmSaveConflictExit(
                      context,
                      isCurrent: isCurrent,
                      sessionChanges: windowRef.read(windowSessionProvider),
                    );
                    if (!confirmed || !isCurrent()) return;
                    final window = services.workspaceWindow;
                    if (window == null) {
                      // TODO: Supply application termination on document hosts.
                      throw UnimplementedError('Application exit is not configured for this host');
                    }
                    await window.requestQuit();
                  },
                  preferences: () => ref.read(appPreferencesProvider),
                  readSavePolicy: ref.read(appPreferencesProvider.notifier).readSavePolicy,
                  restoreRecentOnStartup: () => ref
                      .read(appPreferencesProvider.notifier)
                      .restoreRecentOnStartup(),
                ),
              ),
            ),
      ),
    );
  }
}
