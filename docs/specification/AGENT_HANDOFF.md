## 编辑授权选择使用类型化平台结果

平台适配器区分用户取消、仅目录授权和会话写入范围，负责校验通道字段并关闭不匹配的注册。共享 Flutter 流程接收类型化授权，继续核对会话、Rust 回执与确认结果。已实现，待用户验证。

## 解锁入站文件授权使用类型化接口

平台适配器校验通道中的来源、票据及授权标识后返回 VaultUnlockScope。共享解锁流程使用类型化授权，并在有效授权迟到时关闭准确的普通或恢复范围。未实现错误直接传出。已实现，待用户验证。

## 解锁平台回执使用类型化接口

共享解锁流程将已校验的 Rust 写入授权和解锁回执，以及待撤销的会话对象直接交给平台接口。MethodChannel 字段编码集中在适配器，原有授权接管顺序和精确会话撤销保持。入站文件授权仍待类型化。已实现，待用户验证。

## 编辑授权共用 Rust 回执检查

解锁时的写入授权与会话中的重新授权共用回执身份、版本及 writer 复用检查，以及 Rust 确认和撤销调用。平台仍按各自的文件授权合同接管，保留原有确认顺序及失败清理。已实现，待用户验证。

## 平台文件选择不再承载恢复状态

打开、新建和打开副本共用文件选择回执解析，只接收不透明选择标识、名称和只读说明。移除未被产品宿主发布的分离副本状态及对应的解锁绕行；是否继续普通解锁、恢复提交或显示冲突由 Rust 的恢复读取决定。已实现，待用户验证。

## 历史记录移除只读占位修改

共享历史弹窗分别根据恢复、删除回调显示可执行动作。只读会话无需注入返回假结果的恢复回调，实际操作遇到未实现能力时保留原错误。原有授权、精确版本和保存回执仍由共享流程核对。已实现，待用户验证。

## 附件弹窗使用独立动作接口

附件弹窗分别调用添加、移除和导出接口，删除字符串命令和动态参数。添加与移除共享版本、授权及会话撤销检查，导出仍独立借用平台目的文件授权。已实现，待用户验证。

## 条目与回收站移除旧修改映射

移动条目、回收、恢复、删除、移除附件及清空回收站直接调用类型化 Rust 修改接口，删除 Flutter 桥接层通用动态命令解析。移除附件明确绑定用户所见的版本。既有合成用例迁至类型化接口，保留授权、回执和撤销场景。已实现，待用户验证。

## 当前库设置使用类型化修改请求

当前库设置表单直接构造 BridgeVaultMetadataMutation，提交时绑定读取设置时的 Rust 版本。删除元数据字符串命令解析，保留历史裁剪确认、授权和已接收版本重试。已实现，待用户验证。

## 分组操作使用类型化请求

新建、重命名、移动、回收、恢复及删除分组直接构造 BridgeGroupMutation。桥接层删除分组字符串命令解析，和其他修改共用授权、版本和 Rust 回执检查。清空回收站、条目与元数据操作仍有旧请求映射待收敛。已实现，待用户验证。

## Flutter 直接消费 Rust 修改回执

结构修改和当前库设置将已校验的 BridgeSaveState 直接交给共享保存协调器，删除动态成功映射和无调用方的条目修改包装。附件及移动命令仅向界面返回操作是否完成，重试仍绑定 Rust 接受的原版本。已实现，待用户验证。

## 结构修改与设置共用提交和保存回执流程

分组、移动、回收站和当前库设置通过同一协调器调用独立的提交与保存接口，删除内部字符串命令分发和伪造的保存成功映射。保存仍由 Rust 回执确认对应会话与精确版本。现有合成用例适配新接口，继续覆盖同版本重试、禁止重放及撤销。已实现，待用户验证。

## 保存和附件统一授权释放接口

共享保存及附件流程统一通过 SafeWriteAccess 和 AttachmentWriteAccess 释放临时授权及暂存附件，移除对文档宿主写入类型的判断。macOS 的会话级写入授权由原窗口负责撤销，Linux 在复用 writer 前释放本次注册；写入结果仍以 Rust 确认的事务回执为准。已实现，待用户验证。

## 删除旧的 Rust 暂存创建入口

删除已无产品调用的 stageNewDocument、Rust 暂存写入实现和 Flutter 旧错误映射，并用 FRB 2.13.0 重新生成两端绑定。文档解锁用例改用合成文件，继续覆盖密码检查与宿主撤销。创建只保留已接入的 Rust create-only 事务路径。绑定生成完成，已实现，待用户验证。

## 写入与恢复缺失能力显式失败

编辑授权、会话另存、恢复副本、恢复读取与清理、丢弃确认在缺少平台适配时明确报未实现。冲突弹窗只向已有适配的宿主申请丢弃确认；拒绝授权、用户取消、会话过期继续按各自结果处理。已实现，待用户验证。

## 产品与设计稿共用字体 Token

共享 Flutter 排版统一使用已随应用打包的 HarmonyOS Sans SC，代码角色使用同一个通用等宽字体族。移除按操作系统和预览 Profile 选择字体的分支。字号、行高、色彩及输入布局仍由现有设计 Token 决定。macOS 字形会变化，待用户核对实际显示。已实现，待用户验证。

## 保存与解锁恢复冲突共用弹窗

Flutter 保存冲突和解锁前的恢复冲突复用同一响应式弹窗，并统一使用类型化的重新载入和另存决定。保留各情境文案；重新载入仍需绑定 Rust 丢弃确认，另存仍需平台授权。文档宿主尚未接入恢复冲突的授权与处理能力。已实现，待用户验证。

## 工作区统一从窗口会话接管

共享 Flutter 工作区从 WindowSessionController 读取已发布的 Rust 会话及绑定能力。文档入口只传递页面展示和工作区重建标识，移除跨层重复传递访问对象及只由测试调用的独立工作区入口。文档入口仍须成功发布会话才能进入工作区。已实现，待用户验证。

## 新建密码库共用表单结果

macOS 与文档宿主的新建入口通过同一类型化结果交还完成或重试状态。共享表单决定按钮文案、是否允许改动输入以及何时清除凭据并关闭本次创建路由。宿主继续负责文件授权和后续会话接管。已实现，待用户验证。

## 选库及刷新结果统一释放规则

共享 VaultOpenFlow 根据文件选择标识与当前保留的授权统一处理迟到选库和刷新结果。macOS 及文档宿主注入各自的精确释放操作。新建后的文档刷新也经过同一撤销检查，避免窗口已锁定或切换后遗留文件授权。补充合成用例描述迟到结果不能关闭仍在使用的授权。已实现，待用户验证。两个入口的会话接管和恢复冲突界面仍待统一。

## 解锁恢复的目录授权与会话回执

文档宿主通过平台适配器将恢复目录的注册与释放绑定到准确的 Rust host/source，并与 macOS 复用目录租约合同和恢复回执转换。发现已提交的恢复记录但缺少写入适配器时显式抛出未实现错误；没有恢复记录的正常解锁继续使用原有会话接管和撤销门禁。macOS 解锁适配器缺失也显式抛错。已实现，待用户验证。普通选择、刷新与恢复冲突交互仍需继续收敛。

## 新建密码库统一创建授权

Flutter 产品入口统一使用 VaultCreationAttempt 和 VaultCreationAccess，删除 Android 单独的暂存后发布流程及其原生通道。macOS 和 Linux 继续使用 Rust 创建事务；Android 新建等待同一接口实现，直接调用会抛出未实现错误，现有密码库打开不受此改动影响。历史 stageNewDocument FRB 接口已无产品调用，后续与生成绑定一并删除。两个入口仍需收敛打开、解锁和会话接管。已实现，待用户验证。

## 应用设置读取失败合同

共享设置流程在平台存储缺失时明确抛出未实现错误。持久化读取失败阻止启动自动接续及打开应用内设置表单，显示读取错误，避免以默认值覆盖原设置。Linux 首次使用时原生存储仍可返回文件不存在，Android 与 macOS 的通道必须返回设置映射。已实现，待用户验证。

## 工作区平台动作显式失败

条目字段、历史、验证码与生成密码复制、打开网址及附件导出通过工作区能力接口调用。未接入对应平台实现时直接调用会抛出未实现错误。生成密码复制移除页面内的独立剪贴板调用，仍遵守当前草稿与会话检查。已实现，待用户验证。

下一切片收敛 macOS 和文档宿主的选择、创建、解锁与授权流程。macOS 作为首个完整宿主，保留文件授权、保存事务和在途撤销门禁。

## 平台能力缺失时显式失败

macOS 通过 SecureInputAccess 接入原生遮蔽输入。其余平台调用该能力时抛出带平台名称的未实现错误，后续接入点以 TODO 标记。缺少 CoreRuntime 的宿主启动时显式失败。窗口尺寸存储与系统锁定事件由平台装配层分别注入。已实现，待用户验证。

## 2026-11-09 确认第一阶段安全输入接口

遮蔽输入由共享表单通过可选的 `SecureInputAccess` 调用。macOS 注入系统 `NSSecureTextField` 适配。其余平台的原生适配留空，调用时显式失败。业务页面通过同一控制器提交值，平台选择留在装配层。第一阶段保留这项系统能力，已实现，待用户验证。

沿用 `70cac2aa` 的整批代码验证。Flutter 静态分析与 1363 项合成用例通过，Rust 本地产品测试 258 项通过、5 项忽略。实机核对见页面清单，V1 父关卡继续按各自标准验收。

## 2026-11-09 Flutter 上游遮蔽输入核对

对照 Flutter 上游提交 `acade0f6b53278737d9af89df87afeffe040c3eb`。macOS 插件的 `updateTextAndSelection` 仍把模型原文送往客户端，`FlutterTextField` 仍继承普通 `NSTextField` 并写入 `stringValue`。因此本次核对的上游源码也不能作为安全替换依据。产品代码与 SDK 未变更，现有系统安全输入继续提供。阶段验收范围见本页最新决定。

## 2026-11-09 macOS 离屏安全输入探针的证据边界

在现有离屏探针的合成输入上临时读取 AppKit 可访问性属性。焦点已进入原生编辑器时，直接查询仍返回 AXUnknown 且无子角色，读取值未见合成原文。这说明离屏无明文不能用于验收安全角色或实际窗口的系统可访问性值。探针保留原有焦点、撤销和过期输入覆盖，替换验收仍须使用真实窗口与合成数据。未启动产品应用。

## 2026-11-09 第一阶段整批代码审计

