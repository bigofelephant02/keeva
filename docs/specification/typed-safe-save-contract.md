# 普通安全保存：Flutter → typed FRB → Rust

## 已迁移的产品流程

Flutter的7处普通保存（条目工作区、手动保存、分组、回收、当前库设置、主密码重设、历史恢复）统一使用safeSaveVault。强类型request绑定host/writer/session/epoch/registration；policy只含自动备份开关和1..100份数；返回epoch/revision/saved_revision/phase及稳定BridgeSaveError，不传路径、FD、密码或完整模型。

Swift的产品`case "save"`、SavedPayload和每日保存编排已删除，没有异常回退。Swift只提供saveScopeIdentity及refreshSavedLocation：前者借当前精确授权，后者严格核对已保存版本后更新原子替换后的书签/最近位置。书签失败不能把已提交保存说成失败。内部C ABI和Swift租约验证适配仍用于既有F2 harness，不是第二条产品保存业务路径。

## Rust事务与撤销

scope port ABI2仅接受mask3（vault/recovery）或7（另含backup），版本1拒绝；关闭每日备份不获取备份目录。Rust取时间与既有sourceID命名空间，在原始base检查后先ensure旧密文保护点，再调用同一save_scoped恢复候选/票据/原子提交路径。备份失败不进入原库保存；外部修改不覆盖。Core publication witness在namespace syscall前校验live token/sourceepoch/authority/revision，不持Core锁做KDF、整库读取或平台scope获取。

保存绑定捕获revision；save_prepare_recovery_revision在同一Core锁中核对并进入Encoding，拒绝备份后插入的新候选，保留其Dirty和恢复数据。成功/提交不确定后外层失败、重复action或撤销仍是CommitUncertain；Dart在FRB与可选书签刷新后均核窗口代次，不发布迟到结果。

### 自动备份位置的发布与借用

Rust 使用同一个持久化入口确认备份目录引用。选目录与打开目录由平台执行。只有实际可用的目录能够提交，Rust 持锁核对持久化后的确切引用。

macOS 在打开目录选择器前通过 `kl_backup_selection_reserve_change` 向 Rust 领取备份位置切换票据。macOS 与 Windows 共用先核对不确定提交、再签发票据的 Rust 入口。有活动租约或另一个切换时，Rust 拒绝领取。系统选择器关闭时，取消或失效的界面可撤销原票据。Rust 只允许仍有效的票据进入 `kl_backup_selection_finish_change`，依次调用准备选中目录和持久化引用的原生能力，确认保存后才发布新代次。Swift 用平台锁保护本地书签与新代次的交接。目录借用及空闲探测按 Rust 代次登记，释放时传回系统观察到的可用性。所有调用返回后才销毁 C ABI 状态。 首次迁移或后续切换的提交结果不确定时，Rust 暂停目录借用和更改。读回权威引用并完成平台接管后，Rust 发布新代次并重新探测可用性。

设置窗口通过 `kl_backup_settings_begin` 将窗口和操作身份绑定到上述票据。只有同一身份和票据成功完成持久化，Rust 才记录回执；进行中的操作不受竞争预约失败影响。回执只能随对应的已提交代次读出，关闭窗口会撤销该窗口的回执和提交资格。Swift 传递系统面板结果、书签能力与对应位置的显示信息。


## 当前源码验证

- Application107/Native42共149项通过，含备份后插入第二个durable candidate并拒绝旧保存、随后可单独保存的新回归；严格Clippy默认reader及all-features通过，fmt通过。初轮修复了sibling方法可见性与默认特性unused imports，失败日志保留。
- FRB2.13真实生成Rust/Dart绑定。Flutter471项及完整analyze通过，含26项新adapter、原mutation-once/save-only retry及过代撤销。严格Swift真实合成writer/harness通过，主ABI10/local ABI1保持，scope ABI明确升2。
- Release23真实隔离Sandbox：每日关闭时保存并独立重开，没有新增备份；开启后注入目录失败，原库密文不变，编辑器保留已接受修改。恢复目录后只重试save，恰1份自动快照等于此次保存前密文；历史4→5没有重复修改。KeePass完整Canonical字段/历史/二进制/元数据比较及独立重存再比较、KeePassXC两份文件的当前附件字节均通过；原input未变。正常退出后冷启动自动定位正确文件，解锁显示最终条目与5版历史，没有旧书签恢复错误。

