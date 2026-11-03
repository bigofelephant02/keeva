import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:keeplune/main.dart' show coreChannel;
import 'package:keeplune/src/rust/api.dart' as frb;
import 'package:keeplune/src/rust/frb_generated.dart';

/// Synthetic typed transport for Widget tests only; never bundled with the app.
class SyntheticRustApi implements RustLibApi {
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
  Future<frb.BridgeRecoveryDiscardTicket> crateApiPrepareRecoveryDiscard({
    required BigInt hostHandle,
    required BigInt source,
    required BigInt registration,
  }) async {
    try {
      await coreChannel.invokeMethod<void>('syntheticPrepareRecoveryDiscard', {
        'host': hostHandle.toInt(),
        'source': source.toInt(),
        'registration': registration.toInt(),
      });
    } on PlatformException catch (error) {
      throw switch (error.code) {
        'core_11' => frb.BridgeRecoveryDiscardError.notFound,
        'core_10' => frb.BridgeRecoveryDiscardError.conflict,
        _ => frb.BridgeRecoveryDiscardError.storageUnavailable,
      };
    }
    return frb.BridgeRecoveryDiscardTicket(
      host: hostHandle,
      source: source,
      registration: registration,
      ticket: BigInt.from(97),
    );
  }

  @override
  Future<frb.BridgeRecoveryDiscardExecution> crateApiExecuteRecoveryDiscard({
    required BigInt hostHandle,
    required BigInt ticket,
    required BigInt registration,
  }) async {
    frb.BridgeRecoveryDiscardError? failure;
    try {
      await coreChannel.invokeMethod<void>('syntheticExecuteRecoveryDiscard', {
        'host': hostHandle.toInt(),
        'ticket': ticket.toInt(),
        'registration': registration.toInt(),
      });
    } on PlatformException catch (error) {
      failure = switch (error.code) {
        'core_10' => frb.BridgeRecoveryDiscardError.conflict,
        _ => frb.BridgeRecoveryDiscardError.storageUnavailable,
      };
    }
    return frb.BridgeRecoveryDiscardExecution(
      host: hostHandle,
      ticket: ticket,
      registration: registration,
      revoked: failure == null,
      error: failure,
    );
  }

  @override
  Future<void> crateApiCancelRecoveryDiscard({
    required BigInt hostHandle,
    required BigInt ticket,
  }) async {}

  @override
  Future<frb.BridgeRecoveryCatalogPage> crateApiQueryRecoveryCatalog({
    required BigInt hostHandle,
    required BigInt registration,
  }) async {
    final raw = await coreChannel.invokeMapMethod<String, dynamic>(
      'syntheticRecoveryCatalog',
      {'host': hostHandle.toInt(), 'registration': registration.toInt()},
    );
    return frb.BridgeRecoveryCatalogPage(
      host: hostHandle,
      registration: registration,
      generation: BigInt.one,
      offset: BigInt.from(raw?['offset'] as int? ?? 0),
      nextOffset: raw?['next'] == null
          ? null
          : BigInt.from(raw!['next'] as int),
      items: [
        for (final item in (raw?['items'] as List? ?? []))
          frb.BridgeRecoveryCatalogItem(
            sourceId: base64Decode(item['id'] as String),
            name: item['name'] as String,
            unavailable: item['unavailable'] == true,
          ),
      ],
    );
  }

  @override
  Future<frb.BridgeManualBackupReceipt> crateApiPrepareManualBackup({
    required BigInt hostHandle,
    required BigInt sessionHandle,
    required BigInt epoch,
    required BigInt registration,
    required BigInt expectedRevision,
  }) async {
    await coreChannel.invokeMethod<void>('syntheticPrepareManualBackup', {
      'host': hostHandle.toInt(),
      'handle': sessionHandle.toInt(),
      'epoch': epoch.toInt(),
      'registration': registration.toInt(),
      'revision': expectedRevision.toInt(),
    });
    return frb.BridgeManualBackupReceipt(
      host: hostHandle,
      sessionHandle: sessionHandle,
      epoch: epoch,
      registration: registration,
      request: BigInt.from(71),
      revision: expectedRevision,
    );
  }

