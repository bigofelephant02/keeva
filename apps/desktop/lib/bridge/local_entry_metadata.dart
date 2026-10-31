import 'dart:convert';

import 'package:flutter/services.dart';

import 'editing_state.dart';

PlatformException _stale() =>
    PlatformException(code: 'metadata_stale', message: '操作已失效，请重新选择密码库');
PlatformException _invalid() =>
    PlatformException(code: 'metadata_invalid', message: '无法读取本地条目偏好，请重试');

class EntryMetadata {
  EntryMetadata(this.version, this.favorites, this.recent);
  final int version;
  final List<String> favorites, recent;
  static bool validID(String id) =>
      id.isNotEmpty && !id.contains('\u0000') && utf8.encode(id).length <= 64;
  static EntryMetadata parse(Object? value) {
    if (value is! Map ||
        value['version'] is! int ||
        (value['version'] as int) < 0 ||
        (value['version'] as int) > 0x7fffffffffffffff ||
        value['favorites'] is! List ||
        value['recent'] is! List ||
        !(value['favorites'] as List).every((e) => e is String) ||
        !(value['recent'] as List).every((e) => e is String))
      throw _invalid();
    List<String> clean(String key, int limit) => List.unmodifiable(
      (value[key] as List).cast<String>().where(validID).toSet().take(limit),
    );
    return EntryMetadata(
      value['version'] as int,
      clean('favorites', 4096),
      clean('recent', 50),
    );
  }
}

abstract class EntryMetadataStore {
  Future<Object?> read(BridgeUnlockState session);
  Future<Object?> write(BridgeUnlockState session, EntryMetadata value);
}

class PlatformEntryMetadataStore implements EntryMetadataStore {
  const PlatformEntryMetadataStore(this.channel);
  final MethodChannel channel;
  Map<String, Object> identity(BridgeUnlockState s) => {
    'host': s.host,
    'handle': s.handle,
    'epoch': s.epoch,
    'selection': s.selection,
  };
  @override
  Future<Object?> read(BridgeUnlockState s) =>
      channel.invokeMethod('entryMetadata', identity(s));
  @override
  Future<Object?> write(BridgeUnlockState s, EntryMetadata value) =>
      channel.invokeMethod('compareAndSetEntryMetadata', {
        ...identity(s),
        'version': value.version,
        'favorites': value.favorites,
        'recent': value.recent,
      });
}

class LocalEntryMetadataRepository {
  LocalEntryMetadataRepository(this.store);
  final EntryMetadataStore store;
  Future<void> _tail = Future.value();
  Future<T> _serial<T>(Future<T> Function() action) {
    final result = _tail.then((_) => action());
    _tail = result.then<void>((_) {}, onError: (Object _, StackTrace __) {});
    return result;
  }

  Future<EntryMetadata> read(
    BridgeUnlockState session,
    bool Function() isCurrent,
  ) => _serial(() async {
    if (!isCurrent()) throw _stale();
    final value = EntryMetadata.parse(await store.read(session));
    if (!isCurrent()) throw _stale();
    return value;
  });
  Future<EntryMetadata> change(
    BridgeUnlockState session,
    bool Function() isCurrent, {
    List<String>? favoriteIDs,
    bool? favorited,
    String? toggle,
    String? record,
  }) => _serial(() async {
    final ids = List<String>.unmodifiable(
      favoriteIDs ?? (toggle == null ? [] : [toggle]),
    );
    if ((ids.isNotEmpty &&
            (ids.length > 100 ||
                ids.toSet().length != ids.length ||
                ids.any((e) => !EntryMetadata.validID(e)))) ||
        (favoriteIDs != null && ids.isEmpty) ||
        (record != null && !EntryMetadata.validID(record)))
      throw _invalid();
    bool? desired = favorited;
    for (var attempt = 0; attempt < 3; attempt++) {
      if (!isCurrent()) throw _stale();
      final current = EntryMetadata.parse(await store.read(session));
      if (!isCurrent()) throw _stale();
      if (toggle != null) desired ??= !current.favorites.contains(toggle);
      final favorites = current.favorites.toList(),
          recent = current.recent.toList();
      if (desired != null) {
        if (desired) {
          for (final id in ids) {
            if (!favorites.contains(id)) favorites.add(id);
          }
        } else {
          favorites.removeWhere(ids.contains);
        }
      }
      if (favorites.length > 4096)
        throw PlatformException(code: 'metadata_limit', message: '收藏条目已达当前上限');
      if (record != null) {
        recent.remove(record);
        recent.insert(0, record);
      }
      final next = EntryMetadata(
        current.version,
        favorites,
        recent.take(50).toList(),
      );
      if (!isCurrent()) throw _stale();
      try {
        final saved = EntryMetadata.parse(await store.write(session, next));
        if (!isCurrent()) throw _stale();
        if (saved.version != current.version + 1 ||
            jsonEncode(saved.favorites) != jsonEncode(next.favorites) ||
            jsonEncode(saved.recent) != jsonEncode(next.recent))
          throw _invalid();
        return saved;
      } on PlatformException catch (e) {
        // Only an explicit failed CAS is safe to replay; ambiguous failures aren't.
        if (e.code != 'metadata_conflict' || attempt == 2) rethrow;
      }
    }
    throw _invalid();
  });
}
