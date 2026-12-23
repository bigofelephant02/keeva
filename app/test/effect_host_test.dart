import 'dart:async';

import 'package:flutter/foundation.dart'
    show TargetPlatform, debugDefaultTargetPlatformOverride, debugPrint;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keeva/host/effect_host.dart';
import 'package:keeva/pages/shared/core_labels.dart';
import 'package:keeva/platform/platform_channel.dart';
import 'package:keeva/src/rust/api/access.dart';
import 'package:keeva/src/rust/api/session_views.dart';
import 'package:keeva/src/rust/frb_generated.dart';

import 'support/access_fixture.dart';

class _Reports extends AccessFixture {
  final outcomes = <OutcomeInput>[];
  final claims = <BigInt>[];
  final available = <BigInt>{};
  final httpTasks = <({BigInt token, BigInt nowMs})>[];
  FutureOr<ReplyView> Function(BigInt token)? nextHttpTask;
  FutureOr<ReplyView> Function(OutcomeInput)? next;
  final contextualDrops = <(String, DropContextView?)>[];
  ReplyView? dropReply;

  @override
  ReplyView crateApiAccessFileDropped({
    required String handle,
    DropContextView? context,
  }) {
    contextualDrops.add((handle, context));
    return dropReply ?? unchanged;
  }

  final ipcEvents = <String>[];
  ReplyView connectedReply = unchanged;
  final messageReplies = <ReplyView>[];
  final receivedSamples = <List<int>>[];
  FutureOr<ReplyView> Function()? nextMessage;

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
  Future<ReplyView> crateApiAutofillAutofillLocalMessage({
    required String connectionId,
    required List<int> bytes,
    required BigInt nowMs,
  }) async {
    ipcEvents.add('message/$connectionId');
    receivedSamples.add(List.of(bytes));
    return nextMessage?.call() ??
        (messageReplies.isEmpty ? unchanged : messageReplies.removeAt(0));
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
  Future<ReplyView> crateApiSessionRunHttpTask({
    required BigInt token,
    required BigInt nowMs,
  }) async {
    httpTasks.add((token: token, nowMs: nowMs));
    return nextHttpTask?.call(token) ?? unchanged;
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
    this.drops = const Stream.empty(),
    this.local = const Stream.empty(),
    this.useChannelPick = false,
    this.onAtomicReplace,
    this.onWriteNewFile,
  });
  final Stream<LocalIpcEvent> local;
  final Stream<DroppedFile> drops;
  final Stream<void> peer;
  final VoidCallback? send;
  final Stream<String> system;
  final bool useChannelPick;
  final Future<FileIdentity?> Function()? onAtomicReplace;
  final Future<PlatformCreatedFile> Function()? onWriteNewFile;
  final picked = Completer<PickedFile?>();
  final calls = <String>[];

  @override
  Stream<String> systemEvents() => system;
  @override
  Stream<DroppedFile> fileDrops() => drops;
  @override
  Stream<LocalIpcEvent> localIpcEvents() => local;
  @override
  Stream<void> stateChanges() => peer;
  @override
  Future<void> notifyStateChanged() async {
    calls.add('stateChanged');
    send?.call();
  }

  @override
  Future<PickedFile?> pickOpenFile(List<String> extensions) {
    if (useChannelPick) return super.pickOpenFile(extensions);
    calls.add(extensions.join(','));
    return picked.future;
  }

  @override
  Future<bool> openUrl(String url) async {
    calls.add(url);
    return false;
  }

  @override
  Future<FileIdentity?> atomicReplace(String reference, Uint8List bytes) =>
      onAtomicReplace != null
      ? onAtomicReplace!()
      : super.atomicReplace(reference, bytes);

  @override
  Future<PlatformCreatedFile> writeNewFile(String grant, Uint8List bytes) =>
      onWriteNewFile != null
      ? onWriteNewFile!()
      : super.writeNewFile(grant, bytes);
}

class _DropHost extends EffectHost {
  _DropHost(super.platform);

  final tasks = <Future<List<EventView>>>[];

  @override
  Future<List<EventView>> run(FutureOr<ReplyView> response) {
    final task = super.run(response);
    tasks.add(task);
    return task;
  }
}

