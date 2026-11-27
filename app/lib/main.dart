import 'dart:io';

import 'package:flutter/foundation.dart' show defaultTargetPlatform;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart'
    show ExternalLibrary;

import 'host/effect_host.dart';
import 'pages/app_shell.dart';
import 'platform/platform_channel.dart';
import 'src/rust/api/session.dart' show sessionStatus;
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
/// TODO(设置第 2 步)：替换为 AppSettingsPage；当前只显示会话事实，用于验证共享。
@pragma('vm:entry-point')
Future<void> settingsMain() async {
  WidgetsFlutterBinding.ensureInitialized();
  registerFontLicenses();
  await RustLib.init(
    externalLibrary: ExternalLibrary.process(iKnowHowToUseIt: true),
  );
  final fontFamily = platformFontFamily(defaultTargetPlatform);
  runApp(
    MaterialApp(
      title: '设置',
      debugShowCheckedModeBanner: false,
      theme: keeluneTheme(
        brightness: Brightness.light,
        highContrast: false,
        fontFamily: fontFamily,
      ),
      darkTheme: keeluneTheme(
        brightness: Brightness.dark,
        highContrast: false,
        fontFamily: fontFamily,
      ),
      home: const _SharedCoreProbe(),
    ),
  );
}

class _SharedCoreProbe extends StatefulWidget {
  const _SharedCoreProbe();

  @override
  State<_SharedCoreProbe> createState() => _SharedCoreProbeState();
}

class _SharedCoreProbeState extends State<_SharedCoreProbe> {
  String _text = '';

  void _refresh() {
    final s = sessionStatus();
    setState(() {
      _text = s == null
          ? '无会话'
          : '库 ${s.reference.length} 字节引用 · 已解锁 ${s.unlocked} · '
                '快速解锁 ${vault.quickUnlockConfigured(reference: s.reference)}';
    });
  }

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: Center(
      child: GestureDetector(
        onTap: _refresh,
        child: Text(_text, key: const Key('shared-core-probe')),
      ),
    ),
  );
}

class KeeluneApp extends StatelessWidget {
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
        fontFamily: fontFamily,
      ),
      darkTheme: keeluneTheme(
        brightness: Brightness.dark,
        highContrast: highContrast,
        fontFamily: fontFamily,
      ),
      // 焦点描边只在键盘操作后显示；包在 Navigator 外，浮层也在它下面。
      builder: (context, child) => KFocusVisibility(child: child!),
      home: AppShell(
        host: host,
        platform: platform,
        recentCorrupted: recentCorrupted,
      ),
    );
  }
}
