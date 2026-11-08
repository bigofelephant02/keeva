import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keeplune/bridge/recovery_catalog.dart';
import 'package:keeplune/platform/recovery_catalog_access.dart';
import 'package:keeplune/src/rust/api.dart' as frb;
import 'package:keeplune/src/rust/frb_generated.dart';

import 'flutter_test_config.dart';

class CatalogApi extends SyntheticRustApi {
  int calls = 0, offset = 0;
  Object? error;
  Future<void> Function()? afterQuery;
  frb.BridgeRecoveryCatalogPage? pageOverride;
  @override
  Future<frb.BridgeRecoveryCatalogPage> crateApiQueryRecoveryCatalog({
    required BigInt hostHandle,
    required BigInt registration,
  }) async {
    calls++;
    expect(hostHandle, BigInt.from(2));
    expect(registration, BigInt.from(91));
    await afterQuery?.call();
    if (error != null) throw error!;
    return pageOverride ??
        frb.BridgeRecoveryCatalogPage(
          host: hostHandle,
          registration: registration,
          generation: BigInt.one,
          offset: BigInt.from(offset),
          nextOffset: offset == 0 ? BigInt.from(20) : null,
          items: [
            frb.BridgeRecoveryCatalogItem(
              sourceId: Uint8List.fromList(List.filled(32, 7)),
              name: 'retained.kdbx',
              unavailable: false,
            ),
          ],
        );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('dev.keeplune/core');
  late CatalogApi api;
  late List<String> prepared, ended;
  late bool current;
  Object? scopeError, endError;
  bool endAccepted = true;
  Future<void> Function()? duringScope, duringEnd;
  String? badScope;
  setUp(() {
    api = CatalogApi();
    prepared = [];
    ended = [];
    current = true;
    scopeError = null;
    endError = null;
    endAccepted = true;
    duringScope = null;
    duringEnd = null;
    badScope = null;
    RustLib.dispose();
    RustLib.initMock(api: api);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          final args = call.arguments as Map;
          if (call.method == 'prepareRecoveryCatalogScope') {
            expect(args.keys.toSet(), {'selection', 'offset', 'attempt'});
            prepared.add(args['attempt'] as String);
            api.offset = args['offset'] as int;
            await duringScope?.call();
            if (scopeError != null) throw scopeError!;
            return {
              'host': badScope == 'host' ? 0 : 2,
              'registration': 91,
              'offset': badScope == 'offset' ? 8192 : args['offset'],
              'selection': badScope == 'selection'
                  ? 'other'
                  : args['selection'],
              'ticket': badScope == 'ticket' ? 'other' : args['attempt'],
            };
          }
          if (call.method == 'endRecoveryCatalogScope') {
            expect(args.keys.toSet(), {'attempt'});
            ended.add(args['attempt'] as String);
            await duringEnd?.call();
            if (endError != null) throw endError!;
            return endAccepted;
          }
          fail('Unexpected platform business route');
        });
  });
  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    RustLib.dispose();
    RustLib.initMock(api: SyntheticRustApi());
  });
  Future<Map<String, dynamic>> read({int offset = 0, String? selection}) =>
      readRecoveryCatalog(
        access: const ChannelRecoveryCatalogAccess(channel),
        selection: selection,
        offset: offset,
        isCurrent: () => current,
      );
  for (final selection in [null, 'synthetic-selection']) {
    test(
      'typed catalog supports selection $selection with exact attempt cleanup',
      () async {
        final page = await read(selection: selection);
        expect(
          (page['items'] as List).single['id'],
          base64Encode(List.filled(32, 7)),
        );
        expect(page['next'], 20);
        expect(api.calls, 1);
        expect(ended, prepared);
      },
    );
  }
  test(
    'each page uses its original anchor, no local missing-record compaction',
    () async {
      expect((await read())['next'], 20);
      expect((await read(offset: 20))['next'], isNull);
      expect(api.calls, 2);
      expect(ended, prepared);
      expect(prepared.toSet().length, 2);
    },
  );
  for (final offset in [-1, 8193]) {
    test('invalid offset $offset never acquires a scope', () async {
      await expectLater(
        read(offset: offset),
        throwsA(isA<PlatformException>()),
      );
      expect(prepared, isEmpty);
      expect(api.calls, 0);
    });
  }
  test(
    'lost scope ACK releases known attempt without guessed registration',
    () async {
      scopeError = PlatformException(code: 'lost');
      await expectLater(read(), throwsA(isA<PlatformException>()));
      expect(ended, prepared);
      expect(api.calls, 0);
    },
  );
  for (final field in ['host', 'offset', 'selection', 'ticket']) {
    test('bad scope $field cannot query or close another attempt', () async {
      badScope = field;
      await expectLater(read(), throwsA(isA<PlatformException>()));
      expect(api.calls, 0);
      expect(ended, prepared);
    });
  }
  for (final phase in ['scope', 'query', 'cleanup']) {
    test('late lock at $phase blocks catalog publication', () async {
      Future<void> lock() async {
        current = false;
      }

      if (phase == 'scope') duringScope = lock;
      if (phase == 'query') api.afterQuery = lock;
      if (phase == 'cleanup') duringEnd = lock;
      await expectLater(
        read(),
        throwsA(
          isA<PlatformException>().having((e) => e.code, 'code', 'core_4'),
        ),
      );
      expect(ended, prepared);
    });
  }
  for (final bad in [
    'host',
    'registration',
    'generation',
    'offset',
    'next',
    'size',
    'id',
    'duplicate',
    'name',
  ]) {
    test('invalid typed page $bad fails closed', () async {
      final item = frb.BridgeRecoveryCatalogItem(
        sourceId: Uint8List.fromList(List.filled(bad == 'id' ? 31 : 32, 7)),
        name: bad == 'name' ? 'bad/name' : 'retained.kdbx',
        unavailable: false,
      );
      api.pageOverride = frb.BridgeRecoveryCatalogPage(
        host: BigInt.from(bad == 'host' ? 3 : 2),
        registration: BigInt.from(bad == 'registration' ? 92 : 91),
        generation: bad == 'generation' ? -BigInt.one : BigInt.one,
        offset: BigInt.from(bad == 'offset' ? 1 : 0),
        nextOffset: bad == 'next' ? BigInt.zero : null,
        items: List.filled(
          bad == 'size'
              ? 21
              : bad == 'duplicate'
              ? 2
              : 1,
          item,
        ),
      );
      await expectLater(read(), throwsA(isA<PlatformException>()));
      expect(ended, prepared);
    });
  }
  test('Rust-skipped missing locators remain absent while damaged item metadata survives', () async {
    api.pageOverride = frb.BridgeRecoveryCatalogPage(
      host: BigInt.from(2),
      registration: BigInt.from(91),
      generation: BigInt.one,
      offset: BigInt.zero,
      nextOffset: BigInt.from(20),
      items: [
        frb.BridgeRecoveryCatalogItem(
          sourceId: Uint8List.fromList(List.filled(32, 8)),
          name: 'unavailable.kdbx',
          unavailable: true,
        ),
      ],
    );
    final page = await read();
    expect((page['items'] as List).length, 1);
    expect((page['items'] as List).single['unavailable'], true);
    expect(page['next'], 20);
  });
  for (final lostAck in [false, true]) {
    test(
      'successful projection rejects end ${lostAck ? 'lost ACK' : 'false'}',
      () async {
        endAccepted = false;
        if (lostAck) endError = PlatformException(code: 'lost');
        await expectLater(
          read(),
          throwsA(
            isA<PlatformException>().having((e) => e.code, 'code', 'core_4'),
          ),
        );
        expect(ended, prepared);
      },
    );
    test(
      'failed query keeps original error when end ${lostAck ? 'loses ACK' : 'returns false'}',
      () async {
        api.error = frb.BridgeRecoveryCatalogError.storageUnavailable;
        endAccepted = false;
        if (lostAck) endError = PlatformException(code: 'lost');
        await expectLater(
          read(),
          throwsA(
            isA<PlatformException>().having(
              (e) => e.code,
              'code',
              'recovery_unavailable',
            ),
          ),
        );
        expect(ended, prepared);
      },
    );
  }
  test(
    'cancelled scope cleanup false preserves its preparation error',
    () async {
      scopeError = PlatformException(code: 'cancelled');
      endAccepted = false;
      await expectLater(
        read(),
        throwsA(
          isA<PlatformException>().having(
            (e) => e.code,
            'code',
            'recovery_unavailable',
          ),
        ),
      );
      expect(api.calls, 0);
      expect(ended, prepared);
    },
  );
  test(
    'orphan pending insertion can return 20 items with original locator next19',
    () async {
      api.pageOverride = frb.BridgeRecoveryCatalogPage(
        host: BigInt.from(2),
        registration: BigInt.from(91),
        generation: BigInt.one,
        offset: BigInt.zero,
        nextOffset: BigInt.from(19),
        items: [
          for (var i = 0; i < 20; i++)
            frb.BridgeRecoveryCatalogItem(
              sourceId: Uint8List.fromList(List.filled(32, i + 1)),
              name: 'retained-$i.kdbx',
              unavailable: i == 0,
            ),
        ],
      );
      final page = await read();
      expect((page['items'] as List).length, 20);
      expect(page['next'], 19);
    },
  );
  test('welcome host generation zero is a valid successful page', () async {
    api.pageOverride = frb.BridgeRecoveryCatalogPage(
      host: BigInt.from(2),
      registration: BigInt.from(91),
      generation: BigInt.zero,
      offset: BigInt.zero,
      nextOffset: null,
      items: const [],
    );
    expect((await read())['items'], isEmpty);
    expect(ended, prepared);
  });
  test(
    'final handoff resource limit preserves actionable platform message',
    () async {
      endError = PlatformException(
        code: 'resource_limit',
        message: '恢复记录过多，暂时无法加载更多。请先处理已列出的记录，再重新打开恢复列表。',
      );
      await expectLater(
        read(),
        throwsA(
          isA<PlatformException>()
              .having((e) => e.code, 'code', 'resource_limit')
              .having((e) => e.message, 'message', contains('请先处理已列出的记录')),
        ),
      );
      expect(ended, prepared);
    },
  );
  test('query error still wins over resource limit during cleanup', () async {
    api.error = frb.BridgeRecoveryCatalogError.storageUnavailable;
    endError = PlatformException(code: 'resource_limit', message: '恢复记录过多');
    await expectLater(
      read(),
      throwsA(
        isA<PlatformException>().having(
          (e) => e.code,
          'code',
          'recovery_unavailable',
        ),
      ),
    );
  });
  for (final error in frb.BridgeRecoveryCatalogError.values) {
    test('stable catalog error $error never becomes an empty list', () async {
      api.error = error;
      await expectLater(read(), throwsA(isA<PlatformException>()));
      expect(ended, prepared);
    });
  }
}