  @override
  Future<void> crateApiConfirmManualBackup({
    required BigInt hostHandle,
    required BigInt sessionHandle,
    required BigInt epoch,
    required BigInt registration,
    required BigInt request,
    required BigInt expectedRevision,
  }) async {
    await coreChannel.invokeMethod<void>('syntheticConfirmManualBackup', {
      'request': request.toInt(),
      'revision': expectedRevision.toInt(),
    });
  }

  @override
  Future<frb.BridgeManualBackupResult> crateApiRunManualBackup({
    required BigInt hostHandle,
    required BigInt sessionHandle,
    required BigInt epoch,
    required BigInt request,
    required BigInt registration,
    required BigInt expectedRevision,
    required bool reconcile,
  }) async {
    Map<String, dynamic>? raw;
    try {
      raw = await coreChannel.invokeMapMethod<String, dynamic>(
        'syntheticRunManualBackup',
        {
          'request': request.toInt(),
          'registration': registration.toInt(),
          'revision': expectedRevision.toInt(),
          'reconcile': reconcile,
        },
      );
    } on PlatformException catch (error) {
      throw switch (error.code) {
        'core_3' => frb.BridgeManualBackupError.locked,
        'core_4' => frb.BridgeManualBackupError.staleEpoch,
        'core_10' => frb.BridgeManualBackupError.conflict,
        'core_13' => frb.BridgeManualBackupError.storageUnavailable,
        _ => frb.BridgeManualBackupError.commitUncertain,
      };
    }
    return frb.BridgeManualBackupResult(
      host: hostHandle,
      sessionHandle: sessionHandle,
      epoch: epoch,
      request: request,
      registration: registration,
      revision: raw?['backedUp'] == true || raw?['readyToCreate'] == true
          ? expectedRevision
          : expectedRevision + BigInt.one,
      outcome: raw?['readyToCreate'] == true
          ? frb.BridgeManualBackupOutcome.readyToCreate
          : frb.BridgeManualBackupOutcome.created,
    );
  }

  @override
  Future<void> crateApiCancelManualBackup({
    required BigInt hostHandle,
    required BigInt request,
  }) async {
    await coreChannel.invokeMethod<void>('syntheticCancelManualBackup', {
      'request': request.toInt(),
    });
  }

  @override
  Future<frb.BridgeRecoveryCopyReceipt> crateApiPrepareRecoveryCopy({
    required BigInt hostHandle,
    required BigInt sourceHandle,
    required BigInt registration,
    required String password,
  }) async {
    bool? prepared;
    try {
      // Test-only Rust simulation. Product Native routes never receive a password.
      prepared = await coreChannel.invokeMethod<bool>(
        'syntheticPrepareRecoveryCopy',
        {
          'host': hostHandle.toInt(),
          'source': sourceHandle.toInt(),
          'registration': registration.toInt(),
          'password': password,
        },
      );
    } on PlatformException catch (error) {
      throw switch (error.code) {
        'core_1' => frb.BridgeRecoveryCopyError.invalidArgument,
        'core_2' => frb.BridgeRecoveryCopyError.invalidHandle,
        'core_3' => frb.BridgeRecoveryCopyError.locked,
        'core_4' => frb.BridgeRecoveryCopyError.staleEpoch,
        'core_5' => frb.BridgeRecoveryCopyError.invalidCredentials,
        'core_6' => frb.BridgeRecoveryCopyError.invalidDatabase,
        'core_7' => frb.BridgeRecoveryCopyError.unsupportedFormat,
        'core_9' => frb.BridgeRecoveryCopyError.resourceLimit,
        'core_10' => frb.BridgeRecoveryCopyError.conflict,
        'core_11' => frb.BridgeRecoveryCopyError.notFound,
        'core_13' => frb.BridgeRecoveryCopyError.storageUnavailable,
        'core_14' => frb.BridgeRecoveryCopyError.recoveryRequired,
        'core_15' => frb.BridgeRecoveryCopyError.commitUncertain,
        _ => frb.BridgeRecoveryCopyError.internal,
      };
    }
    if (prepared != true) throw frb.BridgeRecoveryCopyError.internal;
    return frb.BridgeRecoveryCopyReceipt(
      host: hostHandle,
      source: sourceHandle,
      registration: registration,
      request: BigInt.from(81),
      revision: BigInt.zero,
    );
  }

