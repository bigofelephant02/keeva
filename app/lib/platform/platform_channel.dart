// 平台原子能力的带类型薄代理（docs/architecture.md「能力清单」）。
// 只编解码与转发：不含分支、重试、状态或流程顺序。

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

class PickedFile {
  const PickedFile(
    this.reference, {
    this.displayName,
    this.directory,
    this.writable,
  });
  factory PickedFile.fromMap(Map<String, Object?> value) => PickedFile(
    value['reference']! as String,
    displayName: value['displayName'] as String?,
    directory: value['directory'] as String?,
    writable: value['writable'] as bool?,
  );
  final String reference;
  final String? displayName;
  final String? directory;
  final bool? writable;
}

class SaveGrant {
  const SaveGrant(
    this.token,
    this.displayName, {
    this.directory,
    this.destinationIdentity,
  });
  final String token;
  final String? displayName;
  final String? directory;
  final FileIdentity? destinationIdentity;
}

class FileIdentity {
  const FileIdentity(this.scope, this.value);
  final String scope;
  final String value;

  static FileIdentity? decode(Object? raw, {required String error}) {
    if (raw == null) return null;
    if (raw case {'scope': final String scope, 'value': final String value}
        when scope.isNotEmpty && value.isNotEmpty) {
      return FileIdentity(scope, value);
    }
    throw PlatformException(code: error);
  }
}

class PlatformFileRead {
  const PlatformFileRead(this.bytes, {this.identity, this.writable});
  final Uint8List bytes;
  final FileIdentity? identity;
  final bool? writable;
}

class PlatformCreatedFile {
  const PlatformCreatedFile(
    this.reference,
    this.displayName, {
    this.directory,
    this.identity,
  });
  final String reference;
  final String? displayName;
  final String? directory;
  final FileIdentity? identity;
}

/// 系统拖入的文件只携带不透明句柄。
class DroppedFile {
  const DroppedFile(this.handle);
  final String handle;
}

sealed class LocalIpcEvent {
  const LocalIpcEvent(this.connectionId);
  final String connectionId;
}

final class LocalIpcConnected extends LocalIpcEvent {
  const LocalIpcConnected(super.connectionId, this.peer);
  final String peer;
}

final class LocalIpcMessage extends LocalIpcEvent {
  const LocalIpcMessage(super.connectionId, this.bytes);
  final Uint8List bytes;
}

final class LocalIpcDisconnected extends LocalIpcEvent {
  const LocalIpcDisconnected(super.connectionId);
}

enum ClipboardClearResult { cleared, ownerChanged, failed }

enum BiometricCapability {
  touchId,
  faceId,
  fingerprint,
  windowsHello,
  other,
  unavailable,
}

class _PlatformEventHub {
  _PlatformEventHub(this._events);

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

  static const _methods = MethodChannel('keelune/platform');
  static const _events = EventChannel('keelune/platform/events');
  static final _hub = _PlatformEventHub(_events);

  /// 全应用共用一个原生订阅；系统事件与拖入按类型分流。
  static Stream<Object?> get _stream => _hub.stream;

  Future<void> reattachEventStream() => _hub.reattach();

  Future<void> setSecureInputActive(bool active) =>
      _methods.invokeMethod<void>('setSecureInputActive', {'active': active});

  Future<String> applicationSupportDirectory() async =>
      (await _methods.invokeMethod<String>('applicationSupportDirectory'))!;

  /// 为拖入句柄签发文件引用。句柄失效时抛 notFound。
  Future<PickedFile?> createReference(String handle) async {
    final r = await _methods.invokeMapMethod<String, Object?>(
      'createReference',
      {'handle': handle},
    );
    return r == null ? null : PickedFile.fromMap(r);
  }

  Future<void> localIpcListen(String endpoint) =>
      _methods.invokeMethod<void>('localIpcListen', {'endpoint': endpoint});

  Future<void> localIpcStop(String endpoint) =>
      _methods.invokeMethod<void>('localIpcStop', {'endpoint': endpoint});

  Future<void> localIpcSend(String connectionId, Uint8List bytes) =>
      _methods.invokeMethod<void>('localIpcSend', {
        'connectionId': connectionId,
        'bytes': bytes,
      });

  Future<void> localIpcClose(String connectionId) => _methods
      .invokeMethod<void>('localIpcClose', {'connectionId': connectionId});

