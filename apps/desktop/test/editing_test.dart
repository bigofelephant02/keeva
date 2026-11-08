import 'package:keeplune/save_conflict_dialog.dart';
import 'package:keeplune_ui/keeplune_ui.dart' show KButton;
import 'package:keeplune/recent_vault_picker.dart';
import 'dart:async';
import 'dart:convert';

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart' show TargetPlatform;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:keeplune/main.dart';
import 'package:keeplune/application/window_session.dart';
import 'package:keeplune/application/action_registry.dart';
import 'package:keeplune/platform/composition.dart';
import 'package:keeplune/entry_detail_layout.dart';
import 'package:keeplune/entry_avatar.dart';
import 'package:keeplune/vault_sidebar.dart';

import 'flutter_test_config.dart' show syntheticRustApi;

class SyntheticCore {
  String unlockVaultName = 'Synthetic Vault',
      openedVaultName = 'synthetic.kdbx';
  Map? reportedInterface;
  Map<String, dynamic>? navigationLocation;
  Completer<Object?>? navigationCompletion;
  final List<Map> navigationWrites = [];

  bool failSavedCleanup = false;
  int savedCleanupCalls = 0;
  Completer<Object?>? savedCleanupCompletion;
  bool dirty = false, authorized = false, failEdit = false, failSave = false;
  bool cancelAuthorization = false;
  int recoveryDisposition = 0, recoveryPreparations = 0, recoveryCopies = 0;
  int recoveryCopySource = 1, recoveryCopyFrozenSource = 1;
  int recoveryCopyOutputRegistration = 83;
  String? recoveryCopyAttempt;
  Object? recoveryCheckScopeError;
  int recoveryCopyRuns = 0;
  int recoveryFinishCalls = 0, recoveryCompletionPreparations = 0;
  int recoveryFinishFailures = 0, recoveryCompletionFailures = 0;
  Completer<void>? recoveryFinishCompletion;
  int authorizations = 0;
  bool failRecoveryAuthentication = false;
  Completer<Object?>? recoveryPreparationCompletion;
  int opens = 0, saves = 0, discards = 0, reloads = 0;
  int discardPreparations = 0, discardScopeCloses = 0;
  int reloadExpectedDiscards = 1;
  int abandonedUnlocks = 0, revokedUnlocks = 0;
  bool existingUnlockGrant = false, failUnlockObserver = false;
  int unlockWriterAdmissions = 0;
  String? ordinaryUnlockTicket;
  bool conflictSave = false, denyDiscardInspection = false, failDiscard = false;
  final List<Map<String, String>> recents = [];
  String? recentID;
  bool failRecent = false, failRecentRead = false;
  int credentialChanges = 0;
  bool failCredentials = false,
      snapshotUnlocked = true,
      missingCredentialRevision = false;
  Map? credentialArguments;
  Completer<Object?>? credentialCompletion;
  bool readOnly = false, metadataUnavailable = false, cancelAttachment = false;
  int attachmentExports = 0, attachmentAdds = 0;
  Completer<Object?>? attachmentCompletion;
  final List<Map<String, dynamic>> attachmentItems = [
    {'name': 'synthetic.bin', 'bytes': 3},
  ];
  int clearedRecents = 0;
  Map<String, dynamic>? manualBackupResult = {'backedUp': true};
  bool failEditingStateRead = false;
  int manualBackups = 0;
  bool manualBackupPending = false, backupNeedsRecovery = false;
  bool automaticCheckSucceeds = false, invalidAutomaticCheck = false;
  int automaticOutputChecks = 0;
  int saveAsCalls = 0, saveAsChecks = 0, saveAsCancels = 0, savedCopyOpens = 0;
  final List<int?> observedCopyRevisions = [];
  bool savedCopyHandoffFailed = false, failSavedCopyOpen = false;
  bool persistentCopyFinishFailure = false;
  bool uncertainSaveAs = false, cancelSaveAsPanel = false;
  Completer<Object?>? saveAsCompletion;
  Completer<void>? sessionCopyPrepareCompletion;
  Completer<void>? automaticCheckCompletion;
  int? sessionCopyRevision;
  String? sessionCopySource;
  int sessionCopyRegistration = 69;
  bool sessionCopyCreated = false, sessionCopyFinished = false;
  bool sessionCopyHandoffFailedOnce = false;
  bool sessionCopyReconcileAbsent = false, sessionCopyCancelCheck = false;
  int sessionCopyCreateRuns = 0, sessionCopyReconcileRuns = 0;
  int sessionCopyHideCalls = 0,
      sessionCopyFinishCalls = 0,
      sessionCopyOpenCalls = 0;
  Completer<Object?>? saveCompletion;

  bool failMutation = false;
  bool failGeneration = false;
  bool invalidGeneration = false;
  int metadataVersion = 0;
  int historyTotal = 2, historyRevision = 0, historyReads = 0;
  Completer<Object?>? historyCompletion;
  int generations = 0;
  int generatedEntropyBits = 120;
  Map? generationOptions;
  String? editedFields, editedGroup, editedTags;
  List<String> removedAttachments = [];
  final List<String> stagedAttachmentTokens = [];
  Completer<Object?>? stageAttachmentCompletion;
  final List<String> appliedAttachmentTokens = [];
  final List<List<String>> createdAttachmentTokenBatches = [];
  int stagedAttachmentSequence = 0;
  int appliedAttachments = 0;
  List<String> entryTags = [];
  final Map<String, List<String>> entryTagsById = {};
  List<String> inheritedTags = [];
  int fieldEdits = 0;
  Completer<Object?>? generationCompletion;
  bool entryRecycled = false, entryDeleted = false;
  bool? recycleBinEnabled = true;
  String? entryGroupId;
  bool existingCustomField = false, secondCustomField = false;
  bool emptyCustomField = false;
  bool totpField = false;
  Map<String, dynamic>? selectedIcon;
  int totpReads = 0;
  int snapshotReads = 0;
  int pageReads = 0;
  String? pageFailure;
  String? snapshotFailure;
  Completer<Object?>? totpValidationCompletion;
  Completer<Object?>? mutationCompletion;
  int mutations = 0;
  int creates = 0, unlocks = 0, creationChecks = 0;
  int ordinaryUnlocks = 0, restoreUnlocks = 0, savedPublications = 0;
  bool restoredSessionActive = false, existingRecoveryWriteGrant = true;
  bool failRestoreAuthentication = false, conflictOnRestore = false;
  bool failStateAfterResumeSave = false;
  int restoreConflictDisposition = 3;
  Completer<void>? restoreUnlockCompletion;
  String? forcedSaveError;
  List<Map<String, dynamic>>? restoredEntries;
  int creationTargetSelections = 0,
      creationActivations = 0,
      creationScopeCloses = 0;
  bool cancelCreationTarget = false, creationCheckReady = false;
  bool creationConflict = false, creationActivationFailure = false;
  int creationPreparations = 0;
  String? creationAttempt;
  bool uncertainCreation = false;
  Map<dynamic, dynamic>? creationArguments, unlockArguments;
  Completer<Object?>? creationCompletion;
  String? lastGroup, lastTag;
  Map? lastMutation;
  final List<Map<String, dynamic>> groupItems = [
    {
      'id': 'root',
      'parent': null,
      'name': 'Synthetic root',
      'depth': 0,
      'entries': 1,
    },
  ];
  final List<Map<String, dynamic>> created = [];
  List<Map<String, dynamic>>? pagedEntries;
  final Set<String> favorites = {};
  bool nativePointerMeta = false, nativePointerShift = false;
  final List<String> recentEntries = [];
  List<Map> batchOperations = [];
  Completer<Object?>? editCompletion, openCompletion;
  Completer<Object?>? fieldReadCompletion;
  bool notifyRevocation = false;
  String expectedSource = 'synthetic-source';
  Future<Object?> handle(MethodCall call) async {
    final args = (call.arguments as Map?) ?? {};
    switch (call.method) {
      case 'preferences':
        // Most editor tests explicitly start with automatic recent opening disabled.
        return {
          'restoreRecentVault': false,
          'restoreNavigation': navigationLocation != null || navigationCompletion != null,
        };
      case 'navigationLocation':
        if (navigationCompletion != null) return navigationCompletion!.future;
        return navigationLocation;
      case 'rememberNavigation':
        expectSync(args['handle'], 1);
        expectSync(args['epoch'], 1);
        navigationWrites.add(Map.from(args['location'] as Map));
        return null;

      case 'interfaceState':
        reportedInterface = args;
        return true;
      case 'pointerModifiers':
        return {'meta': nativePointerMeta, 'shift': nativePointerShift};
      case 'clipboardContext':
        return 'synthetic-clipboard';
      case 'copyText':
        return true;
      case 'syntheticValidateTotpUri':
        if (totpValidationCompletion != null)
          return totpValidationCompletion!.future;
        return jsonEncode({
          'valid': (args['uri'] as String).startsWith('otpauth://totp/'),
        });
      case 'prepareRecoveryCopy':
        throw StateError(
          'Legacy recovery authentication business route forbidden',
        );
      case 'prepareRecoveryCopyScope':
        expectSync(args.keys.toSet(), {'selection', 'confirmation', 'attempt'});
        expectSync(args['selection'], expectedSource);
        expectSync(args['confirmation'], 97);
        recoveryCopyAttempt = args['attempt'] as String;
        recoveryCopyFrozenSource = recoveryCopySource;
        return {
          'host': 2,
          'source': recoveryCopyFrozenSource,
          'registration': 79,
          'selection': expectedSource,
          'ticket': recoveryCopyAttempt,
        };
      case 'syntheticPrepareRecoveryCopy':
        recoveryPreparations++;
        expectSync(args.keys.toSet(), {
          'host',
          'source',
          'registration',
          'password',
        });
        expectSync(args['host'], 2);
        expectSync(args['source'], recoveryCopyFrozenSource);
        expectSync(args['registration'], 79);
        if (recoveryPreparationCompletion != null)
          return recoveryPreparationCompletion!.future;
        if (failRecoveryAuthentication) throw PlatformException(code: 'core_5');
        return true;
      case 'adoptRecoveryCopyRequest':
        expectSync(args, {
          'host': 2,
          'source': recoveryCopyFrozenSource,
          'registration': 79,
          'request': 81,
          'ticket': recoveryCopyAttempt,
        });
        return true;
      case 'syntheticConfirmRecoveryCopy':
        expectSync(args, {
          'host': 2,
          'source': recoveryCopyFrozenSource,
          'registration': 79,
          'request': 81,
        });
        return null;
      case 'syntheticCancelRecoveryCopy':
        expectSync(args, {'host': 2, 'request': 81});
        return null;
      case 'endRecoveryCopyAuthentication':
        expectSync(args['ticket'], recoveryCopyAttempt);
        expectSync(
          args.keys.toSet(),
          args.containsKey('abandonRequest')
              ? {'ticket', 'abandonRequest'}
              : {'ticket'},
        );
        if (args.containsKey('abandonRequest'))
          expectSync(args['abandonRequest'], 81);
        return true;
      case 'prepareManualBackupScope':
        manualBackups++;
        expectSync(args['selection'], expectedSource);
        expectSync(args.containsKey('password'), isFalse);
        if (manualBackupResult == null) return null;
        return {
          'host': 2,
          'handle': 1,
          'epoch': 1,
          'registration': 69,
          'ticket': 'synthetic-manual-backup',
          'selection': expectedSource,
        };
      case 'adoptManualBackupRequest':
        expectSync(args['request'], 71);
        return true;
      case 'prepareManualBackupCheckScope':
        saveAsChecks++;
        expectSync(args, {'request': 71, 'ticket': 'synthetic-manual-backup'});
        return {
          'host': 2,
          'handle': 1,
          'epoch': 1,
          'registration': 70,
          'ticket': 'synthetic-manual-backup',
          'selection': expectedSource,
        };
      case 'endManualBackupSelection':
        expectSync(args, {'ticket': 'synthetic-manual-backup'});
        return true;
      case 'syntheticPrepareManualBackup':
        expectSync(args['revision'], historyRevision);
        return null;
      case 'syntheticConfirmManualBackup':
      case 'syntheticCancelManualBackup':
        expectSync(args['request'], 71);
        return null;
      case 'syntheticRunManualBackup':
        expectSync(args['request'], 71);
        expectSync(args['revision'], historyRevision);
        if (args['reconcile'] == true) {
          if (args['registration'] == 69) {
            automaticOutputChecks++;
            if (!automaticCheckSucceeds)
              throw PlatformException(code: 'save_as_pending');
          }
          return invalidAutomaticCheck
              ? {'unexpected': true}
              : {'backedUp': true};
        }
        if (manualBackupPending)
          throw PlatformException(code: 'save_as_pending', message: '备份结果尚未确认');
        return manualBackupResult;
      case 'prepareSessionCopyScope':
        saveAsCalls++;
        expectSync(args.keys.toSet(), {'host', 'handle', 'epoch', 'selection'});
        expectSync(args['host'], 2);
        expectSync(args['handle'], 1);
        expectSync(args['epoch'], 1);
        expectSync(args['selection'], expectedSource);
        if (cancelSaveAsPanel) return null;
        sessionCopySource = expectedSource;
        sessionCopyRegistration = 69;
        sessionCopyCreated = false;
        sessionCopyFinished = false;
        sessionCopyHandoffFailedOnce = false;
        return {
          'host': 2,
          'handle': 1,
          'epoch': 1,
          'selection': sessionCopySource,
          'registration': sessionCopyRegistration,
          'ticket': 'synthetic-session-copy',
        };
      case 'syntheticPrepareSessionCopy':
        await sessionCopyPrepareCompletion?.future;
        expectSync(args.keys.toSet(), {
          'host',
          'handle',
          'epoch',
          'registration',
          'revision',
        });
        expectSync(args['host'], 2);
        expectSync(args['handle'], 1);
        expectSync(args['epoch'], 1);
        expectSync(args['registration'], sessionCopyRegistration);
        expectSync(args['revision'], historyRevision);
        sessionCopyRevision = args['revision'] as int;
        return null;
      case 'adoptSessionCopyRequest':
        expectSync(args.keys.toSet(), {
          'host',
          'handle',
          'epoch',
          'registration',
          'request',
          'ticket',
        });
        expectSync(args['host'], 2);
        expectSync(args['handle'], 1);
        expectSync(args['epoch'], 1);
        expectSync(args['registration'], sessionCopyRegistration);
        expectSync(args['request'], 71);
        expectSync(args['ticket'], 'synthetic-session-copy');
        return true;
      case 'syntheticConfirmSessionCopy':
        expectSync(args['request'], 71);
        expectSync(args['registration'], sessionCopyRegistration);
        expectSync(args['revision'], sessionCopyRevision);
        return null;
      case 'prepareSessionCopyCheckScope':
        saveAsChecks++;
        expectSync(args, {'ticket': 'synthetic-session-copy', 'request': 71});
        if (sessionCopyCancelCheck) return null;
        sessionCopyRegistration = 70;
        return {
          'host': 2,
          'handle': 1,
          'epoch': 1,
          'selection': sessionCopySource,
          'registration': sessionCopyRegistration,
          'ticket': 'synthetic-session-copy',
        };
      case 'syntheticRunSessionCopy':
        expectSync(args.keys.toSet(), {
          'host',
          'handle',
          'epoch',
          'request',
          'registration',
          'revision',
          'reconcile',
        });
        expectSync(args['host'], 2);
        expectSync(args['handle'], 1);
        expectSync(args['epoch'], 1);
        expectSync(args['request'], 71);
        expectSync(args['registration'], sessionCopyRegistration);
        expectSync(args['revision'], sessionCopyRevision);
        observedCopyRevisions.add(args['revision'] as int);
        if (args['reconcile'] == true) {
          sessionCopyReconcileRuns++;
        } else {
          sessionCopyCreateRuns++;
        }
        if (args['revision'] != historyRevision)
          throw PlatformException(code: 'core_10', message: '另存期间密码库状态已改变');
        if (args['reconcile'] == true && args['registration'] == 69) {
          automaticOutputChecks++;
          await automaticCheckCompletion?.future;
          if (!automaticCheckSucceeds && !sessionCopyReconcileAbsent)
            throw PlatformException(code: 'save_as_pending');
        }
        if (args['reconcile'] == true && sessionCopyReconcileAbsent) {
          expectSync(sessionCopyCreated, isFalse);
          return {'readyToCreate': true};
        }
        if (uncertainSaveAs &&
            args['reconcile'] != true &&
            (!sessionCopyReconcileAbsent || sessionCopyCreateRuns == 1))
          throw PlatformException(
            code: 'save_as_pending',
            message: '请检查同一位置的保存结果',
          );
        sessionCopyCreated = true;
        return {'copied': true};
      case 'prepareSessionCopyCompletion':
        expectSync(args, {'ticket': 'synthetic-session-copy', 'request': 71});
        expectSync(sessionCopyCreated, isTrue);
        return {
          'host': 2,
          'handle': 1,
          'epoch': 1,
          'selection': sessionCopySource,
          'registration': 72,
          'ticket': 'synthetic-session-copy',
        };
      case 'hideSessionCopyPresentation':
        sessionCopyHideCalls++;
        expectSync(args, {'ticket': 'synthetic-session-copy', 'request': 71});
        await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .handlePlatformMessage(
              coreChannel.name,
              const StandardMethodCodec().encodeMethodCall(
                const MethodCall('sessionRevoked'),
              ),
              (_) {},
            );
        return true;
      case 'syntheticFinishSessionCopy':
        sessionCopyFinishCalls++;
        expectSync(args['request'], 71);
        expectSync(args['registration'], 72);
        expectSync(args['revision'], sessionCopyRevision);
        expectSync(sessionCopyCreated, isTrue);
        if (persistentCopyFinishFailure ||
            (savedCopyHandoffFailed && !sessionCopyHandoffFailedOnce)) {
          sessionCopyHandoffFailedOnce = true;
          throw PlatformException(
            code: 'save_as_saved',
            message: '副本已保存，暂时无法完成切换',
          );
        }
        sessionCopyFinished = true;
        return null;
      case 'openSessionCopy':
        sessionCopyOpenCalls++;
        expectSync(args, {'ticket': 'synthetic-session-copy', 'request': 71});
        expectSync(sessionCopyCreated, isTrue);
        if (sessionCopyHandoffFailedOnce) savedCopyOpens++;
        if (failSavedCopyOpen) {
          expectedSource = 'failed-copy-source';
          await TestDefaultBinaryMessengerBinding
              .instance
              .defaultBinaryMessenger
              .handlePlatformMessage(
                coreChannel.name,
                const StandardMethodCodec().encodeMethodCall(
                  MethodCall('sourceChanging', expectedSource),
                ),
                (_) {},
              );
          throw PlatformException(
            code: 'saved_not_opened',
            message: '副本已保存，但暂时无法打开。请通过“打开密码库”选择副本。',
          );
        }
        if (saveAsCompletion != null) return saveAsCompletion!.future;
        expectedSource = 'copied-source';
        dirty = false;
        return {
          'name': 'copy.kdbx',
          'selection': expectedSource,
          'savedAs': true,
        };
      case 'syntheticCancelSessionCopy':
        expectSync(args, {'host': 2, 'request': 71});
        saveAsCancels++;
        return null;
      case 'endSessionCopySelection':
        expectSync(args, {'ticket': 'synthetic-session-copy'});
        return true;
      case 'openSavedRecoveryCopy':
      case 'saveRecoveryCopy':
      case 'checkRecoveryCopy':
      case 'cancelRecoveryCopy':
        throw StateError('Legacy recovery copy business route forbidden');
      case 'prepareRecoveryCopyOutputScope':
        expectSync(args, {
          'host': 2,
          'selection': expectedSource,
          'request': 81,
        });
        recoveryCopies++;
        recoveryCopyOutputRegistration = 83;
        if (cancelSaveAsPanel) return null;
        return {
          'host': 2,
          'source': recoveryCopyFrozenSource,
          'request': 81,
          'handle': 0,
          'epoch': 0,
          'registration': 83,
          'selection': expectedSource,
          'ticket': 'synthetic-recovery-copy-output',
        };
      case 'prepareRecoveryCopyCheckScope':
        expectSync(args, {
          'ticket': 'synthetic-recovery-copy-output',
          'request': 81,
        });
        saveAsChecks++;
        if (recoveryCheckScopeError != null) throw recoveryCheckScopeError!;
        recoveryCopyOutputRegistration = 84;
        return {
          'host': 2,
          'source': recoveryCopyFrozenSource,
          'request': 81,
          'handle': 0,
          'epoch': 0,
          'registration': 84,
          'selection': expectedSource,
          'ticket': 'synthetic-recovery-copy-output',
        };
      case 'syntheticRunRecoveryCopy':
        recoveryCopyRuns++;
        expectSync(args.keys.toSet(), {
          'host',
          'source',
          'request',
          'registration',
          'revision',
          'reconcile',
        });
        expectSync(args['host'], 2);
        expectSync(args['source'], recoveryCopyFrozenSource);
        expectSync(args['request'], 81);
        expectSync(args['registration'], recoveryCopyOutputRegistration);
        if (args['reconcile'] == true && args['registration'] == 83) {
          automaticOutputChecks++;
          if (!automaticCheckSucceeds)
            throw PlatformException(code: 'save_as_pending');
        }
        if (args['reconcile'] != true && uncertainSaveAs)
          throw PlatformException(
            code: 'save_as_pending',
            message: '请检查同一位置的保存结果',
          );
        return {'copied': true};
      case 'prepareRecoveryCopyCompletion':
        recoveryCompletionPreparations++;
        if (recoveryCompletionFailures > 0) {
          recoveryCompletionFailures--;
          throw PlatformException(code: 'file_access');
        }
        expectSync(args, {
          'ticket': 'synthetic-recovery-copy-output',
          'request': 81,
        });
        return {
          'host': 2,
          'source': recoveryCopyFrozenSource,
          'request': 81,
          'handle': 0,
          'epoch': 0,
          'registration': 85,
          'selection': expectedSource,
          'ticket': 'synthetic-recovery-copy-output',
        };
      case 'hideRecoveryCopyPresentation':
        expectSync(args, {
          'ticket': 'synthetic-recovery-copy-output',
          'request': 81,
        });
        return true;
      case 'syntheticFinishRecoveryCopy':
        recoveryFinishCalls++;
        if (recoveryFinishCompletion != null)
          await recoveryFinishCompletion!.future;
        if (recoveryFinishFailures > 0) {
          recoveryFinishFailures--;
          throw PlatformException(code: 'core_15');
        }
        expectSync(args, {
          'host': 2,
          'source': recoveryCopyFrozenSource,
          'request': 81,
          'registration': 85,
          'revision': 0,
        });
        if (savedCopyHandoffFailed) throw PlatformException(code: 'core_15');
        return null;
      case 'openRecoveryCopy':
        expectSync(args, {
          'ticket': 'synthetic-recovery-copy-output',
          'request': 81,
        });
        savedCopyOpens++;
        if (failSavedCopyOpen) {
          expectedSource = 'failed-copy-source';
          await TestDefaultBinaryMessengerBinding
              .instance
              .defaultBinaryMessenger
              .handlePlatformMessage(
                coreChannel.name,
                const StandardMethodCodec().encodeMethodCall(
                  MethodCall('sourceChanging', expectedSource),
                ),
                (_) {},
              );
          throw PlatformException(
            code: 'saved_not_opened',
            message: '副本已保存，但暂时无法打开。请通过“打开密码库”选择副本。',
          );
        }
        expectedSource = 'copied-source';
        dirty = false;
        await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .handlePlatformMessage(
              coreChannel.name,
              const StandardMethodCodec().encodeMethodCall(
                MethodCall('sourceChanging', expectedSource),
              ),
              (_) {},
            );
        return {
          'name': 'copy.kdbx',
          'selection': expectedSource,
          'savedAs': true,
        };
      case 'endRecoveryCopySelection':
        expectSync(args['request'], 81);
        expectSync(
          args.keys.toSet(),
          args.containsKey('ticket') ? {'request', 'ticket'} : {'request'},
        );
        if (args.containsKey('ticket'))
          expectSync(args['ticket'], 'synthetic-recovery-copy-output');
        saveAsCancels++;
        return true;
      case 'syntheticChangeMasterPassword':
        credentialChanges++;
        credentialArguments = args;
        if (credentialCompletion != null) return credentialCompletion!.future;
        if (failCredentials)
          throw PlatformException(code: 'core_13', message: '无法安全保留新凭据，请重试');
        dirty = true;
        historyRevision++;
        return {'dirty': true, 'authorized': true, 'revision': historyRevision};
      case 'stageAttachment':
        expectSync(args, {'handle': 1, 'epoch': 1});
        if (cancelAttachment) return null;
        if (stageAttachmentCompletion != null) {
          await stageAttachmentCompletion!.future;
        }
        final index = ++stagedAttachmentSequence;
        final token = index == 1 ? 'staged-token' : 'staged-token-$index';
        stagedAttachmentTokens.add(token);
        return {
          'token': token,
          'name': index == 1 ? 'draft.bin' : 'draft-$index.bin',
          'bytes': 4,
        };
      case 'applyStagedAttachment':
        appliedAttachments++;
        appliedAttachmentTokens.add(args['token'] as String);
        stagedAttachmentTokens.remove(args['token']);
        dirty = true;
        return {'dirty': true, 'authorized': true};
      case 'discardStagedAttachment':
        stagedAttachmentTokens.remove(args['token']);
        return null;
      case 'syntheticDiscardStagedAttachments':
        stagedAttachmentTokens.removeWhere((args['tokens'] as List).contains);
        return null;
      case 'discardStagedAttachments':
        stagedAttachmentTokens.clear();
        return null;
      case 'syntheticEntryAttachments':
        if (args['revision'] != historyRevision)
          throw PlatformException(code: 'core_10');
        return jsonEncode({
          'epoch': 1,
          'revision': historyRevision,
          'total': attachmentItems.length,
          'attachments': attachmentItems
              .skip((args['offset'] as int?) ?? 0)
              .take((args['limit'] as int?) ?? 100)
              .toList(),
          'offset': args['offset'] ?? 0,
        });
      case 'prepareAttachmentExportScope':
        expectSync(args['host'], 2);
        expectSync(args['handle'], 1);
        expectSync(args['epoch'], 1);
        expectSync(args['selection'], expectedSource);
        expectSync(args.keys.toSet(), {
          'host',
          'handle',
          'epoch',
          'selection',
          'suggestedName',
        });
        return {'host': 2, 'handle': 1, 'epoch': 1, 'registration': 59};
      case 'closeAttachmentExportScope':
        expectSync(args, {'host': 2, 'registration': 59});
        return true;
      case 'syntheticTypedAttachmentExport':
        attachmentExports++;
        expectSync(args.keys.toSet(), {
          'host',
          'handle',
          'epoch',
          'registration',
          'id',
          'name',
          'revision',
        });
        expectSync(args['host'], 2);
        expectSync(args['handle'], 1);
        expectSync(args['epoch'], 1);
        expectSync(args['registration'], 59);
        expectSync(args['revision'], historyRevision);
        expectSync(args['id'] is String, isTrue);
        expectSync(args['name'] is String, isTrue);
        return true;
      case 'syntheticAddEntryAttachment':
        attachmentAdds++;
        expectSync(args.containsKey('data'), isFalse);
        if (attachmentCompletion != null) return attachmentCompletion!.future;
        expectSync(stagedAttachmentTokens.remove(args['token']), true);
        attachmentItems.add({'name': 'added.bin', 'bytes': 4});
        historyRevision++;
        historyTotal++;
        dirty = true;
        return {'dirty': true, 'authorized': true};
      case 'recentVaults':
        if (failRecentRead)
          throw PlatformException(code: 'file_access', message: '无法读取最近记录');
        return recents;
      case 'clearRecentVaults':
        clearedRecents++;
        recents.clear();
        return null;
      case 'openRecent':
        if (failRecent)
          throw PlatformException(
            code: 'file_access',
            message: '文件授权已过期，请重新选择',
          );
        recentID = args['id'] as String;
        opens++;
        return {'name': 'recent.kdbx', 'selection': expectedSource};
      case 'open':
        opens++;
        if (opens > 1 && openCompletion != null) return openCompletion!.future;
        return {
          'name': openedVaultName,
          'selection': expectedSource,
          'recovery': recoveryDisposition,
          if (metadataUnavailable)
            'readOnlyNotice':
                '当前以只读方式打开，暂时无法检查此前未保存的修改。请检查本机存储空间与权限，然后重新打开以恢复编辑。',
        };
      case 'testUnlockSelection':
        return {'selection': expectedSource};
      case 'prepareRestoreUnlock':
        expectSync(args['selection'], expectedSource);
        return {
          'host': 2,
          'source': 1,
          'selection': expectedSource,
          'requestEditable': true,
          'ticket': 'synthetic-unlock-ticket',
          'registration': 55,
        };
      case 'prepareUnlock':
        expectSync(args.keys.toSet(), {'selection', 'attempt'});
        expectSync(args['selection'], expectedSource);
        ordinaryUnlockTicket = args['attempt'] as String;
        return {
          'host': 2,
          'source': 1,
          'selection': expectedSource,
          'requestEditable': !metadataUnavailable,
          'ticket': ordinaryUnlockTicket,
          'unlockAttempt': 73,
          if (existingUnlockGrant) 'existingGrantRegistration': 62,
        };
      case 'adoptUnlockEditing':
        if (failUnlockObserver)
          throw PlatformException(code: 'observer', message: '无法接纳此次解锁');
        expectSync(args, {
          'ticket': ordinaryUnlockTicket,
          'selection': expectedSource,
          'host': 2,
          'source': 1,
          'registration': 62,
          'handle': 1,
          'epoch': 1,
          'writer': 17,
          'authority': 23,
          'reusedWriter': false,
        });
        authorized = true;
        return true;
      case 'endUnlockEditingScope':
      case 'endRestoreUnlockScope':
        return true;
      case 'activateUnlocked':
        expectSync(args['selection'], expectedSource);
        if (args['ticket'] == ordinaryUnlockTicket) {
          expectSync(args['unlockAttempt'], 73);
        } else {
          expectSync(args.containsKey('unlockAttempt'), false);
        }
        expectSync(
          [
            ordinaryUnlockTicket,
            'synthetic-unlock-ticket',
          ].contains(args['ticket']),
          true,
        );
        if (existingUnlockGrant &&
            args['ticket'] == ordinaryUnlockTicket &&
            args['editable'] == true) {
          expectSync(args['registration'], 62);
          expectSync(args['writer'], 17);
          expectSync(args['authority'], 23);
        }
        return true;
      case 'revokeUnlocked':
        revokedUnlocks++;
        return true;
      case 'abandonRecoveryUnlock':
      case 'abandonUnlock':
        abandonedUnlocks++;
        return null;
      case 'unlock':
        unlocks++;
        if (args['restore'] == true) {
          restoreUnlocks++;
          if (restoreUnlockCompletion != null)
            await restoreUnlockCompletion!.future;
          if (conflictOnRestore) {
            recoveryDisposition = restoreConflictDisposition;
            throw PlatformException(code: 'core_10');
          }
          if (failRestoreAuthentication)
            throw PlatformException(code: 'core_5');
          dirty = true;
          authorized = true;
          restoredSessionActive = true;
          if (restoredEntries != null) pagedEntries = restoredEntries;
        } else {
          ordinaryUnlocks++;
        }
        unlockArguments = args;
        expectSync(args['selection'] == expectedSource, isTrue);
        return {
          'host': 2,
          'handle': 1,
          'epoch': 1,
          'editable': !readOnly && !metadataUnavailable,
          'selection': expectedSource,
          'vaultName': unlockVaultName,
          if (args['restore'] == true) ...{'writer': 17, 'authority': 23},
        };
      case 'prepareRecoveryReadScope':
        expectSync(args['selection'], expectedSource);
        if (metadataUnavailable) return null;
        return {
          'host': 2,
          'source': 1,
          'registration': 67,
          'selection': expectedSource,
        };
      case 'closeRecoveryReadScope':
        expectSync(args['registration'], 67);
        return true;
      case 'syntheticRecoveryState':
        expectSync(args, {'host': 2, 'source': 1, 'registration': 67});
        return recoveryDisposition;
      case 'createVault':
      case 'recoverCreation':
      case 'cancelCreate':
        throw StateError('Legacy creation business route forbidden');
      case 'prepareCreationScope':
        expectSync(args.keys.toSet(), {'selection', 'filename', 'attempt'});
        expectSync(args['selection'], expectedSource);
        creationTargetSelections++;
        creationAttempt = args['attempt'] as String;
        if (cancelCreationTarget) return null;
        return {
          'host': 2,
          'registration': 103,
          'basename': 'created.kdbx',
          'selection': expectedSource,
          'ticket': creationAttempt,
        };
      case 'renewCreationScope':
        expectSync(args, {
          'host': 2,
          'request': 101,
          'attempt': creationAttempt,
        });
        return {
          'host': 2,
          'registration': 103,
          'basename': 'created.kdbx',
          'selection': expectedSource,
          'ticket': creationAttempt,
        };
      case 'syntheticPrepareVaultCreation':
        creationPreparations++;
        creationArguments = args;
        return true;
      case 'syntheticQueryVaultCreation':
        return true;
      case 'syntheticRunVaultCreation':
        if (creationConflict) throw PlatformException(code: 'core_10');
        if (args['reconcile'] == true) {
          creationChecks++;
          return creationCheckReady
              ? {'readyToCreate': true}
              : {'created': true};
        }
        creates++;
        if (creationCompletion != null) return creationCompletion!.future;
        if (uncertainCreation)
          throw PlatformException(code: 'core_15', message: '创建未确认');
        return {'created': true};
      case 'syntheticCancelVaultCreation':
        return true;
      case 'endCreationScope':
        creationScopeCloses++;
        expectSync(args, {'attempt': creationAttempt});
        return true;
      case 'activateCreatedVault':
        expectSync(args, {
          'host': 2,
          'request': 101,
          'registration': 103,
          'attempt': creationAttempt,
        });
        creationActivations++;
        if (creationActivationFailure)
          throw PlatformException(
            code: 'created_not_opened',
            message: '密码库已创建，但未能打开。请使用“打开密码库”选择它。',
          );
        expectedSource = 'created-source';
        authorized = true;
        dirty = false;
        await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .handlePlatformMessage(
              coreChannel.name,
              const StandardMethodCodec().encodeMethodCall(
                MethodCall('sourceChanging', expectedSource),
              ),
              (_) {},
            );
        return {'name': 'created.kdbx', 'selection': expectedSource};
      case 'syntheticVaultSettings':
        return {
          'epoch': 1,
          'revision': historyRevision,
          'name': unlockVaultName,
          'history_max_items': 10,
          'history_max_size': 6291456,
          'recycle_bin_enabled': recycleBinEnabled,
          'recycle_bin_group': 'synthetic-bin',
        };
      case 'writeStatus':
        return jsonEncode({'epoch': 1});
      case 'editingState':
        if (failEditingStateRead)
          throw PlatformException(code: 'state', message: '无法读取密码库状态，请重试');
        return {
          'dirty': dirty,
          'authorized': authorized,
          'needsRecovery': backupNeedsRecovery,
          if (!missingCredentialRevision) 'revision': historyRevision,
        };
      case 'selectVaultWriteScope':
        if (args['handle'] == null && existingRecoveryWriteGrant) {
          return {'grantOnly': true, 'selection': expectedSource};
        }
        final allowed = await handle(
          MethodCall('syntheticSelectWriteDirectory', call.arguments),
        );
        if (allowed != true) return null;
        if (args['handle'] == null)
          return {'grantOnly': true, 'selection': expectedSource};
        return {
          'host': 2,
          'source': 1,
          'handle': 1,
          'epoch': 1,
          'registration': 61,
          'selection': expectedSource,
          'ticket': 'synthetic-editing-authorization',
        };
      case 'adoptEditingAuthorization':
        expectSync(args['registration'], 61);
        expectSync(args['writer'], 17);
        expectSync(args['authority'], 23);
        return true;
      case 'closeEditingAuthorizationScope':
        expectSync(args['registration'], 61);
        return true;
      case 'syntheticTypedEditingAuthorization':
        expectSync(args['host'], 2);
        expectSync(args['source'], 1);
        if (args['registration'] == 62 && existingUnlockGrant) {
          unlockWriterAdmissions++;
        } else {
          expectSync(args['registration'], 61);
        }
        expectSync(args['handle'], 1);
        expectSync(args['epoch'], 1);
        if (args['revision'] != historyRevision)
          throw PlatformException(code: 'core_10');
        return true;
      case 'syntheticSelectWriteDirectory':
        authorizations++;
        if (cancelAuthorization) return false;
        authorized = true;
        return true;
      case 'groups':
        return jsonEncode({
          'epoch': 1,
          'total': groupItems.length,
          'groups': groupItems,
        });
      case 'mutate':
        mutations++;
        if (failMutation)
          throw PlatformException(code: 'storage', message: '无法保留新内容，请重试');
        if (mutationCompletion != null) return mutationCompletion!.future;
        final mutation = jsonDecode(args['mutation'] as String) as Map;
        lastMutation = mutation;
        if (mutation['kind'] == 'remove_attachment') {
          attachmentItems.removeWhere(
            (item) => item['name'] == mutation['name'],
          );
          historyRevision++;
          historyTotal++;
        }
        if (mutation['kind'] == 'delete_history') {
          historyTotal--;
          historyRevision++;
        }
        if (mutation['kind'] == 'restore_history') {
          historyTotal++;
          historyRevision++;
        }
        if (mutation['kind'] == 'batch') {
          batchOperations = (mutation['operations'] as List).cast<Map>();
          if (batchOperations.any(
            (operation) => operation['kind'] == 'trash_entry',
          ))
            entryRecycled = true;
        }
        if (mutation['kind'] == 'trash_entry') {
          entryRecycled = true;
          if (!groupItems.any((g) => g['id'] == 'bin'))
            groupItems.add({
              'id': 'bin',
              'parent': 'root',
              'name': '回收站',
              'depth': 1,
              'entries': 1,
              'recycle_bin': true,
              'recycled': true,
            });
        }
        if (mutation['kind'] == 'restore_entry') entryRecycled = false;
        if (mutation['kind'] == 'delete_entry' ||
            (mutation['kind'] == 'empty_recycle_bin' && entryRecycled))
          entryDeleted = true;
        if (mutation['kind'] == 'create_group')
          groupItems.add({
            'id': 'created-group',
            'parent': mutation['parent'] ?? 'root',
            'name': mutation['name'],
            'depth': 1,
            'entries': 0,
          });
        if (mutation['kind'] == 'rename_group')
          groupItems.firstWhere((g) => g['id'] == mutation['id'])['name'] =
              mutation['name'];
        if (mutation['kind'] == 'create_entry') {
          final fields = mutation['fields'] as List;
          created.add({
            'id': 'created-entry',
            'title': fields.firstWhere(
              (f) => f['name'] == 'Title',
              orElse: () => {'value': '条目'},
            )['value'],
            'username': 'Synthetic user',
          });
        }
        dirty = true;
        return {'dirty': true, 'authorized': true};
      case 'groupPage':
        lastGroup = args['group'] as String;
        return jsonEncode({
          'epoch': 1,
          'total': args['group'] == 'bin' && entryRecycled && !entryDeleted
              ? 1
              : created.length,
          'entries': args['group'] == 'bin' && entryRecycled && !entryDeleted
              ? [
                  {
                    'id': 'synthetic-id',
                    'title': 'Synthetic title',
                    'username': 'Synthetic user',
                  },
                ]
              : created,
        });
      case 'tagPage':
        lastTag = args['tag'] as String;
        return jsonEncode({
          'epoch': 1,
          'total': 1,
          'entries': [
            {
              'id': 'synthetic-id',
              'title': 'Synthetic title',
              'username': 'Synthetic user',
            },
          ],
        });
      case 'page':
        pageReads++;
        if (pageFailure != null) throw PlatformException(code: pageFailure!);
        if (pagedEntries != null) {
          final start = args['offset'] as int;
          return jsonEncode({
            'epoch': 1,
            'total': pagedEntries!.length,
            'entries': pagedEntries!.skip(start).take(100).toList(),
          });
        }
        return jsonEncode({
          'epoch': 1,
          'total': (entryRecycled || entryDeleted ? 0 : 1) + created.length,
          'entries': [
            ...created,
            if (!entryRecycled && !entryDeleted)
              {
                'id': 'synthetic-id',
                'title': 'Synthetic title',
                'username': 'Synthetic user',
              },
          ],
        });
      case 'syntheticGeneratePassword':
      case 'syntheticGeneratePassphrase':
        generations++;
        generationOptions = args;
        if (generationCompletion != null) return generationCompletion!.future;
        if (invalidGeneration) throw PlatformException(code: 'core_1');
        if (failGeneration) throw PlatformException(code: 'core_255');
        return jsonEncode({
          'epoch': 1,
          'revision': historyRevision,
          'entropyBits': args['mode'] == 'phrase' ? 77 : generatedEntropyBits,
          'value': args['mode'] == 'phrase'
              ? List.filled(args['words'] as int, 'synthetic').join(' ')
              : List.filled(
                  (args['length'] as int) ~/ 4 + 1,
                  'G7s!',
                ).join().substring(0, args['length'] as int),
        });
      case 'syntheticHistoryPage':
        if (args['revision'] != historyRevision)
          throw PlatformException(code: 'core_10');
        return jsonEncode({
          'epoch': 1,
          'revision': historyRevision,
          'total': historyTotal,
          'offset': args['offset'] ?? 0,
          'history': [
            for (
              var i = historyTotal - 1 - ((args['offset'] as int?) ?? 0);
              i >= 0 &&
                  i >
                      historyTotal -
                          1 -
                          ((args['offset'] as int?) ?? 0) -
                          ((args['limit'] as int?) ?? 100);
              i--
            )
              {
                'index': i,
                'modified': '2026-01-02T03:04:05Z',
                'fields': 2,
                'attachments': 1,
              },
          ],
        });
      case 'syntheticHistoryDetail':
        if (args['revision'] != historyRevision)
          throw PlatformException(code: 'core_10');
        return jsonEncode({
          'epoch': 1,
          'revision': historyRevision,
          'index': args['index'],
          'tags': entryTags,
          'fields': [
            {'name': 'Title', 'protected': false},
            {'name': 'Password', 'protected': true},
          ],
        });
      case 'syntheticHistoryField':
        if (args['revision'] != historyRevision)
          throw PlatformException(code: 'core_10');
        historyReads++;
        if (historyCompletion != null) return historyCompletion!.future;
        return jsonEncode({
          'epoch': 1,
          'revision': historyRevision,
          'value': 'synthetic old protected value',
        });
      case 'detail':
        return jsonEncode({
          'epoch': 1,
          'revision': historyRevision,
          'icon': selectedIcon,
          'tags': entryTagsById[args['id']] ?? entryTags,
          'inheritedTags': inheritedTags,
          'location': {
            'group': entryRecycled ? 'bin' : entryGroupId,
            'name': entryRecycled
                ? 'Recycle Bin'
                : entryGroupId == null
                ? null
                : 'Work',
            'recycled': entryRecycled,
          },
          'fields': [
            {'name': 'Title', 'protected': false},
            {'name': 'Password', 'protected': true},
            if (totpField) {'name': 'otp', 'protected': true},
            if (existingCustomField)
              {'name': 'Synthetic custom', 'protected': true},
            if (secondCustomField)
              {'name': 'Synthetic second', 'protected': true},
            if (emptyCustomField)
              {'name': 'Synthetic empty', 'protected': false, 'empty': true},
          ],
        });
      case 'entryMetadata':
        return {
          'version': metadataVersion,
          'favorites': favorites.toList(),
          'recent': recentEntries,
        };
      case 'compareAndSetEntryMetadata':
        if (args['version'] != metadataVersion) {
          throw PlatformException(code: 'metadata_conflict');
        }
        favorites
          ..clear()
          ..addAll((args['favorites'] as List).cast<String>());
        recentEntries
          ..clear()
          ..addAll((args['recent'] as List).cast<String>());
        metadataVersion++;
        return {
          'version': metadataVersion,
          'favorites': favorites.toList(),
          'recent': recentEntries,
        };
      case 'syntheticQueryEntryTotp':
        totpReads++;
        expectSync((args['id'] as String).isNotEmpty, isTrue);
        final sampled = clock.now().millisecondsSinceEpoch ~/ 1000;
        return jsonEncode({
          'epoch': 1,
          'revision': historyRevision,
          'code': '94287082',
          'digits': 8,
          'period': 30,
          'expires_in': 30 - sampled % 30,
          'sampled_at': sampled,
          'valid_until': sampled + 30 - sampled % 30,
        });
      case 'syntheticEntryField':
        if (args['revision'] != historyRevision)
          throw PlatformException(code: 'core_10');
        if (fieldReadCompletion != null) return fieldReadCompletion!.future;
        return jsonEncode({
          'epoch': 1,
          'revision': historyRevision,
          'value': args['field'] == 'Title'
              ? 'Synthetic title'
              : 'synthetic-secret',
        });
      case 'syntheticCommitEntryWorkspace':
        if (args['id'] == null) {
          mutations++;
          if (failMutation) throw PlatformException(code: 'storage');
          if (mutationCompletion != null) return mutationCompletion!.future;
          final fields = jsonDecode(args['fields'] as String) as List;
          final tokens = (args['attachmentTokens'] as List).cast<String>();
          expectSync(tokens.every(stagedAttachmentTokens.contains), isTrue);
          createdAttachmentTokenBatches.add(List.of(tokens));
          stagedAttachmentTokens.removeWhere(tokens.contains);
          lastMutation = {
            'kind': 'create_entry',
            'fields': fields,
            'group': args['group'],
            'tags': args['tags'] == null
                ? []
                : jsonDecode(args['tags'] as String),
          };
          created.add({
            'id': 'created-entry',
            'title': fields.firstWhere(
              (f) => f['name'] == 'Title',
              orElse: () => {'value': '条目'},
            )['value'],
            'username': 'Synthetic user',
          });
          historyRevision = (args['revision'] as int) + 1;
          dirty = true;
          return {'dirty': true, 'authorized': true};
        }
        fieldEdits++;
        editedFields = args['fields'] as String;
        removedAttachments =
            (args['removeAttachments'] as List?)?.cast<String>() ?? [];
        editedGroup = args['group'] as String?;
        editedTags = args['tags'] as String?;
        if (failEdit)
          throw PlatformException(code: 'storage', message: '无法保留修改，请重试');
        if (editCompletion != null) return editCompletion!.future;
        final tokens =
            (args['attachmentTokens'] as List?)?.cast<String>() ?? [];
        expectSync(tokens.every(stagedAttachmentTokens.contains), isTrue);
        appliedAttachmentTokens.addAll(tokens);
        stagedAttachmentTokens.removeWhere(tokens.contains);
        historyRevision = (args['revision'] as int) + 1;
        dirty = true;
        return {'dirty': true, 'authorized': true};
      case 'reload':
        expectSync(discards, reloadExpectedDiscards);
        reloads++;
        expectedSource = 'reloaded-source';
        await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .handlePlatformMessage(
              coreChannel.name,
              const StandardMethodCodec().encodeMethodCall(
                MethodCall('sourceChanging', expectedSource),
              ),
              (_) {},
            );
        return {'name': 'synthetic.kdbx', 'selection': expectedSource};
      case 'syntheticSaveState':
        if (missingCredentialRevision) return null;
        return {
          'epoch': 1,
          'revision': dirty && historyRevision == 0 ? 1 : historyRevision,
          'savedRevision': dirty ? 0 : historyRevision,
          'dirty': dirty,
        };
      case 'syntheticStructuralHistory':
        return {
          'epoch': 1,
          'revision': historyRevision,
          'savedRevision': historyRevision,
          'cursor': 1,
          'canUndo': false,
          'canRedo': false,
          'pending': false,
        };
      case 'saveScopeIdentity':
        expectSync(args, {'handle': 1, 'epoch': 1});
        return {
          'host': 2,
          'writer': 17,
          'handle': 1,
          'epoch': 1,
          'registration': 23,
          'backupEnabled': true,
          'backupLimit': 12,
        };
      case 'refreshSavedLocation':
        expectSync(args.keys.toSet(), {
          'host',
          'writer',
          'handle',
          'epoch',
          'revision',
          'vaultName',
          'vaultNameVerified',
        });
        expectSync(args['host'], 2);
        expectSync(args['writer'], 17);
        expectSync(args['vaultNameVerified'] is bool, true);
        expectSync(args['handle'], 1);
        expectSync(args['epoch'], 1);
        return true;
      case 'save':
        expectSync(args['handle'] == 1 && args['epoch'] == 1, isTrue);
        saves++;
        if (saveCompletion != null) await saveCompletion!.future;
        if (forcedSaveError != null)
          throw PlatformException(code: forcedSaveError!);
        if (conflictSave)
          throw PlatformException(code: 'core_10', message: '文件状态已改变');
        if (failSave)
          throw PlatformException(code: 'storage', message: '保存失败，请重试');
        dirty = false;
        savedPublications++;
        if (restoredSessionActive) {
          recoveryDisposition = 2;
          if (failStateAfterResumeSave) failEditingStateRead = true;
        }
        return {
          'dirty': false,
          'authorized': true,
          'revision': historyRevision,
        };
      case 'prepareCleanupRecoveryScope':
        expectSync(args, {'selection': expectedSource});
        return {
          'host': 2,
          'source': 1,
          'registration': 57,
          'selection': expectedSource,
        };
      case 'closeCleanupRecoveryScope':
        expectSync(args, {'registration': 57});
        return true;
      case 'syntheticTypedRecoveryCleanup':
        savedCleanupCalls++;
        expectSync(args, {'host': 2, 'source': 1, 'registration': 57});
        if (savedCleanupCompletion != null)
          await savedCleanupCompletion!.future;
        if (failSavedCleanup) throw PlatformException(code: 'core_10');
        recoveryDisposition = 0;
        return true;
      case 'prepareDiscard':
      case 'discard':
        throw StateError('Legacy discard business route forbidden');
      case 'prepareRecoveryDiscardScope':
        expectSync(args.keys.toSet(), {'selection', 'attempt'});
        expectSync(args['selection'], expectedSource);
        return {
          'host': 2,
          'source': recoveryCopySource,
          'registration': 96,
          'selection': expectedSource,
          'ticket': args['attempt'],
        };
      case 'endRecoveryDiscardScope':
        discardScopeCloses++;
        return true;
      case 'syntheticPrepareRecoveryDiscard':
        discardPreparations++;
        if (denyDiscardInspection)
          throw PlatformException(code: 'file_access', message: '无法读取原文件');
        return true;
      case 'syntheticExecuteRecoveryDiscard':
        if (failDiscard)
          throw PlatformException(code: 'core_10', message: '确认已失效，较新的修改仍保留');
        expectSync(args['ticket'], 97);
        dirty = false;
        discards++;
        return true;
      case 'revokeDiscardPresentation':
        expectSync(args['ticket'], 97);
        if (notifyRevocation)
          await TestDefaultBinaryMessengerBinding
              .instance
              .defaultBinaryMessenger
              .handlePlatformMessage(
                coreChannel.name,
                const StandardMethodCodec().encodeMethodCall(
                  const MethodCall('sessionRevoked'),
                ),
                (_) {},
              );
        return true;
      case 'snapshot':
        snapshotReads++;
        if (snapshotFailure != null)
          throw PlatformException(code: snapshotFailure!);
        return jsonEncode({
          'sessions': [
            {'handle': 1, 'epoch': 1, 'unlocked': snapshotUnlocked},
          ],
        });
      default:
        return null;
    }
  }
}

