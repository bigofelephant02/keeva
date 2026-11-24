# 类型化网址权威读取与一次性系统打开

2026-10-31，候选Release40，A-05ah。Flutter prepare_entry_website冻结显式host/session/epoch/id/所见revision，只收到epoch/revision/launchToken，不传网址字段内容。Rust从同HostRegistry校验权威字段，票据仅有身份、不缓存URL，每host1、全局16；新请求替换旧票据，token永不重用，锁定/关闭/销毁/source撤销清理，UUID退役清零。

C ABI11 kl_website_consume先移除精确nonce，再复查会话/epoch/revision、重读URL，最多8192字节以同步回调借给平台，返回后零化；不持ticket/Core/registry锁跨回调。重放、跨host/session、版本变化、锁后迟到拒绝。Swift仅作OS浏览器启动安全检查（http/https、禁止userinfo、合法host/port），立即复查generation/activeSession与typed C revision后NSWorkspace.open。删除CoreBridge fieldJSON、WebsitePayload、旧openURL业务分支，以及已被Rust替代的Swift parseObserved版本判断；不将URL或业务状态交给Dart重建。

验证：真实Rust6项及Native90项、严格all-features Clippy、Swift6 binding typecheck；最终Foundation66阶段全通过，包含当前默认/local/copy/probe特性、ABI11 Swift harness与原生资格。FRB重新生成并格式化；Flutter全套757通过，最终超长提示补测后17项网址/边界与analyze通过。首轮额外session map键被严格wire断言发现并修复；Clippy和生成文件fmt的首轮失败保留。Foundation最初暴露的vendor补丁重建记录断链已独立修复提交，不豁免检查。

实际隔离40：专用XC导入4.1合成库，file协议走真实typed链后拒绝，合法公共测试网址OS打开成功返回、无错误；未验证浏览器网络渲染。锁定撤销动作，helper正常退出注销移Trash，cipher原样不变。最初最小XML生成3.1被产品正确拒绝，改用包含group tags/quality metadata的明确4.1输入；低成本KDF只在内部fixture。无真实库访问。

候选身份见evidence/typed-website-2026-10-31/release40-identity.json，GUI见gui-state.json。此时尚未安装40；用户随后要求删除不需功能，后续交付应以最新最终合格候选为准。A-05的六组旧编排仍待移除，见[当时的 Swift 边界审计](../archive/architecture/swift-boundary-audit.md)；不关闭父项。固定30/37完成、7未完成。
