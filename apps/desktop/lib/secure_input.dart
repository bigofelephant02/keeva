import 'package:flutter/material.dart';

import 'platform/secure_input_access.dart';

/// A protected platform editor can consume text shortcuts outside EditableText.
bool protectedInputHasFocus(BuildContext? context) =>
    context != null &&
    (SecureInputScope.read(context)?.hasFocus(context) ?? false);

Widget protectedTextField(
  TextField field, {
  Widget? visibilityControl,
  String? semanticLabel,
}) {
  final label = semanticLabel ?? _inputLabel(field);
  final input = Builder(
    builder: (context) {
      if (!field.obscureText) return field;
      final access = SecureInputScope.watch(context);
      if (access == null) {
        // TODO: Bind concealed input in every host that presents this form.
        throw UnimplementedError('SecureInputAccess is not configured for this host');
      }
      return access.concealedField(field, label: label);
    },
  );
  if (visibilityControl == null) return input;
  // Keep this action outside the text-input semantics proxy. On macOS that
  // proxy hides decoration children when the ordinary editor is active.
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
}

String _inputLabel(TextField field) {
  final label = field.decoration?.label;
  final text = label is ExcludeSemantics ? label.child : label;
  return text is Text
      ? (text.data ?? '密码')
      : (field.decoration?.labelText ?? '密码');
}
