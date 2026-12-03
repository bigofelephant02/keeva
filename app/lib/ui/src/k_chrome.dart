import 'dart:math' as math;

import 'package:flutter/gestures.dart'
    show
        PointerDeviceKind,
        kDoubleTapSlop,
        kDoubleTapTimeout,
        kPrecisePointerPanSlop,
        kPrimaryMouseButton;
import 'package:flutter/services.dart' show SystemUiOverlayStyle;
import 'package:material_ui/material_ui.dart';

import '../../platform/platform_channel.dart';
import '../../theme/theme.dart';

class _KWindowChromeScope extends InheritedWidget {
  const _KWindowChromeScope({
    super.key,
    required this.insets,
    this.onStartWindowDrag,
    this.onTitlebarDoubleClick,
    required super.child,
  });

  final WindowInsets insets;
  final VoidCallback? onStartWindowDrag;
  final VoidCallback? onTitlebarDoubleClick;

  static _KWindowChromeScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_KWindowChromeScope>();

  @override
  bool updateShouldNotify(_KWindowChromeScope oldWidget) =>
      insets != oldWidget.insets ||
      onStartWindowDrag != oldWidget.onStartWindowDrag ||
      onTitlebarDoubleClick != oldWidget.onTitlebarDoubleClick;
}

class _KChromeScope extends InheritedWidget {
  const _KChromeScope({required this.topConsumed, required super.child});

  final bool topConsumed;

  static bool topConsumedOf(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<_KChromeScope>()
          ?.topConsumed ??
      false;

  @override
  bool updateShouldNotify(_KChromeScope oldWidget) =>
      topConsumed != oldWidget.topConsumed;
}

/// 显式桌面空白标题栏拖动与双击区域。
///
/// 仅在宿主上报 `extendsIntoTitlebar == true` 且 `topInset > 0` 时响应左键鼠标拖动与双击；
/// 应显式放在页面空白拖动带或 `Stack` 最底层，使上方控件、输入框、弹窗与遮罩天然接收命中。
class KWindowDragArea extends StatefulWidget {
  const KWindowDragArea({super.key, this.child});

  final Widget? child;

  @override
  State<KWindowDragArea> createState() => _KWindowDragAreaState();
}

class _KWindowDragAreaState extends State<KWindowDragArea> {
  int? _activePointer;
  Offset? _downPosition;
  bool _dragStarted = false;
  Duration? _lastTapUpTime;
  Offset? _lastTapUpPosition;

  void _clearActivePointer() {
    _activePointer = null;
    _downPosition = null;
    _dragStarted = false;
  }

  void _handlePointerDown(PointerDownEvent event, WindowInsets insets) {
    if (event.kind != PointerDeviceKind.mouse ||
        event.buttons != kPrimaryMouseButton ||
        insets.controlRects.any((rect) => rect.contains(event.position))) {
      _clearActivePointer();
      _lastTapUpTime = null;
      _lastTapUpPosition = null;
      return;
    }
    _activePointer = event.pointer;
    _downPosition = event.position;
    _dragStarted = false;
  }

  void _handlePointerMove(
    PointerMoveEvent event,
    VoidCallback? onStartWindowDrag,
  ) {
    if (event.pointer != _activePointer || _dragStarted) return;
    if ((event.buttons & kPrimaryMouseButton) == 0) {
      _clearActivePointer();
      return;
    }
    final down = _downPosition;
    if (down == null) return;
    if ((event.position - down).distance >= kPrecisePointerPanSlop) {
      _dragStarted = true;
      _lastTapUpTime = null;
      _lastTapUpPosition = null;
      onStartWindowDrag?.call();
    }
  }

