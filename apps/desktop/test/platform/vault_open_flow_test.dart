import '../synthetic_recent_history.dart';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:keeplune/application/vault_open_flow.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keeplune/application/action_registry.dart';
import 'package:keeplune/application/vault_access_page.dart';
import 'package:keeplune/platform/contracts.dart';
import 'package:keeplune/platform/secure_input_access.dart';

import '../synthetic_macos_host.dart' show SyntheticSecureInput;

VaultLocation _location(String id) => VaultLocation(selection: id, name: id);

class _PreparedLocation extends PreparedVaultLocation {
  const _PreparedLocation(this.commit)
    : super(selection: 'candidate', name: 'Synthetic.kdbx');

  final Future<void> Function() commit;

  @override
  Future<void> adopt() => commit();
}

class _SelectionAccess implements VaultSelectionAccess<VaultLocation> {
  _SelectionAccess(this.pick, this.read, this.retire);

  final Future<VaultLocation?> Function() pick;
  final Future<VaultLocation> Function(String) read;
  final Future<void> Function(String) retire;

  @override
  Future<VaultLocation?> choose({String? currentSelection}) => pick();

  @override
  Future<VaultLocation> reopen(String id, {String? currentSelection}) => read(id);

  @override
  Future<void> release(String selection) async {
    await retire(selection);
  }
}

VaultOpenFlow<VaultLocation> _flow({
  required Future<VaultLocation?> Function() choose,
  required Future<VaultLocation> Function(String) reopen,
  required Future<String?> Function() readLastOpened,
  required Future<void> Function(String) remember,
  required String? Function() retainedSelection,
  required Future<void> Function(String) release,
  required void Function(String) onRememberFailure,
  FutureOr<void> Function(VaultLocation, bool Function())? adopt,
  Future<bool> Function(bool Function())? prepareReplacement,
  int Function()? windowOperation,
  void Function(Object)? onOpenFailure,
}) => VaultOpenFlow<VaultLocation>(
  files: _SelectionAccess(choose, reopen, release),
  history: SyntheticRecentHistory(() async {
    final id = await readLastOpened();
    return id == null ? [] : [syntheticFileReference(id)];
  }, onRemember: remember),
  resolveCreated: (created) async => created,
  prepareReplacement: prepareReplacement ?? (_) async => true,
  adopt: (location, current, commit) async {
    await (adopt ?? (_, _) => fail('unexpected candidate adoption'))(location, current);
    if (current()) commit();
  },
  publishSelection: (_, {required refreshing, revokeCapabilities}) {},
  windowOperation: windowOperation ?? () => 0,
  canOpen: () => true,
  onOpenFailure: onOpenFailure ?? (failure) => throw failure,
  currentSelection: retainedSelection,
  retainedSelection: retainedSelection,
  onRememberFailure: onRememberFailure,
);

