import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keeplune/main.dart';

import 'editing_test.dart' show SyntheticCore, prepare;

class RemovalCore extends SyntheticCore {
  bool removed = false, failRemoval = false;
  int reads = 0, removals = 0;
  Map? removal;
  Completer<Object?>? pendingRemoval;
  @override
  Future<Object?> handle(MethodCall call) async {
    if (call.method == 'detail') {
      return jsonEncode({
        'epoch': 1,
        'revision': historyRevision,
        'fields': [
          {'name': 'Title', 'protected': false},
          {'name': 'Password', 'protected': true},
          if (!removed) {'name': 'Custom', 'protected': true},
        ],
      });
    }
    if (call.method == 'field') reads++;
    if (call.method == 'mutate') {
      final mutation =
          jsonDecode((call.arguments as Map)['mutation'] as String) as Map;
      if (mutation['kind'] == 'remove_field') {
        removals++;
        removal = mutation;
        if (failRemoval)
          throw PlatformException(code: 'storage', message: '无法保留修改，请重试');
        if (pendingRemoval != null) return pendingRemoval!.future;
        removed = true;
        historyRevision++;
        dirty = true;
        return {'dirty': true, 'authorized': true};
      }
    }
    return super.handle(call);
  }
}

void main() {
  testWidgets(
    'custom removal confirms without values and refreshes after acceptance',
    (tester) async {
      final core = RemovalCore();
      await prepare(tester, core);
      expect(find.byKey(const ValueKey('remove-field-Title')), findsNothing);
      expect(find.byKey(const ValueKey('remove-field-Password')), findsNothing);
      await tester.tap(find.byKey(const ValueKey('remove-field-Custom')));
      await tester.pumpAndSettle();
      expect(core.removals, 0);
      expect(core.reads, 0);
      expect(find.text('删除前的条目版本会保留在历史记录中。修改后仍需保存密码库。'), findsOneWidget);
      await tester.tap(find.byKey(const Key('confirm-remove-field')));
      await tester.pumpAndSettle();
      expect(core.removal?['kind'], 'remove_field');
      expect(core.removal?['name'], 'Custom');
      expect(core.removal?['revision'], 0);
      expect(core.reads, 0);
      expect(find.byKey(const ValueKey('remove-field-Custom')), findsNothing);
      expect(find.textContaining('· 未保存'), findsOneWidget);
    },
  );
  testWidgets('cancel and failed durable removal retain the field', (
    tester,
  ) async {
    final core = RemovalCore()..failRemoval = true;
    await prepare(tester, core);
    await tester.tap(find.byKey(const ValueKey('remove-field-Custom')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(core.removals, 0);
    await tester.tap(find.byKey(const ValueKey('remove-field-Custom')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('confirm-remove-field')));
    await tester.pumpAndSettle();
    expect(find.text('无法保留修改，请重试'), findsOneWidget);
    expect(core.removed, isFalse);
    expect(core.dirty, isFalse);
    expect(core.reads, 0);
  });
  testWidgets('readonly entries offer no field removal', (tester) async {
    final core = RemovalCore()..readOnly = true;
    await prepare(tester, core);
    expect(find.byKey(const ValueKey('remove-field-Custom')), findsNothing);
  });
  testWidgets('lock rejects late removal UI state and closes confirmation', (
    tester,
  ) async {
    final core = RemovalCore()..pendingRemoval = Completer<Object?>();
    await prepare(tester, core);
    await tester.tap(find.byKey(const ValueKey('remove-field-Custom')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('confirm-remove-field')));
    await tester.pump();
    await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .handlePlatformMessage(
          coreChannel.name,
          const StandardMethodCodec().encodeMethodCall(
            const MethodCall('locked'),
          ),
          (_) {},
        );
    await tester.pumpAndSettle();
    core.pendingRemoval!.complete({'dirty': true, 'authorized': true});
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('confirm-remove-field')), findsNothing);
    expect(find.byKey(const ValueKey('remove-field-Custom')), findsNothing);
    expect(find.textContaining('· 未保存'), findsNothing);
    expect(core.reads, 0);
  });
}
