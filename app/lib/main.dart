import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/services.dart' show KeyDownEvent;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart'
    show ExternalLibrary;

import 'host/effect_host.dart';
import 'pages/app_settings.dart';
import 'pages/app_shell.dart';
import 'platform/platform_channel.dart';
import 'src/rust/api/vault.dart' as vault;
import 'src/rust/api/access.dart' as access;
import 'src/rust/api/session.dart' as session;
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
      final window = target == session.CloseScopeView.window;
      var result = session.requestClose(requestId: id, scope: target);
      if (result.status == session.CloseStatusView.waitForSave) {
        await host.drainDraftSaves();
        result = session.requestClose(requestId: id, scope: target);
        if (result.status == session.CloseStatusView.waitForSave) {
          session.decideClose(requestId: id, discard: false);
          return false;
        }
      }
      if (result.status == session.CloseStatusView.confirm) {
        final context = navigator.currentState?.overlay?.context;
        final discard =
            context != null &&
            context.mounted &&
            await confirmDiscard(
              context,
              title: window ? '放弃修改并关闭窗口？' : '放弃修改并退出应用？',
              cancel: '继续编辑',
              discard: window ? '放弃并关闭' : '放弃并退出',
            );
        result = session.decideClose(requestId: id, discard: discard);
      }
      if (result.status != session.CloseStatusView.allow) return false;
      if (result.reply case final reply?) await host.run(reply);
      return true;
    },
  );
  runApp(KeeluneApp(host: host, platform: platform, navigatorKey: navigator));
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
  }) : settingsWindow = false;
  const KeeluneApp.settings({
    super.key,
    required this.host,
    required this.platform,
  }) : settingsWindow = true,
       navigatorKey = null;

  final EffectHost host;
  final PlatformChannel platform;
  final bool settingsWindow;
  final GlobalKey<NavigatorState>? navigatorKey;

  @override
  State<KeeluneApp> createState() => _KeeluneAppState();
}

class _KeeluneAppState extends State<KeeluneApp> {
  late final StreamSubscription<void> _changes;
  late final AppLifecycleListener _lifecycle;
  var _appearance = _readAppearance();
  var _prefs = vault.appSettings();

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
          : AppShell(host: widget.host, platform: widget.platform),
    );
  }
}
