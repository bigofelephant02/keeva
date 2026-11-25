import 'package:keeplune/platform/vault_unlock_access.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keeplune/bridge/editing_authorization.dart';
import 'package:keeplune/bridge/editing_state.dart';
import 'package:keeplune/bridge/vault_unlock.dart';
import 'package:keeplune/platform/linux_documents.dart';
import 'package:keeplune/src/rust/api.dart' as frb;
import 'package:keeplune/src/rust/frb_generated.dart';

import 'flutter_test_config.dart';

class OrdinaryUnlockApi extends SyntheticRustApi {
  final events = <String>[];
  Object? unlockError, readError, authorizeError, confirmError;
  bool editable = true, lostUnlockReply = false, attemptOwnsToken = false;
  int cancelledUnclaimedTokens = 0;
  frb.BridgeEditingAuthorization? authorization;
  Future<void> Function()? duringUnlock,
      duringRead,
      duringAuthorize,
      duringConfirm;
  @override
  Future<frb.BridgeVaultUnlock> crateApiUnlockVault({
    required BigInt hostHandle,
    required BigInt sourceHandle,
    required BigInt unlockAttempt,
    required String password,
    required bool requestEditable,
  }) async {
    events.add('unlock');
    expect([hostHandle, sourceHandle], [2, 3].map(BigInt.from));
    expect(password == 'synthetic-only', true);
    expect(unlockAttempt, BigInt.from(73));
    await duringUnlock?.call();
    if (unlockError != null) throw unlockError!;
    attemptOwnsToken = true;
    if (lostUnlockReply) throw PlatformException(code: 'lost-unlock-response');
    return frb.BridgeVaultUnlock(
      host: hostHandle,
      source: sourceHandle,
      sessionHandle: BigInt.one,
      epoch: BigInt.one,
      editable: editable,
      vaultName: 'Synthetic',
    );
  }

  @override
  Future<frb.BridgeVaultUnlock> crateApiQuickUnlockVault({
    required BigInt hostHandle,
    required BigInt sourceHandle,
    required BigInt unlockAttempt,
    required bool requestEditable,
  }) async {
    events.add('quick');
    expect([
      hostHandle,
      sourceHandle,
      unlockAttempt,
    ], [2, 3, 73].map(BigInt.from));
    await duringUnlock?.call();
    if (unlockError != null) throw unlockError!;
    attemptOwnsToken = true;
    if (lostUnlockReply) throw PlatformException(code: 'lost-quick-response');
    return frb.BridgeVaultUnlock(
      host: hostHandle,
      source: sourceHandle,
      sessionHandle: BigInt.one,
      epoch: BigInt.one,
      editable: editable,
      vaultName: 'Synthetic',
    );
  }

  @override
  Future<frb.BridgeSessionWriteState> crateApiQuerySessionWriteState({
    required BigInt hostHandle,
    required BigInt sessionHandle,
    required BigInt epoch,
  }) async {
    events.add('state');
    expect([hostHandle, sessionHandle, epoch], [2, 1, 1].map(BigInt.from));
    await duringRead?.call();
    if (readError != null) throw readError!;
    return frb.BridgeSessionWriteState(
      epoch: epoch,
      revision: BigInt.from(7),
      dirty: false,
      canSave: false,
      needsRecovery: false,
      readOnlyReasons: const [],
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
    events.add('authorize');
    expect([
      hostHandle,
      sourceHandle,
      registration,
      sessionHandle,
      epoch,
    ], [2, 3, 4, 1, 1].map(BigInt.from));
    expect(expectedRevision, BigInt.from(7));
    expect(previousWriter, null);
    expect(previousAuthority, null);
    await duringAuthorize?.call();
    if (authorizeError != null) throw authorizeError!;
    return authorization ?? receipt();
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
  }) async {
    events.add('confirm');
    expect([
      hostHandle,
      sourceHandle,
      registration,
      sessionHandle,
      epoch,
      writer,
      authority,
    ], [2, 3, 4, 1, 1, 17, 23].map(BigInt.from));
    await duringConfirm?.call();
    if (confirmError != null) throw confirmError!;
  }

