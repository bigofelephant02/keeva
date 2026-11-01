> 2026-11-02 接续：持久登记日志、真实macOS文件适配及强制owner系统协议已补有限验证，见 [持久日志](quick-unlock-durable-journal.md)、[文件后端](quick-unlock-journal-storage.md)、[系统所有权](quick-unlock-keychain-ownership.md)。下文是原切片证据；旧“无跨进程日志”及“裸delete”缺口已由新切片替代，持久配置owner/改密撤销、C/FRB与真实Keychain仍未完成。

# 快速解锁登记的 Core 所有权与撤销

2026-11-02，F-04b 的 Rust Application 合同。尚未接 Native、Flutter 或真实系统 provider，不发布“已配置”产品状态。

## 请求与记录

Core 只从成功主密码认证文档提取一次性材料，登记请求绑定 host generation、source/source epoch、session token/epoch、所见 revision 和文档实例。默认无能力、其他/快速认证、跨来源/host/旧版本请求均拒绝。准备请求可按同一 binding 幂等找回，避免准备回执丢失后再次提取材料。

记录定位符由既有可信熵端口生成 32 随机字节，拒绝全零和有界碰撞；不使用重启后复用的进程计数作为持久账号。provider 调用前预留全局最多 64 个 record 所有权，防止失败债务无界积累。材料不作为 DTO/字符串/Vec 返回，可信 Rust provider 只同步借用。

## 存储和交接

provider 固定到同一 request/record，返回 typed NotStored、Cancelled、Verified、Uncertain 或 Foreign。Verified 的合同是 add-only 或同一既有记录的受保护读取验证，必须比较材料，不能由 UI bool 决定。结果不明时在同一 record 上协调，不能切 provider 或创建第二条记录绕过。

只有验证成功且生命周期再次匹配时，finish 才交出 opaque verified receipt；回执丢失可取回同一 receipt。首次交接仍校验当前生命周期，已经完成的交接可在随后锁定/shutdown 后领取原回执，不重新启用能力。普通锁定不会误删已交接记录；后续配置 owner 必须负责凭据变化/禁用/持久配置的撤销，不能把本请求 ledger 冒充完整配置管理。

## 撤销与清理

锁定、关闭、来源撤销/刷新、revision/文档变化或取消撤销未交接请求。不持 host mutex 跨 provider/系统回调。存储在途时先撤销资格，等待原回调返回后再清理，避免先删后被迟到写入重新创建。

清理仅针对有本请求创建/所有权证据的记录，定位符相同不足以删除。首次 Foreign 绝不删除或领取；先前 Uncertain 的责任也不能被后续 Foreign 抹除。清理结果不明/发现 foreign 都保留 CleanupRequired，不能假装 Removed。失败债务有 process-owned anchor，在 host shutdown/销毁后仍能精确重试；已交接 receipt 由原 owner 显式退休，不做全局猜删。

## 验证与未完成边界

11 组默认/可写定向测试通过，含同请求幂等、错误来源/认证/tuple、七种撤销、在途 cancel/lock/shutdown、未知结果同记录重试、finish 回执丢失、foreign host、坏熵不消费材料、host 销毁后失败债务及两种 foreign 不误删。完整 Foundation 最终结果见 progress.md。

没有跨进程崩溃清理日志；也未实现稳定库身份/credential generation 的持久配置索引、Native C provider 桥接、真实受保护 readback、冷开快速认证、Flutter 开启/失败回主密码、签名 profile 或硬件验收。现有薄 Swift KeyStore 的裸 delete 只能在 Rust 验明所有权后调用，不能直接把记录相同当成本合同的删除证据。上述均须在产品启用前完成，不能用合成 provider 的 Verified 证明真实系统安全。

显式 cancel 会释放当前 one-shot 材料，后续重新登记需再次主密码认证；产品接入需按用户任务处理重试，不暴露请求/清理债务等内部状态。F-04b 继续开放，正式应用未覆盖；固定 30/37 完成、7 项未完成。
