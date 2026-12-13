import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../platform/platform_channel.dart';
import '../src/rust/api/access.dart' as access;
import '../src/rust/api/close.dart';
import 'close_coordinator.dart';
import 'close_flow.dart';
import 'effect_host.dart';

/// Wires main-window close negotiation, termination coordination, and teardown.
void attachMainCloseHandler({
  required EffectHost host,
  required PlatformChannel platform,
  required GlobalKey<NavigatorState> navigator,
  required bool Function() canRequestClose,
  required bool Function() hasUnsubmittedInput,
  Future<bool> Function(Future<bool> Function() request)? runCloseRequest,
  bool Function({required String requestId})? isRequestActive,
  Future<bool> Function(String id, String scope, String windowId)?
  onSecondaryRequest,
  Future<void> Function(String windowId, int? viewId)? onSecondaryWillClose,
}) {
  final coordinator = CloseCoordinator(
    platform: platform,
    host: host,
    isRequestActive: isRequestActive,
  );
  // Desktop window/process close negotiation; unused on Android.
  platform.setCloseHandler(
    'applicationWillTerminate',
    () async {
      coordinator.dispose();
      await host.run(access.shutdown());
      await host.drain();
      host.dispose();
    },
    onRequest: (id, scope) async {
      final target = switch (scope) {
        'window' => CloseScopeView.window,
        'process' => CloseScopeView.process,
        _ => null,
      };
      if (target == null) return false;
      Future<bool> run() => handleCloseRequest(
        host,
        navigator,
        platform,
        id,
        target,
        canRequestClose: canRequestClose,
        hasUnsubmittedInput: hasUnsubmittedInput,
        isRequestActive: isRequestActive,
      );
      return runCloseRequest != null ? runCloseRequest(run) : run();
    },
    onCoordinateTermination: coordinator.coordinate,
    onSecondaryRequest: onSecondaryRequest,
    onSecondaryWillClose: onSecondaryWillClose,
  );
}

/// Wires secondary settings-window close negotiation and synchronous teardown.
void attachSettingsCloseHandler({
  required EffectHost host,
  required PlatformChannel platform,
  required GlobalKey<NavigatorState> navigator,
  required StreamSubscription<String> argumentSubscription,
  required StreamController<String> arguments,
  required bool Function() canRequestClose,
  required bool Function() hasUnsubmittedInput,
  Future<bool> Function(Future<bool> Function() request)? runCloseRequest,
  bool Function({required String requestId})? isRequestActive,
}) {
  platform.setCloseHandler(
    'windowWillClose',
    () async {
      // 隐藏窗口可能不再绘制。同步拆卸，以便登记所有资源归还任务。
      final binding = WidgetsBinding.instance;
      final root = binding.rootElement;
      if (root != null) {
        binding.attachToBuildOwner(const RootWidget());
        root.owner!
          ..buildScope(root)
          ..finalizeTree();
      }
      await argumentSubscription.cancel();
      unawaited(arguments.close());
      await host.drain();
      host.dispose();
    },
    onRequest: (id, scope) async {
      if (scope != 'window' && scope != 'secondaryWindow') return false;
      Future<bool> run() => handleCloseRequest(
        host,
        navigator,
        platform,
        id,
        CloseScopeView.secondaryWindow,
        canRequestClose: canRequestClose,
        hasUnsubmittedInput: hasUnsubmittedInput,
        isRequestActive: isRequestActive,
      );
      return runCloseRequest != null ? runCloseRequest(run) : run();
    },
  );
}
