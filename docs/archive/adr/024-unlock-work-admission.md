# ADR 024：按实际解锁工作归还的准入名额

日期：2026-10-22。状态：Core 并发测试及完整 Foundation 回归通过；常驻模型及全进程资源预算未完成。

## 问题与决策

Codec 的单个 native image 解锁互斥门只能串行 KDF，不能限制在门前等待的工作。此前 Core 在解码完成后才检查会话数量，也会为必定超出会话上限的请求创建完整模型。

Application 为每个 CoreHost 增加最多四个真实解锁名额，直接字节解锁和 source 解锁共享。准入发生在 codec 调用之前；source 路径也在复制 provider 加密快照之前取得名额。会话数加已预留名额不得超过 64，超额直接返回已有 ResourceLimit，不建立等待队列、不调用 codec。

RAII permit 一直跟随同步工作到返回／错误／unwind，锁定、lock_all 或 shutdown 只撤销交付资格，不提前归还仍在运行工作的名额。permit 的 generation 在准入时采集，不能在后续重新采集代次而把锁定前的请求当新请求交付。回收只短暂使用原 host mutex，关闭后也可回收；不会在 KDF 或 IO 期间持锁。Domain/Application 不引入具体 KDF、codec 或平台依赖。

本次不改变 Native ABI v5、C header 布局或错误码；ResourceLimit 仍映射为 Native code 9。默认产品只读行为和用户界面保持不变。

## 验证与范围

两项新测试让直接／source 混合四个真实工作暂停在 codec 内，确认第五个两种入口都立即拒绝；lock_all 后旧工作未退出时仍拒绝新工作，shutdown 后不交付旧结果；工作返回后名额归零，仍开放的 host 可再次解锁。另一项验证错误凭据、无效 source 的返回释放名额，以及满 64 会话时在调用 codec 前拒绝。既有 1,000 次会话模型释放检查相应改为：超额请求从未创建额外模型。

Application 共 33 项测试通过，日志 `target/f2-unlock-admission.log`。整体回归、静态／动态 Swift ABI、36 点 Core／Native 取消与 32 点进程恢复见 `docs/f2-core-native-save-evidence.json`。

这是每 host 的工作数量与会话预留限制，不是毫秒级 KDF 取消。codec 已开始的计算仍继续，只撤销结果。Native 最多 16 host，因此本次不能声称整个进程最多四个等待者；独立 library image／进程不共享名额。常驻解密模型、编辑历史及编码中间缓冲区的字节预算、实际峰值与设备耗时测量继续作为 F2 待验收项。

后续：ADR 025 增加默认 CoreHost 共享的同一 Application 库映像 16 个实际解锁名额，保留每 host 四个上限；不同 image／进程及全局字节预算仍不在本次证明范围。
