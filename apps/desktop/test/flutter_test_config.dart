import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:keeplune/src/rust/api.dart' as frb;
import 'package:keeplune/src/rust/frb_generated.dart';
import 'synthetic_macos_host.dart';

/// Synthetic typed transport for Widget tests only; never bundled with the app.
frb.BridgeRecycleOrigin? _recycleOrigin(Object? value) => value is Map
    ? frb.BridgeRecycleOrigin(
        path: value['path'] as String?,
        available: value['available'] == true,
      )
    : null;

class SyntheticRustApi implements RustLibApi {
  @override
  void crateApiAdoptVaultSource({
    required BigInt candidateHost,
    required BigInt candidateSource,
    BigInt? previousHost,
  }) {}

  @override
  bool crateApiClipboardAcceptsTextBytes({required int bytes}) => bytes <= 8192;

  @override
  int crateApiSensitiveFieldRevealSeconds() => 30;

  @override
  frb.BridgeMutationRetryAction crateApiMutationRetryAction({BigInt? revision, required bool staged}) =>
      revision != null && revision > BigInt.zero
          ? frb.BridgeMutationRetryAction.persistAccepted
          : staged || revision != null
              ? frb.BridgeMutationRetryAction.requireConfirmation
              : frb.BridgeMutationRetryAction.submit;

  @override
  BigInt? crateApiAcceptedMutationRevision({required frb.BridgeSaveState result}) =>
      result.phase == frb.BridgeSavePhase.dirty && result.revision > BigInt.zero
          ? result.revision : null;

  @override
  frb.BridgeVaultMetadataCheck crateApiCheckVaultMetadata({
    String? name,
    required bool historyChanged,
  }) {
    if (name != null && (name.trim().isEmpty || utf8.encode(name).length > 4096)) {
      return frb.BridgeVaultMetadataCheck.invalidName;
    }
    return historyChanged
        ? frb.BridgeVaultMetadataCheck.confirmHistoryChange
        : frb.BridgeVaultMetadataCheck.valid;
  }

  @override
  frb.BridgeDraftFieldCheck crateApiCheckDraftField({
    required String name, required int bytes, required bool blank, required bool isNew,
  }) {
    if (bytes > 8192) return frb.BridgeDraftFieldCheck.tooLong;
    if (name == 'Title' && blank) return frb.BridgeDraftFieldCheck.titleRequired;
    if (name == 'otp' && isNew && blank) return frb.BridgeDraftFieldCheck.omit;
    return frb.BridgeDraftFieldCheck.keep;
  }

  @override
  List<frb.BridgeTemplateField> crateApiEntryTemplateFields({
    required frb.BridgeEntryTemplate template,
  }) {
    final fields = switch (template) {
      frb.BridgeEntryTemplate.login => ['Title', 'UserName', 'Password', 'URL', 'Notes'],
      frb.BridgeEntryTemplate.secureNote => ['Title', 'Notes'],
      frb.BridgeEntryTemplate.bankCard => ['Title', '持卡人', '卡号', '有效期', '安全码', 'Notes'],
      frb.BridgeEntryTemplate.identity => ['Title', '姓名', '证件号码', '出生日期', 'Notes'],
      frb.BridgeEntryTemplate.server => ['Title', 'UserName', 'Password', '主机', '端口', '私钥', 'Notes'],
    };
    return [
      for (final name in fields)
        frb.BridgeTemplateField(
          name: name,
          protected: ['Password', '卡号', '安全码', '证件号码', '私钥'].contains(name),
        ),
    ];
  }

  @override
  BigInt crateApiCreateDocumentHost() => BigInt.two;

  @override
  void crateApiCloseDocumentHost({required BigInt hostHandle}) {}

  @override
  BigInt crateApiPrepareUnlockAttempt({
    required BigInt hostHandle,
    required BigInt sourceHandle,
  }) => BigInt.one;

  @override
  void crateApiClaimUnlockAttempt({
    required BigInt hostHandle,
    required BigInt sourceHandle,
    required BigInt attempt,
    required BigInt sessionHandle,
    required BigInt epoch,
  }) {}

  @override
  void crateApiCloseUnlockAttempt({
    required BigInt hostHandle,
    required BigInt sourceHandle,
    required BigInt attempt,
  }) {}

  @override
  void crateApiLockVaultSessions({required BigInt hostHandle}) {}

  @override
  frb.BridgeUnlockRecoveryAction crateApiPlanUnlockRecovery({
    required frb.BridgeRecoveryDisposition disposition,
    required bool canAuthenticateRecovery,
    required bool recheckingAuthenticationConflict,
  }) {
    return switch (disposition) {
      frb.BridgeRecoveryDisposition.alreadySaved =>
        frb.BridgeUnlockRecoveryAction.retireSavedRecord,
      frb.BridgeRecoveryDisposition.conflict =>
        frb.BridgeUnlockRecoveryAction.reportExternalConflict,
      _ when recheckingAuthenticationConflict =>
        frb.BridgeUnlockRecoveryAction.reportAuthenticationConflict,
      frb.BridgeRecoveryDisposition.none =>
        frb.BridgeUnlockRecoveryAction.authenticate,
      frb.BridgeRecoveryDisposition.unsaved when canAuthenticateRecovery =>
        frb.BridgeUnlockRecoveryAction.resumeSubmittedSave,
      frb.BridgeRecoveryDisposition.unsaved =>
        frb.BridgeUnlockRecoveryAction.requirePassword,
    };
  }

  @override
  int crateApiIdleLockRemainingMs({required int elapsedMs, required int timeoutMs}) =>
      (timeoutMs - elapsedMs).clamp(0, timeoutMs);

  @override
  frb.BridgeClipboardWindow crateApiPrepareClipboardWindow({
    required BigInt now,
    int? lifetime,
    BigInt? notBefore,
    BigInt? notAfter,
  }) {
    final seconds = lifetime ?? 30;
    if (![15, 30, 60].contains(seconds) || (notBefore == null) != (notAfter == null) ||
        (notBefore != null && (notBefore > now || notAfter! <= now))) {
      throw frb.BridgeReadError.invalidArgument;
    }
    final deadline = now + BigInt.from(seconds);
    return frb.BridgeClipboardWindow(
      notBefore: notBefore ?? now,
      notAfter: notAfter != null && notAfter < deadline ? notAfter : deadline,
    );
  }


