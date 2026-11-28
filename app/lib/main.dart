import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart' show defaultTargetPlatform;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart'
    show ExternalLibrary;

import 'host/effect_host.dart';
import 'pages/app_settings.dart';
import 'pages/app_shell.dart';
import 'platform/platform_channel.dart';
import 'src/rust/api/vault.dart' as vault;
import 'src/rust/frb_generated.dart';
import 'theme/theme.dart';
import 'ui/ui.dart';

/// 应用数据目录。沙箱内 HOME 指向应用容器。
/// TODO：能力清单没有目录查询；接入第二个平台时改为平台能力。
String appDataDir() =>
    '${Platform.environment['HOME']}/Library/Application Support/keelune';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  registerFontLicenses();
  await RustLib.init(
    externalLibrary: ExternalLibrary.process(iKnowHowToUseIt: true),
  );
  final recentCorrupted = vault.init(appDataDir: appDataDir());
  const platform = PlatformChannel();
  runApp(
    KeeluneApp(
      host: EffectHost(platform),
      platform: platform,
      recentCorrupted: recentCorrupted,
    ),
  );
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
  runApp(const _SettingsApp());
}

KColorStyle _style() => switch (vault.colorStyle()) {
  vault.ColorStyleView.standard => KColorStyle.standard,
  vault.ColorStyleView.vibrant => KColorStyle.vibrant,
};

class _SettingsApp extends StatefulWidget {
  const _SettingsApp();

  @override
  State<_SettingsApp> createState() => _SettingsAppState();
}

class _SettingsAppState extends State<_SettingsApp> {
  final _host = EffectHost(const PlatformChannel());

  @override
  Widget build(BuildContext context) {
    final fontFamily = platformFontFamily(defaultTargetPlatform);
    final style = _style();
    return MaterialApp(
      title: '设置',
      debugShowCheckedModeBanner: false,
      theme: keeluneTheme(
        brightness: Brightness.light,
        highContrast: false,
        style: style,
        fontFamily: fontFamily,
      ),
      darkTheme: keeluneTheme(
        brightness: Brightness.dark,
        highContrast: false,
        style: style,
        fontFamily: fontFamily,
      ),
      builder: (context, child) => KFocusVisibility(child: child!),
      home: AppSettingsPage(host: _host, onStyleChanged: () => setState(() {})),
    );
  }
}

class KeeluneApp extends StatefulWidget {
  const KeeluneApp({
    super.key,
    required this.host,
    required this.platform,
    this.recentCorrupted = false,
  });

  final EffectHost host;
  final PlatformChannel platform;
  final bool recentCorrupted;

  @override
  State<KeeluneApp> createState() => _KeeluneAppState();
}

class _KeeluneAppState extends State<KeeluneApp> {
  // 设置窗口是另一个引擎：主窗口回到前台时向 Rust 重读配色风格。
  late final _lifecycle = AppLifecycleListener(onResume: _sync, onShow: _sync);
  late final StreamSubscription<void> _settings;
  KColorStyle _colorStyle = _style();

  void _sync() {
    final next = _style();
    if (mounted && next != _colorStyle) setState(() => _colorStyle = next);
  }

  @override
  void initState() {
    super.initState();
    _lifecycle;
    _settings = widget.platform.settingsChanges().listen((_) => _sync());
  }

  @override
  void dispose() {
    _settings.cancel();
    _lifecycle.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final highContrast = MediaQuery.highContrastOf(context);
    final fontFamily = platformFontFamily(defaultTargetPlatform);
    return MaterialApp(
      title: 'Keelune',
      // 老版与 H5 均无 DEBUG 角标；调试构建也不显示，避免走查时误判。
      debugShowCheckedModeBanner: false,
      theme: keeluneTheme(
        brightness: Brightness.light,
        highContrast: highContrast,
        style: _colorStyle,
        fontFamily: fontFamily,
      ),
      darkTheme: keeluneTheme(
        brightness: Brightness.dark,
        highContrast: highContrast,
        style: _colorStyle,
        fontFamily: fontFamily,
      ),
      // 焦点描边只在键盘操作后显示；包在 Navigator 外，浮层也在它下面。
      builder: (context, child) => KFocusVisibility(child: child!),
      home: AppShell(
        host: widget.host,
        platform: widget.platform,
        recentCorrupted: widget.recentCorrupted,
      ),
    );
  }
}
