# 登记日志与跨进程恢复合同

2026-11-02，F-04b 后端切片，未启用产品快速解锁。

Application 的 persistent prepare 接受稳定 source 身份、非秘密 credential version、可信熵与 journal port。使用现有 NativeRecoveryWorkspace 的稳定随机 source identity，不把当前进程 source handle/epoch 当持久身份。旧无 journal prepare 限于 test/dev-fixtures，不能成为产品绕过持久化的入口。

固定 152 字节记录：magic/version、phase、source32、record32、ownership nonce32、credential version64、SHA-256 完整性校验。记录不含密码、摘要、key-equivalent、session/token/epoch 或解密内容。SHA-256 是损坏检测，不是针对恶意同 UID 写入者的认证；credential version 只能是非秘密随机值/计数，禁止落盘任何预 KDF 秘密派生校验值。

流程已经接入既有 owned request，而不是独立序列化演示：

1. provider 可能创建记录前，必须先持久写入 Intent；写盘失败/未执行 publication 不会调用 provider。
2. 数据准备、回读和同步在 Core 门外；最后 sealed namespace publication 在原 source/session/generation/revision 门内执行。
3. Committed namespace 成功时，Core 同门把请求转为 Transferred；门外 durability 失败不颁发 receipt，同请求可核对重试，不能把已发布当作未发布或重复创建。
4. 证明 owned OS 记录已不存在后，Entry-owned Retired publication 精确退休日志；不依赖已销毁 host。退休落盘失败仍保留 process-owned 清理责任。
5. 冷加载先验证有界完整记录集合；Intent 只重建精确清理责任，Committed 只重建归属元数据，不导入旧会话权限、认证材料或 Enabled 状态。

默认和 local-write 各 16 组定向测试通过，覆盖前后置回执丢失、publication 未执行/失败、准备 IO 中取消、冷恢复、损坏和 foreign 不误删。最终 Foundation 结果及日志见 progress.md；真实文件后端及独立子进程退出验证见 [quick-unlock-journal-storage.md](quick-unlock-journal-storage.md)。

持久配置索引、同 source 唯一 Enabled 与凭据变化禁用已由 [配置归属切片](quick-unlock-configuration.md) 补有限验证。已提交 journal 行仍不能自动当成 Enabled；Native 产品私有 scope、真实系统 readback、C/FRB 接线、Flutter 任务流程及签名硬件验收尚未完成。F-04b 开放，正式应用未覆盖，固定 30/37 完成、7 项未完成。
