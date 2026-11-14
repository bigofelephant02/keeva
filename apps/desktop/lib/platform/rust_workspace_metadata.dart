import 'package:flutter/services.dart';

import '../application/vault_navigation_location.dart';
import '../bridge/editing_state.dart';
import '../bridge/local_entry_metadata.dart';
import '../src/rust/api.dart' as core;
import 'vault_navigation_store.dart';
import 'contracts.dart' show PlatformFailure;

/// Translates workspace commands and supplies read-only legacy snapshots.
class RustWorkspaceMetadata
    implements EntryMetadataStore, VaultNavigationStore {
  RustWorkspaceMetadata(this.directory, {this.legacy});

  final Future<String> Function() directory;
  final MethodChannel? legacy;
  Future<void> _favoriteCommands = Future.value();

  core.BridgeMetadataScope _scope(BridgeUnlockState session) =>
      core.BridgeMetadataScope(
        host: BigInt.from(session.host),
        session: BigInt.from(session.handle),
        epoch: BigInt.from(session.epoch),
      );

  Future<Object?> _readLegacy(String method, BridgeUnlockState session) =>
      legacy?.invokeMethod<Object>(method, {
        'host': session.host,
        'handle': session.handle,
        'epoch': session.epoch,
        'selection': session.selection,
      }) ??
      Future.value();

  Future<T> _call<T>(
    Future<T> Function() action, {
    required String feature,
  }) async {
    try {
      return await action();
    } on PlatformFailure catch (error) {
      throw PlatformException(code: error.code, message: error.message);
    } on core.BridgeReadError catch (error) {
      final stale =
          error == core.BridgeReadError.staleEpoch ||
          error == core.BridgeReadError.locked ||
          error == core.BridgeReadError.invalidHandle;
      throw PlatformException(
        code: stale ? 'metadata_stale' : 'metadata_unavailable',
        message: stale
            ? '操作已失效，请重新解锁密码库。'
            : error == core.BridgeReadError.resourceLimit && feature == '收藏'
            ? '收藏条目已达当前上限。'
            : '暂时无法更新$feature，请重试。',
      );
    }
  }

  Future<EntryMetadata> _favorites(
    BridgeUnlockState session, [
    String? toggle,
  ]) {
    final request = _favoriteCommands.then(
      (_) => _call(() async {
        final path = await directory(), scope = _scope(session);
        var result = await core.workspaceFavorites(
          directory: path,
          scope: scope,
          toggle: toggle,
        );
        if (result == null) {
          final raw = await _readLegacy('entryMetadata', session);
          if (raw != null &&
              (raw is! Map ||
                  raw['version'] is! int ||
                  raw['favorites'] is! List ||
                  !(raw['favorites'] as List).every((id) => id is String))) {
            throw PlatformException(
              code: 'metadata_invalid',
              message: '无法读取旧收藏记录。',
            );
          }
          final map = raw as Map?;
          result = await core.workspaceFavorites(
            directory: path,
            scope: scope,
            toggle: toggle,
            legacy: core.BridgeFavoriteState(
              version: BigInt.from(map?['version'] as int? ?? 0),
              favorites:
                  (map?['favorites'] as List?)?.cast<String>() ?? const [],
            ),
          );
        }
        if (result == null)
          throw PlatformException(code: 'metadata_unavailable');
        return EntryMetadata(
          result.version.toInt(),
          List.unmodifiable(result.favorites),
        );
      }, feature: '收藏'),
    );
    _favoriteCommands = request.then<void>(
      (_) {},
      onError: (Object _, StackTrace __) {},
    );
    return request;
  }

  @override
  Future<EntryMetadata> read(BridgeUnlockState session) => _favorites(session);

  @override
  Future<EntryMetadata> toggle(BridgeUnlockState session, String id) =>
      _favorites(session, id);

  core.BridgeNavigationLocation _location(VaultNavigationLocation location) =>
      core.BridgeNavigationLocation(
        section: location.section.name,
        group: location.group,
      );

  @override
  Future<VaultNavigationLocation?> readLocation(BridgeUnlockState session) =>
      _call(() async {
        final path = await directory(), scope = _scope(session);
        var value = await core.workspaceNavigation(
          directory: path,
          scope: scope,
        );
        if (value == null && legacy != null) {
          final raw = await _readLegacy('navigationLocation', session);
          if (raw is Map &&
              raw['section'] is String &&
              (raw['group'] == null || raw['group'] is String)) {
            value = await core.workspaceNavigation(
              directory: path,
              scope: scope,
              legacy: core.BridgeNavigationLocation(
                section: raw['section'] as String,
                group: raw['group'] as String?,
              ),
            );
          }
        }
        return value == null
            ? null
            : VaultNavigationLocation.parse({
                'section': value.section,
                'group': value.group,
              });
      }, feature: '浏览位置');

  @override
  Future<void> writeLocation(
    BridgeUnlockState session,
    VaultNavigationLocation location,
  ) => _call(() async {
    await core.workspaceNavigation(
      directory: await directory(),
      scope: _scope(session),
      next: _location(location),
    );
  }, feature: '浏览位置');
}
