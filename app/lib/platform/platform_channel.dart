import 'dart:async';

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/services.dart';

/// 宿主上报的窗口顶部避让尺寸与系统控制区矩形（内容视图左上角原点逻辑坐标）。
class WindowInsets {
  const WindowInsets({
    required this.topInset,
    required this.extendsIntoTitlebar,
    this.isMaximized = false,
    required this.controlRects,
  });

  static const zero = WindowInsets(
    topInset: 0,
    extendsIntoTitlebar: false,
    isMaximized: false,
    controlRects: [],
  );

  final double topInset;
  final bool extendsIntoTitlebar;
  final bool isMaximized;
  final List<Rect> controlRects;

  factory WindowInsets.fromPlatform(Map<Object?, Object?> raw) {
    final rects = <Rect>[];
    final rawRects = raw['controlRects'];
    if (rawRects is List) {
      for (final item in rawRects) {
        if (item is Map) {
          final x = (item['x'] as num?)?.toDouble() ?? 0;
          final y = (item['y'] as num?)?.toDouble() ?? 0;
          final width = (item['width'] as num?)?.toDouble() ?? 0;
          final height = (item['height'] as num?)?.toDouble() ?? 0;
          if (width > 0 && height > 0) {
            rects.add(Rect.fromLTWH(x, y, width, height));
          }
        }
      }
    }
    final top = (raw['topInset'] as num?)?.toDouble() ?? 0;
    return WindowInsets(
      topInset: top > 0 ? top : 0,
      extendsIntoTitlebar: raw['extendsIntoTitlebar'] == true,
      isMaximized: raw['isMaximized'] == true,
      controlRects: List.unmodifiable(rects),
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is WindowInsets &&
          topInset == other.topInset &&
          extendsIntoTitlebar == other.extendsIntoTitlebar &&
          isMaximized == other.isMaximized &&
          listEquals(controlRects, other.controlRects);

  @override
  int get hashCode => Object.hash(
    topInset,
    extendsIntoTitlebar,
    isMaximized,
    Object.hashAll(controlRects),
  );
}

/// Cleans up writable buffers without copying read-only views.
void wipeBytes(Uint8List? bytes) {
  if (bytes == null || bytes.isEmpty) return;
  try {
    bytes.fillRange(0, bytes.length, 0);
  } on UnsupportedError {
    // The platform codec can return an unmodifiable typed-data view.
  }
}

/// 系统拖入的文件只携带不透明句柄。
class DroppedFile {
  const DroppedFile(this.handle);
  final String handle;
}

class _UiEventHub {
  _UiEventHub(this._events);

  final EventChannel _events;
  StreamSubscription<Object?>? _upstream;
  Future<void> _serial = Future<void>.value();
  bool _reattaching = false;

  late final StreamController<Object?> _controller =
      StreamController<Object?>.broadcast(
        sync: true,
        onListen: _ensureAttached,
        onCancel: _detach,
      );

  Stream<Object?> get stream => _controller.stream;

  void _ensureAttached() {
    if (_reattaching || _upstream != null || !_controller.hasListener) return;
    _upstream = _events.receiveBroadcastStream().listen(
      _controller.add,
      onError: _controller.addError,
    );
  }

  void _detach() {
    final sub = _upstream;
    _upstream = null;
    if (sub != null) {
      unawaited(sub.cancel());
    }
  }

  Future<void> reattach() {
    final next = _serial.then(
      (_) => _reattachOnce(),
      onError: (_) => _reattachOnce(),
    );
    _serial = next.catchError((Object _) {});
    return next;
  }

  Future<void> _reattachOnce() async {
    _reattaching = true;
    try {
      final previous = _upstream;
      _upstream = null;
      if (previous != null) {
        try {
          await previous.cancel();
        } on MissingPluginException {
          // Detached test or host without stream handler.
        } on PlatformException {
          // Ignore cancel errors from a torn-down native sink before relistening.
        }
      }
    } finally {
      _reattaching = false;
    }
    _ensureAttached();
  }
}

class PlatformChannel {
  const PlatformChannel({this.windowId});

  final String? windowId;

  PlatformChannel forWindow(String id) => PlatformChannel(windowId: id);

  Map<String, Object?>? get _windowTarget =>
      windowId == null ? null : {'windowId': windowId};

  bool _matchesWindow(Map event) =>
      (event['windowId'] ?? 'main') == (windowId ?? 'main');

  static const _methods = MethodChannel('keeva/ui');
  static const _events = EventChannel('keeva/ui/events');
  static final _hub = _UiEventHub(_events);

  static Stream<Object?> get _stream => _hub.stream;

  Future<void> reattachEventStream() => _hub.reattach();

  Future<void> setSecureInputActive(bool active) =>
      _methods.invokeMethod<void>('setSecureInputActive', {'active': active});

  Future<void> setMenuItems(
    Map<String, bool> items, {
    Map<String, String> references = const {},
    Map<String, bool> visibility = const {},
  }) => _methods.invokeMethod<void>('setMenuItems', {
    'items': [
      for (final item in items.entries)
        {
          'id': item.key,
          'enabled': item.value,
          'visible': visibility[item.key] ?? true,
          'reference': ?references[item.key],
        },
    ],
  });

  Future<void> activateWindow() => _methods.invokeMethod<void>(
    'activateWindow',
    windowId == null ? null : {'windowId': windowId},
  );

  Future<void> setWindowPresentation({
    String? title,
    double? initialWidth,
    double? initialHeight,
    double? minWidth,
    double? minHeight,
    int? backgroundArgb,
  }) => _methods.invokeMethod<void>('setWindowPresentation', {
    'windowId': ?windowId,
    'title': ?title,
    'initialWidth': ?initialWidth,
    'initialHeight': ?initialHeight,
    'minWidth': ?minWidth,
    'minHeight': ?minHeight,
    'backgroundArgb': ?backgroundArgb,
  });

  /// 打开或聚焦窗口。同一 [id] 只开一个。
  Future<int?> openWindow(
    String main,
    String id, {
    String? title,
    String? argument,
    double? initialWidth,
    double? initialHeight,
    double? minWidth,
    double? minHeight,
    int? backgroundArgb,
  }) => _methods.invokeMethod<int>('openWindow', {
    'main': main,
    'id': id,
    'title': ?title,
    'argument': ?argument,
    'initialWidth': ?initialWidth,
    'initialHeight': ?initialHeight,
    'minWidth': ?minWidth,
    'minHeight': ?minHeight,
    'backgroundArgb': ?backgroundArgb,
  });

  /// 关闭当前窗口，或由 [windowId] 指定的附加窗口。
  Future<void> closeWindow() =>
      _methods.invokeMethod<void>('closeWindow', _windowTarget);

  void setCloseHandler({
    Future<bool> Function(String id, String scope)? onRequestClose,
    Future<bool> Function(String windowId)? onWindowWillClose,
  }) {
    _methods.setMethodCallHandler((call) async {
      switch (call.method) {
        case 'requestClose':
          if (onRequestClose == null) return false;
          final arguments = call.arguments as Map<Object?, Object?>;
          return onRequestClose(
            arguments['id']! as String,
            arguments['scope']! as String,
          );
        case 'windowWillClose':
          if (onWindowWillClose == null) return false;
          final arguments = call.arguments as Map<Object?, Object?>?;
          final target =
              (arguments?['windowId'] as String?) ?? windowId ?? 'main';
          return onWindowWillClose(target);
        default:
          throw MissingPluginException(call.method);
      }
    });
  }

  /// 查询宿主窗口顶部避让尺寸与系统控制区矩形；若宿主未实现此端口则返回 `null`。
  Future<WindowInsets?> probeWindowInsets() async {
    try {
      final raw = await _methods.invokeMapMethod<Object?, Object?>(
        'windowInsets',
        _windowTarget,
      );
      return raw == null ? WindowInsets.zero : WindowInsets.fromPlatform(raw);
    } on MissingPluginException {
      return null;
    }
  }

  Future<void> startWindowDrag() async {
    try {
      await _methods.invokeMethod<void>('startWindowDrag', _windowTarget);
    } on MissingPluginException {
      // 未实现窗口外框端口的平台保持静默回退。
    }
  }

  Future<void> performTitlebarDoubleClick() async {
    try {
      await _methods.invokeMethod<void>(
        'performTitlebarDoubleClick',
        _windowTarget,
      );
    } on MissingPluginException {
      // 未实现窗口外框端口的平台保持静默回退。
    }
  }

  Future<void> performWindowControl(String action) async {
    try {
      await _methods.invokeMethod<void>('performWindowControl', {
        'windowId': ?windowId,
        'action': action,
      });
    } on MissingPluginException {
      // 未实现自定义窗口控制按钮的平台保持静默回退。
    }
  }

  Stream<WindowInsets> windowInsetsChanges() => _stream
      .where(
        (e) =>
            e is Map &&
            e['event'] == 'windowInsetsChanged' &&
            _matchesWindow(e),
      )
      .map((e) {
        final raw = (e! as Map)['insets'];
        return raw is Map ? WindowInsets.fromPlatform(raw) : WindowInsets.zero;
      })
      .handleError((_) {}, test: (e) => e is MissingPluginException);

  Stream<String> windowArguments() => _stream
      .where(
        (e) => e is Map && e['event'] == 'windowArgument' && _matchesWindow(e),
      )
      .map((e) => (e! as Map)['argument']! as String);

  /// 上报原生菜单动作（macOS NSMenu bar）。
  Stream<String> menuSelections() => _stream
      .where((e) => e is Map && e['event'] == 'menuSelected')
      .map((e) => (e! as Map)['item']! as String);

  Stream<DroppedFile> fileDrops() =>
      _stream.where((e) => e is Map && e['event'] == 'fileDropped').map((e) {
        final m = e! as Map;
        return DroppedFile(m['handle']! as String);
      });
}
