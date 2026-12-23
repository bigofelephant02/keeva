import 'package:material_ui/material_ui.dart';

import '../src/rust/api/autofill.dart';
import '../theme/theme.dart';
import '../ui/ui.dart';
import 'shared/totp_preview_card.dart';

String webTotpErrorText(WebTotpBindErrorView error) => switch (error) {
  WebTotpBindErrorView.unsupported => '当前页面不支持绑定验证码',
  WebTotpBindErrorView.unavailable => '验证码服务暂不可用',
  WebTotpBindErrorView.busy => '正在处理，请稍后重试',
  WebTotpBindErrorView.denied => '没有权限绑定验证码',
  WebTotpBindErrorView.cancelled => '已取消绑定',
  WebTotpBindErrorView.timeout => '请求已超时，请重新发起绑定',
  WebTotpBindErrorView.readOnly => '密码库为只读，无法保存',
  WebTotpBindErrorView.draftActive => '存在未保存的编辑草稿，请先保存或放弃',
  WebTotpBindErrorView.saveBlocked => '存在未解决的保存冲突，请先重新加载密码库',
  WebTotpBindErrorView.invalidUpload ||
  WebTotpBindErrorView.invalidImage ||
  WebTotpBindErrorView.unsupportedFormat => '无法读取此二维码图片',
  WebTotpBindErrorView.tooLarge => '图片过大，请缩小后重试',
  WebTotpBindErrorView.noQrFound => '未识别到二维码',
  WebTotpBindErrorView.notOtpAuth => '不是验证码二维码',
  WebTotpBindErrorView.unsupportedHotp => '暂不支持一次性计数器验证码（HOTP）',
  WebTotpBindErrorView.multipleQrCodes => '不支持多个二维码',
  WebTotpBindErrorView.invalidConfig => '验证码配置无效',
  WebTotpBindErrorView.saveFailed => '保存失败，修改未保存',
  WebTotpBindErrorView.readbackUncertain => '无法确认保存结果，未填入验证码',
};

String webTotpMatchText(WebTotpMatchLevelView level) => switch (level) {
  WebTotpMatchLevelView.host => '精确匹配',
  WebTotpMatchLevelView.site => '同注册域名',
  WebTotpMatchLevelView.manual => '手动搜索',
};

class WebTotpNoteBox extends StatelessWidget {
  const WebTotpNoteBox({super.key, required this.text, required this.error});

  final String text;
  final bool error;

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    return Semantics(
      liveRegion: true,
      child: Container(
        padding: const EdgeInsets.all(KSpace.md),
        decoration: BoxDecoration(
          color: error ? ui.colors.errorContainer : ui.colors.orangeC,
          borderRadius: BorderRadius.circular(KRadius.control),
        ),
        child: Text(
          text,
          style: ui.style(
            ui.type.body,
            color: error ? ui.colors.onErrorContainer : ui.colors.onOrangeC,
          ),
        ),
      ),
    );
  }
}

class WebTotpSourceCard extends StatelessWidget {
  const WebTotpSourceCard({super.key, required this.view});

  final WebTotpBindView view;

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    Widget line(String label, String value) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: ui.style(ui.type.caption, color: ui.colors.onSurfaceVariant),
        ),
        Text(value, style: ui.style(ui.type.body)),
      ],
    );
    return Container(
      key: const Key('workspace-web-totp-source'),
      padding: const EdgeInsets.all(KSpace.md),
      decoration: BoxDecoration(
        color: ui.colors.container,
        borderRadius: BorderRadius.circular(KRadius.control),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: KSpace.sm,
        children: [
          line('来源', view.topOrigin),
          if (view.crossSiteIframe) line('嵌入页面来源', view.frameOrigin),
        ],
      ),
    );
  }
}

class WebTotpCountdownPreview extends StatelessWidget {
  const WebTotpCountdownPreview({
    super.key,
    required this.view,
    required this.countdown,
  });

  final WebTotpBindView view;
  final TotpCountdownController countdown;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<int>(
    valueListenable: countdown,
    builder: (_, _, _) => TotpPreviewCard(
      keyPrefix: 'workspace-web-totp',
      issuer: view.issuer,
      account: view.account,
      digits: view.digits,
      period: view.period,
      code: view.currentCode,
      remainingMs: countdown.remainingMs,
    ),
  );
}

class WebTotpTargetSelector extends StatelessWidget {
  const WebTotpTargetSelector({
    super.key,
    required this.entries,
    required this.createNew,
    required this.targetId,
    required this.onSelectExisting,
    required this.onSelectNew,
    this.busy = false,
  });

