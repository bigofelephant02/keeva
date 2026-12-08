// 应用设置（product.md §11）。桌面窗口与移动端路由共用设置内容。

import 'dart:async';

import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/services.dart'
    show LogicalKeyboardKey, MissingPluginException, PlatformException;
import 'package:material_ui/material_ui.dart';

import '../host/effect_host.dart';
import '../platform/platform_channel.dart';
import '../src/rust/api/access.dart';
import '../src/rust/api/diagnostics.dart';
import '../src/rust/api/remote.dart' show listConnections;
import '../src/rust/api/session.dart';
import '../src/rust/api/vault.dart';
import '../src/rust/api/workspace.dart';
import '../src/rust/api/workspace_save.dart';
import '../theme/theme.dart';
import '../ui/glyphs.dart';
import '../ui/settings_section.dart';
import '../ui/ui.dart';
import 'access_feedback.dart';
import 'autofill_settings.dart';
import 'diagnostics_settings.dart';
import 'native_menu.dart';
import 'remote_settings.dart';
import 'workspace_library_settings.dart';

class AppSettingsPage extends StatefulWidget {
  const AppSettingsPage({
    super.key,
    required this.host,
    this.standaloneWindow = false,
    this.windowArguments,
    this.platform = const PlatformChannel(),
  });

  final EffectHost host;
  final bool standaloneWindow;
  final Stream<String>? windowArguments;
  final PlatformChannel platform;

  @override
  State<AppSettingsPage> createState() => AppSettingsPageState();
}

enum _Category {
  appearance('外观', IdentityGlyph.palette),
  security('安全', IdentityGlyph.lock),
  clipboard('剪贴板', IdentityGlyph.clipboard),
  remote('远端存储', null),
  autofill('自动填充', IdentityGlyph.key),
  diagnostics('诊断日志', IdentityGlyph.terminal),
  general('常规', IdentityGlyph.vault, LibrarySettingsSection.general),
  history('条目历史', null, LibrarySettingsSection.history),
  credentials('解锁凭据', IdentityGlyph.lock, LibrarySettingsSection.credentials);

  const _Category(this.title, this.glyph, [this.section]);

  final String title;
  final IdentityGlyph? glyph;
  final LibrarySettingsSection? section;

