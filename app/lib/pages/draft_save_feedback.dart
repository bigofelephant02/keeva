import '../src/rust/api/session_views.dart';
import '../src/rust/api/workspace_draft.dart';
import '../src/rust/api/workspace_save.dart';

String draftIssueText(DraftIssueKindView issue) => switch (issue) {
  DraftIssueKindView.stale => '草稿已失效，请重新打开条目',
  DraftIssueKindView.busy => '正在保存草稿，请稍后再试',
  DraftIssueKindView.unavailable => '当前密码库无法编辑，请确认是否只读或已锁定',
  DraftIssueKindView.alreadyOpen => '已有打开的编辑草稿，请先保存或放弃',
  DraftIssueKindView.invalidField => '字段内容无效，请检查后重试',
  DraftIssueKindView.duplicateField => '字段名称已存在，请换一个名称',
  DraftIssueKindView.invalidGroup => '此分组不可用，请重新选择',
  DraftIssueKindView.invalidTag => '标签名称无效，请检查后重试',
  DraftIssueKindView.invalidTotp => '验证码配置无效，请检查密钥或链接',
  DraftIssueKindView.replaceAttachment => '已存在同名附件，请选择是否覆盖',
  DraftIssueKindView.attachmentExpired => '附件选择已失效，请重新选择',
  DraftIssueKindView.titleRequired => '请输入条目标题',
  DraftIssueKindView.templateWouldRemoveFields => '更换条目类型会移除已填写的字段',
  DraftIssueKindView.limit => '草稿超出大小限制，请精简内容后重试',
  DraftIssueKindView.protectionFailed => '无法保护本次修改，请重试',
};

String draftSaveIssueText(DraftSaveIssueView issue) => switch (issue) {
  DraftSaveIssueView.busy => '正在保存，请稍候',
  DraftSaveIssueView.unavailable => '当前密码库暂不可保存，请检查状态后重试',
  DraftSaveIssueView.unsupported => '当前位置不支持保存',
  DraftSaveIssueView.expired => '操作已失效，请重试',
  DraftSaveIssueView.noChanges => '没有待保存的修改',
  DraftSaveIssueView.titleRequired => '请输入条目标题',
  DraftSaveIssueView.conflict => '密码库版本冲突，修改未保存，请重新加载密码库',
  DraftSaveIssueView.externalModification => '密码库已被其他应用修改，修改未保存',
  DraftSaveIssueView.notFound => '找不到密码库文件，修改未保存，请确认文件位置',
  DraftSaveIssueView.alreadyExists => '所选位置已有同名文件，请更换文件名',
  DraftSaveIssueView.permissionDenied => '没有保存文件的权限，请检查权限后重试',
  DraftSaveIssueView.limit => '修改超出大小限制，请精简内容后重试',
  DraftSaveIssueView.candidate => '无法生成要保存的内容，修改未保存，请检查输入后重试',
  DraftSaveIssueView.writeFailed => '写入失败，修改未保存，请检查磁盘空间或连接后重试',
  DraftSaveIssueView.readFailed => '无法读取密码库文件，请检查文件状态后重试',
  DraftSaveIssueView.readbackUnavailable => '无法确认上次保存是否成功，请检查保存结果',
  DraftSaveIssueView.outcomeUncertain => '无法确认上次保存是否成功，请重新加载核对内容',
  DraftSaveIssueView.invalidLibraryName => '请输入有效的密码库名称',
  DraftSaveIssueView.invalidHistoryLimit => '请输入有效的历史版本上限',
  DraftSaveIssueView.confirmationRequired => '请确认删除历史版本',
  DraftSaveIssueView.emptyCredential => '请输入新主密码',
  DraftSaveIssueView.currentCredentialRequired => '请输入当前主密码',
  DraftSaveIssueView.credentialTooLong => '主密码超出长度限制，请缩短后重试',
  DraftSaveIssueView.credentialConfirmationMismatch => '两次输入的新主密码不一致，请重新输入',
  DraftSaveIssueView.currentCredentialRejected => '当前主密码不正确，请重新输入',
  DraftSaveIssueView.credentialKeyFileFailed => '无法读取密钥文件，请重新选择',
  DraftSaveIssueView.credentialSameFile => '密码库文件不能用作密钥文件，请选择其他文件',
};

SaveEventView? saveResult(List<EventView> events) => events
    .whereType<EventView_Save>()
    .map((event) => event.event)
    .where((event) => event is! SaveEventView_RecentSaveFailed)
    .lastOrNull;

DraftSaveIssueView saveIssue(List<EventView> events) =>
    switch (saveResult(events)) {
      SaveEventView_Failed(:final issue) => issue,
      _ => DraftSaveIssueView.readbackUnavailable,
    };

String? draftAttachmentErrorText(DraftAttachmentStatusView? status) =>
    switch (status) {
      DraftAttachmentStatusView_ReadFailed(:final error) => switch (error) {
        FileErrorView.notFound => '选中的文件已不存在',
        FileErrorView.permissionDenied => '没有读取附件的权限',
        FileErrorView.tooLarge => '附件超出大小限制',
        _ => '无法读取附件，请重新选择',
      },
      _ => null,
    };
