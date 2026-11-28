import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../theme/theme.dart';
import 'k_context.dart';

/// 浮动提示：反色底、信息图标加文字，限宽悬浮，新一条替换旧一条。
/// 每个窗口独立显示，不参与表单布局。
class KStatusToast extends StatelessWidget {
  const KStatusToast({super.key, required this.message});

  final String message;

  static final _visible = Expando<OverlayEntry>();

  static void show(BuildContext context, String message) {
    final overlay = Overlay.of(context, rootOverlay: true);
    final previous = _visible[overlay];
    if (previous != null) {
      previous.remove();
      previous.dispose();
    }
    late final OverlayEntry entry;
    entry = OverlayEntry(
      builder: (_) => _ToastOverlay(
        message: message,
        onDismiss: () {
          if (_visible[overlay] != entry) return;
          _visible[overlay] = null;
          entry.remove();
          entry.dispose();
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
          crossAxisAlignment: CrossAxisAlignment.start,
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
          ],
        ),
      ),
    );
  }
}

class _ToastOverlay extends StatefulWidget {
  const _ToastOverlay({required this.message, required this.onDismiss});

  final String message;
  final VoidCallback onDismiss;

  @override
  State<_ToastOverlay> createState() => _ToastOverlayState();
}

class _ToastOverlayState extends State<_ToastOverlay> {
  late final Timer _timeout;

  @override
  void initState() {
    super.initState();
    _timeout = Timer(KDurations.toast, widget.onDismiss);
  }

  @override
  void dispose() {
    _timeout.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: SafeArea(
        child: Align(
          alignment: KUi.of(context).touch
              ? Alignment.topCenter
              : Alignment.bottomCenter,
          child: Padding(
            padding: const EdgeInsets.all(KSpace.lg),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: KLayout.toastMax),
              child: Semantics(
                liveRegion: true,
                child: Material(
                  type: MaterialType.transparency,
                  child: KStatusToast(message: widget.message),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
