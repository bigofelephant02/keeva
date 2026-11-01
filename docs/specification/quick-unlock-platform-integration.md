# 快速解锁平台接线（2026-11-02）

Native主ABI27，FRB仍2。产品已接平台能力准备，尚未提供typed开启/关闭/快速解锁UI，也未通过真实Keychain、签名profile或生物识别硬件验收。

## 实际接线

- `kl_quick_source_attach` 在认证前复制私有journal/config目录FD，由Rust Storage校验0700/当前uid/无跟随。两个目录独立，配置owner按目录dev/ino弱缓存唯一复用；准备中的workspace不可取用。caller闭包结束关闭FD后，Core/清理责任仍持独立能力。
- `KlProtectedKeychainCallbacks` v1是80字节固定C表。注册复制表并retain provider，操作拥有独立retained取消能力；保留context直到所有在途调用/owned cleanup结束。不通过Dart传地址、因子或metadata标签。
- add/read/cancel/delete由真实Swift bridge提供；locator64/owner32/payload144严格。读取只同步借CFData一次，Rust检查帧再借32字节给Core；duplicate/跨线程/长度错误失败。LAContext挂在operation上，cancel先到也有效，read返回后拒迟到数据；Core最终delivery门再覆盖KDF尾窗。
- cleanup使用独立fresh非交互context，只以完整locator+owner条件删除，取消不能阻止已发布项清理。Created回执不能因取消而抹掉潜在所有权。
- C host销毁/来源撤销/锁定/刷新取消相应操作，真实移除来源时释放注册；普通锁定保留来源注册以便下次认证。provider只弱引用host，避免cleanup责任反向保留已销毁Core。
- `NativeRecoveryWorkspace.withQuickUnlockDirectories` 仅打开原私有app-root的两个sibling目录，核对dev/ino/uid/0700，无第二次文件授权。`NativeQuickPlatformBinding` 只提供FD及callback表；CoreBridge打开/创建后、解锁前接纳，保持原private metadata失败只读降级，不在Swift编排登记/恢复或保存。

最终配置仍必须走 [Core磁盘资格门](quick-unlock-source-authentication.md)：系统读取和KDF完成后Store在门外拿配置flock、读完整expected，持同一锁进入host→config→provider publication。跨进程禁用后旧缓存不再授权。

## 已验证与范围

Core36、Native local-product完整247/4 ignored、严格Clippy、Foundation70/347.463s通过。三个child由父真实运行，joint verifier另运行一个ignored测试。真实mac双进程覆盖旧缓存Enabled、子进程durable Disabled但OS项尚在，旧进程最终拒发session而保留旧session与债务。

Rust/Swift联合测试动态加载真实Swift bridge的memory-only测试库，真实KDBX主密码→登记→持久Enabled→锁定→快速认证；取消/不可用/framing失败不误禁用，完整wrong factor经实际KDBX失败才禁用，主密码fallback可用；C取消发生在KDF期间也不发布。测试factory不进app，库固定到隔离进程退出才卸载。没有真实Keychain读写删或生物提示。

Release90已编译、本地ad-hoc签名/Sandbox验证通过；未启动、未安装，app注销并移Trash，归档保留。正式仍65。证据：evidence/quick-unlock-platform-2026-11-02/。这不是GUI、硬件、正确profile或发布公证证明。

## 下一步直接复用现有页面与attempt

1. Rust typed状态查询/开启/关闭/快速认证/精确取消，复用现有Native注册与普通unlock attempt owner；FRB回执丢失时必须精确回收未接纳token。材料、标签与日志状态都不进入DTO。
2. preferences_dialog.dart现有快速解锁区域接当前库真实状态，不把SettingsWindowHost的LAContext能力布尔值当Enabled，也不在AppPreferences存配置真假。主密码解锁后一次开启→系统认证→应用完成验证和登记；关闭一次即撤销，后台清理。
3. 锁定页只在真实配置与平台可用时提供Touch ID动作，主密码始终可用。失败/取消留在原输入，不反复弹认证，不要求用户清理内部记录。Settings引擎不创建第二个FRB host，Swift只转发动作。
4. 冷启动自动精确协调、外部改密、实际系统授权/profile/硬件与辅助功能验收。正式应用不自动覆盖。

固定30/37完成、7未完成；F-04b与发布关卡继续开放。