  Stream<LocalIpcEvent> localIpcEvents() => _stream
      .where(
        (e) =>
            e is Map &&
            (e['event'] == 'localIpcConnected' ||
                e['event'] == 'localIpcMessage' ||
                e['event'] == 'localIpcDisconnected'),
      )
      .map(
        (e) => switch (e) {
          {
            'event': 'localIpcConnected',
            'connectionId': final String id,
            'peer': final String peer,
          } =>
            LocalIpcConnected(id, peer),
          {
            'event': 'localIpcMessage',
            'connectionId': final String id,
            'bytes': final Uint8List bytes,
          } =>
            LocalIpcMessage(id, bytes),
          {'event': 'localIpcDisconnected', 'connectionId': final String id} =>
            LocalIpcDisconnected(id),
          _ => throw const FormatException('Invalid local IPC event'),
        },
      );

  /// 上报原生菜单动作（如 appSettings）或打开菜单。
  Stream<String> menuSelections() => _stream
      .where((e) => e is Map && e['event'] == 'menuSelected')
      .map((e) => (e! as Map)['item']! as String);

  Stream<void> stateChanges() =>
      _stream.where((e) => e is Map && e['event'] == 'stateChanged');

  Future<void> notifyStateChanged() =>
      _methods.invokeMethod<void>('stateChanged');

  /// 应用各菜单项的可用状态。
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

  Future<void> setStatusItem(Map<String, Object?>? item) =>
      _methods.invokeMethod<void>('setStatusItem', item);

  Future<void> activateWindow() =>
      _methods.invokeMethod<void>('activateWindow');

  Future<void> hideWindow() => _methods.invokeMethod<void>('hideWindow');

  Future<void> closeSecondaryWindows() =>
      _methods.invokeMethod<void>('closeSecondaryWindows');

  Stream<String> windowArguments() => _stream
      .where(
        (e) => e is Map && e['event'] == 'windowArgument' && _matchesWindow(e),
      )
      .map((e) => (e! as Map)['argument']! as String);

  Future<void> requestApplicationTermination() =>
      _methods.invokeMethod<void>('requestApplicationTermination');

  void setCloseHandler(
    String method,
    Future<void> Function() handler, {
    Future<bool> Function(String id, String scope)? onRequest,
    Future<bool> Function(String id, String scope, String windowId)?
    onSecondaryRequest,
    Future<void> Function(String windowId, int? viewId)? onSecondaryWillClose,
    Future<void> Function(String kind, List<String> secondaryWindowIds)?
    onCoordinateTermination,
  }) {
    if (windowId != null && windowId != 'main') {
      throw StateError('Only the main window can install the close dispatcher');
    }
    _methods.setMethodCallHandler((call) async {
      if (call.method == 'requestClose') {
        final arguments = call.arguments as Map<Object?, Object?>;
        final target = arguments['windowId'] as String?;
        if (target != null && target != 'main') {
          return await onSecondaryRequest?.call(
                arguments['id']! as String,
                arguments['scope']! as String,
                target,
              ) ??
              false;
        }
        if (onRequest == null) return false;
        return onRequest(
          arguments['id']! as String,
          arguments['scope']! as String,
        );
      }
      if (call.method == 'coordinateTermination' &&
          onCoordinateTermination != null) {
        final arguments = call.arguments as Map<Object?, Object?>;
        final kind = arguments['kind']! as String;
        final rawIds = arguments['secondaryWindowIds']! as List<Object?>;
        final secondaryWindowIds = [for (final id in rawIds) id! as String];
        await onCoordinateTermination(kind, secondaryWindowIds);
        return null;
      }
      if (call.method == 'windowWillClose' && onSecondaryWillClose != null) {
        final arguments = call.arguments as Map<Object?, Object?>;
        final target = arguments['windowId'] as String?;
        if (target == null || target == 'main') return false;
        await onSecondaryWillClose(target, arguments['viewId'] as int?);
        return true;
      }
      if (call.method != method) throw MissingPluginException(call.method);
      await handler();
      return true;
    });
  }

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

  /// 打开或聚焦窗口。同一 [id] 只开一个；Windows 返回 Flutter view ID。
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

  Future<bool> promptWindowClose({
    required String requestId,
    required String windowId,
    required String scope,
  }) async =>
      (await _methods.invokeMethod<bool>('promptWindowClose', {
        'requestId': requestId,
        'windowId': windowId,
        'scope': scope,
      })) ??
      false;

  Future<void> hideSecondaryWindow({required String windowId}) => _methods
      .invokeMethod<void>('hideSecondaryWindow', {'windowId': windowId});

  Future<void> restoreSecondaryWindows({required List<String> windowIds}) =>
      _methods.invokeMethod<void>('restoreSecondaryWindows', {
        'windowIds': windowIds,
      });

