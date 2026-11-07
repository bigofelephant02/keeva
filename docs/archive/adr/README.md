# 架构决策记录

001 已记录首切片的分层与 Native ABI 决策，其余条目待决策。推荐默认值见独立架构评审。通过对应 PoC 后建立正式 ADR，记录背景、候选、证据、决策、后果与重新评估条件。

| 编号 | 主题 |
|---|---|
| [001](001-core-and-native-entrypoints.md) | 独立 Rust Core 与 FRB / Native ABI 双入口 |
| 002 | 构建后端、工具链与依赖版本锁定 |
| 003 | Flutter UI 状态管理与生命周期 |
| 004 | 多窗口、CoreHost 与扩展独立会话 |
| 005 | 锁定、秘密生命周期与快速解锁撤销 |
| 006 | ABI、句柄与事件协议 |
| [007](007-storage-transactions-and-recovery.md) | StorageProvider 能力、合成事务/恢复；真实文件授权与协调待续 |
| [008](008-resource-preflight.md) | KDBX 头部/KDF/有界解压/XML；异步执行、取消与常驻模型预算待续 |
| [009](009-kdbx-read-and-write-policy.md) | KDBX 4.0/4.1 只读与 3.1 拒绝策略；覆盖写入保真验收待续 |
| 010 | 原生平台能力、系统版本与扩展权限 |
| [011](011-composite-credentials-and-keyfiles.md) | 借用组合凭据、keyfile 格式/摘要校验与 Native ABI v2 |
| [012](012-write-admission-and-independent-preservation.md) | 独立保真比较、force-once 修复与未知结构开发写入准入 |
| [013](013-apple-read-file-capabilities.md) | Apple 原生只读能力、实际沙盒 bookmark 与协调/撤销 |
| [014](014-read-source-binding.md) | Rust 只读 StorageProvider、ABI v3、Native 授权撤销接线 |
| [015](015-bounded-host-events.md) | 有界 host 事件、原子生命周期快照与 ABI v4 恢复协议 |
| [016](016-macos-foundation-app.md) | 可运行 macOS Foundation 窗口与临时 Native ABI 传输 |
| [017](017-pre-model-write-admission.md) | 模型构造前的字典/引用写入准入与读取身份防护 |
| [018](018-write-status-and-reasons.md) | Rust 写回状态、粗粒度只读原因、ABI v5 与界面显示 |
| [019](019-directory-write-authority.md) | 独立目录写授权、FD lease、发布栅栏与实际沙盒冷启动验证 |
| [020](020-borrowed-directory-transactions.md) | 共享合成事务引擎、借用目录 FD 适配器与 32 点进程恢复 |
| [021](021-native-transaction-publication-bridge.md) | Native 写授权到 Rust 发布的独立开发桥、撤销/不确定恢复与产品隔离 |
| [022](022-core-save-lifecycle.md) | Core attempted identity/dirty/save/recovery 与非阻塞生命周期，跨层接线继续推进 |
| [023](023-synthetic-edit-and-core-native-save.md) | 真实合成编辑、按时间追加历史、开发 ABI v2 与 Core／Native 联合保存／恢复 |
| [024](024-unlock-work-admission.md) | 每 CoreHost 四个实际解锁名额、共享入口与会话预留，撤销不提前归还 |
| [025](025-shared-unlock-budget-and-sandbox-save.md) | 同一库映像共享解锁名额与真实沙盒合成保存／冷启动恢复 |
| [026](026-shared-source-ciphertext-budget.md) | 共享源缓存／待发布密文字节预算，按真实缓冲区及 provider 生命周期归还 |
| [027](027-budgeted-source-snapshot-views.md) | 解锁共享不可变有预算快照，旧视图生命周期和刷新／撤销隔离 |
| [028](028-retained-model-charges-and-candidate-bounds.md) | 常驻模型／历史额度、编辑前预留与保存候选有界重开保护 |
| [029](029-save-plan-owned-ciphertext-budget.md) | 保存计划按真实密文所有权计费，撤销及提交不提前归还额度 |
| [030](030-bounded-save-serialization-stages.md) | 保存 XML／未压缩载荷／压缩输出的过程内限制和失败保留 |
| [031](031-streamed-hmac-framing.md) | 借用密文直接封装 HMAC，消除完整副本，短写／错误传播 |
| [032](032-borrowed-save-attachments.md) | 保存借用附件池，稀疏编号只映射输出 DTO，消除模型／附件副本 |
| [033](033-prospective-xml-conversion-budget.md) | DTO转换前容量费用／共享准入，实际工作退出才归还 |
| [034](034-authenticated-parse-admission.md) | 认证后解析前容量费用，共享准入与真实工作生命周期 |
| [035](035-kdf-and-codec-work-budget.md) | KDF／codec工作前预留、阶段交接与七类release资源实测 |
| [036](036-observed-native-permission-revocation.md) | Native 已观察权限拒绝后的同步撤销、Core 缓存失效与保留修改重新授权 |
| [037](037-storage-io-permission-observation.md) | FD实际IO权限拒绝独立观察、开发ABI3通知锁合同及不确定结果保留 |
| [038](038-macos-trial-and-selected-entry-queries.md) | 个人完整试用范围、正式条目字段／全库搜索ABI6及原生复制／界面生命周期 |
| [039](039-complete-macos-product-and-session-save.md) | 完整Mac交付门槛、独立会话密钥编码、无凭据prepare及24组独立保存保真 |
| [040](040-staged-field-edits-and-model-publication.md) | 标准字段修改与加密候选共同发布、保护策略、旧模型查询失效与失败保留 |
| [041](041-authorized-file-directory-storage.md) | 正式单文件授权目录适配器、目录级事务锁与绑定文件名的恢复记录 |
| [042](042-durable-encrypted-edit-recovery.md) | 接受修改前持久加密草稿、新凭据恢复、精确候选保存及生命周期撤销 |
| [043](043-formal-native-local-write-extension.md) | 正式Native本地扩展ABI1、Swift授权／恢复／保存接线与panic输出保护 |
| [044](044-app-private-recovery-workspace.md) | 应用私有恢复目录、持久随机来源与书签位置记录、实际沙盒冷启动恢复保存 |
| [045](045-explicit-encrypted-draft-retirement.md) | 确切草稿放弃、加密归档、陈旧确认拒绝及四点真实SIGKILL／实际沙盒 |
| [046](046-macos-field-editor-save-and-close.md) | 主应用4.1字段编辑保存、恢复与关闭选择、原生快捷键与源／session传输校验 |
| [047](047-explicit-four-zero-copy-preparation.md) | 显式4.0副本转换、只读升级会话、候选额度／生命周期撤销与24组独立保真 |
| [048](048-create-only-upgrade-publication.md) | 副本create-only事务、Core／平台联合栅栏、失败保留与原target明确核对 |
| [049](049-native-copy-extension-and-swift-capabilities.md) | 可选副本ABI1、生产Swift能力／重授权、四凭据继续编辑保存与独立24组保真 |
| [050](050-group-projections-and-recoverable-creation.md) | 4.1分组分页、可恢复建组／建条目／改名与产品表单 |