  @override
  Future<void> crateApiConfirmRecoveryCopy({
    required BigInt hostHandle,
    required BigInt sourceHandle,
    required BigInt registration,
    required BigInt request,
  }) async {
    await coreChannel.invokeMethod<void>('syntheticConfirmRecoveryCopy', {
      'host': hostHandle.toInt(),
      'source': sourceHandle.toInt(),
      'registration': registration.toInt(),
      'request': request.toInt(),
    });
  }

  @override
  Future<frb.BridgeRecoveryCopyResult> crateApiRunRecoveryCopy({
    required BigInt hostHandle,
    required BigInt sourceHandle,
    required BigInt request,
    required BigInt registration,
    required BigInt expectedRevision,
    required bool reconcile,
  }) async {
    Map<String, dynamic>? raw;
    try {
      raw = await coreChannel.invokeMapMethod<String, dynamic>(
        'syntheticRunRecoveryCopy',
        {
          'host': hostHandle.toInt(),
          'source': sourceHandle.toInt(),
          'request': request.toInt(),
          'registration': registration.toInt(),
          'revision': expectedRevision.toInt(),
          'reconcile': reconcile,
        },
      );
    } on PlatformException catch (error) {
      throw switch (error.code) {
        'core_2' => frb.BridgeRecoveryCopyError.invalidHandle,
        'core_3' => frb.BridgeRecoveryCopyError.locked,
        'core_4' => frb.BridgeRecoveryCopyError.staleEpoch,
        'core_10' => frb.BridgeRecoveryCopyError.conflict,
        'core_13' => frb.BridgeRecoveryCopyError.storageUnavailable,
        _ => frb.BridgeRecoveryCopyError.commitUncertain,
      };
    }
    return frb.BridgeRecoveryCopyResult(
      host: hostHandle,
      source: sourceHandle,
      request: request,
      registration: registration,
      revision: raw?['copied'] == true || raw?['readyToCreate'] == true
          ? expectedRevision
          : expectedRevision + BigInt.one,
      outcome: raw?['readyToCreate'] == true
          ? frb.BridgeRecoveryCopyOutcome.readyToCreate
          : frb.BridgeRecoveryCopyOutcome.created,
    );
  }

  @override
  Future<frb.BridgeRecoveryCopyCompletion> crateApiFinishRecoveryCopy({
    required BigInt hostHandle,
    required BigInt sourceHandle,
    required BigInt request,
    required BigInt registration,
    required BigInt expectedRevision,
  }) async {
    await coreChannel.invokeMethod<void>('syntheticFinishRecoveryCopy', {
      'host': hostHandle.toInt(),
      'source': sourceHandle.toInt(),
      'request': request.toInt(),
      'registration': registration.toInt(),
      'revision': expectedRevision.toInt(),
    });
    return frb.BridgeRecoveryCopyCompletion(
      host: hostHandle,
      source: sourceHandle,
      request: request,
      registration: registration,
      revision: expectedRevision,
    );
  }

  @override
  Future<void> crateApiCancelRecoveryCopy({
    required BigInt hostHandle,
    required BigInt request,
  }) async {
    await coreChannel.invokeMethod<void>('syntheticCancelRecoveryCopy', {
      'host': hostHandle.toInt(),
      'request': request.toInt(),
    });
  }

  @override
  Future<frb.BridgeSessionCopyReceipt> crateApiPrepareSessionCopy({
    required BigInt hostHandle,
    required BigInt sessionHandle,
    required BigInt epoch,
    required BigInt registration,
    required BigInt expectedRevision,
  }) async {
    await coreChannel.invokeMethod<void>('syntheticPrepareSessionCopy', {
      'host': hostHandle.toInt(),
      'handle': sessionHandle.toInt(),
      'epoch': epoch.toInt(),
      'registration': registration.toInt(),
      'revision': expectedRevision.toInt(),
    });
    return frb.BridgeSessionCopyReceipt(
      host: hostHandle,
      sessionHandle: sessionHandle,
      epoch: epoch,
      registration: registration,
      request: BigInt.from(71),
      revision: expectedRevision,
    );
  }

  @override
  Future<void> crateApiConfirmSessionCopy({
    required BigInt hostHandle,
    required BigInt sessionHandle,
    required BigInt epoch,
    required BigInt registration,
    required BigInt request,
    required BigInt expectedRevision,
  }) async {
    await coreChannel.invokeMethod<void>('syntheticConfirmSessionCopy', {
      'host': hostHandle.toInt(),
      'handle': sessionHandle.toInt(),
      'epoch': epoch.toInt(),
      'registration': registration.toInt(),
      'request': request.toInt(),
      'revision': expectedRevision.toInt(),
    });
  }

