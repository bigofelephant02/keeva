# 保存阶段观察器：内部验收合同（A-04m）

这是精确中断矩阵的基础设施，不是该矩阵已通过的证据。仅 `acceptance-storage-probe` 构建导出 ABI1；正常 `local-product` / `copy-product` 不启用观察器。主 Native ABI10、FRB2 不变。

| ID | 现有事务阶段 | 调用位置 |
| --- | --- | --- |
| 0 | PartialTemp | 临时候选第一半写入后 |
| 1 | TempSynced | 候选完整写入、文件及目录同步后 |
| 2 | BackupSynced | 旧库备份写入/重命名及目录同步后 |
| 3 | IntentSynced | 意图记录写入/重命名及目录同步后 |
| 4 | BeforePublish | 最终版本复核及目标发布前 |
| 5 | Published | 目标命名空间操作返回后、后续目录同步前 |
| 6 | DirectorySynced | 发布目录同步后 |
| 7 | Cleaned | 候选/意图清理及同步后 |

观察器只在当前 OS 线程、文件名 `vault.kdbx`、指定阶段触发一次。没有路径、字段、凭据或模型投影传给观察器。调用者负责将文件限制为本轮合成目录。它不赋予 IO 能力、不跳过 NamespaceFence/epoch 检查、不改变正常返回的事务结果。

C 头文件与独立 Clang 模块在 `foundation/acceptance_probe/include/`。arm 接受同步 callback/context，stage 0–7；无效参数返回 KL_INVALID_ARGUMENT，已有注册返回 KL_CONFLICT，panic guard 可返回 KL_INTERNAL。disarm 同线程同步且幂等；context 必须保留到它返回。禁止异步保留、跨线程释放、修改事务数据/权限或回调重入 Core。中断后的 namespace 恢复仍必须走正式恢复能力，不能由观察器修改/清理用户文件。

Rust 实际受控目录事务测试覆盖八阶段路由、单次触发、不同文件不触发、线程隔离和解除后的无回调；Swift smoke 覆盖真实 C ABI、非法参数和生命周期。`verify_acceptance_probe.py` 同时检查产品 feature 图、copy-product 归档中符号缺失及验收归档中符号存在；失败先将旧结果置 incomplete。

```bash
python3 scripts/verify_acceptance_probe.py
python3 scripts/verify_foundation.py
```

真正的 Sandbox 保存中途 SIGKILL 仍需后续逐阶段运行、控制器确认目标 PID/argv、独立重启恢复及独立客户端核对；不能用本合同、观察器单元测试、构建或符号检查代替。