void main() {
  test('an already retired selection clears the current provisional candidate', () async {
    final retired = <String>[];
    final flow = VaultOpenFlow<VaultLocation>(
      resolveCreated: (_) async => fail('unexpected created file resolution'),
      files: _SelectionAccess(
        () async => null,
        (_) async => fail('unexpected reopen'),
        (_) async {},
      ),
      prepareReplacement: (_) async => true,
      adopt: (_, _, _) => fail('unexpected adoption'),
      publishSelection: (_, {required refreshing, revokeCapabilities}) {},
      windowOperation: () => 0,
      canOpen: () => true,
      onOpenFailure: (failure) => throw failure,
      currentSelection: () => 'candidate',
      retainedSelection: () => null,
      onReleased: retired.add,
      onRememberFailure: fail,
    );
    await flow.releaseUnretainedSelection('candidate');
    expect(retired, ['candidate']);
  });

  test('a retired native candidate cannot publish the window selection', () async {
    var current = true;
    final released = <String>[];
    final candidate = _PreparedLocation(() async {
      current = false;
    });
    final flow = _flow(
      choose: () async => candidate,
      reopen: (_) async => fail('unexpected reopen'),
      readLastOpened: () async => null,
      remember: (_) async => fail('unexpected remember'),
      retainedSelection: () => 'old',
      release: (id) async => released.add(id),
      onRememberFailure: fail,
    );
    expect(
      await flow.open(isCurrent: () => current),
      isFalse,
    );
    expect(released, [candidate.selection]);
  });

  test('selection retries keep the original intent until another request begins', () async {
    final flow = _flow(
      choose: () async => null,
      reopen: (_) async => fail('unexpected reopen'),
      readLastOpened: () async => null,
      remember: (_) async {},
      retainedSelection: () => null,
      release: (_) async {},
      onRememberFailure: fail,
    );
    final original = (await flow.prepareSelectionChange(isCurrent: () => true))!;
    final retry = (await flow.prepareSelectionChange(
      isCurrent: () => true,
      resume: original,
    ))!;
    expect(original(), isTrue);
    expect(retry(), isTrue);

    await flow.prepareSelectionChange(isCurrent: () => true);
    expect(original(), isFalse);
    expect(retry(), isFalse);
  });

  test('opening reserves the window while replacement is prepared', () async {
    final firstPreparation = Completer<bool>();
    final secondPreparation = Completer<bool>();
    var preparations = 0;
    var generation = 0;
    final flow = _flow(
      choose: () async => null,
      reopen: (_) async => fail('unexpected reopen'),
      readLastOpened: () async => null,
      remember: (_) async {},
      retainedSelection: () => null,
      release: (_) async {},
      onRememberFailure: fail,
      windowOperation: () => generation,
      prepareReplacement: (_) => preparations++ == 0
          ? firstPreparation.future
          : secondPreparation.future,
    );

    final first = flow.requestOpen();
    expect(flow.opening, isTrue);
    expect(await flow.requestOpen(), isFalse);
    expect(preparations, 1);

    generation++;
    expect(flow.opening, isFalse);
    final second = flow.requestOpen();
    firstPreparation.complete(true);
    expect(await first, isFalse);
    expect(flow.opening, isTrue);

    secondPreparation.complete(true);
    expect(await second, isFalse);
    expect(flow.opening, isFalse);
  });

  test('only existing-location access errors default to reselection', () async {
    const expired = PlatformFailure('file_access', 'Synthetic expired grant');
    const conflict = PlatformFailure(
      'file_access',
      'Synthetic conflict',
      details: {'canReselect': false},
    );
    final flow = _flow(
      remember: (_) async {},
      onRememberFailure: fail,
      retainedSelection: () => null,
      release: (_) async {},
      choose: () async => throw expired,
      reopen: (_) async => throw expired,
      readLastOpened: () async => null,
    );
    await expectLater(flow.open(isCurrent: () => true), throwsA(same(expired)));
    await expectLater(flow.reloadAndAdopt(
      'old',
      read: (_) async => throw expired,
      isCurrent: () => true,
    ), throwsA(isA<PlatformFailure>().having(
      (failure) => failure.canReselect, 'canReselect', true,
    )));
    await expectLater(flow.reloadAndAdopt(
      'selected',
      read: (_) async => throw conflict,
      isCurrent: () => true,
    ), throwsA(same(conflict)));
  });

  test('a late open tries to release the file without adopting it or surfacing cleanup errors', () async {
    final selection = Completer<VaultLocation?>();
    final picking = Completer<void>();
    final released = <String>[];
    var current = true;
    final flow = _flow(
      remember: (_) async {},
      onRememberFailure: fail,
      retainedSelection: () => null,
      choose: () {
        picking.complete();
        return selection.future;
      },
      reopen: (id) async => _location(id),
      readLastOpened: () async => null,
      release: (value) async {
        released.add(value);
        throw const PlatformFailure('already_released', 'Synthetic retirement');
      },
    );
    final opening = flow.open(
      isCurrent: () => current,
    );
    await picking.future;
    current = false;
    selection.complete(_location('old-selection'));
    await opening;
    expect(released, ['old-selection']);
  });

  for (final revoke in [false, true]) {
    test('reopen stops when saving is rejected or the session is revoked: $revoke', () async {
      final preparation = Completer<bool>();
      var current = true;
      final flow = _flow(
        remember: (_) async {},
        onRememberFailure: fail,
        retainedSelection: () => null,
        release: (_) async {},
        prepareReplacement: (_) => preparation.future,
        choose: () async => fail('the picker must stay closed'),
        reopen: (_) async => fail('recent file access must not be borrowed'),
        readLastOpened: () async => null,
      );
      final opening = flow.open(
        readLocation: (_) async => fail('stored location must not be read'),
        isCurrent: () => current,
      );
      if (revoke) current = false;
      preparation.complete(revoke);
      expect(await opening, isFalse);
    });
  }

  test('a retired creation releases its selection before any reload', () async {
    final released = <String>[];
    final flow = _flow(
      choose: () async => null,
      reopen: (_) async => fail('unexpected reopen'),
      readLastOpened: () async => null,
      remember: (_) async {},
      retainedSelection: () => null,
      release: (id) async => released.add(id),
      onRememberFailure: fail,
    );
    expect(await flow.reloadAndAdopt(
      'created',
      read: (_) async => fail('retired creation must not read'),
      isCurrent: () => false,
      ownsSelection: true,
    ), isFalse);
    expect(released, ['created']);
  });

  test('a late reload releases the retired file authority', () async {
    final candidate = Completer<VaultLocation>();
    final released = <String>[];
    var current = true;
    final flow = _flow(
      remember: (_) async {},
      onRememberFailure: fail,
      retainedSelection: () => null,
      choose: () async => null,
      reopen: (id) async => _location(id),
      readLastOpened: () async => null,
      release: (value) async => released.add(value),
    );
    final reopening = flow.reloadAndAdopt(
      'original',
      read: (id) {
        expect(id, 'original');
        return candidate.future;
      },
      isCurrent: () => current,
    );
    current = false;
    candidate.complete(_location('original'));
    expect(await reopening, isFalse);
    expect(released, ['original']);
  });

  test('reload rejects a different selection and releases unretained grants', () async {
    final released = <String>[];
    final flow = _flow(
      choose: () async => null,
      reopen: (_) async => fail('unexpected reopen'),
      readLastOpened: () async => null,
      remember: (_) async => fail('unexpected remember'),
      retainedSelection: () => null,
      release: (id) async => released.add(id),
      onRememberFailure: fail,
    );
    await expectLater(
      flow.reloadAndAdopt(
        'created',
        read: (_) async => _location('different'),
        isCurrent: () => true,
        ownsSelection: true,
      ),
      throwsA(isA<PlatformFailure>().having(
        (failure) => failure.canReselect,
        'canReselect',
        isTrue,
      )),
    );
    expect(released, ['different', 'created']);
  });

  test('a failed reload after revocation does not report an obsolete error', () async {
    final started = Completer<void>();
    final candidate = Completer<VaultLocation>();
    final released = <String>[];
    var current = true;
    final flow = _flow(
      choose: () async => null,
      reopen: (_) async => fail('unexpected reopen'),
      readLastOpened: () async => null,
      remember: (_) async => fail('unexpected remember'),
      retainedSelection: () => null,
      release: (id) async => released.add(id),
      onRememberFailure: fail,
    );
    final reopening = flow.reloadAndAdopt(
      'created',
      read: (_) {
        started.complete();
        return candidate.future;
      },
      isCurrent: () => current,
      ownsSelection: true,
    );
    await started.future;
    current = false;
    candidate.completeError(StateError('read failed'));
    expect(await reopening, isFalse);
    expect(released, ['created']);
  });

  test('retirement during transfer cleanup prevents authentication', () async {
    String? retained;
    var current = true;
    final finishing = Completer<void>();
    final finishStarted = Completer<void>();
    final flow = _flow(
      adopt: (location, _) {
        retained = location.selection;
      },
      choose: () async => null,
      reopen: (_) async => fail('unexpected reopen'),
      readLastOpened: () async => null,
      remember: (_) async {},
      retainedSelection: () => retained,
      release: (_) async => fail('the retained selection must stay open'),
      onRememberFailure: fail,
    );
    final result = flow.adoptCreated(
      _location('created'),
      originalSelection: null,
      isCurrent: () => current,
      finishTransfer: () {
        finishStarted.complete();
        return finishing.future;
      },
      afterAdoption: (_) async => fail('retired selection must not authenticate'),
    );
    await finishStarted.future;
    current = false;
    finishing.complete();
    expect(await result, isFalse);
  });

  test('a late reload leaves the retained selection open', () async {
    final candidate = Completer<VaultLocation>();
    var current = true;
    final flow = _flow(
      choose: () async => null,
      reopen: (id) async => _location(id),
      readLastOpened: () async => null,
      remember: (_) async {},
      onRememberFailure: fail,
      retainedSelection: () => 'retained',
      release: (_) async => fail('the retained selection must stay open'),
    );
    final reopening = flow.reloadAndAdopt(
      'retained',
      read: (_) => candidate.future,
      isCurrent: () => current,
    );
    current = false;
    candidate.complete(_location('retained'));
    expect(await reopening, isFalse);
  });

  test('a newer open intent prevents an older picker result from being adopted', () async {
    final pending = Completer<VaultLocation>();
    final picking = Completer<void>();
    final released = <String>[];
    String? retained;
    final flow = _flow(
      adopt: (location, _) {
        expect(location.selection, 'newer');
        retained = location.selection;
      },
      remember: (_) async {},
      onRememberFailure: fail,
      retainedSelection: () => retained,
      release: (id) async => released.add(id),
      choose: () {
        picking.complete();
        return pending.future;
      },
      reopen: (id) async => _location(id),
      readLastOpened: () async => null,
    );
    final older = flow.open(
      isCurrent: () => true,
    );
    await picking.future;
    expect(await flow.open(
      readLocation: (_) async => _location('newer'),
      isCurrent: () => true,
    ), isTrue);

    pending.complete(_location('older'));
    expect(await older, isFalse);
    expect(released, ['older']);
  });

  test('a superseded adoption cannot publish a candidate after an async read', () async {
    final reading = Completer<void>();
    final result = Completer<void>();
    final released = <String>[];
    String? retained;
    final flow = _flow(
      adopt: (selected, isCurrent) async {
        reading.complete();
        await result.future;
        if (isCurrent()) retained = selected.selection;
      },
      choose: () async => _location('candidate'),
      reopen: (id) async => _location(id),
      readLastOpened: () async => null,
      retainedSelection: () => retained,
      release: (id) async => released.add(id),
      remember: (_) async => fail('a superseded candidate must not be remembered'),
      onRememberFailure: fail,
    );

    final opening = flow.open(
      isCurrent: () => true,
    );
    await reading.future;
    await flow.prepareSelectionChange(isCurrent: () => true);
    result.complete();

    expect(await opening, isFalse);
    expect(retained, isNull);
    expect(released, ['candidate']);
  });

  test('failed adoption releases only the unretained selection', () async {
    final released = <String>[];
    final flow = _flow(
      adopt: (_, _) => throw StateError('adoption failed'),
      remember: (_) async {},
      onRememberFailure: fail,
      retainedSelection: () => 'active',
      release: (id) async => released.add(id),
      choose: () async => _location('candidate'),
      reopen: (id) async => _location(id),
      readLastOpened: () async => null,
    );
    for (final id in ['candidate', 'active']) {
      await expectLater(
        flow.open(
          readLocation: (_) async => _location(id),
          isCurrent: () => true,
        ),
        throwsStateError,
      );
    }
    expect(released, ['candidate']);
  });

  test('retiring the new window does not orphan the replaced grant', () async {
    String? retained = 'previous';
    final released = <String>[];
    final flow = VaultOpenFlow<VaultLocation>(
      resolveCreated: (_) async => fail('unexpected created file resolution'),
      files: _SelectionAccess(
        () async => null,
        (_) async => fail('unexpected reopen'),
        (id) async => released.add(id),
      ),
      prepareReplacement: (_) async => true,
      adopt: (_, _, committing) {
        committing();
        retained = null;
      },
      publishSelection: (_, {required refreshing, revokeCapabilities}) {},
      windowOperation: () => 0,
      canOpen: () => true,
      onOpenFailure: (failure) => throw failure,
      currentSelection: () => retained,
      retainedSelection: () => retained,
      onRememberFailure: fail,
    );

    expect(
      await flow.adoptSelection(_location('candidate'), isCurrent: () => true),
      isFalse,
    );
    expect(released, ['previous', 'candidate']);
  });

  test('opening a vault does not reload startup records', () async {
    String? retained;
    final flow = _flow(
      adopt: (selected, _) {
        expect(selected.selection, 'selected');
        retained = selected.selection;
      },
      remember: (_) async {},
      onRememberFailure: fail,
      retainedSelection: () => retained,
      release: (_) async {},
      choose: () async => _location('selected'),
      reopen: (id) async => _location(id),
      readLastOpened: () async => fail('opening a vault must not read startup records'),
    );
    expect(await flow.open(
      isCurrent: () => true,
    ), isTrue);
  });

  test('startup location read failure reports feedback and leaves the welcome page ready', () async {
    String? message;
    final flow = _flow(
      remember: (_) async {},
      onRememberFailure: fail,
      retainedSelection: () => null,
      release: (_) async {},
      choose: () async => null,
      reopen: (id) async => _location(id),
      readLastOpened: () async => throw const PlatformFailure('storage', 'synthetic'),
      onOpenFailure: (failure) => message = (failure as PlatformFailure).message,
    );

    await flow.restore(
      readPreference: () async => true,
      active: () => true,
      changed: () {},
      canReopen: () => true,
    );

    expect(message, '暂时无法读取上次打开的密码库。');
    expect(flow.restoring, isFalse);
  });

  test('startup keeps manual recent opening available when preferences cannot be read', () async {
    String? message;
    final opened = <String>[];
    final flow = _flow(
      adopt: (_, _) {},
      remember: (_) async {},
      onRememberFailure: fail,
      retainedSelection: () => null,
      release: (_) async {},
      choose: () async => null,
      reopen: (id) async {
        opened.add(id);
        return _location(id);
      },
      readLastOpened: () async => 'synthetic-recent',
      onOpenFailure: (failure) => message = (failure as PlatformFailure).message,
    );

    await flow.restore(
      readPreference: () async => throw const PlatformFailure(
        'preferences', '无法读取应用设置。',
      ),
      active: () => true,
      changed: () {},
      canReopen: () => true,
    );

    expect(message, '无法读取应用设置。');
    expect(opened, isEmpty);
    expect(flow.restoring, isFalse);
    expect(await flow.requestRecent(flow.recentVaults.single.id), isTrue);
    expect(opened, ['synthetic-recent']);
  });

  test('a newer startup request supersedes pending startup restoration', () async {
    const latest = 'latest';
    final preference = Completer<bool>();
    var reads = 0;
    final flow = _flow(
      adopt: (selected, current) {
        expect(selected.selection, latest);
        expect(current(), isTrue);
      },
      remember: (_) async {},
      onRememberFailure: fail,
      retainedSelection: () => null,
      release: (_) async {},
      choose: () async => null,
      reopen: (id) async => _location(id),
      readLastOpened: () async {
        reads++;
        return latest;
      },
    );
    final restoration = flow.restore(
      readPreference: () => preference.future,
      active: () => true,
      changed: () {},
      canReopen: () => true,
    );
    await flow.restore(
      readPreference: () async => true,
      active: () => true,
      changed: () {},
      canReopen: () => true,
    );
    preference.complete(true);
    await restoration;

    expect(flow.restoring, isFalse);
    expect(reads, 1);
  });

  test('an older startup history reply cannot replace a refreshed list or reopen it', () async {
    final reading = Completer<void>();
    final pending = Completer<String?>();
    var reads = 0;
    final flow = _flow(
      remember: (_) async {},
      onRememberFailure: fail,
      retainedSelection: () => null,
      release: (_) async {},
      choose: () async => null,
      reopen: (_) async => fail('stale startup history cannot reopen a vault'),
      readLastOpened: () {
        if (++reads == 1) {
          reading.complete();
          return pending.future;
        }
        return Future.value('updated');
      },
    );

    final restore = flow.restore(
      readPreference: () async => true,
      active: () => true,
      changed: () {},
      canReopen: () => true,
    );
    await reading.future;
    await flow.refreshRecent();
    pending.complete('old');
    await restore;

    expect(flow.recentVaults.single.filename, 'updated.kdbx');
    expect(flow.restoring, isFalse);
  });

  test('startup skips file access when the window generation changes', () async {
    final preference = Completer<bool>();
    var operation = 0;
    final flow = _flow(
      remember: (_) async {},
      onRememberFailure: fail,
      retainedSelection: () => null,
      release: (_) async {},
      choose: () async => null,
      reopen: (id) async => _location(id),
      readLastOpened: () async => fail('a retired startup must not read file access'),
      windowOperation: () => operation,
    );
    final restoration = flow.restore(
      readPreference: () => preference.future,
      active: () => true,
      changed: () {},
      canReopen: () => true,
    );
    operation++;
    preference.complete(true);
    await restoration;
    expect(flow.restoring, isFalse);
  });

  test('a cancelled manual selection supersedes startup lookup', () async {
    final preference = Completer<bool>();
    final flow = _flow(
      remember: (_) async {},
      onRememberFailure: fail,
      retainedSelection: () => null,
      release: (_) async {},
      choose: () async => null,
      reopen: (id) async => _location(id),
      readLastOpened: () async => fail('manual selection superseded startup'),
    );
    final restoring = flow.restore(
      readPreference: () => preference.future,
      active: () => true,
      changed: () {},
      canReopen: () => true,
    );
    expect(await flow.open(
      isCurrent: () => true,
    ), isFalse);
    preference.complete(true);
    await restoring;
    expect(flow.restoring, isFalse);
  });

  testWidgets(
    'shared unlock menu opens another vault without a close action',
    (tester) async {
      final password = TextEditingController();
      addTearDown(password.dispose);
      var opened = false;
      final commands = ActionRegistry({
        AppCommand.open: CommandBinding(
          enabled: () => true,
          execute: () => opened = true,
        ),
      });
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SecureInputScope(
              access: const SyntheticSecureInput(),
              child: VaultAccessPage.forSession(
                state: const VaultAccessState(hasSelection: true),
                commands: commands,
                password: password,
                onUnlock: null,
                name: 'Synthetic.kdbx',
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Synthetic'));
      await tester.pumpAndSettle();
      expect(find.text('关闭密码库'), findsNothing);
      await tester.tap(find.text('打开其他密码库…'));
      await tester.pumpAndSettle();
      expect(opened, isTrue);
    },
  );
}
