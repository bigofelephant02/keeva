// 页面：欢迎/最近列表、解锁、分组树、条目列表、条目详情。
// UI 只维护导航、选择和未提交输入；业务状态来自 Rust 的事件与查询。

import 'package:flutter/services.dart'
    show HardwareKeyboard, KeyEvent, KeyUpEvent, LogicalKeyboardKey;

import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../host/effect_host.dart';
import '../platform/platform_channel.dart';
import '../theme/theme.dart';
import '../src/rust/api/session.dart';
import '../src/rust/api/vault.dart';
import 'create_vault.dart';

/// 共享浮动 Toast：限宽悬浮、替换上一条，不遮挡侧栏底部的锁定。
void showToast(BuildContext context, String text) =>
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          // H5 notice：信息图标 + 文本。
          content: Row(
            children: [
              const Icon(Icons.info_outline, size: 18),
              const SizedBox(width: 8),
              Expanded(child: Text(text)),
            ],
          ),
          behavior: SnackBarBehavior.floating,
          width: 360,
        ),
      );

/// H5 lost：解锁时当前库文件失效的浮动提示。
const kLostText = '当前密码库已无法访问。';

/// 产品清单 §2.4：Rust 不区分密钥文件库，密码错误时在字段下单独说明。
const kKeyFileHint = '需要密钥文件的库暂不支持。';

String errorText(OpenErrorView? e) => switch (e) {
  OpenErrorView.wrongPassword => '主密码不正确，请重试。',
  OpenErrorView.notKdbx => '所选文件不是可读取的密码库。',
  OpenErrorView.unsupportedVersion => '只支持 KDBX 4.0 和 4.1。',
  OpenErrorView.tooLarge => '所选密码库超过可处理的大小。',
  OpenErrorView.passwordTooLong => '密码太长。',
  OpenErrorView.resourceLimit => '所选密码库超过可处理的大小。',
  OpenErrorView.corrupted => '所选文件不是可读取的密码库。',
  OpenErrorView.notFound => '找不到这个密码库文件。',
  OpenErrorView.permissionDenied => '没有权限读取所选密码库。',
  OpenErrorView.busy => '正在解锁。',
  OpenErrorView.staleSession => '密码库已锁定。',
  OpenErrorView.noSuchItem => '条目不存在。',
  OpenErrorView.emptyPassword => '请输入主密码。',
  OpenErrorView.io || null => '读取失败。',
};

class AppShell extends StatefulWidget {
  const AppShell({
    super.key,
    required this.host,
    required this.platform,
    this.recentCorrupted = false,
  });

  final EffectHost host;
  final PlatformChannel platform;

