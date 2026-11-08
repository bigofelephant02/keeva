import 'dart:io';

import '../bridge/directory_entry_metadata.dart';
import '../bridge/local_entry_metadata.dart';
import '../bridge/website.dart';
import '../bridge/attachments.dart';
import '../platform/content_actions.dart';
import '../bridge/totp.dart';
import '../bridge/password_generation.dart';
import '../password_generator.dart' show GeneratedPassword;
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
  bool get canManageEntryMetadata;
  Future<EntryMetadata> entryMetadata({String? record, String? toggle});
  bool get canCopy;
  bool get canOpenWebsite;
  Future<bool> openWebsite(String id, int revision);
  Future<bool> copyField(String id, String name, int revision);
  Future<EntryTotp?> totp(String id, int revision);
  Future<GeneratedPassword> generate(
    int revision,
    Map<String, dynamic> options,
  );
  Future<bool> copyGenerated(String value);
  Future<bool> copyHistoryField(
    String id,
    int revision,
    int index,
    String name,
  );
  Future<bool> copyTotp(String id, int revision);
  Future<String> previewAttachment(String id, int revision, String name);

  Future<BridgeEntryPage> entries(
    int offset, {
    String query = '',
    String? group,
    String? tag,
  });
  Future<core.BridgeGroupPage> groups(int offset);
  Future<core.BridgeEntryDetail> detail(String id);
  Future<String> field(String id, String name, int revision);
  Future<core.BridgeVaultSettings> settings();
  Future<core.BridgeHistoryPage> history(String id, int revision, int offset);
  Future<core.BridgeHistoryDetail> historyDetail(
    String id,
    int revision,
    int index,
  );
  Future<String> historyField(String id, int revision, int index, String name);
  Future<core.BridgeAttachmentPage> attachments(
    String id,
    int revision,
    int offset,
  );
}

class RustVaultWorkspaceAccess implements VaultWorkspaceAccess {
  RustVaultWorkspaceAccess(
    this.session,
    this.isCurrent, {
    this.clipboard,
    this.entryMetadataDirectory,
    this.websiteLauncher,
    this.clipboardSeconds,
  });
  final Future<String> Function()? entryMetadataDirectory;
  Future<LocalEntryMetadataRepository>? _metadataRepository;

  @override
  bool get canManageEntryMetadata => entryMetadataDirectory != null;

  Future<LocalEntryMetadataRepository> _metadata() async {
    final page = await groups(0);
    final root = page.groups.firstWhere(
      (group) => group.depth == 0 && group.parent == null,
    );
    final directory = Directory(await entryMetadataDirectory!());
    _current();
    return LocalEntryMetadataRepository(
      DirectoryEntryMetadataStore(directory, root.id, isCurrent),
    );
  }

  @override
  Future<EntryMetadata> entryMetadata({String? record, String? toggle}) async {
    _current();
    final repository = await (_metadataRepository ??= _metadata());
    return record == null && toggle == null
        ? repository.read(session, isCurrent)
        : repository.change(session, isCurrent, record: record, toggle: toggle);
  }

  final int Function()? clipboardSeconds;
  final SensitiveClipboard? clipboard;
  final EntryWebsiteLauncher? websiteLauncher;
  final BridgeUnlockState session;
  final bool Function() isCurrent;
  @override
  bool get active => isCurrent();
  @override
  bool get canCopy => clipboard != null;
  @override
  Future<bool> copyField(String id, String name, int revision) async {
    final value = await field(id, name, revision);
    _current();
    return clipboard == null
        ? false
        : clipboard!.copy(
            value,
            lifetimeSeconds: clipboardSeconds?.call() ?? 30,
          );
  }

  @override
  Future<EntryTotp?> totp(String id, int revision) =>
      _read(() => readEntryTotp(session, id, revision, isCurrent: isCurrent));
  @override
  Future<GeneratedPassword> generate(
    int revision,
    Map<String, dynamic> options,
  ) => _read(
    () =>
        generateDraftPassword(session, revision, options, isCurrent: isCurrent),
  );
  @override
  Future<bool> copyGenerated(String value) async {
    _current();
    return clipboard == null
        ? false
        : clipboard!.copy(
            value,
            lifetimeSeconds: clipboardSeconds?.call() ?? 30,
          );
  }

