import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:keeplune_ui/keeplune_ui.dart';

import 'vault_workspace_access.dart';

/// Only the latest copy from the current inspector can show feedback.
class EntryFieldCopyAction {
  int _request = 0;

  void reset() => _request++;

  Future<void> run({
    required BuildContext context,
    required bool Function() isCurrent,
    required VaultWorkspaceAccess access,
    required String id,
    required String field,
    required int revision,
    required void Function(PlatformException) onFailure,
  }) async {
    final request = ++_request;
    bool current() => context.mounted && request == _request && isCurrent();
    if (!current()) return;

    final bool? copied;
    try {
      copied = await access.copyField(id, field, revision, isSelected: current);
    } on UnimplementedError {
      rethrow;
    } on PlatformException catch (error) {
      if (current()) onFailure(error);
      return;
    } catch (_) {
      if (current()) onFailure(_copyFailed());
      return;
    }

    if (!current() || copied == null) return;
    if (!copied) {
      onFailure(_copyFailed());
      return;
    }
    ScaffoldMessenger.of(context).showSnackBar(
      const KToast(
        content: Text('已复制，将自动清除'),
        duration: Duration(seconds: 2),
      ),
    );
  }

  PlatformException _copyFailed() =>
      PlatformException(code: 'clipboard', message: '未能复制，请重试。');
}
