// 页面：欢迎/最近列表、解锁、分组树、条目列表、条目详情。
// UI 只维护导航、选择和未提交输入；业务状态来自 Rust 的事件与查询。

import 'package:flutter/services.dart'
    show KeyEvent, KeyUpEvent, LogicalKeyboardKey, PlatformException;

import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../host/effect_host.dart';
import '../platform/platform_channel.dart';
import '../theme/theme.dart';
import '../ui/ui.dart';
import '../src/rust/api/session.dart';
import '../src/rust/api/vault.dart';
import 'create_vault.dart';

part 'workspace_view.dart';

/// 共享浮动 Toast：限宽悬浮、替换上一条，不遮挡侧栏底部的锁定。
void showToast(BuildContext context, String text) =>
    KStatusToast.show(context, text);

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

/// 锁定原因的浮动提示；null 表示不提示。
String? lockReasonText(LockReasonView? r) => switch (r) {
  LockReasonView.idle => '闲置后已自动锁定。',
  LockReasonView.screenLocked => '锁屏后已自动锁定。',
  LockReasonView.sleep => '睡眠后已自动锁定。',
  LockReasonView.manual || LockReasonView.switched || null => null,
};

/// 解锁中按钮下方的说明：KDF 类型来自 Rust，未知时只说正在计算。
String kdfText(KdfKindView? k) => switch (k) {
  KdfKindView.argon2Id => '正在计算密钥（Argon2id）',
  KdfKindView.argon2D => '正在计算密钥（Argon2d）',
  KdfKindView.aesKdf => '正在计算密钥（AES-KDF）',
  null => '正在计算密钥…',
};

