import '../bridge/editing_state.dart';
import '../bridge/entry_queries.dart';
import '../bridge/entry_detail.dart';
import '../bridge/entry_field.dart';
import '../bridge/group_queries.dart';
import '../bridge/entry_page.dart';
import '../src/rust/api.dart' as core;

/// Content depends on a session capability, not an OS, channel or file URI.
abstract interface class VaultWorkspaceAccess {
  bool get active;
  Future<BridgeEntryPage> entries(int offset, {String query = '', String? group});
  Future<core.BridgeGroupPage> groups(int offset);
  Future<core.BridgeEntryDetail> detail(String id);
  Future<String> field(String id, String name, int revision);
  Future<core.BridgeVaultSettings> settings();
  Future<core.BridgeHistoryPage> history(String id, int revision, int offset);
  Future<core.BridgeHistoryDetail> historyDetail(String id, int revision, int index);
  Future<String> historyField(String id, int revision, int index, String name);
  Future<core.BridgeAttachmentPage> attachments(String id, int revision, int offset);
}

class RustVaultWorkspaceAccess implements VaultWorkspaceAccess {
  RustVaultWorkspaceAccess(this.session, this.isCurrent);
  final BridgeUnlockState session;
  final bool Function() isCurrent;
  @override bool get active => isCurrent();
  void _current() { if (!active) throw StateError('Session revoked'); }
  Future<T> _read<T>(Future<T> Function() read) async {
    _current();
    final result = await read();
    _current();
    return result;
  }
  @override Future<BridgeEntryPage> entries(int offset, {String query = '', String? group}) =>
      _read(() => readEntryPage(session, offset, query: query, group: group));
  @override Future<core.BridgeGroupPage> groups(int offset) => _read(() => readGroupPage(session, offset));
  @override Future<core.BridgeEntryDetail> detail(String id) => _read(() => readEntryDetail(session, id));
  @override Future<String> field(String id, String name, int revision) => _read(() =>
      readEntryField(session, id, name, revision, isCurrent: isCurrent));
  @override Future<core.BridgeVaultSettings> settings() => _read(() => core.queryVaultSettings(
      hostHandle: BigInt.from(session.host), sessionHandle: BigInt.from(session.handle), epoch: BigInt.from(session.epoch)));
  @override Future<core.BridgeHistoryPage> history(String id, int revision, int offset) => _read(() => core.queryEntryHistoryPage(
      hostHandle: BigInt.from(session.host), sessionHandle: BigInt.from(session.handle), epoch: BigInt.from(session.epoch),
      entryId: id, expectedRevision: BigInt.from(revision), offset: BigInt.from(offset), limit: 100));
  @override Future<core.BridgeHistoryDetail> historyDetail(String id, int revision, int index) => _read(() => core.queryHistoryDetail(
      hostHandle: BigInt.from(session.host), sessionHandle: BigInt.from(session.handle), epoch: BigInt.from(session.epoch),
      entryId: id, expectedRevision: BigInt.from(revision), index: BigInt.from(index)));
  @override Future<String> historyField(String id, int revision, int index, String name) => _read(() async {
    final value = await core.queryHistoryField(hostHandle: BigInt.from(session.host), sessionHandle: BigInt.from(session.handle), epoch: BigInt.from(session.epoch),
      entryId: id, expectedRevision: BigInt.from(revision), index: BigInt.from(index), fieldName: name);
    return value.value;
  });
  @override Future<core.BridgeAttachmentPage> attachments(String id, int revision, int offset) => _read(() => core.queryEntryAttachments(
      hostHandle: BigInt.from(session.host), sessionHandle: BigInt.from(session.handle), epoch: BigInt.from(session.epoch),
      entryId: id, expectedRevision: BigInt.from(revision), offset: BigInt.from(offset), limit: 100));
}
