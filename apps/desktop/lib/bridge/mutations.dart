import 'package:flutter/services.dart';

import '../platform/safe_write_access.dart';
import '../src/rust/api.dart' as frb;
import 'editing_state.dart';
import 'safe_save.dart';

PlatformException _invalid() =>
    PlatformException(code: 'core_1', message: '修改参数无效，请重新打开后重试');
PlatformException _revoked() =>
    PlatformException(code: 'core_4', message: '修改操作已失效，请重新解锁密码库');
const _maximum = 0x7fffffffffffffff;

String _text(Map input, String key) {
  final value = input[key];
  if (value is! String) throw _invalid();
  return value;
}

String? _optionalText(Map input, String key) {
  final value = input[key];
  if (value != null && value is! String) throw _invalid();
  return value as String?;
}

List<String> _tags(Map input) {
  final value = input['tags'];
  if (value is! List || value.any((tag) => tag is! String)) throw _invalid();
  return value.cast<String>();
}

int? _integer(Map input, String key) {
  final value = input[key];
  if (value == null) return null;
  if (value is! int || value < -_maximum - 1 || value > _maximum)
    throw _invalid();
  return value;
}

void _keys(Map input, Set<String> allowed) {
  if (input.keys.any((key) => !allowed.contains(key))) throw _invalid();
}

frb.BridgeEntryMutation _entry(Map input) {
  final kind = switch (input['kind']) {
    'copy_entry' => frb.BridgeEntryMutationKind.copy,
    'move_entry' => frb.BridgeEntryMutationKind.move,
    'add_tags' => frb.BridgeEntryMutationKind.addTags,
    'remove_tags' => frb.BridgeEntryMutationKind.removeTags,
    'trash_entry' => frb.BridgeEntryMutationKind.trash,
    'restore_entry' => frb.BridgeEntryMutationKind.restore,
    'delete_entry' => frb.BridgeEntryMutationKind.delete,
    _ => throw _invalid(),
  };
  _keys(input, {
    'kind',
    'id',
    if (input['kind'] == 'move_entry') 'group',
    if (['add_tags', 'remove_tags'].contains(input['kind'])) 'tags',
  });
  return frb.BridgeEntryMutation(
    kind: kind,
    id: _text(input, 'id'),
    targetGroup: input['kind'] == 'move_entry' ? _text(input, 'group') : null,
    tags: ['add_tags', 'remove_tags'].contains(input['kind'])
        ? _tags(input)
        : const [],
  );
}

