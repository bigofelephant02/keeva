import 'package:material_ui/material_ui.dart';

import '../src/rust/api/passkey.dart';
import '../src/rust/api/vault.dart';
import '../theme/theme.dart';
import '../ui/glyphs.dart';
import '../ui/ui.dart';
import 'shared/entry_visuals.dart';

String passkeyBlockReasonText(PasskeyBlockReasonView reason) =>
    switch (reason) {
      PasskeyBlockReasonView.readOnly => '当前密码库为只读，无法创建通行密钥',
      PasskeyBlockReasonView.offlineCache => '当前为离线只读缓存，无法创建通行密钥',
      PasskeyBlockReasonView.draftActive => '存在未保存的编辑草稿，请先保存或放弃',
      PasskeyBlockReasonView.saveBlocked => '存在未解决的保存冲突，请先重新加载密码库',
      PasskeyBlockReasonView.excludedCredential => '此网站已存在匹配的通行密钥，无需重复创建',
    };

String passkeySessionErrorText(PasskeySessionErrorView error) =>
    switch (error) {
      PasskeySessionErrorView.locked => '密码库已锁定，请重新解锁',
      PasskeySessionErrorView.invalidRequest => '通行密钥请求无效',
      PasskeySessionErrorView.unsupportedAlgorithm => '不支持此通行密钥算法（仅支持 ES256）',
      PasskeySessionErrorView.invalidOrigin => '无法验证原应用或网站来源',
      PasskeySessionErrorView.rpIdMismatch => '请求域名与原应用或网站来源不匹配',
      PasskeySessionErrorView.excludedCredential => '此网站已存在匹配的通行密钥',
      PasskeySessionErrorView.noMatchingCredential => '未找到匹配的通行密钥',
      PasskeySessionErrorView.invalidToken => '通行密钥请求无效，请重试',
      PasskeySessionErrorView.expired => '请求已过期，请返回原应用或网站重试',
      PasskeySessionErrorView.overwriteConfirmationRequired => '请先确认覆盖现有通行密钥',
      PasskeySessionErrorView.readOnly => '当前密码库为只读，无法创建通行密钥',
      PasskeySessionErrorView.offlineCache => '当前为离线只读缓存，无法创建通行密钥',
      PasskeySessionErrorView.draftActive => '存在未保存的编辑草稿，请先保存或放弃',
      PasskeySessionErrorView.saveBlocked => '存在未解决的保存冲突，请先重新加载密码库',
      PasskeySessionErrorView.busy => '正在处理保存请求，请稍候',
      PasskeySessionErrorView.saveFailed => '保存通行密钥失败，未向网站返回注册结果',
      PasskeySessionErrorView.readbackUncertain =>
        '写入结果尚未确认，未向网站返回注册结果，请先检查密码库',
      PasskeySessionErrorView.unavailable => '当前无法完成通行密钥操作',
    };

/// Entry detail read-only passkey card. Never displays private key material.
class WorkspacePasskeyCard extends StatelessWidget {
  const WorkspacePasskeyCard({super.key, required this.passkey});

