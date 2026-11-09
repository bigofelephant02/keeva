import 'package:keeplune_ui/keeplune_ui.dart';
import 'dart:convert';

import 'package:flutter/material.dart';

import 'bridge/vault_settings.dart';

class VaultSettingsSaveResult {
  const VaultSettingsSaveResult({
    required this.saved,
    required this.staged,
    this.error,
    this.retryBlocked = false,
  });
  final bool saved, staged, retryBlocked;
  final String? error;
}

enum VaultSettingsExit { close, credentials }

enum VaultSettingsLimitMode { unchanged, limited, unlimited }

/// Non-secret form intent only: never retains a revision, accepted mutation,
/// credentials or a prior history-pruning confirmation.
class VaultSettingsLimitDraft {
  const VaultSettingsLimitDraft(this.mode, this.text, this.unit);
  final VaultSettingsLimitMode mode;
  final String text;
  final int unit;
}

class VaultSettingsDraft {
  const VaultSettingsDraft({
    this.name,
    this.items,
    this.size,
    this.recycleEnabled,
  });
  final String? name;
  final VaultSettingsLimitDraft? items, size;
  final bool? recycleEnabled;
}

/// Form inputs shared by both session hosts. The host may clear these
/// controllers immediately when it revokes the current dialog.
class VaultSettingsInputs {
  VaultSettingsInputs(VaultSettingsSnapshot snapshot)
    : name = TextEditingController(text: snapshot.name ?? ''),
      items = TextEditingController(text: snapshot.historyMaxItems?.toString() ?? ''),
      size = TextEditingController(text: snapshot.historyMaxSize?.toString() ?? '');

  final TextEditingController name, items, size;

  List<TextEditingController> get controllers => [name, items, size];

  void dispose() {
    for (final controller in controllers) {
      controller.clear();
      controller.dispose();
    }
  }
}

/// Form state only. Rust validates and owns the metadata and saved revision.
class VaultSettingsDialog extends StatefulWidget {
  const VaultSettingsDialog({
    super.key,
    required this.snapshot,
    required this.inputs,
    required this.readOnly,
    required this.apply,
    this.initialDraft,
    this.onDraftCaptured,
    this.canChangeCredentials = true,
    this.allowCloseWhileStaged = true,
  });
  final VaultSettingsSnapshot snapshot;
  final VaultSettingsDraft? initialDraft;
  final ValueChanged<VaultSettingsDraft>? onDraftCaptured;
  final VaultSettingsInputs inputs;
  final bool readOnly, canChangeCredentials, allowCloseWhileStaged;
  final Future<VaultSettingsSaveResult> Function(Map<String, dynamic>) apply;

  @override
  State<VaultSettingsDialog> createState() => _VaultSettingsDialogState();
}

class _VaultSettingsDialogState extends State<VaultSettingsDialog> {
  late VaultSettingsLimitMode itemsMode, sizeMode;
  bool? recycleEnabled;
  int sizeUnit = 1;
  bool working = false, staged = false, confirmed = false, discarding = false;
  String? error;
  bool retryBlocked = false;
  Map<String, dynamic>? pending;
  bool get current => mounted && (ModalRoute.of(context)?.isCurrent ?? false);
  bool get editable => !widget.readOnly && !working && !staged && !retryBlocked;
  bool get holdForSave => staged && !widget.allowCloseWhileStaged && !retryBlocked;

  @override
  void initState() {
    super.initState();
    itemsMode = mode(widget.snapshot.historyMaxItems);
    sizeMode = mode(widget.snapshot.historyMaxSize);
    recycleEnabled = widget.snapshot.recycleBinEnabled;
    final bytes = widget.snapshot.historyMaxSize;
    if (bytes != null &&
        bytes > BigInt.zero &&
        bytes % BigInt.from(1048576) == BigInt.zero) {
      sizeUnit = 1048576;
      widget.inputs.size.text = (bytes ~/ BigInt.from(sizeUnit)).toString();
    }
    final draft = widget.initialDraft;
    if (draft?.name != null) widget.inputs.name.text = draft!.name!;
    if (draft?.items case final value?) {
      itemsMode = value.mode;
      widget.inputs.items.text = value.text;
    }
    if (draft?.size case final value?) {
      sizeMode = value.mode;
      sizeUnit = value.unit;
      widget.inputs.size.text = value.text;
    }
    if (draft?.recycleEnabled != null) recycleEnabled = draft!.recycleEnabled;
  }

