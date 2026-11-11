import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:keeplune_ui/keeplune_ui.dart';

import 'entry_theme.dart';
import 'entry_avatar.dart';
import 'entry_presentation.dart';
import 'src/rust/api.dart' show BridgeEntryField;
import 'application/workspace_entry_detail.dart';
import 'application/vault_workspace_access.dart';
import 'entry_totp_view.dart';
import 'group_labels.dart';
import 'application/action_registry.dart';

class EntryDetailEmptyState extends StatelessWidget {
  const EntryDetailEmptyState({super.key});

  @override
  Widget build(BuildContext context) => Center(
    child: Text('选择条目查看详情', style: Theme.of(context).textTheme.bodySmall),
  );
}

class EntryDetailLoadStatus extends StatelessWidget {
  const EntryDetailLoadStatus({
    super.key,
    required this.loading,
    this.error,
    this.onRetry,
  });

  final bool loading;
  final String? error;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) => loading
      ? const Center(child: CircularProgressIndicator())
      : Center(
          child: Padding(
            padding: const EdgeInsets.all(KSpace.lg),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(error ?? '暂时无法加载条目详情，请重试。', textAlign: TextAlign.center),
                const SizedBox(height: KSpace.sm),
                KTextAction(onPressed: onRetry, child: const Text('重试加载')),
              ],
            ),
          ),
        );
}

const entryDetailCredentialNames = {'UserName', 'Password', 'URL'};

Widget? entryDetailCredentials({
  required Widget? Function(String name) field,
  required bool isLogin,
}) {
  final username = field('UserName');
  final password = field('Password');
  final website = field('URL');
  final fields = [
    if (username != null) username,
    if (password != null)
      password
    else if (username != null || isLogin)
      const KDetailField(label: '密码'),
    if (website != null) website,
  ];
  return fields.isEmpty ? null : KDetailSection('登录信息', showTitle: false, children: fields);
}

/// The Mac reading layout is shared across all session hosts.
class EntryDetailSections extends StatelessWidget {
  const EntryDetailSections({
    super.key,
    required this.fields,
    required this.buildField,
    required this.isLogin,
  });

  final Iterable<BridgeEntryField> fields;
  final Widget Function(BridgeEntryField) buildField;
  final bool isLogin;

  @override
  Widget build(BuildContext context) {
    final byName = {
      for (final field in fields)
        if (!field.empty &&
            field.name != 'Title' &&
            field.name != 'otp' &&
            !isEntryPresentationField(field.name))
          field.name: field,
    };
    final credentials = entryDetailCredentials(
      field: (name) =>
          byName.containsKey(name) ? buildField(byName[name]!) : null,
      isLogin: isLogin,
    );
    final extra = [
      for (final entry in byName.entries)
        if (!entryDetailCredentialNames.contains(entry.key) &&
            entry.key != 'Notes')
          buildField(entry.value),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (credentials != null) credentials,
        if (extra.isNotEmpty) KDetailSection('其他字段', children: extra),
        if (byName.containsKey('Notes'))
          KDetailSection('备注', children: [buildField(byName['Notes']!)]),
      ],
    );
  }
}

class EntryDetailHeader extends StatelessWidget {
  const EntryDetailHeader({
    super.key,
    required this.title,
    required this.leading,
    required this.favorite,
    required this.commands,
    this.subtitle,
    this.locationSegments = const [],
    this.showFavorite = true,
    this.recycled = false,
    this.editable = false,
    this.editTooltip = '编辑条目',
  });

  final String title, editTooltip;
  final String? subtitle;
  final List<String> locationSegments;
  final Widget leading;
  final ActionRegistry commands;
  final bool favorite, showFavorite, recycled, editable;

  @override
  Widget build(BuildContext context) {
    final favoriteLabel = favorite ? '取消收藏' : '收藏';
    final design = KDesign.of(context);
    return KDetailHeader(
      actionsAboveTitle: true,
      leading: leading,
      title: title,
      subtitle: subtitle,
      locationSegments: locationSegments,
      primaryAction: editable && !recycled
          ? KTooltip(
              message: editTooltip,
              child: KButton(
                '编辑',
                kind: KButtonKind.secondary,
                colors: (
                  design.palette[KColorRole.workspaceActionSurface],
                  design.text,
                ),
                key: const Key('edit-entry-workspace'),
                onPressed: commands.callback(AppCommand.editEntry),
                icon: Icons.edit_outlined,
              ),
            )
          : null,
      actions: Wrap(
        spacing: KSpace.xs,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          // Favorites are local metadata, available independently of vault
          // write access. The command still owns busy/selection availability.
          if (showFavorite)
            Semantics(
              toggled: favorite,
              child: KIconButton(
                key: const Key('favorite-entry'),
                tooltip: favoriteLabel,
                onPressed: commands.callback(AppCommand.favoriteEntry),
                isSelected: favorite,
                iconSize: 22,
                color: favorite
                    ? design.palette[KColorRole.favorite]
                    : design.secondary,
                style: ButtonStyle(
                  fixedSize: WidgetStatePropertyAll(
                    Size.square(design.metrics.target),
                  ),
                  backgroundColor: WidgetStatePropertyAll(
                    design.palette[
                      favorite
                          ? KColorRole.favoriteContainer
                          : KColorRole.workspaceActionSurface
                    ],
                  ),
                ),
                icon: Icon(
                  favorite ? Icons.star_rounded : Icons.star_border_rounded,
                  semanticLabel: favoriteLabel,
                ),
              ),
            ),
          EntryDetailMoreMenu(
            commands: commands,
            editable: editable,
            recycled: recycled,
          ),
        ],
      ),
    );
  }
}

