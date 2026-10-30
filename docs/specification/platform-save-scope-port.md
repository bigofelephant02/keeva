# 保存平台能力端口基础

> 本文记录当时限定切片。后续ABI2与普通typed保存已由A-05y完成，当前状态见[typed-safe-save-contract.md](typed-safe-save-contract.md)；本文“尚未接产品”的句子是当时的历史边界。


这是A-05的基础合同，不是typed保存已接入产品。当前产品仍走旧保存路由和既有每日/高风险备份，不可直接绕过备份调用save_scoped。

Rust注册端口精确绑定host/writer/token/registration及authority。平台对象retain/release由Arc所有权管理，不保存FD；同步同线程借vault/recovery租约，action恰好一次。注册只预检能力，不保存、不读完整库。Context移除与注册发布锁序封住close/drain竞争，注册表锁不跨外部回调。成功/提交不确定后重复action、外层失败或撤销保留CommitUncertain；纯预检失败不误报提交。共用save_scoped保持原check-base/recovery/ticket/commit/complete顺序。

Swift provider只持两组平台access/capability，不持Binding/CoreBridge；cookie显式注销且deinit尽力注销，旧cookie不能撤销新注册。默认save不调用新端口。Header要求线程安全owner、不允许check/publish同步重入关闭/注销；不宣称任意违规C回调安全。

验证：Native34项含7项端口回归及严格Clippy通过；严格Swift真实合成writer执行7种注册/撤销/关闭/所有权场景，并在四凭据Binding上prepare/unregister/close，通过原四凭据真实恢复/保存验证。harness source hash及archive hash见evidence/platform-save-port-build.json；不是GUI或真实Sandbox验收。审核中修复retain后分配失败泄漏、注册与close竞争和MayCommit action panic结果丢失；最终源码统一复验通过。

下一步必须通过此端口由Rust按策略懒借备份能力、读取原密文并ensure，再提交安全保存；只有整条typed生产路径验证后才能删除Swift save编排。当前端口仅两个scope，尚不足以迁移整个事务。固定顶层26/37完成、11未完成。
