# ADR 049：显式副本Native扩展与Swift授权绑定

日期：2026-10-23。状态：正式原生／Swift接线与独立保真已验证；主应用另存UI／实际沙盒仍未接入，产品4.0仍只读。

新增独立`copy-product`特性，保持主ABI6／local ABI1，并提供可选copy ABI1。reader和local-only的`kl_copy_abi_version`为0且无创建入口；独立copy归档才编入转换与创建适配器。C header同步维护prepare/create/state/reconcile/scope_failed/close、凭据与callback借用、输出清零、阶段及生命周期合同。没有字段或ciphertext输出给Swift／Dart。

prepare在正式目的scope内构造确切目标，使用专用4.0转换codec重新认证，生成Core预付加密候选后注册最多16个context。context归属确切host，拥有专用copy session与plan／目标身份，不持FD／路径／callback。创建／核对使用ADR048联合发布栅栏，并以try-lock拒绝同context并行IO；scope_failed和close不等待这个IO gate。close关闭专用Core session，source revoke／lock_all／host destroy同样拒绝迟到操作；host销毁／ABI panic同时移除copy注册。

`NativeUpgradeCopyBinding`只持owner、目录能力及撤销observer。凭据临时Data按现有方式best-effort清理，不持久保存；同目录新授权先标记不确定，再显式处理事务／核对候选。完整accessor结束后才处理返回码；外层失败统一保留不确定，不能泄漏inner Created。联测发现权限在第一次进入写accessor前被拒绝时，plan仍Prepared、尚无target记录；已允许原确切destination标记NeedsReconciliation并绑定target，防止重授权陷入不能核对或盲目重试。其他destination不能改此状态。

Native新增无效输入／输出清零回归，copy特性共5项。Swift6 warnings-as-errors编译生产文件，四认证方式实际经过C ABI／生产Swift创建副本、目录scope拒绝与重授权、合格4.1副本编辑／持久恢复／保存／重新解锁读取修改后字段、Prepared候选在锁定后拒绝创建且目标不存在。早期harness误用无envelope的假bookmark，被生产验证拒绝；改成内部既定synthetic bookmark envelope，没有放宽生产书签规则。仅安全的数字／阶段断言可离开捕获进程。

新的24组独立KeePass4.0输入→正式Native／生产Swift转换创建→KeePass完整比较／再保存及XC语义／附件与原文件不变通过。每组还执行独立continued副本的正式4.1编辑保存；最终更强的锁定前Prepared／重开字段断言另经四凭据qualification，未把较早的矩阵轮次扩大描述。实际4.0源／Native4.1候选的48点字节存储SIGKILL通过，仍不等同Core copy context跨进程恢复／真实掉电。完整Foundation（含copy Native5项）通过。

本轮未把UpgradeCopyBinding编入主Runner，不改run_macos构建特性，不操作或替换用户试用窗口。下一项直接实现NSSavePanel、源版本新观察、4.0明确认证／副本选择、原库保留与新库切换，之后使用独立实际沙盒和GUI验证。Native在实际IO后、Swift返回前发生锁定时，主应用仍须以既有generation丢弃迟到UI结果。全目标及第3项未完成。证据见macos-native-copy-evidence.json。