Future<void> openCredentials(WidgetTester tester) async {
  await tester.tap(find.byTooltip('密码库操作'));
  await tester.pumpAndSettle();
  await tester.tap(find.text('当前密码库设置…'));
  await tester.pumpAndSettle();
  await tester.tap(find.text('修改主密码…'));
  await tester.pumpAndSettle();
}

class TaskOutputRetryCore extends SyntheticCore {
  TaskOutputRetryCore(this.output, this.checked);
  final String output, checked;
  final outputRuns = <bool>[];
  @override
  Future<Object?> handle(MethodCall call) async {
    if (call.method == output) {
      final check = (call.arguments as Map)['reconcile'] == true;
      outputRuns.add(check);
      if (outputRuns.length <= 2) throw PlatformException(code: 'core_13');
      if (outputRuns.length == 4 && checked.startsWith('retry-')) {
        automaticCheckSucceeds = true;
        await super.handle(call);
        throw PlatformException(code: 'core_13');
      }
      if (outputRuns.length == 5 && checked == 'retry-unknown')
        throw PlatformException(code: 'core_13');
      if (check) {
        if (checked == 'foreign') return {'unexpected': true};
        if (checked == 'locked') throw PlatformException(code: 'core_4');
        if (checked == 'missing' ||
            (outputRuns.length == 3 && checked.startsWith('retry-')))
          return {'readyToCreate': true};
      }
      automaticCheckSucceeds = true;
      return super.handle(call);
    }
    return super.handle(call);
  }
}

Future<void> prepare(
  WidgetTester tester,
  SyntheticCore core, {
  bool selectEntry = true,
}) async {
  tester.view.physicalSize = const Size(1120, 760);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(coreChannel, core.handle);
  addTearDown(
    () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(coreChannel, null),
  );
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        platformServicesProvider.overrideWithValue(
          createPlatformServices(TargetPlatform.macOS, nativeWindowChrome: false),
        ),
      ],
      child: const KeepluneApp(),
    ),
  );
  await tester.tap(find.byKey(const Key('open')));
  await tester.pumpAndSettle();
  await tester.enterText(find.byKey(const Key('password')), 'synthetic-only');
  await tester.tap(find.byKey(const Key('unlock')));
  await tester.pumpAndSettle();
  if (core.entryRecycled) {
    await tester.tap(find.byKey(const ValueKey('group-bin')));
    await tester.pumpAndSettle();
  }
  if (selectEntry) {
    await tester.tap(find.text('Synthetic title'));
    await tester.pumpAndSettle();
  }
}

Future<void> openEntryAction(WidgetTester tester, String label) async {
  await tester.tap(find.byKey(const Key('entry-more-actions')));
  await tester.pumpAndSettle();
  await tester.tap(find.text(label));
  await tester.pumpAndSettle();
}

Future<void> startEdit(WidgetTester tester, {String field = 'Title'}) async {
  await tester.tap(find.byKey(const Key('edit-entry-workspace')));
  await tester.pumpAndSettle();
  await tester.enterText(
    find.byKey(Key('workspace-$field')),
    'synthetic-change',
  );
}

Future<void> openGenerator(WidgetTester tester) async {
  await tester.ensureVisible(find.byKey(const Key('open-password-generator')));
  await tester.tap(find.byKey(const Key('open-password-generator')));
  await tester.pumpAndSettle();
}

Future<void> apply(WidgetTester tester) async {
  await tester.tap(find.byKey(const Key('workspace-save')));
  await tester.pumpAndSettle();
}

Future<void> stageGroup(WidgetTester tester, SyntheticCore core) async {
  core.failSave = true;
  await tester.tap(find.byKey(const Key('new-group')));
  await tester.pumpAndSettle();
  await tester.enterText(
    find.byKey(const Key('new-name')),
    'Synthetic pending group',
  );
  await tester.tap(find.byKey(const Key('apply-create')));
  await tester.pumpAndSettle();
  expect(find.textContaining('尚未写入密码库'), findsOneWidget);
  await tester.tap(find.text('保留修改并关闭'));
  await tester.pumpAndSettle();
  core.failSave = false;
  core.saves = 0;
}

Future<Object?> requestWindowCloseFromNative() {
  final reply = Completer<Object?>();
  unawaited(
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .handlePlatformMessage(
          coreChannel.name,
          const StandardMethodCodec().encodeMethodCall(
            const MethodCall('requestClose'),
          ),
          (bytes) => reply.complete(
            bytes == null
                ? null
                : const StandardMethodCodec().decodeEnvelope(bytes),
          ),
        ),
  );
  return reply.future;
}

