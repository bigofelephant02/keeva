// 页面：欢迎/最近列表、解锁、分组树、条目列表、条目详情。
// UI 只维护导航、选择和未提交输入；业务状态来自 Rust 的事件与查询。

import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../host/effect_host.dart';
import '../platform/platform_channel.dart';
import '../src/rust/api/session.dart';
import '../src/rust/api/vault.dart';

/// 共享浮动 Toast：限宽悬浮、替换上一条，不遮挡侧栏底部的锁定。
void showToast(BuildContext context, String text) =>
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(text),
          behavior: SnackBarBehavior.floating,
          width: 360,
        ),
      );

String errorText(OpenErrorView? e) => switch (e) {
  OpenErrorView.wrongPassword => '密码错误，或文件已损坏。',
  OpenErrorView.notKdbx => '这不是 KDBX 文件。',
  OpenErrorView.unsupportedVersion => '只支持 KDBX 4.0 和 4.1。',
  OpenErrorView.tooLarge => '文件太大。',
  OpenErrorView.passwordTooLong => '密码太长。',
  OpenErrorView.resourceLimit => '文件超出资源上限。',
  OpenErrorView.corrupted => '文件已损坏。',
  OpenErrorView.notFound => '找不到文件。',
  OpenErrorView.permissionDenied => '没有访问权限。请重新选择文件。',
  OpenErrorView.busy => '正在解锁。',
  OpenErrorView.staleSession => '密码库已锁定。',
  OpenErrorView.noSuchItem => '条目不存在。',
  OpenErrorView.io || null => '读取失败。',
};

class AppShell extends StatefulWidget {
  const AppShell({
    super.key,
    required this.host,
    required this.platform,
    this.recentCorrupted = false,
  });

  final EffectHost host;
  final PlatformChannel platform;

