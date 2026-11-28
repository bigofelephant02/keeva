// 应用设置（product.md §11）。窗口和移动页面共用同一套设置内容。

import 'dart:async';

import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:material_ui/material_ui.dart';

import '../host/effect_host.dart';
import '../src/rust/api/session.dart';
import '../src/rust/api/vault.dart';
import '../theme/theme.dart';
import '../ui/ui.dart';
import 'app_shell.dart' show showToast;

class AppSettingsPage extends StatefulWidget {
  const AppSettingsPage({
    super.key,
    required this.host,
    this.onSettingsChanged,
    this.quickUnlockMethod,
    this.quickUnlockCapabilityLoading = false,
  });

  final EffectHost host;

  /// 偏好生效后通知宿主刷新窗口和应用设置。
  final VoidCallback? onSettingsChanged;

  /// 由宿主提供可用设备验证方式的名称。
  final String? quickUnlockMethod;
  final bool quickUnlockCapabilityLoading;

  @override
  State<AppSettingsPage> createState() => _AppSettingsPageState();
}

enum _Category {
  appearance('外观', Icons.palette_outlined),
  security('安全', Icons.lock_outline),
  clipboard('剪贴板', Icons.content_paste_outlined),
  startup('启动', Icons.power_settings_new);

  const _Category(this.title, this.icon);

  final String title;
  final IconData icon;

  (Color, Color) mark(KColors c) => switch (this) {
    appearance => (c.blueC, c.onBlueC),
    security => (c.tealC, c.onTealC),
    clipboard => (c.roseC, c.onRoseC),
    startup => (c.orangeC, c.onOrangeC),
  };
}

enum _SettingsLayout { compact, rail, sidebar }

const _idleOptions = {
  IdleTimeoutView.oneMinute: '1 分钟',
  IdleTimeoutView.fiveMinutes: '5 分钟',
  IdleTimeoutView.fifteenMinutes: '15 分钟',
  IdleTimeoutView.thirtyMinutes: '30 分钟',
};

const _clipboardOptions = {
  ClipboardTimeoutView.fifteenSeconds: '15 秒后',
  ClipboardTimeoutView.thirtySeconds: '30 秒后',
  ClipboardTimeoutView.oneMinute: '1 分钟后',
};

const _modeLabels = {
  AppearanceModeView.system: '跟随系统',
  AppearanceModeView.light: '浅色',
  AppearanceModeView.dark: '深色',
};

class _AppSettingsPageState extends State<AppSettingsPage> {
  late final StreamSubscription<EventView> _events;
  late final AppLifecycleListener _lifecycle;
  late AppSettingsView _settings;
  SessionStatusView? _status;
  bool _configured = false;
  bool _busy = false;

  _Category _selected = _Category.appearance;
  _SettingsLayout? _layout;
  bool _compactDetail = false;
  final _navScope = FocusScopeNode(debugLabel: 'settings-navigation');
  final _navFocus = {
    for (final category in _Category.values)
      category: FocusNode(debugLabel: 'settings-category-${category.name}'),
  };
  final _detailHeading = FocusNode(
    debugLabel: 'settings-detail-heading',
    skipTraversal: true,
  );
  final _backFocus = FocusNode(debugLabel: 'settings-back');

  @override
  void initState() {
    super.initState();
    _events = widget.host.events.listen(_onEvent);
    _lifecycle = AppLifecycleListener(onResume: _refresh, onShow: _refresh);
    _readSettings();
  }

  @override
  void dispose() {
    _events.cancel();
    _lifecycle.dispose();
    _navScope.dispose();
    for (final node in _navFocus.values) {
      node.dispose();
    }
    _detailHeading.dispose();
    _backFocus.dispose();
    super.dispose();
  }

  void _readSettings() {
    final status = sessionStatus();
    _settings = appSettings();
    _status = status;
    _configured =
        status != null && quickUnlockConfigured(reference: status.reference);
  }

  void _refresh() {
    if (mounted) setState(_readSettings);
  }

