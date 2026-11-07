# ADR 028：常驻模型／历史计费与保存候选读取约束

日期：2026-10-22。状态：模型额度、编辑预留、候选重开与完整回归通过；编码中间峰值及完整 F2 总关卡未放行。

## 固定模型的计费边界

在固定 `keepass 0.17.0` 中增加 opt-in `Database::heap_allocation_charge`，只读取容量／容器元数据，不复制或输出字段内容。计费覆盖普通和保护字符串、历史条目、字段／附件名、自定义数据、自动输入、组索引、附件／图标池和反向引用、删除记录、public custom data、数据库元数据。附件数据按池中实际 owned buffer 计费，历史／多个条目的引用不会重复计费为另一份附件数据。

String／Vec 使用 capacity；保护值另外计入 Box 中的 String／Vec 描述符；HashMap／HashSet 计入保守 bucket/control/alignment 余量，IndexSet 还计入有序存储余量。结构解构使主要固定模型类型增加字段时触发重新审查；溢出或历史嵌套超过 64 返回 None。这个数是固定布局的容量计费规则，不是 allocator 精确字节、全部临时分配或进程 RSS 上限。升级 codec、工具链或容器实现必须重新审查。

KdbxDocument 在 codec 适配器内把第三方计费结果转为 usize，并补上自身结构、分页索引和只读原因 Vec 的容量。每个模型最多预留 128 MiB，同一 KDBX codec 库映像全部模型共享 256 MiB。Domain/Application 没有第三方类型依赖；Rust Core 仍持有模型生命周期及唯一业务状态。

普通 KdbxCodec 与 SyntheticEditCodec 都经过该准入。reservation 随 KdbxDocument 持有，字段顺序保证先释放数据库内容及索引，再归还模型费用。lock／close／shutdown 撤销 Core 会话，但在途查询／编码仍实际持有模型时，不提前归还；只有最后一个模型 owner 退出才释放。额度不足返回既有 ResourceLimit，不交付成功 token。

准入发生在有界模型解析完成后、交给 Core 前。目前每 image 的解码／编码门仍串行，解析前已有 payload/XML/节点/附件限制，但该门内的一次解析临时分配尚未被模型池预先支付。不得把常驻计费说成解析峰值已经验证。

## 编辑前预留，失败保留原状态

增加只供显式合成编辑使用的 `Entry::title_edit_allocation_charge`：在复制当前条目（不递归复制历史）及替换标题／追加历史之前，预留 snapshot、保护值、字段表与历史 Vec 扩容重叠空间。预留失败不修改字段或历史，不截断内容、不清 dirty，也不增加 Core revision。

修改结束后重新核对模型计费并归还保守预留中不再需要的部分，防止多次编辑积累虚假费用。历史保持 KeePass 时间顺序。增加 `History::pop_latest_entry` 用于计费不变量异常时回滚最新追加快照，恢复标题、保护状态、修改时间、原历史及其原本的有无；旧 add_entry／track_changes 行为不变。该异常分支不是用丢弃数据来应付资源不足，正常额度不足在变更前即拒绝。

回归包括大量连续编辑时的费用重算、最终额度不足不改变最新成功内容／历史，以及真实 Core 的失败 revision=0、phase=Clean；另在真实 Core 已 dirty 的情况下占满共享池，验证失败不改变最新成功标题／revision=1／Dirty；释放额度后再次编辑得到 revision=2。

## 修复候选可写但自身读不了的缺口

32 MiB 密文输出上限不能保证解压后 XML 节点／文本／payload 仍在正常读者上限内。一个有 100 个合成字段的条目累计 400 次历史后，原始 vendor writer 可以产生很小且认证正确的压缩文件，但正常 Core 的 XML 节点限制会拒绝它。

合成 encode 现在在交付候选之前，释放 codec gate，再用正常有界读取器实际认证／解析候选，并要求结构写入准入仍通过。失败不交付 SavePlan，不进入磁盘提交；Core 保持 Dirty、revision=400、attempt=None。新增回归完整证明该场景，而不是仅检查密文长度。

这增加一次内部 KDF／解码；只存在于开发保存功能，产品仍无保存入口。它证明候选满足当前读者约束，不能补偿 vendor 仍先构造 DTO/XML／压缩／加密／HMAC 缓冲区的中间峰值。后续应在序列化／编码前及过程中直接限制分配，再评估如何减少重复工作；本轮不复用或持久化用户派生密钥。

## 来源、验证与测量

新增 vendor 源文件明确列入 verify_vendor 的 reviewed additions；完整 patch 反向应用后必须删除新增文件，并重建 UPSTREAM.json 的每个原始指纹。原始 manifest／crate checksum 不变，没有改密码学算法。六项定向 vendor 测试包括保护／容量／历史／共享附件，以及其他元数据、自动输入、图标和保留容器容量；不是宣称全部上游测试通过。

- 默认 Rust 72（Application 40／KDBX 31／Native 1），开发 KDBX 34、存储 18、vendor 定向 6、独立桥 2 全通过。fmt、Clippy、release、生产依赖／符号隔离、32 点 SIGKILL、Swift ABI v5 及 36 点联合取消／恢复全部通过；日志 `target/f2-resident-budget-foundation.log`。
- 24 组真实合成编辑矩阵重新通过官方 KeePass headless 与 KeePassXC 独立比较、再保存与 Core 有界重开；实际编辑候选另通过 32 点 SIGKILL。证据 `docs/f2-resident-edited-preservation-evidence.json`，不替代 packaged GUI 或新的实际沙盒矩阵。
- 单独用 `/usr/bin/time -l` 对脚本生成的两个条目小样本运行三次 release Reader 的 open/page/lock/close，记录 RSS／耗时与产物 hash，源文件未变。时间输出精度 0.01 秒，0.00 不代表零耗时；小样本不证明最大 KDF／大模型／历史／编码峰值或设备验收。结果附在 `docs/f2-resident-budget-evidence.json`。

Native ABI／错误映射／C header 保持 v5，开发桥仍 v2，产品没有测试／示例／调试入口，没有用户库／用户窗口操作，没有真实覆盖放行。

下一项是 SavePlan 实际所有权期间的密文字节额度、编码 DTO/XML／压缩／HMAC 中间预算和最坏样本测量，再补 OS 权限变化及产品 dirty／冲突／恢复交互。跨 library image／进程不共享这些预算，模型释放也不等于所有秘密副本已清零；F2 尚未完成。
