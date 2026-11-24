# 新建密码库类型化合同（A-05bi）

最后一组旧Swift创建业务迁入Rust。基线仍为Keelune_V1_SPEC.md/architecture-boundaries.md；此文不是完整产品验收放行。

## 用户流程与职责

Flutter保留名称和双密码输入，密码仅进FRB，Rust入口Zeroizing收尾。Swift只一次系统目标面板、真实借权、bookmark和已验证文件接纳，不接业务名称/主密码，不自行创建/修复/判断文件成功。createVault/recoverCreation/cancelCreate旧路由与NativeNewVaultRequest产品实现删除，旧Swift包装完整移foundation/harness/legacy_new_vault_request.swift，仅内部兼容验证。

正常成功自动解锁，不要求用户再次输入。现有NewVaultCodec只返回密文，因此成功接纳后仍调用既有typed普通解锁，有既有第二次KDF；本切片没有把明文模型或密码留Swift来规避它。真正一次编码的含义是原candidate在重试/核对期间不重新KDF，不是宣称全部创建及打开仅一次KDF。

## 保留候选与能力

主ABI22，FRB2，复用OutputScopePort1。Core PreparedNewVault持有加密候选与预付candidate/校验快照预算，Rust request捕获host/ticket/generation与basename。prepare一次生产NewKdbxVault编码，query只找本registration既有plan。Native注册、原线程恰好一次owned callback、撤权、跨host和精确释放延续既有能力合同。

第一次I/O固定AuthorizedFileState目录身份；重授权只可同request/name/原目录。run是create-only，reconcile复用recover_create_only，先验证当前候选事务与完整目标字节；外来目标、foreign事务和不同scope不能用exists/generic recovery当成功。缺失返回ReadyToCreate，核对本身不创建。outer无/多次/跨线程callback、tail撤销或结果丢失时，Created接纳资格不发布，必须fresh完整核对。C getter按request/registration/operation与可信资格证明，Swift不信任Dart phase。

Flutter prepare ACK丢失查询原request，不重复编码；初次执行结果不明自动同目标核对一次，不自动第二次创建。确认缺失才明确重试；仅真实冲突才新选位置。旧“检查并打开”按钮删除。新scope后强制重新核对，旧grant有效时不再选目录。最后scope关闭取消candidate并释放预算；lock/shutdown在途结果不得出版或激活。

创建成功后只制作对应bookmark并转交平台位置，失败说明已创建而未打开，清空密码，不再次创建。文件切换前后核对Native generation/selection与Rust证明。所有早退与取消最终关闭原owner。

## 证据与剩余

证据evidence/typed-vault-creation-2026-11-01/：Native209（定向8含真实生产KDF）、Core local-write定向2、Foundation66/278.478s、严格Clippy、Flutter1101/定向271/analyze及Swift6、签名Release72。首轮错误filter导致0与新增测试fmt失败明确保留，最终重跑真实通过。

真实typed生成的空KDBX4.1经独立KeePass2.61.1检查Argon2id64MiB/3/2、AES256、默认历史10和6MiB并完整Canonical重存比较；XC验证原件与独立重存件空库/默认值，原件hash不变。官方KeePass源逐文件校验未修改，仅自有oracle加检查入口。不接触真实库，fixture仅内部test显式marker/create_new输出，不编入产品。

Release72实际构建通过源码冻结proof；隔离版和source的Flutter与主代码等价。实机只完成新建表单及取消回欢迎，成功创建/单目标/自动解锁/冷开与失败矩阵仍待。已准备Synthetic Typed Creation GUI，新的合成凭据由用户亲自输入、确认并提交（电脑工具要求），不据CLI替代GUI。源app已清理，当前helper暂留等待接手，正式65不更新；接手验证完成后正常退出注销移Trash，保留库/容器。

已识别旧Swift业务路由源码0，完整迁移验收仍9入口，V1固定30/37完成、7未完成。

## 2026-11-01 用户提交后的实机补验（A-05bj）

用户已亲自输入确认并提交合成主密码，实际使用默认名称“我的密码库”，保存于Documents。只通过本次隔离helper的新位置记录定位该新建文件，没有读取其他密码库。应用自动解锁为空库；正常退出后冷开可解锁并保有编辑能力。仅标题的新条目一次保存、无二次目录面板，再次正常退出冷开仍显示该条目。

空库及保存后各复制到有合成marker的内部验证目录；官方KeePass完整Canonical重存比较、XC原件和重存件默认历史/条目检查均通过，独立验证期间原件不变。文稿中的新建合成库与内部密文快照保留，临时helper已退出注销移Trash。原source app之前已清理，正式65不变。

运行代码已与c9955a4及原签名产物证明核对；证据见evidence/typed-vault-creation-gui-2026-11-01/。原“等待用户接手”的历史状态已经解除，但失败/冲突/取消目标/锁定完整实机仍未闭环，不据成功链路关闭A-05bi产品子关卡。另有Swift内部保存证明与writer准入复审债务，见[当时的 Swift 边界审计](../archive/architecture/swift-boundary-audit.md)，不应把旧路由清零说成全部Swift业务源码清零。