产品源码基线 `70cac2aa`。产品 Flutter 静态分析与 1363 项全量合成用例通过。设计稿静态分析通过，macOS Runner Swift 语法及 Xcode 工程配置检查通过。Rust 本地产品特性套件 258 项通过、5 项忽略，已测 Rust 和 Apple 系统适配源码与当前一致。未构建或启动产品应用。

源码核对覆盖共享欢迎/解锁、工作区、阅读及编辑、应用及库设置、系统菜单到共享命令、类型化 Rust 修改和平台能力装配。旧备份浏览、单独保存、关闭库、导入导出、帮助、多选指针及测试开关的生产引用未检出。实机核对按页面清单进行。

macOS 安全输入仍为系统 NSSecureTextField。离屏合成探针通过焦点接续、撤销后拒绝值和焦点恢复。固定 Flutter 3.47.8 的文本输入插件仍将编辑模型原文交给普通 NSTextField 语义代理，先前隔离应用记录过系统可访问性明文暴露。离屏探针不证明替代控件的真实窗口行为。此处保留现有安全边界，第一阶段保留该系统适配。

## 2026-11-09 清理共享保存弹窗的闲置关闭分支

删除分组、移动、回收站、主密码和当前库设置弹窗中无调用方的关闭开关。工作中仍禁用关闭，失败后继续使用现有回执和重试策略。Flutter 静态分析、90 项合成定向测试通过，未运行实机。

## 2026-11-09 最近位置读取限于启动恢复

移除最近库列表撤下后仍随打开、新建和另存触发的重复读取及界面通知。启动自动接续、文件访问权和最近位置的写入保留。删除三个无读取方的平台能力标记。Flutter 静态分析及 60 项定向测试通过，覆盖启动竞态、取消选库、切库、另存和文档宿主；实机待验。

## 2026-11-09 macOS 产品装配移除测试开关

macOS 正式装配固定使用系统菜单和系统安全输入能力。合成宿主和测试通道标识移入测试目录，Flutter 顶栏与普通测试输入由测试装配注入。删除无读取方的窗口能力标记。产品与设计稿静态分析、Flutter 全量 1363 项、macOS Swift 语法解析及 Xcode 工程配置检查通过。当前仓库的正式宿主为 macOS、Linux 和 Android，Windows/iOS 无产品 runner。macOS 原生安全输入仍通过接口提供，替换待验证，实机窗口、菜单及系统权限待验。

## 2026-11-09 删除无入口的备份浏览页面及 Linux 通道

删除已撤下入口的 Flutter 备份列表、校验和确认弹窗，以及 Linux 专用备份读取授权通道。保留自动备份所用的保存授权目录、启动恢复及独立 Rust 备份读取与恢复合同，相关合成测试直接验证合同。Flutter 静态分析与 154 项定向测试通过，生产路径和测试无旧页面或通道引用。Linux 原生接线经源码核对，实机待验。

## 2026-11-09 恢复与换库保留原保存回执

关闭失败弹窗后切换密码库时，保存继续使用已经接收的 Rust revision。后来读到的新 revision 不覆盖待保存回执，冲突时保留修改并停止切换。恢复和只读重开的合成测试使用共享锁定页和现行弹窗，核对密码清空、撤销、原文件保留及副本请求复用。静态分析、12 项恢复、4 项入口与回执、17 项命令与保存套件用例通过。修正前的全量基线为 1352 通过、14 失败。提交 `68b60581` 的 Flutter 全量 1366 项通过，Rust `vault_native --features local-product` 258 项通过、5 项忽略，macOS Runner Swift 源码语法解析通过。源码审计发现仍有仅被测试引用的备份浏览界面，另行清理。macOS 安全输入适配与实机项目待验。

## 2026-11-09 编辑页附件显示明确的移除与撤销动作

现有附件与暂存附件共用设计系统标签。现有附件标记移除后以删除线显示，可在提交前撤销；暂存附件可单独释放，不影响其他暂存文件。合成用例核对自定义字段排序撤销、超限保留输入，以及候选拒绝或写盘失败后重试的原子性。静态分析通过，14 项定向测试与 16 项相关套件用例通过，实机待验。

## 2026-11-09 共享附件与历史页面回归及接线清理

附件与历史统一从条目详情菜单进入。删除无调用方的附件添加开关、备用保存等待分支及历史弹窗关闭开关。合成用例覆盖 360 逻辑像素窗口、只读附件导出、文件选择取消、保护字段显式复制、分页失效后重载、锁定撤销，以及历史保存重试拒绝混入新候选。静态分析和 32 项定向测试通过，实际文件面板与触摸操作待验。

## 2026-11-09 共享密码生成器适配窄窗与键盘

生成器继续使用同一 Flutter 浮层，按实际锚点、可用宽高、安全区和键盘遮挡定位。锚点两侧空间不足时，浮层使用可用区域并保持滚动。合成测试覆盖 320 逻辑像素窗口、键盘遮挡、打开即生成、切换选项后刷新、显式应用、保存快捷键在生成期间停用、关闭或锁定后的结果撤销，以及拒绝其他 Rust revision。静态分析和 15 项定向测试通过，实机键盘与触摸操作待验。

## 2026-11-09 共享列表、移动与草稿保存回归

合成分页失败测试从单条目选择进入，核对错误时清空列表计数与旧详情。FRB 列表投影测试明确允许显示所需的类型、图标、时间元数据。移动测试经条目详情菜单，草稿保存和丢弃保护经 Flutter 保存快捷键。静态分析和 8 项定向测试通过。

提交 `7dd94b7b` 的 Flutter 全量回归为 1317 通过、49 失败。本切片已定向修正其中的列表投影、分页、原生旧保存命令及移动用例。生成器、恢复、附件、历史等失败仍需按现行入口和行为逐项分类，尚未重跑全量。实机待验。

## 2026-11-09 条目列表清理已暂缓的多选界面

共享 Flutter 列表保留单条目选择、详情和右键菜单。删除已失去入口的多选状态、复选框、批量命令、详情占位、批量对话框分支及旧界面测试。Rust 批量事务合同和底层覆盖保留。回收站测试经现行条目菜单执行，并覆盖保存失败、锁定撤销和关闭回收站后键盘命令不会升级为永久删除。Flutter 静态分析和合成定向测试通过，实机待验。

## 2026-11-09 新建和编辑条目回归覆盖现有补充信息入口

合成测试经共享补充信息区验证分组、附件、验证码和自定义字段同草稿提交。保留候选失败后附件可重试，以及磁盘保存失败时只重试写盘的覆盖。删除已停用模板切换的旧界面测试，登录类型和历史条目兼容测试继续保留。Flutter 静态分析与 10 项定向测试通过，实机待验。

## 2026-11-09 修复编辑器补充信息与输入滚动状态冲突

补充信息的展开状态由共享 Flutter 编辑页持有，避免它与文本框滚动偏移共用 PageStorage 键。验证码回归改经共享设置弹窗，覆盖无效地址、保留草稿、有效地址和保存期间迟到输入。Flutter 静态分析及验证码、条目详情和键盘语义定向测试通过，实机待验。

## 2026-11-09 新建密码库回归接入顶部菜单

旧工具栏定位改为共享顶部菜单。合成用例核对密码确认、选址取消、同目标重试、目标冲突、锁定撤销和建成后自动解锁。Flutter 静态分析以及主窗口、文档入口和 Rust 桥接定向测试通过，真实文件选择待验。

## 2026-11-09 切库与搜索回归接入共享命令

移除切库测试对旧工作区打开按钮和整库保存按钮的依赖，使用当前键盘命令覆盖保存失败保留、切库前自动保存和锁定撤销。搜索回归从 Tab 焦点链验证命令聚焦及选中查询。Flutter 静态分析及 11 项定向测试通过，实机待验。

## 2026-11-09 收藏与浏览位置经平台存储接口

共享工作区使用注入的元数据和浏览位置接口。macOS 通道与文档宿主目录访问均移入平台适配器，Flutter 工作区不再处理目录路径。保留旧格式、收藏并发校验和锁定撤销。Flutter 静态分析及合成平台、收藏和工作区定向测试通过，实机待验。

## 2026-11-09 解锁前恢复检查失败提供直接重试

共享恢复检查失败时提示重试解锁或重新选择密码库。原始系统错误不展示，未核对的恢复状态不会进入认证，提交的主密码按现有规则清空。Flutter 静态分析和合成恢复、文档入口及解锁定向测试通过，实机待验。

## 2026-11-09 最近记录读取失败时保留欢迎页选库

启动接续的历史读取失败时进入共享欢迎页，仍可直接打开或新建密码库。删除替代欢迎页的历史错误分支及重试接线。现有文件授权失败仍显示可操作的重新选择提示。Flutter 静态分析和启动、平台、浏览定向测试通过，实机待验。

## 2026-11-09 布局密度与宿主输入行为分离

共享主题不再根据宽窄布局指定系统交互平台。应用与设计稿用同一组布局和控件，宿主文本输入及滚动行为保持其原有平台，字形选择单独处理。产品和设计稿静态分析、共享布局及浏览相关定向测试通过，实机待验。

## 2026-11-09 图标按钮和菜单使用独立语义名称

共享图标按钮将任务名称绑定到按钮节点，保留字段级专用名称，视觉提示不重复写入语义。顶部设置和菜单、条目动作、附件操作与翻页均可由 Flutter 语义树识别。Flutter 静态分析和 29 项定向测试通过，含窄窗、字段遮蔽和键盘操作。实机待验。

## 2026-11-09 剪贴板撤销与安全输入共用宿主能力

移除全局剪贴板实例。平台装配为当前宿主创建剪贴板适配器，窗口编辑命令与 macOS 安全输入共用该实例的撤销代次。Flutter 内容通过注入的系统能力复制，保留绝对时间窗口和锁定后的迟到结果撤销。Flutter 静态分析及 58 项合成定向测试通过，实机待验。

## 2026-11-09 浏览页合成回归接入统一导航

浏览测试等待启动接续完成并经共享顶部命令操作，验证窄窗往返、两栏保留所选详情、较晚搜索覆盖较早响应、复制经系统能力以及锁定撤销迟到字段。Flutter 静态分析和浏览、工作区、查询定向测试通过。全量回归仍待复跑，实机待验。

## 2026-11-09 当前密码库设置使用共享选择控件

回收站设置改用共享 Flutter 选择控件，继续保留旧密码库未显式配置的状态。合成用例核对当前历史裁剪确认、取消、失败重试、只读和冲突路径。Flutter 静态分析及 15 项定向测试通过。初次全量回归在更早提交上得到 1223 通过、175 失败，仍需按现有控件和实际行为复核其余失败。

