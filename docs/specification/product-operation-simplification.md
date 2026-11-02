# 授权、备份和另存的任务流程简化

## 2026-11-01：全产品任务流程简化——授权、备份与普通另存

- 删除宽/紧凑界面常驻“允许编辑/重新授权”，同时删Dart ActionRegistry孤立action和Native白名单key，保留实际编辑按需授权及真实只读原因。命令合同严格17项，obsolete授权key拒绝。
- 普通另存finish复用同request/scope一次幂等自动重试，onClosing仅执行一次；typed/Native生命周期错误映射core4而不重试，不重新create/KDF/选址。持续失败仍保留补救；不是无限后台重试。
- 手动备份对已提交dirty exactrevision先安全保存一次，再typed确认同revision clean后执行原备份；needsRecovery、未确认mutation、未提交表单、权限取消、锁定或源改变均停止。取消目标不会撤销已确认且完成的保存，失败留内容。
- 三条输出check scope有效时直接复用原registration；失效先自动恢复同目录bookmark并fstat/lstat核对平台目录identity，只有真实授权失败才系统panel。新scope/owner都成功后再替换，原request/basename/source/epoch及Rust最终核对门保留；Swift不分类业务成功。ABI26/FRB2不变，Rust/schema未改。
- Flutter目标304/analyze、全量1222、Foundation66/216.912s、严格17命令harness及签名79/source guard通过。首轮target误列不存在文件及旧18项断言已改，非业务门放宽。不重复未变Rust的Clippy/FRB生成。
- 未注入故障的隔离79用真实备份位置阻碍生成已提交未保存修改，原件cipher未变；恢复位置后直接点手动备份，应用先保存修改再一次选址完成备份。正常另存一次选择自动切到副本，解锁和冷启动可编辑无重复授权。原库/备份/副本及各独立重存共6完整Canonical比较、XC历史/附件bytes/KDF参数检查通过。备份按实际观察默认文件名验证；副本经AX设置名称且回读确认，不把键盘自动化未改字段的情况算作产品键盘输入通过。
- source/helper签名、主text/Flutter等价、内部probe排除通过，正常退出注销移Trash；合成数据保留，正式65不变。异常结果三条check scope的完整GUI故障/真实失效续权未注入，本片不称其全矩阵通过。见product-operation-simplification.md及evidence/product-operation-simplification-2026-11-01/。
- 原四个审计实现点均落地并补适用验证；完整异常交互、旧“检查结果”用语/重试任务收敛、VoiceOver及全P0仍归原A-05/B-06/F/G开放项。固定V1 **30/37完成、7未完成**，不增总数不关闭父项。

## 验证范围

| 要求 | 证据与限制 |
|---|---|
| 用户不单独管理编辑授权 | 宽/紧凑Widget与action测试、17项Native命令harness通过；macOS正常编辑/冷开无额外授权按钮或面板 |
| 普通另存完成回执失败自动收尾 | 同request一次重试的adapter/Widget回归；实际正常另存/冷开通过；桌面ACK丢失本片未注入 |
| 备份自动完成已提交保存 | 实际备份失败构造dirty→恢复位置→直接备份，应用保存后单次选址完成；6独立完整比较 |
| 不重复选择仍有效的输出目录 | 三路实现复用或自动恢复原能力，Rust身份门保留；编译/Foundation通过；完整桌面故障矩阵未完成 |

内部目标、记录和权限细节不作为常规用户选项。后续异常界面的“检查结果”应继续改为用户任务的重试/必要补救，不能仅改标题而保留两次点击或额外选址。

## 2026-11-02：副本异常只保留一个主操作

普通另存与恢复副本在确认输出已经创建、但完成阶段两次自动尝试仍失败时，原界面同时显示“打开已保存副本”和“重试打开”。现在只显示“稍后”和一个主操作：尚未打开为“打开已保存副本”，实际打开失败后为“重试打开”；未确认副本可打开时仍只提供原有重试步骤，不推断已保存。用户不再选择内部finish或open路径，已有显式打开能力与Rust事务门禁不变。不新增自动打开坏回执或自动重复创建。删除两处因统一按钮后不可达的重复finish分支。

相关Flutter377项通过、analyze无问题，最终删除不可达分支后17项copy定向通过。回归覆盖普通/恢复两条路径的单主操作、显式打开不再finish或create、真正打开失败只留重试、未创建需明确保存重试及锁定撤销。首次377运行有1项旧重试文案断言失败，修复为实际打开尝试状态后通过，不删失败保护。证据evidence/copy-action-simplification-2026-11-02/。仅Flutter流程收敛，无Rust/Swift/ABI变更，未构建或更新正式应用，也未声称本新分支真实GUI通过；完整产品故障矩阵仍开放，顶层30/37、7未完成。

## 2026-11-02：打开副本失败不得被来源切换吞掉

核对真实CoreBridge调用顺序发现：openSessionCopy/openRecoveryCopy先消费旧请求并reset、发送sourceChanging，再读取新文件；若读取失败返回saved_not_opened。原Flutter先用旧selection检查isCurrent，导致真实失败被静默忽略；旧fixture未发送此事件，还会提供旧请求不能执行的重试。此为真实实现缺陷，不是只改文案。

两条流程现在先按当前operation处理saved_not_opened终态，保留平台明确的“副本已写入但未能打开，请使用打开密码库重新选择”说明，再结束已消费请求，不弹无效重试；主界面已有打开密码库入口。来源切换只清视图，不抹掉随后错误；锁定/新操作仍由operation撤销旧结果。完成阶段失败但尚未尝试打开时，原有明确打开副本能力仍可使用，不再把本机无法读取文件当作finish重试。没有新增Swift业务或Rust状态副本。

合成平台fixture现按真实sourceChanging→失败顺序，普通与恢复各有回归；另加锁定后迟到错误不得污染界面。19项copy测试及analyze通过（analyze在最后纯测试新增前运行），无新构建/实机GUI/正式更新。证据evidence/copy-open-terminal-2026-11-02/。上一节的“打开尝试后显示重试”只描述当时不完整fixture下的结果，本节修正后不再对已消费平台请求提供重试；完整故障矩阵与V1顶层仍30/37完成、7项未完成。
