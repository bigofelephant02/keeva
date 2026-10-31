# 当前密码库设置：Flutter表单与保存

更新2026-11-01。当前内容/表单/确认/错误处理在Flutter，Rust typed查询和mutate_metadata负责权威状态与校验、历史双限/回收策略修改与保存。Swift仅平台授权/窗口/书签等适配；历史F-03q“修改暂用旧Native/SwiftUI设置/回收站只读”等说法已过期，不作为继续开发队列。

File→当前密码库设置经统一ActionRegistry进入。名称/历史数量与原始字节上限/回收站配置按真实snapshot/revision构造请求，保缺省/不限/精确单位；主密码独立表单明确提交并经typed安全保存。已有未保存会话先处理，锁定/切库撤销输入。历史参数改变必须确认；Rust任一历史上限请求都先强制保护点，失败不接受候选，普通name-only在接受后保存失败则固定N重试，不重发mutation。应用通用设置另有独立Flutter窗口，不能混淆应用偏好与KDBX元数据。

## F-03x有限故障数据安全验收

隔离Release46、四个全新XC4.1富内容副本：授权取消原cipher完全不变；名称+items4/size1MiB的强制备份失败阻断且表单保留，恢复目录后同表单保存，全部三版历史保留且唯一高风险点精确匹配before；name-only接受后普通备份失败冻结候选，仅点重试保存成功；独立有效KDBX原子外替后拒绝覆盖、external密文完全保留。GUI没有计量后端callback次数，固定N/no-restage由实际冻结/点击观察与设置wire回归共同证明。

四分支共8个原产物/独立重存产物经KeePass完整Canonical核对、KeePassXC重开/3个当前附件字节检查通过，历史0/3、5个历史附件及保护/图标/删除对象/元数据保真；KDF/cipher/压缩配置不变，未扩normalizer。证据evidence/vault-settings-faults-2026-11-01/independent-verification.json，复现脚本scripts/verify_vault_settings_gui.py（固定marker/源hash、仅内部合成验证，不打包）。先前F-03q成功/修剪证据继续限定复用，不重做不可逆删版。

## 本轮发现的待修交互

Release46的接受前core10仅显示“文件状态已改变，请重新打开”，没有SPEC7.2三选，数据拒覆正确不等于交互验收通过。不能直接复用“保留已接受候选另存”而丢表单；修复须保留未接受form intent、另存成功后绑定正确新selection、解锁后重读snapshot/revision并重新确认保存。此修复另提交并实机验收，不因上方数据安全通过而先关闭F-03。完整逐屏视觉/真实焦点/VoiceOver、主密码负向GUI与设置持久化联合矩阵仍开放。