  final List<WebTotpBindEntryView> entries;
  final bool createNew;
  final bool busy;
  final String? targetId;
  final ValueChanged<String> onSelectExisting;
  final VoidCallback onSelectNew;

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: KSpace.sm,
      children: [
        Text(
          entries.isEmpty ? '没有匹配条目' : '选择保存条目',
          style: ui.style(ui.type.fieldLabel),
        ),
        if (entries.length <= 8)
          for (final entry in entries)
            KChoice(
              key: ValueKey('workspace-web-totp-target-${entry.entryId}'),
              label:
                  '${entry.title}\n${entry.username} · ${webTotpMatchText(entry.matchLevel)}',
              selected: !createNew && targetId == entry.entryId,
              onPressed: busy ? null : () => onSelectExisting(entry.entryId),
            )
        else
          ConstrainedBox(
            constraints: const BoxConstraints(
              maxHeight: KLayout.selectionTriggerMax,
            ),
            child: ListView.separated(
              primary: false,
              itemCount: entries.length,
              separatorBuilder: (_, _) => const SizedBox(height: KSpace.sm),
              itemBuilder: (context, index) {
                final entry = entries[index];
                return KChoice(
                  key: ValueKey('workspace-web-totp-target-${entry.entryId}'),
                  label:
                      '${entry.title}\n${entry.username} · ${webTotpMatchText(entry.matchLevel)}',
                  selected: !createNew && targetId == entry.entryId,
                  onPressed: busy
                      ? null
                      : () => onSelectExisting(entry.entryId),
                );
              },
            ),
          ),
        KChoice(
          key: const Key('workspace-web-totp-target-new'),
          label: '新建条目',
          selected: createNew,
          onPressed: busy ? null : onSelectNew,
        ),
      ],
    );
  }
}

class WebTotpTargetDetails extends StatelessWidget {
  const WebTotpTargetDetails({
    super.key,
    required this.view,
    required this.entry,
    required this.createNew,
    required this.busy,
    required this.overwrite,
    required this.crossSite,
    required this.titleController,
    required this.usernameController,
    required this.urlController,
    required this.onFieldChanged,
    required this.onOverwriteChanged,
    required this.onCrossSiteChanged,
  });

  final WebTotpBindView view;
  final WebTotpBindEntryView? entry;
  final bool createNew;
  final bool busy;
  final bool overwrite;
  final bool crossSite;
  final TextEditingController titleController;
  final TextEditingController usernameController;
  final TextEditingController urlController;
  final VoidCallback onFieldChanged;
  final ValueChanged<bool> onOverwriteChanged;
  final ValueChanged<bool> onCrossSiteChanged;

  @override
  Widget build(BuildContext context) {
    final needsCross =
        (createNew && view.crossSiteIframe) ||
        (entry != null && entry!.requiresCrossSiteConfirm);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: KSpace.md,
      children: [
        if (createNew) ...[
          KField(
            label: '标题',
            fieldKey: const Key('workspace-web-totp-title'),
            controller: titleController,
            reserveValidationSpace: false,
            enabled: !busy,
            onChanged: (_) => onFieldChanged(),
          ),
          KField(
            label: '用户名',
            fieldKey: const Key('workspace-web-totp-username'),
            controller: usernameController,
            reserveValidationSpace: false,
            enabled: !busy,
            onChanged: (_) => onFieldChanged(),
          ),
          KField(
            label: '网址',
            fieldKey: const Key('workspace-web-totp-url'),
            controller: urlController,
            reserveValidationSpace: false,
            enabled: false,
          ),
        ],
        if (entry != null && entry!.requiresOverwriteConfirm) ...[
          const WebTotpNoteBox(text: '此条目已有验证码，保存将覆盖', error: false),
          KCheckChoice(
            key: const Key('workspace-web-totp-overwrite-confirm'),
            label: '确认覆盖已有验证码',
            value: overwrite,
            onChanged: busy ? null : onOverwriteChanged,
          ),
        ],
        if (needsCross) ...[
          WebTotpNoteBox(
            text: view.crossSiteIframe
                ? '二维码来自嵌入页面，请确认来源可信'
                : '条目与当前站点不匹配，请确认目标条目',
            error: false,
          ),
          KCheckChoice(
            key: const Key('workspace-web-totp-cross-site-confirm'),
            label: view.crossSiteIframe ? '确认来源可信' : '确认绑定到此条目',
            value: crossSite,
            onChanged: busy ? null : onCrossSiteChanged,
          ),
        ],
      ],
    );
  }
}

class WebTotpStatusText extends StatelessWidget {
  const WebTotpStatusText(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    return Semantics(
      liveRegion: true,
      child: Text(text, style: ui.style(ui.type.body)),
    );
  }
}

class WebTotpSavingStatus extends StatelessWidget {
  const WebTotpSavingStatus({super.key});

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    return Semantics(
      liveRegion: true,
      child: Row(
        spacing: KSpace.sm,
        children: [
          const KSpinner(key: Key('web-totp-bind-saving-spinner')),
          Expanded(child: Text('正在保存…', style: ui.style(ui.type.body))),
        ],
      ),
    );
  }
}