  /// 启动时最近列表文件损坏、已按空列表处理（由 Rust init 判定）。
  final bool recentCorrupted;

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> with TickerProviderStateMixin {
  late final StreamSubscription<EventView> _sub;
  List<RecentVaultView> _recent = recentVaults();
  String? _selected;
  bool _unlocked = false;
  bool _busy = false;

  /// 启动恢复中：Rust 正在读预选库（§2.3，H5 loading）。
  bool _restoring = false;
  String? _passwordError;

  /// 密码错误后显示密钥文件不支持的说明；重新输入即清除。
  bool _keyFileHint = false;

  /// 新建表单显示中；_createError 为 Rust 返回的失败。
  bool _creating = false;
  String? _createError;
  final _password = TextEditingController();

  @override
  void initState() {
    super.initState();
    // late 字段按需初始化：这里显式启动闪屏计时。
    _hold;
    HardwareKeyboard.instance.addHandler(_onKey);
    // 启动预选由 Rust 按「启动时恢复最近库」设置决定（§2.3），不跳过主密码。
    _selected = startupSelection();
    if (_selected != null) {
      _restoring = true;
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        await widget.host.run(restoreStartup());
        // 无事件交回时（记录已不在）同样结束加载。
        if (mounted && _restoring) {
          setState(() {
            _restoring = false;
            _recent = recentVaults();
          });
        }
      });
    }
    _sub = widget.host.events.listen(_onEvent);
    if (widget.recentCorrupted) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _toast('最近列表已损坏，已重置为空。');
      });
    }
  }

  void _toast(String text) => showToast(context, text);

  void _onEvent(EventView e) {
    if (!mounted) return;
    setState(() {
      _recent = recentVaults();
      switch (e.kind) {
        case EventKind.inspected:
          _busy = false;
          if (_restoring) {
            _restoring = false;
            break;
          }
          _selected = _recent.isEmpty ? _selected : _recent.first.reference;
        case EventKind.inspectFailed:
          _busy = false;
          _restoring = false;
          _toast(errorText(e.error));
        case EventKind.unlocked:
          _busy = false;
          _unlocked = true;
          _password.clear();
        case EventKind.unlockFailed:
          _busy = false;
          // H5 lost：文件访问失效走浮动提示，Rust 已标不可用；其余错误原位提示。
          if (e.error == OpenErrorView.notFound ||
              e.error == OpenErrorView.permissionDenied) {
            _toast(kLostText);
          } else {
            _passwordError = errorText(e.error);
            _keyFileHint = e.error == OpenErrorView.wrongPassword;
          }
        case EventKind.locked:
          _unlocked = false;
        case EventKind.clipboardCleared:
          _toast('剪贴板已清除。');
        case EventKind.recentSaveFailed:
          _toast('最近列表未能保存。');
        case EventKind.created:
          _busy = false;
          _creating = false;
          _createError = null;
          _selected = _recent.isEmpty ? _selected : _recent.first.reference;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) _passwordFocus.requestFocus();
          });
        case EventKind.createFailed:
          _busy = false;
          _createError = errorText(e.error);
      }
    });
  }

  Future<void> _open() async {
    final picked = await widget.platform.pickOpenFile(['kdbx']);
    if (picked == null) return;
    await widget.host.run(
      inspectFile(
        reference: picked.reference,
        path: picked.path,
        writable: picked.writable,
      ),
    );
  }

  Future<void> _unlock() async {
    final reference = _selected;
    if (reference == null || _busy) return;
    // H5：空密码原位提示，不提交解锁。
    if (_password.text.isEmpty) {
      setState(() => _passwordError = errorText(OpenErrorView.emptyPassword));
      _passwordFocus.requestFocus();
      return;
    }
    setState(() {
      _busy = true;
      _passwordError = null;
    });
    final secret = _password.text;
    // H5 submit：提交即清空密码框，失败后重新输入。
    _password.clear();
    try {
      await widget.host.run(unlock(reference: reference, secret: secret));
    } on OpenErrorView catch (e) {
      setState(() {
        _busy = false;
        _passwordError = errorText(e);
      });
    }
  }

  /// 重试失效的最近库（§2.3）：Rust 用记录的路径重新检查，结果经事件交回。
  Future<void> _retry(String reference) async {
    setState(() => _busy = true);
    await widget.host.run(retryRecent(reference: reference));
    // host.run 返回时检查已结束；记录不存在时 Rust 不发事件，这里同样要结束忙碌。
    if (mounted) {
      setState(() {
        _busy = false;
        _recent = recentVaults();
      });
    }
  }

  Future<void> _forget(String reference) async {
    await widget.host.run(forgetRecent(reference: reference));
    setState(() {
      _recent = recentVaults();
      if (_selected == reference) {
        _selected = _recent.isEmpty ? null : _recent.first.reference;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return Listener(
      onPointerDown: (_) {
        _pointerInput = true;
        widget.host.activity();
      },
      child: Scaffold(
        // H5 access .window 底色为 --surface；Dashboard 沿用全局 canvas。
        backgroundColor: _unlocked
            ? null
            : Theme.of(context).colorScheme.surface,
        body: _unlocked
            ? Workspace(
                host: widget.host,
                onLock: () => widget.host.run(lock()),
              )
            : _animatedAccess(context),
      ),
    );
  }

  /// 冷启动淡入，加载/欢迎/解锁/新建之间交叉淡入，避免一闪而过的硬切。
  /// 减少动态效果时不做动画。
  // 闪屏最短停留，避免 Rust 读得快时一闪而过。
  static const _splashMin = Duration(milliseconds: 600);
  // 用动画控制器计时（而非 Timer），停留期间持续出帧，pumpAndSettle 也能等到它结束。
  late final AnimationController _hold =
      AnimationController(vsync: this, duration: _splashMin)
        ..forward().whenCompleteOrCancel(() {
          if (mounted) setState(() => _splashHold = false);
        });
  bool _splashHold = true;

  /// 开场：闪屏标志（96）缩小并飞到表单标志位置（58），表单随后淡入上浮。
  late final AnimationController _intro = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 700),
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
          final formT = Curves.easeOut.transform(
            ((t - 0.4) / 0.6).clamp(0.0, 1.0),
          );
          final start = Rect.fromCenter(
            center: box.biggest.center(Offset.zero),
            width: 96,
            height: 96,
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
            children: [
              if (!splash)
                Positioned.fill(
                  child: Opacity(
                    opacity: formT,
                    child: Transform.translate(
                      offset: Offset(0, 8 * (1 - formT)),
                      child: _access(context),
                    ),
                  ),
                ),
              if (!done)
                Positioned.fromRect(
                  rect: rect,
                  child: TweenAnimationBuilder<double>(
                    key: const Key('splash'),
                    // 闪屏出现：轻微放大淡入。
                    tween: Tween(begin: 0, end: 1),
                    duration: Duration(milliseconds: still ? 0 : 400),
                    curve: Curves.easeOutCubic,
                    builder: (context, a, child) => Opacity(
                      opacity: a,
                      child: Transform.scale(
                        scale: 0.92 + 0.08 * a,
                        child: child,
                      ),
                    ),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(18 - 8 * fly),
                      child: Image.asset(
                        'assets/branding/keelune-mark.png',
                        fit: BoxFit.cover,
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

  /// 菜单最大高度：打开时按触发按钮下方剩余空间计算（H5 sizeMenu）。
  // H5 .popover max-height: min(407px, --menu-space)。
  double _menuMax = 407;

  // 菜单内固定部分高度：上下内边距 16、标题 40、分隔与间距 9、两个操作各 48。
  final _recentScroll = ScrollController();

  // H5 实测：popover 内边距 16 + 标题 40 + 分隔 9 + 两个操作（宽屏 38，≤560 为 44）。
  double _menuChrome(BuildContext context) =>
      16 + 40 + 9 + (MediaQuery.sizeOf(context).width <= 560 ? 88 : 76);

  /// 最近菜单；同时作为点击区域组 id，让库信息浮层不被当成点外部。
  final _menu = MenuController();
  final _menuHeading = GlobalKey();

  /// H5 vaultInfo：当前打开的库信息浮层及其 ⓘ。
  OverlayEntry? _info;
  String? _infoRef;
  final Map<String, FocusNode> _infoFocus = {};

  /// H5 history-menu：可聚焦项（各库、打开其他、新建）的焦点，按显示顺序。
  final Map<String, FocusNode> _itemFocus = {};
  FocusNode _itemNode(String key) =>
      _itemFocus.putIfAbsent(key, () => FocusNode(debugLabel: key));
  List<FocusNode> get _menuOrder => [
    for (final v in _recent) _itemNode('recent-${v.reference}'),
    _itemNode('open'),
    _itemNode('create-menu'),
  ];

  /// ↑↓ 循环，Home/End 到首尾（H5 keydown）。Esc 交给 MenuAnchor。
  /// 菜单内用过方向键才显示行焦点框；每次打开菜单重置。
  /// 桌面端 FocusHighlightMode 默认即 traditional，不能用它区分鼠标与键盘。
  bool _keyNav = false;

  /// 最近一次输入来自指针还是键盘：键盘（Enter/空格）打开菜单时直接显示焦点框。
  bool _pointerInput = false;
  bool _onKey(KeyEvent e) {
    if (e is! KeyUpEvent) _pointerInput = false;
    return false;
  }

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
    if (!_keyNav) setState(() => _keyNav = true);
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

  void _menuClosed() {
    _closeInfo();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      // 选库后 _choose 会把焦点交给密码框，此时不抢。
      if (mounted && !_passwordFocus.hasFocus && !_creating) {
        _triggerFocus.requestFocus();
      }
    });
  }

  void _focusCurrentItem() {
    _keyNav = !_pointerInput;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_menu.isOpen) return;
      final ref = _selected;
      final node = ref != null && _recent.any((v) => v.reference == ref)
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

  void _toggleInfo(BuildContext anchor, RecentVaultView v) {
    if (_infoRef == v.reference) return _closeInfo(restoreFocus: true);
    _closeInfo();
    final box = anchor.findRenderObject()! as RenderBox;
    final rect = box.localToGlobal(Offset.zero) & box.size;
    final heading =
        _menuHeading.currentContext?.findRenderObject() as RenderBox?;
    // 菜单右缘：标题行右缘加菜单内边距 12。
    final menuRight = heading == null
        ? null
        : heading.localToGlobal(Offset(heading.size.width, 0)).dx + 12;
    _info = OverlayEntry(
      builder: (context) => _VaultInfoPanel(
        vault: v,
        anchor: rect,
        beside: menuRight,
        groupId: _menu,
        onClose: () => _closeInfo(restoreFocus: true),
      ),
    );
    Overlay.of(context).insert(_info!);
    setState(() => _infoRef = v.reference);
  }

  void _choose(String reference) {
    setState(() {
      _selected = reference;
      _passwordError = null;
      _password.clear();
    });
    // 菜单关闭时会把焦点还给触发按钮，下一帧再交给密码框。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _passwordFocus.requestFocus();
    });
  }

  void _startCreate() => setState(() {
    _creating = true;
    _createError = null;
  });

  Future<void> _create(
    String reference,
    String path,
    String name,
    String master,
  ) async {
    setState(() {
      _busy = true;
      _createError = null;
    });
    await widget.host.run(
      await createVault(
        reference: reference,
        path: path,
        name: name,
        master: master,
      ),
    );
  }

  Widget _access(BuildContext context) {
    if (_creating) {
      // 窗口较矮时表单可滚动，不溢出。
      return Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(vertical: 24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 360),
            child: CreateVaultForm(
              platform: widget.platform,
              busy: _busy,
              error: _createError,
              onSubmit: _create,
              onCancel: () => setState(() => _creating = false),
            ),
          ),
        ),
      );
    }
    final theme = Theme.of(context);
    RecentVaultView? current;
    for (final v in _recent) {
      if (v.reference == _selected) current = v;
    }
    String name(RecentVaultView v) => v.displayName ?? v.fileName;
    // 启动恢复期间由 _animatedAccess 显示闪屏，这里不会走到。
    final narrow = MediaQuery.sizeOf(context).width <= 560;
    return Center(
      // 老版 pageInset：桌面四周 24，窄屏 20；窗口较矮时可滚动。
      child: SingleChildScrollView(
        padding: EdgeInsets.all(narrow ? 20 : 24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 360),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // 开场时闪屏标志飞到这里，落定前隐藏这一份。
              Center(
                child: Opacity(
                  opacity: _introDone(context) ? 1 : 0,
                  child: ClipRRect(
                    key: _formLogo,
                    borderRadius: BorderRadius.circular(10),
                    child: Image.asset(
                      'assets/branding/keelune-mark.png',
                      width: 58,
                      height: 58,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: KH5Space.x2l),
              Text(
                current == null ? 'Keelune' : '解锁密码库',
                textAlign: TextAlign.center,
                // 老版 pageTitle：28/34 w600。
                style: theme.textTheme.displaySmall?.copyWith(
                  fontWeight: FontWeight.w600,
                  height: 34 / 28,
                ),
              ),
              if (current == null) ...[
                const SizedBox(height: 8),
                Text(
                  '管理本地密码库',
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodyLarge?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 24),
                // H5 historyOnly：无当前库但有历史时，给库切换菜单。
                if (_recent.isNotEmpty) ...[
                  _vaultMenu(context, null, name),
                  const SizedBox(height: 12),
                ],
                FilledButton(
                  key: const Key('open'),
                  // H5 .menu-action min-height 38。
                  style: const ButtonStyle(
                    minimumSize: WidgetStatePropertyAll(Size(0, 38)),
                    visualDensity: VisualDensity.compact,
                  ),
                  onPressed: _open,
                  child: const Text('打开密码库'),
                ),
                const SizedBox(height: 8),
                TextButton(
                  key: const Key('create'),
                  onPressed: _startCreate,
                  child: const Text('新建密码库'),
                ),
              ] else ...[
                const SizedBox(height: KH5Space.sm),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Expanded(child: _vaultMenu(context, current, name)),
                    if (current.unavailable) ...[
                      const SizedBox(width: 4),
                      TextButton(
                        key: const Key('retry'),
                        onPressed: _busy ? null : () => _retry(_selected!),
                        child: const Text('重试'),
                      ),
                      // 重新选择走普通打开流程；同一文件由 Rust 去重并释放旧引用。
                      TextButton(
                        key: const Key('reselect'),
                        onPressed: _busy ? null : _open,
                        child: const Text('重新选择…'),
                      ),
                    ],
                  ],
                ),
                if (current.unavailable)
                  Text(
                    '当前文件无法访问，可从列表切换。',
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                const SizedBox(height: KH5Space.x2l),
                Text('主密码', style: theme.textTheme.labelLarge),
                const SizedBox(height: 6),
                TextField(
                  key: const Key('password'),
                  controller: _password,
                  focusNode: _passwordFocus,
                  obscureText: true,
                  autofocus: true,
                  enabled: !_busy && !current.unavailable,
                  onSubmitted: (_) => _unlock(),
                  onChanged: (_) {
                    if (_passwordError != null || _keyFileHint) {
                      setState(() {
                        _passwordError = null;
                        _keyFileHint = false;
                      });
                    }
                  },
                  // 老版 fieldHeight：桌面 40，窄屏触控 44；helperText 预留错误行，出错时不跳动。
                  decoration: InputDecoration(
                    helperText: ' ',
                    errorText: _passwordError,
                    errorMaxLines: 2,
                    constraints: BoxConstraints(
                      minHeight: MediaQuery.sizeOf(context).width <= 560
                          ? KH5Control.touch
                          : 40,
                    ),
                  ),
                ),
                if (_keyFileHint) ...[
                  const SizedBox(height: 4),
                  Text(
                    kKeyFileHint,
                    key: const Key('key-file-hint'),
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
                const SizedBox(height: KH5Space.md),
                FilledButton(
                  key: const Key('unlock'),
                  onPressed: _busy || current.unavailable ? null : _unlock,
                  // H5 busy：按钮内转圈加「正在解锁」。
                  child: _busy
                      ? Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            _spinner(context),
                            const SizedBox(width: 8),
                            const Text('正在解锁'),
                          ],
                        )
                      : const Text('解锁'),
                ),
                // §2.5：已配置时显示，主密码入口始终保留。
                if (quickUnlockConfigured(reference: current.reference)) ...[
                  const SizedBox(height: 8),
                  OutlinedButton.icon(
                    key: const Key('quick-unlock'),
                    // TODO(§2.5)：Keychain/Touch ID 平台能力未接入，明确告知，不伪造成功。
                    onPressed: _busy || current.unavailable
                        ? null
                        : () => _toast('快速解锁未接入。请用主密码解锁。'),
                    icon: const Icon(Icons.fingerprint, size: 18),
                    label: const Text('快速解锁（未接入）'),
                  ),
                ],
              ],
            ],
          ),
        ),
      ),
    );
  }

  // H5 .spinner：14px 转圈；prefers-reduced-motion 时 animation:none，
  // 静止为 3/4 圆环（border-right 透明）。
  Widget _spinner(BuildContext context) => SizedBox.square(
    dimension: 14,
    child: CircularProgressIndicator(
      strokeWidth: 2,
      value: MediaQuery.disableAnimationsOf(context) ? 0.75 : null,
    ),
  );

  // H5 historyItem：按 id 散列取 rose / mint / apricot，与 surface 按 65% 混合；
  // 当前库 .is-current 用选中色。H5 按码点（codePointAt）遍历，这里按 UTF-16 码元：
  // 31≡1 (mod 3) 使散列等于字符值之和 mod 3，而代理对码点 ≡ hi+lo (mod 3)，两者结果恒同。
  // H5 .history-item:hover：88% 混合；.is-current 写在其后，悬停仍为选中色。
  String? _hoverRow;

  Color _rowFill(BuildContext context, RecentVaultView v) {
    final scheme = Theme.of(context).colorScheme;
    // 选中行悬停也要有反馈：在选中色上叠 8% 主色。
    if (v.reference == _selected) {
      return v.reference == _hoverRow
          ? Color.lerp(scheme.primaryContainer, scheme.primary, 0.08)!
          : scheme.primaryContainer;
    }
    final t = v.reference == _hoverRow ? 0.88 : 0.65;
    final c = KeeluneTokens.of(context).colors;
    var h = 0;
    for (final u in v.reference.codeUnits) {
      h = (h * 31 + u) % 3;
    }
    return Color.lerp(scheme.surface, [c.roseC, c.tealC, c.orangeC][h], t)!;
  }

  // H5 .row-status span：只读 apricot、不可用 rose 色块，2×4 内边距、6 圆角。
  Widget _statusChip(BuildContext context, RecentVaultView v) {
    final c = KeeluneTokens.of(context).colors;
    final (bg, fg) = v.unavailable
        ? (c.roseC, c.onRoseC)
        : (c.orangeC, c.onOrangeC);
    return Container(
      key: Key('status-${v.reference}'),
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        v.unavailable ? '不可用' : '只读',
        style: Theme.of(context).textTheme.labelSmall?.copyWith(color: fg),
      ),
    );
  }

  Widget _vaultMenu(
    BuildContext context,
    RecentVaultView? current,
    String Function(RecentVaultView) name,
  ) {
    final theme = Theme.of(context);
    // H5 实测 .vault-row 高 39；≤560 触控高 44（H5 @media 560）。
    final rowH = MediaQuery.sizeOf(context).width <= 560 ? 44.0 : 39.0;
    return MenuAnchor(
      controller: _menu,
      onOpen: _focusCurrentItem,
      onClose: _menuClosed,
      alignmentOffset: const Offset(0, 4),
      // H5 .popover 限高 350，放不下时在菜单内滚动，不上移遮挡标题。
      // H5 .popover：1px --line、14 圆角、--surface 底、8 内边距。
      style: MenuStyle(
        maximumSize: WidgetStatePropertyAll(Size(double.infinity, _menuMax)),
        backgroundColor: WidgetStatePropertyAll(theme.colorScheme.surface),
        side: WidgetStatePropertyAll(
          BorderSide(color: theme.colorScheme.outlineVariant),
        ),
        shape: WidgetStatePropertyAll(
          RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        ),
        padding: const WidgetStatePropertyAll(EdgeInsets.all(8)),
      ),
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
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  // H5 .history-heading：padding 4px 8px 8px，13px/600，标题右侧显示个数。
                  padding: const EdgeInsets.fromLTRB(8, 4, 8, 8),
                  child: SizedBox(
                    key: _menuHeading,
                    width: 320,
                    child: Row(
                      children: [
                        Text(
                          '最近打开',
                          // H5 13px 文字在 Inter 下行高约 19，Flutter 默认 17，标题区会矮 2px。
                          style: theme.textTheme.labelMedium?.copyWith(
                            fontWeight: FontWeight.w600,
                            height: 19 / 13,
                          ),
                        ),
                        const Spacer(),
                        Text(
                          '${_recent.length} 个',
                          key: const Key('recent-count'),
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                // H5 .recent-list：只有列表滚动，标题与 .menu-actions 固定。
                ConstrainedBox(
                  constraints: BoxConstraints(
                    maxHeight: (_menuMax - _menuChrome(context)).clamp(
                      48.0,
                      407.0,
                    ),
                  ),
                  child: SingleChildScrollView(
                    key: const Key('recent-list'),
                    primary: false,
                    controller: _recentScroll,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        for (final v in _recent)
                          MouseRegion(
                            onEnter: (_) =>
                                setState(() => _hoverRow = v.reference),
                            onExit: (_) => setState(() {
                              if (_hoverRow == v.reference) _hoverRow = null;
                            }),
                            child: ListenableBuilder(
                              listenable: _itemNode('recent-${v.reference}'),
                              builder: (context, child) => Container(
                                key: Key('row-${v.reference}'),
                                width: 344,
                                // H5 实测 .vault-row 高 39。
                                height: rowH,
                                // H5 .history-item+.history-item{margin-top:4px}
                                margin: EdgeInsets.only(
                                  top: v == _recent.first ? 0 : 4,
                                ),
                                // H5 .vault-row:focus-visible：只在键盘导航时给整行 2px 内描边；
                                // 鼠标打开菜单时焦点也会落到当前行，但不显示。
                                foregroundDecoration:
                                    _keyNav &&
                                        _itemNode('recent-${v.reference}')
                                            .hasFocus
                                    ? BoxDecoration(
                                        border: Border.all(
                                          color: theme.focusColor,
                                          width: 2,
                                        ),
                                        borderRadius: BorderRadius.circular(6),
                                      )
                                    : null,
                                decoration: BoxDecoration(
                                  color: _rowFill(context, v),
                                  borderRadius: BorderRadius.circular(6),
                                ),
                                child: child,
                              ),
                              child: Row(
                                children: [
                                  Expanded(
                                    child: MenuItemButton(
                                      key: Key('recent-${v.reference}'),
                                      focusNode: _itemNode(
                                        'recent-${v.reference}',
                                      ),
                                      style: ButtonStyle(
                                        minimumSize: WidgetStatePropertyAll(
                                          Size(0, rowH),
                                        ),
                                        // 行底色由外层 history-item 负责；按钮自身不再叠一块直角的深色高亮。
                                        backgroundColor:
                                            const WidgetStatePropertyAll(
                                              Colors.transparent,
                                            ),
                                        overlayColor:
                                            const WidgetStatePropertyAll(
                                              Colors.transparent,
                                            ),
                                        shape: WidgetStatePropertyAll(
                                          RoundedRectangleBorder(
                                            borderRadius: BorderRadius.circular(
                                              6,
                                            ),
                                          ),
                                        ),
                                        side: const WidgetStatePropertyAll(
                                          BorderSide.none,
                                        ),
                                      ),
                                      onPressed: _busy
                                          ? null
                                          : () => _choose(v.reference),
                                      // H5 row-status：先状态（不可用/只读，可编辑不标），当前库再追加勾选。
                                      trailingIcon:
                                          (v.unavailable ||
                                              v.readOnly ||
                                              v.reference == _selected)
                                          ? Row(
                                              mainAxisSize: MainAxisSize.min,
                                              children: [
                                                if (v.unavailable || v.readOnly)
                                                  _statusChip(context, v),
                                                if ((v.unavailable ||
                                                        v.readOnly) &&
                                                    v.reference == _selected)
                                                  const SizedBox(width: 6),
                                                if (v.reference == _selected)
                                                  const Icon(
                                                    Icons.check,
                                                    size: 18,
                                                  ),
                                              ],
                                            )
                                          : null,
                                      child: KeyedSubtree(
                                        child: Text(
                                          name(v),
                                          key: const Key('recent-name'),
                                          overflow: TextOverflow.ellipsis,
                                          // H5 .is-unavailable .identity strong：失效库名用 muted。
                                          style: v.unavailable
                                              ? TextStyle(
                                                  color: theme
                                                      .colorScheme
                                                      .onSurfaceVariant,
                                                )
                                              : null,
                                        ),
                                      ),
                                    ),
                                  ),
                                  // 产品清单 §2.3：ⓘ 显示文件名、目录和已知的 KDBX 版本（H5 vaultInfo）。
                                  Builder(
                                    builder: (anchor) => IconButton(
                                      key: Key('info-${v.reference}'),
                                      focusNode: _infoNode(v.reference),
                                      tooltip: '${name(v)}的密码库信息',
                                      padding: EdgeInsets.zero,
                                      constraints: BoxConstraints.tightFor(
                                        width: rowH - 7,
                                        height: rowH,
                                      ),
                                      iconSize: 18,
                                      isSelected: _infoRef == v.reference,
                                      icon: const Icon(Icons.info_outline),
                                      onPressed: () => _toggleInfo(anchor, v),
                                    ),
                                  ),
                                  IconButton(
                                    key: Key('forget-${v.reference}'),
                                    tooltip: '从最近打开中移除',
                                    padding: EdgeInsets.zero,
                                    constraints: BoxConstraints.tightFor(
                                      width: rowH - 7,
                                      height: rowH,
                                    ),
                                    iconSize: 18,
                                    icon: const Icon(Icons.close),
                                    onPressed: () => _forget(v.reference),
                                  ),
                                ],
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
                // H5 .menu-actions：flex:none，上边线，margin-top/padding-top 各 4。
                const SizedBox(height: 4),
                const Divider(height: 1),
                const SizedBox(height: 4),
                MenuItemButton(
                  key: const Key('open'),
                  focusNode: _itemNode('open'),
                  // H5 .menu-action min-height 38，与「新建密码库」一致。
                  style: const ButtonStyle(
                    minimumSize: WidgetStatePropertyAll(Size(0, 38)),
                    visualDensity: VisualDensity.compact,
                  ),
                  leadingIcon: const Icon(Icons.folder_open_outlined),
                  onPressed: _busy ? null : _open,
                  child: const Text('打开其他密码库…'),
                ),
                MenuItemButton(
                  key: const Key('create-menu'),
                  // H5 .menu-action min-height 38。
                  style: const ButtonStyle(
                    minimumSize: WidgetStatePropertyAll(Size(0, 38)),
                    visualDensity: VisualDensity.compact,
                  ),
                  focusNode: _itemNode('create-menu'),
                  leadingIcon: const Icon(Icons.add),
                  onPressed: _busy ? null : _startCreate,
                  child: const Text('新建密码库'),
                ),
              ],
            ),
          ),
        ),
      ],
      // 锚点占满表单宽度，菜单与 H5 一样从左缘展开、与表单同宽。
      builder: (context, controller, _) => Center(
        child: TextButton.icon(
          key: const Key('vault-trigger'),
          focusNode: _triggerFocus,
          // H5 .current-vault .chooser-trigger：文字与箭头用 --secondary。
          style: TextButton.styleFrom(
            foregroundColor: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
          onPressed: _busy
              ? null
              : () {
                  if (controller.isOpen) return controller.close();
                  final box = context.findRenderObject()! as RenderBox;
                  final bottom = box
                      .localToGlobal(Offset(0, box.size.height))
                      .dy;
                  final space = MediaQuery.sizeOf(context).height - bottom - 16;
                  setState(() => _menuMax = space.clamp(120.0, 407.0));
                  controller.open();
                },
          iconAlignment: IconAlignment.end,
          icon: const Icon(Icons.expand_more),
          label: Text(
            current == null ? '选择密码库' : name(current),
            key: const Key('selected-vault'),
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ),
    );
  }

  @override
  void dispose() {
    _hold.dispose();
    HardwareKeyboard.instance.removeHandler(_onKey);
    _intro.dispose();
    _recentScroll.dispose();
    _sub.cancel();
    _password.dispose();
    _passwordFocus.dispose();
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

class Workspace extends StatefulWidget {
  const Workspace({super.key, required this.host, required this.onLock});

  final EffectHost host;
  final VoidCallback onLock;

  @override
  State<Workspace> createState() => _WorkspaceState();
}

class _WorkspaceState extends State<Workspace> {
  GroupNodeView? _root;
  String? _group;
  List<EntrySummaryView> _entries = const [];
  String? _entry;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  void _reload() {
    try {
      _root = listGroups();
      _entries = listEntries(groupId: _group);
    } on OpenErrorView {
      _root = null;
      _entries = const [];
    }
  }

  void _selectGroup(String? id) => setState(() {
    _group = id;
    _entry = null;
    _reload();
  });

  @override
  Widget build(BuildContext context) {
    final root = _root;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          width: 220,
          child: Column(
            children: [
              Expanded(
                child: ListView(
                  children: [
                    ListTile(
                      key: const Key('group-all'),
                      selected: _group == null,
                      leading: const Icon(Icons.apps),
                      title: const Text('全部'),
                      onTap: () => _selectGroup(null),
                    ),
                    if (root != null)
                      for (final g in root.children) ..._groupTiles(g, 0),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.all(12),
                child: FilledButton.tonalIcon(
                  key: const Key('lock'),
                  onPressed: widget.onLock,
                  icon: const Icon(Icons.lock),
                  label: const Text('锁定'),
                ),
              ),
            ],
          ),
        ),
        const VerticalDivider(width: 1),
        SizedBox(
          width: 300,
          child: ListView(
            children: [
              for (final e in _entries)
                ListTile(
                  key: Key('entry-${e.id}'),
                  selected: e.id == _entry,
                  title: Text(e.title ?? '（无标题）'),
                  subtitle: e.username == null ? null : Text(e.username!),
                  onTap: () => setState(() => _entry = e.id),
                ),
            ],
          ),
        ),
        const VerticalDivider(width: 1),
        Expanded(
          child: _entry == null
              ? const SizedBox.shrink()
              : EntryDetail(
                  key: ValueKey(_entry),
                  id: _entry!,
                  host: widget.host,
                ),
        ),
      ],
    );
  }

  Iterable<Widget> _groupTiles(GroupNodeView g, int depth) sync* {
    yield ListTile(
      key: Key('group-${g.name}'),
      selected: g.id == _group,
      contentPadding: EdgeInsets.only(left: 16.0 + 12.0 * depth.clamp(0, 4)),
      leading: const Icon(Icons.folder_outlined),
      title: Tooltip(
        message: g.name,
        child: Text(g.name, overflow: TextOverflow.ellipsis),
      ),
      onTap: () => _selectGroup(g.id),
    );
    for (final c in g.children) {
      yield* _groupTiles(c, depth + 1);
    }
  }
}

class EntryDetail extends StatefulWidget {
  const EntryDetail({super.key, required this.id, required this.host});

  final String id;
  final EffectHost host;

  @override
  State<EntryDetail> createState() => _EntryDetailState();
}

class _EntryDetailState extends State<EntryDetail> {
  EntryDetailView? _detail;
  final Map<String, String> _revealed = {};

  @override
  void initState() {
    super.initState();
    try {
      _detail = getEntry(id: widget.id);
    } on OpenErrorView {
      _detail = null;
    }
  }

  void _toggle(String key) {
    setState(() {
      if (_revealed.remove(key) == null) {
        try {
          _revealed[key] = revealField(id: widget.id, key: key);
        } on OpenErrorView catch (e) {
          showToast(context, errorText(e));
        }
      }
    });
  }

  Future<void> _copy(String key) async {
    try {
      await widget.host.run(copyField(id: widget.id, key: key));
      if (!mounted) return;
      showToast(context, '已复制 $key。');
    } on OpenErrorView catch (e) {
      if (!mounted) return;
      showToast(context, errorText(e));
    }
  }

  @override
  void dispose() {
    _revealed.clear();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final d = _detail;
    if (d == null) return const Center(child: Text('条目不存在。'));
    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 720),
        child: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            for (final f in d.fields)
              ListTile(
                key: Key('field-${f.key}'),
                title: Text(f.key),
                subtitle: Text(
                  f.protected
                      ? (_revealed[f.key] ?? '••••••••')
                      : (f.value ?? ''),
                ),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (f.protected)
                      IconButton(
                        key: Key('reveal-${f.key}'),
                        tooltip: _revealed.containsKey(f.key) ? '隐藏' : '显示',
                        icon: Icon(
                          _revealed.containsKey(f.key)
                              ? Icons.visibility_off
                              : Icons.visibility,
                        ),
                        onPressed: () => _toggle(f.key),
                      ),
                    IconButton(
                      key: Key('copy-${f.key}'),
                      tooltip: '复制',
                      icon: const Icon(Icons.copy),
                      onPressed: () => _copy(f.key),
                    ),
                  ],
                ),
              ),
            if (d.tags.isNotEmpty)
              ListTile(
                title: const Text('标签'),
                subtitle: Text(d.tags.join('，')),
              ),
            if (d.notes != null)
              ListTile(title: const Text('备注'), subtitle: Text(d.notes!)),
          ],
        ),
      ),
    );
  }
}

