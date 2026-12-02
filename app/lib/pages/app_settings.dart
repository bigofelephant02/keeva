// 应用设置（product.md §11）。桌面窗口与移动端路由共用设置内容。

import 'dart:async';

import 'package:flutter/services.dart'
    show LogicalKeyboardKey, MissingPluginException, PlatformException;
import 'package:material_ui/material_ui.dart';

import '../host/effect_host.dart';
import '../platform/platform_channel.dart';
import '../src/rust/api/access.dart';
import '../src/rust/api/session.dart';
import '../src/rust/api/vault.dart';
import '../theme/theme.dart';
import '../ui/glyphs.dart';
import '../ui/ui.dart';
import 'access_feedback.dart';

class AppSettingsPage extends StatefulWidget {
  const AppSettingsPage({
    super.key,
    required this.host,
    this.standaloneWindow = false,
    this.platform = const PlatformChannel(),
  });

  final EffectHost host;
  final bool standaloneWindow;
  final PlatformChannel platform;

  @override
  State<AppSettingsPage> createState() => AppSettingsPageState();
}

enum _Category {
  appearance('外观', IdentityGlyph.palette),
  security('安全', IdentityGlyph.lock),
  clipboard('剪贴板', IdentityGlyph.clipboard);

  const _Category(this.title, this.glyph);

  final String title;
  final IdentityGlyph glyph;

  (Color, Color) mark(KColors c) => switch (this) {
    appearance => (c.blueC, c.onBlueC),
    security => (c.tealC, c.onTealC),
    clipboard => (c.roseC, c.onRoseC),
  };
}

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

class AppSettingsPageState extends State<AppSettingsPage> {
  late final StreamSubscription<EventView> _events;
  late final AppLifecycleListener _lifecycle;
  late AppSettingsView _settings;
  late AccessView _access;
  late final StreamSubscription<void> _updates;
  bool get _configured => _access.actions.any(
    (a) => a.kind == AccessIntentKind.quickUnlock && a.id == _access.target?.id,
  );
  bool _busy = false;