  frb.BridgeQuickUnlockState quickState(
    Map<String, dynamic> raw,
    BigInt host,
    BigInt source,
  ) => frb.BridgeQuickUnlockState(
    host: BigInt.from(raw['host'] as int? ?? host.toInt()),
    source: BigInt.from(raw['source'] as int? ?? source.toInt()),
    enabled: raw['enabled'] == true,
    canEnable: raw['canEnable'] == true,
    canDisable: raw['canDisable'] == true,
    canAuthenticate: raw['canAuthenticate'] == true,
  );
  Future<Map<String, dynamic>> quickCall(
    String method,
    Map<String, dynamic> args,
  ) async {
    try {
      return (await coreChannel.invokeMapMethod<String, dynamic>(
        method,
        args,
      ))!;
    } on PlatformException catch (error) {
      throw frb.BridgeQuickUnlockError.values.firstWhere(
        (value) => value.name == error.code,
        orElse: () => frb.BridgeQuickUnlockError.internal,
      );
    }
  }

  @override
  Future<frb.BridgeQuickUnlockState> crateApiQueryVaultQuickUnlock({
    required BigInt hostHandle,
    required BigInt sourceHandle,
    BigInt? sessionHandle,
    BigInt? epoch,
  }) async {
    final raw = await quickCall('syntheticQueryQuickUnlock', {
      'host': hostHandle.toInt(),
      'source': sourceHandle.toInt(),
      'handle': sessionHandle?.toInt(),
      'epoch': epoch?.toInt(),
    });
    return quickState(raw, hostHandle, sourceHandle);
  }

  @override
  Future<frb.BridgeQuickUnlockState> crateApiEnableVaultQuickUnlock({
    required BigInt hostHandle,
    required BigInt sourceHandle,
    required BigInt sessionHandle,
    required BigInt epoch,
    required BigInt operation,
  }) async {
    final raw = await quickCall('syntheticEnableQuickUnlock', {
      'host': hostHandle.toInt(),
      'source': sourceHandle.toInt(),
      'handle': sessionHandle.toInt(),
      'epoch': epoch.toInt(),
      'operation': operation.toInt(),
    });
    return quickState(raw, hostHandle, sourceHandle);
  }

  @override
  Future<frb.BridgeQuickUnlockState> crateApiDisableVaultQuickUnlock({
    required BigInt hostHandle,
    required BigInt sourceHandle,
    required BigInt sessionHandle,
    required BigInt epoch,
    required BigInt operation,
  }) async {
    final raw = await quickCall('syntheticDisableQuickUnlock', {
      'host': hostHandle.toInt(),
      'source': sourceHandle.toInt(),
      'handle': sessionHandle.toInt(),
      'epoch': epoch.toInt(),
      'operation': operation.toInt(),
    });
    return quickState(raw, hostHandle, sourceHandle);
  }

  @override
  Future<void> crateApiCancelVaultQuickUnlock({
    required BigInt hostHandle,
    required BigInt sourceHandle,
    required BigInt operation,
  }) async {
    await quickCall('syntheticCancelQuickUnlock', {
      'host': hostHandle.toInt(),
      'source': sourceHandle.toInt(),
      'operation': operation.toInt(),
    });
  }

  @override
  Future<frb.BridgeVaultUnlock> crateApiQuickUnlockVault({
    required BigInt hostHandle,
    required BigInt sourceHandle,
    required bool requestEditable,
    required BigInt unlockAttempt,
  }) async {
    final raw = await quickCall('syntheticQuickUnlock', {
      'host': hostHandle.toInt(),
      'source': sourceHandle.toInt(),
      'requestEditable': requestEditable,
      'unlockAttempt': unlockAttempt.toInt(),
    });
    return frb.BridgeVaultUnlock(
      host: BigInt.from(raw['host'] as int),
      source: sourceHandle,
      sessionHandle: BigInt.from(raw['handle'] as int),
      epoch: BigInt.from(raw['epoch'] as int),
      editable: raw['editable'] as bool,
      vaultName: raw['vaultName'] as String?,
    );
  }

  @override
  Future<frb.BridgeVaultCreationReceipt> crateApiPrepareVaultCreation({
    required BigInt hostHandle,
    required BigInt registration,
    required String title,
    required String password,
  }) async {
    await coreChannel.invokeMethod<void>('syntheticPrepareVaultCreation', {
      'host': hostHandle.toInt(),
      'registration': registration.toInt(),
      'title': title,
      'password': password,
    });
    return frb.BridgeVaultCreationReceipt(
      host: hostHandle,
      request: BigInt.from(101),
      registration: registration,
      phase: frb.BridgeVaultCreationPhase.readyToCreate,
    );
  }

  @override
  Future<frb.BridgeVaultCreationReceipt> crateApiQueryVaultCreation({
    required BigInt hostHandle,
    required BigInt registration,
  }) async {
    await coreChannel.invokeMethod<void>('syntheticQueryVaultCreation');
    return frb.BridgeVaultCreationReceipt(
      host: hostHandle,
      request: BigInt.from(101),
      registration: registration,
      phase: frb.BridgeVaultCreationPhase.readyToCreate,
    );
  }

  @override
  Future<frb.BridgeVaultCreationReceipt> crateApiRunVaultCreation({
    required BigInt hostHandle,
    required BigInt request,
    required BigInt registration,
    required bool reconcile,
  }) async {
    Map<String, dynamic>? raw;
    try {
      raw = await coreChannel.invokeMapMethod<String, dynamic>(
        'syntheticRunVaultCreation',
        {
          'host': hostHandle.toInt(),
          'request': request.toInt(),
          'registration': registration.toInt(),
          'reconcile': reconcile,
        },
      );
    } on PlatformException catch (error) {
      throw switch (error.code) {
        'core_4' => frb.BridgeVaultCreationError.staleEpoch,
        'core_10' => frb.BridgeVaultCreationError.conflict,
        'core_13' => frb.BridgeVaultCreationError.storageUnavailable,
        _ => frb.BridgeVaultCreationError.commitUncertain,
      };
    }
    return frb.BridgeVaultCreationReceipt(
      host: hostHandle,
      request: request,
      registration: registration,
      phase: raw?['readyToCreate'] == true
          ? frb.BridgeVaultCreationPhase.readyToCreate
          : frb.BridgeVaultCreationPhase.created,
    );
  }

  @override
  Future<void> crateApiCancelVaultCreation({
    required BigInt hostHandle,
    required BigInt request,
  }) async {
    await coreChannel.invokeMethod<void>('syntheticCancelVaultCreation', {
      'host': hostHandle.toInt(),
      'request': request.toInt(),
    });
  }

  @override
  Future<frb.BridgeRecoveryState> crateApiQueryRecoveryState({
    required BigInt hostHandle,
    required BigInt sourceHandle,
    required BigInt registration,
  }) async {
    final disposition = await coreChannel.invokeMethod<int>(
      'syntheticRecoveryState',
      {
        'host': hostHandle.toInt(),
        'source': sourceHandle.toInt(),
        'registration': registration.toInt(),
      },
    );
    return frb.BridgeRecoveryState(
      host: hostHandle,
      source: sourceHandle,
      registration: registration,
      sourceEpoch: BigInt.one,
      disposition: switch (disposition) {
        1 => frb.BridgeRecoveryDisposition.unsaved,
        2 => frb.BridgeRecoveryDisposition.alreadySaved,
        3 => frb.BridgeRecoveryDisposition.conflict,
        _ => frb.BridgeRecoveryDisposition.none,
      },
    );
  }

