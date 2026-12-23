import 'package:material_ui/material_ui.dart';

import '../src/rust/api/session_views.dart';
import '../src/rust/api/workspace.dart';
import '../theme/theme.dart';
import '../ui/glyphs.dart';
import '../ui/ui.dart';
import 'access_feedback.dart';
import 'workspace_navigation_items.dart' show kSidebarIndentCap;

class DraftTagPicker extends StatefulWidget {
  const DraftTagPicker({
    super.key,
    required this.initial,
    required this.available,
    required this.compact,
    required this.onClose,
    required this.onSelect,
  });

  final List<String> initial, available;
  final bool compact;
  final VoidCallback onClose;
  final ({List<String>? tags, String? error}) Function(List<String>) onSelect;

  @override
  State<DraftTagPicker> createState() => _DraftTagPickerState();
}

class _DraftTagPickerState extends State<DraftTagPicker> {
  late var _selected = widget.initial;
  final _tag = TextEditingController();
  final _createFocus = FocusNode();
  final _inputFocus = FocusNode();
  bool _creating = false;
  String? _error;

  void _select(List<String> tags) {
    final result = widget.onSelect(tags);
    setState(() {
      _error = result.error;
      if (result.tags case final accepted?) _selected = accepted;
    });
  }

  void _add() {
    if (_tag.text.trim().isEmpty) return;
    _select([..._selected, _tag.text]);
    if (_error == null) {
      _tag.clear();
      setState(() => _creating = false);
      _createFocus.requestFocus();
    }
  }

  void _cancelCreate() {
    _tag.clear();
    setState(() {
      _creating = false;
      _error = null;
    });
    _createFocus.requestFocus();
  }

  void _done() {
    if (_creating && _tag.text.trim().isNotEmpty) {
      _add();
      if (_error != null) return;
    }
    widget.onClose();
  }

  @override
  void dispose() {
    _createFocus.dispose();
    _inputFocus.dispose();
    _tag.dispose();
    super.dispose();
  }

  Widget _buildCreateRow() {
    if (_creating) {
      return KField(
        label: '新建标签',
        controller: _tag,
        focusNode: _inputFocus,
        error: _error,
        reserveValidationSpace: false,
        onSubmitted: (_) => _add(),
        onChanged: (_) {
          if (_error != null) setState(() => _error = null);
        },
        besideInput: Row(
          mainAxisSize: MainAxisSize.min,
          spacing: KSpace.xs,
          children: [
            KButton(
              '取消',
              capsule: true,
              kind: KButtonKind.quiet,
              onPressed: _cancelCreate,
            ),
            ValueListenableBuilder<TextEditingValue>(
              valueListenable: _tag,
              builder: (context, value, _) => KButton(
                '添加',
                capsule: true,
                kind: KButtonKind.tonal,
                onPressed: value.text.trim().isEmpty ? null : _add,
              ),
            ),
          ],
        ),
      );
    }
    return Align(
      alignment: AlignmentDirectional.centerStart,
      child: KButton(
        '新建标签',
        glyph: Glyph.plus,
        kind: KButtonKind.quiet,
        focusNode: _createFocus,
        onPressed: () {
          setState(() => _creating = true);
          _inputFocus.requestFocus();
        },
      ),
    );
  }

  Widget _buildOptionSliver(List<String> options) => SliverList.builder(
    itemCount: options.length * 2 - 1,
    itemBuilder: (context, index) {
      if (index.isOdd) return const SizedBox(height: KSpace.xs);
      final tag = options[index ~/ 2];
      return KCheckChoice(
        label: tag,
        key: Key('draft-tag-$tag'),
        cardRow: true,
        trailing: true,
        value: _selected.contains(tag),
        onChanged: (selected) => _select(
          selected
              ? [..._selected, tag]
              : _selected.where((other) => other != tag).toList(),
        ),
      );
    },
  );

