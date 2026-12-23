import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../theme/theme.dart';
import '../glyphs.dart';
import 'k_action.dart';
import 'k_chrome.dart';
import 'k_context.dart';
import 'k_surface.dart';

typedef KToastAction = ({String label, VoidCallback onPressed});

enum KToastTone { info, success, error }

/// 浮动提示使用当前主题的表面和语义徽标。新提示替换旧提示。
/// 每个窗口独立显示，不参与表单布局。
class KStatusToast extends StatefulWidget {
  const KStatusToast({
    super.key,
    required this.message,
    this.tone = KToastTone.info,
    this.clearAfter,
    this.action,
    this.onClose,
  });

  final String message;
  final KToastTone tone;
  final Duration? clearAfter;
  final KToastAction? action;
  final VoidCallback? onClose;

  static final _visible = Expando<OverlayEntry>();
  static final _visibleTone = Expando<KToastTone>();

  static double bottomClearance(BuildContext context) {
    final ui = KUi.of(context);
    return KSpace.lg + 2 * (KControlShared.toastPadV + ui.line(ui.type.body));
  }

  static void dismiss(BuildContext context) =>
      _dismiss(Overlay.of(context, rootOverlay: true));

  static void _dismiss(OverlayState overlay) {
    final entry = _visible[overlay];
    if (entry == null) return;
    _visible[overlay] = null;
    _visibleTone[overlay] = null;
    entry.remove();
    entry.dispose();
  }

  static void show(
    BuildContext context,
    String message, {
    KToastTone tone = KToastTone.info,
    Duration? clearAfter,
    KToastAction? action,
  }) => showIn(
    Overlay.of(context, rootOverlay: true),
    message,
    tone: tone,
    clearAfter: clearAfter,
    action: action,
  );

  static void showIn(
    OverlayState overlay,
    String message, {
    KToastTone tone = KToastTone.info,
    Duration? clearAfter,
    KToastAction? action,
  }) {
    if (_visible[overlay] != null &&
        _visibleTone[overlay] == KToastTone.error &&
        tone != KToastTone.error &&
        action == null) {
      return;
    }
    _dismiss(overlay);
    late final OverlayEntry entry;
    entry = OverlayEntry(
      builder: (_) => _ToastOverlay(
        message: message,
        tone: tone,
        clearAfter: clearAfter,
        action: action,
        onDismiss: () {
          if (_visible[overlay] != entry) return;
          _dismiss(overlay);
        },
      ),
    );
    _visible[overlay] = entry;
    _visibleTone[overlay] = tone;
    overlay.insert(entry);
  }

  @override
  State<KStatusToast> createState() => _KStatusToastState();
}

class _KStatusToastState extends State<KStatusToast> {
  Timer? _tick;
  final _seconds = ValueNotifier<int>(0);

  @override
  void initState() {
    super.initState();
    _startCountdown();
  }

