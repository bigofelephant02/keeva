import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keeplune/platform/contracts.dart';
import 'package:keeplune/platform/vault_creation_access.dart';
import 'package:keeplune/bridge/vault_creation.dart';
import 'package:keeplune/src/rust/api.dart' as frb;
import 'package:keeplune/src/rust/frb_generated.dart';

import 'flutter_test_config.dart';

class _Files implements VaultCreationAccess {
  final calls = <String>[];
  @override
  Future<VaultCreationScope?> open({
    required String? selection,
    required String filename,
    int? host,
    required String attempt,
  }) async {
    calls.add('open:$filename');
    return (host: 2, registration: 3, selection: selection, ticket: attempt);
  }

  @override
  Future<VaultCreationScope?> renew({
    required int host,
    required int request,
    required String attempt,
  }) async => throw StateError('unexpected renewal');
  @override
  Future<VaultLocation> activate({
    required int host,
    required int request,
    required int registration,
    required String attempt,
  }) async {
    expect([host, request, registration], [2, 4, 3]);
    calls.add('activate');
    return const VaultLocation(selection: 'new', name: 'Synthetic');
  }

  @override
  Future<void> close(String attempt) async {
    expect(attempt, 'rust-ticket');
    calls.add('close');
  }
}

class _Api extends SyntheticRustApi {
  @override
  BigInt crateApiStartCreationFlow({BigInt? host, String? selection}) {
    expect(host, BigInt.two);
    return BigInt.one;
  }

  @override
  Future<frb.BridgeCreationSubmission> crateApiSubmitCreationFlow({
    required BigInt flow,
    required String title,
    required String password,
    required FutureOr<frb.BridgeCreationScopeReply> Function(String, String)
    open,
    required FutureOr<frb.BridgeCreationScopeReply> Function(
      BigInt,
      BigInt,
      String,
    )
    renew,
    required FutureOr<frb.BridgeCreatedLocationReply> Function(
      frb.BridgeVaultCreationReceipt,
      String,
    )
    activate,
    required FutureOr<bool> Function(String) close,
    required FutureOr<bool> Function() isCurrent,
  }) async {
    expect(await isCurrent(), true);
    expect(title, 'Synthetic');
    expect(password.isNotEmpty, true);
    final scope = (await open('rust-ticket', 'Rust suggested.kdbx')).scope!;
    final value = await activate(
      frb.BridgeVaultCreationReceipt(
        host: scope.host,
        request: BigInt.from(4),
        registration: scope.registration,
        phase: frb.BridgeVaultCreationPhase.created,
      ),
      'rust-ticket',
    );
    return frb.BridgeCreationSubmission(
      location: value.location,
      outcome: frb.BridgeCreationOutcome.opened,
    );
  }

  @override
  Future<void> crateApiCloseCreationFlow({
    required BigInt flow,
    required FutureOr<bool> Function(String) close,
  }) async {
    expect(await close('rust-ticket'), true);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() {
    RustLib.dispose();
    RustLib.initMock(api: _Api());
  });
  tearDown(() {
    RustLib.dispose();
    RustLib.initMock(api: SyntheticRustApi());
  });
  test('creation adapter forwards Rust capability requests and result without selecting steps', () async {
    final files = _Files();
    final attempt = VaultCreationAttempt(
      access: files,
      selection: 'old',
      destinationHost: 2,
      isCurrent: () => true,
    );
    final result = await attempt.submit(
      title: 'Synthetic',
      password: 'fixture-only',
      canOpen: () => true,
    );
    expect(result.outcome, VaultCreationOutcome.opened);
    expect(result.location?.selection, 'new');
    expect(files.calls, ['open:Rust suggested.kdbx', 'activate']);
    await attempt.close();
    await attempt.close();
    expect(files.calls.last, 'close');
    expect(files.calls.length, 3);
  });
  test('uncertain creation outcome comes from Rust', () {
    expect(
      nextVaultCreationOutcome(
        null,
        failure: PlatformException(code: 'core_15'),
      ),
      VaultCreationOutcome.checkDestination,
    );
  });
}