  @override
  Future<frb.BridgeSessionCopyResult> crateApiRunSessionCopy({
    required BigInt hostHandle,
    required BigInt sessionHandle,
    required BigInt epoch,
    required BigInt request,
    required BigInt registration,
    required BigInt expectedRevision,
    required bool reconcile,
  }) async {
    Map<String, dynamic>? raw;
    try {
      raw = await coreChannel.invokeMapMethod<String, dynamic>(
        'syntheticRunSessionCopy',
        {
          'host': hostHandle.toInt(),
          'handle': sessionHandle.toInt(),
          'epoch': epoch.toInt(),
          'request': request.toInt(),
          'registration': registration.toInt(),
          'revision': expectedRevision.toInt(),
          'reconcile': reconcile,
        },
      );
    } on PlatformException catch (error) {
      throw switch (error.code) {
        'core_1' => frb.BridgeSessionCopyError.invalidArgument,
        'core_2' => frb.BridgeSessionCopyError.invalidHandle,
        'core_3' => frb.BridgeSessionCopyError.locked,
        'core_4' => frb.BridgeSessionCopyError.staleEpoch,
        'core_7' => frb.BridgeSessionCopyError.unsupportedFormat,
        'core_10' => frb.BridgeSessionCopyError.conflict,
        'core_11' => frb.BridgeSessionCopyError.notFound,
        'core_9' => frb.BridgeSessionCopyError.resourceLimit,
        'core_13' => frb.BridgeSessionCopyError.storageUnavailable,
        'core_14' => frb.BridgeSessionCopyError.recoveryRequired,
        _ => frb.BridgeSessionCopyError.commitUncertain,
      };
    }
    return frb.BridgeSessionCopyResult(
      host: hostHandle,
      sessionHandle: sessionHandle,
      epoch: epoch,
      request: request,
      registration: registration,
      revision: raw?['copied'] == true || raw?['readyToCreate'] == true
          ? expectedRevision
          : expectedRevision + BigInt.one,
      outcome: raw?['readyToCreate'] == true
          ? frb.BridgeSessionCopyOutcome.readyToCreate
          : frb.BridgeSessionCopyOutcome.created,
    );
  }

  @override
  Future<void> crateApiCancelSessionCopy({
    required BigInt hostHandle,
    required BigInt request,
  }) async {
    await coreChannel.invokeMethod<void>('syntheticCancelSessionCopy', {
      'host': hostHandle.toInt(),
      'request': request.toInt(),
    });
  }

  @override
  Future<frb.BridgeSessionCopyCompletion> crateApiFinishSessionCopy({
    required BigInt hostHandle,
    required BigInt sessionHandle,
    required BigInt epoch,
    required BigInt request,
    required BigInt registration,
    required BigInt expectedRevision,
  }) async {
    await coreChannel.invokeMethod<void>('syntheticFinishSessionCopy', {
      'host': hostHandle.toInt(),
      'handle': sessionHandle.toInt(),
      'epoch': epoch.toInt(),
      'request': request.toInt(),
      'registration': registration.toInt(),
      'revision': expectedRevision.toInt(),
    });
    return frb.BridgeSessionCopyCompletion(
      host: hostHandle,
      sessionHandle: sessionHandle,
      epoch: epoch,
      request: request,
      registration: registration,
      revision: expectedRevision,
    );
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
    await coreChannel.invokeMethod<void>('abandonRecoveryUnlock', {
      'host': hostHandle.toInt(),
      'handle': sessionHandle.toInt(),
      'epoch': epoch.toInt(),
      'writer': writer.toInt(),
    });
  }

