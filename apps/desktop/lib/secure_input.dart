import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';

import 'protected_clipboard.dart';
import 'entry_theme.dart';

import 'package:keeplune_ui/keeplune_ui.dart';

// Concealed Mac input must use a real NSSecureTextField. In the pinned engine,
// the generic editable semantics proxy exposes the unmasked native value.
/// Concealed native fields intentionally have no text undo. Never let a
/// surrounding workspace or vault command consume their Cmd+Z instead.
bool nativeSecureInputHasFocus(BuildContext? context) =>
    context?.findAncestorStateOfType<_SecureInputState>()?._focus.hasFocus ??
    false;

Widget protectedTextField(
  TextField field, {
  Widget? visibilityControl,
  String? semanticLabel,
}) {
  final input = _protectedTextField(field, semanticLabel: semanticLabel);
  if (visibilityControl == null) return input;
  // Keep this action outside the text-input semantics proxy. On macOS that
  // proxy hides decoration children when the ordinary editor is active.
  return Semantics(
    container: true,
    explicitChildNodes: true,
    child: Stack(
      children: [
        Semantics(label: semanticLabel ?? _inputLabel(field), child: input),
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

Widget _protectedTextField(TextField field, {String? semanticLabel}) {
  if (kIsWeb ||
      defaultTargetPlatform != TargetPlatform.macOS ||
      !field.obscureText) {
    return field;
  }
  return KeyedSubtree(
    key: ValueKey(protectedClipboard.revision),
    child: _SecureInput(
      key: field.key,
      field: field,
      label: semanticLabel ?? _inputLabel(field),
    ),
  );
}

// The pinned macOS engine does not expose names on its generic text-field
// proxy. Use our public AppKit input transport for the single search control.
Widget platformSearchField(TextField field, {ValueChanged<int>? onNavigate}) {
  if (kIsWeb || defaultTargetPlatform != TargetPlatform.macOS) {
    final input = Semantics(label: '搜索条目', child: field);
    if (onNavigate == null) return input;
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.arrowUp): () => onNavigate(-1),
        const SingleActivator(LogicalKeyboardKey.arrowDown): () => onNavigate(1),
      },
      child: input,
    );
  }
  return KeyedSubtree(
    key: ValueKey(protectedClipboard.revision),
    child: _SecureInput(
      key: field.key,
      field: field,
      label: '搜索条目',
      searching: true,
      onNavigate: onNavigate,
    ),
  );
}

class _SecureInput extends StatefulWidget {
  const _SecureInput({
    super.key,
    required this.field,
    required this.label,
    this.searching = false,
    this.onNavigate,
  });
  final TextField field;
  final String label;
  final bool searching;
  final ValueChanged<int>? onNavigate;
  @override
  State<_SecureInput> createState() => _SecureInputState();
}

class _SecureInputState extends State<_SecureInput> {
  AppKitViewController? _view;
  MethodChannel? _channel;
  late final FocusNode _focus;
  late final bool _ownsFocus;
  late final int _birthRevision;
  bool _creating = false,
      _revoked = false,
      _fromNative = false,
      _syncing = false;
  bool _pendingSubmit = false;
  int _command = 0, _nativeRevision = 0;
  String? _desiredText, _problem;
  Map<dynamic, dynamic>? _pendingEdit;
  TextEditingController get _controller => widget.field.controller!;
  bool get _current =>
      mounted && !_revoked && protectedClipboard.revision == _birthRevision;

  @override
  void initState() {
    super.initState();
    _birthRevision = protectedClipboard.revision;
    _ownsFocus = widget.field.focusNode == null;
    _focus = widget.field.focusNode ?? FocusNode();
    _focus.addListener(_focusChanged);
    _controller.addListener(_controllerChanged);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_creating) {
      _creating = true;
      unawaited(_create());
    } else if (widget.searching && _view != null) {
      unawaited(_settings());
    }
  }

  Future<void> _create() async {
    AppKitViewController? view;
    try {
      final contextToken = await protectedClipboard.contextForInput();
      if (!_current || contextToken == null) return;
      final id = platformViewsRegistry.getNextPlatformViewId();
      view = await PlatformViewsService.initAppKitView(
        id: id,
        viewType: widget.searching
            ? 'dev.keeplune/search-input'
            : 'dev.keeplune/secure-input',
        layoutDirection: Directionality.of(context),
        creationParams: {'context': contextToken, 'label': widget.label},
        creationParamsCodec: const StandardMessageCodec(),
      );
      final channel = MethodChannel(
        '${widget.searching ? 'dev.keeplune/search-input' : 'dev.keeplune/secure-input'}/$id',
      );
      if (!_current) {
        await channel.invokeMethod<void>('dispose');
        await view.dispose();
        return;
      }
      _channel = channel;
      channel.setMethodCallHandler(_event);
      setState(() => _view = view);
      _desiredText = _controller.text;
      await _synchronize();
      if (_current && _problem == null)
        await _settings(autofocus: widget.field.autofocus || _focus.hasFocus);
    } catch (_) {
      if (view != null && _view == null) {
        try {
          await view.dispose();
        } catch (_) {
          /* Engine may already be closed. */
        }
      }
      if (_current)
        setState(
          () => _problem = widget.searching
              ? '搜索输入暂时不可用，请重新打开窗口'
              : '密码输入暂时不可用，请重新打开窗口',
        );
    }
  }

  Future<dynamic> _event(MethodCall call) async {
    if (!_current) return null;
    if (call.method == 'revoked') {
      _revoked = true;
      _desiredText = null;
      _pendingEdit = null;
      _pendingSubmit = false;
      _controller.clear();
      if (mounted) setState(() {});
      return null;
    }
    if (call.method == 'changed' && call.arguments is Map) {
      final edit = call.arguments as Map;
      if (_syncing) {
        final previous = _pendingEdit?['revision'] as int? ?? -1;
        if ((edit['revision'] as int? ?? -1) > previous) _pendingEdit = edit;
      } else {
        _applyEdit(edit);
      }
    } else if (call.method == 'focus' && call.arguments is bool) {
      if (call.arguments == true) {
        _focus.requestFocus();
      } else if (_focus.hasFocus) {
        _focus.unfocus();
      }
    } else if (call.method == 'navigate' && widget.searching) {
      final delta = call.arguments;
      if (delta == 1 || delta == -1) widget.onNavigate?.call(delta as int);
    } else if (call.method == 'submitted') {
      if (_syncing) {
        _pendingSubmit = true;
      } else {
        _submit();
      }
    } else if (call.method == 'traverse') {
      if (call.arguments == true) {
        FocusScope.of(context).nextFocus();
      } else {
        FocusScope.of(context).previousFocus();
      }
    } else if (call.method == 'escape') {
      if (ModalRoute.of(context) is PopupRoute) {
        unawaited(Navigator.of(context).maybePop());
      } else {
        _focus.unfocus();
      }
    }
    return null;
  }

  void _applyEdit(Map<dynamic, dynamic> edit) {
    final revision = edit['revision'], value = edit['value'];
    if (!_current ||
        revision is! int ||
        value is! String ||
        revision <= _nativeRevision)
      return;
    _nativeRevision = revision;
    _fromNative = true;
    try {
      _controller.value = TextEditingValue(
        text: value,
        selection: TextSelection.collapsed(offset: value.length),
      );
      widget.field.onChanged?.call(value);
    } finally {
      _fromNative = false;
    }
  }

  void _controllerChanged() {
    if (!_current) return;
    setState(() {});
    if (!_fromNative) {
      _desiredText = _controller.text;
      unawaited(_synchronize());
    }
  }

  Future<void> _synchronize() async {
    final channel = _channel;
    if (_syncing || channel == null || !_current) return;
    _syncing = true;
    try {
      while (_desiredText != null && _current) {
        final text = _desiredText!;
        _desiredText = null;
        final result = await channel.invokeMapMethod<String, dynamic>(
          'replace',
          {'command': ++_command, 'value': text},
        );
        if (!_current) return;
        final revision = result?['revision'];
        if (revision is int && revision > _nativeRevision)
          _nativeRevision = revision;
      }
    } catch (_) {
      if (_current)
        setState(
          () => _problem = widget.searching
              ? '搜索输入暂时不可用，请重新打开窗口'
              : '密码输入暂时不可用，请重新打开窗口',
        );
    } finally {
      _syncing = false;
      final pending = _pendingEdit;
      _pendingEdit = null;
      if (pending != null && _current) _applyEdit(pending);
      if (_pendingSubmit && _current) {
        _pendingSubmit = false;
        _submit();
      }
    }
  }

  void _submit() {
    if (!_current || _problem != null || widget.field.enabled == false) return;
    widget.field.onSubmitted?.call(_controller.text);
    widget.field.onEditingComplete?.call();
  }

  Future<void> _settings({bool autofocus = false}) async {
    try {
      await _channel?.invokeMethod<void>('settings', {
        'enabled':
            (widget.field.enabled ?? true) && _problem == null && !_revoked,
        'autofocus': autofocus,
        'fontSize': MediaQuery.textScalerOf(context).scale(
          widget.searching
              ? 14
              : entryDesign(context).typography.body.fontSize!,
        ),
        if (!widget.searching)
          'lineHeight':
              MediaQuery.textScalerOf(context)
                  .scale(entryDesign(context).typography.body.fontSize!) *
              entryDesign(context).typography.body.height!,
      });
    } catch (_) {
      if (_current)
        setState(
          () => _problem = widget.searching
              ? '搜索输入暂时不可用，请重新打开窗口'
              : '密码输入暂时不可用，请重新打开窗口',
        );
    }
  }

  void _focusChanged() {
    if (!_current) return;
    setState(() {});
    unawaited(_focusNative(_focus.hasFocus ? 'focus' : 'blur'));
  }

  Future<void> _focusNative(String method) async {
    try {
      await _channel?.invokeMethod<void>(method);
    } catch (_) {
      /* Revoked controls stay empty. */
    }
  }

  @override
  void didUpdateWidget(_SecureInput oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.field.controller != widget.field.controller) {
      oldWidget.field.controller?.removeListener(_controllerChanged);
      _controller.addListener(_controllerChanged);
      _controllerChanged();
    }
    if (oldWidget.field.enabled != widget.field.enabled) unawaited(_settings());
  }

  @override
  void dispose() {
    _revoked = true;
    _desiredText = null;
    _pendingEdit = null;
    _pendingSubmit = false;
    _controller.removeListener(_controllerChanged);
    _focus.removeListener(_focusChanged);
    if (_ownsFocus) _focus.dispose();
    final channel = _channel, view = _view;
    channel?.setMethodCallHandler(null);
    unawaited(() async {
      try {
        await channel?.invokeMethod<void>('dispose');
      } catch (_) {
        /* Native teardown also clears. */
      }
      try {
        await view?.dispose();
      } catch (_) {
        /* Engine may already be shutting down. */
      }
    }());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final decoration = (widget.field.decoration ?? const InputDecoration())
        .applyDefaults(Theme.of(context).inputDecorationTheme)
        .copyWith(
          enabled: (widget.field.enabled ?? true) && !_revoked,
          errorText: _problem ?? widget.field.decoration?.errorText,
        );
    if (widget.searching) {
      return Focus(
        focusNode: _focus,
        canRequestFocus:
            (widget.field.enabled ?? true) && !_revoked && _problem == null,
        child: SizedBox(
          height: MediaQuery.textScalerOf(context).scale(14) + 20,
          child: _problem != null
              ? Text(
                  _problem!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                )
              : _view == null
              ? const SizedBox.expand()
              : _SecureSurface(controller: _view!),
        ),
      );
    }
    final content = EntryTheme(
      child: KInputSurface(
        focused: _focus.hasFocus,
        enabled: (widget.field.enabled ?? true) && !_revoked,
        error: decoration.errorText,
        trailing: widget.field.decoration?.suffixIcon,
        appearance: widget.field.decoration,
        child: _view == null
            ? const SizedBox.expand()
            : _SecureSurface(controller: _view!),
      ),
    );
    return Focus(
      focusNode: _focus,
      canRequestFocus:
          (widget.field.enabled ?? true) && !_revoked && _problem == null,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (widget.field.decoration?.label != null ||
              widget.field.decoration?.labelText != null) ...[
            widget.field.decoration?.label ??
                Text(widget.field.decoration!.labelText!),
            const SizedBox(height: KSpace.labelField),
          ],
          content,
        ],
      ),
    );
  }
}

// Use the public Mac render/controller APIs with our own Focus node. The
// generic Darwin widget sends an iOS-only text-input focus method on this SDK.
class _SecureSurface extends LeafRenderObjectWidget {
  const _SecureSurface({required this.controller});
  final AppKitViewController controller;
  @override
  RenderAppKitView createRenderObject(BuildContext context) => RenderAppKitView(
    viewController: controller,
    hitTestBehavior: PlatformViewHitTestBehavior.opaque,
    gestureRecognizers: const <Factory<OneSequenceGestureRecognizer>>{},
  );
  @override
  void updateRenderObject(BuildContext context, RenderAppKitView renderObject) {
    renderObject.viewController = controller;
  }
}
