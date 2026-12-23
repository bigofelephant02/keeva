import 'dart:async' show FutureOr, unawaited;

import '../src/rust/api/access.dart';
import '../src/rust/api/vault.dart' show UnavailableReasonView;

import 'package:material_ui/material_ui.dart';

import '../theme/theme.dart';
import '../ui/glyphs.dart' show Glyph;
import '../ui/ui.dart';
import 'access_feedback.dart';
import 'access_recovery_card.dart';
import 'shared/access_visuals.dart';
import 'unlock_form_card.dart';
import 'unlock_intro_overlay.dart';
import 'vault_picker_menu.dart';

class UnlockPage extends StatefulWidget {
  const UnlockPage({
    super.key,
    required this.view,
    required this.onIntent,
    required this.onCreate,
    this.onRemoteSources,
    this.onReauthorizeWebdav,
    this.onTryAutoQuickUnlock,
    this.onAutoQuickUnlockInput,
    this.isAutoQuickUnlockUnobstructed,
    this.topActions,
    this.skipSplashHold = false,
  });

  final AccessView view;
  final FutureOr<void> Function(AccessIntent) onIntent;
  final VoidCallback onCreate;
  final VoidCallback? onRemoteSources;
  final ValueChanged<String>? onReauthorizeWebdav;
  final Future<void> Function(UnlockPresentationView presentation)?
  onTryAutoQuickUnlock;
  final VoidCallback? onAutoQuickUnlockInput;
  final bool Function()? isAutoQuickUnlockUnobstructed;
  final Widget? topActions;
  final bool skipSplashHold;

  @override
  State<UnlockPage> createState() => _UnlockPageState();
}

class _UnlockPageState extends State<UnlockPage> with TickerProviderStateMixin {
  final _password = TextEditingController();
  final _passwordFocus = FocusNode();
  final _keyFileFocus = FocusNode();
  final _pickerKey = GlobalKey<VaultPickerMenuState>();
  final _formLogo = GlobalKey();

  bool _precachedMark = false;
  BigInt? _editedSinceIssue;
  bool _revealPassword = false;
  bool _pickerOverlayOpen = false;
  RecoveryActionKindView? _busyRecoveryAction;
  bool _autoQuickCheckScheduled = false;
  bool _autoQuickRequestInFlight = false;
  bool _submittingUnlock = false;
  int _unlockSubmitGen = 0;

  String? get _selected => widget.view.target?.id;
  List<VaultSummary> get _recent => widget.view.recent;
  bool get _restoring => widget.view.phase == AccessPhase.restoring;
  bool get _busy =>
      _submittingUnlock ||
      widget.view.phase == AccessPhase.unlocking ||
      widget.view.phase == AccessPhase.checking;

  void _send(AccessIntentKind kind, {String? id, String? secret}) =>
      _dispatchIntent(AccessIntent(kind: kind, id: id, secret: secret));

  void _dispatchIntent(AccessIntent intent) {
    final isUnlock =
        intent.kind == AccessIntentKind.unlockWithPassword ||
        intent.kind == AccessIntentKind.quickUnlock;
    if (!isUnlock) {
      widget.onIntent(intent);
      return;
    }
    final gen = ++_unlockSubmitGen;
    final pending = widget.onIntent(intent);
    if (pending is Future) {
      if (!_submittingUnlock && mounted) {
        setState(() => _submittingUnlock = true);
      } else {
        _submittingUnlock = true;
      }
      unawaited(
        pending.whenComplete(() {
          if (mounted && _unlockSubmitGen == gen && _submittingUnlock) {
            setState(() => _submittingUnlock = false);
          }
        }),
      );
    }
  }

  AccessAction? _action(AccessIntentKind kind, String? id) {
    for (final action in widget.view.actions) {
      if (action.kind == kind && action.id == id) return action;
    }
    return null;
  }

  bool _enabled(AccessIntentKind kind, [String? id]) =>
      _action(kind, id)?.enabled ?? false;

  @override
  void initState() {
    super.initState();
    _scheduleAutoQuickUnlockCheck();
  }

