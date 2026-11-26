// Dashboard 合成数据（对应 H5 dashboard-view 的 fixtures）。
// 只用于布局与评审截图，不接 Rust；接入后整体删除。

enum EntryKind { key, card, note, wifi, terminal }

enum Tone { blue, orange, teal, rose }

class SyntheticGroup {
  const SyntheticGroup(this.id, this.name, this.tone);
  final String id;
  final String name;
  final Tone tone;
}

class SyntheticEntry {
  const SyntheticEntry({
    required this.id,
    required this.title,
    required this.sectionKey,
    required this.kind,
    required this.tone,
    this.favorite = false,
    this.group = 'work',
    this.tags = const [],
    this.otp = false,
    required this.modified,
  });
  final int id;
  final String title;

  /// 列表分节字母（H5 titleKey 首字母，拼音分组由 Rust 提供）。
  final String sectionKey;
  final EntryKind kind;
  final Tone tone;
  final bool favorite;
  final String group;
  final List<String> tags;
  final bool otp;
  final String modified;

  String get username => 'demo${id.toString().padLeft(2, '0')}@example.invalid';
  String get url => 'https://example.invalid/';
  String get notes => '用于登录演示工作区。';
}

class SyntheticVault {
  const SyntheticVault({
    required this.name,
    required this.groups,
    required this.entries,
    this.recycled = const [],
  });
  final String name;
  final List<SyntheticGroup> groups;
  final List<SyntheticEntry> entries;

  /// 回收站中的条目（H5 recycle：条目 10–12）。
  final List<SyntheticEntry> recycled;

  /// 所有条目（含回收站），按 id 查找用。
  Iterable<SyntheticEntry> get everything => entries.followedBy(recycled);

  String groupName(String id) =>
      groups.where((g) => g.id == id).firstOrNull?.name ?? '密码库根目录';
}

const kSyntheticVault = SyntheticVault(
  name: '个人密码库',
  groups: [
    SyntheticGroup('work', '工作', Tone.blue),
    SyntheticGroup('empty', '空分组', Tone.orange),
    SyntheticGroup('infra', '运维', Tone.teal),
  ],
  entries: [
    SyntheticEntry(
      id: 1,
      title: 'Atlas 账号',
      sectionKey: 'A',
      kind: EntryKind.key,
      tone: Tone.rose,
      favorite: true,
      tags: ['个人'],
      modified: '2026-11-11',
    ),
    SyntheticEntry(
      id: 2,
      title: 'Aurora 控制台',
      sectionKey: 'A',
      kind: EntryKind.key,
      tone: Tone.teal,
      tags: ['工作'],
      otp: true,
      modified: '2026-11-09',
    ),
    SyntheticEntry(
      id: 3,
      title: 'Beacon 邮箱',
      sectionKey: 'B',
      kind: EntryKind.key,
      tone: Tone.orange,
      favorite: true,
      tags: ['个人'],
      modified: '2026-10-28',
    ),
    SyntheticEntry(
      id: 4,
      title: '北辰测试卡',
      sectionKey: 'B',
      kind: EntryKind.card,
      tone: Tone.rose,
      tags: ['个人'],
      modified: '2026-11-02',
    ),
    SyntheticEntry(
      id: 5,
      title: '部署备忘',
      sectionKey: 'B',
      kind: EntryKind.note,
      tone: Tone.orange,
      tags: ['工作'],
      modified: '2026-10-16',
    ),
    SyntheticEntry(
      id: 6,
      title: '家庭 Wi-Fi',
      sectionKey: 'J',
      kind: EntryKind.wifi,
      tone: Tone.teal,
      favorite: true,
      tags: ['个人'],
      modified: '2026-09-09',
    ),
    SyntheticEntry(
      id: 7,
      title: '开发服务器',
      sectionKey: 'K',
      kind: EntryKind.terminal,
      tone: Tone.rose,
      group: 'infra',
      otp: true,
      modified: '2026-09-03',
    ),
    SyntheticEntry(
      id: 8,
      title: 'Keelune 账号',
      sectionKey: 'K',
      kind: EntryKind.key,
      tone: Tone.orange,
      tags: ['工作'],
      modified: '2026-08-19',
    ),
    SyntheticEntry(
      id: 9,
      title: '资料同步服务：一个用于检查截断和留白的长标题',
      sectionKey: 'Z',
      kind: EntryKind.terminal,
      tone: Tone.teal,
      tags: ['工作'],
      modified: '2026-08-04',
    ),
  ],
  recycled: [
    SyntheticEntry(
      id: 10,
      title: '旧项目账号',
      sectionKey: 'J',
      kind: EntryKind.key,
      tone: Tone.teal,
      group: 'old-project',
      tags: ['工作'],
      modified: '2026-08-01',
    ),
    SyntheticEntry(
      id: 11,
      title: '归档服务账号',
      sectionKey: 'G',
      kind: EntryKind.key,
      tone: Tone.orange,
      group: 'infra',
      modified: '2026-07-22',
    ),
    SyntheticEntry(
      id: 12,
      title: '远程接入账号',
      sectionKey: 'Y',
      kind: EntryKind.key,
      tone: Tone.teal,
      group: 'infra',
      modified: '2026-07-18',
    ),
  ],
);