## 2026-11-09 更新主密码和只读界面回归入口

合成主密码、条目编辑和快捷键用例改走顶部密码库菜单。切库测试使用当前快捷键，只读测试检查共享按钮被禁用，自定义字段移除检查草稿输入已移除。Flutter 静态分析及相关 62 项定向测试通过。全量回归另有待处理失败，不将定向结果计作整阶段通过。

## 2026-11-09 保留副本测试使用现有冲突入口

移除依赖已撤下普通另存按钮的合成测试，保留副本的重试、取消和迟到结果用例从真实的保存冲突或异常接续入口触发。Flutter 静态分析和 16 项定向测试通过，实机待验。

## 2026-11-09 macOS 安全输入替换核对

固定 Flutter 3.47.8 源码仍使用普通 NSTextField 语义代理，编辑模型原文会传给该代理。结合 ADR 087 的真实窗口证据，继续使用已隔离的 NSSecureTextField 能力。离屏合成探针通过焦点接续、撤销后拒绝写入及过期上下文拒绝写入。离屏结果只证明输入生命周期，原生窗口可访问性值仍须在替换前单独验证。

## 2026-11-09 清理备份浏览与手动备份的废弃接线

删除无产品调用的 macOS 备份浏览注册、读取通道和绑定文件，移除依赖旧手动备份和备份浏览按钮的合成界面用例。自动备份、冲突保留副本及 Rust 备份合同继续保留。Flutter 静态分析、64 项定向测试、Swift 语法解析和 Xcode 工程配置检查通过，实机待验。

## 2026-11-09 Flutter 第一批代码验证

Flutter 静态分析无问题。定向测试覆盖响应式工作区、查询、生成器、收藏、文件授权、平台入口、设置、命令和安全输入。已修正过期入口断言和合成宿主接线，启动接续失败时若未选库回到欢迎页。第一阶段继续核对原生安全输入及剩余旧测试，实机待验。

## 2026-11-09 编辑文件授权通过平台接口注入

文件选择、原生接管和借用范围关闭经平台授权接口。Rust 写权限确认、旧代次撤销与失败清理沿用原顺序。合成授权用例改经真实适配器接线。已实现，待整批代码验证。

## 2026-11-09 移除最近使用的条目

撤下侧栏入口、条目列表筛选与排序，打开条目时停止写入使用记录。旧浏览位置映射到全部条目，收藏继续兼容已写入的本地元数据，启动接续密码库维持现有流程。同步更新用例，已实现，待整批代码验证。

## 2026-11-09 密码生成器使用会话剪贴板能力

生成器由共享编辑页提供当前会话的复制能力，沿用应用剪贴板保留时间。移除生成器对 macOS 全局剪贴板的后备调用，缺少能力时省略复制按钮。生成继续经 Rust，只有显式应用候选密码才修改草稿。已实现，待整批代码验证。

## 2026-11-09 窗口顶部应用命令共用 Flutter 控件

欢迎、解锁和工作区顶部共用设置与应用菜单控件，macOS 系统菜单仍调用同一组命令。工作区的锁定按钮在同一宽度下保持同一位置，窄窗把设置收入更多菜单。已实现，待整批代码验证。

## 2026-11-09 应用设置使用共享选择和反馈控件

独立窗口和应用内弹窗共用设计稿的 Flutter 选择控件与保存反馈。表单从当前设置值渲染，保留自动保存、重试、键盘焦点和现有平台回执。清理已撤下的备份浏览命令和对应旧用例。已实现，待整批代码验证。

## 2026-11-09 清理已撤下的最近库选择器接线

移除最近库选择、逐条移除、清空和关闭当前库的废弃命令与平台通道。继续读取最近文件用于启动接续，保留系统文件权限、迟到结果撤销和安全释放。旧选择器用例改为覆盖当前打开命令或由已有启动接续用例覆盖。已实现，待整批代码验证。

## 2026-11-09 统一欢迎与解锁页的宿主输入

主窗口与文档入口向同一份 Flutter 页面提供状态和操作。加载、欢迎、解锁、恢复文案、密码错误与快速解锁按钮由共享入口渲染。两个宿主继续调用既有会话和平台接口。已实现，待整批代码验证。

## 2026-11-09 欢迎与解锁设置入口移至顶部

欢迎和解锁继续共用一份响应式 Flutter 内容，撤下底部设置。由窗口外层按系统菜单能力提供顶部设置入口，复用现有设置命令。已实现，待整批代码验证。

## 2026-11-09 遮蔽输入通过平台接口注入

解锁、新建库、主密码修改、条目编辑和验证码继续使用统一的 Flutter 输入入口。移除页面按系统名选择输入控件的分支，将 macOS 遮蔽输入桥接移入安全输入适配器。固定引擎的系统明文暴露须在移除原生输入前以合成数据重新核对。已实现，待整批代码验证。

## 2026-11-09 撤下备份浏览的工作区接线

备份浏览入口移除后，删除主窗口和文档宿主的备份浏览装配、恢复后重开回调及列表准备状态。保留独立底层备份合同测试。已实现，待整批代码验证。

## 第一阶段页面清单

以现有 macOS 工作区、Keelune 设计稿和共享组件为基准。以下区分合成验证与实机验收。平台能力以注入端口和会话的 Rust 资格为准。

| 页面 | 当前实现与处理 | 实机待验 |
| --- | --- | --- |
| 欢迎、选库、解锁 | macOS、Linux、Android 共用欢迎与解锁内容。最近库选择器已撤下，位置读取只用于启动接续。合成用例覆盖取消、失效、锁定和迟到结果 | 系统文件选择、启动授权接续、输入法与安全区 |
| 新建密码库 | 共用 Flutter 表单，Rust 创建并核对加密产物，系统端口提供目标选址。合成用例覆盖取消、冲突、重试和创建后解锁 | 各平台实际文件面板与位置授权 |
| 工作区导航与工具栏 | 可用宽度决定单栏、双栏、三栏。macOS 菜单映射同一组 Flutter 命令，其他宿主使用 Flutter 顶栏。合成用例覆盖窗宽变化和返回 | macOS 系统菜单与交通灯、Linux 窗口装饰、Android 系统返回 |
| 侧栏、搜索、列表与详情 | 共用石板蓝界面，AppKit 搜索与已撤下的多选接线已删除。合成用例覆盖滚动、键盘选择、分页失败、空态、复制和只读 | 三端同宽视觉对照、剪贴板自动清除与系统网址打开 |
| 条目编辑、生成器、附件、历史 | 共享页面经类型化 Rust 接口提交。生成器按可用区域定位，附件使用共享标签。合成用例覆盖草稿撤销、原子保存、窄窗与锁定撤销 | 软键盘、触摸操作、附件文件面板 |
| 验证码 | 共用表单、字段读取与生成流程。二维码选择和粘贴经可选平台能力。合成用例覆盖能力缺失、取消、无效和有效 URI | 图像权限、平台剪贴板及系统倒计时刷新 |
| 应用与当前库设置 | 共用 Flutter 表单，macOS 独立设置窗口只承载 Flutter 内容。合成用例覆盖应用偏好自动保存、重试和库设置显式提交 | 原生窗口焦点、备份目录权限、快速解锁系统提示 |
| 冲突与异常接续 | 共用提示、重试和保留副本流程。手动恢复目录和备份浏览的页面与通道已删除。合成用例覆盖保留原回执、停止冲突写入和迟到撤销 | 实际文件协调、权限丢失与各平台能力缺口 |
| 遮蔽密码输入 | Flutter 共用表单与控制器。macOS 通过可选接口注入 NSSecureTextField，其余宿主调用时显式失败 | 用合成输入核对各产品宿主的焦点、输入法、锁定清空和系统可访问性值 |

当前产品 runner 为 macOS、Linux、Android。Windows/iOS 共用组件可进行布局测试，仓库没有这两端的产品 runner。

## 2026-11-09 清理已撤下的帮助与手动恢复界面

删除失去入口的 Flutter 帮助、手动恢复列表及对应 macOS 选择与通道接线。保留启动时现有的恢复检查及当前文件冲突处理。已实现，待整批代码验证。

## 2026-11-09 共享控件按可用窗口宽度选择密度

产品主题与兼容控件使用同一宽度规则选择桌面或紧凑布局，移除按平台名选择控件密度的后备路径。标题使用 macOS 基准字重，保留各端字体字形和设计稿显式输入 Profile。已实现，待整批代码验证。

## 2026-11-09 设置窗口使用注入的平台接口

独立设置窗口通过 SettingsWindowAccess 读写设置、选择备份位置、请求快速解锁与接收窗口事件。Flutter 页面继续使用共享 PreferencesForm，平台消息映射归适配器。已实现，待整批代码验证。

## 2026-11-09 工作区搜索统一为 Flutter 输入

工作区各宿主复用条目列表的共享搜索控件及上下键导航。移除 AppKit 搜索控件、注册与专用通道，保留密码专用的安全输入路径。已实现，待整批代码验证。

## 2026-11-09 验证码设置改用纯 Flutter 内容

移除 macOS 二维码拖放视图、专用通道与拖放区域。密钥或链接输入、主动选图与粘贴图片仍使用同一 Flutter 表单。图像能力通过平台接口提供，验证码校验继续由 Rust 执行。原生拖放能力待后续统一接入。已实现，待用户验证。

## 2026-11-09 解锁页设置入口与系统菜单对齐

提供系统应用菜单的宿主从系统菜单或快捷键打开设置，欢迎与解锁页移除底部设置按钮。已实现，待用户验证。

## 2026-11-09 移除关闭密码库入口

移除 macOS 文件菜单、Flutter 顶部菜单及解锁页的关闭密码库命令。切库、锁定和退出继续走各自的入口。已实现，待用户验证。

## 2026-11-09 移除最近打开的密码库选择器

删除系统菜单和 Flutter 工具栏的最近库入口、弹窗及锁定页菜单中的最近列表。用户通过打开密码库切换文件，启动仍可接续上次的库。已实现，待用户验证。

## 2026-11-09 应用设置与密码库命令移到顶部

macOS 从系统应用和文件菜单进入，其他宿主在 Flutter 顶部显示设置及更多操作，窄窗将设置和锁定收入更多菜单。侧栏保留分组操作。移除菜单里的独立保存、备份浏览、手动恢复和帮助，条目编辑仍显式保存。已实现，待用户验证。

## 2026-11-09 移除密码库导入导出入口

暂缓 KDBX 导入导出及 CSV 导出。移除普通另存、手动备份入口和手动备份专用界面、平台接线。打开已有 KDBX 与异常流程中的副本路径仍有调用方。已实现，待用户验证。