  /// 启动时最近列表文件损坏、已按空列表处理（由 Rust init 判定）。
  final bool recentCorrupted;

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> {
  late final StreamSubscription<EventView> _sub;
  List<RecentVaultView> _recent = recentVaults();
  String? _selected;
  bool _unlocked = false;
  bool _busy = false;
  String? _passwordError;
  final _password = TextEditingController();

  @override
  void initState() {
    super.initState();
    _selected = _recent.isEmpty ? null : _recent.first.reference;
    _sub = widget.host.events.listen(_onEvent);
    if (widget.recentCorrupted) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _toast('最近列表已损坏，已重置为空。');
      });
    }
  }

  void _toast(String text) => showToast(context, text);

  void _onEvent(EventView e) {
    if (!mounted) return;
    setState(() {
      _recent = recentVaults();
      switch (e.kind) {
        case EventKind.inspected:
          _selected = _recent.isEmpty ? _selected : _recent.first.reference;
        case EventKind.inspectFailed:
          _toast(errorText(e.error));
        case EventKind.unlocked:
          _busy = false;
          _unlocked = true;
          _password.clear();
        case EventKind.unlockFailed:
          _busy = false;
          _passwordError = errorText(e.error);
        case EventKind.locked:
          _unlocked = false;
        case EventKind.clipboardCleared:
          _toast('剪贴板已清除。');
        case EventKind.recentSaveFailed:
          _toast('最近列表未能保存。');
      }
    });
  }

  Future<void> _open() async {
    final picked = await widget.platform.pickOpenFile(['kdbx']);
    if (picked == null) return;
    await widget.host.run(
      inspectFile(reference: picked.reference, path: picked.path),
    );
  }

  Future<void> _unlock() async {
    final reference = _selected;
    if (reference == null || _busy) return;
    setState(() {
      _busy = true;
      _passwordError = null;
    });
    final secret = _password.text;
    try {
      await widget.host.run(unlock(reference: reference, secret: secret));
    } on OpenErrorView catch (e) {
      setState(() {
        _busy = false;
        _passwordError = errorText(e);
      });
    }
  }

  Future<void> _forget(String reference) async {
    await widget.host.run(forgetRecent(reference: reference));
    setState(() {
      _recent = recentVaults();
      if (_selected == reference) {
        _selected = _recent.isEmpty ? null : _recent.first.reference;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return Listener(
      onPointerDown: (_) => widget.host.activity(),
      child: Scaffold(
        body: _unlocked
            ? Workspace(
                host: widget.host,
                onLock: () => widget.host.run(lock()),
              )
            : _access(context),
      ),
    );
  }

  Widget _access(BuildContext context) {
    RecentVaultView? current;
    for (final v in _recent) {
      if (v.reference == _selected) current = v;
    }
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 380),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Keelune',
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.headlineSmall,
            ),
            const SizedBox(height: 24),
            if (current != null) ...[
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Flexible(
                    child: Text(
                      current.displayName ?? current.fileName,
                      key: const Key('selected-vault'),
                      textAlign: TextAlign.center,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                  ),
                  if (current.unavailable) ...[
                    const SizedBox(width: 8),
                    // 重新选择走普通打开流程；同一文件由 Rust 去重并释放旧引用。
                    TextButton(
                      key: const Key('reselect'),
                      onPressed: _busy ? null : _open,
                      child: const Text('重新选择…'),
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 12),
              TextField(
                key: const Key('password'),
                controller: _password,
                obscureText: true,
                autofocus: true,
                enabled: !_busy && !current.unavailable,
                onSubmitted: (_) => _unlock(),
                decoration: InputDecoration(
                  labelText: '主密码',
                  errorText: current.unavailable
                      ? '无法访问此文件。请重新选择。'
                      : _passwordError,
                ),
              ),
              const SizedBox(height: 12),
              FilledButton(
                key: const Key('unlock'),
                onPressed: _busy || current.unavailable ? null : _unlock,
                child: Text(_busy ? '正在解锁…' : '解锁'),
              ),
              const SizedBox(height: 24),
            ],
            if (_recent.isNotEmpty)
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 240),
                child: ListView(
                  shrinkWrap: true,
                  children: [
                    for (final v in _recent)
                      ListTile(
                        key: Key('recent-${v.fileName}'),
                        selected: v.reference == _selected,
                        title: Text(v.displayName ?? v.fileName),
                        subtitle: Text(v.directory),
                        onTap: () => setState(() {
                          _selected = v.reference;
                          _passwordError = null;
                        }),
                        trailing: IconButton(
                          tooltip: '从最近列表移除',
                          icon: const Icon(Icons.close),
                          onPressed: () => _forget(v.reference),
                        ),
                      ),
                  ],
                ),
              ),
            const SizedBox(height: 12),
            OutlinedButton(
              key: const Key('open'),
              onPressed: _open,
              child: const Text('打开密码库…'),
            ),
          ],
        ),
      ),
    );
  }

  @override
  void dispose() {
    _sub.cancel();
    _password.dispose();
    super.dispose();
  }
}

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
    _entry = null;
    _reload();
  });

  @override
  Widget build(BuildContext context) {
    final root = _root;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          width: 220,
          child: Column(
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
                      for (final g in root.children) ..._groupTiles(g, 0),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.all(12),
                child: FilledButton.tonalIcon(
                  key: const Key('lock'),
                  onPressed: widget.onLock,
                  icon: const Icon(Icons.lock),
                  label: const Text('锁定'),
                ),
              ),
            ],
          ),
        ),
        const VerticalDivider(width: 1),
        SizedBox(
          width: 300,
          child: ListView(
            children: [
              for (final e in _entries)
                ListTile(
                  key: Key('entry-${e.id}'),
                  selected: e.id == _entry,
                  title: Text(e.title ?? '（无标题）'),
                  subtitle: e.username == null ? null : Text(e.username!),
                  onTap: () => setState(() => _entry = e.id),
                ),
            ],
          ),
        ),
        const VerticalDivider(width: 1),
        Expanded(
          child: _entry == null
              ? const SizedBox.shrink()
              : EntryDetail(
                  key: ValueKey(_entry),
                  id: _entry!,
                  host: widget.host,
                ),
        ),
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
