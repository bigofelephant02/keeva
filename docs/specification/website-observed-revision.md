# 网址打开绑定所见版本

2026-10-31，A-05ag。Inspector可能保持旧投影，而Core已接受新修改；旧openURL只带条目ID，Native重新读最新URL后打开，虽然读后有revision防竞态，仍可能打开用户未见过的新地址。

Flutter现要求detailRevision存在，点击时冻结并以expectedRevision传入，仍不传URL/字段值。Native缺少版本拒绝；读取权威URL后先比较真实revision与所见revision，仅相同才解析。原主线程generation/session/epoch/精确revision末端检查保留，因此读取后修改/锁定仍拒绝。只读条目仍可打开，错误要求重新打开条目。

旧代码新增版本参数断言先失败；修复后网址定向8项通过，再加入Core revision前进而Inspector未刷新的负向回归。最终全套Flutter750、analyze通过；Swift6 warnings-as-errors网址harness通过，覆盖所见版本新旧不匹配、相同0及UInt64上界、既有scheme/credentials/限制、末端撤销与启动失败。UInt64上界仅纯Swift helper边界，不声称Dart支持超i64的版本。

证据evidence/website-observed-revision-2026-10-31/。没有真实浏览器导航验收，没有写数据库或独立客户端往返的新主张。Native JSON字段读取和URL规则尚未迁至Rust，不关闭A-05；选择改变仅抑制迟到反馈，不宣称撤销已发给系统的用户打开动作。固定29/37完成、8/37未完成。