## 2026-11-09 Flutter 界面铺平

先沿用 macOS 工作区与设计稿，移除窗口按宿主选择工具栏的分支。密码库操作由共享侧栏菜单和同一命令注册表提供。已实现，待用户验证。下一切片收拢欢迎、选库、解锁入口。Rust 业务迁移及缺失的系统能力实现另行推进。

## 2026-11-08 工作区工具栏与窗口命令

文档工作区工具栏与侧栏入口通过 ActionRegistry 绑定。Mac 仍由系统标题栏承载窗口级入口，内容布局按宽度共享。Linux 只构建，不开窗。

## 2026-11-08 文档来源读取一致性

document_entry.rs 在 Rust 内检查打开文件与所选路径的一致性。Unix 比较设备、inode、长度和时间；其他构建使用长度和修改时间。该检查限于读取边界，尚未接入原库安全发布。Linux 只构建，不开窗。

## 2026-11-08 共享设置里的手动备份入口

PreferencesForm 可以独立显示手动备份动作。文档宿主在会话导航器内打开设置，退出后通过 ActionRegistry 分发备份。自动备份及备份浏览仍待接入。Linux 只构建，不开窗。

## 2026-11-08 共用备份浏览与授权生命周期

browseBackups 持有 BackupReadAccess 授权，连接 BackupBrowserDialog 和 verifyBackupFlow。Mac 已接入；文档宿主还需要 Rust 来源绑定及受信备份索引，手动备份目标不等同于受管理的索引。Linux 只构建，不开窗。

## 2026-11-08 共用备份校验流程

verifyBackupFlow 通过通用会话路由回调展示校验，恢复回调可按写入资格注入。Mac 已接入，Linux 和 Android 仍缺备份浏览授权。Linux 只构建，不开窗。

## 2026-11-08 Linux 接入手动备份

Linux 备份目标借用既有 output scope C ABI。文档宿主通过 ActionRegistry 调用共享备份流程，只向新目标写入；浏览和恢复尚未接线。Linux 只构建，不开窗。

## 2026-11-08 共用手动备份重试流程

runManualBackupFlow 接收已确认的 Rust 请求及会话路由回调。Mac 保留保存已有修改的前置步骤。Linux 只构建，不开窗。

## 2026-11-08 手动备份目标授权接口

manual_backup.dart 不再直接调用 Mac 通道。Mac 注册现有适配器；Linux 与 Android 尚无手动备份适配。Linux 只构建，不开窗。

## 2026-11-08 锁定撤销系统剪贴板

SensitiveClipboard.clearOwned 是宿主能力。Android 后台访问受系统限制，恢复焦点时重试过期清理。Linux 只构建，不开窗；Android 与 Mac 尚待实机核对。

## 2026-11-08 共用详情命令菜单

EntryDetailMoreMenu 直接分发 AppCommand。Mac 复用窗口注册表，文档宿主接入同一注册表合同，暂保留密码生成菜单入口。Linux 只构建，不开窗。

## 2026-11-08 共用条目分页与计数

sortWorkspaceEntryPage 统一排序后分页与超出末页的回退，EntryListFooter 统一计数和按钮。查询仍先收集同一 Rust 修订下的有界投影。Linux 只构建，不开窗。

## 2026-11-08 共用工作区条目分段列表

列表外观与分段生成共用，Mac 保留既有分页和输入接线，文档宿主仍按已收集的结果显示计数。Linux 只构建，不开窗。

## 2026-11-08 共用详情字段复制

bridge/entry_field.dart 的 copyEntryField 统一 Rust 字段读取与平台交接时机。平台剪贴板保持既有生命周期。Linux 只构建，不开窗。

## 2026-11-08 共用选中条目自定义图标

decodeEntryIcon 处理详情投影中的自定义 PNG，EntryAvatar 保持统一视觉规则。列表仅复用当前选中条目的自定义图标，与 Mac 当前行为一致。Linux 只构建，不开窗。

## 2026-11-08 共用详情字段显示规则

字段展示策略集中在 vault_detail_field.dart，两个宿主复用同一规则及读字段桥接。复制回执和 UI 状态仍各自管理。Linux 只构建，不开窗。

## 2026-11-08 共享条目详情头部

两个宿主通过 EntryDetailHeader 提供动作和条目信息，编辑资格仍来自会话。菜单内容暂由各宿主按支持的命令提供。Linux 只构建，不开窗。

## 2026-11-08 共享工作区分栏测量

VaultWorkspacePanes 按共享 VaultWorkspaceLayout 应用分栏尺寸；调用方只传可见内容和可选分隔器。工作区内容与命令容器仍分开。Linux 只构建，不开窗。

## 2026-11-08 共用浏览位置恢复格式

VaultNavigationLocation 是共享浏览位置格式。Mac 沿用授权来源键，文档宿主沿用私有元数据目录及根 UUID 键，因此相同根 UUID 的副本共享记录。Linux 只构建，不开窗。

## 2026-11-08 启动恢复遵循共享偏好

启动恢复通过 AppPreferencesController.restoreRecentOnStartup 等待初始偏好。VaultEntryUseCase.loadRecent 仅在初始入口传 restoreOnStartup。文档设置显示恢复最近库，导航恢复仍由能力区分。Linux 只构建，不开窗。

## 2026-11-08 Linux 接入 Rust 新建事务

Linux 为 VaultCreationAccess 注入文档通道，使用现有 creation scope C ABI；DocumentVaults 在独立可撤销 host 上运行共享创建事务。Android 当前仍走加密暂存发布。Linux 只构建，不开窗。

## 2026-11-08 新建密码库的目标授权接口

bridge/vault_creation.dart 显式接收平台组装中的 VaultCreationAccess。Linux 下一步复用现有输出目录描述符适配和 Rust creation scope ABI，再从文档宿主接线。Linux 只构建，不开窗。

## 2026-11-08 新建密码库的生命周期撤销

文档宿主追踪创建期间的 Rust host 和暂存句柄，生命周期撤销时释放。Android 拒绝已撤销的暂存发布和迟到回执；已经开始的 SAF 写入仍受提供方语义限制。Linux 新建尚未接通。Linux 只构建，不开窗。

## 2026-11-08 Linux 附件导出授权

Linux 文档通道经既有 C ABI 注册附件导出目录描述符，释放请求绑定 host 和 registration。没有新增原库写入路径。Android 尚未接入导出授权。Linux 只构建，不开窗。

## 2026-11-08 共用附件导出授权接口

附件导出桥接只依赖类型化授权，Mac 继续使用既有目标选择和原生注册。文档宿主在注册平台适配器后通过同一共享附件面板调用。Linux 只构建，不开窗。

## 2026-11-08 备份读取授权接口

BackupReadAccess 在平台组装中注入，备份列表不直接调用 Mac 通道。打开请求使用类型化会话；读取与验证继续经 Rust。Linux 只构建，不开窗。

## 2026-11-08 共用验证码刷新规则

验证码读取重试和倒计时位于 bridge/totp.dart，Mac 和文档宿主使用同一实现。各工作区负责生命周期接线、状态呈现和撤销。Linux 只构建，不开窗。

## 2026-11-08 共用验证码复制流程

bridge/totp.dart 的 copyEntryTotp 负责复制取码和会话/有效期结果，宿主只注入剪贴板交接。显示刷新定时器仍分别管理。Linux 只构建，不开窗。

## 2026-11-08 共用验证码面板

entry_totp_panel.dart 是共用的显示和操作组件；main.dart 与文档宿主暂各自管理刷新和复制生命周期。Linux 只构建，不开窗。

## 2026-11-08 共用附件面板

文档宿主在会话导航器内打开 AttachmentsDialog。Mac 继续注入既有的导出与编辑动作；Linux 和 Android 尚未接入导出授权。Linux 只构建，不开窗。

## 2026-11-08 共用条目历史面板

文档宿主在会话导航器内打开 HistoryDialog，路由销毁时清理字段控制器。Mac 保留现有恢复、删除与剪贴板路径。附件预览仍使用独立组件。Linux 只构建，不开窗。

## 2026-11-08 共用历史与附件查询

RustVaultWorkspaceAccess 通过 bridge/history.dart 与 bridge/attachments.dart 读取历史和附件。文档宿主仍有独立历史和附件展示，后续应复用 Mac 面板。Linux 只构建，不开窗。

## 2026-11-08 共用当前密码库设置表单

VaultWorkspaceAccess.settings 返回和 Mac 相同的 VaultSettingsSnapshot。文档宿主把设置弹窗放在会话导航器内，锁定时随会话销毁。安全写入资格尚未接入。Linux 只构建，不开窗。

## 2026-11-08 共用网址命令与应用外层主题

bridge/website.dart 的 openEntryWebsite 统一票据准备及调用，平台端保留原有票据消费与系统浏览器交接。文档宿主的应用外层与 Mac 共用 KeepluneTheme，进入工作区后继续使用共享石板蓝灰主题。Linux 只构建，不开窗。

## 2026-11-08 统一写入命令的文件授权

写入相关桥接函数必须显式接收 SafeWriteAccess。正式入口从 PlatformServices 注入，既有桥接测试显式传入 Mac 通道替身。Linux 和 Android 尚无合格写入适配，下一步是文档宿主的授权与 Rust 发布接入。Linux 只构建，不开窗。

## 2026-11-08 安全保存的宿主能力端口

safe_save.dart 已与具体 MethodChannel 解耦，宿主能力位于 platform/safe_write_access.dart。Mac 在平台组装中注册既有适配器。后续继续 Rust 文档写入范围与验证，不能直接覆盖用户原文件。

## 2026-11-08 统一选库命令分发

选库命令使用 action_registry.dart 的类型化参数入口，内容窗口共用 RecentVaultPicker。安全写入仍受文档发布和恢复门禁限制。Linux 只构建，不开窗。

## 2026-11-08 Linux 系统锁定事件

Linux session_events.cc 只负责订阅 logind 并转发信号，Flutter 文档入口和 Android 可见性事件共用撤销方法。实际桌面锁屏、休眠尚待验证。Linux 只构建，不开窗。

## 2026-11-08 收藏与最近使用持久化

文档宿主复用 LocalEntryMetadataRepository。DirectoryEntryMetadataStore 在平台提供的私有目录进行版本核对、原子更新和会话检查；macOS 保留原安全书签身份及旧记录读取。Linux 只构建，不开窗。

## 2026-11-08 共享标签筛选

标签筛选 UI 位于 vault_sidebar.dart，三端继续使用 typed Rust 标签查询。收藏、持久条目元数据及安全写入仍待迁移。

