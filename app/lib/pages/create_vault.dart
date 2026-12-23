import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:material_ui/material_ui.dart';

import '../host/effect_host.dart';
import '../src/rust/api/remote.dart';
import '../src/rust/api/session.dart' show createVaultValidated;
import '../src/rust/api/session_views.dart';
import '../src/rust/api/ui.dart';
import '../src/rust/api/vault.dart' show passwordStrength;
import '../theme/theme.dart';
import '../ui/glyphs.dart' show Glyph;
import '../ui/ui.dart';
import 'access_feedback.dart';
import 'create_vault_sections.dart';
import 'remote_sources_controller.dart' show RemoteFolderPick;
import 'shared/access_visuals.dart';

typedef CreateVaultValidatedRunner = Future<CommandResultView> Function({
  required String name,
  required String master,
  required String confirmation,
  required bool generateKeyFile,
  required CreateDestinationView destination,
});

class CreateVaultForm extends StatefulWidget {
  const CreateVaultForm({
    super.key,
    required this.onCancel,
    this.host,
    this.onSubmit,
    this.createVault,
    this.busy = false,
    this.error,
    this.remoteConnections = const [],
    this.initialDestination,
    this.onPickRemoteFolder,
  });

  final EffectHost? host;
  final Future<void> Function(Future<CommandResultView> Function() submit)?
  onSubmit;
  final CreateVaultValidatedRunner? createVault;
  final VoidCallback onCancel;
  final bool busy;
  final String? error;
  final List<ConnectionSummaryView> remoteConnections;
  final RemoteFolderPick? initialDestination;
  final Future<RemoteFolderPick?> Function(
    ConnectionSummaryView? initialConnection,
  )?
  onPickRemoteFolder;

  @override
  State<CreateVaultForm> createState() => _CreateVaultFormState();
}

class _CreateVaultFormState extends State<CreateVaultForm> {
  final _name = TextEditingController();
  final _master = TextEditingController();
  final _confirm = TextEditingController();
  final _nameFocus = FocusNode();
  final _masterFocus = FocusNode();
  final _confirmFocus = FocusNode();
  final _cancelConfirm = KConfirmationController();
  int _score = 0;
  bool _revealMaster = false;
  bool _revealConfirm = false;
  bool _submitting = false;
  bool _generateKeyFile = false;
  CreateValidationErrorView? _validationError;
  RemoteFolderPick? _remoteDestination;

  bool get _isBusy => widget.busy || _submitting;

  @override
  void initState() {
    super.initState();
    _remoteDestination = widget.initialDestination;
  }

  String _pendingKeyFileName() {
    final trimmed = _name.text.trim();
    return trimmed.isEmpty ? '密钥文件.keyx' : '$trimmed.keyx';
  }

  String _locationLabel() {
    final remote = _remoteDestination;
    if (remote == null) return '本机';
    final base = formatRemoteSourceLabel(
      remote.connection.kind,
      remote.connection.displayName,
    );
    return remote.folderPath == '/' ? base : '$base · ${remote.folderPath}';
  }

  Future<void> _chooseRemoteConnection(ConnectionSummaryView? conn) async {
    if (widget.onPickRemoteFolder case final picker?) {
      final picked = await picker(conn);
      if (mounted && picked != null) {
        setState(() => _remoteDestination = picked);
      }
    } else if (conn != null) {
      setState(
        () => _remoteDestination = RemoteFolderPick(
          connection: conn,
          folderPath: '/',
        ),
      );
    }
  }

  String? get _nameError => switch (_validationError) {
    CreateValidationErrorView.emptyName => '请输入名称',
    _ => null,
  };

  String? get _masterError => switch (_validationError) {
    CreateValidationErrorView.emptyPassword => '请输入主密码',
    CreateValidationErrorView.passwordTooLong => errorText(
      OpenErrorView.passwordTooLong,
    ),
    _ => null,
  };

