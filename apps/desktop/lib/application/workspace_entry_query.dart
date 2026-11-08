import 'dart:async';

import 'package:flutter/services.dart';

import '../bridge/entry_page.dart';
import 'entry_order.dart';
import 'vault_navigation_location.dart';
import 'vault_workspace_access.dart';
import 'window_navigation.dart';

/// Collects one stable, bounded Rust projection for sorting and local filters.
Future<List<Map<String, dynamic>>?> _collectWorkspaceEntries({
  required Future<BridgeEntryPage> Function(int offset) read,
  required bool Function() isCurrent,
  int? expectedEpoch,
  Set<String>? wanted,
}) async {
  final matches = <Map<String, dynamic>>[];
  if (wanted?.isEmpty == true) return matches;
  final seen = <String>{};
  int? revision, epoch, total;
  var offset = 0;
  do {
    final page = await read(offset);
    if (!isCurrent() ||
        (expectedEpoch != null && page.epoch != expectedEpoch)) {
      return null;
    }
    if (page.revision == null ||
        (revision != null && revision != page.revision) ||
        (epoch != null && epoch != page.epoch) ||
        (total != null && total != page.total)) {
      throw PlatformException(code: 'core_10', message: '条目列表已改变，请重试加载');
    }
    revision = page.revision;
    epoch = page.epoch;
    total = page.total;
    if (total > 50000) {
      throw PlatformException(code: 'list_limit', message: '条目较多，请先缩小搜索或分组范围');
    }
    for (final entry in page.entries) {
      final id = entry['id'] as String;
      if (!seen.add(id)) {
        throw PlatformException(code: 'core_10', message: '条目列表已改变，请重试加载');
      }
      if (wanted == null || wanted.contains(id)) matches.add(entry);
    }
    offset += page.entries.length;
    if (page.entries.isEmpty && offset < total) {
      throw PlatformException(code: 'core_10', message: '条目列表已改变，请重试加载');
    }
  } while (offset < total &&
      (wanted == null || matches.length < wanted.length));
  return matches;
}

const workspaceSearchDelay = Duration(milliseconds: 250);

Map<String, dynamic>? adjacentWorkspaceEntry(
  List<Map<String, dynamic>> entries,
  String? selection,
  int delta,
) {
  if (entries.isEmpty || delta == 0) return null;
  final index = entries.indexWhere((entry) => entry['id'] == selection);
  final next = index < 0
      ? (delta > 0 ? 0 : entries.length - 1)
      : (index + delta).clamp(0, entries.length - 1);
  return next == index ? null : entries[next];
}

const workspaceEntryPageSize = 100;

typedef WorkspaceEntryPage = ({
  List<Map<String, dynamic>> entries,
  int total,
  int offset,
});

/// One window's visible Rust query projection and its in-flight request.
class WorkspaceEntryListState {
  WorkspaceEntryListState({this.loading = false});

  List<Map<String, dynamic>> entries = const [];
  List<String> displayedRecent = const [];
  int total = 0, offset = 0, request = 0;
  bool loading;
  String? error;
  Timer? _searchTimer;

  int begin({bool clearVisible = false}) {
    loading = true;
    error = null;
    if (clearVisible) entries = const [];
    return ++request;
  }

  Future<void> loadForSession({
    required VaultWorkspaceAccess access,
    required WindowNavigationController navigation,
    required String query,
    required Iterable<String> favorites,
    required List<String> recent,
    required int offset,
    required bool Function() sessionIsCurrent,
    required void Function(void Function()) update,
    bool Function()? rememberNavigation,
    bool clearVisible = true,
    void Function()? onBegin,
    void Function()? onPublished,
    void Function()? onFailure,
  }) {
    bool current() => access.active && sessionIsCurrent();
    if (!current()) return Future.value();
    final selection = navigation.current;
    if (rememberNavigation != null) {
      unawaited(navigation.rememberLocation(
        write: access.rememberNavigation,
        isCurrent: current,
        enabled: rememberNavigation,
      ));
    }
    return load(
      read: access.entries,
      location: selection.location,
      query: query,
      tag: selection.tagFilter,
      favorites: favorites,
      order: selection.entrySort.order,
      descending: selection.entrySort.descending,
      recent: List.of(recent),
      offset: offset,
      expectedEpoch: access is RustVaultWorkspaceAccess ? access.session.epoch : null,
      sessionIsCurrent: current,
      update: update,
      clearVisible: clearVisible,
      onBegin: onBegin,
      onPublished: onPublished,
      onFailure: onFailure,
    );
  }

  void searchChanged({
    required WindowNavigationController navigation,
    required void Function(void Function()) update,
    required void Function() clearSelection,
    required Future<void> Function() reload,
  }) {
    navigation.clearTag();
    update(() {
      beginSearch(reload);
      clearSelection();
    });
  }

