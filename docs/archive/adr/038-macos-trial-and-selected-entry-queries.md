# ADR 038：个人 Mac 试用目标与正式条目查询接口

状态：目标实施中；条目查询／搜索、界面接线及验证结果见对应证据，不代表完整试用版完成。

## 用户确认的产品目标

以单窗口本地管理闭环为下一交付，保留Flutter／Swift／Rust与现有MethodChannel，不同时迁移FRB。F3扩展、双Engine、Touch ID、自动填充、云同步与公开分发后续单列，不再阻塞本地产品功能。4.0首次编辑保存明确另存4.1，保留原文件。生产写入仍须独立保真、授权事务和恢复资格，不能暴露合成固定凭据桥。十项验收和剩余工作见 docs/macos-trial-plan.md。

## 产品 API 与秘密数据流

Domain新增EntryDetail／EntryField只包含选中条目的字段名和保护状态，不包含字段值；FieldValue是明确单字段读取结果，不实现Debug／Clone，Drop对String做best-effort零化。codec按UUID查找，目录最多256项、字段名4096 UTF-8 bytes，Password即使源未标保护也按敏感展示；标准字段按标题／用户名／密码／网址／备注排序。读取单值当前最多8192 bytes，超限明确ResourceLimit，不截断。大备注／附件后续需要单独有界协议。

Application新增entry_detail／field_value／search，实际模型工作在既有文档mutex下运行，在查询前后复查session epoch／document存在／revision；host生命周期mutex不包住模型扫描。默认trait方法UnsupportedFormat，第三方类型仍在codec adapter内。详情与字段返回epoch／revision；列表／目录永不自动取得密码。

search扫描整个模型，在结果序列上做offset／limit，不是当前页筛选。匹配非保护标题／用户名／URL，Unicode小写比较；不搜索保护值、密码或备注，分组搜索待分组接口。每页1..100，query最多4096 bytes。当前实现没有独立全文索引／延时取消，不宣称复杂大库搜索性能已完成。

产品Native ABI升为6，保留v1–5入口和错误码，新增kl_entry_detail／kl_entry_field／kl_entries_search。header与Swift版本检查／harness一起维护。详情／字段JSON上限64 KiB、搜索2 MiB，长度探测／短buffer只返回需求，不写部分内容，失败长度清零；序列化临时Vec用Zeroizing。调用方持有／清理输出并拒绝迟到结果，不能宣称清除Dart／Swift／OS全部副本。

## 原生与界面

保持单一CoreHost和后台native队列；密钥文件由read-only security-scoped授权读取，解锁调用现有组合凭据ABI，支持密码／keyfile-only／组合，显式空密码与未提供密码有区别。Flutter只保留文件显示名，密钥文件内容不传Dart，当前不记住密码或密钥文件内容。

三栏为库概览、列表、选中字段详情。250ms防抖全库搜索，独立请求代次拒绝旧搜索覆盖新结果；选择变化清除字段、递增选择代次；30秒后隐藏显示值，锁定时全部清空。长字段超限明确失败，产品仍展示只读状态，无虚假编辑／保存按钮。

复制值经Rust→Swift直接写剪贴板，Dart只发entry ID／field name和接收成功，不接收复制内容。原生work generation检查先于剪贴板副作用，旧锁定任务不可重新写入；定时清理校验复制UUID及pasteboard changeCount，仅清理仍由本次写入持有的内容。ConcealedType是对配合的剪贴板管理器的提示，不保证第三方未读取。手动／系统锁定与正常退出清理本次剪贴板。

五分钟空闲检测已接线；原生监听屏幕锁定通知、workspace session退出激活／睡眠和应用退出，撤销Core并通知Flutter。它们尚需在独立应用实际OS事件中验证，编译或widget测试不能替代。当前产品无编辑，所以不会因自动锁定丢未保存修改；未来正式编辑必须先完成加密恢复，再开启对应交互。

## 验证和未完成事项

新增真实Core／codec合成回归：205条目跨页URL大小写搜索、保护用户名／密码不搜索、目录不含值、明确读取、缺字段、锁后拒绝。Swift静态／动态ABI6验证字段目录、秘密查询短buffer不部分写及stale长度清零。Flutter新增锁后迟到字段、乱序搜索、只发送字段身份的复制请求、逐字段30秒隐藏和keyfile-only省略密码回归，保留两个原生命周期用例。

完整Foundation、Flutter分析／七项widget、release应用构建与签名／产物检查分别记录在 docs/macos-trial-browsing-evidence.json。不操作用户应用或真实库；没有增加产品fixture／调试入口。本切片未重跑独立格式矩阵、资源七样本、实际沙盒UI或真实剪贴板／锁屏／睡眠；既有证据不自动成为新版本的验收。

下一项仍为正式编辑／会话密钥生命周期及授权保存闭环，随后建库、分组回收站、历史附件、密码生成、最近打开、加密恢复、菜单设置和最终安装包。不能把当前浏览能力视为完整产品目标完成。