  @override
  Future<frb.BridgeVaultUnlock> crateApiUnlockVault({
    required BigInt hostHandle,
    required BigInt sourceHandle,
    required BigInt unlockAttempt,
    required String password,
    required bool requestEditable,
  }) async {
    final scope = await coreChannel.invokeMapMethod<String, dynamic>(
      'testUnlockSelection',
    );
    Map<String, dynamic>? raw;
    try {
      raw = await coreChannel.invokeMapMethod<String, dynamic>('unlock', {
        'selection': scope?['selection'] ?? 'synthetic',
        'password': password,
        'restore': false,
        'unlockAttempt': unlockAttempt.toInt(),
      });
    } on PlatformException catch (e) {
      if (e.code == 'core_5') throw frb.BridgeUnlockError.authenticationFailed;
      rethrow;
    }
    if (raw == null) throw frb.BridgeUnlockError.invalidDatabase;
    return frb.BridgeVaultUnlock(
      host: BigInt.from(raw['host'] as int),
      source: sourceHandle,
      sessionHandle: BigInt.from(raw['handle'] as int),
      epoch: BigInt.from(raw['epoch'] as int),
      editable: raw['editable'] as bool,
      vaultName: raw['vaultName'] as String?,
    );
  }

  @override
  Future<void> crateApiAbandonVaultUnlock({
    required BigInt hostHandle,
    required BigInt sessionHandle,
    required BigInt epoch,
  }) async {
    await coreChannel.invokeMethod<void>('abandonUnlock', {
      'host': hostHandle.toInt(),
      'handle': sessionHandle.toInt(),
      'epoch': epoch.toInt(),
    });
  }

  @override
  Future<frb.BridgeRecoveryUnlock> crateApiRestoreVault({
    required BigInt hostHandle,
    required BigInt sourceHandle,
    required BigInt registration,
    required String password,
  }) async {
    final scope = await coreChannel.invokeMapMethod<String, dynamic>(
      'testUnlockSelection',
    );
    Map<String, dynamic>? raw;
    try {
      raw = await coreChannel.invokeMapMethod<String, dynamic>('unlock', {
        'selection': scope?['selection'] ?? 'synthetic',
        'password': password,
        'restore': true,
      });
    } on PlatformException catch (e) {
      if (e.code == 'core_5')
        throw frb.BridgeRecoveryUnlockError.authenticationFailed;
      if (e.code == 'core_10') throw frb.BridgeRecoveryUnlockError.conflict;
      if (e.code == 'core_13')
        throw frb.BridgeRecoveryUnlockError.storageUnavailable;
      if (e.code == 'core_15')
        throw frb.BridgeRecoveryUnlockError.commitUncertain;
      rethrow;
    }
    if (raw == null) throw frb.BridgeRecoveryUnlockError.invalidDatabase;
    return frb.BridgeRecoveryUnlock(
      host: BigInt.from(raw['host'] as int),
      source: sourceHandle,
      sessionHandle: BigInt.from(raw['handle'] as int),
      epoch: BigInt.from(raw['epoch'] as int),
      vaultName: raw['vaultName'] as String?,
      writer: BigInt.from(raw['writer'] as int? ?? 19),
      authority: BigInt.from(raw['authority'] as int? ?? 23),
      registration: BigInt.from(
        raw['registration'] as int? ?? registration.toInt(),
      ),
    );
  }

  @override
  Future<frb.BridgeEditingAuthorization> crateApiAuthorizeVaultEditing({
    required BigInt hostHandle,
    required BigInt sourceHandle,
    required BigInt registration,
    required BigInt sessionHandle,
    required BigInt epoch,
    required BigInt expectedRevision,
    BigInt? previousWriter,
    BigInt? previousAuthority,
  }) async {
    try {
      await coreChannel.invokeMethod<void>(
        'syntheticTypedEditingAuthorization',
        {
          'host': hostHandle.toInt(),
          'source': sourceHandle.toInt(),
          'registration': registration.toInt(),
          'handle': sessionHandle.toInt(),
          'epoch': epoch.toInt(),
          'revision': expectedRevision.toInt(),
        },
      );
    } on PlatformException catch (e) {
      if (e.code == 'core_10')
        throw frb.BridgeEditingAuthorizationError.conflict;
      rethrow;
    }
    return frb.BridgeEditingAuthorization(
      host: hostHandle,
      source: sourceHandle,
      registration: registration,
      sessionHandle: sessionHandle,
      epoch: epoch,
      writer: previousWriter ?? BigInt.from(17),
      authority: BigInt.from(23),
      revision: expectedRevision,
      savedRevision: expectedRevision,
      sourceEpoch: BigInt.one,
      reusedWriter: previousWriter != null,
    );
  }

  @override
  Future<void> crateApiConfirmEditingAuthorization({
    required BigInt hostHandle,
    required BigInt sourceHandle,
    required BigInt registration,
    required BigInt sessionHandle,
    required BigInt epoch,
    required BigInt writer,
    required BigInt authority,
  }) async {}
  @override
  Future<void> crateApiAbandonEditingAuthorization({
    required BigInt hostHandle,
    required BigInt sessionHandle,
    required BigInt epoch,
    required BigInt writer,
    required BigInt authority,
    required bool reusedWriter,
  }) async {}

  @override
  Future<frb.BridgeAttachmentExportResult> crateApiExportEntryAttachment({
    required BigInt hostHandle,
    required BigInt sessionHandle,
    required BigInt epoch,
    required BigInt registration,
    required String entryId,
    required String attachmentName,
    required BigInt expectedRevision,
  }) async {
    try {
      await coreChannel.invokeMethod<void>('syntheticTypedAttachmentExport', {
        'host': hostHandle.toInt(),
        'handle': sessionHandle.toInt(),
        'epoch': epoch.toInt(),
        'registration': registration.toInt(),
        'id': entryId,
        'name': attachmentName,
        'revision': expectedRevision.toInt(),
      });
    } on PlatformException catch (e) {
      if (e.code == 'core_10') throw frb.BridgeAttachmentExportError.conflict;
      rethrow;
    }
    return frb.BridgeAttachmentExportResult(
      host: hostHandle,
      sessionHandle: sessionHandle,
      epoch: epoch,
      registration: registration,
      revision: expectedRevision,
    );
  }

