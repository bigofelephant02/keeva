import 'dart:async';

import 'package:clock/clock.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/foundation.dart' show Listenable, ValueListenable;
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:keeplune_ui/keeplune_ui.dart';

import '../adaptive_page_surface.dart';
import '../entry_theme.dart';
import '../keelune_theme.dart';
import '../platform/contracts.dart' show WindowActivity;
import '../platform/protected_clipboard.dart' show ClipboardNotice;
import '../src/rust/api.dart' show BridgeWindowLockEvent;
import 'action_registry.dart';
import 'entry_shortcuts.dart';

/// Shared window surface for the access and unlocked workspace phases.
class VaultSessionSurface extends StatefulWidget {
  const VaultSessionSurface({
    super.key,
    required this.accessPage,
    required this.commands,
    required this.useMetaForShortcuts,
    this.workspace,
    this.workspaceSessionKey,
    this.workspaceBusy = false,
    this.appBar,
    this.systemLockEvents,
    this.inputActivity,
    this.activitySession,
    this.readIdleRemainingMs,
    this.idlePolicyChanges,
    this.onWindowEvent,
    this.onResume,
    this.clipboardNotice,
  });

  final WidgetBuilder accessPage;
  final ActionRegistry commands;
  final bool useMetaForShortcuts;
  final Widget? workspace;
  final Key? workspaceSessionKey;
  final bool workspaceBusy;
  final PreferredSizeWidget? appBar;

  final Stream<BridgeWindowLockEvent>? systemLockEvents;
  final Stream<WindowActivity>? inputActivity;
  final WindowActivity? activitySession;
  final Future<int> Function(int elapsedMs)? readIdleRemainingMs;
  final Listenable? idlePolicyChanges;
  final ValueChanged<BridgeWindowLockEvent>? onWindowEvent;
  final VoidCallback? onResume;
  final ValueListenable<ClipboardNotice?>? clipboardNotice;

  @override
  VaultSessionSurfaceState createState() => VaultSessionSurfaceState();
}