| [055](055-entry-history-view-and-restoration.md) | 按需历史查看、revision绑定完整恢复与新增历史／加密草稿 |
| [056](056-bounded-recent-vaults.md) | 十项私有最近记录、原书签重开、清除不删草稿与正常解锁 |
| [057](057-group-path-search-and-keyboard-focus.md) | 有预算全库分组路径搜索、回收站排除与⌘F搜索聚焦 |
| [058](058-attachments-and-scoped-plaintext-export.md) | 附件增删／完整历史、精确revision及联合撤销的新文件导出 |
| [059](059-recoverable-credential-changes.md) | 可恢复主密码／密钥文件变更、最新凭据恢复及文件选择防锁库 |

| [066](066-branding-and-mac-document-window.md) | 自有图标、欢迎标记、Mac文档窗口与部分实际GUI验证 |

| [067](067-private-recovery-readonly-fallback.md) | 私有恢复元数据不可用时明确选择文件只读降级与实际权限故障验证 |

| [068](068-detached-private-recovery-copy.md) | 无原文件source的重新认证恢复副本、空host撤销与独立120快照验证 |

| [069](069-recovery-browser-and-detached-product-flow.md) | 保留修改列表、无原文件产品恢复与独立实际沙盒完整流程 |

| [070](070-scoped-editor-clipboard-and-input-hints.md) | 统一编辑复制保护／输入配置；实际GUI及安全键盘输入仍待完成 |

| [071](071-clipboard-common-runloop-expiration.md) | 嵌套事件循环到期清理、弱owner生命周期及实际复制验证进展 |

| [087](087-native-secure-password-input.md) | 原生安全密码输入、上下文撤销与实际辅助功能隐私验证 |

| [088](088-lock-shortcut-before-text-editor.md) | 显示密码编辑器中原生优先处理锁定快捷键 |

| [089](089-secure-input-authentication-and-package.md) | 原生安全输入认证组合与最终Release镜像实际验证 |

| [090](090-independent-password-visibility-action.md) | 显隐按钮独立于活动输入代理，原生辅助重验待续 |

| [091](091-password-action-semantics-boundary.md) | 显隐动作独立语义边界与实际AX重验 |

| [092](092-reload-after-external-file-replacement.md) | 外部原子替换后重新取得只读授权并完成冲突重载 |

| [093](093-secure-input-focus-ownership.md) | 确认密码框焦点抢占、重挂与插入位置保留 |

| [094](094-credential-gui-preservation-and-focus-release.md) | 主密码修改实际保存保真与最终输入修复包 |
