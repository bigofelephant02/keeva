import 'dart:async';

import 'package:flutter/material.dart';
import 'package:keeplune_ui/keeplune_ui.dart';

import 'bridge/totp.dart';
import 'application/vault_workspace_access.dart';
import 'src/rust/api.dart' show BridgeEntryField;
import 'entry_totp_panel.dart';

class EntryTotpView extends StatefulWidget {
  const EntryTotpView({
    super.key,
    required this.isCurrent,
    required this.read,
    this.copy,
    this.actionsEnabled = true,
  });
  static EntryTotpView? forEntry({
    required Key key,
    required VaultWorkspaceAccess access,
    required String id,
    required int revision,
    required Iterable<BridgeEntryField> fields,
    required bool recycled,
    required bool Function() isCurrent,
    bool actionsEnabled = true,
  }) {
    if (recycled || !fields.any((field) => field.name == 'otp' && !field.empty)) {
      return null;
    }
    return EntryTotpView(
      key: key,
      isCurrent: isCurrent,
      actionsEnabled: actionsEnabled,
      read: (current) => access.totp(id, revision, isSelected: current),
      copy: access.canCopy
          ? (current) => access.copyTotp(id, revision, isSelected: current)
          : null,
    );
  }

  final bool Function() isCurrent;
  final Future<EntryTotp?> Function(bool Function() current) read;
  final Future<TotpCopyResult> Function(bool Function() current)? copy;
  final bool actionsEnabled;

  @override
  State<EntryTotpView> createState() => _EntryTotpViewState();
}

class _EntryTotpViewState extends State<EntryTotpView>
    with WidgetsBindingObserver {
  EntryTotp? value;
  Timer? clock;
  bool reading = false, copying = false, copyFailed = false;
  String? error;
  bool current() => mounted && widget.isCurrent();
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(refresh());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(refresh());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    clock?.cancel();
    value = null;
    super.dispose();
  }

  Future<void> refresh() async {
    if (reading || !current()) return;
    reading = true;
    clock?.cancel();
    setState(() {
      value = null;
      copyFailed = false;
      error = null;
    });
    try {
      final result = await readCurrentTotp(
        read: () => widget.read(current),
        isCurrent: current,
      );
      if (!current()) return;
      setState(() => value = result);
      if (result == null) return;
      clock = watchTotp(
        result,
        isCurrent: () => current() && identical(value, result),
        onTick: (_) => setState(() {}),
        onExpire: () => unawaited(refresh()),
      );
    } on UnimplementedError {
      if (current()) rethrow;
    } catch (_) {
      if (current()) setState(() => error = '暂时无法加载验证码。');
    } finally {
      reading = false;
    }
  }

  Future<void> copy() async {
    final write = widget.copy;
    if (copying ||
        !current() ||
        !widget.actionsEnabled ||
        write == null ||
        value?.validAt(totpUnixSeconds()) != true)
      return;
    setState(() {
      copying = true;
      copyFailed = false;
      error = null;
    });
    var result = TotpCopyResult.unavailable;
    try {
      result = await write(current);
    } on UnimplementedError {
      if (current()) {
        setState(() => copying = false);
        rethrow;
      }
    } catch (_) {
      // The common panel offers the same retry for failed clipboard writes.
    }
    if (!current()) return;
    if (result == TotpCopyResult.revoked) {
      setState(() => copying = false);
      return;
    }
    if (result == TotpCopyResult.expired) {
      setState(() {
        copying = false;
        value = null;
      });
      await refresh();
      return;
    }
    final copied = result == TotpCopyResult.copied;
    setState(() {
      copying = false;
      copyFailed = !copied;
      error = copied ? null : '未能复制验证码，请重试。';
    });
    if (copied) {
      ScaffoldMessenger.of(context).showSnackBar(
        const KToast(
          content: Text('已复制验证码，将自动清除'),
          duration: Duration(seconds: 2),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final timestamp = totpUnixSeconds();
    final code = value?.validAt(timestamp) == true ? value : null;
    if (code == null && error == null) return const SizedBox.shrink();
    final actionable = widget.actionsEnabled && !copying;
    return EntryTotpPanel(
      code: code?.code,
      remaining: code?.remainingAt(timestamp) ?? 0,
      error: error,
      onCopy: widget.copy != null && actionable && code != null ? copy : null,
      retryCopy: copyFailed && code != null,
      onRetry: !actionable
          ? null
          : copyFailed && code != null
          ? copy
          : refresh,
    );
  }
}
