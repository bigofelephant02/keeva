import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:keeplune/main.dart' show coreChannel;
import 'package:keeplune/src/rust/api.dart' as frb;
import 'package:keeplune/src/rust/frb_generated.dart';

/// Synthetic typed transport for Widget tests only; never bundled with the app.
class SyntheticRustApi implements RustLibApi {
  @override
  Future<frb.BridgeHostState> crateApiHostStateTyped({
    required BigInt hostHandle,
  }) async {
    String? raw;
    try {
      raw = await coreChannel.invokeMethod<String>('snapshot');
    } on PlatformException catch (error) {
      if (error.code == 'synthetic_host_locked')
        throw frb.BridgeReadError.locked;
      throw frb.BridgeReadError.internal;
    }
    final state = raw == null ? null : jsonDecode(raw) as Map;
    return frb.BridgeHostState(
      generation: BigInt.from((state?['generation'] as int?) ?? 0),
      sessions: [
        for (final session
            in (state?['sessions'] as List? ??
                [
                  {'handle': 1, 'epoch': 1, 'unlocked': true},
                ]))
          frb.BridgeHostSession(
            handle: BigInt.from(session['handle'] as int),
            epoch: BigInt.from(session['epoch'] as int),
            unlocked: session['unlocked'] as bool,
          ),
      ],
    );
  }

  @override
  Future<frb.BridgeEntryPage> crateApiQueryEntryPage({
    required BigInt hostHandle,
    required BigInt sessionHandle,
    required BigInt epoch,
    required BigInt offset,
    required frb.BridgeEntryQuery query,
  }) async {
    String? raw;
    try {
      raw = await coreChannel.invokeMethod<String>(
        switch (query.kind) {
          frb.BridgeEntryQueryKind.all => 'page',
          frb.BridgeEntryQueryKind.search => 'search',
          frb.BridgeEntryQueryKind.group => 'groupPage',
          frb.BridgeEntryQueryKind.tag => 'tagPage',
        },
        {
          'host': hostHandle.toInt(),
          'handle': sessionHandle.toInt(),
          'epoch': epoch.toInt(),
          'offset': offset.toInt(),
          'query': query.kind == frb.BridgeEntryQueryKind.search
              ? query.value
              : '',
          if (query.kind == frb.BridgeEntryQueryKind.group)
            'group': query.value,
          if (query.kind == frb.BridgeEntryQueryKind.tag) 'tag': query.value,
        },
      );
    } on PlatformException catch (error) {
      if (error.code == 'synthetic_page_transport')
        throw StateError('synthetic transport failure');
      if (error.code == 'synthetic_page_locked')
        throw frb.BridgeReadError.locked;
      throw frb.BridgeReadError.internal;
    }
    final state = raw == null ? null : jsonDecode(raw) as Map;
    return frb.BridgeEntryPage(
      epoch: BigInt.from((state?['epoch'] as int?) ?? epoch.toInt()),
      revision: BigInt.from((state?['revision'] as int?) ?? 0),
      offset: offset,
      total: BigInt.from((state?['total'] as int?) ?? 0),
      entries: [
        for (final entry in state?['entries'] as List? ?? [])
          frb.BridgeEntrySummary(
            id: entry['id'] as String,
            title: entry['title'] as String?,
            username: entry['username'] as String?,
          ),
      ],
    );
  }

  @override
  Future<frb.BridgeGroupPage> crateApiQueryGroupPage({
    required BigInt hostHandle,
    required BigInt sessionHandle,
    required BigInt epoch,
    required BigInt offset,
  }) async {
    String? raw;
    try {
      raw = await coreChannel.invokeMethod<String>('groups', {
        'host': hostHandle.toInt(),
        'handle': sessionHandle.toInt(),
        'epoch': epoch.toInt(),
        'offset': offset.toInt(),
      });
    } on PlatformException catch (error) {
      if (error.code == 'synthetic_group_transport')
        throw StateError('synthetic transport');
      if (error.code == 'synthetic_group_locked')
        throw frb.BridgeReadError.locked;
      throw frb.BridgeReadError.internal;
    }
    final state = raw == null ? null : jsonDecode(raw) as Map;
    return frb.BridgeGroupPage(
      epoch: BigInt.from((state?['epoch'] as int?) ?? epoch.toInt()),
      revision: BigInt.from((state?['revision'] as int?) ?? 0),
      offset: offset,
      total: BigInt.from((state?['total'] as int?) ?? 0),
      groups: [
        for (final group in state?['groups'] as List? ?? [])
          frb.BridgeGroupSummary(
            id: group['id'] as String,
            parent: group['parent'] as String?,
            name: (group['name'] as String?) ?? '',
            path: (group['path'] as String?) ?? '',
            tags: (group['tags'] as List? ?? []).cast<String>(),
            depth: (group['depth'] as int?) ?? 0,
            hasChildren:
                (group['has_children'] as bool?) ??
                (state!['groups'] as List).any(
                  (candidate) => candidate['parent'] == group['id'],
                ),
            entries: BigInt.from((group['entries'] as int?) ?? 0),
            recycleBin: (group['recycle_bin'] as bool?) ?? false,
            recycled: (group['recycled'] as bool?) ?? false,
          ),
      ],
    );
  }

