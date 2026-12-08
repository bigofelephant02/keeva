import 'dart:math' show max;

import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/services.dart'
    show KeyEvent, KeyUpEvent, LogicalKeyboardKey;
import 'package:material_ui/material_ui.dart';

import '../host/effect_host.dart' show usesDesktopWindows;
import '../src/rust/api/access.dart';
import '../src/rust/api/remote.dart';
import '../src/rust/api/session.dart' show CreateDestinationView, OpenErrorView;
import '../src/rust/api/vault.dart'
    show UnavailableReasonView, passwordStrength;
import '../theme/theme.dart';
import '../ui/glyphs.dart' show Glyph, GlyphIcon, IdentityGlyph;
import '../ui/ui.dart';
import 'access_feedback.dart';
import 'remote_sources.dart';
import 'vault_info_panel.dart';

part 'create_vault.dart';

extension on VaultSummary {
  bool get unavailable => unavailableReason != null;
  bool get needsFileAccess =>
      unavailableReason == UnavailableReasonView.permissionDenied;
}

class UnlockPage extends StatefulWidget {
  const UnlockPage({
    super.key,
    required this.view,
    required this.onIntent,
    required this.onCreate,
    this.dropboxEnabled = false,
    this.onRemoteSources,
    this.onRemoteProvider,
    this.onReauthorizeWebdav,
  });

  final AccessView view;
  final ValueChanged<AccessIntent> onIntent;
  final VoidCallback onCreate;
  final bool dropboxEnabled;
  final VoidCallback? onRemoteSources;
  final ValueChanged<ConnectionKindView>? onRemoteProvider;
  final ValueChanged<String>? onReauthorizeWebdav;

  @override
  State<UnlockPage> createState() => _UnlockPageState();
}

class _UnlockPageState extends State<UnlockPage> with TickerProviderStateMixin {
  final _password = TextEditingController();
  BigInt? _editedSinceIssue;
  bool _revealPassword = false;

  String? get _selected => widget.view.target?.id;
  List<VaultSummary> get _recent => widget.view.recent;
  bool get _restoring => widget.view.phase == AccessPhase.restoring;
  bool get _busy =>
      widget.view.phase == AccessPhase.unlocking ||
      widget.view.phase == AccessPhase.checking;
  void _send(AccessIntentKind kind, {String? id, String? secret}) =>
      widget.onIntent(AccessIntent(kind: kind, id: id, secret: secret));

  AccessAction? _action(AccessIntentKind kind, String? id) {
    for (final action in widget.view.actions) {
      if (action.kind == kind && action.id == id) return action;
    }
    return null;
  }

  bool _enabled(AccessIntentKind kind, [String? id]) =>
      _action(kind, id)?.enabled ?? false;

  @override
  void initState() {
    super.initState();
    _hold;
  }