  @override
  Future<void> crateApiAbandonEditingAuthorization({
    required BigInt hostHandle,
    required BigInt sessionHandle,
    required BigInt epoch,
    required BigInt writer,
    required BigInt authority,
    required bool reusedWriter,
  }) async {
    events.add('abandon-writer');
    expect([
      hostHandle,
      sessionHandle,
      epoch,
      writer,
      authority,
    ], [2, 1, 1, 17, 23].map(BigInt.from));
    expect(reusedWriter, false);
  }

  @override
  Future<void> crateApiAbandonVaultUnlock({
    required BigInt hostHandle,
    required BigInt sessionHandle,
    required BigInt epoch,
  }) async {
    events.add('abandon-token');
    expect([hostHandle, sessionHandle, epoch], [2, 1, 1].map(BigInt.from));
  }

  @override
  Future<void> crateApiAbandonRecoveryUnlock({
    required BigInt hostHandle,
    required BigInt sessionHandle,
    required BigInt epoch,
    required BigInt writer,
  }) async {
    fail('Ordinary unlock must not use the recovery writer owner');
  }
}

frb.BridgeEditingAuthorization receipt({String? wrong}) =>
    frb.BridgeEditingAuthorization(
      host: BigInt.from(wrong == 'host' ? 8 : 2),
      source: BigInt.from(wrong == 'source' ? 8 : 3),
      registration: BigInt.from(wrong == 'registration' ? 8 : 4),
      sessionHandle: BigInt.from(wrong == 'handle' ? 8 : 1),
      epoch: BigInt.from(wrong == 'epoch' ? 8 : 1),
      writer: BigInt.from(wrong == 'writer' ? 0 : 17),
      authority: BigInt.from(wrong == 'authority' ? 0 : 23),
      revision: BigInt.from(wrong == 'revision' ? 8 : 7),
      savedRevision: BigInt.from(wrong == 'savedRevision' ? 8 : 7),
      sourceEpoch: BigInt.from(wrong == 'sourceEpoch' ? 0 : 2),
      reusedWriter: wrong == 'reusedWriter',
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('dev.keeplune/core');
  late OrdinaryUnlockApi api;
  late bool current, adoptAccepted, activateAccepted;
  late bool newerNativeToken;
  late Map<String, dynamic> scope;
  late List<MethodCall> native;
  Object? prepareError, adoptError, activateError, endError;
  Future<void> Function()? duringPrepare, duringAdopt, duringActivate;
  String? attempt;
  setUp(() {
    api = OrdinaryUnlockApi();
    RustLib.dispose();
    RustLib.initMock(api: api);
    current = true;
    adoptAccepted = true;
    activateAccepted = true;
    newerNativeToken = false;
    native = [];
    prepareError = null;
    adoptError = null;
    activateError = null;
    endError = null;
    duringPrepare = null;
    duringAdopt = null;
    duringActivate = null;
    attempt = null;
    scope = {
      'host': 2,
      'source': 3,
      'selection': 'synthetic',
      'requestEditable': true,
      'existingGrantRegistration': 4,
      'unlockAttempt': 73,
    };
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          native.add(call);
          final args = call.arguments as Map;
          expect(args.containsKey('password'), false);
          switch (call.method) {
            case 'prepareUnlock':
              api.events.add('native:prepare');
              expect(args.keys.toSet(), {'selection', 'attempt'});
              expect(args['selection'], 'synthetic');
              attempt = args['attempt'] as String;
              await duringPrepare?.call();
              if (prepareError != null) throw prepareError!;
              return {...scope, 'ticket': scope['ticket'] ?? attempt};
            case 'adoptUnlockEditing':
              api.events.add('native:adopt');
              expect(args, {
                'selection': 'synthetic',
                'ticket': attempt,
                'host': 2,
                'source': 3,
                'registration': 4,
                'handle': 1,
                'epoch': 1,
                'writer': 17,
                'authority': 23,
                'reusedWriter': false,
              });
              await duringAdopt?.call();
              if (adoptError != null) throw adoptError!;
              return adoptAccepted;
            case 'activateUnlocked':
              api.events.add('native:activate');
              expect(args['selection'], 'synthetic');
              expect(args['ticket'], attempt);
              expect(args['host'], 2);
              expect(args['source'], 3);
              expect(args['unlockAttempt'], 73);
              expect(args['handle'], 1);
              expect(args['epoch'], 1);
              expect(args.containsKey('editable'), false);
              if (api.editable && scope['existingGrantRegistration'] != null) {
                expect(args['registration'], 4);
                expect(args['writer'], 17);
                expect(args['authority'], 23);
              } else {
                expect(args.containsKey('writer'), false);
                expect(args.containsKey('authority'), false);
              }
              await duringActivate?.call();
              if (activateError != null) throw activateError!;
              if (activateAccepted) api.attemptOwnsToken = false;
              return activateAccepted;
            case 'endUnlockEditingScope':
              api.events.add('native:end');
              expect(args.keys.toSet(), {
                'selection',
                'ticket',
                if (args.containsKey('registration')) 'registration',
              });
              expect(args['selection'], 'synthetic');
              expect(args['ticket'], attempt);
              expect(args['registration'], anyOf(isNull, 0, 4));
              if (endError != null) throw endError!;
              if (api.attemptOwnsToken) {
                api.cancelledUnclaimedTokens++;
                api.attemptOwnsToken = false;
              }
              // A successfully claimed scope may already have been closed.
              return false;
            case 'revokeUnlocked':
              api.events.add('native:revoke');
              expect(args, {
                'selection': 'synthetic',
                'host': 2,
                'handle': 1,
                'epoch': 1,
              });
              return !newerNativeToken;
            default:
              fail('Unexpected platform business route or directory panel');
          }
        });
  });
  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    RustLib.dispose();
    RustLib.initMock(api: SyntheticRustApi());
  });
  Future<VaultUnlockReceipt> unlock() => unlockVaultWithPassword(
    access: ChannelVaultUnlockAccess(channel),
    selection: 'synthetic',
    password: 'synthetic-only',
    isCurrent: () => current,
  );
  int calls(String event) => api.events.where((value) => value == event).length;
  Matcher failure(String code) =>
      isA<PlatformException>().having((e) => e.code, 'code', code);

  for (final claimAccepted in [true, false]) {
    test(
      'document editing releases the exact confirmed scope: $claimAccepted',
      () async {
        const documents = MethodChannel('dev.keeplune/linux-documents');
        final messenger =
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
        addTearDown(() => messenger.setMockMethodCallHandler(documents, null));
        messenger.setMockMethodCallHandler(documents, (call) async {
          api.events.add(call.method);
          switch (call.method) {
            case 'prepareDocumentRestoreScope':
              expect(call.arguments, {
                'selection': 'synthetic',
                'host': 2,
                'source': 3,
              });
              return 4;
            case 'closeDocumentRestoreScope':
              expect(call.arguments, {'host': 2, 'registration': 4});
              if (!claimAccepted) throw PlatformException(code: 'core_4');
              return true;
            default:
              fail('Unexpected file capability');
          }
        });
        final result = authorizeDocumentEditing(
          access: const LinuxDocumentFiles(),
          session: const BridgeUnlockState(
            host: 2,
            handle: 1,
            epoch: 1,
            editable: true,
            selection: 'synthetic',
          ),
          source: 3,
          isCurrent: () => current,
        );
        if (claimAccepted) {
          expect((await result).writer, BigInt.from(17));
        } else {
          await expectLater(result, throwsA(failure('core_15')));
        }
        expect(api.events, [
          'prepareDocumentRestoreScope',
          'state',
          'authorize',
          'confirm',
          'closeDocumentRestoreScope',
          if (!claimAccepted) 'abandon-writer',
        ]);
      },
    );
  }

  for (final mode in [
    'success',
    'lost-ack',
    'observer',
    'confirm-ack',
    'cancelled',
  ]) {
    test(
      'quick auth reuses exact ordinary attempt publication and cleanup: $mode',
      () async {
        if (mode == 'lost-ack') api.lostUnlockReply = true;
        if (mode == 'observer')
          adoptError = PlatformException(code: 'observer');
        if (mode == 'confirm-ack')
          api.confirmError = PlatformException(code: 'confirm-ack');
        if (mode == 'cancelled')
          api.unlockError = frb.BridgeQuickUnlockError.cancelled;
        final work = unlockVaultWithBiometrics(
          access: ChannelVaultUnlockAccess(channel),
          selection: 'synthetic',
          isCurrent: () => current,
        );
        if (mode == 'success') {
          final result = await work;
          expect(result.writer, 17);
          expect(result.authority, 23);
          expect(calls('native:activate'), 1);
        } else {
          await expectLater(work, throwsA(isA<PlatformException>()));
          expect(calls('native:activate'), 0);
        }
        expect(calls('quick'), 1);
        expect(calls('unlock'), 0);
        expect(calls('native:prepare'), 1);
        expect(calls('native:end'), 1);
        expect(api.attemptOwnsToken, false);
        if (mode == 'lost-ack') expect(api.cancelledUnclaimedTokens, 1);
      },
    );
  }

  test('existing grant binds one provisional writer and publishes only after confirm and native claim', () async {
    final result = await unlock();
    expect(result.writer, 17);
    expect(result.authority, 23);
    expect(api.cancelledUnclaimedTokens, 0);
    expect(api.attemptOwnsToken, false);
    expect(api.events, [
      'native:prepare',
      'unlock',
      'state',
      'authorize',
      'native:adopt',
      'confirm',
      'native:activate',
      'native:end',
    ]);
    expect(
      native.where((call) => call.method == 'selectVaultWriteScope'),
      isEmpty,
    );
  });
  test('missing existing grant publishes the unlocked token without a panel or writer', () async {
    scope.remove('existingGrantRegistration');
    final result = await unlock();
    expect(result.writer, isNull);
    expect(api.events, [
      'native:prepare',
      'unlock',
      'native:activate',
      'native:end',
    ]);
    expect((native.last.arguments as Map)['registration'], isNull);
  });
  test(
    'read-only unlock never creates a writer even when a grant exists',
    () async {
      api.editable = false;
      final result = await unlock();
      expect(result.session.editable, false);
      expect(api.events, [
        'native:prepare',
        'unlock',
        'native:activate',
        'native:end',
      ]);
      expect((native.last.arguments as Map)['registration'], 4);
    },
  );
  test(
    'lost prepare reply closes its caller-known attempt before any KDF',
    () async {
      prepareError = PlatformException(code: 'lost');
      await expectLater(unlock(), throwsA(failure('lost')));
      expect(api.events, ['native:prepare', 'native:end']);
      expect((native.last.arguments as Map)['registration'], null);
    },
  );
  test('missing unlock attempt rejects before KDF and closes the caller-known ticket', () async {
    scope.remove('unlockAttempt');
    await expectLater(unlock(), throwsA(failure('invalid')));
    expect(api.events, ['native:prepare', 'native:end']);
    expect((native.last.arguments as Map)['registration'], null);
  });
  for (final invalid in [0, -1, '73', true, 0x8000000000000000]) {
    test(
      'invalid unlock attempt $invalid rejects before KDF and closes exactly',
      () async {
        scope['unlockAttempt'] = invalid;
        await expectLater(unlock(), throwsA(failure('invalid')));
        expect(api.events, ['native:prepare', 'native:end']);
        expect(calls('unlock'), 0);
        expect((native.last.arguments as Map)['registration'], null);
      },
    );
  }
  for (final mode in [
    'editable-grant',
    'readonly-grant',
    'editable-no-grant',
    'readonly-no-grant',
  ]) {
    test(
      'lost first successful unlock reply is scope-owned in $mode without a second KDF',
      () async {
        if (mode.startsWith('readonly')) api.editable = false;
        if (mode.endsWith('no-grant'))
          scope.remove('existingGrantRegistration');
        api.lostUnlockReply = true;
        await expectLater(unlock(), throwsA(failure('lost-unlock-response')));
        expect(calls('unlock'), 1);
        expect(calls('authorize'), 0);
        expect(calls('native:activate'), 0);
        expect(calls('native:end'), 1);
        expect(api.cancelledUnclaimedTokens, 1);
        expect(api.attemptOwnsToken, false);
        // No result was decoded, so cleanup must not invent a token identity.
        expect(calls('abandon-token'), 0);
        expect(
          (native.last.arguments as Map)['registration'],
          mode.endsWith('no-grant') ? null : 4,
        );
      },
    );
  }
  test('a lost first unlock reply cannot close a newer Native token', () async {
    api.lostUnlockReply = true;
    api.duringUnlock = () async {
      newerNativeToken = true;
    };
    await expectLater(unlock(), throwsA(failure('lost-unlock-response')));
    expect(api.cancelledUnclaimedTokens, 1);
    expect(newerNativeToken, true);
    expect(calls('native:revoke'), 0);
    expect(calls('unlock'), 1);
  });
  test(
    'invalid registration closes only original attempt and never starts KDF',
    () async {
      scope['existingGrantRegistration'] = 0;
      await expectLater(unlock(), throwsA(failure('invalid')));
      expect(api.events, ['native:prepare', 'native:end']);
    },
  );
  test('forged prepare ticket cannot bind an unrelated grant', () async {
    scope['ticket'] = 'other-attempt';
    await expectLater(unlock(), throwsA(failure('invalid')));
    expect(api.events, ['native:prepare', 'native:end']);
  });
  test(
    'lock during preparation closes its exact scope without starting KDF',
    () async {
      duringPrepare = () async {
        current = false;
      };
      await expectLater(unlock(), throwsA(failure('core_4')));
      expect(api.events, ['native:prepare', 'native:end']);
    },
  );
  test('authentication failure closes scope without writer creation or another KDF', () async {
    api.unlockError = frb.BridgeUnlockError.authenticationFailed;
    await expectLater(unlock(), throwsA(failure('core_5')));
    expect(calls('unlock'), 1);
    expect(calls('authorize'), 0);
    expect(calls('native:activate'), 0);
    expect(calls('native:end'), 1);
  });
  test('failed post-unlock state read revokes the token before any writer is created', () async {
    api.readError = frb.BridgeReadError.internal;
    await expectLater(unlock(), throwsA(failure('core_15')));
    expect(calls('unlock'), 1);
    expect(calls('authorize'), 0);
    expect(calls('abandon-token'), 1);
    expect(calls('native:end'), 1);
  });
  test('lost authorization reply withdraws its scope-owned pending writer and exact token', () async {
    api.authorizeError = PlatformException(code: 'lost');
    await expectLater(unlock(), throwsA(failure('core_15')));
    expect(calls('unlock'), 1);
    expect(calls('authorize'), 1);
    expect(calls('abandon-writer'), 0);
    expect(calls('abandon-token'), 1);
    expect(calls('native:end'), 1);
    expect(calls('native:activate'), 0);
  });
  test(
    'observer registration failure abandons the candidate and its exact unlock',
    () async {
      adoptError = PlatformException(code: 'observer');
      await expectLater(unlock(), throwsA(failure('observer')));
      expect(calls('abandon-writer'), 1);
      expect(calls('abandon-token'), 1);
      expect(calls('confirm'), 0);
      expect(calls('native:activate'), 0);
      expect(calls('unlock'), 1);
    },
  );
  test(
    'lost adoption acknowledgement never confirms or publishes the candidate',
    () async {
      adoptError = PlatformException(code: 'lost');
      await expectLater(unlock(), throwsA(failure('lost')));
      expect(calls('abandon-writer'), 1);
      expect(calls('confirm'), 0);
      expect(calls('native:activate'), 0);
    },
  );
  test(
    'lost confirm acknowledgement abandons confirmed but unclaimed ownership',
    () async {
      api.confirmError = PlatformException(code: 'lost');
      await expectLater(unlock(), throwsA(failure('core_15')));
      expect(calls('confirm'), 1);
      expect(calls('abandon-writer'), 1);
      expect(calls('abandon-token'), 1);
      expect(calls('native:end'), 1);
      expect(calls('native:activate'), 0);
      expect(calls('unlock'), 1);
    },
  );
  test('lost final activation acknowledgement cleans only this claimed writer and token', () async {
    activateError = PlatformException(code: 'lost');
    await expectLater(unlock(), throwsA(failure('lost')));
    expect(calls('abandon-writer'), 1);
    expect(calls('abandon-token'), 1);
    expect(calls('native:revoke'), 1);
    expect(calls('unlock'), 1);
  });
  for (final step in [
    'unlock',
    'state',
    'authorize',
    'adopt',
    'confirm',
    'activate',
  ]) {
    test(
      'replacement operation during $step cannot publish or kill a later token',
      () async {
        Future<void> replace() async {
          current = false;
          newerNativeToken = true;
        }

        switch (step) {
          case 'unlock':
            api.duringUnlock = replace;
          case 'state':
            api.duringRead = replace;
          case 'authorize':
            api.duringAuthorize = replace;
          case 'adopt':
            duringAdopt = replace;
          case 'confirm':
            api.duringConfirm = replace;
          case 'activate':
            duringActivate = replace;
        }
        await expectLater(unlock(), throwsA(failure('core_4')));
        expect(calls('unlock'), 1);
        expect(calls('abandon-token'), 1);
        expect(calls('native:end'), 1);
        expect(newerNativeToken, true);
        if (step != 'activate') expect(calls('native:activate'), 0);
      },
    );
  }
  for (final wrong in [
    'host',
    'source',
    'registration',
    'handle',
    'epoch',
    'writer',
    'authority',
    'revision',
    'savedRevision',
    'sourceEpoch',
    'reusedWriter',
  ]) {
    test(
      'forged $wrong authorization is never adopted or trusted for cleanup',
      () async {
        api.authorization = receipt(wrong: wrong);
        await expectLater(unlock(), throwsA(failure('core_15')));
        expect(calls('native:adopt'), 0);
        expect(calls('abandon-writer'), 0);
        expect(calls('abandon-token'), 1);
        expect(calls('native:end'), 1);
      },
    );
  }
  test('post-publication read failure uses the ordinary owner rather than recovery owner', () async {
    final result = await unlock();
    await abandonVaultUnlockReceipt(
      result,
      revokePresentation: (receipt) =>
          revokePlatformVaultUnlock(ChannelVaultUnlockAccess(channel), receipt),
    );
    expect(calls('abandon-writer'), 1);
    expect(calls('abandon-token'), 1);
    expect(calls('native:revoke'), 1);
  });
  test('late post-publication cleanup keeps the subsequently unlocked Native token', () async {
    final result = await unlock();
    newerNativeToken = true;
    await abandonVaultUnlockReceipt(
      result,
      revokePresentation: (receipt) =>
          revokePlatformVaultUnlock(ChannelVaultUnlockAccess(channel), receipt),
    );
    expect(newerNativeToken, true);
    expect(calls('abandon-writer'), 1);
    expect(calls('abandon-token'), 1);
  });
  test('end scope transport failure revokes the activated receipt', () async {
    endError = PlatformException(code: 'end');
    await expectLater(unlock(), throwsA(failure('unlock_retirement_unconfirmed')));
    expect(calls('native:end'), 1);
    expect(calls('abandon-writer'), 1);
    expect(calls('abandon-token'), 1);
    expect(calls('native:revoke'), 1);
  });

  test('a missing scope closure revokes the activated receipt', () async {
    endError = MissingPluginException();
    await expectLater(unlock(), throwsA(failure('unlock_retirement_unconfirmed')));
    expect(calls('native:end'), 1);
    expect(calls('abandon-writer'), 1);
    expect(calls('abandon-token'), 1);
    expect(calls('native:revoke'), 1);
  });
}
