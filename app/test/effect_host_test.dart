import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/foundation.dart'
    show TargetPlatform, debugDefaultTargetPlatformOverride;
import 'package:flutter_test/flutter_test.dart';
import 'package:keelune/host/effect_host.dart';
import 'package:keelune/platform/platform_channel.dart';
import 'package:keelune/src/rust/api/session.dart';
import 'package:keelune/src/rust/frb_generated.dart';

class _Reports implements RustLibApi {
  final outcomes = <OutcomeView>[];
  String? nextClaim;
  final claims = <BigInt>[];
  String? pendingUrl;

  @override
  String? crateApiSessionClaimOpenUrl({required BigInt token}) {
    final url = pendingUrl;
    pendingUrl = null;
    return url;
  }

  @override
  String? crateApiSessionClaimClipboard({required BigInt token}) {
    claims.add(token);
    final result = nextClaim;
    nextClaim = null;
    return result;
  }

  @override
  Future<ReplyView> crateApiSessionReportEffect({
    required OutcomeView outcome,
    required BigInt nowMs,
  }) async {
    outcomes.add(outcome);
    return const ReplyView(changed: false, effects: [], events: []);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Platform extends PlatformChannel {
  _Platform({this.peer = const Stream.empty(), this.send});
  final Stream<void> peer;
  final VoidCallback? send;
  final picked = Completer<PickedFile?>();
  final closed = <int>[];
  final queries = <String>[];
  int writes = 0;
  final opened = <String>[];
  bool acceptOpen = false;

  @override
  Future<bool> openUrl(String url) async {
    opened.add(url);
    return acceptOpen;
  }

  @override
  Future<String> clipboardWrite(String text) async {
    writes++;
    return 'owner';
  }

  @override
  Stream<void> stateChanges() => peer;
  @override
  Future<void> notifyStateChanged() async {
    queries.add('stateChanged');
    send?.call();
  }

  @override
  Future<PickedFile?> pickOpenFile(List<String> extensions) {
    queries.add(extensions.join(','));
    return picked.future;
  }

  @override
  Future<int> openFd(String lease, String mode) async => 37;
  @override
  Future<({String scope, String value})?> fileIdentity(int fd) async =>
      throw PlatformException(code: 'permissionDenied');
  @override
  Future<void> closeFd(int fd) async {
    closed.add(fd);
  }

  @override
  Future<List<String>> keychainList() async =>
      throw PlatformException(code: 'failed');
  @override
  Future<void> keychainDelete(String account) async =>
      throw PlatformException(code: 'failed');
}

void main() {
  final reports = _Reports();
  RustLib.initMock(api: reports);
  final token = BigInt.from(93);
  ReplyView request(EffectKind kind, {String account = ''}) => ReplyView(
    changed: false,
    events: const [],
    effects: [
      EffectView(
        kind: kind,
        reference: 'lease',
        owner: '',
        token: token,
        atMs: BigInt.zero,
        bytes: Uint8List(0),
        account: account,
        policy: '',
        extensions: const ['kdbx'],
      ),
    ],
  );
  setUp(reports.outcomes.clear);
  test('同一复制指令只领取一次，过期指令不能写剪贴板', () async {
    final platform = _Platform();
    final host = EffectHost(platform, observeSystemEvents: false);
    addTearDown(host.dispose);
    reports.nextClaim = 'synthetic';
    await host.run(request(EffectKind.clipboardWrite));
    await host.run(request(EffectKind.clipboardWrite));
    expect(reports.claims, [token, token]);
    expect(platform.writes, 1);
    expect(reports.outcomes.single.owner, 'owner');
    expect(reports.outcomes.single.token, token);
  });
  test('网址只交给平台一次，系统拒绝时交回该操作号', () async {
    final platform = _Platform();
    final host = EffectHost(platform, observeSystemEvents: false);
    addTearDown(host.dispose);
    final requestUrl = request(EffectKind.openUrl);
    await host.run(requestUrl);
    expect(platform.opened, isEmpty);
    const url = 'https://workspace.example.invalid/';
    reports.pendingUrl = url;
    await host.run(requestUrl);
    await host.run(requestUrl);
    expect(platform.opened, [url]);
    expect(reports.outcomes.single.kind, OutcomeKind.urlOpenFailed);
    expect(reports.outcomes.single.token, token);

    reports.pendingUrl = url;
    platform.acceptOpen = true;
    await host.run(requestUrl);
    expect(reports.outcomes.last.kind, OutcomeKind.urlOpened);
    expect(reports.outcomes.last.token, token);
  });

  test('两台引擎均重读，文件面板和回执仅由发起引擎执行', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final mainChanges = StreamController<void>.broadcast();
    final settingsChanges = StreamController<void>.broadcast();
    final mainPlatform = _Platform(
      peer: mainChanges.stream,
      send: () => settingsChanges.add(null),
    );
    final settingsPlatform = _Platform(
      peer: settingsChanges.stream,
      send: () => mainChanges.add(null),
    );
    final main = EffectHost(mainPlatform, observeSystemEvents: false);
    final settings = EffectHost(settingsPlatform, observeSystemEvents: false);
    var mainReads = 0, settingsReads = 0;
    main.changes.listen((_) => mainReads++);
    settings.changes.listen((_) => settingsReads++);
    await main.run(const ReplyView(changed: true, events: [], effects: []));
    await Future<void>.delayed(Duration.zero);
    expect((mainReads, settingsReads), (1, 1));
    final pending = settings.run(
      ReplyView(
        changed: true,
        events: const [],
        effects: request(EffectKind.pickOpenFile).effects,
      ),
    );
    await Future<void>.delayed(Duration.zero);
    expect((mainReads, settingsReads), (2, 2));
    expect(mainPlatform.queries, ['stateChanged']);
    expect(settingsPlatform.queries, ['stateChanged', 'kdbx']);
    final closing = settings.drain();
    settingsPlatform.picked.complete(null);
    await Future.wait([pending, closing]);
    expect(reports.outcomes.length, 1);
    main.dispose();
    settings.dispose();
    await mainChanges.close();
    await settingsChanges.close();
  });
  test('窗口关闭时仍等面板取消回执，保留原操作号', () async {
    final platform = _Platform();
    final host = EffectHost(platform, observeSystemEvents: false);
    final accepted = host.run(request(EffectKind.pickOpenFile));
    var drained = false;
    final closing = host.drain().then((_) => drained = true);
    await Future<void>.delayed(Duration.zero);
    expect(drained, isFalse);
    expect(platform.queries, ['kdbx']);
    platform.picked.complete(null);
    await accepted;
    await closing;
    expect(reports.outcomes.single.token, token);
    expect(reports.outcomes.single.kind, OutcomeKind.fileSelected);
    expect(reports.outcomes.single.selection, isNull);
    host.dispose();
  });
  test('已打开对象查询身份失败时归还 FD 并回报原错误', () async {
    final platform = _Platform();
    final host = EffectHost(platform, observeSystemEvents: false);
    await host.run(request(EffectKind.openFile));
    expect(platform.closed, [37]);
    expect(reports.outcomes.single.token, token);
    expect(reports.outcomes.single.error, FileErrorView.permissionDenied);
    host.dispose();
  });
  test('钥匙串枚举错误有单独的失败回执', () async {
    final host = EffectHost(_Platform(), observeSystemEvents: false);
    await host.run(request(EffectKind.keychainList));
    expect(reports.outcomes.single.kind, OutcomeKind.keychainListFailed);
    host.dispose();
  });
  test('钥匙串删除失败如实回报并带上原 account，不吞错误', () async {
    final host = EffectHost(_Platform(), observeSystemEvents: false);
    await host.run(request(EffectKind.keychainDelete, account: 'orphan'));
    final outcome = reports.outcomes.single;
    expect(outcome.kind, OutcomeKind.keychainDeleteFailed);
    expect(outcome.account, 'orphan');
    expect(outcome.keychainError, KeychainErrorView.failed);
    host.dispose();
  });
}
