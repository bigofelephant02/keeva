import 'dart:async';

import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:material_ui/material_ui.dart';

import '../host/effect_host.dart';
import '../platform/android_fill_bridge.dart';
import '../src/rust/api/access.dart';
import '../src/rust/api/autofill.dart';
import '../src/rust/api/passkey.dart';
import '../src/rust/api/session_views.dart';
import '../src/rust/api/ui.dart';
import '../src/rust/api/workspace_save.dart';
import '../theme/theme.dart';
import '../ui/ui.dart';
import 'access_feedback.dart';
import 'autofill_picker_views.dart';
import 'draft_save_feedback.dart';
import 'passkey_flow_views.dart';

class AutofillFlowPage extends StatefulWidget {
  const AutofillFlowPage({
    super.key,
    required this.host,
    required this.bridge,
    required this.request,
    this.clock,
    this.passkeyQueryAssertFn,
    this.passkeyPrepareCreateFn,
    this.passkeyConfirmCreateFn,
    this.passkeyCancelCreateFn,
  });

  final EffectHost host;
  final AndroidFillBridge bridge;
  final PendingSystemFillRequest request;
  final BigInt Function()? clock;
  final PasskeyAssertQueryResultView Function(
    PasskeyRequestContextView request,
    BigInt nowMs,
  )?
  passkeyQueryAssertFn;
  final PasskeyCreatePreviewView Function(
    PasskeyRequestContextView request,
    BigInt nowMs,
  )?
  passkeyPrepareCreateFn;
  final CommandResultView Function(
    PasskeyCreateConfirmInput confirm,
    BigInt nowMs,
  )?
  passkeyConfirmCreateFn;
  final void Function(String sessionId)? passkeyCancelCreateFn;

  @override
  State<AutofillFlowPage> createState() => _AutofillFlowPageState();
}

