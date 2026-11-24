# 普通另存与文件切换的类型化合同

> **历史记录。** 本文保留旧流程或旧版本的证据，不作为当前产品范围、开发任务或验收依据。现行范围见 [V1 规格](../../specification/Keelune_V1_SPEC.md#v1-明确不做)。

A-05 普通会话副本迁移切片。V1 总关卡仍未完成，顶层任务固定30/37完成、7项未完成；具体构建、GUI和安装结论以最新 progress/证据为准。

## 职责与流程

- Flutter 在系统面板前读取同一 Rust HostRegistry 的 revision；prepare/confirm/run/finish 全部固定该版本及原 session/epoch，不在重试时升级内容。
- Swift 只选择目标文件/文件夹、持有平台授权和 opaque owner、准备已保存文件的读取书签与私有目录能力、隐藏界面/清理剪贴板，以及执行明确的文件切换。
- Rust `prepare_session_copy` / `confirm_session_copy` / `run_session_copy` / `finish_session_copy` / `cancel_session_copy` 复用现有 `SaveAsPlan`、事务与 `SaveAsContext.finished`，不新增副本业务状态机。
- 手动备份和普通副本共享输出执行内核，但 purpose 严格隔离；普通 Created 不等于 finish，也不会自动关闭原会话。恢复来源的 plan 不可调用这些入口。
- 原生能力持有未确认 plan；prepare DTO 或 adopt/confirm ACK 丢失时，精确清理当前请求。确认后 scope 更换不取消 plan，显式 cancel/平台 owner 关闭负责释放。
- 目标创建为 create-only，不覆盖已有文件；不确定结果只能显式重授权核对同目录身份和原文件名。ReadyToCreate 仅表示核对后缺失，必须另一次明确点击才创建。

## 收尾与恢复记录

- 主ABI17，FRB协议2，OutputScopePort1，新增RecoveryMutationScopePort1。后者只借私有恢复目录，绑定 exact host/request；不要求原文件 writer，不复用承诺只读的 RecoveryReadScope。
- 新 owned provider 同线程、恰一次、完整同步租期，禁止保留 action/context 或注册表回入。注销、替换、请求关闭、锁定、host/source变更和shutdown撤销；全局注册表锁外release。
- 完成前准备目标读取书签；随后 Flutter/Native 隐藏旧内容、撤销输入/剪贴板展示，再请求 Rust finish。取消或锁定不删除已生成副本。
- 首次 finish 关闭精确旧会话并缓存原恢复证明；重试不再要求旧会话仍存在。Rust只归档证明所指的 accepted draft，第一次匹配的fingerprint固定，后来或不同的恢复记录保留；恢复目录身份也在首次使用时固定。
- Core完成标记与host generation/source epoch门禁允许同请求幂等收尾；显式cancel、新会话、源刷新、在途解锁、恢复退休票据、锁定和shutdown拒绝后续发布。Core锁仅包围短namespace操作，读取和hash不在锁内进行。
- 归档或外层租期失败返回不确定结果，保留已写副本与请求，不能重新create。Flutter允许显式“检查保存结果”继续finish，或在已确认目标书签后显式“打开已保存副本”；错误/丢失finish回执不会自动切换。直接打开保留原恢复记录，原文件不覆盖。

## 删除与剩余边界

Swift普通saveAs业务入口和面板后revision采样删除，普通检查/收尾不再走旧MethodChannel业务路由。旧普通C prepare包装只存在于内部兼容harness，不编入用户应用。

私有恢复副本的prepareRecoveryCopy/saveRecoveryCopy及其checkRecoveryCopy/openSavedRecoveryCopy/cancelRecoveryCopy仍待迁移，明确以恢复用途命名；不能据本切片宣称全部Swift业务已经移除。创建、恢复记录列表/放弃与导入边界也仍归A-05。

## 验证范围

Rust实际合成KDBX测试覆盖双方purpose隔离、版本/owner/session身份、prepare丢失/外层失败、显式重授权与缺失重试；finish覆盖Clean/Dirty、精确归档与原cipher不变、重复完成、错误/更新记录、替换恢复目录、异常回调和撤销。Core另测真实unlock permit及恢复退休票据竞争。

Flutter协议测试覆盖28个回执/能力/生命周期场景；真实UI测试断言缺失不会自动创建、取消检查不写盘，既有设置副本意图及锁后迟到回归保留。全量与最终定向结果见progress；Widget与构建不替代GUI或独立客户端验收。

## 已验收的限定结果

最终Native161、Foundation66（240.699s）、strictClippy通过；Flutter938全量、最后269定向/analyze通过。Release63曾因输出scope注销误撤已交接grant导致副本激活失败，未安装；64明确转移目录grant后重跑全部9项GUI与四凭据真实平台回归。正常与重试两副本均立即解锁、冷启动解锁成功，原cipher不变、输出0600、权限已恢复；4份独立完整Canonical/重存/XC附件历史与参数比较通过。证据见evidence/typed-session-copy-2026-11-01/。正式安装状态以current-application-installation.json及最新progress为准。

实际GUI使用Clean rich源；Dirty精确归档与并发/异常回调由真实加密Rust测试及独立兼容harness覆盖，不宣称所有GUI组合均已验收。私有workspace不可用时仍采用原先阻断收尾策略，已生成副本可通过普通打开流程使用；完整只读降级体验归剩余关卡。

2026-11-01 B-06ay补充：首次create结果不明先借原request/scope自动核对一次，Created才继续完成，ReadyToCreate仍需明确重试；核对失败再要求必要的权限恢复。Rust支持成功回执丢失后的同目标完整重验，并拒绝处理foreign create/replace事务，见owned-copy-reconciliation.md及output-auto-reconciliation.md。
