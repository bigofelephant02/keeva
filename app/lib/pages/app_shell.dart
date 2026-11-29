import 'dart:async';

import 'package:flutter/services.dart'
    show HardwareKeyboard, KeyDownEvent, KeyEvent, LogicalKeyboardKey;
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart'
    show PlatformInt64, PlatformInt64Util;
import 'package:material_ui/material_ui.dart';

import '../host/effect_host.dart';
import '../platform/platform_channel.dart';
import '../src/rust/api/access.dart';
import '../src/rust/api/session.dart';
import '../src/rust/api/totp.dart';
import '../src/rust/api/vault.dart';
import '../src/rust/api/workspace.dart';
import '../src/rust/api/workspace_draft.dart';
import '../src/rust/api/workspace_media.dart';
import '../src/rust/api/workspace_save.dart';
import '../src/rust/api/workspace_structure.dart';
import '../theme/theme.dart';
import '../ui/glyphs.dart';
import '../ui/ui.dart';
import 'access_feedback.dart';
import 'app_settings.dart';
import 'create_vault.dart';
import 'draft_save_feedback.dart';
import 'password_generator.dart';
import 'unlock_page.dart';

export 'access_feedback.dart';

part 'workspace_view.dart';
part 'workspace_structure.dart';
part 'workspace_library_settings.dart';
part 'workspace_library_credentials.dart';
part 'workspace_navigation.dart';
part 'workspace_list.dart';
part 'workspace_reader.dart';
part 'workspace_reader_fields.dart';
part 'workspace_reader_media.dart';
part 'workspace_totp.dart';
part 'workspace_draft_editor.dart';
part 'workspace_draft_fields.dart';
part 'workspace_draft_panels.dart';

class AppShell extends StatefulWidget {
  const AppShell({
    super.key,
    required this.host,
    required this.platform,
    this.closeAuthentication,
  });
  final EffectHost host;
  final PlatformChannel platform;
  final CloseAuthentication? closeAuthentication;

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> {
  late final StreamSubscription<void> _updates;
  late final StreamSubscription<EventView> _events;
  late final StreamSubscription<String> _menus;
  late AccessView _view;
  // Locking also discards the form behind the mobile settings route.
  Key _unlockForm = UniqueKey();
  bool _creating = false;
  bool _creatingBusy = false;
  String? _createError;

  @override
  void initState() {
    super.initState();
    _updates = widget.host.changes.listen((_) {
      if (mounted) setState(() => _view = accessView());
    });
    _events = widget.host.events.listen(_onEvent);
    _menus = widget.platform.menuSelections().listen((item) {
      if (mounted && item == 'appSettings') _settings();
    });
    _view = accessView();
  }

  void _onEvent(EventView event) {
    if (!mounted) return;
    switch (event.kind) {
      case EventKind.created:
        setState(() {
          _creating = false;
          _creatingBusy = false;
          _createError = null;
          _view = accessView();
        });
      case EventKind.createFailed:
        setState(() {
          _creatingBusy = false;
          _createError = errorText(event.error);
        });
      case EventKind.locked:
        KStatusToast.dismiss(context);
        setState(() => _unlockForm = UniqueKey());
        final message = lockReasonText(event.lockReason);
        if (message != null) {
          KStatusToast.show(context, message, atTop: KUi.of(context).touch);
        }
      case EventKind.clipboardCopied:
        KStatusToast.show(context, '已复制');
      case EventKind.clipboardCopyFailed:
        KStatusToast.show(context, '复制失败');
      case EventKind.attachmentExported:
        KStatusToast.show(context, '附件已保存');
      case EventKind.attachmentExportFailed:
        final message = switch (event.outputError) {
          OutputErrorView.alreadyExists => '文件已存在，请选择新的文件名',
          OutputErrorView.unsupported => '此位置不支持安全保存',
          _ => '附件保存失败',
        };
        KStatusToast.show(context, message);
      case EventKind.websiteOpenFailed:
        KStatusToast.show(context, '无法打开网址');
      case EventKind.clipboardCleared:
        KStatusToast.show(context, '剪贴板已清除。');
      default:
        break;
    }
  }

  Future<void> _settings() async {
    if (!KUi.of(context).touch) {
      await widget.platform.openWindow(
        'settingsMain',
        'appSettings',
        title: '设置',
      );
      return;
    }
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => AppSettingsPage(host: widget.host),
      ),
    );
  }

  Future<void> _create(
    String reference,
    String path,
    String name,
    String master,
  ) async {
    setState(() {
      _creatingBusy = true;
      _createError = null;
    });
    await widget.host.run(
      createVault(reference: reference, path: path, name: name, master: master),
    );
  }

  @override
  void didUpdateWidget(AppShell oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.closeAuthentication != widget.closeAuthentication) {
      _view = accessView();
    }
  }

  @override
  void dispose() {
    _updates.cancel();
    _events.cancel();
    _menus.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    final unlocked = _view.phase == AccessPhase.unlocked;
    final Widget page;
    if (unlocked) {
      page = Workspace(
        key: ValueKey((_view.target?.id, _unlockForm)),
        target: _view.target,
        onSettings: _settings,
        menuSelections: widget.platform.menuSelections(),
        host: widget.host,
        onLock: () => widget.host.run(lock()),
      );
    } else if (_creating && widget.closeAuthentication == null) {
      page = Center(
        child: SingleChildScrollView(
          padding: EdgeInsets.all(ui.metrics.pageInset),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: KLayout.authMax),
            child: CreateVaultForm(
              platform: widget.platform,
              busy: _creatingBusy,
              error: _createError,
              onSubmit: _create,
              onCancel: () => setState(() => _creating = false),
            ),
          ),
        ),
      );
    } else {
      page = UnlockPage(
        key: _unlockForm,
        view: _view,
        closeAuthentication: widget.closeAuthentication,
        onIntent: (intent) => widget.host.run(submitAccess(intent: intent)),
        onCreate: () => setState(() {
          _creating = true;
          _createError = null;
        }),
      );
    }
    return Scaffold(
      backgroundColor: unlocked ? null : Theme.of(context).colorScheme.surface,
      body: SafeArea(
        child: Stack(
          fit: StackFit.expand,
          children: [
            page,
            if (ui.touch &&
                !_creating &&
                !unlocked &&
                widget.closeAuthentication == null)
              Align(
                alignment: Alignment.topRight,
                child: KIconAction(
                  key: const Key('app-settings'),
                  label: '设置',
                  icon: Icons.settings_outlined,
                  onPressed: _settings,
                ),
              ),
          ],
        ),
      ),
    );
  }
}