class _AutofillFlowPageState extends State<AutofillFlowPage>
    with WidgetsBindingObserver {
  final _confirmation = KConfirmationController();
  final _passkeyCreateKey = GlobalKey<PasskeyCreateFlowViewState>();
  final _search = TextEditingController();
  final _searchFocus = FocusNode(debugLabel: 'autofill-search');

  late AccessView _access;
  late final StreamSubscription<void> _changes;
  Timer? _searchDebounce;
  String? _targetLabel;
  List<SystemAutofillCandidateView> _candidates = const [];
  bool _showAppSearch = false;
  bool _pendingDispatched = false;
  bool _busy = false;
  bool _saving = false;
  int _requestGeneration = 0;
  PasskeyAssertQueryResultView_Candidates? _passkeyAssert;
  PasskeyCreatePreviewView? _passkeyCreate;
  String? _passkeyError;

  bool get _isPasskeyAssertMode =>
      widget.request.mode == 'passkey_assert' ||
      widget.request.mode == 'passkey_auth';
  bool get _isPasskeyCreateMode => widget.request.mode == 'passkey_create';

  PasskeyRequestContextView _passkeyContext() => PasskeyRequestContextView(
    requestJson: widget.request.requestJson ?? '',
    clientDataHashB64: widget.request.clientDataHashB64,
    appId: widget.request.appId,
    rawVerifiedOrigin: widget.request.rawCallingOrigin,
    apkCertSha256B64: widget.request.apkCertSha256B64,
  );

  bool _isActiveGeneration(int generation) =>
      mounted && generation == _requestGeneration;

  BigInt _nowMs() =>
      widget.clock?.call() ??
      BigInt.from(DateTime.now().millisecondsSinceEpoch);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _access = accessView();
    _targetLabel =
        widget.request.targetLabel ??
        widget.request.webDomain ??
        widget.request.appId;
    _changes = widget.host.changes.listen((_) => _onHostChanged());
    if (_access.phase == AccessPhase.unlocked) {
      final generation = _requestGeneration;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_isActiveGeneration(generation)) unawaited(_onUnlocked(generation));
      });
    }
  }

  @override
  void didUpdateWidget(AutofillFlowPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.request, widget.request)) {
      _requestGeneration++;
      _confirmation.dismiss();
      _searchDebounce?.cancel();
      _search.clear();
      _candidates = const [];
      _showAppSearch = false;
      _pendingDispatched = false;
      _busy = false;
      _saving = false;
      _passkeyAssert = null;
      _passkeyCreate = null;
      _passkeyError = null;
      _targetLabel =
          widget.request.targetLabel ??
          widget.request.webDomain ??
          widget.request.appId;
      _access = accessView();
      if (_access.phase == AccessPhase.locked) {
        unawaited(widget.host.run(armAutoQuickUnlockForAutofill()));
      }
      if (_access.phase == AccessPhase.unlocked) {
        final generation = _requestGeneration;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (_isActiveGeneration(generation)) {
            unawaited(_onUnlocked(generation));
          }
        });
      }
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final visibility = switch (state) {
      AppLifecycleState.resumed => WindowVisibilityView.foreground,
      AppLifecycleState.inactive => WindowVisibilityView.inactive,
      AppLifecycleState.hidden ||
      AppLifecycleState.paused => WindowVisibilityView.hidden,
      AppLifecycleState.detached => WindowVisibilityView.detached,
    };
    unawaited(
      widget.host.run(
        reportWindowVisibility(
          visibility: visibility,
          pageUnobstructed: _isUnlockPageUnobstructed(),
        ),
      ),
    );
  }

  bool _isUnlockPageUnobstructed() =>
      mounted &&
      _access.phase != AccessPhase.unlocked &&
      ModalRoute.of(context)?.isCurrent == true;

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _requestGeneration++;
    _searchDebounce?.cancel();
    unawaited(_changes.cancel());
    _confirmation.dispose();
    _search.dispose();
    _searchFocus.dispose();
    super.dispose();
  }

  void _onHostChanged() {
    if (!mounted) return;
    final next = accessView();
    final becameUnlocked =
        _access.phase != AccessPhase.unlocked &&
        next.phase == AccessPhase.unlocked;
    final locked = next.phase != AccessPhase.unlocked;
    if (locked) {
      _requestGeneration++;
      _confirmation.dismiss();
      _searchDebounce?.cancel();
    }
    setState(() {
      _access = next;
      if (locked) {
        _candidates = const [];
        _showAppSearch = false;
        _pendingDispatched = false;
        _busy = false;
        _saving = false;
        _passkeyAssert = null;
        _passkeyCreate = null;
        _passkeyError = null;
      }
    });
    if (becameUnlocked) {
      unawaited(_onUnlocked(_requestGeneration));
    }
  }

  Future<void> _onUnlocked(int generation) async {
    if (!_isActiveGeneration(generation)) return;
    if (_isPasskeyCreateMode) {
      _preparePasskeyCreate(generation);
      return;
    }
    if (_isPasskeyAssertMode) {
      final pendingToken = widget.request.pendingEntryToken;
      if (!_pendingDispatched &&
          pendingToken != null &&
          pendingToken.isNotEmpty) {
        _pendingDispatched = true;
        await _completePasskeyAssert(
          pendingToken,
          generation: generation,
          confirmed: false,
        );
        return;
      }
      _queryPasskeyAssert(generation);
      return;
    }
    final pendingToken = widget.request.pendingEntryToken;
    if (!_pendingDispatched &&
        pendingToken != null &&
        pendingToken.isNotEmpty) {
      _pendingDispatched = true;
      await _releaseCandidateToken(pendingToken, generation: generation);
      return;
    }
    _runQuery(generation);
  }

  void _queryPasskeyAssert(int generation) {
    if (!_isActiveGeneration(generation)) return;
    final queryFn =
        widget.passkeyQueryAssertFn ??
        (req, nowMs) => passkeyQueryAssert(request: req, nowMs: nowMs);
    final result = queryFn(_passkeyContext(), _nowMs());
    if (!_isActiveGeneration(generation)) return;
    switch (result) {
      case PasskeyAssertQueryResultView_Locked():
        setState(() {
          _access = accessView();
          _passkeyAssert = null;
          _passkeyError = null;
          _pendingDispatched = false;
          _busy = false;
        });
      case PasskeyAssertQueryResultView_Error(:final error):
        setState(() {
          _passkeyAssert = null;
          _passkeyError = passkeySessionErrorText(error);
        });
      case PasskeyAssertQueryResultView_Candidates():
        setState(() {
          _passkeyAssert = result;
          _passkeyError = null;
        });
    }
  }

  Future<void> _selectPasskeyCandidate(PasskeyAssertCandidateView item) async {
    if (_busy) return;
    final generation = _requestGeneration;
    final confirmed = item.requiresConfirmation;
    if (confirmed) {
      final appName = widget.request.appId?.trim();
      final detail = appName != null && appName.isNotEmpty
          ? '应用 $appName 请求使用 ${item.rpId} 的通行密钥登录'
          : '确认使用通行密钥登录 ${item.rpId}？';
      final accepted = await _confirmation.ask(
        context,
        title: '确认使用通行密钥？',
        subject: item.username.isNotEmpty ? item.username : item.entryTitle,
        detail: detail,
        action: '确认登录',
      );
      if (!_isActiveGeneration(generation) || !accepted) return;
    }
    await _completePasskeyAssert(
      item.token,
      generation: generation,
      title: item.entryTitle,
      username: item.username,
      confirmed: confirmed,
    );
  }

  Future<void> _completePasskeyAssert(
    String entryToken, {
    required int generation,
    String? title,
    String? username,
    bool confirmed = false,
  }) async {
    if (_busy || !_isActiveGeneration(generation)) return;
    setState(() => _busy = true);
    final completion = await widget.bridge.completePasskeyAssert(
      entryToken: entryToken,
      title: title,
      username: username,
      confirmed: confirmed,
    );
    if (!mounted || !_isActiveGeneration(generation)) return;
    switch (completion.status) {
      case SystemFillStatus.done:
        setState(() => _busy = false);
      case SystemFillStatus.needsConfirmation:
        setState(() => _busy = false);
        final accepted = await _confirmation.ask(
          context,
          title: '确认使用通行密钥？',
          subject: completion.entryTitle ?? title ?? '',
          detail: '确认使用通行密钥登录 ${completion.targetLabel ?? _displayTarget()}？',
          action: '确认登录',
        );
        if (!_isActiveGeneration(generation)) return;
        if (accepted) {
          await _completePasskeyAssert(
            entryToken,
            generation: generation,
            title: title,
            username: username,
            confirmed: true,
          );
        } else {
          _queryPasskeyAssert(generation);
        }
      case SystemFillStatus.locked:
        setState(() {
          _busy = false;
          _access = accessView();
          _passkeyAssert = null;
          _pendingDispatched = false;
        });
      case SystemFillStatus.expired:
      case SystemFillStatus.invalidToken:
        setState(() => _busy = false);
        showToast(context, '通行密钥请求已过期，已重新加载', tone: KToastTone.info);
        _queryPasskeyAssert(generation);
      case SystemFillStatus.unavailable:
      case SystemFillStatus.failed:
        setState(() {
          _busy = false;
          _passkeyError = '无法完成通行密钥验证，请重试';
        });
    }
  }

  void _preparePasskeyCreate(int generation) {
    if (!_isActiveGeneration(generation)) return;
    final prepareFn =
        widget.passkeyPrepareCreateFn ??
        (req, nowMs) => passkeyPrepareCreate(request: req, nowMs: nowMs);
    try {
      final preview = prepareFn(_passkeyContext(), _nowMs());
      if (!_isActiveGeneration(generation)) return;
      setState(() {
        _passkeyCreate = preview;
        _passkeyError = null;
      });
    } on PasskeySessionErrorView catch (error) {
      if (!_isActiveGeneration(generation)) return;
      setState(() {
        _passkeyCreate = null;
        _passkeyError = passkeySessionErrorText(error);
      });
    } on Object {
      if (!_isActiveGeneration(generation)) return;
      setState(() {
        _passkeyCreate = null;
        _passkeyError = '无法准备通行密钥请求，请重试';
      });
    }
  }

  Future<void> _submitPasskeyCreate(
    PasskeyCreateTargetInput target, {
    required bool overwriteConfirmed,
  }) async {
    final preview = _passkeyCreate;
    if (_busy || preview == null || !preview.canSave) return;
    final generation = _requestGeneration;
    setState(() {
      _busy = true;
      _saving = true;
      _passkeyError = null;
    });
    final confirmFn =
        widget.passkeyConfirmCreateFn ??
        (confirm, nowMs) =>
            passkeyConfirmCreate(confirm: confirm, nowMs: nowMs);
    try {
      final reply = confirmFn(
        PasskeyCreateConfirmInput(
          sessionId: preview.sessionId,
          target: target,
          overwriteConfirmed: overwriteConfirmed,
        ),
        _nowMs(),
      );
      final events = await widget.host.run(reply);
      if (!_isActiveGeneration(generation)) return;
      final saved = events
          .whereType<EventView_Save>()
          .map((e) => e.event)
          .whereType<SaveEventView_PasskeyCreated>()
          .where((e) => e.sessionId == preview.sessionId)
          .firstOrNull;
      if (saved == null) {
        final failed = saveResult(events);
        final message = switch (failed) {
          SaveEventView_Failed(:final issue) => draftSaveIssueText(issue),
          _ => '保存通行密钥失败，未向网站返回注册结果',
        };
        setState(() {
          _busy = false;
          _saving = false;
          _passkeyError = message;
        });
        return;
      }
      final completion = await widget.bridge.completePasskeyCreate(
        sessionId: saved.sessionId,
      );
      if (!_isActiveGeneration(generation)) return;
      if (!completion.isDone) {
        setState(() {
          _busy = false;
          _saving = false;
          _passkeyError = '通行密钥已保存到密码库，但无法返回给原应用或网站，请返回检查是否已生效';
        });
        return;
      }
      setState(() {
        _busy = false;
        _saving = false;
      });
    } on PasskeySessionErrorView catch (error) {
      if (!_isActiveGeneration(generation)) return;
      setState(() {
        _busy = false;
        _saving = false;
        _passkeyError = passkeySessionErrorText(error);
      });
    } on Object {
      if (!_isActiveGeneration(generation)) return;
      setState(() {
        _busy = false;
        _saving = false;
        _passkeyError = '保存通行密钥失败，请重试';
      });
    }
  }

  void _onSearchChanged() {
    _searchDebounce?.cancel();
    final generation = _requestGeneration;
    setState(() {});
    if (_search.text.trim().isEmpty) {
      _runQuery(generation);
      return;
    }
    _searchDebounce = Timer(KDurations.searchDebounce, () {
      if (!_isActiveGeneration(generation)) return;
      _runQuery(generation);
    });
  }

  void _runQuery([int? expectedGeneration]) {
    final generation = expectedGeneration ?? _requestGeneration;
    if (!_isActiveGeneration(generation)) return;
    final result = systemAutofillQuery(
      query: widget.request.toQuery(search: _search.text),
      nowMs: _nowMs(),
    );
    if (!_isActiveGeneration(generation)) return;
    switch (result) {
      case SystemAutofillQueryResultView_Locked():
        _requestGeneration++;
        _confirmation.dismiss();
        _searchDebounce?.cancel();
        setState(() {
          _access = accessView();
          _candidates = const [];
          _showAppSearch = false;
          _pendingDispatched = false;
          _busy = false;
        });
      case SystemAutofillQueryResultView_Candidates(
        :final targetLabel,
        :final showAppSearch,
        :final items,
      ):
        setState(() {
          _targetLabel = targetLabel.isNotEmpty
              ? targetLabel
              : (_targetLabel ?? '');
          _showAppSearch = showAppSearch;
          _candidates = items;
        });
    }
  }

  Future<void> _selectCandidate(SystemAutofillCandidateView item) async {
    if (_busy) return;
    final generation = _requestGeneration;
    if (widget.request.mode == 'credential_auth') {
      final confirmed = item.requiresConfirmation;
      if (confirmed) {
        final target = _displayTarget();
        final accepted = await _confirmation.ask(
          context,
          title: '确认自动填充？',
          subject: autofillCandidatePrimaryLabel(item),
          detail: '将此条目填入 $target',
          action: '确认填充',
        );
        if (!_isActiveGeneration(generation) || !accepted) return;
      }
      await _releaseCandidateToken(
        item.entryToken,
        generation: generation,
        title: item.title,
        username: item.username,
        confirmed: confirmed,
      );
      return;
    }
    await _releaseCandidateToken(item.entryToken, generation: generation);
  }

  Future<void> _releaseCandidateToken(
    String entryToken, {
    required int generation,
    String? title,
    String? username,
    bool confirmed = false,
  }) async {
    if (_busy || !_isActiveGeneration(generation)) return;
    setState(() => _busy = true);
    final completion = await widget.bridge.completeFill(
      entryToken: entryToken,
      title: title,
      username: username,
      confirmed: confirmed,
    );
    if (!_isActiveGeneration(generation)) return;
    await _handleCompletion(
      completion,
      entryToken: entryToken,
      generation: generation,
      title: title,
      username: username,
    );
  }

  Future<void> _handleCompletion(
    SystemFillCompletion completion, {
    required String entryToken,
    required int generation,
    String? title,
    String? username,
  }) async {
    switch (completion.status) {
      case SystemFillStatus.done:
        if (_isActiveGeneration(generation)) setState(() => _busy = false);
      case SystemFillStatus.needsConfirmation:
        setState(() => _busy = false);
        final accepted = await _confirmation.ask(
          context,
          title: '确认自动填充？',
          subject: completion.entryTitle ?? title ?? '',
          detail: '将此条目填入 ${completion.targetLabel ?? _displayTarget()}',
          action: '确认填充',
        );
        if (!_isActiveGeneration(generation)) return;
        if (accepted) {
          await _releaseCandidateToken(
            entryToken,
            generation: generation,
            title: title,
            username: username,
            confirmed: true,
          );
        } else {
          _runQuery(generation);
        }
      case SystemFillStatus.locked:
        _requestGeneration++;
        _confirmation.dismiss();
        _searchDebounce?.cancel();
        setState(() {
          _busy = false;
          _access = accessView();
          _candidates = const [];
          _showAppSearch = false;
          _pendingDispatched = false;
        });
      case SystemFillStatus.expired:
      case SystemFillStatus.invalidToken:
        setState(() => _busy = false);
        showToast(context, '匹配结果已过期，已重新匹配', tone: KToastTone.info);
        _runQuery(generation);
      case SystemFillStatus.unavailable:
        setState(() => _busy = false);
        showToast(
          context,
          '此条目缺少当前表单所需字段，请先在 Keeva 中补全',
          tone: KToastTone.error,
        );
      case SystemFillStatus.failed:
        setState(() => _busy = false);
        showToast(context, '无法完成填充，请重试', tone: KToastTone.error);
    }
  }

  void _handleEscapeOrBack() {
    if (_saving) return;
    if (_passkeyCreateKey.currentState?.dismissPendingOverlay() == true) return;
    unawaited(_cancel());
  }

  Future<void> _cancel() {
    if (_saving) return Future.value();
    unawaited(widget.host.run(reportAutoQuickUnlockInput()));
    final sessionId = _passkeyCreate?.sessionId;
    if (sessionId != null) {
      final cancelFn =
          widget.passkeyCancelCreateFn ??
          (id) => passkeyCancelCreate(sessionId: id);
      cancelFn(sessionId);
    }
    return widget.bridge.cancelFill();
  }

  String _displayTarget() {
    final label = _targetLabel?.trim() ?? '';
    if (label.isNotEmpty) return label;
    return widget.request.webDomain ?? widget.request.appId ?? '当前应用';
  }

  Widget _buildUnlockedBody() {
    if (_isPasskeyCreateMode) {
      final preview = _passkeyCreate;
      if (preview == null) {
        return PasskeyCreatePendingView(
          rpId: widget.request.rpId ?? '',
          originLabel: widget.request.rawCallingOrigin ?? '',
          originVerifiedByBrowser: widget.request.rawCallingOrigin != null,
          appId: widget.request.appId,
          errorText: _passkeyError,
          onCancel: _cancel,
          onRetry: () {
            setState(() => _passkeyError = null);
            _preparePasskeyCreate(_requestGeneration);
          },
        );
      }
      return PasskeyCreateFlowView(
        key: _passkeyCreateKey,
        preview: preview,
        busy: _busy,
        saving: _saving,
        errorText: _passkeyError,
        onCancel: _cancel,
        onConfirmExisting: (candidate, overwrite) => unawaited(
          _submitPasskeyCreate(
            PasskeyCreateTargetInput.existing(entryId: candidate.entryId),
            overwriteConfirmed: overwrite,
          ),
        ),
        onConfirmNewLogin: (title, username, url) => unawaited(
          _submitPasskeyCreate(
            PasskeyCreateTargetInput.newLogin(
              title: title,
              username: username,
              url: url,
            ),
            overwriteConfirmed: false,
          ),
        ),
      );
    }
    if (_isPasskeyAssertMode) {
      final result = _passkeyAssert;
      return PasskeyAssertFlowView(
        rpId: result?.rpId ?? widget.request.rpId ?? '',
        originLabel:
            result?.originLabel ?? widget.request.rawCallingOrigin ?? '',
        originVerifiedByBrowser:
            result?.originVerifiedByBrowser ??
            (widget.request.rawCallingOrigin != null),
        appId: result?.appId ?? widget.request.appId,
        items: result?.items ?? const [],
        busy: _busy,
        errorText: _passkeyError,
        onCancel: _cancel,
        onSelect: (item) => unawaited(_selectPasskeyCandidate(item)),
      );
    }
    return AutofillCandidatePickerView(
      target: _displayTarget(),
      showAppSearch: _showAppSearch,
      searchController: _search,
      searchFocusNode: _searchFocus,
      candidates: _candidates,
      busy: _busy,
      onCancel: _cancel,
      onSearchChanged: _onSearchChanged,
      onSearchSubmitted: () {
        _searchDebounce?.cancel();
        _runQuery(_requestGeneration);
        _searchFocus.unfocus();
      },
      onSearchClear: () {
        _searchDebounce?.cancel();
        _search.clear();
        _runQuery(_requestGeneration);
        _searchFocus.requestFocus();
      },
      onSelectCandidate: _selectCandidate,
    );
  }

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    final unlocked = _access.phase == AccessPhase.unlocked;
    return PopScope<Object?>(
      canPop: false,
      onPopInvokedWithResult: (popped, _) {
        if (!popped) _handleEscapeOrBack();
      },
      child: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.escape): _handleEscapeOrBack,
        },
        child: KWindowChrome.systemOverlay(
          brightness: Theme.of(context).brightness,
          child: Scaffold(
            resizeToAvoidBottomInset: false,
            backgroundColor: ui.colors.surface,
            body: KAmbientCanvas.settings(
              child: unlocked
                  ? _buildUnlockedBody()
                  : AutofillUnlockView(
                      access: _access,
                      onTryAutoQuickUnlock: (presentation) => widget.host.run(
                        tryAutoQuickUnlock(presentation: presentation),
                      ),
                      onAutoQuickUnlockInput: () => unawaited(
                        widget.host.run(reportAutoQuickUnlockInput()),
                      ),
                      isAutoQuickUnlockUnobstructed: _isUnlockPageUnobstructed,
                      onIntent: widget.host.submitAccessIntent,
                      onCancel: _cancel,
                    ),
            ),
          ),
        ),
      ),
    );
  }
}