  @override
  Widget build(BuildContext context) {
    final options = {...widget.available, ..._selected}.toList(growable: false);
    return KDialogShell(
      title: '标签',
      showClose: false,
      compact: widget.compact,
      scrollable: false,
      maxHeight: KReadMedia.historyHeight,
      onClose: widget.onClose,
      trailing: KButton(
        '完成',
        capsule: true,
        autofocus: true,
        kind: KButtonKind.tonal,
        onPressed: _done,
      ),
      child: CustomScrollView(
        primary: false,
        shrinkWrap: options.length <= 12,
        slivers: [
          SliverToBoxAdapter(child: _buildCreateRow()),
          if (options.isNotEmpty) ...[
            const SliverToBoxAdapter(child: SizedBox(height: KSpace.sm)),
            _buildOptionSliver(options),
          ] else
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.only(top: KSpace.md),
                child: Text(
                  '暂无标签，可点击上方「新建标签」添加',
                  style: KUi.of(context).style(
                    KUi.of(context).type.caption,
                    color: KUi.of(context).colors.onSurfaceVariant,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class DraftGroupPicker extends StatefulWidget {
  const DraftGroupPicker({
    super.key,
    required this.session,
    required this.groupId,
    required this.compact,
    required this.onClose,
    required this.onSelect,
  });

  final String session;
  final String groupId;
  final bool compact;
  final VoidCallback onClose;
  final void Function(String id, String name) onSelect;

  @override
  State<DraftGroupPicker> createState() => _DraftGroupPickerState();
}

class _DraftGroupPickerState extends State<DraftGroupPicker> {
  List<DraftGroupView>? _groups;
  OpenErrorView? _error;
  late String _selectedId = widget.groupId;

  @override
  void initState() {
    super.initState();
    _load();
  }

  void _load() {
    try {
      _groups = workspaceDraftGroups(session: widget.session);
      _error = null;
    } on OpenErrorView catch (error) {
      _groups = null;
      _error = error;
    }
  }

  String _labelFor(DraftGroupView group) {
    final trimmed = group.name.trim();
    if (trimmed.isNotEmpty) return trimmed;
    return group.isRoot ? '密码库根目录' : '未命名分组';
  }

  DraftGroupView? get _selectedGroup {
    final groups = _groups;
    if (groups == null) return null;
    for (final group in groups) {
      if (group.id == _selectedId) return group;
    }
    return null;
  }

  Widget _buildFooter(KButton select) => Wrap(
    alignment: WrapAlignment.end,
    spacing: KSpace.sm,
    runSpacing: KSpace.sm,
    children: [
      KButton('取消', capsule: true, onPressed: widget.onClose),
      select,
    ],
  );

  Widget _buildGroupRow(KUi ui, DraftGroupView group) => Padding(
    padding: EdgeInsetsDirectional.only(
      start: group.depth.clamp(0, kSidebarIndentCap) * KSpace.md,
    ),
    child: KMenuRow(
      key: Key('draft-group-${group.id}'),
      label: _labelFor(group),
      selected: group.id == _selectedId,
      settingsRow: true,
      leading: IdentityGlyphIcon(
        IdentityGlyph.folder,
        color: group.id == _selectedId
            ? ui.colors.onPrimaryContainer
            : ui.colors.primary,
      ),
      onPressed: () => setState(() => _selectedId = group.id),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    final groups = _groups;
    final selected = _selectedGroup;
    final select = KButton(
      '选择分组',
      capsule: true,
      kind: KButtonKind.primary,
      onPressed: selected == null
          ? null
          : () => widget.onSelect(selected.id, _labelFor(selected)),
    );
    return KDialogShell(
      title: '所属分组',
      focusClose: true,
      compact: widget.compact,
      scrollable: groups == null,
      maxHeight: KReadMedia.historyHeight,
      onClose: widget.onClose,
      footer: _buildFooter(select),
      child: groups == null
          ? Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: KSpace.xs,
              children: [
                Semantics(
                  liveRegion: true,
                  child: Text(
                    _error == null ? '无法读取分组列表，请重试' : errorText(_error!),
                    style: ui.style(ui.type.caption, color: ui.colors.error),
                  ),
                ),
                KButton('重试', onPressed: () => setState(_load)),
              ],
            )
          : ListView.separated(
              primary: false,
              shrinkWrap: groups.length <= 12,
              itemCount: groups.length,
              separatorBuilder: (_, _) => const SizedBox(height: KSpace.xs),
              itemBuilder: (context, index) =>
                  _buildGroupRow(ui, groups[index]),
            ),
    );
  }
}
