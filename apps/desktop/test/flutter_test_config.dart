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
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError(
    'No synthetic FRB implementation for this query',
  );
}

Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  RustLib.initMock(api: SyntheticRustApi());
  await testMain();
}
