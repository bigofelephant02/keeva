import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart'
    show ExternalLibrary;

import 'host/close_bindings.dart';
import 'host/effect_host.dart';
import 'host/multi_view_host.dart';
import 'host/window_presentation.dart';
import 'pages/app_settings.dart';
import 'pages/app_shell.dart';
import 'pages/app_shell_feedback.dart';
import 'pages/autofill_picker.dart';
import 'pages/shared/access_visuals.dart';
import 'platform/android_fill_bridge.dart';
import 'platform/platform_channel.dart';
import 'src/rust/api/access.dart' as access;
import 'src/rust/api/autofill.dart' as autofill;
import 'src/rust/api/vault.dart' as vault;
import 'src/rust/frb_generated.dart';
import 'theme/theme.dart';
import 'ui/ui.dart';

ExternalLibrary _rustLibrary() => Platform.isAndroid || Platform.isLinux
    ? ExternalLibrary.open('libkeeva_facade.so')
    : Platform.isWindows
    ? ExternalLibrary.open('keeva_facade.dll')
    : ExternalLibrary.process(iKnowHowToUseIt: true);

Future<void> main() async {
  final binding = WidgetsFlutterBinding.ensureInitialized();
  binding.deferFirstFrame();
  registerFontLicenses();
  try {
    const platform = PlatformChannel();
    final (_, support, _) = await (
      RustLib.init(externalLibrary: _rustLibrary()),
      platform.applicationSupportDirectory(),
      precacheBrandMark(),
    ).wait;
    final host = EffectHost(platform);
    final reply = await access.startAccess(supportDir: support);
    if (Platform.isWindows || Platform.isLinux) {
      final windows = MultiViewWindowRegistry(
        host: host,
        platform: platform,
        settingsBuilder: (entry) => KeevaApp.settings(
          key: entry.appKey,
          host: host,
          platform: entry.platform,
          navigatorKey: entry.navigator,
          settingsPageKey: entry.page,
          windowArguments: entry.arguments,
          initialArgument: entry.initialArgument,
        ),
      );
      runWidget(
        MultiViewAppHost(
          registry: windows,
          mainView: binding.platformDispatcher.implicitView!,
          mainApp: bindMainWindow(host, platform, windows: windows),
        ),
      );
    } else {
      runApp(bindMainWindow(host, platform));
    }
    unawaited(host.run(reply));
  } finally {
    binding.allowFirstFrame();
  }
}

KeevaApp bindMainWindow(
  EffectHost host,
  PlatformChannel platform, {
  MultiViewWindowRegistry? windows,
}) {
  final navigator = GlobalKey<NavigatorState>();
  final shell = GlobalKey<AppShellState>();
  attachMainCloseHandler(
    host: host,
    platform: platform,
    navigator: navigator,
    canRequestClose: () => shell.currentState?.canRequestClose ?? false,
    hasUnsubmittedInput: () => shell.currentState?.hasUnsubmittedInput ?? false,
    runCloseRequest: (request) =>
        shell.currentState?.runCloseRequest(request) ?? request(),
    onSecondaryRequest: windows?.requestClose,
    onSecondaryWillClose: windows == null
        ? null
        : (windowId, viewId) => windows.closeView(windowId, viewId: viewId),
  );
  return KeevaApp(
    host: host,
    platform: platform,
    navigatorKey: navigator,
    shellKey: shell,
    windows: windows,
  );
}

/// 应用设置窗口的 Dart 入口（macOS 第二个引擎）。
/// 与主窗口同进程，共用同一份静态链接的 Rust（同一个 Core 与会话）。
@pragma('vm:entry-point')
Future<void> settingsMain() async {
  WidgetsFlutterBinding.ensureInitialized();
  registerFontLicenses();
  await RustLib.init(externalLibrary: _rustLibrary());
  const platform = PlatformChannel();
  final host = EffectHost(platform, observeSystemEvents: false);
  runApp(bindSettingsWindow(host, platform));
}

KeevaApp bindSettingsWindow(EffectHost host, PlatformChannel platform) {
  final navigator = GlobalKey<NavigatorState>();
  final page = GlobalKey<AppSettingsPageState>();
  // The host can deliver the first argument before Flutter mounts the route.
  final arguments = StreamController<String>();
  final subscription = platform.windowArguments().listen(arguments.add);
  arguments.onCancel = subscription.cancel;
  attachSettingsCloseHandler(
    host: host,
    platform: platform,
    navigator: navigator,
    argumentSubscription: subscription,
    arguments: arguments,
    canRequestClose: () => page.currentState?.canRequestClose ?? false,
    hasUnsubmittedInput: () => page.currentState?.hasUnsubmittedInput ?? false,
    runCloseRequest: (request) =>
        page.currentState?.runCloseRequest(request) ?? request(),
  );
  return KeevaApp.settings(
    host: host,
    platform: platform,
    navigatorKey: navigator,
    settingsPageKey: page,
    windowArguments: arguments.stream,
  );
}

