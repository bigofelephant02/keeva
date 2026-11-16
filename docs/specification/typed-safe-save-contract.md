# 普通安全保存：Flutter → typed FRB → Rust

## 已迁移的产品流程

Flutter的7处普通保存（条目工作区、手动保存、分组、回收、当前库设置、主密码重设、历史恢复）统一使用safeSaveVault。强类型request绑定host/writer/session/epoch/registration；policy只含自动备份开关和1..100份数；返回epoch/revision/saved_revision/phase及稳定BridgeSaveError，不传路径、FD、密码或完整模型。

Swift的产品`case "save"`、SavedPayload和每日保存编排已删除，没有异常回退。Swift只提供saveScopeIdentity及refreshSavedLocation：前者借当前精确授权，后者严格核对已保存版本后更新原子替换后的书签/最近位置。书签失败不能把已提交保存说成失败。内部C ABI和Swift租约验证适配仍用于既有F2 harness，不是第二条产品保存业务路径。

## Rust事务与撤销

scope port ABI2仅接受mask3（vault/recovery）或7（另含backup），版本1拒绝；关闭每日备份不获取备份目录。Rust取时间与既有sourceID命名空间，在原始base检查后先ensure旧密文保护点，再调用同一save_scoped恢复候选/票据/原子提交路径。备份失败不进入原库保存；外部修改不覆盖。Core publication witness在namespace syscall前校验live token/sourceepoch/authority/revision，不持Core锁做KDF、整库读取或平台scope获取。

保存绑定捕获revision；save_prepare_recovery_revision在同一Core锁中核对并进入Encoding，拒绝备份后插入的新候选，保留其Dirty和恢复数据。成功/提交不确定后外层失败、重复action或撤销仍是CommitUncertain；Dart在FRB与可选书签刷新后均核窗口代次，不发布迟到结果。

### 自动备份位置的发布与借用

Rust 使用同一个持久化入口确认备份目录引用。选目录与打开目录由平台执行。只有实际可用的目录能够提交，Rust 持锁核对持久化后的确切引用。

macOS 的 `kl_backup_selection_change` 在有活动租约时拒绝切换。同步回调完成书签准备、目录验证和 Rust 持久化调用后，Rust 才发布新代次。Swift 用同一把平台锁保护书签与代次的交接。目录借用和空闲探测按 Rust 代次登记与归还，释放时报告平台观察到的可用性。C ABI 状态在所有调用完成后销毁。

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
