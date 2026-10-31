# 加密草稿恢复解锁：类型化合同

2026-11-01，A-05ap，候选Release55。普通与恢复解锁的主密码均由Flutter直接进入Rust FRB。Swift产品旧restoreUnlock、密码Data、file-recover→认证→writer创建编排和库名JSON helper已删除；旧四凭据C ABI及内部harness保持兼容，不是产品fallback。创建、私有恢复副本、另存/备份恢复、记录检查/归档与文件重开仍需迁移，不能据此关闭A-05。

## 平台能力与状态源

新增C主ABI14的KlRestoreScopePort ABI1，只拥有vault/recovery两个目录lease，retain/release平衡、回调恰一次且同步同线程、返回前后权限有效；不得保留借用fd/回调。注册包含真实host/source、sourceepoch、hostgeneration、原文件basename和sourceID；每host最多8个。注销、lock、source撤销和shutdown阻止迟到发布，HostRegistry仍是唯一状态源。Swift不选择恢复规则，也不传密码；NativeRestoreScopeRegistration仅提供借权、现有Context绑定和窗口接纳。

Rust restore_vault立即Zeroizing密码，并完整复用旧file_recover→kl_local_restore，未额外加入草稿事务恢复或新状态机。显式恢复才进入该路径；认证加密草稿后创建同HostRegistry会话/writer，回调及外层lease结束后复核owner/source/session epoch/live。重复回调、迟到协调错误、源/host失效均清本次writer与token，保留磁盘原库和加密记录。abandon_recovery_unlock按Context精确token移除writer，不锁其他会话；即使Native observer注册失败已先释放writer，Flutter仍独立按epoch关闭返回会话，再按selection/host/handle/epoch撤销对应平台展示，不影响新票据。

Flutter复核registration和opaque整数，再无密码调用activateUnlocked；既有同一解锁表单、恢复选择、权限面板与错误交互保留，没有工程开关/示例库入口。认证失败无法从KDBX辨别密码不符或缺少密钥文件，因此普通认证提示说明当前凭据能力，不一律断言密码错误。未知异常使用固定文案，禁止泄漏密码/字段/解密模型。

## 验证

- Rust默认36、local-product113（其中3组真实加密草稿、11类迟到/撤销注入及精确清理），按既有共享进程预算合同RUST_TEST_THREADS=1串行；strict workspace/all-features Clippy、Foundation66通过。首轮测试回调内unwrap被修为稳定返回状态、回调外断言；没有将测试abort当通过。Swift6/warnings-as-errors新provider类型检查及最终Release签名通过。C header、Swift harness版本与错误/生命周期合同同升14。
- Flutter全量812通过，最后仅普通认证提示文字细化后24项unlock/recovery/lifecycle定向及analyze通过。最终文字修订未声称另跑全量813。
- 隔离54真实设置名称候选→备份失败，原cipher保持；恢复故障目录后lock→授权→typed恢复，观察Recovered Synthetic与dirty，再明确保存成功。原/独立重存2产物完整Canonical、XC当前附件字节、全部历史和元数据、KDF/cipher/compression通过，normalizer不变。54冷重开保持库名及saved cipher；最终55相同Rust归档及Native源码，实测认证提示/纠正密码打开恢复结果且cipher不变。只用了固定合成库，未设置新凭据或访问真实库。

证据在evidence/typed-recovery-2026-11-01/；复现独立比较使用scripts/verify_typed_recovery_gui.py，固定marker/source SHA且拒覆盖既有证据。GUI文件和测试凭据不进入用户应用。真实VoiceOver、全部P0、安全/性能与发布验收仍未通过。
