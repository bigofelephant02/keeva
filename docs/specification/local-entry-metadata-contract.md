# 收藏元数据合同

当前产品只读取和写入收藏及 CAS 版本。旧对象中的最近使用字段被忽略，正常收藏写入时使用精简对象。下文为历史迁移和当时的验收记录。

2026-11-01，A-05ak，候选Release42；工作跨午夜，证据目录按开始日期local-state-2026-10-31命名。

删除CoreBridge favoriteIDs/toggleFavorite/setFavorites/recentEntryIDs/recordRecentEntry规则和五个旧MethodChannel入口。原队列读取动态self.sourceID可能把A请求写到B空间；新平台read/CAS同步执行，精确匹配host、selection、active session/epoch、实际Rust session状态，绑定捕获的sourceID，不接受任意NSUserDefaults key。

Flutter LocalEntryMetadataRepository拥有本地展示偏好的规则：收藏去重、4096上限、批量100、最近去重/move-front/50上限。所有操作捕获窗口operation与不可变session引用，前后拒跨会话发布；单repo串行，CAS明确冲突才重新读取、按第一次确定的目标重放，回执不明不重试toggle。旧读状态和收藏都不再因“token!=null”误把A结果发布到B。只读有效会话也可操作，不借writer、不修改KDBX或历史。

Swift EntryMetadataStore仅UserDefaults原始IO、512KiB传输保护、整型版本校验和进程主线程CAS。首次读v1 Favorites/Recent同sourceID旧空间，不清旧keys；成功写后v2联合原始对象成为该客户端读源。排序、去重、限额不在Swift。畸形v2拒绝、不回退覆盖；Bool/Float版本拒绝，Int64最大值可读但不能再写。只是当前进程CAS与正常退出偏好持久化，不宣称跨进程原子或fsync抗掉电。

验证：Core1/Native真实状态6、strict all-features Clippy，组合Foundation68阶段完整通过（新增Raw Store Swift6 harness）；Flutter全量769与最终13/analyze通过。首次整合的final List测试赋值编译错、一次unused import已修，不把它们冒充产品回归；Swift首轮harness把Int64直接as Int误断言，改为NSNumber数值合同后全通过。review指出最大版本边界后统一读写，并补Dart/Swift极值与Bool/Float拒绝；不放宽权限。

隔离42实机：收藏动作变为取消收藏；旧v1两条最近记录保留，新v2一条收藏；正常退出且确认进程消失后冷启动，收藏标记保留，收藏筛选恰一条且排除未收藏项，锁定通过。内部只记录数量/布尔值，不输出UUID数组或书签。原合成KDBX SHA不变，无保存；helper退出注销移Trash，不触真实库。

CoreBridge从1473到1398行；新增平台存储仅61行，属于必要raw adapter。状态读取迁移另见session-write-state-contract.md。Native hasDirtyEdits在窗口标记及手动备份旧路径仍待迁，不称六组Swift工作全部清空。A-05开放，固定30/37完成、7未完成。
