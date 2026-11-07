# ADR 033：XML 转换前费用准入与实际工作生命周期

日期：2026-10-22。状态：转换费用、Core 生命周期、完整回归及独立客户端重验通过；解析／KDF／全进程资源总关卡未完成。

## 固定 codec 的费用规则

新增 reviewed source `format/xml_db/allocation_charge.rs`，提供 opt-in Database::xml_write_allocation_charge。它只读模型长度、capacity和固定布局，使用checked算术，不复制字段／图标／附件，不序列化或记录内容。Domain/Application不依赖这些第三方类型。

规则针对当前固定版本转换代码逐类收费：

- 当前／历史条目的DTO描述符、组children／history Vec增长与新旧allocation重叠，另有每节点1024字节scalar/date/UUID格式化余量及根64 KiB固定余量。
- 字段key、普通值容量；保护值的inner cipher复制与base64长度（含padding及额外encoded allowance）；binary引用的名称和描述符；tags连接串与分隔符、override URL、自动输入序列／关联。
- 组名称／notes／tags／自动输入／custom data；数据库meta的可变字符串；custom data当前map／list／DTO转换的多份中间副本和binary的base64临时串；图标data／name／reverse-index clone及base64；deleted objects向量。
- 稀疏附件排序及借用列表的元数据，不对已由ADR032证明直接借用的附件数据再收另一份DTO费用。溢出或嵌套历史超过64返回None。

这是固定布局的保守容量费用政策，包含当前转换的多份复制与容器余量，不是allocator精确字节、虚拟地址或RSS。不是从一个测试样本推导通用系数。codec、base64、serializer、模型／DTO布局、容器或工具链升级必须重新审查；尤其不能据此宣称KDF或整个parse/encode的峰值已经限制。quick_xml的文本转义当前直接写sink而不建立整个escaped String，已查阅本机锁定0.42.0源代码。

## 双层准入

Kdbx4SaveLimits新增conversion_bytes，save_kdbx4_limited在调用dump（含外层header、KDF、DTO）之前计算费用并检查上限，失败ResourceLimit且destination仍为空。普通save不增加这一准入。此为Rust opt-in配置，未改变产品C ABI v5或独立开发桥ABI v2。

合成adapter在取得codec gate后、vendor工作之前，根据同一费用预留独立conversion池：单工作128 MiB，同一KDBX codec image共享256 MiB。重用内部原子Budget/Lease实现，但与常驻模型池是不同Arc／计数器。门外等待的工作不提前占用DTO费用；既有Core每host实际encoder名额和SavePlan编码前输出预留继续有效。

vendor返回之前一直持有lease，包括失败、关闭host后仍在进行的工作。vendor内部owner已析构后，先归还conversion费用，再释放gate、进入正常reader候选重开；返回密文归SavePlan独立额度管理。Core lock/shutdown/epoch撤销不直接归还这份费用，不能把权限撤销当成分配已经结束。候选重开的解析临时分配仍是后续工作，不由已释放的conversion lease冒充覆盖。

## 验证

- vendor新增一项分类费用回归：普通／保护字段、历史、tags、custom binary、autotype、组／meta、图标／名称、deleted objects都会增加费用；512 KiB pooled attachment只增加小型引用元数据费用。checked overflow拒绝。现有保存边界测试增加fee-1拒绝且零输出、精确fee成功并正常重开。共13项定向vendor测试，不代表全部上游测试通过。
- 真实Core用小池占满费用，save_prepare返回ResourceLimit并保留Dirty／revision1／attemptNone；归还额度后重试交付可由正常codec重开的候选。转换费用已释放时，调用方仍持有候选及其独立SavePlan额度。
- 在真实Core编码预留后暂停，shutdown不等待／不提前释放conversion费用；释放暂停后旧结果InvalidHandle，实际退出才使整个小池可再次预留。内部暂停回调只用于显式dev-fixtures的验证，无产品开关或UI。
- 完整Foundation默认Rust75（Application43／KDBX31／Native1）、开发KDBX38、存储18、vendor13、独立桥2，fmt／Clippy／release、上游反向指纹、生产依赖／符号隔离、32点SIGKILL、Swift静态／动态ABI v5与36点Core／Native联合取消恢复全部通过。日志target/f2-conversion-budget-foundation.log。
- 24组实际编辑／官方KeePass headless与KeePassXC比较／再保存／Core有界重开及32点实际候选进程中断恢复重新通过，证据docs/f2-conversion-budget-edited-preservation-evidence.json。本轮未重复OS权限面板或实际沙盒，不扩大旧平台证据。

verify_vendor的reviewed additions新增此文件，完整patch反向应用必须删除两个新增源文件并还原全部原始指纹；UPSTREAM.json和archive checksum不变。没有读取用户库或操作用户窗口，没有产品测试／示例／调试或真实覆盖入口。

后续继续解析构造前费用准入、KDF／头部和阶段buffer临时所有者、不同输入／设备的最坏RSS及耗时测量、OS权限变化和产品恢复交互；F2未放行。
