# V1无用凭据入口与旧通道删除

2026-10-31，Release41候选。按V1主密码产品范围及用户“不要就删除”要求，真实删除代码而非隐藏。

Flutter删除keyfile/usePassword/withPassword/chosenKeyfile状态、所有平台密钥选择/清除按钮、组合模式及创建参数、创建结果中的密钥状态、锁定后保留密钥逻辑。帮助与恢复说明不再承诺KeyFile。只保留“不支持密钥文件或复合凭据”的必要错误解释。创建沿用原mac非空/确认校验；解锁仍允许验证既有合法空主密码库，不新增假设。

Swift删除keyfile/creationKeyfile授权持有、读密钥数据分支及四个选择/清除路由；打开、创建、恢复均明确nil keyfile。另删无产品调用的CoreBridge snapshot和plural discardStagedAttachments两个旧通道。设置窗口自己的snapshot和Rust typed附件清理有实际用途，保留。内部Rust/C ABI四凭据能力与harness不变，不把内部能力暴露为产品功能。

相对候选40：CoreBridge1529→1473行，净删56；Flutter主文件净删约167行。源码中的六组必需业务编排仍未完全迁完；此清理不关闭A-05，也不以行数作为完成门槛。

验证：删除后的全套758/analyze通过；实机发现删旧控件后名称/密码框相贴，恢复12logical间距，最后9项创建定向与analyze通过。首轮274/1的旧TOTP实时边界另以独立时钟修复提交，不重跑掩盖。首/末41候选身份分别冻结；最终Rust归档与已通过Foundation66阶段的40精确相同，不虚称此轮再跑Foundation。源码审查无目录grant、恢复/撤销或只读门禁误删。

最终隔离41实际仅主密码解锁专用4.1合成库，创建表单仅名称/密码/确认、间距可见，无KeyFile；未输入/提交新凭据，取消创建和锁定通过、密文原样。原生输入有AX，但Flutter modal按钮未完整出现在AX观察，完整焦点/VoiceOver仍留B-06，不据视觉通过冒充辅助功能通过。helper正常退出注销移Trash，真实库未接触。

证据evidence/v1-password-only-2026-10-31/。候选40不单独安装，最终交付看current-application-installation.json。固定30/37完成、7未完成。
