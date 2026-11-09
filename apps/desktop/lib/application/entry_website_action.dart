import 'package:flutter/services.dart';

import 'vault_workspace_access.dart';

/// A launch belongs to the inspector selection that requested it.
class EntryWebsiteAction {
  bool Function()? _current;

  bool get busy => _current?.call() ?? false;

  void reset() => _current = null;

  Future<void> open({
    required VaultWorkspaceAccess access,
    required String id,
    required int revision,
    required bool Function() isCurrent,
    required void Function() onChanged,
    required void Function(PlatformException) onFailure,
  }) async {
    if (busy || !isCurrent()) return;
    _current = isCurrent;
    bool authorized() => identical(_current, isCurrent) && isCurrent();
    onChanged();
    try {
      final opened = await access.openWebsite(id, revision, isSelected: authorized);
      if (!opened) throw PlatformException(code: 'website');
    } on UnimplementedError {
      rethrow;
    } catch (error) {
      if (authorized()) {
        onFailure(
          error is PlatformException && error.message != null
              ? error
              : PlatformException(
                  code: 'website',
                  message: '暂时无法打开网址，请重试',
                ),
        );
      }
    } finally {
      if (identical(_current, isCurrent)) {
        final notify = isCurrent();
        reset();
        if (notify) onChanged();
      }
    }
  }
}
