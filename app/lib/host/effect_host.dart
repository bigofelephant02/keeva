// Rust owns operation rules and tokens. This host transports effects and receipts.
import 'dart:async';
import 'dart:collection';

import 'package:flutter/foundation.dart'
    show TargetPlatform, VoidCallback, debugPrint, defaultTargetPlatform;
import 'package:flutter/services.dart';

import '../platform/platform_channel.dart';
import '../src/rust/api/access.dart';
import '../src/rust/api/remote.dart' as remote;
import '../src/rust/api/session.dart';
import '../src/rust/api/session_views.dart';
import 'effect_executor.dart';
import 'local_ipc_relay.dart';

BigInt _now() => BigInt.from(DateTime.now().millisecondsSinceEpoch);

bool usesSeparateSettingsWindow(TargetPlatform platform) =>
    platform == TargetPlatform.macOS || platform == TargetPlatform.windows;

bool usesDesktopWindows(TargetPlatform platform) => switch (platform) {
  TargetPlatform.macOS ||
  TargetPlatform.windows ||
  TargetPlatform.linux => true,
  _ => false,
};

bool hasSystemMenuBar(TargetPlatform platform) =>
    platform == TargetPlatform.macOS;

// TODO: Enable Windows after its Named Pipe and Native Messaging host are connected.
bool supportsBrowserAutofill(TargetPlatform platform) =>
    platform == TargetPlatform.macOS;

bool supportsSystemAutofillSettings(TargetPlatform platform) =>
    supportsBrowserAutofill(platform) || platform == TargetPlatform.android;

String fileManagerRevealLabel(TargetPlatform platform) => switch (platform) {
  TargetPlatform.macOS => '在 Finder 中显示',
  TargetPlatform.windows => '在资源管理器中显示',
  _ => '在文件管理器中显示',
};

class _DropRegistration {
  const _DropRegistration(this.context, this.onDrop);

  final DropContextView context;
  final void Function(Future<List<EventView>> task)? onDrop;
}

typedef _ReadOnlyBatchItem = ({
  ReplyView? httpReply,
  OutcomeInput? outcome,
  (Object, StackTrace)? error,
});

class EffectHost {
  EffectHost(
    this._platform, {
    bool observeSystemEvents = true,
    BigInt Function()? clock,
  }) : _clock = clock ?? _now {
    _ipcRelay = LocalIpcRelay(clock: _clock, run: run);
    if (observeSystemEvents) {
      _ipc = _platform.localIpcEvents().listen((event) {
        if (!_disposed) _ipcRelay.handleEvent(event);
      }, onError: _streamError('localIpc'));
      _system = _platform.systemEvents().listen(
        _onSystemEvent,
        onError: _streamError('system'),
      );
      _drops = _platform.fileDrops().listen((file) {
        if (_disposed) return;
        final active = _dropRegistration;
        final task = run(
          fileDropped(handle: file.handle, context: active?.context),
        );
        active?.onDrop?.call(task);
      }, onError: _streamError('fileDrops'));
    }
    if (usesDesktopWindows(defaultTargetPlatform) ||
        defaultTargetPlatform == TargetPlatform.android) {
      _peer = _platform.stateChanges().listen((_) {
        if (_disposed) return;
        _changes.add(null);
      }, onError: (Object _) {});
    }
  }

  final PlatformChannel _platform;
  final BigInt Function() _clock;
  // Deliver the reply's events before the caller starts its next action.
  final _events = StreamController<EventView>.broadcast(sync: true);
  final _changes = StreamController<void>.broadcast();
  final _windowActivations = StreamController<void>.broadcast();
  final _accepted = <Future<List<EventView>>>{};
  final _disposers = <VoidCallback>[];
  late final LocalIpcRelay _ipcRelay;
  Timer? _wake;
  StreamSubscription<LocalIpcEvent>? _ipc;
  StreamSubscription<String>? _system;
  StreamSubscription<DroppedFile>? _drops;
  _DropRegistration? _dropRegistration;
  StreamSubscription<void>? _peer;
  bool _disposed = false;
  BigInt? _lastActivityMs;
  static final _activityInterval = BigInt.from(1000);

  Stream<EventView> get events => _events.stream;
  Stream<void> get changes => _changes.stream;
  Stream<void> get windowActivations => _windowActivations.stream;

