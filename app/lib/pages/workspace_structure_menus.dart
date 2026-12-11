import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:material_ui/material_ui.dart';

import '../src/rust/api/vault.dart';
import '../src/rust/api/workspace.dart';
import '../src/rust/api/workspace_structure.dart';
import '../theme/theme.dart';
import '../ui/glyphs.dart';
import '../ui/ui.dart';

/// Intent request passed to workspace structural operations.
class StructureRequest {
  const StructureRequest(this.intent, {this.nameTitle, this.initialName});

  StructureRequest.entry(StructureIntentKindView action, String entry)
    : this(
        StructureIntentView(
          kind: action,
          object: StructureObjectView(
            kind: StructureObjectKindView.entry,
            id: entry,
          ),
        ),
      );

  StructureRequest.group(StructureIntentKindView action, String group)
    : this(
        StructureIntentView(
          kind: action,
          object: StructureObjectView(
            kind: StructureObjectKindView.group,
            id: group,
          ),
        ),
      );

  final StructureIntentView intent;
  final String? nameTitle, initialName;
}

String structureSuccessText(StructureActionView action) => switch (action) {
  StructureActionView.createGroup => '已新建分组',
  StructureActionView.renameGroup => '已重命名分组',
  StructureActionView.move => '已移动',
  StructureActionView.trash => '已移入回收站',
  StructureActionView.deletePermanently => '已永久删除',
  StructureActionView.restore => '已恢复',
  StructureActionView.emptyRecycle => '已清空回收站',
  StructureActionView.undo => '已撤销',
  StructureActionView.redo => '已重做',
};

/// Anchor or context menu wrapper for workspace structure commands.
class StructureMenu extends StatelessWidget {
  const StructureMenu({
    super.key,
    required this.label,
    required this.items,
    this.child,
    this.buttonKey,
  });

  final String label;
  final List<Widget> items;
  final Widget? child;
  final Key? buttonKey;

  @override
  Widget build(BuildContext context) => KMenuAnchor(
    outerWidth: KPopover.contextWidth,
    alignEnd: true,
    adaptiveSheet: true,
    sheetTitle: '操作',
    menuChildren: items,
    builder: (_, menu) {
      final row = child;
      if (row == null) {
        return KIconAction(
          key: buttonKey,
          label: label,
          glyph: Glyph.more,
          onPressed: menu.open,
        );
      }
      return CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.contextMenu): menu.open,
          const SingleActivator(LogicalKeyboardKey.f10, shift: true): menu.open,
        },
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onSecondaryTapUp: (event) => menu.open(position: event.localPosition),
          child: row,
        ),
      );
    },
  );
}

KMenuRow _removeMenuRow({
  Key? key,
  required RemoveMenuKindView removeMenu,
  required VoidCallback onPressed,
}) => KMenuRow(
  minHeight: KPopover.contextRow,
  key: key,
  label: switch (removeMenu) {
    RemoveMenuKindView.moveToRecycle => '移入回收站',
    RemoveMenuKindView.deletePermanently => '永久删除',
  },
  destructive: removeMenu == RemoveMenuKindView.deletePermanently,
  leading: const GlyphIcon(Glyph.trash),
  onPressed: onPressed,
);

/// Structure action menu for a single entry, driven by Core's [BrowseEntryView.removeMenu].
class EntryStructureMenu extends StatelessWidget {
  const EntryStructureMenu({
    super.key,
    required this.entry,
    required this.onOpen,
    this.child,
  });

  final BrowseEntryView entry;
  final ValueChanged<StructureRequest> onOpen;
  final Widget? child;

  @override
  Widget build(BuildContext context) {
    void open(StructureIntentKindView action) =>
        onOpen(StructureRequest.entry(action, entry.id));

    return StructureMenu(
      label: '条目操作',
      buttonKey: const Key('workspace-entry-actions'),
      items: [
        if (entry.recycled && child != null)
          KMenuRow(
            minHeight: KPopover.contextRow,
            label: '恢复',
            leading: const GlyphIcon(Glyph.undo),
            onPressed: () => open(StructureIntentKindView.restore),
          ),
        if (!entry.recycled)
          KMenuRow(
            minHeight: KPopover.contextRow,
            key: const Key('workspace-entry-move'),
            label: '移动',
            leading: const GlyphIcon(Glyph.move),
            onPressed: () => open(StructureIntentKindView.move),
          ),
        _removeMenuRow(
          key: const Key('workspace-entry-remove'),
          removeMenu: entry.removeMenu,
          onPressed: () => open(StructureIntentKindView.remove),
        ),
      ],
      child: child,
    );
  }
}

/// Structure action menu for a group, driven by Core's [RemoveMenuKindView].
class GroupStructureMenu extends StatelessWidget {
  const GroupStructureMenu({
    super.key,
    required this.group,
    required this.name,
    required this.recycled,
    required this.removeMenu,
    required this.onOpen,
    this.child,
  });

  final String group, name;
  final bool recycled;
  final RemoveMenuKindView removeMenu;
  final ValueChanged<StructureRequest> onOpen;
  final Widget? child;

  @override
  Widget build(BuildContext context) {
    void open(StructureIntentKindView action) =>
        onOpen(StructureRequest.group(action, group));

    return StructureMenu(
      label: '分组操作',
      buttonKey: const Key('workspace-group-actions'),
      items: [
        if (recycled)
          KMenuRow(
            minHeight: KPopover.contextRow,
            label: '恢复',
            leading: const GlyphIcon(Glyph.undo),
            onPressed: () => open(StructureIntentKindView.restore),
          )
        else ...[
          KMenuRow(
            minHeight: KPopover.contextRow,
            label: '新建子分组',
            leading: const GlyphIcon(Glyph.folderAdd),
            onPressed: () => onOpen(
              StructureRequest(
                StructureIntentView(
                  kind: StructureIntentKindView.createGroup,
                  group: group,
                ),
                nameTitle: '新建子分组',
              ),
            ),
          ),
          KMenuRow(
            minHeight: KPopover.contextRow,
            label: '重命名',
            reserveLeading: true,
            onPressed: () => onOpen(
              StructureRequest(
                StructureIntentView(
                  kind: StructureIntentKindView.renameGroup,
                  group: group,
                ),
                nameTitle: '重命名分组',
                initialName: name,
              ),
            ),
          ),
          KMenuRow(
            minHeight: KPopover.contextRow,
            label: '移动',
            leading: const GlyphIcon(Glyph.move),
            onPressed: () => open(StructureIntentKindView.move),
          ),
        ],
        _removeMenuRow(
          removeMenu: removeMenu,
          onPressed: () => open(StructureIntentKindView.remove),
        ),
      ],
      child: child,
    );
  }
}
