// 平台原子能力的带类型薄代理（docs/dev/architecture.md「能力清单」）。
// 只编解码与转发：不含分支、重试、状态或流程顺序。

import 'package:flutter/services.dart';

class PickedFile {
  const PickedFile(this.reference, this.path, {this.writable = true});
  final String reference;
  final String path;

  /// 选中时系统报告的可写性（§2.2 只读标记）。
  final bool writable;
}

class ResolvedReference {
  const ResolvedReference(this.path, this.stale);
  final String path;
  final bool stale;
}

/// 系统拖入的文件：不透明句柄与显示路径。
class DroppedFile {
  const DroppedFile(this.handle, this.path);
  final String handle;
  final String path;
}

enum BiometricCapability { touchId, faceId, other, unavailable }

class PlatformChannel {
  const PlatformChannel();

  static const _methods = MethodChannel('keelune/platform');
  static const _events = EventChannel('keelune/platform/events');

  /// 全应用共用一个原生订阅；系统事件与拖入按类型分流。
  static final Stream<Object?> _stream = _events.receiveBroadcastStream();

  /// 为拖入句柄签发文件引用。句柄失效时抛 notFound。
  Future<PickedFile?> createReference(String handle) async {
    final r = await _methods.invokeMapMethod<String, Object?>(
      'createReference',
      {'handle': handle},
    );
    return r == null
        ? null
        : PickedFile(
            r['reference']! as String,
            r['path']! as String,
            writable: r['writable'] as bool? ?? true,
          );
  }

  /// 菜单项被选中（如 appSettings）。
  Stream<String> menuSelections() => _stream
      .where((e) => e is Map && e['event'] == 'menuSelected')
      .map((e) => (e! as Map)['item']! as String);

  /// 应用设置已在某个窗口里修改；所有窗口（含发出者）都会收到，各自向 Rust 重读。
  Stream<void> settingsChanges() =>
      _stream.where((e) => e is Map && e['event'] == 'settingsChanged');

  /// 通知所有窗口应用设置已修改。
  Future<void> notifySettingsChanged() =>
      _methods.invokeMethod<void>('settingsChanged');

  /// 打开或聚焦由 Dart 入口 [main] 驱动的窗口；同一 [id] 只开一个。桌面可选能力。
  Future<void> openWindow(String main, String id) =>
      _methods.invokeMethod<void>('openWindow', {'main': main, 'id': id});

  /// 文件拖入事件。
  Stream<DroppedFile> fileDrops() =>
      _stream.where((e) => e is Map && e['event'] == 'fileDropped').map((e) {
        final m = e! as Map;
        return DroppedFile(m['handle']! as String, m['path']! as String);
      });

  Future<PickedFile?> pickOpenFile(List<String> allowedExtensions) async {
    final r = await _methods.invokeMapMethod<String, Object?>('pickOpenFile', {
      'allowedExtensions': allowedExtensions,
    });
    return r == null
        ? null
        : PickedFile(
            r['reference']! as String,
            r['path']! as String,
            writable: r['writable'] as bool? ?? true,
          );
  }

  Future<ResolvedReference> resolveReference(String reference) async {
    final r = await _methods.invokeMapMethod<String, Object?>(
      'resolveReference',
      {'reference': reference},
    );
    return ResolvedReference(r!['path']! as String, r['stale']! as bool);
  }

  /// 在系统文件管理器中显示并选中文件。
  Future<void> revealInFileManager(String reference) => _methods
      .invokeMethod<void>('revealInFileManager', {'reference': reference});

  Future<void> releaseReference(String reference) =>
      _methods.invokeMethod<void>('releaseReference', {'reference': reference});

  /// 失败时抛出 [PlatformException]，code 为 notFound、permissionDenied、io、tooLarge。
  Future<Uint8List> readFile(String reference) async => (await _methods
      .invokeMethod<Uint8List>('readFile', {'reference': reference}))!;

  /// 系统保存面板；返回可读写引用。取消为 null。
  Future<PickedFile?> pickSaveFile(String suggestedName) async {
    final r = await _methods.invokeMapMethod<String, Object?>('pickSaveFile', {
      'suggestedName': suggestedName,
    });
    return r == null
        ? null
        : PickedFile(r['reference']! as String, r['path']! as String);
  }

  /// 原子替换写入。失败时抛出 [PlatformException]，code 同 [readFile]。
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

  /// 写入本机 Keychain（生物识别访问策略），同 account 覆盖。
  Future<void> keychainPut(String account, Uint8List bytes) => _methods
      .invokeMethod<void>('keychainPut', {'account': account, 'bytes': bytes});

  /// 读取 Keychain；系统按访问策略要求生物识别。
  Future<Uint8List> keychainGet(String account) async => (await _methods
      .invokeMethod<Uint8List>('keychainGet', {'account': account}))!;

  /// 删除；不存在也算成功。
  Future<void> keychainDelete(String account) =>
      _methods.invokeMethod<void>('keychainDelete', {'account': account});

  /// 列出本应用条目的 account，不读内容、不触发验证。
  Future<List<String>> keychainList() async =>
      (await _methods.invokeListMethod<String>('keychainList')) ?? const [];

  /// 查询可用的生物识别方式，不发起验证。
  Future<BiometricCapability> biometricCapability() async =>
      switch (await _methods.invokeMethod<String>('biometricCapability')) {
        'touchId' => BiometricCapability.touchId,
        'faceId' => BiometricCapability.faceId,
        'other' => BiometricCapability.other,
        'unavailable' => BiometricCapability.unavailable,
        _ => throw PlatformException(code: 'invalidBiometricCapability'),
      };

  /// screenLocked、willSleep、appActivated、appDeactivated。
  Stream<String> systemEvents() =>
      _stream.where((e) => e is String).cast<String>();
}
