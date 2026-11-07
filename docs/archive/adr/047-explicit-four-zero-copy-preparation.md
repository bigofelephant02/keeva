# ADR 047：显式4.0副本升级的Core准备与保真验证

日期：2026-10-23。状态：副本转换与Core生命周期准备已实现，未开放产品另存写入；完整目标仍未完成。

## 边界

现有4.0密码库不能因另存需求获得覆盖原文件的资格。新增独立`copy-upgrade`特性，只有显式`UpgradeCopyCodec`接受已认证4.0；默认reader、既有合格4.1编辑codec及Native local-product均不启用此特性。没有增加C ABI、Swift或Flutter入口，当前运行的试用包保持原版本。

转换器仍使用完整header／KDF／payload／身份／键／引用资格检查，任何未建模内容拒绝转换。会话保留规范化key等价成分，不保留原主密码字符串或原密钥文件。新拥有的模型只调整输出格式为4.1，不修改原ciphertext、不复制完整解密模型，不新增历史或更改业务时间。输出复用现有有界编码、共享KDF／XML／内存额度及认证重开。

转换模型只实现专用`encode_upgrade_copy`，不实现普通session encode、编辑或恢复保存资格。即便把它误送进旧保存调用，也不能形成原库写入计划。普通reader和4.1编辑模型默认拒绝专用升级编码。

## Core候选与撤销

`prepare_upgrade_copy`在编码前预留最大32MiB加计划元数据，共享既有同image256MiB计划额度，并限制每host四个并行编码。返回前按Vec实际capacity缩减；失败归还额度，成功计划在实际ciphertext释放后归还。模型／密码不进入计划，锁定后即便计划仍持有密文也不会延长解密模型寿命。

昂贵编码不持Host生命周期锁；返回计划和每次借用候选均检查唯一session handle、epoch、host generation、revision与源epoch／pending读取。锁定、源撤销、刷新、shutdown拒绝迟到计划。源模型发生修改也不能使用旧revision的副本。

借用候选只是当前状态核对，不是跨IO的写授权或atomic publication fence。下一个实现必须把Core检查与正式创建目标的短发布栅栏联合，目标只允许create-no-replace，保持原库不变；需要明确目录授权、事务恢复、失败／不确定核对、目标重新打开及新来源绑定，才可以接到产品另存界面。不得把内部合成工具的create_new写文件充当产品能力。

## 验证

五项Core新增回归覆盖计划不固定解密模型、跨host／锁定拒绝、编码前额度及实际owner归还、超限capacity、源刷新及Encoding期间lock／source revoke／shutdown立即撤销。Application启用本特性共50项；KDBX既有local-write回归另跑。常规Foundation现在包含这两组特性测试。

内部marker受限工具与`verify_copy_upgrade.py`使用官方未修改KeePass 2.61.1引擎生成真实认证4.0输入，三种KDF × 两种cipher × 四种凭据共24组。ForceVersion仅在自有harness调用官方内部属性，没有修改官方来源或篡改认证header；保存4.0时不包含4.1专属内容，比较以实际4.0源文件为准。

每组验证合格4.1输出／算法参数保持、Core正确和错误凭据、copy专用认证拒绝错误凭据、普通session保存／编辑拒绝、锁定撤销候选、KeePass完整字段／保护／有序历史／附件字节比较和独立再保存、KeePassXC语义／当前附件及原文件完整字节不变。字段／密码／XML仅在内部进程和捕获缓冲中比较，不写日志。独立引擎是官方headless构建，不冒充KeePass完整GUI。

没有新增产品目的文件写入、授权、保存中断矩阵或GUI升级验收。原库路径完全不传给新Core模块；内部工具只在新marker目录创建输出。尚不能把验收第3项或阶段A标记完成。具体日志、指纹和实际结果见`docs/macos-copy-upgrade-evidence.json`。