  Future<void> load({
    required WorkspaceEntryReader read,
    required VaultNavigationLocation location,
    required String query,
    String? tag,
    Iterable<String> favorites = const [],
    required EntryOrder order,
    required bool descending,
    required List<String> recent,
    required int offset,
    int? expectedEpoch,
    required bool Function() sessionIsCurrent,
    required void Function(void Function()) update,
    bool clearVisible = false,
    void Function()? onBegin,
    void Function()? onPublished,
    void Function()? onFailure,
  }) async {
    if (!sessionIsCurrent()) return;
    _searchTimer?.cancel();
    _searchTimer = null;
    late final int generation;
    update(() {
      generation = begin(clearVisible: clearVisible);
      onBegin?.call();
    });
    bool isCurrent() => request == generation && sessionIsCurrent();
    WorkspaceEntryPage? page;
    try {
      page = await readWorkspaceEntryPage(
        read: read,
        location: location,
        query: query,
        tag: tag,
        favorites: favorites,
        isCurrent: isCurrent,
        order: order,
        descending: descending,
        recent: recent,
        offset: offset,
        expectedEpoch: expectedEpoch,
      );
    } catch (failure) {
      if (!isCurrent()) return;
      update(() {
        fail(failure);
        loading = false;
        onFailure?.call();
      });
      return;
    }
    if (!isCurrent()) return;
    final result = page;
    update(() {
      loading = false;
      if (result == null) return;
      publish(result, recent);
      onPublished?.call();
    });
  }

  void beginSearch(Future<void> Function() reload) {
    _searchTimer?.cancel();
    begin(clearVisible: true);
    total = 0;
    offset = 0;
    _searchTimer = Timer(workspaceSearchDelay, () {
      _searchTimer = null;
      unawaited(reload());
    });
  }

  void publish(WorkspaceEntryPage page, List<String> recent) {
    entries = page.entries;
    total = page.total;
    offset = page.offset;
    displayedRecent = recent;
  }

  void fail(Object failure) {
    _clearPage();
    error = failure is PlatformException
        ? failure.message ?? '暂时无法加载条目，请重试。'
        : '暂时无法加载条目，请重试。';
  }

  void _clearPage() {
    entries = const [];
    total = 0;
    offset = 0;
  }

  void reset() {
    _searchTimer?.cancel();
    _searchTimer = null;
    request++;
    _clearPage();
    displayedRecent = const [];
    error = null;
    loading = false;
  }
}

typedef WorkspaceEntryReader = Future<BridgeEntryPage> Function(
  int offset, {
  String query,
  String? group,
  String? tag,
});

/// Retry once from the start when the Rust snapshot changes mid-query.
Future<WorkspaceEntryPage?> readWorkspaceEntryPage({
  required WorkspaceEntryReader read,
  required VaultNavigationLocation location,
  required String query,
  String? tag,
  Iterable<String> favorites = const [],
  required bool Function() isCurrent,
  required EntryOrder order,
  required bool descending,
  required List<String> recent,
  required int offset,
  int? expectedEpoch,
}) async {
  final metadataFilter = location.favorites || location.recent;
  final wanted = location.recent
      ? recent.toSet()
      : location.favorites
      ? favorites.toSet()
      : null;
  for (var attempt = 0; attempt < 2 && isCurrent(); attempt++) {
    try {
      final matches = await _collectWorkspaceEntries(
        read: (offset) => read(
          offset,
          query: query,
          group: metadataFilter ? null : location.group,
          tag: metadataFilter ? null : tag,
        ),
        isCurrent: isCurrent,
        expectedEpoch: expectedEpoch,
        wanted: wanted,
      );
      if (matches == null || !isCurrent()) return null;
      return _sortWorkspaceEntryPage(
        matches,
        order: order,
        descending: descending,
        recent: recent,
        offset: attempt == 0 ? offset : 0,
      );
    } on PlatformException catch (failure) {
      if (!isCurrent()) return null;
      if (attempt != 0 || (failure.code != 'core_10' && failure.code != 'conflict')) {
        rethrow;
      }
    }
  }
  return null;
}

WorkspaceEntryPage _sortWorkspaceEntryPage(
  List<Map<String, dynamic>> matches, {
  required EntryOrder order,
  required bool descending,
  required List<String> recent,
  required int offset,
}) {
  orderEntries(matches, order, descending, recent);
  final last = matches.isEmpty ? 0
      : (matches.length - 1) ~/ workspaceEntryPageSize * workspaceEntryPageSize;
  final start = offset.clamp(0, last);
  return (
    entries: matches.skip(start).take(workspaceEntryPageSize).toList(),
    total: matches.length,
    offset: start,
  );
}
