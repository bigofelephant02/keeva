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
import 'pages/unlock_page.dart' show CloseAuthentication;
import 'platform/platform_channel.dart';
import 'src/rust/api/vault.dart' as vault;
import 'src/rust/api/access.dart' as access;
import 'src/rust/api/session.dart' as session;
import 'src/rust/api/workspace_save.dart' as save;
import 'src/rust/frb_generated.dart';
import 'theme/theme.dart';
import 'ui/ui.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  registerFontLicenses();
  await RustLib.init(
    externalLibrary: ExternalLibrary.process(iKnowHowToUseIt: true),
  );
  const platform = PlatformChannel();
  final host = EffectHost(platform);
  final support = await platform.applicationSupportDirectory();
  final reply = await access.startAccess(
    appDataDir: '$support${Platform.pathSeparator}keelune',
  );
  final navigator = GlobalKey<NavigatorState>();
  final closeAuthentication = ValueNotifier<CloseAuthentication?>(null);
  platform.setCloseHandler(
    'applicationWillTerminate',
    () async {
      await host.run(access.shutdown());
      await host.drain();
      host.dispose();
      closeAuthentication.dispose();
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
        closeAuthentication,
        id,
        target,
      );
    },
  );
  runApp(
    KeeluneApp(
      host: host,
      platform: platform,
      navigatorKey: navigator,
      closeAuthentication: closeAuthentication,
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
  await RustLib.init(
    externalLibrary: ExternalLibrary.process(iKnowHowToUseIt: true),
  );
  const platform = PlatformChannel();
  final host = EffectHost(platform, observeSystemEvents: false);
  platform.setCloseHandler('windowWillClose', () async {
    runApp(const SizedBox.shrink());
    await host.drain();
    host.dispose();
  });
  runApp(KeeluneApp.settings(host: host, platform: platform));
}

({KColorStyle style, ThemeMode mode}) _readAppearance() {
  final settings = vault.appSettings();
  return (
    style: switch (settings.colorStyle) {
      vault.ColorStyleView.standard => KColorStyle.standard,
      vault.ColorStyleView.vibrant => KColorStyle.vibrant,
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
    this.closeAuthentication,
  }) : settingsWindow = false;
  const KeeluneApp.settings({
    super.key,
    required this.host,
    required this.platform,
  }) : settingsWindow = true,
       navigatorKey = null,
       closeAuthentication = null;

  final EffectHost host;
  final PlatformChannel platform;
  final bool settingsWindow;
  final GlobalKey<NavigatorState>? navigatorKey;
  final ValueNotifier<CloseAuthentication?>? closeAuthentication;

  @override
  State<KeeluneApp> createState() => _KeeluneAppState();
}

class _KeeluneAppState extends State<KeeluneApp> {
  late final StreamSubscription<void> _changes;
  late final AppLifecycleListener _lifecycle;
  var _appearance = _readAppearance();
  var _prefs = vault.appSettings();
  bool _showingExternalConflict = false;

  void _sync() {
    if (!mounted) return;
    final next = _readAppearance();
    final prefs = vault.appSettings();
    final updateTimers =
        prefs.idleTimeout != _prefs.idleTimeout ||
        prefs.clipboardTimeout != _prefs.clipboardTimeout;
    _prefs = prefs;
    if (next != _appearance) setState(() => _appearance = next);
    if (updateTimers && !widget.settingsWindow) {
      unawaited(widget.host.run(vault.rescheduleSettingsTimers()));
    }
    _showExternalConflict();
  }

  void _showExternalConflict() {
    final context = widget.navigatorKey?.currentState?.overlay?.context;
    if (_showingExternalConflict || context == null || !context.mounted) return;
    final reference = save.externalModificationConflict();
    if (reference == null) return;
    _showingExternalConflict = true;
    unawaited(
      showExternalModificationConflict(
        context,
        acknowledge: () =>
            save.acknowledgeExternalModificationConflict(reference: reference),
        requestTermination: widget.platform.requestApplicationTermination,
      ),
    );
  }

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onResume: _sync, onShow: _sync);
    _changes = widget.host.changes.listen((_) => _sync());
  }

  @override
  void dispose() {
    _changes.cancel();
    _lifecycle.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final font = platformFontFamily(defaultTargetPlatform);
    final contrast = MediaQuery.highContrastOf(context);
    ThemeData theme(Brightness brightness) => keeluneTheme(
      brightness: brightness,
      highContrast: contrast,
      style: _appearance.style,
      fontFamily: font,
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
          child: KFocusVisibility(child: child!),
        ),
      ),
      home: widget.settingsWindow
          ? AppSettingsPage(host: widget.host)
          : _mainPage(),
    );
  }

  Widget _mainPage() {
    if (widget.closeAuthentication case final authentication?) {
      return ValueListenableBuilder(
        valueListenable: authentication,
        builder: (_, value, _) => AppShell(
          host: widget.host,
          platform: widget.platform,
          closeAuthentication: value,
        ),
      );
    }
    return AppShell(host: widget.host, platform: widget.platform);
  }
}