  Future<void> completeTermination({required List<String> closeWindowIds}) =>
      _methods.invokeMethod<void>('completeTermination', {
        'closeWindowIds': closeWindowIds,
      });

  /// 文件拖入事件。
  Stream<DroppedFile> fileDrops() =>
      _stream.where((e) => e is Map && e['event'] == 'fileDropped').map((e) {
        final m = e! as Map;
        return DroppedFile(m['handle']! as String);
      });

  Future<PickedFile?> pickOpenFile(List<String> allowedExtensions) async {
    final r = await _methods.invokeMapMethod<String, Object?>('pickOpenFile', {
      'allowedExtensions': allowedExtensions,
    });
    return r == null ? null : PickedFile.fromMap(r);
  }

  Future<PlatformFileRead> readFile(String reference, int maxBytes) async {
    final raw = await _methods.invokeMethod<Object?>('readFile', {
      'reference': reference,
      'maxBytes': maxBytes,
    });
    if (raw case {'bytes': final Uint8List bytes}) {
      final writable = raw['writable'];
      if (writable == null || writable is bool) {
        try {
          return PlatformFileRead(
            bytes,
            identity: FileIdentity.decode(raw['identity'], error: 'io'),
            writable: writable as bool?,
          );
        } on PlatformException {
          wipeBytes(bytes);
          rethrow;
        }
      }
      wipeBytes(bytes);
    }
    throw PlatformException(code: 'io');
  }

  Future<void> discardHandle(String handle) =>
      _methods.invokeMethod<void>('discardHandle', {'handle': handle});

  Future<bool> openUrl(String url) async =>
      (await _methods.invokeMethod<bool>('openURL', {'url': url})) ?? false;

  Future<String> openWebAuth(String authUrl, String callbackScheme) async {
    final callback = await _methods.invokeMethod<String>('openWebAuth', {
      'authUrl': authUrl,
      'callbackScheme': callbackScheme,
    });
    if (callback == null) throw PlatformException(code: 'failed');
    return callback;
  }

  Future<void> revealInFileManager(String reference) => _methods
      .invokeMethod<void>('revealInFileManager', {'reference': reference});

  Future<void> releaseReference(String reference) =>
      _methods.invokeMethod<void>('releaseReference', {'reference': reference});

  Future<SaveGrant?> pickSaveFile(
    String suggestedName,
    List<String> allowedExtensions,
  ) async {
    final raw = await _methods.invokeMethod<Object?>('pickSaveFile', {
      'suggestedName': suggestedName,
      'allowedExtensions': allowedExtensions,
    });
    if (raw == null) return null;
    if (raw case {'token': final String token} when token.isNotEmpty) {
      final displayName = raw['displayName'];
      final directory = raw['directory'];
      if ((displayName == null || displayName is String) &&
          (directory == null || directory is String)) {
        return SaveGrant(
          token,
          displayName as String?,
          directory: directory as String?,
          destinationIdentity: FileIdentity.decode(
            raw['destinationIdentity'],
            error: 'io',
          ),
        );
      }
    }
    throw PlatformException(code: 'io');
  }

  Future<FileIdentity?> atomicReplace(String reference, Uint8List bytes) async {
    final raw = await _methods.invokeMethod<Object?>('atomicReplace', {
      'reference': reference,
      'bytes': bytes,
    });
    return FileIdentity.decode(raw, error: 'outcomeUncertain');
  }

  Future<PlatformCreatedFile> writeNewFile(
    String grant,
    Uint8List bytes,
  ) async {
    final raw = await _methods.invokeMethod<Object?>('writeNewFile', {
      'grant': grant,
      'bytes': bytes,
    });
    if (raw case {'reference': final String reference}
        when reference.isNotEmpty) {
      final displayName = raw['displayName'];
      final directory = raw['directory'];
      if ((displayName == null || displayName is String) &&
          (directory == null || directory is String)) {
        return PlatformCreatedFile(
          reference,
          displayName as String?,
          directory: directory as String?,
          identity: FileIdentity.decode(
            raw['identity'],
            error: 'outcomeUncertain',
          ),
        );
      }
    }
    throw PlatformException(code: 'outcomeUncertain');
  }

  Future<void> discardSaveGrant(String grant) =>
      _methods.invokeMethod<void>('discardSaveGrant', {'grant': grant});

  Future<String> clipboardWrite(String text, {required bool concealed}) async {
    final token = await _methods.invokeMethod<Object?>('clipboardWrite', {
      'text': text,
      'concealed': concealed,
    });
    if (token is String && token.isNotEmpty) return token;
    throw PlatformException(code: 'io');
  }

