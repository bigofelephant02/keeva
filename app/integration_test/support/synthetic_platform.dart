// In the macOS Runner, feed the real Rust reader an owned POSIX descriptor for
// a temporary synthetic file. The production Swift adapter still queries its identity.
import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:keelune/platform/platform_channel.dart';

final _lib = DynamicLibrary.process();
final _allocate = _lib
    .lookupFunction<
      Pointer<Uint8> Function(IntPtr),
      Pointer<Uint8> Function(int)
    >('malloc');
final _free = _lib
    .lookupFunction<
      Void Function(Pointer<Uint8>),
      void Function(Pointer<Uint8>)
    >('free');
final _open = _lib
    .lookupFunction<
      Int32 Function(Pointer<Uint8>, Int32),
      int Function(Pointer<Uint8>, int)
    >('open');

class SyntheticPlatform extends PlatformChannel {
  SyntheticPlatform(this.files);
  final List<File> files;
  final _refs = <String, File>{};
  int _next = 0;
  bool denyNextAccess = false;
  bool cancelNextAuthentication = false;
  Completer<void>? beforeNextOpen;
  File? saveTarget;
  bool chooseExport = false;
  Uint8List? _preparedExport;
  Uint8List? exported;
  BiometricCapability capability = BiometricCapability.unavailable;
  String? clipboard;
  final _keys = <String, Uint8List>{};

  @override
  Future<PickedFile?> pickOpenFile(List<String> allowedExtensions) async {
    final file = files[_next % files.length];
    return _picked(file);
  }

  PickedFile _picked(File file) {
    final reference = 'test-ref-${++_next}';
    _refs[reference] = file;
    return PickedFile(
      reference,
      file.path,
      writable: true,
      displayName: file.uri.pathSegments.last,
    );
  }

  @override
  Future<String> beginAccess(String reference) async {
    if (denyNextAccess) {
      denyNextAccess = false;
      throw PlatformException(code: 'permissionDenied');
    }
    if (!_refs.containsKey(reference)) {
      throw PlatformException(code: 'notFound');
    }
    return reference;
  }

  @override
  Future<void> endAccess(String lease) async {}

  @override
  Future<int> openFd(String lease, String mode) async {
    final gate = beforeNextOpen;
    beforeNextOpen = null;
    if (gate != null) await gate.future;
    final file = _refs[lease]!;
    final bytes = utf8.encode(file.path);
    final path = _allocate(bytes.length + 1);
    try {
      path.asTypedList(bytes.length + 1)
        ..setRange(0, bytes.length, bytes)
        ..last = 0;
      final fd = _open(path, 0);
      if (fd < 0) throw PlatformException(code: 'io');
      return fd;
    } finally {
      _free(path);
    }
  }

  @override
  Future<void> releaseReference(String reference) async =>
      _refs.remove(reference);
  @override
  Future<BiometricCapability> biometricCapability() async => capability;
  @override
  Future<String> clipboardWrite(String text) async {
    clipboard = text;
    return 'synthetic-owner';
  }

  @override
  Future<bool> clipboardClearIfOwner(String owner) async {
    clipboard = null;
    return true;
  }

  @override
  Future<void> keychainPut(
    String account,
    Uint8List bytes,
    String policy,
  ) async => _keys[account] = Uint8List.fromList(bytes);
  @override
  Future<Uint8List> keychainGet(String account) async {
    if (cancelNextAuthentication) {
      cancelNextAuthentication = false;
      throw PlatformException(code: 'cancelled');
    }
    return Uint8List.fromList(
      _keys[account] ?? (throw PlatformException(code: 'notFound')),
    );
  }

  @override
  Future<PickedFile?> pickSaveFile(
    String suggestedName,
    List<String> allowedExtensions,
  ) async {
    final target = saveTarget;
    return target == null ? null : _picked(target);
  }

  @override
  Future<void> atomicReplace(String reference, Uint8List bytes) async {
    final dest = _refs[reference]!;
    final temp = File('${dest.path}.pending');
    await temp.writeAsBytes(bytes, flush: true);
    await temp.rename(dest.path);
  }

  @override
  Future<String?> pickNewFile(String name) async =>
      chooseExport ? 'synthetic-output' : null;

  @override
  Future<void> stageNewFile(String reference, Uint8List bytes) async {
    _preparedExport = Uint8List.fromList(bytes);
  }

  @override
  Future<void> publishNewFile(String reference) async {
    exported = _preparedExport!;
  }

  @override
  Future<void> discardNewFile(String reference) async {
    _preparedExport = null;
  }

  @override
  Future<void> keychainDelete(String account) async => _keys.remove(account);
  @override
  Future<List<String>> keychainList() async => _keys.keys.toList();
}
