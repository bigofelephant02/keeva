import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:keeplune_ui/keeplune_ui.dart';

import 'application/entry_order.dart';
import 'secure_input.dart';
import 'application/vault_navigation_location.dart';

class EntryListHeader extends StatelessWidget {
  const EntryListHeader({
    super.key,
    required this.section,
    this.tag,
    required this.search,
    required this.onSearch,
    required this.order,
    required this.descending,
    required this.onSort,
    this.searchFocus,
    this.onNavigate,
  });

  final VaultNavigationSection section;
  final String? tag;
  final TextEditingController search;
  final ValueChanged<String> onSearch;
  final EntryOrder order;
  final bool descending;
  final ValueChanged<EntryOrder>? onSort;
  final FocusNode? searchFocus;
  final ValueChanged<int>? onNavigate;

  @override
  Widget build(BuildContext context) {
    final design = KDesign.of(context);
    final title = search.text.isNotEmpty
        ? '搜索结果'
        : tag != null
        ? '标签条目'
        : switch (section) {
            VaultNavigationSection.favorites => '收藏',
            VaultNavigationSection.recent => '最近使用',
            VaultNavigationSection.group => '分组条目',
            VaultNavigationSection.all => '全部条目',
          };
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
      decoration: const InputDecoration(
        prefixIcon: Icon(Icons.search),
        hintText: '搜索标题、用户名、网址或分组',
        border: OutlineInputBorder(),
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 20, 24, 0),
          child: Text(title, style: design.typography.workspaceHeading),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 10),
          child: Row(
            children: [
              Expanded(child: platformSearchField(input, onNavigate: onNavigate)),
              const SizedBox(width: 8),
              KMenu<EntryOrder>(
                tooltip: '排序：${order.label}',
                style: ButtonStyle(
                  fixedSize: const WidgetStatePropertyAll(Size(36, 36)),
                  padding: const WidgetStatePropertyAll(EdgeInsets.all(8)),
                  shape: WidgetStatePropertyAll(
                    RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(8),
                    ),
                  ),
                  overlayColor: WidgetStatePropertyAll(
                    design.text.withValues(alpha: .04),
                  ),
                ),
                splashRadius: 18,
                icon: const Icon(Icons.sort, size: 18),
                enabled: onSort != null,
                onSelected: onSort,
                itemBuilder: (_) => [
                  for (final option in EntryOrder.values)
                    KCheckedMenuItem<EntryOrder>(
                      value: option,
                      checked: order == option,
                      child: Row(
                        children: [
                          Expanded(child: Text(option.label)),
                          if (order == option)
                            Icon(
                              descending
                                  ? Icons.arrow_downward
                                  : Icons.arrow_upward,
                              size: 16,
                              semanticLabel: descending
                                  ? '倒序，再次选择切换正序'
                                  : '正序，再次选择切换倒序',
                            ),
                        ],
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }
}
