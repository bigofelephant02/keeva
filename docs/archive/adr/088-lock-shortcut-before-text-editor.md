# ADR 088：锁定快捷键先于文本编辑器处理

日期：2026-10-26。状态：修复及实际失败场景重验通过；完整目标未完成。

ADR087实际窗口两次复现：显示密码的Flutter编辑器已聚焦时⌘L没有锁定，原生菜单锁定正常；隐藏的AppKit输入中⌘L可用。不能依赖Flutter弹出路由／编辑器传递安全快捷键。

MainFlutterWindow在公开performKeyEquivalent入口先识别仅Command＋L的keyDown，直接调用既有Native lockNow／systemLock；其他按键交还系统。Caps Lock等非修饰意义标志不影响匹配，Shift／Option／Control组合不抢占。原生文件面板仍是独立窗口，不修改系统快捷键或通用事件监听。无Core／ABI／writer变化。

Release构建10及严格签名通过。同构建App.framework字节一致、独立外层标识的副本，打开原生安全输入创建的合成库，认证／选择条目／授权／编辑密码，原生隐藏输入不暴露值；显式显示确认完整生成值且文本框聚焦，再按⌘L，实际欢迎页出现，密码和编辑器消失。旧构建9同场景失败两次，新构建10通过，不以菜单点击代替快捷键证据。无条目修改提交，独立窗口已退出。

本项仅完成此前失败的显示编辑器锁定快捷键，不代表完整VoiceOver／所有键盘操作／实际睡眠通过。构建8安装包仍撤回，重打包与其余完整场景继续。见macos-lock-shortcut-evidence.json。
