import 'dart:async';

import 'package:flutter/services.dart';
import 'package:keeplune_ui/keeplune_ui.dart';

import '../bridge/entry_page.dart';
import 'entry_order.dart';
import 'vault_navigation_location.dart';
import 'vault_workspace_access.dart';
import 'window_navigation.dart';

const workspaceSearchDelay = KSearchDebounce.delay;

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

typedef WorkspaceEntryPage = ({
  int revision,
  List<Map<String, dynamic>> entries,
  int total,
  int offset,
  int? previousOffset,
  int? nextOffset,
});

/// One window's visible Rust query projection and its in-flight request.
class WorkspaceEntryListState {
  WorkspaceEntryListState({this.loading = false});

  List<Map<String, dynamic>> entries = const [];
  int total = 0, offset = 0, request = 0;
  int? previousOffset, nextOffset;
  int? documentRevision;
  bool loading;
  String? error;
  final _search = KSearchDebounce();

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
    required int offset,
    required bool Function() sessionIsCurrent,
    required void Function(void Function()) update,
    bool clearVisible = true,
    void Function()? onBegin,
    void Function()? onPublished,
    void Function()? onFailure,
  }) {
    bool current() => access.active && sessionIsCurrent();
    if (!current()) return Future.value();
    final selection = navigation.current;
    unawaited(
      navigation.rememberLocation(
        write: access.rememberNavigation,
        isCurrent: current,
      ),
    );
    return load(
      read: access.entries,
      location: selection.location,
      query: query,
      tag: selection.tagFilter,
      order: selection.entrySort.order,
      descending: selection.entrySort.descending,
      offset: offset,
      sessionIsCurrent: current,
      update: update,
      clearVisible: clearVisible,
      onBegin: onBegin,
      onPublished: onPublished,
      onFailure: onFailure,
    );
  }

  void searchChanged({
    required void Function(void Function()) update,
    required void Function() clearSelection,
    required Future<void> Function() reload,
    required bool immediate,
  }) {
    update(() {
      beginSearch(reload, immediate: immediate);
      clearSelection();
    });
    if (immediate) unawaited(reload());
  }

  Future<void> load({
    required WorkspaceEntryReader read,
    required VaultNavigationLocation location,
    required String query,
    String? tag,
    required EntryOrder order,
    required bool descending,
    required int offset,
    required bool Function() sessionIsCurrent,
    required void Function(void Function()) update,
    bool clearVisible = false,
    void Function()? onBegin,
    void Function()? onPublished,
    void Function()? onFailure,
  }) async {
    if (!sessionIsCurrent()) return;
    _search.cancel();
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
        isCurrent: isCurrent,
        order: order,
        descending: descending,
        offset: offset,
      );
    } on UnimplementedError {
      rethrow;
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
      publish(result);
      onPublished?.call();
    });
  }

  void beginSearch(Future<void> Function() reload, {bool immediate = false}) {
    _search.cancel();
    begin(clearVisible: true);
    _clearPage();
    if (!immediate) _search.schedule(() => unawaited(reload()));
  }

  void publish(WorkspaceEntryPage page) {
    documentRevision = page.revision;
    entries = page.entries;
    total = page.total;
    offset = page.offset;
    previousOffset = page.previousOffset;
    nextOffset = page.nextOffset;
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
    previousOffset = null;
    nextOffset = null;
  }

  void reset() {
    _search.cancel();
    request++;
    _clearPage();
    documentRevision = null;
    error = null;
    loading = false;
  }
}

typedef WorkspaceEntryReader = Future<BridgeEntryPage> Function(
  int offset, {
  String query,
  String? group,
  String? tag,
  bool favoritesOnly,
  EntryOrder order,
  bool descending,
});

Future<WorkspaceEntryPage?> readWorkspaceEntryPage({
  required WorkspaceEntryReader read,
  required VaultNavigationLocation location,
  required String query,
  String? tag,
  required bool Function() isCurrent,
  required EntryOrder order,
  required bool descending,
  required int offset,
}) async {
  if (!isCurrent()) return null;
  final page = await read(
    offset,
    query: query,
    group: location.favorites ? null : location.group,
    tag: location.favorites ? null : tag,
    favoritesOnly: location.favorites,
    order: order,
    descending: descending,
  );
  return isCurrent()
      ? (
          revision: page.revision,
          entries: page.entries,
          total: page.total,
          offset: page.offset,
          previousOffset: page.previousOffset,
          nextOffset: page.nextOffset,
        )
      : null;
}