  VaultSettingsLimitMode mode(BigInt? value) => value == null
      ? VaultSettingsLimitMode.unchanged
      : value == -BigInt.one
      ? VaultSettingsLimitMode.unlimited
      : VaultSettingsLimitMode.limited;

  BigInt? limit(
    VaultSettingsLimitMode mode,
    TextEditingController controller,
    int unit,
    BigInt? original,
  ) => switch (mode) {
    VaultSettingsLimitMode.unchanged => original,
    VaultSettingsLimitMode.unlimited => -BigInt.one,
    VaultSettingsLimitMode.limited =>
      BigInt.tryParse(controller.text.trim()) == null
          ? null
          : BigInt.parse(controller.text.trim()) * BigInt.from(unit),
  };

  bool get historyChanged =>
      limit(itemsMode, widget.inputs.items, 1, widget.snapshot.historyMaxItems) !=
          widget.snapshot.historyMaxItems ||
      limit(sizeMode, widget.inputs.size, sizeUnit, widget.snapshot.historyMaxSize) !=
          widget.snapshot.historyMaxSize;
  bool get changed =>
      widget.inputs.name.text != (widget.snapshot.name ?? '') ||
      historyChanged ||
      recycleEnabled != widget.snapshot.recycleBinEnabled ||
      (itemsMode == VaultSettingsLimitMode.limited &&
          BigInt.tryParse(widget.inputs.items.text.trim()) == null) ||
      (sizeMode == VaultSettingsLimitMode.limited &&
          BigInt.tryParse(widget.inputs.size.text.trim()) == null);

  void changedInput() => setState(() {
    confirmed = false;
    discarding = false;
    error = null;
  });

  Future<void> save() async {
    if (working || widget.readOnly || retryBlocked) return;
    if (!staged) {
      final name = widget.inputs.name.text;
      final items = limit(
        itemsMode,
        widget.inputs.items,
        1,
        widget.snapshot.historyMaxItems,
      );
      final size = limit(
        sizeMode,
        widget.inputs.size,
        sizeUnit,
        widget.snapshot.historyMaxSize,
      );
      final maximum = BigInt.from(0x7fffffffffffffff);
      if ((name != (widget.snapshot.name ?? '') &&
              (name.trim().isEmpty ||
                  utf8.encode(name).length > 4096 ||
                  RegExp(r'[\x00-\x1f\x7f]').hasMatch(name))) ||
          (itemsMode == VaultSettingsLimitMode.limited &&
              (items == null || items < BigInt.zero || items > maximum)) ||
          (sizeMode == VaultSettingsLimitMode.limited &&
              (size == null || size < BigInt.zero || size > maximum))) {
        setState(() => error = '请输入有效的库名称和非负整数上限；上限过大时请使用“不限”');
        return;
      }
      if (historyChanged && !confirmed) {
        setState(() { confirmed = true; error = null; });
        return;
      }
      if (!changed) return;
      pending = {
        'kind': 'edit_metadata',
        'revision': widget.snapshot.revision,
        if (name != (widget.snapshot.name ?? '')) 'name': name,
        if (items != widget.snapshot.historyMaxItems)
          'history_max_items': items!.toInt(),
        if (size != widget.snapshot.historyMaxSize)
          'history_max_size': size!.toInt(),
        if (historyChanged) 'confirm_history_pruning': true,
        if (recycleEnabled != widget.snapshot.recycleBinEnabled)
          'recycle_bin_enabled': recycleEnabled,
      };
    }
    if (!staged)
      widget.onDraftCaptured?.call(
        VaultSettingsDraft(
          name: widget.inputs.name.text != (widget.snapshot.name ?? '')
              ? widget.inputs.name.text
              : null,
          items:
              limit(
                    itemsMode,
                    widget.inputs.items,
                    1,
                    widget.snapshot.historyMaxItems,
                  ) !=
                  widget.snapshot.historyMaxItems
              ? VaultSettingsLimitDraft(itemsMode, widget.inputs.items.text, 1)
              : null,
          size:
              limit(
                    sizeMode,
                    widget.inputs.size,
                    sizeUnit,
                    widget.snapshot.historyMaxSize,
                  ) !=
                  widget.snapshot.historyMaxSize
              ? VaultSettingsLimitDraft(sizeMode, widget.inputs.size.text, sizeUnit)
              : null,
          recycleEnabled: recycleEnabled != widget.snapshot.recycleBinEnabled
              ? recycleEnabled
              : null,
        ),
      );
    setState(() {
      working = true;
      error = null;
      discarding = false;
    });
    final result = await widget.apply(pending!);
    if (!current) return;
    if (result.saved) {
      Navigator.pop(context, VaultSettingsExit.close);
    } else {
      setState(() {
        working = false;
        staged = result.staged;
        retryBlocked = result.retryBlocked;
        error = result.error ?? '尚未保存，请重试';
      });
    }
  }

