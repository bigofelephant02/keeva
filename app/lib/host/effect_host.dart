import 'dart:async';
import 'dart:collection';

import 'package:flutter/foundation.dart'
    show TargetPlatform, VoidCallback, debugPrint;
import 'package:flutter/services.dart';

import '../platform/platform_channel.dart';
import '../src/rust/api/access.dart';
import '../src/rust/api/remote.dart' as remote;
import '../src/rust/api/session.dart';
import '../src/rust/api/session_views.dart';
import '../src/rust/api/ui.dart' as ui;

BigInt _now() => BigInt.from(DateTime.now().millisecondsSinceEpoch);

bool usesSeparateSettingsWindow(TargetPlatform platform) =>
    platform == TargetPlatform.macOS ||
    platform == TargetPlatform.windows ||
    platform == TargetPlatform.linux;

bool usesDesktopWindows(TargetPlatform platform) => switch (platform) {
  TargetPlatform.macOS ||
  TargetPlatform.windows ||
  TargetPlatform.linux => true,
  _ => false,
};

bool hasSystemMenuBar(TargetPlatform platform) =>
    platform == TargetPlatform.macOS;

bool supportsBrowserAutofill(TargetPlatform platform) =>
    platform == TargetPlatform.macOS ||
    platform == TargetPlatform.windows ||
    platform == TargetPlatform.linux;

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

class EffectHost {
  EffectHost(
    this._platform, {
    this.windowId = 'main',
    bool observeSystemEvents = true,
    bool observeFileDrops = true,
    BigInt Function()? clock,
    Stream<ui.UiUpdateView> Function(String windowId)? attachUiFn,
    ui.UiBootstrapView Function(String windowId)? takeUiBootstrapFn,
    void Function(String windowId)? detachUiFn,
  }) : _clock = clock ?? _now,
       _detachUiFn = detachUiFn ?? _defaultDetachUi {
    final shouldAttach = attachUiFn != null || observeSystemEvents;
    if (shouldAttach) {
      final attach = attachUiFn ?? _defaultAttachUi;
      final takeBootstrap = takeUiBootstrapFn ?? _defaultTakeUiBootstrap;
      // Subscribe first so no updates are dropped between attach and bootstrap drain.
      _attached = true;
      _uiSub = attach(windowId).listen(
        _onUiUpdate,
        onError: _streamError('ui'),
      );
      final bootstrap = takeBootstrap(windowId);
      _stateSeq = bootstrap.stateSeq;
      _initialIntent = bootstrap.initialIntent;
      _pendingNotices = List<EventView>.of(bootstrap.pendingNotices);
      _isReattach = bootstrap.isReattach;
    }
    if (observeSystemEvents && observeFileDrops) {
      _drops = _platform.fileDrops().listen((file) {
        if (_disposed) return;
        final active = _dropRegistration;
        final task = run(
          fileDropped(handle: file.handle, context: active?.context),
        );
        active?.onDrop?.call(task);
      }, onError: _streamError('fileDrops'));
    }
  }

  static Stream<ui.UiUpdateView> _defaultAttachUi(String windowId) =>
      ui.attachUi(windowId: windowId);

  static ui.UiBootstrapView _defaultTakeUiBootstrap(String windowId) =>
      ui.takeUiBootstrap(windowId: windowId);

  static void _defaultDetachUi(String windowId) =>
      ui.detachUi(windowId: windowId);

  static const _maxSeenSeqs = 64;
  static final _activityInterval = BigInt.from(1000);

  final PlatformChannel _platform;
  final String windowId;
  final BigInt Function() _clock;
  final void Function(String windowId) _detachUiFn;

  // Deliver events synchronously before the caller starts its next action.
  final _events = StreamController<EventView>.broadcast(sync: true);
  final _changes = StreamController<void>.broadcast();
  final _intents = StreamController<ui.UiLaunchIntentView>.broadcast();
  final _accepted = <Future<List<EventView>>>{};
  final _disposers = <VoidCallback>[];
  final _seenSeqs = HashSet<BigInt>();
  final _seenSeqOrder = Queue<BigInt>();

  StreamSubscription<ui.UiUpdateView>? _uiSub;
  StreamSubscription<DroppedFile>? _drops;
  _DropRegistration? _dropRegistration;
  bool _attached = false;
  bool _disposed = false;
  BigInt? _lastActivityMs;
  BigInt _stateSeq = BigInt.zero;
  ui.UiLaunchIntentView? _initialIntent;
  List<EventView> _pendingNotices = const [];
  bool _isReattach = false;

  Stream<EventView> get events => _events.stream;
  Stream<void> get changes => _changes.stream;
  Stream<ui.UiLaunchIntentView> get intents => _intents.stream;
  BigInt get stateSeq => _stateSeq;
  ui.UiLaunchIntentView? get initialIntent => _initialIntent;
  List<EventView> get pendingNotices => List.unmodifiable(_pendingNotices);
  bool get isReattach => _isReattach;

  ui.UiLaunchIntentView? takeInitialIntent() {
    final intent = _initialIntent;
    _initialIntent = null;
    return intent;
  }

  List<EventView> takePendingNotices() {
    if (_pendingNotices.isEmpty) return const [];
    final notices = _pendingNotices;
    _pendingNotices = const [];
    return notices;
  }

  void addDisposer(VoidCallback disposer) {
    if (_disposed) {
      disposer();
      return;
    }
    _disposers.add(disposer);
  }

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

  bool _recordSeq(BigInt seq) {
    if (seq == BigInt.zero) return true;
    if (seq > _stateSeq) _stateSeq = seq;
    if (!_seenSeqs.add(seq)) return false;
    _seenSeqOrder.addLast(seq);
    while (_seenSeqOrder.length > _maxSeenSeqs) {
      _seenSeqs.remove(_seenSeqOrder.removeFirst());
    }
    return true;
  }

  void _onUiUpdate(ui.UiUpdateView update) {
    if (_disposed) return;
    final fresh = _recordSeq(update.stateSeq);
    if (fresh) {
      for (final event in update.events) {
        _events.add(event);
      }
      if (!_disposed && update.changed) {
        _changes.add(null);
      }
    }
    if (!_disposed && update.intent != null) {
      _intents.add(update.intent!);
    }
  }

  Future<void> notifyChanged() async {
    if (_disposed) return;
    _changes.add(null);
  }

  Future<List<EventView>> run(FutureOr<ui.CommandResultView> response) {
    final task = _accept(response);
    _accepted.add(task);
    return task.whenComplete(() => _accepted.remove(task));
  }

  Future<List<EventView>> _accept(
    FutureOr<ui.CommandResultView> response,
  ) async {
    final result = await response;
    if (!_disposed && _recordSeq(result.stateSeq)) {
      for (final event in result.events) {
        _events.add(event);
      }
      if (!_disposed && result.changed) {
        _changes.add(null);
      }
    }
    return result.events;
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
    final uiSub = _uiSub;
    _uiSub = null;
    if (uiSub != null) unawaited(uiSub.cancel());
    final drops = _drops;
    _drops = null;
    if (drops != null) unawaited(drops.cancel());
    _dropRegistration = null;
    if (_attached) {
      _attached = false;
      _detachUiFn(windowId);
    }
    _events.close();
    _changes.close();
    _intents.close();
  }
}