  @override
  Future<bool> copyHistoryField(
    String id,
    int revision,
    int index,
    String name,
  ) async {
    final value = await historyField(id, revision, index, name);
    _current();
    return clipboard == null
        ? false
        : clipboard!.copy(
            value,
            lifetimeSeconds: clipboardSeconds?.call() ?? 30,
          );
  }

  @override
  Future<bool> copyTotp(String id, int revision) async {
    final value = await totp(id, revision);
    _current();
    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    if (value == null || !value.validAt(now) || clipboard == null) return false;
    return clipboard!.copy(
      value.code,
      lifetimeSeconds: value
          .remainingAt(now)
          .clamp(1, clipboardSeconds?.call() ?? 30),
    );
  }

  @override
  Future<String> previewAttachment(String id, int revision, String name) =>
      _read(
        () => previewEntryAttachmentText(
          session,
          id,
          revision,
          name,
          isCurrent: isCurrent,
        ),
      );
  @override
  bool get canOpenWebsite => websiteLauncher != null;
  @override
  Future<bool> openWebsite(String id, int revision) async {
    final ticket = await prepareWebsite(
      session,
      id,
      revision,
      isCurrent: isCurrent,
    );
    _current();
    return websiteLauncher == null
        ? false
        : websiteLauncher!.open(
            host: session.host,
            handle: session.handle,
            epoch: session.epoch,
            ticket: ticket,
          );
  }

  void _current() {
    if (!active) throw StateError('Session revoked');
  }

  Future<T> _read<T>(Future<T> Function() read) async {
    _current();
    final result = await read();
    _current();
    return result;
  }

  @override
  Future<BridgeEntryPage> entries(
    int offset, {
    String query = '',
    String? group,
    String? tag,
  }) => _read(() => readEntryPage(session, offset, query: query, group: group, tag: tag));
  @override
  Future<core.BridgeGroupPage> groups(int offset) =>
      _read(() => readGroupPage(session, offset));
  @override
  Future<core.BridgeEntryDetail> detail(String id) =>
      _read(() => readEntryDetail(session, id));
  @override
  Future<String> field(String id, String name, int revision) => _read(
    () => readEntryField(session, id, name, revision, isCurrent: isCurrent),
  );
  @override
  Future<core.BridgeVaultSettings> settings() => _read(
    () => core.queryVaultSettings(
      hostHandle: BigInt.from(session.host),
      sessionHandle: BigInt.from(session.handle),
      epoch: BigInt.from(session.epoch),
    ),
  );
  @override
  Future<core.BridgeHistoryPage> history(String id, int revision, int offset) =>
      _read(
        () => core.queryEntryHistoryPage(
          hostHandle: BigInt.from(session.host),
          sessionHandle: BigInt.from(session.handle),
          epoch: BigInt.from(session.epoch),
          entryId: id,
          expectedRevision: BigInt.from(revision),
          offset: BigInt.from(offset),
          limit: 100,
        ),
      );
  @override
  Future<core.BridgeHistoryDetail> historyDetail(
    String id,
    int revision,
    int index,
  ) => _read(
    () => core.queryHistoryDetail(
      hostHandle: BigInt.from(session.host),
      sessionHandle: BigInt.from(session.handle),
      epoch: BigInt.from(session.epoch),
      entryId: id,
      expectedRevision: BigInt.from(revision),
      index: BigInt.from(index),
    ),
  );
  @override
  Future<String> historyField(
    String id,
    int revision,
    int index,
    String name,
  ) => _read(() async {
    final value = await core.queryHistoryField(
      hostHandle: BigInt.from(session.host),
      sessionHandle: BigInt.from(session.handle),
      epoch: BigInt.from(session.epoch),
      entryId: id,
      expectedRevision: BigInt.from(revision),
      index: BigInt.from(index),
      fieldName: name,
    );
    return value.value;
  });
  @override
  Future<core.BridgeAttachmentPage> attachments(
    String id,
    int revision,
    int offset,
  ) => _read(
    () => core.queryEntryAttachments(
      hostHandle: BigInt.from(session.host),
      sessionHandle: BigInt.from(session.handle),
      epoch: BigInt.from(session.epoch),
      entryId: id,
      expectedRevision: BigInt.from(revision),
      offset: BigInt.from(offset),
      limit: 100,
    ),
  );
}
