import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:keeplune_ui/keeplune_ui.dart';

import '../entry_theme.dart';
import 'secure_input_access.dart';

/// The pinned macOS engine's editable proxy exposes the unmasked native value.
class MacosSecureInputAccess implements SecureInputAccess {
  const MacosSecureInputAccess(this.privacyContext);

  final InputPrivacyContext privacyContext;

  @override
  Widget concealedField(TextField field, {required String label}) =>
      KeyedSubtree(
        key: ValueKey((privacyContext, privacyContext.revision)),
        child: _SecureInput(
          key: field.key,
          field: field,
          label: label,
          privacyContext: privacyContext,
        ),
      );

  @override
  bool hasFocus(BuildContext context) =>
      context.findAncestorStateOfType<_SecureInputState>()?._focus.hasFocus ??
      false;
}

class _SecureInput extends StatefulWidget {
  const _SecureInput({
    super.key,
    required this.field,
    required this.label,
    required this.privacyContext,
  });
  final TextField field;
  final String label;
  final InputPrivacyContext privacyContext;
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
      mounted && !_revoked && widget.privacyContext.revision == _birthRevision;

  @override
  void initState() {
    super.initState();
    _birthRevision = widget.privacyContext.revision;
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
    }
  }

  Future<void> _create() async {
    AppKitViewController? view;
    try {
      final contextToken = await widget.privacyContext.contextForInput();
      if (!_current) return;
      if (contextToken == null)
        throw PlatformException(code: 'secure_input_unavailable');
      final id = platformViewsRegistry.getNextPlatformViewId();
      view = await PlatformViewsService.initAppKitView(
        id: id,
        viewType: 'dev.keeplune/secure-input',
        layoutDirection: Directionality.of(context),
        creationParams: {'context': contextToken, 'label': widget.label},
        creationParamsCodec: const StandardMessageCodec(),
      );
      final channel = MethodChannel('dev.keeplune/secure-input/$id');
      if (!_current) {
        final retiredView = view;
        view = null;
        await _disposeNative(channel, retiredView);
        return;
      }
      _channel = channel;
      channel.setMethodCallHandler(_event);
      setState(() => _view = view);
      _desiredText = _controller.text;
      await _synchronize();
      if (_current && _problem == null)
        await _settings(autofocus: widget.field.autofocus || _focus.hasFocus);
    } catch (error, stack) {
      if (view != null && _view == null) {
        try {
          await view.dispose();
        } catch (_) {
          /* Engine may already be closed. */
        }
      }
      _reportFailure(error, stack);
    }
  }

  void _reportFailure(Object error, StackTrace stack) {
    if (error is UnimplementedError) Error.throwWithStackTrace(error, stack);
    if (!_current) return;
    setState(() => _problem = '密码输入暂时不可用，请重新打开窗口');
    if (error is MissingPluginException ||
        (error is PlatformException &&
            error.code == 'unregistered_view_type')) {
      // TODO: Register the protected view and its commands in each Flutter engine.
      throw UnimplementedError(
        'Native secure input is not registered for this engine',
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
    if (_problem != null) return null;
    if (call.method == 'changed') {
      final edit = call.arguments;
      final revision = edit is Map ? edit['revision'] : null;
      if (edit is! Map || revision is! int || edit['value'] is! String) {
        _reportFailure(
          PlatformException(code: 'secure_input_invalid_edit'),
          StackTrace.current,
        );
        return null;
      }
      if (_syncing) {
        final previous = _pendingEdit?['revision'] as int? ?? -1;
        if (revision > previous) _pendingEdit = edit;
      } else {
        _applyEdit(edit);
      }
    } else if (call.method == 'focus' && call.arguments is bool) {
      if (call.arguments == true) {
        _focus.requestFocus();
      } else if (_focus.hasFocus) {
        _focus.unfocus();
      }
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
        _problem != null ||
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
    if (_syncing || channel == null || !_current || _problem != null) return;
    _syncing = true;
    try {
      while (_desiredText != null && _current && _problem == null) {
        final text = _desiredText!;
        _desiredText = null;
        final result = await channel.invokeMapMethod<String, dynamic>(
          'replace',
          {'command': ++_command, 'value': text},
        );
        if (!_current) return;
        final revision = result?['revision'];
        if (revision is! int || revision <= 0) {
          throw PlatformException(code: 'secure_input_invalid_reply');
        }
        if (revision > _nativeRevision) _nativeRevision = revision;
      }
    } catch (error, stack) {
      _reportFailure(error, stack);
    } finally {
      _syncing = false;
      final pending = _pendingEdit;
      _pendingEdit = null;
      if (pending != null && _current) _applyEdit(pending);
      final submit = _pendingSubmit;
      _pendingSubmit = false;
      if (submit) _submit();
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
        'fontSize': MediaQuery.textScalerOf(context)
            .scale(entryDesign(context).typography.body.fontSize!),
        'lineHeight':
            MediaQuery.textScalerOf(context)
                .scale(entryDesign(context).typography.body.fontSize!) *
            entryDesign(context).typography.body.height!,
      });
    } catch (error, stack) {
      _reportFailure(error, stack);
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
    } on MissingPluginException catch (error, stack) {
      _reportFailure(error, stack);
    } on PlatformException catch (error, stack) {
      _reportFailure(error, stack);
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
    unawaited(_disposeNative(channel, view));
    super.dispose();
  }

  Future<void> _disposeNative(
    MethodChannel? channel,
    AppKitViewController? view,
  ) async {
    try {
      await channel?.invokeMethod<void>('dispose');
    } on MissingPluginException {
      // TODO: Register secure input disposal in each engine that creates a view.
      throw UnimplementedError(
        'Native secure input disposal is not registered for this engine',
      );
    } on PlatformException {
      // Native retirement may have already cleared the field.
    } finally {
      try {
        await view?.dispose();
      } on PlatformException {
        // The engine may have already removed the view.
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final decoration = (widget.field.decoration ?? const InputDecoration())
        .applyDefaults(Theme.of(context).inputDecorationTheme)
        .copyWith(
          enabled: (widget.field.enabled ?? true) && !_revoked,
          errorText: _problem ?? widget.field.decoration?.errorText,
        );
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