  (Color, Color) mark(KColors c) => switch (this) {
    appearance || remote || general => (c.blueC, c.onBlueC),
    autofill || history => (c.orangeC, c.onOrangeC),
    security => (c.tealC, c.onTealC),
    diagnostics => (c.neutralC, c.onNeutralC),
    clipboard || credentials => (c.roseC, c.onRoseC),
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

const _materialLabels = {
  SurfaceMaterialView.liquid: '高通透液态',
  SurfaceMaterialView.standard: '标准材质',
};

const _packs = {
  IconPackView.solar: (KIconPack.solar, 'Solar 双层'),
  IconPackView.phosphor: (KIconPack.phosphor, 'Phosphor 双色'),
  IconPackView.mingcute: (KIconPack.mingcute, 'MingCute 柔润'),
  IconPackView.hugeicons: (KIconPack.hugeicons, 'Hugeicons'),
};

String _colorStyleLabel(ColorStyleView style) => switch (style) {
  ColorStyleView.ocean => '蔚蓝星海',
  ColorStyleView.violet => '暮光鸢尾',
  ColorStyleView.emerald => '翡翠森境',
  ColorStyleView.terracotta => '落日陶红',
  ColorStyleView.amber => '琥珀流金',
  ColorStyleView.berry => '浆果玫瑰',
};

class AppSettingsPageState extends State<AppSettingsPage> {
  late final StreamSubscription<EventView> _events;
  late final AppLifecycleListener _lifecycle;
  late AppSettingsView _settings;
  late AccessView _access;
  late final StreamSubscription<void> _updates;
  StreamSubscription<String>? _windowArguments;
  bool get _configured => _access.actions.any(
    (a) => a.kind == AccessIntentKind.quickUnlock && a.id == _access.target?.id,
  );
  bool _busy = false;
  int _remoteConnectionCount = 0;
  String? _session;
  LibrarySettingsView? _library;
  SaveBlockKindView? _saveBlock;
  bool _writable = false;
  bool _libraryBusy = false;
  bool _applicationBusy = false;
  LibrarySettingsSection? _librarySection;
  GlobalKey<LibrarySettingsDetailState> _libraryKey = GlobalKey();

  _Category _selected = _Category.appearance;
  bool? _wasCompact;
  bool _compactDetail = false;
  final _navScope = FocusScopeNode(
    debugLabel: 'settings-navigation',
    traversalEdgeBehavior: TraversalEdgeBehavior.parentScope,
  );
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
    _windowArguments = widget.windowArguments?.listen((argument) {
      if (argument == 'vault-general') _openVaultGeneral();
    });
    _events = widget.host.events.listen(_onEvent);
    _updates = widget.host.changes.listen((_) => _refresh());
    _lifecycle = AppLifecycleListener(onResume: _refresh, onShow: _refresh);
    _readSettings();
  }

  @override
  void dispose() {
    _windowArguments?.cancel();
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
    _remoteConnectionCount = listConnections().length;
    _access = accessView();
    String? session;
    LibrarySettingsView? library;
    var writable = false;
    SaveBlockKindView? saveBlock;
    if (_access.phase == AccessPhase.unlocked && _access.target != null) {
      try {
        final start = workspaceStart(navigationDepth: 0);
        library = workspaceLibrarySettings(session: start.session);
        session = start.session;
        writable = start.writeRestriction == null;
        saveBlock = saveBlockKind();
      } on OpenErrorView {
        // The workspace was closed before its projection could be read.
      } on DraftSaveIssueView {
        // The session changed before the settings projection could be read.
      }
    }
    if (_session != null && session != _session) {
      _selected = _Category.appearance;
      _librarySection = null;
      _libraryKey = GlobalKey();
      _libraryBusy = false;
      if (_wasCompact != true || _compactDetail) {
        _focusAfterLayout(_detailHeading);
      }
    }
    _session = session;
    _library = library;
    _writable = writable;
    _saveBlock = saveBlock;
  }

  void _refresh() {
    if (mounted) setState(_readSettings);
  }

  void _onEvent(EventView e) {
    switch (e) {
      case EventView_QuickUnlockEnabled():
        _busy = false;
      case EventView_QuickUnlockEnableFailed(:final error):
        _busy = false;
        _toast(switch (error) {
          QuickUnlockErrorView.unavailable => quickUnlockUnavailableNotice(
            _access.biometric,
          ),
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

  void _toast(String text, {KToastTone tone = KToastTone.error}) {
    if (mounted) showToast(context, text, tone: tone);
  }

  void _saved(bool persisted) {
    _refresh();
    if (persisted) {
      widget.host.notifyChanged();
    } else {
      _toast('未能保存设置。');
    }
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

  void _applicationBusyChanged(bool value) {
    if (mounted) setState(() => _applicationBusy = value);
  }

  bool get _settingsBusy => _busy || _libraryBusy || _applicationBusy;

  bool get _modal {
    if (ModalRoute.of(context)?.isCurrent != true) return true;
    final focus = FocusManager.instance.primaryFocus?.context;
    return focus != null && MenuController.maybeOf(focus)?.isOpen == true;
  }

  bool get _canRequestClose => !_settingsBusy && !_modal;

  void _openVaultGeneral() {
    if (!_canRequestClose) return;
    _refresh();
    if (_library != null) _openCategory(_Category.general);
  }

  Future<void> _onMenuAction(String action) async {
    switch (action) {
      case 'vaultSettings':
        _openVaultGeneral();
      case 'closeWindow':
        await _closeWindow();
    }
  }

  Future<bool> canLeave() async {
    if (!_canRequestClose) return false;
    final detail = _libraryKey.currentState;
    return detail == null || await detail.canLeave();
  }

  Future<void> _leaveRoute() async {
    if (Navigator.canPop(context) &&
        await canLeave() &&
        mounted &&
        ModalRoute.of(context)?.isCurrent == true) {
      Navigator.pop(context);
    }
  }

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
    if (_settingsBusy ||
        _libraryKey.currentState?.finishFieldEditing() == false) {
      return;
    }
    final compact = _wasCompact == true;
    final target = compact && category == _Category.history
        ? _Category.general
        : category;
    final inlineOnHome =
        compact &&
        (target == _Category.security || target == _Category.clipboard);
    setState(() {
      _selected = target;
      _librarySection = target.section ?? _librarySection;
      _compactDetail = !inlineOnHome;
    });
    if (compact && _compactDetail) _focusAfterLayout(_detailHeading);
  }

  void _returnToCategories() {
    if (_settingsBusy ||
        _libraryKey.currentState?.finishFieldEditing() == false) {
      return;
    }
    setState(() => _compactDetail = false);
    _focusAfterLayout(_navFocus[_selected]!);
  }

  void _syncLayout(bool compact) {
    if (compact == _wasCompact) return;
    if (compact && _wasCompact != null) {
      if (_selected == _Category.history) {
        _selected = _Category.general;
        _librarySection = LibrarySettingsSection.general;
      }
      if (_selected == _Category.security || _selected == _Category.clipboard) {
        _compactDetail = false;
        if (_detailHeading.hasFocus) _focusAfterLayout(_navFocus[_selected]!);
      } else {
        // 收起侧栏后，保留当前详情并移出已隐藏的导航焦点。
        _compactDetail = true;
        if (_navScope.hasFocus) _focusAfterLayout(_detailHeading);
      }
    } else if (!compact && _backFocus.hasFocus) {
      _focusAfterLayout(_navFocus[_selected]!);
    }
    _wasCompact = compact;
  }

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    final page = KWindowChrome.systemOverlay(
      brightness: Theme.of(context).brightness,
      child: Scaffold(
        resizeToAvoidBottomInset: false,
        backgroundColor: ui.colors.surface,
        body: KAmbientCanvas.settings(
          child: LayoutBuilder(
            builder: (context, box) {
              final phone =
                  ui.touch &&
                  MediaQuery.sizeOf(context).shortestSide < KBreakpoint.medium;
              final compact = phone || box.maxWidth < KBreakpoint.medium;
              _syncLayout(compact);
              final detailOnly = compact && _compactDetail;
              final showDetail = !compact || detailOnly;
              final navWidth = compact ? box.maxWidth : KLayout.settingsSidebar;
              return PopScope<Object?>(
                canPop:
                    !detailOnly && !_settingsBusy && _librarySection == null,
                onPopInvokedWithResult: (popped, _) {
                  if (popped) return;
                  if (detailOnly) {
                    _returnToCategories();
                  } else {
                    unawaited(_leaveRoute());
                  }
                },
                child: CallbackShortcuts(
                  bindings: {
                    if (widget.standaloneWindow)
                      const SingleActivator(LogicalKeyboardKey.escape):
                          _closeWindow
                    else if (!_settingsBusy &&
                        (detailOnly || Navigator.canPop(context)))
                      const SingleActivator(LogicalKeyboardKey.escape):
                          detailOnly ? _returnToCategories : _leaveRoute,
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
                            child: ColoredBox(
                              color: ui.liquid
                                  ? ui.colors.surface.withValues(
                                      alpha:
                                          KStateOpacity.settingsDetailSurface,
                                    )
                                  : Colors.transparent,
                              child: Stack(
                                fit: StackFit.expand,
                                children: [
                                  KWindowChrome.titlebarDragBand(context),
                                  _detail(ui, compact, detailOnly),
                                ],
                              ),
                            ),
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
      ),
    );
    if (!widget.standaloneWindow) return page;
    return NativeMenuHost(
      host: widget.host,
      platform: widget.platform,
      contextForMenu: () => NativeMenuContext(
        window: 'settings',
        modal: _modal,
        busy: _settingsBusy,
        session: _session,
      ),
      onAction: _onMenuAction,
      child: page,
    );
  }

  String? _categorySummary(_Category category) {
    switch (category) {
      case _Category.appearance:
        return '${_colorStyleLabel(_settings.colorStyle)} · ${_modeLabels[_settings.appearanceMode]}';
      case _Category.general:
        final library = _library;
        if (library == null) return null;
        final name = library.name ?? _access.target?.label ?? '当前密码库';
        final hist = library.historyEnabled
            ? (library.historyMaxItems != null
                  ? '历史 ${library.historyMaxItems} 条'
                  : '保留历史')
            : '不保留历史';
        return '$name · $hist';
      case _Category.credentials:
        return _access.target?.keyFileName != null ? '主密码 · 密钥文件' : '主密码';
      case _Category.remote:
        return _remoteConnectionCount > 0
            ? '已连接 $_remoteConnectionCount 个'
            : (_settings.dropboxEnabled ? 'Dropbox 已开启' : '未连接');
      case _Category.diagnostics:
        final status = diagnosticStatus();
        if (!status.enabled) return '未开启';
        return status.hasLogs == true ? '已开启 · 有日志' : '已开启';
      default:
        return null;
    }
  }

  Widget _categories(KUi ui, bool compact) {
    final c = ui.colors;
    final hasAutofill = defaultTargetPlatform == TargetPlatform.macOS;
    final categories = Semantics(
      key: Key(
        compact ? 'settings-category-list' : 'settings-category-sidebar',
      ),
      container: true,
      explicitChildNodes: true,
      label: '设置分类',
      child: compact
          ? Column(
              children: [
                _categoryGroup(ui, true, '外观', const [_Category.appearance]),
                const SizedBox(height: KSpace.lg),
                SettingsSection(
                  title: '安全与剪贴板',
                  child: SettingsRows(
                    radius: KRadius.settingsCategoryGroup,
                    children: [
                      _quickUnlock(),
                      _idleSelectRow(),
                      _sleepSwitchRow(ui),
                      _clipboardSelectRow(),
                    ],
                  ),
                ),
                const SizedBox(height: KSpace.lg),
                _categoryGroup(ui, true, '远端存储', const [_Category.remote]),
                if (_library case final library?) ...[
                  const SizedBox(height: KSpace.lg),
                  _categoryGroup(
                    ui,
                    true,
                    '当前密码库 · ${library.name ?? _access.target!.label}',
                    const [_Category.general, _Category.credentials],
                    readOnly: !_writable,
                  ),
                ],
                const SizedBox(height: KSpace.lg),
                _categoryGroup(ui, true, hasAutofill ? '诊断与工具' : '诊断', [
                  if (hasAutofill) _Category.autofill,
                  _Category.diagnostics,
                ]),
              ],
            )
          : Column(
              children: [
                _categoryGroup(
                  ui,
                  false,
                  '应用',
                  _Category.values.where(
                    (category) =>
                        category.section == null &&
                        (category != _Category.autofill || hasAutofill),
                  ),
                ),
                if (_library case final library?) ...[
                  const SizedBox(height: KSpace.lg),
                  _categoryGroup(
                    ui,
                    false,
                    '当前密码库 · ${library.name ?? _access.target!.label}',
                    _Category.values.where((c) => c.section != null),
                    readOnly: !_writable,
                  ),
                ],
              ],
            ),
    );
    final chrome = KWindowChrome.directionalPaddingOf(context);
    final vertical = ui.touch ? KSpace.xl : KSpace.lg;
    final (horizontal, endInset) = switch ((compact, ui.touch)) {
      (true, _) => (KSpace.compactSettingsInset, chrome.end),
      (false, true) => (KSpace.md, 0.0),
      (false, false) => (KSpace.sm, KStroke.border),
    };
    final topBar = KWindowChrome.topBarSpacing(context, fallback: vertical);
    final list = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (chrome.top > 0)
          SizedBox(height: chrome.top, child: const KWindowDragArea()),
        Expanded(
          child: ListView(
            key: const PageStorageKey('settings-category-scroll'),
            primary: false,
            padding: EdgeInsetsDirectional.fromSTEB(
              horizontal + chrome.start,
              topBar - chrome.top,
              horizontal + endInset,
              vertical + chrome.bottom,
            ),
            children: [
              if (compact) ...[
                Row(
                  children: [
                    Expanded(
                      child: Semantics(
                        header: true,
                        child: Text(
                          '设置',
                          style: ui.style(
                            ui.touch
                                ? KTypeTokens.pageTitle
                                : KTypeTokens.dialogTitle,
                          ),
                        ),
                      ),
                    ),
                    if (Navigator.canPop(context))
                      KIconAction(
                        key: const Key('settings-return'),
                        label: '关闭设置',
                        glyph: Glyph.close,
                        style: KIconActionStyle.liquidToolbar,
                        onPressed: _leaveRoute,
                      ),
                  ],
                ),
                SizedBox(height: ui.touch ? KSpace.xl : KSpace.md),
              ],
              categories,
            ],
          ),
        ),
      ],
    );
    if (compact) {
      return ColoredBox(
        color: ui.liquid ? Colors.transparent : c.surface,
        child: list,
      );
    }
    return KGlassSurface.sidebar(
      ui,
      child: DecoratedBox(
        decoration: BoxDecoration(
          border: BorderDirectional(end: BorderSide(color: c.outline)),
        ),
        child: list,
      ),
    );
  }

  Widget _categoryGroup(
    KUi ui,
    bool compact,
    String title,
    Iterable<_Category> items, {
    bool readOnly = false,
  }) {
    final rows = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (index, category) in items.indexed) ...[
          if (index != 0)
            compact
                ? Divider(
                    height: KStroke.border,
                    indent: KSpace.settingsCategoryDividerStart,
                    endIndent: KSpace.settingsCategoryDividerEnd,
                    color: ui.colors.outline,
                  )
                : const SizedBox(height: KSpace.xs),
          _categoryItem(ui, category, compact),
        ],
      ],
    );
    final pointerSidebar = !compact && !ui.touch;
    final style = ui.style(
      pointerSidebar ? KTypeTokens.settingsCategoryGroup : ui.type.fieldLabel,
      color: ui.colors.onSurfaceVariant,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: pointerSidebar ? KSpace.xs : KSpace.sm,
      children: [
        Padding(
          padding: EdgeInsets.symmetric(
            horizontal: pointerSidebar ? KSpace.rowGap : KSpace.sm,
            vertical: pointerSidebar ? KSpace.settingsGroupPadV : 0,
          ),
          child: Semantics(
            header: true,
            child: Row(
              spacing: KSpace.xs,
              children: [
                Flexible(
                  child: Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: style.copyWith(fontWeight: KTypeTokens.semibold),
                  ),
                ),
                if (readOnly)
                  DecoratedBox(
                    decoration: BoxDecoration(
                      color: ui.colors.containerHigh,
                      borderRadius: BorderRadius.circular(KRadius.tag),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: KSpace.sm,
                      ),
                      child: Text('只读', style: style),
                    ),
                  ),
              ],
            ),
          ),
        ),
        compact
            ? SettingsRows(
                radius: KRadius.settingsCategoryGroup,
                children: [rows],
              )
            : rows,
      ],
    );
  }

  Widget _categoryItem(KUi ui, _Category category, bool compact) {
    final (fill, ink) = category.mark(ui.colors);
    final title = compact && category == _Category.general
        ? '常规与条目历史'
        : category.title;
    return KNavigationItem(
      key: Key('settings-category-${category.name}'),
      label: title,
      subtitle: compact ? _categorySummary(category) : null,
      drillIn: compact,
      glyph: category.glyph,
      actionGlyph: category == _Category.history
          ? Glyph.timer
          : category == _Category.remote
          ? Glyph.providerWebdav
          : null,
      iconFill: fill,
      iconInk: ink,
      selected: !compact && category == _selected,
      focusNode: _navFocus[category],
      onPressed: _settingsBusy ? null : () => _openCategory(category),
    );
  }

  Widget _detail(KUi ui, bool compact, bool showBack) {
    final chrome = KWindowChrome.directionalPaddingOf(context);
    final inset = compact ? KSpace.compactSettingsInset : KSpace.settingsInset;
    final routeBack = !compact && Navigator.canPop(context);
    final contentPadding = EdgeInsetsDirectional.fromSTEB(
      inset + (compact ? chrome.start : 0),
      KSpace.xs,
      inset + chrome.end,
      KSpace.lg + chrome.bottom,
    );
    final detailTitle = compact && _selected == _Category.general
        ? '常规与条目历史'
        : _selected.title;
    return Align(
      alignment: AlignmentDirectional.topStart,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: KLayout.editorMax),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: EdgeInsetsDirectional.fromSTEB(
                inset + (compact ? chrome.start : 0),
                KWindowChrome.topBarSpacing(
                  context,
                  fallback: !compact && !ui.touch ? KSpace.rowGap : KSpace.xs,
                ),
                inset + chrome.end,
                KSpace.sm,
              ),
              child: KPageHeader(
                compact: compact && showBack,
                title: detailTitle,
                titleKey: Key('settings-detail-${_selected.name}'),
                titleFocusNode: _detailHeading,
                leading: showBack
                    ? (compact
                          ? KIconAction(
                              key: const Key('settings-back'),
                              label: '返回设置',
                              glyph: Glyph.back,
                              style: KIconActionStyle.liquidToolbar,
                              focusNode: _backFocus,
                              onPressed: _settingsBusy
                                  ? null
                                  : _returnToCategories,
                            )
                          : KButton(
                              '返回设置',
                              key: const Key('settings-back'),
                              kind: KButtonKind.quiet,
                              glyph: Glyph.back,
                              focusNode: _backFocus,
                              onPressed: _settingsBusy
                                  ? null
                                  : _returnToCategories,
                            ))
                    : null,
                trailing: routeBack
                    ? KIconAction(
                        key: const Key('settings-return'),
                        label: '关闭设置',
                        glyph: Glyph.close,
                        onPressed: _leaveRoute,
                      )
                    : null,
              ),
            ),
            Expanded(
              child: Stack(
                fit: StackFit.expand,
                children: [
                  if (_selected.section == null)
                    ListView(
                      key: PageStorageKey(
                        'settings-detail-scroll-${_selected.name}',
                      ),
                      primary: false,
                      padding: contentPadding,
                      children: [
                        switch (_selected) {
                          _Category.appearance => _appearance(ui, compact),
                          _Category.security => _security(ui),
                          _Category.clipboard => _clipboard(),
                          _Category.remote => RemoteSettings(
                            host: widget.host,
                            onBusyChanged: _applicationBusyChanged,
                          ),
                          _Category.autofill => AutofillSettings(
                            host: widget.host,
                            onBusyChanged: _applicationBusyChanged,
                          ),
                          _Category.diagnostics => DiagnosticsSettings(
                            host: widget.host,
                            onBusyChanged: _applicationBusyChanged,
                          ),
                          _ => throw StateError(
                            'Expected an application category',
                          ),
                        },
                      ],
                    ),
                  if (_librarySection case final section?)
                    Offstage(
                      offstage: _selected.section == null,
                      child: ExcludeFocus(
                        excluding: _selected.section == null,
                        child: LibrarySettingsDetail(
                          compact: compact,
                          contentPadding: contentPadding,
                          key: _libraryKey,
                          session: _session!,
                          settings: _library!,
                          section: section,
                          active:
                              _selected.section != null &&
                              (!compact || showBack),
                          writable: _writable,
                          saveBlock: _saveBlock,
                          host: widget.host,
                          fileName: _access.target!.fileName,
                          keyFileName: _access.target!.keyFileName,
                          onRefresh: _refresh,
                          onOpenCredentials: () =>
                              _openCategory(_Category.credentials),
                          onBusyChanged: (busy) =>
                              setState(() => _libraryBusy = busy),
                        ),
                      ),
                    ),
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
        SettingsSection(
          title: '配色主题',
          child: _ChoiceGrid(
            columns: compact ? 2 : 3,
            children: [
              for (final style in ColorStyleView.values)
                KChoice(
                  key: Key('settings-palette-${style.name}'),
                  label: _colorStyleLabel(style),
                  selected: _settings.colorStyle == style,
                  onPressed: () {
                    if (_settings.colorStyle != style) {
                      _saved(setColorStyle(style: style));
                    }
                  },
                  preview: _PalettePreview(
                    compact: compact,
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
        SettingsSection(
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
        SizedBox(height: ui.touch ? KSpace.xl : KSpace.lg),
        SettingsSection(
          title: '表面材质',
          child: KSegmentedChoice(
            options: _materialLabels,
            optionKeys: {
              for (final value in _materialLabels.keys)
                value: Key('settings-material-${value.name}'),
            },
            selected: _settings.surfaceMaterial,
            settingsStyle: true,
            onSelected: (value) {
              if (_settings.surfaceMaterial != value) {
                _saved(setSurfaceMaterial(material: value));
              }
            },
          ),
        ),
        SizedBox(height: ui.touch ? KSpace.xl : KSpace.lg),
        SettingsSection(
          title: '图标风格',
          child: _ChoiceGrid(
            columns: 2,
            children: [
              for (final MapEntry(key: pack, value: (style, label))
                  in _packs.entries)
                KChoice(
                  key: Key('settings-pack-${pack.name}'),
                  label: label,
                  selected: _settings.iconPack == pack,
                  trailingCheck: true,
                  preview: Wrap(
                    spacing: KSpace.xs,
                    runSpacing: KSpace.xs,
                    children: [
                      for (final (glyph, fill, ink) in [
                        (
                          IdentityGlyph.vault,
                          ui.colors.blueC,
                          ui.colors.onBlueC,
                        ),
                        (
                          IdentityGlyph.lock,
                          ui.colors.tealC,
                          ui.colors.onTealC,
                        ),
                        (
                          IdentityGlyph.star,
                          ui.colors.orangeC,
                          ui.colors.onOrangeC,
                        ),
                      ])
                        DecoratedBox(
                          decoration: BoxDecoration(
                            color: fill,
                            borderRadius: BorderRadius.circular(KRadius.tag),
                          ),
                          child: SizedBox.square(
                            dimension: KIconSize.lg,
                            child: Center(
                              child: IdentityGlyphIcon(
                                glyph,
                                pack: style,
                                color: ink,
                                size: KIconSize.md,
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                  onPressed: () {
                    if (_settings.iconPack != pack) {
                      _saved(setIconPack(pack: pack));
                    }
                  },
                ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _idleSelectRow() => KSelectRow(
    key: const Key('settings-idle'),
    fill: Colors.transparent,
    title: '闲置后锁定',
    value: _settings.idleTimeout,
    options: _idleOptions,
    onChanged: (timeout) {
      if (_settings.idleTimeout != timeout) {
        _saved(setIdleTimeout(timeout: timeout));
      }
    },
  );

  Widget _sleepSwitchRow(KUi ui) => KSwitchRow(
    key: const Key('settings-lock-on-screen-sleep'),
    fill: Colors.transparent,
    title: ui.touch ? '锁屏或切到后台时锁定' : '锁屏或睡眠时锁定',
    value: _settings.lockOnScreenSleep,
    onChanged: (on) => _saved(setLockOnScreenSleep(enabled: on)),
  );

  Widget _clipboardSelectRow() => KSelectRow(
    key: const Key('settings-clipboard-time'),
    fill: Colors.transparent,
    title: '清除复制的敏感内容',
    value: _settings.clipboardTimeout,
    options: _clipboardOptions,
    onChanged: (timeout) {
      if (_settings.clipboardTimeout != timeout) {
        _saved(setClipboardTimeout(timeout: timeout));
      }
    },
  );

  Widget _security(KUi ui) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      SettingsSection(
        title: '快速解锁',
        child: SettingsRows(children: [_quickUnlock()]),
      ),
      SizedBox(height: ui.touch ? KSpace.xl : KSpace.lg),
      SettingsSection(
        title: '自动锁定',
        child: SettingsRows(children: [_idleSelectRow(), _sleepSwitchRow(ui)]),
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
      fill: Colors.transparent,
      title: quickUnlockSwitchTitle(_access.biometric),
      subtitle: subtitle,
      value: _configured,
      onChanged: canToggle ? _toggleQuickUnlock : null,
    );
  }

  Widget _clipboard() => SettingsSection(
    title: '自动清除',
    child: SettingsRows(children: [_clipboardSelectRow()]),
  );
}

class _SettingsNote extends StatelessWidget {
  const _SettingsNote(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    return ConstrainedBox(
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
    );
  }
}

class _ChoiceGrid extends StatelessWidget {
  const _ChoiceGrid({required this.columns, required this.children});

  final int columns;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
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
  const _PalettePreview({required this.colors, required this.compact});

  final KColors colors;
  final bool compact;

  Widget _sheetContents() => ColoredBox(
    color: colors.surface,
    child: Padding(
      padding: const EdgeInsets.all(KSpace.settingsPaletteInset),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          FractionallySizedBox(
            widthFactor: KLayout.settingsPaletteLineFraction,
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
                if (index != 0)
                  const SizedBox(width: KSpace.settingsPaletteSwatchGap),
                Expanded(
                  child: _PreviewMark(
                    color: color,
                    height: KLayout.settingsPaletteSwatchHeight,
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: KSpace.xs),
          FractionallySizedBox(
            widthFactor: KLayout.settingsPaletteLineFraction,
            child: _PreviewMark(color: colors.outline),
          ),
        ],
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: compact
          ? KLayout.settingsPalettePreviewCompactHeight
          : KLayout.settingsPalettePreviewHeight,
      child: DecoratedBox(
        position: DecorationPosition.foreground,
        decoration: BoxDecoration(
          border: Border.all(color: colors.outline),
          borderRadius: BorderRadius.circular(KRadius.chip),
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(KRadius.chip),
          child: compact
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    ColoredBox(
                      color: colors.container,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: KSpace.sm,
                          vertical: KSpace.settingsPaletteInset,
                        ),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            SizedBox(
                              width: KControlShared.paletteHeaderDot,
                              child: _PreviewMark(color: colors.primary),
                            ),
                            Expanded(
                              child: Center(
                                child: FractionallySizedBox(
                                  widthFactor: KLayout
                                      .settingsPaletteHeaderTitleFraction,
                                  child: _PreviewMark(color: colors.outline),
                                ),
                              ),
                            ),
                            SizedBox(
                              width: KControlShared.paletteHeaderEnd,
                              child: _PreviewMark(color: colors.outline),
                            ),
                          ],
                        ),
                      ),
                    ),
                    Expanded(child: _sheetContents()),
                  ],
                )
              : LayoutBuilder(
                  builder: (context, box) => Row(
                    children: [
                      SizedBox(
                        width:
                            box.maxWidth * KLayout.settingsPaletteRailFraction,
                        child: ColoredBox(
                          color: colors.container,
                          child: Padding(
                            padding: const EdgeInsets.all(
                              KSpace.settingsPaletteInset,
                            ),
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
                      Expanded(child: _sheetContents()),
                    ],
                  ),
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
