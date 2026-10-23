# ADR 030：序列化 XML／载荷／压缩输出的过程内上限

日期：2026-10-22。状态：过程内限制、Core 失败保留、完整回归及独立客户端重验通过；DTO／解析临时峰值与 F2 生产资格仍待验收。

## 决策

在固定 codec 内新增 opt-in Kdbx4SaveLimits 与 Database::save_kdbx4_limited，只约束 XML、完整未压缩载荷和压缩输出三个阶段。普通 save API 不增加这些上限，密码学／KDF／文件格式算法不变；新的低成本 KDF 仅出现在内部合成测试。Domain/Application 不接触第三方类型。

内部 LimitedBuffer 同时实现字节与 fmt writer，在追加前检查剩余长度，在分配前把增长目标截到阶段上限，使用 try_reserve_exact 并核对实际 capacity。允许有上限的几何扩容，避免每个 XML 字符都重新分配；拒绝时保留已写前缀，绝不截断并当作成功。分配失败也作为 ResourceLimit；fmt 的错误经 limit_hit 转回粗粒度错误，不泄露序列化内容。

合成编辑 adapter 采用正常 reader 相同的 24 MiB XML／32 MiB payload，以及 32 MiB compressed 上限。quick_xml 直接向 fmt writer 序列化，不再先建立完整 String 再复制 Vec；转义／保护值 base64 计入最终 XML 长度。XML DTO 仍先构造，不宣称这部分已按 scratch 额度预先支付。

内层头部／附件／XML 一起写入 32 MiB payload sink。原 XML 和临时附件 owner 在该阶段结束立即释放；压缩完成释放 payload，外层加密完成释放 compressed。无压缩路径也经限制后复制；gzip 直接写受限 sink，finish 的尾部／CRC 同样不能越限，不采用完整压缩后才检查长度的做法。

文件头可能在失败前已写给 destination，新 API 明确要求 staging writer。Core 的实际调用目标是内存候选，任何 ResourceLimit 不交付 SavePlan、不触发存储提交、不重置 dirty/revision。产品仍然只读，没有真实用户文件覆盖入口。

## 继续保留的约束和缺口

- 原有正常 reader 认证／解析及结构写入准入复核仍在候选交付前执行。阶段字节限制不能替代节点／深度／字段文本／结构限制。
- 外层 cipher／HMAC 实现未改变，其输入现在有明确阶段上限；尚未移除完整 HMAC 中间 Vec，也未将这些临时 owner 统一纳入共享 scratch 字节池。头部子缓冲区、DTO／保护字段转换、稀疏附件 ID 的整库重排副本以及一次解析峰值仍要处理。
- 模型池、源密文池、SavePlan 池独立；三个阶段长度／capacity 限制不构成全进程 RSS 或跨 image／进程预算。不能用并发门、构建或单元测试宣称设备资源资格完成。

## 实际验证

1. 新 vendor 三项定向回归：sink 精确容量与 UTF-8／零预算／失败前缀；无压缩复制和不可压缩合成输入的 gzip 成功／精确边界／尾部不足；XML 转义与 byte-for-byte 旧序列化比较、附件 payload 及 compressed 超限、成功重开、旧 API 仍可保存。共九项定向 vendor 测试通过，不代表全部上游测试。
2. 新真实 Core 回归：512 KiB 普通合成字段经 48 次标题修改积累历史，超过 24 MiB XML 上限。save_prepare 返回 ResourceLimit，保持 Dirty／revision48／attemptNone，随后还能成功编辑到 revision49。此前节点增长的独立候选重开回归继续通过。
3. 完整 Foundation：默认 Rust 75（Application43／KDBX31／Native1），开发 KDBX36、存储18、vendor9、独立桥2；fmt／Clippy／release、上游可逆指纹、默认依赖／产物符号隔离、32 点 SIGKILL、Swift 静态／动态 ABI v5 与 36 点 Core／Native 联合取消恢复全部通过。日志 target/f2-bounded-encode-foundation.log，证据 docs/f2-bounded-encode-evidence.json。
4. 修改编码链路后，24 组合成编辑重新通过官方 KeePass 2.61.1 headless 与 KeePassXC 2.7.12 比较／再保存／Core 重开，实际编辑候选另通过 32 点进程中断恢复。证据 docs/f2-bounded-encode-edited-preservation-evidence.json。本轮未重跑实际 OS 沙盒，不扩大旧平台证据范围。
5. 上述大历史拒绝场景在已构建的 release 单元测试可执行文件运行三次，编译排除，/usr/bin/time -l 记录 RSS 167526400／168493056／168574976 bytes，wall 0.53／0.15／0.07 秒（0.01 秒输出精度）。包括建库／Core 解锁／48 次编辑／拒绝／再编辑的完整合成工作负载与测试框架；AES10 是显式合成设置，不能外推到最大 KDF、并发／最大模型输入或目标设备预算。约 161 MiB 峰值也说明仍需削减和预先支付临时分配，并非资源总关卡已通过。

完整 patch 继续从 checksum 已验证的原始 archive 重建，反向应用还原 UPSTREAM.json 每一指纹，新增 resource_charge.rs 的删除检查仍有效。没有用户密码库或用户窗口操作，没有产品测试／示例／调试入口。
