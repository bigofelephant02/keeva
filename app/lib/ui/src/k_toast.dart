import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../theme/theme.dart';
import 'k_action.dart';
import 'k_context.dart';

typedef KToastAction = ({String label, VoidCallback onPressed});

/// 浮动提示：反色底、信息图标加文字，限宽悬浮，新一条替换旧一条。
/// 每个窗口独立显示，不参与表单布局。
class KStatusToast extends StatelessWidget {
  const KStatusToast({super.key, required this.message, this.action});

  final String message;
  final KToastAction? action;

  static final _visible = Expando<OverlayEntry>();

  static void dismiss(BuildContext context) =>
      _dismiss(Overlay.of(context, rootOverlay: true));

  static void _dismiss(OverlayState overlay) {
    final entry = _visible[overlay];
    if (entry == null) return;
    _visible[overlay] = null;
    entry.remove();
    entry.dispose();
  }

  static void show(
    BuildContext context,
    String message, {
    KToastAction? action,
    bool atTop = false,
  }) => showIn(
    Overlay.of(context, rootOverlay: true),
    message,
    action: action,
    atTop: atTop,
  );

  static void showIn(
    OverlayState overlay,
    String message, {
    KToastAction? action,
    bool atTop = false,
  }) {
    _dismiss(overlay);
    late final OverlayEntry entry;
    entry = OverlayEntry(
      builder: (_) => _ToastOverlay(
        message: message,
        action: action,
        atTop: atTop,
        onDismiss: () {
          if (_visible[overlay] != entry) return;
          _dismiss(overlay);
        },
      ),
    );
    _visible[overlay] = entry;
    overlay.insert(entry);
  }

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    final c = ui.colors;
    return DecoratedBox(
      key: const Key('k-toast'),
      decoration: BoxDecoration(
        color: c.inverse,
        borderRadius: BorderRadius.circular(KRadius.notice),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: KControlShared.toastPadH,
          vertical: KControlShared.toastPadV,
        ),
        child: Row(
          crossAxisAlignment: action == null
              ? CrossAxisAlignment.start
              : CrossAxisAlignment.center,
          children: [
            // 图标放在一行文字高的盒子里，与首行文字居中对齐。
            SizedBox(
              height: ui.line(ui.type.body),
              child: Center(
                child: Icon(
                  Icons.info_outline,
                  key: const Key('k-toast-icon'),
                  size: KIconSize.md,
                  color: c.onInverse,
                ),
              ),
            ),
            const SizedBox(width: KControlShared.toastGap),
            Expanded(
              child: Text(
                message,
                key: const Key('k-toast-text'),
                style: ui.style(ui.type.body, color: c.onInverse),
              ),
            ),
            if (action case final button?) ...[
              const SizedBox(width: KControlShared.toastGap),
              KButton(
                button.label,
                kind: KButtonKind.inverse,
                onPressed: button.onPressed,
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
    required this.atTop,
    this.action,
  });

  final String message;
  final VoidCallback onDismiss;
  final bool atTop;
  final KToastAction? action;

  @override
  State<_ToastOverlay> createState() => _ToastOverlayState();
}

class _ToastOverlayState extends State<_ToastOverlay> {
  late final Timer _timeout;

  @override
  void initState() {
    super.initState();
    _timeout = Timer(
      widget.action == null ? KDurations.toast : KDurations.actionToast,
      widget.onDismiss,
    );
  }

  @override
  void dispose() {
    _timeout.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final action = widget.action;
    return IgnorePointer(
      ignoring: action == null,
      child: SafeArea(
        child: Align(
          alignment: widget.atTop
              ? Alignment.topCenter
              : Alignment.bottomCenter,
          child: Padding(
            padding: EdgeInsets.only(
              left: KSpace.lg,
              right: KSpace.lg,
              top: widget.atTop ? KSpace.lg : 0,
              bottom: widget.atTop
                  ? 0
                  : KSpace.lg + MediaQuery.viewInsetsOf(context).bottom,
            ),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: KLayout.toastMax),
              child: Semantics(
                liveRegion: true,
                child: Material(
                  type: MaterialType.transparency,
                  child: KStatusToast(
                    message: widget.message,
                    action: action == null
                        ? null
                        : (
                            label: action.label,
                            onPressed: () {
                              widget.onDismiss();
                              action.onPressed();
                            },
                          ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
