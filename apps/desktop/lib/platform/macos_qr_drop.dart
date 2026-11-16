import 'dart:async';

import 'package:flutter/rendering.dart' show PlatformViewHitTestBehavior;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

class MacosQrDropTarget extends StatefulWidget {
  const MacosQrDropTarget(this.onImage, {super.key});

  final ValueChanged<Future<String?> Function()> onImage;

  @override
  State<MacosQrDropTarget> createState() => _MacosQrDropTargetState();
}

class _MacosQrDropTargetState extends State<MacosQrDropTarget> {
  MethodChannel? _channel;
  Completer<String?>? _pending;

  void _connect(int id) {
    if (!mounted) return;
    final channel = MethodChannel('dev.keeplune/qr-drop/$id');
    _channel = channel;
    channel.setMethodCallHandler((call) async {
      if (!mounted) return null;
      switch (call.method) {
        case 'started':
          _finish();
          final pending = Completer<String?>();
          _pending = pending;
          widget.onImage(() async {
            final image = await pending.future;
            if (image == '') throw PlatformException(code: 'qr_image');
            return image;
          });
        case 'image':
          if (call.arguments case final String text when text.isNotEmpty) {
            _finish(text);
          }
        case 'cancelled':
          _finish();
        case 'invalidImage':
          if (_pending != null) {
            _finish('');
          } else {
            widget.onImage(() async => throw PlatformException(code: 'qr_image'));
          }
      }
      return null;
    });
  }

  void _finish([String? text]) {
    final pending = _pending;
    _pending = null;
    pending?.complete(text);
  }

  @override
  void dispose() {
    _channel?.setMethodCallHandler(null);
    _finish();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ExcludeFocus(
    child: AppKitView(
      viewType: 'dev.keeplune/qr-drop',
      onPlatformViewCreated: _connect,
      hitTestBehavior: PlatformViewHitTestBehavior.transparent,
    ),
  );
}
