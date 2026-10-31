# 类型化条目工作区合同（限定迁移验收通过）

本切片归入已有 A-05/B-07；正式应用已更新 Release31，来源9bd6318；此前 Release30 无本切片。完整 V1/F2/实机/VoiceOver 不据本合同自动通过。

## 所有权与请求

Flutter 持有输入草稿、焦点、确认和重试状态。编辑与新建统一调用 `commit_entry_workspace`；独立附件调用 `add_entry_attachment`。字段是类型化 delta，保护标记 None 保留既有语义；没有业务 JSON 或旧产品 MethodChannel 回退。新建 ID 由 adapter 同一次创建候选捕获，Core 仅随持久恢复接受成功返回。

Swift 仅显示 NSOpenPanel、借授权读取文件并临时清零缓冲；完整 host/writer/session/epoch/registration 身份调用窄 C 导入，返回不透明 token/name/bytes。Swift 不保留明文字典、判断 token 消费或拼装修改请求。旧 C 修改包装仅供内部兼容性 harness，不是产品回退。

## 附件与生命周期

Rust 随机 32 字节 token 编为 64 字符，绑定精确注册和会话。暂存全局最多 1024 个/32MiB，每次提交最多 8 个，名称/重复/已有同名冲突在接受前拒绝。借入后 token 独占，失败释放占用并保留；持久候选接受即消费，外层运输失败不能重用 token。并发取消占用中的 token 返回 Conflict。

在途工作副本另持全局 32MiB RAII 许可，撤销清理暂存表不归还这份配额；副本清零销毁后才归还。lock、source revoke、close、host destroy、注册撤销/重授权清零暂存并撤销在途发布；不等待 KDF，也不留下可被新会话使用的旧 token。C header 同步借用指针、输出容量、错误及生命周期约束，主 ABI10/local1/scope2 布局保持。

## 接受、保存与兼容语义

打开工作区时读取 Core Clean 状态，编辑还须匹配用户所见 revision，新建捕获其 base；提交不悄悄替换成更新 revision。Rust 同锁期望 revision、检查源密文 base、借 vault/recovery scope，接受一次完整字段/目标组/标签/附件候选。成功必须返回 Dirty N+1 与权威条目 ID；Flutter 以后只保存这个 N，不重放修改或重新选择附件。

未知接受结果禁止重复提交并保留草稿供核对；已确切接受后的保存失败保留同一回执。纯分组移动须保留已有结构撤销语义，混合字段与移动仍为一次条目历史；纯移动与混合编辑的Native真实回归已通过；UI跨流程回执已用失效红测与41项定向验证。

## 已有证据与待验

Core117/KDBX129及默认/all-features严格Clippy；Native74默认并行测试包含工作配额撤销回归；独立 KeePass AES-AES/password 的 edit/create/add 三场景六份原始/独立重存快照完整Canonical及XC附件字节通过，未放宽比较器。该独立导出在追加工作副本配额之前生成；后续配额变更不改变序列化内容，Native最终回归另记。

Swift6严格harness已实际执行四凭据平台导入/单个与全部释放/无效名称，以及原有恢复保存合同。Flutter全套613项，其后最后回执回归41项及analyze通过；Release31构建/签名通过，真实合成工作区标题+附件一次保存与独立附件一次保存，各两份独立完整比较/重存/XC字节通过。空主密码表单读取和取消不写盘；未提交新凭据。新建安全笔记+附件在真实备份故障后仅保存重试、唯一新条目/history0、自动选中及冷重开通过，原始/重存两份完整比较和XC字节通过，证据见 `evidence/typed-entry-create-2026-10-31/`。A-05ab限定迁移已通过；全部F2/P0/算法凭据及视觉/VoiceOver验收仍缺，冷启动解锁与3附件保持、密文不变已通过，正式31安装及副本退役见current-application-installation.json。原始日志与独立身份见 `evidence/typed-entry-workspace-2026-10-31/`。
