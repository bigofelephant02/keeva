import 'package:flutter/material.dart';

/// Platform transport for concealed text when the host requires protected input.
abstract interface class SecureInputAccess {
  Widget concealedField(TextField field, {required String label});
  bool hasFocus(BuildContext context);
}

class SecureInputScope extends InheritedWidget {
  const SecureInputScope({
    super.key,
    required this.access,
    required super.child,
  });

  final SecureInputAccess? access;

  static SecureInputAccess? watch(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<SecureInputScope>()?.access;

  static SecureInputAccess? read(BuildContext context) =>
      context.getInheritedWidgetOfExactType<SecureInputScope>()?.access;

  @override
  bool updateShouldNotify(SecureInputScope oldWidget) =>
      access != oldWidget.access;
}
