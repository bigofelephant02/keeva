# 条目选择快捷键与菜单合同

对应B-07q及PRD§11，不改变37项顶层计数。Return/数字键盘Enter在列表或Inspector背景主焦点下编辑单选条目；⌘Backspace在同区域只移入回收站，可作用当前可见批选。原生编辑菜单复用相同ActionRegistry，执行前复查资格。

Native仅接收展示用可用性与不透明选择代次，回传source selection、session handle、epoch和entryActionStamp四项；Flutter拒绝过期戳。设置前台、sheet/modal、Native搜索或安全输入、文本编辑、只读、锁定、回收站等不能进入该条目动作。失效ShortcutActivator不匹配按键，保留文本/按钮默认行为。Native Backspace equivalent使用Apple文档规定的0x08，独立于keyDown字符；见[官方keyEquivalent说明](https://developer.apple.com/documentation/appkit/nsmenuitem/keyequivalent)。

回收快捷键明确trashOnly：typed读取实际回收站策略，关闭时仅说明并拒绝，不升级永久删除；确认前复查策略与selection/session，最后由Rust原子Trash规则决定。保存失败仍沿既有候选/保存重试合同。本切片不改变原显式右键删除工作流。

取消准入与UI清理不同：选择变化撤销尚未接受的意图，但同一session的finally必须释放本次editing状态；换session的迟到清理不能污染新会话。新增延迟测试已先失败后通过。

全Flutter701在最后窄修前通过，最终19定向/analyze通过；Swift解析/ibtool和Release35通过。真实合成GUI菜单/Return编辑、⌘⌫保存、⌘Z撤销、禁用策略/搜索/设置/lock边界均有观察；官方完整Canonical/独立重存/XC附件比较四份通过。详细receipt见两个同日evidence目录。不是全VoiceOver/P0/完整B-07或发布放行。