  void _onEvent(EventView e) {
    final method = widget.quickUnlockMethod;
    switch (e.kind) {
      case EventKind.quickUnlockEnabled:
        _busy = false;
        _toast(method == null ? '已开启快速解锁。' : '已开启 $method 解锁。');
        widget.onSettingsChanged?.call();
      case EventKind.quickUnlockEnableFailed:
        _busy = false;
        _toast(switch (e.quickError) {
          QuickUnlockErrorView.unavailable =>
            method == null ? '此设备不能使用快速解锁。' : '此设备不能使用 $method。',
          QuickUnlockErrorView.notAvailable => '请先用主密码解锁。',
          _ => '未能开启快速解锁。',
        });
      case EventKind.quickUnlockDisabled:
        _busy = false;
        widget.onSettingsChanged?.call();
      case EventKind.unlocked || EventKind.locked || EventKind.created:
        break;
      default:
        return;
    }
    _refresh();
  }

  void _toast(String text) {
    if (mounted) showToast(context, text);
  }

  void _saved(bool persisted) {
    _refresh();
    if (!persisted) _toast('未能保存设置，本次运行仍然生效。');
    widget.onSettingsChanged?.call();
  }

  Future<void> _toggleQuickUnlock(bool on) async {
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

  void _focusAfterLayout(FocusNode target) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && target.context != null && target.canRequestFocus) {
        target.requestFocus();
      }
    });
  }

  void _openCategory(_Category category) {
    setState(() {
      _selected = category;
      _compactDetail = true;
    });
    if (_layout == _SettingsLayout.compact) _focusAfterLayout(_detailHeading);
  }

  void _returnToCategories() {
    setState(() => _compactDetail = false);
    _focusAfterLayout(_navFocus[_selected]!);
  }

  _SettingsLayout _resolveLayout(double width) {
    final next = switch (width) {
      < KBreakpoint.medium => _SettingsLayout.compact,
      < KBreakpoint.expanded => _SettingsLayout.rail,
      _ => _SettingsLayout.sidebar,
    };
    final previous = _layout;
    if (next != previous) {
      // 拖窄窗口时保留正在查看的分类。
      if (next == _SettingsLayout.compact && previous != null) {
        _compactDetail = true;
        if (_navScope.hasFocus) _focusAfterLayout(_detailHeading);
      } else if (_backFocus.hasFocus) {
        _focusAfterLayout(_navFocus[_selected]!);
      }
      _layout = next;
    }
    return next;
  }

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    return Scaffold(
      backgroundColor: ui.colors.surface,
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, box) {
            final layout = _resolveLayout(box.maxWidth);
            final compact = layout == _SettingsLayout.compact;
            final detailOnly = compact && _compactDetail;
            final showDetail = !compact || detailOnly;
            final navWidth = switch (layout) {
              _SettingsLayout.compact => box.maxWidth,
              _SettingsLayout.rail => KLayout.rail,
              _SettingsLayout.sidebar => KLayout.sidebar,
            };
            return PopScope<Object?>(
              canPop: !detailOnly,
              onPopInvokedWithResult: (popped, _) {
                if (!popped && detailOnly) _returnToCategories();
              },
              child: CallbackShortcuts(
                bindings: detailOnly
                    ? {
                        const SingleActivator(LogicalKeyboardKey.escape):
                            _returnToCategories,
                      }
                    : const {},
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    PositionedDirectional(
                      start: 0,
                      top: 0,
                      bottom: 0,
                      width: navWidth,
                      child: Offstage(
                        offstage: detailOnly,
                        child: ExcludeFocus(
                          excluding: detailOnly,
                          child: FocusScope(
                            node: _navScope,
                            child: _categories(ui, layout),
                          ),
                        ),
                      ),
                    ),
                    PositionedDirectional(
                      start: compact ? 0 : navWidth,
                      end: 0,
                      top: 0,
                      bottom: 0,
                      child: Offstage(
                        offstage: !showDetail,
                        child: ExcludeFocus(
                          excluding: !showDetail,
                          child: _detail(ui, detailOnly),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _categories(KUi ui, _SettingsLayout layout) {
    final c = ui.colors;
    final compact = layout == _SettingsLayout.compact;
    final rail = layout == _SettingsLayout.rail;
    final itemLayout = rail
        ? KNavigationItemLayout.labeledIcon
        : KNavigationItemLayout.row;
    final key = switch (layout) {
      _SettingsLayout.compact => 'settings-category-list',
      _SettingsLayout.rail => 'settings-category-rail',
      _SettingsLayout.sidebar => 'settings-category-sidebar',
    };
    return DecoratedBox(
      decoration: BoxDecoration(
        color: compact ? c.surface : c.container,
        border: compact
            ? null
            : BorderDirectional(end: BorderSide(color: c.outline)),
      ),
      child: ListView(
        key: const PageStorageKey('settings-category-scroll'),
        primary: false,
        padding: EdgeInsets.symmetric(
          horizontal: switch ((compact, rail)) {
            (true, _) => ui.touch ? ui.metrics.pageInset : KSpace.lg,
            (_, true) => KSpace.sm,
            _ => KSpace.md,
          },
          vertical: ui.touch ? KSpace.xl : KSpace.lg,
        ),
        children: [
          if (compact) ...[
            Semantics(
              header: true,
              child: Text(
                '设置',
                style: ui.style(
                  ui.touch ? KTypeTokens.pageTitle : KTypeTokens.dialogTitle,
                ),
              ),
            ),
            SizedBox(height: ui.touch ? KSpace.xl : KSpace.md),
          ],
          DecoratedBox(
            key: Key(key),
            decoration: BoxDecoration(
              color: compact ? c.container : Colors.transparent,
              borderRadius: BorderRadius.circular(KRadius.row),
            ),
            child: Semantics(
              container: true,
              explicitChildNodes: true,
              label: '设置分类',
              child: Column(
                children: [
                  for (final category in _Category.values) ...[
                    if (category != _Category.values.first)
                      compact
                          ? Divider(height: KStroke.border, color: c.outline)
                          : const SizedBox(height: KSpace.xs),
                    _categoryItem(ui, category, itemLayout, compact),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _categoryItem(
    KUi ui,
    _Category category,
    KNavigationItemLayout itemLayout,
    bool compact,
  ) {
    final (fill, ink) = category.mark(ui.colors);
    return KNavigationItem(
      key: Key('settings-category-${category.name}'),
      label: category.title,
      drillIn: compact,
      icon: category.icon,
      iconFill: fill,
      iconInk: ink,
      layout: itemLayout,
      selected: !compact && category == _selected,
      focusNode: _navFocus[category],
      onPressed: () => _openCategory(category),
    );
  }

  Widget _detail(KUi ui, bool showBack) {
    final inset = ui.touch ? ui.metrics.pageInset : KSpace.lg;
    return Align(
      alignment: AlignmentDirectional.topStart,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: KLayout.editorMax),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: EdgeInsetsDirectional.fromSTEB(
                inset,
                showBack ? KSpace.sm : inset,
                inset,
                KSpace.sm,
              ),
              child: Row(
                children: [
                  if (showBack) ...[
                    KIconAction(
                      key: const Key('settings-back'),
                      icon: Icons.arrow_back,
                      label: '返回设置',
                      focusNode: _backFocus,
                      onPressed: _returnToCategories,
                    ),
                    const SizedBox(width: KSpace.sm),
                  ],
                  Expanded(
                    child: Focus(
                      focusNode: _detailHeading,
                      child: Semantics(
                        key: Key('settings-detail-${_selected.name}'),
                        header: true,
                        child: Text(
                          _selected.title,
                          style: ui.style(
                            ui.touch ? ui.type.title : KTypeTokens.dialogTitle,
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              child: ListView(
                key: PageStorageKey('settings-detail-scroll-${_selected.name}'),
                primary: false,
                padding: EdgeInsets.fromLTRB(inset, KSpace.sm, inset, inset),
                children: [
                  switch (_selected) {
                    _Category.appearance => _appearance(ui),
                    _Category.security => _security(ui),
                    _Category.clipboard => _clipboard(),
                    _Category.startup => _startup(),
                  },
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _appearance(KUi ui) {
    final brightness = Theme.of(context).brightness;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _SettingsSection(
          title: '配色',
          child: _ChoiceGroup(
            children: [
              for (final style in ColorStyleView.values)
                KChoice(
                  key: Key('settings-palette-${style.name}'),
                  label: style == ColorStyleView.standard ? '标准' : '鲜艳',
                  selected: _settings.colorStyle == style,
                  onPressed: () {
                    if (_settings.colorStyle != style) {
                      _saved(setColorStyle(style: style));
                    }
                  },
                  preview: _PalettePreview(
                    colors: keeluneColors(
                      brightness: brightness,
                      highContrast: false,
                      style: style == ColorStyleView.standard
                          ? KColorStyle.standard
                          : KColorStyle.vibrant,
                    ),
                  ),
                ),
            ],
          ),
        ),
        if (MediaQuery.highContrastOf(context)) ...[
          const SizedBox(height: KSpace.sm),
          Text(
            '已使用系统高对比度',
            style: ui.style(ui.type.caption, color: ui.colors.onSurfaceVariant),
          ),
        ],
        SizedBox(height: ui.touch ? KSpace.sectionGap : KSpace.lg),
        _SettingsSection(
          title: '深浅色',
          child: _ChoiceGroup(
            children: [
              for (final mode in AppearanceModeView.values)
                KChoice(
                  key: Key('settings-mode-${mode.name}'),
                  label: _modeLabels[mode]!,
                  selected: _settings.appearanceMode == mode,
                  onPressed: () {
                    if (_settings.appearanceMode != mode) {
                      _saved(setAppearanceMode(mode: mode));
                    }
                  },
                ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _security(KUi ui) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      _SettingsSection(title: '快速解锁', child: _quickUnlock()),
      SizedBox(height: ui.touch ? KSpace.sectionGap : KSpace.lg),
      _SettingsSection(
        title: '自动锁定',
        child: _SettingsRows(
          children: [
            KSelectRow(
              key: const Key('settings-idle'),
              title: '闲置后锁定',
              value: _settings.idleTimeout,
              options: _idleOptions,
              onChanged: (timeout) {
                if (_settings.idleTimeout != timeout) {
                  _saved(setIdleTimeout(timeout: timeout));
                }
              },
            ),
            KSwitchRow(
              key: const Key('settings-lock-on-screen-sleep'),
              title: '锁屏或睡眠时锁定',
              value: _settings.lockOnScreenSleep,
              onChanged: (on) => _saved(setLockOnScreenSleep(enabled: on)),
            ),
          ],
        ),
      ),
    ],
  );

  Widget _quickUnlock() {
    final status = _status;
    final method = widget.quickUnlockMethod;
    final loading = widget.quickUnlockCapabilityLoading;
    if (status == null) {
      final note = loading
          ? '正在检查快速解锁。'
          : method == null
          ? '此设备不能使用快速解锁。'
          : '请打开并解锁密码库。';
      return _SettingsNote(note, key: const Key('quick-unlock-none'));
    }
    if (!_configured && (loading || method == null)) {
      return _SettingsNote(
        loading ? '正在检查快速解锁。' : '此设备不能使用快速解锁。',
        key: const Key('quick-unlock-unavailable'),
      );
    }
    // Rust 判定开启条件。已登记的库可以关闭快速解锁。
    final canToggle = !_busy && (_configured || status.unlocked);
    final name = _vaultName(status.reference);
    final subtitle = !_configured && !status.unlocked
        ? '请先用主密码解锁「$name」。'
        : name;
    return KSwitchRow(
      key: const Key('quick-unlock-switch'),
      title: method == null ? '快速解锁' : '使用 $method',
      subtitle: subtitle,
      value: _configured,
      onChanged: canToggle ? _toggleQuickUnlock : null,
    );
  }

  Widget _clipboard() => KSelectRow(
    key: const Key('settings-clipboard-time'),
    title: '清除从本应用复制的敏感内容',
    value: _settings.clipboardTimeout,
    options: _clipboardOptions,
    onChanged: (timeout) {
      if (_settings.clipboardTimeout != timeout) {
        _saved(setClipboardTimeout(timeout: timeout));
      }
    },
  );

  Widget _startup() => KSwitchRow(
    key: const Key('settings-restore-startup'),
    title: '打开上次使用的密码库',
    value: _settings.restoreOnStartup,
    onChanged: (on) => _saved(setRestoreOnStartup(enabled: on)),
  );
}

class _SettingsSection extends StatelessWidget {
  const _SettingsSection({required this.title, required this.child});

  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          header: true,
          child: Text(title, style: ui.style(ui.type.section)),
        ),
        const SizedBox(height: KSpace.related),
        child,
      ],
    );
  }
}

class _SettingsRows extends StatelessWidget {
  const _SettingsRows({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final c = KUi.of(context).colors;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: c.container,
        borderRadius: BorderRadius.circular(KRadius.row),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (index, child) in children.indexed) ...[
            if (index != 0) Divider(height: KStroke.border, color: c.outline),
            child,
          ],
        ],
      ),
    );
  }
}

class _SettingsNote extends StatelessWidget {
  const _SettingsNote(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: ui.colors.container,
        borderRadius: BorderRadius.circular(KRadius.row),
      ),
      child: ConstrainedBox(
        constraints: BoxConstraints(minHeight: ui.metrics.settingsRow),
        child: Padding(
          padding: ui.settingsRowPadding,
          child: Align(
            alignment: AlignmentDirectional.centerStart,
            child: Text(
              text,
              style: ui.style(ui.type.body, color: ui.colors.onSurfaceVariant),
            ),
          ),
        ),
      ),
    );
  }
}

class _ChoiceGroup extends StatelessWidget {
  const _ChoiceGroup({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    final size = ui.type.control.size;
    final scale = MediaQuery.textScalerOf(context).scale(size) / size;
    final minWidth = KLayout.settingsAppearanceNarrow * scale / children.length;
    return LayoutBuilder(
      builder: (context, box) {
        const gap = KSpace.sm;
        final count = ((box.maxWidth + gap) / (minWidth + gap)).floor().clamp(
          1,
          children.length,
        );
        final width = (box.maxWidth - (count - 1) * gap) / count;
        return Wrap(
          spacing: gap,
          runSpacing: gap,
          children: [
            for (final child in children) SizedBox(width: width, child: child),
          ],
        );
      },
    );
  }
}

class _PalettePreview extends StatelessWidget {
  const _PalettePreview({required this.colors});

  final KColors colors;

  @override
  Widget build(BuildContext context) {
    const sampleDetailFlex = 3;
    return SizedBox(
      height: KLayout.settingsPalettePreviewHeight,
      child: DecoratedBox(
        position: DecorationPosition.foreground,
        decoration: BoxDecoration(
          border: Border.all(color: colors.outline),
          borderRadius: BorderRadius.circular(KRadius.chip),
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(KRadius.chip),
          child: Row(
            children: [
              Expanded(
                child: ColoredBox(
                  color: colors.container,
                  child: Padding(
                    padding: const EdgeInsets.all(KSpace.sm),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        _PreviewMark(color: colors.primary),
                        const SizedBox(height: KSpace.xs),
                        _PreviewMark(color: colors.outline),
                        const SizedBox(height: KSpace.xs),
                        _PreviewMark(color: colors.outline),
                      ],
                    ),
                  ),
                ),
              ),
              Expanded(
                flex: sampleDetailFlex,
                child: ColoredBox(
                  color: colors.surface,
                  child: Padding(
                    padding: const EdgeInsets.all(KSpace.sm),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        FractionallySizedBox(
                          widthFactor: .5,
                          child: _PreviewMark(color: colors.outline),
                        ),
                        const SizedBox(height: KSpace.xs),
                        Row(
                          children: [
                            for (final (index, color) in [
                              colors.blueC,
                              colors.tealC,
                              colors.roseC,
                              colors.orangeC,
                            ].indexed) ...[
                              if (index != 0) const SizedBox(width: KSpace.xs),
                              Expanded(
                                child: _PreviewMark(
                                  color: color,
                                  height: KIconSize.md,
                                ),
                              ),
                            ],
                          ],
                        ),
                        const SizedBox(height: KSpace.xs),
                        FractionallySizedBox(
                          widthFactor: .5,
                          child: _PreviewMark(color: colors.outline),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PreviewMark extends StatelessWidget {
  const _PreviewMark({required this.color, this.height = KSpace.xs});

  final Color color;
  final double height;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: height,
    child: DecoratedBox(
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(KRadius.check),
      ),
    ),
  );
}
