import 'dart:async';

import 'package:flutter/material.dart';
import 'package:keeplune/application/vault_open_flow.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keeplune/application/action_registry.dart';
import 'package:keeplune/application/vault_access_page.dart';
import 'package:keeplune/platform/contracts.dart';

VaultLocation _location(String id) => VaultLocation(selection: id, name: id);

class _SelectionAccess implements VaultSelectionAccess<VaultLocation> {
  _SelectionAccess(this.pick, this.read, this.readLastOpened, this.record, this.retire);

  final Future<VaultLocation?> Function() pick;
  final Future<VaultLocation> Function(String) read;
  final Future<RecentLocation?> Function() readLastOpened;
  final Future<void> Function(String) record, retire;

  @override
  Future<VaultLocation?> choose({String? currentSelection}) => pick();

  @override
  Future<VaultLocation> reopen(String id, {String? currentSelection}) => read(id);

  @override
  Future<RecentLocation?> lastOpened() => readLastOpened();

  @override
  Future<void> remember(String selection) => record(selection);

  @override
  Future<bool> release(String selection) async {
    await retire(selection);
    return true;
  }
}

VaultOpenFlow<VaultLocation> _flow({
  required Future<VaultLocation?> Function() choose,
  required Future<VaultLocation> Function(String) reopen,
  required Future<RecentLocation?> Function() readLastOpened,
  required Future<void> Function(String) remember,
  required String? Function() retainedSelection,
  required Future<void> Function(String) release,
  required void Function(String) onRememberFailure,
}) => VaultOpenFlow<VaultLocation>(
  files: _SelectionAccess(choose, reopen, readLastOpened, remember, release),
  currentSelection: retainedSelection,
  retainedSelection: retainedSelection,
  onRememberFailure: onRememberFailure,
);

