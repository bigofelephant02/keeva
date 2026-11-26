import 'package:material_ui/material_ui.dart';

import 'platform/secure_input_access.dart';

/// A protected platform editor can consume text shortcuts outside EditableText.
bool protectedInputHasFocus(BuildContext? context) =>
    context != null &&
    (SecureInputScope.read(context)?.hasFocus(context) ?? false);

bool protectedInputAvailable(BuildContext context) {
  final access = SecureInputScope.watch(context);
  return access != null && access is! UnsupportedSecureInput;
}

Widget protectedTextField(
  TextField field, {
  Widget? visibilityControl,
  String? semanticLabel,
}) {
  final label = semanticLabel ?? _inputLabel(field);
  return Builder(
    builder: (context) {
      final access = SecureInputScope.watch(context);
      if (access == null || access is UnsupportedSecureInput) {
        return Semantics(label: label, child: const Text('当前平台暂不支持安全输入'));
      }
      final input = field.obscureText
          ? access.concealedField(field, label: label)
          : field;
      if (visibilityControl == null) return input;
      // Keep this action outside the platform text-input semantics proxy.
      return Semantics(
        container: true,
        explicitChildNodes: true,
        child: Stack(
          children: [
            Semantics(label: label, child: input),
            PositionedDirectional(
              top: 0,
              bottom: 0,
              end: 0,
              child: Center(child: visibilityControl),
            ),
          ],
        ),
      );
    },
  );
}

String _inputLabel(TextField field) {
  final label = field.decoration?.label;
  final text = label is ExcludeSemantics ? label.child : label;
  return text is Text
      ? (text.data ?? '密码')
      : (field.decoration?.labelText ?? '密码');
}
