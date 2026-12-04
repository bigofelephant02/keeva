import '../src/rust/api/session.dart';
import '../src/rust/api/workspace_save.dart';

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