  @override
  void didUpdateWidget(UnlockPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    final changedTarget = oldWidget.view.target?.id != _selected;
    final issue = widget.view.issue;
    if (changedTarget) {
      _password.clear();
      _editedSinceIssue = null;
      _revealPassword = false;
    }
    final nextIssue =
        issue != null && oldWidget.view.issue?.serial != issue.serial;
    final finished =
        oldWidget.view.phase == AccessPhase.unlocking &&
        widget.view.phase == AccessPhase.locked;
    final changedAccess =
        oldWidget.view.target?.unavailable != widget.view.target?.unavailable;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _sheetTick.value++;
    });
    if (!changedTarget && !nextIssue && !finished && !changedAccess) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (nextIssue && widget.view.issue?.serial == issue.serial) {
        final message = accessToastText(
          issue,
          biometricName(widget.view.biometric),
          unavailableReason: widget.view.target?.unavailableReason,
        );
        if (message != null) {
          KStatusToast.show(context, message, tone: KToastTone.error);
        }
      }
      if (_selected != null &&
          (changedTarget ||
              changedAccess ||
              finished ||
              (nextIssue &&
                  (issue.kind == AccessIssueKind.requiresPassword ||
                      issue.kind == AccessIssueKind.quick ||
                      issue.kind == AccessIssueKind.password)))) {
        _focusCurrentTarget();
      }
    });
  }

  @override
  Widget build(BuildContext context) => KWindowChrome.systemOverlay(
    brightness: Theme.of(context).brightness,
    child: PopScope<Object?>(
      canPop: !_menu.isOpen && _info == null,
      onPopInvokedWithResult: (popped, _) {
        if (popped) return;
        if (_info != null) {
          _closeInfo(restoreFocus: true);
        } else if (_menu.isOpen) {
          _menu.close();
        }
      },
      child: _animatedAccess(context),
    ),
  );

  void _open() => _send(AccessIntentKind.openFile);
  void _forget(String id) => _send(AccessIntentKind.forgetRecent, id: id);
  void _unlock() {
    if (_action(AccessIntentKind.unlockWithPassword, _selected)?.enabled !=
        true) {
      return;
    }
    final text = _password.text;
    _password.clear();
    setState(() => _revealPassword = false);
    _send(AccessIntentKind.unlockWithPassword, id: _selected, secret: text);
  }

  /// 冷启动淡入，加载/欢迎/解锁/新建之间交叉淡入，避免一闪而过的硬切。
  /// 减少动态效果时不做动画。
  // 闪屏最短停留，避免 Rust 读得快时一闪而过。
  // 用动画控制器计时（而非 Timer），停留期间持续出帧，pumpAndSettle 也能等到它结束。
  late final AnimationController _hold =
      AnimationController(vsync: this, duration: KDurations.splashHold)
        ..forward().whenCompleteOrCancel(() {
          if (mounted) setState(() => _splashHold = false);
        });
  bool _splashHold = true;

  /// 开场时标志移到表单位置，表单随后淡入。
  late final AnimationController _intro = AnimationController(
    vsync: this,
    duration: KDurations.logoTravel,
  );
  bool _introStarted = false;
  final _formLogo = GlobalKey();

  bool _introDone(BuildContext context) =>
      MediaQuery.disableAnimationsOf(context) || _intro.isCompleted;

  /// 冷启动闪屏 → 标志移位进入解锁/新建页。之后各状态间不做整页动画。
  Widget _animatedAccess(BuildContext context) {
    final still = MediaQuery.disableAnimationsOf(context);
    if (still) _splashHold = false;
    final splash = _restoring || _splashHold;
    if (!splash && !still && !_introStarted) {
      _introStarted = true;
      // 先让表单布局一帧，量到目标位置再起飞。
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _intro.forward();
      });
    }
    return LayoutBuilder(
      builder: (context, box) => AnimatedBuilder(
        animation: _intro,
        builder: (context, _) {
          final done = !splash && _introDone(context);
          final t = splash ? 0.0 : (still ? 1.0 : _intro.value);
          final fly = Curves.easeInOutCubic.transform(t);
          final formT = const Interval(
            KBrand.formRevealStartFraction,
            1,
            curve: Curves.easeOut,
          ).transform(t);
          final start = Rect.fromCenter(
            center: box.biggest.center(Offset.zero),
            width: KBrand.markSplash,
            height: KBrand.markSplash,
          );
          // 目标取上一帧表单标志的位置（表单居中，不随开场移动）。
          var target = start;
          final logo =
              _formLogo.currentContext?.findRenderObject() as RenderBox?;
          final stack = context.findRenderObject() as RenderBox?;
          if (logo != null && logo.hasSize && stack != null && stack.hasSize) {
            target =
                logo.localToGlobal(Offset.zero, ancestor: stack) & logo.size;
          }
          final rect = Rect.lerp(start, target, fly)!;
          return Stack(
            fit: StackFit.expand,
            children: [
              KWindowChrome.titlebarDragBand(context),
              if (!splash)
                Positioned.fill(
                  child: Opacity(
                    opacity: formT,
                    child: Transform.translate(
                      offset: Offset(0, KBrand.introRise * (1 - formT)),
                      child: _access(context),
                    ),
                  ),
                ),
              if (!done)
                Positioned.fromRect(
                  rect: rect,
                  child: IgnorePointer(
                    child: TweenAnimationBuilder<double>(
                      key: const Key('splash'),
                      // 闪屏出现：轻微放大淡入。
                      tween: Tween(begin: 0, end: 1),
                      duration: still ? Duration.zero : KDurations.logoFade,
                      curve: Curves.easeOutCubic,
                      builder: (context, a, child) => Opacity(
                        opacity: a,
                        child: Transform.scale(
                          scale:
                              KBrand.splashStartScale +
                              (1 - KBrand.splashStartScale) * a,
                          child: child,
                        ),
                      ),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(
                          KBrand.markRadiusSplash -
                              (KBrand.markRadiusSplash - KRadius.entryDetail) *
                                  fly,
                        ),
                        child: Image.asset(
                          'assets/branding/keelune-mark.png',
                          fit: BoxFit.cover,
                          excludeFromSemantics: true,
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }

  final _passwordFocus = FocusNode();
  final _keyFileFocus = FocusNode();

  void _focusCurrentTarget() {
    final node = widget.view.target?.unavailable == true
        ? _triggerFocus
        : _passwordFocus;
    node.requestFocus();
  }

  /// 菜单最大高度：打开时按触发按钮下方剩余空间计算（H5 sizeMenu）。
  // H5 .popover max-height: min(460px, --menu-space)。
  double _menuMax = KPopover.menuMax;

  final _recentScroll = ScrollController();

  double _menuChrome(KUi ui) {
    final header =
        KSpace.xs +
        max(
          ui.line(ui.type.fieldLabel),
          ui.line(ui.type.caption),
        ).ceilToDouble() +
        KSpace.sm;
    final divider = 2 * KSpace.xs + KStroke.border;
    final action = max(
      ui.metrics.menuRow,
      ui.line(ui.type.control).ceilToDouble(),
    );
    final hasRemote =
        widget.onRemoteProvider != null || widget.onRemoteSources != null;
    final actionsHeight = hasRemote
        ? 2 * action + (widget.dropboxEnabled ? 2 * action : action)
        : 2 * action;
    return 2 * KControlShared.menuInset + header + divider + actionsHeight;
  }

  /// 最近菜单；同时作为点击区域组 id，让库信息浮层不被当成点外部。
  final _menu = MenuController();
  final _menuHeading = GlobalKey();
  final _sheetTick = ValueNotifier<int>(0);

  /// H5 vaultInfo：当前打开的库信息浮层及其 ⓘ。
  OverlayEntry? _info;
  String? _infoRef;
  final Map<String, FocusNode> _infoFocus = {};

  /// H5 history-menu：可聚焦项（各库、打开本机、远端来源、新建）的焦点，按显示顺序。
  final Map<String, FocusNode> _itemFocus = {};
  FocusNode _itemNode(String key) =>
      _itemFocus.putIfAbsent(key, () => FocusNode(debugLabel: key));
  List<FocusNode> get _menuOrder => [
    for (final v in _recent) _itemNode('recent-${v.id}'),
    _itemNode('open'),
    if (widget.onRemoteProvider != null || widget.onRemoteSources != null) ...[
      _itemNode('menu-remote-webdav'),
      if (widget.dropboxEnabled) _itemNode('menu-remote-dropbox'),
    ],
    _itemNode('create-menu'),
  ];

  /// ↑↓ 循环，Home/End 到首尾（H5 keydown）。Esc 交给 MenuAnchor。
  /// 行焦点框是否显示由全局 KFocusVisibility 决定（键盘输入后显示）。
  KeyEventResult _menuKey(FocusNode _, KeyEvent e) {
    if (e is KeyUpEvent) return KeyEventResult.ignored;
    final k = e.logicalKey;
    final keys = {
      LogicalKeyboardKey.arrowDown,
      LogicalKeyboardKey.arrowUp,
      LogicalKeyboardKey.home,
      LogicalKeyboardKey.end,
    };
    if (!keys.contains(k)) return KeyEventResult.ignored;
    final order = _menuOrder.where((n) => n.canRequestFocus).toList();
    if (order.isEmpty) return KeyEventResult.ignored;
    final i = order.indexWhere((n) => n.hasFocus);
    final next = k == LogicalKeyboardKey.home
        ? 0
        : k == LogicalKeyboardKey.end
        ? order.length - 1
        : (i + (k == LogicalKeyboardKey.arrowDown ? 1 : -1) + order.length) %
              order.length;
    order[next].requestFocus();
    return KeyEventResult.handled;
  }

  /// 菜单触发按钮；关闭菜单后焦点回到这里（H5 closeMenu(true)）。
  final _triggerFocus = FocusNode(debugLabel: 'vault-trigger');

  /// 选库后菜单关闭：焦点交给密码框，不还给触发按钮。
  bool _focusPasswordOnClose = false;

  void _menuClosed() {
    setState(() {});
    _closeInfo();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (_focusPasswordOnClose) {
        _focusPasswordOnClose = false;
        _focusCurrentTarget();
      } else if (!_passwordFocus.hasFocus) {
        _triggerFocus.requestFocus();
      }
    });
  }

  void _focusCurrentItem() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_menu.isOpen) return;
      final ref = _selected;
      final node = ref != null && _recent.any((v) => v.id == ref)
          ? _itemNode('recent-$ref')
          : _menuOrder.first;
      node.requestFocus();
    });
  }

  FocusNode _infoNode(String ref) =>
      _infoFocus.putIfAbsent(ref, () => FocusNode(debugLabel: 'info-$ref'));

  void _closeInfo({bool restoreFocus = false}) {
    final ref = _infoRef;
    _info?.remove();
    _info = null;
    if (ref == null) return;
    if (mounted) setState(() => _infoRef = null);
    if (restoreFocus) _infoFocus[ref]?.requestFocus();
  }

  void _toggleInfo(BuildContext anchor, VaultSummary v) {
    if (_infoRef == v.id) return _closeInfo(restoreFocus: true);
    _closeInfo();
    final compact = MediaQuery.sizeOf(context).width < KBreakpoint.medium;
    final box = anchor.findRenderObject()! as RenderBox;
    final rect = box.localToGlobal(Offset.zero) & box.size;
    final heading =
        _menuHeading.currentContext?.findRenderObject() as RenderBox?;
    final menuRight = heading == null
        ? null
        : heading.localToGlobal(Offset(heading.size.width, 0)).dx +
              KControlShared.menuInset;
    _info = OverlayEntry(
      builder: (context) => VaultInfoPanel(
        vault: v,
        anchor: rect,
        beside: menuRight,
        groupId: _menu,
        showReveal: usesDesktopWindows(defaultTargetPlatform),
        forgetKey: compact ? Key('forget-${v.id}') : null,
        onForget: compact && _enabled(AccessIntentKind.forgetRecent, v.id)
            ? () {
                _closeInfo();
                _forget(v.id);
              }
            : null,
        onClose: () => _closeInfo(restoreFocus: true),
        // 意图交给 Rust；Rust 发出 RevealInFileManager 效果，宿主执行。
        onReveal: _enabled(AccessIntentKind.revealRecent, v.id)
            ? () {
                _closeInfo();
                _send(AccessIntentKind.revealRecent, id: v.id);
              }
            : null,
      ),
    );
    Overlay.of(context).insert(_info!);
    setState(() => _infoRef = v.id);
  }

  void _choose(String id) {
    _focusPasswordOnClose = true;
    _send(AccessIntentKind.selectRecent, id: id);
  }

  void _startCreate() => widget.onCreate();

  void _openRemoteProvider(ConnectionKindView kind) {
    final handler = widget.onRemoteProvider;
    if (handler != null) {
      handler(kind);
    } else {
      widget.onRemoteSources?.call();
    }
  }

  Widget _access(BuildContext context) {
    final ui = KUi.of(context);
    final current = widget.view.target;
    final issue = widget.view.issue;
    final passwordError =
        issue?.kind == AccessIssueKind.password &&
            issue!.serial != _editedSinceIssue
        ? errorText(issue.openError)
        : null;
    final quick = _action(AccessIntentKind.quickUnlock, current?.id);
    final canUnlock =
        _action(AccessIntentKind.unlockWithPassword, current?.id)?.enabled ??
        false;
    final acceptsPassword = canUnlock && !_busy;
    final title = switch (current) {
      null => 'Keelune',
      VaultSummary(unavailable: true) => unavailableCopy(
        current.unavailableReason,
      ).heading,
      _ => '解锁密码库',
    };
    final compact = MediaQuery.sizeOf(context).width < KBreakpoint.medium;
    final keyboardOpen = View.of(context).viewInsets.bottom > 0;
    final quickButton = KButton(
      quickUnlockActionLabel(widget.view.biometric),
      key: quick == null ? null : const Key('quick-unlock'),
      kind: KButtonKind.tonal,
      layout: KButtonLayout.form,
      glyph: Glyph.fingerprint,
      onPressed: quick?.enabled == true && !_busy
          ? () => _send(AccessIntentKind.quickUnlock, id: current?.id)
          : null,
    );
    return KAccessStage(
      reserveKeyboardToast: true,
      reserveTopAction: ui.touch,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // 开场时闪屏标志飞到这里，落定前隐藏这一份。
          _AccessHeading(
            title: title,
            markKey: _formLogo,
            showMark: _introDone(context),
            compactKeyboard: compact && keyboardOpen && _introDone(context),
          ),
          if (current != null) ...[
            const SizedBox(height: KSpace.sm),
            Align(
              alignment: Alignment.center,
              child: KSourceBadge(
                key: const Key('target-source'),
                kind: current.sourceKind,
              ),
            ),
          ],
          if (current == null) ...[
            // 有历史时显示库选择器（docs/ui.md「欢迎与解锁」）。
            if (_recent.isNotEmpty) ...[
              const SizedBox(height: KSpace.lg),
              _vaultMenu(context, null),
            ],
            SizedBox(
              height: _recent.isEmpty ? KSpace.welcomeActionGap : KSpace.xl,
            ),
            KButton(
              '打开密码库',
              key: const Key('open'),
              kind: KButtonKind.primary,
              glyph: Glyph.folder,
              layout: KButtonLayout.form,
              onPressed: _enabled(AccessIntentKind.openFile) ? _open : null,
            ),
            const SizedBox(height: KSpace.md),
            KButton(
              '新建密码库',
              key: const Key('create'),
              kind: KButtonKind.tonal,
              glyph: Glyph.plus,
              layout: KButtonLayout.form,
              onPressed: _busy ? null : _startCreate,
            ),
          ] else if (current.unavailable) ...[
            const SizedBox(height: KSpace.md),
            _vaultMenu(context, current),
            SizedBox(height: compact && keyboardOpen ? KSpace.md : KSpace.xl),
            _RecoveryCard(
              key: const Key('unavailable-reason'),
              reason: current.unavailableReason,
            ),
            const SizedBox(height: KSpace.lg),
            ..._recoveryActions(current),
          ] else ...[
            const SizedBox(height: KSpace.md),
            _vaultMenu(context, current),
            SizedBox(height: compact && keyboardOpen ? KSpace.md : KSpace.xl),
            KField(
              // Flutter #196761: a field that also clears its value must not
              // retain its native accessibility identity when disabled.
              key: ValueKey(acceptsPassword),
              label: '主密码',
              labelGap: ui.touch ? KSpace.labelField : KSpace.sm,
              fieldKey: const Key('password'),
              controller: _password,
              focusNode: _passwordFocus,
              sensitive: true,
              obscure: !_revealPassword || !acceptsPassword,
              autofocus: true,
              enabled: acceptsPassword,
              error: passwordError,
              trailing: KIconAction(
                key: const Key('toggle-password-visibility'),
                glyph: _revealPassword && acceptsPassword
                    ? Glyph.eyeOff
                    : Glyph.eye,
                label: _revealPassword && acceptsPassword ? '隐藏主密码' : '显示主密码',
                onPressed: acceptsPassword
                    ? () => setState(() => _revealPassword = !_revealPassword)
                    : null,
              ),
              onSubmitted: (_) => _unlock(),
              onChanged: (_) {
                if (passwordError != null) {
                  setState(() => _editedSinceIssue = issue?.serial);
                }
              },
            ),
            if (_action(AccessIntentKind.chooseKeyFile, current.id)
                case final action?) ...[
              const SizedBox(height: KSpace.labelField),
              _keyFile(current, action, issue),
              SizedBox(height: ui.touch ? KSpace.lg : KSpace.formAction),
            ] else
              const SizedBox(height: KSpace.md),
            if (current.sourceKind != VaultSourceKindView.local) ...[
              const SizedBox(height: KSpace.sm),
              Text(
                '密钥文件仍只从本机选择。',
                key: const Key('remote-keyfile-hint'),
                style: ui.style(
                  ui.type.caption,
                  color: ui.colors.onSurfaceVariant,
                ),
              ),
            ],
            KButton(
              _busy ? '正在解锁…' : '解锁',
              key: const Key('unlock'),
              kind: KButtonKind.primary,
              layout: KButtonLayout.form,
              busy: _busy,
              onPressed: canUnlock ? _unlock : null,
            ),
            // §2.5：已配置时显示，主密码入口始终保留。
            // 宽屏指针模式下未配置时仅隐藏仍占位，避免多库切换跳动；紧凑宽度直接移除避免底部大块空白。
            if (compact) ...[
              if (quick != null) ...[
                const SizedBox(height: KSpace.md),
                quickButton,
              ],
            ] else ...[
              const SizedBox(height: KSpace.md),
              Visibility(
                visible: quick != null,
                maintainSize: true,
                maintainAnimation: true,
                maintainState: true,
                child: quickButton,
              ),
            ],
          ],
          if (widget.onRemoteSources != null) ...[
            const SizedBox(height: KSpace.lg),
            Center(
              child: KButton(
                '远端连接',
                key: const Key('connections'),
                kind: KButtonKind.neutral,
                glyph: Glyph.providerWebdav,
                trailingGlyph: Glyph.chevronRight,
                capsule: true,
                onPressed: _busy ? null : widget.onRemoteSources,
              ),
            ),
          ],
        ],
      ),
    );
  }

  List<Widget> _recoveryActions(VaultSummary current) {
    final reauthorize = _action(AccessIntentKind.reauthorize, current.id);
    final retry = _action(AccessIntentKind.retry, current.id);
    final offline = _action(AccessIntentKind.openOfflineCache, current.id);
    final remote = current.sourceKind != VaultSourceKindView.local;
    if (current.needsFileAccess && !remote) {
      return [
        KButton(
          '选择原文件…',
          key: const Key('reauthorize'),
          kind: KButtonKind.primary,
          glyph: Glyph.folder,
          layout: KButtonLayout.form,
          onPressed: _enabled(AccessIntentKind.reauthorize, current.id)
              ? () => _send(AccessIntentKind.reauthorize, id: current.id)
              : null,
        ),
      ];
    }
    return [
      if (reauthorize != null) ...[
        KButton(
          remote ? '重新授权' : '选择原文件…',
          key: const Key('reauthorize'),
          kind: KButtonKind.primary,
          glyph: remote ? Glyph.globe : Glyph.folder,
          layout: KButtonLayout.form,
          onPressed: reauthorize.enabled
              ? () {
                  final connectionId = current.connectionId;
                  if (current.sourceKind == VaultSourceKindView.webDav &&
                      connectionId != null) {
                    widget.onReauthorizeWebdav?.call(connectionId);
                  } else {
                    _send(reauthorize.kind, id: reauthorize.id);
                  }
                }
              : null,
        ),
        const SizedBox(height: KSpace.md),
      ],
      if (retry != null) ...[
        KButton(
          '重试',
          key: const Key('retry'),
          kind: KButtonKind.primary,
          layout: KButtonLayout.form,
          onPressed: retry.enabled
              ? () => _send(retry.kind, id: retry.id)
              : null,
        ),
        const SizedBox(height: KSpace.md),
      ],
      if (offline?.enabled == true) ...[
        KButton(
          '以只读离线缓存打开',
          key: const Key('offline-cache'),
          kind: KButtonKind.tonal,
          layout: KButtonLayout.form,
          onPressed: () => _send(offline!.kind, id: offline.id),
        ),
        const SizedBox(height: KSpace.md),
      ],
      KButton(
        '重新选择…',
        key: const Key('reselect'),
        kind: retry == null && reauthorize == null
            ? KButtonKind.primary
            : KButtonKind.tonal,
        glyph: Glyph.folder,
        layout: KButtonLayout.form,
        onPressed: _enabled(AccessIntentKind.openFile) ? _open : null,
      ),
    ];
  }

  Widget _keyFile(
    VaultSummary target,
    AccessAction choose,
    AccessIssue? issue,
  ) {
    final name = target.keyFileName;
    final clear = _action(AccessIntentKind.clearKeyFile, target.id);
    return _AccessKeyFile(
      name: name,
      focusNode: _keyFileFocus,
      onChoose: choose.enabled ? () => _send(choose.kind, id: target.id) : null,
      showClear: name != null && clear != null,
      onClear: clear?.enabled == true
          ? () => _send(clear!.kind, id: target.id)
          : null,
      error: issue?.kind != AccessIssueKind.keyFile
          ? null
          : issue?.openError == OpenErrorView.invalidKeyFile
          ? errorText(issue?.openError)
          : '无法读取密钥文件，请重新选择。',
    );
  }

  KVaultBadge _vaultBadge(KColors c, VaultSummary v) {
    if (v.id == _selected) {
      return KVaultBadge(fill: c.primary, ink: c.onPrimary);
    }
    var h = 0;
    for (final u in v.id.codeUnits) {
      h = (h * 31 + u) % 3;
    }
    final (fill, ink) = switch (h) {
      0 => (c.roseC, c.onRoseC),
      1 => (c.tealC, c.onTealC),
      _ => (c.orangeC, c.onOrangeC),
    };
    return KVaultBadge(fill: fill, ink: ink);
  }

  Widget _vaultMenu(BuildContext context, VaultSummary? current) {
    final compact = MediaQuery.sizeOf(context).width < KBreakpoint.medium;
    if (compact) {
      return KSelectionTrigger(
        key: const Key('vault-trigger'),
        labelKey: const Key('selected-vault'),
        focusNode: _triggerFocus,
        leadingGlyph: IdentityGlyph.vault,
        leadingTone: switch (current) {
          VaultSummary(needsFileAccess: true) => KStatusTone.warning,
          VaultSummary(unavailable: true) => KStatusTone.error,
          _ => null,
        },
        label: current?.needsFileAccess == true
            ? current!.fileName
            : current?.label ?? '选择密码库',
        wrapLabel: current?.needsFileAccess == true,
        onPressed: _busy ? null : () => _openVaultSheet(context),
      );
    }
    // H5 .popover left:0;right:0：菜单与表单同宽。
    return LayoutBuilder(
      builder: (context, box) => _vaultMenuAnchor(
        context,
        current,
        box.maxWidth.isFinite ? box.maxWidth : KLayout.authMax,
      ),
    );
  }

  Future<void> _openVaultSheet(BuildContext context) async {
    _passwordFocus.unfocus();
    final ui = KUi.of(context);
    final view = MediaQuery.of(context);
    final sheetMax = view.size.height - view.padding.vertical - KSpace.md;
    final maxSheetList = (sheetMax - _menuChrome(ui) - KSpace.xl).clamp(
      KPopover.listMin,
      KPopover.menuMax,
    );
    await showKBottomSheet<void>(
      context,
      semanticLabel: '最近打开的密码库',
      maxHeight: sheetMax,
      bodyPadding: const EdgeInsets.fromLTRB(
        KSpace.sheetEdgeInset,
        0,
        KSpace.sheetEdgeInset,
        KSpace.sm,
      ),
      builder: (sheetContext, close) => ValueListenableBuilder<int>(
        valueListenable: _sheetTick,
        builder: (_, _, _) => Semantics(
          container: true,
          explicitChildNodes: true,
          label: '最近打开的密码库',
          child: _vaultMenuContent(
            ui,
            compact: true,
            maxListHeight: maxSheetList,
            useMenuHeadingKey: false,
            closeMenu: close,
            onSelectVault: (id) {
              close();
              _choose(id);
            },
            onOpenFile: () {
              close();
              _open();
            },
            onOpenWebdav: () {
              close();
              _openRemoteProvider(ConnectionKindView.webDav);
            },
            onOpenDropbox: () {
              close();
              _openRemoteProvider(ConnectionKindView.dropbox);
            },
            onCreateVault: () {
              close();
              _startCreate();
            },
            onInfo: (_, v) => _openInfoSheetDialog(sheetContext, v),
          ),
        ),
      ),
    );
    if (!mounted) return;
    _menuClosed();
  }

  void _openInfoSheetDialog(BuildContext sheetContext, VaultSummary v) {
    Navigator.of(sheetContext).push(
      DialogRoute<void>(
        context: sheetContext,
        useSafeArea: false,
        barrierColor: Colors.transparent,
        builder: (dialogContext) => VaultInfoPanel(
          vault: v,
          anchor: Rect.zero,
          groupId: _menu,
          showReveal: usesDesktopWindows(defaultTargetPlatform),
          forgetKey: Key('forget-${v.id}'),
          onForget: _enabled(AccessIntentKind.forgetRecent, v.id)
              ? () {
                  Navigator.of(dialogContext).pop();
                  _forget(v.id);
                }
              : null,
          onClose: () => Navigator.of(dialogContext).pop(),
        ),
      ),
    );
  }

  Widget _vaultMenuContent(
    KUi ui, {
    required bool compact,
    required double maxListHeight,
    required bool useMenuHeadingKey,
    required VoidCallback closeMenu,
    required ValueChanged<String> onSelectVault,
    required VoidCallback onOpenFile,
    VoidCallback? onOpenWebdav,
    VoidCallback? onOpenDropbox,
    required VoidCallback onCreateVault,
    required void Function(BuildContext anchor, VaultSummary v) onInfo,
  }) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      KMenuHeader(
        key: useMenuHeadingKey ? _menuHeading : null,
        title: '最近打开',
        trailing: '${_recent.length} 个',
        trailingKey: const Key('recent-count'),
      ),
      // H5 .recent-list：只有列表滚动，标题与底部操作固定。
      ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxListHeight),
        child: SingleChildScrollView(
          key: const Key('recent-list'),
          primary: false,
          controller: _recentScroll,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final v in _recent)
                Padding(
                  padding: EdgeInsets.only(
                    top: v == _recent.first ? 0 : KSpace.xs,
                  ),
                  child: KMenuRow(
                    key: Key('recent-${v.id}'),
                    label: v.label,
                    muted: v.unavailable,
                    selected: v.id == _selected,
                    minHeight: ui.metrics.target,
                    leading: _vaultBadge(ui.colors, v),
                    focusNode: _itemNode('recent-${v.id}'),
                    onPressed: _enabled(AccessIntentKind.selectRecent, v.id)
                        ? () => onSelectVault(v.id)
                        : null,
                    // H5 row-status：不可用/只读标色块，可编辑不标。
                    status: v.unavailable || v.readOnly
                        ? KStatusChip(
                            key: Key('status-${v.id}'),
                            label: v.unavailable ? '不可用' : '只读',
                            tone: v.unavailable
                                ? KStatusTone.error
                                : KStatusTone.warning,
                          )
                        : null,
                    trailingActions: [
                      KSourceBadge(
                        key: Key('source-${v.id}'),
                        kind: v.sourceKind,
                      ),
                      // 产品清单 §2.3：ⓘ 显示文件名、目录和 KDBX 版本。
                      Builder(
                        builder: (anchor) => KIconAction(
                          key: Key('info-${v.id}'),
                          focusNode: _infoNode(v.id),
                          label: '${v.label}的密码库信息',
                          glyph: Glyph.info,
                          selected: _infoRef == v.id,
                          onPressed: () => onInfo(anchor, v),
                        ),
                      ),
                      // 紧凑宽度只在行尾保留 ⓘ，将移除动作收敛进库信息浮层，避免误删与标题过度截断。
                      if (!compact)
                        KIconAction(
                          key: Key('forget-${v.id}'),
                          label: '从最近打开中移除',
                          glyph: Glyph.removeItem,
                          onPressed:
                              _enabled(AccessIntentKind.forgetRecent, v.id)
                              ? () => _forget(v.id)
                              : null,
                        ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
      // H5 .menu-actions：固定在底部，上方分隔线。
      const Padding(
        padding: EdgeInsets.symmetric(vertical: KSpace.xs),
        child: Divider(height: KStroke.border),
      ),
      KMenuRow(
        key: const Key('open'),
        focusNode: _itemNode('open'),
        leading: const GlyphIcon(Glyph.folder),
        label: '打开本机密码库…',
        onPressed: _enabled(AccessIntentKind.openFile) ? onOpenFile : null,
      ),
      if (widget.onRemoteProvider != null ||
          widget.onRemoteSources != null) ...[
        KMenuRow(
          key: const Key('menu-remote-webdav'),
          focusNode: _itemNode('menu-remote-webdav'),
          leading: GlyphIcon(Glyph.providerWebdav, color: ui.colors.teal),
          label: '从 WebDAV 打开…',
          onPressed: _busy ? null : onOpenWebdav,
        ),
        if (widget.dropboxEnabled)
          KMenuRow(
            key: const Key('menu-remote-dropbox'),
            focusNode: _itemNode('menu-remote-dropbox'),
            leading: GlyphIcon(Glyph.providerDropbox, color: ui.colors.blue),
            label: '从 Dropbox 打开…',
            onPressed: _busy ? null : onOpenDropbox,
          ),
      ],
      KMenuRow(
        key: const Key('create-menu'),
        focusNode: _itemNode('create-menu'),
        leading: const GlyphIcon(Glyph.plus),
        label: '新建密码库',
        onPressed: _busy ? null : onCreateVault,
      ),
    ],
  );

  Widget _vaultMenuAnchor(
    BuildContext context,
    VaultSummary? current,
    double width,
  ) {
    final ui = KUi.of(context);
    return KMenuAnchor(
      controller: _menu,
      onOpen: () {
        setState(() {});
        _focusCurrentItem();
      },
      onClose: _menuClosed,
      // 浮层自带 menuInset 内边距（描边画在内边距里，不另占宽度），扣掉后与表单外缘对齐。
      width: width - 2 * KControlShared.menuInset,
      maxHeight: _menuMax,
      menuChildren: [
        Focus(
          canRequestFocus: false,
          skipTraversal: true,
          onKeyEvent: _menuKey,
          // H5 #history-menu aria-label。
          child: Semantics(
            container: true,
            explicitChildNodes: true,
            label: '最近打开的密码库',
            child: _vaultMenuContent(
              ui,
              compact: false,
              maxListHeight: (_menuMax - _menuChrome(ui)).clamp(
                KPopover.listMin,
                KPopover.menuMax,
              ),
              useMenuHeadingKey: true,
              closeMenu: _menu.close,
              onSelectVault: _choose,
              onOpenFile: _open,
              onOpenWebdav: () =>
                  _openRemoteProvider(ConnectionKindView.webDav),
              onOpenDropbox: () =>
                  _openRemoteProvider(ConnectionKindView.dropbox),
              onCreateVault: _startCreate,
              onInfo: _toggleInfo,
            ),
          ),
        ),
      ],
      builder: (context, controller) => KSelectionTrigger(
        key: const Key('vault-trigger'),
        labelKey: const Key('selected-vault'),
        focusNode: _triggerFocus,
        open: controller.isOpen,
        leadingGlyph: IdentityGlyph.vault,
        leadingTone: switch (current) {
          VaultSummary(needsFileAccess: true) => KStatusTone.warning,
          VaultSummary(unavailable: true) => KStatusTone.error,
          _ => null,
        },
        label: current?.needsFileAccess == true
            ? current!.fileName
            : current?.label ?? '选择密码库',
        wrapLabel: current?.needsFileAccess == true,
        onPressed: _busy
            ? null
            : () {
                if (controller.isOpen) return controller.close();
                // Scaffold and SafeArea consume insets before laying out the form.
                // The menu is positioned in the full-window overlay.
                final view = MediaQueryData.fromView(View.of(context));
                final space =
                    view.size.height -
                    view.viewInsets.bottom -
                    view.padding.vertical -
                    2 * KSpace.lg;
                _passwordFocus.unfocus();
                setState(
                  () => _menuMax = space.clamp(
                    KPopover.menuMin,
                    KPopover.menuMax,
                  ),
                );
                controller.open();
              },
      ),
    );
  }

  @override
  void dispose() {
    _hold.dispose();
    _intro.dispose();
    _recentScroll.dispose();
    _sheetTick.dispose();

    _password.clear();
    _password.dispose();
    _passwordFocus.dispose();
    _keyFileFocus.dispose();
    _info?.remove();
    _triggerFocus.dispose();
    for (final f in _itemFocus.values) {
      f.dispose();
    }
    for (final f in _infoFocus.values) {
      f.dispose();
    }
    super.dispose();
  }
}

class _AccessHeading extends StatelessWidget {
  const _AccessHeading({
    required this.title,
    this.markKey,
    this.showMark = true,
    this.compactKeyboard = false,
  });

  final String title;
  final Key? markKey;
  final bool showMark;
  final bool compactKeyboard;

  @override
  Widget build(BuildContext context) {
    final compact = MediaQuery.sizeOf(context).width < KBreakpoint.medium;
    final markSize = compact ? KBrand.markFormCompact : KBrand.markForm;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (!compactKeyboard) ...[
          Opacity(
            opacity: showMark ? 1 : 0,
            child: ClipRRect(
              key: markKey,
              borderRadius: BorderRadius.circular(KRadius.entryDetail),
              child: Image.asset(
                'assets/branding/keelune-mark.png',
                width: markSize,
                height: markSize,
              ),
            ),
          ),
          SizedBox(
            height: compact ? KSpace.compactAuthLogoGap : KSpace.authLogoGap,
          ),
        ],
        Text(
          title,
          textAlign: TextAlign.center,
          style: KUi.of(context).style(KTypeTokens.pageTitle),
        ),
      ],
    );
  }
}

