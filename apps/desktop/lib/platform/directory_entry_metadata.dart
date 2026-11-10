import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';

import '../application/vault_navigation_location.dart';
import '../bridge/editing_state.dart';
import '../bridge/local_entry_metadata.dart';

abstract interface class DocumentEntryMetadataStore implements EntryMetadataStore {
  Future<VaultNavigationLocation?> readNavigation();
  Future<void> writeNavigation(VaultNavigationLocation location);
}

abstract interface class DocumentEntryMetadataAccess {
  Future<DocumentEntryMetadataStore> open(
    String vaultId,
    bool Function() isCurrent,
  );
  Future<void> writeNavigation(
    Future<DocumentEntryMetadataStore> Function() open,
    VaultNavigationLocation location,
  );
  Future<void> clearNavigation();
}

class DirectoryEntryMetadataAccess implements DocumentEntryMetadataAccess {
  DirectoryEntryMetadataAccess(this.directoryPath);

  final Future<String> Function() directoryPath;
  Future<void> _navigationWrites = Future.value();

  Future<void> _serializeNavigation(Future<void> Function() action) {
    final result = _navigationWrites.then((_) => action());
    _navigationWrites = result.then<void>((_) {}, onError: (Object _, StackTrace __) {});
    return result;
  }

  @override
  Future<void> writeNavigation(
    Future<DocumentEntryMetadataStore> Function() open,
    VaultNavigationLocation location,
  ) => _serializeNavigation(() async {
    await (await open()).writeNavigation(location);
  });

  @override
  Future<void> clearNavigation() => _serializeNavigation(() async {
    final directory = Directory(await directoryPath());
    try {
      if (!await directory.exists()) return;
      final recordName = RegExp(
        r'^[a-fA-F0-9]{8}(-[a-fA-F0-9]{4}){3}-[a-fA-F0-9]{12}\.navigation\.json$',
      );
      await for (final entry in directory.list(followLinks: false)) {
        if (entry is File && recordName.hasMatch(entry.uri.pathSegments.last)) {
          await entry.delete();
        }
      }
    } on FileSystemException {
      throw PlatformException(
        code: 'navigation_unavailable',
        message: '无法清除上次浏览位置，请重试。',
      );
    }
  });

  @override
  Future<DocumentEntryMetadataStore> open(
    String vaultId,
    bool Function() isCurrent,
  ) async {
    final directory = Directory(await directoryPath());
    if (!isCurrent()) throw PlatformException(code: 'metadata_stale');
    return DirectoryEntryMetadataStore(directory, vaultId, isCurrent);
  }
}

/// Local presentation metadata. The directory is supplied by the host and the
/// vault key is the root UUID obtained from the authorized Rust session.
class DirectoryEntryMetadataStore implements DocumentEntryMetadataStore {
  DirectoryEntryMetadataStore(this.directory, this.vaultId, this.isCurrent);

  final Directory directory;
  final String vaultId;
  final bool Function() isCurrent;
  static const _maxBytes = 512 * 1024;

  void _checkCurrent() {
    if (!isCurrent()) throw PlatformException(code: 'metadata_stale');
  }

  Future<T> _locked<T>(Future<T> Function(File) action, {bool navigation = false}) async {
    _checkCurrent();
    if (!RegExp(r'^[a-fA-F0-9]{8}(-[a-fA-F0-9]{4}){3}-[a-fA-F0-9]{12}$')
        .hasMatch(vaultId)) {
      throw PlatformException(code: 'metadata_invalid');
    }
    try {
      await directory.create(recursive: true);
      final prefix = '${directory.path}/$vaultId';
      final lock = await File('$prefix.lock').open(mode: FileMode.append);
      try {
        await lock.lock(FileLock.exclusive);
        _checkCurrent();
        return await action(File(navigation ? '$prefix.navigation.json' : '$prefix.json'));
      } finally {
        await lock.close();
      }
    } on FileSystemException {
      throw PlatformException(
        code: 'metadata_unavailable',
        message: '无法更新本地条目偏好，请重试',
      );
    }
  }

  Future<Object?> _read(File file) async {
    if (!await file.exists()) {
      return {'version': 0, 'favorites': <String>[]};
    }
    return _readJson(file, maxBytes: _maxBytes, invalidCode: 'metadata_invalid');
  }

  Future<Object?> _readJson(File file, {
    required int maxBytes,
    required String invalidCode,
  }) async {
    if (await file.length() > maxBytes) {
      throw PlatformException(code: invalidCode);
    }
    try {
      return jsonDecode(await file.readAsString());
    } on FormatException {
      throw PlatformException(code: invalidCode);
    }
  }

  @override
  Future<Object?> read(BridgeUnlockState session) => _locked(_read);

  @override
  Future<Object?> write(BridgeUnlockState session, EntryMetadata value) =>
      _locked((file) async {
        final current = EntryMetadata.parse(await _read(file));
        if (current.version != value.version) {
          throw PlatformException(code: 'metadata_conflict');
        }
        if (value.version == 0x7fffffffffffffff) {
          throw PlatformException(code: 'metadata_invalid');
        }
        final next = {
          'version': value.version + 1,
          'favorites': value.favorites,
        };
        final payload = utf8.encode(jsonEncode(next));
        if (payload.length > _maxBytes) {
          throw PlatformException(code: 'metadata_invalid');
        }
        await _replace(file, payload);
        return next;
      });

  @override
  Future<VaultNavigationLocation?> readNavigation() => _locked((file) async {
    if (!await file.exists()) return null;
    final raw = await _readJson(file, maxBytes: 1024, invalidCode: 'navigation_invalid');
    final location = VaultNavigationLocation.parse(raw);
    if (location == null) throw PlatformException(code: 'navigation_invalid');
    return location;
  }, navigation: true);

  @override
  Future<void> writeNavigation(VaultNavigationLocation location) => _locked(
    (file) => _replace(file, utf8.encode(jsonEncode(location.toMap()))),
    navigation: true,
  );

  Future<void> _replace(File file, List<int> payload) async {
    final scratch = await directory.createTemp('.entry-metadata-');
    try {
      final candidate = File('${scratch.path}/candidate');
      await candidate.writeAsBytes(payload, flush: true);
      _checkCurrent();
      candidate.renameSync(file.path);
    } finally {
      try {
        await scratch.delete(recursive: true);
      } on FileSystemException {
        // The committed record is authoritative even if cleanup fails.
      }
    }
  }
}
