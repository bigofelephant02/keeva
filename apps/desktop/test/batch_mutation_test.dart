import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:keeplune/application/batch_mutation.dart';

void main() {
  test('batch freezes nested tag values before authorization yields', () {
    final tags = ['synthetic'];
    final operations = [
      {'kind': 'add_tags', 'id': 'one', 'tags': tags},
    ];
    final batch = BatchMutation(operations);
    tags.clear();
    operations.clear();
    expect((jsonDecode(batch.encoded)['operations'] as List).single['tags'], [
      'synthetic',
    ]);
    expect(
      batch.matches(selecting: true, selected: ['one'], visible: ['one']),
      isTrue,
    );
    expect(
      batch.matches(
        selecting: true,
        selected: ['one', 'two'],
        visible: ['one', 'two'],
      ),
      isFalse,
    );
    expect(
      batch.matches(selecting: true, selected: ['one'], visible: []),
      isFalse,
    );
    final duplicate = BatchMutation([
      {'id': 'one'},
      {'id': 'one'},
    ]);
    expect(
      duplicate.matches(selecting: true, selected: ['one'], visible: ['one']),
      isFalse,
    );
  });

  test(
    'selection changes during authorization prevent the entire batch',
    () async {
      final authorization = Completer<void>();
      var matches = true, authorized = false;
      final pending = const BatchMutationCoordinator().run(
        isCurrent: () => true,
        matchesSelection: () => matches,
        isAuthorized: () => authorized,
        authorize: () => authorization.future,
        onStart: () => fail('changed selection started'),
        mutate: () async => throw StateError('must not mutate'),
      );
      authorized = true;
      matches = false;
      authorization.complete();
      expect(await pending, isFalse);
    },
  );

  test('cancelled authorization starts no batch', () async {
    var starts = 0;
    final accepted = await const BatchMutationCoordinator().run(
      isCurrent: () => true,
      matchesSelection: () => true,
      isAuthorized: () => false,
      authorize: () async {},
      onStart: () => starts++,
      mutate: () async => throw StateError('must not mutate'),
    );
    expect(accepted, isFalse);
    expect(starts, 0);
  });

  test(
    'late mutation completion cannot publish into a revoked session',
    () async {
      var current = true;
      final mutation = Completer<Map<String, dynamic>?>();
      final pending = const BatchMutationCoordinator().run(
        isCurrent: () => current,
        matchesSelection: () => true,
        isAuthorized: () => true,
        authorize: () async => fail('already authorized'),
        onStart: () {},
        mutate: () => mutation.future,
      );
      current = false;
      mutation.complete({'dirty': true});
      expect(await pending, isFalse);
    },
  );
}