ReplyView reply(List<EffectView> effects, {bool changed = false}) =>
    ReplyView(changed: changed, effects: effects, events: const []);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final api = _Reports();
  RustLib.initMock(api: api);
  final token = BigInt.parse('18446744073709551614');
  const channel = MethodChannel('keeva/platform');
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
    api.nextMessage = null;
    api.claims.clear();
    api.available.clear();
    api.httpTasks.clear();
    api.nextHttpTask = null;
    api.systemReports.clear();
    api.intents.clear();
    api.next = null;
    api.contextualDrops.clear();
    api.dropReply = null;
  });
  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    messenger.setMockMethodCallHandler(channel, null);
  });

  test('异步 IPC 保持解码顺序且断连立即进入 Rust', () async {
    final events = StreamController<LocalIpcEvent>(sync: true);
    addTearDown(events.close);
    final main = EffectHost(_Platform(local: events.stream));
    addTearDown(main.dispose);
    final gate = Completer<ReplyView>();
    api.nextMessage = () => gate.future;
    final first = Uint8List.fromList([7, 19]);
    final second = Uint8List.fromList([23]);
    events.add(LocalIpcMessage('ordered', first));
    events.add(LocalIpcMessage('ordered', second));
    events.add(const LocalIpcDisconnected('ordered'));
    expect(api.ipcEvents, ['message/ordered', 'disconnected/ordered']);
    expect(api.receivedSamples.length, 1);
    var drained = false;
    final pendingDrain = main.drain().then((_) => drained = true);
    await Future<void>.value();
    expect(drained, isFalse);
    expect(first.any((byte) => byte != 0), isTrue);
    api.nextMessage = null;
    gate.complete(unchanged);
    await pendingDrain;
    expect(api.ipcEvents, [
      'message/ordered',
      'disconnected/ordered',
      'message/ordered',
    ]);
    expect(api.receivedSamples.length, 2);
    expect(first.every((byte) => byte == 0), isTrue);
    expect(second.every((byte) => byte == 0), isTrue);
    expect(drained, isTrue);
  });

  test('fileDropped bridge synchronously accepts drop intent', () {
    final response = fileDropped(
      handle: 'synthetic-ordered-drop',
      context: const DropContextView.totpSetup(
        session: 'synthetic-session',
        revision: 'opaque-revision',
      ),
    );
    expect(response, isA<ReplyView>());
  });

  testWidgets('拖入上下文只在当前注册作用域内转发', (t) async {
    const events = EventChannel('keeva/platform/events');
    late MockStreamHandlerEventSink sink;
    messenger.setMockStreamHandler(
      events,
      MockStreamHandler.inline(
        onListen: (_, events) {
          sink = events;
        },
      ),
    );
    final instance = EffectHost(const PlatformChannel());
    addTearDown(instance.dispose);
    await t.pump();
    Future<void> drop(String handle) async {
      sink.success({'event': 'fileDropped', 'handle': handle});
      await t.pump();
      await instance.drain();
    }

    await drop('default');
    const context = DropContextView.totpSetup(
      session: 'synthetic-session',
      revision: 'opaque-revision',
    );
    final dispose = instance.pushDropContext(context);
    await drop('setup');
    dispose();
    dispose();
    await drop('disposed');
    expect(api.contextualDrops, [
      ('default', null),
      ('setup', context),
      ('disposed', null),
    ]);
  });

  test('旧拖入作用域的释放器不清除较新注册', () async {
    final drops = StreamController<DroppedFile>(sync: true);
    addTearDown(drops.close);
    final instance = _DropHost(_Platform(drops: drops.stream));
    addTearDown(instance.dispose);
    const older = DropContextView.totpSetup(session: 'a', revision: 'r-a');
    const newer = DropContextView.totpSetup(session: 'b', revision: 'r-b');
    final oldTasks = <Future<List<EventView>>>[];
    final newTasks = <Future<List<EventView>>>[];
    final releaseOld = instance.pushDropContext(older, onDrop: oldTasks.add);
    final releaseNew = instance.pushDropContext(newer, onDrop: newTasks.add);
    releaseOld();
    releaseOld();
    drops.add(const DroppedFile('new-owner'));
    await instance.drain();
    releaseNew();
    drops.add(const DroppedFile('default'));
    await instance.drain();
    expect(api.contextualDrops, [('new-owner', newer), ('default', null)]);
    expect(oldTasks, isEmpty);
    expect(newTasks, hasLength(1));
    expect(identical(newTasks.single, instance.tasks.first), isTrue);
  });

  test('拖入观察者收到原 run 任务且等待其原回执', () async {
    final drops = StreamController<DroppedFile>(sync: true);
    addTearDown(drops.close);
    final instance = _DropHost(_Platform(drops: drops.stream));
    addTearDown(instance.dispose);
    final pending = Completer<ReplyView>();
    final reporting = Completer<void>();
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'clipboardReadImage');
      return Uint8List.fromList([7, 19]);
    });
    api.dropReply = reply([
      EffectView.clipboardReadImage(
        token: token,
        maxEdgePx: 1024,
        maxBytes: BigInt.from(262144),
      ),
    ]);
    api.next = (_) {
      reporting.complete();
      return pending.future;
    };
    final observed = <Future<List<EventView>>>[];
    instance.pushDropContext(
      const DropContextView.access(),
      onDrop: observed.add,
    );
    drops.add(const DroppedFile('opaque-handle'));
    expect(observed, hasLength(1));
    expect(identical(observed.single, instance.tasks.single), isTrue);
    var finished = false;
    final completion = observed.single.then((events) {
      finished = true;
      return events;
    });
    await reporting.future;
    expect(finished, isFalse);
    const event = EventView.clipboardCleared();
    pending.complete(
      const ReplyView(changed: false, effects: [], events: [event]),
    );
    expect(await completion, [event]);
    expect(api.contextualDrops, [
      ('opaque-handle', const DropContextView.access()),
    ]);
  });

  test('H-05/H-06 图片端口原样转发参数和操作号', () async {
    final calls = <MethodCall>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return Uint8List.fromList([7, 19]);
    });
    final tokens = [token, token - BigInt.one, token - BigInt.two];
    var reported = 0;
    api.next = (outcome) {
      expect(
        outcome,
        reported == 0
            ? OutcomeInput.clipboardImageRead(
                token: tokens[reported],
                bytes: Uint8List.fromList([7, 19]),
              )
            : OutcomeInput.screenImageCaptured(
                token: tokens[reported],
                bytes: Uint8List.fromList([7, 19]),
              ),
      );
      reported++;
      return unchanged;
    };
    await host().run(
      reply([
        EffectView.clipboardReadImage(
          token: tokens[0],
          maxEdgePx: 1536,
          maxBytes: BigInt.from(524288),
        ),
        EffectView.captureScreenImage(
          token: tokens[1],
          excludeSelf: true,
          maxEdgePx: 1024,
          maxBytes: BigInt.from(262144),
        ),
        EffectView.captureScreenImage(
          token: tokens[2],
          displayId: 42,
          excludeSelf: false,
          maxEdgePx: 2048,
          maxBytes: BigInt.from(1048576),
        ),
      ]),
    );
    expect(reported, 3);
    expect(api.claims, isEmpty);
    expect(calls.map((call) => [call.method, call.arguments]), [
      [
        'clipboardReadImage',
        {'maxEdgePx': 1536, 'maxBytes': 524288},
      ],
      [
        'captureScreenImage',
        {'excludeSelf': true, 'maxEdgePx': 1024, 'maxBytes': 262144},
      ],
      [
        'captureScreenImage',
        {
          'displayId': 42,
          'excludeSelf': false,
          'maxEdgePx': 2048,
          'maxBytes': 1048576,
        },
      ],
    ]);
  });

  for (final capture in [false, true]) {
    final method = capture ? 'captureScreenImage' : 'clipboardReadImage';
    final seam = capture ? 'H-06' : 'H-05';
    EffectView readImage() => capture
        ? EffectView.captureScreenImage(
            token: token,
            excludeSelf: true,
            maxEdgePx: 1024,
            maxBytes: BigInt.from(262144),
          )
        : EffectView.clipboardReadImage(
            token: token,
            maxEdgePx: 1024,
            maxBytes: BigInt.from(262144),
          );
    OutcomeInput failedImage(
      ImageReadErrorView error, {
      SystemErrorView? systemError,
    }) => capture
        ? OutcomeInput.screenImageCaptured(
            token: token,
            error: error,
            systemError: systemError,
          )
        : OutcomeInput.clipboardImageRead(
            token: token,
            error: error,
            systemError: systemError,
          );

    for (final (code, expected) in [
      ('empty', ImageReadErrorView.empty),
      ('tooLarge', ImageReadErrorView.tooLarge),
      ('permissionDenied', ImageReadErrorView.permissionDenied),
      ('cancelled', ImageReadErrorView.cancelled),
      ('unavailable', ImageReadErrorView.unavailable),
      ('unsupported', ImageReadErrorView.unsupported),
      ('failed', ImageReadErrorView.failed),
      ('syntheticUnknown', ImageReadErrorView.failed),
    ]) {
      test('$seam $method 原样回报 $code 和系统错误', () async {
        messenger.setMockMethodCallHandler(channel, (call) async {
          expect(call.method, method);
          throw PlatformException(
            code: code,
            details: {'domain': 'posix', 'code': 13},
          );
        });
        await host().run(reply([readImage()]));
        expect(api.outcomes, [
          failedImage(
            expected,
            systemError: const SystemErrorView(
              domain: SystemErrorDomainView.posix,
              code: 13,
            ),
          ),
        ]);
        expect(api.claims, isEmpty);
      });
    }

    test('$seam $method 缺失端口时报告 unsupported', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect(call.method, method);
        throw MissingPluginException(method);
      });
      await host().run(reply([readImage()]));
      expect(api.outcomes, [failedImage(ImageReadErrorView.unsupported)]);
      expect(api.claims, isEmpty);
    });

    for (final (label, response) in <(String, Object?)>[
      ('空回包', null),
      ('整型回包', 7),
      ('列表回包', [7, 19]),
      (
        '对象回包',
        {
          'bytes': Uint8List.fromList([7, 19]),
        },
      ),
    ]) {
      test('$seam $method 拒绝$label', () async {
        messenger.setMockMethodCallHandler(channel, (call) async {
          expect(call.method, method);
          return response;
        });
        await host().run(reply([readImage()]));
        expect(api.outcomes, [failedImage(ImageReadErrorView.failed)]);
      });
    }

    for (final throwsReport in [false, true]) {
      test('$seam $method 报告${throwsReport ? '失败' : '成功'}后清零缓冲', () async {
        messenger.setMockMethodCallHandler(channel, (call) async {
          expect(call.method, method);
          return Uint8List.fromList([7, 19]);
        });
        final reporting = Completer<void>();
        final reported = Completer<ReplyView>();
        Uint8List? receiptBytes;
        api.next = (outcome) {
          expect(
            outcome,
            capture
                ? OutcomeInput.screenImageCaptured(
                    token: token,
                    bytes: Uint8List.fromList([7, 19]),
                  )
                : OutcomeInput.clipboardImageRead(
                    token: token,
                    bytes: Uint8List.fromList([7, 19]),
                  ),
          );
          receiptBytes = switch (outcome) {
            OutcomeInput_ClipboardImageRead(:final bytes) => bytes,
            OutcomeInput_ScreenImageCaptured(:final bytes) => bytes,
            _ => null,
          };
          reporting.complete();
          return reported.future;
        };
        final running = host().run(reply([readImage()]));
        final assertion = expectLater(
          running,
          throwsReport ? throwsA(isA<StateError>()) : completes,
        );
        await reporting.future;
        expect(receiptBytes, [7, 19]);
        if (throwsReport) {
          reported.completeError(StateError('synthetic report failure'));
        } else {
          reported.complete(unchanged);
        }
        await assertion;
        expect(receiptBytes, Uint8List(2));
        expect(api.claims, isEmpty);
      });
    }
  }

  test('本地通信端口原样传递参数', () async {
    final calls = <MethodCall>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return null;
    });
    final bytes = Uint8List.fromList([0, 255, 13]);
    final sendBytes = Uint8List.fromList(bytes);
    final tokens = List.generate(4, (i) => token - BigInt.from(i));
    api.available.add(tokens[1]);
    await host().run(
      reply([
        EffectView.localIpcListen(token: tokens[0], endpoint: 'ep'),
        EffectView.localIpcSend(
          token: tokens[1],
          connectionId: 'c-42',
          bytes: sendBytes,
        ),
        EffectView.localIpcClose(token: tokens[2], connectionId: 'c-42'),
        EffectView.localIpcStop(token: tokens[3], endpoint: 'ep'),
      ]),
    );
    expect(api.outcomes, [
      OutcomeInput.localIpcListening(token: tokens[0]),
      OutcomeInput.localIpcSent(token: tokens[1]),
      OutcomeInput.localIpcClosed(token: tokens[2]),
      OutcomeInput.localIpcStopped(token: tokens[3]),
    ]);
    expect(api.claims, [tokens[1]]);
    expect(sendBytes, Uint8List(3));
    expect(calls.map((c) => [c.method, c.arguments]), [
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

  test('本地监听失败交回系统错误', () async {
    messenger.setMockMethodCallHandler(channel, (call) async {
      throw PlatformException(
        code: 'permissionDenied',
        details: {'domain': 'posix', 'code': 13},
      );
    });
    await host().run(
      reply([EffectView.localIpcListen(token: token, endpoint: 'ep')]),
    );
    expect(api.outcomes, [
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

  test('撤销发送时不触发系统调用，清空缓冲且不伪造回执', () async {
    final calls = <String>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      return null;
    });
    final frame = Uint8List.fromList([3, 4]);
    await host().run(
      reply([
        EffectView.localIpcSend(token: token, connectionId: 'id', bytes: frame),
      ]),
    );
    expect(calls, isEmpty);
    expect(frame, Uint8List(2));
    expect(api.outcomes, isEmpty);
  });

  testWidgets('子窗口请求监听，主窗口按到达次序转发连接和消息', (t) async {
    const events = EventChannel('keeva/platform/events');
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
      api.outcomes.whereType<OutcomeInput_LocalIpcSent>().map((o) => o.token),
      [BigInt.from(6), BigInt.from(9)],
    );
    expect(api.outcomes.last, OutcomeInput.openFilePicked(token: token));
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
        {
          'id': 'save',
          'enabled': true,
          'visible': true,
          'reference': 'synthetic-ref',
        },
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
      primaryReference: 'R-primary',
      header: 'synthetic',
      actions: [
        StatusItemActionView(
          separatorBefore: false,
          id: 'opaque',
          title: 'Open',
          enabled: true,
          reference: 'R-open',
        ),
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
      'primaryReference': 'R-primary',
      'actions': [
        {
          'id': 'opaque',
          'title': 'Open',
          'enabled': true,
          'reference': 'R-open',
          'separatorBefore': false,
        },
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

  test('网页授权原样转发参数、回调和操作号', () async {
    final calls = <MethodCall>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return 'keeva-synthetic://callback?code=synthetic';
    });
    await host().run(
      reply([
        EffectView.openWebAuth(
          token: token,
          authUrl: 'https://auth.example.invalid/?state=synthetic',
          callbackScheme: 'keeva-synthetic',
        ),
      ]),
    );
    expect(calls.map((call) => [call.method, call.arguments]), [
      [
        'openWebAuth',
        {
          'authUrl': 'https://auth.example.invalid/?state=synthetic',
          'callbackScheme': 'keeva-synthetic',
        },
      ],
    ]);
    expect(api.outcomes, [
      OutcomeInput.webAuthOpened(
        token: token,
        callbackUrl: 'keeva-synthetic://callback?code=synthetic',
      ),
    ]);
    expect(api.claims, isEmpty);
  });

  test('网页授权取消回报原操作号和错误分类', () async {
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'openWebAuth');
      throw PlatformException(code: 'cancelled');
    });
    await host().run(
      reply([
        EffectView.openWebAuth(
          token: token,
          authUrl: 'https://auth.example.invalid/',
          callbackScheme: 'keeva-synthetic',
        ),
      ]),
    );
    expect(api.outcomes, [
      OutcomeInput.webAuthOpened(
        token: token,
        error: WebAuthErrorView.cancelled,
      ),
    ]);
    expect(api.claims, isEmpty);
  });

  for (final (code, expected) in [
    ('unsupported', WebAuthErrorView.unsupported),
    ('unavailable', WebAuthErrorView.unsupported),
    ('failed', WebAuthErrorView.failed),
    ('syntheticUnknown', WebAuthErrorView.failed),
  ]) {
    test('网页授权回报 $code 错误分类', () async {
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect(call.method, 'openWebAuth');
        throw PlatformException(code: code);
      });
      await host().run(
        reply([
          EffectView.openWebAuth(
            token: token,
            authUrl: 'https://auth.example.invalid/',
            callbackScheme: 'keeva-synthetic',
          ),
        ]),
      );
      expect(api.outcomes, [
        OutcomeInput.webAuthOpened(token: token, error: expected),
      ]);
      expect(api.claims, isEmpty);
    });
  }

  test('网页授权缺失端口回报 unsupported', () async {
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'openWebAuth');
      throw MissingPluginException('openWebAuth');
    });
    await host().run(
      reply([
        EffectView.openWebAuth(
          token: token,
          authUrl: 'https://auth.example.invalid/',
          callbackScheme: 'keeva-synthetic',
        ),
      ]),
    );
    expect(api.outcomes, [
      OutcomeInput.webAuthOpened(
        token: token,
        error: WebAuthErrorView.unsupported,
      ),
    ]);
  });

  test('网页授权空回包回报 failed 而非成功', () async {
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'openWebAuth');
      return null;
    });
    await host().run(
      reply([
        EffectView.openWebAuth(
          token: token,
          authUrl: 'https://auth.example.invalid/',
          callbackScheme: 'keeva-synthetic',
        ),
      ]),
    );
    expect(api.outcomes, [
      OutcomeInput.webAuthOpened(token: token, error: WebAuthErrorView.failed),
    ]);
  });

  for (final (domain, expected, code) in [
    ('http', SystemErrorDomainView.http, 503),
    ('tls', SystemErrorDomainView.tls, -9807),
  ]) {
    test('网页授权回报白名单 $domain 系统错误', () async {
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect(call.method, 'openWebAuth');
        throw PlatformException(
          code: 'failed',
          details: {'domain': domain, 'code': code},
        );
      });
      await host().run(
        reply([
          EffectView.openWebAuth(
            token: token,
            authUrl: 'https://auth.example.invalid/',
            callbackScheme: 'keeva-synthetic',
          ),
        ]),
      );
      expect(api.outcomes, [
        OutcomeInput.webAuthOpened(
          token: token,
          error: WebAuthErrorView.failed,
          systemError: SystemErrorView(domain: expected, code: code),
        ),
      ]);
    });
  }

  test('HTTP 变更任务领取后只进入 Rust 一次', () async {
    final calls = <MethodCall>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return null;
    });
    final nowMs = BigInt.from(987654321);
    final instance = EffectHost(
      const PlatformChannel(),
      observeSystemEvents: false,
      clock: () => nowMs,
    );
    addTearDown(instance.dispose);
    api.available.add(token);
    api.nextHttpTask = (received) {
      expect(api.claims, [received]);
      expect(api.available, isEmpty);
      return unchanged;
    };
    final effect = EffectView.runHttpTask(token: token, mutating: true);
    await instance.run(reply([effect, effect]));
    expect(api.claims, [token, token]);
    expect(api.httpTasks, [(token: token, nowMs: nowMs)]);
    expect(api.outcomes, isEmpty);
    expect(calls, isEmpty);
  });

  test('HTTP 未领取的变更任务不执行也不重复回报', () async {
    final calls = <MethodCall>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return null;
    });
    await host().run(
      reply([EffectView.runHttpTask(token: token, mutating: true)]),
    );
    expect(api.claims, [token]);
    expect(api.httpTasks, isEmpty);
    expect(api.outcomes, isEmpty);
    expect(calls, isEmpty);
  });

  test('HTTP 只读任务等待 Rust 回执且后续指令只入队一次', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    final calls = <String>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      final arguments = call.arguments;
      calls.add(
        arguments is Map
            ? '${call.method}/${arguments['reference']}'
            : call.method,
      );
      return null;
    });
    final instance = host();
    final started = Completer<void>();
    final completion = Completer<ReplyView>();
    api.nextHttpTask = (_) {
      started.complete();
      return completion.future;
    };
    final emitted = <EventView>[];
    final subscription = instance.events.listen(emitted.add);
    addTearDown(subscription.cancel);
    var finished = false;
    final running = instance
        .run(
          reply([
            EffectView.runHttpTask(token: token, mutating: false),
            const EffectView.releaseReference(reference: 'queued'),
          ]),
        )
        .then((events) {
          finished = true;
          return events;
        });
    await started.future;
    expect(finished, isFalse);
    expect(calls, isEmpty);
    expect(emitted, isEmpty);
    expect(api.outcomes, isEmpty);
    const event = EventView.clipboardCleared();
    completion.complete(
      const ReplyView(
        changed: true,
        effects: [EffectView.releaseReference(reference: 'followup')],
        events: [event],
      ),
    );
    expect(await running, [event]);
    expect(emitted, [event]);
    expect(calls, [
      'stateChanged',
      'releaseReference/queued',
      'releaseReference/followup',
    ]);
    expect(api.httpTasks.map((task) => task.token), [token]);
    expect(api.claims, isEmpty);
    expect(api.outcomes, isEmpty);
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

  test('连续只读指令经 Future.wait 并发执行，变更指令保持原串行顺序', () async {
    final read1 = Completer<Map<Object?, Object?>>();
    final read2 = Completer<Map<Object?, Object?>>();
    final log = <String>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      final args = call.arguments as Map<Object?, Object?>;
      if (call.method == 'readFile') {
        final ref = args['reference'] as String;
        log.add('read:$ref');
        return ref == 'r1' ? read1.future : read2.future;
      }
      if (call.method == 'atomicReplace') {
        log.add('replace:${args['reference']}');
        return null;
      }
      return null;
    });

    final t1 = BigInt.from(1);
    final t2 = BigInt.from(2);
    final t3 = BigInt.from(3);
    api.available.add(t3);
    final running = host().run(
      reply([
        EffectView.readFile(token: t1, reference: 'r1', maxBytes: BigInt.one),
        EffectView.readFile(token: t2, reference: 'r2', maxBytes: BigInt.one),
        EffectView.atomicReplace(
          token: t3,
          reference: 'w3',
          bytes: Uint8List.fromList([1]),
        ),
      ]),
    );
    await Future<void>.delayed(Duration.zero);
    expect(log, ['read:r1', 'read:r2']);
    read2.complete({
      'bytes': Uint8List.fromList([2]),
    });
    await Future<void>.delayed(Duration.zero);
    expect(log, ['read:r1', 'read:r2']);
    read1.complete({
      'bytes': Uint8List.fromList([1]),
    });
    await running;
    expect(log, ['read:r1', 'read:r2', 'replace:w3']);
    expect(api.claims, [t3]);
  });

  test('pickSaveFile 透传可选 destinationIdentity，缺失时保持 null', () async {
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'pickSaveFile');
      return {
        'token': 'grant-1',
        'displayName': 'Vault.kdbx',
        'directory': '/synthetic',
        'destinationIdentity': {'scope': 'volume', 'value': 'dev-7'},
      };
    });
    final instance = host();
    await instance.run(
      reply([
        EffectView.pickSaveFile(
          token: token,
          suggestedName: 'Vault.kdbx',
          extensions: ['kdbx'],
        ),
      ]),
    );
    expect(
      api.outcomes.single,
      OutcomeInput.saveFilePicked(
        token: token,
        grant: const SaveGrantView(
          token: 'grant-1',
          displayName: 'Vault.kdbx',
          directory: '/synthetic',
          destinationIdentity: FileIdentityView(
            scope: 'volume',
            value: 'dev-7',
          ),
        ),
      ),
    );
  });

  test('只读指令按完成顺序流式回执并立即启动后续只读指令，变更指令仍等待批内完成', () async {
    final slow = Completer<Map<Object?, Object?>>();
    final fast = Completer<Map<Object?, Object?>>();
    final followUp = Completer<Map<Object?, Object?>>();
    final log = <String>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      final args = call.arguments as Map<Object?, Object?>;
      if (call.method == 'readFile') {
        final ref = args['reference'] as String;
        log.add('read:$ref');
        return switch (ref) {
          'slow' => slow.future,
          'fast' => fast.future,
          'follow-up' => followUp.future,
          _ => null,
        };
      }
      if (call.method == 'atomicReplace') {
        log.add('replace:${args['reference']}');
        return null;
      }
      return null;
    });

    final slowToken = BigInt.from(1);
    final fastToken = BigInt.from(2);
    final followUpToken = BigInt.from(3);
    final writeToken = BigInt.from(4);
    api.available.add(writeToken);
    api.next = (outcome) => switch (outcome) {
      OutcomeInput_FileRead(:final token) when token == fastToken => ReplyView(
        changed: true,
        effects: [
          EffectView.readFile(
            token: followUpToken,
            reference: 'follow-up',
            maxBytes: BigInt.one,
          ),
        ],
        events: const [],
      ),
      OutcomeInput_FileRead(:final token) when token == followUpToken => reply([
        EffectView.atomicReplace(
          token: writeToken,
          reference: 'mutating',
          bytes: Uint8List.fromList([1]),
        ),
      ]),
      _ => unchanged,
    };

    final instance = host();
    var changeCount = 0;
    final sub = instance.changes.listen((_) => changeCount++);
    addTearDown(sub.cancel);

    final running = instance.run(
      reply([
        EffectView.readFile(
          token: slowToken,
          reference: 'slow',
          maxBytes: BigInt.one,
        ),
        EffectView.readFile(
          token: fastToken,
          reference: 'fast',
          maxBytes: BigInt.one,
        ),
      ]),
    );
    await Future<void>.delayed(Duration.zero);
    expect(log, ['read:slow', 'read:fast']);

    fast.complete({
      'bytes': Uint8List.fromList([2]),
    });
    await pumpEventQueue();
    expect(api.outcomes.length, 1);
    expect(changeCount, greaterThanOrEqualTo(1));
    expect(log, ['read:slow', 'read:fast', 'read:follow-up']);

    followUp.complete({
      'bytes': Uint8List.fromList([3]),
    });
    await pumpEventQueue();
    expect(log, ['read:slow', 'read:fast', 'read:follow-up']);

    slow.complete({
      'bytes': Uint8List.fromList([1]),
    });
    await running;
    expect(log, [
      'read:slow',
      'read:fast',
      'read:follow-up',
      'replace:mutating',
    ]);
    expect(api.claims, [writeToken]);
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
      ('通道丢失', 'connectionLost', FileErrorView.unexpected),
      ('未预期错误', 'unexpected', FileErrorView.unexpected),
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
      EffectView.keychainGet(token: token, account: 'test', interactive: true),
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
          final call = codec.decodeMethodCall(message);
          if (call.method == 'stateChanged') {
            return codec.encodeSuccessEnvelope(null).asUnmodifiableView();
          }
          expect(call.method, method);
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
      OutcomeInput.fileRead(token: token, error: FileErrorView.unexpected),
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
          'prompt': kEnableBiometricKeychainPrompt,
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

  test('剪贴板清除回执区分已清除、内容已更换与失败', () async {
    var wire = 'cleared';
    var expectedToken = 'owner';
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'clipboardClearIfToken');
      expect(call.arguments, {'clipboardToken': expectedToken});
      return wire;
    });
    final instance = host();
    await instance.run(
      reply([
        EffectView.clipboardClearIfToken(token: token, clipboardToken: 'owner'),
      ]),
    );
    wire = 'ownerChanged';
    expectedToken = 'old-owner';
    await instance.run(
      reply([
        EffectView.clipboardClearIfToken(
          token: BigInt.two,
          clipboardToken: 'old-owner',
        ),
      ]),
    );
    wire = 'failed';
    expectedToken = 'error-owner';
    await instance.run(
      reply([
        EffectView.clipboardClearIfToken(
          token: BigInt.from(3),
          clipboardToken: 'error-owner',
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
      OutcomeInput.clipboardCleared(
        token: BigInt.from(3),
        result: ClipboardClearResultView.failed,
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

  test('剪贴板清除响应缺失、bool 或无效字符串时返回失败', () async {
    final instance = host();
    for (final response in [null, true, false, 'invalid']) {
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
        4,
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

  testWidgets('新 WakeAt 覆盖旧唤醒时间，不保留过期 coalescing', (t) async {
    var now = BigInt.from(1000);
    final instance = EffectHost(
      const PlatformChannel(),
      observeSystemEvents: false,
      clock: () => now,
    );
    addTearDown(instance.dispose);
    await instance.run(
      reply([EffectView.wakeAt(atMs: now + BigInt.from(5000))]),
    );
    await instance.run(
      reply([EffectView.wakeAt(atMs: now + BigInt.from(60000))]),
    );
    await t.pump(const Duration(seconds: 6));
    expect(api.outcomes, isEmpty);
    now += BigInt.from(60000);
    await t.pump(const Duration(seconds: 55));
    expect(api.outcomes, [const OutcomeInput.woke()]);
  });

  for (final event in ['didWake', 'appActivated']) {
    testWidgets('$event 原样上报系统事件，不自行触发 Woke', (t) async {
      final stream = StreamController<String>.broadcast();
      var now = BigInt.from(1000);
      final instance = EffectHost(
        _Platform(system: stream.stream),
        clock: () => now,
      );
      addTearDown(stream.close);
      addTearDown(instance.dispose);
      await instance.run(
        reply([EffectView.wakeAt(atMs: now + BigInt.from(60000))]),
      );
      now += BigInt.from(120000);
      stream.add(event);
      await t.pump();
      expect(api.systemReports, [
        event == 'didWake'
            ? SystemEventView.didWake
            : SystemEventView.appActivated,
      ]);
      expect(api.outcomes, isEmpty);
    });
  }

  for (final platform in [TargetPlatform.macOS, TargetPlatform.android]) {
    testWidgets('$platform 收到 peer stateChanges 只通知 changes，不伪造 Woke', (
      t,
    ) async {
      final peer = StreamController<void>.broadcast();
      final instance = EffectHost(_Platform(peer: peer.stream));
      addTearDown(peer.close);
      addTearDown(instance.dispose);
      var changes = 0;
      addTearDown(instance.changes.listen((_) => changes++).cancel);
      await instance.run(reply([EffectView.wakeAt(atMs: BigInt.from(60000))]));
      peer.add(null);
      await t.pump();
      expect(changes, 1);
      expect(api.outcomes, isEmpty);
    }, variant: TargetPlatformVariant.only(platform));
  }

  for (final (domain, expected, code) in [
    ('android_biometric', SystemErrorDomainView.androidBiometric, 7),
    ('android_keystore', SystemErrorDomainView.androidKeystore, 2),
  ]) {
    test('钥匙串请求回报白名单 $domain 系统错误并丢弃未知域', () async {
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect(call.method, anyOf('keychainGet', 'keychainPut'));
        throw PlatformException(
          code: 'unavailable',
          details: {'domain': domain, 'code': code},
        );
      });
      api.available.add(BigInt.two);
      await host().run(
        reply([
          EffectView.keychainGet(
            token: token,
            account: 'acct',
            interactive: true,
          ),
          EffectView.keychainPut(
            token: BigInt.two,
            account: 'acct',
            policy: 'biometryCurrentSet',
            bytes: Uint8List.fromList([1, 2]),
          ),
        ]),
      );
      expect(api.outcomes, [
        OutcomeInput.keychainRead(
          token: token,
          error: KeychainErrorView.unavailable,
          systemError: SystemErrorView(domain: expected, code: code),
        ),
        OutcomeInput.keychainStored(
          token: BigInt.two,
          error: KeychainErrorView.unavailable,
          systemError: SystemErrorView(domain: expected, code: code),
        ),
      ]);

      api.outcomes.clear();
      messenger.setMockMethodCallHandler(channel, (call) async {
        throw PlatformException(
          code: 'failed',
          details: {'domain': 'untrusted_android_domain', 'code': 99},
        );
      });
      await host().run(
        reply([
          EffectView.keychainGet(
            token: token,
            account: 'acct',
            interactive: true,
          ),
        ]),
      );
      expect(api.outcomes, [
        OutcomeInput.keychainRead(
          token: token,
          error: KeychainErrorView.failed,
        ),
      ]);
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

  test('只读 batch 单项执行异常时仍上报同批已收到的回执并逐一清零字节', () async {
    final calls = <String>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      if (call.method == 'readFile') {
        return {
          'bytes': Uint8List.fromList([7, 19]),
        };
      }
      return null;
    });
    final t1 = BigInt.from(11);
    final t2 = BigInt.from(12);
    final t3 = BigInt.from(13);
    const event3 = EventView.clipboardCleared();
    Uint8List? receiptBytes;
    api.next = (outcome) {
      if (outcome case OutcomeInput_FileRead(:final read)) {
        receiptBytes = read?.bytes;
      }
      return unchanged;
    };
    api.nextHttpTask = (tok) {
      if (tok == t1) throw StateError('synthetic http execution failure');
      return const ReplyView(
        changed: false,
        effects: [EffectView.releaseReference(reference: 'cleanup-3')],
        events: [event3],
      );
    };
    final instance = host();
    final emitted = <EventView>[];
    addTearDown(instance.events.listen(emitted.add).cancel);
    await expectLater(
      instance.run(
        reply([
          EffectView.runHttpTask(token: t1, mutating: false),
          EffectView.readFile(
            token: t2,
            reference: 'r2',
            maxBytes: BigInt.from(10),
          ),
          EffectView.runHttpTask(token: t3, mutating: false),
        ]),
      ),
      throwsA(isA<StateError>()),
    );
    expect(api.outcomes.map((o) => o.mapOrNull(fileRead: (v) => v.token)), [
      t2,
    ]);
    expect(receiptBytes, Uint8List(2));
    expect(emitted, [event3]);
    expect(calls, containsAll(['readFile', 'releaseReference']));
  });

  test('只读 batch 单项上报异常时仍尝试上报其余回执并清零所有字节', () async {
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'readFile') {
        final ref = (call.arguments as Map)['reference'] as String;
        return {
          'bytes': Uint8List.fromList(ref == 'r1' ? [11, 22] : [33, 44]),
        };
      }
      if (call.method == 'keychainGet') {
        return Uint8List.fromList([55, 66]);
      }
      return null;
    });
    final t1 = BigInt.from(21);
    final t2 = BigInt.from(22);
    final t3 = BigInt.from(23);
    final receiptBuffers = <Uint8List>[];
    api.next = (outcome) {
      final bytes = switch (outcome) {
        OutcomeInput_FileRead(:final read) => read?.bytes,
        OutcomeInput_KeychainRead(:final bytes) => bytes,
        _ => null,
      };
      if (bytes != null) receiptBuffers.add(bytes);
      if (outcome case OutcomeInput_FileRead(:final token) when token == t1) {
        throw StateError('synthetic report failure');
      }
      return unchanged;
    };
    await expectLater(
      host().run(
        reply([
          EffectView.readFile(
            token: t1,
            reference: 'r1',
            maxBytes: BigInt.from(10),
          ),
          EffectView.readFile(
            token: t2,
            reference: 'r2',
            maxBytes: BigInt.from(10),
          ),
          EffectView.keychainGet(
            token: t3,
            account: 'acct-3',
            interactive: false,
          ),
        ]),
      ),
      throwsA(isA<StateError>()),
    );
    expect(api.outcomes, hasLength(3));
    expect(receiptBuffers, hasLength(3));
    for (final buf in receiptBuffers) {
      expect(buf, Uint8List(2));
    }
  });

  test('disposed 停止新任务但仍报告在途句柄并执行 Rust 撤销与安全清理', () async {
    final calls = <String>[];
    final openPicked = Completer<Map<String, Object?>>();
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      if (call.method == 'pickOpenFile') return openPicked.future;
      return null;
    });
    final t1 = BigInt.from(31);
    final t2 = BigInt.from(32);
    final t3 = BigInt.from(33);
    final t4 = BigInt.from(34);
    final t5 = BigInt.from(35);
    final t6 = BigInt.from(36);
    api.next = (outcome) {
      if (outcome is OutcomeInput_OpenFilePicked) {
        return ReplyView(
          changed: false,
          effects: [
            const EffectView.releaseReference(reference: 'late-ref'),
            EffectView.pickOpenFile(token: t2, extensions: const ['kdbx']),
          ],
          events: const [],
        );
      }
      return unchanged;
    };
    final instance = host();
    final inFlight = instance.run(
      reply([
        EffectView.pickOpenFile(token: t1, extensions: const ['kdbx']),
      ]),
    );
    await Future<void>.delayed(Duration.zero);
    expect(calls, ['pickOpenFile']);

    instance.dispose();

    // New forward intents after dispose must not hit Rust or platform.
    await instance.submitAccessIntent(
      const AccessIntent(kind: AccessIntentKind.openFile),
    );
    await instance.activity();
    expect(api.intents, isEmpty);

    openPicked.complete({'reference': 'late-ref', 'displayName': 'late.kdbx'});
    await inFlight;
    expect(api.outcomes, [
      OutcomeInput.openFilePicked(
        token: t1,
        file: const FileSelectionView(
          reference: 'late-ref',
          displayName: 'late.kdbx',
        ),
      ),
    ]);
    // Only releaseReference ran; follow-up pickOpenFile(t2) was stopped.
    expect(calls, ['pickOpenFile', 'releaseReference']);

    // Queued cleanup / security revocation effects after dispose still run,
    // while new forward tasks stop and wipe their secret bytes.
    calls.clear();
    api.outcomes.clear();
    final secretBytes = Uint8List.fromList([9, 8, 7]);
    api.available.add(t6);
    await instance.run(
      reply([
        const EffectView.releaseReference(reference: 'ref-clean'),
        const EffectView.discardHandle(handle: 'handle-clean'),
        const EffectView.discardSaveGrant(grant: 'grant-clean'),
        EffectView.keychainDelete(token: t3, account: 'acct-clean'),
        EffectView.clipboardClearIfToken(
          token: t4,
          clipboardToken: 'clip-clean',
        ),
        EffectView.pickOpenFile(token: t5, extensions: const ['kdbx']),
        EffectView.atomicReplace(
          token: t6,
          reference: 'ref-write',
          bytes: secretBytes,
        ),
      ]),
    );
    expect(calls, [
      'releaseReference',
      'discardHandle',
      'discardSaveGrant',
      'keychainDelete',
      'clipboardClearIfToken',
    ]);
    expect(api.claims, isEmpty);
    expect(secretBytes, Uint8List(3));
    expect(api.outcomes, [
      OutcomeInput.keychainDeleted(token: t3),
      OutcomeInput.clipboardCleared(
        token: t4,
        result: ClipboardClearResultView.failed,
      ),
    ]);
  });

  testWidgets('ipc/system/drops 流异常经 onError 处理且后续事件继续生效', (t) async {
    const events = EventChannel('keeva/platform/events');
    late MockStreamHandlerEventSink sink;
    messenger.setMockStreamHandler(
      events,
      MockStreamHandler.inline(
        onListen: (_, eventSink) {
          sink = eventSink;
        },
      ),
    );
    final logs = <String>[];
    final previousPrint = debugPrint;
    debugPrint = (String? message, {int? wrapWidth}) {
      if (message != null) logs.add(message);
    };
    addTearDown(() => debugPrint = previousPrint);

    final instance = EffectHost(const PlatformChannel());
    addTearDown(instance.dispose);
    await t.pump();

    // Malformed IPC, malformed file drop, and platform stream error.
    sink.success({'event': 'localIpcConnected', 'connectionId': 123});
    sink.success({'event': 'fileDropped', 'handle': 123});
    sink.error(code: 'streamError', message: 'SENSITIVE_STREAM_DETAIL');
    await t.pump();

    // Subsequent valid events on all three streams must still work.
    sink.success({'event': 'localIpcDisconnected', 'connectionId': 'c-ok'});
    sink.success('didWake');
    sink.success({'event': 'fileDropped', 'handle': 'drop-ok'});
    await t.pump();
    await instance.drain();

    expect(api.ipcEvents, ['disconnected/c-ok']);
    expect(api.systemReports, [SystemEventView.didWake]);
    expect(api.contextualDrops, [('drop-ok', null)]);
    expect(logs.join('\n'), isNot(contains('SENSITIVE_STREAM_DETAIL')));
  });

  test('_execute catch Object 把 unexpected TypeError 转为类型化 failure 且保留 mutating OutcomeUncertain', () async {
    final tOpen = BigInt.from(41);
    final tList = BigInt.from(42);
    final tUrl = BigInt.from(43);
    final tReplace = BigInt.from(44);
    final tWrite = BigInt.from(45);
    final tDelete = BigInt.from(46);
    api.available.addAll([tUrl, tReplace, tWrite]);

    messenger.setMockMethodCallHandler(channel, (call) async {
      return switch (call.method) {
        // PickedFile.fromMap casts value['reference']! as String -> TypeError.
        'pickOpenFile' => {'reference': 123, 'displayName': 'bad.kdbx'},
        // invokeListMethod<String> throws TypeError on non-String elements.
        'keychainList' => [123],
        // invokeMethod<bool> throws TypeError on non-bool reply.
        'openURL' => 'not-bool',
        'keychainDelete' => null,
        _ => null,
      };
    });

    final platform = _Platform(
      useChannelPick: true,
      onAtomicReplace: () async => throw (123 as Object?) as String,
      onWriteNewFile: () async => throw const FormatException('malformed'),
    );
    final replaceBytes = Uint8List.fromList([1, 2, 3]);
    final writeBytes = Uint8List.fromList([4, 5, 6]);
    await host(platform).run(
      reply([
        EffectView.pickOpenFile(token: tOpen, extensions: const ['kdbx']),
        EffectView.keychainList(token: tList),
        EffectView.openUrl(token: tUrl, url: 'https://example.invalid'),
        EffectView.atomicReplace(
          token: tReplace,
          reference: 'ref',
          bytes: replaceBytes,
        ),
        EffectView.writeNewFile(
          token: tWrite,
          grant: 'grant',
          bytes: writeBytes,
        ),
        EffectView.keychainDelete(token: tDelete, account: 'cleanup-acct'),
      ]),
    );

    expect(replaceBytes, Uint8List(3));
    expect(writeBytes, Uint8List(3));
    expect(api.claims, [tUrl, tReplace, tWrite]);
    expect(api.outcomes, [
      OutcomeInput.openFilePicked(
        token: tOpen,
        error: FileErrorView.unexpected,
      ),
      OutcomeInput.keychainListed(
        token: tList,
        error: KeychainErrorView.failed,
      ),
      OutcomeInput.urlOpened(token: tUrl, opened: false),
      OutcomeInput.fileReplaced(
        token: tReplace,
        error: FileErrorView.outcomeUncertain,
      ),
      OutcomeInput.newFileWritten(
        token: tWrite,
        error: FileErrorView.outcomeUncertain,
      ),
      OutcomeInput.keychainDeleted(token: tDelete),
    ]);
  });

  test('keychainPut 为 biometryCurrentSet 传启用提示语，其余策略传空字符串', () async {
    final calls = <MethodCall>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return null;
    });
    final tBio = BigInt.from(51);
    final tDevice = BigInt.from(52);
    api.available.addAll([tBio, tDevice]);

    await host().run(
      reply([
        EffectView.keychainPut(
          token: tBio,
          account: 'bio-acct',
          policy: 'biometryCurrentSet',
          bytes: Uint8List.fromList([1]),
        ),
        EffectView.keychainPut(
          token: tDevice,
          account: 'dev-acct',
          policy: 'whenUnlockedThisDeviceOnly',
          bytes: Uint8List.fromList([2]),
        ),
      ]),
    );

    expect(calls, hasLength(2));
    expect(calls[0].method, 'keychainPut');
    expect((calls[0].arguments as Map)['prompt'], '验证身份以开启快速解锁');
    expect(calls[1].method, 'keychainPut');
    expect((calls[1].arguments as Map)['prompt'], '');
  });
}