class VaultSessionSurfaceState extends State<VaultSessionSurface>
    with WidgetsBindingObserver {
  StreamSubscription<BridgeWindowLockEvent>? _systemLocks;
  StreamSubscription<WindowActivity>? _inputActivity;
  int _systemLockSubscription = 0;
  Timer? _idleTimer;
  final _idleElapsed = clock.stopwatch();
  int _idleCheck = 0;
  int _activityRevision = 0;
  bool _checkingIdle = false;

  bool get _observesIdle =>
      widget.readIdleRemainingMs != null && widget.workspace != null;

  void _subscribeToActivity() {
    _inputActivity = widget.inputActivity?.listen((activity) {
      if (mounted && _observesIdle && activity == widget.activitySession) {
        _resetIdleTimer();
      }
    });
  }

  void _resetIdleTimer({bool rearm = false}) {
    _activityRevision++;
    _idleElapsed
      ..stop()
      ..reset();
    if (_observesIdle) _idleElapsed.start();
    if (rearm || (_idleTimer == null && !_checkingIdle)) _scheduleIdleLock();
  }

  void _scheduleIdleLock() {
    final check = ++_idleCheck;
    _idleTimer?.cancel();
    _idleTimer = null;
    _checkingIdle = false;
    if (!_observesIdle) return;
    _checkingIdle = true;
    final activity = _activityRevision;
    final elapsed = _idleElapsed.elapsedMilliseconds
        .clamp(0, 0xffffffff)
        .toInt();
    unawaited(() async {
      final int remaining;
      try {
        remaining = await widget.readIdleRemainingMs!(elapsed);
      } finally {
        if (check == _idleCheck) _checkingIdle = false;
      }
      if (!mounted || check != _idleCheck) return;
      if (activity != _activityRevision) {
        _scheduleIdleLock();
      } else if (remaining == 0) {
        await widget.commands.invoke(AppCommand.lock);
      } else {
        final lookupMs = _idleElapsed.elapsedMilliseconds - elapsed;
        _idleTimer = Timer(
          Duration(
            milliseconds: (remaining - lookupMs).clamp(0, remaining).toInt(),
          ),
          _scheduleIdleLock,
        );
      }
    }());
  }

  void _pointerActivity(PointerEvent event) {
    if (event is PointerDownEvent ||
        event is PointerHoverEvent ||
        event is PointerMoveEvent ||
        event is PointerScrollEvent ||
        event is PointerPanZoomUpdateEvent) {
      _resetIdleTimer();
    }
  }

  bool _keyActivity(KeyEvent event) {
    _resetIdleTimer();
    return false;
  }

  void _observeIdle(bool enabled) {
    if (enabled) {
      GestureBinding.instance.pointerRouter.addGlobalRoute(_pointerActivity);
      HardwareKeyboard.instance.addHandler(_keyActivity);
    } else {
      GestureBinding.instance.pointerRouter.removeGlobalRoute(_pointerActivity);
      HardwareKeyboard.instance.removeHandler(_keyActivity);
    }
  }

  final _shortcutFocus = FocusNode(debugLabel: 'vault-window-shortcuts');
  FocusNode? _workspaceFocus;
  var _navigator = GlobalKey<NavigatorState>();

  /// Context for dialogs that must be discarded with the current workspace.
  BuildContext? get workspaceRouteContext => _navigator.currentContext;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _subscribe();
    _subscribeToActivity();
    widget.idlePolicyChanges?.addListener(_scheduleIdleLock);
    if (_observesIdle) _observeIdle(true);
    _resetIdleTimer();
    if (widget.workspaceBusy) _focusLockShortcut();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    switch (state) {
      case AppLifecycleState.resumed:
        widget.onResume?.call();
        _scheduleIdleLock();
      case AppLifecycleState.detached:
        widget.onWindowEvent?.call(BridgeWindowLockEvent.detach);
      case AppLifecycleState.hidden || AppLifecycleState.paused:
        widget.onWindowEvent?.call(BridgeWindowLockEvent.background);
      case AppLifecycleState.inactive:
        break;
    }
  }

  void _subscribe() {
    final subscription = ++_systemLockSubscription;
    bool current() => mounted && subscription == _systemLockSubscription;
    void lostLockEvents() {
      if (current()) widget.onWindowEvent?.call(BridgeWindowLockEvent.detach);
    }

    _systemLocks = widget.systemLockEvents?.listen(
      (event) {
        if (current()) widget.onWindowEvent?.call(event);
      },
      onError: (Object error, StackTrace stack) {
        if (!current()) return;
        try {
          lostLockEvents();
        } finally {
          if (error is UnimplementedError)
            Error.throwWithStackTrace(error, stack);
        }
      },
      onDone: lostLockEvents,
    );
  }

  @override
  void didUpdateWidget(VaultSessionSurface oldWidget) {
    super.didUpdateWidget(oldWidget);
    final observedIdle =
        oldWidget.readIdleRemainingMs != null && oldWidget.workspace != null;
    if (observedIdle != _observesIdle) _observeIdle(_observesIdle);
    if (observedIdle != _observesIdle ||
        oldWidget.workspaceSessionKey != widget.workspaceSessionKey) {
      _resetIdleTimer(rearm: true);
    } else if (oldWidget.readIdleRemainingMs != widget.readIdleRemainingMs) {
      _scheduleIdleLock();
    }
    if (oldWidget.idlePolicyChanges != widget.idlePolicyChanges) {
      oldWidget.idlePolicyChanges?.removeListener(_scheduleIdleLock);
      widget.idlePolicyChanges?.addListener(_scheduleIdleLock);
      _scheduleIdleLock();
    }
    if (oldWidget.workspaceSessionKey != widget.workspaceSessionKey) {
      _navigator = GlobalKey<NavigatorState>();
      _workspaceFocus = null;
    }
    if (oldWidget.systemLockEvents != widget.systemLockEvents) {
      unawaited(_systemLocks?.cancel());
      _subscribe();
    }
    if (oldWidget.inputActivity != widget.inputActivity) {
      unawaited(_inputActivity?.cancel());
      _subscribeToActivity();
    }
    if (oldWidget.workspaceBusy != widget.workspaceBusy) {
      if (widget.workspaceBusy) {
        final current = FocusManager.instance.primaryFocus;
        if (current?.ancestors.contains(_shortcutFocus) == true) {
          _workspaceFocus = current;
        }
        _focusLockShortcut();
      } else {
        final previous = _workspaceFocus;
        _workspaceFocus = null;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted &&
              !widget.workspaceBusy &&
              previous?.context?.mounted == true &&
              previous!.canRequestFocus) {
            previous.requestFocus();
          }
        });
      }
    }
  }

  void _focusLockShortcut() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && widget.workspaceBusy) _shortcutFocus.requestFocus();
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    if (_observesIdle) _observeIdle(false);
    widget.idlePolicyChanges?.removeListener(_scheduleIdleLock);
    _idleTimer?.cancel();
    _systemLockSubscription++;
    unawaited(_systemLocks?.cancel());
    unawaited(_inputActivity?.cancel());
    _shortcutFocus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final content = widget.workspace;
    final navigator = _navigator;
    final theme = content != null
        ? KeepluneTheme.workspace(context)
        : entryTheme(context);
    final surface = Theme(
      data: theme,
      child: AdaptivePageSurface(
        color: theme.colorScheme.surface,
        appBar: widget.appBar,
        bottomNotice: widget.clipboardNotice == null
            ? null
            : ValueListenableBuilder<ClipboardNotice?>(
                valueListenable: widget.clipboardNotice!,
                builder: (_, notice, _) {
                  if (notice == null) return const SizedBox.shrink();
                  final entry = notice.source?.entry?.trim();
                  final field = notice.source?.field;
                  final message = [
                    notice.seconds == 0 ? '已清除' : '已复制',
                    if (entry != null && entry.isNotEmpty) entry,
                    if (field != null && field.isNotEmpty) field,
                  ].join(' · ');
                  return KStatusToast(
                    message: message,
                    detail: notice.seconds > 0
                        ? '${notice.seconds} 秒后清除'
                        : null,
                  );
                },
              ),
        child: content == null
            ? Builder(builder: widget.accessPage)
            : IgnorePointer(
                ignoring: widget.workspaceBusy,
                child: ExcludeFocus(
                  excluding: widget.workspaceBusy,
                  child: NavigatorPopHandler(
                    enabled: !widget.workspaceBusy,
                    onPopWithResult: (_) => navigator.currentState?.maybePop(),
                    child: Navigator(
                      key: navigator,
                      pages: [
                        MaterialPage<void>(
                          key: const ValueKey('vault-workspace'),
                          child: content,
                        ),
                      ],
                      onDidRemovePage: (_) {},
                    ),
                  ),
                ),
              ),
      ),
    );
    return VaultPageShortcuts(
      lockOnly:
          content != null && (widget.workspaceBusy || widget.appBar == null),
      focusNode: _shortcutFocus,
      commands: widget.commands,
      useMeta: widget.useMetaForShortcuts,
      child: surface,
    );
  }
}