/// Translates form commands into bounded typed endpoints. Rust owns mutation
/// validation, recovery staging, risk classification and mandatory snapshots.
/// No generic JSON or legacy business MethodChannel request is sent.
Future<Map<String, dynamic>> mutateVault(
  BridgeUnlockState session,
  Map<String, dynamic> input, {
  required SafeWriteAccess access,
  int? expectedRevision,
  required bool Function() isCurrent,
}) async {
  if (!isCurrent()) throw _revoked();
  final scope = await prepareSafeWriteScope(
    session,
    isCurrent: isCurrent,
    access: access,
  );
  final supplied = expectedRevision ?? _integer(input, 'revision');
  BigInt revision;
  if (supplied != null) {
    if (supplied < 0) throw _invalid();
    revision = BigInt.from(supplied);
  } else {
    try {
      final state = await frb.queryVaultSettings(
        hostHandle: BigInt.from(session.host),
        sessionHandle: BigInt.from(session.handle),
        epoch: BigInt.from(session.epoch),
      );
      if (state.epoch != BigInt.from(session.epoch) ||
          state.revision < BigInt.zero ||
          state.revision > BigInt.from(_maximum))
        throw _invalid();
      revision = state.revision;
    } catch (_) {
      throw PlatformException(
        code: 'mutation_unavailable',
        message: '无法确认当前密码库状态，请重新打开后重试',
      );
    }
  }
  if (!isCurrent()) throw _revoked();
  final kind = _text(input, 'kind');
  final frb.BridgeSaveState state;
  try {
    if (kind == 'batch' ||
        kind.endsWith('_entry') ||
        ['add_tags', 'remove_tags'].contains(kind)) {
      List<frb.BridgeEntryMutation> entries;
      if (kind == 'batch') {
        _keys(input, {'kind', 'operations'});
        final operations = input['operations'];
        if (operations is! List ||
            operations.isEmpty ||
            operations.length > 100 ||
            operations.any((value) => value is! Map))
          throw _invalid();
        entries = operations.map((value) => _entry(value as Map)).toList();
      } else {
        entries = [_entry(input)];
      }
      state = await frb.mutateEntries(
        request: scope.request,
        expectedRevision: revision,
        operations: entries,
        policy: scope.policy,
      );
    } else if (kind.endsWith('_group')) {
      final groupKind = switch (kind) {
        'create_group' => frb.BridgeGroupMutationKind.create,
        'rename_group' => frb.BridgeGroupMutationKind.rename,
        'move_group' => frb.BridgeGroupMutationKind.move,
        'trash_group' => frb.BridgeGroupMutationKind.trash,
        'restore_group' => frb.BridgeGroupMutationKind.restore,
        'delete_group' => frb.BridgeGroupMutationKind.delete,
        _ => throw _invalid(),
      };
      _keys(input, {
        'kind',
        if (kind != 'create_group') 'id',
        if (['create_group', 'move_group'].contains(kind)) 'parent',
        if (['create_group', 'rename_group'].contains(kind)) 'name',
        if (kind == 'rename_group') 'tags',
      });
      final mutation = frb.BridgeGroupMutation(
        kind: groupKind,
        id: kind == 'create_group' ? null : _text(input, 'id'),
        parent: _optionalText(input, 'parent'),
        name: _optionalText(input, 'name'),
        tags: input.containsKey('tags') ? _tags(input) : null,
      );
      state = await frb.mutateGroup(
        request: scope.request,
        expectedRevision: revision,
        mutation: mutation,
        policy: scope.policy,
      );
    } else if (kind == 'edit_metadata') {
      if (supplied == null) throw _invalid();
      _keys(input, {
        'kind',
        'revision',
        'name',
        'history_max_items',
        'history_max_size',
        'recycle_bin_enabled',
        'confirm_history_pruning',
      });
      for (final key in ['recycle_bin_enabled', 'confirm_history_pruning']) {
        if (input.containsKey(key) && input[key] is! bool) throw _invalid();
      }
      final mutation = frb.BridgeVaultMetadataMutation(
        name: _optionalText(input, 'name'),
        historyMaxItems: _integer(input, 'history_max_items'),
        historyMaxSize: _integer(input, 'history_max_size'),
        recycleBinEnabled: input['recycle_bin_enabled'] as bool?,
        confirmHistoryPruning: input['confirm_history_pruning'] == true,
      );
      state = await frb.mutateMetadata(
        request: scope.request,
        expectedRevision: revision,
        mutation: mutation,
        policy: scope.policy,
      );
    } else if ([
      'restore_history',
      'delete_history',
      'remove_attachment',
      'remove_field',
    ].contains(kind)) {
      _keys(input, {
        'kind',
        'id',
        'revision',
        if (['restore_history', 'delete_history'].contains(kind))
          'index'
        else
          'name',
      });
      if (supplied == null) throw _invalid();
      final index = _integer(input, 'index');
      if (['restore_history', 'delete_history'].contains(kind) &&
          (index == null || index < 0))
        throw _invalid();
      final mutation = frb.BridgeEntryContentMutation(
        kind: switch (kind) {
          'restore_history' =>
            frb.BridgeEntryContentMutationKind.restoreHistory,
          'delete_history' => frb.BridgeEntryContentMutationKind.deleteHistory,
          'remove_attachment' =>
            frb.BridgeEntryContentMutationKind.removeAttachment,
          _ => frb.BridgeEntryContentMutationKind.removeField,
        },
        id: _text(input, 'id'),
        index: index == null ? null : BigInt.from(index),
        name: ['restore_history', 'delete_history'].contains(kind)
            ? null
            : _text(input, 'name'),
      );
      state = await frb.mutateEntryContent(
        request: scope.request,
        expectedRevision: revision,
        mutation: mutation,
        policy: scope.policy,
      );
    } else if (kind == 'empty_recycle_bin') {
      _keys(input, {'kind'});
      state = await frb.emptyRecycleBin(
        request: scope.request,
        expectedRevision: revision,
        policy: scope.policy,
      );
    } else {
      throw _invalid();
    }
  } on frb.BridgeSaveError catch (error) {
    final stable = saveError(error);
    throw PlatformException(
      code: stable.code,
      message: switch (error) {
        frb.BridgeSaveError.storageUnavailable => '无法保留修改，请检查空间与权限后重试',
        frb.BridgeSaveError.conflict => '密码库状态已改变，请刷新后重试；如文件在外部更改，请先处理保存冲突',
        frb.BridgeSaveError.internal => '无法完成修改，请重新打开密码库核对',
        _ => stable.message,
      },
    );
  } on PlatformException {
    rethrow;
  } catch (_) {
    throw PlatformException(
      code: 'mutation_unconfirmed',
      message: '无法确认修改结果，请重新打开密码库核对',
    );
  }
  if (!isCurrent()) throw _revoked();
  if (state.epoch != BigInt.from(session.epoch) ||
      state.phase != frb.BridgeSavePhase.dirty ||
      state.revision != revision + BigInt.one ||
      state.revision > BigInt.from(_maximum) ||
      state.savedRevision < BigInt.zero ||
      state.savedRevision >= state.revision) {
    throw PlatformException(
      code: 'mutation_unconfirmed',
      message: '无法确认修改结果，请重新打开密码库核对',
    );
  }
  return {
    'dirty': true,
    'authorized': true,
    'revision': state.revision.toInt(),
  };
}