证据：typed-safe-save-gui-evidence.json及evidence/typed-safe-save-*；Release23构建/签名见evidence/release23-build.log。独立比较首轮CLI传了不被命令入口接受的测试mode，改为既有password入口参数后运行，不放宽比较器或修改产品。

## 保持开放

仅证明AES-AES纯密码这一GUI切片及所列测试，不是完整F2/故障/凭据/算法/发布矩阵。高风险修改分类与mutation、另存为、整库恢复，以及字段值/历史/附件等其余typed业务接口仍有旧Swift/MethodChannel编排。A-05、A-04和G项不据此关闭；固定顶层26/37完成、11未完成。

## 复现入口

固定工具链下使用`RUST_TEST_THREADS=1 cargo test --locked -p vault_native -p vault_application --all-features --lib`、同包`cargo clippy --all-features --lib -- -D warnings`及默认特性Clippy；中国镜像/轻量debug配置可显式按AGENTS添加。Flutter在apps/desktop执行`fvm flutter test --no-pub`及`fvm flutter analyze --no-pub`。`python3 scripts/verify_local_product.py`验证当前源码实际Native archive与Swift harness，`python3 scripts/run_macos.py --build-only`构建唯一Release。

GUI用独立KeePass引擎create-fields的AES-AES合成输入，经上一个主密码实机切片后保留3版历史，复制为新路径。依次关闭自动备份编辑、开启自动备份注入自有目录失败并重试；不得指向真实库或用户备份目录。保存两阶段为off.kdbx/on.kdbx后，当前EngineProbe的compare-typed-save/resave-typed-save以phase1/2完整比较。GUI目录、文件hash及此次截图在receipt中；fixture只保留于内部target验证范围，不打包或交付为应用。

## 备份目录租约与共享事务

备份事务位于 `vault_application::backup::workflow`。每日复用、保护点计划、密文指纹、未确认索引发布的精确重试与旧点退役都由这个入口决定。`BackupPort` 仅提供有界读取、长度、耐久暂存后的无覆盖发布/原子替换、删除、同步与租约检查。Unix FD 与 Windows 文件适配器共用该入口，不能各自推进备份业务步骤。

备份位置、预约与保存租约的协调位于与平台无关的 `vault_native::backup_destination`；其 `DestinationBackend` 只装配原子能力。协调器只接受标准 Rust `Future`，FRB 类型限于接口接线，不进入业务步骤。备份位置改变在 Rust 中先取得独占更改预约，再调用系统目录选择能力。取消或失败释放原预约，保留原引用；默认位置不调用选择器。引用经校验、耐久存储与精确读回后才发布新 generation。活动备份租约阻止更换目标，并在整个事务内持有精确目录能力；Windows 固定目录及祖先句柄，拒绝重解析点与目录替换，不借助另一位置回退。目录不可访问时保留所选引用并明确失败。

普通及高风险保存沿既有 Rust 保存流程借用租约。每次索引/快照发布和删除均经过 Core 的 session、authority、revision 栅栏，锁定或退役后不能迟到发布；所有退出路径都释放精确租约。备份失败不推进原库写入，保留原密文和恢复草稿。Windows 原件覆盖写入仍受现有 feature 与独立互操作资格约束，本接线不扩大真实数据库写入资格。

设置只通过类型化备份位置接口收集选择和呈现状态；Windows 原生新增入口仅返回目录选择结果。错误使用既有类型化冲突、不可用、提交不确定等合同；FRB 两端同步生成，公共 C ABI 的类型、签名与生命周期保持原合同。
