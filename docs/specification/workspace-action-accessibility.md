# 密码工作区操作辅助功能切片

B-06au对应现有B-06范围。原macOS AX把密码行标签和生成按钮合并，导致不能独立按名称激活。敏感输入、生成、显隐和更多操作现在有独立语义边界；不改Native安全输入、既有图标或用户流程，不用排除输入AX来掩盖问题。

20项Mac专项（含宽/窄、真实SemanticsAction、不同node IDs/button+tap、遮蔽、disabled/lock、组件键盘）通过，最终组合732项/analyze通过。组合Release37的三个Native AX按钮均独立可点，生成器Escape/Return重开与更多键盘激活通过；显示后可再隐藏，取消原cipher不变，没有新凭据输入/提交或秘密日志。

这些证据不证明完整Native输入Tab顺序或VoiceOver朗读；两者仍归B-06开放。详见evidence/workspace-ax-2026-10-31/。同候选的保存回执修复独立提交，冻结source hashes及最终安装receipt标明二进制身份。
