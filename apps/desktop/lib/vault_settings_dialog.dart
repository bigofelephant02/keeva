import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart' show PlatformException;
import 'package:keeplune_ui/keeplune_ui.dart';

import 'bridge/vault_settings.dart';
import 'src/rust/api.dart'
    show
        BridgeVaultSettingsDecision,
        BridgeVaultSettingsInput,
        BridgeVaultSettingsLimit,
        BridgeVaultSettingsLimitMode,
        BridgeVaultSettingsSizeUnit,
        BridgeVaultSettingsUpdate;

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

/// Form inputs shared by both session hosts. The host may clear these
/// controllers immediately when it revokes the current dialog.
class VaultSettingsInputs {
  VaultSettingsInputs(VaultSettingsSnapshot snapshot)
    : name = TextEditingController(text: snapshot.name ?? ''),
      items = TextEditingController(
        text: snapshot.historyMaxItems?.toString() ?? '',
      ),
      size = TextEditingController(
        text: snapshot.historyMaxSize?.toString() ?? '',
      );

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
    required this.plan,
    required this.apply,
    this.canChangeCredentials = true,
  });
  final VaultSettingsSnapshot snapshot;
  final VaultSettingsInputs inputs;
  final bool readOnly, canChangeCredentials;
  final Future<BridgeVaultSettingsDecision> Function(BridgeVaultSettingsInput)
  plan;
  final Future<VaultSettingsSaveResult> Function(BridgeVaultSettingsUpdate)
  apply;

  @override
  State<VaultSettingsDialog> createState() => _VaultSettingsDialogState();
}

class _VaultSettingsDialogState extends State<VaultSettingsDialog> {
  late VaultSettingsLimitMode itemsMode, sizeMode;
  bool? recycleEnabled;
  int sizeUnit = 1;
  bool working = false, staged = false, confirming = false, discarding = false;
  late final VaultSettingsLimitMode initialItemsMode, initialSizeMode;
  late final String initialItemsText, initialSizeText;
  late final int initialSizeUnit;
  String? error;
  bool retryBlocked = false;
  BridgeVaultSettingsUpdate? pending;
  bool get current => mounted && (ModalRoute.of(context)?.isCurrent ?? false);
  bool get editable => !widget.readOnly && !working && !staged && !retryBlocked;

  @override
  void initState() {
    super.initState();
    initialItemsMode = itemsMode = mode(widget.snapshot.historyMaxItems);
    initialSizeMode = sizeMode = mode(widget.snapshot.historyMaxSize);
    recycleEnabled = widget.snapshot.recycleBinEnabled;
    final bytes = widget.snapshot.historyMaxSize;
    if (bytes != null &&
        bytes > BigInt.zero &&
        bytes % BigInt.from(1048576) == BigInt.zero) {
      sizeUnit = 1048576;
      widget.inputs.size.text = (bytes ~/ BigInt.from(sizeUnit)).toString();
    }
    initialItemsText = widget.inputs.items.text;
    initialSizeText = widget.inputs.size.text;
    initialSizeUnit = sizeUnit;
  }

  VaultSettingsLimitMode mode(BigInt? value) => value == null
      ? VaultSettingsLimitMode.unchanged
      : value == -BigInt.one
      ? VaultSettingsLimitMode.unlimited
      : VaultSettingsLimitMode.limited;

  bool get changed =>
      widget.inputs.name.text != (widget.snapshot.name ?? '') ||
      itemsMode != initialItemsMode ||
      sizeMode != initialSizeMode ||
      (itemsMode == VaultSettingsLimitMode.limited &&
          widget.inputs.items.text != initialItemsText) ||
      (sizeMode == VaultSettingsLimitMode.limited &&
          (widget.inputs.size.text != initialSizeText ||
              sizeUnit != initialSizeUnit)) ||
      recycleEnabled != widget.snapshot.recycleBinEnabled;

  BridgeVaultSettingsLimit historyInput(
    VaultSettingsLimitMode mode,
    String text,
  ) => BridgeVaultSettingsLimit(
    mode: switch (mode) {
      VaultSettingsLimitMode.unchanged => BridgeVaultSettingsLimitMode.keep,
      VaultSettingsLimitMode.limited => BridgeVaultSettingsLimitMode.limited,
      VaultSettingsLimitMode.unlimited =>
        BridgeVaultSettingsLimitMode.unlimited,
    },
    text: text,
  );

  BridgeVaultSettingsInput get input => BridgeVaultSettingsInput(
    name: widget.inputs.name.text,
    historyItems: historyInput(itemsMode, widget.inputs.items.text),
    historySize: historyInput(sizeMode, widget.inputs.size.text),
    sizeUnit: switch (sizeUnit) {
      1048576 => BridgeVaultSettingsSizeUnit.mebibytes,
      1024 => BridgeVaultSettingsSizeUnit.kibibytes,
      _ => BridgeVaultSettingsSizeUnit.bytes,
    },
    recycleBinEnabled: recycleEnabled,
  );

  void changedInput() => setState(() {
    confirming = false;
    pending = null;
    discarding = false;
    error = null;
  });

  Future<void> save({bool confirm = false}) async {
    if (working || widget.readOnly || retryBlocked || confirm && !confirming) {
      return;
    }
    setState(() {
      working = true;
      error = null;
      discarding = false;
    });
    final VaultSettingsSaveResult result;
    try {
      if (confirm) {
        pending = BridgeVaultSettingsUpdate(
          input: pending!.input,
          confirmHistoryPruning: true,
        );
        setState(() => confirming = false);
      } else if (pending == null) {
        final proposed = input;
        final decision = await widget.plan(proposed);
        if (!current) return;
        switch (decision) {
          case BridgeVaultSettingsDecision.invalid:
            setState(() {
              working = false;
              error = '请输入有效的库名称和非负整数上限；上限过大时请使用“不限”';
            });
            return;
          case BridgeVaultSettingsDecision.unchanged:
            Navigator.pop(context, VaultSettingsExit.close);
            return;
          case BridgeVaultSettingsDecision.confirmHistory:
            setState(() {
              pending = BridgeVaultSettingsUpdate(
                input: proposed,
                confirmHistoryPruning: false,
              );
              working = false;
              confirming = true;
            });
            return;
          case BridgeVaultSettingsDecision.ready:
            pending = BridgeVaultSettingsUpdate(
              input: proposed,
              confirmHistoryPruning: false,
            );
        }
      }
      result = await widget.apply(pending!);
    } on PlatformException catch (issue) {
      if (current) {
        setState(() {
          working = false;
          error = issue.message ?? '无法读取密码库设置，请重试';
        });
      }
      return;
    } on UnimplementedError {
      if (current) setState(() => working = false);
      rethrow;
    }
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
                          });
                          changedInput();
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
    canPop: !working && (!changed || staged || retryBlocked),
    onPopInvokedWithResult: (popped, _) {
      if (!popped && !working) setState(() => discarding = true);
    },
    child: KAlertDialog(
      title: const Text('当前密码库设置'),
      content: confirming && !staged && !retryBlocked && !discarding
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
          : confirming && !staged && !retryBlocked
          ? [
              KTextAction(
                onPressed: working ? null : changedInput,
                child: const Text('继续编辑'),
              ),
              KPrimaryAction(
                onPressed: working || retryBlocked
                    ? null
                    : () => save(confirm: true),
                child: Text(working ? '正在保存…' : '确认更改并保存'),
              ),
            ]
          : [
              KTextAction(
                onPressed: working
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
                  onPressed: !working && !retryBlocked && (changed || staged)
                      ? save
                      : null,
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
