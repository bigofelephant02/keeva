import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keeplune/application/document_vaults.dart';
import 'package:keeplune/application/vault_entry_page.dart';
import 'package:keeplune/platform/contracts.dart';
import 'package:keeplune/platform/document_files.dart';
import 'package:keeplune/src/rust/api.dart';
import 'package:keeplune/src/rust/frb_generated.dart';

import '../flutter_test_config.dart';

const location = RecentLocation(id: 'synthetic-id', name: 'Synthetic.kdbx');
final document = SelectedDocument(
  location.id,
  location.name,
  '/synthetic/vault.kdbx',
);

class _Files implements DocumentFiles {
  int reopened = 0;

  @override
  Future<List<RecentLocation>> recent() async => [location];

  @override
  Future<SelectedDocument> reopen(String id) async {
    expect(id, location.id);
    reopened++;
    return document;
  }

  @override
  Future<void> remember(String selectionId) async {}

  @override
  Future<void> release(String id) async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _RecoveryFiles extends _Files implements DocumentRecoveryAccess {
  int closed = 0, cleanupClosed = 0;

  @override
  Future<SelectedDocument> refresh(String selectionId) async => document;

  @override
  Future<int?> openRecoveryRead(String selection, BigInt host, BigInt source) async {
    expect(selection, location.id);
    expect(host, BigInt.one);
    expect(source, BigInt.two);
    return 3;
  }

  @override
  Future<void> closeRecoveryRead(BigInt host, int registration) async {
    expect(host, BigInt.one);
    expect(registration, 3);
    closed++;
  }

  @override
  Future<int> openRecoveryCleanup(String selection, BigInt host, BigInt source) async {
    expect(closed, 1);
    return 4;
  }

  @override
  Future<void> closeRecoveryCleanup(BigInt host, int registration) async {
    expect(registration, 4);
    cleanupClosed++;
  }
}

class _Runtime implements CoreRuntime {
  @override
  Future<void> initialize() async {}
}

class _Core extends SyntheticRustApi {
  int opened = 0, closed = 0;
  Completer<BigInt>? pendingOpen;

  @override
  BigInt crateApiCreateDocumentHost() => BigInt.one;

  @override
  Future<BigInt> crateApiOpenDocumentSource({
    required BigInt hostHandle,
    required String encryptedPath,
  }) async {
    expect(encryptedPath, document.encryptedPath);
    opened++;
    final pending = pendingOpen;
    return pending == null ? BigInt.two : await pending.future;
  }

  @override
  void crateApiCloseDocumentHost({required BigInt hostHandle}) {
    closed++;
  }
}

class _RecoveryCore extends _Core {
  _RecoveryCore({this.disposition = BridgeRecoveryDisposition.unsaved});

  final BridgeRecoveryDisposition disposition;
  int inspections = 0, unlocks = 0, cleanups = 0;

  @override
  Future<BridgeRecoveryState> crateApiQueryRecoveryState({
    required BigInt hostHandle,
    required BigInt sourceHandle,
    required BigInt registration,
  }) async {
    inspections++;
    return BridgeRecoveryState(
      host: hostHandle,
      source: sourceHandle,
      sourceEpoch: BigInt.one,
      registration: registration,
      disposition: disposition,
    );
  }

  @override
  Future<BridgeRecoveryCleanupResult> crateApiCleanupSavedRecovery({
    required BigInt hostHandle,
    required BigInt sourceHandle,
    required BigInt registration,
  }) async {
    expect(registration, BigInt.from(4));
    cleanups++;
    return BridgeRecoveryCleanupResult(
      host: hostHandle,
      source: sourceHandle,
      sourceEpoch: BigInt.one,
      registration: registration,
    );
  }

  @override
  Future<BridgeVaultUnlock> crateApiUnlockDocumentSource({
    required BigInt hostHandle,
    required BigInt sourceHandle,
    required String password,
  }) async {
    unlocks++;
    throw BridgeReadError.authenticationFailed;
  }
}

void main() {
  test('pending recovery prevents ordinary unlock and closes its read grant', () async {
    final core = _RecoveryCore();
    final files = _RecoveryFiles();
    RustLib.dispose();
    RustLib.initMock(api: core);
    final model = DocumentVaults(files, _Runtime());
    addTearDown(model.dispose);

    expect(await model.openRecent(location.id), isTrue);
    expect(await model.unlock('synthetic-password'), isFalse);
    expect(model.error, contains('待处理的恢复记录'));
    expect(model.unlocked, isFalse);
    expect(core.inspections, 1);
    expect(core.unlocks, 0);
    expect(files.closed, 1);
  });

  test('already saved recovery is retired before ordinary authentication', () async {
    final core = _RecoveryCore(disposition: BridgeRecoveryDisposition.alreadySaved);
    final files = _RecoveryFiles();
    RustLib.dispose();
    RustLib.initMock(api: core);
    final model = DocumentVaults(files, _Runtime());
    addTearDown(model.dispose);

    expect(await model.openRecent(location.id), isTrue);
    expect(await model.unlock('synthetic-password'), isFalse);
    expect(model.error, contains('请检查主密码'));
    expect(core.inspections, 1);
    expect(core.cleanups, 1);
    expect(files.cleanupClosed, 1);
    expect(core.unlocks, 1);
  });

  test('lock revokes an in-flight startup source before its result arrives', () async {
    final core = _Core()..pendingOpen = Completer<BigInt>();
    RustLib.dispose();
    RustLib.initMock(api: core);
    final model = DocumentVaults(_Files(), _Runtime());
    addTearDown(model.dispose);

    final loading = model.loadRecent(restoreOnStartup: true);
    await Future<void>.delayed(Duration.zero);
    expect(core.opened, 1);
    model.lock();
    expect(core.closed, 1);
    core.pendingOpen!.complete(BigInt.two);
    await loading;

    expect(model.name, isNull);
    expect(model.unlocked, isFalse);
    expect(core.closed, 1);
  });

  for (final restore in [true, false]) {
    testWidgets('startup restores only when the saved preference is $restore', (
      tester,
    ) async {
      final core = _Core();
      RustLib.dispose();
      RustLib.initMock(api: core);
      final files = _Files();
      final preferences = Completer<bool>();
      final model = DocumentVaults(
        files,
        _Runtime(),
        restoreRecentOnStartup: () => preferences.future,
      );
      await tester.pumpWidget(MaterialApp(
        home: VaultEntryPage(createUseCase: () => model),
      ));
      await tester.pump();
      expect(files.reopened, 0);
      preferences.complete(restore);
      await tester.pumpAndSettle();

      expect(core.opened, restore ? 1 : 0);
      expect(model.unlocked, isFalse);
      if (!restore) {
        expect(model.name, isNull);
        await model.openRecent(location.id);
        await tester.pumpAndSettle();
      }
      expect(files.reopened, 1);
      expect(model.name, location.name);
      expect(find.text('解锁密码库'), findsWidgets);
      expect(model.unlocked, isFalse);
      await tester.pumpWidget(const SizedBox.shrink());
      expect(core.closed, 1);
    });
  }
}
