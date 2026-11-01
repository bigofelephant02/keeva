# 平台接线与联合认证证据

- 最终 foundation.log：70阶段/347.463s。Native local-product完整247 passed/4 ignored；三个ignored是父测试实际调用的child，另一个由Foundation中的joint verifier显式运行，joint-run.log为1 passed/0 ignored。
- foundation-before-disk-fence.log：初版70/357.156s绿测，随后审阅发现跨进程缓存缺口；不能用作最终安全结论。native-disk-fence.log在最后一项host弱引用回归前为246/4，最终247见foundation.log。
- Core最终36定向与严格Clippy见相邻quick-unlock-source-core证据；本目录clippy-first是一次collapsible-if失败，修正后两轮严格Clippy均通过，最终disk-fence日志对应磁盘门/弱引用修正。
- joint-evidence.json由可重现parent脚本产生，使用真实Swift导出函数、Rust vtable、C workspace注册、真实KDBX和内存Security backend；KDF期间C取消、真正wrong factor禁用、主密码回退、caller FD关闭后存活和cleanup均有断言。dylib仅测试进程pin到退出，不进入产品；无真实SecItem或生物提示。
- 真正双进程热缓存测试由父启动独立child持久Disabled，同时保留OS债务，父最终磁盘门拒绝新token；原session/journal/材料保留直至精确cleanup。
- Release90本地签名与Sandbox构建通过，manifest保留；没有启动或安装。输出app已注销并移Trash，zip保留；正式65与所有库/密钥/容器未改。此签名为ad-hoc，不是正确Keychain profile/硬件或发布公证验收。
