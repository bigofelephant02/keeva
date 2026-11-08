import 'dart:async';

import 'package:flutter/material.dart';
import 'package:keeplune/application/vault_open_flow.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keeplune/application/action_registry.dart';
import 'package:keeplune/application/vault_access_page.dart';
import 'package:keeplune/platform/contracts.dart';

void main() {
  test('content uses the active window selection commands and their result', () async {
    final selections = <String>[];
    var allowSelection = true;
    var locks = 0;
    final owner = ActionRegistry({
      AppCommand.open: CommandBinding.withResult(
        enabled: () => true,
        execute: () => const CommandResult.cancelled(),
      ),
      AppCommand.lock: CommandBinding(enabled: () => true, execute: () => locks++),
    })..registerRecentVaultCommands(
        enabled: () => true,
        select: (id) async => selections.add(id),
        forget: (_) async {},
        showPicker: () async {},
        clear: () async {},
        hasReadableRecords: () => true,
      );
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
    await content.invokeArgument(selectRecentVaultCommand, 'synthetic');
    allowSelection = false;
    await content.invokeArgument(selectRecentVaultCommand, 'late');
    expect(selections, ['synthetic']);
    expect(content.isEnabled(AppCommand.openRecent), isFalse);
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
      choose: () async => throw expired,
      reopen: (_) async => throw expired,
      reload: (_) async => throw conflict,
      readRecent: () async => [],
    );
    Future<bool> open(String? id) => flow.open(
      recentId: id,
      isCurrent: () => true,
      adopt: (_) => fail('failed grants cannot be adopted'),
      release: (_) async {},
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
      choose: () => selection.future,
      reopen: (id) async => id,
      reload: (id) async => id,
      readRecent: () async => [],
    );
    final opening = flow.open(
      recentId: null,
      isCurrent: () => current,
      adopt: (_) => fail('the old selection must never be adopted'),
      release: (value) async {
        released.add(value);
        throw const PlatformFailure('already_released', 'Synthetic retirement');
      },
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
        release: (_) async => fail('no file access was borrowed'),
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
      choose: () async => null,
      reopen: (id) async => id,
      reload: (id) {
        expect(id, 'original');
        return candidate.future;
      },
      readRecent: () async => [],
    );
    final reopening = flow.reloadCurrent(
      'original',
      isCurrent: () => current,
      release: (value) async => released.add(value),
    );
    current = false;
    candidate.complete('reloaded');
    expect(await reopening, isNull);
    expect(released, ['reloaded']);
  });

  test('a retired selection cannot publish its recent refresh', () async {
    final started = Completer<void>();
    final recent = Completer<List<RecentLocation>>();
    var current = true;
    final flow = VaultOpenFlow<String>(
      choose: () async => 'selected',
      reopen: (id) async => id,
      reload: (id) async => id,
      readRecent: () {
        started.complete();
        return recent.future;
      },
    );
    final opening = flow.open(
      recentId: null,
      isCurrent: () => current,
      adopt: (selected) => expect(selected, 'selected'),
      release: (_) async {},
      recentChanged: () => fail('the old selection must not publish records'),
    );
    await started.future;
    current = false;
    recent.complete([const RecentLocation(id: 'selected', name: 'Selected.kdbx')]);
    expect(await opening, isFalse);
    expect(flow.records, isEmpty);
  });

  test('a newer recent refresh supersedes pending startup restoration', () async {
    const latest = RecentLocation(id: 'latest', name: 'Latest.kdbx');
    final preference = Completer<bool>();
    var reads = 0;
    final flow = VaultOpenFlow<String>(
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
      release: (_) async {},
    );
    preference.complete(true);
    await restoring;
    expect(flow.records, [record]);
    expect(flow.restoring, isFalse);
  });

  test('forgetting a record cancels pending startup reopen immediately', () async {
    const record = RecentLocation(id: 'old', name: 'Old.kdbx');
    final preference = Completer<bool>();
    final removal = Completer<bool>();
    var records = [record];
    final flow = VaultOpenFlow<String>(
      choose: () async => null,
      reopen: (id) async => id,
      reload: (id) async => id,
      readRecent: () async => records,
    );
    final restoring = flow.restore(
      readPreference: () => preference.future,
      active: () => true,
      isCurrent: () => true,
      changed: () {},
      canReopen: () => true,
      open: (_) async => fail('startup must not reopen a record during removal'),
    );
    final forgetting = flow.forget(
      remove: () => removal.future,
      active: () => true,
      changed: () {},
      canClose: () => false,
      close: () async => fail('there is no current vault to close'),
      open: (_) async => fail('there is no replacement to open'),
    );
    preference.complete(true);
    await restoring;
    expect(flow.restoring, isFalse);
    records = [];
    removal.complete(false);
    await forgetting;
    expect(flow.records, isEmpty);
  });

  test('clearing records cancels pending startup restore before storage responds', () async {
    const old = RecentLocation(id: 'old', name: 'Old.kdbx');
    final preference = Completer<bool>(), storage = Completer<void>();
    var records = [old];
    var clears = 0;
    final flow = VaultOpenFlow<String>(
      choose: () async => null,
      reopen: (id) async => id,
      reload: (id) async => id,
      readRecent: () async => records,
    );
    await flow.refresh(active: () => true, changed: () {});
    final restoration = flow.restore(
      readPreference: () => preference.future,
      active: () => true,
      isCurrent: () => true,
      changed: () {},
      canReopen: () => true,
      open: (_) async => fail('clearing must supersede automatic reopening'),
    );
    Future<void> clear() => flow.clear(
      removeAll: () async {
        clears++;
        await storage.future;
        records = [];
      },
      active: () => true,
      changed: () {},
    );

    final clearing = clear();
    await clear();
    expect(clears, 1);
    preference.complete(true);
    await restoration;
    expect(flow.clearing, isTrue);
    expect(flow.records, [old]);

    storage.complete();
    await clearing;
    expect(flow.clearing, isFalse);
    expect(flow.records, isEmpty);
  });

  test('forget closes the selected vault without reopening stale records', () async {
    const forgotten = RecentLocation(id: 'old', name: 'Old.kdbx');
    const next = RecentLocation(id: 'next', name: 'Next.kdbx');
    final removalRead = Completer<List<RecentLocation>>();
    final newerRead = Completer<List<RecentLocation>>();
    var reads = 0;
    final flow = VaultOpenFlow<String>(
      choose: () async => null,
      reopen: (id) async => id,
      reload: (id) async => id,
      readRecent: () => switch (++reads) {
        1 => Future.value([forgotten]),
        2 => removalRead.future,
        _ => newerRead.future,
      },
    );
    await flow.refresh(active: () => true, changed: () {});
    var closed = false;
    final removal = flow.forget(
      remove: () async => true,
      active: () => true,
      changed: () {},
      canClose: () => true,
      close: () async => closed = true,
      open: (_) async => fail('a superseded snapshot cannot choose the next vault'),
    );
    await Future<void>.delayed(Duration.zero);
    final refresh = flow.refresh(active: () => true, changed: () {});
    removalRead.complete([next]);
    await removal;
    expect(closed, isTrue);
    expect(flow.records, [forgotten]);

    newerRead.complete([next]);
    expect(await refresh, isTrue);
    expect(flow.records, [next]);
  });

  testWidgets(
    'shared unlock page exposes independent open and forget targets on narrow screens',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      String? opened, forgotten;
      final password = TextEditingController();
      addTearDown(password.dispose);
      var closed = false, readable = true, clears = 0;
      final commands = ActionRegistry({
        AppCommand.closeVault: CommandBinding(
          enabled: () => true,
          execute: () => closed = true,
        ),
      })
        ..registerRecentVaultCommands(
          enabled: () => true,
          select: (id) async { opened = id; },
          forget: (id) async { forgotten = id; },
          showPicker: () async {},
          clear: () async { clears++; },
          hasReadableRecords: () => readable,
        );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: VaultAccessPage.forSession(
              state: const VaultAccessState(hasRecords: true, hasSelection: false),
              commands: commands,
              password: password,
              onUnlock: null,
              recent: const [
                RecentLocation(id: 'synthetic-a', name: 'Synthetic.kdbx'),
              ],
            ),
          ),
        ),
      );
      final menu = find.byTooltip('切换密码库');
      await tester.ensureVisible(menu);
      await tester.tap(menu);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Synthetic').last);
      await tester.pumpAndSettle();
      expect(opened, 'synthetic-a');
      expect(forgotten, isNull);
      opened = null;
      await tester.tap(menu);
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('移除记录'));
      await tester.pumpAndSettle();
      expect(forgotten, 'synthetic-a');
      expect(opened, isNull);
      await tester.tap(menu);
      await tester.pumpAndSettle();
      await tester.tap(find.text('关闭密码库'));
      await tester.pumpAndSettle();
      expect(closed, isTrue);
      readable = false;
      await commands.invoke(AppCommand.clearRecent);
      expect(clears, 0);
      readable = true;
      await commands.invoke(AppCommand.clearRecent);
      expect(clears, 1);
      expect(opened, isNull);
      expect(tester.takeException(), isNull);
    },
  );
}
