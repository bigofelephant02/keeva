import 'package:material_ui/material_ui.dart';

import '../../theme/theme.dart';
import 'k_context.dart';

/// 浮动提示：反色底、信息图标加文字，限宽悬浮，新一条替换旧一条。
/// 只用 ScaffoldMessenger 做显示与替换，外观全部由这里决定。
class KStatusToast extends StatelessWidget {
  const KStatusToast({super.key, required this.message});

  final String message;

  static void show(BuildContext context, String message) {
    final width = MediaQuery.sizeOf(context).width;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: KStatusToast(message: message),
          behavior: SnackBarBehavior.floating,
          width: (width - KSpace.lg * 2).clamp(0.0, KLayout.toastMax),
          padding: EdgeInsets.zero,
          backgroundColor: const Color(0x00000000),
          elevation: 0,
          shape: const RoundedRectangleBorder(),
        ),
      );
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