  final PasskeySummaryView passkey;

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    final c = ui.colors;
    final displayName = passkey.userDisplayName?.trim();
    final showDistinctDisplay =
        displayName != null &&
        displayName.isNotEmpty &&
        displayName != passkey.username;
    return Padding(
      key: const Key('workspace-reader-passkey-card'),
      padding: const EdgeInsets.only(top: KSpace.md),
      child: workspaceGlassRows(ui, [
        Padding(
          padding: EdgeInsets.symmetric(
            vertical: workspaceFieldRowInset(context),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: KSpace.sm,
            children: [
              workspaceFieldBadge(
                context,
                GlyphIcon(
                  Glyph.fingerprint,
                  size: KIconSize.md,
                  color: c.onTealC,
                ),
                c.tealC,
                c.onTealC,
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: KSpace.xs,
                  children: [
                    Text(
                      '通行密钥',
                      style: ui.style(
                        ui.type.fieldLabel,
                        color: c.onSurfaceVariant,
                      ),
                    ),
                    Text(passkey.rpId, style: ui.style(ui.type.rowTitle)),
                    if (passkey.username.isNotEmpty)
                      Text(
                        passkey.username,
                        style: ui.style(
                          ui.type.caption,
                          color: c.onSurfaceVariant,
                        ),
                      ),
                    if (showDistinctDisplay)
                      Text(
                        displayName,
                        style: ui.style(
                          ui.type.caption,
                          color: c.onSurfaceVariant,
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ]),
    );
  }
}

/// Origin summary showing both calling package name and `rpId`.
/// Displays an explicit warning for native Android app origins without browser verification.
class PasskeyOriginSummaryCard extends StatelessWidget {
  const PasskeyOriginSummaryCard({
    super.key,
    required this.rpId,
    required this.originLabel,
    required this.originVerifiedByBrowser,
    this.appId,
  });

  final String rpId;
  final String originLabel;
  final bool originVerifiedByBrowser;
  final String? appId;

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    final c = ui.colors;
    final packageName = appId?.trim() ?? '';
    return SettingsSection(
      title: '请求来源',
      child: SettingsRows(
        children: [
          SettingsActionRow(
            key: const Key('passkey-origin-rpid'),
            title: '网站域名',
            subtitle: rpId,
          ),
          if (packageName.isNotEmpty)
            SettingsActionRow(
              key: const Key('passkey-origin-appid'),
              title: '应用包名',
              subtitle: packageName,
            ),
          if (!originVerifiedByBrowser)
            Padding(
              key: const Key('passkey-origin-unverified-warning'),
              padding: const EdgeInsets.all(KSpace.md),
              child: Text(
                '原生应用来源：$originLabel。请核对上方应用包名与网站域名是否可信后再继续',
                style: ui.style(ui.type.caption, color: c.onOrangeC),
              ),
            ),
        ],
      ),
    );
  }
}

class PasskeyAssertFlowView extends StatelessWidget {
  const PasskeyAssertFlowView({
    super.key,
    required this.rpId,
    required this.originLabel,
    required this.originVerifiedByBrowser,
    required this.items,
    required this.busy,
    required this.onCancel,
    required this.onSelect,
    this.appId,
    this.errorText,
  });

  final String rpId;
  final String originLabel;
  final bool originVerifiedByBrowser;
  final String? appId;
  final List<PasskeyAssertCandidateView> items;
  final bool busy;
  final String? errorText;
  final VoidCallback onCancel;
  final ValueChanged<PasskeyAssertCandidateView> onSelect;

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    final c = ui.colors;
    final chrome = KWindowChrome.directionalPaddingOf(context);
    return Align(
      alignment: AlignmentDirectional.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: KLayout.editorMax),
        child: KScrollUnderBar(
          headerPadding: EdgeInsetsDirectional.fromSTEB(
            KSpace.compactSettingsInset + chrome.start,
            KWindowChrome.topBarSpacing(context, fallback: KSpace.sm),
            KSpace.compactSettingsInset + chrome.end,
            KSpace.sm,
          ),
          header: KPageHeader(
            compact: true,
            title: '使用通行密钥登录',
            titleKey: const Key('passkey-assert-title'),
            leading: KIconAction(
              key: const Key('autofill-cancel'),
              label: '取消',
              glyph: Glyph.close,
              style: KIconActionStyle.standard,
              onPressed: busy ? null : onCancel,
            ),
          ),
          body: CustomScrollView(
            slivers: [
              SliverPadding(
                padding: EdgeInsetsDirectional.fromSTEB(
                  KSpace.compactSettingsInset + chrome.start,
                  KSpace.sm,
                  KSpace.compactSettingsInset + chrome.end,
                  KSpace.xl + chrome.bottom,
                ),
                sliver: SliverMainAxisGroup(
                  slivers: [
                    SliverToBoxAdapter(
                      child: PasskeyOriginSummaryCard(
                        rpId: rpId,
                        originLabel: originLabel,
                        originVerifiedByBrowser: originVerifiedByBrowser,
                        appId: appId,
                      ),
                    ),
                    if (errorText case final message?)
                      SliverToBoxAdapter(
                        child: Padding(
                          padding: const EdgeInsets.only(top: KSpace.lg),
                          child: SettingsRows(
                            children: [
                              Padding(
                                key: const Key('passkey-assert-error'),
                                padding: const EdgeInsets.all(KSpace.md),
                                child: Semantics(
                                  liveRegion: true,
                                  child: Text(
                                    message,
                                    style: ui.style(
                                      ui.type.caption,
                                      color: c.error,
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    if (items.isNotEmpty || errorText == null) ...[
                      SliverToBoxAdapter(
                        child: Padding(
                          padding: const EdgeInsets.only(
                            top: KSpace.lg,
                            bottom: KSpace.sm,
                          ),
                          child: Text(
                            '可用通行密钥',
                            style: ui.style(
                              KTypeTokens.settingsSection,
                              color: c.onSurfaceVariant,
                            ),
                          ),
                        ),
                      ),
                      if (items.isEmpty)
                        const SliverToBoxAdapter(
                          child: SettingsRows(
                            children: [
                              SettingsActionRow(
                                key: Key('passkey-assert-empty'),
                                title: '没有匹配的通行密钥，可在原应用改用其他登录方式',
                              ),
                            ],
                          ),
                        )
                      else
                        SliverToBoxAdapter(
                          child: workspaceGlassRows(ui, [
                            for (final item in items)
                              KNavigationItem(
                                key: ValueKey('passkey-assert-${item.token}'),
                                label: item.username.isNotEmpty
                                    ? item.username
                                    : item.entryTitle,
                                subtitle: item.requiresConfirmation
                                    ? '${item.entryTitle} · 需确认来源'
                                    : item.entryTitle,
                                glyph: IdentityGlyph.key,
                                iconFill: item.requiresConfirmation
                                    ? c.orangeC
                                    : c.tealC,
                                iconInk: item.requiresConfirmation
                                    ? c.onOrangeC
                                    : c.onTealC,
                                drillIn: true,
                                onPressed: busy ? null : () => onSelect(item),
                              ),
                          ]),
                        ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class PasskeyCreatePendingView extends StatelessWidget {
  const PasskeyCreatePendingView({
    super.key,
    required this.rpId,
    required this.originLabel,
    required this.originVerifiedByBrowser,
    required this.onCancel,
    required this.onRetry,
    this.appId,
    this.errorText,
  });

  final String rpId;
  final String originLabel;
  final bool originVerifiedByBrowser;
  final String? appId;
  final String? errorText;
  final VoidCallback onCancel;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    final c = ui.colors;
    final chrome = KWindowChrome.directionalPaddingOf(context);
    return Align(
      alignment: AlignmentDirectional.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: KLayout.editorMax),
        child: KScrollUnderBar(
          headerPadding: EdgeInsetsDirectional.fromSTEB(
            KSpace.compactSettingsInset + chrome.start,
            KWindowChrome.topBarSpacing(context, fallback: KSpace.sm),
            KSpace.compactSettingsInset + chrome.end,
            KSpace.sm,
          ),
          header: KPageHeader(
            compact: true,
            title: '创建通行密钥',
            titleKey: const Key('passkey-create-title'),
            leading: KIconAction(
              key: const Key('autofill-cancel'),
              label: '取消',
              glyph: Glyph.close,
              style: KIconActionStyle.standard,
              onPressed: onCancel,
            ),
          ),
          body: CustomScrollView(
            slivers: [
              SliverPadding(
                padding: EdgeInsetsDirectional.fromSTEB(
                  KSpace.compactSettingsInset + chrome.start,
                  KSpace.sm,
                  KSpace.compactSettingsInset + chrome.end,
                  KSpace.xl + chrome.bottom,
                ),
                sliver: SliverMainAxisGroup(
                  slivers: [
                    SliverToBoxAdapter(
                      child: PasskeyOriginSummaryCard(
                        rpId: rpId,
                        originLabel: originLabel,
                        originVerifiedByBrowser: originVerifiedByBrowser,
                        appId: appId,
                      ),
                    ),
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: const EdgeInsets.only(top: KSpace.lg),
                        child: SettingsRows(
                          children: [
                            if (errorText case final message?)
                              Padding(
                                key: const Key('passkey-create-error'),
                                padding: const EdgeInsets.all(KSpace.md),
                                child: Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  spacing: KSpace.md,
                                  children: [
                                    Semantics(
                                      liveRegion: true,
                                      child: Text(
                                        message,
                                        style: ui.style(
                                          ui.type.caption,
                                          color: c.error,
                                        ),
                                      ),
                                    ),
                                    Wrap(
                                      spacing: KSpace.sm,
                                      runSpacing: KSpace.sm,
                                      children: [
                                        KButton(
                                          '重试',
                                          key: const Key(
                                            'passkey-create-retry',
                                          ),
                                          kind: KButtonKind.primary,
                                          onPressed: onRetry,
                                        ),
                                        KButton(
                                          '取消',
                                          kind: KButtonKind.neutral,
                                          onPressed: onCancel,
                                        ),
                                      ],
                                    ),
                                  ],
                                ),
                              )
                            else
                              Padding(
                                key: const Key('passkey-create-loading'),
                                padding: const EdgeInsets.all(KSpace.md),
                                child: Row(
                                  spacing: KSpace.sm,
                                  children: [
                                    KSpinner(color: c.primary),
                                    Expanded(
                                      child: Text(
                                        '正在准备通行密钥请求…',
                                        style: ui.style(
                                          ui.type.caption,
                                          color: c.onSurfaceVariant,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class PasskeyCreateFlowView extends StatefulWidget {
  const PasskeyCreateFlowView({
    super.key,
    required this.preview,
    required this.busy,
    required this.saving,
    required this.onCancel,
    required this.onConfirmExisting,
    required this.onConfirmNewLogin,
    this.errorText,
  });

  final PasskeyCreatePreviewView preview;
  final bool busy;
  final bool saving;
  final String? errorText;
  final VoidCallback onCancel;
  final void Function(PasskeyCreateCandidateView candidate, bool overwrite)
  onConfirmExisting;
  final void Function(String title, String username, String url)
  onConfirmNewLogin;

  @override
  State<PasskeyCreateFlowView> createState() => PasskeyCreateFlowViewState();
}

class PasskeyCreateFlowViewState extends State<PasskeyCreateFlowView> {
  late final TextEditingController _title = TextEditingController(
    text: widget.preview.prefillTitle,
  );
  late final TextEditingController _username = TextEditingController(
    text: widget.preview.prefillUsername,
  );
  late final TextEditingController _url = TextEditingController(
    text: widget.preview.prefillUrl,
  );
  PasskeyCreateCandidateView? _pendingOverwrite;
  bool _creatingNew = false;

  bool dismissPendingOverlay() {
    if (_pendingOverwrite == null) return false;
    setState(() => _pendingOverwrite = null);
    return true;
  }

  @override
  void initState() {
    super.initState();
    _creatingNew = widget.preview.candidates.isEmpty;
  }

  @override
  void dispose() {
    _title.dispose();
    _username.dispose();
    _url.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    final c = ui.colors;
    final preview = widget.preview;
    final chrome = KWindowChrome.directionalPaddingOf(context);
    final overwrite = _pendingOverwrite;
    return Stack(
      fit: StackFit.expand,
      children: [
        Align(
          alignment: AlignmentDirectional.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: KLayout.editorMax),
            child: KScrollUnderBar(
              headerPadding: EdgeInsetsDirectional.fromSTEB(
                KSpace.compactSettingsInset + chrome.start,
                KWindowChrome.topBarSpacing(context, fallback: KSpace.sm),
                KSpace.compactSettingsInset + chrome.end,
                KSpace.sm,
              ),
              header: KPageHeader(
                compact: true,
                title: '创建通行密钥',
                titleKey: const Key('passkey-create-title'),
                leading: KIconAction(
                  key: const Key('autofill-cancel'),
                  label: '取消',
                  glyph: Glyph.close,
                  style: KIconActionStyle.standard,
                  onPressed: widget.saving ? null : widget.onCancel,
                ),
              ),
              body: CustomScrollView(
                slivers: [
                  SliverPadding(
                    padding: EdgeInsetsDirectional.fromSTEB(
                      KSpace.compactSettingsInset + chrome.start,
                      KSpace.sm,
                      KSpace.compactSettingsInset + chrome.end,
                      KSpace.xl + chrome.bottom,
                    ),
                    sliver: SliverMainAxisGroup(
                      slivers: [
                        SliverToBoxAdapter(
                          child: PasskeyOriginSummaryCard(
                            rpId: preview.rpId,
                            originLabel: preview.originLabel,
                            originVerifiedByBrowser:
                                preview.originVerifiedByBrowser,
                            appId: preview.appId,
                          ),
                        ),
                        if (widget.saving)
                          SliverToBoxAdapter(
                            child: Padding(
                              padding: const EdgeInsets.only(top: KSpace.lg),
                              child: SettingsRows(
                                children: [
                                  Padding(
                                    key: const Key('passkey-create-saving'),
                                    padding: const EdgeInsets.all(KSpace.md),
                                    child: Semantics(
                                      liveRegion: true,
                                      child: Row(
                                        spacing: KSpace.sm,
                                        children: [
                                          KSpinner(color: c.primary),
                                          Expanded(
                                            child: Text(
                                              '正在保存通行密钥…',
                                              style: ui.style(
                                                ui.type.caption,
                                                color: c.onSurfaceVariant,
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        if (widget.errorText case final err?)
                          SliverToBoxAdapter(
                            child: Padding(
                              padding: const EdgeInsets.only(top: KSpace.lg),
                              child: SettingsRows(
                                children: [
                                  Padding(
                                    key: const Key('passkey-create-error'),
                                    padding: const EdgeInsets.all(KSpace.md),
                                    child: Semantics(
                                      liveRegion: true,
                                      child: Text(
                                        err,
                                        style: ui.style(
                                          ui.type.caption,
                                          color: c.error,
                                        ),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        if (!preview.canSave)
                          SliverToBoxAdapter(
                            child: Padding(
                              padding: const EdgeInsets.only(top: KSpace.lg),
                              child: SettingsRows(
                                children: [
                                  Padding(
                                    key: const Key('passkey-create-blocked'),
                                    padding: const EdgeInsets.all(KSpace.md),
                                    child: Text(
                                      preview.blockReason != null
                                          ? passkeyBlockReasonText(
                                              preview.blockReason!,
                                            )
                                          : '当前无法保存通行密钥',
                                      style: ui.style(
                                        ui.type.rowTitle,
                                        color: c.error,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          )
                        else ...[
                          if (preview.candidates.isNotEmpty) ...[
                            SliverToBoxAdapter(
                              child: Padding(
                                padding: const EdgeInsets.only(
                                  top: KSpace.lg,
                                  bottom: KSpace.sm,
                                ),
                                child: Text(
                                  '绑定到已有条目',
                                  style: ui.style(
                                    KTypeTokens.settingsSection,
                                    color: c.onSurfaceVariant,
                                  ),
                                ),
                              ),
                            ),
                            SliverToBoxAdapter(
                              child: workspaceGlassRows(ui, [
                                for (final candidate in preview.candidates)
                                  KNavigationItem(
                                    key: ValueKey(
                                      'passkey-bind-${candidate.entryId}',
                                    ),
                                    label: candidate.title,
                                    subtitle: candidate.hasExistingPasskey
                                        ? (candidate.username.isNotEmpty
                                              ? '${candidate.username} · 已有通行密钥，点击确认覆盖'
                                              : '已有通行密钥，点击确认覆盖')
                                        : candidate.username,
                                    glyph: IdentityGlyph.key,
                                    iconFill: candidate.hasExistingPasskey
                                        ? c.orangeC
                                        : c.blueC,
                                    iconInk: candidate.hasExistingPasskey
                                        ? c.onOrangeC
                                        : c.onBlueC,
                                    drillIn: true,
                                    onPressed: widget.busy
                                        ? null
                                        : () {
                                            if (candidate.hasExistingPasskey) {
                                              setState(
                                                () => _pendingOverwrite =
                                                    candidate,
                                              );
                                            } else {
                                              widget.onConfirmExisting(
                                                candidate,
                                                false,
                                              );
                                            }
                                          },
                                  ),
                              ]),
                            ),
                          ],
                          SliverToBoxAdapter(
                            child: Padding(
                              padding: const EdgeInsets.only(
                                top: KSpace.lg,
                                bottom: KSpace.sm,
                              ),
                              child: Row(
                                mainAxisAlignment:
                                    MainAxisAlignment.spaceBetween,
                                children: [
                                  Text(
                                    '新建登录条目',
                                    style: ui.style(
                                      KTypeTokens.settingsSection,
                                      color: c.onSurfaceVariant,
                                    ),
                                  ),
                                  if (preview.candidates.isNotEmpty)
                                    KButton(
                                      _creatingNew ? '收起' : '展开',
                                      key: const Key(
                                        'passkey-new-login-toggle',
                                      ),
                                      kind: KButtonKind.quiet,
                                      layout: KButtonLayout.compact,
                                      onPressed: widget.busy
                                          ? null
                                          : () => setState(
                                              () =>
                                                  _creatingNew = !_creatingNew,
                                            ),
                                    ),
                                ],
                              ),
                            ),
                          ),
                          if (_creatingNew)
                            SliverToBoxAdapter(
                              child: SettingsRows(
                                children: [
                                  Padding(
                                    padding: const EdgeInsets.all(KSpace.md),
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.stretch,
                                      spacing: KSpace.sm,
                                      children: [
                                        KField(
                                          label: '标题',
                                          fieldKey: const Key(
                                            'passkey-new-title',
                                          ),
                                          controller: _title,
                                          enabled: !widget.busy,
                                          reserveValidationSpace: false,
                                        ),
                                        KField(
                                          label: '用户名',
                                          fieldKey: const Key(
                                            'passkey-new-username',
                                          ),
                                          controller: _username,
                                          enabled: !widget.busy,
                                          reserveValidationSpace: false,
                                        ),
                                        KField(
                                          label: '网址',
                                          fieldKey: const Key(
                                            'passkey-new-url',
                                          ),
                                          controller: _url,
                                          enabled: !widget.busy,
                                          reserveValidationSpace: false,
                                        ),
                                        ValueListenableBuilder<
                                          TextEditingValue
                                        >(
                                          valueListenable: _title,
                                          builder: (context, value, _) =>
                                              KButton(
                                                '新建并保存通行密钥',
                                                key: const Key(
                                                  'passkey-create-new-submit',
                                                ),
                                                kind: KButtonKind.primary,
                                                busy: widget.saving,
                                                onPressed:
                                                    widget.busy ||
                                                        value.text
                                                            .trim()
                                                            .isEmpty
                                                    ? null
                                                    : () => widget
                                                          .onConfirmNewLogin(
                                                            _title.text,
                                                            _username.text,
                                                            _url.text,
                                                          ),
                                              ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            ),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        if (overwrite != null) ...[
          KModalScrim(
            dismissible: !widget.busy,
            onDismiss: () => setState(() => _pendingOverwrite = null),
          ),
          Center(
            child: KConfirmation(
              key: const Key('passkey-overwrite-confirm'),
              title: '覆盖已有通行密钥？',
              subject: overwrite.title,
              detail:
                  '该条目已绑定 ${overwrite.existingPasskeyRpId ?? widget.preview.rpId}，继续后旧密钥会保存到历史版本，并写入新通行密钥',
              cancel: '取消',
              action: '确认覆盖',
              danger: true,
              onCancel: () => setState(() => _pendingOverwrite = null),
              onAction: () {
                final target = overwrite;
                setState(() => _pendingOverwrite = null);
                widget.onConfirmExisting(target, true);
              },
            ),
          ),
        ],
      ],
    );
  }
}
