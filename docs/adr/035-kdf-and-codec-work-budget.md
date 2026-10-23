# ADR 035：KDF／前置codec缓冲区预留与合成资源实测

日期：2026-10-22。状态：读取／合成编码工作费用、生命周期、完整回归及七类CLI资源样本通过；产品／扩展性能及生产资格未放行。

## 验证过的KDF描述与费用

preflight在原有借用外层头部检查中返回KdfWork（memory bytes／lanes），只有通过全部既有限额、字典键／类型／版本／组合工作量检查才返回。AES为0 memory／0 lanes；Argon按头部已验证M／P返回。原check接口仍返回unit供其他适配器使用。没有再次以另一套宽松规则解析KDF，没有降低AES1000万轮、Argon256 MiB／100次／8 lanes／8 GiB组合工作量上限。

读取和显式合成编码共享同一codec image独立512 MiB工作费用池。取得既有全局codec gate后、调用vendor KDF／密文分配前预留。门外等待不先占该费用；Core既有每host／共享工作名额及SavePlan输出预留继续有效。

规则针对当前固定库的分配阶段：

- KDF费用 = M + lanes×16 MiB + 4 MiB基础余量。已检查rust-argon2 3.0.0：一个矩阵按声明memory构造，lane worker共享该矩阵，各同步片段join后继续；不是每lane另建一份矩阵。16 MiB是worker／栈相关的政策余量，不是OS栈或RSS精确追踪，运行库／线程配置变化需重新审查。
- 读取缓冲区费用 = input length×4 + 2×32 MiB payload + 4 MiB。覆盖当前HMAC拼接Vec增长／decrypt重叠及bounded解压容量增长的保守余量；文件和payload上限仍各自强制。KDF工作矩阵已在随后缓冲区阶段前销毁，所以取两者max，不把不同时存在的矩阵重复相加。
- 合成编码缓冲区费用 = 3×32 MiB + 4 MiB，覆盖当前XML／payload／压缩／cipher／封装输出阶段重叠。与KDF费用取max；XML转换费用和Core SavePlan额度独立且继续收费。这不是调用者外部存储／Native／Flutter／整个进程的RSS约束。

当前最重合法KDF（256 MiB／8 lanes）费用388 MiB，32 MiB输入的读取缓冲区费用196 MiB，编码缓冲区100 MiB，均在512 MiB池内。checked算术溢出拒绝；未来未知KDF枚举拒绝，不推测一个便宜费用。

## 所有权和阶段交接

读取在认证／有界解压后的回调先取得ADR034解析费用，再归还工作费用。此时verified ciphertext／compressed Vec已按ADR034销毁，payload／附件／XML模型阶段由解析费用承接。认证、解析准入或其他错误时，实际vendor局部owner析构后才归还仍持有的工作费用。

编码实际vendor返回后才归还转换／工作费用、释放gate，再通过普通有界reader重开候选。输出缓冲区继续由SavePlan计费；未知结果仍服从epoch／generation／authority。lock_all／shutdown只撤销结果权限，不直接归还尚在进行的工作。内部测试暂停点位于费用准入后、KDF前；不能把该测试说成密码学算法已支持中途取消，真正mid-KDF取消仍未提供。

四项新适配器回归覆盖最大费用／溢出、错误凭据在工作池占满时优先ResourceLimit且没到KDF工作点、释放后AuthenticationFailed／正常解锁及正确handoff、lock_all／shutdown保持暂停费用并拒绝迟到结果、真实Core保存预算失败保留modified／Dirty／revision1／attemptNone并可重试。既有preflight用例还核对返回的AES／Argon费用描述，未运行昂贵KDF来验证拒绝参数。

## 实际release样本

新增required dev-fixtures的内部make_resource_fixture和verify_resource_profile.py，只在新建有synthetic marker的临时目录生成固定公开凭据合成库；create_new不覆盖已有文件。普通KdbxCodec release CLI在每个独立进程中执行unlock／page／lock／close，凭据由stdin传入，不输出字段／完整投影。源文件SHA在三次读取后保持相同，临时样本自动清理；编译和生成时间不计入读库测量。

执行环境报告Apple M3、8物理／逻辑核心、16 GiB，macOS26.6.2、Rust1.92.0。/usr/bin/time -l的RSS单位bytes，时间输出精度0.01秒；0.00是低于输出精度，不能当作零成本。每类三次、共21次全部成功。下表是每类三次的最大RSS和wall范围：

| 合成场景 | 最大RSS（MiB） | wall（秒） |
|---|---:|---:|
| 小型两条目 | 6.73 | 0.00–0.37 |
| 3000条目 | 15.75 | 0.04–0.04 |
| 22个约1 MiB普通字段 | 75.12 | 0.02–0.02 |
| 约16 MiB附件／无压缩 | 56.80 | 0.03–0.03 |
| AES 1000万轮 | 6.73 | 0.10–0.13 |
| Argon2id 256 MiB／1次／8 lanes | 262.89 | 0.06–0.06 |
| Argon2d 256 MiB／32次／8 lanes | 262.92 | 1.33–1.35 |

small首样本wall0.37秒，后两次低于时间输出精度；进程启动、文件／代码缓存和调度均包含在wall，不能据此给出稳定排名。所有场景按顺序运行，不做cache eviction；不是并发组合、长期同进程、多CoreHost／多Engine或签名GUI／Credential Provider验收。8 GiB工作样本是一个上限组合，不宣称在所有Argon版本／lanes／memory／iterations组合中绝对最慢。没有RSS降低百分比或全部明文副本清零结论。

证据docs/f2-resource-profile-evidence.json记录全部逐次数据、公开KDF参数、输入／二进制／源码hash和硬件信息；原始target/f2-work-resource-profile.json。普通小型／文本／附件样本的AES10仅在显式fixture中；另有真实AES1000万轮、Argon最大memory／work场景，不用廉价KDF外推最大KDF性能。

## 验证和剩余工作

完整Foundation默认Rust81（Application43／KDBX37／Native1），开发KDBX45、存储18、vendor14、独立桥2；fmt／Clippy／release、上游指纹、产品依赖／符号隔离、32点SIGKILL、Swift静态／动态ABI v5及36点联合取消恢复全部通过。日志target/f2-work-budget-foundation.log。最后仅给新开发generator增加公开KDF元数据输出，其后单独all-targets/all-features Clippy及21次实际工具运行通过，Core实现未改变。

24组官方KeePass headless／KeePassXC实际编辑往返及32点实际候选SIGKILL重验通过，证据docs/f2-work-budget-edited-preservation-evidence.json。产品C ABI v5／开发桥v2未变，未操作用户库或用户窗口，无产品测试／调试或真实覆盖入口。本轮没有重跑实际OS沙盒。

继续审查OS权限实际拒绝／撤销到Core的行为、资源阶段的最大组合与实际应用／扩展测量，以及生产保存资格和恢复交互。现有费用是固定实现的容量政策，不能替代物理掉电、安全／性能审计或跨image／进程全局预算；F2总关卡尚未放行。
