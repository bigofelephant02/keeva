import 'package:keeplune/save_conflict_dialog.dart';
import 'package:keeplune/keelune_theme.dart';
import 'package:keeplune_ui/keeplune_ui.dart' show KButton, KCheckRow, KDetailHeader, KEntryFields, KEntryMetadata, KPrimaryAction, KSlider;
import 'dart:async';
import 'dart:convert';

import 'package:clock/clock.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:keeplune/main.dart';
import 'package:keeplune/application/action_registry.dart';
import 'package:keeplune/application/vault_session_surface.dart';
import 'package:keeplune/application/window_session.dart';
import 'package:keeplune/platform/composition.dart';
import 'package:keeplune/entry_detail_layout.dart';
import 'package:keeplune/entry_avatar.dart';
import 'package:keeplune/vault_sidebar.dart';

import 'flutter_test_config.dart' show syntheticRustApi;
import 'synthetic_macos_host.dart';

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
  int recoveryDisposition = 0;
  int authorizations = 0;
  int opens = 0, saves = 0, discards = 0, reloads = 0;
  int discardPreparations = 0, discardScopeCloses = 0;
  int abandonedUnlocks = 0, revokedUnlocks = 0;
  bool existingUnlockGrant = true, failUnlockObserver = false;
  int unlockWriterAdmissions = 0;
  String? ordinaryUnlockTicket, restoreUnlockTicket;
  bool conflictSave = false;
  bool failRecentRead = false;
  int credentialChanges = 0;
  bool failCredentials = false,
      snapshotUnlocked = true,
      missingCredentialRevision = false;
  Map? credentialArguments;
  Completer<Object?>? credentialCompletion;
  bool readOnly = false, cancelAttachment = false;
  int attachmentExports = 0, attachmentAdds = 0;
  Completer<Object?>? attachmentCompletion;
  final List<Map<String, dynamic>> attachmentItems = [
    {'name': 'synthetic.bin', 'bytes': 3},
  ];
  bool failEditingStateRead = false;
  Completer<Object?>? saveCompletion;

  bool failMutation = false;
  String? forcedMutationError;
  bool failGeneration = false;
  bool invalidGeneration = false;
  int metadataVersion = 0;
  int historyTotal = 2, historyRevision = 0, historyReads = 0;
  int? recycleUndoRevisionOffset;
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
  int fieldEdits = 0;
  Completer<Object?>? generationCompletion;
  bool entryRecycled = false, entryDeleted = false;
  bool recycleOriginAvailable = true;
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
  bool creationAdoptionFailure = false;
  int creationPreparations = 0;
  String? creationAttempt;
  bool uncertainCreation = false;
  Map<dynamic, dynamic>? creationArguments, unlockArguments;
  Completer<Object?>? creationCompletion;
  String? lastGroup, lastTag;
  List<String> tagCatalog = const [];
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
  final releasedSelections = <Object?>[];
  Completer<Object?>? editCompletion, openCompletion;
  Completer<Object?>? fieldReadCompletion;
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
        // Fixture of the Rust-resolved location, not raw persisted input.
        if (navigationLocation?['section'] == 'group' && !groupItems.any((g) => g['id'] == navigationLocation?['group'])) return {'section': 'all'};
        return navigationLocation;
      case 'rememberNavigation':
        expectSync(args['handle'], 1);
        expectSync(args['epoch'], 1);
        if (navigationLocation != null || navigationCompletion != null) {
          navigationWrites.add(Map.from(args['location'] as Map));
        }
        return true;

      case 'retireWindowSource':
        return true;
      case 'interfaceState':
        reportedInterface = args;
        return true;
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
        expectSync(args, {
          'host': 2, 'handle': 1, 'epoch': 1, 'writer': 17, 'registration': 23,
        });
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
        appliedAttachmentTokens.add(args['token'] as String);
        attachmentItems.add({'name': 'added.bin', 'bytes': 4});
        historyRevision++;
        historyTotal++;
        dirty = true;
        return {'dirty': true, 'authorized': true};
      case 'syntheticLastOpened':
        if (failRecentRead)
          throw PlatformException(code: 'file_access', message: '无法读取最近记录');
        return null;
      case 'reopenFileReference':
        opens++;
        return {'name': 'recent.kdbx', 'selection': expectedSource};
      case 'adoptSelection':
        if (args['selection'] == 'created-source') {
          if (creationAdoptionFailure) return false;
          expectedSource = 'created-source';
          authorized = true;
          dirty = false;
        }
        return true;
      case 'syntheticRemember':
        return true;
      case 'closeSelection':
        releasedSelections.add(args['selection']);
        return true;
      case 'open':
        opens++;
        if (opens > 1 && openCompletion != null) return openCompletion!.future;
        return {
          'name': openedVaultName,
          'selection': expectedSource,
          'recovery': recoveryDisposition,

        };
      case 'testUnlockSelection':
        return {'selection': expectedSource};
      case 'lock':
        return true;
      case 'prepareRestoreUnlock':
        expectSync(args['selection'], expectedSource);
        restoreUnlockTicket = args['attempt'] as String;
        return {
          'host': 2,
          'source': 1,
          'selection': expectedSource,
          'requestEditable': true,
          'ticket': restoreUnlockTicket,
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
          'requestEditable': true,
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
            restoreUnlockTicket,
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
          'editable': !readOnly,
          'selection': expectedSource,
          'vaultName': unlockVaultName,
          if (args['restore'] == true) ...{'writer': 17, 'authority': 23},
        };
      case 'refreshRecoverySource': return true;
              case 'prepareRecoveryReadScope':
        expectSync(args['selection'], expectedSource);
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
        expectSync(args.keys.toSet(), {'host', 'selection', 'filename', 'attempt'});
        expectSync(args['host'], 2);
        expectSync(args['selection'], expectedSource);
        creationTargetSelections++;
        creationAttempt = args['attempt'] as String;
        if (cancelCreationTarget) return null;
        return {
          'host': 2,
          'registration': 103,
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
          'selection': expectedSource,
          'ticket': creationAttempt,
        };
      case 'syntheticPrepareVaultCreation':
        creationPreparations++;
        creationArguments = args;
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
        return {'name': 'created.kdbx', 'selection': 'created-source'};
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
          'needsRecovery': false,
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
          'revision': historyRevision,
          'total': groupItems.length,
          'groups': groupItems,
        });
      case 'mutate':
        mutations++;
        if (forcedMutationError case final code?) throw PlatformException(code: code);
        if (failMutation)
          throw PlatformException(code: 'storage', message: '无法保留新内容，请重试');
        if (mutationCompletion != null) return mutationCompletion!.future;
        final mutation = jsonDecode(args['mutation'] as String) as Map;
        lastMutation = mutation;
        if (mutation['kind'] == 'remove_attachment') {
          attachmentItems.removeWhere(
            (item) => item['name'] == mutation['name'],
          );
          historyTotal++;
        }
        if (mutation['kind'] == 'delete_history') {
          historyTotal--;
        }
        if (mutation['kind'] == 'restore_history') {
          historyTotal++;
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
        historyRevision++;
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
                    'recycle_origin': {
                      if (recycleOriginAvailable) 'path': 'Synthetic root',
                      'available': recycleOriginAvailable,
                    },
                  },
                ]
              : created,
        });
      case 'tagCatalog':
        return tagCatalog;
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
        final protected = args['field'] == 'Password';
        if (protected && historyCompletion != null) {
          return historyCompletion!.future;
        }
        return jsonEncode({
          'epoch': 1,
          'revision': historyRevision,
          'value': protected ? 'synthetic old protected value' : 'Historical title',
        });
      case 'detail':
        return jsonEncode({
          'epoch': 1,
          'revision': historyRevision,
          'icon': selectedIcon,
          'tags': entryTagsById[args['id']] ?? entryTags,
          'location': {
            'group': entryRecycled ? 'bin' : entryGroupId,
            'name': entryRecycled
                ? 'Recycle Bin'
                : entryGroupId == null
                ? null
                : 'Work',
            'recycled': entryRecycled,
            if (entryRecycled)
              'recycle_origin': {
                if (recycleOriginAvailable) 'path': 'Synthetic root',
                'available': recycleOriginAvailable,
              },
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
        };
      case 'syntheticToggleFavorite':
        final favoriteId = args['id'] as String;
        if (!favorites.remove(favoriteId)) favorites.add(favoriteId);
        metadataVersion++;
        return {
          'version': metadataVersion,
          'favorites': favorites.toList(),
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
        reloads++;
        throw StateError('Retired macOS reload route');
      case 'syntheticSaveState':
        if (missingCredentialRevision) return null;
        return {
          'epoch': 1,
          'revision': dirty && historyRevision == 0 ? 1 : historyRevision,
          'savedRevision': dirty ? 0 : historyRevision,
          'dirty': dirty,
        };
      case 'syntheticStructuralHistory':
        final trashUndo = entryRecycled && recycleUndoRevisionOffset != null;
        final revision = historyRevision + (trashUndo ? recycleUndoRevisionOffset! : 0);
        return {
          'epoch': 1,
          'revision': revision,
          'savedRevision': revision,
          'cursor': 1,
          'canUndo': trashUndo,
          if (trashUndo) 'undoKind': 'entryTrash',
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
        };
      case 'refreshSavedLocation':
        expectSync(args.keys.toSet(), {
          'host',
          'writer',
          'handle',
          'epoch',
          'revision',
        });
        expectSync(args['host'], 2);
        expectSync(args['writer'], 17);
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
          throw PlatformException(code: 'external_modification', message: '文件状态已改变');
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
      case 'syntheticPrepareRecoveryDiscard':
        discardPreparations++;
        throw StateError('Retired recovery discard route');
      case 'endRecoveryDiscardScope':
        discardScopeCloses++;
        throw StateError('Retired recovery discard route');
      case 'syntheticExecuteRecoveryDiscard':
      case 'revokeDiscardPresentation':
        discards++;
        throw StateError('Retired recovery discard route');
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
  await tester.tap(find.byKey(const Key('workspace-vault-actions')));
  await tester.pumpAndSettle();
  await tester.tap(find.text('当前密码库设置…'));
  await tester.pumpAndSettle();
  await tester.tap(find.text('修改主密码…'));
  await tester.pumpAndSettle();
}

class ConflictExitCore extends SyntheticCore {
  int quitRequests = 0;
  final quitReply = Completer<bool>();

  @override
  Future<Object?> handle(MethodCall call) async {
    if (call.method == 'requestQuit') {
      quitRequests++;
      return quitReply.future;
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
          syntheticMacosHost(),
        ),
      ],
      child: KeepluneApp(home: buildVaultWindow()),
    ),
  );
  await tester.pumpAndSettle();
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

Future<void> openVaultCreation(WidgetTester tester) async {
  await tester.tap(find.byKey(const Key('workspace-vault-actions')));
  await tester.pumpAndSettle();
  await tester.tap(find.text('新建密码库…'));
}

Future<void> switchVault(WidgetTester tester) async {
  await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
  await tester.sendKeyEvent(LogicalKeyboardKey.keyO);
  await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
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

const syntheticTotpUri = 'otpauth://totp/Synthetic?secret=JBSWY3DPEHPK3PXP';

Finder workspaceScrollable() => find.descendant(
  of: find.byKey(const Key('workspace-scroll')),
  matching: find.byType(Scrollable),
).first;

Future<void> revealWorkspaceControl(WidgetTester tester, Key key) =>
    tester.scrollUntilVisible(
      find.byKey(key).hitTestable(),
      96,
      scrollable: workspaceScrollable(),
    );

Future<void> tapWorkspaceAttachmentAction(
  WidgetTester tester,
  String tooltip,
) async {
  final action = find.byTooltip(tooltip).hitTestable();
  await tester.scrollUntilVisible(action, 96, scrollable: workspaceScrollable());
  await tester.tap(action);
  await tester.pumpAndSettle();
}

Future<void> chooseNewEntryTemplate(
  WidgetTester tester, {
  String template = 'login',
}) async {
  await tester.tap(find.byKey(const Key('new-entry')));
  await selectEntryTemplate(tester, template);
}

Future<void> selectEntryTemplate(WidgetTester tester, String template) async {
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(Key('entry-template-$template')));
}

Future<void> openCustomFieldForm(WidgetTester tester) async {
  final trigger = find.byKey(const Key('workspace-add-field'));
  await tester.ensureVisible(trigger);
  await tester.tap(trigger);
  await tester.pumpAndSettle();
  final input = find.byKey(const Key('workspace-new-field-name'));
  if (input.evaluate().isEmpty) {
    await tester.tap(find.text('自定义字段'));
    await tester.pumpAndSettle();
  }
}

Future<void> submitTotpSetup(WidgetTester tester, String uri) async {

  final add = find.byKey(const Key('workspace-add-totp'));
  await tester.scrollUntilVisible(add.hitTestable(), 96,
      scrollable: workspaceScrollable());
  await tester.tap(add);
  await tester.pumpAndSettle();
  await tester.enterText(find.byKey(const Key('totp-setup-input')), uri);
  await tester.pump();
  await tester.tap(find.text('添加'));
  await tester.pumpAndSettle();
}

Future<void> openGenerator(WidgetTester tester, {bool settle = true}) async {
  await tester.ensureVisible(find.byKey(const Key('open-password-generator')));
  await tester.tap(find.byKey(const Key('open-password-generator')));
  if (settle) {
    await tester.pumpAndSettle();
  } else {
    await tester.pump();
    await tester.pump();
  }
}

Future<void> apply(WidgetTester tester) async {
  await tester.pump();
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
  await tester.pump();
  await tester.tap(find.byKey(const Key('apply-create')));
  await tester.pumpAndSettle();
  expect(find.textContaining('尚未写入密码库'), findsOneWidget);
  await tester.tap(find.text('保留修改并关闭'));
  await tester.pumpAndSettle();
  core.failSave = false;
  core.saves = 0;
}

Future<Object?> requestWindowCloseFromNative(
  SyntheticCore core, {
  bool conflictExit = false,
  Map<String, Object?>? captured,
}) {
  final reply = Completer<Object?>();
  unawaited(
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .handlePlatformMessage(
          coreChannel.name,
          const StandardMethodCodec().encodeMethodCall(
            MethodCall('requestClose', {
              for (final key in ['selection', 'handle', 'epoch'])
                key: (captured ?? core.reportedInterface)?[key],
              'conflictExit': conflictExit,
            }),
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
  testWidgets('native close for a different session leaves the current draft open', (tester) async {
    final core = SyntheticCore();
    await prepare(tester, core);
    await startEdit(tester);
    final close = requestWindowCloseFromNative(core, captured: {
      'selection': core.reportedInterface!['selection'],
      'handle': core.reportedInterface!['handle'],
      'epoch': (core.reportedInterface!['epoch'] as int) + 1,
    });
    await tester.pumpAndSettle();
    expect(await close, false);
    expect(find.text('放弃未保存的草稿？'), findsNothing);
    expect(find.byKey(const Key('workspace-save')), findsOneWidget);
    expect(core.saves, 0);
  });

  testWidgets('clean window close needs no save or discard work', (
    tester,
  ) async {
    final core = SyntheticCore();
    await prepare(tester, core);
    final close = requestWindowCloseFromNative(core);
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
    final close = requestWindowCloseFromNative(core);
    var replied = false;
    unawaited(close.then((_) => replied = true));
    await tester.pump();
    expect(core.saves, 1);
    expect(replied, isFalse);
    expect(find.text('保存对密码库的修改？'), findsNothing);
    final duplicate = requestWindowCloseFromNative(core);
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
    final close = requestWindowCloseFromNative(core);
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
      await switchVault(tester);
      await tester.pump();
      expect(core.saves, 1);
      await sendSyntheticSystemLock();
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
        final close = requestWindowCloseFromNative(core);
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
      final close = requestWindowCloseFromNative(core);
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
          await sendSyntheticSystemLock();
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
      await switchVault(tester);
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
    await tester.tap(find.widgetWithText(VaultSidebarItem, '全部'));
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
      tester.widget<VaultSidebarItem>(find.widgetWithText(VaultSidebarItem, '全部')).selected,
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
    await tester.tap(find.widgetWithText(VaultSidebarItem, '全部'));
    await tester.pumpAndSettle();
    expect(core.navigationWrites.last, {'section': 'all'});
    await tester.pumpWidget(const SizedBox.shrink());
  });
  testWidgets('late remembered navigation cannot repopulate a locked session', (
    tester,
  ) async {
    final core = SyntheticCore()..navigationCompletion = Completer<Object?>();
    await prepare(tester, core, selectEntry: false);
    Future<void> releaseSelection(String selection) async {
      await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .handlePlatformMessage(
            coreChannel.name,
            const StandardMethodCodec().encodeMethodCall(
              MethodCall('sourceInvalidated', {'selection': selection, 'preserveTransfer': false}),
            ),
            (_) {},
          );
    }
    await releaseSelection('stale-source');
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('filter')), findsOneWidget);
    await releaseSelection(core.expectedSource);
    await tester.pumpAndSettle();
    core.navigationCompletion!.complete({'section': 'favorites'});
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('open')), findsWidgets);
    expect(find.byKey(const Key('unlock')), findsNothing);
    expect(find.byKey(const Key('favorites-filter')), findsNothing);
    expect(core.navigationWrites, isEmpty);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'sidebar highlights only the active all favorites or tag view',
    (tester) async {
      final core = SyntheticCore()..tagCatalog = ['shared'];
      core.favorites.add('synthetic-id');
      await prepare(tester, core);
      bool allSelected() => tester
          .widget<VaultSidebarItem>(find.widgetWithText(VaultSidebarItem, '全部'))
          .selected;
      bool selected(String key) =>
          tester.widget<VaultSidebarItem>(find.byKey(Key(key))).selected;
      expect(allSelected(), isTrue);
      await tester.tap(find.byKey(const Key('favorites-filter')));
      await tester.pumpAndSettle();
      expect(selected('favorites-filter'), isTrue);
      expect(allSelected(), isFalse);
      await tester.tap(find.byKey(const Key('tag-filter')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('shared'));
      await tester.pumpAndSettle();
      expect(selected('tag-filter'), isTrue);
      expect(selected('favorites-filter'), isFalse);
      expect(allSelected(), isFalse);
      await tester.tap(find.widgetWithText(VaultSidebarItem, '全部'));
      await tester.pumpAndSettle();
      expect(allSelected(), isTrue);
      expect(selected('tag-filter'), isFalse);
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
      'default FRB page $failure has no fallback and clears stale counts and the selected entry',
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
        await tester.tap(find.byKey(const Key('entry-0')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('edit-entry-workspace')), findsWidgets);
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
        expect(find.byKey(const Key('edit-entry-workspace')), findsNothing);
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
    expect(find.byKey(const ValueKey('group-depth-0')), findsNothing);
    await tester.tap(find.byKey(const Key('group-disclosure-depth-1')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('group-depth-2')), findsNothing);
    await tester.tap(find.byKey(const Key('group-disclosure-depth-1')));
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
      Future<void> sendNative(String name) => messenger.handlePlatformMessage(
          coreChannel.name,
          StandardMethodCodec().encodeMethodCall(MethodCall(name, core.reportedInterface)),
          (_) {},
        );

      Future<void> native(String name) async {
        await sendNative(name);
        await tester.pumpAndSettle();
      }

      expect(find.byKey(const Key('new-group')), findsOneWidget);
      await native('toggleSidebarRequested');
      expect(find.byKey(const Key('new-group')).hitTestable(), findsOneWidget);
      await native('toggleSidebarRequested');
      expect(find.byKey(const Key('new-group')), findsOneWidget);
      await native('findRequested');
      final search = find.descendant(
        of: find.byKey(const Key('filter')),
        matching: find.byType(EditableText),
      );
      expect(tester.widget<EditableText>(search).focusNode.hasFocus, isTrue);
      final newEntry = sendNative('newEntryRequested');
      await selectEntryTemplate(tester, 'login');
      await tester.pumpAndSettle();
      await newEntry;
      expect(find.byKey(const Key('workspace-Title')), findsOneWidget);
      await tester.enterText(
        find.byKey(const Key('workspace-Title')),
        'Draft stays here',
      );
      await native('toggleSidebarRequested');
      await native('newRequested');
      expect(find.byKey(const Key('workspace-Title')), findsOneWidget);
      expect(
        tester
            .widget<TextField>(find.byKey(const Key('workspace-Title')))
            .controller!
            .text,
        'Draft stays here',
      );
      expect(core.mutations, 0);
    },
  );

  testWidgets('save shortcut commits the active entry workspace', (
    tester,
  ) async {
    final core = SyntheticCore();
    await prepare(tester, core);
    await tester.tap(find.byKey(const Key('edit-entry-workspace')));
    await tester.pumpAndSettle();
    expect(core.reportedInterface?['blocked'], isTrue);
    await tester.enterText(
      find.byKey(const Key('workspace-Title')),
      'Revised synthetic title',
    );
    await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyS);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
    await tester.pumpAndSettle();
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
          syntheticMacosHost(),
        ),
      ],
      child: KeepluneApp(home: buildVaultWindow()),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('open')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('password')),
      'synthetic-latest',
    );
    await tester.tap(find.byKey(const Key('unlock')));
    if (settle) {
      if (core.conflictSave) {
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
      } else {
        await tester.pumpAndSettle();
      }
    } else {
      await tester.pump();
    }
    if (expectPrompt) {
      expect(find.textContaining('上次修改仍保留在恢复记录中'), findsOneWidget);
    }
  }

  testWidgets(
    'unchanged submitted changes restore and save once without any recovery decision or discard witness',
    (tester) async {
      final core = SyntheticCore()..recoveryDisposition = 1;
      await lockedRecovery(tester, core, expectPrompt: false);
      expect(core.restoreUnlocks, 1);
      expect(core.ordinaryUnlocks, 0);
      expect(core.saves, 1);
      expect(core.savedPublications, 1);
      expect(
        core.discardPreparations +
            core.discards +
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
        tester.widget<TextField>(find.byKey(const Key('password'))).controller!.text,
        isEmpty,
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
      expect(find.textContaining('上次修改仍保留在恢复记录中'), findsOneWidget);
      expect(find.text('发现未保存的修改'), findsNothing);
      expect(find.text('恢复修改'), findsNothing);
      expect(find.text('退出应用'), findsNothing);
      expect(find.text('重新载入'), findsNothing);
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
      expect(find.text('退出应用'), findsOneWidget);
      expect(core.dirty, true);
      expect(find.byKey(const Key('entry-0')), findsNothing);
      expect(find.textContaining('原文件未被覆盖'), findsOneWidget);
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
      await sendSyntheticSystemLock();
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
      await sendSyntheticSystemLock();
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
              MethodCall('sourceInvalidated', {'selection': core.expectedSource, 'preserveTransfer': true}),
            ),
            (_) {},
          );
      await tester.pump();
      core.saveCompletion!.completeError(PlatformException(code: 'core_4'));
      await tester.pumpAndSettle();
      expect(core.saves, 1);
      expect(core.savedPublications, 0);
      expect(core.opens, 1);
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
      await sendSyntheticSystemLock();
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
    'saved cleanup failure clears the password and allows retry without discarding',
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
      expect(input.text, isEmpty);
      core.failSavedCleanup = false;
      await tester.enterText(find.byKey(const Key('password')), 'synthetic-latest');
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
    await lockedRecovery(tester, core, expectPrompt: false, settle: false);
    await tester.tap(find.byKey(const Key('unlock')));
    await tester.pump();
    expect(core.savedCleanupCalls, 1);
    await sendSyntheticSystemLock();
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
      await lockedRecovery(tester, core, expectPrompt: false, settle: false);
      await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .handlePlatformMessage(
            coreChannel.name,
            const StandardMethodCodec().encodeMethodCall(
              MethodCall('sourceInvalidated', {'selection': core.expectedSource, 'preserveTransfer': true}),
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
  testWidgets('locked conflict reports the preserved recovery without authenticating', (
    tester,
  ) async {
    final core = SyntheticCore()..recoveryDisposition = 3;
    await lockedRecovery(tester, core);
    expect(find.text('退出应用'), findsNothing);
    expect(
      core.unlocks + core.discards,
      0,
    );
    expect(
      find.descendant(
          of: find.byKey(const Key('locked-vault-menu')),
          matching: find.text('synthetic'),
        ),
      findsOneWidget,
    );
  });
  testWidgets(
    'lock clears the initial recovery conflict without discarding or authenticating',
    (tester) async {
      final core = SyntheticCore()..recoveryDisposition = 3;
      await lockedRecovery(tester, core);
      await sendSyntheticSystemLock();
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect(core.discards, 0);
    },
  );
  testWidgets('lock refreshes a staged encrypted draft before re-unlock', (
    tester,
  ) async {
    final core = SyntheticCore();
    await prepare(tester, core);
    core.recoveryDisposition = 1;
    await sendSyntheticSystemLock();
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
      expect(find.byTooltip('隐藏（显示后 30 秒自动隐藏）'), findsNothing);
      await tester.tap(find.byTooltip('查看').first);
      await tester.pumpAndSettle();
      expect(find.byTooltip('隐藏（显示后 30 秒自动隐藏）'), findsOneWidget);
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
    for (final section in [KDetailHeader, KEntryMetadata]) {
      expect(
        find.descendant(of: find.byType(section), matching: find.text('Work')),
        findsOneWidget,
      );
    }
  });
  testWidgets('inspector labels an unnamed KDBX root as the vault root', (
    tester,
  ) async {
    final core = SyntheticCore()..entryGroupId = 'root';
    core.groupItems.first['name'] = '';
    core.groupItems.first['path'] = '';
    await prepare(tester, core);
    for (final section in [KDetailHeader, KEntryMetadata]) {
      expect(
        find.descendant(of: find.byType(section), matching: find.text('密码库根目录')),
        findsOneWidget,
      );
    }
  });
  Future<void> conflict(WidgetTester tester, SyntheticCore core) async {
    await prepare(tester, core);
    await stageGroup(tester, core);
    core.conflictSave = true;
    await switchVault(tester);
    await tester.pumpAndSettle();
    expect(find.byType(SaveConflictDialog), findsOneWidget);
  }

  testWidgets('save conflict requests exit without another write or discard', (
    tester,
  ) async {
    final core = ConflictExitCore();
    await conflict(tester, core);
    final dialog = find.byType(SaveConflictDialog);
    expect(find.descendant(of: dialog, matching: find.text('退出应用')), findsOneWidget);
    await tester.tap(find.text('退出应用'));
    await tester.pumpAndSettle();
    expect(core.quitRequests, 1);
    final approved = requestWindowCloseFromNative(core, conflictExit: true);
    await tester.pumpAndSettle();
    expect(await approved, isTrue);
    final repeated = requestWindowCloseFromNative(core, conflictExit: true);
    await tester.pumpAndSettle();
    expect(await repeated, isFalse);
    core.quitReply.complete(true);
    await tester.pumpAndSettle();
    expect(core.saves, 1);
    expect(core.dirty, isTrue);
    expect(core.discards + core.reloads, 0);
  });

  testWidgets('locking a conflict dialog cannot later reload or copy', (
    tester,
  ) async {
    final core = SyntheticCore();
    await conflict(tester, core);
    await sendSyntheticSystemLock();
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(core.discards + core.reloads, 0);
    expect(find.text('Synthetic title'), findsNothing);
  });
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
    await openEntryAction(tester, '移动到…');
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
  testWidgets('entry move save conflict opens recovery without replaying the move', (
    tester,
  ) async {
    final core = SyntheticCore()..conflictSave = true;
    core.groupItems.add({
      'id': 'destination',
      'parent': 'root',
      'name': 'Synthetic destination',
      'depth': 1,
      'entries': 0,
    });
    await prepare(tester, core);
    await openEntryAction(tester, '移动到…');
    await tester.tap(find.byKey(const ValueKey('move-target-destination')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('apply-move')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('apply-move')), findsNothing);
    expect(find.byType(SaveConflictDialog), findsOneWidget);
    expect(core.lastMutation, {
      'kind': 'move_entry',
      'id': 'synthetic-id',
      'group': 'destination',
    });
    expect(core.mutations, 1);
    expect(core.saves, 1);
    expect(core.dirty, isTrue);
  });
  testWidgets('entry move closes a chooser for an outdated revision', (
    tester,
  ) async {
    final core = SyntheticCore();
    await prepare(tester, core);
    await openEntryAction(tester, '移动到…');
    await tester.tap(find.byKey(const ValueKey('move-target-root')));
    await tester.pumpAndSettle();
    core.historyRevision++;
    await tester.tap(find.byKey(const Key('apply-move')));
    await tester.pumpAndSettle();
    expect(core.mutations, 0);
    expect(core.saves, 0);
    expect(find.byKey(const Key('apply-move')), findsNothing);

    await openEntryAction(tester, '移动到…');
    expect(find.byKey(const ValueKey('move-target-root')), findsOneWidget);
  });
  testWidgets('failed move keeps its selected destination and permits retry', (
    tester,
  ) async {
    final core = SyntheticCore()..failMutation = true;
    await prepare(tester, core);
    await openEntryAction(tester, '移动到…');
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
  testWidgets('move keeps its destination after an ordinary write conflict', (
    tester,
  ) async {
    final core = SyntheticCore()..forcedMutationError = 'core_10';
    await prepare(tester, core);
    await openEntryAction(tester, '移动到…');
    await tester.tap(find.byKey(const ValueKey('move-target-root')));
    await tester.pumpAndSettle();
    final apply = find.byKey(const Key('apply-move'));
    await tester.tap(apply);
    await tester.pumpAndSettle();
    expect(apply, findsOneWidget);
    expect(core.saves, 0);

    core.forcedMutationError = null;
    await tester.tap(apply);
    await tester.pumpAndSettle();
    expect(apply, findsNothing);
    expect(core.mutations, 2);
    expect(core.saves, 1);
  });
  testWidgets('lock dismisses the movement chooser and rejects a late result', (
    tester,
  ) async {
    final core = SyntheticCore()..mutationCompletion = Completer<Object?>();
    await prepare(tester, core);
    await openEntryAction(tester, '移动到…');
    await tester.tap(find.byKey(const ValueKey('move-target-root')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('apply-move')));
    await tester.pump();
    await sendSyntheticSystemLock();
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
    'the direct move command forwards an explicit root destination',
    (tester) async {
      final core = SyntheticCore();
      core.groupItems.addAll([
        {'id': 'parent', 'parent': 'root', 'name': 'Parent', 'depth': 1, 'entries': 0},
        {'id': 'moving', 'parent': 'parent', 'name': 'Moving', 'depth': 2, 'entries': 0},
      ]);
      await prepare(tester, core);
      final surface = tester.widget<VaultSessionSurface>(
        find.byType(VaultSessionSurface),
      );
      final result = surface.commands.invokeArgument(
        groupOperationCommand,
        const GroupOperationRequest(
          'moving',
          GroupOperation.move,
          destination: 'root',
          revision: 0,
        ),
      );
      await tester.pumpAndSettle();
      await result;
      expect(core.lastMutation, {
        'kind': 'move_group',
        'id': 'moving',
        'parent': 'root',
      });
      expect(core.saves, 1);
    },
  );

  testWidgets('direct group move forwards the revision of the dragged row', (
    tester,
  ) async {
    final core = SyntheticCore();
    core.groupItems.addAll([
      {'id': 'parent', 'parent': 'root', 'name': 'Parent', 'depth': 1, 'entries': 0},
      {'id': 'moving', 'parent': 'parent', 'name': 'Moving', 'depth': 2, 'entries': 0},
    ]);
    await prepare(tester, core);
    final surface = tester.widget<VaultSessionSurface>(
      find.byType(VaultSessionSurface),
    );
    core.historyRevision++;
    final result = surface.commands.invokeArgument(
      groupOperationCommand,
      const GroupOperationRequest(
        'moving',
        GroupOperation.move,
        destination: 'root',
        revision: 0,
      ),
    );
    await tester.pumpAndSettle();
    await result;
    expect(core.mutations, 0);
    expect(core.saves, 0);
  });

  testWidgets(
    'trash and restore each directly save once',
    (tester) async {
      final core = SyntheticCore();
      await prepare(tester, core);
      await tester.tap(find.byKey(const Key('entry-more-actions')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('移入回收站'));
      await tester.pumpAndSettle();
      expect(core.lastMutation, {'kind': 'trash_entry', 'id': 'synthetic-id'});
      expect(find.text('Synthetic title').hitTestable(), findsNothing);
      await tester.tap(find.byKey(const ValueKey('group-bin')));
      await tester.pumpAndSettle();
      expect(
        tester.widget<IconButton>(find.byKey(const Key('new-group'))).onPressed,
        isNull,
      );
      await tester.tap(find.text('Synthetic title'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('恢复'));
      await tester.pumpAndSettle();
      expect(core.lastMutation, {
        'kind': 'restore_entry',
        'id': 'synthetic-id',
      });
      expect(find.text('Synthetic title').hitTestable(), findsNothing);
      expect(core.saves, 2);
    },
  );
  testWidgets('missing recycle origin requires an explicit destination', (tester) async {
    final core = SyntheticCore()
      ..entryRecycled = true
      ..recycleOriginAvailable = false
      ..groupItems.add({
        'id': 'bin',
        'parent': 'root',
        'name': '回收站',
        'depth': 1,
        'entries': 1,
        'recycle_bin': true,
        'recycled': true,
      });
    await prepare(tester, core);
    expect(find.text('不可用'), findsOneWidget);
    await tester.tap(find.text('恢复'));
    await tester.pumpAndSettle();
    final apply = find.byKey(const Key('workspace-group-apply'));
    expect(find.text('选择恢复位置'), findsOneWidget);
    expect(tester.widget<KPrimaryAction>(apply).onPressed, isNull);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(core.mutations, 0);
    await tester.tap(find.text('恢复'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('workspace-group-root')));
    await tester.pumpAndSettle();
    await tester.tap(apply);
    await tester.pumpAndSettle();
    expect(core.lastMutation, {
      'kind': 'restore_entry',
      'id': 'synthetic-id',
      'destination': 'root',
    });
    expect(core.saves, 1);
  });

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
  testWidgets('recycle notice only offers undo for its own saved revision', (
    tester,
  ) async {
    final core = SyntheticCore()..recycleUndoRevisionOffset = 1;
    await prepare(tester, core);
    await openEntryAction(tester, '移入回收站');
    await tester.pumpAndSettle();
    expect(core.entryRecycled, isTrue);
    expect(core.saves, 1);
    expect(find.text('已将「Synthetic title」移入回收站'), findsOneWidget);
    expect(find.text('撤销'), findsNothing);
  });
  testWidgets('failed recycle action keeps the entry and allows retry', (
    tester,
  ) async {
    final core = SyntheticCore()..failMutation = true;
    await prepare(tester, core);
    await openEntryAction(tester, '移入回收站');
    await tester.pumpAndSettle();
    expect(core.entryRecycled, isFalse);
    expect(core.saves, 0);
    expect(find.text('Synthetic title'), findsWidgets);
    core.failMutation = false;
    await openEntryAction(tester, '移入回收站');
    await tester.pumpAndSettle();
    expect(core.mutations, 2);
    expect(core.entryRecycled, isTrue);
  });
  testWidgets('recycle planning refuses a stale displayed entry or bin', (
    tester,
  ) async {
    final core = SyntheticCore()
      ..entryRecycled = true
      ..groupItems.add({
        'id': 'bin',
        'parent': 'root',
        'name': '回收站',
        'depth': 1,
        'entries': 1,
        'recycle_bin': true,
        'recycled': true,
      });
    await prepare(tester, core);
    core.historyRevision++;
    await openEntryAction(tester, '永久删除…');
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('confirm-recycle')), findsNothing);
    expect(core.entryDeleted, isFalse);

    final clearBin = find.byKey(const Key('empty-recycle-bin'));
    await tester.tap(clearBin);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('confirm-recycle')), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    core.historyRevision++;
    await tester.tap(clearBin);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('confirm-recycle')), findsNothing);
    expect(core.mutations, 0);
    expect(core.saves, 0);
  });
  testWidgets('recycle save retry persists the accepted revision without replay', (
    tester,
  ) async {
    final core = SyntheticCore()..failSave = true;
    final saveStart = syntheticRustApi.safeSaveExpectedRevisions.length;
    await prepare(tester, core);
    await openEntryAction(tester, '移入回收站');
    await tester.pumpAndSettle();
    expect(core.entryRecycled, isTrue);
    expect(core.mutations, 1);
    expect(core.saves, 1);
    final accepted = BigInt.from(core.historyRevision);

    core.failSave = false;
    await tester.tap(find.byKey(const Key('confirm-recycle')));
    await tester.pumpAndSettle();
    expect(core.mutations, 1);
    expect(core.saves, 2);
    expect(core.dirty, isFalse);
    expect(syntheticRustApi.safeSaveExpectedRevisions.sublist(saveStart), [
      accepted,
      accepted,
    ]);
  });
  testWidgets('lock rejects a late recycle result', (
    tester,
  ) async {
    final core = SyntheticCore()..mutationCompletion = Completer<Object?>();
    await prepare(tester, core);
    await openEntryAction(tester, '移入回收站');
    expect(core.mutations, 1);
    await sendSyntheticSystemLock();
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
      await chooseNewEntryTemplate(tester);
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('workspace-Title')),
        'Synthetic generated entry',
      );
      await openGenerator(tester);
      expect(core.generations, 1);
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
      await tester.pump();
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
      await tester.pump();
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
      await chooseNewEntryTemplate(tester);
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
      await tester.pump();
      expect(find.byKey(const Key('generated-preview')), findsNothing);
      await tester.pump(const Duration(milliseconds: 250));
      await tester.pumpAndSettle();
      expect(core.generationOptions!['mode'], 'random');
      expect(find.byKey(const Key('generated-preview')), findsOneWidget);
      await tester.tap(find.text('易记密码短语'));
      await tester.pump(const Duration(milliseconds: 250));
      await tester.pumpAndSettle();
      expect(core.generationOptions!['mode'], 'phrase');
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
      await chooseNewEntryTemplate(tester);
      await tester.pumpAndSettle();
      await openGenerator(tester);
      for (final label in ['大写字母', '小写字母', '数字', '符号']) {
        await tester.ensureVisible(find.widgetWithText(KCheckRow, label));
        await tester.tap(find.widgetWithText(KCheckRow, label));
        await tester.pumpAndSettle();
      }
      expect(
        tester
            .widget<TextButton>(find.byKey(const Key('generate-password')))
            .onPressed,
        isNull,
      );
      await tester.tap(find.widgetWithText(KCheckRow, '数字'));
      final slider = tester.widget<KSlider>(
        find.byKey(const Key('generator-length')),
      );
      slider.onChanged!(32);
      slider.onChangeEnd!(32);
      await tester.pumpAndSettle();
      final disclosure = find.text('字符排除');
      await tester.ensureVisible(disclosure);
      await tester.tap(disclosure);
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
    await chooseNewEntryTemplate(tester);
    await tester.pumpAndSettle();
    await openGenerator(tester);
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
    final cancel = find.byKey(const Key('cancel-generated-password'));
    await tester.ensureVisible(cancel);
    await tester.tap(cancel);
    await tester.pumpAndSettle();
    handle.dispose();
  });
  testWidgets(
    'generator failure leaves current password intact and permits retry',
    (tester) async {
      final core = SyntheticCore()..failGeneration = true;
      await prepare(tester, core);
      await chooseNewEntryTemplate(tester);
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
      await chooseNewEntryTemplate(tester);
      await tester.pumpAndSettle();
      await openGenerator(tester);
      final disclosure = find.text('字符排除');
      await tester.ensureVisible(disclosure);
      await tester.tap(disclosure);
      await tester.pumpAndSettle();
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
      expect(core.generations, 1);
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
    await chooseNewEntryTemplate(tester);
    await tester.pumpAndSettle();
    await openGenerator(tester);
    final disclosure = find.text('字符排除');
      await tester.ensureVisible(disclosure);
      await tester.tap(disclosure);
      await tester.pumpAndSettle();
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
    await chooseNewEntryTemplate(tester);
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
    await chooseNewEntryTemplate(tester);
    await tester.pumpAndSettle();
    await openGenerator(tester);
    core.generationCompletion = Completer<Object?>();
    await tester.ensureVisible(find.byKey(const Key('generate-password')));
    await tester.tap(find.byKey(const Key('generate-password')));
    await tester.pump();
    await sendSyntheticSystemLock();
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
  testWidgets('generator fits a narrow window and stays above the keyboard', (
    tester,
  ) async {
    final core = SyntheticCore();
    await prepare(tester, core);
    await chooseNewEntryTemplate(tester);
    await tester.pumpAndSettle();
    tester.view.physicalSize = const Size(320, 640);
    await tester.pumpAndSettle();
    await openGenerator(tester);
    final popover = tester.getRect(find.byKey(const Key('generator-popover')));
    expect(popover.left, greaterThanOrEqualTo(0));
    expect(popover.right, lessThanOrEqualTo(320));
    tester.view.viewInsets = const FakeViewPadding(bottom: 300);
    addTearDown(tester.view.resetViewInsets);
    await tester.pumpAndSettle();
    final withKeyboard = tester.getRect(
      find.byKey(const Key('generator-popover')),
    );
    expect(withKeyboard.top, greaterThanOrEqualTo(0));
    expect(withKeyboard.bottom, lessThanOrEqualTo(340));
    expect(core.generations, 1);
    expect(find.byKey(const Key('generated-preview')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
  testWidgets('escape closes generator before leaving the edit workspace', (
    tester,
  ) async {
    final core = SyntheticCore();
    await prepare(tester, core);
    await chooseNewEntryTemplate(tester);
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
    'opening another vault opens the normal locked vault without credentials',
    (tester) async {
      final core = SyntheticCore();
      await prepare(tester, core);
      await switchVault(tester);
      await tester.pumpAndSettle();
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
  testWidgets('opening another vault stops automatically when pending save fails', (
    tester,
  ) async {
    final core = SyntheticCore();
    await prepare(tester, core);
    await stageGroup(tester, core);
    core.failSave = true;
    await switchVault(tester);
    await tester.pumpAndSettle();
    expect(find.text('保存对密码库的修改？'), findsNothing);
    expect(find.text('无法保存密码库，请检查空间与权限后重试'), findsOneWidget);
    expect(core.saves, 1);
    expect(core.dirty, isTrue);
    expect(core.opens, 1);
  });
  testWidgets(
    'command F focuses global search and selects its existing query',
    (tester) async {
      final core = SyntheticCore();
      await prepare(tester, core);
      await tester.enterText(find.byKey(const Key('filter')), 'Synthetic');
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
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
      await openEntryAction(tester, '附件…');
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
    await openEntryAction(tester, '附件…');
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
      tester.view.physicalSize = const Size(360, 640);
      await tester.pumpAndSettle();
      await openEntryAction(tester, '附件…');
      await tester.tap(find.byKey(const Key('add-attachment')));
      await tester.pumpAndSettle();
      expect(core.dirty, isFalse);
      expect(core.attachmentItems.length, 1);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets('readonly attachment view allows export but not mutations', (
    tester,
  ) async {
    final core = SyntheticCore()..readOnly = true;
    await prepare(tester, core);
    await openEntryAction(tester, '附件…');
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
      await openEntryAction(tester, '附件…');
      await tester.tap(find.byKey(const Key('add-attachment')));
      await tester.pump();
      await sendSyntheticSystemLock();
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
      await sendSyntheticSystemLock();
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
      await sendSyntheticSystemLock();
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
          expect(find.byKey(const Key('unlock')), findsNothing);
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
    'history keeps protected values masked until requested and close clears fields',
    (tester) async {
      final core = SyntheticCore();
      await prepare(tester, core);
      await openEntryAction(tester, '历史记录…');
      expect(core.historyReads, 0);
      await tester.tap(find.byKey(const ValueKey('history-0')));
      await tester.pumpAndSettle();
      expect(core.historyReads, 1);
      await tester.tap(find.byKey(const ValueKey('history-field-1')));
      await tester.pumpAndSettle();
      final field = tester.widget<TextField>(find.byType(TextField).last);
      expect(field.controller!.text.isNotEmpty, isTrue);
      expect(field.readOnly, isTrue);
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
    tester.view.physicalSize = const Size(360, 640);
    await tester.pumpAndSettle();
    await openEntryAction(tester, '历史记录…');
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
      await openEntryAction(tester, '历史记录…');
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
      expect(find.text('synthetic late protected value'), findsNothing);
      expect(find.text('Historical title'), findsOneWidget);
      expect(core.mutations, 0);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'locking wipes a visible history field and rejects its late replacement',
    (tester) async {
      final core = SyntheticCore();
      await prepare(tester, core);
      await openEntryAction(tester, '历史记录…');
      await tester.tap(find.byKey(const ValueKey('history-0')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('history-field-1')));
      await tester.pumpAndSettle();
      final controller = tester
          .widget<TextField>(find.byType(TextField).last)
          .controller!;
      expect(controller.text.isNotEmpty, isTrue);
      await sendSyntheticSystemLock();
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
      await openEntryAction(tester, '历史记录…');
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
  testWidgets('opening an entry draft does not renew a stale write grant', (tester) async {
    final core = SyntheticCore();
    await prepare(tester, core);
    final priorAuthorizations = core.authorizations;
    // The UI still shows the editable state it observed on unlock.
    core.authorized = false;
    await startEdit(tester);
    expect(core.authorizations, priorAuthorizations);
    expect(core.saves, 0);

    await apply(tester);
    expect(core.authorizations, priorAuthorizations + 1);
    expect(core.fieldEdits, 1);
    expect(core.saves, 1);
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
    expect(find.text('字段'), findsOneWidget);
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
    await tester.pump();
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
    await tester.pump();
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
    await tester.pump();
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
      await tester.pump();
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
    await tester.pump();
    await tester.tap(find.byKey(const Key('workspace-save')));
    await tester.pumpAndSettle();
    expect(find.byType(SaveConflictDialog), findsOneWidget);
    expect(core.dirty, isTrue);
    expect(core.fieldEdits, 1);
    expect(core.editedGroup, 'work');
    expect(find.byKey(const Key('workspace-save')), findsNothing);
    expect(core.reportedInterface!['documentEdited'], isTrue);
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
    await tester.pump();
    await tester.tap(find.byKey(const Key('workspace-save')));
    await tester.pump();
    expect(core.fieldEdits, 1);
    await sendSyntheticSystemLock();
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
    await tester.pump();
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
    await chooseNewEntryTemplate(tester);
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('workspace-Title')),
      'Synthetic TOTP entry',
    );
    await submitTotpSetup(tester, syntheticTotpUri);
    await tester.pump();
    await tester.tap(find.byKey(const Key('workspace-save')));
    await tester.pumpAndSettle();
    final fields = core.lastMutation!['fields'] as List;
    final otp = fields.firstWhere((field) => field['name'] == 'otp');
    expect(otp['protected'], isTrue);
    expect(otp['value'], startsWith('otpauth://totp/'));
    expect(core.saves, 1);
    await tester.pumpWidget(const SizedBox.shrink());
  });
  testWidgets('save submits the snapshot captured before asynchronous write completion', (
    tester,
  ) async {
    final core = SyntheticCore();
    await prepare(tester, core);
    await chooseNewEntryTemplate(tester);
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('workspace-Title')),
      'Submitted title',
    );
    final title = tester
        .widget<TextField>(find.byKey(const Key('workspace-Title')))
        .controller!;
    await submitTotpSetup(tester, syntheticTotpUri);
    core.saveCompletion = Completer<Object?>();
    await tester.pump();
    await tester.tap(find.byKey(const Key('workspace-save')));
    await tester.pump();
    expect(core.saves, 1);
    // Simulate a late input update while the submitted write is pending.
    title.text = 'Late title';
    core.saveCompletion!.complete(null);
    await tester.pumpAndSettle();
    final fields = core.lastMutation!['fields'] as List;
    expect(
      fields.firstWhere((field) => field['name'] == 'Title')['value'],
      'Submitted title',
    );
    expect(fields.firstWhere((field) => field['name'] == 'otp')['value'], syntheticTotpUri);
    expect(core.saves, 1);
    await tester.pumpWidget(const SizedBox.shrink());
  });
  testWidgets('invalid TOTP URI stays in setup and leaves the draft intact', (
    tester,
  ) async {
    final core = SyntheticCore();
    await prepare(tester, core);
    await chooseNewEntryTemplate(tester);
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('workspace-Title')),
      'Synthetic TOTP invalid',
    );
    final title = tester.widget<TextField>(find.byKey(const Key('workspace-Title'))).controller!;
    await submitTotpSetup(tester, 'otpauth://hotp/Synthetic?secret=INVALID');
    expect(find.text('无法识别此密钥或地址，请检查后重试。'), findsOneWidget);
    expect(core.mutations, 0);
    expect(core.saves, 0);
    await tester.tap(find.text('取消').last);
    await tester.pumpAndSettle();
    expect(title.text, 'Synthetic TOTP invalid');
    expect(find.byKey(const Key('workspace-otp')), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });
  testWidgets('wide entry header separates edit, favorite and more on one row', (
    tester,
  ) async {
    await prepare(tester, SyntheticCore());
    tester.view.physicalSize = const Size(1512, 900);
    await tester.pumpAndSettle();

    final edit = tester.getRect(find.byKey(const Key('edit-entry-workspace')));
    final favorite = tester.getRect(find.byKey(const Key('favorite-entry')));
    final more = tester.getRect(find.byKey(const Key('entry-more-actions')));
    expect(edit.center.dy, closeTo(favorite.center.dy, 1));
    expect(favorite.center.dy, closeTo(more.center.dy, 1));
    expect(favorite.left - edit.right, greaterThanOrEqualTo(6));
    expect(more.left - favorite.right, greaterThanOrEqualTo(6));
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('reading and editing share the same entry layout anchors', (tester) async {
    await prepare(tester, SyntheticCore());
    final anchors = [KDetailHeader, KEntryFields, KEntryMetadata];
    final reading = [for (final anchor in anchors) tester.getTopLeft(find.byType(anchor))];
    await tester.tap(find.byKey(const Key('edit-entry-workspace')));
    await tester.pumpAndSettle();
    for (var i = 0; i < anchors.length; i++) {
      final editing = tester.getTopLeft(find.byType(anchors[i]));
      expect(editing.dx, closeTo(reading[i].dx, 1));
      expect(editing.dy, closeTo(reading[i].dy, 2));
    }
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('editing uses existing vault tags without writing until save', (tester) async {
    final core = SyntheticCore()..tagCatalog = ['Shared work', 'Personal'];
    await prepare(tester, core);
    await tester.tap(find.byKey(const Key('edit-entry-workspace')));
    await tester.pumpAndSettle();
    await revealWorkspaceControl(tester, const Key('workspace-tags'));
    await tester.tap(find.byKey(const Key('workspace-tags')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('workspace-tag-input')), 'shared');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Shared work'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('workspace-tags-apply')));
    await tester.pumpAndSettle();
    expect(core.saves, 0);
    await tester.pump();
    await tester.tap(find.byKey(const Key('workspace-save')));
    await tester.pumpAndSettle();
    expect(jsonDecode(core.editedTags!) as List, ['Shared work']);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('add field menu restores a missing standard field', (tester) async {
    final core = SyntheticCore();
    await prepare(tester, core);
    await tester.tap(find.byKey(const Key('edit-entry-workspace')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('workspace-URL')), findsNothing);
    await tester.tap(find.byKey(const Key('workspace-add-field')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('网址'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('workspace-URL')), 'https://example.invalid');
    await tester.pump();
    await tester.tap(find.byKey(const Key('workspace-save')));
    await tester.pumpAndSettle();
    final edits = jsonDecode(core.editedFields!) as List;
    expect(edits.single['name'], 'URL');
    expect(core.saves, 1);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('new card template uses the Rust field defaults', (tester) async {
    final core = SyntheticCore();
    await prepare(tester, core);
    await chooseNewEntryTemplate(tester, template: 'bankCard');
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('workspace-持卡人')), findsOneWidget);
    expect(find.byKey(const Key('workspace-UserName')), findsNothing);
    await tester.enterText(find.byKey(const Key('workspace-Title')), 'Synthetic card');
    await tester.pump();
    await tester.tap(find.byKey(const Key('workspace-save')));
    await tester.pumpAndSettle();
    expect((core.lastMutation!['fields'] as List).any((field) =>
      field['name'] == 'Keeplune.Type' && field['value'] == 'bankCard'), isTrue);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('TOTP replacement can be cancelled or saved through the existing draft', (tester) async {
    final core = SyntheticCore()..totpField = true;
    await prepare(tester, core);
    await tester.tap(find.byKey(const Key('edit-entry-workspace')));
    await tester.pumpAndSettle();
    await revealWorkspaceControl(tester, const Key('workspace-add-totp'));
    await tester.tap(find.byKey(const Key('workspace-add-totp')));
    await tester.pumpAndSettle();
    final picker = find.ancestor(
      of: find.byKey(const Key('totp-setup-input')), matching: find.byType(AlertDialog)).first;
    await tester.tap(find.descendant(of: picker, matching: find.text('取消')));
    await tester.pumpAndSettle();
    expect(find.text('更换'), findsOneWidget);
    expect(tester.widget<KButton>(find.byKey(const Key('workspace-save'))).onPressed, isNull);
    expect(core.saves, 0);

    await tester.tap(find.byKey(const Key('workspace-add-totp')));
    await tester.pumpAndSettle();
    const replacement = 'otpauth://totp/Replacement?secret=JBSWY3DPEHPK3PXP';
    await tester.enterText(find.byKey(const Key('totp-setup-input')), replacement);
    await tester.pumpAndSettle();
    await tester.tap(find.descendant(of: picker, matching: find.text('更换')));
    await tester.pumpAndSettle();
    expect(core.saves, 0);
    await tester.pump();
    await tester.tap(find.byKey(const Key('workspace-save')));
    await tester.pumpAndSettle();
    final edits = jsonDecode(core.editedFields!) as List;
    expect(edits.single['name'], 'otp');
    expect(edits.single['value'], replacement);
    expect(edits.single['protected'], isNull); // Preserve the existing protected flag.
    expect(core.saves, 1);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('workspace edits tags only in one edit and one save', (
    tester,
  ) async {
    final core = SyntheticCore()..entryTags = ['legacy'];
    await prepare(tester, core);
    await tester.tap(find.byKey(const Key('edit-entry-workspace')));
    await tester.pumpAndSettle();
    await revealWorkspaceControl(tester, const Key('workspace-tags'));
    await tester.tap(find.byKey(const Key('workspace-tags')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('workspace-tag-legacy')), findsOneWidget);
    tester
         .widget<Chip>(find.byKey(const Key('workspace-tag-legacy')))
        .onDeleted!();
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('workspace-tag-input')),
      '合成标签',
    );
    await tester.pump();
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
    await chooseNewEntryTemplate(tester);
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('workspace-Title')),
      'Synthetic tagged entry',
    );
    await revealWorkspaceControl(tester, const Key('workspace-tags'));
    await tester.tap(find.byKey(const Key('workspace-tags')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('workspace-tag-input')),
      'new-entry-tag',
    );
    await tester.pump();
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
    await revealWorkspaceControl(tester, const Key('workspace-tags'));
    await tester.tap(find.byKey(const Key('workspace-tags')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('workspace-tag-input')),
      'invalid;tag',
    );
    await tester.pump();
    await tester.tap(find.byKey(const Key('workspace-add-tag')));
    await tester.pumpAndSettle();
    expect(find.text('标签不能包含分号或控制字符'), findsOneWidget);
    await tester.enterText(
      find.byKey(const Key('workspace-tag-input')),
      'undo-tag',
    );
    await tester.pump();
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
  testWidgets('workspace adds a protected custom field in the same edit', (
    tester,
  ) async {
    final core = SyntheticCore();
    await prepare(tester, core);
    await tester.tap(find.byKey(const Key('edit-entry-workspace')));
    await tester.pumpAndSettle();
    await openCustomFieldForm(tester);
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
    await tester.scrollUntilVisible(
      find.byKey(const Key('workspace-Title')).hitTestable(),
      -96,
      scrollable: workspaceScrollable(),
    );
    await tester.enterText(
      find.byKey(const Key('workspace-Title')),
      'Synthetic revised with custom',
    );
    await tester.pump();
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
    expect(find.text('未命名条目'), findsWidgets);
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
    expect(find.byKey(const Key('workspace-remove-Title')), findsNothing);
    await revealWorkspaceControl(tester, const Key('workspace-remove-Password'));
    await tester.tap(find.byKey(const Key('workspace-remove-Password')));
    await tester.pumpAndSettle();
    await revealWorkspaceControl(tester, const Key('workspace-restore-Password'));
    expect(find.byKey(const Key('workspace-restore-Password')), findsOneWidget);
    await tester.scrollUntilVisible(
      find.byKey(const Key('workspace-undo')).hitTestable(), -96, scrollable: workspaceScrollable());
    await tester.tap(find.byKey(const Key('workspace-undo')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('workspace-Password')), findsOneWidget);
    await tester.tap(find.byKey(const Key('workspace-redo')));
    await tester.pumpAndSettle();
    await revealWorkspaceControl(tester, const Key('workspace-restore-Password'));
    expect(find.byKey(const Key('workspace-restore-Password')), findsOneWidget);
    await tester.pump();
    await tester.tap(find.byKey(const Key('workspace-save')));
    await tester.pumpAndSettle();
    expect((jsonDecode(core.editedFields!) as List).single, {
      'name': 'Password',
      'value': '',
      'protected': null,
      'remove': true,
    });
    expect(core.saves, 1);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'new template keeps its title while allowing optional fields to be removed before creation',
    (tester) async {
      final core = SyntheticCore();
      await prepare(tester, core);
      await chooseNewEntryTemplate(tester);
      await tester.pumpAndSettle();
      FocusManager.instance.primaryFocus?.unfocus();
      expect(find.byKey(const Key('workspace-remove-Title')), findsNothing);
      await tester.enterText(find.byKey(const Key('workspace-Title')), 'Required title');
      for (final name in ['UserName', 'Password', 'URL', 'Notes']) {
        await revealWorkspaceControl(tester, Key('workspace-remove-$name'));
        await tester.tap(find.byKey(Key('workspace-remove-$name')));
        await tester.pumpAndSettle();
      }
      await tester.pump();
      await tester.tap(find.byKey(const Key('workspace-save')));
      await tester.pumpAndSettle();
      expect(core.lastMutation!['fields'], [
        {'name': 'Title', 'value': 'Required title', 'protected': null},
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
    await tester.enterText(
      find.byKey(const Key('workspace-Title')),
      'Synthetic revised without custom',
    );
    await revealWorkspaceControl(tester, const Key('workspace-remove-Synthetic custom'));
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
    await tester.tap(
      find.byKey(const Key('workspace-remove-Synthetic custom')),
    );
    await tester.pumpAndSettle();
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
    await tester.pump();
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
    await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyS);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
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
    await tester.pump();
    await tester.tap(find.byKey(const Key('workspace-save')));
    await tester.pumpAndSettle();
    expect(core.saves, 1);
    expect(core.dirty, isTrue);
    expect(find.textContaining('尚未写入密码库'), findsOneWidget);
    core.failSave = false;
    await tester.pump();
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
    await tester.pump();
    await tester.tap(find.byKey(const Key('workspace-save')));
    await tester.pumpAndSettle();
    expect(find.byType(SaveConflictDialog), findsOneWidget);
    expect(core.dirty, isTrue);
    expect(core.fieldEdits, 1);
    expect(core.reportedInterface!['documentEdited'], isTrue);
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
    await tester.pump();
    await tester.tap(find.byKey(const Key('workspace-save')));
    await tester.pump();
    expect(core.saves, 1);
    await sendSyntheticSystemLock();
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
    await tester.pump();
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
    expect(core.reportedInterface!['documentEdited'], isTrue);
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
    await switchVault(tester);
    await tester.pumpAndSettle();
    expect(find.text('保存对密码库的修改？'), findsNothing);
    expect(find.text('无法保存密码库，请检查空间与权限后重试'), findsOneWidget);
    expect(core.opens, 1);
    expect(core.saves, 2);
    expect(core.dirty, isTrue);
    expect(core.discards + core.discardPreparations, 0);
    core.failSave = false;
    await switchVault(tester);
    await tester.pumpAndSettle();
    expect(core.opens, 2);
    expect(core.saves, 3);
    expect(core.dirty, isFalse);
  });
  testWidgets('automatic leave-save needs no discard observation', (
    tester,
  ) async {
    final core = SyntheticCore();
    await prepare(tester, core);
    await stageGroup(tester, core);
    await switchVault(tester);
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
    final core = SyntheticCore();
    await prepare(tester, core);
    await stageGroup(tester, core);
    core.failSave = true;
    await switchVault(tester);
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
      await switchVault(tester);
      await tester.pumpAndSettle();
      expect(find.text('Synthetic title'), findsWidgets);
      expect(detail, findsOneWidget);
      expect(detail.hitTestable(), findsNothing);
      await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .handlePlatformMessage(
            coreChannel.name,
            const StandardMethodCodec().encodeMethodCall(
              MethodCall('sourceInvalidated', {'selection': core.expectedSource, 'preserveTransfer': true}),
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
      expect(find.text('second-synthetic'), findsWidgets);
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
    await switchVault(tester);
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
      await tester.pump();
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
    await tester.pump();
    await tester.tap(find.byKey(const Key('workspace-save')));
    await tester.pump();
    await sendSyntheticSystemLock();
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
    await chooseNewEntryTemplate(tester);
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('workspace-Title')),
      'Synthetic created',
    );
    await tester.enterText(
      find.byKey(const Key('workspace-Password')),
      'synthetic-new-secret',
    );
    await tester.pump();
    await tester.tap(find.byKey(const Key('workspace-save')));
    await tester.pumpAndSettle();
    expect(core.mutations, 1);
    expect(core.saves, 1);
    expect(find.widgetWithText(EntryDetailHeader, 'Synthetic created'), findsOneWidget);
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
    await chooseNewEntryTemplate(tester);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('workspace-group')));
    await tester.pumpAndSettle();
    expect(find.text('密码库根目录 › Work'), findsOneWidget);
    await tester.tap(find.byKey(const Key('workspace-group-work')));
    await tester.tap(find.byKey(const Key('workspace-group-apply')));
    await tester.pumpAndSettle();
    expect(find.descendant(of: find.byKey(const Key('workspace-group')), matching: find.text('Work')), findsOneWidget);
    await tester.enterText(
      find.byKey(const Key('workspace-Title')),
      'Grouped synthetic',
    );
    await tester.pump();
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
      await tester.tap(find.descendant(
        of: find.byKey(const Key('sidebar-pane')),
        matching: find.text('全部'),
      ));
      await tester.pumpAndSettle();
      await chooseNewEntryTemplate(tester);
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('workspace-Title')),
        'Synthetic attachments',
      );
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pumpAndSettle();

      await tester.scrollUntilVisible(
        find.byKey(const Key('workspace-add-attachment')).hitTestable(),
        96,
        scrollable: workspaceScrollable(),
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
      await tester.pump();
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
      await chooseNewEntryTemplate(tester);
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('workspace-Title')),
        'Synthetic retry',
      );
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pumpAndSettle();

      await tester.scrollUntilVisible(
        find.byKey(const Key('workspace-add-attachment')).hitTestable(),
        96,
        scrollable: workspaceScrollable(),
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
      await tester.pump();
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
    await chooseNewEntryTemplate(tester);
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('workspace-Title')),
      'Synthetic with custom',
    );


    await openCustomFieldForm(tester);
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
    await tester.pump();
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
  testWidgets(
    'workspace rejects a duplicate custom field name before editing',
    (tester) async {
      final core = SyntheticCore();
      await prepare(tester, core);
      await chooseNewEntryTemplate(tester);
      await tester.pumpAndSettle();


      await openCustomFieldForm(tester);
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
      await chooseNewEntryTemplate(tester);
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('workspace-Title')),
        'Synthetic pending',
      );
      await tester.pump();
      await tester.tap(find.byKey(const Key('workspace-save')));
      await tester.pumpAndSettle();
      expect(core.mutations, 1);
      expect(core.saves, 1);
      expect(core.dirty, isTrue);
      expect(find.textContaining('尚未写入密码库'), findsOneWidget);
      expect(find.byKey(const Key('workspace-Title')), findsOneWidget);
      expect(core.reportedInterface!['documentEdited'], isTrue);
      core.failSave = false;
      await tester.pump();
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
    await chooseNewEntryTemplate(tester);
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('workspace-Title')),
      'Synthetic retained entry',
    );
    await tester.pump();
    await tester.tap(find.byKey(const Key('workspace-save')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('保留修改并关闭'));
    await tester.pumpAndSettle();
    expect(find.text('Synthetic retained entry'), findsOneWidget);
    expect(core.reportedInterface!['documentEdited'], isTrue);
    core.failSave = false;
    await switchVault(tester);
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
    await chooseNewEntryTemplate(tester);
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('workspace-Title')),
      'Synthetic conflicting entry',
    );
    await tester.pump();
    await tester.tap(find.byKey(const Key('workspace-save')));
    await tester.pumpAndSettle();
    expect(core.mutations, 1);
    expect(core.saves, 1);
    expect(core.dirty, isTrue);
    expect(find.byType(SaveConflictDialog), findsOneWidget);
    expect(core.reportedInterface!['documentEdited'], isTrue);
  });
  testWidgets('canceling a new entry draft never starts a disk write', (
    tester,
  ) async {
    final core = SyntheticCore();
    await prepare(tester, core);
    await chooseNewEntryTemplate(tester);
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
    await chooseNewEntryTemplate(tester);
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('workspace-Title')),
      'Synthetic delayed',
    );
    await tester.pump();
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
    await chooseNewEntryTemplate(tester);
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('workspace-Title')),
      'Synthetic delayed',
    );
    final controller = tester
        .widget<TextField>(find.byKey(const Key('workspace-Title')))
        .controller!;
    await tester.pump();
    await tester.tap(find.byKey(const Key('workspace-save')));
    await tester.pump();
    expect(core.saves, 1);
    await sendSyntheticSystemLock();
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
    await tester.tap(find.byKey(const Key('new-group')));
    await tester.pumpAndSettle();
    final create = find.byKey(const Key('apply-create'));
    expect(tester.widget<KPrimaryAction>(create).onPressed, isNull);
    await tester.enterText(
      find.byKey(const Key('new-name')),
      'Synthetic group',
    );
    await tester.pump();
    expect(tester.widget<KPrimaryAction>(create).onPressed, isNotNull);
    await tester.tap(create);
    await tester.pumpAndSettle();
    expect(core.lastMutation?['parent'], isNull);
    await tester.tap(find.byKey(const Key('group-created-group')));
    await tester.pumpAndSettle();
    expect(core.lastGroup, 'created-group');
    expect(find.text('暂无条目'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });
  testWidgets(
    'failed creation preserves input for retry and cancellation makes no edit',
    (tester) async {
      final core = SyntheticCore()..failMutation = true;
      await prepare(tester, core);
      await tester.tap(find.byKey(const Key('new-group')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('new-name')),
        'Synthetic group',
      );
      await tester.pump();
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
    await tester.pump();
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
    await tester.tap(find.byKey(const Key('new-group')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('new-name')),
      'Synthetic pending group',
    );
    await tester.pump();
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
    await tester.pump();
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
    await tester.tap(find.byKey(const Key('new-group')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('new-name')),
      'Synthetic conflicting group',
    );
    await tester.pump();
    await tester.tap(find.byKey(const Key('apply-create')));
    await tester.pumpAndSettle();
    expect(find.byType(SaveConflictDialog), findsOneWidget);
    expect(core.mutations, 1);
    expect(core.saves, 1);
    expect(core.dirty, isTrue);
    expect(core.mutations, 1);
  });
  testWidgets(
    'lock clears every new entry controller and rejects late creation',
    (tester) async {
      final core = SyntheticCore()..mutationCompletion = Completer<Object?>();
      await prepare(tester, core);
      await chooseNewEntryTemplate(tester);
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
      await tester.pump();
      await tester.tap(find.byKey(const Key('workspace-save')));
      await tester.pump();
      await sendSyntheticSystemLock();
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
    final core = SyntheticCore()..groupItems.add({
      'id': 'synthetic-child',
      'parent': 'root',
      'name': 'Synthetic child',
      'depth': 1,
      'entries': 0,
    });
    await prepare(tester, core);
    await tester.tap(find.byTooltip('分组操作').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('重命名'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('new-name')),
      'Synthetic renamed',
    );
    await tester.pump();
    await tester.tap(find.byKey(const Key('apply-create')));
    await tester.pumpAndSettle();
    expect(
      core.groupItems.singleWhere((group) => group['id'] == 'synthetic-child')['name'],
      'Synthetic renamed',
    );
    expect(find.text('Synthetic renamed'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });
  testWidgets(
    'new vault confirms credentials, switches source and unlocks without persisting password',
    (tester) async {
      final core = SyntheticCore();
      await prepare(tester, core);
      await openVaultCreation(tester);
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
    await openVaultCreation(tester);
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
      await openVaultCreation(tester);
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
    await openVaultCreation(tester);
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

  testWidgets('failed adoption releases a created file without authenticating', (tester) async {
    final core = SyntheticCore()..creationAdoptionFailure = true;
    await creationForm(tester, core);
    await tester.tap(find.byKey(const Key('create-vault')));
    await tester.pumpAndSettle();

    expect(core.creates, 1);
    expect(core.unlocks, 1);
    expect(core.releasedSelections, contains('created-source'));
    expect(find.text('密码库已创建，但未能打开。请使用“打开密码库”选择它。'), findsOneWidget);
  });

  testWidgets(
    'V1 creation requires its existing password confirmation and emits no alternate credential parameters',
    (tester) async {
      final core = SyntheticCore();
      await prepare(tester, core);
      await openVaultCreation(tester);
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
      await openVaultCreation(tester);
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
      await tester.pump();
      await tester.tap(find.byKey(const Key('create-vault')));
      await tester.pump();
      expect(core.creates, 1);
      await sendSyntheticSystemLock();
      await tester.pump();
      final scopeClosesAtLock = core.creationScopeCloses;
      expect(controller.text.isEmpty, isTrue);
      core.creationCompletion!.complete({'created': true});
      await tester.pumpAndSettle();
      expect(core.unlocks, 1);
      expect(find.text('late.kdbx'), findsNothing);
      expect(core.creationActivations, 0);
      expect(scopeClosesAtLock, greaterThanOrEqualTo(1));
      expect(core.creationScopeCloses, greaterThanOrEqualTo(scopeClosesAtLock));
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
    expect(
      find.descendant(
        of: find.byKey(const Key('favorite-entry')),
        matching: find.byIcon(Icons.star_rounded),
      ),
      findsOneWidget,
    );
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

  testWidgets('legacy recent entry view opens all entries', (
    tester,
  ) async {
    final core = SyntheticCore()..navigationLocation = {'section': 'recent'};
    await prepare(tester, core);
    final all = find.widgetWithText(VaultSidebarItem, '全部');
    expect(tester.widget<VaultSidebarItem>(all).selected, isTrue);
    expect(find.byKey(const Key('recent-filter')), findsNothing);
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

  testWidgets('field management retains standard and custom field order', (tester) async {
    final core = SyntheticCore()
      ..existingCustomField = true
      ..secondCustomField = true;
    await prepare(tester, core);
    await tester.tap(find.byKey(const Key('edit-entry-workspace')));
    await tester.pumpAndSettle();
    await revealWorkspaceControl(tester, const Key('workspace-remove-Synthetic second'));
    expect(find.text('上移'), findsNothing);
    expect(find.text('下移'), findsNothing);
    expect(tester.getTopLeft(find.byKey(const Key('workspace-Synthetic custom'))).dy,
      lessThan(tester.getTopLeft(find.byKey(const Key('workspace-Synthetic second'))).dy));
    expect(core.fieldEdits, 0);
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
    expect(find.bySemanticsLabel('更多条目操作'), findsWidgets);
    await tester.tap(find.byKey(const Key('entry-more-actions')));
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel('附件…'), findsWidgets);
    expect(find.bySemanticsLabel('历史记录…'), findsWidgets);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel('锁定密码库'), findsWidgets);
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
    expect(find.byKey(const Key('unlock')), findsOneWidget);
    expect(find.byKey(const Key('filter')), findsNothing);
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
    await chooseNewEntryTemplate(tester);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('workspace-UserName')));
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pumpAndSettle();
    final remove = find.descendant(
      of: find.byKey(const Key('workspace-remove-UserName')),
      matching: find.byType(Icon),
    );
    expect(Focus.of(tester.element(remove)).hasFocus, isTrue);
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
    await tapWorkspaceAttachmentAction(tester, '移除 remove-me.bin');
    expect(core.removedAttachments, isEmpty);
    expect(find.byTooltip('撤销移除 remove-me.bin'), findsOneWidget);
    await tapWorkspaceAttachmentAction(tester, '撤销移除 remove-me.bin');
    expect(find.byTooltip('移除 remove-me.bin'), findsOneWidget);
    await tapWorkspaceAttachmentAction(tester, '移除 remove-me.bin');
    await tester.pump();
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
        await tapWorkspaceAttachmentAction(tester, '移除 synthetic.bin');
        for (var i = 0; i < 2; i++) {
          await tester.ensureVisible(
            find.byKey(const Key('workspace-add-attachment')),
          );
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(const Key('workspace-add-attachment')));
          await tester.pumpAndSettle();
        }
        await tester.pump();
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
        await tester.pump();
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
    await revealWorkspaceControl(tester, const Key('workspace-add-attachment'));
    await tester.ensureVisible(
      find.byKey(const Key('workspace-add-attachment')),
    );
    await tester.tap(find.byKey(const Key('workspace-add-attachment')));
    await tester.pumpAndSettle();
    expect(core.stagedAttachmentTokens, ['staged-token']);
    expect(find.byKey(const Key('workspace-added-draft.bin')), findsOneWidget);
    await tester.pump();
    await tester.tap(find.byKey(const Key('workspace-save')));
    await tester.pumpAndSettle();
    expect(core.attachmentAdds, 1);
    expect(core.fieldEdits, 0);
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
    await revealWorkspaceControl(tester, const Key('workspace-add-attachment'));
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
    await revealWorkspaceControl(tester, const Key('workspace-add-attachment'));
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
    await revealWorkspaceControl(tester, const Key('workspace-add-attachment'));
    await tester.ensureVisible(find.byKey(const Key('workspace-add-attachment')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('workspace-add-attachment')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('workspace-add-attachment')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('workspace-add-attachment')));
    await tester.pumpAndSettle();
    expect(core.stagedAttachmentTokens, ['staged-token', 'staged-token-2']);

    await tester.ensureVisible(find.byKey(const Key('workspace-added-draft.bin')));
    await tapWorkspaceAttachmentAction(tester, '移除 draft.bin');
    expect(core.stagedAttachmentTokens, ['staged-token-2']);
    expect(find.byKey(const Key('workspace-added-draft.bin')), findsNothing);
    expect(
      find.byKey(const Key('workspace-added-draft-2.bin')),
      findsOneWidget,
    );

    await tester.pump();
    await tester.tap(find.byKey(const Key('workspace-save')));
    await tester.pumpAndSettle();
    expect(core.attachmentAdds, 1);
    expect(core.fieldEdits, 0);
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
    await revealWorkspaceControl(tester, const Key('workspace-add-attachment'));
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
    await tapWorkspaceAttachmentAction(tester, '移除 remove-me.bin');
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
    await tester.pump();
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

  testWidgets('detail shows the entry tags', (tester) async {
    final core = SyntheticCore()..entryTags = ['direct'];
    await prepare(tester, core);
    expect(find.text('direct'), findsOneWidget);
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

  for (final renaming in [false, true]) {
    testWidgets('stale group ${renaming ? 'rename' : 'creation'} keeps the input', (
      tester,
    ) async {
      final core = SyntheticCore()..groupItems.add({
        'id': 'synthetic-child',
        'parent': 'root',
        'name': 'Original group',
        'depth': 1,
        'entries': 0,
      });
      await prepare(tester, core);
      if (renaming) {
        await tester.tap(find.byTooltip('分组操作').first);
        await tester.pumpAndSettle();
        await tester.tap(find.text('重命名'));
      } else {
        await tester.tap(find.byKey(const Key('new-group')));
      }
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('new-name')), 'Unsaved group');
      await tester.pumpAndSettle();
      core.historyRevision++;
      await tester.tap(find.byKey(const Key('apply-create')));
      await tester.pumpAndSettle();
      expect(core.mutations, 0);
      expect(core.saves, 0);
      expect(find.text('Unsaved group'), findsOneWidget);
      expect(find.text('分组已更新，请关闭后重新打开。'), findsOneWidget);
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('new-name')), findsNothing);
    });
  }

  testWidgets('group rename submits only the name', (tester) async {
    final core = SyntheticCore()..groupItems.add({
      'id': 'synthetic-child',
      'parent': 'root',
      'name': 'Synthetic child',
      'depth': 1,
      'entries': 0,
    });
    await prepare(tester, core);
    await tester.tap(find.byTooltip('分组操作').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('重命名'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('new-name')), 'Renamed group');
    await tester.pump();
    await tester.tap(find.byKey(const Key('apply-create')));
    await tester.pumpAndSettle();
    expect(core.lastMutation?['kind'], 'rename_group');
    expect(core.lastMutation?['name'], 'Renamed group');
    expect(core.lastMutation?.containsKey('tags'), isFalse);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('tag filter queries entries by tag', (tester) async {
    final core = SyntheticCore()..tagCatalog = ['EntryTag'];
    await prepare(tester, core);
    final trigger = find.byKey(const Key('tag-filter'));
    await tester.tap(trigger);
    await tester.pumpAndSettle();
    final panel = find.byKey(const Key('tag-filter-dialog'));
    expect(tester.getTopLeft(panel).dx, greaterThan(tester.getTopRight(trigger).dx));
    expect(find.byKey(const Key('tag-filter-query')), findsNothing);
    await tester.tap(find.text('EntryTag'));
    await tester.pumpAndSettle();
    expect(core.lastTag, 'EntryTag');
    expect(find.text('标签：EntryTag'), findsWidgets);
    expect(find.text('Synthetic title'), findsWidgets);
    await tester.tap(trigger);
    await tester.pumpAndSettle();
    expect(find.descendant(of: panel, matching: find.byIcon(Icons.check)), findsOneWidget);
    await tester.tap(find.text('取消筛选'));
    await tester.pumpAndSettle();
    expect(find.text('全部'), findsWidgets);
    expect(find.text('标签：EntryTag'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('large tag catalog searches and centers at narrow widths', (tester) async {
    final core = SyntheticCore()..tagCatalog = List.generate(10, (index) => 'Tag $index');
    await prepare(tester, core);
    await tester.tap(find.byKey(const Key('tag-filter')));
    await tester.pumpAndSettle();
    final query = find.byKey(const Key('tag-filter-query'));
    await tester.enterText(query, 'unknown');
    await tester.pumpAndSettle();
    expect(find.text('没有匹配的标签'), findsOneWidget);
    await tester.enterText(query, 'tag 9');
    await tester.pumpAndSettle();
    tester.view.physicalSize = const Size(390, 680);
    await tester.pumpAndSettle();
    final panel = find.byKey(const Key('tag-filter-dialog'));
    expect(tester.getCenter(panel).dx, closeTo(195, 1));
    await tester.tap(find.text('Tag 9'));
    await tester.pumpAndSettle();
    expect(core.lastTag, 'Tag 9');
    expect(panel, findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('workspace validation error is a live region', (tester) async {
    final handle = tester.ensureSemantics();
    final core = SyntheticCore();
    await prepare(tester, core);
    await tester.tap(find.byKey(const Key('edit-entry-workspace')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('workspace-Title')), '');
    await tester.pump();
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
