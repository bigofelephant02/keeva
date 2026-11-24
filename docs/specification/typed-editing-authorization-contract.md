# 编辑授权与重新授权的类型化边界

现行开发规则见 [Trellis 会话生命周期](../../.trellis/spec/vault_application/backend/session-lifecycle.md)。下文保留当时的实现与验收记录。

A-05at，依据 V1 规格 §3、§13 与既定 Flutter / Rust / macOS 平台边界。系统面板只选择密码库所在目录；Rust 决定是否绑定 writer、核对旧权限、恢复保存资格。Flutter 负责发起交互、保留草稿和展示结果。

## 实现与删除

删除 Runner 的旧 `authorizeEditing` MethodChannel 分支及 Swift 多步 revoke/reconcile/reauthorize/bind 业务函数。九处 Flutter 调用统一进入类型化适配器；Native 只选择目录、保存书签、借双目录能力、安装撤权观察者和接纳精确结果。主 C ABI 保持15，复用 RestoreScopePort1，并同步 header 生命周期说明。

Rust 的 authorize / confirm / abandon 三个类型化操作使用同一 HostRegistry。授权冻结面板前所见 revision、精确 source/session/epoch 与旧 writer/authority；不是读取最新 revision 后偷偷升级用户请求。Core witness 还核对 generation、source epoch 与 binding。reconcile 自己造成的源代次转换必须由同一次 Core 锁内的回执证明，不能放行其它并发转换。Core 只在最终命名空间操作时持生命周期锁，不在锁内做文件读取、哈希或协调。

未确认结果由 registration 持有，注销、取消、锁定、换源或丢失 DTO 都会精确撤销；observer 成功安装后才 confirm。确认 ACK 丢失时 Flutter 使用已知完整 DTO 精确 abandon，不猜测 writer。复用 writer 仅撤销自己的 authority，保留已接受候选和保存尝试；首次 writer 只在符合安全条件时解绑。Swift 新 wrapper 与旧 wrapper 共用原 LocalHandle；首次 observer 接纳期间为 provisional owner，最后接纳才 claim，旧 cookie 迟到撤权不能伤害新 authority。

生产 LocalWriteBinding 不再定义旧 reconcile/reauthorized。历史 C ABI 的故障恢复验证仍在 foundation/harness/legacy_editing_authorization.swift 调用对应 C 合同，不编译进入 Runner；本项没有声称全部历史 harness 或其它 Swift 业务均已删除。其他功能以现行 [V1 范围](Keelune_V1_SPEC.md) 与 [架构边界](architecture-boundaries.md) 为准。

## 保存失败后的交互修复

Release59 的真实故障复查发现：目录写入拒绝会撤销 Core authority 与旧 save registration，但当前库设置弹窗缓存的 authorized 仍为 true，导致再次重试错误地使用旧 registration，显示“密码库已关闭”。不是已证明 session 被关闭。该版本未通过验收。

Release60 在每次设置保存/重试前读取 Rust typed 写入状态；失去资格时走上述重新授权，继续保存 coordinator 已接受的同一版本，不重复应用设置、历史清理或升级 revision。取消授权保留冻结的表单及候选。新平台 binding 安装自己的 save scope；没有无条件重建所有 scope，也没有在 Swift 复制 Core 业务状态机。首次 writer 尚不存在时，退出仍交给 Flutter 的草稿决策，不能直接 reset 后关闭。

## 验证

- Rust local-product136 项串行、6组新增授权测试、strict workspace/all-targets/all-features Clippy 与完整 Foundation66 阶段通过；Swift6 ownership 检查覆盖共享 owner、旧 cookie 隔离、provisional observer 失败与最终 owner 关闭。首次 Rust 编译的模块隐私错误已修复，未算通过轮。
- Flutter 最终869项全量、49项设置/冲突/授权定向及 analyze 通过；新增取消重授权与原候选只保存一次回归。首轮两个回归的计数断言忘记已有首次授权，修为增量计数后通过。Release60 构建、macOS最低部署版本与严格签名通过。
- 仅固定丰富合成库：普通解锁→首次授权保存名称→备份路径注入失败，候选已接受而原 cipher 不变→恢复备份路径→目录0500注入写入失败/撤权→立即恢复0700→重试出现系统目录授权→取消保留候选→再授权保存成功→锁定/正常退出→冷启动普通解锁确认名称。首次 writer 前 CmdQ 保留正在编辑表单。所有故障已恢复。
- initial-saved 与 blocked-before-reauthorize 字节完全一致；原始每日自动保护点与 input 字节完全一致。独立 KeePass 完整 Canonical 对比、重存以及 KeePassXC 当前附件/历史/参数保真2份产物通过；normalizer 未改。首次独立命令被内部工具固定59路径拒绝，改成固定60路径并重新校验构建的独立引擎后通过，原59失败记录保留。

证据：evidence/typed-editing-authorization-2026-11-01/。合成凭据为既有 fixture，仅内部测试代码持有，没有新凭据操作、真实库读取或产品诊断入口。隔离59/60均正常退出、注销并移入废纸篓，容器与合成库保留。正式安装另记。完整视觉、VoiceOver、P0、安全/性能与发布关卡未放行；固定30/37完成、7项未完成。