## 2026-11-08 共享条目查询与最近使用

条目分页和本地 ID 筛选集中在 workspace_entry_query.dart，Mac 仍使用既有持久元数据，文档宿主最近使用当前为会话级。接续迁移收藏、持久记录、标签及命令。

## 2026-11-08 共享侧栏与分组折叠

侧栏行和折叠遍历位于 vault_sidebar.dart。后续继续统一侧栏命令和工作区会话。Linux 只构建，不开窗。

## 2026-11-08 共享工作区导航

工作区可见分栏由 VaultWorkspaceLayout.visiblePanes 决定，WindowNavigationController 管理展示导航。文档会话对导航提供独立 ProviderScope，锁定后销毁。Linux 使用 --build-only。

## 2026-11-08 共享条目列表入口

列表标题和搜索排序由 EntryListHeader 共用，Mac 原生搜索输入通过注入的包装器接入。后续构建使用 scripts/run_linux.sh --build-only，不启动到前台。

## 2026-11-08 共享详情结构

详情公共分区和更多菜单位于 entry_detail_layout.dart。保留原有附件、历史、密码生成和桌面可编辑命令，下一切片继续合并列表和工作区命令。

## 2026-11-08 Linux 共享应用设置

Linux 已使用 JsonPreferenceStorage 接入现有 PreferencesDialog 与应用偏好控制器。后续继续合并工作区页面和命令，并逐项补齐剩余平台能力。

## 2026-11-08 Linux 详情系统操作

Linux 复用 ChannelSensitiveClipboard 与 ChannelWebsiteLauncher，由 GTK 宿主提供系统交接。保留 Rust 网址票据合同。后续继续 Linux 偏好与其余标准系统适配，并合并剩余工作区。

## 2026-11-08 共享工作区主题与详情字段

工作区主题由 KeepluneTheme.workspace 构建，详情字段由 VaultDetailField 绘制。Linux 仍需接入平台能力，再合并工作区剩余页面及命令。已实现，待用户验证。

## 2026-11-08 条目头像

共用 EntryAvatar 根据显式类型和用户名选择登录图标。合成库无需重新生成。已实现，待用户验证。

## 2026-11-08 共享选库与启动恢复

选库和启动恢复见 vault_open_flow.dart。平台只提供系统选文件、重开和记录存储；macOS 保留已有安全书签和恢复会话，Android 保留持久 URI 授权，Linux 保存本地文件位置。Linux 的合成库重启已验证，跨平台实机仍待用户验证。

## 2026-11-08 共享工作区分栏

三端分栏容器和宽度规则集中在 vault_workspace_layout.dart。下一切片继续从 macOS 迁移各栏内容与命令，保留分隔条拖动、会话撤销和保存恢复流程。

## 2026-11-08 统一响应式工作区

macOS、Linux 和 Android 共用一套 Flutter 密码库工作区。单栏、双栏和三栏由实际可用宽度决定。Rust 会话与平台能力决定能否执行编辑、保存和系统操作，只读是一种会话能力，不对应另一套界面。各宿主继续负责各自的原生窗口和系统适配。 现有 macOS 桌面工作区与文档工作区是待合并路径。先把现有桌面命令和会话能力接入共同工作区，再移除旧页面路径，保留草稿、保存、恢复与锁定撤销合同。
以现有 macOS 正式工作区的布局、信息层级与交互为产品基准，从中提取跨平台 Flutter 内容。Android 使用同一页面在窄宽度下的布局，Linux 同样按实际宽度选择栏数。


## Linux 窗口视觉对齐

Linux runner 的窗口图标从 macOS 正式 AppIcon 资源打包，首次窗口大小与 macOS 默认值对齐。已实现，待用户验证。

## 2026-11-07 Linux 正式入口

Linux 正式入口为 `bash scripts/run_linux.sh`。GTK 选择文件，Rust 文档会话只读，Flutter 复用共享工作区。已实现，待用户验证。后续平台接线不得绕过现有保存、备份和撤销合同。

## 2026-11-07 Linux 设计稿

独立设计稿支持 macOS 和 Linux，从根目录执行 `python3 scripts/run_design_gallery.py`。Linux 的用户级工具链配置及日志位置见 [设计稿说明](../../tools/design_gallery/README.md)。Linux Release 已在 CachyOS x86_64 启动，已实现，待用户验证。

## Keelune 文案与启动入口补齐

当前本地应用和设计稿分别写入 /tmp/keelune.{stdout,stderr}.log 和 /tmp/keelune-design.{stdout,stderr}.log。更名前的发布与验收记录保留当时的应用和日志路径。已实现，待用户验证。

## 2026-11-07 Keelune 更名

正式应用和设计稿的显示名称、macOS 构建产物及启动入口统一为 Keelune。沿用原有平台应用标识、原生接口、持久化键和密码库字段，以兼容既有数据与授权。根 README 按 V1 规格重写。已实现，待用户验证。

## 设计稿交接

界面设计从 `docs/design/FLUTTER_DESIGN_HANDOFF.md` 接续；稳定原则见 `docs/design/KEEPLUNE_UI_GUIDE.md`。先按用户任务与真实窗口约束重新评审 Token、组件和页面，不从旧预览推定定稿。

欢迎、解锁和条目详情已按设计稿迁移至正式 Flutter 页面，待用户验证。入口继续接收宿主命令与平台安全输入；桌面和文档宿主共用详情布局，各自沿用已接通的会话能力。

桌面条目浏览和编辑共用详情标题区、内容宽度与字段分区，设计稿同步。编辑时在页首直接修改条目名，登录信息和备注保持原有布局。原生安全输入、草稿和保存继续走现有命令。已实现，待用户验证。

条目页首用逐级路径标出所在分组，浏览态将「编辑」与收藏、更多操作分组呈现。已实现，待用户验证。

桌面三栏工作区统一采用石板蓝色组。侧栏、列表标题、条目和详情按语义角色设定字号与字重，列表与设计稿共用行样式。已实现，待用户验证。

条目阅读详情改为限宽的登录信息、备注和其他字段分区。桌面与文档入口和设计稿共用详情组件，宽窗字段同行，窄窗标签上移。已实现，待用户验证。

条目列表行的选中和悬停底色由行内 Material 绘制，随滚动区域裁剪，待用户验证。

详情对登录类型或有用户名的条目明确标出未填写的密码。桌面和文档入口共用显示规则，合成条目定向 Widget 测试已通过，实机待用户验证。

## 2026-11-04 Android 解锁刷新

Android 每次解锁重新读取当前已授权文档，成功后替换旧加密缓存。刷新失败显示重新选择提示，锁定或切换后撤销在途结果。已实现，待用户验证。V1 验收仍为 30/37。

## 2026-11-03 内容能力接续

移动工作区新增字段/历史复制、一次性密码与复制、共享生成器内嵌预览/复制、文本附件预览。设置复用PreferencesForm并按已接能力显示外观/密度/闲置/剪贴板，PreferenceStorage持久化。SensitiveClipboard在Android敏感标记/所有权期限清理，恢复前台重试；macOS适配既有窗口代际通道。DocumentPublication仅有条件发布/核对/撤销合同，无未经验证的SAF覆盖写入实现。下一步仍需Rust权威候选/发布接续和平台文件能力，不能让Dart/Kotlin以直接写URI绕过F2。网址已接EntryWebsiteLauncher与AndroidJNI消费既有Rust一次票据；编辑、新建条目、回收站、附件导出、备份恢复及iOS接线尚未完成，见TASKS顶部；固定30/37、7未验收。

## 2026-11-03 移动工作区接续

移动入口已从欢迎/解锁后的静态标题占位改为Rust查询驱动工作区。读取端口为application/vault_workspace_access.dart，响应式内容位于vault_workspace_page.dart；双端共用EntryListRow/entry_order。详情字段、历史字段按需读取、会话撤销；锁定移除嵌套导航及浮层。尚未完成文档安全回写、编辑/新建、受保护复制、导出与设置修改；当前不展示这些无效动作。桌面旧详情/编辑仍需合并共享，不能宣称全部适配完成。接续执行TASKS顶部共享工作区队列，先打通安全回写，不另建Android/iOS业务页面或绕过Rust保存规则。固定30/37、7未验收。

## 当前用户要求：本地运行供用户测试（2026-11-02）

26724df文件访问失效提示/重新选择按钮已完成本地Release构建，运行路径为apps/desktop/build/macos/Build/Products/Release/Keeplune.app。Applications中的Release94正常退出但未替换；本地运行同为0.1.0(94)，请以进程路径区分，不能凭版本号推断包含修复。stdout/stderr分别/tmp/keeplune-local-release.stdout.log、.stderr.log，构建/tmp/keeplune-local-release-build.log。用户接手操作，不主动读取真实库或代做GUI验收，日志不提交。测试期间保留本地包，结束后再正常清理。

后续修复遵从这一工作流，不自动安装Applications。未运行完整测试，固定30/37、7未验收保持。

## 用户请求Release94交付（2026-11-02，最新）

Rust/Flutter Release构建与打包完成，0.1.0(94)已替换~/Applications/Keeplune.app；未运行时更新，旧包/build包移Trash，未启动应用、未做功能验收。交付为本机ad-hoc签名，未公证/真实Touch ID验收；zip和事实见current-application-installation.json。用户验收清单见release94-user-acceptance.md。只有本次构建打包重新授权，持续测试/GUI仍按用户自行验收，不因自动续接恢复。固定30/37、7未验收保持。

## 当前接续入口（2026-11-02，实现优先）

先读[current-implementation.md](current-implementation.md)：停止主动验证后的实现汇总、现有源码入口与固定7项未验收范围。TOTP typed UI/图片三入口、附件文本预览、分组拖放与分页协调、栏宽持久化、自定义字段保护/重命名均已写入代码，待用户验证，不要按下方旧“下一步”重复开发。用户仍要求不运行测试/分析/构建/GUI/审计；不自动更新应用。

## 2026-11-02 历史快照：平台真实接线与当时下一步

以quick-unlock-platform-integration.md为最新合同。当前源ABI27/FRB2，Release90编译/本地签名通过但未启动或安装，app已注销移Trash；正式仍65。Core36、Native247/4 ignored、严格Clippy、最终Foundation70/347.463s通过，三个child由父运行、joint由Foundation显式运行。旧357.156s绿测随后发现跨process缓存漏洞，不当最终证据。

Native C workspace/FD+callback已实际接在CoreBridge primary认证前；系统桥通过真实Swift内存backend与Rust/真实KDBX联合验证，未真实Keychain/biometric。最终认证必须经过Store exact-current磁盘锁→Core host/config→provider delivery门，不准退回缓存；host弱引用避免cleanup持有循环。详证据目录quick-unlock-platform-2026-11-02。

