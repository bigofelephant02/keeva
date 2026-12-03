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
    api.claims.clear();
    api.available.clear();
    api.systemReports.clear();
    api.next = null;
  });
  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    messenger.setMockMethodCallHandler(channel, null);
  });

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
