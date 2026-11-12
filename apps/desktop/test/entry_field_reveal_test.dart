import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:keeplune/application/entry_field_reveal.dart';
import 'package:keeplune/vault_detail_field.dart';

void main() {
  testWidgets('revealed value expires after its original operation changes', (
    tester,
  ) async {
    final reveal = EntryFieldReveal();
    var operation = 1;
    await reveal.toggle(
      'Password',
      isCurrent: () => operation == 1,
      read: (_) async => 'synthetic-only',
      update: (change) => change(),
      onFailure: (error) => fail('unexpected read error: $error'),
    );
    expect(reveal.value('Password'), 'synthetic-only');
    operation++;
    await tester.pump(entryFieldRevealDuration);
    expect(reveal.value('Password'), isNull);
  });

  test('reset blocks a late reveal and permits a fresh read', () async {
    final reveal = EntryFieldReveal();
    final pending = Completer<String>();
    Future<void> show(Future<String> Function(bool Function()) read) =>
        reveal.toggle(
          'Password',
          isCurrent: () => true,
          read: read,
          update: (change) => change(),
          onFailure: (error) => fail('unexpected read error: $error'),
        );

    final first = show((_) => pending.future);
    expect(reveal.isReading('Password'), isTrue);
    reveal.reset();
    await show((_) async => 'synthetic-new');
    pending.complete('synthetic-old');
    await first;
    expect(reveal.value('Password'), 'synthetic-new');
    reveal.reset();
  });
}
