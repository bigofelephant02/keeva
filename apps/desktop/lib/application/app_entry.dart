import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../bridge_bootstrap.dart';
import '../platform/composition.dart';
import 'vault_window_scope.dart';

/// Initializes the Rust runtime before mounting the shared vault window.
class AppEntry extends ConsumerWidget {
  const AppEntry({
    super.key,
    required this.buildWindow,
  });
  final Widget Function() buildWindow;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final services = ref.watch(platformServicesProvider);
    try {
      services.requireVaultFiles();
      services.requireCoreRuntime();
    } on UnimplementedError catch (error) {
      return BridgeBootstrap(
        key: ObjectKey(services),
        initialize: () async => throw error,
        child: const SizedBox.shrink(),
      );
    }
    final runtime = ref.watch(sharedCoreRuntimeProvider);
    return BridgeBootstrap(
      key: ObjectKey(runtime),
      initialize: runtime.initialize,
      window: services.windowForPresentation,
      child: VaultWindowScope(child: buildWindow()),
    );
  }
}
