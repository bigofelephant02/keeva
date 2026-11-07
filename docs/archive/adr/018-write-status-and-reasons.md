# ADR 018：写回状态与可显示的只读原因

日期：2026-10-21。状态：接受只读原因查询和显示；不批准产品保存。

## 状态归属与错误合同

Domain 定义稳定的 ReadOnlyReason 枚举与 WriteStatus。Application 在同一 host mutex 下验证 session handle/epoch/unlocked，并组合三类条件：全局 writer 放行、codec 格式限制、StorageProvider/写权限。格式检查不授予文件权限，只读源不能靠 UI 状态升级为写入源。当前所有有效查询明确 can_save=false；正常格式仍返回 format_not_fully_validated 和 writer_unavailable，避免把已实现的部分检查误当作完整写回资格。

原因码仅是粗粒度 enum，不包含 XML 元素名、字典键、路径、字段、密钥或底层错误。当前码为 writer_unavailable、format_not_fully_validated、unmodeled_data、ambiguous_keys、unresolved_references、no_storage_source、read_only_source、write_permission_required。默认直接字节会话没有存储源；已注册外部源目前只有读取能力与 read grant。读查询不变更 journal 或业务状态。

已关闭/外来/撤销句柄返回 InvalidHandle；旧 epoch 返回 StaleEpoch，当前锁定 epoch 返回 Locked。status 自带 epoch/revision，消费者必须像投影一样拒绝晚到结果。状态不是永久授权证明，未来 grant/编辑/保存状态变化后必须重新查询，不能缓存为业务事实。

## 同次认证收集格式限制

codec 在 authenticated bounded payload callback 中收集结构、字典和引用检查产生的首个粗粒度限制；未知数据仍可只读解锁。外层 comment 的保真限制在认证成功后合并。无论已实现的检查是否通过，都保留 format_not_fully_validated，完整标量、保护属性、header/inner-header 等准入尚待验证。

固定 vendor 的 opt-in Kdbx4ReadLimits 回调从函数指针改为带 Rust lifetime 的同步借用 Fn，允许 adapter 使用本次调用局部 Cell 收集枚举，无全局/thread-local 暂存，也无需再次 KDF/解密。第三方 parser 不持有 callback；原上游 parse API/密码学算法不变。完整补丁从 SHA 校验的原 crate archive 重新生成，原始 UPSTREAM.json 指纹不变，verify_vendor 反向恢复通过。此回调不跨 C/Swift ABI，也不保存 payload。

## ABI v5 和界面

保留全部 v1–v4 函数和错误码，新增 kl_session_write_status，caller-owned JSON <=2 KiB：epoch/revision/can_save/read_only_reasons。沿用查询尺寸探测、短缓冲区不写部分输出、失败长度归零合同。C header、Swift 静态/动态 harness、Native 错误/生命周期测试和桌面版本握手同步维护。

Swift 只转发有限 JSON；Dart 按固定表翻译 enum，未知码显示通用限制。解锁结果和对应 status 均通过 operation generation 校验后才更新视图；锁定清空 token、投影与原因。界面只显示“为何无法保存”，没有写入动作或自动请求写权限。这里仍为临时 MethodChannel Foundation 接线，不宣称 FRB、多 Engine 或完整 F4。

## 验证与余项

- Core 验证正常/源绑定原因、外来 host、锁定旧 epoch/当前锁定 epoch、source revoke、shutdown，以及查询不产生变更。
- 正向 KeePass 24 个算法/凭据样本均只得到预期基本限制；17 个负向样本中仍可读的样本得到 unmodeled_data/ambiguous_keys/unresolved_references，身份异常仍模型前拒绝。保真和源不变检查继续通过。
- Swift 静态/动态真实 C header 验证 JSON 形状、基础原因、失败输出和锁定生命周期；Flutter 离线测试覆盖迟到 unlock/status 均不能在锁定后触发分页或重建视图。
- 独立 bundle/container 的真实 macOS Flutter 集成验证原因披露与锁定清理；使用已注册测试键盘，不操作用户现有窗口、不替换原 app binary。普通 Foundation 和 vendor 验证继续通过。

完整命令/哈希见 docs/f2-write-status-evidence.json。生产格式资格、独立写授权、授权目录事务、dirty/恢复和资源预算继续推进；本 ADR 没有新增产品覆盖写入路径，不代表安全保存目标完成。
