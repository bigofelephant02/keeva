# 快速解锁配置归属与改密撤销

F-04b 后端合同；尚未接入产品 C/FRB、Flutter 开启流程或真实钥匙串。

每个稳定 source 只有一个配置 owner，配置分为 Disabled、Enabled、RevocationPending。配置使用非秘密版本计数和完整登记归属，不记录任何密码派生校验值。固定 168 字节记录包含版本、阶段、配置 epoch、credential version、pending version、source、record、ownership 与损坏检测摘要。登记完成 receipt 本身不代表 Enabled；还需在原会话门禁内精确 CAS 并确认配置持久化。发布后同步失败时，内存 metadata 不能冒充已配置；同请求重试必须重新执行持久化核对。

## 认证在先，配置授权不可补发

可信 Native 必须先给 source attach 配置 owner，再执行普通主密码认证。Core 在 KDF 前捕获配置身份及 credential generation，认证返回后复核，再把不可由调用者填写的见证放入会话。认证之后才首次 attach 的旧会话不能通过 bind 获得见证；恢复或其他未经过此认证的会话也不继承能力。

prepare 与 enable 都校验认证见证，调用者不能给旧主密码材料填写新版本以重新登记。另一 host 改密或禁用后，旧会话不能重标版本启用。单纯启用增加配置 epoch，不会使同次登记的回执丢失重试失效；RevocationPending 始终禁止启用。真实系统读取仍须验证受保护 payload，不以 metadata 代替认证。

## 修改主密码复用原保存接受点

`change_credentials_recoverable` 直接接入现有 Encoding、候选编码、恢复密文持久化和文档接受流程。Native typed 路径原有的高风险备份仍在此之前完成，失败阻断改密；本切片不绕过它。存在绑定配置 owner 时（包括尚未启用），在新凭据接受前先持久写 RevocationPending，再写既有恢复密文；原 Core 接受门内校验该 effect，接纳新文档与 revision 后在门外收敛 Disabled。配置变更与整个改密过程互斥，不能在检查 Disabled 后、接受新凭据前并发启用。

禁用写入前失败不接受新密码；禁用已发布但回执丢失时保持不可用，也不擅自接受。恢复写入失败保留 Pending；新凭据已接受后的收尾失败不回滚新内容。旧系统记录只按完整归属精确清理，失败保留责任，不能把清理步骤交给用户。完全未绑定配置 owner 的普通改密不增加配置 IO。已绑定但尚未启用也须推进认证 generation，防止其他旧主密码会话在改密后首次登记；这些内部写入不新增授权窗口。

## 文件与崩溃边界

配置使用独立私有目录，以 source 为唯一最终记录名，精确 expected/next CAS；复用私有目录与文件权限、无跟随、单链接、有界读取、EXCL/SWAP、被替换对象保留和目录同步。冷读只承认最终记录；未发布候选不能启用或降级配置。可证明属于同 expected/next 的候选由内部接续，不能要求用户清理工程记录。

已验证：Core local-write 24 组；完整 Native 241 项通过（两个 ignored 子进程入口由父测试实际运行）。Core 覆盖认证完成后首次 attach 不补权、KDF 在途配置变化、旧会话自选新版本拒绝、跨 host 在途和未配置 receipt 清理、回执丢失重试、唯一 owner、禁用及损坏编码。

真实合成 KDBX 六场景：Enabled 正常改密、禁用发布前失败、发布后回执丢失、恢复写入失败、从未登记和 Disabled 时改密。成功时新密码可解密、旧密码被拒，并由独立 KeePass 读取确认；失败不接受新密码。另一 host 提前完成的旧主密码认证，在改密后不能登记为新版本。原密文保持旧凭据可读。低成本 KDF 和所有凭据仅存在于内部 fixture。

macOS 配置文件三组覆盖最终记录权威、真实 owner CAS/回执丢失，以及四个直接退出边界的独立子进程冷读；旧 journal 五组继续通过。候选未发布不得启用，退出后的新认证可自动接续可证明的遗留候选。

完整 Foundation 结果、失败与修正见 progress.md 和本切片证据。子进程直接退出测试不等于断电持久性证明；内存注入 Keychain 不等于实际系统安全验收。仍须接入 Native 私有 scope、取消及原 bytes 系统桥、typed 开启/禁用/主密码回退、外部改密识别与正确签名后的系统和硬件验收。F-04b 不关闭，37 项总数不变。