  Widget historyLimit({
    required String label,
    required String keyName,
    required VaultSettingsLimitMode value,
    required TextEditingController controller,
    required ValueChanged<VaultSettingsLimitMode> onMode,
    bool bytes = false,
  }) => Padding(
    padding: const EdgeInsets.only(top: 16),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(label, style: Theme.of(context).textTheme.labelLarge),
        const SizedBox(height: 8),
        Wrap(
          spacing: 12,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            KChoice<VaultSettingsLimitMode>(
              key: Key('$keyName-mode'),
              value: value,
              items: [
                const DropdownMenuItem(
                  value: VaultSettingsLimitMode.unchanged,
                  child: Text('保留库内值'),
                ),
                const DropdownMenuItem(
                  value: VaultSettingsLimitMode.limited,
                  child: Text('限制为'),
                ),
                const DropdownMenuItem(
                  value: VaultSettingsLimitMode.unlimited,
                  child: Text('不限'),
                ),
              ],
              onChanged: editable
                  ? (mode) {
                      onMode(mode!);
                      changedInput();
                    }
                  : null,
            ),
            if (value == VaultSettingsLimitMode.limited) ...[
              SizedBox(
                width: 150,
                child: Semantics(
                  label: bytes ? '每个条目的历史累计大小' : '每个条目的历史版本上限',
                  child: KTextInput(
                    key: Key(keyName),
                    controller: controller,
                    enabled: editable,
                    keyboardType: TextInputType.number,
                    onChanged: (_) => changedInput(),
                    decoration: InputDecoration(
                      label: ExcludeSemantics(
                        child: Text(bytes ? '历史大小' : '版本数量'),
                      ),
                      border: const OutlineInputBorder(),
                    ),
                  ),
                ),
              ),
              if (bytes)
                KChoice<int>(
                  key: const Key('history-size-unit'),
                  value: sizeUnit,
                  items: const [
                    DropdownMenuItem(value: 1, child: Text('字节')),
                    DropdownMenuItem(value: 1024, child: Text('KiB')),
                    DropdownMenuItem(value: 1048576, child: Text('MiB')),
                  ],
                  onChanged: editable
                      ? (unit) {
                          final raw = BigInt.tryParse(controller.text.trim());
                          final bytes = raw == null
                              ? null
                              : raw * BigInt.from(sizeUnit);
                          if (bytes == null ||
                              bytes % BigInt.from(unit!) != BigInt.zero) {
                            setState(() => error = '当前数值不能精确换算为该单位，请使用字节');
                            return;
                          }
                          setState(() {
                            sizeUnit = unit;
                            controller.text = (bytes ~/ BigInt.from(unit))
                                .toString();
                            error = null;
                          });
                        }
                      : null,
                )
              else
                const Text('个 / 条目'),
            ],
          ],
        ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !working && !holdForSave && (!changed || staged || retryBlocked),
    onPopInvokedWithResult: (popped, _) {
      if (!popped && !working && !holdForSave) setState(() => discarding = true);
    },
    child: KAlertDialog(
      title: const Text('当前密码库设置'),
      content: confirmed && historyChanged && !staged && !retryBlocked && !discarding
          ? const SizedBox(
              width: 480,
              child: Text('更改历史上限可能永久删除较早的历史版本。保存前会创建安全备份，但历史修剪无法在此撤销。是否继续？'),
            )
          : SizedBox(
        width: 520,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (widget.readOnly)
                const Padding(
                  padding: EdgeInsets.only(bottom: 16),
                  child: Text('当前密码库为只读，可查看设置。'),
                ),
              Semantics(
                label: '密码库名称',
                child: KTextInput(
                  key: const Key('vault-settings-name'),
                  controller: widget.inputs.name,
                  enabled: editable,
                  onChanged: (_) => changedInput(),
                  decoration: const InputDecoration(
                    label: ExcludeSemantics(child: Text('密码库名称')),
                    border: OutlineInputBorder(),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              if (widget.canChangeCredentials)
                Align(
                  alignment: Alignment.centerLeft,
                  child: KTextAction(
                    onPressed: editable && !changed
                        ? () => Navigator.pop(
                            context,
                            VaultSettingsExit.credentials,
                          )
                        : null,
                    child: const Text('修改主密码…'),
                  ),
                ),
              const Divider(),
              Text('条目历史', style: Theme.of(context).textTheme.titleSmall),
              const SizedBox(height: 4),
              const Text('两个上限同时生效；超出任一上限时会清除最旧的历史版本。'),
              historyLimit(
                label: '每个条目的历史版本上限',
                keyName: 'history-items',
                value: itemsMode,
                controller: widget.inputs.items,
                onMode: (value) => itemsMode = value,
              ),
              historyLimit(
                label: '每个条目的历史累计大小',
                keyName: 'history-size',
                value: sizeMode,
                controller: widget.inputs.size,
                onMode: (value) => sizeMode = value,
                bytes: true,
              ),
              const SizedBox(height: 16),
              const Divider(),
              InputDecorator(
                decoration: InputDecoration(
                  labelText: '回收站',
                  enabled: editable,
                  floatingLabelBehavior: FloatingLabelBehavior.always,
                ),
                child: Semantics(
                  label: '回收站',
                  child: KChoice<bool>(
                    key: const Key('vault-recycle-policy'),
                    value: recycleEnabled,
                    isDense: true,
                    isExpanded: true,
                    hint: const Text('库内未设置（按默认启用）'),
                    items: const [
                      DropdownMenuItem(value: true, child: Text('启用')),
                      DropdownMenuItem(value: false, child: Text('停用')),
                    ],
                    onChanged: !editable
                        ? null
                        : (value) {
                            setState(() => recycleEnabled = value);
                            changedInput();
                          },
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Text(
                recycleEnabled == false
                    ? '停用后删除内容需要永久删除确认，且会先创建安全备份。已有回收站内容会保留，仍可恢复。'
                    : '删除的条目和分组会移入回收站。更改此设置不会删除已有内容。',
              ),
              if (error != null)
                Padding(
                  padding: const EdgeInsets.only(top: 16),
                  child: Semantics(
                    liveRegion: true,
                    child: Text(
                      error!,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                  ),
                ),
              if (discarding)
                const Padding(
                  padding: EdgeInsets.only(top: 16),
                  child: Text('放弃尚未保存的设置更改？'),
                ),
            ],
          ),
        ),
      ),
      actions: discarding
          ? [
              KTextAction(
                onPressed: () => setState(() => discarding = false),
                child: const Text('继续编辑'),
              ),
              KTextAction(
                onPressed: () =>
                    Navigator.of(context).pop(VaultSettingsExit.close),
                child: const Text('放弃更改'),
              ),
            ]
          : confirmed && historyChanged && !staged && !retryBlocked
          ? [
              KTextAction(
                onPressed: working ? null : () => setState(() => confirmed = false),
                child: const Text('继续编辑'),
              ),
              KPrimaryAction(
                onPressed: working || retryBlocked ? null : save,
                child: Text(working ? '正在保存…' : '确认更改并保存'),
              ),
            ]
          : [
              KTextAction(
                onPressed: working || holdForSave
                    ? null
                    : () {
                        if (changed && !staged && !retryBlocked) {
                          setState(() => discarding = true);
                        } else {
                          Navigator.pop(context, VaultSettingsExit.close);
                        }
                      },
                child: Text(
                  retryBlocked
                      ? '关闭'
                      : staged
                      ? '保留修改并关闭'
                      : changed
                      ? '取消'
                      : '关闭',
                ),
              ),
              if (!widget.readOnly)
                KPrimaryAction(
                  onPressed: !working && !retryBlocked && (changed || staged) ? save : null,
                  child: Text(
                    working
                        ? '正在保存…'
                        : staged
                        ? '重试保存'
                        : '保存',
                  ),
                ),
            ],
    ),
  );
}