  String? get _confirmError => switch (_validationError) {
    CreateValidationErrorView.passwordConfirmationMismatch => '两次输入的主密码不一致',
    _ => null,
  };

  void _focusForValidationError(CreateValidationErrorView error) {
    switch (error) {
      case CreateValidationErrorView.emptyName:
        _nameFocus.requestFocus();
      case CreateValidationErrorView.emptyPassword:
      case CreateValidationErrorView.passwordTooLong:
        _masterFocus.requestFocus();
      case CreateValidationErrorView.passwordConfirmationMismatch:
        _confirmFocus.requestFocus();
    }
  }

  void _updateStrength(String value) {
    setState(() {
      _score = value.isEmpty ? 0 : passwordStrength(password: value).score;
      if (_validationError == CreateValidationErrorView.emptyPassword ||
          _validationError == CreateValidationErrorView.passwordTooLong ||
          _validationError ==
              CreateValidationErrorView.passwordConfirmationMismatch) {
        _validationError = null;
      }
    });
  }

  Future<void> _submit() async {
    if (_isBusy) return;
    setState(() {
      _revealMaster = false;
      _revealConfirm = false;
      _validationError = null;
      _submitting = true;
    });
    final remote = _remoteDestination;
    final destination = remote == null
        ? const CreateDestinationView.local()
        : CreateDestinationView.remote(
            connectionId: remote.connection.id,
            folderPath: remote.folderPath,
          );
    final runner = widget.createVault ?? createVaultValidated;
    Future<CommandResultView> runValidated() => runner(
      name: _name.text,
      master: _master.text,
      confirmation: _confirm.text,
      generateKeyFile: _generateKeyFile,
      destination: destination,
    );
    try {
      if (widget.onSubmit case final onSubmit?) {
        await onSubmit(runValidated);
      } else if (widget.host case final host?) {
        final reply = await runValidated();
        if (!mounted) return;
        await host.run(reply);
      } else {
        await runValidated();
      }
    } on CreateValidationErrorView catch (error) {
      if (!mounted) return;
      setState(() => _validationError = error);
      _focusForValidationError(error);
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  void _clearPasswords() {
    _master.clear();
    _confirm.clear();
  }

  bool get _hasDraftInput =>
      _name.text.isNotEmpty ||
      _master.text.isNotEmpty ||
      _confirm.text.isNotEmpty ||
      _generateKeyFile ||
      _remoteDestination != widget.initialDestination;

  Future<void> _cancel() async {
    if (_isBusy) return;
    if (_hasDraftInput) {
      final confirmed = await _cancelConfirm.ask(
        context,
        title: '放弃新建密码库？',
        detail: '已填写的内容将丢失',
        cancel: '继续填写',
        action: '放弃',
        danger: true,
      );
      if (!mounted || !confirmed) return;
    }
    _clearPasswords();
    setState(() {
      _generateKeyFile = false;
      _validationError = null;
    });
    widget.onCancel();
  }

  @override
  Widget build(BuildContext context) {
    final compact = MediaQuery.sizeOf(context).width < KBreakpoint.medium;
    return KWindowChrome.systemOverlay(
      brightness: Theme.of(context).brightness,
      child: PopScope<Object?>(
        canPop: false,
        onPopInvokedWithResult: (popped, _) {
          if (!popped) _cancel();
        },
        child: CallbackShortcuts(
          bindings: {const SingleActivator(LogicalKeyboardKey.escape): _cancel},
          child: Stack(
            fit: StackFit.expand,
            children: [
              KWindowChrome.titlebarDragBand(context),
              KAccessStage(
                centerVertically: !compact,
                topBar: compact ? _buildCompactTopBar() : null,
                child: _buildFormContent(compact: compact),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildCompactTopBar() => KPageHeader(
    compact: true,
    title: '新建密码库',
    leading: KIconAction(
      key: const Key('create-cancel'),
      label: '返回',
      glyph: Glyph.back,
      style: KIconActionStyle.liquidToolbar,
      onPressed: _isBusy ? null : _cancel,
    ),
  );

  Widget _buildFormContent({required bool compact}) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      if (!compact) ...[
        const AccessHeading(title: '新建密码库'),
        const SizedBox(height: KSpace.xl),
      ],
      KField(
        label: '名称',
        fieldKey: const Key('create-name'),
        controller: _name,
        focusNode: _nameFocus,
        error: _nameError,
        reserveValidationSpace: false,
        onChanged: (_) {
          if (_validationError == CreateValidationErrorView.emptyName) {
            setState(() => _validationError = null);
          } else if (_generateKeyFile) {
            setState(() {});
          }
        },
        onSubmitted: (_) => _masterFocus.requestFocus(),
        autofocus: !KUi.of(context).touch,
        enabled: !_isBusy,
      ),
      const SizedBox(height: KSpace.fieldGap),
      CreateLocationPicker(
        locationLabel: _locationLabel(),
        remoteDestination: _remoteDestination,
        remoteConnections: widget.remoteConnections,
        busy: _isBusy,
        canAddRemote: widget.onPickRemoteFolder != null,
        onSelectLocal: () => setState(() => _remoteDestination = null),
        onChooseRemoteConnection: _chooseRemoteConnection,
      ),
      const SizedBox(height: KSpace.fieldGap),
      CreateSecretField(
        label: '主密码',
        fieldKey: const Key('create-password'),
        toggleKey: const Key('toggle-create-password-visibility'),
        showTooltip: '显示主密码',
        hideTooltip: '隐藏主密码',
        controller: _master,
        focusNode: _masterFocus,
        error: _masterError,
        reveal: _revealMaster,
        busy: _isBusy,
        onChanged: _updateStrength,
        onSubmitted: (_) => _confirmFocus.requestFocus(),
        onToggleReveal: () => setState(() => _revealMaster = !_revealMaster),
      ),
      SizedBox(height: _master.text.isEmpty ? KSpace.fieldGap : KSpace.sm),
      KStrengthMeter(empty: _master.text.isEmpty, score: _score),
      if (_master.text.isNotEmpty) const SizedBox(height: KSpace.fieldGap),
      CreateSecretField(
        label: '确认主密码',
        fieldKey: const Key('create-confirm'),
        toggleKey: const Key('toggle-create-confirm-visibility'),
        showTooltip: '显示确认主密码',
        hideTooltip: '隐藏确认主密码',
        controller: _confirm,
        focusNode: _confirmFocus,
        error: _confirmError,
        reveal: _revealConfirm,
        busy: _isBusy,
        onChanged: (_) {
          if (_validationError ==
              CreateValidationErrorView.passwordConfirmationMismatch) {
            setState(() => _validationError = null);
          }
        },
        onSubmitted: (_) => _submit(),
        onToggleReveal: () => setState(() => _revealConfirm = !_revealConfirm),
      ),
      const SizedBox(height: KSpace.fieldGap),
      CreateKeyFileSection(
        generateKeyFile: _generateKeyFile,
        pendingKeyFileName: _pendingKeyFileName(),
        hasRemoteDestination: _remoteDestination != null,
        busy: _isBusy,
        onChanged: (value) => setState(() => _generateKeyFile = value),
      ),
      CreateActionFooter(
        error: widget.error,
        busy: _isBusy,
        compact: compact,
        hasRemoteDestination: _remoteDestination != null,
        onSubmit: _submit,
        onCancel: _cancel,
      ),
    ],
  );

  @override
  void dispose() {
    _cancelConfirm.dispose();
    _clearPasswords();
    _nameFocus.dispose();
    _masterFocus.dispose();
    _confirmFocus.dispose();
    _name.dispose();
    _master.dispose();
    _confirm.dispose();
    super.dispose();
  }
}