  void addDisposer(VoidCallback disposer) {
    if (_disposed) {
      disposer();
      return;
    }
    _disposers.add(disposer);
  }

  /// Registers the active window drop context until its owner releases it.
  VoidCallback pushDropContext(
    DropContextView context, {
    void Function(Future<List<EventView>> task)? onDrop,
  }) {
    final registration = _DropRegistration(context, onDrop);
    _dropRegistration = registration;
    var released = false;
    return () {
      if (released) return;
      released = true;
      if (identical(_dropRegistration, registration)) _dropRegistration = null;
    };
  }

  void Function(Object error, StackTrace stack) _streamError(String label) =>
      (Object error, StackTrace stack) {
        if (error is! MissingPluginException) {
          debugPrint('EffectHost $label stream error: ${error.runtimeType}');
        }
      };

  void _onSystemEvent(String name) {
    if (_disposed) return;
    final event = switch (name) {
      'screenLocked' => SystemEventView.screenLocked,
      'willSleep' => SystemEventView.willSleep,
      'didWake' => SystemEventView.didWake,
      'appActivated' => SystemEventView.appActivated,
      'appDeactivated' => SystemEventView.appDeactivated,
      _ => null,
    };
    if (event != null) run(reportSystemEvent(event: event));
  }

  Future<void> notifyChanged() async {
    if (_disposed) return;
    _changes.add(null);
    if (usesDesktopWindows(defaultTargetPlatform)) {
      await _notifyPeerStateChanged();
    } else if (defaultTargetPlatform == TargetPlatform.android) {
      unawaited(_notifyPeerStateChanged());
    }
  }

  Future<void> _notifyPeerStateChanged() async {
    try {
      await _platform.notifyStateChanged();
    } on MissingPluginException {
      // A host without a peer window can still finish this effect chain.
    } on PlatformException {
      // Peer notification is independent of executing a pending effect.
    }
  }

  Future<List<EventView>> run(FutureOr<ReplyView> response) {
    final task = _drive(response);
    _accepted.add(task);
    return task.whenComplete(() => _accepted.remove(task));
  }

  Future<List<EventView>> submitAccessIntent(AccessIntent intent) => _disposed
      ? Future<List<EventView>>.value(const [])
      : run(submitAccessAt(intent: intent, nowMs: _clock()));

  Future<List<EventView>> openRemoteVaultAt({
    required String connectionId,
    required String path,
    String? fileId,
  }) => _disposed
      ? Future<List<EventView>>.value(const [])
      : run(
          remote.openRemoteVault(
            connectionId: connectionId,
            path: path,
            fileId: fileId,
            nowMs: _clock(),
          ),
        );

  Future<List<EventView>> runSave(FutureOr<ReplyView> response) =>
      run(response);

  Future<List<EventView>> _drive(FutureOr<ReplyView> response) async {
    final events = <EventView>[];
    final queue = Queue<EffectView>();
    (Object, StackTrace)? deferredError;

    Future<void> accept(ReplyView reply) async {
      queue.addAll(reply.effects);
      events.addAll(reply.events);
      if (_disposed) return;
      if (reply.changed) await notifyChanged();
      if (!_disposed) {
        for (final event in reply.events) {
          _events.add(event);
        }
      }
    }

    await accept(await response);
    while (queue.isNotEmpty) {
      if (_disposed) {
        await _driveDisposedStep(queue, accept);
        continue;
      }
      if (isReadOnlyEffect(queue.first)) {
        deferredError ??= await _driveReadOnlyBatch(queue, accept);
        continue;
      }
      await _driveMutatingStep(queue.removeFirst(), accept);
    }
    if (deferredError case final error?) {
      Error.throwWithStackTrace(error.$1, error.$2);
    }
    return events;
  }

  Future<void> _driveDisposedStep(
    Queue<EffectView> queue,
    Future<void> Function(ReplyView) accept,
  ) async {
    final effect = queue.removeFirst();
    if (!isCleanupEffect(effect)) {
      wipeBytes(effectSecretBytes(effect));
      return;
    }
    final outcome = await executeEffect(_platform, effect, _scheduleWake);
    if (outcome != null) await _reportOutcome(outcome, accept);
  }