  @override
  Future<frb.BridgeRecoveryCleanupResult> crateApiCleanupSavedRecovery({
    required BigInt hostHandle,
    required BigInt sourceHandle,
    required BigInt registration,
  }) async {
    try {
      await coreChannel.invokeMethod<void>('syntheticTypedRecoveryCleanup', {
        'host': hostHandle.toInt(),
        'source': sourceHandle.toInt(),
        'registration': registration.toInt(),
      });
    } on PlatformException catch (e) {
      if (e.code == 'core_10') throw frb.BridgeRecoveryCleanupError.conflict;
      rethrow;
    }
    return frb.BridgeRecoveryCleanupResult(
      host: hostHandle,
      source: sourceHandle,
      registration: registration,
      sourceEpoch: BigInt.from(2),
    );
  }

  @override
  Future<void> crateApiAbandonRecoveryUnlock({
    required BigInt hostHandle,
    required BigInt sessionHandle,
    required BigInt epoch,
    required BigInt writer,
  }) async {
    try {
      await coreChannel.invokeMethod<void>('abandonRecoveryUnlock', {
        'host': hostHandle.toInt(),
        'handle': sessionHandle.toInt(),
        'epoch': epoch.toInt(),
        'writer': writer.toInt(),
      });
    } on PlatformException catch (error) {
      if (error.code == 'core_2') {
        throw frb.BridgeRecoveryUnlockError.invalidHandle;
      }
      rethrow;
    }
  }

  final safeSaveExpectedRevisions = <BigInt>[];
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
  Future<List<String>> crateApiQueryTagCatalog({
    required BigInt hostHandle,
    required BigInt sessionHandle,
    required BigInt epoch,
  }) async => await coreChannel.invokeListMethod<String>('tagCatalog', {
    'host': hostHandle.toInt(),
    'handle': sessionHandle.toInt(),
    'epoch': epoch.toInt(),
  }) ?? const [];