  Future<ClipboardClearResult> clipboardClearIfToken(
    String clipboardToken,
  ) async {
    final result = await _methods.invokeMethod<Object?>(
      'clipboardClearIfToken',
      {'clipboardToken': clipboardToken},
    );
    return switch (result) {
      'cleared' => ClipboardClearResult.cleared,
      'ownerChanged' => ClipboardClearResult.ownerChanged,
      'failed' => ClipboardClearResult.failed,
      _ => ClipboardClearResult.failed,
    };
  }

  /// 单次读取有界 PNG，不解析图片内容。
  Future<Uint8List> clipboardReadImage({
    required int maxEdgePx,
    required int maxBytes,
  }) async {
    final bytes = await _methods.invokeMethod<Object?>('clipboardReadImage', {
      'maxEdgePx': maxEdgePx,
      'maxBytes': maxBytes,
    });
    if (bytes is Uint8List) return bytes;
    throw PlatformException(code: 'failed');
  }

  /// 单次采集桌面屏幕有界 PNG，不解析图片内容。
  Future<Uint8List> captureScreenImage({
    int? displayId,
    required bool excludeSelf,
    required int maxEdgePx,
    required int maxBytes,
  }) async {
    final bytes = await _methods.invokeMethod<Object?>('captureScreenImage', {
      'displayId': ?displayId,
      'excludeSelf': excludeSelf,
      'maxEdgePx': maxEdgePx,
      'maxBytes': maxBytes,
    });
    if (bytes is Uint8List) return bytes;
    throw PlatformException(code: 'failed');
  }

  /// 单次从系统相册读取有界 PNG，不解析图片内容。
  Future<Uint8List> pickPhotoImage({
    required int maxEdgePx,
    required int maxBytes,
  }) async {
    final bytes = await _methods.invokeMethod<Object?>('pickPhotoImage', {
      'maxEdgePx': maxEdgePx,
      'maxBytes': maxBytes,
    });
    if (bytes is Uint8List) return bytes;
    throw PlatformException(code: 'failed');
  }

  /// 单次通过系统相机采集一帧有界灰度 PNG，不解析图片内容。
  Future<Uint8List> captureCameraImage({
    required int maxEdgePx,
    required int maxBytes,
  }) async {
    final bytes = await _methods.invokeMethod<Object?>('captureCameraImage', {
      'maxEdgePx': maxEdgePx,
      'maxBytes': maxBytes,
    });
    if (bytes is Uint8List) return bytes;
    throw PlatformException(code: 'failed');
  }

  /// 写入本机 Keychain，同 account 覆盖。访问策略标识由 Rust 指定，平台只映射。
  Future<void> keychainPut(
    String account,
    Uint8List bytes,
    String policy, {
    String prompt = '',
  }) => _methods.invokeMethod<void>('keychainPut', {
    'account': account,
    'bytes': bytes,
    'policy': policy,
    'prompt': prompt,
  });

  /// 读取 Keychain；系统按访问策略要求生物识别。
  Future<Uint8List> keychainGet(
    String account, {
    required String prompt,
  }) async {
    final bytes = await _methods.invokeMethod<Object?>('keychainGet', {
      'account': account,
      'prompt': prompt,
    });
    if (bytes is Uint8List) return bytes;
    throw PlatformException(code: 'failed');
  }

  /// 删除受保护项；系统以 notFound 区分不存在。
  Future<void> keychainDelete(String account) =>
      _methods.invokeMethod<void>('keychainDelete', {'account': account});

  /// 列出本应用条目的 account，不读内容、不触发验证。
  Future<List<String>> keychainList() async =>
      (await _methods.invokeListMethod<String>('keychainList'))!;

  /// 查询可用的生物识别方式，不发起验证。
  Future<BiometricCapability> biometricCapability() async =>
      switch (await _methods.invokeMethod<String>('biometricCapability')) {
        'touchId' => BiometricCapability.touchId,
        'faceId' => BiometricCapability.faceId,
        'other' => BiometricCapability.other,
        'windowsHello' => BiometricCapability.windowsHello,
        'fingerprint' => BiometricCapability.fingerprint,
        'unavailable' => BiometricCapability.unavailable,
        _ => throw PlatformException(code: 'invalidBiometricCapability'),
      };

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

  /// screenLocked、willSleep、didWake、appActivated、appDeactivated。
  Stream<String> systemEvents() =>
      _stream.where((e) => e is String).cast<String>();
}
