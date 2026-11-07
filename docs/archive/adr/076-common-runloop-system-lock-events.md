# ADR 076：系统锁定事件使用主线程 common run-loop

日期：2026-10-26。状态：嵌套循环回归、Foundation和Release验证通过；真实OS事件组合待验收。

## 可控复现

主队列block内运行嵌套common事件循环，同时在后台向私有NotificationCenter发送事件。原queue:.main观察者在嵌套循环结束前没有执行；使用nil队列观察并投递RunLoop.main.common的对照已执行。把正式新回归链接到旧队列实现时退出2，新实现退出0。这证明特定投递上下文会被主队列的不可重入执行延后，不据此宣称所有macOS实际系统通知都会从后台发送，或已经观察到真实锁屏失败。

## 实现与生命周期

新增NativeSystemLockEvents只负责平台通知投递：在主线程收到时立即执行；其他线程收到时转主run-loop common modes。App的锁屏、会话失活、睡眠和终止观察统一使用它，仍调用原来的reset／systemLock，不改变Rust状态源、密钥、epoch／generation、保存事务或加密已接受修改合同。没有读取或传递Notification payload。

观察token由CoreBridge持有并从原中心移除，回调仍弱捕获owner。已经安排的run-loop动作不会因removeObserver回溯取消，弱owner保证销毁后不访问已关闭host。行为和限制同步记录在native/apple/README.md；C ABI无变化。Xcode工程注册新文件，Foundation驱动包含新回归，不把测试逻辑加入应用。

## 验证范围

严格Swift6／warnings-as-errors检查主线程同步投递、后台转主线程且在嵌套循环返回前已执行、移除观察者后不再接收。测试只有私有中心与合成事件名，没有发布系统锁屏／睡眠事件，没有影响用户桌面或窗口。常规完整Foundation通过；Dart无变化，复用ADR075的115项组件／分析。

Keeplune0.1.0+5 Release与DMG重新构建，挂载逐项字节一致、严格签名／沙盒及固定合成凭据／测试资源排除通过。真实系统通知、文件选择窗口和锁屏／睡眠／空闲的组合仍要单独实际验收；同样不以本回归替代真实VoiceOver或认证GUI。证据：macos-system-lock-events-evidence.json。完整产品目标未完成。
