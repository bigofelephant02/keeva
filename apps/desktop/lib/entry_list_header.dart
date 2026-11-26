import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:keeplune_ui/keeplune_ui.dart';

import 'application/entry_order.dart';
import 'application/vault_navigation_location.dart';

class EntryListHeader extends StatelessWidget {
  const EntryListHeader({
    super.key,
    required this.section,
    this.tag,
    this.groupName,
    this.groupPath,
    required this.search,
    required this.onSearch,
    required this.sort,
    required this.onSort,
    this.leading,
    this.searchFocus,
    this.onNavigate,
    this.onAll,
    this.onCreate,
    this.onEmptyRecycle,
    this.inRecycleBin = false,
    this.onFavorites,
  });

  final VaultNavigationSection section;
  final String? tag, groupName, groupPath;
  final TextEditingController search;
  final ValueChanged<String> onSearch;
  final EntryListSort sort;
  final Widget? leading;
  final ValueChanged<EntryOrder>? onSort;
  final FocusNode? searchFocus;
  final ValueChanged<int>? onNavigate;
  final VoidCallback? onAll, onFavorites, onCreate, onEmptyRecycle;
  final bool inRecycleBin;

  @override
  Widget build(BuildContext context) {
    final design = KDesign.of(context);
    final title = inRecycleBin
        ? groupName ?? '回收站'
        : tag != null
        ? '标签：$tag'
        : switch (section) {
            VaultNavigationSection.favorites => '收藏',
            VaultNavigationSection.group => groupName ?? '分组条目',
            VaultNavigationSection.all => '全部',
          };
    final headingStyle = design.profile.touch
        ? design.typography.title
        : design.typography.workspaceListHeading;
    final heading = inRecycleBin && groupName != null
        ? Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Text(
                '回收站 ›',
                style: design.typography
                    .role(13, 16.25, FontWeight.w500)
                    .copyWith(color: design.secondary),
              ),
              const SizedBox(width: KSpace.sm),
              Flexible(
                child: Text(
                  title,
                  style: design.typography.role(20, 32, FontWeight.w600),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          )
        : Text(
            title,
            style: headingStyle,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          );
    final input = KTextInput(
      key: const Key('filter'),
      controller: search,
      focusNode: searchFocus,
      onChanged: onSearch,
      autofillHints: null,
      enableIMEPersonalizedLearning: false,
      enableSuggestions: false,
      autocorrect: false,
      smartDashesType: SmartDashesType.disabled,
      smartQuotesType: SmartQuotesType.disabled,
      spellCheckConfiguration: const SpellCheckConfiguration.disabled(),
      decoration: InputDecoration(
        prefixIcon: const Icon(Icons.search, size: 18),
        hintText: '搜索条目',
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(KRadius.control),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(KRadius.control),
          borderSide: BorderSide(color: design.separator),
        ),
        fillColor: design.background,
        isDense: true,
        constraints: BoxConstraints(minHeight: design.profile.touch ? 48 : 38),
        prefixIconConstraints: BoxConstraints.tightFor(
          width: design.profile.touch ? 44 : 36,
          height: design.profile.touch ? 48 : 38,
        ),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: KSpace.md,
          vertical: KSpace.xs,
        ),
      ),
    );
    final searchField = Semantics(label: '搜索条目', child: input);
    final navigate = onNavigate;
    Widget filter(String label, bool selected, VoidCallback? run) => Semantics(
      selected: selected,
      child: KButton(
        label,
        onPressed: run,
        kind: selected ? KButtonKind.accentTonal : KButtonKind.quiet,
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(
            KSpace.lg,
            KSpace.lg,
            KSpace.lg,
            0,
          ),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 36),
            child: Row(
              children: [
                if (leading case final control?) ...[
                  control,
                  const SizedBox(width: KSpace.sm),
                ],
                Expanded(
                  child: groupPath == null || groupPath == title
                      ? heading
                      : KTooltip(message: groupPath!, child: heading),
                ),
                if (inRecycleBin && onEmptyRecycle != null)
                  KTextAction(
                    key: const Key('empty-recycle-bin'),
                    onPressed: onEmptyRecycle,
                    style: ButtonStyle(
                      backgroundColor: WidgetStatePropertyAll(
                        design.palette[KColorRole.workspaceActionSurface],
                      ),
                      foregroundColor: WidgetStateProperty.resolveWith(
                        (states) => states.contains(WidgetState.hovered)
                            ? design.danger
                            : design.secondary,
                      ),
                      overlayColor: WidgetStateProperty.resolveWith(
                        (states) =>
                            states.contains(WidgetState.hovered) &&
                                !states.contains(WidgetState.pressed)
                            ? design.hoverOverlay(design.text)
                            : null,
                      ),
                      shape: const WidgetStatePropertyAll(
                        RoundedRectangleBorder(
                          borderRadius: BorderRadius.all(Radius.circular(9)),
                        ),
                      ),
                      textStyle: WidgetStatePropertyAll(
                        design.typography.control.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    child: const Text('清空回收站…'),
                  ),
                if (!inRecycleBin && !design.profile.touch && onCreate != null)
                  KButton(
                    '新建',
                    key: const Key('new-entry'),
                    kind: KButtonKind.primary,
                    colors: (
                      design.palette[KColorRole.workspaceAmber],
                      design.palette[KColorRole.onWorkspaceAmber],
                    ),
                    icon: Icons.add,
                    onPressed: onCreate,
                  ),
              ],
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 10),
          child: Row(
            children: [
              Expanded(
                child: navigate == null
                    ? searchField
                    : CallbackShortcuts(
                        bindings: {
                          const SingleActivator(
                            LogicalKeyboardKey.arrowUp,
                          ): () =>
                              navigate(-1),
                          const SingleActivator(
                            LogicalKeyboardKey.arrowDown,
                          ): () =>
                              navigate(1),
                        },
                        child: searchField,
                      ),
              ),
              const SizedBox(width: 8),
              KMenu<EntryOrder>(
                trailingWidth: 164,
                menuPadding: const EdgeInsets.symmetric(vertical: 4),
                tooltip: '排序：${sort.order.label}',
                style: ButtonStyle(
                  fixedSize: const WidgetStatePropertyAll(Size(36, 36)),
                  padding: const WidgetStatePropertyAll(EdgeInsets.all(8)),
                  shape: WidgetStatePropertyAll(
                    RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(8),
                    ),
                  ),
                  backgroundColor: WidgetStatePropertyAll(
                    design.palette[KColorRole.workspaceActionSurface],
                  ),
                  overlayColor: WidgetStatePropertyAll(
                    design.text.withValues(alpha: .04),
                  ),
                ),
                splashRadius: 18,
                icon: const Icon(Icons.tune, size: 22),
                enabled: onSort != null,
                onSelected: onSort,
                itemBuilder: (_) => [
                  for (final option in EntryOrder.values)
                    KCheckedMenuItem<EntryOrder>(
                      value: option,
                      checked: sort.order == option,
                      height: design.profile.touch ? design.metrics.target : 38,
                      child: Row(
                        children: [
                          Expanded(child: Text(option.label)),
                          if (sort.order == option)
                            Icon(
                              sort.descending
                                  ? Icons.arrow_downward
                                  : Icons.arrow_upward,
                              size: 16,
                              semanticLabel: sort.descending
                                  ? '当前降序，再次选择切换升序'
                                  : '当前升序，再次选择切换降序',
                            ),
                        ],
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
        if (design.profile.touch && (onAll != null || onFavorites != null))
          Padding(
            padding: const EdgeInsets.fromLTRB(
              KSpace.lg,
              0,
              KSpace.lg,
              KSpace.sm,
            ),
            child: Wrap(
              spacing: KSpace.sm,
              runSpacing: KSpace.xs,
              children: [
                filter(
                  '全部',
                  section == VaultNavigationSection.all && tag == null,
                  onAll,
                ),
                filter(
                  '收藏',
                  section == VaultNavigationSection.favorites && tag == null,
                  onFavorites,
                ),
              ],
            ),
          ),
      ],
    );
  }
}