直接下一步：Rust typed query/enable/disable/quick/cancel组合现workspace和registration::operation，快速结果先挂普通unlock attempt owner再FRB返回，复用原writer准入/activateUnlocked与lostACK回收；认证材料不出Rust。设置preferences_dialog.dart现quick区接真实当前库状态，quickUnlockAvailable目前只有LAContext能力不是Enabled；settings引擎不建第二host，Swift只转发。锁定页有真实配置才加Touch ID动作，主密码始终可用，取消/失败不反复弹框、不暴露cleanup。补冷启动精确协调/外部改密及正确profile真机验收，固定30/37、7未完成。不要重复开发本轮Core/平台port，也不把ad-hoc构建当真实系统许可。

## 2026-11-02 Core快速source认证已验证

Core36定向与严格Clippy通过，见quick-unlock-source-authentication.md。普通source流程已提公共预算/快照/发布；快速认证要求Enabled+Committed，KDF后必须走Store exact-current磁盘租约再进host→config→provider delivery门，不能用缓存或仅认证前load授权。provider-only取消与所有错误回执均精确拒/回收新token，普通主密码fallback仍可。平台实际接线、70阶段Foundation/Release90共同候选证据在后续平台记录，不用本Core小项关闭F-04b；固定30/37、7未完成。

## 2026-11-02 最新已验证：配置归属、认证见证与改密撤销

已实现持久配置owner/Disabled-Enabled-RevocationPending、真实改密接受点接线；发现并修复旧主密码会话跨host重标版本漏洞。Native须在unlock前attach配置，KDF前捕获且发布session时同owner门复核；认证后bind不补权，prepare/在途/Committed/enable全程检查。所有bound改密（含None/Disabled）接受前持久推进generation，旧generation在途和未配置receipt精确清理。只有完全unbound产品改密不新增配置IO。

Core24、Native完整241（2个ignored入口由父实际调用）和全特性严格Clippy已通过；真实KDBX六场景及独立KeePass新密开/旧密拒通过。最终Foundation67/348.960s通过，证据位于evidence/quick-unlock-configuration-2026-11-02/；两轮Clippy失败及修正后的结果均保留。源码冻结后未再修改实现，不重复同一验证。见quick-unlock-configuration.md。

下一步接Native私有配置/日志scope与preauth attach、C系统原bytes回调及取消/生命周期、typed Flutter开启/禁用与主密码回退，再做正确profile的真实系统/硬件验收。仍无产品快速解锁开启、真实Keychain操作或安装，固定30/37完成、7未完成。

## 2026-11-02 最新接续：持久日志已完成有限验证

以本段更新下文历史“无跨进程日志/Swift裸delete”描述：Core持久Intent/Committed/Retired、Storage真实macOS私有文件后端和Native固定payload/owner协议已实现，Swift操作必须携带owner，无条件删除路径已删。默认16/可写16、Native provider5、macOS文件5（含父测试实际运行的三次直接退出子进程）、严格Swift注入及verifier3通过；Foundation67/338.013s、严格全特性Clippy通过。详见quick-unlock-durable-journal.md、quick-unlock-journal-storage.md、quick-unlock-keychain-ownership.md与progress.md。没有真实Keychain/生物识别/C或FRB产品接入，不设Enabled。

下一步：稳定source配置索引实现Disabled/Enabled/RevocationPending，确保同source唯一Enabled；credential version只用非秘密随机值/计数，不得把密码摘要或预KDF派生值落盘。修改主密码在接受新文档之前持久写RevocationPending，并在同Core接受门禁内禁用旧快速能力；失败保留可恢复修改，后台精确清理旧owner。enrollment receipt本身不等于Enabled。save-as新source不复制配置，普通lock不删除已登记配置。随后接C取消/原bytes系统桥、typed Flutter开启/回主密码与正确profile真机验证。固定30/37，7未完成；正式65保持。

## 2026-11-02 当前接续

Core登记所有权已实现并通过默认11/可写11及Foundation67/336.505s：随机record、exact来源/epoch/generation/revision、typed验证/幂等receipt、lock/cancel迟到清理、有界process-owned债务及foreign不误删。见quick-unlock-enrollment.md；不是inspect-only，也不设configured。下一步必须跨进程日志与稳定库身份/credentialgeneration配置owner、改密撤销，再接Native rawbytes/provider真实readback与请求取消、typed UI和profile真机。薄Swift裸delete仅在Rust证明per-request所有权后可用，不能直接满足foreign清理合同。旧创建/放弃等源码路由已清零，A-05余9入口为产品矩阵勿重复迁移；正式65不覆盖，固定30/37、7未完成。

新摘要路径独立KeePass/KeePassXC六组（三KDF×两cipher、password-only 4.1）已通过语义/历史附件/独立重存与原件不变，普通24组也另行回归通过；dev-only probe不进产品，见quick-unlock-interop.md。4.0与真实系统/生命周期不由此证明，Core登记另项见上，固定30/37、7未完成。

F-04b Rust认证材料基础已通过默认1/local-write3及Foundation67/330.509s：独立Zeroizing owner、MasterPassword/QuickUnlock/Other来源、one-shot提取、原KDF摘要解锁与readonly不升权，stage/改密不复制登记能力。见quick-unlock-authentication.md。未接Native/FRB/UI，下一步必须Core-owned准确来源/epoch/generation/revision登记与撤销/未知回执合同，再接已验证的窄OS provider/typed UI和真机profile；4.0只做头拒绝，快速路径独立互操作仍需补。勿把两底层切片声称已启用产品功能；固定30/37、7未完成。

F-04b新增独立BiometricKeyStore（DP/current-set/ThisDeviceOnly/add-only/原bytes同步借用/精确删除），strictSwift6/macOS12编译及memory-only harness、verifier3测试通过；未接产品/ABI、无真实Keychain或生物操作，单store成功不算配置完成。见quick-unlock-provider.md。后续仍须Core来源/生命周期/登记撤销、typed UI与正确签名profile真实合成库验证；不扩Swift业务。已有AppleDevelopment identity，两标准profile目录0不能推断所有Keychain不可用。固定30/37、7项未完成，正式65不覆盖。

编辑/新建亦先自动完成已提交保存；附件新增/删除与历史恢复/删除在确认时按所见exactrevision自动存旧修改再执行唯一新操作，浏览不写盘，版本变更需刷新；相关63/全量Flutter1309/analyze通过，见entry-prerequisite-save.md。三批新增前置分支尚未构建/实机联合验收，不把自动化当GUI证据；后续集中一次候选验证，正式65不覆盖，固定30/37、7未完成。

移动/回收站/批量操作入口现同样自动safe-save已提交修改，不再请用户先保存；选择/来源/会话等待后复核、失败停止及永久删除确认/备份保留。相关49/全量Flutter1287/analyze通过，新增分支GUI待补；见organization-prerequisite-save.md。后续继续编辑/附件/历史入口简化，不重复这些三路及设置入口，不声称全产品已简化完成。

当前密码库设置入口已复用原自动保存门禁，删除unsaved禁用分支与先保存提示；相关39/全量Flutter1278通过，新增前置保存分支GUI/VoiceOver待补，勿重建旧按钮。见automatic-save-before-vault-settings.md。上一提交6eab82b已修三个锁ctutils与vendor测试Tokio漏洞，在线复扫、Foundation67及24组独立保真通过，详见dependency-audit.md。正式65不覆盖，隔离89设置窗口仍为待人工朗读使用，固定30/37、7项未完成；优先继续其他入口简化/原缺口，旧文本所称已完成路径不要重复实现。

## 候选79任务流程简化接续

常驻授权action已从UI/Dart/Native实删；普通另存一次幂等finish重试；手动备份自动保存已提交exactrevision再备份；三路输出核对先原能力/自动恢复bookmark。Flutter1222/Foundation66/216.912s与79实际备份自动续存、另存冷开、6独立完整比较通过。ABI26/FRB2未变，正式65不覆盖。完整check scope失效/丢ACK桌面注入、异常“检查结果”任务重试语义仍待原A-05/B-06/G收口；不要重建已删除授权按钮。见product-operation-simplification.md，固定30/37、7项未完成。

## 2026-11-01 最新用户产品纠正（高于下面历史验收步骤）

所有功能以简洁任务流程为准，参考1Password；能安全自动完成的内部步骤不交给用户。普通解锁“四选一恢复”已删除，原件未变的已提交修改自动typed恢复+一次安全保存，失败留可用内容。真实外改才冲突，用户主动选取无原件内容后才新位置。候选78/ABI26实际验证通过；正式65未自动覆盖。见automatic-save-resumption.md、interaction-simplification.md与最新progress。旧A-05bb关联原件正常copy四选流程停止验收，不要为了旧矩阵重新增加按钮；后续对应合同从真实冲突/无原件来源验证。全产品审计4项仍在原任务范围，固定30/37、7未完成。

# Keelune V1 — 开发 Agent 执行交接

当前可勾选的实施任务和阶段进度见 [TASKS.md](TASKS.md)。每完成一项可独立验证的小任务，更新证据并单独提交、推送；不要把阶段性实现误标为 V1 验收通过。
下文 A–G 是职责分批，不要求接手者重复已完成项或机械按字母顺序开发；以 `TASKS.md` 的当前优先队列和实际阻断风险选择下一项。

## 你要做什么

在现有仓库上实现或重建一个符合 `Keelune_V1_SPEC.md` 的 Flutter + Rust 本地 KeePass 客户端。规格本身是批准的设计基线；仓库已有部分功能切片及验证记录，具体状态以 `TASKS.md` 和 `progress.md` 为准，不能推定完整 V1 已实现。

**阅读优先级**：`Keelune_V1_SPEC.md` > 本文 > 当前仓库中的旧 UI 与历史实现。当前用户明确允许：能安全复用就复用，不值得维护就重写；不要为保留旧设计牺牲目标。

## 不可更改的已决策项

2026-10-30 用户确认的实现边界：**Flutter 全部内容界面/表单/导航/交互；Rust 全部密码库业务状态/校验/修改/保存/恢复规则，通过类型化 FRB 提供能力；Swift 仅 macOS 窗口和系统能力适配**。现有 SwiftUI 设置页和 Swift 业务流程不是继续扩展的范例，须逐步迁移并删除旧路径，不能只换画面而保留两套协调逻辑。具体迁移和验收见 [architecture-boundaries.md](architecture-boundaries.md)；Native Window First 仍适用于系统窗口与控件能力，不要求内容页使用 SwiftUI。

