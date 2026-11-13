# 类型化条目查询合同

本文件记录 A-05r 的实现合同，不替代 V1 SPEC 或完整验收。入口是 `query_entry_page` / `queryEntryPage`，读取同一个 `HostRegistry` 的既有会话。

回收条目的工作区列表、详情和回收分组查询返回可选 `recycle_origin`，包含可显示路径及原分组是否仍可接收内容。无路径时仍返回不可用状态。恢复命令复用现有 FRB 条目目标分组及分组父组字段。Rust 在同一保存修订下重新解析原位置，只有原位置不可用时才接受用户明确选择的有效分组。C 函数签名、结构体布局和错误码维持原样，相关 JSON 投影与恢复请求增加可选字段。

| 参数 | 合同 |
| --- | --- |
| host_handle | 实际 Native host 句柄；不选择任意第一个 host |
| session_handle / epoch | 解锁时发布的会话引用，查询前及完成后由 Rust 校验 |
| offset | u64 分页起点，返回值保留相同 offset |
| query.kind | All、Search、Group、Tag |
| query.value | All 必须为空；Search 为原搜索文本；Group 为分组 ID；Tag 为标签文本 |

每页最多 `vault_domain::MAX_PAGE_SIZE`（当前 100），结果仅含 epoch、revision、offset、total 及 ID/标题/用户名摘要，不含 Protected 字段、解密模型或附件字节。

- All 沿用现有 `CoreHost.search("")` 的默认列表语义。
- Search 沿用现有搜索语义和 4096 字节请求上限，不隐式叠加当前分组/标签条件。
- Group 沿用 `page_in_group` 的直接条目语义，ID 上限 256 字节。
- Tag 沿用 `VaultDocument.entries_by_tag` 的标签/继承语义。`CoreHost.page_by_tag` 在同一次 query_document 中捕获 revision，标签非空且最多 128 字节；limit 必须为 1–100。旧 Native C ABI 的 tuple 返回由 `entries_by_tag` 包装保留。
- 收藏/最近元数据仍是本地应用状态；库内摘要扫描复用 All/Search，不把收藏写进 KDBX，也不复制解密库模型到 Flutter。

Rust 的 query_document 在读取前后校验会话 epoch、文档身份及 revision，lock/shutdown 或并发变更不能发布迟到结果。Flutter 另按窗口 operation/searchRequest/会话 epoch 拒绝过期发布；无效类型化投影或传输故障没有 MethodChannel 列表回退。

FRB 绑定由仓库固定的 2.13.0 生成器与 flutter_rust_bridge.yaml 同步产生；Rust/Dart content hash 同步，Native C ABI 布局与 header 不变。FRB 协议版本 2 已删除旧 entry_page All 包装及 JSON/任意 host 的 HostState API；启动门控要求版本 2。Native C ABI 版本仍为 10，kl_host_state/kl_entry_page 保留供原生合同使用。分组树分页已由下述合同迁移；详情/字段读取及写命令仍属 A-05 待办。

验证入口：Rust api.rs 的参数路由/边界与四查询×lock/shutdown 撤销矩阵；Flutter 现有分页、搜索迟到结果、分组、标签、收藏/最近回归；verify_foundation.py；隔离 Release 的合成库查询。实际通过范围与日志见 progress.md，不能仅凭本文件宣称通过全部 A-05。

## 分组树分页

query_group_page / queryGroupPage 与条目查询共用显式 host/session/epoch/offset、MAX_PAGE_SIZE=100 和 CoreHost.query_document 的撤销及 revision 检查。响应包含 epoch/revision/offset/total，每项完整保留 id、parent、name、path、tags、depth、has_children、entries、recycle_bin、recycled，不传递解密模型或 Protected 字段。

Flutter readGroupPage 拒绝 epoch/offset 不匹配、空 ID、过大分页及无法表示的计数；loadGroups 额外检查窗口 operation 与 groupRequest，含错误结果也不能覆盖后续请求。分组元数据在现有展示边界转换为 Map，未建立第二个业务状态源，没有 MethodChannel 异常回退。旧 Native C ABI 分组入口仍保留；分组写入与详情/字段迁移仍未完成。
