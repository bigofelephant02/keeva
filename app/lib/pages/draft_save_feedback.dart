import '../src/rust/api/session_views.dart';
import '../src/rust/api/workspace_draft.dart';
import '../src/rust/api/workspace_save.dart';

String draftIssueText(DraftIssueKindView issue) => switch (issue) {
  DraftIssueKindView.stale => '草稿已失效',
  DraftIssueKindView.busy => '正在保存草稿',
  DraftIssueKindView.unavailable => '当前密码库无法编辑',
  DraftIssueKindView.alreadyOpen => '已有打开的草稿',
  DraftIssueKindView.invalidField => '字段内容无效',
  DraftIssueKindView.duplicateField => '字段名称已存在',
  DraftIssueKindView.invalidGroup => '此分组不可用',
  DraftIssueKindView.invalidTag => '标签名称无效',
  DraftIssueKindView.invalidTotp => '验证码配置无效',
  DraftIssueKindView.replaceAttachment => '已存在同名附件',
  DraftIssueKindView.attachmentExpired => '附件选择已失效',
  DraftIssueKindView.titleRequired => '请输入条目标题',
  DraftIssueKindView.templateWouldRemoveFields => '更换模板会移除已填写的字段',
  DraftIssueKindView.limit => '草稿超出大小限制',
  DraftIssueKindView.protectionFailed => '无法保护本次修改',
};

String draftSaveIssueText(DraftSaveIssueView issue) => switch (issue) {
  DraftSaveIssueView.busy => '正在保存',
  DraftSaveIssueView.unavailable ||
  DraftSaveIssueView.unsupported => '此位置不支持安全保存',
  DraftSaveIssueView.expired => '操作已失效',
  DraftSaveIssueView.noChanges => '没有待保存的修改',
  DraftSaveIssueView.titleRequired => '请输入条目标题',
  DraftSaveIssueView.conflict => '无法核对密码库版本，修改尚未保存',
  DraftSaveIssueView.externalModification => '密码库已被其他应用修改',
  DraftSaveIssueView.notFound => '密码库文件已不存在，修改尚未保存',
  DraftSaveIssueView.alreadyExists => '所选位置已有同名文件',
  DraftSaveIssueView.permissionDenied => '没有保存文件的权限',
  DraftSaveIssueView.limit => '修改超出大小限制',
  DraftSaveIssueView.candidate => '无法准备保存文件，修改尚未保存',
  DraftSaveIssueView.writeFailed => '无法写入文件，修改尚未保存',
  DraftSaveIssueView.readFailed => '无法读取密码库文件',
  DraftSaveIssueView.readbackUnavailable => '暂时无法确认保存结果',
  DraftSaveIssueView.outcomeUncertain => '无法确认本次保存结果',
  DraftSaveIssueView.invalidLibraryName => '请输入有效的库名',
  DraftSaveIssueView.invalidHistoryLimit => '请输入有效的历史上限',
  DraftSaveIssueView.confirmationRequired => '请确认删除历史版本',
  DraftSaveIssueView.emptyCredential => '请输入新主密码',
  DraftSaveIssueView.credentialTooLong => '主密码超出长度限制',
  DraftSaveIssueView.credentialConfirmationMismatch => '两次输入的新主密码不同',
  DraftSaveIssueView.currentCredentialRejected => '当前主密码不正确',
  DraftSaveIssueView.credentialKeyFileFailed => '无法读取密钥文件',
  DraftSaveIssueView.credentialSameFile => '密码库不能用作密钥文件',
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