class _RecoveryCard extends StatelessWidget {
  const _RecoveryCard({super.key, required this.reason});

  final UnavailableReasonView? reason;

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    final c = ui.colors;
    final copy = unavailableCopy(reason);
    final (
      fill,
      ink,
      accent,
      glyph,
    ) = reason == UnavailableReasonView.permissionDenied
        ? (c.orangeC, c.onOrangeC, c.orange, Glyph.lock)
        : (c.errorContainer, c.onErrorContainer, c.error, Glyph.info);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: fill,
        gradient: ui.liquid
            ? LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [Color.alphaBlend(ui.liquidSheen, fill), fill],
                stops: const [0, .55],
              )
            : null,
        border: ui.liquid
            ? Border(
                top: BorderSide(color: ui.liquidSheen, width: KStroke.border),
              )
            : null,
        borderRadius: BorderRadius.circular(KRadius.notice),
      ),
      child: Padding(
        padding: const EdgeInsets.all(KSpace.lg),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox.square(
              dimension: KIconSize.entrySlot,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: Color.lerp(fill, accent, KStateOpacity.pressed),
                  borderRadius: BorderRadius.circular(KRadius.tag),
                ),
                child: Center(
                  child: GlyphIcon(glyph, size: KIconSize.md, color: accent),
                ),
              ),
            ),
            const SizedBox(width: KSpace.md),
            Expanded(
              child: Text(
                copy.description,
                style: ui.style(ui.type.body, color: ink),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _AccessKeyFile extends StatelessWidget {
  const _AccessKeyFile({
    required this.name,
    required this.focusNode,
    required this.onChoose,
    required this.showClear,
    required this.onClear,
    this.error,
  });

  final String? name, error;
  final FocusNode focusNode;
  final VoidCallback? onChoose, onClear;
  final bool showClear;

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    final name = this.name;
    final clear = onClear;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Flexible(
              child: ConstrainedBox(
                constraints: BoxConstraints(minHeight: ui.metrics.target),
                child: KFileButton(
                  key: const Key('choose-key-file'),
                  label: name ?? '密钥文件',
                  actionLabel: name == null ? '选择密钥文件' : '更换密钥文件 · $name',
                  identityGlyph: IdentityGlyph.keyFile,
                  focusNode: focusNode,
                  onPressed: onChoose,
                ),
              ),
            ),
            if (showClear) ...[
              const SizedBox(width: KSpace.xs),
              SizedBox.square(
                dimension: ui.metrics.target,
                child: KIconAction(
                  key: const Key('clear-key-file'),
                  label: '移除密钥文件',
                  glyph: Glyph.removeCircle,
                  onPressed: clear == null
                      ? null
                      : () {
                          focusNode.requestFocus();
                          clear();
                        },
                ),
              ),
            ],
          ],
        ),
        if (error case final message?) ...[
          const SizedBox(height: KSpace.xs),
          Text(
            message,
            key: const Key('key-file-error'),
            style: ui.style(ui.type.caption, color: ui.colors.error),
          ),
        ],
      ],
    );
  }
}
