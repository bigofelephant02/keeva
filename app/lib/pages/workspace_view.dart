part of 'app_shell.dart';

// 工作区和条目详情读取当前会话。手机每次展示一层。

class Workspace extends StatefulWidget {
  const Workspace({super.key, required this.host, required this.onLock});

  final EffectHost host;
  final VoidCallback onLock;

  @override
  State<Workspace> createState() => _WorkspaceState();
}

class _WorkspaceState extends State<Workspace> {
  GroupNodeView? _root;
  String? _group;
  List<EntrySummaryView> _entries = const [];
  String? _entry;
  bool _showEntries = false;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  void _reload() {
    try {
      _root = listGroups();
      _entries = listEntries(groupId: _group);
    } on OpenErrorView {
      _root = null;
      _entries = const [];
    }
  }

  void _selectGroup(String? id) => setState(() {
    _group = id;
    _showEntries = true;
    _entry = null;
    _reload();
  });

  @override
  Widget build(BuildContext context) {
    final root = _root;
    final groups = Column(
      children: [
        Expanded(
          child: ListView(
            children: [
              ListTile(
                key: const Key('group-all'),
                selected: _group == null,
                leading: const Icon(Icons.apps),
                title: const Text('全部'),
                onTap: () => _selectGroup(null),
              ),
              if (root != null)
                for (final group in root.children) ..._groupTiles(group, 0),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.all(KSpace.md),
          child: FilledButton.tonalIcon(
            key: const Key('lock'),
            onPressed: widget.onLock,
            icon: const Icon(Icons.lock),
            label: const Text('锁定'),
          ),
        ),
      ],
    );
    final entries = ListView(
      children: [
        for (final entry in _entries)
          ListTile(
            key: Key('entry-${entry.id}'),
            selected: entry.id == _entry,
            title: Text(entry.title ?? '（无标题）'),
            subtitle: entry.username == null ? null : Text(entry.username!),
            onTap: () => setState(() => _entry = entry.id),
          ),
      ],
    );
    final detail = _entry == null
        ? const SizedBox.shrink()
        : EntryDetail(key: ValueKey(_entry), id: _entry!, host: widget.host);
    if (MediaQuery.sizeOf(context).width < KBreakpoint.medium) {
      void back() => setState(() {
        if (_entry != null) {
          _entry = null;
        } else {
          _showEntries = false;
        }
      });
      return PopScope<Object?>(
        canPop: !_showEntries,
        onPopInvokedWithResult: (popped, _) {
          if (!popped && _showEntries) back();
        },
        child: Column(
          children: [
            SizedBox(
              height: KUi.of(context).metrics.target,
              child: _showEntries
                  ? Align(
                      alignment: Alignment.centerLeft,
                      child: KIconAction(
                        label: '返回',
                        icon: Icons.arrow_back,
                        onPressed: back,
                      ),
                    )
                  : null,
            ),
            Expanded(
              child: !_showEntries
                  ? groups
                  : _entry == null
                  ? entries
                  : detail,
            ),
          ],
        ),
      );
    }
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(width: 220, child: groups),
        const VerticalDivider(width: 1),
        SizedBox(width: 300, child: entries),
        const VerticalDivider(width: 1),
        Expanded(child: detail),
      ],
    );
  }

  Iterable<Widget> _groupTiles(GroupNodeView g, int depth) sync* {
    yield ListTile(
      key: Key('group-${g.name}'),
      selected: g.id == _group,
      contentPadding: EdgeInsets.only(left: 16.0 + 12.0 * depth.clamp(0, 4)),
      leading: const Icon(Icons.folder_outlined),
      title: Tooltip(
        message: g.name,
        child: Text(g.name, overflow: TextOverflow.ellipsis),
      ),
      onTap: () => _selectGroup(g.id),
    );
    for (final c in g.children) {
      yield* _groupTiles(c, depth + 1);
    }
  }
}

class EntryDetail extends StatefulWidget {
  const EntryDetail({super.key, required this.id, required this.host});

  final String id;
  final EffectHost host;

  @override
  State<EntryDetail> createState() => _EntryDetailState();
}

class _EntryDetailState extends State<EntryDetail> {
  EntryDetailView? _detail;
  final Map<String, String> _revealed = {};

  @override
  void initState() {
    super.initState();
    try {
      _detail = getEntry(id: widget.id);
    } on OpenErrorView {
      _detail = null;
    }
  }

  void _toggle(String key) {
    setState(() {
      if (_revealed.remove(key) == null) {
        try {
          _revealed[key] = revealField(id: widget.id, key: key);
        } on OpenErrorView catch (e) {
          showToast(context, errorText(e));
        }
      }
    });
  }

  Future<void> _copy(String key) async {
    try {
      await widget.host.run(copyField(id: widget.id, key: key));
      if (!mounted) return;
      showToast(context, '已复制 $key。');
    } on OpenErrorView catch (e) {
      if (!mounted) return;
      showToast(context, errorText(e));
    }
  }

  @override
  void dispose() {
    _revealed.clear();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final d = _detail;
    if (d == null) return const Center(child: Text('条目不存在。'));
    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 720),
        child: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            for (final f in d.fields)
              ListTile(
                key: Key('field-${f.key}'),
                title: Text(f.key),
                subtitle: Text(
                  f.protected
                      ? (_revealed[f.key] ?? '••••••••')
                      : (f.value ?? ''),
                ),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (f.protected)
                      IconButton(
                        key: Key('reveal-${f.key}'),
                        tooltip: _revealed.containsKey(f.key) ? '隐藏' : '显示',
                        icon: Icon(
                          _revealed.containsKey(f.key)
                              ? Icons.visibility_off
                              : Icons.visibility,
                        ),
                        onPressed: () => _toggle(f.key),
                      ),
                    IconButton(
                      key: Key('copy-${f.key}'),
                      tooltip: '复制',
                      icon: const Icon(Icons.copy),
                      onPressed: () => _copy(f.key),
                    ),
                  ],
                ),
              ),
            if (d.tags.isNotEmpty)
              ListTile(
                title: const Text('标签'),
                subtitle: Text(d.tags.join('，')),
              ),
            if (d.notes != null)
              ListTile(title: const Text('备注'), subtitle: Text(d.notes!)),
          ],
        ),
      ),
    );
  }
}
