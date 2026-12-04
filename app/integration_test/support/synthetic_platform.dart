// A PlatformChannel substitute for temporary synthetic files.
import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:keelune/platform/platform_channel.dart';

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
  final _grants = <String, File>{};
  Uint8List? exported;
  BiometricCapability capability = BiometricCapability.unavailable;
  String? clipboard;
  int _clipboardRevision = 0;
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
      writable: true,
      displayName: file.uri.pathSegments.last,
      directory: file.parent.path,
    );
  }

  FileIdentity _identity(File file) => FileIdentity('synthetic', file.path);

  @override
  Future<PlatformFileRead> readFile(String reference, int maxBytes) async {
    if (denyNextAccess) {
      denyNextAccess = false;
      throw PlatformException(code: 'permissionDenied');
    }
    final file = _refs[reference];
    if (file == null || !await file.exists()) {
      throw PlatformException(code: 'notFound');
    }
    final gate = beforeNextOpen;
    beforeNextOpen = null;
    if (gate != null) await gate.future;
    final stream = await file.open();
    try {
      final bytes = await stream.read(maxBytes + 1);
      if (bytes.length > maxBytes) throw PlatformException(code: 'tooLarge');
      return PlatformFileRead(bytes, identity: _identity(file), writable: true);
    } finally {
      await stream.close();
    }
  }

  @override
  Future<void> releaseReference(String reference) async =>
      _refs.remove(reference);
  @override
  Future<BiometricCapability> biometricCapability() async => capability;
  @override
  Future<String> clipboardWrite(String text, {required bool concealed}) async {
    clipboard = text;
    return (++_clipboardRevision).toString();
  }

  @override
  Future<bool> clipboardClearIfToken(String clipboardToken) async {
    if (clipboard == null || clipboardToken != _clipboardRevision.toString()) {
      return false;
    }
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
  Future<Uint8List> keychainGet(
    String account, {
    required String prompt,
  }) async {
    if (cancelNextAuthentication) {
      cancelNextAuthentication = false;
      throw PlatformException(code: 'cancelled');
    }
    return Uint8List.fromList(
      _keys[account] ?? (throw PlatformException(code: 'notFound')),
    );
  }

  @override
  Future<SaveGrant?> pickSaveFile(
    String suggestedName,
    List<String> extensions,
  ) async {
    final target = saveTarget;
    if (chooseExport) return SaveGrant('synthetic-output', suggestedName);
    if (target == null) return null;
    final token = 'test-save-${++_next}';
    _grants[token] = target;
    return SaveGrant(
      token,
      target.uri.pathSegments.last,
      directory: target.parent.path,
    );
  }

  @override
  Future<PlatformCreatedFile> writeNewFile(
    String grant,
    Uint8List bytes,
  ) async {
    if (grant == 'synthetic-output') {
      exported = Uint8List.fromList(bytes);
      return const PlatformCreatedFile(
        'synthetic-export',
        'Synthetic attachment',
      );
    }
    final file = _grants.remove(grant);
    if (file == null) throw PlatformException(code: 'invalidReference');
    if (await file.exists()) throw PlatformException(code: 'alreadyExists');
    await file.writeAsBytes(bytes, flush: true);
    final picked = _picked(file);
    return PlatformCreatedFile(
      picked.reference,
      picked.displayName,
      directory: picked.directory,
      identity: _identity(file),
    );
  }

  @override
  Future<void> discardSaveGrant(String grant) async => _grants.remove(grant);

  @override
  Future<void> keychainDelete(String account) async => _keys.remove(account);
  @override
  Future<List<String>> keychainList() async => _keys.keys.toList();
}
