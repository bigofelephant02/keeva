import 'dart:async';

import 'package:flutter/foundation.dart'
    show TargetPlatform, debugDefaultTargetPlatformOverride;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keelune/host/effect_host.dart';
import 'package:keelune/platform/platform_channel.dart';
import 'package:keelune/src/rust/api/session.dart';
import 'package:keelune/src/rust/frb_generated.dart';

import 'support/access_fixture.dart';

class _Reports extends AccessFixture {
  final outcomes = <OutcomeInput>[];
  final claims = <BigInt>[];
  final available = <BigInt>{};
  ReplyView Function(OutcomeInput)? next;

  final ipcEvents = <String>[];
  ReplyView connectedReply = unchanged;
  final messageReplies = <ReplyView>[];
  final receivedSamples = <List<int>>[];

  @override
  ReplyView crateApiAutofillAutofillLocalConnected({
    required String connectionId,
    required String peer,
    required BigInt nowMs,
  }) {
    ipcEvents.add('connected/$connectionId/$peer');
    return connectedReply;
  }

  @override
  ReplyView crateApiAutofillAutofillLocalMessage({
    required String connectionId,
    required List<int> bytes,
    required BigInt nowMs,
  }) {
    ipcEvents.add('message/$connectionId');
    receivedSamples.add(List.of(bytes));
    return messageReplies.isEmpty ? unchanged : messageReplies.removeAt(0);
  }

  @override
  ReplyView crateApiAutofillAutofillLocalDisconnected({
    required String connectionId,
    required BigInt nowMs,
  }) {
    ipcEvents.add('disconnected/$connectionId');
    return unchanged;
  }

  @override
  bool crateApiSessionClaimEffect({required BigInt token}) {
    claims.add(token);
    return available.remove(token);
  }

  @override
  Future<ReplyView> crateApiSessionReportEffect({
    required OutcomeInput outcome,
    required BigInt nowMs,
  }) async {
    outcomes.add(outcome);
    return next?.call(outcome) ?? unchanged;
  }
}

class _Platform extends PlatformChannel {
  _Platform({
    this.peer = const Stream.empty(),
    this.send,
    this.system = const Stream.empty(),
  });
  final Stream<void> peer;
  final VoidCallback? send;
  final Stream<String> system;
  final picked = Completer<PickedFile?>();
  final calls = <String>[];

  @override
  Stream<String> systemEvents() => system;
  @override
  Stream<DroppedFile> fileDrops() => const Stream.empty();
  @override
  Stream<LocalIpcEvent> localIpcEvents() => const Stream.empty();
  @override
  Stream<void> stateChanges() => peer;
  @override
  Future<void> notifyStateChanged() async {
    calls.add('stateChanged');
    send?.call();
  }

  @override
  Future<PickedFile?> pickOpenFile(List<String> extensions) {
    calls.add(extensions.join(','));
    return picked.future;
  }

  @override
  Future<bool> openUrl(String url) async {
    calls.add(url);
    return false;
  }
}

