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
import 'k_tooltip.dart';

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
    void Function(String action)? onWindowControl,
    required Widget child,
  }) => _KWindowChromeScope(
    key: key,
    insets: insets,
    onStartWindowDrag: onStartWindowDrag,
    onTitlebarDoubleClick: onTitlebarDoubleClick,
    child:
        onWindowControl != null &&
            insets.extendsIntoTitlebar &&
            insets.controlRects.isNotEmpty
        ? _WindowCaptionOverlay(
            insets: insets,
            onWindowControl: onWindowControl,
            child: child,
          )
        : child,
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

  static EdgeInsets paddingOf(BuildContext context) {
    final media = MediaQuery.paddingOf(context);
    final topConsumed = _KChromeScope.topConsumedOf(context);
    final insets = insetsOf(context);
    final desktopTop = insets.extendsIntoTitlebar ? insets.topInset : 0.0;
    final top = topConsumed ? 0.0 : math.max(media.top, desktopTop);
    return EdgeInsets.fromLTRB(media.left, top, media.right, media.bottom);
  }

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

enum _WindowCaptionKind { minimize, maximize, close }

class _WindowCaptionOverlay extends StatefulWidget {
  const _WindowCaptionOverlay({
    required this.insets,
    required this.onWindowControl,
    required this.child,
  });

  final WindowInsets insets;
  final void Function(String action) onWindowControl;
  final Widget child;

  @override
  State<_WindowCaptionOverlay> createState() => _WindowCaptionOverlayState();
}

class _WindowCaptionOverlayState extends State<_WindowCaptionOverlay> {
  late final OverlayEntry _entry;

  @override
  void initState() {
    super.initState();
    _entry = OverlayEntry(builder: _buildControls);
  }

  @override
  void didUpdateWidget(covariant _WindowCaptionOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.insets != widget.insets ||
        oldWidget.onWindowControl != widget.onWindowControl) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _entry.markNeedsBuild();
      });
    }
  }

  @override
  void dispose() {
    _entry
      ..remove()
      ..dispose();
    super.dispose();
  }

  Rect _controlsBounds() {
    var bounds = widget.insets.controlRects.first;
    for (final rect in widget.insets.controlRects.skip(1)) {
      bounds = bounds.expandToInclude(rect);
    }
    return bounds;
  }

  Widget _buildControls(BuildContext context) {
    final insets = widget.insets;
    final bounds = _controlsBounds();
    final isLinux = Theme.of(context).platform == TargetPlatform.linux;
    final row = Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: _WindowCaptionButton(
            key: const Key('window-control-minimize'),
            kind: _WindowCaptionKind.minimize,
            label: '最小化',
            isMaximized: insets.isMaximized,
            onPressed: () => widget.onWindowControl('minimize'),
          ),
        ),
        Expanded(
          child: _WindowCaptionButton(
            key: const Key('window-control-maximize'),
            kind: _WindowCaptionKind.maximize,
            label: insets.isMaximized ? '还原' : '最大化',
            isMaximized: insets.isMaximized,
            onPressed: () => widget.onWindowControl('maximize'),
          ),
        ),
        Expanded(
          child: _WindowCaptionButton(
            key: const Key('window-control-close'),
            kind: _WindowCaptionKind.close,
            label: '关闭',
            isMaximized: insets.isMaximized,
            onPressed: () => widget.onWindowControl('close'),
          ),
        ),
      ],
    );
    return Stack(
      children: [
        Positioned.fromRect(
          rect: bounds,
          child: ExcludeFocus(
            child: Directionality(
              textDirection: TextDirection.ltr,
              child: isLinux
                  ? Padding(
                      padding: const EdgeInsets.only(right: KSpace.sm),
                      child: row,
                    )
                  : row,
            ),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: [
        widget.child,
        Positioned.fill(child: Overlay(initialEntries: [_entry])),
      ],
    );
  }
}

class _WindowCaptionButton extends StatefulWidget {
  const _WindowCaptionButton({
    super.key,
    required this.kind,
    required this.label,
    required this.isMaximized,
    required this.onPressed,
  });

  final _WindowCaptionKind kind;
  final String label;
  final bool isMaximized;
  final VoidCallback onPressed;

  @override
  State<_WindowCaptionButton> createState() => _WindowCaptionButtonState();
}

class _WindowCaptionButtonState extends State<_WindowCaptionButton> {
  bool _hovered = false;
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final c =
        Theme.of(context).extension<KeevaTokens>()?.colors ??
        keevaColors(
          brightness: Theme.of(context).brightness,
          highContrast: MediaQuery.highContrastOf(context),
        );
    final isLinux = Theme.of(context).platform == TargetPlatform.linux;
    final isClose = widget.kind == _WindowCaptionKind.close;
    final Color background;
    final Color foreground;
    if (isClose) {
      if (_pressed) {
        background = Color.lerp(c.error, c.onSurface, KStateOpacity.pressed)!;
        foreground = c.onError;
      } else if (_hovered) {
        background = c.error;
        foreground = c.onError;
      } else {
        background = Colors.transparent;
        foreground = c.onSurface;
      }
    } else {
      foreground = c.onSurface;
      if (_pressed) {
        background = c.onSurface.withValues(alpha: KStateOpacity.pressed);
      } else if (_hovered) {
        background = c.onSurface.withValues(
          alpha: isLinux ? KStateOpacity.selectedRowStart : KStateOpacity.hover,
        );
      } else {
        background = Colors.transparent;
      }
    }

    final glyph = CustomPaint(
      painter: _WindowCaptionPainter(
        kind: widget.kind,
        isMaximized: widget.isMaximized,
        color: foreground,
      ),
    );
    return KTooltip(
      message: widget.label,
      excludeFromSemantics: true,
      child: Semantics(
        button: true,
        label: widget.label,
        child: MouseRegion(
          onEnter: (_) => setState(() => _hovered = true),
          onExit: (_) => setState(() {
            _hovered = false;
            _pressed = false;
          }),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapDown: (_) => setState(() => _pressed = true),
            onTapUp: (_) => setState(() => _pressed = false),
            onTapCancel: () => setState(() => _pressed = false),
            onTap: widget.onPressed,
            child: isLinux
                ? Center(
                    child: SizedBox.square(
                      dimension: KControlShared.protectionFace,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: background,
                          shape: BoxShape.circle,
                        ),
                        child: glyph,
                      ),
                    ),
                  )
                : ColoredBox(color: background, child: glyph),
          ),
        ),
      ),
    );
  }
}