void main() {
  test('content uses the active window selection commands and their result', () async {
    var allowSelection = true;
    var locks = 0;
    final owner = ActionRegistry({
      AppCommand.open: CommandBinding.withResult(
        enabled: () => true,
        execute: () => const CommandResult.cancelled(),
      ),
      AppCommand.lock: CommandBinding(enabled: () => true, execute: () => locks++),
    });
    final content = ActionRegistry(vaultSelectionBindings(
      owner,
      canChangeSelection: () => allowSelection,
      canLock: () => true,
    ));

    expect((await content.invoke(AppCommand.open)).disposition, CommandDisposition.cancelled);
    expect(content.isEnabled(AppCommand.newVault), isFalse);
    allowSelection = false;
    expect((await content.invoke(AppCommand.open)).disposition, CommandDisposition.disabled);
    await content.invoke(AppCommand.lock);
    expect(locks, 1);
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
    Future<bool> open(String? id) => flow.open(
      recentId: id,
      isCurrent: () => true,
      adopt: (_, _) => fail('failed grants cannot be adopted'),
    );
    await expectLater(open(null), throwsA(same(expired)));
    await expectLater(open('old'), throwsA(isA<PlatformFailure>().having(
      (failure) => failure.canReselect, 'canReselect', true,
    )));
    await expectLater(flow.reloadAndAdopt(
      'selected',
      read: (_) async => throw conflict,
      isCurrent: () => true,
      adopt: (_, _) => fail('a read conflict must prevent adoption'),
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
      recentId: null,
      isCurrent: () => current,
      adopt: (_, _) => fail('the old selection must never be adopted'),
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
        choose: () async => fail('the picker must stay closed'),
        reopen: (_) async => fail('recent file access must not be borrowed'),
        readLastOpened: () async => null,
      );
      final opening = flow.open(
        recentId: 'synthetic',
        isCurrent: () => current,
        prepare: () => preparation.future,
        adopt: (_, _) => fail('the file must not be adopted'),
      );
      if (revoke) current = false;
      preparation.complete(revoke);
      expect(await opening, isFalse);
    });
  }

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
      adopt: (_, _) => fail('a retired reload must never be adopted'),
    );
    current = false;
    candidate.complete(_location('reloaded'));
    expect(await reopening, isFalse);
    expect(released, ['reloaded']);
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
      adopt: (_, _) => fail('a retired reload must never be adopted'),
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
      recentId: null,
      isCurrent: () => true,
      adopt: (_, _) => fail('superseded selection cannot be adopted'),
    );
    await picking.future;
    expect(await flow.open(
      recentId: 'newer',
      isCurrent: () => true,
      adopt: (id, _) { retained = id.selection; },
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
      choose: () async => _location('candidate'),
      reopen: (id) async => _location(id),
      readLastOpened: () async => null,
      retainedSelection: () => retained,
      release: (id) async => released.add(id),
      remember: (_) async => fail('a superseded candidate must not be remembered'),
      onRememberFailure: fail,
    );

    final opening = flow.open(
      recentId: null,
      isCurrent: () => true,
      adopt: (selected, isCurrent) async {
        reading.complete();
        await result.future;
        if (isCurrent()) retained = selected.selection;
      },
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
          recentId: id,
          isCurrent: () => true,
          adopt: (_, _) => throw StateError('adoption failed'),
        ),
        throwsStateError,
      );
    }
    expect(released, ['candidate']);
  });

  test('opening a vault does not reload startup records', () async {
    final flow = _flow(
      remember: (_) async {},
      onRememberFailure: fail,
      retainedSelection: () => null,
      release: (_) async {},
      choose: () async => _location('selected'),
      reopen: (id) async => _location(id),
      readLastOpened: () async => fail('opening a vault must not read startup records'),
    );
    expect(await flow.open(
      recentId: null,
      isCurrent: () => true,
      adopt: (selected, _) => expect(selected.selection, 'selected'),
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
    );

    await flow.restore(
      readPreference: () async => true,
      active: () => true,
      isCurrent: () => true,
      changed: () {},
      canReopen: () => true,
      open: (_, __) async => fail('a failed lookup cannot reopen a vault'),
      onFailure: (failure) => message = failure.message,
    );

    expect(message, '暂时无法读取上次打开的密码库。');
    expect(flow.restoring, isFalse);
  });

  test('a newer startup request supersedes pending startup restoration', () async {
    const latest = RecentLocation(id: 'latest', name: 'Latest.kdbx');
    final preference = Completer<bool>();
    var reads = 0;
    final flow = _flow(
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
      isCurrent: () => true,
      changed: () {},
      canReopen: () => true,
      open: (_, __) async => fail('a superseded restore cannot reopen a vault'),
      onFailure: (failure) => fail(failure.message),
    );
    await flow.restore(
      readPreference: () async => true,
      active: () => true,
      isCurrent: () => true,
      changed: () {},
      canReopen: () => true,
      open: (id, current) async {
        expect(id, latest.id);
        expect(current(), isTrue);
      },
      onFailure: (failure) => fail(failure.message),
    );
    preference.complete(true);
    await restoration;

    expect(flow.restoring, isFalse);
    expect(reads, 1);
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
      isCurrent: () => true,
      changed: () {},
      canReopen: () => true,
      open: (_, __) async => fail('the cancelled manual selection supersedes reopening'),
      onFailure: (failure) => fail(failure.message),
    );
    await flow.open(
      recentId: null,
      isCurrent: () => true,
      adopt: (_, _) => fail('the picker was cancelled'),
    );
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
            body: VaultAccessPage.forSession(
              state: const VaultAccessState(hasSelection: true),
              commands: commands,
              password: password,
              onUnlock: null,
              name: 'Synthetic.kdbx',
            ),
          ),
        ),
      );
      await tester.tap(find.byTooltip('切换密码库'));
      await tester.pumpAndSettle();
      expect(find.text('关闭密码库'), findsNothing);
      await tester.tap(find.text('打开其他密码库…'));
      await tester.pumpAndSettle();
      expect(opened, isTrue);
    },
  );
}
