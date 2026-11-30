// 平台原子能力的带类型薄代理（docs/dev/architecture.md「能力清单」）。
// 只编解码与转发：不含分支、重试、状态或流程顺序。

import 'package:flutter/services.dart';

class PickedFile {
  const PickedFile(
    this.reference,
    this.path, {
    this.writable,
    this.displayName,
    this.directory,
  });
  factory PickedFile.fromMap(Map<String, Object?> value) => PickedFile(
    value['reference']! as String,
    value['path'] as String? ?? '',
    writable: value['writable'] as bool?,
    displayName: value['displayName'] as String?,
    directory: value['directory'] as String?,
  );
  final String reference;
  final String path;

  /// 选中时系统报告的可写性（§2.2 只读标记）。
  final bool? writable;
  final String? displayName;

  /// 系统报告的所在目录；宿主和 UI 不从路径字符串解析。
  final String? directory;
}

class ResolvedReference {
  const ResolvedReference(this.path, this.stale);
  final String path;
  final bool stale;
}

/// 系统拖入的文件只携带不透明句柄。
class DroppedFile {
  const DroppedFile(this.handle);
  final String handle;
}

enum BiometricCapability {
  touchId,
  faceId,
  fingerprint,
  windowsHello,
  other,
  unavailable,
}

enum FilePublicationStatus {
  published,
  conditionFailed,
  unsupported,
  notPublished,
  unknown,
}

typedef PreparedSiblingFile = ({
  String reference,
  String scope,
  String value,
  String location,
});

class PlatformChannel {
  const PlatformChannel();

  static const _methods = MethodChannel('keelune/platform');
  static const _events = EventChannel('keelune/platform/events');

  /// 全应用共用一个原生订阅；系统事件与拖入按类型分流。
  static final Stream<Object?> _stream = _events.receiveBroadcastStream();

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

  /// 上报原生菜单动作（如 appSettings）或打开菜单。
  Stream<String> menuSelections() => _stream
      .where((e) => e is Map && e['event'] == 'menuSelected')
      .map((e) => (e! as Map)['item']! as String);

  Stream<void> stateChanges() =>
      _stream.where((e) => e is Map && e['event'] == 'stateChanged');

  Future<void> notifyStateChanged() =>
      _methods.invokeMethod<void>('stateChanged');

  /// 应用各菜单项的可用状态。
  Future<void> setMenuItems(Map<String, bool> items) =>
      _methods.invokeMethod<void>('setMenuItems', items);

  Future<void> requestApplicationTermination() =>
      _methods.invokeMethod<void>('requestApplicationTermination');

  void setCloseHandler(
    String method,
    Future<void> Function() handler, {
    Future<bool> Function(String id, String scope)? onRequest,
  }) {
    _methods.setMethodCallHandler((call) async {
      if (call.method == 'requestClose' && onRequest != null) {
        final arguments = call.arguments as Map<Object?, Object?>;
        return onRequest(
          arguments['id']! as String,
          arguments['scope']! as String,
        );
      }
      if (call.method != method) throw MissingPluginException(call.method);
      await handler();
    });
  }