/// H5 vault-info-panel：库信息浮层。宽 320、内边距 16、圆角 14；
/// 放得下时贴菜单右侧 8，否则在 ⓘ 下方或上方，距窗口边至少 12。
class _VaultInfoPanel extends StatelessWidget {
  const _VaultInfoPanel({
    required this.vault,
    required this.anchor,
    required this.groupId,
    required this.onClose,
    this.beside,
  });
  final RecentVaultView vault;
  final Rect anchor;
  final double? beside;
  final Object groupId;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final size = MediaQuery.sizeOf(context);
    const inset = 12.0, gap = 8.0;
    final width = (size.width - 24).clamp(0.0, 320.0);
    final minor = vault.kdbxMinor;

    Widget field(String label, Widget value) => Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: theme.textTheme.bodySmall?.copyWith(
              color: scheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 4),
          value,
        ],
      ),
    );

    final version = minor == null
        ? Text(
            '未知',
            key: const Key('vault-info-version-unknown'),
            style: theme.textTheme.bodySmall?.copyWith(
              color: scheme.onSurfaceVariant,
            ),
          )
        : Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
            decoration: BoxDecoration(
              color: scheme.tertiaryContainer,
              borderRadius: BorderRadius.circular(6),
            ),
            child: Text(
              'KDBX 4.$minor',
              style: theme.textTheme.bodySmall?.copyWith(
                fontWeight: FontWeight.w600,
                color: scheme.onTertiaryContainer,
              ),
            ),
          );

    final card = Material(
      key: const Key('vault-info-panel'),
      color: scheme.surface,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: scheme.outlineVariant),
      ),
      child: SizedBox(
        width: width,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Container(
                    width: 34,
                    height: 34,
                    decoration: BoxDecoration(
                      color: scheme.primaryContainer,
                      shape: BoxShape.circle,
                    ),
                    child: Icon(
                      Icons.lock_outline,
                      size: 18,
                      color: scheme.onPrimaryContainer,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      vault.displayName ?? vault.fileName,
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  IconButton(
                    key: const Key('vault-info-close'),
                    autofocus: true,
                    tooltip: '关闭密码库信息',
                    iconSize: 18,
                    style: IconButton.styleFrom(
                      fixedSize: const Size.square(30),
                      minimumSize: const Size.square(30),
                      padding: EdgeInsets.zero,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(6),
                      ),
                    ),
                    icon: Icon(Icons.close, color: scheme.onSurfaceVariant),
                    onPressed: onClose,
                  ),
                ],
              ),
              const SizedBox(height: 12),
              DecoratedBox(
                decoration: BoxDecoration(
                  color: scheme.surfaceContainerLow,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    field('文件名', Text(vault.fileName)),
                    Divider(height: 1, color: scheme.outlineVariant),
                    field('所在目录', Text(vault.directory)),
                    Divider(height: 1, color: scheme.outlineVariant),
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 8,
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              '格式版本',
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: scheme.onSurfaceVariant,
                              ),
                            ),
                          ),
                          version,
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );

    return CustomSingleChildLayout(
      delegate: _InfoLayout(
        anchor: anchor,
        beside: beside,
        inset: inset,
        gap: gap,
      ),
      child: TapRegion(
        groupId: groupId,
        onTapOutside: (_) => onClose(),
        child: Shortcuts(
          shortcuts: const {
            SingleActivator(LogicalKeyboardKey.escape): DismissIntent(),
          },
          child: Actions(
            actions: {
              DismissIntent: CallbackAction<DismissIntent>(
                onInvoke: (_) {
                  onClose();
                  return null;
                },
              ),
            },
            // H5 .vault-info-panel：box-shadow 0 8px 26px #20283d25，大模糊、低不透明度。
            child: FocusScope(
              autofocus: true,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(14),
                  boxShadow: const [
                    BoxShadow(
                      offset: Offset(0, 8),
                      blurRadius: 26,
                      color: Color(0x2520283D),
                    ),
                  ],
                ),
                child: card,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _InfoLayout extends SingleChildLayoutDelegate {
  const _InfoLayout({
    required this.anchor,
    required this.beside,
    required this.inset,
    required this.gap,
  });
  final Rect anchor;
  final double? beside;
  final double inset, gap;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints c) =>
      BoxConstraints.loose(c.biggest).deflate(EdgeInsets.all(inset));

  @override
  Offset getPositionForChild(Size size, Size child) {
    final side = beside == null ? null : beside! + gap;
    final fits = side != null && side + child.width <= size.width - inset;
    final left = fits ? side : anchor.right - child.width;
    final top = fits
        ? anchor.top
        : anchor.bottom + gap + child.height <= size.height - inset
        ? anchor.bottom + gap
        : anchor.top - child.height - gap;
    double clamp(double v, double max) =>
        v.clamp(inset, (max - inset).clamp(inset, double.infinity));
    return Offset(
      clamp(left, size.width - child.width),
      clamp(top, size.height - child.height),
    );
  }

  @override
  bool shouldRelayout(_InfoLayout old) =>
      old.anchor != anchor || old.beside != beside;
}