ReplyView reply(List<EffectView> effects, {bool changed = false}) =>
    ReplyView(changed: changed, effects: effects, events: const []);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final api = _Reports();
  RustLib.initMock(api: api);
  final token = BigInt.parse('18446744073709551614');
  const channel = MethodChannel('keelune/platform');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  EffectHost host([PlatformChannel platform = const PlatformChannel()]) {
    final instance = EffectHost(platform, observeSystemEvents: false);
    addTearDown(instance.dispose);
    return instance;
  }

  setUp(() {
    api.outcomes.clear();
    api.ipcEvents.clear();
    api.receivedSamples.clear();
    api.connectedReply = unchanged;
    api.messageReplies.clear();
    api.claims.clear();
    api.available.clear();
    api.systemReports.clear();
    api.next = null;
  });
  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    messenger.setMockMethodCallHandler(channel, null);
  });

  test('目录与本地通信端口原样传递参数', () async {
    final calls = <MethodCall>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return switch (call.method) {
        'bundleExecutablePath' => '/synthetic/helper',
        'pickDirectory' => 'dir-42',
        _ => null,
      };
    });
    final bytes = Uint8List.fromList([0, 255, 13]);
    final writeBytes = Uint8List.fromList(bytes);
    final sendBytes = Uint8List.fromList(bytes);
    final tokens = List.generate(8, (i) => token - BigInt.from(i));
    api.available.addAll([tokens[2], tokens[5]]);
    await host().run(
      reply([
        EffectView.bundleExecutablePath(token: tokens[0], name: 'helper'),
        EffectView.pickDirectory(
          token: tokens[1],
          suggestedPath: '/synthetic/pick',
        ),
        EffectView.writeDirectoryFile(
          token: tokens[2],
          dirRef: 'dir-42',
          fileName: 'sample',
          bytes: writeBytes,
        ),
        EffectView.deleteDirectoryFile(
          token: tokens[3],
          dirRef: 'dir-42',
          fileName: 'sample',
        ),
        EffectView.localIpcListen(token: tokens[4], endpoint: 'ep'),
        EffectView.localIpcSend(
          token: tokens[5],
          connectionId: 'c-42',
          bytes: sendBytes,
        ),
        EffectView.localIpcClose(token: tokens[6], connectionId: 'c-42'),
        EffectView.localIpcStop(token: tokens[7], endpoint: 'ep'),
      ]),
    );
    expect(api.outcomes, [
      OutcomeInput.bundleExecutablePathResolved(
        token: tokens[0],
        path: '/synthetic/helper',
      ),
      OutcomeInput.directoryPicked(token: tokens[1], dirRef: 'dir-42'),
      OutcomeInput.directoryFileWritten(token: tokens[2]),
      OutcomeInput.directoryFileDeleted(token: tokens[3]),
      OutcomeInput.localIpcListening(token: tokens[4]),
      OutcomeInput.localIpcSent(token: tokens[5]),
      OutcomeInput.localIpcClosed(token: tokens[6]),
      OutcomeInput.localIpcStopped(token: tokens[7]),
    ]);
    expect(api.claims, [tokens[2], tokens[5]]);
    expect(writeBytes, Uint8List(3));
    expect(sendBytes, Uint8List(3));
    expect(calls.map((c) => [c.method, c.arguments]), [
      [
        'bundleExecutablePath',
        {'name': 'helper'},
      ],
      [
        'pickDirectory',
        {'suggestedPath': '/synthetic/pick'},
      ],
      [
        'writeDirectoryFile',
        {'dirRef': 'dir-42', 'fileName': 'sample', 'bytes': bytes},
      ],
      [
        'deleteDirectoryFile',
        {'dirRef': 'dir-42', 'fileName': 'sample'},
      ],
      [
        'localIpcListen',
        {'endpoint': 'ep'},
      ],
      [
        'localIpcSend',
        {'connectionId': 'c-42', 'bytes': bytes},
      ],
      [
        'localIpcClose',
        {'connectionId': 'c-42'},
      ],
      [
        'localIpcStop',
        {'endpoint': 'ep'},
      ],
    ]);
  });

  test('取消选目录、畸形返回和平台失败分别交回 Rust', () async {
    var picks = 0;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'pickDirectory') return picks++ == 0 ? null : 4;
      if (call.method == 'bundleExecutablePath') return '';
      throw PlatformException(
        code: 'permissionDenied',
        details: {'domain': 'posix', 'code': 13},
      );
    });
    await host().run(
      reply([
        EffectView.pickDirectory(token: token, suggestedPath: 'p'),
        EffectView.pickDirectory(token: token, suggestedPath: 'p'),
        EffectView.bundleExecutablePath(token: token, name: 'n'),
        EffectView.localIpcListen(token: token, endpoint: 'ep'),
      ]),
    );
    expect(api.outcomes, [
      OutcomeInput.directoryPicked(token: token),
      OutcomeInput.directoryPicked(token: token, error: FileErrorView.io),
      OutcomeInput.bundleExecutablePathResolved(
        token: token,
        error: FileErrorView.io,
      ),
      OutcomeInput.localIpcListening(
        token: token,
        error: FileErrorView.permissionDenied,
        systemError: const SystemErrorView(
          domain: SystemErrorDomainView.posix,
          code: 13,
        ),
      ),
    ]);
  });

  test('撤销目录写入和发送均清空缓冲，丢帧交回原操作号', () async {
    final calls = <String>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      return null;
    });
    final file = Uint8List.fromList([1, 2]);
    final frame = Uint8List.fromList([3, 4]);
    await host().run(
      reply([
        EffectView.writeDirectoryFile(
          token: token,
          dirRef: 'dir',
          fileName: 'f',
          bytes: file,
        ),
        EffectView.localIpcSend(token: token, connectionId: 'id', bytes: frame),
      ]),
    );
    expect(calls, isEmpty);
    expect(file, Uint8List(2));
    expect(frame, Uint8List(2));
    expect(api.outcomes, [
      OutcomeInput.localIpcSent(
        token: token,
        error: FileErrorView.invalidReference,
      ),
    ]);
  });

  testWidgets('子窗口请求监听，主窗口按到达次序转发连接和消息', (t) async {
    const events = EventChannel('keelune/platform/events');
    late MockStreamHandlerEventSink sink;
    messenger.setMockStreamHandler(
      events,
      MockStreamHandler.inline(
        onListen: (_, events) {
          sink = events;
        },
      ),
    );
    var pick = Completer<Object?>();
    final sent = <int>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'pickOpenFile') return await pick.future;
      if (call.method == 'localIpcSend') {
        sent.add((call.arguments['bytes'] as Uint8List).single);
      }
      return null;
    });
    const platform = PlatformChannel();
    final main = EffectHost(platform);
    final settings = host(platform);
    await t.pump();
    await settings.run(
      reply([EffectView.localIpcListen(token: token, endpoint: 'ep')]),
    );
    api.connectedReply = reply([
      EffectView.pickOpenFile(token: token, extensions: []),
    ]);
    for (final sample in [6, 9]) {
      final sendToken = BigInt.from(sample);
      api.available.add(sendToken);
      api.messageReplies.add(
        reply([
          EffectView.localIpcSend(
            token: sendToken,
            connectionId: 'c1',
            bytes: Uint8List.fromList([sample]),
          ),
        ]),
      );
    }
    sink.success({
      'event': 'localIpcConnected',
      'connectionId': 'c1',
      'peer': 'p1',
    });
    await t.pump();
    sink.success({
      'event': 'localIpcMessage',
      'connectionId': 'c1',
      'bytes': Uint8List.fromList([0, 255]),
    });
    sink.success({
      'event': 'localIpcMessage',
      'connectionId': 'c1',
      'bytes': Uint8List.fromList([254]),
    });
    await t.pump();
    expect(api.ipcEvents, ['connected/c1/p1', 'message/c1', 'message/c1']);
    expect(api.receivedSamples, [
      [0, 255],
      [254],
    ]);
    expect(sent, isEmpty);
    expect(api.outcomes, [OutcomeInput.localIpcListening(token: token)]);
    pick.complete(null);
    await main.drain();
    expect(sent, [6, 9]);

    // Dispatch a second reply while an earlier native effect is pending.
    // Rust receives disconnect immediately and can revoke the queued send.
    pick = Completer<Object?>();
    final revoked = BigInt.from(25);
    api.available.add(revoked);
    api.messageReplies.addAll([
      reply([EffectView.pickOpenFile(token: token, extensions: [])]),
      reply([
        EffectView.localIpcSend(
          token: revoked,
          connectionId: 'c1',
          bytes: Uint8List.fromList([8]),
        ),
      ]),
    ]);
    for (final sample in [1, 2]) {
      sink.success({
        'event': 'localIpcMessage',
        'connectionId': 'c1',
        'bytes': Uint8List.fromList([sample]),
      });
    }
    sink.success({'event': 'localIpcDisconnected', 'connectionId': 'c1'});
    await t.pump();
    expect(api.ipcEvents.last, 'disconnected/c1');
    api.available.remove(revoked);
    pick.complete(null);
    await main.drain();
    expect(
      api.outcomes.last,
      OutcomeInput.localIpcSent(
        token: revoked,
        error: FileErrorView.invalidReference,
      ),
    );
    expect(sent, [6, 9]);
    main.dispose();
    sink.success({'event': 'localIpcDisconnected', 'connectionId': 'c2'});
    await t.pump();
    expect(api.ipcEvents, hasLength(6));
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  test('设置窗口仅在指定分类时收到参数，业务菜单保留命令引用', () async {
    final calls = <MethodCall>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return null;
    });
    const platform = PlatformChannel();
    await platform.openWindow('settingsMain', 'settings', title: 'Settings');
    await platform.openWindow(
      'settingsMain',
      'settings',
      title: 'Settings',
      argument: 'vault-general',
    );
    await platform.setMenuItems(
      {'save': true},
      references: {'save': 'synthetic-ref'},
    );
    expect((calls[0].arguments as Map).containsKey('argument'), isFalse);
    expect(calls[1].arguments['argument'], 'vault-general');
    expect(calls[2].arguments, {
      'items': [
        {'id': 'save', 'enabled': true, 'reference': 'synthetic-ref'},
      ],
    });
  });

  test('隐藏和重开主窗口分别转发一次，常驻菜单按原顺序安装和移除', () async {
    final calls = <MethodCall>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return null;
    });
    const item = StatusItemView(
      header: 'synthetic',
      actions: [
        StatusItemActionView(id: 'opaque', title: 'Open', enabled: true),
      ],
    );
    await host().run(
      reply(const [
        EffectView.setStatusItem(item: item),
        EffectView.hideWindow(),
        EffectView.activateWindow(),
        EffectView.setStatusItem(),
      ]),
    );
    expect(calls.map((call) => call.method), [
      'setStatusItem',
      'hideWindow',
      'activateWindow',
      'setStatusItem',
    ]);
    expect(calls.first.arguments, {
      'header': 'synthetic',
      'actions': [
        {'id': 'opaque', 'title': 'Open', 'enabled': true},
      ],
    });
    expect(calls.last.arguments, isNull);
  });

  test('同一复制指令只领取一次，撤销的指令不触发系统调用', () async {
    final calls = <MethodCall>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return 'owner';
    });
    final instance = host();
    final bytes = Uint8List.fromList([2]);
    final copy = EffectView.clipboardWrite(
      token: token,
      text: 'synthetic',
      concealed: true,
    );
    await instance.run(
      reply([
        copy,
        EffectView.openUrl(token: token, url: 'https://example.invalid'),
        EffectView.atomicReplace(
          token: token,
          reference: 'original',
          bytes: Uint8List.fromList([1]),
        ),
        EffectView.writeNewFile(
          token: token,
          grant: 'destination',
          bytes: bytes,
        ),
        EffectView.keychainPut(
          token: token,
          account: 'account',
          policy: 'policy',
          bytes: Uint8List.fromList([3]),
        ),
      ]),
    );
    expect(calls, isEmpty);
    expect(bytes, Uint8List(1));
    expect(api.outcomes, isEmpty);
    api.available.add(token);
    await instance.run(reply([copy, copy]));
    expect(calls.single.method, 'clipboardWrite');
    expect(calls.single.arguments, {'text': 'synthetic', 'concealed': true});
    expect(
      api.outcomes.single,
      OutcomeInput.clipboardWritten(token: token, clipboardToken: 'owner'),
    );
  });

  test('网址交给平台一次，系统拒绝时交回原操作号', () async {
    final platform = _Platform();
    final instance = host(platform);
    const url = 'https://workspace.example.invalid/';
    final open = EffectView.openUrl(token: token, url: url);
    api.available.add(token);
    await instance.run(reply([open, open]));
    expect(platform.calls, [url]);
    expect(
      api.outcomes.single,
      OutcomeInput.urlOpened(token: token, opened: false),
    );
  });

  test('回执发出的后续指令加入 FIFO 队尾', () async {
    final calls = <String>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add((call.arguments as Map)['reference'] as String);
      return {
        'bytes': Uint8List.fromList([7]),
      };
    });
    EffectView read(int id) => EffectView.readFile(
      token: BigInt.from(id),
      reference: '$id',
      maxBytes: BigInt.one,
    );
    api.next = (outcome) => switch (outcome) {
      OutcomeInput_FileRead(:final token) when token == BigInt.one => reply([
        read(3),
        read(4),
      ]),
      OutcomeInput_FileRead(:final token) when token == BigInt.two => reply([
        read(5),
      ]),
      _ => unchanged,
    };
    await host().run(reply([read(1), read(2)]));
    expect(calls, ['1', '2', '3', '4', '5']);
    for (final receipt in api.outcomes.whereType<OutcomeInput_FileRead>()) {
      expect(receipt.read?.bytes, Uint8List(1));
    }
  });

  for (final replace in [true, false]) {
    for (final (label, native, expected) in <(String, Object?, FileErrorView?)>[
      (
        '验证回执',
        {
          'reference': 'created',
          'displayName': 'Synthetic',
          'identity': {'scope': 'volume', 'value': 'new'},
        },
        null,
      ),
      ('通道丢失', 'connectionLost', FileErrorView.outcomeUncertain),
      ('损坏回执', {'identity': 3}, FileErrorView.outcomeUncertain),
      ('未知写入结果', 'outcomeUncertain', FileErrorView.outcomeUncertain),
      ('拒绝权限', 'permissionDenied', FileErrorView.permissionDenied),
      ('文件不存在', 'notFound', FileErrorView.notFound),
      ('文件已存在', 'alreadyExists', FileErrorView.alreadyExists),
      ('写入前失败', 'io', FileErrorView.io),
      ('能力缺失', 'unsupported', FileErrorView.unsupported),
    ]) {
      test('${replace ? '替换' : '新建'}：$label', () async {
        final bytes = Uint8List.fromList([17, 32, 51]);
        api.available.add(token);
        messenger.setMockMethodCallHandler(channel, (call) async {
          expect(call.method, replace ? 'atomicReplace' : 'writeNewFile');
          expect(call.arguments, {
            if (replace) 'reference': 'original' else 'grant': 'new',
            'bytes': [17, 32, 51],
          });
          if (native is String) throw PlatformException(code: native);
          if (replace && expected == null) return (native as Map)['identity'];
          return native;
        });
        await host().run(
          reply([
            if (replace)
              EffectView.atomicReplace(
                token: token,
                reference: 'original',
                bytes: bytes,
              )
            else
              EffectView.writeNewFile(token: token, grant: 'new', bytes: bytes),
          ]),
        );
        const identity = FileIdentityView(scope: 'volume', value: 'new');
        expect(
          api.outcomes.single,
          replace
              ? OutcomeInput.fileReplaced(
                  token: token,
                  error: expected,
                  identity: expected == null ? identity : null,
                )
              : OutcomeInput.newFileWritten(
                  token: token,
                  error: expected,
                  created: expected == null
                      ? const CreatedFileView(
                          reference: 'created',
                          displayName: 'Synthetic',
                          identity: identity,
                        )
                      : null,
                ),
        );
        expect(bytes, Uint8List(3));
      });
    }
  }

  for (final (method, native, effect, expected) in [
    (
      'readFile',
      {
        'bytes': Uint8List.fromList([7]),
        'writable': true,
      },
      EffectView.readFile(
        token: token,
        reference: 'file',
        maxBytes: BigInt.one,
      ),
      OutcomeInput.fileRead(
        token: token,
        read: FileReadView(bytes: Uint8List.fromList([7]), writable: true),
      ),
    ),
    (
      'keychainGet',
      Uint8List.fromList([7]),
      EffectView.keychainGet(token: token, account: 'test', prompt: 'test'),
      OutcomeInput.keychainRead(token: token, bytes: Uint8List.fromList([7])),
    ),
    (
      'readFile',
      {
        'bytes': Uint8List.fromList([7]),
        'identity': 3,
      },
      EffectView.readFile(
        token: token,
        reference: 'file',
        maxBytes: BigInt.one,
      ),
      OutcomeInput.fileRead(token: token, error: FileErrorView.io),
    ),
  ]) {
    test(
      '$method 的只读通道回包仍交付后续事件：${expected is OutcomeInput_FileRead && expected.read == null ? '无效' : '有效'}',
      () async {
        const codec = StandardMethodCodec();
        messenger.setMockMessageHandler(channel.name, (message) async {
          expect(codec.decodeMethodCall(message).method, method);
          return codec.encodeSuccessEnvelope(native).asUnmodifiableView();
        });
        const event = EventView.clipboardCleared();
        api.next = (outcome) {
          if (expected is OutcomeInput_FileRead && expected.read != null) {
            expect(
              outcome,
              isA<OutcomeInput_FileRead>()
                  .having((value) => value.token, 'token', token)
                  .having((value) => value.error, 'error', isNull)
                  .having((value) => value.read?.bytes, 'bytes', [7])
                  .having((value) => value.read?.writable, 'writable', isTrue)
                  .having((value) => value.read?.identity, 'identity', isNull),
            );
          } else {
            expect(outcome, expected);
          }
          return const ReplyView(changed: true, effects: [], events: [event]);
        };
        expect(await host().run(reply([effect])), [event]);
        expect(api.outcomes, hasLength(1));
      },
    );
  }

  for (final method in ['atomicReplace', 'writeNewFile', 'keychainPut']) {
    test('$method 的只读指令字节不阻断回执', () async {
      final bytes = Uint8List.fromList([7]).asUnmodifiableView();
      api.available.add(token);
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect(call.method, method);
        expect((call.arguments as Map)['bytes'], [7]);
        return method == 'writeNewFile'
            ? {'reference': 'new', 'displayName': 'Synthetic'}
            : null;
      });
      final (effect, expected) = switch (method) {
        'atomicReplace' => (
          EffectView.atomicReplace(
            token: token,
            reference: 'file',
            bytes: bytes,
          ),
          OutcomeInput.fileReplaced(token: token),
        ),
        'writeNewFile' => (
          EffectView.writeNewFile(token: token, grant: 'grant', bytes: bytes),
          OutcomeInput.newFileWritten(
            token: token,
            created: const CreatedFileView(
              reference: 'new',
              displayName: 'Synthetic',
            ),
          ),
        ),
        _ => (
          EffectView.keychainPut(
            token: token,
            account: 'test',
            policy: 'biometryCurrentSet',
            bytes: bytes,
          ),
          OutcomeInput.keychainStored(token: token),
        ),
      };
      await host().run(reply([effect]));
      expect(api.outcomes, [expected]);
    });
  }

  test('读取失败只转发已登记的系统错误域与整数码', () async {
    Object? details;
    messenger.setMockMethodCallHandler(channel, (_) async {
      throw PlatformException(code: 'permissionDenied', details: details);
    });
    final instance = host();
    final read = reply([
      EffectView.readFile(
        token: token,
        reference: 'synthetic',
        maxBytes: BigInt.one,
      ),
    ]);
    for (final sample in [
      {'domain': 'posix', 'code': 13, 'message': 'synthetic-extra'},
      {'domain': 'synthetic-unknown', 'code': 13},
      {'domain': 'posix', 'code': 'synthetic-text'},
      {'domain': 'posix', 'code': 1 << 32},
    ]) {
      details = sample;
      await instance.run(read);
    }
    final generic = OutcomeInput.fileRead(
      token: token,
      error: FileErrorView.permissionDenied,
    );
    expect(api.outcomes, [
      OutcomeInput.fileRead(
        token: token,
        error: FileErrorView.permissionDenied,
        systemError: const SystemErrorView(
          domain: SystemErrorDomainView.posix,
          code: 13,
        ),
      ),
      generic,
      generic,
      generic,
    ]);
  });

  test('读取通道丢失时报告读取失败', () async {
    messenger.setMockMethodCallHandler(
      channel,
      (_) async => throw PlatformException(code: 'connectionLost'),
    );
    await host().run(
      reply([
        EffectView.readFile(
          token: token,
          reference: 'original',
          maxBytes: BigInt.one,
        ),
      ]),
    );
    expect(
      api.outcomes.single,
      OutcomeInput.fileRead(token: token, error: FileErrorView.io),
    );
  });

  test('钥匙串写入后清零，枚举和删除失败如实回报', () async {
    final bytes = Uint8List.fromList([9]);
    api.available.add(token);
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'keychainPut') {
        expect(call.arguments, {
          'account': 'synthetic',
          'policy': 'biometryCurrentSet',
          'bytes': [9],
        });
        return null;
      }
      throw PlatformException(code: 'failed');
    });
    await host().run(
      reply([
        EffectView.keychainPut(
          token: token,
          account: 'synthetic',
          policy: 'biometryCurrentSet',
          bytes: bytes,
        ),
        EffectView.keychainList(token: BigInt.one),
        EffectView.keychainDelete(token: BigInt.two, account: 'orphan'),
      ]),
    );
    expect(bytes, Uint8List(1));
    expect(api.outcomes, [
      OutcomeInput.keychainStored(token: token),
      OutcomeInput.keychainListed(
        token: BigInt.one,
        error: KeychainErrorView.failed,
      ),
      OutcomeInput.keychainDeleted(
        token: BigInt.two,
        error: KeychainErrorView.failed,
      ),
    ]);
  });

  test('剪贴板清除回执区分已清除和内容已更换', () async {
    var cleared = true;
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'clipboardClearIfToken');
      expect(call.arguments, {
        'clipboardToken': cleared ? 'owner' : 'old-owner',
      });
      return cleared;
    });
    final instance = host();
    await instance.run(
      reply([
        EffectView.clipboardClearIfToken(token: token, clipboardToken: 'owner'),
      ]),
    );
    cleared = false;
    await instance.run(
      reply([
        EffectView.clipboardClearIfToken(
          token: BigInt.two,
          clipboardToken: 'old-owner',
        ),
      ]),
    );
    expect(api.outcomes, [
      OutcomeInput.clipboardCleared(
        token: token,
        result: ClipboardClearResultView.cleared,
      ),
      OutcomeInput.clipboardCleared(
        token: BigInt.two,
        result: ClipboardClearResultView.ownerChanged,
      ),
    ]);
  });

  test('剪贴板清除失败仍向 Rust 返回回执', () async {
    messenger.setMockMethodCallHandler(channel, (_) async {
      throw PlatformException(
        code: 'io',
        details: {'domain': 'posix', 'code': 5},
      );
    });
    await host().run(
      reply([
        EffectView.clipboardClearIfToken(token: token, clipboardToken: 'owner'),
      ]),
    );
    expect(
      api.outcomes.single,
      OutcomeInput.clipboardCleared(
        token: token,
        result: ClipboardClearResultView.failed,
        systemError: const SystemErrorView(
          domain: SystemErrorDomainView.posix,
          code: 5,
        ),
      ),
    );
  });

  test('剪贴板清除响应缺失或无效时返回失败', () async {
    final instance = host();
    for (final response in [null, 'invalid']) {
      messenger.setMockMethodCallHandler(channel, (_) async => response);
      await instance.run(
        reply([
          EffectView.clipboardClearIfToken(
            token: token,
            clipboardToken: 'owner',
          ),
        ]),
      );
    }
    expect(
      api.outcomes,
      List.filled(
        2,
        OutcomeInput.clipboardCleared(
          token: token,
          result: ClipboardClearResultView.failed,
        ),
      ),
    );
  });

  test('复制失败不伪造剪贴板所有权', () async {
    api.available.add(token);
    messenger.setMockMethodCallHandler(
      channel,
      (_) async => throw PlatformException(code: 'io'),
    );
    await host().run(
      reply([
        EffectView.clipboardWrite(
          token: token,
          text: 'synthetic',
          concealed: true,
        ),
      ]),
    );
    expect(api.outcomes.single, OutcomeInput.clipboardWritten(token: token));
  });

  for (final platform in [
    TargetPlatform.macOS,
    TargetPlatform.windows,
    TargetPlatform.linux,
  ]) {
    test('$platform 两台引擎均刷新，只有发起引擎执行面板并交回回执', () async {
      debugDefaultTargetPlatformOverride = platform;
      final mainChanges = StreamController<void>.broadcast();
      final settingsChanges = StreamController<void>.broadcast();
      addTearDown(mainChanges.close);
      addTearDown(settingsChanges.close);
      final mainPlatform = _Platform(
        peer: mainChanges.stream,
        send: () => settingsChanges.add(null),
      );
      final settingsPlatform = _Platform(
        peer: settingsChanges.stream,
        send: () => mainChanges.add(null),
      );
      final main = host(mainPlatform);
      final settings = host(settingsPlatform);
      var mainReads = 0, settingsReads = 0;
      addTearDown(main.changes.listen((_) => mainReads++).cancel);
      addTearDown(settings.changes.listen((_) => settingsReads++).cancel);
      await main.run(reply([], changed: true));
      await Future<void>.delayed(Duration.zero);
      expect((mainReads, settingsReads), (1, 1));
      final pending = settings.run(
        reply([
          EffectView.pickOpenFile(token: token, extensions: ['kdbx']),
        ], changed: true),
      );
      await Future<void>.delayed(Duration.zero);
      expect((mainReads, settingsReads), (2, 2));
      expect(mainPlatform.calls, ['stateChanged']);
      expect(settingsPlatform.calls, ['stateChanged', 'kdbx']);
      var drained = false;
      final closing = settings.drain().then((_) => drained = true);
      await Future<void>.delayed(Duration.zero);
      expect(drained, isFalse);
      settingsPlatform.picked.complete(null);
      await pending;
      await closing;
      expect(api.outcomes.single, OutcomeInput.openFilePicked(token: token));
    });
  }

  testWidgets('同时设置多个唤醒时间时执行最近的截止', (t) async {
    final instance = host();
    final now = BigInt.from(DateTime.now().millisecondsSinceEpoch);
    await instance.run(
      reply([
        EffectView.wakeAt(atMs: now + BigInt.from(60000)),
        EffectView.wakeAt(atMs: now + BigInt.from(5000)),
        EffectView.wakeAt(atMs: now + BigInt.from(40000)),
      ]),
    );
    await t.pump(const Duration(seconds: 6));
    expect(api.outcomes, [const OutcomeInput.woke()]);
    await instance.run(
      reply([EffectView.wakeAt(atMs: now + BigInt.from(10000))]),
    );
    await t.pump(const Duration(seconds: 11));
    expect(api.outcomes, hasLength(2));
  });

  testWidgets('转发系统唤醒，释放宿主时取消计时器', (t) async {
    final stream = StreamController<String>.broadcast();
    final platform = _Platform(system: stream.stream);
    final instance = EffectHost(platform);
    host(platform); // 设置窗口仅订阅跨窗刷新。
    addTearDown(stream.close);
    stream.add('didWake');
    await t.pump();
    expect(api.systemReports, [SystemEventView.didWake]);
    await instance.run(
      reply([
        EffectView.wakeAt(
          atMs: BigInt.from(DateTime.now().millisecondsSinceEpoch + 500),
        ),
      ]),
    );
    instance.dispose();
    await t.pump(const Duration(seconds: 1));
    expect(api.outcomes, isEmpty);
  });
}