class _WindowCaptionPainter extends CustomPainter {
  const _WindowCaptionPainter({
    required this.kind,
    required this.isMaximized,
    required this.color,
  });

  final _WindowCaptionKind kind;
  final bool isMaximized;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = KStroke.border
      ..strokeCap = StrokeCap.square;
    final cx = size.width / 2;
    final cy = size.height / 2;
    const r = 5.0;

    switch (kind) {
      case _WindowCaptionKind.minimize:
        canvas.drawLine(Offset(cx - r, cy), Offset(cx + r, cy), paint);
      case _WindowCaptionKind.maximize when !isMaximized:
        canvas.drawRect(
          Rect.fromCenter(center: Offset(cx, cy), width: r * 2, height: r * 2),
          paint,
        );
      case _WindowCaptionKind.maximize:
        canvas.drawRect(
          Rect.fromLTRB(cx - r, cy - r + 2, cx + r - 2, cy + r),
          paint,
        );
        final back = Path()
          ..moveTo(cx - r + 2, cy - r + 2)
          ..lineTo(cx - r + 2, cy - r)
          ..lineTo(cx + r, cy - r)
          ..lineTo(cx + r, cy + r - 2)
          ..lineTo(cx + r - 2, cy + r - 2);
        canvas.drawPath(back, paint);
      case _WindowCaptionKind.close:
        paint.strokeCap = StrokeCap.round;
        canvas.drawLine(Offset(cx - r, cy - r), Offset(cx + r, cy + r), paint);
        canvas.drawLine(Offset(cx + r, cy - r), Offset(cx - r, cy + r), paint);
    }
  }

  @override
  bool shouldRepaint(_WindowCaptionPainter oldDelegate) =>
      kind != oldDelegate.kind ||
      isMaximized != oldDelegate.isMaximized ||
      color != oldDelegate.color;
}