  @override
  Future<frb.BridgeEntryPage> crateApiQueryEntryPage({
    required BigInt hostHandle,
    required BigInt sessionHandle,
    required BigInt epoch,
    required BigInt offset,
    required frb.BridgeEntryQuery query,
  }) async {
    Future<Map?> readFixturePage(int offset) async {
      try {
        final raw = await coreChannel.invokeMethod<String>(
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
            'offset': offset,
            'query': query.kind == frb.BridgeEntryQueryKind.search
                ? query.value
                : '',
            if (query.kind == frb.BridgeEntryQueryKind.group)
              'group': query.value,
            if (query.kind == frb.BridgeEntryQueryKind.tag) 'tag': query.value,
          },
        );
        return raw == null ? null : jsonDecode(raw) as Map;
      } on PlatformException catch (error) {
        if (error.code == 'synthetic_page_transport')
          throw StateError('synthetic transport failure');
        if (error.code == 'synthetic_page_locked')
          throw frb.BridgeReadError.locked;
        throw frb.BridgeReadError.internal;
      }
    }
    final state = await readFixturePage(offset.toInt());
    final options = query.workspace;
    final entries = List<Map>.from(state?['entries'] as List? ?? []);
    final favorites = options?.favorites?.toSet();
    if (favorites != null) {
      final total = state?['total'] as int? ?? 0;
      var next = offset.toInt() + entries.length;
      entries.removeWhere((entry) => !favorites.contains(entry['id']));
      while (next < total && entries.length < favorites.length) {
        final page = await readFixturePage(next);
        final items = List<Map>.from(page?['entries'] as List? ?? []);
        if (items.isEmpty) break;
        next += items.length;
        entries.addAll(items.where((entry) => favorites.contains(entry['id'])));
      }
    }
    if (options != null) {
      entries.sort((a, b) {
        final key = switch (options.order) {
          frb.BridgeEntryOrder.title => null,
          frb.BridgeEntryOrder.created => 'createdAt',
          frb.BridgeEntryOrder.modified => 'modifiedAt',
        };
        final aDate = key == null ? null : a[key] as int?;
        final bDate = key == null ? null : b[key] as int?;
        if ((aDate == null) != (bDate == null)) return aDate == null ? 1 : -1;
        final dates = (aDate ?? 0).compareTo(bDate ?? 0);
        final titles = (a['title'] as String? ?? '').toUpperCase().compareTo(
          (b['title'] as String? ?? '').toUpperCase(),
        );
        final order = dates != 0
            ? dates
            : titles != 0 ? titles : (a['id'] as String).compareTo(b['id'] as String);
        return options.descending ? -order : order;
      });
    }
    return frb.BridgeEntryPage(
      epoch: BigInt.from((state?['epoch'] as int?) ?? epoch.toInt()),
      revision: BigInt.from((state?['revision'] as int?) ?? 0),
      offset: offset,
      total: BigInt.from(favorites == null ? (state?['total'] as int? ?? 0) : entries.length),
      entries: [
        for (final entry in entries)
          frb.BridgeEntrySummary(
            id: entry['id'] as String,
            title: entry['title'] as String?,
            titleGroup: RegExp(r'^[A-Z]').stringMatch((entry['title'] as String? ?? '').trim().toUpperCase()) ?? '#',
            username: entry['username'] as String?,
            iconIndex: entry['iconIndex'] as int?, entryType: entry['entryType'] as String?, createdAt: null, modifiedAt: null,
            recycleOrigin: _recycleOrigin(entry['recycle_origin']),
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
            canReceiveEntries: group['parent'] != null && group['recycled'] != true && group['recycle_bin'] != true,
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
            recycleOrigin: _recycleOrigin(group['recycle_origin']),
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
              recycleOrigin: _recycleOrigin(location['recycle_origin']),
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

  // Test-only compatibility with synthetic model counters; product never sends
  // generic mutation JSON across MethodChannel.
  Future<frb.BridgeSaveState> _mutate(
    frb.BridgeSafeSaveRequest request,
    BigInt revision,
    Map<String, dynamic> mutation,
  ) async {
    if (request.hostHandle != BigInt.from(2) ||
        request.writer != BigInt.from(17) ||
        request.sessionHandle != BigInt.one ||
        request.epoch != BigInt.one ||
        request.registration != BigInt.from(23))
      throw frb.BridgeSaveError.invalidArgument;
    Map<String, dynamic>? raw;
    try {
      raw = await coreChannel.invokeMapMethod<String, dynamic>('mutate', {
        'host': request.hostHandle.toInt(),
        'handle': request.sessionHandle.toInt(),
        'epoch': request.epoch.toInt(),
        'mutation': jsonEncode(
          mutation['kind'] == 'batch' &&
                  (mutation['operations'] as List).length == 1
              ? (mutation['operations'] as List).single
              : mutation,
        ),
      });
    } on PlatformException catch (error) {
      throw switch (error.code) {
        'core_1' => frb.BridgeSaveError.invalidArgument,
        'core_2' => frb.BridgeSaveError.invalidHandle,
        'core_3' => frb.BridgeSaveError.locked,
        'core_4' => frb.BridgeSaveError.staleEpoch,
        'core_10' => frb.BridgeSaveError.conflict,
        'core_11' => frb.BridgeSaveError.notFound,
        'backup' || 'core_16' => frb.BridgeSaveError.backupFailed,
        'storage' || 'core_13' => frb.BridgeSaveError.storageUnavailable,
        _ => frb.BridgeSaveError.internal,
      };
    }
    return frb.BridgeSaveState(
      epoch: request.epoch,
      revision: revision + BigInt.one,
      savedRevision: BigInt.zero,
      phase: raw?['dirty'] == true
          ? frb.BridgeSavePhase.dirty
          : frb.BridgeSavePhase.uncertain,
    );
  }

  @override
  Future<frb.BridgeSaveState> crateApiMutateEntries({
    required frb.BridgeSafeSaveRequest request,
    required BigInt expectedRevision,
    required List<frb.BridgeEntryMutation> operations,
    required frb.BridgeSafeSavePolicy policy,
  }) => _mutate(request, expectedRevision, {
    'kind': 'batch',
    'operations': [
      for (final entry in operations)
        {
          'kind': switch (entry.kind) {
            frb.BridgeEntryMutationKind.copy => 'copy_entry',
            frb.BridgeEntryMutationKind.move => 'move_entry',
            frb.BridgeEntryMutationKind.addTags => 'add_tags',
            frb.BridgeEntryMutationKind.removeTags => 'remove_tags',
            frb.BridgeEntryMutationKind.trash => 'trash_entry',
            frb.BridgeEntryMutationKind.restore => 'restore_entry',
            frb.BridgeEntryMutationKind.delete => 'delete_entry',
          },
          'id': entry.id,
          if (entry.targetGroup != null)
            (entry.kind == frb.BridgeEntryMutationKind.restore ? 'destination' : 'group'): entry.targetGroup,
          if ([
            frb.BridgeEntryMutationKind.addTags,
            frb.BridgeEntryMutationKind.removeTags,
          ].contains(entry.kind))
            'tags': entry.tags,
        },
    ],
  });

  @override
  Future<frb.BridgeSaveState> crateApiMutateGroup({
    required frb.BridgeSafeSaveRequest request,
    required BigInt expectedRevision,
    required frb.BridgeGroupMutation mutation,
    required frb.BridgeSafeSavePolicy policy,
  }) => _mutate(request, expectedRevision, {
    'kind': switch (mutation.kind) {
      frb.BridgeGroupMutationKind.create => 'create_group',
      frb.BridgeGroupMutationKind.rename => 'rename_group',
      frb.BridgeGroupMutationKind.move => 'move_group',
      frb.BridgeGroupMutationKind.trash => 'trash_group',
      frb.BridgeGroupMutationKind.restore => 'restore_group',
      frb.BridgeGroupMutationKind.delete => 'delete_group',
    },
    if (mutation.id != null) 'id': mutation.id,
    if (mutation.kind == frb.BridgeGroupMutationKind.restore && mutation.parent != null)
      'destination': mutation.parent,
    if ((mutation.parent != null && mutation.kind != frb.BridgeGroupMutationKind.restore) ||
        mutation.kind == frb.BridgeGroupMutationKind.create)
      'parent': mutation.parent,
    if (mutation.name != null) 'name': mutation.name,
    if (mutation.tags != null) 'tags': mutation.tags,
  });

  @override
  Future<frb.BridgeSaveState> crateApiMutateMetadata({
    required frb.BridgeSafeSaveRequest request,
    required BigInt expectedRevision,
    required frb.BridgeVaultMetadataMutation mutation,
    required frb.BridgeSafeSavePolicy policy,
  }) => _mutate(request, expectedRevision, {
    'kind': 'edit_metadata',
    'revision': expectedRevision.toInt(),
    if (mutation.name != null) 'name': mutation.name,
    if (mutation.historyMaxItems != null)
      'history_max_items': mutation.historyMaxItems,
    if (mutation.historyMaxSize != null)
      'history_max_size': mutation.historyMaxSize,
    if (mutation.recycleBinEnabled != null)
      'recycle_bin_enabled': mutation.recycleBinEnabled,
    if (mutation.confirmHistoryPruning) 'confirm_history_pruning': true,
  });

  @override
  Future<frb.BridgeSaveState> crateApiMutateEntryContent({
    required frb.BridgeSafeSaveRequest request,
    required BigInt expectedRevision,
    required frb.BridgeEntryContentMutation mutation,
    required frb.BridgeSafeSavePolicy policy,
  }) => _mutate(request, expectedRevision, {
    'kind': switch (mutation.kind) {
      frb.BridgeEntryContentMutationKind.restoreHistory => 'restore_history',
      frb.BridgeEntryContentMutationKind.deleteHistory => 'delete_history',
      frb.BridgeEntryContentMutationKind.removeAttachment =>
        'remove_attachment',
    },
    'id': mutation.id,
    'revision': expectedRevision.toInt(),
    if (mutation.index != null) 'index': mutation.index!.toInt(),
    if (mutation.name != null) 'name': mutation.name,
  });

  @override
  Future<frb.BridgeSaveState> crateApiEmptyRecycleBin({
    required frb.BridgeSafeSaveRequest request,
    required BigInt expectedRevision,
    required frb.BridgeSafeSavePolicy policy,
  }) => _mutate(request, expectedRevision, {'kind': 'empty_recycle_bin'});

  @override
  Future<frb.BridgeSaveState> crateApiSafeSave({
    required frb.BridgeSafeSaveRequest request,
    required frb.BridgeSafeSavePolicy policy,
    required BigInt expectedRevision,
  }) async {
    safeSaveExpectedRevisions.add(expectedRevision);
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
        'backup' || 'core_16' => frb.BridgeSaveError.backupFailed,
        _ => frb.BridgeSaveError.internal,
      };
    }
    final revision = expectedRevision;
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
  Future<frb.BridgeStructuralHistory> crateApiQueryStructuralHistory({
    required frb.BridgeSafeSaveRequest request,
  }) async {
    final raw = await coreChannel.invokeMapMethod<String, dynamic>(
      'syntheticStructuralHistory',
      {'handle': request.sessionHandle.toInt(), 'epoch': request.epoch.toInt()},
    );
    if (raw == null) throw frb.BridgeSaveError.internal;
    return frb.BridgeStructuralHistory(
      epoch: BigInt.from(raw['epoch'] as int),
      revision: BigInt.from(raw['revision'] as int),
      savedRevision: BigInt.from(raw['savedRevision'] as int),
      cursor: BigInt.from(raw['cursor'] as int),
      canUndo: raw['canUndo'] == true,
      canRedo: raw['canRedo'] == true,
      pending: raw['pending'] == true,
      undoKind: raw['canUndo'] == true
          ? frb.BridgeStructuralActionKind.entryMove
          : null,
      redoKind: raw['canRedo'] == true
          ? frb.BridgeStructuralActionKind.entryMove
          : null,
      undoCount: raw['canUndo'] == true ? 1 : 0,
      redoCount: raw['canRedo'] == true ? 1 : 0,
      blocked: raw['uncertain'] == true
          ? frb.BridgeStructuralHistoryBlocked.commitUncertain
          : raw['pending'] == true
          ? frb.BridgeStructuralHistoryBlocked.unsavedChanges
          : frb.BridgeStructuralHistoryBlocked.none,
    );
  }

  @override
  Future<frb.BridgeSaveState> crateApiExecuteStructuralHistory({
    required frb.BridgeSafeSaveRequest request,
    required BigInt expectedRevision,
    required BigInt cursor,
    required frb.BridgeStructuralHistoryDirection direction,
    required frb.BridgeSafeSavePolicy policy,
  }) async {
    try {
      final raw = await coreChannel.invokeMapMethod<String, dynamic>(
        'syntheticExecuteStructuralHistory',
        {
          'handle': request.sessionHandle.toInt(),
          'epoch': request.epoch.toInt(),
          'revision': expectedRevision.toInt(),
          'cursor': cursor.toInt(),
          'direction': direction.name,
        },
      );
      if (raw == null) throw frb.BridgeSaveError.internal;
      return frb.BridgeSaveState(
        epoch: request.epoch,
        revision: BigInt.from(raw['revision'] as int),
        savedRevision: BigInt.from(raw['savedRevision'] as int),
        phase: frb.BridgeSavePhase.dirty,
      );
    } on PlatformException catch (error) {
      throw error.code == 'core_10'
          ? frb.BridgeSaveError.conflict
          : frb.BridgeSaveError.internal;
    }
  }

  @override
  Future<frb.BridgeSaveState> crateApiQuerySaveState({
    required frb.BridgeSafeSaveRequest request,
  }) async {
    final raw = await coreChannel.invokeMapMethod<String, dynamic>(
      'syntheticSaveState',
      {'handle': request.sessionHandle.toInt(), 'epoch': request.epoch.toInt()},
    );
    if (raw == null) throw frb.BridgeSaveError.internal;
    return frb.BridgeSaveState(
      epoch: BigInt.from(raw['epoch'] as int),
      revision: BigInt.from(raw['revision'] as int),
      savedRevision: BigInt.from(raw['savedRevision'] as int),
      phase: raw['dirty'] == true
          ? frb.BridgeSavePhase.dirty
          : frb.BridgeSavePhase.clean,
    );
  }

  @override
  Future<frb.BridgeSaveState> crateApiChangeMasterPassword({
    required frb.BridgeSafeSaveRequest request,
    required BigInt expectedRevision,
    required String newPassword,
    required frb.BridgeSafeSavePolicy policy,
  }) async {
    Map<String, dynamic>? raw;
    try {
      // Test-only typed transport to synthetic counters/fault injection.
      raw = await coreChannel.invokeMapMethod<String, dynamic>(
        'syntheticChangeMasterPassword',
        {
          'handle': request.sessionHandle.toInt(),
          'epoch': request.epoch.toInt(),
          'revision': expectedRevision.toInt(),
          'password': newPassword,
        },
      );
    } on PlatformException catch (error) {
      throw switch (error.code) {
        'core_1' ||
        'master_password_required' => frb.BridgeSaveError.invalidArgument,
        'core_2' => frb.BridgeSaveError.invalidHandle,
        'core_3' => frb.BridgeSaveError.locked,
        'core_4' || 'stale' || 'closed' => frb.BridgeSaveError.staleEpoch,
        'core_7' ||
        'unsupported_credentials' => frb.BridgeSaveError.unsupportedFormat,
        'core_10' => frb.BridgeSaveError.conflict,
        'core_13' || 'storage' => frb.BridgeSaveError.storageUnavailable,
        'backup' || 'core_16' => frb.BridgeSaveError.backupFailed,
        'core_14' => frb.BridgeSaveError.recoveryRequired,
        'core_15' => frb.BridgeSaveError.commitUncertain,
        _ => frb.BridgeSaveError.internal,
      };
    }
    return frb.BridgeSaveState(
      epoch: request.epoch,
      revision: expectedRevision + BigInt.one,
      savedRevision: expectedRevision,
      phase: raw?['dirty'] == true
          ? frb.BridgeSavePhase.dirty
          : frb.BridgeSavePhase.uncertain,
    );
  }

  Future<frb.BridgeSaveState> _workspaceCall(
    String method,
    frb.BridgeSafeSaveRequest request,
    BigInt revision,
    Map<String, dynamic> args,
  ) async {
    Map<String, dynamic>? raw;
    try {
      raw = await coreChannel.invokeMapMethod<String, dynamic>(method, {
        'handle': request.sessionHandle.toInt(),
        'epoch': request.epoch.toInt(),
        'revision': revision.toInt(),
        ...args,
      });
    } on PlatformException catch (e) {
      throw switch (e.code) {
        'core_4' => frb.BridgeSaveError.staleEpoch,
        'core_10' => frb.BridgeSaveError.conflict,
        'storage' || 'core_13' => frb.BridgeSaveError.storageUnavailable,
        'core_15' => frb.BridgeSaveError.commitUncertain,
        _ => frb.BridgeSaveError.internal,
      };
    }
    return frb.BridgeSaveState(
      epoch: request.epoch,
      revision: revision + BigInt.one,
      savedRevision: revision,
      phase: raw?['dirty'] == true
          ? frb.BridgeSavePhase.dirty
          : frb.BridgeSavePhase.uncertain,
    );
  }

  @override
  Future<frb.BridgeEntryWorkspaceResult> crateApiCommitEntryWorkspace({
    required frb.BridgeSafeSaveRequest request,
    required BigInt expectedRevision,
    required frb.BridgeEntryWorkspace workspace,
  }) async {
    // Keep fixture events for the attachment dialog while exercising the shared FRB method.
    if (workspace.id != null && workspace.group == null && workspace.tags == null &&
        workspace.fields.isEmpty && workspace.removeAttachments.isEmpty &&
        workspace.attachmentTokens.length == 1) {
      final state = await _workspaceCall(
        'syntheticAddEntryAttachment',
        request,
        expectedRevision,
        {'id': workspace.id, 'token': workspace.attachmentTokens.single},
      );
      return frb.BridgeEntryWorkspaceResult(state: state, entryId: workspace.id!);
    }
    final state = await _workspaceCall(
      'syntheticCommitEntryWorkspace',
      request,
      expectedRevision,
      {
        'id': workspace.id,
        'group': workspace.group,
        'tags': workspace.tags == null ? null : jsonEncode(workspace.tags),
        'fields': jsonEncode([
          for (final f in workspace.fields)
            {
              'name': f.name,
              'value': f.value,
              'protected': f.protected,
              if (f.remove) 'remove': true,
            },
        ]),
        'removeAttachments': workspace.removeAttachments,
        'attachmentTokens': workspace.attachmentTokens,
      },
    );
    return frb.BridgeEntryWorkspaceResult(
      state: state,
      entryId: workspace.id ?? 'created-entry',
    );
  }

  @override
  Future<void> crateApiDiscardStagedAttachments({
    required frb.BridgeSafeSaveRequest request,
    required List<String> tokens,
  }) async {
    await coreChannel.invokeMethod<void>('syntheticDiscardStagedAttachments', {
      'handle': request.sessionHandle.toInt(),
      'epoch': request.epoch.toInt(),
      'tokens': tokens,
    });
  }

  @override
  Future<frb.BridgeTotpMetadata?> crateApiValidateTotpUri({
    required String uri,
  }) async {
    final raw = await coreChannel.invokeMethod<String>(
      'syntheticValidateTotpUri',
      {'uri': uri},
    );
    if (raw == null || (jsonDecode(raw) as Map)['valid'] != true) return null;
    return const frb.BridgeTotpMetadata(
      algorithm: frb.BridgeTotpAlgorithm.sha1,
      digits: 6,
      period: 30,
    );
  }

  @override
  Future<frb.BridgeEntryTotp?> crateApiQueryEntryTotp({
    required BigInt hostHandle,
    required BigInt sessionHandle,
    required BigInt epoch,
    required String entryId,
    required BigInt expectedRevision,
    BigInt? unixSeconds,
  }) async {
    if (hostHandle != BigInt.two ||
        sessionHandle != BigInt.one ||
        epoch != BigInt.one ||
        unixSeconds != null)
      throw frb.BridgeReadError.invalidArgument;
    final raw = await coreChannel.invokeMethod<String>(
      'syntheticQueryEntryTotp',
      {
        'handle': sessionHandle.toInt(),
        'epoch': epoch.toInt(),
        'id': entryId,
        'revision': expectedRevision.toInt(),
      },
    );
    if (raw == null) return null;
    final value = jsonDecode(raw) as Map;
    final sampled =
        value['sampled_at'] as int? ??
        DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final expires = value['expires_in'] as int;
    return frb.BridgeEntryTotp(
      epoch: BigInt.from(value['epoch'] as int),
      revision: BigInt.from(value['revision'] as int),
      code: value['code'] as String,
      digits: value['digits'] as int,
      period: value['period'] as int,
      expiresIn: expires,
      sampledAt: BigInt.from(sampled),
      validUntil: BigInt.from(
        value['valid_until'] as int? ?? sampled + expires,
      ),
    );
  }

  Future<Map> _historyRead(
    String method,
    Map<String, dynamic> arguments,
  ) async {
    try {
      final raw = await coreChannel.invokeMethod<String>(method, arguments);
      if (raw == null) throw frb.BridgeReadError.internal;
      return jsonDecode(raw) as Map;
    } on PlatformException catch (e) {
      throw switch (e.code) {
        'core_1' => frb.BridgeReadError.invalidArgument,
        'core_2' => frb.BridgeReadError.invalidHandle,
        'core_3' => frb.BridgeReadError.locked,
        'core_4' => frb.BridgeReadError.staleEpoch,
        'core_10' => frb.BridgeReadError.conflict,
        'core_11' => frb.BridgeReadError.notFound,
        'core_9' => frb.BridgeReadError.resourceLimit,
        _ => frb.BridgeReadError.internal,
      };
    }
  }

  Map<String, dynamic> _historyIdentity(
    BigInt host,
    BigInt handle,
    BigInt epoch,
    String id,
    BigInt revision,
  ) {
    if (host != BigInt.two || handle != BigInt.one || epoch != BigInt.one)
      throw frb.BridgeReadError.invalidArgument;
    return {
      'host': host.toInt(),
      'handle': handle.toInt(),
      'epoch': epoch.toInt(),
      'id': id,
      'revision': revision.toInt(),
    };
  }

  @override
  Future<frb.BridgeHistoryPage> crateApiQueryEntryHistoryPage({
    required BigInt hostHandle,
    required BigInt sessionHandle,
    required BigInt epoch,
    required String entryId,
    required BigInt expectedRevision,
    required BigInt offset,
    required int limit,
  }) async {
    final raw = await _historyRead('syntheticHistoryPage', {
      ..._historyIdentity(
        hostHandle,
        sessionHandle,
        epoch,
        entryId,
        expectedRevision,
      ),
      'offset': offset.toInt(),
      'limit': limit,
    });
    return frb.BridgeHistoryPage(
      epoch: BigInt.from(raw['epoch'] as int),
      revision: BigInt.from(raw['revision'] as int),
      total: BigInt.from(raw['total'] as int),
      offset: BigInt.from(raw['offset'] as int),
      history: [
        for (final item in raw['history'] as List)
          frb.BridgeHistorySummary(
            index: BigInt.from(item['index'] as int),
            modified: item['modified'] as String?,
            fields: BigInt.from(item['fields'] as int),
            attachments: BigInt.from(item['attachments'] as int),
          ),
      ],
    );
  }

  @override
  Future<frb.BridgeHistoryDetail> crateApiQueryHistoryDetail({
    required BigInt hostHandle,
    required BigInt sessionHandle,
    required BigInt epoch,
    required String entryId,
    required BigInt expectedRevision,
    required BigInt index,
  }) async {
    final raw = await _historyRead('syntheticHistoryDetail', {
      ..._historyIdentity(
        hostHandle,
        sessionHandle,
        epoch,
        entryId,
        expectedRevision,
      ),
      'index': index.toInt(),
    });
    return frb.BridgeHistoryDetail(
      epoch: BigInt.from(raw['epoch'] as int),
      revision: BigInt.from(raw['revision'] as int),
      index: BigInt.from(raw['index'] as int),
      fields: [
        for (final item in raw['fields'] as List)
          frb.BridgeEntryField(
            name: item['name'] as String,
            protected: item['protected'] as bool,
            empty: item['empty'] == true,
          ),
      ],
    );
  }

  @override
  Future<frb.BridgeHistoryField> crateApiQueryHistoryField({
    required BigInt hostHandle,
    required BigInt sessionHandle,
    required BigInt epoch,
    required String entryId,
    required BigInt expectedRevision,
    required BigInt index,
    required String fieldName,
  }) async {
    final raw = await _historyRead('syntheticHistoryField', {
      ..._historyIdentity(
        hostHandle,
        sessionHandle,
        epoch,
        entryId,
        expectedRevision,
      ),
      'index': index.toInt(),
      'field': fieldName,
    });
    return frb.BridgeHistoryField(
      epoch: BigInt.from(raw['epoch'] as int),
      revision: BigInt.from(raw['revision'] as int),
      value: raw['value'] as String,
    );
  }

  @override
  Future<frb.BridgeAttachmentPage> crateApiQueryEntryAttachments({
    required BigInt hostHandle,
    required BigInt sessionHandle,
    required BigInt epoch,
    required String entryId,
    required BigInt expectedRevision,
    required BigInt offset,
    required int limit,
  }) async {
    final raw = await _historyRead('syntheticEntryAttachments', {
      ..._historyIdentity(
        hostHandle,
        sessionHandle,
        epoch,
        entryId,
        expectedRevision,
      ),
      'offset': offset.toInt(),
      'limit': limit,
    });
    return frb.BridgeAttachmentPage(
      epoch: BigInt.from(raw['epoch'] as int),
      revision: BigInt.from(raw['revision'] as int),
      total: BigInt.from(raw['total'] as int),
      offset: BigInt.from((raw['offset'] as int?) ?? offset.toInt()),
      attachments: [
        for (final item in raw['attachments'] as List)
          frb.BridgeAttachmentSummary(
            name: item['name'] as String,
            bytes: BigInt.from(item['bytes'] as int),
          ),
      ],
    );
  }

  @override
  Future<frb.BridgeSessionWriteState> crateApiQuerySessionWriteState({
    required BigInt hostHandle,
    required BigInt sessionHandle,
    required BigInt epoch,
  }) async {
    final raw = await coreChannel.invokeMethod<String>('writeStatus', {
      'handle': sessionHandle.toInt(),
      'epoch': epoch.toInt(),
    });
    final status = raw == null ? null : jsonDecode(raw) as Map;
    final state = await coreChannel.invokeMapMethod<String, dynamic>(
      'editingState',
    );
    return frb.BridgeSessionWriteState(
      epoch: BigInt.from(status?['epoch'] as int? ?? epoch.toInt()),
      revision: BigInt.from(state?['revision'] as int? ?? 0),
      dirty: state?['dirty'] == true,
      canSave: state?['authorized'] == true,
      canEditGroupTags: state?['authorized'] == true,
      needsRecovery: state?['needsRecovery'] == true,
      readOnlyReasons: const [],
    );
  }

  @override
  Future<frb.BridgeWebsiteLaunch> crateApiPrepareEntryWebsite({
    required BigInt hostHandle,
    required BigInt sessionHandle,
    required BigInt epoch,
    required String entryId,
    required BigInt expectedRevision,
  }) async {
    final raw = await _historyRead(
      'syntheticPrepareWebsite',
      _historyIdentity(
        hostHandle,
        sessionHandle,
        epoch,
        entryId,
        expectedRevision,
      ),
    );
    return frb.BridgeWebsiteLaunch(
      epoch: BigInt.from(raw['epoch'] as int),
      revision: BigInt.from(raw['revision'] as int),
      launchToken: BigInt.from(raw['launchToken'] as int),
    );
  }

  @override
  Future<frb.BridgeEntryFieldValue> crateApiQueryEntryField({
    required BigInt hostHandle,
    required BigInt sessionHandle,
    required BigInt epoch,
    required String entryId,
    required String fieldName,
    required BigInt expectedRevision,
  }) async {
    final raw = await _historyRead('syntheticEntryField', {
      ..._historyIdentity(
        hostHandle,
        sessionHandle,
        epoch,
        entryId,
        expectedRevision,
      ),
      'field': fieldName,
    });
    return frb.BridgeEntryFieldValue(
      epoch: BigInt.from(raw['epoch'] as int),
      revision: BigInt.from(
        (raw['revision'] as int?) ?? expectedRevision.toInt(),
      ),
      value: raw['value'] as String,
    );
  }

  Future<frb.BridgeGeneratedPassword> _generateDraft(
    String method,
    BigInt host,
    BigInt handle,
    BigInt epoch,
    Map<String, dynamic> options,
  ) async {
    if (host != BigInt.two || handle != BigInt.one || epoch != BigInt.one)
      throw frb.BridgeReadError.invalidArgument;
    final raw = await _historyRead(method, {
      'host': host.toInt(),
      'handle': handle.toInt(),
      'epoch': epoch.toInt(),
      ...options,
    });
    return frb.BridgeGeneratedPassword(
      epoch: BigInt.from(raw['epoch'] as int),
      revision: BigInt.from((raw['revision'] as int?) ?? 0),
      value: raw['value'] as String,
      entropyBits: raw['entropyBits'] as int,
    );
  }

  @override
  Future<String> crateApiVaultSourceFormat({
    required BigInt hostHandle,
    required BigInt sourceHandle,
  }) async => '4.1';

  @override
  Future<frb.BridgeStandalonePassword> crateApiGenerateStandalonePassword({
    required frb.BridgePasswordOptions options,
  }) async => const frb.BridgeStandalonePassword(
    value: 'synthetic-only-candidate',
    entropyBits: 100,
  );

  @override
  Future<frb.BridgeStandalonePassword> crateApiGenerateStandalonePassphrase({
    required int words,
    required String separator,
  }) async => frb.BridgeStandalonePassword(
    value: List.filled(words, 'synthetic').join(separator),
    entropyBits: 77,
  );

  @override
  Future<frb.BridgeGeneratedPassword> crateApiGeneratePassword({
    required BigInt hostHandle,
    required BigInt sessionHandle,
    required BigInt epoch,
    required frb.BridgePasswordOptions options,
  }) => _generateDraft(
    'syntheticGeneratePassword',
    hostHandle,
    sessionHandle,
    epoch,
    {
      'mode': 'random',
      'length': options.length,
      'classes': options.classes,
      'excludeSimilar': options.excludeSimilar,
      'excluded': options.excluded,
    },
  );
  @override
  Future<frb.BridgeGeneratedPassword> crateApiGeneratePassphrase({
    required BigInt hostHandle,
    required BigInt sessionHandle,
    required BigInt epoch,
    required int words,
  }) => _generateDraft(
    'syntheticGeneratePassphrase',
    hostHandle,
    sessionHandle,
    epoch,
    {'mode': 'phrase', 'words': words},
  );

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError(
    'No synthetic FRB implementation for this query',
  );
}

final syntheticRustApi = SyntheticRustApi();

Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  RustLib.initMock(api: syntheticRustApi);
  await testMain();
}
