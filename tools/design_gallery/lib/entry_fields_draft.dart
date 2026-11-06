import 'package:flutter/material.dart';
import 'package:keeplune_ui/keeplune_ui.dart';

class EntryFieldsDraft extends StatefulWidget {
  const EntryFieldsDraft({super.key});

  @override
  State<EntryFieldsDraft> createState() => _EntryFieldsDraftState();
}

class _EntryFieldsDraftState extends State<EntryFieldsDraft>
    with AutomaticKeepAliveClientMixin<EntryFieldsDraft> {
  static const _example = (
    title: 'Northwind',
    account: 'design@example.invalid',
    password: 'demo-only',
  );

  final _title = TextEditingController(text: _example.title);
  final _account = TextEditingController(text: _example.account);
  final _password = TextEditingController(text: _example.password);
  var _saved = _example;
  bool _hidden = true;
  bool _titleMissing = false;
  bool _justSaved = false;

  ({String title, String account, String password}) get _draft =>
      (title: _title.text, account: _account.text, password: _password.text);

  @override
  bool get wantKeepAlive => true;

  @override
  void dispose() {
    _title.dispose();
    _account.dispose();
    _password.dispose();
    super.dispose();
  }

  void _draftChanged(String _) => setState(() {
    if (_title.text.trim().isNotEmpty) _titleMissing = false;
    _justSaved = false;
  });

  void _save() => setState(() {
    _titleMissing = _title.text.trim().isEmpty;
    if (_titleMissing) return;
    _saved = _draft;
    _hidden = true;
    _justSaved = true;
  });

  void _cancel() => setState(() {
    _title.text = _saved.title;
    _account.text = _saved.account;
    _password.text = _saved.password;
    _hidden = true;
    _titleMissing = false;
    _justSaved = false;
  });

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final design = KDesign.of(context);
    final changed = _draft != _saved;
    return Align(
      alignment: AlignmentDirectional.centerStart,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: KLayout.editorMax),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            KEditorFields(
              children: [
                KField(
                  label: '标题',
                  controller: _title,
                  editor: true,
                  style: design.typography.entryTitle,
                  error: _titleMissing ? '请输入条目标题。' : null,
                  inputAction: TextInputAction.next,
                  onChanged: _draftChanged,
                ),
                const SizedBox(height: KSpace.md),
              ],
            ),
            const SizedBox(height: KEditorFields.groupGap),
            KEditorFields(
              heading: '登录信息',
              children: [
                KField(
                  label: '用户名',
                  controller: _account,
                  editor: true,
                  inputAction: TextInputAction.next,
                  onChanged: _draftChanged,
                ),
                const SizedBox(height: KSpace.md),
                KField(
                  label: '密码',
                  controller: _password,
                  editor: true,
                  obscure: _hidden,
                  keyboardType: TextInputType.visiblePassword,
                  inputAction: TextInputAction.done,
                  onChanged: _draftChanged,
                  trailing: KIconAction(
                    icon: _hidden
                        ? Icons.visibility_outlined
                        : Icons.visibility_off_outlined,
                    label: _hidden ? '显示密码' : '隐藏密码',
                    onPressed: () => setState(() => _hidden = !_hidden),
                  ),
                ),
                const SizedBox(height: KSpace.md),
              ],
            ),
            const SizedBox(height: KSpace.xl),
            Wrap(
              alignment: WrapAlignment.end,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: KSpace.sm,
              runSpacing: KSpace.sm,
              children: [
                if (_justSaved)
                  Semantics(
                    liveRegion: true,
                    child: Text(
                      '已保存',
                      style: design.typography.caption.copyWith(
                        color: design.secondary,
                      ),
                    ),
                  ),
                KButton(
                  '取消',
                  kind: KButtonKind.quiet,
                  onPressed: changed ? _cancel : null,
                  disabledFill: design.navigation,
                ),
                KButton(
                  '保存',
                  kind: KButtonKind.primary,
                  onPressed: changed ? _save : null,
                  disabledFill: design.navigation,
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
