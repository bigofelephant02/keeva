# ADR 034：认证后、模型构造前解析费用准入

日期：2026-10-22。状态：解析费用、真实Core生命周期、完整回归及独立客户端重验通过；KDF／前置阶段及全进程RSS总关卡仍待验收。

## 减少已结束阶段的所有者

固定codec的decrypt_kdbx4_impl在outer decrypt返回后立即drop已验证密文Vec，bounded decompress返回后立即drop压缩Vec，再调用validate_payload。避免这两个完整owner一直保留到inner-header／XML提取结束。数据／密码学／认证顺序不变，释放不等于全部内存清零，不能据此宣称RSS已降低某个数值。

validate_payload原有合同依然在认证和有界解压之后、inner-header附件分配与XML DTO反序列化之前。所有Core解锁（普通、source及候选复核）在此位置新增解析费用准入；通用vendor parse／调用者自己提供的其他hook不自动共享Core的池。

## 费用与准入边界

payload扫描沿用32 MiB解压、24 MiB XML、100000节点、深度64、字段文本／属性及16 MiB累计binary等既有限制。扫描返回XML长度、节点数、inner-header实际binary字节以及是否存在Binaries中的Binary。只读计数／深度栈，不复制字段；根与结构仍需通过既有验证。

旧式XML Binary可能gzip扩展，费用不能只按base64文本。发现Binaries直接包含Binary时，为整个累计解码预算16 MiB付费。层级栈支持嵌套的未知Binaries不掩盖后续兄弟；按local name识别带namespace前缀的元素。空Binaries与普通Entry/Binary Ref不会触发这份扩展预留。原有累计binary解码限制仍独立强制执行。

vendor新增无内容的xml_read_allocation_charge(xml_bytes,nodes,binary_bytes)，按固定布局计算：每节点4倍max(XML GroupOrEntry、model Entry、model Group)加1024字节容器／格式化余量，XML长度8倍覆盖DTO／解码／模型及XML副本重叠，binary4倍覆盖解码／池构造重叠，再加64 KiB根余量。checked算术溢出拒绝。该规则是固定codec的保守容量政策，不是allocator精确追踪或RSS上限，codec／DTO／容器／serializer／工具链变化必须重新审查。测试核实当前最大既有XML／节点／binary组合费用在768 MiB内，不据此宣称所有输入实际分配就是该值。

同一KDBX codec image的全部CoreHost共享独立768 MiB解析费用池。额度不足在模型工作前返回ResourceLimit，源缓存／保留模型／转换／SavePlan池各自独立。Identity／结构写入评估在取得解析费用之后执行；分析与DTO转换期间均保留lease。门外排队不提前预留；认证／KDF／解密／解压在此位置之前，仍要另外处理前置费用，不能把该池说成已覆盖整个unlock。

vendor的DTO、附件和XML owner真实返回后，适配器建立order／restrictions并取得常驻模型reservation，再释放parse lease。若格式解析或常驻准入失败，数据库和局部owner先析构、费用后归还；成功时只有已支付常驻费用的模型进入Core。lock_all／shutdown只撤销权限，不归还仍在实际解析中的费用；迟到模型继续服从epoch／generation。

## 实际验证

- 新payload回归覆盖空池／普通附件引用不虚构legacy膨胀预留、gzip XML binary、嵌套未知容器与namespace前缀、inner binary按实际字节收费及当前上限组合。
- vendor新增一项读取费用布局增长与三类usize溢出回归，共14项定向测试；不是全部上游测试。
- 真实Core用小池占满费用，解锁ResourceLimit且未到模型工作回调，释放后可解锁／分页。模型持有期间解析池可全部再预留；常驻模型池拒绝时解析费用也完整回收。
- 在真实Core解析准入后暂停，分别lock_all和shutdown，不等待或提前归还费用；继续后旧结果分别StaleEpoch／InvalidHandle，实际退出才可全额再次预留。内部测试回调不形成产品入口或隐藏开关。
- 完整Foundation默认Rust78（Application43／KDBX34／Native1），开发KDBX41、存储18、vendor14、独立桥2；fmt／Clippy／release、上游反向指纹、生产依赖／符号隔离、32点SIGKILL、Swift静态／动态ABI v5及36点Core／Native联合取消恢复全部通过。日志target/f2-parse-budget-foundation.log。
- 24组官方KeePass headless／KeePassXC实际编辑往返／再保存／Core重开及32点实际候选SIGKILL重验通过，证据docs/f2-parse-budget-edited-preservation-evidence.json。本轮未重跑实际OS沙盒，不扩张旧证据范围。

产品C ABI v5和开发桥v2合同未变，ResourceLimit沿用既有映射；没有用户库／用户窗口操作，没有产品测试／示例／调试或真实覆盖入口。完整patch反向还原原始manifest，密码学实现未改。

继续KDF／头部／HMAC拼接／解密解压缓冲区的前置准入、实际最坏样本／设备RSS和耗时、OS权限变化及产品恢复交互。候选解析也经过本池，但费用政策不代替性能／安全与生产资格审计；F2未完成。