  void _scheduleAutoQuickUnlockCheck() {
    if (widget.onTryAutoQuickUnlock == null ||
        !widget.view.autoQuickUnlockReady ||
        _autoQuickCheckScheduled ||
        _autoQuickRequestInFlight) {
      return;
    }
    _autoQuickCheckScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _autoQuickCheckScheduled = false;
      if (mounted) _tryAutoQuickUnlock();
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  void _tryAutoQuickUnlock() {
    final tryAuto = widget.onTryAutoQuickUnlock;
    if (tryAuto == null ||
        !widget.view.autoQuickUnlockReady ||
        _autoQuickRequestInFlight) {
      return;
    }
    final still =
        widget.skipSplashHold || MediaQuery.disableAnimationsOf(context);
    final splash = _restoring || (_splashHold && !still);
    final introDone = !splash && _introDone(context);
    if (!introDone) return;
    final unobstructed =
        !_pickerOverlayOpen &&
        (widget.isAutoQuickUnlockUnobstructed?.call() ?? true);
    _autoQuickRequestInFlight = true;
    unawaited(
      tryAuto(
        UnlockPresentationView(
          introDone: introDone,
          pageUnobstructed: unobstructed,
          hasPasswordDraft: _password.text.isNotEmpty,
        ),
      ).whenComplete(() {
        _autoQuickRequestInFlight = false;
      }),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_precachedMark) {
      _precachedMark = true;
      unawaited(precacheImage(kBrandMarkAsset, context));
    }
    _scheduleAutoQuickUnlockCheck();
    final still =
        widget.skipSplashHold || MediaQuery.disableAnimationsOf(context);
    if (still) {
      _splashHold = false;
      _hold?.stop();
      if (_intro case final intro? when !intro.isCompleted) {
        _completingIntroInDependencies = true;
        try {
          intro.value = 1;
        } finally {
          _completingIntroInDependencies = false;
        }
      }
      return;
    }
    if (widget.skipSplashHold) {
      _splashHold = false;
      _hold?.stop();
      return;
    }
    if (_splashHold && _hold == null) {
      _hold = AnimationController(vsync: this, duration: KDurations.splashHold)
        ..addStatusListener(_onHoldStatusChanged)
        ..forward();
    }
  }

  void _onHoldStatusChanged(AnimationStatus status) {
    if (status == AnimationStatus.completed && mounted) {
      setState(() => _splashHold = false);
      _scheduleAutoQuickUnlockCheck();
      if (!_restoring && !KUi.of(context).touch && _selected != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && !_restoring && _selected != null) {
            _focusCurrentTarget();
          }
        });
      }
    }
  }

  void _onIntroStatusChanged(AnimationStatus status) {
    if (status == AnimationStatus.completed &&
        mounted &&
        !_completingIntroInDependencies) {
      setState(() {});
      _scheduleAutoQuickUnlockCheck();
    }
  }

  @override
  void didUpdateWidget(UnlockPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    _scheduleAutoQuickUnlockCheck();
    final changedTarget = oldWidget.view.target?.id != _selected;
    final finished =
        oldWidget.view.phase == AccessPhase.unlocking &&
        widget.view.phase == AccessPhase.locked;
    final issue = widget.view.issue;
    if (changedTarget ||
        widget.view.phase == AccessPhase.unlocked ||
        finished) {
      _submittingUnlock = false;
      _unlockSubmitGen++;
    }
    if (changedTarget) {
      _password.clear();
      _revealPassword = false;
    }
    if (changedTarget || !_busy) {
      _busyRecoveryAction = null;
    }
    if (changedTarget ||
        issue == null ||
        oldWidget.view.issue?.serial != issue.serial) {
      _editedSinceIssue = null;
    }
    final nextIssue =
        issue != null && oldWidget.view.issue?.serial != issue.serial;
    final changedAccess =
        oldWidget.view.target?.unavailableReason !=
        widget.view.target?.unavailableReason;
    if (!changedTarget && !nextIssue && !finished && !changedAccess) return;
    _scheduleUpdateEffects(
      targetId: _selected,
      issue: issue,
      nextIssue: nextIssue,
      changedTarget: changedTarget,
      changedAccess: changedAccess,
      finished: finished,
    );
  }

  void _scheduleUpdateEffects({
    required String? targetId,
    required AccessIssue? issue,
    required bool nextIssue,
    required bool changedTarget,
    required bool changedAccess,
    required bool finished,
  }) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (nextIssue &&
          issue != null &&
          widget.view.issue == issue &&
          widget.view.target?.id == targetId &&
          (issue.id == null || issue.id == _selected)) {
        final message = accessToastText(
          issue,
          biometricName(widget.view.biometric),
          unavailableReason: widget.view.target?.unavailableReason,
        );
        if (message != null) {
          KStatusToast.show(context, message, tone: KToastTone.error);
        }
      }
      if (_selected != null &&
          widget.view.target?.id == targetId &&
          (changedTarget ||
              changedAccess ||
              finished ||
              (nextIssue &&
                  issue != null &&
                  widget.view.issue == issue &&
                  (issue.id == null || issue.id == _selected) &&
                  (issue.kind == AccessIssueKind.requiresPassword ||
                      issue.kind == AccessIssueKind.quick ||
                      issue.kind == AccessIssueKind.password ||
                      issue.kind == AccessIssueKind.keyFile)))) {
        if (nextIssue && issue?.kind == AccessIssueKind.keyFile) {
          _keyFileFocus.requestFocus();
        } else {
          _focusCurrentTarget();
        }
      }
    });
  }

  void _focusCurrentTarget() {
    final reason =
        widget.view.recovery?.reason ?? widget.view.target?.unavailableReason;
    if (reason != null) {
      _pickerKey.currentState?.focusTrigger();
    } else {
      _passwordFocus.requestFocus();
    }
  }

  void _open() => _send(AccessIntentKind.openFile);

  bool get _canOpen => widget.onRemoteSources != null
      ? !_busy
      : _enabled(AccessIntentKind.openFile);

  void _openSource() {
    if (widget.onRemoteSources case final openPicker?) {
      openPicker();
    } else {
      _open();
    }
  }

  void _unlock() {
    if (_busy ||
        _action(AccessIntentKind.unlockWithPassword, _selected)?.enabled !=
            true) {
      return;
    }
    final text = _password.text;
    _password.clear();
    _revealPassword = false;
    _editedSinceIssue = null;
    final intent = AccessIntent(
      kind: AccessIntentKind.unlockWithPassword,
      id: _selected,
      secret: text,
    );
    final gen = ++_unlockSubmitGen;
    final pending = widget.onIntent(intent);
    if (pending is Future) {
      setState(() => _submittingUnlock = true);
      unawaited(
        pending.whenComplete(() {
          if (mounted && _unlockSubmitGen == gen && _submittingUnlock) {
            setState(() => _submittingUnlock = false);
          }
        }),
      );
    } else {
      setState(() {});
    }
  }

  final _introStack = GlobalKey();
  AnimationController? _hold;
  AnimationController? _intro;
  bool _splashHold = true;
  bool _introStarted = false;
  bool _completingIntroInDependencies = false;

  bool _introDone(BuildContext context) =>
      widget.skipSplashHold ||
      MediaQuery.disableAnimationsOf(context) ||
      (_intro?.isCompleted ?? false);

  @override
  Widget build(BuildContext context) => KWindowChrome.systemOverlay(
    brightness: Theme.of(context).brightness,
    child: PopScope<Object?>(
      canPop: !_pickerOverlayOpen,
      onPopInvokedWithResult: (popped, _) {
        if (popped) return;
        _pickerKey.currentState?.dismissTopOverlay();
      },
      child: _animatedAccess(context),
    ),
  );

  Widget _animatedAccess(BuildContext context) {
    final still =
        widget.skipSplashHold || MediaQuery.disableAnimationsOf(context);
    final splash = _restoring || (_splashHold && !still);
    if (!splash && !still && !_introStarted) {
      _introStarted = true;
      final intro = _intro ??= AnimationController(
        vsync: this,
        duration: KDurations.logoTravel,
      )..addStatusListener(_onIntroStatusChanged);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted &&
            !MediaQuery.disableAnimationsOf(context) &&
            !intro.isCompleted) {
          intro.forward();
        }
      });
    }
    return AnimatedBuilder(
      animation: _intro ?? const AlwaysStoppedAnimation<double>(1),
      child: _restoring ? null : RepaintBoundary(child: _access(context)),
      builder: (context, access) =>
          _buildAnimatedStack(context, access, splash: splash, still: still),
    );
  }

  Widget _buildAnimatedStack(
    BuildContext context,
    Widget? access, {
    required bool splash,
    required bool still,
  }) {
    final ui = KUi.of(context);
    final chrome = KWindowChrome.directionalPaddingOf(context);
    final done = !splash && _introDone(context);
    final t = splash ? 0.0 : (still ? 1.0 : (_intro?.value ?? 0.0));
    final fly = Curves.easeInOutCubic.transform(t);
    final formT = const Interval(
      KBrand.formRevealStartFraction,
      1,
      curve: Curves.easeOut,
    ).transform(t);
    final riseOffset = KBrand.introRise * (1 - formT);
    return Stack(
      key: _introStack,
      fit: StackFit.expand,
      children: [
        KWindowChrome.titlebarDragBand(context),
        if (!_restoring)
          Positioned.fill(
            child: IgnorePointer(
              ignoring: splash,
              child: ExcludeFocus(
                excluding: splash,
                child: ExcludeSemantics(
                  excluding: splash,
                  child: FadeTransition(
                    opacity: AlwaysStoppedAnimation(formT),
                    child: Transform.translate(
                      offset: Offset(0, riseOffset),
                      child: access,
                    ),
                  ),
                ),
              ),
            ),
          ),
        if (widget.topActions case final topActions?
            when !_restoring && formT > 0)
          PositionedDirectional(
            top: KSpace.sm + chrome.top,
            end: ui.metrics.pageInset + chrome.end,
            child: FadeTransition(
              opacity: AlwaysStoppedAnimation(formT),
              child: topActions,
            ),
          ),
        if (!done)
          Positioned.fill(
            child: IgnorePointer(
              child: LayoutBuilder(
                builder: (context, box) => Stack(
                  fit: StackFit.expand,
                  children: [
                    UnlockSplashMark(
                      box: box,
                      formLogoKey: _formLogo,
                      fly: fly,
                      still: still,
                      stackKey: _introStack,
                      riseOffset: riseOffset,
                      skipSplashFade:
                          Theme.of(context).platform == TargetPlatform.android,
                    ),
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildPicker(VaultSummary? target) => VaultPickerMenu(
    key: _pickerKey,
    target: target,
    recent: _recent,
    actions: widget.view.actions,
    busy: _busy,
    canOpen: _canOpen,
    onSelectRecent: (id) => _send(AccessIntentKind.selectRecent, id: id),
    onOpenSource: _openSource,
    onCreateVault: widget.onCreate,
    onIntent: widget.onIntent,
    onBeforeOpenMenu: () => _passwordFocus.unfocus(),
    onFocusTargetAfterSelect: _focusCurrentTarget,
    onOverlayOpenChanged: (open) {
      if (open) widget.onAutoQuickUnlockInput?.call();
      if (mounted && _pickerOverlayOpen != open) {
        setState(() => _pickerOverlayOpen = open);
      }
    },
  );

  List<Widget> _buildWelcomeChildren() => [
    if (_recent.isNotEmpty) ...[
      const SizedBox(height: KSpace.lg),
      _buildPicker(null),
    ],
    SizedBox(height: _recent.isEmpty ? KSpace.welcomeActionGap : KSpace.xl),
    KButton(
      '打开密码库…',
      key: const Key('open'),
      kind: KButtonKind.primary,
      glyph: Glyph.folder,
      layout: KButtonLayout.form,
      onPressed: _canOpen ? _openSource : null,
    ),
    const SizedBox(height: KSpace.md),
    KButton(
      '新建密码库',
      key: const Key('create'),
      kind: KButtonKind.tonal,
      glyph: Glyph.plus,
      layout: KButtonLayout.form,
      onPressed: _busy ? null : widget.onCreate,
    ),
  ];

  Widget _access(BuildContext context) {
    final ui = KUi.of(context);
    final current = widget.view.target;
    final recovery = widget.view.recovery;
    final issue = widget.view.issue;
    final issueForTarget =
        issue != null && (issue.id == null || issue.id == _selected);
    final passwordError =
        !_busy &&
            issueForTarget &&
            issue.kind == AccessIssueKind.password &&
            issue.serial != _editedSinceIssue
        ? errorText(issue.openError)
        : null;
    final keyFileError =
        !_busy && issueForTarget && issue.kind == AccessIssueKind.keyFile
        ? keyFileOpenErrorText(issue.openError)
        : null;
    final unavailableReason = recovery?.reason ?? current?.unavailableReason;
    final unavailable = current != null && unavailableReason != null;
    final compact = MediaQuery.sizeOf(context).width < KBreakpoint.medium;
    final keyboardOpen = View.of(context).viewInsets.bottom > 0;
    return KAccessStage(
      reserveKeyboardToast: true,
      reserveTopAction: ui.touch,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AccessHeading(
            title: current == null ? 'Keeva' : null,
            markKey: _formLogo,
            showMark: _introDone(context),
          ),
          if (current == null)
            ..._buildWelcomeChildren()
          else ...[
            SizedBox(height: compact ? KSpace.md : KSpace.formAction),
            _buildPicker(current),
            if (unavailable) ...[
              const SizedBox(height: KSpace.xs),
              Center(
                child: KStatusChip(
                  key: const Key('unavailable-heading'),
                  label: unavailableCopy(unavailableReason).heading,
                  tone:
                      unavailableReason ==
                          UnavailableReasonView.permissionDenied
                      ? KStatusTone.warning
                      : KStatusTone.error,
                  glyph:
                      unavailableReason ==
                          UnavailableReasonView.permissionDenied
                      ? Glyph.lock
                      : Glyph.info,
                  pill: true,
                ),
              ),
            ],
            SizedBox(height: compact && keyboardOpen ? KSpace.md : KSpace.xl),
            if (unavailable)
              AccessRecoveryCard(
                target: current,
                recovery: recovery,
                busy: _busy,
                busyAction: _busyRecoveryAction,
                onOpenOther: _openSource,
                onIntent: widget.onIntent,
                onReauthorizeWebdav: widget.onReauthorizeWebdav,
                onRecoveryAction: (kind) {
                  if (_busyRecoveryAction != kind) {
                    setState(() => _busyRecoveryAction = kind);
                  }
                },
              )
            else
              _buildUnlockForm(current, compact, passwordError, keyFileError),
          ],
        ],
      ),
    );
  }

  Widget _buildUnlockForm(
    VaultSummary current,
    bool compact,
    String? passwordError,
    String? keyFileError,
  ) => UnlockFormCard(
    target: current,
    passwordController: _password,
    passwordFocusNode: _passwordFocus,
    keyFileFocusNode: _keyFileFocus,
    revealPassword: _revealPassword,
    onToggleReveal: () => setState(() => _revealPassword = !_revealPassword),
    busy: _busy,
    checking: widget.view.phase == AccessPhase.checking,
    compact: compact,
    canUnlock: _enabled(AccessIntentKind.unlockWithPassword, current.id),
    passwordError: passwordError,
    onPasswordChanged: (value) {
      if (value.isNotEmpty) widget.onAutoQuickUnlockInput?.call();
      if (passwordError != null) {
        setState(() => _editedSinceIssue = widget.view.issue?.serial);
      }
    },
    onUnlock: _unlock,
    chooseKeyFileAction: _action(AccessIntentKind.chooseKeyFile, current.id),
    clearKeyFileAction: _action(AccessIntentKind.clearKeyFile, current.id),
    keyFileError: keyFileError,
    quickUnlockAction: _action(AccessIntentKind.quickUnlock, current.id),
    biometric: widget.view.biometric,
    onIntent: _dispatchIntent,
  );

  @override
  void dispose() {
    _hold?.dispose();
    _intro?.dispose();
    _password.clear();
    _password.dispose();
    _passwordFocus.dispose();
    _keyFileFocus.dispose();
    super.dispose();
  }
}