  void _handlePointerUp(
    PointerUpEvent event,
    WindowInsets insets,
    VoidCallback? onTitlebarDoubleClick,
  ) {
    if (event.pointer != _activePointer) return;
    final dragged = _dragStarted;
    _clearActivePointer();
    if (dragged ||
        insets.controlRects.any((rect) => rect.contains(event.position))) {
      _lastTapUpTime = null;
      _lastTapUpPosition = null;
      return;
    }
    final previousTime = _lastTapUpTime;
    final previousPos = _lastTapUpPosition;
    if (previousTime != null &&
        previousPos != null &&
        (event.timeStamp - previousTime) <= kDoubleTapTimeout &&
        (event.position - previousPos).distance <= kDoubleTapSlop) {
      _lastTapUpTime = null;
      _lastTapUpPosition = null;
      onTitlebarDoubleClick?.call();
      return;
    }
    _lastTapUpTime = event.timeStamp;
    _lastTapUpPosition = event.position;
  }

  void _handlePointerCancel(PointerCancelEvent event) {
    if (event.pointer != _activePointer) return;
    _clearActivePointer();
  }

  @override
  Widget build(BuildContext context) {
    final scope = _KWindowChromeScope.maybeOf(context);
    final insets = scope?.insets ?? WindowInsets.zero;
    final child = widget.child ?? const SizedBox.expand();
    if (!insets.extendsIntoTitlebar || insets.topInset <= 0) {
      return child;
    }
    return Listener(
      behavior: HitTestBehavior.opaque,
      onPointerDown: (e) => _handlePointerDown(e, insets),
      onPointerMove: (e) => _handlePointerMove(e, scope?.onStartWindowDrag),
      onPointerUp: (e) =>
          _handlePointerUp(e, insets, scope?.onTitlebarDoubleClick),
      onPointerCancel: _handlePointerCancel,
      child: child,
    );
  }
}

/// 窗口安全区与宿主透明标题栏避让工具。
///
/// 背景画布延伸至窗口/屏幕边缘；交互控件与文本通过这里获取顶部与底部安全边距，
/// 仅依据宿主上报的 [WindowInsets] 与 [MediaQuery.paddingOf] 计算避让。
abstract final class KWindowChrome {
  /// 注入宿主窗口外框尺寸与拖动/双击回调（仅向子树提供数据，不拦截整窗事件）。
  static Widget host({
    Key? key,
    required WindowInsets insets,
    VoidCallback? onStartWindowDrag,
    VoidCallback? onTitlebarDoubleClick,
    required Widget child,
  }) => _KWindowChromeScope(
    key: key,
    insets: insets,
    onStartWindowDrag: onStartWindowDrag,
    onTitlebarDoubleClick: onTitlebarDoubleClick,
    child: child,
  );

  /// 在 `Stack` 最底层声明与宿主 `topInset` 等高的显式空白标题栏拖动区。
  static Widget titlebarDragBand(BuildContext context) {
    final insets = insetsOf(context);
    if (!insets.extendsIntoTitlebar || insets.topInset <= 0) {
      return const Positioned(
        top: 0,
        left: 0,
        width: 0,
        height: 0,
        child: SizedBox.shrink(),
      );
    }
    return Positioned(
      top: 0,
      left: 0,
      right: 0,
      height: insets.topInset,
      child: const KWindowDragArea(),
    );
  }

  /// 读取当前注入的宿主窗口尺寸；未注入时返回零边距。
  static WindowInsets insetsOf(BuildContext context) =>
      _KWindowChromeScope.maybeOf(context)?.insets ?? WindowInsets.zero;

  /// 返回当前子树仍需避让的窗口边距。
  static EdgeInsets paddingOf(BuildContext context) {
    final media = MediaQuery.paddingOf(context);
    final topConsumed = _KChromeScope.topConsumedOf(context);
    final insets = insetsOf(context);
    final desktopTop = insets.extendsIntoTitlebar ? insets.topInset : 0.0;
    final top = topConsumed ? 0.0 : math.max(media.top, desktopTop);
    return EdgeInsets.fromLTRB(media.left, top, media.right, media.bottom);
  }

