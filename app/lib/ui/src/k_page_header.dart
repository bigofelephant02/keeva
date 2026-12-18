import 'package:flutter/scheduler.dart' show SchedulerBinding, SchedulerPhase;
import 'package:material_ui/material_ui.dart';

import '../../theme/theme.dart';
import 'k_chrome.dart';
import 'k_context.dart';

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
    return ConstrainedBox(
      constraints: BoxConstraints(minHeight: ui.actionExtent),
      child: Row(
        children: [
          if (leading != null) ...[
            leading!,
            const SizedBox(width: KSpace.sm),
          ] else if (compact && hasRight) ...[
            SizedBox(width: ui.actionExtent),
            const SizedBox(width: KSpace.sm),
          ],
          Expanded(
            child: titleFocusNode != null
                ? Focus(focusNode: titleFocusNode, child: heading)
                : heading,
          ),
          if (trailing != null) ...[
            const SizedBox(width: KSpace.sm),
            trailing!,
          ] else if (compact && hasLeft) ...[
            const SizedBox(width: KSpace.sm),
            SizedBox(width: ui.actionExtent),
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
  bool _scrolled = false;
  bool? _pendingScrolled;

  void _updateScrolled(ScrollMetrics metrics) {
    if (metrics.axis != Axis.vertical) return;
    final next = metrics.extentBefore > KStroke.border;
    if (next == _scrolled) {
      _pendingScrolled = null;
      return;
    }
    if (!mounted) return;
    final phase = SchedulerBinding.instance.schedulerPhase;
    if (phase == SchedulerPhase.persistentCallbacks ||
        phase == SchedulerPhase.midFrameMicrotasks) {
      final wasPending = _pendingScrolled != null;
      _pendingScrolled = next;
      if (!wasPending) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          final target = _pendingScrolled;
          _pendingScrolled = null;
          if (mounted && target != null && target != _scrolled) {
            setState(() => _scrolled = target);
          }
        });
      }
      return;
    }
    _pendingScrolled = null;
    setState(() => _scrolled = next);
  }

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    final c = ui.colors;
    final barColor = _scrolled
        ? (ui.liquid
              ? c.surface.withValues(alpha: KStateOpacity.settingsDetailSurface)
              : c.surface)
        : c.surface.withValues(alpha: 0);
    final borderColor = _scrolled
        ? (ui.liquid
              ? c.outline.withValues(alpha: KStateOpacity.navigationDivider)
              : c.outline)
        : c.outline.withValues(alpha: 0);
    final headerBar = Stack(
      children: [
        Positioned.fill(
          child: IgnorePointer(
            child: AnimatedContainer(
              duration: KDurations.feedback,
              decoration: BoxDecoration(
                color: barColor,
                border: Border(
                  bottom: BorderSide(color: borderColor, width: KStroke.border),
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
    return ClipRect(
      child: CustomMultiChildLayout(
        delegate: _KScrollUnderBarLayout(),
        children: [
          LayoutId(id: _ScrollUnderBarSlot.header, child: headerBar),
          LayoutId(
            id: _ScrollUnderBarSlot.body,
            child: NotificationListener<ScrollNotification>(
              onNotification: (notification) {
                if (notification.depth == 0) {
                  _updateScrolled(notification.metrics);
                }
                return false;
              },
              child: NotificationListener<ScrollMetricsNotification>(
                onNotification: (notification) {
                  if (notification.depth == 0) {
                    _updateScrolled(notification.metrics);
                  }
                  return false;
                },
                child: widget.body,
              ),
            ),
          ),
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