  Future<(Object, StackTrace)?> _driveReadOnlyBatch(
    Queue<EffectView> queue,
    Future<void> Function(ReplyView) accept,
  ) async {
    var inFlight = 0;
    final done = Completer<void>();
    (Object, StackTrace)? batchError;
    var reportChain = Future<void>.value();

    void launchReady() {
      while (!_disposed && queue.isNotEmpty && isReadOnlyEffect(queue.first)) {
        final effect = queue.removeFirst();
        inFlight++;
        unawaited(
          _runReadOnlyEffect(effect).then((item) {
            reportChain = reportChain.then((_) async {
              final outcome = item.outcome;
              try {
                if (item.error case final captured?) {
                  batchError ??= captured;
                } else if (item.httpReply case final httpReply?) {
                  await accept(httpReply);
                } else if (outcome != null) {
                  await accept(
                    await reportEffect(outcome: outcome, nowMs: _clock()),
                  );
                }
              } catch (error, stackTrace) {
                batchError ??= (error, stackTrace);
              } finally {
                wipeBytes(outcomeSecretBytes(outcome));
                inFlight--;
                launchReady();
                if (inFlight == 0 && !done.isCompleted) {
                  done.complete();
                }
              }
            });
          }),
        );
      }
    }

    launchReady();
    if (inFlight == 0) return null;
    await done.future;
    return batchError;
  }

  Future<_ReadOnlyBatchItem> _runReadOnlyEffect(EffectView effect) async {
    try {
      if (effect case EffectView_RunHttpTask(:final token)) {
        return (
          httpReply: await runHttpTask(token: token, nowMs: _clock()),
          outcome: null,
          error: null,
        );
      }
      return (
        httpReply: null,
        outcome: await executeEffect(_platform, effect, _scheduleWake),
        error: null,
      );
    } catch (error, stackTrace) {
      return (httpReply: null, outcome: null, error: (error, stackTrace));
    }
  }

  void _notifyWindowActivated() {
    if (!_disposed) _windowActivations.add(null);
  }

  Future<void> _driveMutatingStep(
    EffectView effect,
    Future<void> Function(ReplyView) accept,
  ) async {
    if (effect case EffectView_RunHttpTask(:final token, :final mutating)) {
      if (mutating && !claimEffect(token: token)) return;
      await accept(await runHttpTask(token: token, nowMs: _clock()));
      return;
    }
    final outcome = await executeEffect(
      _platform,
      effect,
      _scheduleWake,
      onWindowActivated: _notifyWindowActivated,
    );
    if (outcome != null) await _reportOutcome(outcome, accept);
  }

  Future<void> _reportOutcome(
    OutcomeInput outcome,
    Future<void> Function(ReplyView) accept,
  ) async {
    final bytes = outcomeSecretBytes(outcome);
    final ReplyView reply;
    try {
      reply = await reportEffect(outcome: outcome, nowMs: _clock());
    } finally {
      wipeBytes(bytes);
    }
    await accept(reply);
  }

  void _scheduleWake(BigInt atMs) {
    if (_disposed) return;
    _wake?.cancel();
    final delta = atMs - _clock();
    _wake = Timer(
      Duration(milliseconds: delta.isNegative ? 0 : delta.toInt()),
      _reportWake,
    );
  }

  void _reportWake() {
    _wake = null;
    if (_disposed) return;
    unawaited(
      run(reportEffect(outcome: const OutcomeInput.woke(), nowMs: _clock())),
    );
  }

  /// Reports user activity at most once per second.
  Future<void> activity() async {
    if (_disposed) return;
    final now = _clock();
    final last = _lastActivityMs;
    if (last != null && now >= last && now - last < _activityInterval) return;
    _lastActivityMs = now;
    await run(reportActivity(nowMs: now));
  }

  Future<void> drain() async {
    while (_accepted.isNotEmpty) {
      await Future.wait(_accepted.toList());
    }
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    final disposers = List<VoidCallback>.of(_disposers);
    _disposers.clear();
    for (final disposer in disposers) {
      disposer();
    }
    _wake?.cancel();
    _ipc?.cancel();
    _system?.cancel();
    _drops?.cancel();
    _dropRegistration = null;
    unawaited(_peer?.cancel().catchError((Object _) {}));
    _events.close();
    _changes.close();
    _windowActivations.close();
  }
}