  @override
  Future<frb.BridgeEntryDetail> crateApiQueryEntryDetail({
    required BigInt hostHandle,
    required BigInt sessionHandle,
    required BigInt epoch,
    required String entryId,
  }) async {
    String? encoded;
    try {
      encoded = await coreChannel.invokeMethod<String>('detail', {
        'host': hostHandle.toInt(),
        'handle': sessionHandle.toInt(),
        'epoch': epoch.toInt(),
        'id': entryId,
      });
    } on PlatformException catch (error) {
      final matches = frb.BridgeReadError.values.where(
        (value) => value.name == error.code,
      );
      throw matches.isEmpty ? frb.BridgeReadError.internal : matches.first;
    }
    if (encoded == null) throw frb.BridgeReadError.internal;
    final raw = jsonDecode(encoded) as Map;
    if (raw['synthetic_transport_failure'] == true) {
      throw StateError('synthetic private diagnostic');
    }
    final location = raw['location'] as Map?, icon = raw['icon'] as Map?;
    return frb.BridgeEntryDetail(
      epoch: BigInt.from(raw['epoch'] as int),
      revision: BigInt.from((raw['revision'] as int?) ?? 0),
      id: (raw['id'] as String?) ?? entryId,
      fields: [
        for (final field in raw['fields'] as List)
          frb.BridgeEntryField(
            name: field['name'] as String,
            protected: field['protected'] as bool,
            empty: (field['empty'] as bool?) ?? false,
          ),
      ],
      tags: (raw['tags'] as List? ?? []).cast<String>(),
      inheritedTags:
          ((raw['inherited_tags'] ?? raw['inheritedTags']) as List? ?? [])
              .cast<String>(),
      location: location == null || location['group'] == null
          ? null
          : frb.BridgeEntryLocation(
              group: location['group'] as String,
              name: (location['name'] as String?) ?? '',
              recycled: location['recycled'] == true,
            ),
      icon: icon == null
          ? null
          : frb.BridgeEntryIcon(
              kind: icon['kind'] == 'custom_png'
                  ? frb.BridgeEntryIconKind.customPng
                  : frb.BridgeEntryIconKind.builtIn,
              index: icon['index'] as int?,
              base64: icon['base64'] as String?,
            ),
    );
  }

  @override
  Future<frb.BridgeVaultSettings> crateApiQueryVaultSettings({
    required BigInt hostHandle,
    required BigInt sessionHandle,
    required BigInt epoch,
  }) async {
    Map<String, dynamic>? raw;
    try {
      raw = await coreChannel.invokeMapMethod<String, dynamic>(
        'syntheticVaultSettings',
        {
          'host': hostHandle.toInt(),
          'handle': sessionHandle.toInt(),
          'epoch': epoch.toInt(),
        },
      );
    } on PlatformException catch (error) {
      final matches = frb.BridgeReadError.values.where(
        (value) => value.name == error.code,
      );
      throw matches.isEmpty ? frb.BridgeReadError.internal : matches.first;
    }
    if (raw == null) throw frb.BridgeReadError.internal;
    if (raw['synthetic_transport_failure'] == 'platform') {
      throw PlatformException(
        code: 'transport',
        message: 'synthetic private diagnostic',
      );
    }
    if (raw['synthetic_transport_failure'] == 'state') {
      throw StateError('synthetic private diagnostic');
    }
    return frb.BridgeVaultSettings(
      epoch: BigInt.from(raw['epoch'] as int),
      revision: BigInt.from(raw['revision'] as int),
      name: raw['name'] as String?,
      historyMaxItems: raw['history_max_items'] as int?,
      historyMaxSize: raw['history_max_size'] as int?,
      recycleBinEnabled: raw['recycle_bin_enabled'] as bool?,
      recycleBinGroup: raw['recycle_bin_group'] as String?,
    );
  }

  @override
  Future<frb.BridgeSaveState> crateApiSafeSave({
    required frb.BridgeSafeSaveRequest request,
    required frb.BridgeSafeSavePolicy policy,
  }) async {
    if (request.hostHandle != BigInt.from(2) ||
        request.writer != BigInt.from(17) ||
        request.sessionHandle != BigInt.one ||
        request.epoch != BigInt.one ||
        request.registration != BigInt.from(23))
      throw frb.BridgeSaveError.invalidArgument;
    Map<String, dynamic>? raw;
    try {
      // Test-only transport to existing synthetic save counters/fault injection.
      raw = await coreChannel.invokeMapMethod<String, dynamic>('save', {
        'handle': request.sessionHandle.toInt(),
        'epoch': request.epoch.toInt(),
      });
    } on PlatformException catch (error) {
      throw switch (error.code) {
        'core_1' => frb.BridgeSaveError.invalidArgument,
        'core_2' => frb.BridgeSaveError.invalidHandle,
        'core_3' => frb.BridgeSaveError.locked,
        'core_4' => frb.BridgeSaveError.staleEpoch,
        'core_7' => frb.BridgeSaveError.unsupportedFormat,
        'core_9' => frb.BridgeSaveError.resourceLimit,
        'core_10' => frb.BridgeSaveError.conflict,
        'core_11' => frb.BridgeSaveError.notFound,
        'storage' || 'core_13' => frb.BridgeSaveError.storageUnavailable,
        'core_14' => frb.BridgeSaveError.recoveryRequired,
        'core_15' => frb.BridgeSaveError.commitUncertain,
        'backup' => frb.BridgeSaveError.backupFailed,
        _ => frb.BridgeSaveError.internal,
      };
    }
    final revision = BigInt.from((raw?['revision'] as int?) ?? 0);
    return frb.BridgeSaveState(
      epoch: request.epoch,
      revision: revision,
      savedRevision: revision,
      phase: raw?['dirty'] == false
          ? frb.BridgeSavePhase.clean
          : frb.BridgeSavePhase.dirty,
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError(
    'No synthetic FRB implementation for this query',
  );
}

Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  RustLib.initMock(api: SyntheticRustApi());
  await testMain();
}