  /// 打开或聚焦由 Dart 入口 [main] 驱动的窗口；同一 [id] 只开一个。桌面可选能力。
  Future<void> openWindow(String main, String id, {required String title}) =>
      _methods.invokeMethod<void>('openWindow', {
        'main': main,
        'id': id,
        'title': title,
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

  Future<ResolvedReference> resolveReference(String reference) async {
    final r = await _methods.invokeMapMethod<String, Object?>(
      'resolveReference',
      {'reference': reference},
    );
    return ResolvedReference(r!['path']! as String, r['stale']! as bool);
  }

  Future<String> beginAccess(String reference) async => (await _methods
      .invokeMethod<String>('beginAccess', {'reference': reference}))!;

  Future<void> endAccess(String lease) =>
      _methods.invokeMethod<void>('endAccess', {'lease': lease});

  Future<int> openFd(String lease, String mode) async => (await _methods
      .invokeMethod<int>('openFd', {'lease': lease, 'mode': mode}))!;

  Future<({String scope, String value})?> fileIdentity(int fd) async {
    final r = await _methods.invokeMapMethod<String, String>('fileIdentity', {
      'fd': fd,
    });
    return r == null ? null : (scope: r['scope']!, value: r['value']!);
  }

  Future<void> closeFd(int fd) =>
      _methods.invokeMethod<void>('closeFd', {'fd': fd});

  Future<({String reference, String locationReference})> planSiblingStage(
    String reference, {
    required String operationId,
  }) async {
    final result = await _methods.invokeMethod<Object?>('planSiblingStage', {
      'reference': reference,
      'operationId': operationId,
    });
    if (result case {
      'reference': final String slot,
      'locationReference': final String location,
    }) {
      return (reference: slot, locationReference: location);
    }
    throw PlatformException(code: 'io');
  }

  Future<PreparedSiblingFile> stageSiblingFile(
    String reference,
    Uint8List encrypted,
  ) async {
    final result = await _methods.invokeMethod<Object?>('stageSiblingFile', {
      'reference': reference,
      'bytes': encrypted,
    });
    return _preparedSiblingFile(result);
  }

  Future<PreparedSiblingFile?> inspectSiblingStage(
    String reference, {
    required String locationReference,
  }) async {
    final result = await _methods.invokeMethod<Object?>('inspectSiblingStage', {
      'reference': reference,
      'locationReference': locationReference,
    });
    return result == null ? null : _preparedSiblingFile(result);
  }

  Future<void> discardSiblingStage(
    String reference, {
    required String locationReference,
  }) async {
    final result = await _methods.invokeMethod<Object?>('discardSiblingStage', {
      'reference': reference,
      'locationReference': locationReference,
    });
    if (result != null) throw PlatformException(code: 'io');
  }

  PreparedSiblingFile _preparedSiblingFile(Object? result) {
    if (result case {
      'reference': final String reference,
      'identityScope': final String scope,
      'identityValue': final String value,
      'locationReference': final String location,
    }) {
      return (
        reference: reference,
        scope: scope,
        value: value,
        location: location,
      );
    }
    throw PlatformException(code: 'io');
  }

  Future<({FilePublicationStatus status, String? error, String? reference})>
  publishFileIfUnchanged(
    String reference, {
    required String prepared,
    required String identityScope,
    required String identityValue,
    required Uint8List digest,
    required Uint8List preparedDigest,
  }) async {
    final result = await _methods.invokeMapMethod<String, String>(
      'publishFileIfUnchanged',
      {
        'reference': reference,
        'prepared': prepared,
        'identityScope': identityScope,
        'identityValue': identityValue,
        'digest': digest,
        'preparedDigest': preparedDigest,
      },
    );
    final status = switch (result?['status']) {
      'published' => FilePublicationStatus.published,
      'conditionFailed' => FilePublicationStatus.conditionFailed,
      'unsupported' => FilePublicationStatus.unsupported,
      'notPublished' => FilePublicationStatus.notPublished,
      _ => FilePublicationStatus.unknown,
    };
    return (
      status: status,
      error: result?['error'],
      reference: result?['reference'],
    );
  }

  Future<void> discardHandle(String handle) =>
      _methods.invokeMethod<void>('discardHandle', {'handle': handle});

  /// 在系统文件管理器中显示并选中文件。
  Future<String?> pickNewFile(String name) =>
      _methods.invokeMethod<String>('pickNewFile', {'name': name});

  Future<void> stageNewFile(String reference, Uint8List bytes) =>
      _methods.invokeMethod<void>('stageNewFile', {
        'reference': reference,
        'bytes': bytes,
      });

  Future<void> publishNewFile(String reference) =>
      _methods.invokeMethod<void>('publishNewFile', {'reference': reference});

  Future<void> discardNewFile(String reference) =>
      _methods.invokeMethod<void>('discardNewFile', {'reference': reference});

  Future<bool> openUrl(String url) async =>
      (await _methods.invokeMethod<bool>('openURL', {'url': url})) ?? false;

  Future<void> revealInFileManager(String reference) => _methods
      .invokeMethod<void>('revealInFileManager', {'reference': reference});

  Future<void> releaseReference(String reference) =>
      _methods.invokeMethod<void>('releaseReference', {'reference': reference});

  /// 系统保存面板；返回可读写引用。取消为 null。
  Future<PickedFile?> pickSaveFile(
    String suggestedName,
    List<String> allowedExtensions,
  ) async {
    final r = await _methods.invokeMapMethod<String, Object?>('pickSaveFile', {
      'suggestedName': suggestedName,
      'allowedExtensions': allowedExtensions,
    });
    return r == null ? null : PickedFile.fromMap(r);
  }

  /// 原子替换写入。失败时返回文件系统错误。
  Future<void> atomicReplace(String reference, Uint8List bytes) =>
      _methods.invokeMethod<void>('atomicReplace', {
        'reference': reference,
        'bytes': bytes,
      });

  /// 返回剪贴板所有权标识。
  Future<String> clipboardWrite(String text) async =>
      (await _methods.invokeMethod<String>('clipboardWrite', {'text': text}))!;

  Future<bool> clipboardClearIfOwner(String owner) async => (await _methods
      .invokeMethod<bool>('clipboardClearIfOwner', {'owner': owner}))!;

  /// 写入本机 Keychain，同 account 覆盖。访问策略标识由 Rust 指定，平台只映射。
  Future<void> keychainPut(String account, Uint8List bytes, String policy) =>
      _methods.invokeMethod<void>('keychainPut', {
        'account': account,
        'bytes': bytes,
        'policy': policy,
      });

  /// 读取 Keychain；系统按访问策略要求生物识别。
  Future<Uint8List> keychainGet(String account) async => (await _methods
      .invokeMethod<Uint8List>('keychainGet', {'account': account}))!;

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

  /// screenLocked、willSleep、appActivated、appDeactivated。
  Stream<String> systemEvents() =>
      _stream.where((e) => e is String).cast<String>();
}
