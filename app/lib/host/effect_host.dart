// 通用宿主执行器（docs/dev/architecture.md「调用方向：效果指令」）。
// 按效果 kind 调用平台能力，把结果与原 token 经 reportEffect 交回 Rust。
// 不比较 token、不重试、不决定业务步骤；事件原样转给 UI。

import 'dart:async';

import 'package:flutter/services.dart';

import '../platform/platform_channel.dart';
import '../src/rust/api/session.dart';

BigInt _now() => BigInt.from(DateTime.now().millisecondsSinceEpoch);

class EffectHost {
  EffectHost(this._platform, {bool observeSystemEvents = true}) {
    if (observeSystemEvents) {
      _system = _platform.systemEvents().listen(_onSystemEvent);
    }
  }

  final PlatformChannel _platform;
  final _events = StreamController<EventView>.broadcast();
  Timer? _wake;
  StreamSubscription<String>? _system;

  /// 系统事件按名称原样转交 Rust；是否锁定由 Rust 判定。
  void _onSystemEvent(String name) {
    final event = switch (name) {
      'screenLocked' => SystemEventView.screenLocked,
      'willSleep' => SystemEventView.willSleep,
      'appActivated' => SystemEventView.appActivated,
      'appDeactivated' => SystemEventView.appDeactivated,
      _ => null,
    };
    if (event != null) run(reportSystemEvent(event: event));
  }

  /// Rust 发出的事件，按到达顺序。
  Stream<EventView> get events => _events.stream;

  /// 执行一次调用的结果：先转发事件，再逐项执行效果。
  Future<void> run(ReplyView reply) async {
    for (final e in reply.events) {
      _events.add(e);
    }
    for (final effect in reply.effects) {
      await _execute(effect);
    }
  }

  /// 记录用户活动，交给 Rust 延后空闲截止时间。
  Future<void> activity() => run(reportActivity(nowMs: _now()));

  Future<void> _execute(EffectView e) async {
    switch (e.kind) {
      case EffectKind.readFile:
        OutcomeView outcome;
        try {
          final bytes = await _platform.readFile(e.reference);
          outcome = OutcomeView(
            kind: OutcomeKind.fileRead,
            token: e.token,
            bytes: bytes,
            accounts: const [],
          );
        } on PlatformException catch (x) {
          outcome = OutcomeView(
            kind: OutcomeKind.fileFailed,
            token: e.token,
            bytes: Uint8List(0),
            accounts: const [],
            error: _fileError(x.code),
          );
        }
        await run(await reportEffect(outcome: outcome, nowMs: _now()));
      case EffectKind.writeFile:
        OutcomeView outcome;
        try {
          await _platform.atomicReplace(e.reference, e.bytes);
          outcome = OutcomeView(
            kind: OutcomeKind.fileWritten,
            token: e.token,
            bytes: Uint8List(0),
            accounts: const [],
          );
        } on PlatformException catch (x) {
          outcome = OutcomeView(
            kind: OutcomeKind.fileWriteFailed,
            token: e.token,
            bytes: Uint8List(0),
            accounts: const [],
            error: _fileError(x.code),
          );
        }
        await run(await reportEffect(outcome: outcome, nowMs: _now()));
      case EffectKind.clipboardWrite:
        String? owner;
        try {
          owner = await _platform.clipboardWrite(e.text);
        } on PlatformException {
          owner = null;
        }
        await run(
          await reportEffect(
            outcome: OutcomeView(
              kind: OutcomeKind.clipboardWritten,
              token: e.token,
              bytes: Uint8List(0),
              accounts: const [],
              owner: owner,
            ),
            nowMs: _now(),
          ),
        );
      case EffectKind.clipboardClearIfOwner:
        try {
          await _platform.clipboardClearIfOwner(e.owner);
        } on PlatformException {
          // 能力如实失败；Rust 不依赖回执。
        }
      case EffectKind.revealInFileManager:
        try {
          await _platform.revealInFileManager(e.reference);
        } on PlatformException {
          // 能力如实失败；Rust 不依赖回执。
        }
      case EffectKind.releaseReference:
        try {
          await _platform.releaseReference(e.reference);
        } on PlatformException {
          // 同上。
        }
      case EffectKind.wakeAt:
        _wake?.cancel();
        final delay = Duration(
          milliseconds: (e.atMs - _now()).toInt().clamp(0, 1 << 31),
        );
        _wake = Timer(delay, () async {
          await run(
            await reportEffect(
              outcome: OutcomeView(
                kind: OutcomeKind.woke,
                token: BigInt.zero,
                bytes: Uint8List(0),
                accounts: const [],
              ),
              nowMs: _now(),
            ),
          );
        });
      case EffectKind.keychainPut:
        OutcomeView outcome;
        try {
          await _platform.keychainPut(e.account, e.bytes);
          outcome = OutcomeView(
            kind: OutcomeKind.keychainStored,
            token: e.token,
            bytes: Uint8List(0),
            accounts: const [],
          );
        } on PlatformException catch (x) {
          outcome = _keychainFailed(OutcomeKind.keychainStoreFailed, e, x.code);
        } on MissingPluginException {
          // TODO(§2.5)：Swift keychain 能力未接入，如实报不可用。
          outcome = _keychainFailed(OutcomeKind.keychainStoreFailed, e, '');
        }
        await run(await reportEffect(outcome: outcome, nowMs: _now()));
      case EffectKind.keychainGet:
        OutcomeView outcome;
        try {
          final bytes = await _platform.keychainGet(e.account);
          outcome = OutcomeView(
            kind: OutcomeKind.keychainRead,
            token: e.token,
            bytes: bytes,
            accounts: const [],
          );
        } on PlatformException catch (x) {
          outcome = _keychainFailed(OutcomeKind.keychainReadFailed, e, x.code);
        } on MissingPluginException {
          outcome = _keychainFailed(OutcomeKind.keychainReadFailed, e, '');
        }
        await run(await reportEffect(outcome: outcome, nowMs: _now()));
      case EffectKind.keychainDelete:
        try {
          await _platform.keychainDelete(e.account);
        } on PlatformException {
          // 能力如实失败；孤立条目由启动清理处理。
        } on MissingPluginException {
          // 同上。
        }
      case EffectKind.keychainList:
        List<String> accounts;
        try {
          accounts = await _platform.keychainList();
        } on PlatformException {
          accounts = const [];
        } on MissingPluginException {
          accounts = const [];
        }
        await run(
          await reportEffect(
            outcome: OutcomeView(
              kind: OutcomeKind.keychainListed,
              token: e.token,
              bytes: Uint8List(0),
              accounts: accounts,
            ),
            nowMs: _now(),
          ),
        );
      case null:
        break;
    }
  }

  static OutcomeView _keychainFailed(
    OutcomeKind kind,
    EffectView e,
    String code,
  ) => OutcomeView(
    kind: kind,
    token: e.token,
    bytes: Uint8List(0),
    accounts: const [],
    keychainError: switch (code) {
      'cancelled' => KeychainErrorView.cancelled,
      'notFound' => KeychainErrorView.notFound,
      'failed' => KeychainErrorView.failed,
      _ => KeychainErrorView.unavailable,
    },
  );

  static FileErrorView _fileError(String code) => switch (code) {
    'notFound' => FileErrorView.notFound,
    'permissionDenied' => FileErrorView.permissionDenied,
    'tooLarge' => FileErrorView.tooLarge,
    _ => FileErrorView.io,
  };

  void dispose() {
    _system?.cancel();
    _wake?.cancel();
    _events.close();
  }
}