/// 当前库失效的说明；原因来自 Rust 的最近记录。
String unavailableText(UnavailableReasonView? r) => switch (r) {
  UnavailableReasonView.notFound => '找不到这个文件。',
  UnavailableReasonView.permissionDenied => '没有访问这个文件的权限。',
  UnavailableReasonView.unreadable || null => '当前文件无法读取。',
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
  late final StreamSubscription<DroppedFile> _drops;
  late final StreamSubscription<String> _menus;
  List<RecentVaultView> _recent = recentVaults();
  String? _selected;
  bool _unlocked = false;
  bool _busy = false;

  /// 忙碌来自解锁提交（而非重试或新建）；只在这时显示 KDF 说明。
  bool _unlocking = false;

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
    // §2.5 简化一致性：启动时清理不在登记中的 Keychain 条目，不读内容、不弹验证。
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => widget.host.run(sweepQuickUnlock()),
    );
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
    _drops = widget.platform.fileDrops().listen(_onDrop);
    // product.md §11：⌘, 打开应用设置窗口（macOS 独立窗口）。
    _menus = widget.platform.menuSelections().listen((item) {
      if (item == 'appSettings') {
        widget.platform.openWindow('settingsMain', 'appSettings');
      }
    });
    if (widget.recentCorrupted) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _toast('最近列表已损坏，已重置为空。');
      });
    }
  }

  void _toast(String text) => showToast(context, text);

  /// §2.5：Rust 发出 KeychainGet（系统弹出 Touch ID），读到后按主密码解锁同样的流程继续。
  Future<void> _quickUnlock(String reference) async {
    setState(() {
      _busy = true;
      _unlocking = true;
      _passwordError = null;
    });
    await widget.host.run(quickUnlock(reference: reference));
  }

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
          _unlocking = false;
          _unlocked = true;
          _password.clear();
        case EventKind.unlockFailed:
          _busy = false;
          _unlocking = false;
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
          // 自动锁定说明原因；手动锁定与切库不提示（原因由 Rust 给出）。
          final reason = lockReasonText(e.lockReason);
          if (reason != null) _toast(reason);
        case EventKind.clipboardCleared:
          _toast('剪贴板已清除。');
        case EventKind.recentSaveFailed:
          _toast('最近列表未能保存。');
        // 开启、关闭的结果由设置页呈现（各窗口只收自己发起的事件）。
        case EventKind.quickUnlockEnabled ||
            EventKind.quickUnlockDisabled ||
            EventKind.quickUnlockEnableFailed:
          break;
        case EventKind.quickUnlockFailed:
          _busy = false;
          _unlocking = false;
          if (e.quickError == QuickUnlockErrorView.invalidated) {
            _toast('快速解锁已失效，请用主密码解锁后重新开启。');
          } else if (e.quickError != QuickUnlockErrorView.cancelled) {
            _toast('快速解锁不可用，请使用主密码。');
          }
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

  /// 拖入文件：签发引用后走与「打开」相同的检查；是否是 KDBX 由 Rust 判定。
  Future<void> _onDrop(DroppedFile d) async {
    if (_busy || _unlocked) return;
    final PickedFile? picked;
    try {
      picked = await widget.platform.createReference(d.handle);
    } on PlatformException {
      _toast('无法读取拖入的文件。');
      return;
    }
    if (picked == null) return;
    await widget.host.run(
      inspectFile(
        reference: picked.reference,
        path: picked.path,
        writable: picked.writable,
      ),
    );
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
      _unlocking = true;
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
        _unlocking = false;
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
      onPointerDown: (_) => widget.host.activity(),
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
            children: [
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
                      borderRadius: BorderRadius.circular(
                        KBrand.markRadiusSplash -
                            (KBrand.markRadiusSplash - KBrand.markRadiusForm) *
                                fly,
                      ),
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
    _closeInfo();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (_focusPasswordOnClose) {
        _focusPasswordOnClose = false;
        _passwordFocus.requestFocus();
      } else if (!_passwordFocus.hasFocus && !_creating) {
        _triggerFocus.requestFocus();
      }
    });
  }

  void _focusCurrentItem() {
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
        // 意图交给 Rust；Rust 发出 RevealInFileManager 效果，宿主执行。
        onReveal: () {
          _closeInfo();
          widget.host.run(revealRecent(reference: v.reference));
        },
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
    if (_menu.isOpen) {
      // 菜单关闭回调统一处理焦点，避免两个下一帧回调争抢。
      _focusPasswordOnClose = true;
    } else {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _passwordFocus.requestFocus();
      });
    }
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
    final ui = KUi.of(context);
    final c = ui.colors;
    // 页面内边距是最小留白，表单本身居中（docs/dev/ui.md「布局关系」）。
    Widget page(Widget child) => Center(
      child: SingleChildScrollView(
        padding: EdgeInsets.all(ui.metrics.pageInset),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: KLayout.authMax),
          child: child,
        ),
      ),
    );
    if (_creating) {
      return page(
        CreateVaultForm(
          platform: widget.platform,
          busy: _busy,
          error: _createError,
          onSubmit: _create,
          onCancel: () => setState(() => _creating = false),
        ),
      );
    }
    RecentVaultView? current;
    for (final v in _recent) {
      if (v.reference == _selected) current = v;
    }
    String name(RecentVaultView v) => v.displayName ?? v.fileName;
    final secondary = ui.style(ui.type.body, color: c.onSurfaceVariant);
    return page(
      Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // 开场时闪屏标志飞到这里，落定前隐藏这一份。
          Center(
            child: Opacity(
              opacity: _introDone(context) ? 1 : 0,
              child: ClipRRect(
                key: _formLogo,
                borderRadius: BorderRadius.circular(KBrand.markRadiusForm),
                child: Image.asset(
                  'assets/branding/keelune-mark.png',
                  width: KBrand.markForm,
                  height: KBrand.markForm,
                ),
              ),
            ),
          ),
          const SizedBox(height: KSpace.xl),
          Text(
            current == null ? 'Keelune' : '解锁密码库',
            textAlign: TextAlign.center,
            style: ui.style(KTypeTokens.pageTitle),
          ),
          if (current == null) ...[
            const SizedBox(height: KSpace.sm),
            Text('管理本地密码库', textAlign: TextAlign.center, style: secondary),
            // 有历史时显示库选择器（docs/dev/ui.md「欢迎与解锁」）。
            if (_recent.isNotEmpty) ...[
              const SizedBox(height: KSpace.lg),
              _vaultMenu(context, null, name),
            ],
            const SizedBox(height: KSpace.xl),
            KButton(
              '打开密码库',
              key: const Key('open'),
              kind: KButtonKind.primary,
              icon: Icons.folder_open_outlined,
              form: true,
              onPressed: _open,
            ),
            const SizedBox(height: KSpace.md),
            KButton(
              '新建密码库',
              key: const Key('create'),
              kind: KButtonKind.quiet,
              icon: Icons.add,
              onPressed: _startCreate,
            ),
          ] else ...[
            const SizedBox(height: KSpace.sm),
            // 菜单宽度取整行表单宽度：Flexible 插槽只有触发器那么宽，在里面量会把菜单压窄。
            LayoutBuilder(
              builder: (context, form) => Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Flexible(
                    child: _vaultMenu(
                      context,
                      current,
                      name,
                      width: form.maxWidth.isFinite ? form.maxWidth : null,
                    ),
                  ),
                  if (current!.unavailable) ...[
                    const SizedBox(width: KSpace.xs),
                    // 按钮及顺序由 Rust 按失效原因给出，Flutter 只做映射。
                    for (final a in recoveryActions(
                      reference: current.reference,
                    ))
                      _recoveryButton(a, current.reference),
                  ],
                ],
              ),
            ),
            if (current.unavailable)
              Text(
                unavailableText(current.unavailableReason),
                key: const Key('unavailable-reason'),
                textAlign: TextAlign.center,
                style: ui.style(ui.type.caption, color: c.onSurfaceVariant),
              ),
            const SizedBox(height: KSpace.xl),
            KField(
              label: '主密码',
              fieldKey: const Key('password'),
              controller: _password,
              focusNode: _passwordFocus,
              obscure: true,
              autofocus: true,
              enabled: !_busy && !current.unavailable,
              error: _passwordError,
              help: _keyFileHint ? kKeyFileHint : null,
              helpKey: const Key('key-file-hint'),
              onSubmitted: (_) => _unlock(),
              onChanged: (_) {
                if (_passwordError != null || _keyFileHint) {
                  setState(() {
                    _passwordError = null;
                    _keyFileHint = false;
                  });
                }
              },
            ),
            const SizedBox(height: KSpace.md),
            KButton(
              _busy ? '正在解锁' : '解锁',
              key: const Key('unlock'),
              kind: KButtonKind.primary,
              form: true,
              busy: _busy,
              onPressed: current.unavailable ? null : _unlock,
            ),
            if (_busy && _unlocking) ...[
              const SizedBox(height: KSpace.sm),
              Text(
                kdfText(vaultKdf(reference: current.reference)),
                key: const Key('unlock-kdf'),
                textAlign: TextAlign.center,
                style: ui.style(ui.type.caption, color: c.onSurfaceVariant),
              ),
            ],
            // §2.5：已配置时显示，主密码入口始终保留。
            // 未配置时只隐藏、仍占位：表单整体居中，按钮有无不能让上方布局上下跳动。
            const SizedBox(height: KSpace.md),
            Visibility(
              visible: quickUnlockConfigured(reference: current.reference),
              maintainSize: true,
              maintainAnimation: true,
              maintainState: true,
              child: KButton(
                '使用 Touch ID 解锁',
                key: quickUnlockConfigured(reference: current.reference)
                    ? const Key('quick-unlock')
                    : null,
                icon: Icons.fingerprint,
                onPressed:
                    !quickUnlockConfigured(reference: current.reference) ||
                        _busy ||
                        current.unavailable
                    ? null
                    // 外层已判空；闭包内不能提升类型。
                    : () => _quickUnlock(current!.reference),
              ),
            ),
          ],
        ],
      ),
    );
  }

  /// Rust 给出的恢复操作 → quiet 按钮。
  Widget _recoveryButton(RecoveryActionView a, String reference) {
    final (label, key, VoidCallback action) = switch (a) {
      RecoveryActionView.retry => ('重试', 'retry', () => _retry(reference)),
      // TODO(第 6 步)：平台 createReference 接入后改为针对同一文件重新授权
      RecoveryActionView.reauthorize => ('重新授权…', 'reauthorize', _open),
      // 走普通打开流程；同一文件由 Rust 去重并释放旧引用。
      RecoveryActionView.chooseOther => ('重新选择…', 'reselect', _open),
    };
    return KButton(
      label,
      key: Key(key),
      kind: KButtonKind.quiet,
      onPressed: _busy ? null : action,
    );
  }

  // H5 historyItem：按 id 散列取 rose / mint / apricot。H5 与 surface 按 65% 混合；
  // 2026-11-28 换 Tailwind 配色后直接用浅底色（用户确认），不再冲淡。
  // 当前库的选中色、悬停与按下反馈由 KMenuRow 统一处理。
  Color _rowFill(BuildContext context, RecentVaultView v) {
    final c = KeeluneTokens.of(context).colors;
    var h = 0;
    for (final u in v.reference.codeUnits) {
      h = (h * 31 + u) % 3;
    }
    return Color.lerp(c.surface, [c.roseC, c.tealC, c.orangeC][h], 1.0)!;
  }

  Widget _vaultMenu(
    BuildContext context,
    RecentVaultView? current,
    String Function(RecentVaultView) name, {
    double? width,
  }) {
    // H5 .popover left:0;right:0：菜单与表单同宽，否则下方「解锁」按钮会从右缘露出。
    if (width != null) return _vaultMenuAnchor(context, current, name, width);
    return LayoutBuilder(
      builder: (context, box) => _vaultMenuAnchor(
        context,
        current,
        name,
        box.maxWidth.isFinite ? box.maxWidth : KLayout.authMax,
      ),
    );
  }

  Widget _vaultMenuAnchor(
    BuildContext context,
    RecentVaultView? current,
    String Function(RecentVaultView) name,
    double width,
  ) {
    return KMenuAnchor(
      controller: _menu,
      onOpen: _focusCurrentItem,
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
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                KMenuHeader(
                  key: _menuHeading,
                  title: '最近打开',
                  trailing: '${_recent.length} 个',
                  trailingKey: const Key('recent-count'),
                ),
                // H5 .recent-list：只有列表滚动，标题与底部操作固定。
                ConstrainedBox(
                  constraints: BoxConstraints(
                    maxHeight: (_menuMax - _menuChrome(context)).clamp(
                      KPopover.listMin,
                      KPopover.menuMax,
                    ),
                  ),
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
                              key: Key('recent-${v.reference}'),
                              label: name(v),
                              muted: v.unavailable,
                              selected: v.reference == _selected,
                              fill: _rowFill(context, v),
                              focusNode: _itemNode('recent-${v.reference}'),
                              onPressed: _busy
                                  ? null
                                  : () => _choose(v.reference),
                              // H5 row-status：不可用/只读标色块，可编辑不标。
                              status: v.unavailable || v.readOnly
                                  ? KStatusChip(
                                      key: Key('status-${v.reference}'),
                                      label: v.unavailable ? '不可用' : '只读',
                                      tone: v.unavailable
                                          ? KStatusTone.error
                                          : KStatusTone.warning,
                                    )
                                  : null,
                              trailingActions: [
                                // 产品清单 §2.3：ⓘ 显示文件名、目录和 KDBX 版本。
                                Builder(
                                  builder: (anchor) => KIconAction(
                                    key: Key('info-${v.reference}'),
                                    focusNode: _infoNode(v.reference),
                                    label: '${name(v)}的密码库信息',
                                    icon: Icons.info_outline,
                                    selected: _infoRef == v.reference,
                                    onPressed: () => _toggleInfo(anchor, v),
                                  ),
                                ),
                                KIconAction(
                                  key: Key('forget-${v.reference}'),
                                  label: '从最近打开中移除',
                                  icon: Icons.close,
                                  onPressed: () => _forget(v.reference),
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
                  leading: const Icon(Icons.folder_open_outlined),
                  label: '打开其他密码库…',
                  onPressed: _busy ? null : _open,
                ),
                KMenuRow(
                  key: const Key('create-menu'),
                  focusNode: _itemNode('create-menu'),
                  leading: const Icon(Icons.add),
                  label: '新建密码库',
                  onPressed: _busy ? null : _startCreate,
                ),
              ],
            ),
          ),
        ),
      ],
      builder: (context, controller) => KSelectionTrigger(
        key: const Key('vault-trigger'),
        labelKey: const Key('selected-vault'),
        focusNode: _triggerFocus,
        open: controller.isOpen,
        label: current == null ? '选择密码库' : name(current),
        onPressed: _busy
            ? null
            : () {
                if (controller.isOpen) return controller.close();
                final box = context.findRenderObject()! as RenderBox;
                final bottom = box.localToGlobal(Offset(0, box.size.height)).dy;
                final space =
                    MediaQuery.sizeOf(context).height - bottom - KSpace.lg;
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
    _drops.cancel();
    _menus.cancel();
    _hold.dispose();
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

/// H5 vault-info-panel：库信息浮层。宽 320、内边距 16、圆角 14；
/// 放得下时贴菜单右侧 8，否则在 ⓘ 下方或上方，距窗口边至少 12。
class _VaultInfoPanel extends StatelessWidget {
  const _VaultInfoPanel({
    required this.vault,
    required this.anchor,
    required this.groupId,
    required this.onClose,
    required this.onReveal,
    this.beside,
  });
  final RecentVaultView vault;
  final Rect anchor;
  final double? beside;
  final Object groupId;
  final VoidCallback onClose;
  final VoidCallback onReveal;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final size = MediaQuery.sizeOf(context);
    const inset = KPopover.edgeInset, gap = KPopover.anchorGap;
    final width = (size.width - inset * 2).clamp(0.0, KPopover.infoWidth);
    final minor = vault.kdbxMinor;

    Widget field(String label, Widget value) => Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: KSpace.md,
        vertical: KSpace.sm,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: theme.textTheme.bodySmall?.copyWith(
              color: scheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: KSpace.xs),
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
            padding: const EdgeInsets.symmetric(
              horizontal: KControlShared.chipPadH,
              vertical: KControlShared.chipPadV,
            ),
            decoration: BoxDecoration(
              color: scheme.tertiaryContainer,
              borderRadius: BorderRadius.circular(KRadius.chip),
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
        borderRadius: BorderRadius.circular(KRadius.popover),
        side: BorderSide(color: scheme.outlineVariant),
      ),
      child: SizedBox(
        width: width,
        child: Padding(
          padding: const EdgeInsets.all(KPopover.infoPad),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Container(
                    width: KPopover.headerIcon,
                    height: KPopover.headerIcon,
                    decoration: BoxDecoration(
                      color: scheme.primaryContainer,
                      shape: BoxShape.circle,
                    ),
                    child: Icon(
                      Icons.lock_outline,
                      size: KIconSize.md,
                      color: scheme.onPrimaryContainer,
                    ),
                  ),
                  const SizedBox(width: KSpace.sm),
                  Expanded(
                    child: Text(
                      vault.displayName ?? vault.fileName,
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  KIconAction(
                    key: const Key('vault-info-close'),
                    autofocus: true,
                    label: '关闭密码库信息',
                    icon: Icons.close,
                    onPressed: onClose,
                  ),
                ],
              ),
              const SizedBox(height: KSpace.md),
              DecoratedBox(
                decoration: BoxDecoration(
                  color: scheme.surfaceContainerLow,
                  borderRadius: BorderRadius.circular(KRadius.control),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    field('文件名', Text(vault.fileName)),
                    Divider(height: 1, color: scheme.outlineVariant),
                    field('所在目录', Text(vault.directory)),
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: KSpace.md,
                      ),
                      child: Align(
                        alignment: AlignmentDirectional.centerStart,
                        child: KButton(
                          '在 Finder 中显示',
                          key: const Key('vault-info-reveal'),
                          kind: KButtonKind.quiet,
                          icon: Icons.folder_open_outlined,
                          onPressed: vault.unavailable ? null : onReveal,
                        ),
                      ),
                    ),
                    Divider(height: 1, color: scheme.outlineVariant),
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: KSpace.md,
                        vertical: KSpace.sm,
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
                  borderRadius: BorderRadius.circular(KRadius.popover),
                  boxShadow: const [
                    BoxShadow(
                      offset: Offset(0, KPopover.shadowY),
                      blurRadius: KPopover.shadowBlur,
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
