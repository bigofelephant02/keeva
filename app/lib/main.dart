import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/services.dart' show KeyDownEvent;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart'
    show ExternalLibrary;

import 'host/close_flow.dart';
import 'host/effect_host.dart';
import 'pages/app_settings.dart';
import 'pages/app_shell.dart';
import 'platform/platform_channel.dart';
import 'src/rust/api/vault.dart' as vault;
import 'src/rust/api/access.dart' as access;
import 'src/rust/api/autofill.dart' as autofill;
import 'src/rust/api/session.dart' as session;
import 'src/rust/frb_generated.dart';
import 'theme/theme.dart';
import 'ui/ui.dart';

ExternalLibrary _rustLibrary() => Platform.isAndroid
    ? ExternalLibrary.open('libkeelune_facade.so')
    : ExternalLibrary.process(iKnowHowToUseIt: true);

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  registerFontLicenses();
  await RustLib.init(externalLibrary: _rustLibrary());
  const platform = PlatformChannel();
  final host = EffectHost(platform);
  final support = await platform.applicationSupportDirectory();
  final reply = await access.startAccess(
    appDataDir: '$support${Platform.pathSeparator}keelune',
  );
  final navigator = GlobalKey<NavigatorState>();
  final shell = GlobalKey<AppShellState>();
  // Desktop window/process close negotiation; unused on Android.
  platform.setCloseHandler(
    'applicationWillTerminate',
    () async {
      await host.run(access.shutdown());
      await host.drain();
      host.dispose();
    },
    onRequest: (id, scope) async {
      final target = switch (scope) {
        'window' => session.CloseScopeView.window,
        'process' => session.CloseScopeView.process,
        _ => null,
      };
      if (target == null) return false;
      return handleCloseRequest(
        host,
        navigator,
        platform,
        id,
        target,
        canRequestClose: () => shell.currentState?.canRequestClose ?? false,
        hasUnsubmittedInput: () =>
            shell.currentState?.hasUnsubmittedInput ?? false,
      );
    },
  );
  runApp(
    KeeluneApp(
      host: host,
      platform: platform,
      navigatorKey: navigator,
      shellKey: shell,
    ),
  );
  WidgetsBinding.instance.addPostFrameCallback((_) => host.run(reply));
}

/// 应用设置窗口的 Dart 入口（macOS 第二个引擎，product.md §11）。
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

KeeluneApp bindSettingsWindow(EffectHost host, PlatformChannel platform) {
  final page = GlobalKey<AppSettingsPageState>();
  // The host can deliver the first argument before Flutter mounts the route.
  final arguments = StreamController<String>();
  final subscription = platform.windowArguments().listen(arguments.add);
  arguments.onCancel = subscription.cancel;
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
      await subscription.cancel();
      unawaited(arguments.close());
      await host.drain();
      host.dispose();
    },
    onRequest: (_, scope) async {
      final settings = page.currentState;
      if (scope != 'window' || settings == null) return false;
      return settings.canLeave();
    },
  );
  return KeeluneApp.settings(
    host: host,
    platform: platform,
    settingsPageKey: page,
    windowArguments: arguments.stream,
  );
}