1. 名称：Keelune；已认可的是最初深海军蓝 + 银白月牙 + 钥匙孔 + 蓝色波浪/星光的高质感图标。不要重新生成极简青绿 Logo；附带参考 PNG 是低分辨率**参考**而非正式 App Icon。
2. macOS 首发；Linux、Android 后续，整体架构通用；macOS 全 UI 以 Apple HIG 为主。**系统原生标题栏、交通灯、菜单和窗口行为优先**。
3. 2026-10-30用户反馈后采用稳定窗口尺寸：启动恢复主窗口大小，欢迎/解锁/锁定只换内容，不随状态自动resize；认证表单居中限宽，手动调整的窗口大小保留。主窗口三栏；窗口仅显示人类可读库名，不显示 `.kdbx`、Logo 或“已解锁”；不要在 Toolbar 和列表重复搜索框。
4. 技术栈：Flutter + Riverpod + flutter_rust_bridge + Rust，KDBX 第三方库 `sseemayer/keepass-rs`。不重新做技术栈优选，不自行重写完整 KDBX 引擎。
5. V1 单个本地 KDBX，主密码解锁。编辑草稿明确保存后自动安全写 KDBX；没有第二次“保存密码库”步骤。
6. 保留 KDBX 原生 `HistoryMaxItems`（新库默认 10）和 `HistoryMaxSize`（新库默认 6 MiB）；读取既有库时不覆盖原参数。
7. 自动备份新库默认开启，最多 12 份；按日常每日快照 + 高风险操作前快照，按时间分层轮换。手动备份不参与轮换。
8. 条目模板只是 UI 初始字段。收藏、最近使用为本地元数据；标签、分组、历史、回收站在 KDBX 中。
9. 保存失败保留草稿；外部修改不静默覆盖；锁定时禁用秘密操作；未知 KDBX 元数据不能默默损坏。

## 先做的事

**不要直接开始堆页面。**

1. 检查仓库内容、当前依赖/锁定版本以及现有 Flutter/Rust 桥接；列出能复用的模块与需要删除重建的旧 UI。
2. 构建兼容性 fixtures：KeePassXC 创建并含深层分组、Protected 字段、附件、历史、TOTP、回收站、标签的 KDBX；验证 Rust 读取→修改→加密写入→KeePassXC 再读取。
3. 确认 Rust 后端能在不丢失未知数据的前提下实现目标操作；凡 KDBX 4.1 写入不安全的情形进入明确的只读/阻断策略。
4. 建立 macOS 原生窗口宿主和最薄的跨平台抽象，之后才进入 Flutter 三栏 UI。
5. 用真实 macOS 运行截图和 P0 测试来驱动迭代，不以 mockup、DIL 演示、Widget 单测代替实机验收。

## 初始模块拆分（以职责而非文件数为准）

```text
app/
  ui/                      # Flutter Widgets, design tokens, navigation, drafts
  application/             # Riverpod state, ActionRegistry, command orchestration
  bridge/                  # typed FRB contracts and adapters
core/
  domain/                  # Vault/Entry/Group/History models and invariants
  services/                # unlock, generator, TOTP, mutation, persistence, backup
  infrastructure/kdbx/    # thin keepass-rs adapter, no second KDBX engine
platform/
  macos/                   # native NSWindow/Toolbar/Menu/FileCoordinator/security
  capability_interfaces/  # capabilities for later Linux/Android
```

此目录只是建议；已经存在更清楚的模块划分可沿用。

## 实施批次与每批交付

- **A — 核心可靠性**：真实 KDBX 读写、元数据与未知字段往返、安全保存、错误类型、测试报告。
- **B — macOS 窗口 + Shell**：原生标题栏/Toolbar/Menu、主题/Accent、三栏/窄窗、搜索与键盘选中、实机截图。
- **C — 单条目闭环**：创建/编辑草稿、Protected 字段、附件、历史，成功/失败场景。
- **D — 内容组织**：分组、标签、收藏、最近、回收站、多选、批量事务、Undo/Redo。
- **E — 备份与冲突**：自动备份份数/时间轮换、恢复、外部修改发现、故障注入。
- **F — 实用工具/设置**：安全随机密码生成器、TOTP、独立设置窗口、条件性生物识别。
- **G — 验收**：Apple HIG 真机、KeePassXC 跨客户端互操作、P0 验收矩阵。

每批完成时输出：变更的路径、已验证的行为、测试结果、真实截图、尚存风险；不把构建成功当成产品完成。

## 开发 Agent 禁止行为

- 不得改品牌风格为青绿扁平；不得制造假的 macOS 标题栏/交通灯。
- 不得显示 `.kdbx` 扩展名或“已解锁”作为正常状态的固定标题信息。
- 不得把 `HistoryMaxSize` 取消或替换成自创的附件上传限制。
- 不得把自动备份变回“每次保存就备份”；默认不采用机械最近 N 次备份轮换。
- 不得自动将既有库的 KDBX 元数据改成 Keelune 默认值。
- 不得把用户每次浏览、收藏、最近使用写回 KDBX。
- 不得以“已经显示 UI”为由声称数据保存/恢复已打通。
- 不得记录主密码、OTP 秘钥、Protected 值到日志/Crash 事件或应用配置。
- 不得绕过外部修改冲突检测或静默覆盖原文件。

## Definition of Done

`Keelune_V1_SPEC.md` 第 15 节中所有 **P0** 测试通过，KDBX 往返测试与保存故障注入有可复现报告，macOS 原生窗口和完整流程能在实机稳定运行；其余风险已在 Release Notes 中披露。否则只称为阶段性实现或技术预览。

## 当前交接快照（2026-11-01）

### 已验证完成

| 阶段 | 状态 |
| --- | --- |
| A-03 KDBX 互操作矩阵 | 完成：深层分组、附件、历史、TOTP、标签、回收站、XC 4.1 四凭据、XC 重存 18 组 KDF/cipher |
| B | 深色/全屏/高对比主题/150% 缩放/语义/live region/快捷键/方向键/焦点顺序；B-06ai 原生搜索 AX 名称及锁定撤销通过，VoiceOver 仍缺 |
| C | 新建与既有条目字段/附件原子提交、任意模板字段增删/撤销及实机保存通过；C-06 已收口，完整 P0/Sandbox 仍归 G 阶段 |
| D | 分组闭环、标签继承/编辑/筛选、收藏/最近、批量回收站/移动/标签/复制、撤销边界；D-07多选及D-05持久化逆向事务已通过；19场景126独立快照、实机18份完整比较与Release27交付见structural-undo-acceptance.md |
| E | 自动备份、浏览、校验、恢复、失败矩阵、冲突 |
| F-01/F-02/F-04 | 密码生成器、TOTP、生物识别条件性不启用决策 |
| G-02a–f | 证据索引、安全/性能审计、全量验证入口、12 张截图、Release 归档/签名校验 |

### 仍未完成

- **A-04已于2026-10-31通过有限关卡**：四模式×8阶段32例、当前ABI10资格、独立保真/未知拒写、ENOSPC/外改/备份失败及pre/post主GUI组合，见A04-write-recovery-acceptance.md。不要重复旧泛化缺口或新增算法×阶段×GUI笛卡尔积；完整G关仍开放。
- **A-05**：单静态库FRB已接HostState、列表/分组、详情/字段、历史/附件/TOTP/生成器、修改/普通保存/主密码及条目工作区等合同；旧详情/字段待迁说法已过期。main ABI17，普通另存/文件切换及备份浏览/校验typed、所见文件/目录/revision恢复保护见typed-backup-browser-contract.md。普通/恢复解锁已由A-05ao/ap迁typed；整库备份恢复及已保存记录清理已由A-05aq/ar迁typed并删除Swift旧路由；创建、私有恢复副本/记录管理/导入仍待收敛，普通另存与文件切换已由A-05ax验收；Swift平台能力保留。具体以frb-gap.md与最新进度为准，父项未关闭；
- **B-06**：PRD逐屏视觉与旧入口清理、真实VoiceOver/完整焦点链仍缺；B-07于2026-10-31完成Riverpod/ActionRegistry有限闭环，见command-registry-acceptance.md；
- **D-06** 已补齐：收藏/最近使用逐页读取全库摘要；真实 GUI/Sandbox 验收仍归 G 阶段；
- **F-03/F-04b**：设置功能入口已实现，当前库设置四类有限故障/接受前冲突已由F-03x/y完成；仍缺主密码GUI完整失败/冲突、设置持久化联合复核及真实辅助功能；快速解锁仍有规格§3.3可选择实现与当前禁用决策的差距。不要把旧“设置未实现”重新列为开发任务；
- **G-01/G-02**：全部 P0、人工 GUI、真实 Sandbox、完整安全/性能审计、Developer ID 签名/公证与正式安装。

需要人工/系统授权的步骤见 `blocked-acceptance.md`。

### 验证基线

```bash
python3 scripts/verify_release.py --full
```

历史完整运行结果：通过（fmt、workspace tests、Flutter analyze/test、12 张证据、clippy all-features、Foundation）；随后源码已有新的 FRB/HostRegistry 提交，不能把该历史结果当作当前 HEAD 的全量验收。最新备份切片为全量775项Flutter、最后23项视觉定向/analyze和Foundation68通过；真实恢复及最终列表视觉见typed-backup-browser-contract.md。上述仍不是完整V1验收。

### 环境注意

- 正式应用可能正在运行，路径为 `~/Applications/Keelune.app` 或更名前的 `~/Applications/Keeplune.app`；不要强制退出或修改其数据。
- 所有实机验证使用隔离 Release + 合成库；隔离 `.app` 用后终止、注销、删除。
- 不提交构建产物、真实库、密钥或凭据。

### 2026-11-01接续更新（候选55）

普通和恢复解锁都已typed，勿重写旧Swift unlock/restoreUnlock。ABI14、Native36/113/Foundation66、Flutter812及最终24/analyze；54真实恢复保存/独立完整比较与55相同Rust/Native资格，见typed-recovery-unlock-contract.md。A-05aq整库恢复已在56完成typed/冷态授权/重开，Native117/Foundation66、Flutter828及最终preferences22/analyze、exactcipher与2独立完整保真通过，见typed-backup-restore-contract.md。继续A-05打开/创建、私有恢复副本/记录管理、另存/文件切换；B/F辅助功能和完整G关仍开。固定30/37、7项剩余，正式安装版本以current-application-installation.json为准。

## 2026-11-01：已保存记录清理接续

