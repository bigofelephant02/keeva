# ADR 039：完整 Mac 产品交付与会话密钥保存接口

状态：完整试用目标实施中；本轮会话密钥编码和独立保真结果见证据，产品编辑保存入口仍未开放。

## 完整交付目标

用户再次明确要求代理制定并实施完整功能计划，最终在Mac可试用并具备标准商业软件完成度。docs/macos-trial-plan.md已把目标分为正式编辑保存、日常完整功能、Mac产品体验、安装验收四阶段，十项完成标准不变。阶段通过后继续下一项，不要求用户逐项下达任务；外部签名等必要条件另行说明。

完整度包括布局／字体／间距／空状态／加载／失败重试、菜单快捷键、深浅色与键盘辅助功能、未保存确认、正式图标／关于／版本，以及实际.app／DMG。不能用只读预览、单个底层切片或构建通过代替最终交付。个人本地范围不扩成支付／账号／营销功能，公开公证／自动填充等仍按已确认边界后续单列。

## 正式会话密钥与开发凭据分离

新独立local-write特性提供EditableKdbxCodec及CoreHost::save_prepare_session。Native默认不启用此特性，不添加任何文件覆盖或测试入口；SyntheticEditCodec和fixture凭据接口保持隔离。

解锁时adapter仅保留两个可选固定32-byte key elements：主密码的标准SHA-256及经既有keyfile规范化后的32-byte结果。它们使用Zeroizing，不实现Debug／Clone／Serialize，放在codec文档内，Domain／Application／Swift／Dart不依赖具体key类型。明确空密码仍产生其标准摘要，与未提供密码不同；没有主密码String或原始keyfile留在新session key中。这些摘要依然是key-equivalent秘密，不能日志／序列化／持久化。

固定vendor新增with_password_digest，接受标准32-byte password key element，后续composite hash／KDF／加密路径不变；原密码方法会清除旧摘要，摘要方法会清除旧密码，keyfile替换也清理旧buffer。DatabaseKey仍实现Debug但仅输出固定REDACTED文本。原始UPSTREAM.json／crate SHA不变，完整patch按校验的上游archive重建并反向验证。

原生读取与正式session编码复用同一有界reader、解析／KDF工作池、候选输出和XML转换限制；把既有编辑实现和bounded writer抽成adapter内部模块，不把fixture模块链接进正式路径。SessionKey固定数组计入KdbxDocument本身的resident布局费用；临时vendor key和编码buffer仍在既有工作费用内。

## Core 保存与生命周期

既有save_prepare凭据入口保留供内部fixture；新save_prepare_session无password／keyfile参数，通过同一prepare_using执行document.encode_session。额度预留、在途encoder许可、Dirty／Prepared／Uncertain、epoch／generation／authority和实际候选身份判断完全复用，不建立另一份Swift／Dart业务状态。

常规KdbxCodec即使与local-write同编译也不持有session key，encode_session仍UnsupportedFormat。EditableKdbxCodec仅接受已通过既有结构检查的4.1；4.0先按header拒绝编辑编码，后续必须走明确另存升级，不静默改版本。此检查的单测使用改header的非认证派发样本，不宣称新验证了真实4.0读取；已有独立4.0读取证据保持原范围。

锁定／关闭／撤销使新调用与迟到计划按既有Core规则失效，密钥随实际模型所有者析构而清理。在途工作仍持有文档时不会提前销毁其key，不宣称mid-KDF取消、锁返回时所有物理副本已抹除或全进程内存安全审计已完成。

## 实际合成验证

两项新真实Core回归覆盖非fixture固定密码、password／combo／keyfile-only／empty-combo四模式各连续三次无凭据参数prepare／commit／普通reader重开，Clean及revision正确，锁后拒绝；另覆盖普通reader不可编码和4.0显式升级派发。新版vendor定向回归核对空／Unicode密码原始与摘要key elements相同、Debug脱敏和替换摘要清除。

verify_edited_preservation.py --session-key在新建有marker的合成目录中生成官方KeePass丰富样本，经正式会话编码器修改首UUID标题、通过现有合成FD事务提交。三KDF×两cipher×四凭据24组：官方KeePass exact字段／保护／按时间追加历史／全部附件和独立再保存、KeePassXC语义与当前附件字节、正常有界Core重开全部通过，原文件SHA不变。实际候选另通过32点SIGKILL恢复。

完整Foundation现包含local-write单独测试与默认Native隔离检查；全特性组合另执行。日志／hash／测试数见docs/macos-formal-session-evidence.json及独立矩阵证据。

## 后续产品工作

本轮没有启用产品编辑、生产FD存储适配器或实际保存UI。正式授权存储、标准字段编辑／事务、加密恢复草稿及用户可操作冲突流程仍是阶段A剩余门槛；随后推进B／C／D，不将本切片当作完整产品。新Core路径未与Native保存授权联合沙盒重验，32点进程退出不等于掉电；本轮没有用户库／窗口操作，也没有真实app／clipboard／OS通知操作。
