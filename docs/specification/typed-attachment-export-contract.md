# 附件导出的类型化目标能力

A-05 切片，依据规格 §4.5、§13.4。用户从附件列表选择导出，通过系统保存面板看到明文警告并选择文件/目录；Rust 将当前条目附件直接保存为新文件，成功后显示已导出。已有目标不覆盖，条目变化须刷新，只读会话不需要密码库 writer 或写授权。

## 边界与生命周期

Swift `prepareAttachmentExportScope` 只处理保存面板、同父目录书签/授权与 basename 注册，不接收 entry ID、业务 revision 或附件内容。`NativeOutputScopeProvider` 持有目录能力，Rust 只在同步回调栈内借用 scope；不把借用 FD 或回调指针存入异步任务。`closeAttachmentExportScope` 只关闭匹配的 registration。

主 C ABI 升至15，新增独立版本1的 `KlOutputScopePort` 及注册/注销函数，header/Swift harness/版本检查同步维护。注册绑定同一 HostRegistry Arc、host、session、epoch 与目标 basename；每host至多一个、整体有界。新注册撤销旧能力，合法执行一次性消费；失败若需重试必须重新选择输出。registry锁不跨Core、平台回调或旧provider释放。

FRB `export_entry_attachment` 接收不透明能力、entry ID、附件名称与列表所见 revision，返回精确 host/session/epoch/registration/revision 回执及稳定错误。Flutter 和 Swift 不接收附件明文字节，Dart不传输出路径，Native不决定导出资格。Rust复用已有 Core AttachmentPublication 的精确模型/版本/epoch gate 和 Storage AttachmentFile 的0600临时文件、create-only发布/fsync及目标身份检查。Native系统锁定/来源切换撤销能力，锁定前未发布不能创建明文文件。

共享 Rust helper 同时服务旧C与typed入口：记录Storage成功/CommitUncertain见证，避免Core尾部撤销把已落地结果变成普通stale错误；明确目标已存在等写前拒绝仍是普通失败，不凭“尝试发布”武断归为不确定。成功后外层协调失败、重复回调、迟到撤销/错误回执均按CommitUncertain处理，不能报可直接重试或自动回退。

旧Swift exportAttachment业务入口和产品LocalWriteBinding导出函数删除；历史C包装仅在foundation/harness/attachments_smoke.swift中供内部验证，不进入Runner。Flutter附件弹窗沿用原有成功、错误与锁定交互，不新增工程入口或第二套业务状态。

## 验证状态

Rust local-product130项串行、6组真实只读附件/能力生命周期测试通过；strict workspace/all-features Clippy、最终Foundation66阶段通过，新provider另经Swift6/warnings-as-errors、四种只读凭据注册与借用/替换/精确注销验证。前两轮分别停在冗余import的Clippy与harness弱引用声明警告，修正后单独provider及最终完整Foundation通过，不把失败轮当通过。Flutter237定向、853全量与analyze通过；Release58构建、macOS最低版本检查、严格签名通过。

隔离58从合成丰富库普通解锁、条目附件列表导出shared.bin；仅出现目标文件/“允许导出附件”目录面板，未请求密码库writer授权，界面显示成功。导出4字节、0600，与独立KeePassXC提取附件逐字节一致；原文件exactcipher与固定input一致。CmdL撤销附件界面、正常退出冷开原库成功，原cipher保持。这里只读披露，未重复新的KDBX写入互操作矩阵；完整结构计数由独立客户端验证，原加密文件未被修改。成功反馈只记录公开状态，未截图/记录Inspector字段内容。

证据在evidence/typed-attachment-export-2026-11-01/；内部脚本scripts/verify_typed_attachment_export_gui.py固定marker/source SHA且拒覆盖完成证据。所有验证仅用合成库/既有合成凭据，不访问真实库。helper正常退出、注销并移入废纸篓，数据容器保留。完整视觉/VoiceOver/P0/安全性能/发布关卡仍开，A-05未关闭，顶层固定30/37完成、7项未完成。