/// Status shown above the workspace while the current vault remains mounted.
class VaultWorkspaceNotice extends StatelessWidget {
  const VaultWorkspaceNotice(
    this.message, {
    super.key,
    this.error = false,
    this.actions = const [],
    this.inlineAction,
  });

  final String message;
  final bool error;
  final List<({String label, VoidCallback? run})> actions;
  final ({String label, VoidCallback run})? inlineAction;

  @override
  Widget build(BuildContext context) => Semantics(
    liveRegion: true,
    child: Padding(
      padding: const EdgeInsets.only(bottom: KSpace.xs),
      child: Material(
        color: Theme.of(context).colorScheme.surface,
        elevation: 3,
        borderRadius: BorderRadius.circular(12),
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: KSpace.md,
            vertical: KSpace.sm,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: inlineAction == null
                ? CrossAxisAlignment.start
                : CrossAxisAlignment.center,
            children: [
              if (error || actions.isNotEmpty) ...[
                Icon(
                  error ? Icons.error_outline : Icons.info_outline,
                  size: 20,
                  color: error ? Theme.of(context).colorScheme.error : null,
                ),
                const SizedBox(width: KSpace.sm),
              ],
              Flexible(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(message),
                    if (actions.isNotEmpty)
                      Wrap(
                        spacing: KSpace.sm,
                        children: [
                          for (final action in actions)
                            if (action.label == '关闭')
                              KIconButton(
                                tooltip: action.label,
                                icon: const Icon(Icons.close, size: 18),
                                onPressed: action.run,
                              )
                            else
                              KTextAction(
                                onPressed: action.run,
                                child: Text(action.label),
                              ),
                        ],
                      ),
                  ],
                ),
              ),
              if (inlineAction case final action?) ...[
                const SizedBox(width: KSpace.sm),
                KTextAction(
                  style: kTonalActionStyle(
                    context,
                    KDesign.of(context).navigationSelection,
                    KDesign.of(context).onNavigationSelection,
                  ),
                  onPressed: action.run,
                  child: Text(action.label),
                ),
              ],
            ],
          ),
        ),
      ),
    ),
  );
}