/// Android 系统自动填充入口（`AutofillActivity` 独立引擎）。
/// 复用同进程已初始化的 `Core` 与会话状态。
@pragma('vm:entry-point')
Future<void> autofillMain() async {
  final binding = WidgetsFlutterBinding.ensureInitialized();
  binding.deferFirstFrame();
  registerFontLicenses();
  try {
    const platform = PlatformChannel();
    final (_, support, _) = await (
      RustLib.init(externalLibrary: _rustLibrary()),
      platform.applicationSupportDirectory(),
      precacheBrandMark(),
    ).wait;
    final host = EffectHost(platform, observeSystemEvents: false);
    const bridge = AndroidFillBridge();
    final bound = bindAutofillApp(
      host: host,
      platform: platform,
      bridge: bridge,
    );
    final (reply, _) = await (
      access.startAccess(supportDir: support),
      bound.controller.reloadPendingRequest(),
    ).wait;
    runApp(bound.app);
    unawaited(host.run(reply));
  } finally {
    binding.allowFirstFrame();
  }
}

class _AutofillRouteTracker extends NavigatorObserver {
  final List<Route<dynamic>> _overlays = <Route<dynamic>>[];

  List<Route<dynamic>> get overlays => List.unmodifiable(_overlays);

  List<Route<dynamic>> overlaysSnapshotReversed() =>
      _overlays.reversed.toList(growable: false);

  void _track(Route<dynamic> route) {
    if (route.isFirst || _overlays.contains(route)) return;
    _overlays.add(route);
    if (route is TransitionRoute<dynamic>) {
      unawaited(route.completed.whenComplete(() => _untrack(route)));
    }
  }

  void _untrack(Route<dynamic> route) => _overlays.remove(route);

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      _track(route);

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    if (oldRoute != null) _untrack(oldRoute);
    if (newRoute != null) _track(newRoute);
  }

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      _untrack(route);
}

({KeevaApp app, AutofillBridgeController controller}) bindAutofillApp({
  required EffectHost host,
  required PlatformChannel platform,
  AndroidFillBridge bridge = const AndroidFillBridge(),
  PendingSystemFillRequest? initialRequest,
}) {
  final navigator = GlobalKey<NavigatorState>();
  final homeKey = GlobalKey();
  final routeTracker = _AutofillRouteTracker();
  final controller = AutofillBridgeController(
    bridge: bridge,
    onRefreshPlatform: platform.reattachEventStream,
    initialRequest: initialRequest,
    onParkCleanup: () async {
      final toastContext = homeKey.currentContext;
      if (toastContext != null &&
          toastContext.mounted &&
          Overlay.maybeOf(toastContext, rootOverlay: true) != null) {
        KStatusToast.dismiss(toastContext);
      }
      final nav = navigator.currentState;
      for (final route in routeTracker.overlaysSnapshotReversed()) {
        if (route.isFirst) continue;
        final routeNav = route.navigator;
        if (routeNav != null) routeNav.removeRoute(route);
      }
      if (routeTracker.overlays.isNotEmpty || (nav?.canPop() ?? false)) {
        return false;
      }
      try {
        await host.drain().timeout(const Duration(milliseconds: 150));
      } catch (_) {
        return false;
      }
      return true;
    },
  )..listen();
  return (
    app: KeevaApp.autofill(
      host: host,
      platform: platform,
      fillBridge: bridge,
      fillController: controller,
      navigatorKey: navigator,
      autofillHomeKey: homeKey,
      navigatorObservers: <NavigatorObserver>[routeTracker],
    ),
    controller: controller,
  );
}

class KeevaApp extends StatefulWidget {
  const KeevaApp({
    super.key,
    required this.host,
    required this.platform,
    this.navigatorKey,
    this.shellKey,
    this.windows,
  }) : settingsWindow = false,
       initialArgument = null,
       windowArguments = null,
       settingsPageKey = null,
       fillBridge = null,
       fillController = null,
       autofillHomeKey = null,
       navigatorObservers = const [];
  const KeevaApp.settings({
    super.key,
    required this.host,
    required this.platform,
    this.navigatorKey,
    this.settingsPageKey,
    this.windowArguments,
    this.initialArgument,
  }) : settingsWindow = true,
       windows = null,
       shellKey = null,
       fillBridge = null,
       fillController = null,
       autofillHomeKey = null,
       navigatorObservers = const [];
  const KeevaApp.autofill({
    super.key,
    required this.host,
    required this.platform,
    required AndroidFillBridge this.fillBridge,
    required AutofillBridgeController this.fillController,
    this.navigatorKey,
    this.autofillHomeKey,
    this.navigatorObservers = const [],
  }) : settingsWindow = false,
       initialArgument = null,
       windows = null,
       windowArguments = null,
       settingsPageKey = null,
       shellKey = null;