({KColorStyle style, ThemeMode mode, KSurfaceMaterial material, KIconPack pack})
_readAppearance(vault.AppSettingsView settings) {
  return (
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
}

class KeeluneApp extends StatefulWidget {
  const KeeluneApp({
    super.key,
    required this.host,
    required this.platform,
    this.navigatorKey,
    this.shellKey,
  }) : settingsWindow = false,
       windowArguments = null,
       settingsPageKey = null;
  const KeeluneApp.settings({
    super.key,
    required this.host,
    required this.platform,
    this.settingsPageKey,
    this.windowArguments,
  }) : settingsWindow = true,
       shellKey = null,
       navigatorKey = null;

  final EffectHost host;
  final PlatformChannel platform;
  final GlobalKey<AppSettingsPageState>? settingsPageKey;
  final bool settingsWindow;
  final Stream<String>? windowArguments;
  final GlobalKey<AppShellState>? shellKey;
  final GlobalKey<NavigatorState>? navigatorKey;

  @override
  State<KeeluneApp> createState() => _KeeluneAppState();
}

class _KeeluneAppState extends State<KeeluneApp> {
  late final StreamSubscription<void> _changes;
  StreamSubscription<WindowInsets>? _insetsChanges;
  late final AppLifecycleListener _lifecycle;
  var _prefs = vault.appSettings();
  late var _appearance = _readAppearance(_prefs);
  var _windowInsets = WindowInsets.zero;
  var _insetsGeneration = 0;

  Future<void> _syncWindowInsets() async {
    final gen = ++_insetsGeneration;
    final probed = await widget.platform.probeWindowInsets();
    if (!mounted || gen != _insetsGeneration || probed == null) return;
    _insetsChanges ??= widget.platform.windowInsetsChanges().listen((next) {
      _insetsGeneration++;
      if (!mounted || next == _windowInsets) return;
      setState(() => _windowInsets = next);
    });
    if (probed != _windowInsets) {
      setState(() => _windowInsets = probed);
    }
  }

  void _sync() {
    if (!mounted) return;
    final prefs = vault.appSettings();
    final next = _readAppearance(prefs);
    final updateTimers =
        prefs.idleTimeout != _prefs.idleTimeout ||
        prefs.clipboardTimeout != _prefs.clipboardTimeout;
    _prefs = prefs;
    if (next != _appearance) {
      setState(() => _appearance = next);
      if (!widget.settingsWindow &&
          defaultTargetPlatform == TargetPlatform.macOS) {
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
    _lifecycle = AppLifecycleListener(
      onResume: () {
        _sync();
        unawaited(_syncWindowInsets());
      },
      onShow: () {
        _sync();
        unawaited(_syncWindowInsets());
      },
    );
    _changes = widget.host.changes.listen((_) => _sync());
    unawaited(_syncWindowInsets());
  }

  @override
  void dispose() {
    _changes.cancel();
    _insetsChanges?.cancel();
    _lifecycle.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final font = platformFontFamily(defaultTargetPlatform);
    final fontFallback = platformFontFallback(defaultTargetPlatform);
    final contrast = MediaQuery.highContrastOf(context);
    ThemeData theme(Brightness brightness) => keeluneTheme(
      brightness: brightness,
      highContrast: contrast,
      style: _appearance.style,
      surfaceMaterial: _appearance.material,
      iconPack: _appearance.pack,
      fontFamily: font,
      fontFamilyFallback: fontFallback,
      platform: defaultTargetPlatform,
    );
    return MaterialApp(
      navigatorKey: widget.navigatorKey,
      title: widget.settingsWindow ? '设置' : 'Keelune',
      debugShowCheckedModeBanner: false,
      themeMode: _appearance.mode,
      theme: theme(Brightness.light),
      darkTheme: theme(Brightness.dark),
      builder: (context, child) => Listener(
        onPointerDown: (_) => widget.host.activity(),
        child: Focus(
          onKeyEvent: (_, event) {
            if (event is KeyDownEvent) widget.host.activity();
            return KeyEventResult.ignored;
          },
          canRequestFocus: false,
          child: KWindowChrome.host(
            insets: _windowInsets,
            onStartWindowDrag: widget.platform.startWindowDrag,
            onTitlebarDoubleClick: widget.platform.performTitlebarDoubleClick,
            child: defaultTargetPlatform == TargetPlatform.macOS
                ? KSecureInputScope(
                    setActive: widget.platform.setSecureInputActive,
                    child: KFocusVisibility(child: child!),
                  )
                : KFocusVisibility(child: child!),
          ),
        ),
      ),
      home: widget.settingsWindow
          ? AppSettingsPage(
              key: widget.settingsPageKey,
              host: widget.host,
              platform: widget.platform,
              standaloneWindow: true,
              windowArguments: widget.windowArguments,
            )
          : AppShell(
              key: widget.shellKey,
              host: widget.host,
              platform: widget.platform,
            ),
    );
  }
}
