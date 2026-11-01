> 2026-11-02 接续：持久登记日志、真实macOS文件适配及强制owner系统协议已补有限验证，见 [持久日志](quick-unlock-durable-journal.md)、[文件后端](quick-unlock-journal-storage.md)、[系统所有权](quick-unlock-keychain-ownership.md)。下文是原切片证据；旧“无跨进程日志”及“裸delete”缺口已由新切片替代，持久配置owner/改密撤销、C/FRB与真实Keychain仍未完成。

# 快速解锁：Rust 认证材料与来源

2026-11-02，F-04b 的认证适配基础，尚未接产品。

## 已实现的接口

Application 定义与具体 KDBX 库无关的 `AuthenticationOrigin`、`QuickUnlockMaterial`，给 `VaultDocument` 增加默认无能力的来源查询和 one-shot 材料转移，给 `VaultCodec` 增加默认拒绝的密码摘要解锁。没有 C/FRB/Flutter 接口，现有产品解锁继续使用原路径；调用新增能力前仍须实现平台授权及 Core 生命周期门禁。

KDBX 适配器在 password-only 主密码成功认证后，才把独立 `Zeroizing<[u8; 32]>` owner 附到文档。owner 不实现 Debug/Clone/serde，只能同步借用材料；不能记录或作为普通 DTO 返回。这是密码因子 SHA-256 摘要，属于密钥等价材料，不是可公开的校验值，也不是密码字符串、keyfile 或已经变换的 KDF 结果。组合/keyfile 认证不产该单因子登记能力。

摘要认证经原 KDF、认证解密、资源预算、解析和格式检查执行；成功来源标为 QuickUnlock，不再产出可登记材料，避免快速认证自我登记。编辑与凭据修改产生的新文档不复制旧登记材料、也不假称重新完成主密码认证；后续 Core 要在来源与会话约束下持有 owner 或要求重新主密码认证，不能靠普通复制秘密补回材料。

材料与原 session_key 分离。只读主密码/摘要解锁都不设置 session_key，不取得 supports_recovery_save 资格。可编辑摘要解锁仍要求原 4.1 格式与既有只读限制检查，再独立建立编码 key；平台写授权仍走原规则。创建、普通编辑、改密和结构逆事务的模型构造显式清除登记来源/材料，没有升级只读权限。

## 验证边界

默认特性认证测试 1 项通过；local-write 3 项通过，覆盖空/非空合成密码、错误摘要/长度、one-shot 提取、只读权限、4.1 快速认证再编码/主密码重解密，以及普通/快速会话改密后旧摘要拒绝、stage 不继承登记来源。

首轮第三项试图让现有 writer 生成 4.0 fixture，writer 正确返回 UnsupportedVersion；修正为仅改版本头检查 Editable 入口提前 UnsupportedFormat。此头已失效认证，**不是实际 4.0 快速解锁证据**。后续三 KDF/两 cipher 的新摘要 4.1 独立客户端矩阵已由 [quick-unlock-interop.md](quick-unlock-interop.md) 补齐，真实 4.0 及系统验收仍缺；正常密码矩阵不能冒充新路径证据。低成本 KDF 只在显式合成 fixture 中，产品仍读取文件真实 KDF 参数。

完整 Foundation 最终结果见 progress.md，原始日志见 evidence/quick-unlock-authentication-2026-11-02/。未改 Native ABI、产品 UI、Swift、签名或安装应用；真实钥匙串/生物识别尚未接入。

## 下一步必须接入

Core-owned 登记请求及内进程撤销/清理责任已由 [quick-unlock-enrollment.md](quick-unlock-enrollment.md) 有限验证，绑定准确 source、host generation、source/session epoch、所见 revision 和文档实例；持久稳定库身份/credential generation、跨进程日志及完整配置 owner 仍缺。系统存储成功后还需实际交互读取和验证，不能把合成 provider 的 Verified 当成系统配置证明；材料不得经过 Dart/FRB 普通序列化。

随后接 Native 与 typed Flutter 的明确开启/禁用、快速失败回主密码，以及受正确 profile 授权签名的合成库开启、冷开、取消、锁定中断、改密、撤销、更新身份及辅助功能验收。复用 [系统 provider](quick-unlock-provider.md)，不在 Swift 再造登记业务状态。F-04b 保持开放；固定 30/37 完成、7 项未完成。