A-05ar已完成cleanup_saved_recovery与源独占ticket，删除旧Swift清理规则；ABI14不变，Native124/Application78/Foundation66、Flutter840/analyze、57自然冗余记录冷开自动归档并继续普通解锁/最终冷开、exact归档和原cipher不变及2完整独立比较通过。见typed-recovery-cleanup-contract.md。继续创建、另存、私有恢复副本、丢弃/恢复记录管理等剩余路径；不要重写已迁的普通/恢复解锁、备份恢复与本次清理。父A-05及B/F/G仍开，固定30/37、7项剩余，正式安装见current-application-installation.json。

## 2026-11-01：附件导出接续

A-05as已交付候选58的typed附件导出，Swift旧exportAttachment业务已删；主ABI15/OutputScopePort1，readonly不需writer。Native130/Foundation66/strictClippy、Swift6四只读凭据provider、Flutter853/analyze与58真实只授权目标目录/成功/lock/冷开、独立XC字节/0600及原cipher不变通过。见typed-attachment-export-contract.md；frb-gap.md已按当前路由重列剩余创建/另存/私有副本/丢弃记录与导入/权限边界，不能据旧历史重复已迁项目。父A-05、B/F/G仍开，固定30/37、7项剩余，正式版本看current-application-installation.json。

### 最新切片 A-05at（2026-11-01）

编辑授权/重新授权已迁typed Rust，删除Swift旧生产authorizeEditing/reconcile/reauthorized业务；60实机修复设置重试资格缓存、保留接受版本，完整证据见typed-editing-authorization-contract.md。Native136/Foundation66/Flutter869与独立2产物比较通过，59失败已保留。余下以frb-gap.md当前路由为准，勿重复授权迁移；顶层仍30/37、7项未完成，完整V1不可称完成。

### 最新切片 A-05au（2026-11-01）

普通原文件的open/lock恢复状态已迁typed Rust，旧Swift检查和生产helper实删；ABI16/RecoveryReadScopePort1。Native141/Application115/Foundation66/Flutter887及61真实四状态/损坏阻断/恢复保存/清理冷开、2完整独立比较通过。下一步继续放弃票据/恢复列表/detached副本、创建/另存/导入；勿重复普通检查。见typed-recovery-state-contract.md，顶层仍30/37完成、7项未完成，V1全关卡仍未通过。

### 最新切片 A-05av（2026-11-01）

手动备份执行/检查已迁typed Rust，同一ManualBackup计划与显式absence→重试，Swift旧备份状态分支实删；ABI16保持。Native148/Foundation66/Flutter905+最终19、62真实成功/权限失败/重授权检查/明确重试/冷开与4完整独立比较通过。普通SaveAs、创建、恢复副本/票据/列表、导入继续按frb-gap当前路由推进，不重复手动备份。见typed-manual-backup-contract.md，固定30/37完成、7项未完成，全V1仍未通过。

## 2026-11-01：候选76接续

A-05bm普通writer已统一typed授权/确认/claim，旧Swift bind/state仅内部harness；A-05bn首次普通unlock返回前由Rust attempt拥有receipt，readonly/no grant均可按clientticket精确回收未知响应，ABI25/FRB2。Native11/Foundation66/Flutter1162及76首次保存、lock/reunlock、冷保存/独立完整比较通过；正式65不变。详见typed-unlock-attempt-contract.md。下一批集中已有A-05bb恢复副本关联/脱离来源全产品故障矩阵，复用现有fixture和一次构建，勿继续拆新顶层清单。完整3组9入口及V1 30/37、7项未完成保持。

## 2026-11-02 最新补充：主密码入口的已提交保存接续

主密码入口复用既有前置safe-save门禁，确定Dirty才按exactrevision保存一次，随后typed同session/revision Clean核对才开空表单；未提交草稿/不确定态不提交，保存失败或外改保留内容，锁定后不续开。新增Widget7项，相关42/全量Flutter1316/analyze通过；误列不存在测试路径的初次命令及修正证据如实保留，见[交互简化记录](interaction-simplification.md)。未构建/实机验收或更新正式应用，顶层仍30/37、7未完成；后续统一候选补联合实机验收，不重复本切片单元流程，不声称全产品已复查完成。

## 2026-11-02 用户优先级：暂停旁白专项验收

用户明确认为暂时不需要旁白。停止重复VoiceOver/字幕探测，不为本轮快速解锁接入启动旁白；保留既有语义与人工外观菜单朗读证据。原PRD完整辅助功能验收记为暂缓而非完成，优先核心流程、视觉与保存。详见settings-keyboard-focus.md。

## 2026-11-02 typed快速解锁接入（有限验收）

见typed-quick-unlock-contract.md：产品查询/开启/关闭/取消/认证复用、冷协调、活动债务重试、设置展示标识与锁页稳定位置已实现。Foundation70/291.093s、Native252/4 ignored、最终Flutter125/analyze、Release91有限GUI通过；全量1348在最后小修之前。真实Keychain/生物识别仍未验收，不重做typed管线，F-04b保持开放。app正常退出后注销/移Trash，正式65不更新。用户暂缓旁白专项，优先核心流程/视觉/保存；顶层30/37、7未完成不变。

## 2026-11-02：副本失败提示单一主操作

普通另存/恢复副本确认可打开后，弹窗已合并重复open/finish选择；未尝试打开显示“打开已保存副本”，真正打开失败显示“重试打开”。不重复创建/收尾，377相关及最终17/analyze通过；新分支实机矩阵仍缺，不重复实现。见product-operation-simplification.md末节。顶层30/37、7未完成，旁白专项暂缓，正式65未更新。

## 2026-11-02：副本接纳失败终态修复

副本open平台能力会消费请求/reset/sourceChanging后才返回文件读取失败。Flutter现按operation处理saved_not_opened，不被旧selection门吞掉，也不显示旧请求无效重试；保留现有打开库入口。fixture已按真实顺序修正，19项含锁定迟到/analyze通过，未做新GUI。先前上一节“真正失败后重试打开”的描述由此修正，勿恢复旧按钮。详见product-operation-simplification.md末节，30/37、7未完成。

## 2026-11-02 用户明确移除旁白：以本节为准

VoiceOver专用支持及朗读验收已移出V1，替代此前暂缓，不再阻断发布。已删自定义原生AX树/parent重定向和设置引擎启动预热；保留原生语义、密码安全、键盘/焦点、缩放/对比度。SPEC UI-03、AGENTS、TASKS当前缺口及发布脚本已同步；历史记录不再安排旁白任务。Native输入焦点smoke、Release93编译/ad-hoc Sandbox签名通过，未做删除后GUI或更新正式65。

92隔离仅实际普通解锁/另存取消通过，路径弹层自动化未完成，无副本保存。应用菜单退出未结束进程，已请求人工取消面板并退出；不能强制退出或删除运行的helper。93构建app已注销移Trash，92运行helper待清理，合成库/容器/归档保留。固定30/37、7未完成。详见evidence/remove-voiceover-2026-11-02/。

## 2026-11-02 Release93联合有限实机（最新）

删除旁白后的普通主密码、按需设置/独立关闭、单面板另存并自动切锁定副本、冷开副本解锁、⌘F筛选/⌘L锁定、1120/900/700三布局及700窄窗锁定/解锁保持通过。XC简单两条目完整规范化比较与参数一致、原cipher不变、输出0600，样本无历史/附件。未注入最近副本异常分支，完整故障矩阵仍缺。92/93两个helper均已正常退出注销移Trash（先前待清理已解决），容器/库保留，正式65未动。证据evidence/release93-product-2026-11-02/；30/37、7未完成。

## 2026-11-02 G-02 Dart托管依赖扫描

新增verify_dart_dependency_audit.py（开发环境PyYAML），39个公共hosted锁定包OSV Pub在线完整扫描0命中，7个SDK包未覆盖。6回归拒绝抑制/来源漏扫/分页漏读/旧绿残留与输入变化。依赖和锁未改，无构建或正式更新，证据dependency-audit.md及evidence/dart-dependency-audit-2026-11-02/；不重复已完成扫描替代下一步SDK/engine/原生框架与应用自身安全审计。G-02保持开，30/37、7未完成。

## 2026-11-02 最新用户要求：实现优先，用户自行验证

停止主动测试、静态检查、构建、GUI验收和专项审计；后续直接实现，除非用户重新要求不恢复验证。任务标“已实现，待用户验证”，每任务仍小步提交。此要求覆盖旧自动验收顺序，不能因为未跑验证再次停下反复询问。保留所有业务/安全边界，不自动更新正式应用。当前源码版本号94但未构建Release94；最后可用归档仍93。固定30/37已验收、7项未验收保持，不把新增未验证实现当作已验收。

## FRB panic实现交接（用户自行验证）

frb_handler.rs已接生成器静态handler，panic_boundary共用C/FRB撤销，private marker防二次全host drain。不要恢复默认handler或只用NoOpListener替代编码脱敏。ABI27/FRB2不变，尚未构建/交付新应用；用户要求停止验证，后续只推进实现。

## 设置自动核对实现交接（用户自行验证）

SettingsWindowHost + settings_window.dart已接偏好/备份位置写入receipt与一次自动核对。正常偏好三键{preferences,presentation,operation}，位置两键{presentation,operation}；snapshot包含窄receipt。不能恢复裸旧ACK或按值相等就误认本次成功。源版本94未构建，用户自行验证；自动继续目标不代表恢复测试/构建授权。

## 保存前按需续权（未验证实现）

main.saveCurrentSession统一原6处safeSave调用；bridge.safeSaveVault在冻结revision后获取scope，仅save_scope_unavailable且Rust保存尚未调用时执行一次renewAuthorization回调。回调通过现有typed编辑授权，并在前后查Rustrevision/needsRecovery；bad scope/未知提交结果不续权或重写。用户要求后未跑任何验证，旧测试调用顺序可能需用户自行核对。不要自动恢复测试、构建或GUI；保持实现推进，小任务提交。

## 备份设置内容简化（未验证）

PreferencesForm默认位置不再输出内部container路径，外部路径仍SelectableText；失败提示区分位置类型，Touch ID只说明当前不可用。未改实际路径/授权/备份策略，未运行验证。继续遵守实现优先及用户自行验证；不要为了旧UI断言恢复内部路径常驻显示。

## 已保存内容刷新补救（未验证实现）

main.reloadSavedContent是已确认写入后的显示重读流程，只读当前Rust会话分组/列表/详情，不重做修改或保存。结构历史与主密码保存后的读取失败先自动用一次，仍失败才显示已有错误区的“重新加载”。清除会话/关闭提示撤动作，operation/session变化撤旧结果。没有验证，继续用户自行验证政策，不以此关闭父验收。