  @override
  void didUpdateWidget(KStatusToast oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.clearAfter != widget.clearAfter) _startCountdown();
  }

  void _startCountdown() {
    _tick?.cancel();
    final duration = widget.clearAfter ?? Duration.zero;
    final watch = WidgetsBinding.instance.samplingClock.stopwatch()..start();
    void update() {
      final micros = (duration - watch.elapsed).inMicroseconds;
      const second = Duration.microsecondsPerSecond;
      final seconds = micros > 0 ? (micros + second - 1) ~/ second : 0;
      _seconds.value = seconds;
      if (seconds == 0) return;
      final next = Duration(microseconds: micros - (seconds - 1) * second);
      _tick = Timer(next, update);
    }

    update();
  }

  @override
  void dispose() {
    _tick?.cancel();
    _seconds.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    final c = ui.colors;
    final contrast = MediaQuery.highContrastOf(context);
    final (glyph, fill, ink) = switch (widget.tone) {
      KToastTone.info => (
        Glyph.info,
        c.primaryContainer,
        contrast ? c.onPrimaryContainer : c.primary,
      ),
      KToastTone.success => (
        Glyph.check,
        c.tealC,
        contrast ? c.onTealC : c.teal,
      ),
      KToastTone.error => (
        Glyph.error,
        c.errorContainer,
        contrast ? c.onErrorContainer : c.error,
      ),
    };
    final firstLine = math.max(
      KControlShared.toastBadge,
      ui.line(ui.type.control),
    );
    final hasClose = widget.tone == KToastTone.error && widget.onClose != null;
    // 多行提示沿用单行胶囊的圆角，避免圆弧裁掉首行徽标。
    final rowHeight = math.max(
      firstLine,
      widget.action != null || hasClose ? ui.actionExtent : 0.0,
    );
    final topPad = (rowHeight - firstLine) / 2;
    return KGlassSurface(
      borderRadius: ui.liquid && !contrast
          ? BorderRadius.circular(KControlShared.toastPadV + rowHeight / 2)
          : null,
      key: const Key('k-toast'),
      kind: KGlassKind.toast,
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: KControlShared.toastPadH,
          vertical: KControlShared.toastPadV,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: EdgeInsets.only(top: topPad),
              child: SizedBox(
                height: firstLine,
                child: Center(
                  child: Container(
                    key: const Key('k-toast-icon'),
                    width: KControlShared.toastBadge,
                    height: KControlShared.toastBadge,
                    decoration: BoxDecoration(
                      color: fill,
                      shape: BoxShape.circle,
                    ),
                    alignment: Alignment.center,
                    child: GlyphIcon(
                      glyph,
                      size: KControlShared.toastGlyph,
                      color: ink,
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(width: KControlShared.toastGap),
            Flexible(
              child: Wrap(
                spacing: KControlShared.toastGap,
                runSpacing: KSpace.xs,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Padding(
                    padding: EdgeInsets.only(
                      top: topPad + (firstLine - ui.line(ui.type.control)) / 2,
                    ),
                    child: Semantics(
                      liveRegion: true,
                      child: Text(
                        widget.message,
                        key: const Key('k-toast-text'),
                        style: ui
                            .style(ui.type.control)
                            .copyWith(fontWeight: KTypeTokens.medium),
                      ),
                    ),
                  ),
                  if ((widget.clearAfter ?? Duration.zero) > Duration.zero)
                    ValueListenableBuilder<int>(
                      valueListenable: _seconds,
                      builder: (context, seconds, _) {
                        if (seconds <= 0) return const SizedBox.shrink();
                        return DecoratedBox(
                          decoration: BoxDecoration(
                            color: c.neutralC,
                            borderRadius: BorderRadius.circular(KRadius.pill),
                          ),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: KControlShared.chipPadH,
                              vertical: KControlShared.chipPadV,
                            ),
                            child: Text(
                              '$seconds 秒后清除',
                              key: const Key('k-toast-countdown'),
                              style: ui
                                  .style(
                                    ui.type.caption,
                                    color: c.onSurfaceVariant,
                                  )
                                  .copyWith(
                                    fontFeatures: const [
                                      FontFeature.tabularFigures(),
                                    ],
                                  ),
                            ),
                          ),
                        );
                      },
                    ),
                  if (widget.action case final button?)
                    KButton(
                      button.label,
                      kind: KButtonKind.tonal,
                      capsule: true,
                      onPressed: button.onPressed,
                    ),
                ],
              ),
            ),
            if (hasClose) ...[
              const SizedBox(width: KControlShared.toastGap),
              KIconAction(
                key: const Key('k-toast-close'),
                glyph: Glyph.close,
                label: '关闭提示',
                onPressed: widget.onClose,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _ToastOverlay extends StatefulWidget {
  const _ToastOverlay({
    required this.message,
    required this.onDismiss,
    required this.tone,
    required this.clearAfter,
    this.action,
  });

  final String message;
  final KToastTone tone;
  final Duration? clearAfter;
  final VoidCallback onDismiss;
  final KToastAction? action;

  @override
  State<_ToastOverlay> createState() => _ToastOverlayState();
}

class _ToastOverlayState extends State<_ToastOverlay> {
  Timer? _timeout;
  Stopwatch? _elapsed;
  late Duration _remaining;
  bool _hovered = false;
  bool _focused = false;

  @override
  void initState() {
    super.initState();
    _remaining = widget.action != null
        ? KDurations.actionToast
        : widget.tone == KToastTone.error
        ? KDurations.errorToast
        : KDurations.toast;
    _scheduleTimer();
  }

  void _scheduleTimer() {
    _timeout?.cancel();
    if (_hovered || _focused) return;
    _elapsed = Stopwatch()..start();
    _timeout = Timer(_remaining, widget.onDismiss);
  }

  void _pauseTimer() {
    if (_elapsed case final watch?) {
      watch.stop();
      final next = _remaining - watch.elapsed;
      _remaining = next.isNegative ? Duration.zero : next;
      _elapsed = null;
    }
    _timeout?.cancel();
    _timeout = null;
  }

  void _updatePause() {
    if (_hovered || _focused) {
      _pauseTimer();
    } else if (_timeout == null) {
      _scheduleTimer();
    }
  }

  @override
  void dispose() {
    _timeout?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final action = widget.action;
    final interactive = action != null || widget.tone == KToastTone.error;
    final padding = MediaQuery.paddingOf(context);
    final bottomInset = math.max(
      padding.bottom,
      MediaQuery.viewInsetsOf(context).bottom,
    );
    Widget toast = KStatusToast(
      message: widget.message,
      tone: widget.tone,
      clearAfter: widget.clearAfter,
      onClose: widget.tone == KToastTone.error ? widget.onDismiss : null,
      action: action == null
          ? null
          : (
              label: action.label,
              onPressed: () {
                widget.onDismiss();
                action.onPressed();
              },
            ),
    );
    if (interactive) {
      toast = MouseRegion(
        onEnter: (_) {
          _hovered = true;
          _updatePause();
        },
        onExit: (_) {
          _hovered = false;
          _updatePause();
        },
        child: Focus(
          canRequestFocus: false,
          onFocusChange: (focused) {
            _focused = focused;
            _updatePause();
          },
          child: toast,
        ),
      );
    }
    return IgnorePointer(
      ignoring: !interactive,
      child: Align(
        alignment: Alignment.bottomCenter,
        child: Padding(
          padding: EdgeInsets.fromLTRB(
            KSpace.lg + padding.left,
            KWindowChrome.topBarSpacing(context, fallback: KSpace.lg),
            KSpace.lg + padding.right,
            KSpace.lg + bottomInset,
          ),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: KLayout.toastMax),
            child: Material(type: MaterialType.transparency, child: toast),
          ),
        ),
      ),
    );
  }
}