List<(AppCommand, String)> entryContextActions({
  required bool writable,
  required bool recycled,
  required bool favorite,
  bool showFavorite = true,
}) => [
  if (writable && !recycled) (AppCommand.editEntry, '编辑条目…'),
  if (showFavorite) (AppCommand.favoriteEntry, favorite ? '取消收藏' : '收藏'),
  if (writable) ...[
    if (!recycled) (AppCommand.moveEntry, '移动到…'),
    recycled
        ? (AppCommand.restoreEntry, '恢复条目')
        : (AppCommand.trashEntry, '移入回收站'),
  ],
];

Future<AppCommand?> showEntryContextActions({
  required BuildContext context,
  required Offset position,
  required ActionRegistry commands,
  required List<(AppCommand, String)> actions,
}) => showKContextMenu<AppCommand>(
  context: context,
  position: position,
  items: [
    for (final (command, label) in actions)
      KMenuItem<AppCommand>(
        value: command,
        enabled: commands.isEnabled(command),
        child: Text(label),
      ),
  ],
);

class EntryDetailMoreMenu extends StatelessWidget {
  const EntryDetailMoreMenu({
    super.key,
    required this.commands,
    this.editable = false,
    this.recycled = false,
  });

  final ActionRegistry commands;
  final bool editable, recycled;

  @override
  Widget build(BuildContext context) {
    final readActions = {
      AppCommand.attachments: '附件…',
      AppCommand.history: '历史记录…',
    };
    final editActions = {
      if (editable && !recycled) ...{
        if (commands.bindings.containsKey(AppCommand.moveEntry))
          AppCommand.moveEntry: '移动到…',
        AppCommand.trashEntry: '移入回收站',
      },
      if (editable && recycled) ...{
        AppCommand.restoreEntry: '恢复条目',
        AppCommand.deleteEntry: '永久删除…',
      },
    };
    KMenuItem<AppCommand> item(MapEntry<AppCommand, String> entry) =>
        KMenuItem<AppCommand>(
          value: entry.key,
          enabled: commands.isEnabled(entry.key),
          child: Text(entry.value),
        );
    return KMenu<AppCommand>(
      key: const Key('entry-more-actions'),
      tooltip: '更多条目操作',
      style: ButtonStyle(
        backgroundColor: WidgetStatePropertyAll(
          KDesign.of(context).palette[KColorRole.workspaceActionSurface],
        ),
        fixedSize: WidgetStatePropertyAll(
          Size.square(KDesign.of(context).metrics.target),
        ),
      ),
      iconSize: 22,
      enabled: [
        ...readActions.keys,
        ...editActions.keys,
      ].any(commands.isEnabled),
      icon: const Icon(Icons.more_horiz, semanticLabel: '更多条目操作'),
      onSelected: (command) => unawaited(commands.invoke(command)),
      itemBuilder: (_) => [
        ...readActions.entries.map(item),
        if (editActions.isNotEmpty) const KMenuDivider(),
        ...editActions.entries.map(item),
      ],
    );
  }
}

class EntryDetailTags extends StatelessWidget {
  const EntryDetailTags({
    super.key,
    required this.tags,
    required this.inheritedTags,
  });

  final List<String> tags, inheritedTags;

  @override
  Widget build(BuildContext context) {
    if (tags.isEmpty && inheritedTags.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Wrap(
        spacing: 8,
        runSpacing: 4,
        children: [
          for (final tag in tags)
            KTag(
              key: Key('tag-$tag'),
              label: Text(tag),
              visualDensity: VisualDensity.compact,
            ),
          for (final tag in inheritedTags)
            KTag(
              key: Key('inherited-tag-$tag'),
              avatar: const Icon(Icons.subdirectory_arrow_right, size: 16),
              label: Text('$tag · 继承'),
              visualDensity: VisualDensity.compact,
              side: BorderSide(color: Theme.of(context).colorScheme.outline),
            ),
        ],
      ),
    );
  }
}

