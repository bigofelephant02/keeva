import 'package:flutter/material.dart';

/// Revocable platform authority for creating a concealed editor.
abstract interface class InputPrivacyContext {
  int get revision;
  Future<String?> contextForInput();
}

/// Platform transport for concealed text when the host requires protected input.
abstract interface class SecureInputAccess {
  Widget concealedField(TextField field, {required String label});
  bool hasFocus(BuildContext context);
}

/// Windows keeps concealed text in the shared Flutter editor. The editor
/// masks its accessibility value and handles its own editing shortcuts.
class WindowsSecureInputAccess implements SecureInputAccess {
  const WindowsSecureInputAccess();

  @override
  Widget concealedField(TextField field, {required String label}) => field;

  @override
  bool hasFocus(BuildContext context) => false;
}

class UnsupportedSecureInput implements SecureInputAccess {
  const UnsupportedSecureInput(this.platform);

  final String platform;

  @override
  Widget concealedField(TextField field, {required String label}) {
    // TODO: Implement native secure input for each supported host.
    throw UnimplementedError('SecureInputAccess is not implemented on $platform');
  }

  @override
  bool hasFocus(BuildContext context) => false;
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
