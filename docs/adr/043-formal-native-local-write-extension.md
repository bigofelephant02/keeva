# ADR 043：正式 Native 本地保存扩展与 Swift 授权接线

日期：2026-10-23。状态：阶段 A 的正式原生接口实施并验证，尚未接入主应用界面／实际沙盒选择；默认构建仍为只读。

## ABI 与构建边界

`vault_native/local-product` 单独启用正式 `local-write` codec 与 `recovery-store`，不依赖开发 bridge、fixture marker 或固定凭据。主 ABI v6 保持兼容；新增可选本地扩展 ABI1，`kl_local_abi_version` 在默认 reader 中返回0，显式开启时返回1。其余扩展符号只存在于显式构建中，不能将引用它们的目标链接到默认 reader。C header、Swift 正式绑定、错误映射与内部原生 harness 一起维护。

正式接口覆盖源解锁、授权绑定、字段编辑、手动保存、状态、精确授权撤销、关闭、加密草稿探测／重新认证恢复、原文件与草稿事务恢复、重新授权。原库目录与私有恢复目录均使用每次调用同步借用的 scope／FD／callbacks；全局 context 只持有 Core、平台无关身份与版本观察，不持 FD、URL、bookmark 或 callback 指针。每 image 最多64个context，属于确切host；destroy与panic会清理注册表。

callback无开发stage／诊断入口。check／publish在同一调用线程同步执行，publish只能执行给定短namespace动作一次或拒绝，零次／多次均拒绝。Core → Native锁顺序不变。IO拒绝通知只latch当前lease标志，完整accessor结束后才同步撤销确切authority cookie。输出参数逐个清零，即使另一个输出指针非法为空。

## 保存与恢复状态

字段输入为最多256项的有界JSON数组，在反序列化过程中限制项数，拒绝未知属性；字段值在转入Domain和临时对象析构时做best-effort清理，不返回给Flutter。修改通过正式可恢复接口接受，然后取消内存Prepared计划而保持Dirty；磁盘草稿成为后续手动保存的确切候选。

保存重新读取实际文件并核对base，读取已接受草稿，按原StorageVersion提交同一份加密内容，由Core确认完整结果。新增13（存储不可用）、14（需要恢复）、15（原文件可能已发布）与既有错误分开。Swift外层lease／协调器若在Rust保存成功后才失败，必须保留15，不能改报取消。重新授权先撤销旧cookie，再在新grant下恢复／核对已知旧新内容，最后重绑仍未锁定的模型；不将dirty提升为saved，也不猜测未知外部内容。

关闭context可在撤销后遗忘Core尝试，以免反复锁定耗尽注册容量；这不消除磁盘journal／draft的恢复义务，也不替代调用方锁定／关闭会话。仍在执行的旧工作被epoch／authority及尝试身份拒绝；已经落盘的结果不能据context关闭推断回滚。

Core写状态现在只对正式codec资格和有效来源绑定报告can_save=true。仅通过格式检查、普通reader、缺少绑定或已撤销授权仍不可保存；只读source缓存不再掩盖独立有效写授权。此能力披露不是按钮可重复点击许可，保存中的可操作性仍由Rust保存阶段决定。

## 异常输出保护

首次受保护ABI调用安装panic hook：边界内不输出panic payload，边界外沿用宿主原hook；已在unwind的调用在读取输入前拒绝。catch仍撤销所有host/context。内部子进程验证边界内sentinel不出现在输出，边界外旧hook保留。宿主不能随后替换hook；这不是abort／OOM／非法C指针、所有Rust image或全进程日志审计的保证。

## 实际验证

正式Swift `NativeLocalWriteBinding` 只管理Native能力／observer，Core仍拥有revision／dirty／candidate。四认证模式执行实际KDBX解锁、只读codec写入拒绝、编辑草稿、锁定、销毁host、重新认证恢复、再次编辑、手动保存与普通reader重开。写权限获取失败、恢复目录真实POSIX拒绝、原库真实Rust写入拒绝均在新授权下恢复并继续保存；保存完成后的外层授权撤销保留不确定结果。

另执行零次／两次namespace callback拒绝与草稿显式恢复。六项实际Encoding／Saving在途取消：先在callback外确认Rust阶段，再分别lock_all、关闭context或destroy；取消不等待阻塞IO，旧任务失败，原文件保持不变，已接受草稿保留。所有暂停与错误注入只在内部harness，无产品开关。

`verify_edited_preservation.py --local-product` 通过正式Native ABI和生产Swift绑定执行六字段编辑、磁盘恢复、重新认证与精确保存，再由官方KeePass／KeePassXC检查24组合字段／保护／有序历史／附件及独立再保存。实际候选与envelope事务分别48点SIGKILL。标准Foundation检查默认符号隔离，另构建正式静态库并运行上述Native harness。结果与源码指纹见 `docs/macos-native-local-evidence.json`。

## 尚未交付的产品部分

当前只生成独立正式静态库，不把开发bridge带进应用，也不开放主应用写入。新harness使用新建合成目录与可注入scope backend，包含真实POSIX权限和NSFileCoordinator，但不是新实际App Sandbox／NSOpenPanel／冷启动书签验收，没有操作用户库或窗口。

接下来接通应用私有恢复目录与稳定来源映射、草稿发现／恢复／放弃清理、编辑／手动保存／关闭确认／冲突和重新授权界面，并在独立测试应用中重验真实沙盒。4.0明确另存升级和B／C／D日常管理、产品体验、安装包仍未完成。阶段A及完整产品目标继续实施。