  final safeSaveExpectedRevisions = <BigInt>[];
  @override
  Future<frb.BridgeBackupList> crateApiQueryBackupList({
    required frb.BridgeBackupReadRequest request,
    required BigInt offset,
    required int limit,
  }) async {
    final raw = await coreChannel.invokeMethod<String>('syntheticBackupList', {
      'registration': request.registration.toInt(),
      'offset': offset.toInt(),
      'limit': limit,
    });
    final all = (jsonDecode(raw!) as List).cast<Map<String, dynamic>>();
    return frb.BridgeBackupList(
      registration: request.registration,
      sourceEpoch: request.sourceEpoch,
      total: BigInt.from(all.length),
      offset: offset,
      items: [
        for (
          var i = offset.toInt();
          i < all.length && i < offset.toInt() + limit;
          i++
        )
          frb.BridgeBackupItem(
            name: all[i]['name'] as String,
            bytes: BigInt.from(all[i]['bytes'] as int),
            unixSeconds: BigInt.from(all[i]['unixSeconds'] as int),
            kind: all[i]['kind'] == 'highRisk'
                ? frb.BridgeBackupKind.highRisk
                : frb.BridgeBackupKind.automatic,
            entryToken: BigInt.from(i + 1),
          ),
      ],
    );
  }

  @override
  Future<frb.BridgeBackupVerification> crateApiVerifyBackup({
    required frb.BridgeBackupReadRequest request,
    required BigInt entryToken,
    required String password,
  }) async {
    final raw = await coreChannel.invokeMethod<String>(
      'syntheticBackupVerify',
      {
        'registration': request.registration.toInt(),
        'entryToken': entryToken.toInt(),
        'password': password,
      },
    );
    final value = jsonDecode(raw!) as Map;
    return frb.BridgeBackupVerification(
      registration: request.registration,
      sourceEpoch: request.sourceEpoch,
      name: value['name'] as String?,
      total: BigInt.from(value['total'] as int),
      verifiedToken: BigInt.from(13),
    );
  }

  @override
  Future<frb.BridgeBackupRestoreResult> crateApiRestoreVerifiedBackup({
    required frb.BridgeSafeSaveRequest request,
    required frb.BridgeBackupReadRequest read,
    required BigInt verifiedToken,
    required BigInt expectedRevision,
    required int retentionLimit,
    required String password,
  }) async {
    try {
      await coreChannel.invokeMethod<bool>('syntheticTypedBackupRestore', {
        'host': request.hostHandle.toInt(),
        'writer': request.writer.toInt(),
        'handle': request.sessionHandle.toInt(),
        'epoch': request.epoch.toInt(),
        'writeRegistration': request.registration.toInt(),
        'source': read.sourceHandle.toInt(),
        'sourceEpoch': read.sourceEpoch.toInt(),
        'readRegistration': read.registration.toInt(),
        'readHandle': read.sessionHandle?.toInt(),
        'readEpoch': read.epoch?.toInt(),
        'verifiedToken': verifiedToken.toInt(),
        'expectedRevision': expectedRevision.toInt(),
        'retentionLimit': retentionLimit,
        'password': password,
      });
    } on PlatformException catch (e) {
      throw switch (e.code) {
        'core_5' => frb.BridgeBackupRestoreError.authenticationFailed,
        'core_10' => frb.BridgeBackupRestoreError.conflict,
        'core_13' => frb.BridgeBackupRestoreError.storageUnavailable,
        'core_14' => frb.BridgeBackupRestoreError.recoveryRequired,
        'core_16' => frb.BridgeBackupRestoreError.backupFailed,
        'core_4' => frb.BridgeBackupRestoreError.staleEpoch,
        _ => frb.BridgeBackupRestoreError.commitUncertain,
      };
    }
    return frb.BridgeBackupRestoreResult(
      host: request.hostHandle,
      writer: request.writer,
      sessionHandle: request.sessionHandle,
      epoch: request.epoch,
      readRegistration: read.registration,
      verifiedToken: verifiedToken,
    );
  }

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
            iconIndex: entry['iconIndex'] as int?, entryType: entry['entryType'] as String?, createdAt: null, modifiedAt: null,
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
          if (entry.targetGroup != null) 'group': entry.targetGroup,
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
    if (mutation.parent != null ||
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
      frb.BridgeEntryContentMutationKind.removeField => 'remove_field',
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
  Future<frb.BridgeSaveState> crateApiAddEntryAttachment({
    required frb.BridgeSafeSaveRequest request,
    required BigInt expectedRevision,
    required String id,
    required String attachmentToken,
  }) => _workspaceCall(
    'syntheticAddEntryAttachment',
    request,
    expectedRevision,
    {'id': id, 'token': attachmentToken},
  );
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