  final EffectHost host;
  final PlatformChannel platform;
  final GlobalKey<AppSettingsPageState>? settingsPageKey;
  final bool settingsWindow;
  final Stream<String>? windowArguments;
  final String? initialArgument;
  final MultiViewWindowRegistry? windows;
  final GlobalKey<AppShellState>? shellKey;
  final GlobalKey<NavigatorState>? navigatorKey;
  final AndroidFillBridge? fillBridge;
  final AutofillBridgeController? fillController;
  final GlobalKey? autofillHomeKey;
  final List<NavigatorObserver> navigatorObservers;

  @override
  State<KeevaApp> createState() => _KeevaAppState();
}

class _KeevaAppState extends State<KeevaApp> with WidgetsBindingObserver {
  late final StreamSubscription<void> _changes;
  late final AppLifecycleListener _lifecycle;
  late final _insets = WindowInsetsTracker((_) {
    if (mounted) setState(() {});
  });
  final _presentation = WindowPresentationSync();
  final _mainRoutes = ShellRouteTracker();
  var _prefs = vault.settingsProjection();
  late var _appearance = readAppearance(_prefs);

  void _sync() {
    if (!mounted) return;
    final prefs = vault.settingsProjection();
    final next = readAppearance(prefs);
    final updateTimers =
        prefs.idleTimeout != _prefs.idleTimeout ||
        prefs.clipboardTimeout != _prefs.clipboardTimeout;
    _prefs = prefs;
    if (next != _appearance) {
      setState(() => _appearance = next);
      if (!widget.settingsWindow &&
          supportsBrowserAutofill(defaultTargetPlatform)) {
        unawaited(widget.host.run(autofill.autofillSyncAppearance()));
      }
    }
    if (updateTimers && !widget.settingsWindow) {
      unawaited(widget.host.run(vault.rescheduleSettingsTimers()));
    }
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _lifecycle = AppLifecycleListener(
      onResume: () {
        _sync();
        unawaited(_insets.sync(widget.platform));
      },
      onShow: () {
        _sync();
        unawaited(_insets.sync(widget.platform));
      },
    );
    _changes = widget.host.changes.listen((_) => _sync());
    unawaited(_insets.sync(widget.platform));
  }

  @override
  void didChangePlatformBrightness() {
    if (mounted) setState(() {});
  }

  @override
  void didChangeAccessibilityFeatures() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _changes.cancel();
    _insets.dispose();
    _lifecycle.dispose();
    if (widget.fillBridge != null) {
      widget.fillController?.dispose();
      unawaited(widget.host.drain().whenComplete(widget.host.dispose));
    }
    super.dispose();
  }

  Widget _home() {
    if (widget.fillController case final c?) {
      return ListenableBuilder(
        key: widget.autofillHomeKey,
        listenable: c,
        builder: (_, _) => c.request == null
            ? const SizedBox.shrink()
            : AutofillFlowPage(
                key: c.requestKey,
                host: widget.host,
                bridge: widget.fillBridge!,
                request: c.request!,
              ),
      );
    }
    if (widget.settingsWindow) {
      return AppSettingsPage(
        key: widget.settingsPageKey,
        host: widget.host,
        platform: widget.platform,
        standaloneWindow: true,
        windowArguments: widget.windowArguments,
        initialArgument: widget.initialArgument,
      );
    }
    return AppShell(
      key: widget.shellKey,
      host: widget.host,
      platform: widget.platform,
      dismissOverlays: _mainRoutes.dismissOverlays,
      windows: widget.windows,
    );
  }

  @override
  Widget build(BuildContext context) {
    final dispatcher = WidgetsBinding.instance.platformDispatcher;
    final platformBrightness =
        MediaQuery.maybePlatformBrightnessOf(context) ??
        dispatcher.platformBrightness;
    final contrast =
        MediaQuery.maybeHighContrastOf(context) ??
        dispatcher.accessibilityFeatures.highContrast;
    _presentation.sync(
      platform: widget.platform,
      enabled:
          widget.fillController == null &&
          usesDesktopWindows(defaultTargetPlatform),
      settingsWindow: widget.settingsWindow,
      appearance: _appearance,
      platformBrightness: platformBrightness,
      highContrast: contrast,
    );
    final themes = buildKeevaThemes(
      appearance: _appearance,
      highContrast: contrast,
      platform: defaultTargetPlatform,
    );
    return MaterialApp(
      navigatorKey: widget.navigatorKey,
      navigatorObservers: [
        if (!widget.settingsWindow && widget.fillController == null)
          _mainRoutes,
        ...widget.navigatorObservers,
      ],
      title: widget.settingsWindow ? '设置' : 'Keeva',
      debugShowCheckedModeBanner: false,
      themeMode: _appearance.mode,
      theme: themes.light,
      darkTheme: themes.dark,
      builder: (_, child) => buildAppWindowChrome(
        host: widget.host,
        platform: widget.platform,
        insets: _insets.current,
        child: child!,
      ),
      home: _home(),
    );
  }
}
