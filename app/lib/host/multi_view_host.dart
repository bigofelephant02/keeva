import 'dart:async';
import 'dart:ui' show FlutterView, PlatformDispatcher;

import 'package:material_ui/material_ui.dart';

import '../pages/app_settings.dart';
import '../platform/platform_channel.dart';
import '../src/rust/api/close.dart';
import 'close_flow.dart';
import 'effect_host.dart';

class MultiViewWindowEntry {
  MultiViewWindowEntry({
    required this.viewId,
    required this.platform,
    required this.initialArgument,
  }) : _initialEcho = initialArgument;

  final int viewId;
  final PlatformChannel platform;
  final String? initialArgument;
  final navigator = GlobalKey<NavigatorState>();
  final page = GlobalKey<AppSettingsPageState>();
  final appKey = UniqueKey();
  final _arguments = StreamController<String>();
  late final Widget app;
  String? _initialEcho;

  Stream<String> get arguments => _arguments.stream;

  void _acceptArgument(String argument) {
    if (_initialEcho == argument) {
      _initialEcho = null;
      return;
    }
    _initialEcho = null;
    _arguments.add(argument);
  }
}

/// Owns only view presentation and unsubmitted settings input.
class MultiViewWindowRegistry extends ChangeNotifier {
  MultiViewWindowRegistry({
    required this.host,
    required PlatformChannel platform,
    required this.settingsBuilder,
  }) : _platform = platform.forWindow('settings') {
    _arguments = _platform.windowArguments().listen((argument) {
      final entry = _entries['settings'];
      if (entry == null) {
        _pendingArguments.add(argument);
      } else {
        entry._acceptArgument(argument);
      }
    });
  }

  final EffectHost host;
  final PlatformChannel _platform;
  final Widget Function(MultiViewWindowEntry entry) settingsBuilder;
  final _entries = <String, MultiViewWindowEntry>{};
  final _closing = <int, Future<void>>{};
  final _closedViewIds = <int>{};
  final _pendingArguments = <String>[];
  late final StreamSubscription<String> _arguments;
  VoidCallback? _flushViews;

  Map<String, MultiViewWindowEntry> get entries => Map.unmodifiable(_entries);

  MultiViewWindowEntry? openSettings(int viewId, {String? argument}) {
    if (_closedViewIds.contains(viewId)) return null;
    final existing = _entries['settings'];
    if (existing != null) {
      if (existing.viewId != viewId) {
        throw StateError('The settings window changed its view identity');
      }
      return existing;
    }
    final entry = MultiViewWindowEntry(
      viewId: viewId,
      platform: _platform,
      initialArgument: argument,
    );
    entry.app = settingsBuilder(entry);
    _entries['settings'] = entry;
    for (final pending in _pendingArguments) {
      entry._acceptArgument(pending);
    }
    _pendingArguments.clear();
    notifyListeners();
    return entry;
  }

  Future<bool> requestClose(String id, String scope, String windowId) async {
    final entry = _entries[windowId];
    if (entry == null || scope != 'secondaryWindow') return false;
    Future<bool> request() => handleCloseRequest(
      host,
      entry.navigator,
      entry.platform,
      id,
      CloseScopeView.secondaryWindow,
      canRequestClose: () => entry.page.currentState?.canRequestClose ?? false,
      hasUnsubmittedInput: () =>
          entry.page.currentState?.hasUnsubmittedInput ?? false,
    );
    return entry.page.currentState?.runCloseRequest(request) ?? false;
  }

  Future<void> closeView(String windowId, {int? viewId}) {
    if (viewId != null) _closedViewIds.add(viewId);
    final entry = _entries[windowId];
    if (entry == null) {
      _pendingArguments.clear();
      return _closing[viewId] ?? Future<void>.value();
    }
    if (viewId != null && entry.viewId != viewId) return Future<void>.value();
    return _closing[entry.viewId] ??= _detachView(windowId).whenComplete(() {
      _closing.remove(entry.viewId);
    });
  }

  Future<void> _detachView(String windowId) async {
    final entry = _entries.remove(windowId);
    if (entry == null) return;
    notifyListeners();
    // Hidden HWNDs may never draw another frame before native destruction.
    _flushViews?.call();
    unawaited(entry._arguments.close());
    await host.drain();
  }

  @override
  void dispose() {
    unawaited(_arguments.cancel());
    for (final entry in _entries.values) {
      unawaited(entry._arguments.close());
    }
    _entries.clear();
    _pendingArguments.clear();
    super.dispose();
  }
}

class MultiViewAppHost extends StatefulWidget {
  const MultiViewAppHost({
    super.key,
    required this.registry,
    required this.mainView,
    required this.mainApp,
    this.dispatcher,
  });

  final MultiViewWindowRegistry registry;
  final FlutterView mainView;
  final Widget mainApp;
  final PlatformDispatcher? dispatcher;

  @override
  State<MultiViewAppHost> createState() => _MultiViewAppHostState();
}

class _MultiViewAppHostState extends State<MultiViewAppHost>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.registry.addListener(_changed);
    widget.registry._flushViews = _flushViews;
  }

  void _changed() => setState(() {});

  void _flushViews() {
    final binding = WidgetsBinding.instance;
    final root = binding.rootElement;
    if (root != null) {
      binding.buildOwner!
        ..buildScope(root)
        ..finalizeTree();
    }
  }

  @override
  void didChangeMetrics() => _changed();

  @override
  void dispose() {
    widget.registry.removeListener(_changed);
    widget.registry._flushViews = null;
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final dispatcher =
        widget.dispatcher ?? WidgetsBinding.instance.platformDispatcher;
    final views = {for (final view in dispatcher.views) view.viewId: view};
    return ViewCollection(
      views: [
        if (views.containsKey(widget.mainView.viewId))
          View(
            key: const ValueKey('main'),
            view: widget.mainView,
            child: widget.mainApp,
          ),
        for (final entry in widget.registry.entries.values)
          if (views[entry.viewId] case final view?)
            View(key: ValueKey(entry.viewId), view: view, child: entry.app),
      ],
    );
  }
}
