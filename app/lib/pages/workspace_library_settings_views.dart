import 'package:material_ui/material_ui.dart';

import '../theme/theme.dart';
import '../ui/ui.dart';
import 'shared/core_labels.dart';
import 'workspace_library_credentials.dart';
import 'workspace_library_credentials_views.dart';
import 'workspace_library_settings_rows.dart';

export 'workspace_library_settings_rows.dart';

enum LibrarySettingsSection { general, credentials, transfer }

/// Scrollable body and feedback panel for library settings sections.
class LibrarySettingsBody extends StatefulWidget {
  const LibrarySettingsBody({
    super.key,
    required this.compact,
    required this.contentPadding,
    required this.session,
    required this.section,
    required this.verifyingCredentials,
    required this.credentialsEnabled,
    required this.keyFileName,
    required this.buildGeneral,
    required this.buildHistory,
    required this.credentials,
    this.buildTransfer,
    this.credentialsKey,
    this.credentialsMounted,
    this.transferMounted,
    this.feedbackPanel,
  });

  final bool compact, verifyingCredentials, credentialsEnabled;
  final bool? credentialsMounted, transferMounted;
  final EdgeInsetsDirectional contentPadding;
  final String session;
  final LibrarySettingsSection section;
  final String? keyFileName;
  final GlobalKey<LibraryCredentialsFormState>? credentialsKey;
  final WidgetBuilder buildGeneral, buildHistory;
  final WidgetBuilder? buildTransfer;
  final LibraryCredentialsCallbacks credentials;
  final Widget? feedbackPanel;

  @override
  State<LibrarySettingsBody> createState() => LibrarySettingsBodyState();
}

class LibrarySettingsBodyState extends State<LibrarySettingsBody> {
  late bool _credentialsMounted =
      widget.section == LibrarySettingsSection.credentials;
  late bool _transferMounted =
      widget.section == LibrarySettingsSection.transfer;

  @override
  void didUpdateWidget(LibrarySettingsBody oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.session != widget.session) {
      _credentialsMounted =
          widget.section == LibrarySettingsSection.credentials;
      _transferMounted = widget.section == LibrarySettingsSection.transfer;
    } else {
      if (widget.section == LibrarySettingsSection.credentials) {
        _credentialsMounted = true;
      }
      if (widget.section == LibrarySettingsSection.transfer) {
        _transferMounted = true;
      }
    }
  }

  Widget _buildCredentialsCard(bool showCredentials) => Visibility(
    visible: showCredentials,
    maintainState: true,
    child: SettingsRows(
      children: [
        Padding(
          padding: const EdgeInsets.all(KSpace.settingsCredentialCardInset),
          child: LibraryCredentialsForm(
            key: widget.credentialsKey ?? ValueKey(widget.session),
            session: widget.session,
            compact: widget.compact,
            verifying: widget.verifyingCredentials,
            enabled: widget.credentialsEnabled,
            existingKeyFileName: widget.keyFileName,
            onStateChanged: widget.credentials.onStateChanged,
            onSaved: widget.credentials.onSaved,
            onPickKeyFile: widget.credentials.onPickKeyFile,
            onGenerateKeyFile: widget.credentials.onGenerateKeyFile,
            onReleaseKeyFile: widget.credentials.onReleaseKeyFile,
            onValidate: widget.credentials.onValidate,
            onSubmit: widget.credentials.onSubmit,
            onVerify: widget.credentials.onVerify,
          ),
        ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final showCredentials =
        widget.section == LibrarySettingsSection.credentials;
    final mountCredentials = widget.credentialsMounted ?? _credentialsMounted;
    final showTransfer = widget.section == LibrarySettingsSection.transfer;
    final mountTransfer = widget.transferMounted ?? _transferMounted;
    final showGeneral = widget.section == LibrarySettingsSection.general;
    final scrollContents = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (showGeneral) ...[
          widget.buildGeneral(context),
          Padding(
            padding: const EdgeInsets.only(top: KSpace.lg),
            child: SettingsSection(
              title: '条目历史',
              child: widget.buildHistory(context),
            ),
          ),
        ],
        if (mountCredentials) _buildCredentialsCard(showCredentials),
        if (mountTransfer && widget.buildTransfer != null)
          Visibility(
            visible: showTransfer,
            maintainState: true,
            child: widget.buildTransfer!(context),
          ),
      ],
    );
    return LayoutBuilder(
      builder: (context, limits) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: SingleChildScrollView(
              key: PageStorageKey((widget.session, widget.section)),
              primary: false,
              padding: widget.contentPadding,
              child: scrollContents,
            ),
          ),
          if (widget.feedbackPanel case final panel?)
            ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight:
                    limits.maxHeight * KLayout.settingsFeedbackMaxFraction,
              ),
              child: SingleChildScrollView(
                primary: false,
                padding: widget.contentPadding.copyWith(top: KSpace.sm),
                child: panel,
              ),
            ),
        ],
      ),
    );
  }
}

