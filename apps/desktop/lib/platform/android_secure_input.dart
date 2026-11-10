import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:keeplune_ui/keeplune_ui.dart';

import '../entry_theme.dart';
import 'secure_input_access.dart';

class AndroidSecureInputAccess implements SecureInputAccess {
  const AndroidSecureInputAccess(this.privacy);

  final InputPrivacyContext privacy;

  @override
  Widget concealedField(TextField field, {required String label}) =>
      _AndroidConcealedField(
        key: ValueKey((field.key, field.controller, privacy.revision)),
        field: field,
        label: label,
        privacy: privacy,
      );

  @override
  bool hasFocus(BuildContext context) =>
      FocusManager.instance.primaryFocus?.context
          ?.findAncestorStateOfType<_AndroidConcealedFieldState>()?._focused ??
      false;
}

class _AndroidConcealedField extends StatefulWidget {
  const _AndroidConcealedField({
    required super.key,
    required this.field,
    required this.label,
    required this.privacy,
  });

  final TextField field;
  final String label;
  final InputPrivacyContext privacy;

  @override
  State<_AndroidConcealedField> createState() => _AndroidConcealedFieldState();
}

class _AndroidConcealedFieldState extends State<_AndroidConcealedField> {
  MethodChannel? _channel;
  late final int _revision;
  late final FocusNode _focus = widget.field.focusNode ?? FocusNode();
  bool _focused = false;
  bool _fromNative = false;
  int _command = 0;
  bool get _active => mounted && widget.privacy.revision == _revision;
  TextEditingController get _controller => widget.field.controller!;

  @override
  void initState() {
    super.initState();
    _revision = widget.privacy.revision;
    _controller.addListener(_replace);
    _focus.addListener(_syncFocus);
  }

  void _replace() {
    if (!_active || _fromNative) return;
    final channel = _channel;
    if (channel == null) return;
    unawaited(channel.invokeMethod<void>('replace', {
      'text': _controller.text,
      'command': ++_command,
    }));
  }

  void _syncFocus() {
    if (!_active || _fromNative) return;
    unawaited(_channel?.invokeMethod<void>('focus', _focus.hasFocus));
  }

  void _settings() {
    final field = widget.field;
    unawaited(_channel?.invokeMethod<void>('settings', {
      'enabled': field.enabled ?? true,
      'readOnly': field.readOnly,
      'color': (field.style?.color ?? Theme.of(context).colorScheme.onSurface)
          .toARGB32(),
      'size': MediaQuery.textScalerOf(context).scale(field.style?.fontSize ?? 14),
      'done': field.textInputAction != TextInputAction.next,
    }));
  }

  void _created(int id) {
    if (!_active) return;
    final channel = MethodChannel('dev.keeplune/android-secure-input/$id');
    _channel = channel;
    channel.setMethodCallHandler((call) async {
      if (!_active || !identical(_channel, channel)) return;
      switch (call.method) {
        case 'edit':
        case 'submit':
          final edit = call.arguments;
          if (edit is! Map || edit['command'] != _command ||
              edit['text'] is! String || widget.field.enabled == false ||
              widget.field.readOnly) return;
          final text = edit['text'] as String;
          if (_controller.text != text) {
            _fromNative = true;
            try {
              _controller.value = TextEditingValue(
                text: text, selection: TextSelection.collapsed(offset: text.length),
              );
              widget.field.onChanged?.call(text);
            } finally {
              _fromNative = false;
            }
          }
          if (call.method == 'submit') widget.field.onSubmitted?.call(text);
        case 'focus':
          setState(() => _focused = call.arguments == true);
      }
    });
    _settings();
    _replace();
    if (widget.field.autofocus || _focus.hasFocus) {
      unawaited(channel.invokeMethod<void>('focus', true));
    }
  }

  @override
  void didUpdateWidget(covariant _AndroidConcealedField oldWidget) {
    super.didUpdateWidget(oldWidget);
    _settings();
  }

  @override
  void dispose() {
    _controller.removeListener(_replace);
    _focus.removeListener(_syncFocus);
    if (widget.field.focusNode == null) _focus.dispose();
    _channel?.setMethodCallHandler(null);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final field = widget.field;
    final decoration = field.decoration;
    return Focus(
      focusNode: _focus,
      canRequestFocus: field.enabled != false,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (decoration?.label != null || decoration?.labelText != null) ...[
            decoration?.label ?? Text(decoration!.labelText!),
            const SizedBox(height: KSpace.labelField),
          ],
          EntryTheme(
            child: KInputSurface(
              focused: _focused,
              enabled: field.enabled ?? true,
              error: decoration?.errorText,
              appearance: decoration,
              trailing: decoration?.suffixIcon,
              child: AndroidView(
                viewType: 'dev.keeplune/android-secure-input',
                creationParams: widget.label,
                creationParamsCodec: const StandardMessageCodec(),
                onPlatformViewCreated: _created,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
