import 'dart:async';

import 'package:flutter/material.dart';
import 'package:keeplune/application/vault_open_flow.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keeplune/application/action_registry.dart';
import 'package:keeplune/application/vault_access_page.dart';
import 'package:keeplune/platform/contracts.dart';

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
    final content = ActionRegistry({
      AppCommand.newVault: CommandBinding(
        enabled: () => true,
        execute: () => fail('the owner does not provide vault creation'),
      ),
    })..bindVaultSelectionOwner(
        owner,
        canChangeSelection: () => allowSelection,
        canLock: () => true,
      );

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
    final flow = VaultOpenFlow<String>(
      selectionId: (id) => id,
      retainedSelection: () => null,
      release: (_) async {},
      choose: () async => throw expired,
      reopen: (_) async => throw expired,
      reload: (_) async => throw conflict,
      readRecent: () async => [],
    );
    Future<bool> open(String? id) => flow.open(
      recentId: id,
      isCurrent: () => true,
      adopt: (_) => fail('failed grants cannot be adopted'),
    );
    await expectLater(open(null), throwsA(same(expired)));
    await expectLater(open('old'), throwsA(isA<PlatformFailure>().having(
      (failure) => failure.canReselect, 'canReselect', true,
    )));
    await expectLater(flow.reload('selected'), throwsA(same(conflict)));
  });

  test('a late open tries to release the file without adopting it or surfacing cleanup errors', () async {
    final selection = Completer<String?>();
    final released = <String>[];
    var current = true;
    final flow = VaultOpenFlow<String>(
      selectionId: (id) => id,
      retainedSelection: () => null,
      choose: () => selection.future,
      reopen: (id) async => id,
      reload: (id) async => id,
      readRecent: () async => [],
      release: (value) async {
        released.add(value);
        throw const PlatformFailure('already_released', 'Synthetic retirement');
      },
    );
    final opening = flow.open(
      recentId: null,
      isCurrent: () => current,
      adopt: (_) => fail('the old selection must never be adopted'),
    );
    current = false;
    selection.complete('old-selection');
    await opening;
    expect(released, ['old-selection']);
  });

  for (final revoke in [false, true]) {
    test('reopen stops when saving is rejected or the session is revoked: $revoke', () async {
      final preparation = Completer<bool>();
      var current = true;
      final flow = VaultOpenFlow<String>(
        selectionId: (id) => id,
        retainedSelection: () => null,
        release: (_) async {},
        choose: () async => fail('the picker must stay closed'),
        reopen: (_) async => fail('recent file access must not be borrowed'),
        reload: (id) async => id,
        readRecent: () async => [],
      );
      final opening = flow.open(
        recentId: 'synthetic',
        isCurrent: () => current,
        prepare: () => preparation.future,
        adopt: (_) => fail('the file must not be adopted'),
      );
      if (revoke) current = false;
      preparation.complete(revoke);
      expect(await opening, isFalse);
    });
  }

  test('a late reload releases the retired file authority', () async {
    final candidate = Completer<String>();
    final released = <String>[];
    var current = true;
    final flow = VaultOpenFlow<String>(
      selectionId: (id) => id,
      retainedSelection: () => null,
      choose: () async => null,
      reopen: (id) async => id,
      reload: (id) {
        expect(id, 'original');
        return candidate.future;
      },
      readRecent: () async => [],
      release: (value) async => released.add(value),
    );
    final reopening = flow.reloadCurrent(
      'original',
      isCurrent: () => current,
    );
    current = false;
    candidate.complete('reloaded');
    expect(await reopening, isNull);
    expect(released, ['reloaded']);
  });

  test('a late reload leaves the retained selection open', () async {
    final candidate = Completer<String>();
    var current = true;
    final flow = VaultOpenFlow<String>(
      choose: () async => null,
      reopen: (id) async => id,
      reload: (_) => candidate.future,
      readRecent: () async => [],
      selectionId: (id) => id,
      retainedSelection: () => 'retained',
      release: (_) async => fail('the retained selection must stay open'),
    );
    final reopening = flow.reloadCurrent('retained', isCurrent: () => current);
    current = false;
    candidate.complete('retained');
    expect(await reopening, isNull);
  });

  test('opening a vault does not reload startup records', () async {
    final flow = VaultOpenFlow<String>(
      selectionId: (id) => id,
      retainedSelection: () => null,
      release: (_) async {},
      choose: () async => 'selected',
      reopen: (id) async => id,
      reload: (id) async => id,
      readRecent: () async => fail('opening a vault must not read startup records'),
    );
    expect(await flow.open(
      recentId: null,
      isCurrent: () => true,
      adopt: (selected) => expect(selected, 'selected'),
    ), isTrue);
  });

  test('a newer recent refresh supersedes pending startup restoration', () async {
    const latest = RecentLocation(id: 'latest', name: 'Latest.kdbx');
    final preference = Completer<bool>();
    var reads = 0;
    final flow = VaultOpenFlow<String>(
      selectionId: (id) => id,
      retainedSelection: () => null,
      release: (_) async {},
      choose: () async => null,
      reopen: (id) async => id,
      reload: (id) async => id,
      readRecent: () async {
        reads++;
        return [latest];
      },
    );
    final restoration = flow.restore(
      readPreference: () => preference.future,
      active: () => true,
      isCurrent: () => true,
      changed: () {},
      canReopen: () => true,
      open: (_) async => fail('a superseded restore cannot reopen a vault'),
    );
    await flow.refresh(active: () => true, changed: () {});
    expect(flow.restoring, isTrue);
    preference.complete(true);
    await restoration;

    expect(flow.restoring, isFalse);
    expect(reads, 1);
    expect(flow.records, [latest]);
  });

  test('a cancelled manual selection supersedes reopening but still loads recent records', () async {
    const record = RecentLocation(id: 'old', name: 'Old.kdbx');
    final preference = Completer<bool>();
    final flow = VaultOpenFlow<String>(
      selectionId: (id) => id,
      retainedSelection: () => null,
      release: (_) async {},
      choose: () async => null,
      reopen: (id) async => id,
      reload: (id) async => id,
      readRecent: () async => [record],
    );
    final restoring = flow.restore(
      readPreference: () => preference.future,
      active: () => true,
      isCurrent: () => true,
      changed: () {},
      canReopen: () => true,
      open: (_) async => fail('the cancelled manual selection supersedes reopening'),
    );
    await flow.open(
      recentId: null,
      isCurrent: () => true,
      adopt: (_) => fail('the picker was cancelled'),
    );
    preference.complete(true);
    await restoring;
    expect(flow.records, [record]);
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
