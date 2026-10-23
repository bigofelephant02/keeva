# ADR 031：借用密文直接封装 HMAC block stream

日期：2026-10-22。状态：定向、完整 Foundation 与独立客户端重验通过；F2 总关卡未放行。

## 决策与格式合同

受限保存路径不再为已加密 payload 构造完整 payload_hmac Vec，而调用内部 write_hmac_block_stream_to，借用已有密文，直接向调用方 staging writer 写入。分段只影响 write 调用大小，不改变文件块边界：非空输入仍为一个 data block 加一个 authenticated empty terminator，空输入仅为 index0 的终止块，与原 writer 完全相同。

每个块仍使用现有 get_hmac_block_key 和 calculate_hmac；HMAC 依次吸收相同 index／u32 length／ciphertext，字段按小端编码，32字节 tag／4字节长度保持原顺序。密码学实现、KDF、外层 cipher 均未改动。固定数组承载 framing 元数据，密文切片每次最多64 KiB写入，封装函数不分配随输入大小增长的 Vec。u32 长度转换检查在写入本块前完成；当前 adapter 的32 MiB compressed 限制远低于该表示上限。

旧 save 的 Vec framing 继续保留作为旧 API 路径及差异参考，只有 opt-in limited save 使用直接 writer。writer.write_all 处理短写和 Interrupted，WriteZero 与其他错误立即向上传递；终止块写入失败也不能返回成功。dest 仍可能留下前缀，只能是 staging，Core 必须完整 encode及有界 reader 重开后才交付 SavePlan。

分段写入后，外层 EncryptedBuffer 改为有上限的摊销扩容：增长目标 clamp 到4096..32 MiB，try_reserve_exact 后核对 capacity，避免默认 Vec 倍增越界，也避免每64 KiB都按精确最终长度重新分配并复制全部旧密文。既有 SavePlan 的编码前32 MiB预留覆盖整个候选容量，完成后按实际 capacity 收缩；最后一个所有者释放前不归还额度。

## 验证范围

两项新增 vendor 定向测试使总数为11：

- 空输入、1／15／16字节、64 KiB前／等于／后和2 MiB以上的输入，与独立保留的旧 framing 逐字节一致，再由现有 HMAC reader 认证还原。另用不保留输出的4 MiB sink 确认总写入N+72、每次写入不超过64 KiB。
- 7字节短写和一次 Interrupted 可完成相同输出；在 data tag／length／payload／64 KiB边界／terminal tag／terminal length的多个位置注入 PermissionDenied，返回原错误且前缀完全相同；零写返回 WriteZero，不循环或误报成功。

外层32 MiB容量边界回归继续通过。完整 Foundation、24组独立客户端编辑重开及32点实际候选进程恢复的最终结果记录在 docs/f2-streamed-hmac-evidence.json 和对应进度条目。未操作用户窗口或用户密码库，未添加产品测试／调试或真实覆盖入口，ABI保持产品v5／独立开发桥v2。

## 仍待处理

这移除的是 limited save 的整份 HMAC 封装副本，不意味着密文输入本身、全体编码阶段或进程 RSS 已为常量。DTO／保护值转换、稀疏附件ID整库重排、附件缓冲区副本、头部子缓冲区及解析临时峰值仍需减少并纳入 scratch 准入；最坏样本／设备性能与完整 F2 生产资格未完成。ADR030 的大历史 XML 拒绝样本在 HMAC 阶段之前结束，不能用它的旧 RSS数据宣称本改动降低了峰值，本轮未作该性能结论。