  _Category _selected = _Category.appearance;
  bool? _wasCompact;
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
    _updates = widget.host.changes.listen((_) => _refresh());
    _lifecycle = AppLifecycleListener(onResume: _refresh, onShow: _refresh);
    _readSettings();
  }

  @override
  void dispose() {
    _events.cancel();
    _updates.cancel();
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
    _settings = appSettings();
    _access = accessView();
  }

  void _refresh() {
    if (mounted) setState(_readSettings);
  }

  void _onEvent(EventView e) {
    final method = biometricName(_access.biometric);
    switch (e) {
      case EventView_QuickUnlockEnabled():
        _busy = false;
        _toast(method == null ? '已开启快速解锁。' : '已开启 $method 解锁。');
      case EventView_QuickUnlockEnableFailed(:final error):
        _busy = false;
        _toast(switch (error) {
          QuickUnlockErrorView.unavailable =>
            method == null ? '此设备不能使用快速解锁。' : '此设备不能使用 $method。',
          QuickUnlockErrorView.notAvailable => '请先用主密码解锁。',
          _ => '未能开启快速解锁。',
        });
      case EventView_QuickUnlockDisabled():
        _busy = false;
      case EventView_Unlocked() || EventView_Locked() || EventView_Created():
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
    widget.host.notifyChanged();
  }

  Future<void> _toggleQuickUnlock(bool on) async {
    final target = _access.target;
    if (target == null || _busy) return;
    setState(() => _busy = true);
    try {
      await widget.host.run(
        setQuickUnlock(
          id: target.id,
          enabled: on,
          nowMs: BigInt.from(DateTime.now().millisecondsSinceEpoch),
        ),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  bool get _canRequestClose =>
      !_busy && ModalRoute.of(context)?.isCurrent == true;

  Future<bool> canLeave() async => _canRequestClose;

  Future<void> _closeWindow() async {
    if (!_canRequestClose) return;
    try {
      await widget.platform.closeWindow();
    } on MissingPluginException {
      _toast('此平台暂不支持关闭设置窗口');
    } on PlatformException {
      _toast('无法关闭设置窗口');
    }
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
    if (_wasCompact == true) _focusAfterLayout(_detailHeading);
  }

  void _returnToCategories() {
    setState(() => _compactDetail = false);
    _focusAfterLayout(_navFocus[_selected]!);
  }

  void _syncLayout(bool compact) {
    if (compact == _wasCompact) return;
    if (compact && _wasCompact != null) {
      // 收起侧栏后，保留当前详情并移出已隐藏的导航焦点。
      _compactDetail = true;
      if (_navScope.hasFocus) _focusAfterLayout(_detailHeading);
    } else if (!compact && _backFocus.hasFocus) {
      _focusAfterLayout(_navFocus[_selected]!);
    }
    _wasCompact = compact;
  }

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    return Scaffold(
      backgroundColor: ui.colors.surface,
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, box) {
            final phone =
                ui.touch &&
                MediaQuery.sizeOf(context).shortestSide < KBreakpoint.medium;
            final compact = phone || box.maxWidth < KBreakpoint.medium;
            _syncLayout(compact);
            final detailOnly = compact && _compactDetail;
            final showDetail = !compact || detailOnly;
            final navWidth = compact ? box.maxWidth : KLayout.sidebar;
            return PopScope<Object?>(
              canPop: !detailOnly,
              onPopInvokedWithResult: (popped, _) {
                if (!popped && detailOnly) _returnToCategories();
              },
              child: CallbackShortcuts(
                bindings: {
                  if (widget.standaloneWindow)
                    const SingleActivator(LogicalKeyboardKey.escape):
                        _closeWindow
                  else if (detailOnly || Navigator.canPop(context))
                    const SingleActivator(LogicalKeyboardKey.escape): detailOnly
                        ? _returnToCategories
                        : () => Navigator.maybePop(context),
                },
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
                            autofocus: widget.standaloneWindow,
                            child: _categories(ui, compact),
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
                          child: _detail(ui, compact, detailOnly),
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

  Widget _categories(KUi ui, bool compact) {
    final c = ui.colors;
    final categories = Semantics(
      key: Key(
        compact ? 'settings-category-list' : 'settings-category-sidebar',
      ),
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
            _categoryItem(ui, category, compact),
          ],
        ],
      ),
    );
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
          horizontal: compact
              ? (ui.touch ? ui.metrics.pageInset : KSpace.lg)
              : KSpace.md,
          vertical: ui.touch ? KSpace.xl : KSpace.lg,
        ),
        children: [
          if (compact && Navigator.canPop(context)) ...[
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: KIconAction(
                key: const Key('settings-return'),
                label: '返回',
                glyph: Glyph.back,
                onPressed: () => Navigator.maybePop(context),
              ),
            ),
            const SizedBox(height: KSpace.sm),
          ],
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
            ClipRRect(
              borderRadius: BorderRadius.circular(KRadius.row),
              child: ColoredBox(color: c.container, child: categories),
            ),
          ] else
            categories,
        ],
      ),
    );
  }

  Widget _categoryItem(KUi ui, _Category category, bool compact) {
    final (fill, ink) = category.mark(ui.colors);
    return KNavigationItem(
      key: Key('settings-category-${category.name}'),
      label: category.title,
      drillIn: compact,
      glyph: category.glyph,
      iconFill: fill,
      iconInk: ink,
      selected: !compact && category == _selected,
      focusNode: _navFocus[category],
      onPressed: () => _openCategory(category),
    );
  }

  Widget _detail(KUi ui, bool compact, bool showBack) {
    final inset = ui.touch ? ui.metrics.pageInset : KSpace.lg;
    final routeBack = !compact && Navigator.canPop(context);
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
                showBack ? KSpace.sm : (ui.touch ? KSpace.xl : KSpace.lg),
                inset,
                KSpace.sm,
              ),
              child: ConstrainedBox(
                constraints: BoxConstraints(minHeight: ui.actionExtent),
                child: Row(
                  children: [
                    if (showBack || routeBack) ...[
                      KIconAction(
                        key: Key(
                          showBack ? 'settings-back' : 'settings-return',
                        ),
                        glyph: Glyph.back,
                        label: showBack ? '返回设置' : '返回',
                        focusNode: showBack ? _backFocus : null,
                        onPressed: showBack
                            ? _returnToCategories
                            : () => Navigator.maybePop(context),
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
                              ui.touch
                                  ? ui.type.title
                                  : KTypeTokens.dialogTitle,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            Expanded(
              child: ListView(
                key: PageStorageKey('settings-detail-scroll-${_selected.name}'),
                primary: false,
                padding: EdgeInsets.fromLTRB(inset, KSpace.xs, inset, inset),
                children: [
                  switch (_selected) {
                    _Category.appearance => _appearance(ui, compact),
                    _Category.security => _security(ui),
                    _Category.clipboard => _clipboard(),
                  },
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _appearance(KUi ui, bool compact) {
    final brightness = Theme.of(context).brightness;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _SettingsSection(
          title: '配色主题',
          child: _PaletteGrid(
            compact: compact,
            children: [
              for (final style in ColorStyleView.values)
                KChoice(
                  key: Key('settings-palette-${style.name}'),
                  label: switch (style) {
                    ColorStyleView.ocean => '蔚蓝星海',
                    ColorStyleView.violet => '暮光鸢尾',
                    ColorStyleView.emerald => '翡翠森境',
                    ColorStyleView.terracotta => '落日陶红',
                    ColorStyleView.amber => '琥珀流金',
                    ColorStyleView.berry => '浆果玫瑰',
                  },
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
                      style: switch (style) {
                        ColorStyleView.ocean => KColorStyle.ocean,
                        ColorStyleView.violet => KColorStyle.violet,
                        ColorStyleView.emerald => KColorStyle.emerald,
                        ColorStyleView.terracotta => KColorStyle.terracotta,
                        ColorStyleView.amber => KColorStyle.amber,
                        ColorStyleView.berry => KColorStyle.berry,
                      },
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
        SizedBox(height: ui.touch ? KSpace.xl : KSpace.lg),
        _SettingsSection(
          title: '深浅色',
          child: KSegmentedChoice(
            options: _modeLabels,
            optionKeys: {
              for (final mode in AppearanceModeView.values)
                mode: Key('settings-mode-${mode.name}'),
            },
            selected: _settings.appearanceMode,
            settingsStyle: true,
            onSelected: (mode) {
              if (_settings.appearanceMode != mode) {
                _saved(setAppearanceMode(mode: mode));
              }
            },
          ),
        ),
      ],
    );
  }

  Widget _security(KUi ui) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      _SettingsSection(title: '快速解锁', child: _quickUnlock()),
      SizedBox(height: ui.touch ? KSpace.xl : KSpace.lg),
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
    final target = _access.target;
    final unlocked = _access.phase == AccessPhase.unlocked;
    final method = biometricName(_access.biometric);
    final loading = _access.phase == AccessPhase.restoring;
    if (target == null) {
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
    final canToggle = !_busy && (_configured || unlocked);
    final name = target.label;
    final subtitle = !_configured && !unlocked ? '请先用主密码解锁「$name」。' : name;
    return KSwitchRow(
      key: const Key('quick-unlock-switch'),
      title: method == null ? '快速解锁' : '使用 $method',
      subtitle: subtitle,
      value: _configured,
      onChanged: canToggle ? _toggleQuickUnlock : null,
    );
  }

  Widget _clipboard() => _SettingsSection(
    title: '自动清除',
    child: KSelectRow(
      key: const Key('settings-clipboard-time'),
      title: '清除从本应用复制的敏感内容',
      value: _settings.clipboardTimeout,
      options: _clipboardOptions,
      onChanged: (timeout) {
        if (_settings.clipboardTimeout != timeout) {
          _saved(setClipboardTimeout(timeout: timeout));
        }
      },
    ),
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
          child: Text(
            title,
            style: ui
                .style(ui.type.fieldLabel, color: ui.colors.onSurfaceVariant)
                .copyWith(fontWeight: FontWeight.w600),
          ),
        ),
        const SizedBox(height: KSpace.sm),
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
    return ClipRRect(
      borderRadius: BorderRadius.circular(KRadius.row),
      child: ColoredBox(
        color: c.container,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final (index, child) in children.indexed) ...[
              if (index != 0) Divider(height: KStroke.border, color: c.outline),
              child,
            ],
          ],
        ),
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

class _PaletteGrid extends StatelessWidget {
  const _PaletteGrid({required this.compact, required this.children});

  final bool compact;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final columns = compact ? 2 : 3;
    return Column(
      spacing: KSpace.sm,
      children: [
        for (var start = 0; start < children.length; start += columns)
          IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: KSpace.sm,
              children: [
                for (final child in children.skip(start).take(columns))
                  Expanded(child: child),
              ],
            ),
          ),
      ],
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
