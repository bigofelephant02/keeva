import 'package:flutter/scheduler.dart' show SchedulerBinding, SchedulerPhase;
import 'package:material_ui/material_ui.dart';

import '../../theme/theme.dart';
import 'k_chrome.dart';
import 'k_context.dart';

class _KHeaderOpticalLeading extends InheritedWidget {
  const _KHeaderOpticalLeading({required super.child});

  @override
  bool updateShouldNotify(_KHeaderOpticalLeading oldWidget) => false;
}

/// 统一页头：紧凑宽度支持居中标题与等宽对称动作槽；桌面宽度左对齐标题。
class KPageHeader extends StatelessWidget {
  const KPageHeader({
    super.key,
    required this.title,
    this.titleKey,
    this.titleFocusNode,
    this.compact = false,
    this.leading,
    this.trailing,
  });

  static bool isOpticalLeading(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_KHeaderOpticalLeading>() !=
      null;

  static Widget opticalLeading({required Widget child}) =>
      _KHeaderOpticalLeading(child: child);

  final String title;
  final Key? titleKey;
  final FocusNode? titleFocusNode;
  final bool compact;
  final Widget? leading;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    final hasLeft = leading != null;
    final hasRight = trailing != null;
    final heading = Semantics(
      key: titleKey,
      header: true,
      child: Text(
        title,
        textAlign: compact ? TextAlign.center : TextAlign.start,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: ui.style(compact ? KTypeScale.touch.barTitle : ui.type.barTitle),
      ),
    );
    if (compact) {
      final sideReserve = (hasLeft || hasRight)
          ? ui.actionExtent + KSpace.sm
          : 0.0;
      return ConstrainedBox(
        constraints: BoxConstraints(
          minWidth: double.infinity,
          minHeight: ui.actionExtent,
        ),
        child: Stack(
          alignment: Alignment.center,
          children: [
            Padding(
              padding: EdgeInsets.symmetric(horizontal: sideReserve),
              child: titleFocusNode != null
                  ? Focus(focusNode: titleFocusNode, child: heading)
                  : heading,
            ),
            if (leading != null)
              PositionedDirectional(
                start: 0,
                child: _KHeaderOpticalLeading(child: leading!),
              ),
            if (trailing != null)
              PositionedDirectional(end: 0, child: trailing!),
          ],
        ),
      );
    }
    return ConstrainedBox(
      constraints: BoxConstraints(minHeight: ui.actionExtent),
      child: Row(
        children: [
          if (leading != null) ...[leading!, const SizedBox(width: KSpace.sm)],
          Expanded(
            child: titleFocusNode != null
                ? Focus(focusNode: titleFocusNode, child: heading)
                : heading,
          ),
          if (trailing != null) ...[
            const SizedBox(width: KSpace.sm),
            trailing!,
          ],
        ],
      ),
    );
  }
}

/// 顶栏与垂直滚动区联动：未滚动时完全透明无边线，向上滚动后显现半透底板与细分隔线。
class KScrollUnderBar extends StatefulWidget {
  const KScrollUnderBar({
    super.key,
    required this.header,
    required this.body,
    this.headerPadding = EdgeInsets.zero,
  });

  final Widget header;
  final Widget body;
  final EdgeInsetsGeometry headerPadding;

  @override
  State<KScrollUnderBar> createState() => _KScrollUnderBarState();
}

class _KScrollUnderBarState extends State<KScrollUnderBar> {
  double _progress = 0;
  double? _pendingProgress;

  void _updateScrolled(ScrollMetrics metrics) {
    if (metrics.axis != Axis.vertical) return;
    final next = (metrics.extentBefore / KSpace.xl).clamp(0.0, 1.0);
    if ((next - _progress).abs() < 0.001) {
      _pendingProgress = null;
      return;
    }
    if (!mounted) return;
    final phase = SchedulerBinding.instance.schedulerPhase;
    if (phase == SchedulerPhase.persistentCallbacks ||
        phase == SchedulerPhase.midFrameMicrotasks) {
      final wasPending = _pendingProgress != null;
      _pendingProgress = next;
      if (!wasPending) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          final target = _pendingProgress;
          _pendingProgress = null;
          if (mounted &&
              target != null &&
              (target - _progress).abs() >= 0.001) {
            setState(() => _progress = target);
          }
        });
      }
      return;
    }
    _pendingProgress = null;
    setState(() => _progress = next);
  }

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    final c = ui.colors;
    final headerBar = Stack(
      children: [
        Positioned.fill(
          child: IgnorePointer(
            child: AnimatedContainer(
              duration: KDurations.feedback,
              decoration: BoxDecoration(
                color: c.surface.withValues(alpha: 0),
                border: Border(
                  bottom: BorderSide(
                    color: c.outline.withValues(alpha: 0),
                    width: KStroke.border,
                  ),
                ),
              ),
            ),
          ),
        ),
        KWindowChrome.titlebarDragBand(context),
        Padding(
          padding: const EdgeInsets.only(bottom: KStroke.border),
          child: Padding(padding: widget.headerPadding, child: widget.header),
        ),
      ],
    );
    final bodyChild = NotificationListener<ScrollNotification>(
      onNotification: (notification) {
        _updateScrolled(notification.metrics);
        return false;
      },
      child: NotificationListener<ScrollMetricsNotification>(
        onNotification: (notification) {
          _updateScrolled(notification.metrics);
          return false;
        },
        child: widget.body,
      ),
    );
    final featherAlpha = 1.0 - _progress;
    final featheredBody = ShaderMask(
      blendMode: BlendMode.dstIn,
      shaderCallback: (rect) {
        if (_progress <= 0) {
          return LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [c.surface, c.surface],
            stops: const [0.0, 1.0],
          ).createShader(rect);
        }
        final stop = rect.height <= 0
            ? 0.0
            : ((KSpace.xl + KSpace.xs) / rect.height).clamp(0.0, 0.5);
        return LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            c.surface.withValues(alpha: featherAlpha),
            c.surface,
            c.surface,
          ],
          stops: [0.0, stop, 1.0],
        ).createShader(rect);
      },
      child: bodyChild,
    );
    return ClipRect(
      child: CustomMultiChildLayout(
        delegate: _KScrollUnderBarLayout(),
        children: [
          LayoutId(id: _ScrollUnderBarSlot.header, child: headerBar),
          LayoutId(id: _ScrollUnderBarSlot.body, child: featheredBody),
        ],
      ),
    );
  }
}

enum _ScrollUnderBarSlot { header, body }

class _KScrollUnderBarLayout extends MultiChildLayoutDelegate {
  @override
  void performLayout(Size size) {
    final headerSize = layoutChild(
      _ScrollUnderBarSlot.header,
      BoxConstraints.tightFor(width: size.width),
    );
    final headerHeight = headerSize.height.clamp(0.0, size.height);
    layoutChild(
      _ScrollUnderBarSlot.body,
      BoxConstraints.tight(Size(size.width, size.height - headerHeight)),
    );
    positionChild(_ScrollUnderBarSlot.header, Offset.zero);
    positionChild(_ScrollUnderBarSlot.body, Offset(0, headerHeight));
  }

  @override
  bool shouldRelayout(_KScrollUnderBarLayout oldDelegate) => false;
}