void main() {
  testWidgets('clean window close needs no save or discard work', (
    tester,
  ) async {
    final core = SyntheticCore();
    await prepare(tester, core);
    final close = requestWindowCloseFromNative();
    await tester.pumpAndSettle();
    expect(await close, true);
    expect(core.saves + core.discardPreparations + core.discards, 0);
  });
  testWidgets('window close waits for one automatic submitted save', (
    tester,
  ) async {
    final core = SyntheticCore();
    await prepare(tester, core);
    await stageGroup(tester, core);
    core.saveCompletion = Completer<Object?>();
    final close = requestWindowCloseFromNative();
    var replied = false;
    unawaited(close.then((_) => replied = true));
    await tester.pump();
    expect(core.saves, 1);
    expect(replied, isFalse);
    expect(find.text('保存对密码库的修改？'), findsNothing);
    final duplicate = requestWindowCloseFromNative();
    await tester.pump();
    expect(await duplicate, false);
    expect(core.saves, 1);
    core.saveCompletion!.complete(null);
    await tester.pumpAndSettle();
    expect(await close, true);
    expect(core.discards + core.discardPreparations, 0);
  });
  testWidgets('failed automatic window close keeps submitted content open', (
    tester,
  ) async {
    final core = SyntheticCore();
    await prepare(tester, core);
    await stageGroup(tester, core);
    core.failSave = true;
    final close = requestWindowCloseFromNative();
    await tester.pumpAndSettle();
    expect(await close, false);
    expect(core.saves, 1);
    expect(core.dirty, true);
    expect(core.discards + core.discardPreparations, 0);
    expect(find.text('无法保存密码库，请检查空间与权限后重试'), findsOneWidget);
  });
  testWidgets(
    'locking during automatic leave-save prevents the pending switch',
    (tester) async {
      final core = SyntheticCore();
      await prepare(tester, core);
      await stageGroup(tester, core);
      core.saveCompletion = Completer<Object?>();
      await tester.tap(find.byKey(const Key('open')));
      await tester.pump();
      expect(core.saves, 1);
      await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .handlePlatformMessage(
            coreChannel.name,
            const StandardMethodCodec().encodeMethodCall(
              const MethodCall('locked'),
            ),
            (_) {},
          );
      await tester.pump();
      core.saveCompletion!.complete(null);
      await tester.pumpAndSettle();
      expect(core.opens, 1);
      expect(find.byKey(const Key('password')), findsOneWidget);
      expect(core.discards + core.discardPreparations, 0);
    },
  );
  for (final discard in [false, true]) {
    testWidgets(
      'native window close resolves an unsaved workspace explicitly: discard=$discard',
      (tester) async {
        final core = SyntheticCore();
        await prepare(tester, core);
        await startEdit(tester);
        final input = tester
            .widget<TextField>(find.byKey(const Key('workspace-Title')))
            .controller!;
        final close = requestWindowCloseFromNative();
        await tester.pumpAndSettle();
        expect(find.text('放弃未保存的草稿？'), findsOneWidget);
        await tester.tap(find.text(discard ? '放弃草稿' : '继续编辑'));
        await tester.pumpAndSettle();
        expect(await close, discard);
        expect(core.saves, 0);
        expect(core.discards, 0);
        if (!discard) {
          expect(input.text, 'synthetic-change');
          expect(find.byKey(const Key('workspace-save')), findsOneWidget);
        } else {
          expect(find.byKey(const Key('workspace-save')), findsNothing);
        }
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }
  testWidgets(
    'native window close leaves an unchanged workspace without a discard prompt',
    (tester) async {
      final core = SyntheticCore();
      await prepare(tester, core);
      await tester.tap(find.byKey(const Key('edit-entry-workspace')));
      await tester.pumpAndSettle();
      final close = requestWindowCloseFromNative();
      await tester.pumpAndSettle();
      expect(await close, isTrue);
      expect(find.text('放弃未保存的草稿？'), findsNothing);
      expect(core.saves, 0);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  for (final trigger in ['command', 'system', 'detach']) {
    testWidgets(
      'lock presentation retains readable database name: trigger=$trigger',
      (tester) async {
        final core = SyntheticCore()..unlockVaultName = 'Personal.kdbx';
        await prepare(tester, core, selectEntry: false);
        if (trigger == 'system') {
          await TestDefaultBinaryMessengerBinding
              .instance
              .defaultBinaryMessenger
              .handlePlatformMessage(
                coreChannel.name,
                const StandardMethodCodec().encodeMethodCall(
                  const MethodCall('locked'),
                ),
                (_) {},
              );
        } else if (trigger == 'detach') {
          final scope = ProviderScope.containerOf(
            tester.element(find.byKey(const Key('lock'))), listen: false,
          );
          final session = scope.read(windowSessionProvider);
          tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.detached);
          final retired = session.value.session == null;
          tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
          expect(retired, isTrue);
        } else {
          await tester.tap(find.byKey(const Key('lock')));
        }
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('password')), findsOneWidget);
        expect(find.text('Personal.kdbx'), findsOneWidget);
        expect(find.text('synthetic'), findsNothing);
        expect(find.text('Synthetic title'), findsNothing);
        expect(
          tester
              .widget<TextField>(find.byKey(const Key('password')))
              .controller!
              .text,
          isEmpty,
        );
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }
  testWidgets(
    'lock presentation falls back to filename only when database name is empty',
    (tester) async {
      final core = SyntheticCore()..unlockVaultName = '  ';
      await prepare(tester, core, selectEntry: false);
      await tester.tap(find.byKey(const Key('lock')));
      await tester.pumpAndSettle();
      expect(find.text('synthetic'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
  testWidgets(
    'lock presentation does not retain the previous database name after another file is selected',
    (tester) async {
      final core = SyntheticCore()..unlockVaultName = 'Previous vault';
      await prepare(tester, core, selectEntry: false);
      await tester.tap(find.byKey(const Key('lock')));
      await tester.pumpAndSettle();
      expect(find.text('Previous vault'), findsOneWidget);
      core.openedVaultName = 'another.kdbx';
      await tester.tap(find.byKey(const Key('open')));
      await tester.pumpAndSettle();
      expect(find.text('another'), findsOneWidget);
      expect(find.text('Previous vault'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('unlock restores a remembered group without opening an entry', (
    tester,
  ) async {
    final core = SyntheticCore()
      ..navigationLocation = {'section': 'group', 'group': 'root'};
    await prepare(tester, core, selectEntry: false);
    expect(core.lastGroup, 'root');
    expect(find.byKey(const Key('entry-workspace')), findsNothing);
    expect(core.navigationWrites.last, {'section': 'group', 'group': 'root'});
    await tester.tap(find.widgetWithText(VaultSidebarItem, '全部条目'));
    await tester.pumpAndSettle();
    expect(core.navigationWrites.last, {'section': 'all'});
    await tester.pumpWidget(const SizedBox.shrink());
  });
  testWidgets('a deleted remembered group falls back to all entries', (
    tester,
  ) async {
    final core = SyntheticCore()
      ..navigationLocation = {'section': 'group', 'group': 'deleted'};
    await prepare(tester, core, selectEntry: false);
    expect(core.lastGroup, isNull);
    expect(core.navigationWrites.last, {'section': 'all'});
    expect(
      tester.widget<VaultSidebarItem>(find.widgetWithText(VaultSidebarItem, '全部条目')).selected,
      isTrue,
    );
    await tester.pumpWidget(const SizedBox.shrink());
  });
  testWidgets('remembered favorites restore without persisting search text', (
    tester,
  ) async {
    final core = SyntheticCore()..navigationLocation = {'section': 'favorites'};
    core.favorites.add('synthetic-id');
    await prepare(tester, core, selectEntry: false);
    expect(
      tester
          .widget<VaultSidebarItem>(find.byKey(const Key('favorites-filter')))
          .selected,
      isTrue,
    );
    await tester.enterText(
      find.byKey(const Key('filter')),
      'synthetic-private-query',
    );
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    expect(
      core.navigationWrites.every(
        (value) => value.length == 1 && value['section'] == 'favorites',
      ),
      isTrue,
    );
    await tester.tap(find.byKey(const Key('recent-filter')));
    await tester.pumpAndSettle();
    expect(core.navigationWrites.last, {'section': 'recent'});
    await tester.pumpWidget(const SizedBox.shrink());
  });
  testWidgets('late remembered navigation cannot repopulate a locked session', (
    tester,
  ) async {
    final core = SyntheticCore()..navigationCompletion = Completer<Object?>();
    await prepare(tester, core, selectEntry: false);
    await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .handlePlatformMessage(
          coreChannel.name,
          const StandardMethodCodec().encodeMethodCall(
            const MethodCall('sessionRevoked'),
          ),
          (_) {},
        );
    await tester.pumpAndSettle();
    core.navigationCompletion!.complete({'section': 'favorites'});
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('open')), findsWidgets);
    expect(find.byKey(const Key('unlock')), findsNothing);
    expect(find.byKey(const Key('favorites-filter')), findsNothing);
    expect(core.navigationWrites, isEmpty);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  Future<void> welcome(WidgetTester tester, SyntheticCore core) async {
    tester.view.physicalSize = const Size(520, 652);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(coreChannel, core.handle);
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(coreChannel, null),
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          platformServicesProvider.overrideWithValue(
            createPlatformServices(TargetPlatform.macOS),
          ),
        ],
        child: const KeepluneApp(),
      ),
    );
    await tester.pumpAndSettle();
  }

  void requestRecent() {
    unawaited(
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .handlePlatformMessage(
            coreChannel.name,
            const StandardMethodCodec().encodeMethodCall(
              const MethodCall('openRecentRequested'),
            ),
            (_) {},
          ),
    );
  }

  testWidgets(
    'native recent menu opens a locked vault from welcome without credentials',
    (tester) async {
      final core = SyntheticCore()
        ..recents.add({'id': 'recent-native', 'name': 'Personal.kdbx'});
      await welcome(tester, core);
      expect(core.opens + core.unlocks, 0);
      requestRecent();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('最近打开的密码库'), findsOneWidget);
      expect(core.reportedInterface?['blocked'], isTrue);
      requestRecent();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('最近打开的密码库'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(core.recentID, 'recent-native');
      expect(core.opens, 1);
      expect(core.unlocks, 0);
      expect(find.byKey(const Key('password')), findsOneWidget);
    },
  );
  testWidgets('cancelling the recent picker keeps the welcome page', (
    tester,
  ) async {
    final core = SyntheticCore()
      ..recents.add({'id': 'recent-native', 'name': 'Personal.kdbx'});
    await welcome(tester, core);
    final passwordFields = find.byKey(const Key('password')).evaluate().length;
    requestRecent();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(core.opens + core.unlocks, 0);
    expect(find.byType(RecentVaultPicker), findsNothing);
    expect(find.byKey(const Key('password')), findsNWidgets(passwordFields));
    expect(core.reportedInterface?['blocked'], isFalse);
  });
  testWidgets('recent picker empty state performs no file open', (
    tester,
  ) async {
    final core = SyntheticCore();
    await welcome(tester, core);
    requestRecent();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('尚无最近打开的密码库。'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(core.opens + core.unlocks, 0);
  });
  testWidgets(
    'recent picker can retry unavailable metadata without opening a file',
    (tester) async {
      final core = SyntheticCore()..failRecentRead = true;
      await welcome(tester, core);
      requestRecent();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      final retry = find.descendant(
        of: find.byType(RecentVaultPicker),
        matching: find.text('重试'),
      );
      expect(retry, findsOneWidget);
      core.failRecentRead = false;
      core.recents.add({'id': 'retried', 'name': 'Retried.kdbx'});
      await tester.tap(retry);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Retried.kdbx'), findsOneWidget);
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(core.opens + core.unlocks, 0);
      expect(tester.takeException(), isNull);
    },
  );
  for (final mode in [
    'success',
    'pending',
    'dirty',
    'cancel',
    'invalid',
    'state-error',
  ]) {
    testWidgets('manual backup keeps source session: $mode', (tester) async {
      final core = SyntheticCore();
      await prepare(tester, core);
      core.historyRevision = 7;
      core.manualBackupPending = mode == 'pending';
      if (mode == 'cancel') core.manualBackupResult = null;
      if (mode == 'invalid')
        core.manualBackupResult = {'name': 'unexpected-copy'};
      core.dirty = mode == 'dirty';
      core.failEditingStateRead = mode == 'state-error';
      unawaited(
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .handlePlatformMessage(
              coreChannel.name,
              const StandardMethodCodec().encodeMethodCall(
                MethodCall('manualBackupRequested', core.reportedInterface),
              ),
              (_) {},
            ),
      );
      await tester.pumpAndSettle();
      if (mode == 'pending') {
        expect(find.text('保存未完成'), findsOneWidget);
        await tester.tap(find.text('重试保存'));
        await tester.pumpAndSettle();
        expect(core.saveAsChecks, 1);
      }
      if (mode == 'invalid') {
        expect(find.text('保存未完成'), findsOneWidget);
        expect(find.text('备份已保存，当前密码库保持打开。'), findsNothing);
        await tester.tap(find.text('稍后'));
        await tester.pumpAndSettle();
      }
      expect(core.manualBackups, mode == 'state-error' ? 0 : 1);
      expect(core.saves, mode == 'dirty' ? 1 : 0);
      expect(core.saveAsCalls + core.savedCopyOpens, 0);
      expect(
        find.byKey(const Key('error')),
        mode == 'state-error' ? findsOneWidget : findsNothing,
      );
      expect(find.text('Synthetic title'), findsWidgets);
      expect(find.byKey(const Key('password')), findsNothing);
      if (mode == 'dirty') {
        expect(core.dirty, isFalse);
        expect(find.text('备份已保存，当前密码库保持打开。'), findsOneWidget);
      } else if (mode == 'success' || mode == 'pending') {
        expect(find.text('备份已保存，当前密码库保持打开。'), findsOneWidget);
      }
    });
  }

  for (final invalid in [false, true]) {
    testWidgets(
      'backup create ACK reconciliation validates its exact result: invalid=$invalid',
      (tester) async {
        final core = SyntheticCore()
          ..manualBackupPending = true
          ..automaticCheckSucceeds = true
          ..invalidAutomaticCheck = invalid;
        await prepare(tester, core);
        unawaited(
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .handlePlatformMessage(
                coreChannel.name,
                const StandardMethodCodec().encodeMethodCall(
                  MethodCall('manualBackupRequested', core.reportedInterface),
                ),
                (_) {},
              ),
        );
        await tester.pumpAndSettle();
        expect(core.manualBackups, 1);
        expect(core.automaticOutputChecks, 1);
        expect(core.saveAsChecks, 0);
        expect(find.text('保存未完成'), invalid ? findsOneWidget : findsNothing);
        expect(
          find.text('备份已保存，当前密码库保持打开。'),
          invalid ? findsNothing : findsOneWidget,
        );
        expect(core.saves + core.savedCopyOpens, 0);
      },
    );
  }
  testWidgets(
    'sidebar highlights only the active all favorites recent or tag view',
    (tester) async {
      final core = SyntheticCore();
      core.favorites.add('synthetic-id');
      await prepare(tester, core);
      bool allSelected() => tester
          .widget<VaultSidebarItem>(find.widgetWithText(VaultSidebarItem, '全部条目'))
          .selected;
      bool selected(String key) =>
          tester.widget<VaultSidebarItem>(find.byKey(Key(key))).selected;
      expect(allSelected(), isTrue);
      await tester.tap(find.byKey(const Key('recent-filter')));
      await tester.pumpAndSettle();
      expect(selected('recent-filter'), isTrue);
      expect(allSelected(), isFalse);
      await tester.tap(find.byKey(const Key('favorites-filter')));
      await tester.pumpAndSettle();
      expect(selected('favorites-filter'), isTrue);
      expect(selected('recent-filter'), isFalse);
      expect(allSelected(), isFalse);
      await tester.tap(find.byKey(const Key('tag-filter')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('tag-filter-input')),
        'shared',
      );
      await tester.tap(find.byKey(const Key('tag-filter-apply')));
      await tester.pumpAndSettle();
      expect(selected('tag-filter'), isTrue);
      expect(selected('favorites-filter'), isFalse);
      expect(selected('recent-filter'), isFalse);
      expect(allSelected(), isFalse);
      await tester.tap(find.widgetWithText(VaultSidebarItem, '全部条目'));
      await tester.pumpAndSettle();
      expect(allSelected(), isTrue);
      expect(selected('tag-filter'), isFalse);
      expect(selected('recent-filter'), isFalse);
      expect(selected('favorites-filter'), isFalse);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('retired page action cannot read a disposed window session', (
    tester,
  ) async {
    final core = SyntheticCore()
      ..pagedEntries = [
        for (var i = 0; i < 101; i++)
          {'id': 'synthetic-$i', 'title': 'Synthetic item $i', 'username': ''},
      ];
    await prepare(tester, core, selectEntry: false);
    final button = tester.widget<IconButton>(
      find.byWidgetPredicate(
        (widget) => widget is IconButton && widget.tooltip == '下一页条目',
      ),
    );
    await tester.pumpWidget(const SizedBox.shrink());
    button.onPressed!();
    await tester.pump();
    expect(tester.takeException(), isNull);
  });

  for (final failure in ['synthetic_page_transport', 'synthetic_page_locked']) {
    testWidgets(
      'default FRB page $failure has no fallback and clears stale counts and batch selection',
      (tester) async {
        final core = SyntheticCore()
          ..pagedEntries = [
            for (var i = 0; i < 101; i++)
              {
                'id': 'synthetic-$i',
                'title': 'Synthetic item $i',
                'username': '',
              },
          ];
        await prepare(tester, core, selectEntry: false);
        await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
        await tester.tap(find.byKey(const Key('entry-0')));
        await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
        await tester.pumpAndSettle();
        expect(find.text('已选择 1 个条目'), findsWidgets);
        final reads = core.pageReads;
        core.pageFailure = failure;
        await tester.tap(find.byTooltip('下一页条目'));
        await tester.pumpAndSettle();
        expect(core.pageReads, reads + 1);
        expect(
          find.text(
            failure == 'synthetic_page_locked'
                ? '密码库已锁定，请重新打开'
                : '无法读取条目列表，请重新打开密码库',
          ),
          findsOneWidget,
        );
        expect(find.text('0 个条目'), findsWidgets);
        expect(find.text('已选择 1 个条目'), findsNothing);
        expect(find.byTooltip('下一页条目'), findsNothing);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }

  testWidgets('deep KDBX groups stay reachable through disclosure', (
    tester,
  ) async {
    final core = SyntheticCore();
    core.groupItems.clear();
    for (var depth = 0; depth <= 9; depth++) {
      core.groupItems.add({
        'id': 'depth-$depth',
        'parent': depth == 0 ? null : 'depth-${depth - 1}',
        'name': 'Deep $depth',
        'depth': depth,
        'entries': 0,
        'has_children': depth < 9,
      });
    }
    await prepare(tester, core);
    await tester.tap(find.byKey(const Key('group-disclosure-depth-0')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('group-depth-1')), findsNothing);
    await tester.tap(find.byKey(const Key('group-disclosure-depth-0')));
    await tester.pumpAndSettle();
    await tester.drag(find.byType(ListView).first, const Offset(0, -330));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('group-depth-9')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
  testWidgets(
    'native toolbar routes sidebar and new entry through current session',
    (tester) async {
      final core = SyntheticCore();
      await prepare(tester, core);
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      Future<void> native(String name) async {
        await messenger.handlePlatformMessage(
          coreChannel.name,
          StandardMethodCodec().encodeMethodCall(MethodCall(name, core.reportedInterface)),
          (_) {},
        );
        await tester.pumpAndSettle();
      }

      expect(find.byKey(const Key('new-group')), findsOneWidget);
      await native('toggleSidebarRequested');
      expect(find.byKey(const Key('new-group')), findsNothing);
      await native('toggleSidebarRequested');
      expect(find.byKey(const Key('new-group')), findsOneWidget);
      await native('findRequested');
      final search = find.descendant(
        of: find.byKey(const Key('filter')),
        matching: find.byType(EditableText),
      );
      expect(tester.widget<EditableText>(search).focusNode.hasFocus, isTrue);
      await native('newEntryRequested');
      expect(find.byKey(const Key('workspace-Title')), findsOneWidget);
      await tester.enterText(
        find.byKey(const Key('workspace-Title')),
        'Draft stays here',
      );
      await native('toggleSidebarRequested');
      await native('newRequested');
      await native('saveAsRequested');
      expect(find.byKey(const Key('workspace-Title')), findsOneWidget);
      expect(
        tester
            .widget<TextField>(find.byKey(const Key('workspace-Title')))
            .controller!
            .text,
        'Draft stays here',
      );
      expect(core.saveAsCalls, 0);
      expect(core.mutations, 0);
    },
  );

  testWidgets('native save command commits the active entry workspace', (
    tester,
  ) async {
    final core = SyntheticCore();
    await prepare(tester, core);
    await tester.tap(find.byKey(const Key('edit-entry-workspace')));
    await tester.pumpAndSettle();
    expect(core.reportedInterface?['blocked'], isTrue);
    expect((core.reportedInterface?['commandAvailability'] as Map?)?['saveRequested'], isTrue);
    await tester.enterText(
      find.byKey(const Key('workspace-Title')),
      'Revised synthetic title',
    );
    await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .handlePlatformMessage(
          coreChannel.name,
          StandardMethodCodec().encodeMethodCall(
            MethodCall('saveRequested', core.reportedInterface),
          ),
          (_) {},
        );
    await tester.pumpAndSettle();
    expect((core.reportedInterface?['commandAvailability'] as Map?)?['saveRequested'], isFalse);
    expect(core.fieldEdits, 1);
    expect(core.saves, 1);
    expect(find.byKey(const Key('workspace-save')), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('native new entry command respects read-only session', (
    tester,
  ) async {
    final core = SyntheticCore()..readOnly = true;
    await prepare(tester, core);
    await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .handlePlatformMessage(
          coreChannel.name,
          StandardMethodCodec().encodeMethodCall(
            MethodCall('newEntryRequested', core.reportedInterface),
          ),
          (_) {},
        );
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('workspace-save')), findsNothing);
    expect(core.creates, 0);
    expect(core.authorizations, 0);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  Future<void> chooseSaveAs(WidgetTester tester) async {
    await tester.tap(find.byTooltip('密码库操作'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('另存为…'));
    await tester.pumpAndSettle();
  }

  testWidgets(
    'a verified saved copy remains usable when original recovery handoff fails',
    (tester) async {
      final core = SyntheticCore()..savedCopyHandoffFailed = true;
      await prepare(tester, core);
      await stageGroup(tester, core);
      await chooseSaveAs(tester);
      expect(find.text('保存未完成'), findsNothing);
      expect(core.sessionCopyFinishCalls, 2);
      expect(core.sessionCopyCreateRuns, 1);
      expect(find.text('Synthetic title'), findsNothing);
      expect(find.byKey(const Key('save')), findsNothing);
      expect(core.savedCopyOpens, 1);
      expect(core.discards + core.saveAsChecks + core.saves, 0);
      expect(find.byKey(const Key('password')), findsOneWidget);
    },
  );
  testWidgets('persistent ordinary copy finish failure retries only once', (
    tester,
  ) async {
    final core = SyntheticCore()..persistentCopyFinishFailure = true;
    await prepare(tester, core);
    await chooseSaveAs(tester);
    expect(core.sessionCopyFinishCalls, 2);
    expect(core.sessionCopyCreateRuns, 1);
    expect(core.saveAsChecks, 0);
    expect(find.text('副本已保存但暂时无法打开'), findsOneWidget);
    expect(find.text('打开已保存副本'), findsOneWidget);
    expect(find.text('重试打开'), findsNothing);
    expect(find.text('重试保存'), findsNothing);
    await tester.tap(find.text('打开已保存副本'));
    await tester.pumpAndSettle();
    expect(core.sessionCopyOpenCalls, 1);
    expect(core.sessionCopyFinishCalls, 2);
    expect(core.sessionCopyCreateRuns, 1);
    expect(core.saveAsChecks, 0);
    expect(find.byKey(const Key('password')), findsOneWidget);
  });
  for (final conflict in [false, true]) {
    testWidgets(
      'backup preserves submitted modifications when save fails: conflict=$conflict',
      (tester) async {
        final core = SyntheticCore();
        await prepare(tester, core);
        core.dirty = true;
        core.failSave = !conflict;
        core.conflictSave = conflict;
        unawaited(
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .handlePlatformMessage(
                coreChannel.name,
                const StandardMethodCodec().encodeMethodCall(
                  MethodCall('manualBackupRequested', core.reportedInterface),
                ),
                (_) {},
              ),
        );
        await tester.pumpAndSettle();
        expect(core.saves, 1);
        expect(core.manualBackups, 0);
        expect(core.dirty, isTrue);
        expect(find.text('Synthetic title'), findsWidgets);
        expect(find.byKey(const Key('error')), findsOneWidget);
      },
    );
  }
  for (final mode in ['needs-recovery', 'authorization-cancel', 'lock']) {
    testWidgets('backup automatic save stops safely: $mode', (tester) async {
      final core = SyntheticCore();
      await prepare(tester, core);
      core.dirty = true;
      core.backupNeedsRecovery = mode == 'needs-recovery';
      core.cancelAuthorization = mode == 'authorization-cancel';
      if (mode == 'lock') core.saveCompletion = Completer<Object?>();
      unawaited(
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .handlePlatformMessage(
              coreChannel.name,
              const StandardMethodCodec().encodeMethodCall(
                MethodCall('manualBackupRequested', core.reportedInterface),
              ),
              (_) {},
            ),
      );
      await tester.pumpAndSettle();
      if (mode == 'lock') {
        expect(core.saves, 1);
        await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .handlePlatformMessage(
              coreChannel.name,
              const StandardMethodCodec().encodeMethodCall(
                const MethodCall('sessionRevoked'),
              ),
              (_) {},
            );
        await tester.pumpAndSettle();
        core.saveCompletion!.complete(null);
        await tester.pumpAndSettle();
        expect(find.text('Synthetic title'), findsNothing);
      } else {
        expect(core.saves, 0);
        expect(core.dirty, isTrue);
        expect(find.text('Synthetic title'), findsWidgets);
      }
      expect(core.manualBackups, 0);
    });
  }
  testWidgets(
    'lost create ACK automatically confirms and opens the same copy',
    (tester) async {
      final core = SyntheticCore()
        ..uncertainSaveAs = true
        ..automaticCheckSucceeds = true;
      await prepare(tester, core);
      await chooseSaveAs(tester);
      expect(core.sessionCopyCreateRuns, 1);
      expect(core.sessionCopyReconcileRuns, 1);
      expect(core.saveAsCalls, 1);
      expect(core.saveAsChecks, 0);
      expect(core.sessionCopyFinishCalls, 1);
      expect(core.sessionCopyOpenCalls, 1);
      expect(find.text('保存未完成'), findsNothing);
    },
  );
  testWidgets('automatic absence check waits for a separate retry gesture', (
    tester,
  ) async {
    final core = SyntheticCore()
      ..uncertainSaveAs = true
      ..sessionCopyReconcileAbsent = true;
    await prepare(tester, core);
    await chooseSaveAs(tester);
    expect(core.sessionCopyCreateRuns, 1);
    expect(core.sessionCopyReconcileRuns, 1);
    expect(core.saveAsChecks, 0);
    expect(core.sessionCopyFinishCalls, 0);
    expect(find.text('重试保存'), findsOneWidget);
    await tester.tap(find.text('重试保存'));
    await tester.pumpAndSettle();
    expect(core.sessionCopyCreateRuns, 2);
    expect(core.sessionCopyReconcileRuns, 2);
    expect(core.sessionCopyOpenCalls, 1);
  });
  testWidgets(
    'lock during automatic check rejects its late Created without finish',
    (tester) async {
      final core = SyntheticCore()
        ..uncertainSaveAs = true
        ..automaticCheckSucceeds = true
        ..automaticCheckCompletion = Completer<void>();
      await prepare(tester, core);
      await tester.tap(find.byTooltip('密码库操作'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('另存为…'));
      await tester.pumpAndSettle();
      expect(core.automaticOutputChecks, 1);
      await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .handlePlatformMessage(
            coreChannel.name,
            const StandardMethodCodec().encodeMethodCall(
              const MethodCall('locked'),
            ),
            (_) {},
          );
      await tester.pump();
      core.automaticCheckCompletion!.complete();
      await tester.pumpAndSettle();
      expect(core.sessionCopyFinishCalls + core.sessionCopyOpenCalls, 0);
      expect(core.sessionCopyCreateRuns, 1);
      expect(core.sessionCopyReconcileRuns, 1);
      expect(find.byType(AlertDialog), findsNothing);
    },
  );
  testWidgets(
    'an uncertain copy cannot offer opening as a confirmed saved copy',
    (tester) async {
      final core = SyntheticCore()..uncertainSaveAs = true;
      await prepare(tester, core);
      await chooseSaveAs(tester);
      expect(find.text('打开已保存副本'), findsNothing);
      await tester.tap(find.text('取消另存'));
      await tester.pumpAndSettle();
      expect(core.savedCopyOpens, 0);
    },
  );
  testWidgets(
    'failed copy opening after source transfer reports saved file without an unusable retry',
    (tester) async {
      final core = SyntheticCore()
        ..savedCopyHandoffFailed = true
        ..failSavedCopyOpen = true;
      await prepare(tester, core);
      await chooseSaveAs(tester);
      expect(find.text('副本已保存但暂时无法打开'), findsNothing);
      expect(find.text('重试打开'), findsNothing);
      expect(find.text('打开已保存副本'), findsNothing);
      expect(find.text('重试保存'), findsNothing);
      expect(find.text('副本已保存，但暂时无法打开。请通过“打开密码库”选择副本。'), findsOneWidget);
      expect(find.byKey(const Key('open')), findsOneWidget);
      expect(core.sessionCopyCreateRuns, 1);
      expect(core.sessionCopyOpenCalls, 1);
      expect(core.savedCopyOpens, 1);
      expect(core.saveAsChecks + core.discards, 0);
    },
  );
  testWidgets(
    'lock suppresses a late saved copy open failure from the previous operation',
    (tester) async {
      final completion = Completer<Object?>();
      final core = SyntheticCore()..saveAsCompletion = completion;
      await prepare(tester, core);
      await tester.tap(find.byTooltip('密码库操作'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('另存为…'));
      await tester.pump();
      expect(core.sessionCopyOpenCalls, 1);
      await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .handlePlatformMessage(
            coreChannel.name,
            const StandardMethodCodec().encodeMethodCall(
              const MethodCall('locked'),
            ),
            (_) {},
          );
      await tester.pump();
      completion.completeError(
        PlatformException(
          code: 'saved_not_opened',
          message: 'synthetic late copy open error',
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('synthetic late copy open error'), findsNothing);
      expect(find.text('重试打开'), findsNothing);
      expect(core.sessionCopyOpenCalls, 1);
      expect(core.sessionCopyCreateRuns, 1);
    },
  );
  Future<void> lockedRecovery(
    WidgetTester tester,
    SyntheticCore core, {
    bool expectPrompt = true,
    bool settle = true,
  }) async {
    tester.view.physicalSize = const Size(1120, 760);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(coreChannel, core.handle);
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(coreChannel, null),
    );
    await tester.pumpWidget(ProviderScope(
      overrides: [
        platformServicesProvider.overrideWithValue(
          createPlatformServices(TargetPlatform.macOS, nativeWindowChrome: false),
        ),
      ],
      child: const KeepluneApp(),
    ));
    await tester.tap(find.byKey(const Key('open')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('password')),
      'synthetic-latest',
    );
    await tester.tap(find.byKey(const Key('unlock')));
    if (settle) {
      if (core.recoveryDisposition == 3 ||
          (core.conflictOnRestore && core.restoreConflictDisposition == 3)) {
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
      } else {
        await tester.pumpAndSettle();
      }
    } else {
      await tester.pump();
    }
    if (expectPrompt) expect(find.text('密码库文件已改变'), findsOneWidget);
  }

  for (final output in [
    'syntheticRunManualBackup',
    'syntheticRunSessionCopy',
    'syntheticRunRecoveryCopy',
  ]) {
    for (final checked in [
      'missing',
      'created',
      'foreign',
      'locked',
      'retry-ack',
      'retry-unknown',
    ]) {
      testWidgets('one task retry finishes same target: $output/$checked', (
        tester,
      ) async {
        final core = TaskOutputRetryCore(output, checked);
        if (output == 'syntheticRunRecoveryCopy') {
          core.recoveryDisposition = 3;
          await lockedRecovery(tester, core);
          await tester.tap(find.text('保留修改另存'));
          await tester.pumpAndSettle();
        } else {
          await prepare(tester, core);
          if (output == 'syntheticRunSessionCopy') {
            await chooseSaveAs(tester);
          } else {
            unawaited(
              TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
                  .handlePlatformMessage(
                    coreChannel.name,
                    const StandardMethodCodec().encodeMethodCall(
                      MethodCall('manualBackupRequested', core.reportedInterface),
                    ),
                    (_) {},
                  ),
            );
            await tester.pumpAndSettle();
          }
        }
        expect(core.outputRuns, [false, true]);
        expect(find.text('检查保存结果'), findsNothing);
        expect(find.text('检查另存结果'), findsNothing);
        expect(find.text('检查备份结果'), findsNothing);
        await tester.tap(find.text('重试保存'));
        await tester.pumpAndSettle();
        expect(
          core.outputRuns,
          checked.startsWith('retry-')
              ? [false, true, true, false, true]
              : checked == 'missing'
              ? [false, true, true, false]
              : [false, true, true],
        );
        expect(core.saveAsCalls + core.recoveryCopies + core.manualBackups, 1);
        if (checked == 'missing' ||
            checked == 'created' ||
            checked == 'retry-ack') {
          expect(find.text('保存未完成'), findsNothing);
          if (output != 'syntheticRunManualBackup')
            expect(find.byKey(const Key('password')), findsOneWidget);
        } else {
          expect(
            core.sessionCopyFinishCalls +
                core.sessionCopyOpenCalls +
                core.recoveryFinishCalls,
            0,
          );
          if (checked != 'locked') {
            await tester.tap(
              find.text(output == 'syntheticRunManualBackup' ? '稍后' : '取消另存'),
            );
            await tester.pumpAndSettle();
          }
        }
        await tester.pumpWidget(const SizedBox.shrink());
      });
    }
  }

  testWidgets(
    'unchanged submitted changes restore and save once without any recovery decision or discard witness',
    (tester) async {
      final core = SyntheticCore()
        ..recoveryDisposition = 1
        ..denyDiscardInspection = true;
      await lockedRecovery(tester, core, expectPrompt: false);
      expect(core.restoreUnlocks, 1);
      expect(core.ordinaryUnlocks, 0);
      expect(core.saves, 1);
      expect(core.savedPublications, 1);
      expect(
        core.discardPreparations +
            core.discards +
            core.recoveryPreparations +
            core.authorizations,
        0,
      );
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.text('发现未保存的修改'), findsNothing);
      expect(find.text('恢复修改'), findsNothing);
      expect(find.byKey(const Key('entry-0')), findsOneWidget);
      expect(core.abandonedUnlocks + core.revokedUnlocks, 0);
    },
  );
  testWidgets(
    'failed resumed save keeps the recovered session and visible contents without a recovery dialog',
    (tester) async {
      final core = SyntheticCore()
        ..recoveryDisposition = 1
        ..failSave = true
        ..restoredEntries = [
          {
            'id': 'recovered-only',
            'title': 'Recovered submitted contents',
            'username': 'Synthetic user',
          },
        ];
      await lockedRecovery(tester, core, expectPrompt: false);
      expect(core.restoreUnlocks, 1);
      expect(core.ordinaryUnlocks, 0);
      expect(core.saves, 1);
      expect(core.savedPublications, 0);
      expect(core.dirty, true);
      expect(
        core.abandonedUnlocks + core.revokedUnlocks + core.discardPreparations,
        0,
      );
      expect(find.byKey(const Key('entry-0')), findsOneWidget);
      expect(find.text('Recovered submitted contents'), findsOneWidget);
      expect(find.text('Synthetic title'), findsNothing);
      expect(find.textContaining('已找回上次修改，但暂时无法保存'), findsOneWidget);
      expect(find.byType(AlertDialog), findsNothing);
    },
  );
  testWidgets(
    'an uncertain resumed save retains content and never blindly submits it again',
    (tester) async {
      final core = SyntheticCore()
        ..recoveryDisposition = 1
        ..forcedSaveError = 'core_15';
      await lockedRecovery(tester, core, expectPrompt: false);
      expect(core.restoreUnlocks, 1);
      expect(core.saves, 1);
      expect(core.savedPublications, 0);
      expect(core.abandonedUnlocks + core.revokedUnlocks, 0);
      expect(find.byKey(const Key('entry-0')), findsOneWidget);
      expect(find.textContaining('暂时无法确认保存结果'), findsOneWidget);
      expect(find.byType(AlertDialog), findsNothing);
    },
  );
  testWidgets(
    'canceling a genuinely missing OS grant does not discard submitted changes or force a content choice',
    (tester) async {
      final core = SyntheticCore()
        ..recoveryDisposition = 1
        ..existingRecoveryWriteGrant = false
        ..cancelAuthorization = true;
      await lockedRecovery(tester, core, expectPrompt: false);
      expect(core.restoreUnlocks + core.saves + core.discardPreparations, 0);
      expect(find.byKey(const Key('password')), findsOneWidget);
      expect(find.byType(AlertDialog), findsNothing);
      expect(
        tester
                .widget<TextField>(find.byKey(const Key('password')))
                .controller!
                .text ==
            'synthetic-latest',
        true,
      );
    },
  );
  testWidgets(
    'resumed save succeeds before a view-read failure and is never submitted again',
    (tester) async {
      final core = SyntheticCore()
        ..recoveryDisposition = 1
        ..failStateAfterResumeSave = true;
      await lockedRecovery(tester, core, expectPrompt: false);
      expect(core.restoreUnlocks, 1);
      expect(core.saves, 1);
      expect(core.savedPublications, 1);
      expect(core.abandonedUnlocks + core.revokedUnlocks, 0);
      expect(find.byKey(const Key('entry-0')), findsOneWidget);
      expect(find.textContaining('上次修改已保存，但暂时无法刷新界面'), findsOneWidget);
    },
  );
  testWidgets(
    'failed restored-state read retains the recovered model instead of revoking its only session',
    (tester) async {
      final core = SyntheticCore()
        ..recoveryDisposition = 1
        ..failEditingStateRead = true;
      await lockedRecovery(tester, core, expectPrompt: false);
      expect(core.restoreUnlocks, 1);
      expect(core.saves, 0);
      expect(core.abandonedUnlocks + core.revokedUnlocks, 0);
      expect(find.byKey(const Key('entry-0')), findsOneWidget);
      expect(find.textContaining('已找回上次修改，但暂时无法保存'), findsOneWidget);
    },
  );
  testWidgets(
    'incorrect latest password never falls back to ordinary original-file unlock',
    (tester) async {
      final core = SyntheticCore()
        ..recoveryDisposition = 1
        ..failRestoreAuthentication = true;
      await lockedRecovery(tester, core, expectPrompt: false);
      expect(core.restoreUnlocks, 1);
      expect(core.ordinaryUnlocks + core.saves + core.discardPreparations, 0);
      expect(find.byKey(const Key('unlock')), findsOneWidget);
      expect(find.text('无法用该主密码打开上次修改，请使用最后一次设置的主密码'), findsOneWidget);
      expect(find.byType(AlertDialog), findsNothing);
    },
  );
  testWidgets(
    'a fresh original-file conflict is shown as a real conflict without ordinary fallback or overwrite',
    (tester) async {
      final core = SyntheticCore()
        ..recoveryDisposition = 1
        ..conflictOnRestore = true;
      await lockedRecovery(tester, core, expectPrompt: false);
      expect(core.restoreUnlocks, 1);
      expect(core.ordinaryUnlocks + core.saves + core.savedPublications, 0);
      expect(find.text('密码库文件已改变'), findsOneWidget);
      expect(find.text('发现未保存的修改'), findsNothing);
      expect(find.text('恢复修改'), findsNothing);
      expect(find.text('重新载入'), findsOneWidget);
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(core.discards, 0);
    },
  );
  testWidgets(
    'fresh AlreadySaved after a refused recovery cleans up and unlocks without replaying the save',
    (tester) async {
      final core = SyntheticCore()
        ..recoveryDisposition = 1
        ..conflictOnRestore = true
        ..restoreConflictDisposition = 2;
      await lockedRecovery(tester, core, expectPrompt: false);
      expect(core.restoreUnlocks, 1);
      expect(core.ordinaryUnlocks, 1);
      expect(core.savedCleanupCalls, 1);
      expect(core.saves + core.savedPublications + core.discardPreparations, 0);
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.byKey(const Key('entry-0')), findsOneWidget);
    },
  );
  testWidgets(
    'a conflict after recovery retains the recovered contents and never overwrites the changed file',
    (tester) async {
      final core = SyntheticCore()
        ..recoveryDisposition = 1
        ..conflictSave = true;
      await lockedRecovery(tester, core, expectPrompt: false);
      expect(core.restoreUnlocks, 1);
      expect(core.saves, 1);
      expect(core.savedPublications, 0);
      expect(core.abandonedUnlocks + core.revokedUnlocks, 0);
      expect(find.byType(SaveConflictDialog), findsOneWidget);
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(core.dirty, true);
      expect(find.byKey(const Key('entry-0')), findsOneWidget);
      expect(find.textContaining('未覆盖原文件'), findsOneWidget);
    },
  );
  testWidgets(
    'one busy automatic recovery cannot start a second restore or save',
    (tester) async {
      final core = SyntheticCore()
        ..recoveryDisposition = 1
        ..restoreUnlockCompletion = Completer<void>();
      await lockedRecovery(tester, core, expectPrompt: false, settle: false);
      expect(core.restoreUnlocks, 1);
      await tester.tap(find.byKey(const Key('unlock')));
      await tester.pump();
      expect(core.restoreUnlocks, 1);
      core.restoreUnlockCompletion!.complete();
      await tester.pumpAndSettle();
      expect(core.restoreUnlocks, 1);
      expect(core.saves, 1);
      expect(core.savedPublications, 1);
    },
  );
  testWidgets(
    'lock during automatic resumed save stops late UI publication and does not retry',
    (tester) async {
      final core = SyntheticCore()
        ..recoveryDisposition = 1
        ..saveCompletion = Completer<Object?>();
      await lockedRecovery(tester, core, expectPrompt: false, settle: false);
      expect(core.restoreUnlocks, 1);
      expect(core.saves, 1);
      await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .handlePlatformMessage(
            coreChannel.name,
            const StandardMethodCodec().encodeMethodCall(
              const MethodCall('locked'),
            ),
            (_) {},
          );
      await tester.pump();
      core.saveCompletion!.completeError(PlatformException(code: 'core_4'));
      await tester.pumpAndSettle();
      expect(core.saves, 1);
      expect(core.savedPublications, 0);
      expect(find.byKey(const Key('password')), findsOneWidget);
      expect(find.byKey(const Key('entry-0')), findsNothing);
      expect(find.byType(AlertDialog), findsNothing);
    },
  );
  testWidgets(
    'lock during automatic restore prevents any late safe save or recovered view',
    (tester) async {
      final core = SyntheticCore()
        ..recoveryDisposition = 1
        ..restoreUnlockCompletion = Completer<void>();
      await lockedRecovery(tester, core, expectPrompt: false, settle: false);
      expect(core.restoreUnlocks, 1);
      await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .handlePlatformMessage(
            coreChannel.name,
            const StandardMethodCodec().encodeMethodCall(
              const MethodCall('locked'),
            ),
            (_) {},
          );
      await tester.pump();
      core.restoreUnlockCompletion!.complete();
      await tester.pumpAndSettle();
      expect(core.saves + core.savedPublications, 0);
      expect(find.byKey(const Key('entry-0')), findsNothing);
      expect(find.byKey(const Key('password')), findsOneWidget);
      expect(find.byType(AlertDialog), findsNothing);
    },
  );
  testWidgets(
    'source replacement during resumed save does not publish into or revoke the replacement view',
    (tester) async {
      final core = SyntheticCore()
        ..recoveryDisposition = 1
        ..saveCompletion = Completer<Object?>();
      await lockedRecovery(tester, core, expectPrompt: false, settle: false);
      expect(core.saves, 1);
      await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .handlePlatformMessage(
            coreChannel.name,
            const StandardMethodCodec().encodeMethodCall(
              const MethodCall('sourceChanging', 'replacement-source'),
            ),
            (_) {},
          );
      await tester.pump();
      core.saveCompletion!.completeError(PlatformException(code: 'core_4'));
      await tester.pumpAndSettle();
      expect(core.saves, 1);
      expect(core.savedPublications, 0);
      expect(core.abandonedUnlocks + core.revokedUnlocks, 0);
      expect(find.byKey(const Key('entry-0')), findsNothing);
      expect(find.textContaining('已找回上次修改'), findsNothing);
    },
  );
  testWidgets(
    'unsubmitted workspace input never becomes an automatic recovery save',
    (tester) async {
      final core = SyntheticCore();
      await prepare(tester, core);
      await tester.tap(find.byKey(const Key('edit-entry-workspace')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('workspace-Title')),
        'Unsubmitted form text',
      );
      await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .handlePlatformMessage(
            coreChannel.name,
            const StandardMethodCodec().encodeMethodCall(
              const MethodCall('locked'),
            ),
            (_) {},
          );
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('password')),
        'synthetic-only',
      );
      await tester.tap(find.byKey(const Key('unlock')));
      await tester.pumpAndSettle();
      expect(core.restoreUnlocks, 0);
      expect(core.saves, 0);
      expect(core.fieldEdits, 0);
      expect(find.text('Unsubmitted form text'), findsNothing);
    },
  );

  testWidgets(
    'recovery copy can acquire a fresh witness after initial discard inspection failed',
    (tester) async {
      final core = SyntheticCore()
        ..recoveryDisposition = 3
        ..denyDiscardInspection = true;
      await lockedRecovery(tester, core);
      core.denyDiscardInspection = false;
      await tester.tap(find.text('保留修改另存'));
      await tester.pumpAndSettle();
      expect(core.discardPreparations, 2);
      expect(core.recoveryPreparations, 1);
      expect(core.recoveryCopies, 1);
      expect(core.discards, 0);
      expect(core.discardScopeCloses, 2);
    },
  );
  testWidgets(
    'submitted settings restored automatically do not reopen the already applied form',
    (tester) async {
      final core = SyntheticCore()
        ..recoveryDisposition = 1
        ..unlockVaultName = 'Accepted settings title';
      await lockedRecovery(tester, core, expectPrompt: false);
      expect(core.restoreUnlocks, 1);
      expect(core.saves, 1);
      expect(core.discardPreparations, 0);
      expect(find.text('Accepted settings title'), findsWidgets);
      expect(find.byKey(const Key('vault-settings-name')), findsNothing);
      expect(find.text('保存对密码库的修改？'), findsNothing);
    },
  );
  testWidgets(
    'saved recovery is cleaned automatically and the original unlock continues',
    (tester) async {
      final core = SyntheticCore()..recoveryDisposition = 2;
      await lockedRecovery(tester, core, expectPrompt: false);
      expect(core.savedCleanupCalls, 1);
      expect(core.unlocks, 1);
      expect(core.unlockArguments?['password'], 'synthetic-latest');
      expect(
        core.discards + core.reloads + core.saves + core.authorizations,
        0,
      );
      expect(find.text('上次修改已保存'), findsNothing);
      expect(find.text('清理恢复记录'), findsNothing);
      expect(find.text('发现未保存的修改'), findsNothing);
    },
  );
  testWidgets(
    'saved cleanup failure keeps authentication and retries without discarding',
    (tester) async {
      final core = SyntheticCore()
        ..recoveryDisposition = 2
        ..failSavedCleanup = true;
      await lockedRecovery(tester, core, expectPrompt: false);
      expect(core.savedCleanupCalls, 1);
      expect(core.discards + core.reloads + core.unlocks + core.saves, 0);
      expect(find.text('暂时无法确认上次修改是否已保存，请重新打开密码库后重试。'), findsOneWidget);
      final input = tester
          .widget<TextField>(find.byKey(const Key('password')))
          .controller!;
      expect(input.text, 'synthetic-latest');
      core.failSavedCleanup = false;
      await tester.tap(find.byKey(const Key('unlock')));
      await tester.pumpAndSettle();
      expect(core.savedCleanupCalls, 2);
      expect(core.unlocks, 1);
      expect(core.unlockArguments?['password'], 'synthetic-latest');
    },
  );
  testWidgets('pending saved cleanup cannot duplicate or unlock after lock', (
    tester,
  ) async {
    final core = SyntheticCore()
      ..recoveryDisposition = 2
      ..savedCleanupCompletion = Completer<Object?>();
    await lockedRecovery(tester, core, expectPrompt: false);
    await tester.tap(find.byKey(const Key('unlock')));
    await tester.pump();
    expect(core.savedCleanupCalls, 1);
    await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .handlePlatformMessage(
          coreChannel.name,
          const StandardMethodCodec().encodeMethodCall(
            const MethodCall('locked'),
          ),
          (_) {},
        );
    await tester.pumpAndSettle();
    core.savedCleanupCompletion!.complete(null);
    await tester.pumpAndSettle();
    expect(core.unlocks, 0);
    expect(find.byKey(const Key('password')), findsOneWidget);
    expect(
      tester
          .widget<TextField>(find.byKey(const Key('password')))
          .controller!
          .text,
      isEmpty,
    );
  });
  testWidgets(
    'saved cleanup cannot submit credentials into a replacement selection',
    (tester) async {
      final core = SyntheticCore()
        ..recoveryDisposition = 2
        ..savedCleanupCompletion = Completer<Object?>();
      await lockedRecovery(tester, core, expectPrompt: false);
      await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .handlePlatformMessage(
            coreChannel.name,
            const StandardMethodCodec().encodeMethodCall(
              const MethodCall('sourceChanging', 'new-selection'),
            ),
            (_) {},
          );
      await tester.pump();
      core.savedCleanupCompletion!.complete(null);
      await tester.pumpAndSettle();
      expect(core.unlocks, 0);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'locked conflict authenticates recovery and copies without original unlock or write authorization',
    (tester) async {
      final core = SyntheticCore()..recoveryDisposition = 3;
      await lockedRecovery(tester, core);
      await tester.tap(find.text('保留修改另存'));
      await tester.pumpAndSettle();
      expect(core.recoveryPreparations, 1);
      expect(core.recoveryCopies, 1);
      expect(
        core.unlocks + core.authorizations + core.discards + core.saves,
        0,
      );
      expect(
        find.descendant(
          of: find.byType(AppBar),
          matching: find.text('copy.kdbx'),
        ),
        findsOneWidget,
      );
      expect(find.byKey(const Key('password')), findsOneWidget);
      expect(
        tester
            .widget<TextField>(find.byKey(const Key('password')))
            .controller!
            .text
            .isEmpty,
        isTrue,
      );
    },
  );
  testWidgets(
    'lost recovery create ACK finishes without a check dialog or another folder',
    (tester) async {
      final core = SyntheticCore()
        ..recoveryDisposition = 3
        ..uncertainSaveAs = true
        ..automaticCheckSucceeds = true;
      await lockedRecovery(tester, core);
      await tester.tap(find.text('保留修改另存'));
      await tester.pumpAndSettle();
      expect(core.recoveryCopies, 1);
      expect(core.recoveryCopyRuns, 2);
      expect(core.automaticOutputChecks, 1);
      expect(core.saveAsChecks, 0);
      expect(core.savedCopyOpens, 1);
      expect(find.text('保存未完成'), findsNothing);
    },
  );
  testWidgets(
    'lost recovery finish ACK completes automatically without a check dialog or another target',
    (tester) async {
      final core = SyntheticCore()
        ..recoveryDisposition = 3
        ..recoveryFinishFailures = 1;
      await lockedRecovery(tester, core);
      await tester.tap(find.text('保留修改另存'));
      await tester.pumpAndSettle();
      expect(core.recoveryFinishCalls, 2);
      expect(core.recoveryCompletionPreparations, 2);
      expect(core.recoveryPreparations, 1);
      expect(core.recoveryCopies, 1);
      expect(core.recoveryCopyRuns, 1);
      expect(core.savedCopyOpens, 1);
      expect(core.saveAsChecks + core.unlocks + core.discards, 0);
      expect(find.text('保存未完成'), findsNothing);
      expect(find.text('重试保存'), findsNothing);
      expect(find.byKey(const Key('password')), findsOneWidget);
    },
  );
  testWidgets(
    'transient recovery completion preflight failure is completed without another user action',
    (tester) async {
      final core = SyntheticCore()
        ..recoveryDisposition = 3
        ..recoveryCompletionFailures = 1;
      await lockedRecovery(tester, core);
      await tester.tap(find.text('保留修改另存'));
      await tester.pumpAndSettle();
      expect(core.recoveryCompletionPreparations, 2);
      expect(core.recoveryFinishCalls, 1);
      expect(core.recoveryPreparations, 1);
      expect(core.recoveryCopies, 1);
      expect(core.recoveryCopyRuns, 1);
      expect(core.savedCopyOpens, 1);
      expect(core.saveAsChecks, 0);
      expect(find.text('保存未完成'), findsNothing);
    },
  );
  testWidgets(
    'persistent recovery completion failure keeps saved-copy fallback after one automatic retry',
    (tester) async {
      final core = SyntheticCore()
        ..recoveryDisposition = 3
        ..savedCopyHandoffFailed = true;
      await lockedRecovery(tester, core);
      await tester.tap(find.text('保留修改另存'));
      await tester.pumpAndSettle();
      expect(core.recoveryFinishCalls, 2);
      expect(core.recoveryCopyRuns, 1);
      expect(core.savedCopyOpens, 0);
      expect(find.text('打开已保存副本'), findsOneWidget);
      expect(find.text('重试打开'), findsNothing);
      expect(find.text('重试保存'), findsNothing);
      await tester.tap(find.text('打开已保存副本'));
      await tester.pumpAndSettle();
      expect(core.savedCopyOpens, 1);
      expect(core.recoveryFinishCalls, 2);
      expect(core.recoveryPreparations, 1);
      expect(core.recoveryCopies, 1);
      expect(core.saveAsChecks, 0);
    },
  );
  testWidgets(
    'failed recovery copy opening after source transfer preserves the actionable error',
    (tester) async {
      final core = SyntheticCore()
        ..recoveryDisposition = 3
        ..failSavedCopyOpen = true;
      await lockedRecovery(tester, core);
      await tester.tap(find.text('保留修改另存'));
      await tester.pumpAndSettle();
      expect(find.text('副本已保存，但暂时无法打开。请通过“打开密码库”选择副本。'), findsOneWidget);
      expect(find.byKey(const Key('open')), findsOneWidget);
      expect(find.text('重试打开'), findsNothing);
      expect(find.text('保存未完成'), findsNothing);
      expect(core.savedCopyOpens, 1);
      expect(core.recoveryCopyRuns, 1);
      expect(core.recoveryFinishCalls, 1);
      expect(core.saveAsChecks + core.discards, 0);
    },
  );
  testWidgets(
    'lock while recovery finish is pending prevents retry and late copy opening',
    (tester) async {
      final core = SyntheticCore()
        ..recoveryDisposition = 3
        ..recoveryFinishCompletion = Completer<void>();
      await lockedRecovery(tester, core);
      await tester.tap(find.text('保留修改另存'));
      await tester.pump();
      expect(core.recoveryFinishCalls, 1);
      await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .handlePlatformMessage(
            coreChannel.name,
            const StandardMethodCodec().encodeMethodCall(
              const MethodCall('locked'),
            ),
            (_) {},
          );
      await tester.pump();
      core.recoveryFinishCompletion!.complete();
      await tester.pumpAndSettle();
      expect(core.recoveryFinishCalls, 1);
      expect(core.savedCopyOpens, 0);
      expect(core.recoveryCopyRuns, 1);
      expect(find.text('保存未完成'), findsNothing);
      expect(find.byKey(const Key('password')), findsOneWidget);
    },
  );

  testWidgets(
    'wrong recovery credentials create no copy and clear the password input',
    (tester) async {
      final core = SyntheticCore()
        ..recoveryDisposition = 3
        ..failRecoveryAuthentication = true;
      await lockedRecovery(tester, core);
      await tester.tap(find.text('保留修改另存'));
      await tester.pumpAndSettle();
      expect(core.recoveryPreparations, 1);
      expect(
        core.recoveryCopies +
            core.unlocks +
            core.authorizations +
            core.discards,
        0,
      );
      expect(find.text('无法用该主密码验证保留的修改，请使用最后一次设置的主密码'), findsOneWidget);
      expect(
        tester
            .widget<TextField>(find.byKey(const Key('password')))
            .controller!
            .text
            .isEmpty,
        isTrue,
      );
    },
  );
  testWidgets(
    'lost recovery copy check scope ACK keeps the exact request for another explicit check',
    (tester) async {
      final core = SyntheticCore()
        ..recoveryDisposition = 3
        ..uncertainSaveAs = true
        ..recoveryCheckScopeError = PlatformException(
          code: 'synthetic-check-ack',
        );
      await lockedRecovery(tester, core);
      await tester.tap(find.text('保留修改另存'));
      await tester.pumpAndSettle();
      expect(core.recoveryCopies, 1);
      expect(core.recoveryCopyRuns, 2);
      await tester.tap(find.text('重试保存'));
      await tester.pumpAndSettle();
      expect(find.text('保存未完成'), findsOneWidget);
      expect(core.saveAsChecks, 1);
      expect(core.recoveryCopyRuns, 2);
      expect(core.saveAsCancels, 0);
      core.recoveryCheckScopeError = null;
      core.uncertainSaveAs = false;
      await tester.tap(find.text('重试保存'));
      await tester.pumpAndSettle();
      expect(find.text('保存未完成'), findsNothing);
      expect(core.saveAsChecks, 2);
      expect(core.recoveryCopyRuns, 3);
      expect(core.recoveryCopies, 1);
      expect(
        core.unlocks + core.authorizations + core.discards + core.saves,
        0,
      );
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
  testWidgets('canceling the recovery choice preserves the locked original', (
    tester,
  ) async {
    final core = SyntheticCore()..recoveryDisposition = 3;
    await lockedRecovery(tester, core);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(
      core.recoveryPreparations +
          core.recoveryCopies +
          core.unlocks +
          core.discards,
      0,
    );
    expect(
      find.descendant(
        of: find.byType(AppBar),
        matching: find.text('synthetic.kdbx'),
      ),
      findsOneWidget,
    );
  });
  testWidgets(
    'canceling destination after recovery authentication keeps the original changes',
    (tester) async {
      final core = SyntheticCore()
        ..recoveryDisposition = 3
        ..cancelSaveAsPanel = true;
      await lockedRecovery(tester, core);
      await tester.tap(find.text('保留修改另存'));
      await tester.pumpAndSettle();
      expect(core.recoveryPreparations, 1);
      expect(core.recoveryCopies, 1);
      expect(core.discards + core.authorizations + core.unlocks, 0);
      expect(
        find.descendant(
          of: find.byType(AppBar),
          matching: find.text('synthetic.kdbx'),
        ),
        findsOneWidget,
      );
    },
  );
  testWidgets(
    'lock dismisses the initial recovery choice without discarding or authenticating',
    (tester) async {
      final core = SyntheticCore()..recoveryDisposition = 3;
      await lockedRecovery(tester, core);
      await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .handlePlatformMessage(
            coreChannel.name,
            const StandardMethodCodec().encodeMethodCall(
              const MethodCall('locked'),
            ),
            (_) {},
          );
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect(core.recoveryPreparations + core.discards, 0);
    },
  );
  testWidgets('lock refreshes a staged encrypted draft before re-unlock', (
    tester,
  ) async {
    final core = SyntheticCore();
    await prepare(tester, core);
    core.recoveryDisposition = 1;
    await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .handlePlatformMessage(
          coreChannel.name,
          const StandardMethodCodec().encodeMethodCall(
            const MethodCall('locked'),
          ),
          (_) {},
        );
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('password')), 'synthetic-only');
    await tester.tap(find.byKey(const Key('unlock')));
    await tester.pumpAndSettle();
    expect(find.text('发现未保存的修改'), findsNothing);
    expect(core.restoreUnlocks, 1);
    expect(core.saves, 1);
    expect(core.unlocks, 2);
  });
  testWidgets(
    'inspector shows expiry guidance only while a field is revealed',
    (tester) async {
      final core = SyntheticCore();
      await prepare(tester, core);
      expect(find.text('已显示的字段将在 30 秒后隐藏'), findsNothing);
      await tester.tap(find.byTooltip('查看').first);
      await tester.pumpAndSettle();
      expect(find.text('已显示的字段将在 30 秒后隐藏'), findsOneWidget);
    },
  );
  testWidgets('inspector omits empty fields without removing their metadata', (
    tester,
  ) async {
    final core = SyntheticCore()..emptyCustomField = true;
    await prepare(tester, core);
    expect(find.text('Synthetic empty'), findsNothing);
    await tester.tap(find.byKey(const Key('edit-entry-workspace')));
    await tester.pumpAndSettle();
    expect(find.text('Synthetic empty'), findsWidgets);
  });
  testWidgets(
    'inspector shows the selected entry group path without an action',
    (tester) async {
      final core = SyntheticCore()..entryGroupId = 'child';
      core.groupItems.add({
        'id': 'child',
        'parent': 'root',
        'name': 'Work',
        'path': 'Synthetic root / Work',
        'depth': 1,
        'entries': 1,
      });
      await prepare(tester, core);
      expect(
        find.text('Synthetic root  ›  Work', findRichText: true),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byType(EntryDetailHeader),
          matching: find.byTooltip('Synthetic root / Work'),
        ),
        findsNothing,
      );
    },
  );
  testWidgets('inspector shows the parent name when its group page is absent', (
    tester,
  ) async {
    final core = SyntheticCore()..entryGroupId = 'not-loaded';
    await prepare(tester, core);
    expect(find.text('Work'), findsOneWidget);
  });
  testWidgets('inspector labels an unnamed KDBX root as the vault root', (
    tester,
  ) async {
    final core = SyntheticCore()..entryGroupId = 'root';
    core.groupItems.first['name'] = '';
    core.groupItems.first['path'] = '';
    await prepare(tester, core);
    expect(find.text('密码库根目录'), findsOneWidget);
  });
  testWidgets(
    'lock while authenticating recovery prevents a late destination chooser',
    (tester) async {
      final core = SyntheticCore()
        ..recoveryDisposition = 3
        ..recoveryPreparationCompletion = Completer<Object?>();
      await lockedRecovery(tester, core);
      await tester.tap(find.text('保留修改另存'));
      await tester.pump();
      await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .handlePlatformMessage(
            coreChannel.name,
            const StandardMethodCodec().encodeMethodCall(
              const MethodCall('locked'),
            ),
            (_) {},
          );
      await tester.pumpAndSettle();
      core.recoveryPreparationCompletion!.complete(true);
      await tester.pumpAndSettle();
      expect(core.recoveryCopies + core.discards + core.unlocks, 0);
      expect(find.byKey(const Key('password')), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'discarding locked recovery reopens the current file before requesting new credentials',
    (tester) async {
      final core = SyntheticCore()..recoveryDisposition = 3;
      await lockedRecovery(tester, core);
      await tester.tap(find.text('重新载入'));
      await tester.pumpAndSettle();
      expect(core.discards, 1);
      expect(core.reloads, 1);
      expect(core.unlocks + core.recoveryPreparations + core.recoveryCopies, 0);
      expect(find.byKey(const Key('password')), findsOneWidget);
      expect(
        tester
            .widget<TextField>(find.byKey(const Key('password')))
            .controller!
            .text
            .isEmpty,
        isTrue,
      );
    },
  );
  Future<void> conflict(WidgetTester tester, SyntheticCore core) async {
    await prepare(tester, core);
    await stageGroup(tester, core);
    core.conflictSave = true;
    await tester.tap(find.byKey(const Key('save')));
    await tester.pumpAndSettle();
    expect(find.byType(SaveConflictDialog), findsOneWidget);
  }

  testWidgets(
    'canceling a save conflict preserves edits without overwriting or reloading',
    (tester) async {
      final core = SyntheticCore();
      await conflict(tester, core);
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(core.dirty, isTrue);
      expect(core.saves, 1);
      expect(core.discards + core.reloads + core.saveAsCalls, 0);
      expect(find.text('Synthetic Vault · 未保存'), findsOneWidget);
    },
  );
  testWidgets(
    'save conflict preserves edits through Save As without discarding the original',
    (tester) async {
      final core = SyntheticCore();
      await conflict(tester, core);
      await tester.tap(find.text('另存为新文件…'));
      await tester.pumpAndSettle();
      expect(core.saveAsCalls, 1);
      expect(core.discards + core.reloads, 0);
      expect(find.byKey(const Key('password')), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(AppBar),
          matching: find.text('copy.kdbx'),
        ),
        findsOneWidget,
      );
    },
  );
  testWidgets(
    'conflict reload explicitly retires the observed changes and returns to locked file',
    (tester) async {
      final core = SyntheticCore()..notifyRevocation = true;
      await conflict(tester, core);
      await tester.tap(find.text('放弃修改并重新打开'));
      await tester.pumpAndSettle();
      expect(core.discards, 1);
      expect(core.reloads, 1);
      expect(core.saveAsCalls, 0);
      expect(find.byKey(const Key('password')), findsOneWidget);
      expect(find.text('Synthetic title'), findsNothing);
    },
  );
  testWidgets(
    'conflict still allows preserving a copy when retirement confirmation is unavailable',
    (tester) async {
      final core = SyntheticCore()..denyDiscardInspection = true;
      await conflict(tester, core);
      expect(find.text('放弃修改并重新打开'), findsNothing);
      await tester.tap(find.text('另存为新文件…'));
      await tester.pumpAndSettle();
      expect(core.saveAsCalls, 1);
      expect(core.discards + core.reloads, 0);
    },
  );
  testWidgets('stale conflict discard refuses reload and retains changes', (
    tester,
  ) async {
    final core = SyntheticCore()..failDiscard = true;
    await conflict(tester, core);
    await tester.tap(find.text('放弃修改并重新打开'));
    await tester.pumpAndSettle();
    expect(core.reloads, 0);
    expect(core.dirty, isTrue);
    expect(find.text('保留的修改已改变，较新的内容仍会保留。请重新确认。'), findsOneWidget);
  });
  testWidgets('locking a conflict dialog cannot later reload or copy', (
    tester,
  ) async {
    final core = SyntheticCore();
    await conflict(tester, core);
    await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .handlePlatformMessage(
          coreChannel.name,
          const StandardMethodCodec().encodeMethodCall(
            const MethodCall('locked'),
          ),
          (_) {},
        );
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(core.discards + core.reloads + core.saveAsCalls, 0);
    expect(find.text('Synthetic title'), findsNothing);
  });
  testWidgets(
    'a conflict during leave-save can preserve a copy and cancels the old switch',
    (tester) async {
      final core = SyntheticCore();
      await prepare(tester, core);
      await stageGroup(tester, core);
      core.conflictSave = true;
      await tester.tap(find.byKey(const Key('open')));
      await tester.pumpAndSettle();
      expect(find.text('保存对密码库的修改？'), findsNothing);
      await tester.tap(find.text('另存为新文件…'));
      await tester.pumpAndSettle();
      expect(core.saveAsCalls, 1);
      expect(core.opens, 1);
      expect(core.discards + core.reloads, 0);
      expect(
        find.descendant(
          of: find.byType(AppBar),
          matching: find.text('copy.kdbx'),
        ),
        findsOneWidget,
      );
    },
  );
  testWidgets(
    'Save As switches to a locked copy without saving or discarding the original',
    (tester) async {
      final core = SyntheticCore();
      await prepare(tester, core);
      await stageGroup(tester, core);
      await chooseSaveAs(tester);
      expect(core.saveAsCalls, 1);
      expect(core.saves, 0);
      expect(core.discards, 0);
      expect(
        find.descendant(
          of: find.byType(AppBar),
          matching: find.text('copy.kdbx'),
        ),
        findsOneWidget,
      );
      expect(find.byKey(const Key('password')), findsOneWidget);
      expect(find.text('Synthetic title'), findsNothing);
      expect(find.byKey(const Key('save')), findsNothing);
    },
  );
  testWidgets('Save As checks keep the revision frozen before the picker', (
    tester,
  ) async {
    final core = SyntheticCore()..uncertainSaveAs = true;
    await prepare(tester, core);
    await stageGroup(tester, core);
    final confirmedRevision = core.historyRevision;
    await chooseSaveAs(tester);
    expect(find.text('保存未完成'), findsOneWidget);
    core.historyRevision++;
    await tester.tap(find.text('重试保存'));
    await tester.pumpAndSettle();
    expect(core.observedCopyRevisions, [
      confirmedRevision,
      confirmedRevision,
      confirmedRevision,
    ]);
    expect(core.saveAsChecks, 1);
  });

  testWidgets('Save As state-read failure never opens the destination picker', (
    tester,
  ) async {
    final core = SyntheticCore();
    await prepare(tester, core);
    await stageGroup(tester, core);
    core.failEditingStateRead = true;
    await chooseSaveAs(tester);
    expect(core.saveAsCalls, 0);
    expect(core.dirty, isTrue);
    expect(find.textContaining('无法读取密码库状态'), findsWidgets);
  });

  testWidgets(
    'canceling Save As selection keeps the original and its unsaved changes',
    (tester) async {
      final core = SyntheticCore()..cancelSaveAsPanel = true;
      await prepare(tester, core);
      await stageGroup(tester, core);
      await chooseSaveAs(tester);
      expect(core.dirty, isTrue);
      expect(find.text('Synthetic Vault · 未保存'), findsOneWidget);
      expect(find.text('Synthetic title'), findsOneWidget);
      expect(core.saves + core.discards, 0);
      expect(find.byKey(const Key('save')), findsOneWidget);
    },
  );
  testWidgets(
    'uncertain Save As explicitly checks the same request before switching',
    (tester) async {
      final core = SyntheticCore()..uncertainSaveAs = true;
      await prepare(tester, core);
      await stageGroup(tester, core);
      await chooseSaveAs(tester);
      expect(find.text('保存未完成'), findsOneWidget);
      expect(core.dirty, isTrue);
      await tester.tap(find.text('重试保存'));
      await tester.pumpAndSettle();
      expect(core.saveAsChecks, 1);
      expect(core.saveAsCalls, 1);
      expect(core.saves + core.discards, 0);
      expect(
        find.descendant(
          of: find.byType(AppBar),
          matching: find.text('copy.kdbx'),
        ),
        findsOneWidget,
      );
    },
  );
  testWidgets(
    'canceling uncertain Save As keeps original changes and never deletes a copy',
    (tester) async {
      final core = SyntheticCore()..uncertainSaveAs = true;
      await prepare(tester, core);
      await stageGroup(tester, core);
      await chooseSaveAs(tester);
      await tester.tap(find.text('取消另存'));
      await tester.pumpAndSettle();
      expect(core.saveAsCancels, 1);
      expect(core.dirty, isTrue);
      expect(find.text('Synthetic Vault · 未保存'), findsOneWidget);
      expect(find.text('Synthetic title'), findsOneWidget);
      expect(core.saves + core.discards + core.saveAsChecks, 0);
    },
  );
  testWidgets('lock dismisses Save As recovery and ignores a late result', (
    tester,
  ) async {
    final core = SyntheticCore()..saveAsCompletion = Completer<Object?>();
    await prepare(tester, core);
    await tester.tap(find.byTooltip('密码库操作'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('另存为…'));
    await tester.pump();
    await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .handlePlatformMessage(
          coreChannel.name,
          const StandardMethodCodec().encodeMethodCall(
            const MethodCall('locked'),
          ),
          (_) {},
        );
    await tester.pumpAndSettle();
    core.saveAsCompletion!.complete({
      'name': 'late-copy.kdbx',
      'selection': 'late-source',
    });
    await tester.pumpAndSettle();
    expect(find.text('late-copy.kdbx'), findsNothing);
    expect(find.text('Synthetic title'), findsNothing);
    expect(find.byType(AlertDialog), findsNothing);
    expect(tester.takeException(), isNull);
  });
  testWidgets(
    'lock dismisses an uncertain Save As dialog without further file operations',
    (tester) async {
      final core = SyntheticCore()..uncertainSaveAs = true;
      await prepare(tester, core);
      await chooseSaveAs(tester);
      await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .handlePlatformMessage(
            coreChannel.name,
            const StandardMethodCodec().encodeMethodCall(
              const MethodCall('locked'),
            ),
            (_) {},
          );
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect(core.saveAsChecks, 0);
      expect(core.saveAsCancels, 1);
    },
  );

  TestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('entry move confirms one durable save', (tester) async {
    final core = SyntheticCore();
    core.groupItems.add({
      'id': 'destination',
      'parent': 'root',
      'name': 'Synthetic destination',
      'depth': 1,
      'entries': 0,
    });
    await prepare(tester, core);
    await tester.tap(find.byTooltip('移动条目'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('move-target-destination')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('apply-move')));
    await tester.pumpAndSettle();
    expect(core.lastMutation, {
      'kind': 'move_entry',
      'id': 'synthetic-id',
      'group': 'destination',
    });
    expect(core.dirty, isFalse);
    expect(core.saves, 1);
    expect(find.text('移动条目'), findsNothing);
  });
  testWidgets('failed move keeps its selected destination and permits retry', (
    tester,
  ) async {
    final core = SyntheticCore()..failMutation = true;
    await prepare(tester, core);
    await tester.tap(find.byTooltip('移动条目'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('move-target-root')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('apply-move')));
    await tester.pumpAndSettle();
    expect(find.text('无法移动，请重试'), findsOneWidget);
    core.failMutation = false;
    await tester.tap(find.byKey(const Key('apply-move')));
    await tester.pumpAndSettle();
    expect(core.mutations, 2);
    expect(core.dirty, isFalse);
  });
  testWidgets('lock dismisses the movement chooser and rejects a late result', (
    tester,
  ) async {
    final core = SyntheticCore()..mutationCompletion = Completer<Object?>();
    await prepare(tester, core);
    await tester.tap(find.byTooltip('移动条目'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('move-target-root')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('apply-move')));
    await tester.pump();
    await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .handlePlatformMessage(
          coreChannel.name,
          const StandardMethodCodec().encodeMethodCall(
            const MethodCall('locked'),
          ),
          (_) {},
        );
    await tester.pumpAndSettle();
    core.mutationCompletion!.complete({'dirty': true, 'authorized': true});
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('apply-move')), findsNothing);
    expect(find.text('Synthetic title'), findsNothing);
    expect(tester.takeException(), isNull);
  });
  testWidgets('entry movement excludes recycle container and recycled groups', (
    tester,
  ) async {
    final core = SyntheticCore()..entryGroupId = 'source';
    core.groupItems.addAll([
      {
        'id': 'source',
        'parent': 'root',
        'name': 'Source',
        'depth': 1,
        'entries': 1,
      },
      {
        'id': 'target',
        'parent': 'root',
        'name': 'Target',
        'depth': 1,
        'entries': 0,
      },
      {
        'id': 'bin',
        'parent': 'root',
        'name': 'Recycle Bin',
        'depth': 1,
        'entries': 0,
        'recycle_bin': true,
        'recycled': true,
      },
      {
        'id': 'recycled-child',
        'parent': 'bin',
        'name': 'Recycled child',
        'depth': 2,
        'entries': 0,
        'recycled': true,
      },
    ]);
    core.groupItems.first['name'] = '';
    await prepare(tester, core);
    await tester.tap(find.byKey(const Key('entry-more-actions')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('移动到…'));
    await tester.pumpAndSettle();
    expect(find.text('密码库根目录'), findsOneWidget);
    for (final id in ['source', 'bin', 'recycled-child']) {
      expect(find.byKey(ValueKey('move-target-$id')), findsNothing);
    }
    await tester.tap(find.byKey(const ValueKey('move-target-target')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('apply-move')));
    await tester.pumpAndSettle();
    expect(core.lastMutation, {
      'kind': 'move_entry',
      'id': 'synthetic-id',
      'group': 'target',
    });
    expect(core.mutations, 1);
    expect(core.saves, 1);
  });
  testWidgets('group movement excludes itself descendants and current parent', (
    tester,
  ) async {
    final core = SyntheticCore();
    core.groupItems.addAll([
      {
        'id': 'moving',
        'parent': 'root',
        'name': 'Synthetic moving',
        'depth': 1,
        'entries': 0,
      },
      {
        'id': 'child',
        'parent': 'moving',
        'name': 'Synthetic child',
        'depth': 2,
        'entries': 0,
      },
      {
        'id': 'target',
        'parent': 'root',
        'name': 'Synthetic target',
        'depth': 1,
        'entries': 0,
      },
    ]);
    core.groupItems.addAll([
      {
        'id': 'bin',
        'parent': 'root',
        'name': 'Recycle Bin',
        'depth': 1,
        'entries': 0,
        'recycle_bin': true,
        'recycled': true,
      },
      {
        'id': 'recycled-child',
        'parent': 'bin',
        'name': 'Recycled child',
        'depth': 2,
        'entries': 0,
        'recycled': true,
      },
    ]);
    await prepare(tester, core);
    await tester.tap(
      find.descendant(
        of: find.byKey(const ValueKey('group-moving')),
        matching: find.byTooltip('分组操作'),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('移动到…'));
    await tester.pumpAndSettle();
    for (final id in ['root', 'moving', 'child', 'bin', 'recycled-child']) {
      expect(find.byKey(ValueKey('move-target-$id')), findsNothing);
    }
    await tester.tap(find.byKey(const ValueKey('move-target-target')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('apply-move')));
    await tester.pumpAndSettle();
    expect(core.lastMutation, {
      'kind': 'move_group',
      'id': 'moving',
      'parent': 'target',
    });
    expect(core.saves, 1);
  });
  testWidgets(
    'trash and restore require confirmation and each safely save once',
    (tester) async {
      final core = SyntheticCore();
      await prepare(tester, core);
      await tester.tap(find.byKey(const Key('entry-more-actions')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('移入回收站'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(core.mutations, 0);
      await tester.tap(find.byKey(const Key('entry-more-actions')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('移入回收站'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('confirm-recycle')));
      await tester.pumpAndSettle();
      expect(core.lastMutation, {'kind': 'trash_entry', 'id': 'synthetic-id'});
      expect(find.text('Synthetic title'), findsNothing);
      await tester.tap(find.byKey(const ValueKey('group-bin')));
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextButton>(find.byKey(const Key('new-group'))).onPressed,
        isNull,
      );
      await tester.tap(find.text('Synthetic title'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('entry-more-actions')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('恢复条目'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('confirm-recycle')));
      await tester.pumpAndSettle();
      expect(core.lastMutation, {
        'kind': 'restore_entry',
        'id': 'synthetic-id',
      });
      expect(find.text('Synthetic title'), findsOneWidget);
      expect(core.saves, 2);
    },
  );
  testWidgets(
    'permanent delete is separate from restore and can be cancelled',
    (tester) async {
      final core = SyntheticCore()..entryRecycled = true;
      core.groupItems.add({
        'id': 'bin',
        'parent': 'root',
        'name': '回收站',
        'depth': 1,
        'entries': 1,
        'recycle_bin': true,
        'recycled': true,
      });
      await prepare(tester, core);
      await tester.tap(find.byKey(const Key('entry-more-actions')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('永久删除…'));
      await tester.pumpAndSettle();
      expect(find.textContaining('此操作不能通过回收站撤销'), findsOneWidget);
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(core.mutations, 0);
      await tester.tap(find.byKey(const Key('entry-more-actions')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('永久删除…'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('confirm-recycle')));
      await tester.pumpAndSettle();
      expect(core.lastMutation, {'kind': 'delete_entry', 'id': 'synthetic-id'});
      expect(core.entryDeleted, isTrue);
      expect(core.saves, 1);
    },
  );
  testWidgets('failed recycle action retains confirmation and allows retry', (
    tester,
  ) async {
    final core = SyntheticCore()..failMutation = true;
    await prepare(tester, core);
    await tester.tap(find.byKey(const Key('entry-more-actions')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('移入回收站'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('confirm-recycle')));
    await tester.pumpAndSettle();
    expect(find.text('无法保留修改，请检查空间与权限后重试'), findsOneWidget);
    core.failMutation = false;
    await tester.tap(find.byKey(const Key('confirm-recycle')));
    await tester.pumpAndSettle();
    expect(core.mutations, 2);
    expect(core.entryRecycled, isTrue);
  });
  testWidgets('lock dismisses recycle confirmation and rejects a late result', (
    tester,
  ) async {
    final core = SyntheticCore()..mutationCompletion = Completer<Object?>();
    await prepare(tester, core);
    await tester.tap(find.byKey(const Key('entry-more-actions')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('移入回收站'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('confirm-recycle')));
    await tester.pump();
    await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .handlePlatformMessage(
          coreChannel.name,
          const StandardMethodCodec().encodeMethodCall(
            const MethodCall('locked'),
          ),
          (_) {},
        );
    await tester.pumpAndSettle();
    core.mutationCompletion!.complete({'dirty': true, 'authorized': true});
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('confirm-recycle')), findsNothing);
    expect(find.text('Synthetic title'), findsNothing);
    expect(tester.takeException(), isNull);
  });
  testWidgets(
    'recycle container offers explicit empty confirmation without deleting its identity',
    (tester) async {
      final core = SyntheticCore();
      core.groupItems.add({
        'id': 'bin',
        'parent': 'root',
        'name': '回收站',
        'depth': 1,
        'entries': 1,
        'recycle_bin': true,
        'recycled': true,
      });
      await prepare(tester, core);
      await tester.tap(
        find.descendant(
          of: find.byKey(const ValueKey('group-bin')),
          matching: find.byTooltip('分组操作'),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('移入回收站'), findsNothing);
      await tester.tap(find.text('清空回收站…'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('confirm-recycle')));
      await tester.pumpAndSettle();
      expect(core.lastMutation, {'kind': 'empty_recycle_bin'});
      expect(core.groupItems.any((g) => g['id'] == 'bin'), isTrue);
    },
  );
  testWidgets(
    'new-entry generator fills a concealed password without applying or saving',
    (tester) async {
      final core = SyntheticCore();
      await prepare(tester, core);
      await tester.tap(find.byKey(const Key('new-entry')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('workspace-Title')),
        'Synthetic generated entry',
      );
      await openGenerator(tester);
      await tester.tap(find.byKey(const Key('generate-password')));
      await tester.pumpAndSettle();
      final fieldBeforeUse = tester.widget<TextField>(
        find.byKey(const Key('workspace-Password')),
      );
      expect(fieldBeforeUse.controller!.text, isEmpty);
      expect(find.byKey(const Key('generated-preview')), findsOneWidget);
      expect(find.textContaining('随机性下界：120 位'), findsOneWidget);
      expect(core.mutations, 0);
      await tester.ensureVisible(
        find.byKey(const Key('use-generated-password')),
      );
      await tester.tap(find.byKey(const Key('use-generated-password')));
      await tester.pumpAndSettle();
      await tester.ensureVisible(
        find.byKey(const Key('workspace-Password'), skipOffstage: false),
      );
      await tester.pumpAndSettle();
      final field = tester.widget<TextField>(
        find.byKey(const Key('workspace-Password')),
      );
      expect(field.controller!.text.length, 24);
      expect(field.obscureText, isTrue);
      expect(core.mutations, 0);
      expect(core.saves, 0);
      await tester.tap(find.byKey(const Key('workspace-save')));
      await tester.pumpAndSettle();
      final fields = core.lastMutation!['fields'] as List;
      expect(
        (fields.firstWhere((f) => f['name'] == 'Password')['value'] as String)
            .length,
        24,
      );
      expect(core.saves, 1);
    },
  );
  testWidgets(
    'existing password generation only applies when edit is confirmed',
    (tester) async {
      final core = SyntheticCore();
      await prepare(tester, core);
      await tester.tap(find.byKey(const Key('edit-entry-workspace')));
      await tester.pumpAndSettle();
      await openGenerator(tester);
      await tester.ensureVisible(find.byKey(const Key('generate-password')));
      await tester.tap(find.byKey(const Key('generate-password')));
      await tester.pumpAndSettle();
      expect(core.editedFields, isNull);
      expect(find.byKey(const Key('generated-preview')), findsOneWidget);
      expect(find.textContaining('随机性下界：120 位'), findsOneWidget);
      await tester.ensureVisible(
        find.byKey(const Key('use-generated-password')),
      );
      await tester.tap(find.byKey(const Key('use-generated-password')));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<TextField>(find.byKey(const Key('workspace-Password')))
            .obscureText,
        isTrue,
      );
      await tester.ensureVisible(find.byKey(const Key('workspace-save')));
      await tester.tap(find.byKey(const Key('workspace-save')));
      await tester.pumpAndSettle();
      final edits = jsonDecode(core.editedFields!) as List;
      expect(edits.length, 1);
      expect(edits.first['name'], 'Password');
      expect((edits.first['value'] as String).length, 24);
    },
  );
  testWidgets(
    'phrase mode defaults to six words and only updates the draft after use',
    (tester) async {
      final core = SyntheticCore();
      await prepare(tester, core);
      await tester.tap(find.byKey(const Key('new-entry')));
      await tester.pumpAndSettle();
      await openGenerator(tester);
      await tester.tap(find.text('易记密码短语'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('generator-words')), findsOneWidget);
      expect(find.byKey(const Key('generator-length')), findsNothing);
      expect(find.byKey(const Key('generator-excluded')), findsNothing);
      await tester.ensureVisible(find.byKey(const Key('generate-password')));
      await tester.tap(find.byKey(const Key('generate-password')));
      await tester.pumpAndSettle();
      expect(core.generationOptions!['mode'], 'phrase');
      expect(core.generationOptions!['words'], 6);
      expect(find.byKey(const Key('generated-preview')), findsOneWidget);
      expect(find.textContaining('随机性下界：77 位'), findsOneWidget);
      expect(
        tester
            .widget<TextField>(find.byKey(const Key('workspace-Password')))
            .controller!
            .text,
        isEmpty,
      );
      expect(core.mutations, 0);
      await tester.tap(find.text('随机密码'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('generated-preview')), findsNothing);
      expect(find.byKey(const Key('generated-entropy-hint')), findsNothing);
      await tester.tap(find.text('易记密码短语'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byKey(const Key('generate-password')));
      await tester.tap(find.byKey(const Key('generate-password')));
      await tester.pumpAndSettle();
      expect(core.generations, 2);
      await tester.ensureVisible(
        find.byKey(const Key('use-generated-password')),
      );
      await tester.tap(find.byKey(const Key('use-generated-password')));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<TextField>(find.byKey(const Key('workspace-Password')))
            .controller!
            .text
            .split(' ')
            .length,
        6,
      );
      expect(core.mutations, 0);
      expect(core.saves, 0);
      await tester.pump(const Duration(milliseconds: 400));
    },
  );
  testWidgets(
    'generator policy controls forbid empty classes and pass requested settings',
    (tester) async {
      final core = SyntheticCore();
      await prepare(tester, core);
      await tester.tap(find.byKey(const Key('new-entry')));
      await tester.pumpAndSettle();
      await openGenerator(tester);
      for (final label in ['大写字母', '小写字母', '数字', '符号']) {
        await tester.ensureVisible(find.widgetWithText(FilterChip, label));
        await tester.tap(find.widgetWithText(FilterChip, label));
        await tester.pumpAndSettle();
      }
      expect(
        tester
            .widget<TextButton>(find.byKey(const Key('generate-password')))
            .onPressed,
        isNull,
      );
      await tester.tap(find.widgetWithText(FilterChip, '数字'));
      final dropdown = tester.widget<DropdownButton<int>>(
        find.byKey(const Key('generator-length')),
      );
      dropdown.onChanged!(32);
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byKey(const Key('generator-excluded')));
      await tester.enterText(find.byKey(const Key('generator-excluded')), '09');
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byKey(const Key('generate-password')));
      await tester.tap(find.byKey(const Key('generate-password')));
      await tester.pumpAndSettle();
      expect(core.generationOptions!['classes'], 4);
      expect(core.generationOptions!['length'], 32);
      expect(core.generationOptions!['excludeSimilar'], isTrue);
      expect(core.generationOptions!['excluded'], '09');
    },
  );
  testWidgets('low entropy hint recommends changing the generation policy', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    final core = SyntheticCore()..generatedEntropyBits = 0;
    await prepare(tester, core);
    await tester.tap(find.byKey(const Key('new-entry')));
    await tester.pumpAndSettle();
    await openGenerator(tester);
    expect(find.byKey(const Key('generated-entropy-hint')), findsNothing);
    await tester.ensureVisible(find.byKey(const Key('generate-password')));
    await tester.tap(find.byKey(const Key('generate-password')));
    await tester.pumpAndSettle();
    expect(find.textContaining('随机性下界：0 位。建议增加长度'), findsOneWidget);
    expect(
      tester
          .getSemantics(find.byKey(const Key('generated-entropy-hint')))
          .getSemanticsData()
          .flagsCollection
          .isLiveRegion,
      isTrue,
    );
    expect(core.mutations, 0);
    await tester.tap(find.byKey(const Key('cancel-generated-password')));
    await tester.pumpAndSettle();
    handle.dispose();
  });
  testWidgets(
    'generator failure leaves current password intact and permits retry',
    (tester) async {
      final core = SyntheticCore()..failGeneration = true;
      await prepare(tester, core);
      await tester.tap(find.byKey(const Key('new-entry')));
      await tester.pumpAndSettle();
      final field = tester.widget<TextField>(
        find.byKey(const Key('workspace-Password')),
      );
      await tester.enterText(
        find.byKey(const Key('workspace-Password')),
        'Synthetic unchanged',
      );
      final originalLength = field.controller!.text.length;
      await openGenerator(tester);
      await tester.ensureVisible(find.byKey(const Key('generate-password')));
      await tester.tap(find.byKey(const Key('generate-password')));
      await tester.pumpAndSettle();
      expect(field.controller!.text.length, originalLength);
      expect(find.text('暂时无法生成密码，请重试'), findsOneWidget);
      core.failGeneration = false;
      await tester.tap(find.byKey(const Key('generate-password')));
      await tester.pumpAndSettle();
      expect(field.controller!.text.length, originalLength);
      await tester.ensureVisible(
        find.byKey(const Key('use-generated-password')),
      );
      await tester.tap(find.byKey(const Key('use-generated-password')));
      await tester.pumpAndSettle();
      expect(field.controller!.text.length, 24);
      expect(core.generations, 2);
    },
  );
  testWidgets(
    'generator rejects unsupported exclusion input before Core call',
    (tester) async {
      final core = SyntheticCore();
      await prepare(tester, core);
      await tester.tap(find.byKey(const Key('new-entry')));
      await tester.pumpAndSettle();
      await openGenerator(tester);
      await tester.ensureVisible(find.byKey(const Key('generator-excluded')));
      await tester.enterText(find.byKey(const Key('generator-excluded')), 'é');
      await tester.pumpAndSettle();
      expect(find.text('请使用英文键盘字符'), findsOneWidget);
      expect(
        tester
            .widget<TextButton>(find.byKey(const Key('generate-password')))
            .onPressed,
        isNull,
      );
      expect(core.generations, 0);
      await tester.enterText(find.byKey(const Key('generator-excluded')), '@#');
      await tester.pumpAndSettle();
      expect(find.text('请使用英文键盘字符'), findsNothing);
      expect(
        tester
            .widget<TextButton>(find.byKey(const Key('generate-password')))
            .onPressed,
        isNotNull,
      );
    },
  );
  testWidgets('generator explains an exclusion that empties a selected class', (
    tester,
  ) async {
    final core = SyntheticCore()..invalidGeneration = true;
    await prepare(tester, core);
    await tester.tap(find.byKey(const Key('new-entry')));
    await tester.pumpAndSettle();
    await openGenerator(tester);
    await tester.ensureVisible(find.byKey(const Key('generator-excluded')));
    await tester.enterText(
      find.byKey(const Key('generator-excluded')),
      '0123456789',
    );
    await tester.ensureVisible(find.byKey(const Key('generate-password')));
    await tester.tap(find.byKey(const Key('generate-password')));
    await tester.pumpAndSettle();
    expect(find.text('排除字符后没有可用的字符，请调整选项'), findsOneWidget);
    expect(core.mutations, 0);
  });
  testWidgets('cancel during generation cannot fill a closed editor', (
    tester,
  ) async {
    final core = SyntheticCore();
    await prepare(tester, core);
    await tester.tap(find.byKey(const Key('new-entry')));
    await tester.pumpAndSettle();
    await openGenerator(tester);
    core.generationCompletion = Completer<Object?>();
    await tester.ensureVisible(find.byKey(const Key('generate-password')));
    await tester.tap(find.byKey(const Key('generate-password')));
    await tester.pump();
    expect(
      tester
          .widget<KButton>(find.byKey(const Key('workspace-save')))
          .onPressed,
      isNull,
    );
    expect((core.reportedInterface?['commandAvailability'] as Map?)?['saveRequested'], isFalse);
    await tester.tap(find.byKey(const Key('cancel-generated-password')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('workspace-cancel')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('放弃草稿'));
    await tester.pumpAndSettle();
    core.generationCompletion!.complete(
      jsonEncode({
        'epoch': 1,
        'entropyBits': 120,
        'value': List.filled(24, 'G').join(),
      }),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('workspace-Password')), findsNothing);
    expect(core.mutations, 0);
    expect(tester.takeException(), isNull);
  });
  testWidgets('lock discards late generated values and wipes password input', (
    tester,
  ) async {
    final core = SyntheticCore();
    await prepare(tester, core);
    await tester.tap(find.byKey(const Key('new-entry')));
    await tester.pumpAndSettle();
    await openGenerator(tester);
    core.generationCompletion = Completer<Object?>();
    await tester.ensureVisible(find.byKey(const Key('generate-password')));
    await tester.tap(find.byKey(const Key('generate-password')));
    await tester.pump();
    await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .handlePlatformMessage(
          coreChannel.name,
          const StandardMethodCodec().encodeMethodCall(
            const MethodCall('locked'),
          ),
          (_) {},
        );
    await tester.pumpAndSettle();
    core.generationCompletion!.complete(
      jsonEncode({
        'epoch': 1,
        'entropyBits': 120,
        'value': List.filled(24, 'G').join(),
      }),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('workspace-Password')), findsNothing);
    expect(find.text('Synthetic title'), findsNothing);
    expect(tester.takeException(), isNull);
  });
  testWidgets('generator remains usable at the minimum supported window size', (
    tester,
  ) async {
    final core = SyntheticCore();
    await prepare(tester, core);
    tester.view.physicalSize = const Size(900, 640);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('new-entry')));
    await tester.pumpAndSettle();
    await openGenerator(tester);
    final popover = tester.getRect(find.byKey(const Key('generator-popover')));
    expect(popover.left, greaterThanOrEqualTo(0));
    expect(popover.right, lessThanOrEqualTo(900));
    await tester.ensureVisible(find.byKey(const Key('generate-password')));
    await tester.tap(find.byKey(const Key('generate-password')));
    await tester.pumpAndSettle();
    expect(core.generations, 1);
    expect(find.byKey(const Key('generated-preview')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
  testWidgets('escape closes generator before leaving the edit workspace', (
    tester,
  ) async {
    final core = SyntheticCore();
    await prepare(tester, core);
    await tester.tap(find.byKey(const Key('new-entry')));
    await tester.pumpAndSettle();
    await openGenerator(tester);
    core.generationCompletion = Completer<Object?>();
    await tester.ensureVisible(find.byKey(const Key('generate-password')));
    await tester.tap(find.byKey(const Key('generate-password')));
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('generator-popover')), findsNothing);
    expect(find.byKey(const Key('workspace-save')), findsOneWidget);
    core.generationCompletion!.complete(
      jsonEncode({
        'epoch': 1,
        'entropyBits': 120,
        'value': List.filled(24, 'G').join(),
      }),
    );
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<TextField>(find.byKey(const Key('workspace-Password')))
          .controller!
          .text,
      isEmpty,
    );
    expect(core.mutations, 0);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    await tester.tap(find.text('放弃草稿'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('workspace-save')), findsNothing);
    expect(tester.takeException(), isNull);
  });
  testWidgets(
    'recent selection opens the normal locked vault without credentials',
    (tester) async {
      final core = SyntheticCore()
        ..recents.add({
          'id': 'synthetic-recent-id',
          'name': 'Synthetic recent.kdbx',
        });
      await prepare(tester, core);
      await tester.tap(find.byKey(const Key('recent-vaults')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Synthetic recent.kdbx'));
      await tester.pumpAndSettle();
      expect(core.recentID, 'synthetic-recent-id');
      expect(core.opens, 2);
      expect(core.unlocks, 1);
      expect(find.byKey(const Key('password')), findsOneWidget);
      expect(
        tester
            .widget<TextField>(find.byKey(const Key('password')))
            .controller!
            .text
            .isEmpty,
        isTrue,
      );
    },
  );
  testWidgets('recent selection stops automatically when pending save fails', (
    tester,
  ) async {
    final core = SyntheticCore()
      ..recents.add({
        'id': 'synthetic-recent-id',
        'name': 'Synthetic recent.kdbx',
      });
    await prepare(tester, core);
    await stageGroup(tester, core);
    core.failSave = true;
    await tester.tap(find.byKey(const Key('recent-vaults')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Synthetic recent.kdbx'));
    await tester.pumpAndSettle();
    expect(find.text('保存对密码库的修改？'), findsNothing);
    expect(find.text('无法保存密码库，请检查空间与权限后重试'), findsOneWidget);
    expect(core.saves, 1);
    expect(core.recentID, isNull);
    expect(core.dirty, isTrue);
    expect(core.opens, 1);
  });
  testWidgets('clearing recent records leaves the unlocked library untouched', (
    tester,
  ) async {
    final core = SyntheticCore()
      ..recents.add({
        'id': 'synthetic-recent-id',
        'name': 'Synthetic recent.kdbx',
      });
    await prepare(tester, core);
    await tester.tap(find.byKey(const Key('recent-vaults')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('清除最近记录'));
    await tester.pumpAndSettle();
    expect(core.clearedRecents, 1);
    expect(core.unlocks, 1);
    expect(core.opens, 1);
    expect(find.widgetWithText(EntryDetailHeader, 'Synthetic title'), findsOneWidget);
    await tester.tap(find.byKey(const Key('recent-vaults')));
    await tester.pumpAndSettle();
    expect(find.text('尚无最近打开的密码库'), findsOneWidget);
  });
  testWidgets(
    'expired recent authorization offers regular opening and does not unlock',
    (tester) async {
      final core = SyntheticCore()
        ..failRecent = true
        ..recents.add({
          'id': 'synthetic-recent-id',
          'name': 'Synthetic recent.kdbx',
        });
      await prepare(tester, core);
      await tester.tap(find.byKey(const Key('recent-vaults')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Synthetic recent.kdbx'));
      await tester.pumpAndSettle();
      expect(find.text('文件访问已失效，请重新选择密码库。'), findsOneWidget);
      expect(find.text('重新选择密码库'), findsOneWidget);
      expect(core.opens, 1);
      expect(core.unlocks, 1);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'command F focuses global search and selects its existing query',
    (tester) async {
      final core = SyntheticCore();
      await prepare(tester, core);
      await tester.enterText(find.byKey(const Key('filter')), 'Synthetic');
      await tester.pumpAndSettle();
      Focus.of(tester.element(find.byKey(const Key('open')))).requestFocus();
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<TextField>(find.byKey(const Key('filter')))
            .focusNode!
            .hasFocus,
        isFalse,
      );
      await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      await tester.pumpAndSettle();
      final field = tester.widget<TextField>(find.byKey(const Key('filter')));
      expect(field.focusNode!.hasFocus, isTrue);
      expect(
        field.controller!.selection,
        const TextSelection(baseOffset: 0, extentOffset: 9),
      );
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'attachment directory and explicit export never expose file bytes to UI',
    (tester) async {
      final core = SyntheticCore();
      await prepare(tester, core);
      await tester.tap(find.byTooltip('附件'));
      await tester.pumpAndSettle();
      expect(find.text('synthetic.bin'), findsOneWidget);
      expect(core.attachmentExports, 0);
      await tester.tap(find.byTooltip('导出附件'));
      await tester.pumpAndSettle();
      expect(core.attachmentExports, 1);
      expect(find.text('已导出附件'), findsOneWidget);
      expect(core.dirty, isFalse);
    },
  );
  testWidgets('add and confirmed remove each save once with history', (
    tester,
  ) async {
    final core = SyntheticCore();
    await prepare(tester, core);
    await tester.tap(find.byTooltip('附件'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('add-attachment')));
    await tester.pumpAndSettle();
    expect(find.text('added.bin'), findsOneWidget);
    expect(core.authorized, isTrue);
    expect(core.dirty, isFalse);
    await tester.tap(find.byTooltip('删除附件').last);
    await tester.pumpAndSettle();
    expect(core.mutations, 0);
    await tester.tap(find.text('确认删除'));
    await tester.pumpAndSettle();
    expect(core.lastMutation?['kind'], 'remove_attachment');
    expect(core.attachmentItems.length, 1);
    expect(core.historyTotal, 4);
    expect(core.saves, 2);
  });
  testWidgets(
    'failed attachment removal retains confirmation and permits retry',
    (tester) async {
      final core = SyntheticCore()..failMutation = true;
      await prepare(tester, core);
      await tester.tap(find.byKey(const Key('entry-more-actions')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('附件…'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('删除附件'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('确认删除'));
      await tester.pumpAndSettle();
      expect(find.text('无法保留修改，请检查空间与权限后重试'), findsOneWidget);
      expect(core.attachmentItems.length, 1);
      core.failMutation = false;
      await tester.tap(find.text('确认删除'));
      await tester.pumpAndSettle();
      expect(find.text('此条目没有附件'), findsOneWidget);
      expect(core.historyTotal, 3);
    },
  );
  testWidgets(
    'canceled attachment selection makes no change and fits minimum window',
    (tester) async {
      final core = SyntheticCore()..cancelAttachment = true;
      await prepare(tester, core);
      tester.view.physicalSize = const Size(900, 640);
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('附件'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('add-attachment')));
      await tester.pumpAndSettle();
      expect(core.dirty, isFalse);
      expect(core.attachmentItems.length, 1);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'unavailable recovery metadata keeps browsing read only until explicit reopen',
    (tester) async {
      final core = SyntheticCore()..metadataUnavailable = true;
      await prepare(tester, core);
      expect(find.byKey(const Key('read-only-notice')), findsOneWidget);
      expect(find.byTooltip('查看'), findsWidgets);
      expect(
        tester
            .widget<TextButton>(find.byKey(const Key('edit-entry-workspace')))
            .onPressed,
        isNull,
      );
      expect(find.byKey(const Key('new-group')), findsNothing);
      expect(core.authorizations, 0);
      core.metadataUnavailable = false;
      // Availability changing alone cannot promote the existing read-only token.
      await tester.pump(const Duration(seconds: 2));
      expect(
        tester
            .widget<TextButton>(find.byKey(const Key('edit-entry-workspace')))
            .onPressed,
        isNull,
      );
      await tester.tap(find.text('重新打开'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('read-only-notice')), findsNothing);
      expect(find.byKey(const Key('password')), findsOneWidget);
      await tester.enterText(
        find.byKey(const Key('password')),
        'synthetic-only',
      );
      await tester.tap(find.byKey(const Key('unlock')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Synthetic title'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('edit-entry-workspace')), findsWidgets);
      expect(core.unlocks, 2);
      expect(core.saves, 0);
    },
  );
  testWidgets(
    'cancelled retry preserves read-only notice and locking removes it',
    (tester) async {
      final core = SyntheticCore()..metadataUnavailable = true;
      await prepare(tester, core);
      core.openCompletion = Completer<Object?>()..complete(null);
      await tester.tap(find.text('重新打开'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('read-only-notice')), findsOneWidget);
      expect(
        tester
            .widget<TextButton>(find.byKey(const Key('edit-entry-workspace')))
            .onPressed,
        isNull,
      );
      await tester.tap(find.byKey(const Key('lock')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('read-only-notice')), findsNothing);
      expect(core.saves, 0);
      expect(core.discards, 0);
    },
  );
  testWidgets('readonly attachment view allows export but not mutations', (
    tester,
  ) async {
    final core = SyntheticCore()..readOnly = true;
    await prepare(tester, core);
    await tester.tap(find.byTooltip('附件'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('add-attachment')), findsNothing);
    expect(find.byTooltip('删除附件'), findsNothing);
    await tester.tap(find.byTooltip('导出附件'));
    await tester.pumpAndSettle();
    expect(core.attachmentExports, 1);
  });
  testWidgets(
    'locking dismisses attachments and rejects late file-selection results',
    (tester) async {
      final core = SyntheticCore()..attachmentCompletion = Completer<Object?>();
      await prepare(tester, core);
      await tester.tap(find.byTooltip('附件'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('add-attachment')));
      await tester.pump();
      await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .handlePlatformMessage(
            coreChannel.name,
            const StandardMethodCodec().encodeMethodCall(
              const MethodCall('locked'),
            ),
            (_) {},
          );
      await tester.pumpAndSettle();
      core.attachmentCompletion!.complete({'dirty': true, 'authorized': true});
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.text('synthetic.bin'), findsNothing);
      expect(find.byKey(const Key('save')), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'credential confirmation rejects mismatches before changing the vault',
    (tester) async {
      final core = SyntheticCore();
      await prepare(tester, core);
      await openCredentials(tester);
      await tester.enterText(
        find.byKey(const Key('new-master-password')),
        'synthetic new master',
      );
      await tester.enterText(
        find.byKey(const Key('confirm-master-password')),
        'synthetic mismatch',
      );
      await tester.tap(find.byKey(const Key('apply-credentials')));
      await tester.pumpAndSettle();
      expect(find.text('两次输入的密码不一致'), findsOneWidget);
      expect(core.credentialChanges, 0);
      expect(core.dirty, isFalse);
    },
  );
  testWidgets('credential confirmation saves once and clears dialog inputs', (
    tester,
  ) async {
    final core = SyntheticCore();
    await prepare(tester, core);
    await openCredentials(tester);
    final input = tester
        .widget<TextField>(find.byKey(const Key('new-master-password')))
        .controller!;
    await tester.enterText(
      find.byKey(const Key('new-master-password')),
      'synthetic new master',
    );
    await tester.enterText(
      find.byKey(const Key('confirm-master-password')),
      'synthetic new master',
    );
    await tester.tap(find.byKey(const Key('apply-credentials')));
    await tester.pumpAndSettle();
    expect(core.credentialChanges, 1);
    expect(
      core.credentialArguments?['password'] == 'synthetic new master',
      isTrue,
    );
    expect(core.credentialArguments!.containsKey('useKeyfile'), isFalse);
    expect(core.dirty, isFalse);
    expect(core.saves, 1);
    expect(find.byKey(const Key('new-master-password')), findsNothing);
    expect(input.text.isEmpty, isTrue);
  });
  testWidgets(
    'master password reset exposes no keyfile or credential-mode controls',
    (tester) async {
      final core = SyntheticCore();
      await prepare(tester, core);
      await openCredentials(tester);
      expect(find.text('修改主密码'), findsOneWidget);
      expect(find.text('使用新的主密码'), findsNothing);
      expect(find.text('选择密钥文件…'), findsNothing);
      expect(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.byType(CheckboxListTile),
        ),
        findsNothing,
      );
      expect(find.byKey(const Key('new-master-password')), findsOneWidget);
      expect(find.byKey(const Key('confirm-master-password')), findsOneWidget);
      expect(core.credentialChanges, 0);
    },
  );
  testWidgets(
    'empty master password is rejected and reset form fits minimum window',
    (tester) async {
      final core = SyntheticCore();
      await prepare(tester, core);
      tester.view.physicalSize = const Size(900, 640);
      await tester.pumpAndSettle();
      await openCredentials(tester);
      await tester.tap(find.byKey(const Key('apply-credentials')));
      await tester.pumpAndSettle();
      expect(find.text('请输入新的主密码'), findsOneWidget);
      expect(core.credentialChanges, 0);
      expect(core.saves, 0);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets('failed credential change keeps the input and permits retry', (
    tester,
  ) async {
    final core = SyntheticCore()..failCredentials = true;
    await prepare(tester, core);
    await openCredentials(tester);
    await tester.enterText(
      find.byKey(const Key('new-master-password')),
      'synthetic new master',
    );
    await tester.enterText(
      find.byKey(const Key('confirm-master-password')),
      'synthetic new master',
    );
    await tester.tap(find.byKey(const Key('apply-credentials')));
    await tester.pumpAndSettle();
    expect(find.text('无法安全保留新主密码，请检查空间与权限后重试'), findsOneWidget);
    expect(core.dirty, isFalse);
    expect(
      tester
          .widget<TextField>(find.byKey(const Key('new-master-password')))
          .controller!
          .text
          .isNotEmpty,
      isTrue,
    );
    core.failCredentials = false;
    await tester.tap(find.byKey(const Key('apply-credentials')));
    await tester.pumpAndSettle();
    expect(core.credentialChanges, 2);
    expect(core.dirty, isFalse);
    expect(core.saves, 1);
  });
  testWidgets(
    'lock wipes proposed credentials immediately and refuses a late accepted result',
    (tester) async {
      final core = SyntheticCore()..credentialCompletion = Completer<Object?>();
      await prepare(tester, core);
      await openCredentials(tester);
      await tester.enterText(
        find.byKey(const Key('new-master-password')),
        'synthetic new master',
      );
      await tester.enterText(
        find.byKey(const Key('confirm-master-password')),
        'synthetic new master',
      );
      final input = tester
          .widget<TextField>(find.byKey(const Key('new-master-password')))
          .controller!;
      await tester.tap(find.byKey(const Key('apply-credentials')));
      await tester.pump();
      await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .handlePlatformMessage(
            coreChannel.name,
            const StandardMethodCodec().encodeMethodCall(
              const MethodCall('locked'),
            ),
            (_) {},
          );
      await tester.pump();
      expect(input.text.isEmpty, isTrue);
      await tester.pumpAndSettle();
      core.credentialCompletion!.complete({
        'dirty': true,
        'authorized': true,
        'revision': 1,
      });
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.byKey(const Key('save')), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'host lock observed before native event retains authentication identity and allows retry',
    (tester) async {
      final core = SyntheticCore()
        ..unlockVaultName = 'Synthetic readable vault';
      await prepare(tester, core);
      core.snapshotUnlocked = false;
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('unlock')), findsOneWidget);
      expect(find.text('Synthetic readable vault'), findsOneWidget);
      expect(find.text('密码库已锁定，请重新打开。'), findsNothing);
      await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .handlePlatformMessage(
            coreChannel.name,
            const StandardMethodCodec().encodeMethodCall(
              const MethodCall('locked'),
            ),
            (_) {},
          );
      await tester.pumpAndSettle();
      expect(find.text('Synthetic readable vault'), findsOneWidget);
      core.snapshotUnlocked = true;
      await tester.enterText(
        find.byKey(const Key('password')),
        'synthetic-only',
      );
      await tester.tap(find.byKey(const Key('unlock')));
      await tester.pumpAndSettle();
      expect(core.unlocks, 2);
      expect(find.text('Synthetic title'), findsOneWidget);
    },
  );
  for (final failure in [
    'synthetic_host_locked',
    'synthetic_transport_failure',
  ]) {
    testWidgets(
      'typed HostState $failure closes the draft without legacy retry',
      (tester) async {
        final core = SyntheticCore();
        await prepare(tester, core);
        await startEdit(tester);
        final input = tester
            .widget<TextField>(find.byKey(const Key('workspace-Title')))
            .controller!;
        final reads = core.snapshotReads;
        core.snapshotFailure = failure;
        await tester.pump(const Duration(seconds: 2));
        await tester.pumpAndSettle();
        expect(core.snapshotReads, reads + 1);
        expect(input.text, isEmpty);
        expect(find.byKey(const Key('workspace-save')), findsNothing);
        if (failure == 'synthetic_host_locked') {
          expect(find.byKey(const Key('unlock')), findsOneWidget);
          expect(find.text('密码库已锁定，请重新打开。'), findsNothing);
        } else {
          expect(find.text('连接已中断，请重新打开密码库。'), findsOneWidget);
        }
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }
  testWidgets(
    'snapshot invalidation dismisses credentials even when the lock event was missed',
    (tester) async {
      final core = SyntheticCore();
      await prepare(tester, core);
      await openCredentials(tester);
      await tester.enterText(
        find.byKey(const Key('new-master-password')),
        'synthetic new master',
      );
      final input = tester
          .widget<TextField>(find.byKey(const Key('new-master-password')))
          .controller!;
      core.snapshotUnlocked = false;
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
      expect(input.text.isEmpty, isTrue);
      expect(find.byType(AlertDialog), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'unavailable typed save state blocks password submission and permits reopening',
    (tester) async {
      final core = SyntheticCore()..missingCredentialRevision = true;
      await prepare(tester, core);
      await openCredentials(tester);
      expect(find.text('无法读取当前密码库状态，请重新打开密码库后重试'), findsOneWidget);
      expect(core.credentialChanges, 0);
      expect(find.byKey(const Key('new-master-password')), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'history metadata never reads values until requested and close clears fields',
    (tester) async {
      final core = SyntheticCore();
      await prepare(tester, core);
      await tester.tap(find.byTooltip('历史记录'));
      await tester.pumpAndSettle();
      expect(core.historyReads, 0);
      await tester.tap(find.byKey(const ValueKey('history-0')));
      await tester.pumpAndSettle();
      expect(core.historyReads, 0);
      await tester.tap(find.byKey(const ValueKey('history-field-1')));
      await tester.pumpAndSettle();
      final field = tester.widget<TextField>(find.byType(TextField).last);
      expect(field.controller!.text.isNotEmpty, isTrue);
      expect(field.canRequestFocus, isFalse);
      await tester.tap(find.text('关闭'));
      await tester.pumpAndSettle();
      expect(core.mutations, 0);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'history restore is explicit and safely saves before reporting completion',
    (tester) async {
      final core = SyntheticCore();
      await prepare(tester, core);
      await tester.tap(find.byKey(const Key('entry-more-actions')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('历史记录…'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('history-0')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('restore-history')));
      await tester.pumpAndSettle();
      expect(core.mutations, 0);
      expect(find.textContaining('当前内容会先保留为历史'), findsOneWidget);
      await tester.tap(find.text('确认恢复'));
      await tester.pumpAndSettle();
      expect(core.lastMutation, {
        'kind': 'restore_history',
        'id': 'synthetic-id',
        'index': 0,
        'revision': 0,
      });
      expect(core.historyTotal, 3);
      expect(core.dirty, isFalse);
      expect(core.saves, 1);
      expect(find.text('条目'), findsNothing);
    },
  );
  testWidgets(
    'failed history restoration keeps the version and permits retry',
    (tester) async {
      final core = SyntheticCore()..failMutation = true;
      await prepare(tester, core);
      await tester.tap(find.byKey(const Key('entry-more-actions')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('历史记录…'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('history-0')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('restore-history')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('确认恢复'));
      await tester.pumpAndSettle();
      expect(find.text('无法保留恢复修改，请检查空间与权限后重试'), findsOneWidget);
      expect(core.dirty, isFalse);
      expect(core.historyTotal, 2);
      core.failMutation = false;
      await tester.tap(find.text('确认恢复'));
      await tester.pumpAndSettle();
      expect(core.mutations, 2);
      expect(core.historyTotal, 3);
      expect(core.dirty, isFalse);
      expect(core.saves, 1);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets('history confirmation fits the minimum supported window', (
    tester,
  ) async {
    final core = SyntheticCore();
    await prepare(tester, core);
    tester.view.physicalSize = const Size(900, 640);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('历史记录'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('history-0')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('restore-history')));
    await tester.pumpAndSettle();
    expect(find.text('确认恢复'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
  testWidgets(
    'late history values cannot populate a different selected version',
    (tester) async {
      final core = SyntheticCore()..historyCompletion = Completer<Object?>();
      await prepare(tester, core);
      await tester.tap(find.byTooltip('历史记录'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('history-0')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('history-field-1')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('history-1')));
      await tester.pumpAndSettle();
      core.historyCompletion!.complete(
        jsonEncode({
          'epoch': 1,
          'revision': 0,
          'value': 'synthetic late protected value',
        }),
      );
      await tester.pumpAndSettle();
      expect(find.byType(TextField), findsOneWidget); // Background search only.
      expect(core.mutations, 0);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'locking wipes a visible history field and rejects its late replacement',
    (tester) async {
      final core = SyntheticCore();
      await prepare(tester, core);
      await tester.tap(find.byTooltip('历史记录'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('history-0')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('history-field-1')));
      await tester.pumpAndSettle();
      final controller = tester
          .widget<TextField>(find.byType(TextField).last)
          .controller!;
      expect(controller.text.isNotEmpty, isTrue);
      await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .handlePlatformMessage(
            coreChannel.name,
            const StandardMethodCodec().encodeMethodCall(
              const MethodCall('locked'),
            ),
            (_) {},
          );
      await tester.pump();
      expect(controller.text.isEmpty, isTrue);
      await tester.pumpAndSettle();
      expect(find.text('历史记录'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'empty history is an actionable normal state without restoration',
    (tester) async {
      final core = SyntheticCore()..historyTotal = 0;
      await prepare(tester, core);
      await tester.tap(find.byTooltip('历史记录'));
      await tester.pumpAndSettle();
      expect(find.text('此条目还没有历史记录'), findsOneWidget);
      expect(
        tester
            .widget<FilledButton>(find.byKey(const Key('restore-history')))
            .onPressed,
        isNull,
      );
      expect(core.historyReads, 0);
    },
  );
  testWidgets('field edit writes to disk before closing the editor', (
    tester,
  ) async {
    final core = SyntheticCore();
    await prepare(tester, core);
    await startEdit(tester);
    await apply(tester);
    expect(core.saves, 1);
    expect(core.fieldEdits, 1);
    expect(core.dirty, isFalse);
    expect(find.textContaining('· 未保存'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });
  testWidgets('wide workspace commits two fields in one edit and one save', (
    tester,
  ) async {
    final core = SyntheticCore();
    await prepare(tester, core);
    tester.view.physicalSize = const Size(900, 640);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('edit-entry-workspace')));
    await tester.pumpAndSettle();
    expect(find.text('登录信息'), findsOneWidget);
    await tester.enterText(
      find.byKey(const Key('workspace-Title')),
      'Synthetic revised title',
    );
    await tester.enterText(
      find.byKey(const Key('workspace-Password')),
      'synthetic-revised-password',
    );
    expect(core.editedFields, isNull);
    expect(core.saves, 0);
    await tester.tap(find.byKey(const Key('workspace-save')));
    await tester.pumpAndSettle();
    final edits = jsonDecode(core.editedFields!) as List;
    expect(edits.map((e) => e['name']).toSet(), {'Title', 'Password'});
    expect(core.saves, 1);
    expect(core.dirty, isFalse);
    expect(find.byKey(const Key('workspace-save')), findsNothing);
  });
  testWidgets('workspace edits and moves an entry in one edit and one save', (
    tester,
  ) async {
    final core = SyntheticCore();
    core.groupItems.add({
      'id': 'work',
      'parent': 'root',
      'name': 'Work',
      'depth': 1,
      'entries': 0,
    });
    await prepare(tester, core);
    await tester.tap(find.byKey(const Key('edit-entry-workspace')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('workspace-group')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('workspace-group-work')));
    await tester.tap(find.byKey(const Key('workspace-group-apply')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('workspace-Title')),
      'Synthetic moved title',
    );
    await tester.tap(find.byKey(const Key('workspace-save')));
    await tester.pumpAndSettle();
    expect(core.fieldEdits, 1);
    expect(core.editedGroup, 'work');
    final edits = jsonDecode(core.editedFields!) as List;
    expect(edits.length, 1);
    expect(edits.single['name'], 'Title');
    expect(core.saves, 1);
    expect(core.mutations, 0);
    await tester.pumpWidget(const SizedBox.shrink());
  });
  testWidgets('workspace moves an entry without field edits in one save', (
    tester,
  ) async {
    final core = SyntheticCore();
    core.groupItems.add({
      'id': 'work',
      'parent': 'root',
      'name': 'Work',
      'depth': 1,
      'entries': 0,
    });
    await prepare(tester, core);
    await tester.tap(find.byKey(const Key('edit-entry-workspace')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('workspace-group')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('workspace-group-work')));
    await tester.tap(find.byKey(const Key('workspace-group-apply')));
    await tester.pumpAndSettle();
    expect(core.fieldEdits, 0);
    await tester.tap(find.byKey(const Key('workspace-save')));
    await tester.pumpAndSettle();
    expect(core.editedGroup, 'work');
    expect(jsonDecode(core.editedFields!), isEmpty);
    expect(core.saves, 1);
    expect(core.fieldEdits, 1);
    await tester.pumpWidget(const SizedBox.shrink());
  });
  testWidgets(
    'group move draft survives a failed save and retries only the write',
    (tester) async {
      final core = SyntheticCore()..failSave = true;
      core.groupItems.add({
        'id': 'work',
        'parent': 'root',
        'name': 'Work',
        'depth': 1,
        'entries': 0,
      });
      await prepare(tester, core);
      await tester.tap(find.byKey(const Key('edit-entry-workspace')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('workspace-group')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('workspace-group-work')));
      await tester.tap(find.byKey(const Key('workspace-group-apply')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('workspace-Title')),
        'Synthetic pending move',
      );
      await tester.tap(find.byKey(const Key('workspace-save')));
      await tester.pumpAndSettle();
      expect(core.fieldEdits, 1);
      expect(core.editedGroup, 'work');
      expect(find.textContaining('尚未写入密码库'), findsOneWidget);
      expect(find.byKey(const Key('workspace-group')), findsOneWidget);
      core.failSave = false;
      await tester.tap(find.text('重试保存'));
      await tester.pumpAndSettle();
      expect(core.fieldEdits, 1);
      expect(core.editedGroup, 'work');
      expect(core.saves, 2);
      expect(core.dirty, isFalse);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
  testWidgets('canceling a group-only move discards the draft', (tester) async {
    final core = SyntheticCore();
    core.groupItems.add({
      'id': 'work',
      'parent': 'root',
      'name': 'Work',
      'depth': 1,
      'entries': 0,
    });
    await prepare(tester, core);
    await tester.tap(find.byKey(const Key('edit-entry-workspace')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('workspace-group')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('workspace-group-work')));
    await tester.tap(find.byKey(const Key('workspace-group-apply')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(find.text('放弃未保存的草稿？'), findsOneWidget);
    await tester.tap(find.text('继续编辑'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('workspace-group')), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('放弃草稿'));
    await tester.pumpAndSettle();
    expect(core.fieldEdits, 0);
    expect(core.saves, 0);
    expect(find.byKey(const Key('workspace-save')), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });
  testWidgets('group move draft enters safe conflict recovery', (tester) async {
    final core = SyntheticCore()..conflictSave = true;
    core.groupItems.add({
      'id': 'work',
      'parent': 'root',
      'name': 'Work',
      'depth': 1,
      'entries': 0,
    });
    await prepare(tester, core);
    await tester.tap(find.byKey(const Key('edit-entry-workspace')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('workspace-group')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('workspace-group-work')));
    await tester.tap(find.byKey(const Key('workspace-group-apply')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('workspace-Title')),
      'Synthetic conflicting move',
    );
    await tester.tap(find.byKey(const Key('workspace-save')));
    await tester.pumpAndSettle();
    expect(find.byType(SaveConflictDialog), findsOneWidget);
    expect(core.dirty, isTrue);
    expect(core.fieldEdits, 1);
    expect(core.editedGroup, 'work');
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('workspace-save')), findsNothing);
    expect(find.textContaining('· 未保存'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });
  testWidgets('lock revokes a group move edit before its save', (tester) async {
    final core = SyntheticCore()..editCompletion = Completer<Object?>();
    core.groupItems.add({
      'id': 'work',
      'parent': 'root',
      'name': 'Work',
      'depth': 1,
      'entries': 0,
    });
    await prepare(tester, core);
    await tester.tap(find.byKey(const Key('edit-entry-workspace')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('workspace-group')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('workspace-group-work')));
    await tester.tap(find.byKey(const Key('workspace-group-apply')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('workspace-Title')),
      'Synthetic late move',
    );
    await tester.tap(find.byKey(const Key('workspace-save')));
    await tester.pump();
    expect(core.fieldEdits, 1);
    await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .handlePlatformMessage(
          coreChannel.name,
          const StandardMethodCodec().encodeMethodCall(
            const MethodCall('locked'),
          ),
          (_) {},
        );
    await tester.pump();
    core.editCompletion!.complete({'dirty': true, 'authorized': true});
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('workspace-save')), findsNothing);
    expect(core.saves, 0);
    await tester.pumpWidget(const SizedBox.shrink());
  });
  testWidgets('workspace undo and redo restore text and group changes', (
    tester,
  ) async {
    final core = SyntheticCore();
    core.groupItems.add({
      'id': 'work',
      'parent': 'root',
      'name': 'Work',
      'depth': 1,
      'entries': 0,
    });
    await prepare(tester, core);
    await tester.tap(find.byKey(const Key('edit-entry-workspace')));
    await tester.pumpAndSettle();
    String title() => tester
        .widget<TextField>(find.byKey(const Key('workspace-Title')))
        .controller!
        .text;
    expect(title(), 'Synthetic title');
    await tester.enterText(
      find.byKey(const Key('workspace-Title')),
      'Synthetic first revision',
    );
    await tester.pump(const Duration(milliseconds: 400));
    expect(title(), 'Synthetic first revision');
    await tester.tap(find.byKey(const Key('workspace-undo')));
    await tester.pumpAndSettle();
    expect(title(), 'Synthetic title');
    await tester.tap(find.byKey(const Key('workspace-redo')));
    await tester.pumpAndSettle();
    expect(title(), 'Synthetic first revision');
    final groupButton = find.byKey(const Key('workspace-group'));
    Finder groupLabel(String label) =>
        find.descendant(of: groupButton, matching: find.text(label));
    await tester.tap(groupButton);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('workspace-group-work')));
    await tester.tap(find.byKey(const Key('workspace-group-apply')));
    await tester.pumpAndSettle();
    expect(groupLabel('Work'), findsOneWidget);
    await tester.tap(find.byKey(const Key('workspace-undo')));
    await tester.pumpAndSettle();
    expect(groupLabel('密码库根目录'), findsOneWidget);
    expect(title(), 'Synthetic first revision');
    await tester.tap(find.byKey(const Key('workspace-redo')));
    await tester.pumpAndSettle();
    expect(groupLabel('Work'), findsOneWidget);
    expect(title(), 'Synthetic first revision');
    await tester.tap(find.byKey(const Key('workspace-save')));
    await tester.pumpAndSettle();
    expect(core.editedGroup, 'work');
    expect(
      (jsonDecode(core.editedFields!) as List).single['value'],
      'Synthetic first revision',
    );
    expect(core.saves, 1);
    await tester.pumpWidget(const SizedBox.shrink());
  });
  testWidgets('new entry can add a validated protected TOTP URI', (
    tester,
  ) async {
    final core = SyntheticCore();
    await prepare(tester, core);
    await tester.tap(find.byKey(const Key('new-entry')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('workspace-Title')),
      'Synthetic TOTP entry',
    );
    await tester.tap(find.byKey(const Key('workspace-add-totp')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('workspace-otp')),
      'otpauth://totp/Synthetic?secret=JBSWY3DPEHPK3PXP',
    );
    await tester.tap(find.byKey(const Key('workspace-save')));
    await tester.pumpAndSettle();
    final fields = core.lastMutation!['fields'] as List;
    final otp = fields.firstWhere((field) => field['name'] == 'otp');
    expect(otp['protected'], isTrue);
    expect(otp['value'], startsWith('otpauth://totp/'));
    expect(core.saves, 1);
    await tester.pumpWidget(const SizedBox.shrink());
  });
  testWidgets('save submits the snapshot captured before TOTP validation', (
    tester,
  ) async {
    final core = SyntheticCore()
      ..totpValidationCompletion = Completer<Object?>();
    await prepare(tester, core);
    await tester.tap(find.byKey(const Key('new-entry')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('workspace-Title')),
      'Submitted title',
    );
    await tester.tap(find.byKey(const Key('workspace-add-totp')));
    await tester.pumpAndSettle();
    const uri = 'otpauth://totp/Synthetic?secret=JBSWY3DPEHPK3PXP';
    await tester.enterText(find.byKey(const Key('workspace-otp')), uri);
    final title = tester
        .widget<TextField>(find.byKey(const Key('workspace-Title')))
        .controller!;
    final otp = tester
        .widget<TextField>(find.byKey(const Key('workspace-otp')))
        .controller!;
    await tester.tap(find.byKey(const Key('workspace-save')));
    await tester.pump();
    // Simulate a late platform input update while validation is in flight.
    title.text = 'Late title';
    otp.text = 'invalid late URI';
    core.totpValidationCompletion!.complete(jsonEncode({'valid': true}));
    await tester.pumpAndSettle();
    final fields = core.lastMutation!['fields'] as List;
    expect(
      fields.firstWhere((field) => field['name'] == 'Title')['value'],
      'Submitted title',
    );
    expect(fields.firstWhere((field) => field['name'] == 'otp')['value'], uri);
    expect(core.saves, 1);
    await tester.pumpWidget(const SizedBox.shrink());
  });
  testWidgets('invalid TOTP URI blocks save and keeps the draft', (
    tester,
  ) async {
    final core = SyntheticCore();
    await prepare(tester, core);
    await tester.tap(find.byKey(const Key('new-entry')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('workspace-Title')),
      'Synthetic TOTP invalid',
    );
    await tester.tap(find.byKey(const Key('workspace-add-totp')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('workspace-otp')),
      'https://example.invalid/not-totp',
    );
    await tester.tap(find.byKey(const Key('workspace-save')));
    await tester.pumpAndSettle();
    expect(find.textContaining('一次性密码 URI 无效'), findsOneWidget);
    expect(core.mutations, 0);
    expect(core.saves, 0);
    expect(find.byKey(const Key('workspace-otp')), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });
  testWidgets('workspace edits tags only in one edit and one save', (
    tester,
  ) async {
    final core = SyntheticCore()..entryTags = ['legacy'];
    await prepare(tester, core);
    await tester.tap(find.byKey(const Key('edit-entry-workspace')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('workspace-tags')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('workspace-tag-legacy')), findsOneWidget);
    tester
        .widget<InputChip>(find.byKey(const Key('workspace-tag-legacy')))
        .onDeleted!();
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('workspace-tag-input')),
      '合成标签',
    );
    await tester.tap(find.byKey(const Key('workspace-add-tag')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('workspace-tag-合成标签')), findsOneWidget);
    await tester.tap(find.byKey(const Key('workspace-tags-apply')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('workspace-save')));
    await tester.pumpAndSettle();
    expect(core.fieldEdits, 1);
    expect(jsonDecode(core.editedFields!) as List, isEmpty);
    expect(jsonDecode(core.editedTags!) as List, ['合成标签']);
    expect(core.saves, 1);
    await tester.pumpWidget(const SizedBox.shrink());
  });
  testWidgets('new entry saves tags in the creation mutation', (tester) async {
    final core = SyntheticCore();
    await prepare(tester, core);
    await tester.tap(find.byKey(const Key('new-entry')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('workspace-Title')),
      'Synthetic tagged entry',
    );
    await tester.tap(find.byKey(const Key('workspace-tags')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('workspace-tag-input')),
      'new-entry-tag',
    );
    await tester.tap(find.byKey(const Key('workspace-add-tag')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('workspace-tags-apply')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('workspace-save')));
    await tester.pumpAndSettle();
    expect(core.lastMutation?['tags'], ['new-entry-tag']);
    expect(core.saves, 1);
    await tester.pumpWidget(const SizedBox.shrink());
  });
  testWidgets('workspace rejects an invalid tag and undo removes a tag', (
    tester,
  ) async {
    final core = SyntheticCore();
    await prepare(tester, core);
    await tester.tap(find.byKey(const Key('edit-entry-workspace')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('workspace-tags')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('workspace-tag-input')),
      'invalid;tag',
    );
    await tester.tap(find.byKey(const Key('workspace-add-tag')));
    await tester.pumpAndSettle();
    expect(find.text('标签不能包含分号'), findsOneWidget);
    await tester.enterText(
      find.byKey(const Key('workspace-tag-input')),
      'undo-tag',
    );
    await tester.tap(find.byKey(const Key('workspace-add-tag')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('workspace-tag-undo-tag')), findsOneWidget);
    await tester.tap(find.byKey(const Key('workspace-tags-apply')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('workspace-undo')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('workspace-tag-undo-tag')), findsNothing);
    expect(core.saves, 0);
    await tester.pumpWidget(const SizedBox.shrink());
  });
  testWidgets('workspace template switch is undoable and redoable', (
    tester,
  ) async {
    final core = SyntheticCore();
    await prepare(tester, core);
    await tester.tap(find.byKey(const Key('new-entry')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('workspace-UserName')), findsOneWidget);
    await tester.tap(find.byKey(const Key('workspace-template')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('安全笔记').last);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('workspace-UserName')), findsNothing);
    await tester.tap(find.byKey(const Key('workspace-undo')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('workspace-UserName')), findsOneWidget);
    await tester.tap(find.byKey(const Key('workspace-redo')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('workspace-UserName')), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });
  testWidgets('workspace adds a protected custom field in the same edit', (
    tester,
  ) async {
    final core = SyntheticCore();
    await prepare(tester, core);
    await tester.tap(find.byKey(const Key('edit-entry-workspace')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('workspace-add-field')));
    await tester.tap(find.byKey(const Key('workspace-add-field')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('workspace-new-field-name')),
      'Synthetic custom',
    );
    await tester.ensureVisible(
      find.byKey(const Key('workspace-confirm-field')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('workspace-confirm-field')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(
      find.byKey(const Key('workspace-Synthetic custom')),
    );
    await tester.enterText(
      find.byKey(const Key('workspace-Synthetic custom')),
      'synthetic-custom-value',
    );
    await tester.ensureVisible(find.byKey(const Key('workspace-Title')));
    await tester.enterText(
      find.byKey(const Key('workspace-Title')),
      'Synthetic revised with custom',
    );
    await tester.tap(find.byKey(const Key('workspace-save')));
    await tester.pumpAndSettle();
    final edits = jsonDecode(core.editedFields!) as List;
    expect(edits.length, 2);
    expect(
      edits.firstWhere(
        (field) => field['name'] == 'Synthetic custom',
      )['protected'],
      isTrue,
    );
    expect(core.fieldEdits, 1);
    expect(core.saves, 1);
  });
  testWidgets('missing summary title uses a neutral entry label', (
    tester,
  ) async {
    final core = SyntheticCore()
      ..pagedEntries = [
        {'id': 'untitled', 'title': null, 'username': null},
      ];
    await prepare(tester, core, selectEntry: false);
    expect(find.text('条目'), findsWidgets);
    expect(find.text('受保护的标题'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('standard field removal supports undo redo and atomic save', (
    tester,
  ) async {
    final core = SyntheticCore();
    await prepare(tester, core);
    await tester.tap(find.byKey(const Key('edit-entry-workspace')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('workspace-order-Title')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('workspace-remove-Title')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('workspace-restore-Title')), findsOneWidget);
    await tester.tap(find.byKey(const Key('workspace-undo')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('workspace-Title')), findsOneWidget);
    await tester.tap(find.byKey(const Key('workspace-redo')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('workspace-restore-Title')), findsOneWidget);
    await tester.tap(find.byKey(const Key('workspace-save')));
    await tester.pumpAndSettle();
    expect((jsonDecode(core.editedFields!) as List).single, {
      'name': 'Title',
      'value': '',
      'protected': null,
      'remove': true,
    });
    expect(core.saves, 1);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'new template permits removing every standard field before creation',
    (tester) async {
      final core = SyntheticCore();
      await prepare(tester, core);
      await tester.tap(find.byKey(const Key('new-entry')));
      await tester.pumpAndSettle();
      FocusManager.instance.primaryFocus?.unfocus();
      for (final name in ['Title', 'UserName', 'Password', 'URL', 'Notes']) {
        await tester.ensureVisible(find.byKey(Key('workspace-order-$name')));
        await tester.tap(find.byKey(Key('workspace-order-$name')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(Key('workspace-remove-$name')));
        await tester.pumpAndSettle();
      }
      await tester.tap(find.byKey(const Key('workspace-save')));
      await tester.pumpAndSettle();
      expect(core.lastMutation!['fields'], [
        {'name': 'Keeplune.Type', 'value': 'login', 'protected': null},
      ]);
      expect(core.saves, 1);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('workspace removes a custom field in one edit and save', (
    tester,
  ) async {
    final core = SyntheticCore()..existingCustomField = true;
    await prepare(tester, core);
    await tester.tap(find.byKey(const Key('edit-entry-workspace')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(
      find.byKey(const Key('workspace-order-Synthetic custom')),
    );
    await tester.tap(find.byKey(const Key('workspace-order-Synthetic custom')));
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const Key('workspace-remove-Synthetic custom')),
    );
    await tester.pumpAndSettle();
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('workspace-Synthetic custom')), findsNothing);
    await tester.tap(
      find.byKey(const Key('workspace-restore-Synthetic custom')),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('workspace-Synthetic custom')), findsOneWidget);
    await tester.tap(find.byKey(const Key('workspace-order-Synthetic custom')));
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const Key('workspace-remove-Synthetic custom')),
    );
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('workspace-Title')),
      'Synthetic revised without custom',
    );
    await tester.tap(find.byKey(const Key('workspace-save')));
    await tester.pumpAndSettle();
    final edits = jsonDecode(core.editedFields!) as List;
    expect(edits.length, 2);
    expect(edits.firstWhere((field) => field['name'] == 'Synthetic custom'), {
      'name': 'Synthetic custom',
      'value': '',
      'protected': null,
      'remove': true,
    });
    expect(core.fieldEdits, 1);
    expect(core.saves, 1);
  });
  testWidgets('workspace keeps its draft across minimum window resize', (
    tester,
  ) async {
    final core = SyntheticCore();
    await prepare(tester, core);
    await tester.tap(find.byKey(const Key('edit-entry-workspace')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('workspace-Title')),
      'Synthetic resized draft',
    );
    tester.view.physicalSize = const Size(700, 600);
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<TextField>(find.byKey(const Key('workspace-Title')))
          .controller!
          .text,
      'Synthetic resized draft',
    );
    expect(tester.takeException(), isNull);
    await tester.tap(find.byKey(const Key('workspace-save')));
    await tester.pumpAndSettle();
    expect(core.saves, 1);
    expect(core.dirty, isFalse);
  });
  testWidgets('canceling workspace draft never writes', (tester) async {
    final core = SyntheticCore();
    await prepare(tester, core);
    await tester.tap(find.byKey(const Key('edit-entry-workspace')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('workspace-Title')),
      'Synthetic discarded title',
    );
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(find.text('放弃未保存的草稿？'), findsOneWidget);
    await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .handlePlatformMessage(
          coreChannel.name,
          const StandardMethodCodec().encodeMethodCall(
            MethodCall('saveRequested', core.reportedInterface),
          ),
          (_) {},
        );
    await tester.pumpAndSettle();
    expect(core.saves, 0);
    expect(find.text('放弃未保存的草稿？'), findsOneWidget);
    await tester.tap(find.text('放弃草稿'));
    await tester.pumpAndSettle();
    expect(core.editedFields, isNull);
    expect(core.saves, 0);
    expect(core.dirty, isFalse);
  });
  testWidgets('workspace save failure retries without a second edit', (
    tester,
  ) async {
    final core = SyntheticCore()..failSave = true;
    final saveStart = syntheticRustApi.safeSaveExpectedRevisions.length;
    await prepare(tester, core);
    await tester.tap(find.byKey(const Key('edit-entry-workspace')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('workspace-Title')),
      'Synthetic pending workspace',
    );
    await tester.tap(find.byKey(const Key('workspace-save')));
    await tester.pumpAndSettle();
    expect(core.saves, 1);
    expect(core.dirty, isTrue);
    expect(find.textContaining('尚未写入密码库'), findsOneWidget);
    core.failSave = false;
    await tester.tap(find.byKey(const Key('workspace-save')));
    await tester.pumpAndSettle();
    expect(core.saves, 2);
    expect(syntheticRustApi.safeSaveExpectedRevisions.sublist(saveStart), [
      BigInt.one,
      BigInt.one,
    ]);
    expect(core.fieldEdits, 1);
    expect(core.dirty, isFalse);
    expect(find.byKey(const Key('workspace-save')), findsNothing);
  });
  testWidgets('workspace conflict enters safe recovery', (tester) async {
    final core = SyntheticCore()..conflictSave = true;
    await prepare(tester, core);
    await tester.tap(find.byKey(const Key('edit-entry-workspace')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('workspace-Title')),
      'Synthetic conflicting workspace',
    );
    await tester.tap(find.byKey(const Key('workspace-save')));
    await tester.pumpAndSettle();
    expect(find.byType(SaveConflictDialog), findsOneWidget);
    expect(core.dirty, isTrue);
    expect(core.fieldEdits, 1);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(find.textContaining('· 未保存'), findsOneWidget);
  });
  testWidgets('lock revokes a workspace save in flight', (tester) async {
    final core = SyntheticCore()..saveCompletion = Completer<Object?>();
    await prepare(tester, core);
    await tester.tap(find.byKey(const Key('edit-entry-workspace')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('workspace-Title')),
      'Synthetic late workspace',
    );
    await tester.tap(find.byKey(const Key('workspace-save')));
    await tester.pump();
    expect(core.saves, 1);
    await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .handlePlatformMessage(
          coreChannel.name,
          const StandardMethodCodec().encodeMethodCall(
            const MethodCall('locked'),
          ),
          (_) {},
        );
    await tester.pump();
    core.saveCompletion!.complete(null);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('workspace-save')), findsNothing);
    expect(find.byKey(const Key('new-entry')), findsNothing);
  });
  testWidgets('failed field save retries without editing twice', (
    tester,
  ) async {
    final core = SyntheticCore()..failSave = true;
    await prepare(tester, core);
    await startEdit(tester);
    await apply(tester);
    expect(core.saves, 1);
    expect(core.dirty, isTrue);
    expect(find.textContaining('尚未写入密码库'), findsOneWidget);
    expect(find.byKey(const Key('workspace-Title')), findsOneWidget);
    core.failSave = false;
    await apply(tester);
    expect(core.saves, 2);
    expect(core.dirty, isFalse);
    expect(find.byKey(const Key('workspace-Title')), findsNothing);
  });
  testWidgets('field editor waits for confirmed disk save', (tester) async {
    final core = SyntheticCore()..saveCompletion = Completer<Object?>();
    await prepare(tester, core);
    await startEdit(tester);
    await tester.tap(find.byKey(const Key('workspace-save')));
    await tester.pump();
    expect(core.saves, 1);
    expect(core.dirty, isTrue);
    expect(find.byKey(const Key('workspace-Title')), findsOneWidget);
    core.saveCompletion!.complete(null);
    await tester.pumpAndSettle();
    expect(core.dirty, isFalse);
    expect(find.byKey(const Key('workspace-Title')), findsNothing);
  });
  testWidgets('field save conflict enters recovery without overwriting', (
    tester,
  ) async {
    final core = SyntheticCore()..conflictSave = true;
    await prepare(tester, core);
    await startEdit(tester);
    await apply(tester);
    expect(find.byType(SaveConflictDialog), findsOneWidget);
    expect(core.dirty, isTrue);
    expect(core.saves, 1);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(find.textContaining('· 未保存'), findsOneWidget);
  });
  testWidgets('failed edit keeps input and retry can accept it', (
    tester,
  ) async {
    final core = SyntheticCore()..failEdit = true;
    await prepare(tester, core);
    await startEdit(tester);
    await apply(tester);
    expect(find.text('无法保存密码库，请检查空间与权限后重试'), findsOneWidget);
    expect(
      tester
              .widget<TextField>(find.byKey(const Key('workspace-Title')))
              .controller!
              .text ==
          'synthetic-change',
      isTrue,
    );
    core.failEdit = false;
    await apply(tester);
    expect(core.dirty, isFalse);
    expect(core.saves, 1);
    await tester.pumpWidget(const SizedBox.shrink());
  });
  testWidgets('failed automatic leave-save retains the current vault', (
    tester,
  ) async {
    final core = SyntheticCore()..failSave = true;
    await prepare(tester, core);
    await startEdit(tester);
    await apply(tester);
    await tester.tap(find.text('保留修改并关闭'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('open')));
    await tester.pumpAndSettle();
    expect(find.text('保存对密码库的修改？'), findsNothing);
    expect(find.text('无法保存密码库，请检查空间与权限后重试'), findsOneWidget);
    expect(core.opens, 1);
    expect(core.saves, 2);
    expect(core.dirty, isTrue);
    expect(core.discards + core.discardPreparations, 0);
    core.failSave = false;
    await tester.tap(find.byKey(const Key('open')));
    await tester.pumpAndSettle();
    expect(core.opens, 2);
    expect(core.saves, 3);
    expect(core.dirty, isFalse);
  });
  testWidgets('automatic leave-save needs no discard observation', (
    tester,
  ) async {
    final core = SyntheticCore()..denyDiscardInspection = true;
    await prepare(tester, core);
    await stageGroup(tester, core);
    await tester.tap(find.byKey(const Key('open')));
    await tester.pumpAndSettle();
    expect(find.text('保存对密码库的修改？'), findsNothing);
    expect(core.saves, 1);
    expect(
      core.discards + core.discardPreparations + core.discardScopeCloses,
      0,
    );
    expect(core.opens, 2);
  });
  testWidgets('leaving never offers to discard already submitted changes', (
    tester,
  ) async {
    final core = SyntheticCore()..notifyRevocation = true;
    await prepare(tester, core);
    await stageGroup(tester, core);
    core.failSave = true;
    await tester.tap(find.byKey(const Key('open')));
    await tester.pumpAndSettle();
    expect(find.text('放弃修改'), findsNothing);
    expect(core.discards + core.discardPreparations, 0);
    expect(core.opens, 1);
    expect(core.dirty, isTrue);
  });
  testWidgets(
    'source replacement clears the old view before the new file is ready',
    (tester) async {
      final core = SyntheticCore()..openCompletion = Completer<Object?>();
      await prepare(tester, core);
      final detail = find.byKey(const Key('edit-entry-workspace'));
      expect(detail.hitTestable(), findsOneWidget);
      await tester.tap(find.byKey(const Key('open')));
      await tester.pumpAndSettle();
      expect(find.text('Synthetic title'), findsWidgets);
      expect(detail, findsOneWidget);
      expect(detail.hitTestable(), findsNothing);
      await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .handlePlatformMessage(
            coreChannel.name,
            const StandardMethodCodec().encodeMethodCall(
              const MethodCall('sourceChanging', 'next-source'),
            ),
            (_) {},
          );
      await tester.pumpAndSettle();
      expect(find.text('Synthetic title'), findsNothing);
      core.openCompletion!.complete({
        'name': 'second-synthetic.kdbx',
        'selection': 'next-source',
      });
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('password')), findsOneWidget);
      expect(find.text('second-synthetic.kdbx'), findsWidgets);
      core.expectedSource = 'next-source';
      await tester.enterText(
        find.byKey(const Key('password')),
        'synthetic-only',
      );
      await tester.tap(find.byKey(const Key('unlock')));
      await tester.pumpAndSettle();
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
  testWidgets('automatic save completes before switching vault', (
    tester,
  ) async {
    final core = SyntheticCore();
    await prepare(tester, core);
    await stageGroup(tester, core);
    await tester.tap(find.byKey(const Key('open')));
    await tester.pumpAndSettle();
    expect(find.text('保存对密码库的修改？'), findsNothing);
    expect(core.saves, 1);
    expect(core.opens, 2);
    expect(core.dirty, isFalse);
    await tester.pumpWidget(const SizedBox.shrink());
  });
  testWidgets(
    'closing and reopening a loading draft rejects its old field result',
    (tester) async {
      final core = SyntheticCore();
      await prepare(tester, core);
      final oldRead = Completer<Object?>();
      core.fieldReadCompletion = oldRead;
      await tester.tap(find.byKey(const Key('edit-entry-workspace')));
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      core.fieldReadCompletion = null;
      await tester.tap(find.byKey(const Key('edit-entry-workspace')));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<TextField>(find.byKey(const Key('workspace-Title')))
            .controller!
            .text,
        'Synthetic title',
      );
      oldRead.complete(
        jsonEncode({'epoch': 1, 'value': 'Obsolete synthetic title'}),
      );
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<TextField>(find.byKey(const Key('workspace-Title')))
            .controller!
            .text,
        'Synthetic title',
      );
      expect(core.fieldEdits, 0);
      expect(core.saves, 0);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'unmount during an edit rejects completion without reading disposed session scope',
    (tester) async {
      final core = SyntheticCore()..editCompletion = Completer<Object?>();
      await prepare(tester, core);
      await tester.tap(find.byKey(const Key('edit-entry-workspace')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('workspace-Title')),
        'Unmounted synthetic draft',
      );
      await tester.tap(find.byKey(const Key('workspace-save')));
      await tester.pump();
      expect(core.fieldEdits, 1);
      await tester.pumpWidget(const SizedBox.shrink());
      core.editCompletion!.complete({'dirty': true, 'authorized': true});
      await tester.pumpAndSettle();
      expect(core.saves, 0);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('system lock clears editor and refuses late edit result', (
    tester,
  ) async {
    final core = SyntheticCore()..editCompletion = Completer<Object?>();
    await prepare(tester, core);
    await startEdit(tester);
    final controller = tester
        .widget<TextField>(find.byKey(const Key('workspace-Title')))
        .controller!;
    await tester.tap(find.byKey(const Key('workspace-save')));
    await tester.pump();
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    await messenger.handlePlatformMessage(
      coreChannel.name,
      const StandardMethodCodec().encodeMethodCall(const MethodCall('locked')),
      (_) {},
    );
    await tester.pumpAndSettle();
    expect(controller.text.isEmpty, isTrue);
    core.editCompletion!.complete({'dirty': true, 'authorized': true});
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('workspace-Title')), findsNothing);
    expect(find.textContaining('· 未保存'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });
  testWidgets('new entry saves to disk once before appearing in library', (
    tester,
  ) async {
    final core = SyntheticCore();
    await prepare(tester, core);
    await tester.tap(find.byKey(const Key('new-entry')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('workspace-Title')),
      'Synthetic created',
    );
    await tester.enterText(
      find.byKey(const Key('workspace-Password')),
      'synthetic-new-secret',
    );
    await tester.tap(find.byKey(const Key('workspace-save')));
    await tester.pumpAndSettle();
    expect(core.mutations, 1);
    expect(core.saves, 1);
    expect(find.text('Synthetic created'), findsOneWidget);
    expect(find.textContaining('· 未保存'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });
  testWidgets('new entry chooses a destination group in the same save', (
    tester,
  ) async {
    final core = SyntheticCore();
    core.groupItems.add({
      'id': 'work',
      'parent': 'root',
      'name': 'Work',
      'depth': 1,
      'entries': 0,
    });
    await prepare(tester, core);
    await tester.tap(find.byKey(const Key('new-entry')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('workspace-group')));
    await tester.pumpAndSettle();
    expect(find.text('密码库根目录 › Work'), findsOneWidget);
    await tester.tap(find.byKey(const Key('workspace-group-work')));
    await tester.tap(find.byKey(const Key('workspace-group-apply')));
    await tester.pumpAndSettle();
    expect(find.text('Work'), findsOneWidget);
    await tester.enterText(
      find.byKey(const Key('workspace-Title')),
      'Grouped synthetic',
    );
    await tester.tap(find.byKey(const Key('workspace-save')));
    await tester.pumpAndSettle();
    expect(core.lastMutation?['kind'], 'create_entry');
    expect(core.lastMutation?['group'], 'work');
    expect(core.mutations, 1);
    expect(core.saves, 1);
    await tester.pumpWidget(const SizedBox.shrink());
  });
  testWidgets(
    'new entry attachment candidate retries only disk save after failure',
    (tester) async {
      final core = SyntheticCore()..failSave = true;
      await prepare(tester, core);
      await tester.tap(find.byKey(const ValueKey('group-root')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('new-entry')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('workspace-Title')),
        'Synthetic attachments',
      );
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.byKey(const Key('workspace-add-attachment')),
        250,
        scrollable: find
            .descendant(
              of: find.byType(ListView).last,
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await tester.pumpAndSettle();
      await tester.ensureVisible(
        find.byKey(const Key('workspace-add-attachment')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('workspace-add-attachment')));
      await tester.pumpAndSettle();
      await tester.ensureVisible(
        find.byKey(const Key('workspace-add-attachment')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('workspace-add-attachment')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('workspace-save')));
      await tester.pumpAndSettle();
      expect(core.createdAttachmentTokenBatches, [
        ['staged-token', 'staged-token-2'],
      ]);
      expect(core.mutations, 1);
      expect(core.created.length, 1);
      expect(core.appliedAttachments, 0);
      expect(
        find.byKey(const Key('workspace-added-draft.bin')),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('workspace-added-draft-2.bin')),
        findsOneWidget,
      );
      core.failSave = false;
      await tester.tap(find.byKey(const Key('workspace-save')));
      await tester.pumpAndSettle();
      expect(core.mutations, 1);
      expect(core.created.length, 1);
      expect(core.saves, 2);
      expect(core.stagedAttachmentTokens, isEmpty);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'new entry candidate failure retains attachment token for retry',
    (tester) async {
      final core = SyntheticCore()..failMutation = true;
      await prepare(tester, core);
      await tester.tap(find.byKey(const Key('new-entry')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('workspace-Title')),
        'Synthetic retry',
      );
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.byKey(const Key('workspace-add-attachment')),
        250,
        scrollable: find
            .descendant(
              of: find.byType(ListView).last,
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await tester.pumpAndSettle();
      await tester.ensureVisible(
        find.byKey(const Key('workspace-add-attachment')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('workspace-add-attachment')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('workspace-save')));
      await tester.pumpAndSettle();
      expect(core.stagedAttachmentTokens, ['staged-token']);
      expect(core.created, isEmpty);
      expect(core.saves, 0);
      expect(
        find.byKey(const Key('workspace-added-draft.bin')),
        findsOneWidget,
      );
      core.failMutation = false;
      await tester.tap(find.byKey(const Key('workspace-save')));
      await tester.pumpAndSettle();
      expect(core.created.length, 1);
      expect(core.saves, 1);
      expect(core.stagedAttachmentTokens, isEmpty);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('new entry saves a custom field with the same transaction', (
    tester,
  ) async {
    final core = SyntheticCore();
    await prepare(tester, core);
    await tester.tap(find.byKey(const Key('new-entry')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('workspace-Title')),
      'Synthetic with custom',
    );
    await tester.ensureVisible(find.byKey(const Key('workspace-add-field')));
    await tester.tap(find.byKey(const Key('workspace-add-field')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('workspace-new-field-name')),
      'Synthetic token',
    );
    await tester.tap(find.byKey(const Key('workspace-confirm-field')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('workspace-Synthetic token')),
      'synthetic-only-token',
    );
    await tester.tap(find.byKey(const Key('workspace-save')));
    await tester.pumpAndSettle();
    final fields = core.lastMutation!['fields'] as List;
    expect(
      fields.firstWhere(
        (field) => field['name'] == 'Synthetic token',
      )['protected'],
      isTrue,
    );
    expect(core.mutations, 1);
    expect(core.saves, 1);
  });
  testWidgets('bank card template saves editable protected fields once', (
    tester,
  ) async {
    final core = SyntheticCore();
    await prepare(tester, core);
    await tester.tap(find.byKey(const Key('new-entry')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('workspace-template')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('银行卡').last);
    await tester.pumpAndSettle();
    expect(find.text('银行卡信息'), findsOneWidget);
    expect(find.text('登录信息'), findsNothing);
    expect(find.byKey(const Key('workspace-卡号')), findsOneWidget);
    expect(find.byKey(const Key('workspace-安全码')), findsOneWidget);
    expect(find.byKey(const Key('workspace-Password')), findsNothing);
    await tester.enterText(
      find.byKey(const Key('workspace-Title')),
      'Synthetic card',
    );
    await tester.enterText(
      find.byKey(const Key('workspace-卡号')),
      'synthetic-card',
    );
    await tester.tap(find.byKey(const Key('workspace-save')));
    await tester.pumpAndSettle();
    final fields = core.lastMutation!['fields'] as List;
    expect(fields.map((field) => field['name']).toSet(), {
      'Title',
      '持卡人',
      '卡号',
      '有效期',
      '安全码',
      'Notes',
    });
    expect(
      fields.firstWhere((field) => field['name'] == '卡号')['protected'],
      true,
    );
    expect(
      fields.firstWhere((field) => field['name'] == '安全码')['protected'],
      true,
    );
    expect(core.mutations, 1);
    expect(core.saves, 1);
  });
  testWidgets('switching templates confirms before discarding typed draft', (
    tester,
  ) async {
    final core = SyntheticCore();
    await prepare(tester, core);
    await tester.tap(find.byKey(const Key('new-entry')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('workspace-Title')),
      'Synthetic draft',
    );
    await tester.tap(find.byKey(const Key('workspace-template')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('安全笔记').last);
    await tester.pumpAndSettle();
    expect(find.text('切换模板？'), findsOneWidget);
    await tester.tap(find.text('继续编辑'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('workspace-Password')), findsOneWidget);
    expect(
      tester
          .widget<TextField>(find.byKey(const Key('workspace-Title')))
          .controller!
          .text,
      'Synthetic draft',
    );
    await tester.tap(find.byKey(const Key('workspace-template')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('安全笔记').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('切换模板').last);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('workspace-Password')), findsNothing);
    expect(
      tester
          .widget<TextField>(find.byKey(const Key('workspace-Title')))
          .controller!
          .text,
      isEmpty,
    );
    expect(core.mutations, 0);
    expect(core.saves, 0);
    await tester.pump(const Duration(milliseconds: 400));
  });
  testWidgets(
    'workspace rejects a duplicate custom field name before editing',
    (tester) async {
      final core = SyntheticCore();
      await prepare(tester, core);
      await tester.tap(find.byKey(const Key('new-entry')));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byKey(const Key('workspace-add-field')));
      await tester.tap(find.byKey(const Key('workspace-add-field')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('workspace-new-field-name')),
        'Title',
      );
      await tester.tap(find.byKey(const Key('workspace-confirm-field')));
      await tester.pumpAndSettle();
      expect(find.text('该字段名称已存在'), findsOneWidget);
      expect(core.mutations, 0);
      expect(core.saves, 0);
    },
  );
  testWidgets(
    'failed new entry save keeps draft and retry does not duplicate mutation',
    (tester) async {
      final core = SyntheticCore()..failSave = true;
      await prepare(tester, core);
      await tester.tap(find.byKey(const Key('new-entry')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('workspace-Title')),
        'Synthetic pending',
      );
      await tester.tap(find.byKey(const Key('workspace-save')));
      await tester.pumpAndSettle();
      expect(core.mutations, 1);
      expect(core.saves, 1);
      expect(core.dirty, isTrue);
      expect(find.textContaining('尚未写入密码库'), findsOneWidget);
      expect(find.byKey(const Key('workspace-Title')), findsOneWidget);
      expect(find.textContaining('· 未保存'), findsOneWidget);
      core.failSave = false;
      await tester.tap(find.byKey(const Key('workspace-save')));
      await tester.pumpAndSettle();
      expect(core.mutations, 1);
      expect(core.saves, 2);
      expect(find.byKey(const Key('workspace-Title')), findsNothing);
      expect(find.textContaining('· 未保存'), findsNothing);
    },
  );
  testWidgets('closing a failed new entry save shows its pending state', (
    tester,
  ) async {
    final core = SyntheticCore()..failSave = true;
    await prepare(tester, core);
    await tester.tap(find.byKey(const Key('new-entry')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('workspace-Title')),
      'Synthetic retained entry',
    );
    await tester.tap(find.byKey(const Key('workspace-save')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('保留修改并关闭'));
    await tester.pumpAndSettle();
    expect(find.text('Synthetic retained entry'), findsOneWidget);
    expect(find.textContaining('· 未保存'), findsOneWidget);
    core.failSave = false;
    await tester.tap(find.byKey(const Key('save')));
    await tester.pumpAndSettle();
    expect(core.mutations, 1);
    expect(core.saves, 2);
    expect(core.dirty, isFalse);
  });
  testWidgets('new entry save conflict opens copy or reload recovery', (
    tester,
  ) async {
    final core = SyntheticCore()..conflictSave = true;
    await prepare(tester, core);
    await tester.tap(find.byKey(const Key('new-entry')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('workspace-Title')),
      'Synthetic conflicting entry',
    );
    await tester.tap(find.byKey(const Key('workspace-save')));
    await tester.pumpAndSettle();
    expect(core.mutations, 1);
    expect(core.saves, 1);
    expect(core.dirty, isTrue);
    expect(find.byType(SaveConflictDialog), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(find.textContaining('· 未保存'), findsOneWidget);
  });
  testWidgets('canceling a new entry draft never starts a disk write', (
    tester,
  ) async {
    final core = SyntheticCore();
    await prepare(tester, core);
    await tester.tap(find.byKey(const Key('new-entry')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('workspace-Title')),
      'Synthetic canceled',
    );
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(find.text('放弃未保存的草稿？'), findsOneWidget);
    await tester.tap(find.text('放弃草稿'));
    await tester.pumpAndSettle();
    expect(core.mutations, 0);
    expect(core.saves, 0);
    expect(core.dirty, isFalse);
    expect(find.text('Synthetic canceled'), findsNothing);
  });
  testWidgets('new entry editor waits for confirmed disk save', (tester) async {
    final core = SyntheticCore()..saveCompletion = Completer<Object?>();
    await prepare(tester, core);
    await tester.tap(find.byKey(const Key('new-entry')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('workspace-Title')),
      'Synthetic delayed',
    );
    await tester.tap(find.byKey(const Key('workspace-save')));
    await tester.pump();
    expect(core.mutations, 1);
    expect(core.saves, 1);
    expect(core.dirty, isTrue);
    expect(find.byKey(const Key('workspace-Title')), findsOneWidget);
    core.saveCompletion!.complete(null);
    await tester.pumpAndSettle();
    expect(core.dirty, isFalse);
    expect(find.byKey(const Key('workspace-Title')), findsNothing);
  });
  testWidgets('lock during new entry save revokes the late result', (
    tester,
  ) async {
    final core = SyntheticCore()..saveCompletion = Completer<Object?>();
    await prepare(tester, core);
    await tester.tap(find.byKey(const Key('new-entry')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('workspace-Title')),
      'Synthetic delayed',
    );
    final controller = tester
        .widget<TextField>(find.byKey(const Key('workspace-Title')))
        .controller!;
    await tester.tap(find.byKey(const Key('workspace-save')));
    await tester.pump();
    expect(core.saves, 1);
    await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .handlePlatformMessage(
          coreChannel.name,
          const StandardMethodCodec().encodeMethodCall(
            const MethodCall('locked'),
          ),
          (_) {},
        );
    await tester.pump();
    expect(controller.text, isEmpty);
    core.saveCompletion!.complete(null);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('workspace-Title')), findsNothing);
    expect(find.byKey(const Key('new-entry')), findsNothing);
  });
  testWidgets('new group is selectable and filters through the group query', (
    tester,
  ) async {
    final core = SyntheticCore();
    await prepare(tester, core);
    await tester.tap(find.byTooltip('分组操作').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('新建子分组…'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('new-name')),
      'Synthetic group',
    );
    await tester.tap(find.byKey(const Key('apply-create')));
    await tester.pumpAndSettle();
    expect(core.lastMutation?['parent'], 'root');
    await tester.tap(find.byKey(const Key('group-created-group')));
    await tester.pumpAndSettle();
    expect(core.lastGroup, 'created-group');
    expect(find.text('没有匹配的条目'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });
  testWidgets(
    'failed creation preserves input for retry and cancellation makes no edit',
    (tester) async {
      final core = SyntheticCore()..failMutation = true;
      await prepare(tester, core);
      await tester.tap(find.byTooltip('分组操作').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('新建子分组…'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('new-name')),
        'Synthetic group',
      );
      await tester.tap(find.byKey(const Key('apply-create')));
      await tester.pumpAndSettle();
      expect(find.text('无法保留修改，请检查空间与权限后重试'), findsOneWidget);
      expect(
        tester
            .widget<TextField>(find.byKey(const Key('new-name')))
            .controller!
            .text,
        'Synthetic group',
      );
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(core.dirty, isFalse);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
  testWidgets('unconfirmed group mutation never advances to disk save', (
    tester,
  ) async {
    final core = SyntheticCore()..mutationCompletion = Completer<Object?>();
    await prepare(tester, core);
    await tester.tap(find.byKey(const Key('new-group')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('new-name')),
      'Synthetic group',
    );
    await tester.tap(find.byKey(const Key('apply-create')));
    await tester.pump();
    core.mutationCompletion!.complete(null);
    await tester.pumpAndSettle();
    expect(find.textContaining('无法确认修改结果'), findsWidgets);
    expect(core.saves, 0);
    expect(
      tester.widget<TextField>(find.byKey(const Key('new-name'))).enabled,
      isTrue,
    );
    core.mutationCompletion = null;
    final mutations = core.mutations;
    expect(
      tester
          .widget<FilledButton>(find.byKey(const Key('apply-create')))
          .onPressed,
      isNull,
    );
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('new-group')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('new-name')), findsNothing);
    expect(core.saves, 0);
    expect(core.mutations, mutations);
    expect(
      core.groupItems.where((group) => group['name'] == 'Synthetic group'),
      isEmpty,
    );
    await tester.pumpWidget(const SizedBox.shrink());
  });
  testWidgets('group save failure retries disk write without duplicate group', (
    tester,
  ) async {
    final core = SyntheticCore()..failSave = true;
    await prepare(tester, core);
    await tester.tap(find.byTooltip('分组操作').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('新建子分组…'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('new-name')),
      'Synthetic pending group',
    );
    await tester.tap(find.byKey(const Key('apply-create')));
    await tester.pumpAndSettle();
    expect(core.mutations, 1);
    expect(core.saves, 1);
    expect(find.textContaining('尚未写入密码库'), findsOneWidget);
    expect(find.text('重试保存'), findsOneWidget);
    expect(
      tester.widget<TextField>(find.byKey(const Key('new-name'))).enabled,
      isFalse,
    );
    core.failSave = false;
    await tester.tap(find.byKey(const Key('apply-create')));
    await tester.pumpAndSettle();
    expect(core.mutations, 1);
    expect(core.saves, 2);
    expect(core.dirty, isFalse);
    expect(find.byKey(const Key('new-name')), findsNothing);
  });
  testWidgets('group save conflict offers recovery without another mutation', (
    tester,
  ) async {
    final core = SyntheticCore()..conflictSave = true;
    await prepare(tester, core);
    await tester.tap(find.byTooltip('分组操作').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('新建子分组…'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('new-name')),
      'Synthetic conflicting group',
    );
    await tester.tap(find.byKey(const Key('apply-create')));
    await tester.pumpAndSettle();
    expect(find.byType(SaveConflictDialog), findsOneWidget);
    expect(core.mutations, 1);
    expect(core.saves, 1);
    expect(core.dirty, isTrue);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(core.mutations, 1);
  });
  testWidgets(
    'lock clears every new entry controller and rejects late creation',
    (tester) async {
      final core = SyntheticCore()..mutationCompletion = Completer<Object?>();
      await prepare(tester, core);
      await tester.tap(find.byKey(const Key('new-entry')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('workspace-Title')),
        'Synthetic pending',
      );
      await tester.enterText(
        find.byKey(const Key('workspace-Password')),
        'synthetic-pending-secret',
      );
      final controller = tester
          .widget<TextField>(find.byKey(const Key('workspace-Password')))
          .controller!;
      await tester.tap(find.byKey(const Key('workspace-save')));
      await tester.pump();
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      await messenger.handlePlatformMessage(
        coreChannel.name,
        const StandardMethodCodec().encodeMethodCall(
          const MethodCall('locked'),
        ),
        (_) {},
      );
      await tester.pump();
      expect(controller.text.isEmpty, isTrue);
      core.mutationCompletion!.complete({'dirty': true, 'authorized': true});
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('workspace-Password')), findsNothing);
      expect(find.textContaining('· 未保存'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
  testWidgets('group action menu renames the selected group', (tester) async {
    final core = SyntheticCore();
    await prepare(tester, core);
    await tester.tap(find.byTooltip('分组操作').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('重命名'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('new-name')),
      'Synthetic renamed',
    );
    await tester.tap(find.byKey(const Key('apply-create')));
    await tester.pumpAndSettle();
    expect(core.groupItems.first['name'], 'Synthetic renamed');
    expect(find.text('Synthetic renamed'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });
  testWidgets(
    'new vault confirms credentials, switches source and unlocks without persisting password',
    (tester) async {
      final core = SyntheticCore()..metadataUnavailable = true;
      await prepare(tester, core);
      expect(find.byKey(const Key('read-only-notice')), findsOneWidget);
      core.metadataUnavailable = false;
      await tester.tap(find.byKey(const Key('new-vault')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('vault-password')),
        'synthetic-created-secret',
      );
      await tester.enterText(
        find.byKey(const Key('vault-confirmation')),
        'synthetic-created-secret',
      );
      await tester.tap(find.byKey(const Key('create-vault')));
      await tester.pumpAndSettle();
      expect(core.creates, 1);
      expect(core.unlocks, 2);
      expect(find.byKey(const Key('read-only-notice')), findsNothing);
      expect(find.text('Synthetic Vault'), findsOneWidget);
      expect(find.byKey(const Key('vault-password')), findsNothing);
      expect(find.textContaining('· 未保存'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
  testWidgets('mismatched new master passwords do not create a file', (
    tester,
  ) async {
    final core = SyntheticCore();
    await prepare(tester, core);
    await tester.tap(find.byKey(const Key('new-vault')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('vault-password')),
      'synthetic-one',
    );
    await tester.enterText(
      find.byKey(const Key('vault-confirmation')),
      'synthetic-two',
    );
    await tester.tap(find.byKey(const Key('create-vault')));
    await tester.pumpAndSettle();
    expect(core.creates, 0);
    expect(find.text('两次输入的密码不一致'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(find.text('Synthetic Vault'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });
  testWidgets(
    'uncertain creation automatically checks the same destination without another creation',
    (tester) async {
      final core = SyntheticCore()..uncertainCreation = true;
      await prepare(tester, core);
      await tester.tap(find.byKey(const Key('new-vault')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('vault-password')),
        'synthetic-check',
      );
      await tester.enterText(
        find.byKey(const Key('vault-confirmation')),
        'synthetic-check',
      );
      await tester.tap(find.byKey(const Key('create-vault')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('check-created-vault')), findsNothing);
      expect(core.creates, 1);
      expect(core.creationChecks, 1);
      expect(core.creationTargetSelections, 1);
      expect(core.creationPreparations, 1);
      expect(core.unlocks, 2);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
  Future<void> creationForm(WidgetTester tester, SyntheticCore core) async {
    await prepare(tester, core);
    await tester.tap(find.byKey(const Key('new-vault')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('vault-password')),
      'synthetic-create-only',
    );
    await tester.enterText(
      find.byKey(const Key('vault-confirmation')),
      'synthetic-create-only',
    );
  }

  testWidgets(
    'canceling creation destination keeps the form and does not prepare credentials',
    (tester) async {
      final core = SyntheticCore()..cancelCreationTarget = true;
      await creationForm(tester, core);
      await tester.tap(find.byKey(const Key('create-vault')));
      await tester.pumpAndSettle();
      expect(core.creationPreparations + core.creates, 0);
      expect(
        tester
                .widget<TextField>(find.byKey(const Key('vault-password')))
                .controller!
                .text ==
            'synthetic-create-only',
        true,
      );
      expect(
        tester.widget<TextField>(find.byKey(const Key('vault-name'))).enabled,
        true,
      );
      core.cancelCreationTarget = false;
      await tester.tap(find.byKey(const Key('create-vault')));
      await tester.pumpAndSettle();
      expect(core.creates, 1);
      expect(core.creationPreparations, 1);
      expect(core.creationTargetSelections, 2);
    },
  );
  testWidgets(
    'confirmed missing creation waits for a simple explicit retry at the same destination',
    (tester) async {
      final core = SyntheticCore()
        ..uncertainCreation = true
        ..creationCheckReady = true;
      await creationForm(tester, core);
      await tester.tap(find.byKey(const Key('create-vault')));
      await tester.pumpAndSettle();
      expect(core.creates, 1);
      expect(core.creationChecks, 1);
      expect(core.creationActivations, 0);
      expect(find.byKey(const Key('check-created-vault')), findsNothing);
      expect(find.text('重试'), findsOneWidget);
      expect(
        tester.widget<TextField>(find.byKey(const Key('vault-name'))).enabled,
        false,
      );
      core.uncertainCreation = false;
      await tester.tap(find.byKey(const Key('create-vault')));
      await tester.pumpAndSettle();
      expect(core.creates, 2);
      expect(core.creationTargetSelections, 1);
      expect(core.creationPreparations, 1);
      expect(core.creationActivations, 1);
    },
  );
  testWidgets(
    'a real creation conflict offers a new location without overwriting the existing file',
    (tester) async {
      final core = SyntheticCore()..creationConflict = true;
      await creationForm(tester, core);
      await tester.tap(find.byKey(const Key('create-vault')));
      await tester.pumpAndSettle();
      expect(core.creationActivations, 0);
      expect(find.text('选择其他位置'), findsOneWidget);
      expect(
        tester.widget<TextField>(find.byKey(const Key('vault-name'))).enabled,
        true,
      );
      core.creationConflict = false;
      await tester.tap(find.byKey(const Key('create-vault')));
      await tester.pumpAndSettle();
      expect(core.creationTargetSelections, 2);
      expect(core.creationPreparations, 2);
      expect(core.creationActivations, 1);
    },
  );
  testWidgets(
    'created file activation failure clears credentials and offers closing without recreating',
    (tester) async {
      final core = SyntheticCore()..creationActivationFailure = true;
      await creationForm(tester, core);
      final password = tester
          .widget<TextField>(find.byKey(const Key('vault-password')))
          .controller!;
      await tester.tap(find.byKey(const Key('create-vault')));
      await tester.pumpAndSettle();
      expect(core.creates, 1);
      expect(core.creationActivations, 1);
      expect(password.text, isEmpty);
      expect(find.byKey(const Key('create-vault')), findsNothing);
      expect(find.text('关闭'), findsOneWidget);
      await tester.tap(find.text('关闭'));
      await tester.pumpAndSettle();
      expect(core.creates, 1);
      expect(core.unlocks, 1);
    },
  );

  testWidgets(
    'V1 creation requires its existing password confirmation and emits no alternate credential parameters',
    (tester) async {
      final core = SyntheticCore();
      await prepare(tester, core);
      await tester.tap(find.byKey(const Key('new-vault')));
      await tester.pumpAndSettle();
      expect(find.text('选择密钥文件'), findsNothing);
      expect(find.text('使用主密码'), findsNothing);
      expect(find.byKey(const Key('vault-password')), findsOneWidget);
      expect(find.byKey(const Key('vault-confirmation')), findsOneWidget);
      await tester.tap(find.byKey(const Key('create-vault')));
      await tester.pumpAndSettle();
      expect(core.creates, 0);
      expect(find.text('请输入主密码'), findsOneWidget);
      await tester.enterText(
        find.byKey(const Key('vault-password')),
        'synthetic-create-only',
      );
      await tester.enterText(
        find.byKey(const Key('vault-confirmation')),
        'synthetic-create-only',
      );
      await tester.tap(find.byKey(const Key('create-vault')));
      await tester.pumpAndSettle();
      expect(core.creationArguments!['password'], 'synthetic-create-only');
      expect(core.unlockArguments!['password'], 'synthetic-create-only');
      for (final key in [
        'useKeyfile',
        'withPassword',
        'credentialMode',
        'keyfile',
      ]) {
        expect(core.creationArguments!.containsKey(key), false);
        expect(core.unlockArguments!.containsKey(key), false);
      }
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
  testWidgets(
    'lock clears creation credentials and a late completion cannot reopen the vault',
    (tester) async {
      final core = SyntheticCore()..creationCompletion = Completer<Object?>();
      await prepare(tester, core);
      await tester.tap(find.byKey(const Key('new-vault')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('vault-password')),
        'synthetic-pending',
      );
      await tester.enterText(
        find.byKey(const Key('vault-confirmation')),
        'synthetic-pending',
      );
      final controller = tester
          .widget<TextField>(find.byKey(const Key('vault-password')))
          .controller!;
      await tester.tap(find.byKey(const Key('create-vault')));
      await tester.pump();
      await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .handlePlatformMessage(
            coreChannel.name,
            const StandardMethodCodec().encodeMethodCall(
              const MethodCall('locked'),
            ),
            (_) {},
          );
      await tester.pump();
      expect(controller.text.isEmpty, isTrue);
      core.creationCompletion!.complete({
        'name': 'late.kdbx',
        'selection': 'late-source',
      });
      await tester.pumpAndSettle();
      expect(core.unlocks, 1);
      expect(find.text('late.kdbx'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'TOTP panel shows a generated code, countdown, copies, and clears on lock',
    (tester) =>
        withClock(Clock.fixed(DateTime.utc(2026, 1, 1, 0, 0, 5)), () async {
          final core = SyntheticCore()..totpField = true;
          await prepare(tester, core);
          expect(core.totpReads, greaterThanOrEqualTo(1));
          expect(find.byKey(const Key('totp-panel')), findsOneWidget);
          expect(find.text('94287082'), findsOneWidget);
          expect(find.text('otp'), findsNothing);
          expect(find.textContaining('秒后更新'), findsOneWidget);
          await tester.tap(find.byKey(const Key('copy-totp')));
          await tester.pumpAndSettle();
          expect(find.text('已复制验证码，将自动清除'), findsOneWidget);
          await tester.tap(find.byKey(const Key('lock')));
          await tester.pumpAndSettle();
          expect(find.byKey(const Key('totp-panel')), findsNothing);
          expect(find.text('94287082'), findsNothing);
          await tester.pumpWidget(const SizedBox.shrink());
        }),
  );

  testWidgets('favorites persist as local metadata and filter the page', (
    tester,
  ) async {
    final core = SyntheticCore();
    await prepare(tester, core);
    expect(find.byKey(const Key('favorite-entry')), findsOneWidget);
    await tester.tap(find.byKey(const Key('favorite-entry')));
    await tester.pumpAndSettle();
    expect(core.favorites, {'synthetic-id'});
    expect(find.byIcon(Icons.star), findsWidgets);
    await tester.tap(find.byKey(const Key('favorites-filter')));
    await tester.pumpAndSettle();
    expect(find.text('Synthetic title'), findsOneWidget);
    expect(find.text('没有收藏条目'), findsNothing);
    await tester.tap(find.byKey(const Key('favorites-filter')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Synthetic title'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('favorite-entry')));
    await tester.pumpAndSettle();
    expect(core.favorites, isEmpty);
    await tester.tap(find.byKey(const Key('favorites-filter')));
    await tester.pumpAndSettle();
    expect(find.text('没有收藏条目'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('recent entries record selection and filter locally', (
    tester,
  ) async {
    final core = SyntheticCore();
    await prepare(tester, core);
    expect(core.recentEntries, ['synthetic-id']);
    await tester.tap(find.byKey(const Key('recent-filter')));
    await tester.pumpAndSettle();
    expect(find.text('Synthetic title'), findsOneWidget);
    expect(find.text('没有最近使用的条目'), findsNothing);
    await tester.tap(find.text('Synthetic title'));
    await tester.pumpAndSettle();
    expect(core.recentEntries, ['synthetic-id']);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('favorites include entries beyond the first core page', (
    tester,
  ) async {
    final core = SyntheticCore()
      ..pagedEntries = [
        {
          'id': 'synthetic-id',
          'title': 'Synthetic title',
          'username': 'Synthetic user',
        },
        for (var i = 0; i < 99; i++)
          {'id': 'entry-$i', 'title': 'Entry $i', 'username': ''},
        {'id': 'far-favorite', 'title': 'Far favorite', 'username': ''},
      ]
      ..favorites.add('far-favorite');
    await prepare(tester, core, selectEntry: false);
    await tester.tap(find.byKey(const Key('favorites-filter')));
    await tester.pumpAndSettle();
    expect(find.text('Far favorite'), findsOneWidget);
    expect(find.text('没有收藏条目'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('recent entries include later pages in local recency order', (
    tester,
  ) async {
    final core = SyntheticCore()
      ..pagedEntries = [
        {
          'id': 'synthetic-id',
          'title': 'Synthetic title',
          'username': 'Synthetic user',
        },
        for (var i = 0; i < 99; i++)
          {'id': 'entry-$i', 'title': 'Entry $i', 'username': ''},
        {'id': 'far-recent', 'title': 'Far recent', 'username': ''},
      ]
      ..recentEntries.add('far-recent');
    await prepare(tester, core, selectEntry: false);
    await tester.tap(find.byKey(const Key('recent-filter')));
    await tester.pumpAndSettle();
    expect(find.text('Far recent'), findsOneWidget);
    final tiles = tester.widgetList<ListTile>(find.byType(ListTile)).toList();
    final recentIndex = tiles.indexWhere(
      (tile) =>
          tile.title is Text && (tile.title! as Text).data == 'Synthetic title',
    );
    final farIndex = tiles.indexWhere(
      (tile) =>
          tile.title is Text && (tile.title! as Text).data == 'Far recent',
    );
    expect(recentIndex, lessThan(farIndex));
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('batch selection sends one recycle mutation for chosen entries', (
    tester,
  ) async {
    final core = SyntheticCore();
    core.created.addAll([
      {'id': 'batch-one', 'title': 'Batch one', 'username': 'u1'},
      {'id': 'batch-two', 'title': 'Batch two', 'username': 'u2'},
    ]);
    await prepare(tester, core);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
    await tester.tap(find.byKey(const Key('entry-0')));
    await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
    await tester.pumpAndSettle();
    expect(find.text('已选 2'), findsOneWidget);
    await tester.tap(find.byKey(const Key('batch-recycle')));
    await tester.pumpAndSettle();
    expect(core.mutations, 0);
    await tester.tap(find.byKey(const Key('confirm-recycle')));
    await tester.pumpAndSettle();
    expect(core.saves, 1);
    expect(core.lastMutation?['kind'], 'batch');
    expect(core.batchOperations.length, 2);
    expect(
      core.batchOperations.every(
        (operation) => operation['kind'] == 'trash_entry',
      ),
      isTrue,
    );
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('batch copy sends one transaction for visible selected entries', (
    tester,
  ) async {
    final core = SyntheticCore();
    core.created.addAll([
      {'id': 'batch-one', 'title': 'Batch one', 'username': 'u1'},
      {'id': 'batch-two', 'title': 'Batch two', 'username': 'u2'},
    ]);
    await prepare(tester, core);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
    await tester.tap(find.byKey(const Key('entry-0')));
    await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('favorite-entry')), findsNothing);
    await tester.tap(find.byKey(const Key('batch-copy')));
    await tester.pumpAndSettle();
    expect(core.lastMutation?['kind'], 'batch');
    expect(core.batchOperations.length, 2);
    expect(
      core.batchOperations.every(
        (operation) => operation['kind'] == 'copy_entry',
      ),
      isTrue,
    );
    expect(core.saves, 1);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('command click enters batch mode and hides selected secrets', (
    tester,
  ) async {
    final core = SyntheticCore();
    core.created.add({
      'id': 'extra',
      'title': 'Extra',
      'username': 'extra-user',
    });
    await prepare(tester, core);
    expect(find.byKey(const Key('favorite-entry')), findsOneWidget);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
    await tester.tap(find.byKey(const Key('entry-0')));
    await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
    await tester.pumpAndSettle();
    expect(find.text('已选择 2 个条目'), findsWidgets);
    expect(find.byKey(const Key('favorite-entry')), findsNothing);
    expect(find.byKey(const Key('batch-check-extra')), findsOneWidget);
    await tester.tap(find.byKey(const Key('entry-0')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('favorite-entry')), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('native pointer modifier snapshot enters batch selection', (
    tester,
  ) async {
    final core = SyntheticCore();
    core.created.add({'id': 'extra', 'title': 'Extra', 'username': ''});
    await prepare(tester, core);
    core.nativePointerMeta = true;
    await tester.tap(find.byKey(const Key('entry-0')));
    await tester.pumpAndSettle();
    expect(find.text('已选择 2 个条目'), findsWidgets);
    expect(find.byKey(const Key('favorite-entry')), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'list selection icon enters batch mode without leaving secrets visible',
    (tester) async {
      final core = SyntheticCore();
      await prepare(tester, core);
      expect(find.byKey(const Key('favorite-entry')), findsOneWidget);
      await tester.tap(find.byKey(const Key('batch-select-toggle')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('favorite-entry')), findsNothing);
      expect(find.text('已选择 0 个条目'), findsOneWidget);
      expect(find.text('选择条目'), findsOneWidget);
      expect(find.byKey(const Key('batch-move')), findsNothing);
      expect(find.byKey(const Key('batch-copy')), findsNothing);
      expect(find.byKey(const Key('batch-tags')), findsNothing);
      expect(find.byKey(const Key('batch-recycle')), findsNothing);
      expect(find.byKey(const Key('batch-cancel')), findsOneWidget);
      expect(find.byKey(const Key('batch-check-synthetic-id')), findsOneWidget);
      await tester.tap(find.byKey(const Key('batch-check-synthetic-id')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('batch-move')), findsOneWidget);
      expect(find.byKey(const Key('batch-copy')), findsOneWidget);
      expect(find.byKey(const Key('batch-tags')), findsOneWidget);
      expect(find.byKey(const Key('batch-recycle')), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('shift click selects a visible range from the current entry', (
    tester,
  ) async {
    final core = SyntheticCore();
    core.created.addAll([
      {'id': 'extra-one', 'title': 'Extra one', 'username': ''},
      {'id': 'extra-two', 'title': 'Extra two', 'username': ''},
    ]);
    await prepare(tester, core);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.tap(find.byKey(const Key('entry-0')));
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.pumpAndSettle();
    expect(find.text('已选择 3 个条目'), findsWidgets);
    expect(
      tester
          .widget<Checkbox>(find.byKey(const Key('batch-check-extra-one')))
          .value,
      isTrue,
    );
    expect(
      tester
          .widget<Checkbox>(find.byKey(const Key('batch-check-extra-two')))
          .value,
      isTrue,
    );
    expect(
      tester
          .widget<Checkbox>(find.byKey(const Key('batch-check-synthetic-id')))
          .value,
      isTrue,
    );
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'command A selects only the visible entry page when list has focus',
    (tester) async {
      final core = SyntheticCore();
      core.created.add({'id': 'extra', 'title': 'Extra', 'username': ''});
      await prepare(tester, core);
      await tester.tap(find.byKey(const Key('entry-0')));
      await tester.pumpAndSettle();
      await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.keyA);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.keyA);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      await tester.pumpAndSettle();
      expect(find.text('已选择 2 个条目'), findsWidgets);
      expect(
        tester
            .widget<Checkbox>(find.byKey(const Key('batch-check-extra')))
            .value,
        isTrue,
      );
      expect(
        tester
            .widget<Checkbox>(find.byKey(const Key('batch-check-synthetic-id')))
            .value,
        isTrue,
      );
      expect(find.byKey(const Key('favorite-entry')), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('native Edit menu selects entries only with list focus', (
    tester,
  ) async {
    final core = SyntheticCore();
    core.created.add({'id': 'extra', 'title': 'Extra', 'username': ''});
    await prepare(tester, core);
    Future<void> sendSelectAll() async {
      await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .handlePlatformMessage(
            coreChannel.name,
            const StandardMethodCodec().encodeMethodCall(
              const MethodCall('editingCommand', {
                'context': 'synthetic-clipboard',
                'action': 'selectAll',
              }),
            ),
            (_) {},
          );
      await tester.pumpAndSettle();
    }

    await tester.tap(find.byKey(const Key('entry-0')));
    await tester.pumpAndSettle();
    await sendSelectAll();
    expect(find.text('已选择 2 个条目'), findsWidgets);
    await tester.tap(find.byKey(const Key('batch-cancel')));
    await tester.tap(find.byKey(const Key('filter')));
    await tester.enterText(find.byKey(const Key('filter')), 'Synthetic');
    await tester.pumpAndSettle();
    await sendSelectAll();
    expect(find.textContaining('已选择'), findsNothing);
    final field = tester.widget<TextField>(find.byKey(const Key('filter')));
    expect(
      field.controller!.selection,
      const TextSelection(baseOffset: 0, extentOffset: 9),
    );
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('right click selects a Mac row and opens the shared editor command', (tester) async {
    final core = SyntheticCore();
    await prepare(tester, core, selectEntry: false);
    await tester.tap(find.byKey(const Key('entry-0')), buttons: kSecondaryMouseButton);
    await tester.pumpAndSettle();
    expect(find.text('移动到…'), findsOneWidget);
    await tester.tap(find.text('编辑条目…'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('workspace-Title')), findsOneWidget);
  });

  testWidgets(
    'right click keeps selected batch and singles an unselected entry',
    (tester) async {
      final core = SyntheticCore();
      core.created.addAll([
        {'id': 'extra-one', 'title': 'Extra one', 'username': ''},
        {'id': 'extra-two', 'title': 'Extra two', 'username': ''},
      ]);
      await prepare(tester, core);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      await tester.tap(find.byKey(const Key('entry-0')));
      await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      await tester.pumpAndSettle();
      expect(find.text('已选择 2 个条目'), findsWidgets);
      await tester.tap(
        find.byKey(const Key('entry-0')),
        buttons: kSecondaryMouseButton,
      );
      await tester.pumpAndSettle();
      expect(find.text('移动所选条目…'), findsOneWidget);
      expect(find.text('复制所选条目'), findsOneWidget);
      expect(find.text('已选择 2 个条目'), findsWidgets);
      await tester.tap(find.text('收藏所选条目'));
      await tester.pumpAndSettle();
      expect(core.favorites.length, 2);
      await tester.tap(
        find.byKey(const Key('entry-1')),
        buttons: kSecondaryMouseButton,
      );
      await tester.pumpAndSettle();
      expect(find.text('编辑条目…'), findsOneWidget);
      expect(find.text('已选择 2 个条目'), findsNothing);
      await tester.tap(find.widgetWithText(PopupMenuItem<AppCommand>, '收藏'));
      await tester.pumpAndSettle();
      expect(core.favorites.length, 3);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('batch move sends one move mutation for chosen entries', (
    tester,
  ) async {
    final core = SyntheticCore();
    core.groupItems.add({
      'id': 'destination',
      'parent': 'root',
      'name': 'Destination',
      'depth': 1,
      'entries': 0,
    });
    core.created.addAll([
      {'id': 'batch-one', 'title': 'Batch one', 'username': 'u1'},
      {'id': 'batch-two', 'title': 'Batch two', 'username': 'u2'},
    ]);
    core.groupItems.first['name'] = '';
    core.groupItems.last['path'] = 'Work › Destination';
    await prepare(tester, core);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
    await tester.tap(find.byKey(const Key('entry-0')));
    await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('batch-move')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('batch-move-target')));
    await tester.pumpAndSettle();
    expect(find.text('密码库根目录'), findsWidgets);
    await tester.tap(find.text('Work › Destination').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('batch-move-confirm')));
    await tester.pumpAndSettle();
    expect(core.batchOperations.length, 2);
    expect(
      core.batchOperations.every(
        (operation) =>
            operation['kind'] == 'move_entry' &&
            operation['group'] == 'destination',
      ),
      isTrue,
    );
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('batch favorites update selected local IDs together', (
    tester,
  ) async {
    final core = SyntheticCore();
    core.created.addAll([
      {'id': 'batch-one', 'title': 'Batch one', 'username': ''},
      {'id': 'batch-two', 'title': 'Batch two', 'username': ''},
    ]);
    await prepare(tester, core);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
    await tester.tap(find.byKey(const Key('entry-0')));
    await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
    await tester.pumpAndSettle();
    expect(find.text('已选择 2 个条目'), findsWidgets);
    expect(find.byKey(const Key('batch-favorite')), findsOneWidget);
    expect(find.byKey(const Key('batch-unfavorite')), findsNothing);
    await tester.tap(find.byKey(const Key('batch-favorite')));
    await tester.pumpAndSettle();
    expect(core.favorites, {'synthetic-id', 'batch-one'});
    expect(core.batchOperations, isEmpty);
    expect(find.byKey(const Key('batch-favorite')), findsNothing);
    expect(find.byKey(const Key('batch-unfavorite')), findsOneWidget);
    await tester.tap(find.byKey(const Key('batch-unfavorite')));
    await tester.pumpAndSettle();
    expect(core.favorites, isEmpty);
    expect(core.batchOperations, isEmpty);
    expect(find.byKey(const Key('batch-favorite')), findsOneWidget);
    expect(find.byKey(const Key('batch-unfavorite')), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('batch tags send one add_tags mutation for chosen entries', (
    tester,
  ) async {
    final core = SyntheticCore();
    core.created.addAll([
      {'id': 'batch-one', 'title': 'Batch one', 'username': 'u1'},
      {'id': 'batch-two', 'title': 'Batch two', 'username': 'u2'},
    ]);
    await prepare(tester, core);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
    await tester.tap(find.byKey(const Key('entry-0')));
    await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('batch-tags')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('batch-tags')), 'alpha, beta');
    await tester.tap(find.byKey(const Key('batch-tags-confirm')));
    await tester.pumpAndSettle();
    expect(core.batchOperations.length, 2);
    expect(
      core.batchOperations.every(
        (operation) =>
            operation['kind'] == 'add_tags' &&
            (operation['tags'] as List).join(',') == 'alpha,beta',
      ),
      isTrue,
    );
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('batch tag dialog shows all and partial direct-tag states', (
    tester,
  ) async {
    final core = SyntheticCore();
    core.created.add({'id': 'batch-one', 'title': 'Batch one', 'username': ''});
    core.entryTagsById['synthetic-id'] = ['shared', 'partial'];
    core.entryTagsById['batch-one'] = ['shared'];
    await prepare(tester, core);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
    await tester.tap(find.byKey(const Key('entry-0')));
    await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('batch-tags')));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<CheckboxListTile>(find.byKey(const Key('batch-tag-shared')))
          .value,
      isTrue,
    );
    expect(
      tester
          .widget<CheckboxListTile>(find.byKey(const Key('batch-tag-partial')))
          .value,
      isNull,
    );
    await tester.enterText(find.byKey(const Key('batch-tags')), 'new-tag');
    await tester.pumpAndSettle();
    expect(find.text('全部未拥有'), findsOneWidget);
    await tester.tap(find.byKey(const Key('batch-tag-partial')));
    await tester.pumpAndSettle();
    expect(core.batchOperations.length, 2);
    expect(
      core.batchOperations.every(
        (operation) =>
            operation['kind'] == 'add_tags' &&
            (operation['tags'] as List).single == 'partial',
      ),
      isTrue,
    );
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('batch tag dialog removes one shared tag in one batch', (
    tester,
  ) async {
    final core = SyntheticCore();
    core.created.add({'id': 'batch-one', 'title': 'Batch one', 'username': ''});
    core.entryTagsById['synthetic-id'] = ['shared', 'first-only'];
    core.entryTagsById['batch-one'] = ['shared', 'second-only'];
    await prepare(tester, core);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
    await tester.tap(find.byKey(const Key('entry-0')));
    await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('batch-tags')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('batch-tag-shared')));
    await tester.pumpAndSettle();
    expect(core.batchOperations.length, 2);
    expect(
      core.batchOperations.every(
        (operation) =>
            operation['kind'] == 'remove_tags' &&
            (operation['tags'] as List).single == 'shared',
      ),
      isTrue,
    );
    expect(core.authorizations, 1);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('cancelled batch edit authorization never starts a mutation', (
    tester,
  ) async {
    final core = SyntheticCore()..cancelAuthorization = true;
    core.created.add({'id': 'batch-one', 'title': 'Batch one', 'username': ''});
    core.entryTagsById['synthetic-id'] = ['shared'];
    core.entryTagsById['batch-one'] = ['shared'];
    await prepare(tester, core);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
    await tester.tap(find.byKey(const Key('entry-0')));
    await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('batch-tags')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('batch-tag-shared')));
    await tester.pumpAndSettle();
    expect(core.authorizations, 1);
    expect(core.mutations, 0);
    expect(find.text('已选择 2 个条目'), findsWidgets);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('workspace custom field order moves up and is undoable', (
    tester,
  ) async {
    final core = SyntheticCore()
      ..existingCustomField = true
      ..secondCustomField = true;
    await prepare(tester, core);
    await tester.tap(find.byKey(const Key('edit-entry-workspace')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(
      find.byKey(const Key('workspace-order-Synthetic second')),
    );
    await tester.tap(find.byKey(const Key('workspace-order-Synthetic second')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('上移'));
    await tester.pumpAndSettle();
    final first = tester.getTopLeft(
      find.byKey(const Key('workspace-Synthetic second')),
    );
    final second = tester.getTopLeft(
      find.byKey(const Key('workspace-Synthetic custom')),
    );
    expect(first.dy, lessThan(second.dy));
    await tester.tap(find.byKey(const Key('workspace-undo')));
    await tester.pumpAndSettle();
    expect(
      tester.getTopLeft(find.byKey(const Key('workspace-Synthetic second'))).dy,
      greaterThan(
        tester
            .getTopLeft(find.byKey(const Key('workspace-Synthetic custom')))
            .dy,
      ),
    );
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('editing workspace tolerates 150 percent text scaling', (
    tester,
  ) async {
    tester.platformDispatcher.textScaleFactorTestValue = 1.5;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final core = SyntheticCore();
    await prepare(tester, core);
    await tester.tap(find.byKey(const Key('edit-entry-workspace')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('workspace-save')), findsOneWidget);
    expect(find.byKey(const Key('workspace-Title')), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('search label belongs to the editable semantics node', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    await prepare(tester, SyntheticCore());
    await tester.tap(find.byKey(const Key('filter')));
    await tester.pumpAndSettle();
    final data = tester
        .getSemantics(find.byKey(const Key('filter')))
        .getSemanticsData();
    expect(data.flagsCollection.isTextField, isTrue);
    expect(data.label, contains('搜索条目'));
    expect(data.hasAction(SemanticsAction.setText), isTrue);
    await tester.pumpWidget(const SizedBox.shrink());
    handle.dispose();
  });

  testWidgets('primary entry actions expose accessible labels', (tester) async {
    final handle = tester.ensureSemantics();
    final core = SyntheticCore();
    await prepare(tester, core);
    expect(find.bySemanticsLabel('收藏'), findsWidgets);
    expect(find.bySemanticsLabel('附件'), findsWidgets);
    expect(find.bySemanticsLabel('历史记录'), findsWidgets);
    expect(find.bySemanticsLabel('锁定'), findsWidgets);
    await tester.tap(find.byKey(const Key('edit-entry-workspace')));
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel('撤销草稿修改'), findsWidgets);
    expect(find.bySemanticsLabel('重做草稿修改'), findsWidgets);
    expect(find.bySemanticsLabel('保存'), findsWidgets);
    await tester.pumpWidget(const SizedBox.shrink());
    handle.dispose();
  });

  testWidgets('primary keyboard shortcuts focus search and lock', (
    tester,
  ) async {
    final core = SyntheticCore();
    await prepare(tester, core);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<TextField>(find.byKey(const Key('filter')))
          .focusNode!
          .hasFocus,
      isTrue,
    );
    await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyL);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('open')), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('escape closes the active edit workspace', (tester) async {
    final core = SyntheticCore();
    await prepare(tester, core);
    await tester.tap(find.byKey(const Key('edit-entry-workspace')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('workspace-save')), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('workspace-save')), findsNothing);
    expect(find.byKey(const Key('favorite-entry')), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('tab reaches field actions then the next login field', (
    tester,
  ) async {
    final core = SyntheticCore();
    await prepare(tester, core);
    await tester.tap(find.byKey(const Key('edit-entry-workspace')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('workspace-Title')));
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.text('移除字段'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pumpAndSettle();
    final password = tester.widget<EditableText>(
      find.descendant(
        of: find.byKey(const Key('workspace-Password')),
        matching: find.byType(EditableText),
      ),
    );
    expect(password.focusNode.hasFocus, isTrue);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('workspace gives an unnamed root group a visible label', (
    tester,
  ) async {
    final core = SyntheticCore()..entryGroupId = 'root';
    core.groupItems.first['name'] = '';
    core.groupItems.first['path'] = '';
    await prepare(tester, core);
    await tester.tap(find.byKey(const Key('edit-entry-workspace')));
    await tester.pumpAndSettle();
    expect(find.descendant(
      of: find.byKey(const Key('workspace-group')),
      matching: find.text('密码库根目录'),
    ), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('workspace distinguishes nested groups by their full path', (
    tester,
  ) async {
    final core = SyntheticCore()..entryGroupId = 'nested';
    core.groupItems.add({
      'id': 'nested',
      'parent': 'root',
      'depth': 2,
      'name': 'Shared',
      'path': 'Root/Parent/Shared',
      'entries': 1,
    });
    await prepare(tester, core);
    await tester.tap(find.byKey(const Key('edit-entry-workspace')));
    await tester.pumpAndSettle();
    expect(find.text('Root/Parent/Shared'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('workspace removes an attachment in the same edit', (
    tester,
  ) async {
    final core = SyntheticCore();
    core.attachmentItems
      ..clear()
      ..add({'name': 'remove-me.bin', 'bytes': 3});
    await prepare(tester, core);
    await tester.tap(find.byKey(const Key('edit-entry-workspace')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(
      find.byKey(const Key('workspace-attachment-remove-me.bin')),
    );
    await tester.tap(
      find.byKey(const Key('workspace-attachment-remove-me.bin')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('workspace-save')));
    await tester.pumpAndSettle();
    expect(core.removedAttachments, ['remove-me.bin']);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final rejectCandidate in [true, false]) {
    testWidgets(
      'atomic workspace attachments survive ${rejectCandidate ? 'candidate' : 'disk'} failure',
      (tester) async {
        final core = SyntheticCore()
          ..failEdit = rejectCandidate
          ..failSave = !rejectCandidate;
        await prepare(tester, core);
        await tester.tap(find.byKey(const Key('edit-entry-workspace')));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const Key('workspace-Title')),
          'Synthetic atomic edit',
        );
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pumpAndSettle();
        await tester.ensureVisible(
          find.byKey(const Key('workspace-attachment-synthetic.bin')),
        );
        await tester.tap(
          find.byKey(const Key('workspace-attachment-synthetic.bin')),
        );
        await tester.pumpAndSettle();
        for (var i = 0; i < 2; i++) {
          await tester.ensureVisible(
            find.byKey(const Key('workspace-add-attachment')),
          );
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(const Key('workspace-add-attachment')));
          await tester.pumpAndSettle();
        }
        await tester.tap(find.byKey(const Key('workspace-save')));
        await tester.pumpAndSettle();
        expect(core.fieldEdits, 1);
        expect(core.appliedAttachments, 0);
        expect(core.removedAttachments, ['synthetic.bin']);
        expect(
          (jsonDecode(core.editedFields!) as List).single['value'],
          'Synthetic atomic edit',
        );
        expect(
          find.byKey(const Key('workspace-added-draft.bin')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('workspace-added-draft-2.bin')),
          findsOneWidget,
        );
        expect(
          core.stagedAttachmentTokens,
          rejectCandidate ? ['staged-token', 'staged-token-2'] : isEmpty,
        );
        expect(
          core.appliedAttachmentTokens,
          rejectCandidate ? isEmpty : ['staged-token', 'staged-token-2'],
        );
        core.failEdit = false;
        core.failSave = false;
        await tester.tap(find.byKey(const Key('workspace-save')));
        await tester.pumpAndSettle();
        expect(core.fieldEdits, rejectCandidate ? 2 : 1);
        expect(core.saves, rejectCandidate ? 1 : 2);
        expect(core.appliedAttachmentTokens, [
          'staged-token',
          'staged-token-2',
        ]);
        expect(core.stagedAttachmentTokens, isEmpty);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }

  testWidgets('workspace stages a new attachment and applies it on save', (
    tester,
  ) async {
    final core = SyntheticCore();
    core.attachmentItems.clear();
    await prepare(tester, core);
    tester.view.physicalSize = const Size(1120, 1100);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('edit-entry-workspace')));
    await tester.pumpAndSettle();
    final extras = find.text('补充信息');
    await tester.ensureVisible(extras);
    await tester.tap(extras);
    await tester.pumpAndSettle();
    await tester.ensureVisible(
      find.byKey(const Key('workspace-add-attachment')),
    );
    await tester.tap(find.byKey(const Key('workspace-add-attachment')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('workspace-added-draft.bin')), findsOneWidget);
    await tester.tap(find.byKey(const Key('workspace-save')));
    await tester.pumpAndSettle();
    expect(core.appliedAttachments, 0);
    expect(core.fieldEdits, 1);
    expect(core.appliedAttachmentTokens, ['staged-token']);
    expect(core.stagedAttachmentTokens, isEmpty);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('window unmount releases only its owned staged attachments', (
    tester,
  ) async {
    final core = SyntheticCore()..attachmentItems.clear();
    await prepare(tester, core);
    core.stagedAttachmentTokens.add('unrelated-token');
    await tester.tap(find.byKey(const Key('edit-entry-workspace')));
    await tester.pumpAndSettle();
    final extras = find.text('补充信息');
    await tester.ensureVisible(extras);
    await tester.tap(extras);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('workspace-add-attachment')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('workspace-add-attachment')));
    await tester.pumpAndSettle();
    expect(core.stagedAttachmentTokens, ['unrelated-token', 'staged-token']);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    expect(core.stagedAttachmentTokens, ['unrelated-token']);
    expect(core.saves, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('late attachment selection cannot enter a reopened workspace', (
    tester,
  ) async {
    final core = SyntheticCore()..attachmentItems.clear();
    core.stageAttachmentCompletion = Completer<Object?>();
    await prepare(tester, core);
    await tester.tap(find.byKey(const Key('edit-entry-workspace')));
    await tester.pumpAndSettle();
    final extras = find.text('补充信息');
    await tester.ensureVisible(extras);
    await tester.tap(extras);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('workspace-add-attachment')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('workspace-add-attachment')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('workspace-cancel')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('edit-entry-workspace')));
    await tester.pumpAndSettle();
    core.stageAttachmentCompletion!.complete();
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('workspace-added-draft.bin')), findsNothing);
    expect(core.stagedAttachmentTokens, isEmpty);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('discarding one staged attachment preserves the other token', (
    tester,
  ) async {
    final core = SyntheticCore()..attachmentItems.clear();
    await prepare(tester, core);
    await tester.tap(find.byKey(const Key('edit-entry-workspace')));
    await tester.pumpAndSettle();
    final extras = find.text('补充信息');
    await tester.ensureVisible(extras);
    await tester.tap(extras);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('workspace-add-attachment')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('workspace-add-attachment')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('workspace-add-attachment')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('workspace-add-attachment')));
    await tester.pumpAndSettle();
    expect(core.stagedAttachmentTokens, ['staged-token', 'staged-token-2']);

    final first = tester.widget<InputChip>(
      find.byKey(const Key('workspace-added-draft.bin')),
    );
    first.onDeleted!();
    await tester.pumpAndSettle();
    expect(core.stagedAttachmentTokens, ['staged-token-2']);
    expect(find.byKey(const Key('workspace-added-draft.bin')), findsNothing);
    expect(
      find.byKey(const Key('workspace-added-draft-2.bin')),
      findsOneWidget,
    );

    await tester.tap(find.byKey(const Key('workspace-save')));
    await tester.pumpAndSettle();
    expect(core.appliedAttachments, 0);
    expect(core.fieldEdits, 1);
    expect(core.appliedAttachmentTokens, ['staged-token-2']);
    expect(core.stagedAttachmentTokens, isEmpty);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('attachment-only draft asks before discard and revokes staging', (
    tester,
  ) async {
    final core = SyntheticCore()..attachmentItems.clear();
    await prepare(tester, core);
    await tester.tap(find.byKey(const Key('edit-entry-workspace')));
    await tester.pumpAndSettle();
    final extras = find.text('补充信息');
    await tester.ensureVisible(extras);
    await tester.pumpAndSettle();
    await tester.tap(extras);
    await tester.pumpAndSettle();
    await tester.ensureVisible(
      find.byKey(const Key('workspace-add-attachment')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('workspace-add-attachment')));
    await tester.pumpAndSettle();
    expect(core.stagedAttachmentTokens, ['staged-token']);

    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(find.text('放弃未保存的草稿？'), findsOneWidget);
    await tester.tap(find.text('继续编辑'));
    await tester.pumpAndSettle();
    expect(core.stagedAttachmentTokens, ['staged-token']);
    expect(find.byKey(const Key('workspace-added-draft.bin')), findsOneWidget);

    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('放弃草稿'));
    await tester.pumpAndSettle();
    expect(core.stagedAttachmentTokens, isEmpty);
    expect(core.saves, 0);
    expect(find.byKey(const Key('workspace-save')), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('attachment removal alone asks before discard', (tester) async {
    final core = SyntheticCore();
    core.attachmentItems
      ..clear()
      ..add({'name': 'remove-me.bin', 'bytes': 3});
    await prepare(tester, core);
    await tester.tap(find.byKey(const Key('edit-entry-workspace')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(
      find.byKey(const Key('workspace-attachment-remove-me.bin')),
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const Key('workspace-attachment-remove-me.bin')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(find.text('放弃未保存的草稿？'), findsOneWidget);
    await tester.tap(find.text('放弃草稿'));
    await tester.pumpAndSettle();
    expect(core.removedAttachments, isEmpty);
    expect(core.saves, 0);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('successful workspace save refreshes the detail title', (
    tester,
  ) async {
    final core = SyntheticCore();
    await prepare(tester, core);
    await tester.tap(find.byKey(const Key('edit-entry-workspace')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('workspace-Title')),
      'Synthetic revised',
    );
    await tester.tap(find.byKey(const Key('workspace-save')));
    await tester.pumpAndSettle();
    expect(find.text('Synthetic title'), findsWidgets);
    expect(find.text('条目'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('arrow keys move selection without capturing text fields', (
    tester,
  ) async {
    final core = SyntheticCore();
    core.created.add({
      'id': 'second-entry',
      'title': 'Second entry',
      'username': 'second-user',
    });
    await prepare(tester, core);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('favorite-entry')), findsOneWidget);
    expect(find.text('Second entry'), findsWidgets);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(find.text('Synthetic title'), findsWidgets);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('detail distinguishes direct and inherited tags', (tester) async {
    final core = SyntheticCore()
      ..entryTags = ['direct']
      ..inheritedTags = ['group'];
    await prepare(tester, core);
    expect(find.byKey(const Key('tag-direct')), findsOneWidget);
    expect(find.byKey(const Key('inherited-tag-group')), findsOneWidget);
    expect(find.text('group · 继承'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('selected custom icon clears on lock', (tester) async {
    final core = SyntheticCore()
      ..selectedIcon = {
        'kind': 'custom_png',
        'base64': 'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+ip1sAAAAASUVORK5CYII=',
      };
    await prepare(tester, core);
    final header = find.byType(EntryDetailHeader);
    final avatar = tester.widget<EntryDetailHeader>(header).leading as EntryAvatar;
    expect(avatar.bytes, base64Decode(core.selectedIcon!['base64'] as String));
    await tester.tap(find.byKey(const Key('lock')));
    await tester.pumpAndSettle();
    expect(header, findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('damaged custom icon keeps selected detail usable', (
    tester,
  ) async {
    final core = SyntheticCore()
      ..selectedIcon = {'kind': 'custom_png', 'base64': 'damaged icon'};
    await prepare(tester, core);
    final header = tester.widget<EntryDetailHeader>(find.byType(EntryDetailHeader));
    expect((header.leading as EntryAvatar).bytes, isNull);
    expect(find.byKey(const Key('favorite-entry')), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('group rename can update group tags', (tester) async {
    final core = SyntheticCore();
    await prepare(tester, core);
    await tester.tap(find.byTooltip('分组操作').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('重命名'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('group-tags')),
      'GroupTag, Other',
    );
    await tester.tap(find.byKey(const Key('apply-create')));
    await tester.pumpAndSettle();
    expect(core.lastMutation?['kind'], 'rename_group');
    expect(core.lastMutation?['tags'], ['GroupTag', 'Other']);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('tag filter queries entries by tag', (tester) async {
    final core = SyntheticCore();
    await prepare(tester, core);
    await tester.tap(find.byKey(const Key('tag-filter')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('tag-filter-input')),
      'GroupTag',
    );
    await tester.tap(find.byKey(const Key('tag-filter-apply')));
    await tester.pumpAndSettle();
    expect(core.lastTag, 'GroupTag');
    expect(find.text('标签：GroupTag'), findsOneWidget);
    expect(find.text('Synthetic title'), findsWidgets);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('workspace validation error is a live region', (tester) async {
    final handle = tester.ensureSemantics();
    final core = SyntheticCore();
    await prepare(tester, core);
    await tester.tap(find.byKey(const Key('edit-entry-workspace')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('workspace-Title')), '');
    await tester.tap(find.byKey(const Key('workspace-save')));
    await tester.pumpAndSettle();
    final node = tester.getSemantics(find.text('请输入标题'));
    expect(
      // ignore: deprecated_member_use
      node.getSemanticsData().hasFlag(SemanticsFlag.isLiveRegion),
      isTrue,
    );
    await tester.pumpWidget(const SizedBox.shrink());
    handle.dispose();
  });
}
