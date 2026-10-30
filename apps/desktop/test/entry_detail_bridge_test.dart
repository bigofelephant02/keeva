import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keeplune/bridge/editing_state.dart';
import 'package:keeplune/bridge/entry_detail.dart';
import 'package:keeplune/main.dart' show coreChannel;
import 'package:keeplune/src/rust/api.dart' as frb;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const session = BridgeUnlockState(
    host: 41,
    handle: 9,
    epoch: 3,
    editable: false,
    selection: 'synthetic-selection',
  );
  late Map<String, dynamic> response;
  late List<MethodCall> calls;
  String? failure;
  setUp(() {
    response = {
      'epoch': 3,
      'revision': 9007199254740993,
      'id': 'synthetic-entry',
      'fields': [
        {'name': 'Password', 'protected': true, 'empty': false},
        {'name': 'Synthetic empty', 'protected': false, 'empty': true},
      ],
      'tags': ['direct'],
      'inherited_tags': ['parent'],
      'location': {'group': 'parent-id', 'name': '合成分组', 'recycled': true},
      'icon': {'kind': 'built_in', 'index': 17},
    };
    calls = [];
    failure = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(coreChannel, (call) async {
          calls.add(call);
          expect(
            call.method,
            'detail',
          ); // Test transport only; production is FRB.
          if (failure != null)
            throw PlatformException(
              code: failure!,
              message: 'synthetic private diagnostic',
            );
          return jsonEncode(response);
        });
  });
  tearDown(
    () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(coreChannel, null),
  );

  test('selected metadata keeps complete host binding and exact revision without values', () async {
    final detail = await readEntryDetail(session, 'synthetic-entry');
    expect(calls.single.arguments, {
      'host': 41,
      'handle': 9,
      'epoch': 3,
      'id': 'synthetic-entry',
    });
    expect(detail.revision, BigInt.parse('9007199254740993'));
    expect(detail.fields.map((field) => field.name), [
      'Password',
      'Synthetic empty',
    ]);
    expect(detail.fields[0].protected, isTrue);
    expect(detail.fields[1].empty, isTrue);
    expect(detail.tags, ['direct']);
    expect(detail.inheritedTags, ['parent']);
    expect(detail.location!.group, 'parent-id');
    expect(detail.location!.name, '合成分组');
    expect(detail.location!.recycled, isTrue);
    expect(detail.icon!.kind, frb.BridgeEntryIconKind.builtIn);
    expect(detail.icon!.index, 17);
    expect(detail.icon!.base64, isNull);
  });
  test('custom icon and absent optional metadata are distinct', () async {
    response['icon'] = {'kind': 'custom_png', 'base64': 'c3ludGhldGlj'};
    final detail = await readEntryDetail(session, 'synthetic-entry');
    expect(detail.icon!.kind, frb.BridgeEntryIconKind.customPng);
    expect(detail.icon!.base64, 'c3ludGhldGlj');
    response['icon'] = null;
    response['location'] = null;
    final empty = await readEntryDetail(session, 'synthetic-entry');
    expect(empty.icon, isNull);
    expect(empty.location, isNull);
  });
  for (final id in ['', 'x' * 257, '合' * 86]) {
    test(
      'invalid entry identifier is rejected before transport (${id.length} chars)',
      () async {
        await expectLater(
          readEntryDetail(session, id),
          throwsA(
            isA<PlatformException>().having(
              (error) => error.code,
              'code',
              'invalidArgument',
            ),
          ),
        );
        expect(calls, isEmpty);
      },
    );
  }
  test('late response for a different epoch cannot publish', () async {
    response['epoch'] = 4;
    await expectLater(
      readEntryDetail(session, 'synthetic-entry'),
      throwsA(
        isA<PlatformException>().having(
          (error) => error.code,
          'code',
          'staleEpoch',
        ),
      ),
    );
    expect(calls.length, 1);
  });
  for (final invalid in [
    'id',
    'revision',
    'fields',
    'duplicate',
    'field-name',
    'location',
    'icon',
    'icon-size',
  ]) {
    test('malformed $invalid projection is sanitized without retry', () async {
      switch (invalid) {
        case 'id':
          response['id'] = 'other-entry';
        case 'revision':
          response['revision'] = -1;
        case 'fields':
          response['fields'] = List.generate(
            257,
            (index) => {'name': '$index', 'protected': false},
          );
        case 'duplicate':
          response['fields'] = [
            {'name': 'same', 'protected': false},
            {'name': 'same', 'protected': true},
          ];
        case 'field-name':
          response['fields'] = [
            {'name': '合' * 1366, 'protected': false},
          ];
        case 'location':
          response['location'] = {'group': '', 'name': 'synthetic'};
        case 'icon':
          response['icon'] = {
            'kind': 'built_in',
            'index': 1,
            'base64': 'unexpected',
          };
        case 'icon-size':
          response['icon'] = {
            'kind': 'custom_png',
            'base64': 'x' * (176 * 1024 + 1),
          };
      }
      await expectLater(
        readEntryDetail(session, 'synthetic-entry'),
        throwsA(
          isA<PlatformException>().having(
            (error) => error.code,
            'code',
            'bridge_unavailable',
          ),
        ),
      );
      expect(calls.length, 1);
    });
  }
  test(
    'unexpected transport exception does not expose private diagnostics',
    () async {
      response['synthetic_transport_failure'] = true;
      await expectLater(
        readEntryDetail(session, 'synthetic-entry'),
        throwsA(
          isA<PlatformException>()
              .having((error) => error.code, 'code', 'bridge_unavailable')
              .having(
                (error) => error.message,
                'message',
                isNot(contains('synthetic private diagnostic')),
              ),
        ),
      );
      expect(calls.length, 1);
    },
  );
  for (final code in [
    'invalidHandle',
    'locked',
    'staleEpoch',
    'conflict',
    'notFound',
    'resourceLimit',
    'internal',
  ]) {
    test('typed $code failure remains stable and sanitized', () async {
      failure = code;
      await expectLater(
        readEntryDetail(session, 'synthetic-entry'),
        throwsA(
          isA<PlatformException>()
              .having((error) => error.code, 'code', code)
              .having(
                (error) => error.message,
                'message',
                isNot(contains('synthetic private diagnostic')),
              ),
        ),
      );
      expect(calls.length, 1);
    });
  }
}