/// General vault settings: vault name, read-only filename, and recycle toggle.
class LibraryGeneralSection extends StatelessWidget {
  const LibraryGeneralSection({
    super.key,
    required this.compact,
    required this.fileName,
    required this.nameController,
    required this.nameFocusNode,
    required this.editable,
    required this.recycleEnabled,
    required this.onNameSubmitted,
    required this.onNameChanged,
    required this.onRecycleChanged,
  });

  final bool compact, editable, recycleEnabled;
  final String? fileName;
  final TextEditingController nameController;
  final FocusNode nameFocusNode;
  final VoidCallback onNameSubmitted, onNameChanged;
  final ValueChanged<bool> onRecycleChanged;

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SettingsRows(
          children: [
            LibrarySettingsRow(
              compact: compact,
              name: true,
              label: '库名',
              value: KInputSurface(
                key: const Key('library-settings-name'),
                controller: nameController,
                focusNode: nameFocusNode,
                semanticLabel: '库名',
                enabled: editable,
                hint: '未设置名称',
                textAlign: TextAlign.start,
                keyboardType: TextInputType.text,
                onSubmitted: (_) => onNameSubmitted(),
                onChanged: (_) => onNameChanged(),
              ),
            ),
            LibrarySettingsRow(
              compact: compact,
              label: '文件名',
              value: Text(
                fallbackFileName(fileName),
                textAlign: TextAlign.end,
                style: ui.style(
                  ui.type.body,
                  color: ui.colors.onSurfaceVariant,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: KSpace.lg),
        SettingsSection(
          title: '回收站',
          child: SettingsRows(
            children: [
              KSwitchRow(
                key: const Key('library-settings-recycle'),
                fill: Colors.transparent,
                title: '启用回收站',
                value: recycleEnabled,
                onChanged: editable ? onRecycleChanged : null,
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// Entry history retention settings section.
class LibraryHistorySection extends StatelessWidget {
  const LibraryHistorySection({
    super.key,
    required this.historyEnabled,
    required this.editable,
    required this.historySwitchFocus,
    required this.countController,
    required this.sizeController,
    required this.countFocusNode,
    required this.sizeFocusNode,
    required this.onHistoryEnabledChanged,
    required this.onCountSubmitted,
    required this.onSizeSubmitted,
    required this.onInputChanged,
  });

  final bool historyEnabled, editable;
  final FocusScopeNode historySwitchFocus;
  final TextEditingController countController, sizeController;
  final FocusNode countFocusNode, sizeFocusNode;
  final ValueChanged<bool> onHistoryEnabledChanged;
  final VoidCallback onCountSubmitted, onSizeSubmitted, onInputChanged;

  @override
  Widget build(BuildContext context) => SettingsRows(
    children: [
      FocusScope(
        node: historySwitchFocus,
        child: KSwitchRow(
          key: const Key('library-settings-history-enabled'),
          fill: Colors.transparent,
          title: '保留条目历史',
          value: historyEnabled,
          onChanged: editable ? onHistoryEnabledChanged : null,
        ),
      ),
      if (historyEnabled) ...[
        LibraryHistoryLimitRow(
          label: '每个条目最多保留',
          unit: '个版本',
          fieldKey: 'history-count',
          controller: countController,
          focusNode: countFocusNode,
          editable: editable,
          onSubmitted: onCountSubmitted,
          onChanged: onInputChanged,
        ),
        LibraryHistoryLimitRow(
          label: '单个条目历史上限',
          unit: 'MiB',
          fieldKey: 'history-size',
          controller: sizeController,
          focusNode: sizeFocusNode,
          editable: editable,
          decimal: true,
          onSubmitted: onSizeSubmitted,
          onChanged: onInputChanged,
        ),
      ],
    ],
  );
}
