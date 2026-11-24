# 输出结果自动核对（B-06ay）

> **历史记录。** 本文记录已退役的输出流程。现行范围见 [V1 规格](../../specification/Keelune_V1_SPEC.md#v1-明确不做)。

手动备份、普通另存、恢复副本在首次create结果不明时，先用同一request和现有scope自动run(reconcile:true)一次。严格typed adapter核对全部身份和revision，Rust确认Created才继续完成/打开；Rust确认缺失只显示必要的重试选择，不自动再次create。核对也失败才保留原授权恢复/冲突流程。

共用helper无业务状态，不缓存模型或推断成功，所有await前后检查isCurrent；初始撤销、core_4、已保存未打开等退出不启动核对。显式reconcile失败不递归，用户明确重试才开始新的create及最多一次核对。finish失败处理本轮未扩大自动重试范围。

Rust合同见owned-copy-reconciliation.md：核对可能收敛本次create-only事务的stage/intent，并非纯只读；foreign/旧replace/异候选不处理，Created也完整重读验证。没有新目标选择、候选、权限扩大或第二次自动发布。

证据evidence/output-auto-reconciliation-2026-11-01/：Flutter998、定向331及另4条UI、analyze和签名Release68构建通过。覆盖三入口成功回执丢失后自动完成、缺失只重试、核对失败保持原流程、坏DTO不成功及锁定迟到不finish。Rust真文件成功回执视作丢失的177 Native/18 Storage、Foundation66、24配置独立比较见A-05be证据。未声称桌面GUI已注入FRB丢回执，也未关闭完整A-05bb/B-06/G-01。正式仍65。
