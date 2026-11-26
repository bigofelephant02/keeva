import 'package:material_ui/material_ui.dart';
import 'package:keeplune_ui/keeplune_ui.dart';

Future<bool> confirmSaveConflictExit(
  BuildContext context, {
  required bool Function() isCurrent,
  Listenable? sessionChanges,
  ValueChanged<BuildContext>? onOpened,
}) async {
  if (!context.mounted || !isCurrent()) return false;
  final navigator = Navigator.of(context, rootNavigator: true);
  final route = DialogRoute<bool>(
    context: context,
    themes: InheritedTheme.capture(from: context, to: navigator.context),
    barrierDismissible: false,
    builder: (dialog) {
      onOpened?.call(dialog);
      return const SaveConflictDialog();
    },
  );
  void dismissExpired() {
    if (!isCurrent() && route.isActive) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (navigator.mounted && !isCurrent() && route.isActive) {
          navigator.removeRoute(route);
        }
      });
      WidgetsBinding.instance.ensureVisualUpdate();
    }
  }

  sessionChanges?.addListener(dismissExpired);
  try {
    return await navigator.push(route) == true &&
        context.mounted &&
        isCurrent();
  } finally {
    sessionChanges?.removeListener(dismissExpired);
  }
}

class SaveConflictDialog extends StatelessWidget {
  const SaveConflictDialog({super.key});

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: false,
    child: KAlertDialog(
      title: const Text('密码库文件已改变'),
      content: const Text('密码库已被其他应用修改。原文件未被覆盖，请退出应用。'),
      actions: [
        KPrimaryAction(
          onPressed: () => Navigator.pop(context, true),
          child: const Text('退出应用'),
        ),
      ],
    ),
  );
}