  /// 按当前文本方向返回各边安全边距。
  static EdgeInsetsDirectional directionalPaddingOf(BuildContext context) {
    final padding = paddingOf(context);
    return switch (Directionality.of(context)) {
      TextDirection.ltr => EdgeInsetsDirectional.fromSTEB(
        padding.left,
        padding.top,
        padding.right,
        padding.bottom,
      ),
      TextDirection.rtl => EdgeInsetsDirectional.fromSTEB(
        padding.right,
        padding.top,
        padding.left,
        padding.bottom,
      ),
    };
  }

  /// 返回标题栏内系统控制区在窗口左右两侧占据的水平避让宽度。
  static EdgeInsets titlebarPaddingOf(BuildContext context) {
    final insets = insetsOf(context);
    if (!insets.extendsIntoTitlebar ||
        _KChromeScope.topConsumedOf(context) ||
        insets.controlRects.isEmpty) {
      return EdgeInsets.zero;
    }
    final width = MediaQuery.sizeOf(context).width;
    if (width <= 0) return EdgeInsets.zero;
    var left = 0.0;
    var right = 0.0;
    final mid = width / 2;
    for (final rect in insets.controlRects) {
      if (rect.center.dx <= mid) {
        left = math.max(left, rect.right);
      } else {
        right = math.max(right, width - rect.left);
      }
    }
    return EdgeInsets.fromLTRB(left, 0, right, 0);
  }

  /// 按当前文本方向返回标题栏内系统控制区的起始/末尾避让宽度。
  static EdgeInsetsDirectional directionalTitlebarPaddingOf(
    BuildContext context,
  ) {
    final physical = titlebarPaddingOf(context);
    return switch (Directionality.of(context)) {
      TextDirection.ltr => EdgeInsetsDirectional.fromSTEB(
        physical.left,
        0,
        physical.right,
        0,
      ),
      TextDirection.rtl => EdgeInsetsDirectional.fromSTEB(
        physical.right,
        0,
        physical.left,
        0,
      ),
    };
  }

  /// 计算顶栏内容应有的顶部内边距，避开透明标题栏控制区与移动端状态栏。
  static double topBarSpacing(
    BuildContext context, {
    double fallback = KSpace.lg,
  }) {
    final top = paddingOf(context).top;
    return top > 0 ? math.max(fallback, top + KSpace.xs) : fallback;
  }

  /// 标记指定方向的安全区已由上层布局消耗，避免下层重复留白。
  static Widget consume({
    Key? key,
    bool top = false,
    bool bottom = false,
    bool left = false,
    bool right = false,
    required Widget child,
  }) => Builder(
    key: key,
    builder: (context) {
      final content = MediaQuery.removePadding(
        context: context,
        removeTop: top,
        removeBottom: bottom,
        removeLeft: left,
        removeRight: right,
        child: child,
      );
      if (!top) return content;
      return _KChromeScope(topConsumed: true, child: content);
    },
  );

  /// 与当前深浅亮度匹配的透明边到边系统栏样式。
  static SystemUiOverlayStyle overlayStyleFor(Brightness brightness) {
    final dark = brightness == Brightness.dark;
    final iconBrightness = dark ? Brightness.light : Brightness.dark;
    return SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      statusBarBrightness: brightness,
      statusBarIconBrightness: iconBrightness,
      systemNavigationBarColor: Colors.transparent,
      systemNavigationBarIconBrightness: iconBrightness,
      systemStatusBarContrastEnforced: false,
      systemNavigationBarContrastEnforced: false,
    );
  }

  /// 为顶级页面或路由提供随亮度同步的 [AnnotatedRegion]。
  static Widget systemOverlay({
    Key? key,
    required Brightness brightness,
    required Widget child,
  }) => AnnotatedRegion<SystemUiOverlayStyle>(
    key: key,
    value: overlayStyleFor(brightness),
    child: child,
  );
}