class EntryDetailSurface extends StatelessWidget {
  const EntryDetailSurface({super.key, required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => EntryTheme(
    colorway: KColorway.keelune,
    child: KDetailPane(children: children),
  );
}

/// Reading layout shared by the vault workspace hosts. Commands and data
/// come from the active session, while layout and styling stay here.
class EntryDetailReadingPane extends StatelessWidget {
  const EntryDetailReadingPane._({
    required this.header,
    this.tags = const [],
    this.inheritedTags = const [],
    this.notice,
    this.totp,
    required this.fields,
    required this.buildField,
    required this.isLogin,
    this.modifiedAt,
  });

  static Widget forSession({
    required String title,
    required GroupLocationNode? Function(String) groupLocationNode,
    required String? username,
    required int? iconIndex,
    required ActionRegistry commands,
    required bool favorite,
    required bool editable,
    required String editTooltip,
    required WorkspaceEntryDetailState inspector,
    required VaultWorkspaceAccess? access,
    required String? entryId,
    required Object selectionStamp,
    required bool Function() isCurrent,
    required void Function(VoidCallback) update,
    required ValueChanged<PlatformException> onFailure,
    required String? entryType,
    required int? modifiedAt,
    bool showFavorite = true,
    bool Function()? canRunActions,
    Widget? notice,
    VoidCallback? onRetry,
    Widget Function(Widget avatar)? buildEditor,
  }) {
    final snapshot = inspector.snapshot;
    if (entryId == null) return const EntryDetailEmptyState();
    if (inspector.loading || snapshot == null) {
      return EntryDetailLoadStatus(
        loading: inspector.loading,
        error: inspector.error,
        onRetry: onRetry,
      );
    }
    final detail = snapshot.detail;
    final location = entryGroupLocation(
      detail.location?.group,
      groupLocationNode,
      fallbackName: detail.location?.name,
    );
    final avatar = EntryAvatar(
      title: title,
      username: username,
      entryType: entryType,
      iconIndex: iconIndex,
      bytes: snapshot.icon,
      entryId: entryId,
      size: 62,
    );
    if (buildEditor != null) return buildEditor(avatar);
    final fields = detail.fields;
    final revision = detail.revision.toInt();
    final recycled = detail.location?.recycled == true;
    return EntryDetailReadingPane._(
      header: EntryDetailHeader(
        leading: avatar,
        title: title.isEmpty ? '条目' : title,
        subtitle: location.label,
        locationSegments: location.segments,
        favorite: favorite,
        showFavorite: showFavorite,
        commands: commands,
        editable: editable,
        recycled: recycled,
        editTooltip: editTooltip,
      ),
      tags: detail.tags,
      inheritedTags: detail.inheritedTags,
      notice: notice,
      totp: access == null
          ? null
          : EntryTotpView.forEntry(
              key: ValueKey((selectionStamp, revision)),
              access: access,
              id: entryId,
              revision: revision,
              fields: fields,
              recycled: recycled,
              isCurrent: isCurrent,
              actionsEnabled: canRunActions?.call() ?? true,
            ),
      fields: fields,
      buildField: (field) => Builder(
        builder: (context) => inspector.fields.row(
          context: context,
          field: field,
          snapshot: snapshot,
          access: access,
          id: entryId,
          isCurrent: isCurrent,
          canOpenWebsite: canRunActions ?? () => true,
          update: update,
          onFailure: onFailure,
        ),
      ),
      isLogin: entryType == 'login',
      modifiedAt: modifiedAt,
    );
  }

  final EntryDetailHeader header;
  final List<String> tags, inheritedTags;
  final Widget? notice, totp;
  final List<BridgeEntryField> fields;
  final Widget Function(BridgeEntryField) buildField;
  final bool isLogin;
  final int? modifiedAt;

  @override
  Widget build(BuildContext context) => EntryDetailSurface(
    children: [
      header,
      EntryDetailTags(tags: tags, inheritedTags: inheritedTags),
      if (notice != null) ...[const SizedBox(height: KSpace.fieldGap), notice!],
      const SizedBox(height: KSpace.xl),
      if (totp != null) totp!,
      EntryDetailSections(
        fields: fields,
        buildField: buildField,
        isLogin: isLogin,
      ),
      EntryDetailModified(modifiedAt),
    ],
  );
}

class EntryDetailModified extends StatelessWidget {
  const EntryDetailModified(this.unixSeconds, {super.key});

  final int? unixSeconds;

  @override
  Widget build(BuildContext context) {
    final seconds = unixSeconds;
    if (seconds == null || seconds.abs() > 8640000000000) {
      return const SizedBox.shrink();
    }
    final modified = DateTime.fromMillisecondsSinceEpoch(
      seconds * 1000,
      isUtc: true,
    ).toLocal();
    final localizations = MaterialLocalizations.of(context);
    final design = KDesign.of(context);
    return Text(
      '最近修改 · ${localizations.formatShortDate(modified)} '
      '${localizations.formatTimeOfDay(TimeOfDay.fromDateTime(modified))}',
      style: design.typography.workspaceFieldLabel.copyWith(
        color: design.secondary,
      ),
    );
  }
}
