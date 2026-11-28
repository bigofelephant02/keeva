// 应用设置（product.md §11）。所有平台共用：macOS 在独立窗口（settingsMain），
// 移动端以后以页面压入。只提交意图、呈现 Rust 状态，不自己记开关。

import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../host/effect_host.dart';
import '../src/rust/api/session.dart';
import '../src/rust/api/vault.dart';
import '../theme/tokens.g.dart';
import '../ui/ui.dart';
import 'app_shell.dart' show showToast;

class AppSettingsPage extends StatefulWidget {
  const AppSettingsPage({super.key, required this.host, this.onStyleChanged});

  final EffectHost host;

  /// 配色风格改动后通知所在窗口重建主题。
  final VoidCallback? onStyleChanged;

  @override
  State<AppSettingsPage> createState() => _AppSettingsPageState();
}

class _AppSettingsPageState extends State<AppSettingsPage> {
  late final StreamSubscription<EventView> _events;
  late final AppLifecycleListener _lifecycle;
  SessionStatusView? _status;
  bool _configured = false;
  bool _busy = false;
  ColorStyleView _style = ColorStyleView.standard;

  @override
  void initState() {
    super.initState();
    _events = widget.host.events.listen(_onEvent);
    // 每次显示都以 Rust 为准：窗口重新获得焦点（移动端回到前台）时刷新。
    _lifecycle = AppLifecycleListener(onResume: _refresh, onShow: _refresh);
    _refresh();
  }

  @override
  void dispose() {
    _events.cancel();
    _lifecycle.dispose();
    super.dispose();
  }

  void _refresh() {
    if (!mounted) return;
    final status = sessionStatus();
    setState(() {
      _style = colorStyle();
      _status = status;
      _configured =
          status != null && quickUnlockConfigured(reference: status.reference);
    });
  }

  void _onEvent(EventView e) {
    switch (e.kind) {
      case EventKind.quickUnlockEnabled:
        _busy = false;
        _toast('已开启 Touch ID 解锁。');
      case EventKind.quickUnlockEnableFailed:
        _busy = false;
        _toast(
          e.quickError == QuickUnlockErrorView.unavailable
              ? '此设备不能使用 Touch ID。'
              : e.quickError == QuickUnlockErrorView.notAvailable
              ? '请先用主密码解锁。'
              : '未能开启 Touch ID 解锁。',
        );
      case EventKind.quickUnlockDisabled:
        _busy = false;
      default:
        return;
    }
    _refresh();
  }

  void _toast(String text) {
    if (mounted) showToast(context, text);
  }

  Future<void> _toggle(bool on) async {
    final status = _status;
    if (status == null) return;
    setState(() => _busy = true);
    await widget.host.run(
      on
          ? enableQuickUnlock(
              nowMs: BigInt.from(DateTime.now().millisecondsSinceEpoch),
            )
          : disableQuickUnlock(reference: status.reference),
    );
  }

  String _vaultName(String reference) {
    for (final v in recentVaults()) {
      if (v.reference == reference) return v.displayName ?? v.fileName;
    }
    return '当前库';
  }

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    final c = ui.colors;
    final status = _status;
    final Widget quick;
    if (status == null) {
      quick = Text(
        '打开并解锁一个密码库后，可设置 Touch ID 解锁。',
        key: const Key('quick-unlock-none'),
        style: ui.style(ui.type.body, color: c.onSurfaceVariant),
      );
    } else {
      // 开启需要已解锁（Rust 判定）；关闭随时可以。
      final canToggle = !_busy && (_configured || status.unlocked);
      // TODO(移动端)：生物识别名称按平台显示（Face ID / 生物识别）。
      quick = KSwitchRow(
        key: const Key('quick-unlock-switch'),
        title: '使用 Touch ID 解锁「${_vaultName(status.reference)}」',
        subtitle: !status.unlocked && !_configured
            ? '用主密码解锁后才能开启。'
            : '开启后可以用指纹代替主密码解锁这个库，主密码仍然可以使用。',
        value: _configured,
        onChanged: canToggle ? _toggle : null,
      );
    }
    return Scaffold(
      backgroundColor: c.surface,
      body: SafeArea(
        child: ListView(
          padding: EdgeInsets.all(ui.metrics.pageInset),
          children: [
            Text('外观', style: ui.style(ui.type.section, color: c.onSurface)),
            const SizedBox(height: KSpace.related),
            KSwitchRow(
              key: const Key('vibrant-switch'),
              title: '鲜艳配色',
              subtitle: '界面底色带主色调，颜色更饱和（Material 3 Vibrant）。关闭为默认的白底配色。',
              value: _style == ColorStyleView.vibrant,
              onChanged: (on) {
                final next = on
                    ? ColorStyleView.vibrant
                    : ColorStyleView.standard;
                if (!setColorStyle(style: next)) _toast('未能保存外观设置，本次运行仍然生效。');
                setState(() => _style = next);
                widget.onStyleChanged?.call();
              },
            ),
            const SizedBox(height: KSpace.sectionGap),
            Text('安全', style: ui.style(ui.type.section, color: c.onSurface)),
            const SizedBox(height: KSpace.related),
            quick,
          ],
        ),
      ),
    );
  }
}
