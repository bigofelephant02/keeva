import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/services.dart'
    show MissingPluginException, PlatformException;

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

class _SettingsApp extends StatefulWidget {
  const _SettingsApp();

  @override
  State<_SettingsApp> createState() => _SettingsAppState();
}

class _SettingsAppState extends State<_SettingsApp> {
  static const _platform = PlatformChannel();
  // 系统锁定事件由主窗口宿主提交一次，由该宿主呈现 Rust 结果。
  final _host = EffectHost(_platform, observeSystemEvents: false);
  late final AppLifecycleListener _lifecycle;
  var _appearance = _readAppearance();
  BiometricCapability? _biometrics;
  bool _checkingBiometrics = false;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(
      onResume: _refreshBiometrics,
      onShow: _refreshBiometrics,
    );
    unawaited(_refreshBiometrics());
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    _host.dispose();
    super.dispose();
  }

  Future<void> _refreshBiometrics() async {
    if (_checkingBiometrics) return;
    _checkingBiometrics = true;
    BiometricCapability capability;
    try {
      capability = await _platform.biometricCapability();
    } on MissingPluginException {
      // TODO：新平台接入时实现生物识别能力查询。
      capability = BiometricCapability.unavailable;
    } on PlatformException {
      capability = BiometricCapability.unavailable;
    } finally {
      _checkingBiometrics = false;
    }
    if (mounted && capability != _biometrics) {
      setState(() => _biometrics = capability);
    }
  }

  void _settingsChanged() {
    final next = _readAppearance();
    if (next != _appearance) setState(() => _appearance = next);
    unawaited(_platform.notifySettingsChanged());
  }

  @override
  Widget build(BuildContext context) {
    final fontFamily = platformFontFamily(defaultTargetPlatform);
    final highContrast = MediaQuery.highContrastOf(context);
    return MaterialApp(
      title: '设置',
      debugShowCheckedModeBanner: false,
      themeMode: _appearance.mode,
      theme: keeluneTheme(
        brightness: Brightness.light,
        highContrast: highContrast,
        style: _appearance.style,
        fontFamily: fontFamily,
      ),
      darkTheme: keeluneTheme(
        brightness: Brightness.dark,
        highContrast: highContrast,
        style: _appearance.style,
        fontFamily: fontFamily,
      ),
      builder: (context, child) => KFocusVisibility(child: child!),
      home: AppSettingsPage(
        host: _host,
        quickUnlockMethod: switch (_biometrics) {
          BiometricCapability.touchId => 'Touch ID',
          BiometricCapability.faceId => 'Face ID',
          BiometricCapability.other => '生物识别',
          BiometricCapability.unavailable || null => null,
        },
        quickUnlockCapabilityLoading: _biometrics == null,
        onSettingsChanged: _settingsChanged,
      ),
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
  // 设置窗口是另一个引擎。主窗口重读 Rust 状态，并接收新的唤醒时刻。
  late final _lifecycle = AppLifecycleListener(onResume: _sync, onShow: _sync);
  late final StreamSubscription<void> _settings;
  var _appearance = _readAppearance();

  void _sync() {
    if (!mounted) return;
    final next = _readAppearance();
    setState(() => _appearance = next);
    unawaited(widget.host.run(vault.rescheduleSettingsTimers()));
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
      themeMode: _appearance.mode,
      theme: keeluneTheme(
        brightness: Brightness.light,
        highContrast: highContrast,
        style: _appearance.style,
        fontFamily: fontFamily,
      ),
      darkTheme: keeluneTheme(
        brightness: Brightness.dark,
        highContrast: highContrast,
        style: _appearance.style,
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
