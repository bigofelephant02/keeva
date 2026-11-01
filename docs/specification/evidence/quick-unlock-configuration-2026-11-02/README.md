# 配置归属与改密撤销证据

- core-first.log 与 native-all.log 是审阅前的初版通过记录，不能代替最终认证见证测试。
- 审阅发现旧主密码会话可重标新version，以及None/Disabled改密未推进generation；修复后结果为core-witness.log 24项、native-witness.log 241项/2 ignored。两个ignored函数由父测试实际启动为child，非未验收项。
- Native真实KDBX六场景包括Enabled成功、Pending发布前失败、发布后ACK丢失、Recovery失败、None成功和Disabled成功；成功新密码由独立KeePass读取且旧密码拒绝，另一旧认证host不能重登记。
- clippy-first.log 五处Application静态检查失败；clippy-second.log 三处Storage静态检查失败；修正后clippy-final.log全workspace/allfeatures/alltargets严格通过。未屏蔽lint。
- foundation.log 67阶段/348.960s通过；对应timings原样保存。source-hashes.json为此次源冻结字节。fmt.log为空表示检查成功。
- 没有真实Keychain或生物识别操作，没有C/FRB产品接线或新应用安装。文件子进程退出不是断电证明，所有输入均内部合成fixture。
