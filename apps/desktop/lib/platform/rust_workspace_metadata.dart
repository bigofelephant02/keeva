import 'dart:convert';

import 'package:flutter/services.dart';

import '../application/entry_order.dart';
import '../application/vault_navigation_location.dart';
import '../bridge/editing_state.dart';
import '../bridge/entry_page.dart';
import '../bridge/entry_queries.dart';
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
      final stale = error == core.BridgeReadError.staleEpoch ||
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

  Future<T> _withLegacy<T>(
    String method,
    BridgeUnlockState session,
    Future<T> Function(Future<String?> Function()) execute,
  ) async {
    Object? failure;
    StackTrace? trace;
    try {
      return await execute(() async {
        try {
          return jsonEncode(await _readLegacy(method, session));
        } catch (error, stack) {
          failure = error;
          trace = stack;
          return null;
        }
      });
    } on core.BridgeReadError catch (error) {
      if (error == core.BridgeReadError.storageUnavailable && failure != null) {
        Error.throwWithStackTrace(failure!, trace!);
      }
      rethrow;
    }
  }

  Future<EntryMetadata> _favorites(BridgeUnlockState session,
          [String? toggle]) =>
      _call(
          () => _withLegacy('entryMetadata', session, (readLegacy) async {
                final result = await core.workspaceFavorites(
                  directory: await directory(),
                  scope: _scope(session),
                  legacy: readLegacy,
                  toggle: toggle,
                );
                return EntryMetadata(result.version.toInt(),
                    List.unmodifiable(result.favorites));
              }),
          feature: '收藏');

  @override
  Future<EntryMetadata> read(BridgeUnlockState session) => _favorites(session);

  @override
  Future<EntryMetadata> toggle(BridgeUnlockState session, String id) =>
      _favorites(session, id);

  @override
  Future<BridgeEntryPage> favoriteEntries(
    BridgeUnlockState session,
    int offset, {
    required String query,
    required EntryOrder order,
    required bool descending,
  }) => readEntryProjection(session, offset, () => _withLegacy(
    'entryMetadata',
    session,
    (readLegacy) async => core.queryFavoriteEntryPage(
      directory: await directory(),
      scope: _scope(session),
      legacy: readLegacy,
      offset: BigInt.from(offset),
      search: query,
      order: entryOrderToCore(order),
      descending: descending,
    ),
  ));

  core.BridgeNavigationLocation _location(VaultNavigationLocation location) =>
      core.BridgeNavigationLocation(
        section: location.section.name,
        group: location.group,
      );

  VaultNavigationLocation _fromCore(core.BridgeNavigationLocation value) =>
      VaultNavigationLocation(
        VaultNavigationSection.values.byName(value.section),
        group: value.group,
      );

  @override
  Future<VaultNavigationLocation?> restoreLocation(
    BridgeUnlockState session,
    Future<bool> Function(VaultNavigationLocation) prepare,
  ) =>
      _call(() => _withLegacy('navigationLocation', session, (readLegacy) async {
        Object? prepareError;
        StackTrace? prepareTrace;
        try {
          final value = await core.restoreWorkspaceNavigation(
            directory: await directory(),
            scope: _scope(session),
            legacy: readLegacy,
            prepare: (raw) async {
              try {
                return await prepare(_fromCore(raw));
              } catch (error, trace) {
                prepareError = error;
                prepareTrace = trace;
                return null;
              }
            },
          );
          return value == null ? null : _fromCore(value);
        } on core.BridgeReadError catch (error) {
          if (error == core.BridgeReadError.storageUnavailable && prepareError != null) {
            Error.throwWithStackTrace(prepareError!, prepareTrace!);
          }
          rethrow;
        }
      }), feature: '浏览位置');

  @override
  Future<void> writeLocation(
    BridgeUnlockState session,
    VaultNavigationLocation location,
  ) =>
      _call(() async {
        final intent = core.prepareWorkspaceNavigation(
          scope: _scope(session),
          next: _location(location),
        );
        try {
          await core.updateWorkspaceNavigation(
            directory: await directory(),
            intent: intent,
          );
        } finally {
          intent.dispose();
        }
      }, feature: '浏览位置');
}
