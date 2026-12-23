import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../platform/platform_channel.dart';
import '../src/rust/api/close.dart';
import 'close_flow.dart';
import 'effect_host.dart';

void attachMainCloseHandler({
  required EffectHost host,
  required PlatformChannel platform,
  required GlobalKey<NavigatorState> navigator,
  required bool Function() canRequestClose,
  required bool Function() hasUnsubmittedInput,
  Future<bool> Function(Future<bool> Function() request)? runCloseRequest,
  bool Function({required String requestId})? isRequestActive,
}) {
  platform.setCloseHandler(
    onRequestClose: (id, scope) async {
      final target = switch (scope) {
        'window' => CloseScopeView.window,
        'process' => CloseScopeView.process,
        'secondaryWindow' => CloseScopeView.secondaryWindow,
        _ => null,
      };
      if (target == null) return false;
      Future<bool> run() => handleCloseRequest(
        host,
        navigator,
        id,
        target,
        canRequestClose: canRequestClose,
        hasUnsubmittedInput: hasUnsubmittedInput,
        isRequestActive: isRequestActive,
        onBeforePrompt: platform.activateWindow,
      );
      return runCloseRequest != null ? runCloseRequest(run) : run();
    },
    onWindowWillClose: (_) async {
      // Unmount synchronously so widgets/controllers release subscriptions before engine shutdown.
      final binding = WidgetsBinding.instance;
      final root = binding.rootElement;
      if (root != null) {
        binding.attachToBuildOwner(const RootWidget());
        root.owner!
          ..buildScope(root)
          ..finalizeTree();
      }
      await host.drain();
      host.dispose();
      return true;
    },
  );
}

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
    onRequestClose: (id, scope) async {
      if (scope != 'window' && scope != 'secondaryWindow') return false;
      Future<bool> run() => handleCloseRequest(
        host,
        navigator,
        id,
        CloseScopeView.secondaryWindow,
        canRequestClose: canRequestClose,
        hasUnsubmittedInput: hasUnsubmittedInput,
        isRequestActive: isRequestActive,
      );
      return runCloseRequest != null ? runCloseRequest(run) : run();
    },
    onWindowWillClose: (_) async {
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
      return true;
    },
  );
}
