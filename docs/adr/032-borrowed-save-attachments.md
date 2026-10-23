# ADR 032：保存时借用附件池，输出 DTO 映射稀疏编号

日期：2026-10-22。状态：定向、完整 Foundation 和独立客户端重验通过；F2 总关卡未放行。

## 问题与决策

KDBX inner header 按附件位置编号，删除附件会使模型 ID 出现空洞。旧 to_xml 在这种情况下先 with_dense_attachment_ids 克隆整库、重写引用，又把附件池每个 Value<Vec<u8>> 克隆到待写列表；常驻模型／历史和大附件因此出现额外整份所有者。

为 opt-in limited save 增加内部 to_xml_borrowed_limited，原 save／to_xml 的 owned 合同保留。新路径按源 ID 排序小型 (id, &Value) 元数据列表，直接由源 Database 构造输出 DTO，再把 DTO 中当前条目和历史的 binary reference 映射成列表下标。组和历史递归处理；附件共享身份和保护标记保持，未知引用返回粗粒度 InvalidData，不能把未找到的旧 ID 当作新位置继续写。

源 Database 和附件池不做重编号，也不调用整库 clone。DTO 的字段／历史／图标等现有转换依然会分配；本改动只移除稀疏编号所需整库副本以及待写附件数据副本，不宣称 DTO 或解析峰值已全部付费。

返回的附件列表带显式 'db 借用生命周期，指向源模型实际 owned Value；KDBX4InnerHeader::dump 接受引用列表。Rust 类型系统保证列表不能活过 Database，Core 实际 encode 仍持有原模型 mutex／Arc 与常驻费用，lock／shutdown 只撤销结果权限，不使在途借用悬空。payload 完成后及时释放列表；其内容已进入受限 payload，后续加密／HMAC和候选复核不变。

旧 save 为保持原合同，在私有 dump 中仍持有 owned 附件并建立引用列表，payload 完成后释放 owner。这个额外 owner 只存在于旧 API，limited save 对应容器为空；产品默认 Native 仍无 writer／开发桥。

## 验证范围

新增一项综合 vendor 定向回归，总数12：合成池先有0..3，删除不再引用的0后保留1／2／3，分别覆盖历史专属、当前和共享附件。新旧序列化在相同 inner cipher 状态下逐字节一致，新列表的每个 Value 指针均为源池指针，保护状态／数据一致；源 ID、引用和容量费用不变。受限 XML 拒绝不改变源模型。实际 limited save／重开后当前／历史专属字节正确，共享引用仍对应同一池项，池数不增加；增加悬空引用则返回 InvalidData。

既有真实 Core 编辑／保存回归及正常有界 reader 的节点／结构复核继续执行。完整 Foundation、独立 KeePass／KeePassXC 编辑矩阵及实际候选 SIGKILL 的最终结果见 docs/f2-borrowed-attachment-evidence.json 和进度条目。本轮不以代码中少一个副本来替代最坏样本 RSS测量，没有重复实际 OS 沙盒验证，没有用户库或用户窗口操作。

## 仍待处理

DTO 字段／保护值／图标转换、元数据与头部子缓冲区、编码共享 scratch 准入和一次解析临时峰值仍需评估；不同 library image／进程不共享这些池。当前保存只在显式合成开发路径中启用，产品没有测试／示例／调试或真实覆盖入口，生产资格未放行。
