## 恢复会话持续使用其写入能力

文档宿主将完成接续保存的写入能力交给同一会话的工作区，避免发布时改用普通解锁的写入工厂。普通解锁继续使用编辑授权能力。已有合成用例仅注入恢复写入能力，并覆盖恢复后再保存。接续保存失败后的会话保留仍待与 macOS 收敛。已实现，待用户验证。未运行测试或构建。

## 共用自动接续保存的版本门禁

macOS 与文档宿主共用已提交修改的保存入口。共享流程读取当前 Rust 会话状态，只接续仍有修改且未重新进入恢复状态的版本，并把同一 revision 传给安全保存。文档入口要求已有写入凭证，macOS 沿用现有的同版本续权路径。已实现，待用户验证。未运行测试或构建。

## 共用恢复解锁的会话交接和撤销

文档宿主用与 macOS 相同的解锁回执交接已校验的恢复会话，移除文档专用回执及重复校验。接管失败、接续保存失败或关闭文件授权期间操作失效时，使用共享撤销路径按 Rust 会话代际回收写入凭证和会话。文档宿主的接续保存仍在发布会话前执行。已实现，待用户验证。未运行测试或构建。

## 共用已提交修改的恢复认证

macOS 授权入口和文档宿主统一通过 Flutter 桥接函数请求 Rust 认证已提交的修改，在调用前检查当前操作，并复用类型化错误映射。平台继续各自取得和关闭文件授权。快速解锁遇到待接续的修改时先提示使用主密码，避免在无法继续的流程中请求文件授权。已实现，待用户验证。未运行测试或构建。

## 平台适配器报告恢复授权接口缺失

macOS 恢复目录适配器和 Linux 文档授权适配器在原生方法未注册时标记 TODO 并明确抛出未实现错误。共享恢复流程处理统一的能力错误，不再识别原生通道异常。实际文件授权错误仍走原有路径，已确认保存的修改继续服从 Rust 的核对与撤销门禁。已实现，待用户验证。未运行测试或构建。

## 统一自动恢复解锁的回执校验

macOS 授权入口与文档提供者入口共用 Flutter 桥接层的解锁会话和恢复写入授权校验。两边在接管平台权限前校验 Rust 回执的宿主、文件来源、会话、代际、授权注册与写入凭证。文档入口复用校验得到的会话令牌完成安全保存，回执无效时使用与 macOS 一致的解锁错误。已实现，待用户验证。未运行测试或构建。

## 清理已取消功能及其残留

已取消的产品功能需一并移除界面入口、专用平台通道、Rust/FRB 路径、文案和相关测试，继续被在用功能调用的共用能力按调用方保留。同步修订现行规格，历史验收记录保留原有背景。本次删除文件授权错误中指向另存的提示，并将新建核对用例里的模拟错误名改为与新建一致。已实现，待用户验证。未运行测试或构建。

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

- [ ] 共享工作区工具栏、窄窗返回与密码库菜单。已实现，待用户验证。
- [ ] 统一欢迎、选库与解锁的 Flutter 呈现入口。
- [ ] 将原生内容输入与二维码拖放替换为共享 Flutter 控件，定义所需接口。
- [ ] 统一应用设置与异常恢复的 Flutter 呈现。

## 2026-11-08 工作区工具栏与窗口命令

- [ ] 用合成库核对工具栏、等宽侧栏切换、锁定和切库命令。已实现，待用户验证。

## 2026-11-08 文档来源读取一致性

- [ ] 用合成库核对读取期间外部替换、修改及正常重开。已实现，待用户验证。
- [ ] 原库发布仍需独立互操作和故障恢复门禁，读取一致性不能代替发布时来源见证。

## 2026-11-08 共享设置里的手动备份入口

- [ ] 用合成库核对从设置发起备份、未保存设置与锁定关闭。已实现，待用户验证。

## 2026-11-08 共用备份浏览与授权生命周期

- [ ] 用合成库核对备份分页、重复点击、关闭列表与锁定后的授权释放。已实现，待用户验证。
- [ ] 为文档宿主建立来源绑定的备份索引和目录授权。

## 2026-11-08 共用备份校验流程

- [ ] 用合成库核对备份校验、取消、错误密码和锁定。已实现，待用户验证。
- [ ] 接入 Linux 和 Android 的备份目录授权。

## 2026-11-08 Linux 接入手动备份

- [ ] 用合成库核对 Linux 手动备份、同名冲突、取消、重试与锁定。已实现，待用户验证。
- [ ] 接入 Linux 备份浏览与恢复、Android 备份授权。

## 2026-11-08 共用手动备份重试流程

- [ ] 用合成库核对备份失败、结果不确定、取消和原位置重试。已实现，待用户验证。
- [ ] 接入 Linux 与 Android 的备份授权并复用该流程。

## 2026-11-08 手动备份目标授权接口

- [ ] 用合成库核对 Mac 备份选择、取消、重试、回执与锁定。已实现，待用户验证。
- [ ] 为 Linux 和 Android 接入备份目标授权及共享入口。

## 2026-11-08 锁定撤销系统剪贴板

- [ ] 用合成字段核对手动锁定、系统锁定、切换来源、到期及外部应用替换剪贴板。已实现，待用户验证。

## 2026-11-08 共用详情命令菜单

- [ ] 用合成库核对详情菜单命令、切换选择与锁定后撤销。已实现，待用户验证。

## 2026-11-08 共用条目分页与计数

- [ ] 用超过一页的合成库核对排序、搜索、收藏、最近使用、翻页和末页总数。已实现，待用户验证。

## 2026-11-08 共用工作区条目分段列表

- [ ] 同主题、同宽、同数据对照核对排序分段、密度及计数。已实现，待用户验证。

## 2026-11-08 共用详情字段复制

- [ ] 用合成库核对复制、连续点击、切换条目、锁定和系统剪贴板清理。已实现，待用户验证。

## 2026-11-08 共用选中条目自定义图标

- [ ] 用同一合成库核对登录钥匙图标、自定义图标、切换条目和损坏图标回退。已实现，待用户验证。

## 2026-11-08 共用详情字段显示规则

- [ ] 用合成库核对三端字段初始状态、复制、打开网址、30 秒隐藏与锁定。已实现，待用户验证。

## 2026-11-08 共享条目详情头部

- [ ] 用合成库核对同宽窗口的详情标题、路径、收藏、菜单和编辑可用性。已实现，待用户验证。

## 2026-11-08 共享工作区分栏测量

- [ ] 用同主题、等效宽度的合成库核对单栏、双栏、三栏及调整分栏宽度。已实现，待用户验证。
- [ ] 继续合并工作区内容与命令入口。

## 2026-11-08 共用浏览位置恢复格式

- [ ] 使用合成库核对三端恢复分组、收藏、最近使用、已删除分组回退及关闭设置。已实现，待用户验证。

## 2026-11-08 启动恢复遵循共享偏好

- [ ] 使用合成库核对三端启用时回到解锁页、关闭时停留欢迎页及手动最近记录。已实现，待用户验证。
- [ ] 文档宿主仍需接通解锁后的导航位置恢复。

## 2026-11-08 Linux 接入 Rust 新建事务

- [ ] 用合成库核对 Linux 新建、取消、目标重名、创建后解锁及重启恢复。已实现，待用户验证。
- [ ] 核对 Linux 不确定创建结果和同目录续权，继续处理 Android SAF 发布。

## 2026-11-08 新建密码库的目标授权接口

- [ ] 用合成库核对 Mac 新建、取消、续权、回执和创建后打开。已实现，待用户验证。
- [ ] Linux 使用目录描述符接入同一 Rust 创建事务。Android 仍须处理 SAF 发布与不确定结果。

## 2026-11-08 新建密码库的生命周期撤销

- [ ] 用合成库核对 Android 在暂存、文件选择和发布回执交接期间的撤销。已实现，待用户验证。
- [ ] 接入 Linux 的 Rust 创建目标授权，并核对 Android 已开始的 SAF 发布和不确定结果。

## 2026-11-08 Linux 附件导出授权

- [ ] 用合成库核对 Linux 导出、取消、目标冲突及锁定撤销。已实现，待用户验证。
- [ ] 为 Android 接入满足仅创建和撤销合同的系统目标授权。

## 2026-11-08 共用附件导出授权接口

- [ ] 用合成库核对导出取消、目标已存在、回执和锁定撤销。已实现，待用户验证。
- [ ] 接入 Linux 和 Android 的目标选择与仅创建授权。

## 2026-11-08 备份读取授权接口

- [ ] 用合成库核对 Mac 锁定和解锁时的备份读取、验证及授权释放。已实现，待用户验证。
- [ ] 为 Linux / Android 接通备份目录授权并复用浏览及恢复流程。

## 2026-11-08 共用验证码刷新规则

- [ ] 用合成库核对跨周期读取、倒计时、恢复窗口与锁定后的清理。已实现，待用户验证。

## 2026-11-08 共用验证码复制流程

- [ ] 用合成库核对验证码复制时的临界过期、系统剪贴板和锁定撤销。已实现，待用户验证。

## 2026-11-08 共用验证码面板

- [ ] 用合成库核对验证码样式、临界更新、复制重试和锁定。已实现，待用户验证。
- [ ] 继续收拢验证码生命周期与复制编排。

## 2026-11-08 共用附件面板

- [ ] 使用合成库核对附件列表、分页、预览和锁定后的关闭。已实现，待用户验证。
- [ ] 为 Linux / Android 接入 Rust 附件导出所需的目标文件授权。原库增删仍需通过写入门禁。

## 2026-11-08 共用条目历史面板

- [ ] 使用合成库核对历史分页、字段显隐、复制与锁定关闭。已实现，待用户验证。
- [ ] 继续合并附件面板，并在写入门禁通过后接通历史修改。

## 2026-11-08 共用历史与附件查询

- [ ] 用合成库核对三端历史分页、字段复制、附件列表，以及锁定和版本变化后的撤销。已实现，待用户验证。
- [ ] 合并历史与附件的内容面板及命令入口。

## 2026-11-08 共用当前密码库设置表单

- [ ] 使用合成库核对当前库设置的布局、历史上限、回收站与锁定时关闭。已实现，待用户验证。
- [ ] 安全写入门禁通过后，为文档宿主接入共用设置保存流程。

## 2026-11-08 共用网址命令与应用外层主题

- [ ] 使用合成库核对三端从详情打开网址、锁定后撤销及浏览器失败反馈。已实现，待用户验证。
- [ ] 按同主题和等效窗口宽度核对入口、工作区及高对比度。已实现，待用户验证。

## 2026-11-08 统一写入命令的文件授权

- [ ] 使用合成库核对编辑、附件、历史、改密与恢复在共用授权接口下的事务回执和锁定撤销。已实现，待用户验证。
- [ ] 接入 Linux / Android 文件授权与 Rust 发布和故障恢复，完成互操作门禁后开放原库写入。

## 2026-11-08 安全保存的宿主能力端口

- [ ] 核对现有 Mac 写入范围、一次续权、成功回执和位置刷新。已实现，待用户验证。
- [ ] 接入并独立验证 Linux / Android 文件写入范围和事务恢复后，再开放写入。

## 2026-11-08 统一选库命令分发

- [ ] 核对三端打开、最近记录选择器、移除记录和锁定。已实现，待用户验证。
- [ ] 继续接通文档宿主的 Rust 安全发布与核对，逐项迁移编辑保存和备份恢复命令。

## 2026-11-08 Linux 系统锁定事件

- [ ] 使用合成库核对 Linux 实际锁屏和休眠后会话撤销及在途结果。已实现，待用户验证。

## 2026-11-08 收藏与最近使用持久化

- [ ] 使用合成库核对收藏、最近使用、重新解锁和重启后的恢复。已实现，待用户验证。
- [ ] 核对各宿主条目元数据的来源身份与现有记录兼容。

## 2026-11-08 共享标签筛选

- [ ] 使用同一合成库对照标签筛选、清除筛选和锁定时关闭弹窗。已实现，待用户验证。

## 2026-11-08 共享条目查询与最近使用

- [ ] 核对最近使用入口和共享分页查询。已实现，待用户验证。
- [ ] 将文档宿主的最近使用和收藏接入现有持久化元数据合同。

## 2026-11-08 共享侧栏与分组折叠

- [ ] 核对三端侧栏选中态、深层分组折叠和 Mac 分组快捷操作。已实现，待用户验证。
- [ ] 继续合并收藏、最近使用、标签和分组相关命令。

## 2026-11-08 共享工作区导航

- [ ] 在三端核对按宽度共用的分栏可见性、窄窗回退和侧栏开关。已实现，待用户验证。
- [ ] 继续合并工作区页面、命令、会话与安全写入。

## 2026-11-08 共享条目列表入口

- [ ] 用相同宽度和主题核对共享列表标题、搜索和排序。已实现，待用户验证。
- [ ] 完成统一工作区导航、命令与会话能力，移除重复页面路径。

## 2026-11-08 共享详情结构

- [ ] 对照 Mac 正式详情核对分组路径、字段分区及更多操作菜单。已实现，待用户验证。

## 2026-11-08 Linux 共享应用设置

- [ ] 在 Linux 核对主题、列表密度、自动锁定时间和剪贴板清理时间修改后可恢复。已实现，待用户验证。
- [ ] 继续以 Mac 正式版为基准合并工作区页面与命令。

## 2026-11-08 Linux 详情系统操作

- [ ] 在 Linux 用合成库体验详情复制、到期清理和默认浏览器跳转。已实现，待用户验证。
- [ ] 接入 Linux 偏好存储，继续合并工作区内容和命令。

## 2026-11-08 共享工作区主题与详情字段

- [ ] 用相同主题及宽度对照三端的石板蓝灰工作区和详情字段。已实现，待用户验证。
- [ ] 接入 Linux 剪贴板、默认浏览器和偏好，继续统一工作区页面及命令。

## 2026-11-08 条目头像

- [ ] 用合成库确认有用户名、未分类的条目在列表和详情都显示登录钥匙。已实现，待用户验证。

## 2026-11-08 共享选库与启动恢复

- [x] 合并选库、最近记录读取和启动恢复流程，补齐 Linux 持久化与重开。已用合成库核对 Linux 重启恢复。
- [ ] 在 macOS 与 Android 上体验启动恢复和最近密码库菜单。已实现，待用户验证。

## 2026-11-08 共享工作区分栏

- [ ] 体验三端共用的单栏、双栏和三栏容器。已实现，待用户验证。
- [ ] 继续将各栏内容、导航与命令接到同一工作区，随后删除独立文档工作区。

## 2026-11-08 统一响应式工作区

- [ ] 以现有 macOS 正式工作区为基准提取共享页面，接入 Linux 和 Android，迁移后移除独立文档工作区。三端使用同一套内容页面，按实际宽度自适应。保留 macOS 现有的编辑、保存、恢复与锁定流程。待实现。

## Linux 窗口视觉对齐

- [ ] 核对 Linux 原生窗口的品牌图标和初始尺寸。已实现，待用户验证。

## 2026-11-07 Linux 正式入口

- [ ] 用合成 KDBX 验证 Linux 正式入口的系统选库、主密码解锁、浏览、搜索与锁定。已实现，待用户验证。
- [ ] 实现 Linux 写入、备份恢复和系统安全能力，独立记录验收。

## 2026-11-07 Linux 设计稿

- [ ] 在 Linux 原生窗口体验 Keelune 设计稿的缩放、导航和界面样板。已实现，待用户验证。

## Keelune 文案与启动入口补齐

- [ ] 核对安装镜像、Android 剪贴板标签和本地启动日志使用 Keelune。已实现，待用户验证。

## 2026-11-07 Keelune 更名

- [ ] 体验 Keelune 正式应用和设计稿的新名称及本地启动入口。已实现，待用户验证。

## 设计稿后续任务

按 `docs/design/FLUTTER_DESIGN_HANDOFF.md` 重新确定页面、Token 与共享组件；旧设计稿数值和展示内容不作为默认方案。

- [ ] 在正式应用体验按设计稿重写的欢迎、解锁和条目详情。两种宿主共用页面布局，已实现，待用户验证。
- [ ] 对照「界面示例」体验条目从浏览切换到编辑。两种状态共用标题、内容宽度和字段分区，编辑时页底固定保存和取消，已实现，待用户验证。
- [ ] 体验详情页首的分组路径，以及编辑与辅助操作的层级。已实现，待用户验证。
- [ ] 对照「界面示例」体验三栏工作区的字号、字重、条目标识尺寸和蓝灰配色。已实现，待用户验证。
- [ ] 体验非编辑详情的登录信息、备注和其他字段分区，以及宽窄布局下的字段操作位置。已实现，待用户验证。
- [ ] 复核选中条目滚过列表顶缘时的裁剪。选中和悬停底色已放入列表行，待用户验证。
- [ ] 体验有用户名的条目未填密码时的详情提示。合成条目定向 Widget 测试已通过，实机待用户验证。
- [ ] 比较 Keelune 小写 p 与 k 的新版字形、深蓝底光和小尺寸表现。两版已实现，待用户验证。
- [ ] 体验 k 图标在项目本地 macOS Release 的应用图标、欢迎和解锁界面中的表现。已实现，待用户验证。
- [ ] 评审「Keelune 设计稿」的独立图标和 macOS 应用名称。已实现，待用户验证。
- [ ] 评审跨页面的分类图标、前景对比与较轻的选中底色。用户认可列表样板的亮色方向，设计语言、Token、组件与工作区示例已接入，列表和详情共用分类图标，待用户验证。
- [ ] 评审「组件 → 输入与表单」样板的固定标签、密码显隐、字段错误及保存和取消。独立工作台已实现，待用户验证。
- [ ] 复核工作台各页的选中底色、禁用按钮、警告对比、按钮候选尺寸与宽窗详情。已实现，待用户验证。

## 2026-11-04 Android 解锁刷新

Android 每次解锁重新读取当前已授权文档，成功后替换旧加密缓存。刷新失败显示重新选择提示，锁定或切换后撤销在途结果。已实现，待用户验证。V1 验收仍为 30/37。

## 2026-11-03：共享工作区与移动端接线（实施队列，非新增 V1 关卡）

- [x] 第一批实现：移动解锁后接入 Rust 会话读取接口，条目列表/搜索/排序分组、分组导航、详情与敏感字段按需显示、历史版本及字段读取、附件列表、当前库只读信息；窄屏分级返回、中屏双栏、宽屏三栏。双端共用 EntryListRow 与排序算法。已实现，待用户验证。
- [ ] 将桌面旧工作区的详情、编辑与导航继续拆入同一共享内容树。当前桌面宿主和文档宿主仍分离，不能声称所有页面已统一。
- [ ] DocumentFiles 安全回写能力：提供方来源变化检查、临时加密候选、备份/失败恢复、发布结果核对、会话撤销；复用 Rust 事务规则，不从 Flutter 直接覆盖 URI 或把导出当保存。
- [ ] 安全回写接通后迁移原位编辑/新建登录信息、生成器、字段/标签/分组修改、删除/回收站/历史恢复、当前库设置与主密码修改。保留草稿和一次提交语义。
- [x] 敏感剪贴板端口：Android敏感标记、所有权期限清理与恢复前台重试；macOS适配既有窗口代际复制。字段/历史字段/生成器/一次性密码复制接线，文本附件预览、一次性密码与共享生成器接线。已实现，待用户验证。
- [x] 网址打开：平台端口与Android同步JNI票据消费，复用既有Rust网站授权及revision复核。已实现，待用户验证。
- [ ] 系统能力后续：附件选择/导出、备份选址和恢复、生物识别；Android后台清理受系统前台访问限制，完整行为待用户确认。缺能力不展示无效动作。
- [x] 应用设置第一批：复用PreferencesForm的外观、密度、闲置锁定和剪贴板期限，经PreferenceStorage保存；内容区消费统一偏好。已实现，待用户验证。
- [ ] 收藏/最近使用持久化、导航恢复及备份/快速解锁设置能力接线。目前新工作区仅保留当前解锁会话的最近查看顺序，不冒充历史记录。
- [ ] iOS 平台适配器与入口。移动内容按约束共享，不新增 iOS 专用页面；文件与系统区域适配独立实现。

该队列从属于既有 V1 项目，不扩大顶层分母。固定 30/37、7 项未验收；构建和页面出现不等同功能验收完成。

> 当前实现汇总见[current-implementation.md](current-implementation.md)。下方逐次记录保留当时状态；后续已接入的内容不再视为缺失。全部停止验证后的新实现待用户验证，固定37项验收仍30完成、7未完成。

> 最新执行方式（2026-11-02）：用户要求停止主动验证，直接实现后交用户验证。不再主动运行测试/构建/实机/审计；以下历史验证事实保留，新实现一律注明“待用户验证”。原37个顶层验收项仍用于记录已验收状态，不把实现数冒充验收数。

> 2026-11-02 产品范围更新：用户明确移除VoiceOver旁白专用支持与朗读验收，替代此前“暂缓”；历史条目保留当时证据，不再据其安排旁白任务或阻断发布。键盘、焦点、对比度、文字缩放和基础控件语义仍在范围内。此范围调整不自动关闭其他未验收要求，顶层仍30/37、7未完成。

# Keelune V1 任务清单与进度表

本表是跨 Agent 接续开发的当前状态入口。需求与放行标准以 [Keelune_V1_SPEC.md](Keelune_V1_SPEC.md) 为准，[AGENT_HANDOFF.md](AGENT_HANDOFF.md) 提供阶段职责与约束；当前优先级见文末队列，**不再机械按 A→G 顺序**。[progress.md](progress.md) 保存逐次验证记录。历史代码和旧验收记录只是线索，不自动等于 V1 验收通过。

## 更新规则

- 对用户报告“距离 V1 目标”时，只统计任务编号恰为 `A-01`、`B-06` 这种格式及特例 `F-04b` 的**顶层验收项**：固定总数 37 项。当前（2026-11-01）**30/37 已完成、7/37 未完成**，未完成的是 A-05、B-06、F-03、F-04b、G-01、G-02、G-03。C-07已补手动历史删除、修复实机暴露的图标回退保真问题，并经Release26真实删除/容量独立触发/冷重开、严格独立比较后关闭，见entry-history-acceptance.md。历史计数：2026-10-30因C-07/D-05过度勾选，由28/9更正为26/11；这两项是原规格未完成范围，不是增加需求。C-07与D-05现均有实际通过证据，已依次重新关闭；D-05见structural-undo-acceptance.md。此前“142/10”“143/10”混用了累计子任务和顶层剩余数，不能表示V1完成率。新增子任务只补所属顶层证据，不改变分母；只有顶层验收通过，完成数加一、剩余数减一。
- 每个复选框是一项可独立验证、独立提交的小任务。完成适用测试、记录证据和局限、更新本表后，**只提交这一项并推送私有 origin**。后续 Agent 不要把数项无关工作攒成一个提交。
- `[x]` 只表示该行限定的切片已验证；阶段出口和第 15 节 P0 验收必须另行通过。未通过的项目保持 `[ ]`，已有部分代码在括号中注明。
- 只用合成数据库和合成凭据验证。用户于2026-11-01明确不再每个任务自动覆盖应用；仅用户要求或阶段体验时安排更新。此前已将当前Release更新到 `~/Applications/Keeplune.app`（见current-application-installation.json），这不表示V1发布验收通过。正式应用可能随时有用户会话，更新前确认正常退出，不得强退或读取真实库验证。隔离验证应用用后正常退出、注销并移入废纸篓，不接触真实用户库。
- 每次接续先核对 `git status`、本表、`progress.md` 最新记录和对应代码。只提交属于当前任务的改动。

## 阶段进度

| 批次 | 已验证的小任务 | 阶段出口 | 下一项优先任务 |
| --- | --- | --- | --- |
| A 核心可靠性 | A-03 互操作矩阵、合成故障、FRB HostState 与默认列表分页切片 | **未通过**：A-04有限写入/故障关已通过；完整类型化FRB仍缺 | A-05 |
| B macOS 窗口与 Shell | 原生窗口、稳定主窗口尺寸与三布局、居中欢迎/解锁、深浅色/全屏 | **未通过**：B-07状态/动作统一通过；PRD逐屏视觉、焦点链仍缺 | B-06 |
| C 单条目闭环 | 新建与既有条目字段/附件、模板及草稿；C-07历史恢复/删除/双上限有限闭环已验证 | **本阶段有限闭环通过**；全局P0/Sandbox/发布关卡仍归G | G-01 / G-02 |
| D 内容组织 | 分组、标签、收藏/最近、多选批量、回收站及持久化结构逆向事务已验证 | **D范围通过**：完整P0与辅助功能仍归G/B | 其余顶层缺口，见当前队列 |
| E 备份与冲突 | 自动备份、恢复与外部修改冲突均有实现与合成验证 | **未通过发布验收**：有限Sandbox/故障及pre/post GUI由A-04通过；完整P0/发布仍缺 | G-01 |
| F 工具与设置 | 密码生成器、TOTP、独立设置窗口与生物识别禁用决策 | **未通过**：设置完整性/辅助功能及规格要求的条件性快速解锁仍缺 | F-03 / F-04b |
| G 发布验收 | 尚无完整 P0 证据集 | **未通过**：第 15 节全部 P0 与 Release Gate | G-01 |

## 现有代码取舍

| 范围 | 决定 | 依据与后续动作 |
| --- | --- | --- |
| Rust `vault_domain`、`vault_application`、`vault_kdbx`、`vault_storage`、`vault_native` | 复用并收紧 | 已有模块边界与合成验证；继续把第三方 KDBX 类型留在适配器内，完成 4.1 写入准入证据。 |
| AppKit/Swift 窗口宿主与 C ABI | 复用并补齐 | 原生菜单、工具栏、独立设置窗口已实际运行；ABI 修改须同步 header、Swift harness、错误与 epoch 合同。 |
| Flutter 主题、三栏 Shell、`EntryWorkspace` | 以 V1 规格重构复用 | 当前外观已有中性色与原生 Accent 切片；仍需逐屏对照 PRD、Apple HIG 和实机截图，删除不需要的按钮与旧流程。 |
| `apps/desktop/lib/main.dart` 中大规模状态和 MethodChannel 编排 | 分步替换 | `flutter_rust_bridge` 已以单静态库接入，HostState 与默认条目列表已有类型化合同，其他业务仍需迁移；窗口级 ActionRegistry 和 Riverpod 窗口导航已接入；会话引用/操作代次、草稿生命周期/历史/附件/字段与元数据已由 Riverpod 管理，提交请求和异步草稿保存协调已抽离；分组/批量等其他命令与平台对话框仍集中在此文件。继续迁移为有类型的会话/命令合同，不以旧架构为约束。 |
| 旧文档/旧 UI 功能 | 逐项甄别 | PRD 不要求的产品入口不保留；删除动作与对应替代/验证作为独立小任务提交。 |

## 任务清单

### A — 核心可靠性（优先于真实用户文件覆盖写入）

- [x] **A-01** 固定 `keepass-rs` 适配层、建立 Rust 分层与合成 KDBX 基线；`verify_foundation.py` 可完整运行。证据：`progress.md` 阶段 A 记录。
- [x] **A-02** 合成库验证 KDBX 历史条目数/大小双上限与 KeePassXC 重开。证据：`progress.md` 历史双上限记录。
- [x] **A-03a** KeePassXC 合成 KDBX 4.1 的 `otp` URI 保留往返：独立导入、Rust 保存、7 种配置下 KeePassXC 重开并比较语义。仅验证存储，未验证验证码计算或 TOTP UI。证据：`progress.md` 最新记录。
- [x] **A-03b** 80 层合成分组由 KeePassXC 独立导入为 KDBX 4.1，Rust 读取并另存后由 KeePassXC 重开；整个分组树及标签一致，原源文件未改动。证据：`progress.md` 最新记录。
- [x] **A-03c** KeePassXC 将合成条目移入真实回收站后，Rust 读取并另存；KeePassXC 重开确认回收站 UUID、原分组引用与完整 XML 语义不变。证据：`progress.md` 最新记录。
- [x] **A-03d** KeePassXC 独立导入的富内容 KDBX 4.1 由 Rust 产品 staged-field 命令修改六个字段并加密写出，KeePassXC 重开确认 TOTP URI、条目/分组标签、Protected 值及标志、自定义图标、删除对象、当前附件字节和历史顺序均保留，源文件不变。证据：`verify_keepassxc_edit_preservation.py`、`progress.md`。
- [x] **A-03e** 建立 [interop-matrix.md](interop-matrix.md)，逐项列明八类 fixture 的读取/修改/写入/独立重开覆盖、原样保留或明确拒写结论与剩余缺口。证据：该矩阵文档。
- [x] **A-03f** 80 层分组修改：Native/Swift 通过真实 `move_group`/`rename_group` staged mutation 重命名第 80 层分组，加密恢复后保存；KeePassXC 重开逐层核对 81 个分组节点，只有最深组名改变，源文件字节不变。证据：`foundation/harness/deep_group_smoke.swift`、`scripts/verify_deep_group_edit.py`、`progress.md`。
- [x] **A-03g** 分组标签继承呈现：`EntryDetail` 增加 `inheritedTags`，Kdbx 沿父链收集分组标签、按最近祖先优先去重、不写回条目；详情以普通 chip 显示直接标签、以“· 继承”chip 显示继承标签。Rust 测试覆盖祖先顺序/去重/直接标签不变；Widget 覆盖两种 chip。证据：`vault_domain`、`vault_kdbx`、`main.dart`、`editing_test.dart`。
- [x] **A-03h** 分组标签编辑：`RenameGroup` 增加可选 `tags`，分组对话框可编辑“分组标签（逗号分隔）”，与重命名同一次 staged mutation/save；`GroupSummary` 返回 tags。`verify_deep_group_edit.py` 在 80 层库写入 `deep-tag/group-tag`，KeePassXC 重开确认分组标签；Widget 测试覆盖提交参数。证据：`structure.rs`、`local.rs`、`main.dart`、`verify_deep_group_edit.py`。
- [x] **A-03i** 按标签筛选：新增 `kl_entries_by_tag`/Host 查询，匹配条目直接标签或任意祖先分组标签，分页返回同一 EntrySummary；侧栏“按标签筛选”对话框输入标签，筛选时清空分组以确保全库。Rust 测试覆盖直接/继承/无匹配；Widget 覆盖查询与状态。证据：`structure.rs`、`lib.rs`、`keeplune.h`、`main.dart`。
- [x] **A-03j** KeePassXC 4.1 凭据矩阵：通过 KeePassXC CLI `import` 富 XML 生成 4.1（而非 `db-create` 的 3.1），分别验证 password/combo/keyfile 三种凭据；产品 staged-field edit 后 KeePassXC 重开确认标题修改、源文件不变。证据：`scripts/verify_keepassxc_credentials.py`。
- [x] **A-03k** KeePassXC 4.1 四凭据矩阵：`verify_keepassxc_credentials.py` 通过 `import` 富 XML 生成 4.1，验证 password/combo/keyfile/empty-combo 四种凭据；产品 staged-field edit 后 XC 重开确认标题、源文件不变。4/4 通过。
- [x] **A-03l** XC 重存 18 组 KDF/cipher 矩阵：SDK 生成 AES/ChaCha × Argon2d/Argon2id × password/combo/keyfile，KeePassXC `db-edit` 重存后产品 staged edit，XC 重开标题正确、源文件不变；18/18 通过。
- [x] **A-03** 补全独立客户端 fixture 矩阵：深层分组、Protected 字段、附件、历史、TOTP、回收站、标签、未知扩展按项列明现有覆盖与缺口；逐项 Rust 读取、修改、加密写入、KeePassXC 再读，并报告原样保留或明确拒写。矩阵、跨客户端编辑、80 层修改、标签继承/编辑/筛选、XC 4.1 四凭据、XC 重存 18 组 KDF/cipher 已完成。**限制**：KeePassXC CLI 不能选择 KDF/cipher，KDF/cipher 由 SDK 生成、XC 重存；empty-combo 仅在 XC 默认 profile 覆盖。
- [x] **A-04a** 复验正式 Native/Swift 合成字段编辑与安全保存：24 组算法/凭据组合、KeePassXC 与独立 KeePass 引擎重开、编辑候选与恢复封套各 48 个故障点。真实 App Sandbox/GUI 与完整 F2 放行仍缺。证据：`progress.md` 最新记录。
- [x] **A-04e** 真实 ENOSPC 纠证：旧脚本的正式保存实际位于卷外临时目录，errno 28 来自随后写入验证输出文件；该旧结论已撤销。修正后在 40 MB APFS sparse image 内的正式 authorized-directory 事务直接修改 16 MB 附件合成库，卷满时存储层观测 errno 28，源库 SHA-256 不变；失败留下 `.keeplune-transaction.new`，释放空间后显式 `recover` 返回 `Aborted` 并清理候选，源库仍不变。证据：`verify_enospc.py`。限制：本地 APFS，非 App Sandbox。
- [x] **A-04f** Sandbox 签名诊断历史切片（结论已纠正）：旧脚本按证书/profile 推断 sandbox_enforceable=false，无法证明运行时状态；A-04h 已撤销此推断并改为静态信息+独立运行时观测。不得继续引用旧“需要 Developer ID/profile”作为内部 harness 阻断原因。
- [x] **A-04g** 规格 §4.5 附件资源准入整改：移除 Swift/Application/KDBX/ABI/导出中的独立 16 MiB 限制，聚合二进制共享现有整库 32 MiB 载荷包络并服从模型/工作预算；Native 暂存共享快照额度，面板改为大文件影响提示。17 MiB 不可压缩合成附件经四凭据编辑/失败恢复、KeePass 全语义/历史/二进制比较及重存、KeePassXC 精确导出；33 MiB 预算拒绝不改原库。实机 17 MiB 保存与 XC 字节核对、Foundation 全量通过，详见 progress；不代表 A-04 的真实 Sandbox/F2 总关通过。
- [x] **A-04h** 修复 Sandbox 验收假观测：报告分别记录负向 errno、阶段/失败行，schema/run/phase 绑定且收集器拒绝旧压缩标志；签名工具不推断运行时。内部 app 选择授权与冷恢复两阶段 EPERM→授权→提交/备份/撤销重授/重开锁定通过，KeePassXC 重开最终库及备份通过，7 项脚本回归通过。正式 Native/F2 总关仍缺。
- [x] **A-04i** 正式 Native/Swift 真实 Sandbox 授权与冷草稿恢复：两进程授权前实际 EPERM；写草稿锁定退出原密文不变，冷恢复拒绝错误密码后正确认证保存、独立 host 重开、撤销重授和幂等草稿退役通过；XC 核对保存值且放弃值未入磁盘。10 项脚本回归通过，schema/run/phase/独立观测绑定；单密码 KDBX 4.1 切片，不替代完整 F2/故障矩阵。
- [x] **A-04j** 正式 Native/Swift 真实 Sandbox 四凭据矩阵：密码、密码+XML 密钥文件、仅密钥文件、空密码+密钥文件各完成授权/冷恢复，错误凭据拒绝、锁定原密文不变、保存重开/撤销重授/退役通过。schema 3 绑定模式与阶段，collect-matrix 用 XC 独立核对全部四输出且防旧通过残留；12 项脚本测试通过。单一开发 AES KDF fixture，不代替 Sandbox ENOSPC/完整 F2。
- [x] **A-04k** 正式 Native/Swift 真实 Sandbox 卷满恢复：64 MiB APFS 测试卷、约 16 MiB 附件；授权前 EPERM，填充实际 ENOSPC，Native 保存返回 RecoveryRequired 且原库/dirty 保留；释放空间复核后同路径保存/重开通过，XC 核对值与附件完整字节，候选/填充清理通过。18 项脚本回归通过；不把填充 errno 当作保存原始 errno，不代替完整 F2/Sandbox 崩溃矩阵。
- [x] **A-04l** 正式 Sandbox 持久草稿 SIGKILL 四凭据恢复：草稿接受后暂停，外部控制器核对 PID/完整 argv/run/mode 后 SIGKILL，确认退出与原库哈希不变；新进程重新授权、错误凭据拒绝、恢复保存/退役及 XC 持久化值核对四组通过。21 项脚本测试通过，正常退出不能冒充崩溃；未覆盖保存临时写/fsync/rename 中途。
- [x] **A-04m** 精确保存中断的内部阶段观察器：复用正式事务八个 checkpoint，同线程、指定文件/阶段单次回调；独立 C ABI1 与 Swift 生命周期合同，正常产品 feature 图和 copy-product 归档排除验收符号。Rust 真实受控目录八阶段及线程隔离、23 项 Python 回归、Swift 6 与归档检查通过。仅基础设施，尚未完成实际 Sandbox 保存中途 SIGKILL 矩阵；见 storage-stage-probe-contract.md / storage-stage-probe-evidence.json。
- [x] **A-04n** 真实 Sandbox 保存八阶段 SIGKILL（单密码）：逐一在半候选/候选同步/备份同步/意图同步/发布前/发布后/目录同步/清理后暂停，外部控制器核对唯一 PID 与完整 argv 再终止；独立进程恢复 namespace、拒绝错误凭据，发布前恢复草稿保存，发布后认证已保存值并退役草稿、不重写密文。8/8 KeePassXC 重开核对、27 项脚本回归、Swift 6 编译通过。依赖原目录书签重建文件书签；主 GUI 冷启动旧书签失败路径仍缺，非全凭据/算法或物理掉电/F2 放行。见 sandbox-save-stage-evidence.json。
- [x] **A-04o** 产品最近打开在原子替换后更新失效文件书签：只恢复原目录授权、拒绝符号链接/越界/身份不符，CAS 更新只读书签；正式共享函数的 Sandbox 发布中断冷恢复、无授权拒绝、重复打开，以及隔离 Release 真实冷启动到对应合成库认证页通过。最近打开前后库哈希与事务目录列表一致，不自动解锁或清理事务。Release 与 27 项 Python 通过；共享 Native 全量回归见 progress.md。完整 GUI 显式异常恢复及 F2 仍缺。见 recent-bookmark-renewal.md。
- [x] **A-04p** 主界面已保存恢复记录的明确清理：独立提示“上次修改已保存”，取消不变，确认绑定确切恢复指纹与库哈希；锁定后恢复事务并退役记录，库密文不重写。真实 Published 中断→冷启动→取消/确认→错误凭据拒绝→正确认证→再冷启动不重复提示通过，事务意图清理、KeePassXC 独立核对通过。317 项 Flutter、analyze、Release、27 项 Python 通过；Foundation 全量见 progress.md。仅单密码发布后路径，非全部故障/凭据/算法或 F2 放行。见 saved-recovery-gui-evidence.json。
- [x] **A-04q** 修复发布前中断后主界面“恢复修改”被残留事务阻断：正式 Swift restore 仅在明确恢复及有效目录授权内先 file_recover，再强制草稿认证。真实 stage4 中断经正常 Release 取消/错误密码/正确恢复 dirty/显式保存/KeePassXC 重开通过；取消及保存前原密文不变，错误密码保留草稿。28 项脚本、Release 与 Foundation 见 progress.md；其余故障/凭据/算法及完整 F2 不据此通过。见 prepublish-recovery-gui-evidence.json。
- [x] **A-04r** 补齐真实Sandbox保存阶段其余三凭据：combo/keyfile-only/empty-combo各8阶段共24新例，原password8例重新独立校验，共32/32。每例授权前EPERM、确切checkpoint/PID/完整argv后SIGKILL、冷恢复错凭据拒绝；发布前原cipher不变并显式保存，发布后认证/退役不重写；KeePassXC全部重开核值通过。5项收集器回归通过，helper退出注销移Trash，仅开发AES KDF fixture；非物理掉电、非所有算法笛卡尔积。见evidence/sandbox-stage-credentials-2026-10-31/。父项待当前证据总表审核。
- [x] **A-04** 受支持本地KDBX4.1写入准入、独立客户端互操作和故障恢复有限关卡通过。24组保真/独立重存、未知17类共享门禁拒写；当前ABI10四凭据资格、实际Sandbox四模式×8阶段32例、ENOSPC/权限/外改/备份失败及pre/post产品GUI证据组合完成。首次0项筛选不计通过，正确feature只读/未知各1项通过。不是所有算法×阶段×GUI、物理掉电或完整V1发布通过；不新增真实库写路径。详见[A04-write-recovery-acceptance.md](A04-write-recovery-acceptance.md)和机器manifest。
- [x] **A-05a** 类型化只读 HostState 切片：新增 `BridgeHostState`/`BridgeHostSession`，严格校验 generation/sessions/handle/epoch/unlocked，`synchronize` 用它判断会话是否仍解锁；畸形投影拒绝。仍走 MethodChannel，不是 FRB。证据：`bridge/host_state.dart`、`host_state_test.dart`。
- [x] **A-05b** 类型化解锁/编辑态：`BridgeUnlockState` 严格校验 handle/epoch/editable/selection，`BridgeEditingState` 校验 dirty/authorized；解锁与 refreshEditingState 使用解析结果，畸形结果拒绝。仍走 MethodChannel，不是 FRB。证据：`bridge/editing_state.dart`、`host_state_test.dart`、`editing_state_test.dart`。
- [x] **A-05c** 类型化打开结果：`BridgeOpenResult` 严格校验 name/selection/recovery/readOnlyNotice，open/openRecent 使用解析结果；畸形结果拒绝。仍走 MethodChannel，不是 FRB。证据：`bridge/open_result.dart`、`open_result_test.dart`。
- [x] **A-05d** 类型化条目页：`BridgeEntryPage` 严格校验 epoch/total/entries/id，`page()` 使用解析结果；畸形页拒绝。仍走 MethodChannel，不是 FRB。证据：`bridge/entry_page.dart`、`entry_page_test.dart`。
- [x] **A-05e** FRB 代码生成通道：当时新增 `crates/vault_bridge` + `flutter_rust_bridge 2.13`、生成 Dart/Rust 绑定并加入 Dart 依赖；随后 A-05i 已把 API 并入 `vault_native` 并删除临时 `vault_bridge`。
- [x] **A-05f** FRB 静态库接入：当时用 `-force_load -export_dynamic` 链接临时 `libvault_bridge.a`，`RustLib.init(ExternalLibrary.process)` 与 `bridgeAbiVersion()` 成功；当前已改为单个 `libvault_native.a`，MethodChannel 业务路径仍在。
- [x] **A-05g** 共享 Host 注册表 crate：新增 `crates/vault_host::HostRegistry`，统一 create/get/remove/drain/len，测试覆盖句柄所有权与 shutdown drain；后续 A-05h/i 已让 Native ABI 与 FRB 共享该注册表。
- [x] **A-05h** Native 改用共享注册表：`vault_native` 删除自有 `HOSTS`，全部 create/get/remove/drain 走 `vault_host::HostRegistry`；local creation/save-as 的 owner 校验同步迁移。workspace tests、local-product tests、macOS Release 构建与启动通过。
- [x] **A-05i** 单静态库 FRB：FRB API 并入 `vault_native`，删除 `vault_bridge`；`libvault_native.a` 以 `-force_load -export_dynamic` 链接，codegen 只生成一套 Dart 绑定。`bridgeAbiVersion()` 运行成功；当时的 `hostState` 启动挂起已在 A-05j 的构建接线修正后解决。证据：`vault_native/src/api.rs`、`flutter_rust_bridge.yaml`、AppInfo.xcconfig。
- [x] **A-05j** HostState 只读传输切片：`hostStateAny()` 经单静态库 FRB 读取同一 HostRegistry，`synchronize` 优先使用 FRB，异常回退 MethodChannel；Dart 再解析 JSON 并校验 epoch。启动探针确认 78 B 快照返回，204 项 Flutter 测试、Release 构建通过。限制：返回类型仍为 `String`、选择首个 host，写入路径仍走旧通道。
- [x] **A-05k** HostState 的 FRB 结构化返回切片：Rust 从同一 HostRegistry 投影 `generation` 与会话 `handle/epoch/unlocked`，生成 Dart 类型，`synchronize` 优先直接校验类型化会话。Rust Native 9 项、Flutter 224 项和静态分析通过；隔离 Release 合成库解锁、详情、锁定实机稳定。仍以首个 host 选择、字符串错误和 MethodChannel 异常回退；未证明业务命令类型化或独立在途撤销。
- [x] **A-05l** FRB HostState 显式 host 选择：Swift 解锁结果提供实际 Rust host 句柄，Dart 解锁合同要求正值，`synchronize` 按该句柄调用 FRB；Rust 双 host 测试确认移除一个 host 后旧句柄拒绝、另一个仍可查。Native 10 项、Flutter 224 项和静态分析通过；隔离 Release 合成库解锁、切换详情、锁定实机正常。错误类型、MethodChannel 异常回退及会话业务命令仍缺。
- [x] **A-05m** 默认条目列表分页改用会话绑定 FRB 结构化查询：显式 host、session、epoch、offset 入参，Rust 同一 CoreHost 的空查询只返回 ID/标题/用户名摘要，Flutter 验证代次后发布；查询在途 lock 与 shutdown 均拒绝迟到结果。Native 11 项、Flutter 225 项与静态分析通过；隔离 Release 合成库显示两条，另在隔离构建副本临时禁用默认分页回退后仍显示两条，证明实际命中 FRB。搜索/分组/标签分页、类型化错误和生产回退清理仍缺。
- [x] **A-05n** FRB 只读查询错误类型化：HostState 与默认列表返回稳定 `BridgeReadError` 枚举，完整映射无路径/字段内容；Flutter 默认列表把类型化错误转换成用户可操作提示，仅桥接异常保留迁移期回退。Native 11 项、Flutter 226 项、静态分析与隔离 Release 构建通过；隔离副本故意传无效 host，实机显示“密码库已锁定，请重新打开”、0 条目，未被旧分页回退填充。生产 Swift/Flutter 源未带故障注入。
- [x] **A-05o** HostState 同步移除 MethodChannel 异常回退，稳定枚举区分锁定类与连接类错误并清理旧 UI 会话；测试专用 FRB 合成适配器支持错误/快照回归，无产品测试开关。旧代码双读回归失败、修复后一次读取，290 项 Flutter 测试及隔离 Release/实际轮询通过，见 progress。其他查询回退、旧 API/写命令迁移仍缺，A-05 不勾选。
- [x] **A-05p** FRB 启动门控：初始化及协议检查成功后才挂载密码库界面，失败显示重试状态，清理失败初始化后可再试，内部异常不进入产品文案。等待/重试/卸载/深色提示测试与最终构建/实机启动见 progress；其他查询/命令迁移仍缺，A-05 不勾选。
- [x] **A-05q** 默认全库列表禁止 FRB 传输/投影异常回退旧 page，失败同时清空总数/页码/批选；测试专用 API 直接返回类型化分页，传输/锁定故障验证一次读取，旧代码双读先失败后通过。最终测试及实机结果见 progress；搜索/分组/标签/收藏最近等查询和写命令仍需迁移，A-05 不勾选。
- [x] **A-05r** 统一类型化条目查询：全部/搜索/分组/标签及收藏最近扫描接入 BridgeEntryQuery，同一 HostRegistry 的会话/epoch/分页/错误合同；标签新增带 revision 的 page_by_tag 并保留旧 C ABI tuple。Flutter 297、Rust 默认特性路由/四查询撤销矩阵及 Release 实机通过；Foundation 首轮与 owner 原子登记前置修复后全量复验均通过；合同与剩余边界见 progress。
- [x] **A-05s** copy_prepare 的共享 HostRegistry 原子登记：owner 身份核对与 COPIES 插入期间保持 registry 锁，与 owner remove/drain 串行；修复旧 Mutex API 编译断点并替换既有仅 get 补丁。Registry 三项及 Foundation 全量复验通过，见 progress；不改变 C ABI 布局或增加覆盖写入路径。
- [x] **A-05t** 删除旧 FRB JSON HostState、任意 host 入口及冗余 All 分页包装，同时删除 Dart 旧解析器与 HostRegistry.first；FRB 协议升至 2，Native C ABI 保持 10。Foundation、298 项 Flutter、Release 与合成库启动/列表实测通过，完整 A-05 仍开放。
- [x] **A-05u** 分组树分页迁移到显式 host/session/epoch 的类型化 FRB，完整保留层级/标签/回收状态；去除 Flutter groups JSON 读取，错误不回退，窗口请求代次同时约束成功与失败。Rust 路由/在途撤销、Foundation、302 项 Flutter、Release 及根/子分组实测通过；详情/字段与写入迁移仍缺。
- [x] **A-05v** 条目详情元信息迁移同HostRegistry类型化FRB：Inspector与批量标签读改用显式host/session/epoch，保留字段保护位/标签继承/位置/图标，删除Swift产品detail路由，不读取秘密值或保留旧fallback。22项适配器、2项Rust host/撤销新测试、合并430项Flutter/analyze、Release20真实合成库详情及重新解锁通过。字段值和写命令/保存/恢复编排仍缺，A-05不勾选。见frb-entry-detail-evidence.json。
- [x] **A-05w** Rust每日备份准入：Swift删除due后决定create的业务分支，Rust统一复用/创建、进程内索引串行、坏保护点拒绝和时钟回退保留/安全拒绝；Native27/Storage83、Clippy/fmt及严格Swift真实合成目录验证通过。非typed保存完整迁移，Swift其他业务编排仍缺。见rust-backup-admission.md。
- [x] **A-05x** 保存平台端口基础：owned同步scope与精确writer/token/registration/authority，Rust共用原保存事务体；C header及Swift provider/harness同步。Native34/Clippy、真实合成writer注册/撤销/关闭/retain-release和四凭据恢复保存通过。尚未接产品typed保存或备份scope，不宣称Swift save已删。见platform-save-scope-port.md。
- [x] **A-05y** 普通安全保存完整迁至typed FRB/Rust：7处Dart调用、ABI2按需借scope、Rust每日备份/原子expected revision/安全提交、稳定错误和代次撤销；删除Swift产品save及daily编排，无fallback，书签只保留窄系统route。149项Rust、471项Flutter、默认/all-features Clippy及严格Swift/harness通过；Release23真实Sandbox off/on、故障阻断/只save重试、精确快照、独立完整比较/重存/附件与冷重开通过。其余修改/另存/恢复业务接口仍缺，不关闭A-05。见typed-safe-save-contract.md。
- [x] **A-05z** 通用修改强类型及高风险策略迁至Rust源码切片：组织/回收/元数据/历史/独立附件移除五入口，原子expected revision与本次accepted回包；永久删除/批量破坏/历史限额强制备份，不受daily开关影响。Swift产品mutate及风险分类删除；批量/移动/独立附件一次保存、失败仅save重试。159项Rust、511项Flutter、默认/all-features Clippy、analyze及严格Swift真实harness通过。Release24实际GUI与独立比较另记，不代表完整迁移或发布；见typed-mutations-contract.md。
- [x] **A-05aa** 新建条目权威UUID合同：adapter在同一次候选创建/预算/编码捕获UUID，Core只在精确revision持久恢复接受成功后返回；不分页推断、不二次提交。9908f0a；Core117/KDBX129及默认/all-features严格Clippy通过。仅Core合同，未宣称产品typed工作区迁移完成。
- [x] **A-05ab** 条目工作区完整typed迁移：编辑/新建/独立添加附件均经Rust原子候选，Rust零化暂存token绑定注册/会话/epoch及独立在途预算，Flutter固定接受revision重试保存，Swift只负责文件选择与授权读取。Native74、Core117/KDBX129、真实FRB、Flutter613+最后41/analyze、Swift6四凭据harness及三场景六份独立完整比较通过。Release31真实合成编辑+附件/独立add各两份完整比较；安全笔记新建+附件在备份故障时不改原库，恢复后只save重试、唯一新UUID/history0、自动选中新条目及冷重开1附件通过，原始/重存两份完整Canonical/XC字节通过。主密码实际提交、全F2/全部算法凭据与完整视觉/VoiceOver归父项和G；见typed-entry-workspace-contract.md、evidence/typed-entry-create-2026-10-31/。
- [x] **A-05ac** TOTP查询与URI验证迁至typed Rust：绑定所见revision/epoch、绝对有效期/入口零化/读后撤销，删除Swift产品totp/totpValidate；复制前fresh query并由唯一Native clipboard有效期拒绝过期排队写入。Core118/Native78、Flutter637+后53/analyze、严格Clippy与Swift私有pasteboard真实期限测试通过；Release32合成GUI当前/后续周期独立RFC比对、复制反馈、lock/cold及仅标题保存触发真实typed URI验证、官方完整Canonical/重存/XC字节通过。全P0/VoiceOver/物理内存审计另归父项/G；见typed-totp-contract.md。
- [x] **A-05ad** 历史page/detail/field与附件list读迁至typed Rust，删除Swift对应产品路由；revision/epoch撤销、原始历史index和8KiB显式字段读取，历史变更失败只重试同一已接受revision。编辑附件支持100项后追加；修改主密码成功后刷新旧Inspector。Native82、Flutter665/analyze、严格Clippy/Swift归档与Release33合成102历史/103附件实机分页通过，查看及取消后原密文不变。未据此关闭父项、全故障/VoiceOver/发布关卡。见typed-history-reads-contract.md。
- [x] **A-05ae** 普通字段显式读迁typed Rust：Inspector显示/复制、非Protected网址显示及工作区按所见revision读取；复制前捕获旧clipboard context/revision并拒绝跨锁定和迟到手势，成功仅依Native bool，30秒隐藏独立。删除Swift产品field/copyField，openURL内部权威读取暂留并列明。Native83、Flutter683/analyze、严格all-targets/all-features Clippy、真实生成/Swift归档；Release34合成显示/隐藏/复制反馈/编辑加载取消/lock撤销通过，密文未变。见typed-entry-field-contract.md，不关闭父项。
- [x] **A-05af** 密码生成器迁typed Rust：random/phrase分离入口复用原Core CSPRNG/词表/随机性下界，同HostRegistry前后epoch/revision撤销；Flutter严格当前草稿instance/base/不可变phase身份，预览与使用只草稿不改UI策略。删除Swift生成路由及已无产品调用的5个分页/搜索旧case。Native87、默认及all-features严格all-targets Clippy、Flutter721/analyze、代码生成及四凭据归档通过；Release36真实random/重生成/六词短语预览、提示/取消/锁定通过，原cipher不变。GUI未点击使用/复制候选，未提交新凭据，不冒称完整辅助功能。见typed-generator-contract.md。
- [ ] **A-05** 类型化FRB源码迁移已汇合：HostState、列表/字段/历史/附件、普通/恢复认证、保存、创建、另存、恢复副本与显式放弃均有typed实现；已识别旧Swift业务路由剩余0。Swift仍保留必要系统能力与Rust权威结果后的平台接纳。**未完成的是完整产品故障/取消/生命周期验收**，特别是创建3、恢复副本4、放弃2共3组9入口；不能由源码清零关闭父项。停止验证后的新预览/草稿等改动同样待用户验证。以[swift-boundary-audit.md](swift-boundary-audit.md)当前剩余及[current-implementation.md](current-implementation.md)为准，不再重复迁移旧路由。

- [x] **A-05ag** 网址打开绑定Inspector所见revision：Flutter冻结expectedRevision，Native权威读取后exact比较并保留原末端generation/session/epoch/revision门禁，拒绝跳到未展示的新地址。旧代码红测、最终Flutter750/analyze及严格Swift网址矩阵通过；仅一致性修复，Native JSON/URL规则仍待Rust迁移，父A-05开放。见website-observed-revision.md。

- [x] **A-05ah** 网址权威读取迁typed Rust一次性凭据，删除Swift fieldJSON/WebsitePayload/旧openURL及版本业务判断；保留OS网址安全检查和最后generation/session/revision门禁。ABI11同步header/Swift/Rust harness，Rust6/Native90、Clippy、Foundation66、Flutter757+最终17/analyze与隔离40真实允许/拒绝/lock/cipher不变通过。候选40未安装，后续用户要求清理V1无用入口；见typed-website-contract.md。父A-05剩余六组明确于swift-boundary-audit.md，不新增顶层数。

- [x] **A-05ai** 按V1及用户要求实删产品KeyFile/组合路径：Flutter状态/控件/参数/帮助和Swift两类密钥授权状态、四picker/clear分支全部删除；另删无调用CoreBridge snapshot/plural附件清理旧通道。内部4凭据ABI与设置snapshot/typed草稿清理保留。全套758/analyze、最终间距9项与隔离41解锁/创建空表单取消/lock/cipher不变通过，完整AX/VO另验。CoreBridge净删56行，不称六组业务迁完；见v1-password-only-cleanup.md。

- [x] **A-05aj** Rust原子session_write_state及typed只读状态：dirty含Uncertain、needsRecovery与权限原因同一状态源，读无需writer；同revision保存/撤销整快照复核。删除Swift writeStatus/editingState路由与phase helper、Dart旧编辑状态解析器。Core1/Native6/Dart5/严格Clippy通过，组合验收另记。hasDirtyEdits窗口/手动备份旧推断仍待后续，不关闭父项；见session-write-state-contract.md。

- [x] **A-05ak** 收藏/最近本地展示规则移Flutter，删除Swift五个旧业务入口，平台仅精确会话/source绑定raw读写CAS；v1原空间读取、v2联合写、固定intent冲突重放/不确定不重试，修复跨库写与迟到发布风险。Foundation68、全量Flutter769+最终13/analyze、Raw Store严格Swift harness、隔离42收藏/旧recent保留/冷重开精确筛选/lock/cipher不变通过；非跨进程durable CAS。CoreBridge净少75行（平台raw adapter61行），见local-entry-metadata-contract.md，不关闭A-05。

- [x] **A-05al** 删除Swift hasDirtyEdits与两处手动备份dirty推断，Rust显式备份purpose持有Clean策略并覆盖发布/重复完成；Flutter冻结选址前revision，窗口仅精确会话UI展示位。普通dirty SaveAs保留。ABI12全链同步，Foundation68、Flutter770/analyze、Release43合成系统选址备份/原会话保留/lock/独立XC重开/原cipher不变通过。窗口标记仅widget/平台展示测试；其余六组编排未清空，父A-05开放，见manual-backup-contract.md。

- [x] **A-05am** 备份浏览/校验typed接管，删除Swift旧JSON路由/helpers/namespace规则；source/目录代次/SHA票据绑定，锁定只读无writer、分页10项、真实恢复所见revision及文件身份门禁。恢复薄C传输/重开编排仍待迁。Foundation68、Flutter775+最后23/analyze、隔离44真实编辑/每日备份/校验/恢复/恢复前保护点与独立XC/原fixture不变，最终45同Rust归档/列表日期类型大小视觉通过。冷态AX/VoiceOver未验，不关闭父A-05；见typed-backup-browser-contract.md。

- [x] **A-05an** 删除已无产品调用的Swift字段校验及失效错误映射，同步删除专属旧harness、工程引用与Foundation两步骤，共110行。macOS Release编译、引用核对及Foundation完整66阶段通过；Flutter/Rust现有校验保留，父A-05继续开放。

- [x] **A-05ao** 普通解锁迁typed Rust：主密码不再传Swift、删除旧普通unlock产品分支；同HostRegistry的codec/fallback、Zeroizing、源/host/session撤销与epoch精确清理。Swift仅文件能力/ticket与平台接纳，恢复解锁独立保留。Rust5+5/Application77/strictClippy/Foundation66、Flutter802及最终清理13定向/analyze，Release52合成wrong/correct/lock重开与最终53cold/lock、cipher不变通过。恢复/创建/草稿/另存等未迁，父A-05不关闭；见typed-unlock-contract.md。

- [x] **A-05ap** 恢复草稿解锁迁typed Rust：删除Swift旧restoreUnlock及密码/恢复编排，ABI14新增双目录owned能力口，源/host/session撤销、late lease/重复回调及writer/token精确清理；保四凭据内部C合同。Native36/113、strictClippy/Foundation66、Flutter812及最终24/analyze、隔离54备份失败→lock→恢复→save→cold，2产物完整独立保真；最终55同Rust/Native资格及认证提示/重开通过。创建/私有恢复副本/另存/记录/恢复重开仍缺，父A-05开放；见typed-recovery-unlock-contract.md。
- [x] **A-05aq** 整库备份恢复迁typed Rust并实删Swift旧密码/恢复入口：原revision、reader/writer源/epoch、校验票据、强制高风险快照与scope尾部门禁；Flutter新授权/重开失败关闭当前selection。Native117/Foundation66/strictClippy、Flutter828及最终preferences22/analyze、隔离56冷解锁后授权恢复与最终冷开，exact恢复cipher与保护点、2完整独立保真通过。父A-05开放，详见typed-backup-restore-contract.md。
- [x] **A-05ar** 已保存恢复记录清理迁typed Rust：源独占ticket/普通与恢复KDF门禁、原文件与Core缓存全文核对、精确归档及scope迟到不确定；删除Swift产品业务路由/清理实现，平台只借既有授权。Native124/Application78/Foundation66/strictClippy、Flutter235/840/analyze、57自然冗余记录冷开自动清理/直接解锁/最终冷开、exact归档/原cipher不变及2完整独立保真通过。父A-05开放，见typed-recovery-cleanup-contract.md。
- [x] **A-05as** 附件导出迁typed Rust并实删Swift旧业务：ABI15/OutputScopePort1、只读无writer、一次性精确能力、Core原revision gate、0600/create-only及发布后uncertain；历史C helper仅harness。Native130/Foundation66/strictClippy、新Swift6四只读凭据provider、Flutter237/853/analyze、58实际只授权导出目录/成功/lock/冷开、独立XC附件bytes/0600与原cipher不变通过。剩余路由见frb-gap.md，父A-05开放；见typed-attachment-export-contract.md。
- [x] **A-05at** 编辑授权/重新授权迁typed Rust并删除Swift旧生产编排；精确revision/source/旧authority、pending confirm/abandon及共享owner，设置保存重试刷新Rust资格且不重复修改。Native136/Foundation66/strictClippy、Flutter869/49/analyze，60真实首次授权/撤权/取消保留/重新授权保存/冷开、原cipher保护点及2完整独立比较通过；59失败保留，完整父A-05仍开。见typed-editing-authorization-contract.md。
- [x] **A-05au** 打开/锁定后的恢复状态查询迁typed Rust：ABI16/RecoveryReadScopePort1、Core密文快照前后门禁，删除Swift旧检查及业务投影；失败不KDF，私有能力不可用也先刷新原文件。Native141/Application115/strictClippy/Foundation66、Flutter887/analyze、新Swift6 provider与Release61真实None/Unsaved/Conflict/损坏阻断/恢复保存/AlreadySaved清理/冷开、exact原cipher和归档及2完整独立比较通过。放弃票据/恢复列表/副本仍开，见typed-recovery-state-contract.md。
- [x] **A-05av** 手动备份执行/检查迁typed Rust：同一ManualBackup SaveAsPlan、OutputScope1未确认候选归属/精确接纳取消与显式reconcile；Swift旧manualBackup/状态分支和Flutter runSaveAs备份分支删除，ReadyToCreate需明确重试。Native148/Foundation66/strictClippy、Flutter905+最终19/analyze、62真实取消/无原writer正常备份/权限失败保会话/同位置检查/明确重试/冷开、原cipher及自动索引不变、4完整独立产物比较通过。普通另存等父A-05仍开，见typed-manual-backup-contract.md。
- [x] **A-05aw** 普通另存候选版本与请求边界：面板前读取typed Rust revision，删除Swift面板后取最新revision；Rust区分普通会话副本/手动备份/恢复来源，锁后精确取消释放请求且保留进度可观察合同。Native149/Core身份矩阵、strictClippy/Foundation66（360.410s）、Flutter239定向/908全量/analyze及Swift语法检查通过；不代表saveAs/check/finish/openSavedCopy完整typed迁移完成。
- [x] **A-05ax** 普通另存完整typed迁移：Rust复用候选/执行/核对/完成/取消，新增私有恢复mutation scope；Flutter明确检查/重试/切换，删除Swift普通业务路由。Native161/新4+8组、Core真实竞争gate、strictClippy/Foundation66、Flutter938/最终269/analyze及四凭据Swift目录授权转移通过；Release63实机发现能力注销误撤交接grant，64修复后正常/权限失败/显式检查缺失/单独重试/两副本解锁及冷开通过，4独立完整比较通过；不关闭私有恢复副本或A-05父项，见typed-session-copy-contract.md。
- [x] **A-05ay** 恢复副本Core并发准入：认证自己的permit在最终检查前释放，拒其他在途KDF/同源恢复退休及新会话/源/lock后发布；3新增测试组、5定向与Foundation66/strictClippy通过。仅前置安全修复，私有恢复副本typed迁移及3组12个Swift旧入口仍未完成，见recovery-copy-auth-concurrency.md。
- [x] **A-05az** 附件导入边界核对与原生读取清理：系统选址/借权读取保留，校验/预算/暂存/修改已在Rust，删除未调用的产品全量暂存清理包装；readBounded以memset_s清理scratch及自身失败Data。严格Swift6 typecheck/Foundation66通过；非全物理内存审计或新NSOpenPanel锁定GUI，见native-attachment-import-boundary.md。待迁Swift业务仍3组12入口。

### B — macOS 原生窗口与 Flutter Shell

- [x] **B-01** 原生标题栏、菜单、Toolbar 与认证库名切片。证据：`progress.md` 阶段 B 记录；完整 WIN-01 仍待验收。
- [x] **B-02** 三/二/一栏布局、侧边栏拖动及深层树切片。证据：`progress.md` 自适应与深层分组记录；全尺寸/缩放矩阵仍待验收。
- [x] **B-03** 主窗口保留唯一搜索框，`⌘F` 聚焦并实际过滤。提交 `c16da2b`，证据：`progress.md` 单一搜索记录。
- [x] **B-04** 独立 macOS 设置窗口与标准/紧凑列表密度切片。提交 `6cde755`、`a828f6c`；完整设置内容仍待完成。
- [x] **B-05a** 原生欢迎窗口启动即紧凑 520×620 logical px、最小 440×520，隐藏 Toolbar，并把紧凑尺寸排除在主窗口 autosave 之外；真实 Release 窗口 bounds 实测 520×652（含标题栏），截图确认内容居中、标准交通灯与标题栏保留。证据：`progress.md` 紧凑窗口记录。
- [x] **B-05b** 由 Rust 会话状态驱动原生布局：未解锁为紧凑、`representedVaultName` 出现后切到标准窗口并恢复标准 autosave；隔离构建注入合成名称走同一 `applyWindowLayout` 路径，实测标准 1120 宽、锁定回 520×620，进程未退出。证据：`progress.md` 紧凑窗口记录。
- [x] **B-05c** 手动/系统锁定改为只清会话、保留当前库选择与读取授权：新增 Core `lock_sessions` 与 `kl_host_lock_sessions`，锁定时不关闭 source；Flutter 保留库名、source 和密钥文件模式，显示紧凑解锁页。真实合成库实测锁定后窗口回到 520×652、显示库名与主密码框，重新解锁无需重新选择文件并恢复验证码。证据：`progress.md` 锁定记录。
- [x] **B-05** 实现并验证紧凑欢迎/解锁原生窗口及尺寸切换，排查真实 macOS 缩放稳定性；保留标准交通灯和系统窗口行为。真实合成库验证欢迎/解锁紧凑、解锁 1120 宽、锁定回紧凑、再次解锁与 TOTP 恢复；纯 resize 与 Toolbar 显隐探针多次存活。全屏/多显示器与持续手动缩放仍归 B-06。 2026-10-30用户取消状态驱动扩缩；该尺寸策略已由B-06as替代，本行仅保留历史实现证据。
- [x] **B-05c** 无数据库显示名时窗口切换：原生标题从已解锁会话判断，元数据名称为空时回退到文件名去扩展名；隔离 Release 合成库实测解锁后约 1120px 三栏、标题 `synthetic`，锁定后回紧凑页。原先该库解锁后仍是 520px 单栏且标题为应用名。
- [x] **B-06a** 深色模式实机复核切片：隔离 Release 打开合成富 4.1 库并选中 TOTP 条目，分别截图浅色/深色三栏界面；将 TOTP 倒计时与“点击查看”占位从 `outline` 提升为 `onSurfaceVariant`，深色上次要文字可读。窗口 1120×812，原生交通灯/标题栏保留。证据：`target/b06-light.png`、`target/b06-dark2.png`、`progress.md`。
- [x] **B-06b** 全屏实机布局：隔离 Release 在 1512×897 全屏下自动打开合成库并选中 TOTP 条目；三栏、侧栏收藏/最近、批量选择、顶部工具栏与分页均无溢出或裁切。证据：`target/b06-fullscreen.png`、`progress.md`。
- [x] **B-06c** 系统高对比接入：`KeepluneApp` 读取 `PlatformDispatcher.accessibilityFeatures.highContrast` 并在系统辅助功能变化时刷新；高对比主题提高次要文字/描边对比、输入框描边 2 px。单元/Widget 测试覆盖明暗两套高对比色与描边宽度。真实 macOS 辅助功能开关截图仍缺。证据：`keelune_theme.dart`、`main.dart`、`theme_test.dart`。
- [x] **B-06d** 150% 文本缩放布局：Widget 在标准 1120×760 与紧凑 900×640 下以 `textScaleFactor=1.5` 打开宽编辑工作区，保存/标题字段可见、无 RenderFlex 溢出或异常。证据：`editing_test.dart`。
- [x] **B-06e** 语义标签审计：Flutter Semantics 测试确认条目“收藏/附件/历史记录/锁定”和编辑器“撤销/重做/保存”都有可读标签，未发现命名空白的首屏主操作。证据：`editing_test.dart`。真实 VoiceOver 朗读/焦点顺序仍未实测。
- [x] **B-06f** 键盘操作切片：Widget 验证 `Cmd+F` 聚焦搜索、`Cmd+L` 锁定回欢迎，并新增 `Escape` 关闭活动编辑工作区（不提交草稿）；快捷键路径无异常。证据：`main.dart`、`editing_test.dart`。真实 macOS 菜单/键盘焦点顺序仍未实测。
- [x] **B-06g** 键盘焦点顺序：Widget 验证编辑工作区从标题按 Tab 进入密码字段（EditableText 焦点有效），未跳过主登录字段。证据：`editing_test.dart`。真实 macOS 全窗口 Tab/Shift-Tab 焦点链仍未穷举。
- [x] **B-06h** 高对比实机截图：隔离 Release 强制高对比主题打开合成库，搜索框 2 px 高对比描边、次要文字加深、三栏无溢出；截图为强制主题，不是 macOS 辅助功能开关实机。证据：`target/b06-high-contrast.png`。
- [x] **B-06i** 错误提示 live region：工作区保存错误与主窗口 MaterialBanner 增加 `Semantics(liveRegion: true)`，VoiceOver/读屏在出现错误时有机会主动播报。Widget 通过 `SemanticsFlag.isLiveRegion` 验证；200 项 Flutter 测试通过。真实 VoiceOver 播报仍未能启动（Quickstart 阻塞/自动化权限），未实测。
- [x] **B-06j** 列表方向键导航：非文本编辑焦点下 `↑/↓` 在条目列表移动选择并加载详情；焦点在 `EditableText` 时不拦截方向键。Widget 测试覆盖向上/向下切换。证据：`main.dart`、`editing_test.dart`。
- [x] **B-06k** macOS 列表批量入口收敛：常驻文字按钮移到搜索框旁的图标；实机隔离 Release 点击后显示批量操作并遮蔽单条秘密详情。Widget 覆盖 `⌘` 加选、`Shift` 范围选择、列表焦点 `⌘A` 和批量态遮蔽；原生修饰键点击由 D-07a 补齐。
- [x] **B-06l** Inspector 提示收敛：仅在用户主动显示字段时提示“已显示的字段将在 30 秒后隐藏”，未显示字段时不占用顶部空间。219 项 Flutter 测试、静态分析和隔离 Release 构建通过；实机合成库确认默认无提示、主动显示后出现。
- [x] **B-06m** Inspector 不再显示空值字段及其无效查看/复制按钮：Rust 只读字段摘要增加 `empty` 布尔值，原始值仍只经显式字段读取；Flutter 仅在查看态隐藏空行，编辑工作区保留字段。C header 与 Swift harness 同步合同。合成富内容库隔离 Release 实机确认空 URL、备注和自定义字段不占位，非空字段正常显示；Rust 针对测试、Flutter 220 项及静态分析通过。
- [x] **B-06n** Inspector 显示条目所属分组：优先使用已加载分组的完整路径，未分页时使用 Rust 条目位置摘要中的直接父分组名称；KDBX 根分组为空名时明确显示“密码库根目录”。C header、Swift harness 与 Rust/Flutter 测试同步；隔离 Release 合成库实机确认标题下方出现只读分组信息，无新增操作按钮。
- [x] **B-06o** 批量收藏操作按所选状态显示：全未收藏只显示“收藏所选”，全已收藏只显示“取消收藏”，混合状态保留两项；操作后立即更新。223 项 Flutter 测试、静态分析通过；隔离 Release 合成库实机确认两条未收藏时仅一项，收藏后仅显示取消收藏。隔离应用已退出、注销并移入废纸篓。
- [x] **B-06p** 批量选择空态不显示三个不可用操作：列表顶部提示“选择条目”，仅保留取消；勾选后移动、标签、回收站动作出现。Widget 与隔离 Release 合成库实机均验证空态和选中态，223 项 Flutter 测试、静态分析通过；隔离应用已清理。
- [x] **B-06q** Inspector 条目图标：Rust 详情投影提供内置图标编号或有界自定义 PNG，Flutter 在标题旁显示图标并将操作移至下一行，避免 150% 字体缩放时溢出；选中切换/锁定清除图标。Rust 合成测试验证内置、自定义、超限与锁定撤销；Flutter 227 项及静态分析通过。隔离 Release 富内容合成库确认自定义图标投影、详情布局与锁定清除；旧 fixture 图像仅 1×1 且 IDAT CRC 错误，图像解码回退为通用图标；已修正后续生成脚本。自定义 PNG 超过 24 KiB 时显示通用图标，后续需专门图像通道覆盖。
- [x] **B-06r** 自定义图标实机视觉与容量：富内容 fixture 改用有效的 48×48 PNG；KeePassXC 导入/独立导出逐字节核对。选中详情只读图标上限扩大至 128 KiB、详情 JSON 上限 256 KiB，Flutter 每次选择只解码一次并在锁定时清除/驱逐图像缓存；损坏 Base64 回退通用图标。Rust 覆盖超过旧 24 KiB 的投影与超限回退，Flutter 228 项及静态分析通过。隔离 Release 实机显示蓝底白菱形图标并在锁定后清除；裁剪证据 `target/b06r-visible-icon-only.png` 不含字段内容。超 128 KiB 图标仍回退，完整内置图标样式矩阵归 B-06。
- [x] **B-06s** 按规格 §8 将密码生成器移到密码字段旁的锚定弹层：生成后先显示候选，只有“使用此密码”才写入草稿；取消、失败和锁定不覆盖原值，在途生成关闭后撤销。最小窗口宽度的弹层边界有 Widget 断言，隔离 Release 合成库实机确认弹层完整显示、取消无保存；Flutter 228 项和静态分析通过。易记密码短语、指定排除字符、强度提示仍须补齐；Escape 行为见 B-06t，B-06 阶段出口不据此完成。
- [x] **B-06t** 规格 §11 的 Esc 优先级：生成弹层打开时第一次 Esc 仅关闭弹层并撤销在途候选，工作区和草稿保留；第二次 Esc 才走编辑工作区原有关闭行为。Widget 覆盖异步生成竞态与两次按键；隔离 Release 合成库实机验证两步关闭，229 项 Flutter 测试、静态分析和 Foundation 通过。隔离应用已正常退出、注销并移入废纸篓。
- [x] **B-06u** 规格 §8 的指定排除字符：Rust 在读取熵前从选定字符类移除可打印 ASCII 排除项，排空任一选定类时拒绝；ABI8、C header、Swift 桥接与 harness 同步，旧入口继续兼容空排除项。字段旁弹层提供输入与可操作错误，合成库隔离 Release 实测仅选数字并排除 `0–9` 时不生成候选。Rust、Flutter、Foundation 结果见 `progress.md`；实机 AX 仍未给新输入框暴露名称，归 B-06 继续修复。易记密码短语和强度提示仍缺，B-06 阶段出口未通过。
- [x] **B-06v** 生成器排除字符标题改为独立文本：macOS 隔离 Release 的 AX 树现在依次呈现“排除指定字符”文本与输入框，视觉布局完整；Flutter 231 项测试和静态分析通过。输入框自身仍无关联名称，真实 VoiceOver 朗读和焦点链仍属 B-06 验收，不能据此通过阶段出口。
- [x] **B-06w** 规格 §8 的易记密码短语：仓库固定 EFF 2016 大词表与 SHA-256，Rust 以系统 CSPRNG 独立均匀抽取 6–12 词（默认 6）；ABI9、C header、Swift 桥接与 harness 同步。字段旁弹层可在随机密码/短语间切换，仍先预览再明确用于草稿；合成库隔离 Release 实机确认模式、默认词数和布局。Rust、Flutter、Foundation 证据见 `progress.md`，强度提示和完整 B-06 验收仍缺。
- [x] **B-06x** 规格 §8 的随机性提示：Rust 根据实际过滤后的字符集与所选字符类计算保守熵下界，短语按固定 7,776 词表与词数计算；ABI10 返回 `entropyBits`，C header、Swift 桥接和 harness 同步。字段旁弹层只在生成候选后显示下界及“修改后不适用”说明，低于 50 位时提示增加长度或可选范围；模式切换/取消清除提示。Rust、Flutter、Foundation 与合成库隔离 Release 实机验收见 `progress.md`。B-06 完整视觉和辅助功能验收仍缺。
- [x] **B-06y** 搜索入口辅助功能分组：唯一搜索框的 `Semantics` 显式创建带“搜索条目”名称的容器节点；隔离 Release 实机 AX 树出现“搜索条目”容器并包含输入框，视觉仍是原搜索框。输入框自身仍未取得独立名称，真实 VoiceOver 朗读/焦点链未通过，继续归 B-06。
- [x] **B-06z** 单页条目列表隐藏无效翻页按钮：底部保留居中的条目计数，只有存在上一页或下一页时才显示翻页控件。Widget 覆盖单页与 101 条两页的可见性/跳转；隔离 Release 合成双条目库实机截图和 AX 树均不再出现两个灰色无效按钮。完整 B-06 仍未通过。
- [x] **B-06aa** 编辑器分组标签不为空且可区分同名分组：空名称根分组显示“密码库根目录”，已有完整 path 时优先显示路径并提供完整提示；未加载组保留可读回退。Widget 覆盖空根/嵌套路径，248 项 Flutter 测试与静态分析通过；隔离 Release 实际截图和 AX 确认根目录按钮名称，取消后源库和副本哈希不变。深层路径完整实机矩阵、VoiceOver 与其他 B-06 验收仍缺。
- [x] **B-06ab** 搜索输入语义合并：移除搜索标签外层强制独立子节点的容器配置，让“搜索条目”名称属于可编辑节点；Widget 同时核对名称、文本框标志和聚焦后的 setText 动作。Flutter 静态分析和全套测试通过；后续隔离 Release 实测：⌘F、输入筛选和⌘L 正常，但原生 AX 文本框仍无名称；此勾选只表示 Flutter 语义合并修复，原生名称后由 B-06ai 修复并实机通过，VoiceOver 仍未验收，B-06 保持未完成。
- [x] **B-06ac** 解锁扩展/恢复窗口完整落在当前屏幕可用区域，修复居中紧凑窗口向右扩展导致详情/工具栏被屏幕裁掉；全屏保持原处理。Swift 几何回归、最终 Release 与实际初次解锁/锁定后再解锁截图通过，完整视觉/多显示器真机矩阵仍缺，详见 progress。
- [x] **B-06ad** 条目/分组移动目标排除回收站与已回收分组，保留当前目标/父组与循环移动排除；回归先失败后通过，并实际提交合法目标，验证见 progress。此为目标选择修复，不代表完整视觉验收。
- [x] **B-06ae** 移动目标显示可读根目录与路径：单条目/分组/批量移动和工作区路径共用名称规则，空根不再是空白目标，优先完整 path、分页缺祖先时标明不完整；回归覆盖根标签/批量路径与实际 ID 提交，详见 progress。
- [x] **B-06af** Sidebar 视图选中互斥：全部条目仅在无分组/收藏/最近/标签过滤时高亮，修复最近使用或标签页同时高亮全部条目。实机发现、Widget 先失败后通过并覆盖四视图往返；最终验证见 progress，不代表完整视觉/VoiceOver 通过。
- [x] **B-06ag** 生成器放大文字布局：长度/单词数量标签与下拉选项可换行，修复两倍文字横向溢出；360×800、两倍文字的随机/短语模式及预览后明确使用流程通过，303 项 Flutter 与隔离 Release 普通字号实机检查通过。实机放大文字/VoiceOver 未验收，不改变 B-06 总关状态。
- [x] **B-06ah** 欢迎页可通过 File→打开最近的密码库访问已有记录：独立选择器复用现有 recent/open、ActionRegistry 与忙碌资格，不在欢迎页新增按钮。取消、空列表、错误重试、重复请求、Return 选择和 520×652 双倍文字长列表通过；322 项 Flutter、analyze、Release 与实际欢迎页菜单/禁用/取消/键盘打开到空密码认证页通过。主库密文不变；完整视觉/VoiceOver 仍未验收。见 recent-menu-evidence.json。
- [x] **B-06ai** 修复原生搜索 AX 名称：macOS 用 NSSearchField 复用输入上下文/同步协议，保留其他平台 TextField；实际 AX 名称“搜索条目”、⌘F 即时聚焦/选择替换、筛选/清除/全选删除/Down 选中/锁定撤销与重新认证后空查询通过。324 项 Flutter、analyze、Swift 生命周期 smoke、最终 Release 通过；真实 VoiceOver 仍未验收。见 native-search-acceptance.md / native-search-evidence.json。
- [x] **B-06aj** macOS窗口转换渲染稳定性：本轮实机复现Impeller SetupRenderPass退出，按Flutter3.47官方部署配置切换Skia；当前Release/签名与10轮锁定解锁、编辑保存→备份恢复→重新认证通过。保留PRD窗口行为，不宣称上游根因或全部GPU/视觉/VoiceOver通过；见renderer-stability.md / renderer-stability-evidence.json。
- [x] **B-06ak** 锁定页真实库名：手动/Native锁定保留必要显示标签，切换文件/撤销清理，未认证或空库名才回退文件名；修复前3项失败，修复后4项与Flutter337/analyze/当前Release通过。实机验证锁定名称、空密码、隐藏内容和切换文件不沿用旧名称，两份合成库未修改；见locked-vault-name-evidence.json。完整视觉与VoiceOver仍未通过。
- [x] **B-06al** 按规格§3.2默认尝试最近文件：Native/Flutter及缺项迁移默认开启，已保存关闭选择保留；默认模式先失败后通过，Swift冷进程、Flutter340/analyze/当前Release与新身份实机冷启动/关闭后冷启动通过。仍需主密码且空输入，不自动解锁；见default-startup-evidence.json。
- [x] **B-06am** 认证自动聚焦/Return与原生键盘交接：认证FocusScope、密码autofocus、Native blur交回Flutter内容视图；默认/开启两项先失败，单flag不足。启动7项/Flutter343/analyze/Release通过，实际手动选库/锁定/错误重试及最终冷启动无需点击输入Return、原生Tab/Shift-Tab往返通过，密文未改。已安装正式binary与验证build相同；见authentication-focus-evidence.json，完整VoiceOver/视觉/时序另验收。
- [x] **B-06an** 主密码解锁失败提示不再暗示V1支持密钥文件：无法从认证失败可靠判定是否需要复合凭据，明确提示检查主密码/库文件及当前支持边界；合成错误密码实机、相关恢复测试和Flutter345项通过。仅限认证失败文案，完整产品文案审计另验收。
- [x] **B-06ao** 启动底色、文档图标及紧凑/主窗口切换：Flutter/NSWindow在挂载前采用系统底色；不设置representedURL，消除AppKit重建KeePass代理图标；解锁先准备尺寸，锁定同步撤销Dart状态，interfaceState按Native会话校验修正几何，半秒timer不再控制布局。Flutter345/analyze/Release及最终三轮实际解锁锁定、焦点/库名/无代理图标通过；没有高帧率瞬态测量，完整视觉另验收，见window-presentation-evidence.json。 后续B-06as已改为稳定尺寸并删除切换协议，本行不再作为当前尺寸策略的验收依据。
- [x] **B-06ap** 条目网址直显与编辑入口可发现性：未保护URL按会话/选择代次读取、可选中文本，隐藏无效的显示/隐藏按钮；不自动读取明确Protected的URL。macOS编辑入口可见，只读时禁用并提供原因，不放宽Core写入资格。新增两项回归、只读恢复断言同步，Flutter345项及最终网址6项/analyze/Release通过；实机可写库打开宽编辑工作区、KeePassXC生成的只读合成库直显URL/灰色编辑、锁定清除通过。
- [x] **B-06aq** 窗口目标帧确认及锁定竞争：调整尺寸期间用无秘密快照的原生中性遮罩，匹配transition/viewport的后续Flutter帧才撤下；旧回执/旧尺寸不得提前展示。hostState先于Native锁事件时共用同步retireToAuthentication，保留库名并允许重试，修复前回归失败。Swift6严格gate、Flutter348/analyze/Release及最终三轮含快速连按通过。此前B-06ao仅最终状态观察不足；本项也不等于逐帧顺滑或完整视觉验收，见window-frame-acknowledgement-evidence.json。 后续B-06as已改为稳定尺寸并删除切换协议，本行不再作为当前尺寸策略的验收依据。
- [x] **B-06ar** Inspector操作行垂直对齐：Wrap从默认start改为crossAxisAlignment.center；macOS可写/只读fixture使用真实平台控件密度验证收藏/编辑/更多三图标中心，修复前编辑高4 logical px、两项失败，修复后8项专项/Flutter348/analyze/Release通过并实际截图核对。仅关闭此处布局缺陷，完整视觉另验收。
- [x] **B-06as** 按用户反馈取消小认证窗→大主窗的状态扩缩：启动在Flutter挂载前恢复主窗口尺寸（无记录默认内容1120×760），认证限宽居中、Toolbar占位稳定；锁定/解锁/重新选库无resize协议，删除遮罩/帧回执及相应旧测试。SPEC/HANDOFF/WIN-01同步新决策。Flutter348/analyze/Release build16通过；实际默认1120×812、系统缩放1920×1050、手动窄窗760×750均在认证/解锁/锁定保持一致，后两种尺寸冷启动恢复通过；build16全新欢迎页1120×812。完整视觉/VoiceOver仍开放，见stable-window-size-evidence.json。
- [x] **B-06at** 已保存恢复记录自动清理：删除手动确认/二次解锁流程，Rust AlreadySaved见证与既有文件/指纹/权限合同复核后归档多余活动记录，保留当前凭据并继续解锁；未保存/冲突仍需选择，失败不继续解锁。375项Flutter/analyze、Swift6四凭据正反例、Release18与真实Sandbox单次输入/冷启动/原KDBX字节不变通过；完整故障/VoiceOver矩阵未替代。见saved-recovery-auto-cleanup.md。
- [x] **B-06au** 密码工作区操作语义隔离：生成/显示隐藏/更多操作独立node与button/tap，不再吸附重复密码label，保原adaptive图标与Native安全输入。宽/窄、实际SemanticsAction、disabled/lock、键盘20定向及组合全套732/analyze通过；Release37实机三个独立AX按钮直接可点，生成器Escape/Return及更多键盘激活通过，显示后可再隐藏，取消原cipher未变。完整Native输入Tab顺序与VoiceOver朗读未通过，不关闭B-06；见workspace-action-accessibility.md。
- [x] **B-06av** 密码输入焦点边界定向回归：原生Tab到显隐、Flutter Shift-Tab回输入、两动作间反向及撤销后迟到traverse拒绝，11项输入测试通过。Release38空合成草稿实机正向显隐/生成/更多通过，原生反向到前字段操作通过；Flutter反向注入异常原因未证，物理键盘和VoiceOver未验收，不能关闭完整焦点链。见evidence/native-focus-traversal-2026-10-31/。
- [x] **B-06aw** 备份主密码漏接原生安全输入修复：删除裸Flutter obscure代理路径，复用protectedTextField/NSSecureTextField及明确label，返回后清controller。3项mac专项覆盖Return一次提交/取消/lock迟到事件撤销，778全量/analyze与Release46合成GUI原生安全框/AX不含已输入值/Return校验/取消/锁定释放/原cipher不变通过；Rust/Swift未变复用ABI13验证。VoiceOver已临时启用并恢复，但未取得实际字幕/朗读，完整B-06仍开放。见typed-backup-browser-contract.md与evidence/accessibility-2026-11-01/。
- [ ] **B-06** 按当前 V1 规格完成整套视觉复核：字母品牌图标、克制的中性色界面、全部真实窗口截图、深浅色/高对比/文本缩放/键盘操作；清理旧 UI 多余按钮和入口。深色、全屏、高对比主题、150% 文本缩放、语义标签、快捷键、焦点顺序、错误 live region、方向键导航及可见自定义图标已通过；真实辅助功能开关、完整焦点链、内置图标样式矩阵与全部入口清理仍缺。 Release36生成器AX合并已由B-06au在组合Release37修复并实机验证独立动作；完整Native输入Tab顺序仍缺，不能用Widget语义或单个激活代替。
- [x] **B-07a** 首批统一动作分发：搜索、新建条目、保存由 ActionRegistry 统一校验当前可用状态；原生菜单/Toolbar 消息、快捷键和对应 Flutter 按钮接入同一处理。修复原生保存绕过条目草稿及编辑时菜单禁用；251 项 Flutter 测试、Release 构建通过，实际文件菜单保存合成新条目后 KeePassXC 独立重开确认。尚未迁移其余动作或引入 Riverpod，B-07 不勾选。
- [x] **B-07b** 其余窗口动作收敛：打开、新建密码库、另存为、设置、Flutter 锁定、侧边栏接入同一 ActionRegistry；移除重复原生消息分支，保留原生系统锁定直接撤销 Rust 会话。Widget 覆盖编辑态新建/另存为/侧边栏消息不破坏草稿；静态分析及全套测试通过。未新增实机验收，条目/批量动作与 Riverpod 状态迁移仍缺。
- [x] **B-07c** Riverpod 窗口导航迁移：固定 flutter_riverpod 3.4.3，每个窗口独立 ProviderScope；侧边栏、窄窗页面和中等窗口临时分组面板由 WindowNavigationController 管理，删除原 State 字段。静态分析与 254 项测试通过，覆盖作用域隔离、三宽度切换与锁定重置；Release/实机结果见 progress。会话、草稿和条目/批量动作迁移仍未完成。
- [x] **B-07d** Riverpod 会话引用与操作代次迁移：独立窗口 provider 持有类型化 Rust 会话引用，兼容参数只读且保持引用身份；解锁发布校验操作代次，原锁定/在途结果检查沿用。卸载时取消遗漏的草稿定时器并清空撤销引用；新增迟到发布、不可变性、作用域隔离和编辑中卸载回归。验证结果见 progress；草稿整体和条目/批量动作仍待迁移。
- [x] **B-07e** 单条目与批量动作分发：编辑、收藏、附件、历史、移动、回收/恢复/永久删除及批量移动/复制/标签/收藏/回收经同一 ActionRegistry；详情按钮与右键菜单共用资格判断，回收站/当前有效批选状态统一检查。Widget 右键测试实际执行批量收藏及未选中条目单独收藏；静态分析/全套测试与实机切片见 progress。参数化分组/字段动作和草稿整体迁移尚缺，B-07 不勾选。
- [x] **B-07f** Riverpod 草稿历史迁移：不可变字段/分组/模板/标签快照、60 份撤销/重做栈及输入合并定时器迁入独立窗口 provider，移除窗口中的旧列表/计时器；新输入立即清除重做分支，清空/销毁取消待处理记录。261 项测试、Release 构建及实机编辑→撤销→重做→保存后 KeePassXC 独立重开通过；当前表单/附件暂存与生命周期状态尚未整体迁移。
- [x] **B-07g** Riverpod 草稿生命周期：以阶段模型替代窗口中的 open/loading/saving/staged/creating 布尔状态与实例计数，加载/保存/模板确认/分组确认/附件移除按草稿代次撤销。修复同会话关闭再打开编辑器时旧字段读取覆盖新草稿的竞态；回归先失败后通过，265 项 Flutter 测试通过，Release 与实机切片见 progress。当前表单/附件状态和参数化动作仍待迁移。
- [x] **B-07h** Riverpod 附件草稿：已有附件元数据、暂存 token 和移除集合迁入只读类型化 provider，按草稿实例拒绝旧结果；取消/卸载只释放本草稿持有的 token，成功保存后解除持有，不接收附件字节。269 项 Flutter 测试通过；Release/实机添加后取消切片见 progress。当前字段表单与参数化动作仍待迁移。
- [x] **B-07i** 保存提交快照：异步 TOTP 验证、创建和编辑共用提交瞬间的不可变字段/分组/标签及附件集合，固定 revision，避免迟到输入改变已验证内容。新增延迟验证回归；完整验证结果见 progress。当前表单 provider 与参数化动作迁移仍未完成，不改变顶层计数。
- [x] **B-07j** Riverpod 表单元数据：分组/模板/标签/错误及初始比较基线迁入窗口独立 provider；标签只读快照，退休草稿统一清空。窗口不再持有对应可变成员；验证详见 progress。字段当前快照亦已接入同一 provider，历史与保存消费其不可变快照，撤销恢复同步当前字段；参数化动作与主窗口编排清理尚待完成，顶层 B-07 保持开放。
- [x] **B-07k** 参数化分组编辑命令：ActionRegistry 支持类型化参数键与执行时资格复查，新建/子分组/重命名/长按共用分发，按 ID 解析当前分组而非执行旧对象。验证见 progress；分组移动/回收/恢复/永久删除/清空回收站亦已迁入带枚举参数的同一入口，并验证根/回收站边界；旧字段动作与主窗口编排仍待迁移，B-07 不勾选。
- [x] **B-07l** 删除旧逐字段编辑/删除弹窗及 Inspector 对应按钮，所有平台统一宽编辑工作区；清除废弃控制器引用，旧流程测试迁移到正式草稿保存/重试/锁定/剪贴板/字段移除路径。验证详见 progress；主窗口保存/业务命令编排尚未整体抽离，B-07 不勾选。
- [x] **B-07m** 草稿提交请求抽离：独立 DraftSubmission 接收不可变字段/标签/分组/附件及比较基线，集中选择创建、仅移动或联合编辑请求，主窗口移除重复构造与校验。既有联合修改、失败重试、撤销与迟到输入回归见 progress；异步验证/暂存/写盘顺序亦已迁入 DraftSaveCoordinator，三等待点撤销与 staged 重试验证通过；窗口仍保留结果展示/冲突交互及其他业务命令，B-07 不勾选。
- [x] **B-07n** 批量事务协调抽离：请求在授权前冻结，application 层统一检查选中 ID 唯一性、可见性和授权往返；修改返回及窗口续执行检查会话/页面与选择，拒绝迟到结果污染新会话或新选择。验证见 progress；其他命令/对话框编排与整体复核仍缺，B-07 不勾选。
- [x] **B-07o** 分组编辑表单组件抽离并拒绝空暂存响应：名称/标签/状态/错误布局独立，桥接未确认修改时保留输入且不写盘；新增先失败后通过回归，完整验证见 progress。分组暂存/写盘已与条目共用 application 协调器，窗口只保留对应冲突交互与展示；隔离 Release 实际编辑/撤销/重做/原生菜单保存、新建/重命名/分组标签及 XC 独立核对通过（b07-runtime-evidence.json）；其他对话框/命令编排及整体复核仍缺，B-07 不勾选。
- [x] **B-07p** 活动窗口⌘W：modal/key/main目标选择与目标关闭资格；设置关闭保留主窗口/草稿，Native主窗口关闭先走工作区确认再走持久化修改决策。三项先失败后通过，Flutter343/analyze/当前Release与实机设置关闭、继续编辑、明确放弃退出均通过，合成密文未改；见active-window-close-evidence.json。完整在途保存/modal组合与VoiceOver另验收。
- [x] **B-07q** Return单选编辑及⌘⌫仅移入回收站：原生编辑菜单/快捷键/Flutter统一ActionRegistry，session+selectionRequest四stamp拒绝旧菜单；输入、按钮默认激活、modal、设置前台、只读、回收站及锁定有门禁。回收站关闭拒绝，不升级永久删除。全套701（最后窄修前）/最终19定向/analyze；取消选择竞态红绿修复；Swift/ibtool/Release35及实际Return/菜单编辑、⌘⌫保存/⌘Z逆向保存、禁用库不写、搜索/设置/lock通过；4份完整独立Canonical/重存/XC字节通过。见entry-selection-commands-contract.md，父项仍开放。
- [x] **B-07r** 旧分组/标签/移动/回收/设置mutation保存重试固定接受N：每交互持久复用AcceptedMutationSaveCoordinator，五处临时const改为单实例，已接受receipt发布到既有全局待保存入口，关闭后⌘S仍只save原N；未知接受会话阻断重发/新修改/query后保存，锁定或重开核对。旧代码红测[7,null]与unknown重发已复现；定向36、最终组合732/analyze通过。Release37合成group rename+tag在备份失败后cipher未改，恢复仅重试保存成功，原/独立重存完整Canonical与XC附件2份通过，精确原cipher备份1份；见mutation-retry-receipt-contract.md。
- [x] **B-07** Riverpod会话/导航/草稿与ActionRegistry统一已通过。既有a–r证据加本次共同结果/取消/禁用/脱敏失败边界、菜单/右键/Toolbar/快捷键可用性与help/recovery路由，形成有限闭环。Native只缓存精确18项UI可用性，失效默认禁用，业务仍由Rust决定。Flutter748/analyze、严格Swift schema、Release38最终实机Clean保存禁用/工作区保存可用、设置/搜索/锁定通过；前一38候选另验菜单/Toolbar侧栏、帮助、窄窗详情搜索与安全输入锁定。见[command-registry-acceptance.md](command-registry-acceptance.md)。A-05完整FRB、B-06视觉/VoiceOver与F2/P0/发布仍独立开放，不以main.dart行数新增门槛。

### C — 单条目闭环

- [x] **C-01** 新建草稿单击保存即安全写盘；失败保留草稿、重试不重复创建。证据：`progress.md` 阶段 C 记录。
- [x] **C-02** 五种 UI 初始模板及 Protected 默认值切片。证据：`progress.md` 模板记录；其余模板仍需逐一实机保存验收。
- [x] **C-03** 自定义字段删除与同批字段修改、一次历史快照切片。证据：`progress.md` 字段删除记录。
- [x] **C-04** 新建条目选择目标分组并一次保存，KeePassXC 独立重开确认。提交 `223f6b6`；深层/重名路径提示需视觉复查。
- [x] **C-05a** Rust Core 新增 `stage_edit_in_group`/`edit_prepare_in_group`/`edit_prepare_recoverable_in_group`：字段替换、删除和目标分组移动在同一 staged model 内完成，只追加一次历史快照；缺组、回收站目标、回收站条目移出与同组移动边界有定向测试。证据：`editing.rs`、`session_codec.rs`、`progress.md`。
- [x] **C-05b** Native 新增 `kl_local_edit_in_group`，C header、Swift `LocalWriteBinding`/`CoreBridge` 同步；保留旧 `kl_local_edit` 兼容，字段编辑与目标组走同一 recovery candidate。证据：`local.rs`、`keeplune.h`、`LocalWriteBinding.swift`。
- [x] **C-05c** 宽编辑工作区在既有条目编辑时显示分组选择器；字段有改动时一次 `edit` 携带 group，只有分组改动时一次 `move_entry`；均只接一次安全 `save`。取消、失败重试、重名/切换条目和锁定清除沿用同一草稿路径；新增 Widget 测试覆盖一次编辑+移动、仅移动、保存失败重试和取消。证据：`entry_workspace.dart`、`main.dart`、`editing_test.dart`。
- [x] **C-05d** 独立 KeePassXC 验证：合成 4.1 条目从嵌套分组移到根分组并修改六个字段，重开后父组、字段、单次历史、标签、保护位、附件与图标保持，源文件不变。证据：`scripts/verify_edit_move.py`、`progress.md`。
- [x] **C-05** 既有条目字段编辑与分组移动合并为单个 Rust 原子命令、一次历史快照和一次安全写盘；取消、失败重试、冲突与锁定在途结果均验证。Rust/Native/Flutter、独立 KeePassXC 往返、取消、保存失败重试、冲突恢复与锁定撤销均有定向测试；真实 GUI 单击保存与 P0 端到端归 C-07/G-02。
- [x] **C-06a** 宽编辑草稿撤销/重做：记录字段值、Protected、移除/新增、目标分组与模板快照，最多 60 步；标题栏提供撤销/重做按钮，文本编辑 350 ms 合并，分组/增删立即入栈，保存/取消后清理。Widget 测试覆盖文本改动的撤销/重做与分组变更的历史顺序。证据：`main.dart`、`entry_workspace.dart`、`editing_test.dart`。
- [x] **C-06b** 宽编辑工作区新增 TOTP 编辑：可从零添加 `otp` 字段，`otp` 以“一次性密码 (TOTP)”标签且始终掩码；保存前通过新 ABI `kl_totp_validate` 校验标准 `otpauth://totp/`，无效 URI 阻断保存并保留草稿，有效时以 Protected 字段写入。Widget 测试覆盖添加/有效保存/无效阻断。证据：`entry_workspace.dart`、`main.dart`、`keeplune.h`、`editing_test.dart`。
- [x] **C-06c** 既有条目标签编辑：`EntryDetail` 增加有界 `tags`，工作区以 chip 增删标签并纳入撤销快照；字段/分组/标签可在一次 `edit` 中提交，空字段 + 标签变更也允许，标签为空时清除。Native 新增 `kl_local_edit_with_tags`，校验 0–64 个唯一标签、单标签 ≤128 字节、总 ≤2048、禁止分号/控制字符；模板切换/新建条目标签暂不写入。KeePassXC 独立重开确认替换后的标签与字段/单次历史/附件/图标保持。证据：`editing.rs`、`local.rs`、`entry_workspace.dart`、`verify_edit_move.py --tags`。
- [x] **C-06d** 新建条目的模板切换纳入草稿撤销/重做：切换前/后各入栈一次，撤销恢复旧模板字段，重做恢复新模板；不再清空历史。Widget 测试覆盖登录模板↔安全笔记的撤销/重做。证据：`main.dart`、`editing_test.dart`。
- [x] **C-06e** 新建条目支持标签：`create_entry` mutation 增加有界 `tags`，Native JSON 默认空数组保持旧客户端兼容，结构 staging 将标签写入新条目；工作区标签对话框同时用于新建/编辑，创建时随一次 mutation + 一次 save 写入。Widget 测试覆盖新建标签保存；标签编辑改为对话框，避免挤占主表单。证据：`structure.rs`、`local.rs`、`entry_workspace.dart`、`editing_test.dart`。
- [x] **C-06f** TOTP 编辑的独立客户端验证：Rust 产品 staged edit 在同一条目中加入 `otp` URI 并标记 Protected，KeePassXC 重开确认 URI 精确值、保护位、字段/分组/单次历史/附件与图标保持。证据：`verify_edit_move.py --totp`。
- [x] **C-06g** 编辑草稿自定义字段排序：工作区每个自定义字段提供“上移/下移”，只重排当前草稿字段，立即进入撤销快照；Widget 测试覆盖顺序变化与撤销恢复。KDBX 字段本身无序，持久化次序不承诺；附件同草稿仍未完成。
- [x] **C-06h** 新建条目标签独立客户端核对：`management_smoke` 的 create_entry 写入 `["synthetic-new-tag"]`，`verify_management.py` 在 24 个 KDF/凭据组合中让 KeePassXC 重开后确认新条目 Tags 含该标签，原库语义与附件保持；源文件不变。证据：`management_smoke.swift`、`verify_management.py`。
- [x] **C-06i** 附件移除同草稿：`edit` 新增 `removeAttachments`，由 `kl_local_edit_with_removals` 在同一个克隆的字段/分组/标签编辑中删除附件；缺失名称整体拒绝。工作区加载附件并以 chip 标记移除，保存时随字段一次提交。Rust 附件测试 + Widget 测试覆盖；附件新增同草稿仍未实现。证据：`editing.rs`、`local.rs`、`LocalWriteBinding.swift`、`entry_workspace.dart`、`editing_test.dart`。
- [x] **C-06j** 仅附件草稿的取消保护：已有条目只新增或只标记移除附件时，取消会询问是否放弃；继续编辑保留选择，确认放弃才清理暂存，不写盘。Widget 覆盖两种路径；隔离 Release 合成附件实机确认移除→取消→继续→取消→放弃的完整流程。
- [x] **C-06k** 新建条目同草稿添加附件：编辑器可在没有选中既有条目时暂存多个附件，保存通过 createEntry 一次提交字段/标签/附件；失败保留草稿，候选创建失败可重试，写盘失败只重试 save 不重复创建。241 项 Flutter 测试、静态分析、隔离 Release 构建/实际窗口保存通过；KeePassXC 重开确认恰好新增一条、两个附件字节精确、无初始历史。加密草稿恢复由 C-06k2 四凭据验证；完整 GUI 故障/Sandbox 矩阵仍归 G-02。
- [x] **C-06k1** Rust 创建候选同时接收字段、标签与有界附件：借用二进制输入，在克隆前校验名称、重复、数量和资源预算，附件以 Protected 内容加入新条目；一次加密候选，不追加虚假历史。85 项 KDBX local-write 测试通过，其中新增合成测试核对加密重开、空附件、保护位、原库不变及无效附件整批拒绝。Native local-product Release 编译和最终创建定向测试通过；Native JSON 旧入口仍传空附件。Foundation 全量随后退出 0；产品 UI 与独立重开证据见 C-06k。
- [x] **C-06k2** Native/Swift 原子创建附件：新增借用描述符数组的 `kl_local_create_with_attachments` 与 C header/Swift 封装，字段/标签/二进制组成一个加密恢复候选。`verify_create_attachments.py` 在 AES-AES 四种凭据下核对重名整批拒绝、只增加一次 revision、锁定后旧命令拒绝、恢复草稿再保存；KeePassXC 独立重开核对六字段、标签、两个附件精确字节、无初始历史和原库不变。产品 Flutter/MethodChannel 入口与实际窗口成功保存见 C-06k；本切片不证明 App Sandbox。
- [x] **C-06l** 新附件暂存与撤销的一致性：移除新增附件只撤销对应 Native token，保留其他暂存附件；Widget 覆盖两个 token 中移除一个后保存另一个。隔离 Release 在合成库实际添加两个附件、移除第一个并保存，KeePassXC 独立重开确认第二个存在、第一个不存在；取消全量清理由 C-06j 覆盖。C-06 顶层仍未通过：C-06k 与同一 Rust candidate 缺口未解决。
- [x] **C-06m** 文件选择迟到结果撤销：编辑器关闭/重开或锁定后返回的暂存附件按 token 丢弃，不进入新草稿；macOS 宿主在打开文件面板前记录 generation。Widget 覆盖关闭并重开后的迟到结果；239 项 Flutter 测试、静态分析及隔离 Release 构建通过。真实文件面板期间的系统锁定仍归 G-02 实机矩阵。
- [x] **C-06n** Rust 已有条目字段/标签/附件增删同一候选：新增借用 EntryEdit 端口与 exact-revision 加密恢复准备，KDBX 一次克隆、一次原内容历史，允许显式移除后同名替换；无效附件整体拒绝。修复旧附件移除每个额外追加一条历史的问题，vendor 无历史追加的增删方法重建当前/历史引用。Application 89 项、KDBX 87 项、vendor 19 项、上游指纹还原、workspace all-features clippy 和 Native Release 编译通过。产品接入及实际保存见 C-06p；完整 C-06 尚未通过。
- [x] **C-06o** Native/Swift 原子编辑附件桥接：新增 kl_local_edit_with_attachments、C header 生命周期/错误合同与 Swift editEntry，复用有界二进制借用。Native 12 项测试、all-features clippy、Swift 6 编译通过；verify_atomic_edit_attachments.py 在 AES-AES 四凭据验证精确 revision、无效附件拒绝、一次历史、权限失败不写盘、锁定后拒绝旧命令、加密草稿恢复再保存，并由 KeePassXC 核对当前附件字节与历史 XML。新建附件四凭据回归通过；Flutter 与实际窗口成功保存见 C-06p；本切片无 Sandbox 证明。
- [x] **C-06p** 已有条目 Flutter 原子编辑入口：移除逐个 applyStagedAttachment 流程，编辑器一次发送字段/目标组/标签/附件增删和精确 revision；候选失败保留 token，写盘失败仅重试 save。243 项 Flutter 测试、静态分析、隔离 Release 通过；实际窗口改标题/移除旧附件/新增两个附件一次保存后，KeePassXC 核对字节精确、历史只加一条、旧附件保留在历史、其他字段/保护位/标签/图标与合成源文件一致。完整 GUI 故障/Sandbox 仍归 G-02。
- [x] **C-06q** 模板不锁定字段结构：所有标准/自定义字段均可从字段菜单移除并撤销/重做，空模板可创建；菜单合并自定义字段排序/移除，减少常驻按钮。Rust 88 项、Flutter 246 项、静态检查/Release/Foundation 通过；AES-AES 四凭据下独立 KeePass 引擎确认五个标准字段实际删除、一次历史与完整语义/二进制保持，XC 导出时补空标准字段的行为另行标明。隔离 Release 实际删除五字段、撤销/重做、保存并由独立引擎复核，重开后列表/详情显示中性“条目”，其他内容保留。
- [x] **C-06r** 修复撤销/重做后的字段保存基线：历史快照保留已提交原值，恢复 TextEditingController 时不把草稿当前值当成原值；增强回归真正保存重做后的标题与分组，核对字段 edit 和一次 save。修复前此回归失败，修复后全套 Flutter 测试通过，B-07f 进一步完成实机重做保存与 KeePassXC 独立重开；不新增顶层验收项。
- [x] **C-06** 同一编辑草稿已补齐附件、标签、TOTP、字段排序和撤销/重做；Protected 显示/复制与保护位保留有测试，新建与既有条目字段/附件原子提交经独立客户端/实机验证，模板任意字段增删和无标题展示经 C-06q 验证。实现切片通过；完整 P0 GUI/Sandbox、VoiceOver 和发布验收仍归 G-01/G-02。
- [x] **C-07a** 保存成功详情刷新：隔离 Release 通过自动打开/解锁、工作区改标题、保存，实机截图确认列表与详情标题均为新值；修复保存后仅传 id 导致详情回退为“条目”/用户名丢失的问题。证据：`target/c07-saved2.png`、`main.dart`、`editing_test.dart`。
- [x] **C-07b** 保存失败实机保留草稿：隔离 Release 在保存阶段注入写入失败，工作区保持打开，标题“Synthetic GUI saved”、用户名、密码与自定义字段全部保留，显示“修改已保留，但尚未写入密码库…”，按钮变为“重试保存”；关闭选项为“保留修改并关闭”。证据：`target/c07-failed2.png`。
- [x] **C-07c** 历史记录实机界面：隔离 Release 打开富历史合成库，选中条目后打开“历史记录”，实机显示 2 个历史版本、每版 4 字段/2 附件、分页与刷新/关闭/恢复按钮；真实恢复点击与历史撤销仍由 Native/Widget 测试覆盖。证据：`target/c07-history.png`。
- [x] **C-07d** 历史恢复实机：隔离 Release 在历史对话框选择版本、确认恢复、保存；实机详情切换到恢复版本字段，保存后无未保存标记；同时修复历史恢复/附件刷新后仅传 id 导致详情回退“条目”的问题（统一 `selectRefreshedEntry`）。证据：`target/c07-history-saved.png`、`main.dart`、`editing_test.dart`。
- [x] **C-07e** 历史撤销实机：隔离 Release 在历史恢复并保存后再次恢复上一版本，KeePassXC 导出确认当前条目的全部字段值与原始库一致（Notes/Password/自定义/标题等），历史版本数按预期增长；截图与恢复前一致，差异由导出值核对。证据：`target/c07-history-undone.png`、KeePassXC 字段对比。
- [x] **C-07f** 历史恢复一次保存实现：确认后只接受一次恢复并安全保存，保存成功才关闭；失败冻结历史选择且只重试save，取消授权/已有dirty/冲突与锁定迟到结果明确处理。新增12项及旧8项定向测试、全442项Flutter通过。Release21真实Sandbox确认后保存并冷启动重开，KeePass完整字段/历史/附件比较、独立重存复核及KeePassXC重开/3份当前附件字节通过。历史手动删除仍缺，C-07保持开放。见history-restore-save-gui-evidence.json。
- [x] **C-07g** 单历史版本手动删除源码闭环：typed DeleteHistory绑定原始index/revision，Rust强制高风险快照、只删所选版本不新增current历史/不改当前条目；vendor资源引用重建只清新孤儿，未知资源保留。Flutter明确确认、一次保存、失败仅save重试、锁定/切库撤销。275项workspace Rust、20项vendor定向、525项Flutter、两配置Clippy/analyze通过；既有24种历史恢复/反向恢复的48份快照独立全比较/重存/XC附件回归通过。实机删除/容量独立触发/XC创建输入来源尚待补，C-07保持开放。见manual-history-delete.md。
- [x] **C-07** 完成ENTRY-01/02、HIST-01/02的有限端到端验收。新建/编辑取消、失败保留和成功才更新详情沿适用既有GUI及未改变协调器回归；Release26实机再次验证默认遮蔽、显式显示/复制反馈、锁定撤销。历史恢复先保留当前、数量独立触发已有证据；本轮补XC创建输入、单版本删除3→2、备份失败阻断/恢复、容量单独触发3→0、精确高风险点、冷重开、KeePass严格完整比较/独立重存和XC附件字节。修复25暴露的custom图标fallback丢失，比较器不放宽。见entry-history-acceptance.md及history-delete-size-gui-acceptance.md；这不等于全部G/VoiceOver/F2或剪贴板物理字节均验收。

### D — 内容组织

- [x] **D-01** 分组上下文创建、一次安全保存和 80 层合成树浏览切片。提交 `8f9fa68`，证据：`progress.md` 分组记录。
- [x] **D-02** 分组重命名/移动/回收/恢复完整闭环与深层同名路径呈现；跨客户端复核。`GroupSummary` 增加完整 `path`，分组列表 tooltip 显示路径；`deep_group_smoke.swift` 在 80 层合成库中重命名第 80 层为第 40 层同名、创建目标组、移动、移入/恢复回收站，KeePassXC 重开确认 82 个分组节点、两个同名路径可区分且深层组位于目标组下。验证：`verify_deep_group_edit.py`、`verify_recycle.py`。真实 GUI 拖放/路径展示与 Sandbox 归 G-02。
- [x] **D-03a** 标签写入 KDBX：新建/既有条目均可设置标签，标签与字段/分组同批 staged edit 或 create mutation，KeePassXC 独立重开确认保留；标签不进入本地偏好。证据：`C-06c`、`C-06e`、`verify_edit_move.py --tags`。
- [x] **D-03b** 收藏只存本地元数据：Native 按 vault sourceID 存 UserDefaults 条目 UUID 列表（上限 4096）；Flutter 详情星标切换、列表星标提示、侧栏“收藏”过滤当前页，锁定清空状态。Widget 测试覆盖收藏/取消/过滤/空状态。证据：`CoreBridge.swift`、`main.dart`、`editing_test.dart`。
- [x] **D-03c** 最近使用只存本地元数据：Native 按 sourceID 维护最近 50 个条目 UUID（LRU 去重），Flutter 详情成功后记录、侧栏“最近使用”按本地顺序过滤当前页、锁定清空。Widget 测试覆盖记录/过滤；不读字段内容、不写 KDBX。证据：`CoreBridge.swift`、`main.dart`、`editing_test.dart`。
- [x] **D-03** 标签写入 KDBX；收藏、最近使用只存本地元数据，不污染 KDBX。标签、收藏与最近使用均已实现并测试；跨页范围由 D-06 补齐。
- [x] **D-04a** 批量回收站事务：`VaultMutation::Batch` 接受 1–100 个唯一 entry/group 的 trash/restore/delete，先在原文校验、再对一次克隆应用、最后一次 publish/save；失败丢弃整个克隆，不落部分结果。Flutter 批量选择当前页并发送单个 `batch` mutation；Native/Swift 脚本两条目一次保存、KeePassXC 重开确认同组回收。Widget 测试覆盖选择与单次 batch。证据：`structure.rs`、`local.rs`、`batch_smoke.swift`、`verify_batch.py`。
- [x] **D-04b** 批量移动事务：`Batch` 扩展 `move_entry`/`move_group`，校验目标存在且未回收，克隆内逐个移动后一次 publish/save；Flutter 批量选择栏加入“移动”目标分组对话框，发送单个 batch。`verify_batch.py` recycle/move 2/2，KeePassXC 重开确认两条目同组/同目标；Widget 测试覆盖选择、目标与单次 batch。证据：`structure.rs`、`local.rs`、`batch_smoke.swift`、`verify_batch.py`。
- [x] **D-04c** 批量标签事务：`Batch` 增加 `add_tags`，保留既有标签、逐条目校验并追加历史；Flutter 批量栏“标签”对话框输入逗号分隔标签，发送单个 batch。`verify_batch.py` recycle/move/tags 3/3，KeePassXC 重开确认两条目均含新标签；Widget 测试覆盖输入与单次 batch。证据：`structure.rs`、`local.rs`、`batch_smoke.swift`、`verify_batch.py`。
- [x] **D-04** 多选与批量移动、标签、回收站操作作为一次可靠事务；失败不允许只保存部分结果。批量回收站/移动/标签均通过同一克隆 publish；批量选择当前页。真实 GUI/Sandbox 归 G-02。
- [x] **D-05** 持久化结构操作以Rust逆向命令作为新安全事务撤销/重做，非整库回滚；覆盖条目/分组/标签/复制/可恢复回收及批量、多步，永久删除为不可撤销边界。只有确认持久化才推进游标，失败/真正Uncertain/外部改写/锁定/授权及组合预算均受检。19场景126份独立快照，实机移动/标签/分组forward/Undo/Redo18份完整独立比较，原生菜单/焦点/锁定/冷启动及Release27正式更新通过。详见structural-undo-acceptance.md；不替代全P0/Sandbox/VoiceOver/F2/发布门槛。
- [x] **D-05a** Rust有界结构逆向记录与新安全事务：精确位置/标签差值/创建对象见证，无整库回滚；确认落盘才推进，锁定/授权与不支持的修改清理，组合steps/atoms/affected及字节预算在接受前拒绝。Core116、KDBX127、vendor23+fallback1及严格默认/all-features检查通过；完整桥接、实机及顶层D-05尚在后续集成验收。
- [x] **D-05b** 类型化Native/Flutter结构撤销与薄Swift菜单路由源码：输入/草稿优先，不落入密码库Undo；固定revision失败只重试保存，已Clean回执失败可验证后幂等确认，读取刷新失败明确已保存。Native60、Core116、Flutter557/analyze、默认/all-features Clippy及四凭据ABI验证通过；Release27已重建并签名，但本切片不声称原生菜单或完整D-05实机通过。
- [x] **D-07a** 原生修饰键点击：CoreBridge 在真实 `leftMouseDown` 捕获 Command/Shift，Flutter 条目点击读取该次快照；隔离 Release 合成库实测 `⌘` 加选、减选及 `Shift` 范围选择均生效，批量态秘密遮蔽。异步点击增加 operation/页请求/激活序号过期检查；211 项 Flutter 测试与静态分析通过。
- [x] **D-07b** 原生全选焦点路由：Edit 菜单在已解锁 Flutter 列表焦点下启用“全选”，Flutter 将同一命令按焦点分流到当前可见条目或文本控件；隔离 Release 实测 `⌘A` 勾选两条可见条目，搜索框聚焦时仅选中 `synthetic` 文本。212 项 Flutter 测试通过。
- [x] **D-07c** 右键选择规则：右键已选条目保留批量选择并显示批量菜单；右键未选条目退出批量态、切为该条目的单选详情并显示单条菜单。Widget 与隔离 Release 合成库实测两条路径；213 项 Flutter 测试及静态分析通过。隔离应用已退出、注销并移入废纸篓。
- [x] **D-07d** 批量收藏：批量工作区及右键菜单提供收藏/取消收藏所选；Native 验证 1–100 个唯一条目 ID、4096 个本地收藏上限后一次更新 UserDefaults，不写 KDBX。隔离 Release 合成库实测两条收藏数 0→2→0，214 项 Flutter 测试及静态分析通过。
- [x] **D-07e** 批量标签移除事务底座：Rust `remove_tags` 仅移除选定条目的指定直接标签，保留其他标签；Batch 在原库预验证后于一个克隆中提交，追加历史且一次保存。合成库测试核对原库不变、加密重开后两条目独有标签保留及重复 ID 拒绝；Swift/Native `verify_batch.py` 四模式通过，KeePassXC 独立重开确认移除结果。界面三态仍缺。
- [x] **D-07f** 批量标签三态界面：逐条读取 Rust 只读详情中的直接标签，显示全部拥有、部分拥有及新标签全部未拥有；按单个标签增减生成一次 Batch，批量写入先取得编辑目录授权并拒绝隐藏/过期选择。隔离 Release 合成富内容库实测两条目的三态、首次授权、移除共同标签及 File 菜单保存；KeePassXC 重开确认各自独有标签保留、原合成源不变。217 项 Flutter 测试及静态分析通过；取消授权不启动 mutation。
- [x] **D-07g** 批量复制 Rust/Native 事务底座：`copy_entry` 仅在 1–100 个唯一来源的 Batch 中接受；每个副本在原分组取得新 UUID，复制当前字段及保护位、标签、图标、附件和当前元数据，创建/修改时间重置，不继承旧历史。预验证回收站、容量与资源预算，整批在单个 staged model 中发布。合成 Rust 测试验证原库不变、加密重开和副本边界；Swift Native 及独立 KeePassXC 五模式批量往返通过。Flutter 操作入口与实际 GUI 仍缺，D-07 总项未通过。
- [x] **D-07h** 批量工作区增加“复制所选”入口，右键菜单同步；仅对当前可见的活动选择提供操作，经既有目录授权和选择代次验证后发出一次 `copy_entry` Batch。狭窄窗口把文字操作放在可换行的批量详情区，避免列表工具行溢出。Widget 全量 234 项、静态分析和隔离 Release 实机通过；合成库 2→4 个活动条目，保存后 KeePassXC 独立重开确认 4 个不同 UUID。隔离应用已正常退出、注销并移入废纸篓。
- [x] **D-07** 规格 §11 的多选交互切片已覆盖修饰键、当前可见列表全选、右键选择规则、批量移动/标签三态/收藏/复制条目/回收站，且批量态不展示单条秘密详情。D-07a–h 各有 Widget、Rust/Native 与合成库 GUI 证据；已保存的批量复制由 KeePassXC 独立重开确认。主菜单、右键、Toolbar、快捷键共用 ActionRegistry 仍归 B-07；第 15 节完整 P0 GUI/Sandbox 仍归 G-01/G-02。
- [x] **D-06** 收藏与最近使用跨页范围：Flutter 逐页读取 Rust 的 100 条摘要页，只保留本地元数据 UUID 命中的条目；最近使用按本地顺序显示，过滤后的总数与翻页一致。101 条合成库测试覆盖第二页收藏与最近使用，206 项 Flutter 测试通过；真实 GUI/Sandbox 验收仍归 G-01/G-02。

### E — 备份与冲突

- [x] **E-01a** 自动备份轮换策略（纯 Rust）：输入加密备份点，保留最新高风险保护点和最新点，优先近 7 天每日点、再按 7 天桶保留较早周点，最后按时间填充；手动备份排除，上限 0–100（默认新库 12）。测试覆盖 limit=0/1、高风险不可丢、日/周分布和去重。证据：`crates/vault_application/src/backup.rs`。
- [x] **E-01b** 备份文件名与每日首次判定：`BackupDescriptor` 生成/解析 `keeplune-backup-<vault16>-<unix>-<a|h>-<seq>.kdbx`，拒绝路径、手动名、大写/错误身份与额外后缀；`daily_snapshot_due` 按 UTC 日判断当天首次，缺失/未来时间视为需要快照。测试覆盖往返、越界/路径拒绝与跨日边界。证据：`backup.rs`。
- [x] **E-01c** 自动备份索引：`BackupIndex` 持久化有界条目（版本、库身份、上限、descriptor），新增/去重/库身份校验，`prune` 复用轮换策略并返回被移除项，JSON 编码 ≤64 KiB、解码拒绝手动/重复/错库/超限/非法名。测试覆盖往返、prune 保留高风险、重复/错库/篡改拒绝。证据：`backup.rs`。
- [x] **E-01d** Rust 备份文件存储：`BackupWorkspace` 在私有 0700 目录中创建有界加密备份文件（O_NOFOLLOW、0600、32 MiB 上限），索引原子 `index.json` 落盘，写文件→更新索引→删除轮换项的顺序保证崩溃时最坏留下孤儿文件而非悬空索引；拒绝路径穿越、symlink、损坏索引与手动 kind。测试覆盖文件/索引持久化、轮换删除、重开、symlink 与损坏索引。证据：`crates/vault_storage/src/backup.rs`。
- [x] **E-01e** Native 每日备份接线：新增 `kl_backup_due`/`kl_backup_create` ABI；Swift 在可编辑保存前读取当前加密字节，按 App Support/Backups/<vaultID> 检查当日快照并写入，失败则取消保存并显示明确错误。ABI 测试覆盖 due→create→due=false、密文文件落盘。证据：`CoreBridge.swift`、`lib.rs`、`keeplune.h`。
- [x] **E-01f** 高风险前快照与备份设置：`delete_entry`/`delete_group`/`empty_recycle_bin` 和修改解锁凭据前强制创建高风险快照，失败取消操作；偏好新增“自动备份”开关与 1/3/6/12 份上限（旧四字段偏好迁移为开启/12），Native/Flutter 设置同步，保存 hook 读取偏好。测试覆盖高风险 ABI 文件名、偏好迁移/校验、设置 UI 保存。证据：`CoreBridge.swift`、`AppPreferences.swift`、`preferences_dialog.dart`、`preferences_smoke.swift`。
- [x] **E-01g** 备份浏览入口：新增 `kl_backup_list` ABI（JSON 名称/时间/kind，手动排除），Native `backupList` 通道与设置窗口“浏览备份…”按钮，Flutter 对话框按时间列出每日/高风险备份并显示文件名。Widget 测试覆盖普通/高风险条目与关闭；ABI 测试覆盖列表内容。证据：`lib.rs`、`keeplune.h`、`CoreBridge.swift`、`main.dart`、`AppDelegate.swift`。
- [x] **E-01h** 备份只读校验：`kl_backup_verify` 读取私有备份并用其主密码通过 `KdbxCodec` 解锁，只返回库名与条目数，不改变当前会话/source；Flutter 备份列表可输入该备份密码并显示校验结果或错误。Widget 测试覆盖成功路径与关闭；Native 构建通过。证据：`lib.rs`、`keeplune.h`、`CoreBridge.swift`、`main.dart`。
- [x] **E-01i** 备份恢复闭环：`kl_local_restore_backup` 先校验备份密码，再为当前文件创建高风险安全快照，最后用 authorized directory provider 以观测版本为 expected 原子替换；外部改变返回 Conflict，成功后锁全部会话/source。Flutter 恢复前确认、阻止未保存草稿、成功后回到欢迎页并提示重新打开。Widget 测试覆盖确认、恢复与回到欢迎页。证据：`local.rs`、`LocalWriteBinding.swift`、`CoreBridge.swift`、`main.dart`。
- [x] **E-01j** Native/Swift 备份恢复实机验证：两个不同合成 KDBX，当前库解锁后恢复一份备份；恢复文件字节与备份完全一致、原输入不变、KeePassXC 可重开、恢复前高风险快照存在、旧会话/source 已锁定。证据：`foundation/harness/restore_smoke.swift`、`scripts/verify_restore.py`。
- [x] **E-01k** 恢复后自动重开：Native 在替换成功后创建新的读取 bookmark，通过既有 `openLocation` 重新打开同一路径并返回名称/selection；Flutter 恢复成功显示该库解锁页，提示“备份已恢复，请使用该备份密码解锁”。Widget 测试覆盖恢复后解锁页。证据：`CoreBridge.swift`、`main.dart`、`preferences_test.dart`。
- [x] **E-01l** 恢复失败矩阵（密码/损坏）：`verify_restore.py` 增加 wrong-password、corrupt-backup 模式；两者均拒绝恢复、当前 `rust.kdbx` 字节不变、不会创建恢复前高风险快照；正常模式仍通过 KeePassXC 重开并保留快照。证据：`restore_smoke.swift`、`verify_restore.py`。
- [x] **E-01m** 恢复写入失败矩阵：新增 read-only-vault 模式，在替换前把当前目录设为不可写；恢复被拒绝、当前文件字节不变，且替换前高风险快照保留。与 wrong-password/corrupt-backup 组成 4/4 故障矩阵。证据：`restore_smoke.swift`、`verify_restore.py`。
- [x] **E-01n** 备份信息 UI：`kl_backup_list` 增加文件字节数（`BackupWorkspace::snapshot_size`，≤32 MiB/合法名校验）；Flutter 列表显示“每日自动/高风险 · 2.0 KB · 文件名”。ABI/Flutter 测试覆盖大小字段。证据：`backup.rs`、`lib.rs`、`preferences_test.dart`。
- [x] **E-01o** 恢复冲突 UI：Native provider 以观测版本为 expected，外部改变返回 Conflict；Flutter 将 `core_10` 映射为“密码库文件已改变，未执行替换”，保留当前视图。Widget 测试 mock `core_10` 覆盖提示与当前库不被清空。外部客户端真实注入仍缺。证据：`main.dart`、`preferences_test.dart`。
- [x] **E-01** 自动备份新库默认开启、最多 12 份；每日常规快照与高风险操作前快照、按时间分层轮换；手动备份不参与轮换。已实现开关/1–12 份、命名/索引/文件存储、每日首次、高风险前快照、浏览/大小、只读密码校验、恢复前安全快照、原子替换、自动重开与错误密码/损坏/只读失败/冲突 UI 矩阵。真实 ENOSPC、外部客户端精确注入、GUI 自动重开与 App Sandbox 验收归 G-02 风险披露。
- [x] **E-02** 历史快照以对应主密码校验，恢复前保护当前文件，恢复后可重开；合成故障注入与 KeePassXC 独立核对。`verify_restore.py` 的 different-password 模式用 KeePassXC 将备份改为不同密码后恢复：当前库仍能解锁、恢复只接受备份密码、恢复前高风险快照保留、恢复文件由 KeePassXC 用备份密码重开；矩阵 5/5。
- [x] **E-03** 外部文件修改检测与用户可理解的冲突恢复流程；禁止静默覆盖，覆盖 FILE-01/02 的故障矩阵。新增 `conflict_smoke.swift`/`verify_conflict.py`：真实 Native 保存成功后由外部写入替换文件，再次保存返回 `KL_CONFLICT`，外部字节原样保留、源文件不变；Flutter 既有取消/另存/重载/锁定与冲突保留测试覆盖用户流程。真实 GUI 外部写入与 Sandbox 归 G-02。

### F — 工具与设置

- [x] **F-01** 密码生成器完成 CSPRNG、策略、草稿插入而非立即持久化的安全验收；生产熵源为 `getrandom::fill`，拒绝采样+全候选拒绝、非法策略先于熵读取失败、锁定竞态不返回在途值；Flutter 只填草稿不 apply/save。证据：`docs/specification/password-generator-acceptance.md`、`password.rs` 测试 4/4、generator Widget 测试 4/4。未做 FIPS/统计认证。
- [x] **F-02a** Rust 领域层实现 RFC 6238 TOTP：解析标准 `otpauth://totp/` URI、Base32 秘钥、SHA-1/SHA-256/SHA-512、6/8 位与 1–300 秒周期、倒计时秒数；RFC 官方向量逐条通过，HOTP/重复 secret/非法参数拒绝，秘钥使用 zeroizing 缓冲且 Debug 脱敏。证据：`crates/vault_domain/src/totp.rs`、`progress.md`。
- [x] **F-02b** 增加 session-bound `kl_entry_totp` ABI：只从条目 `otp` 字段内部读取并计算，响应仅含 code/digits/period/expires_in/epoch/revision；URI 与秘钥不出 Core，`unix_seconds=0` 用系统时钟，C header、Swift CoreBridge 与错误/零长度合同已更新。证据：`crates/vault_native/src/lib.rs`、`keeplune.h`、`CoreBridge.swift`。
- [x] **F-02c** Flutter Inspector 显示 TOTP 验证码、倒计时与即将更新提示，复制走受保护剪贴板；详情不再把 `otp` 当普通字段展示，锁定/切换条目取消计时器并清除验证码。Widget 测试覆盖显示、复制与锁定清除。证据：`apps/desktop/lib/main.dart`、`editing_test.dart`。
- [x] **F-02** TOTP 覆盖 RFC 向量、6/8 位与算法、KeePassXC URI 往返及锁定撤销。RFC 向量/算法与 6/8 位由领域测试覆盖；真实 KeePassXC 导入的合成 URI 经 Native 在实机 Inspector 显示验证码与倒计时，锁定后清除、重新解锁后恢复；URI 存储往返由 A-03d 覆盖。深色/高对比/文本缩放与 VoiceOver 视觉矩阵归 B-06。
- [x] **F-03a** 设置窗口快速解锁状态：Native 设置新增“快速解锁”段，用 `LAContext.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics)` 显示此 Mac 是否支持生物识别；明确 V1 仍要求主密码、未启用生物识别解锁。macOS Release 构建通过。真实 Touch ID/辅助功能实测未启用。
- [x] **F-03b** 设置窗口布局修正：SettingsView 最小尺寸 520×520、顶部对齐，独立窗口内容由 480×352（底部裁切）扩到 520×552；“外观/备份/安全”全部可见，快速解锁段可容纳。证据：`target/settings-window3.png`、`AppDelegate.swift`。保存/重开与辅助功能实测仍缺。
- [x] **F-03c** 设置保存/冷启动重开实机：隔离 Release 设置深色/紧凑/3 份备份，退出后重新启动，设置窗口仍显示深色、紧凑、3 份；`KeeplunePreferences.v1` 已持久化。截图 `target/settings-saved.png`、`target/settings-reopened.png`。保存由隔离自动化触发，不是人工点击。
- [x] **F-03d** 设置→浏览备份窗口交接：执行时重查当前库可用状态，隐藏设置、激活主窗口后派发既有备份浏览动作；Release 构建和实际设置→备份对话框→重开设置通过，不改变备份文件逻辑。F-03 其余规格缺口见下行。
- [x] **F-03e** 启动恢复最近库：新增默认关闭的持久化开关，Native/Flutter 设置一致；启用后复用最近书签打开至锁定认证页，失败保留手动打开，迟到读取不覆盖手动选择。旧偏好迁移/独立冷进程、五场景 Widget、308 项全套、Foundation、Release 与开启/关闭两轮实机冷启动通过；非敏感导航恢复及其余设置范围仍缺。
- [x] **F-03f** 手动备份：设置与 File 菜单共用 ActionRegistry，复用加密副本的独占创建/验证/不确定结果复核，成功后释放请求而不 finish/切库；未保存修改与状态读取失败阻断。314 项 Flutter、Foundation、Release、实机创建/取消、KeePassXC 逻辑内容一致与源哈希不变通过，见 manual-backup-acceptance.md；完整 Sandbox/格式凭据矩阵未据此放行。
- [x] **F-03g** 补齐规格 §6.3 的 File→浏览密码库备份，设置与菜单共用 AppCommand.backupList；Native 同时检查当前库与在途操作资格。314 项 Flutter、Release 和实际欢迎页禁用/解锁启用/对话框期间禁用验证通过，重复请求不创建第二个浏览框。
- [x] **F-03h** 恢复非敏感导航：Native/Flutter 设置新增默认关闭的选项；只按密码库保存固定栏目或分组 UUID，解锁后恢复、删除分组回到全部，关闭清除；不保存搜索、标签文本或条目详情。Swift 6 持久化/隔离/容量/非法输入、329 项 Flutter、analyze、Release 与实机锁定/冷启动/分组/关闭重开验证通过，见 navigation-restore-evidence.json。VoiceOver 和 F-03 总验收未通过。
- [x] **F-03i** 修复自动备份跨库索引和份数失效：专属索引/临时文件按库隔离，所有备份名称绑定当前库，旧索引仅由所属库迁移且不改原字节，当前份数在下一次成功快照生效。修复前三项回归失败；修复后九项存储、严格 Clippy、Native C ABI、正式 Swift 双库和五场景恢复/KeePassXC 通过，见 backup-isolation.md。仍未实现外部备份目录选择，不关闭 F-03。
- [x] **F-03j** 授权目录备份存储与四个 additive C ABI：固定目录 FD、同步 Native fence、无 FD 保留/复制、输出预检、撤销清空与发布不确定性；14 项存储、3 项 ABI、两组严格 Clippy、Swift 6/默认与 qualified 新归档符号隔离、私有目录五场景恢复/KeePassXC 通过，见 scoped-backup-contract.md。未完成外部位置设置、持久授权、scoped restore 和真实 Sandbox，不关闭 F-03。
- [x] **F-03k** 备份恢复生命周期修复：独占 Core restore ticket、原目录与备份目录 scoped restore、锁定/撤销/外部变化拒绝、份数1保留恢复输入、Native 不确定结果与弹窗撤销。Core96/存储17/两组14场景及17项界面定向验证通过；Flutter全套333项/analyze/当前Release构建及单库GUI恢复、workspace全features严格Clippy通过，已复现独立F-03l草稿故障；全量 Foundation已进入Swift harness，尚未声称整轮通过。见 backup-restore-lifecycle.md / progress.md，不能视为真实 Sandbox 或完整 GUI 验收通过。
- [x] **F-03l** 修复“编辑→保存→恢复旧版本”后已保存草稿误报未保存：三目录同步恢复ABI、精确AlreadySaved归档、对应Core marker清理；旧缺少草稿授权的接口保留符号并拒绝写入。98项Core、Native严格Clippy、默认reader/qualified六符号隔离、私有/授权目录各20场景通过；当前隔离Release实际保存恢复后重认证无误报，KeePassXC与密文核对通过，加密档案保留。全量Foundation完整通过，真实Sandbox/完整发布关卡另验收。见backup-restore-saved-drafts.md。
- [ ] **F-03** 独立设置窗口补齐通用、备份、快速解锁状态等 PRD 项，保存/重开及辅助功能实测。保存/冷启动重开已有切片证据；对照 §12 已补非敏感导航恢复；自动备份位置已由F-03w补齐；§12应用与当前库设置字段均已实现并有有限实机证据；仍缺当前版本设置联合验收、主密码GUI失败/冲突/锁定代表分支及系统高对比与大文本。自动保存后的焦点修复与有限纯键盘复验见settings-keyboard-focus.md。备份浏览内已有校验/恢复流程；条件性快速解锁差距归 F-04b。上述是 F-03 原有范围的明确拆解，不增加 37 项总数。
- [ ] **F-03m** 补齐既有§12当前库设置需求：独立于App Settings的数据库菜单入口、名称、主密码重设、原生HistoryMaxItems/HistoryMaxSize与回收站配置；降历史上限明确确认并走Rust实际安全保存/修剪/恢复流程。名称/历史、回收配置及主密码一次保存已由F-03n–v提供限定验证；主密码写命令已在30ea6d9迁至typed Rust候选，595 Flutter/67 Native及独立四旧凭据迁移通过，Release32已由用户亲自提交合成新密码，官方完整Canonical/重存/XC附件、新开旧拒绝、精确高风险备份及冷启动新密码解锁通过；库元数据、历史、回收站和主密码写命令均已typed（见frb-gap.md），不再作为待迁移实现。仍缺当前版本设置联合验收、主密码GUI失败/冲突/锁定代表分支。此为原PRD范围拆解，不增加顶层37项。
- [x] **F-03n** 当前库设置Core切片：Domain/Application独立元数据投影（epoch/revision绑定）、名称及原始History双上限的确认后私有候选，复用资源预算/加密恢复/旧revision拒绝；7项新增回归及完整Foundation通过，KeePassXC四项候选全语义比对及原密文不变通过。未新增Native/FRB入口或真实写入准入；回收站只投影未改配置，完整F-03m保持未完成。见current-vault-settings-core.md与vault-settings-core-evidence.json。
- [x] **F-03o** 当前库设置类型化只读桥接：复用同一HostRegistry，显式host/会话/epoch并返回revision；缺省/无限制及64位原始历史上限保真，锁定/关闭撤销在途结果，Dart无旧通道回退且错误脱敏。2项新增Rust生命周期、14项Dart边界、362项Flutter与analyze/严格Clippy通过；未接产品表单或写入口，不关闭F-03m。见vault-settings-frb-contract.md。
- [x] **F-03p** 当前库设置Native暂存链路：既有合格context接受edit_metadata及revision，确认后历史双上限经原加密恢复链路提交；原生共享风险分类要求历史请求先创建高风险快照。Rust精确i64/非法输入、strict Clippy、Swift6四种凭据恢复→名称/历史修改→安全保存→普通重开检查通过；旧revision/未确认拒绝，产品表单/回收站配置/GUI仍缺。见vault-settings-native-write-contract.md。
- [x] **F-03q** Flutter当前库设置限定切片：独立File菜单/统一Action入口、类型化真实读取、名称和历史双上限一次安全保存，原值/无限制/精确单位、确认/取消/授权取消/失败仅重试save/锁定撤销；保留现有凭据入口，回收站只展示。374项Flutter、analyze、Release及实际Sandbox合成库保存、高风险快照、KeePassXC全语义/附件比对和标题更新通过；完整设置/凭据一次保存/VoiceOver仍缺。见current-vault-settings-ui.md与vault-settings-ui-evidence.json。
- [ ] **F-03r** Flutter设置内容迁移与旧SwiftUI内容删除已完成，独立NSWindow与必要系统适配保留；本项保持开放用于当前版本联合验收、系统高对比/大文本和完整键盘焦点链，不再列为迁移实现待办。既有B-04只证明原生窗口/密度切片，不能代替本项当前版本的完整验收；归入F-03原范围，不增加37项总数。实现已迁移并删除SwiftUI内容，387项Flutter/Release与实际保存、冷启动、草稿保留、备份转交通过；历史提前初始化曾解决空AX树（该旁白专用启动路径现已删除）；最小原生520×440浅/深色、键盘滚入和冷启动尺寸补验通过；实际高对比/系统大文本验收仍缺，故保持未勾选。见architecture-boundaries.md、flutter-settings-window-evidence.json。
- [x] **F-03s** 原生回收站策略Core：可选启用标记只改元数据/时间戳、不删除或新建内容；disabled拒绝trash且不静默启用，既有回收内容可恢复。99项local-write测试、KeePassXC开关与名称/历史共6项全语义/附件比对通过，完整Foundation按用户清理要求中断，未完成，后续另验收。尚未暴露产品开关/新写入口，禁用后的明确永久删除流程及GUI/Sandbox仍归F-03m，不改变37项总数。见recycle-policy-core-evidence.json。
- [x] **F-03t** 回收站配置与删除/恢复一次安全保存；禁用时明确永久删除确认、失败重试不重复修改，深层容器保护。12场景/24快照独立客户端通过；Release20合成Sandbox验证开关、取消删除、高风险备份在每日备份关闭时仍创建及失败阻断。GUI未提交永久删除，完整F-03m保持开放。见recycle-policy-interop.md及recycle-product-gui-evidence.json。
- [x] **F-03u** 修改凭据表单接受候选后一次安全保存，立即清空密码输入，失败仅重试保存，锁定撤销迟到结果；28项凭据测试及合并430项Flutter通过。Native AES-AES四模式16转换48快照独立验证通过。真实GUI仅打开/取消空表单，未提交新凭据，完整F-03m及FRB写迁移仍开放。见credentials-aes-transition-acceptance.md。
- [x] **F-03v** 当前库主密码重设按V1收敛：删除密钥/复合模式，只发handle/epoch/revision/password，产品路由拒绝额外参数；保留一次保存/失败只save重试/清秘密与撤销。32项定向、445项全套Flutter及analyze通过，小窗/2x文字覆盖。Release22合成GUI由用户亲自输入/确认/提交，新密码独立重开及旧密码拒绝、KeePass全语义/重存比较、3版历史/附件和1份精确高风险备份通过。随后Release32的typed重设已由用户实际提交并通过独立完整比较/新开旧拒绝/精确高风险点/冷重开，证据typed-master-password-2026-10-31/release32-gui-state.json。Native恶意参数拒绝与完整GUI失败矩阵未实测，不冒充完整F-03验收；内部四凭据能力保留，普通unlock/create跨平台残留另记。
- [x] **F-04** 仅在平台能力与安全门槛满足时接入生物识别；不满足时如实说明条件性功能状态。V1 决策为**不启用**：缺少 Keychain/Secure Enclave 主密钥包装、锁定/降级/撤销与独立安全评审；设置仅显示设备能力与“未启用”说明，不调用 evaluatePolicy、不存生物识别密钥。证据：`biometric-decision.md`、`AppDelegate.swift`。
- [x] **F-03w** 自动备份外部位置：Flutter选择/默认恢复/取消与失效状态，Native持久目录授权、同操作租约与同目录协调，全部备份入口复用Rust scoped规则。578项Flutter、严格Swift capability、四凭据ABI/scoped backup/20 restore回归通过；Release28合成APFS卷冷启动、离线拒绝/重试、两库隔离、精确快照/恢复、auto-off强制保护及浅深色/键盘通过。F-03整体与完整VoiceOver仍开放；见backup-location-acceptance.md。

- [x] **F-03x** 当前库设置四分支有限数据安全验收：Release46真实授权取消、必要备份失败不接受/保表单、接受后保存失败固定N重试、外部有效KDBX原子替换拒覆；4分支8原/独立重存产物完整Canonical、XC重开/3当前附件、0/3历史及5历史附件/保护/图标/删除对象保真，唯一高风险点匹配before，normalizer不变。发现接受前冲突无三选的UX缺口，另修不冒称完整F-03通过；见current-vault-settings-ui.md及evidence/vault-settings-faults-2026-11-01/。

- [x] **F-03y** 设置接受前冲突三选：取消保输入，确认重载处理无记录/旧已保存回执及外替书签，另存后仅确切副本续输入/重读revision/重确认。33定向、791全量Flutter/analyze、Release51签名；49另存3产物完整独立保真、51已授权保存后冲突重载/正常再解锁且external cipher保留。旧恢复传输仍归A-05，VoiceOver等父F-03未通过。见current-vault-settings-ui.md与release51-verification.json。

- [x] **F-04b系统存储适配（有限合成验证）** 独立DP Keychain/biometryCurrentSet/ThisDeviceOnly provider，精确add-only/借bytes/read/delete与错误分类；strictSwift6/macOS12编译、内存假SecItem harness和verifier3测试通过。未接产品/ABI，未真实Keychain或生物识别，store成功不是登记完成。见quick-unlock-provider.md。
- [x] **F-04b认证适配（有限自动化验证）** 独立零化one-shot材料与普通/quick/其他来源；摘要使用原KDF/认证/预算，readonly不升writer，quick/stage/改密不继承登记材料。默认1/local-write3、Foundation67/330.509s通过；4.0仅头拒绝非真实认证，未接Native/FRB/UI或系统授权。见quick-unlock-authentication.md。
- [x] **F-04b摘要路径互操作（六组合成验证）** KeePass独立输入→新摘要解锁/编码→KeePass完整比较/重存与KeePassXC语义/附件bytes，三KDF×两cipher均通过；旧普通24组另行回归，原件/已有输出不变。仅dev probe，无4.0/系统/GUI验收；见quick-unlock-interop.md。
- [x] **F-04b Core登记所有权（有限自动化验证）** exact来源/epoch/generation/revision登记、随机record/全局有界owner、typed readback结果、幂等receipt及迟到精确清理/失败债务/foreign不误删；默认11/可写11与Foundation67/336.505s通过。未接Native/真实系统，无跨进程日志或产品configured；见quick-unlock-enrollment.md。
- [x] **F-04b持久登记与macOS文件后端（有限验证）** durable Intent/Committed/Retired接入Core，默认16/可写16；macOS真实文件五组含三个直接退出子进程重开，Foundation67/338.013s及严格Clippy通过。冷恢复不自动Enabled，无断电或真实系统证明；见quick-unlock-durable-journal.md及quick-unlock-journal-storage.md。
- [x] **F-04b系统所有权协议（有限验证）** Rust固定payload/readback/owner，Swift三个操作强制owner并删除裸delete；Native五组与严格Swift注入/verifier3通过。真实Keychain owner匹配仍待签名实测；见quick-unlock-keychain-ownership.md。
- [x] **F-04b配置归属与改密撤销（有限自动化验证）** source唯一持久owner、认证前配置见证、所有bound改密先持久推进generation，旧会话/在途请求不能重标新版本；实际Core接受点接线。Core24、Native241/2父调用child、真实KDBX六场景及独立读取、Foundation67/348.960s通过。无产品系统桥接/真实Keychain证明；见quick-unlock-configuration.md。
- [x] **F-04b配置后Core认证（有限自动化验证）** 原source预算/快照/epoch发布、durableEnabled+Committed journal、Quick不再登记、provider取消最终门及跨process磁盘exact-current门；36定向/严格Clippy通过。平台联合与真实系统证明另验，见quick-unlock-source-authentication.md。
- [x] **F-04b真实平台接线与联合链路（合成系统后端）** C ABI27 source私有FD能力/Swift vtable取消、app primary前接纳、实际Rust→Swift→KDBX与跨process热缓存门；Core36/Native247及真实child/joint/Foundation70/347.463s、Release90本地签名构建通过。无真实Keychain或产品开启UI证明，app未安装并清理；见quick-unlock-platform-integration.md。
- [x] **F-04b类型化产品接入（有限合成验收）** Rust状态/开启/关闭/精确取消/quick attempt及自动冷协调、活动债务重试已接现有Flutter设置与锁定页；修复重新开启槽/日志争锁，Swift保持平台边界。Foundation70/291.093s、Native252/4 ignored、最终Flutter125/analyze及Release91有限GUI通过；真实Keychain/Touch ID仍缺，见typed-quick-unlock-contract.md。
- [ ] **F-04b** 可选择快速解锁的Core持久配置、owner/generation、改密撤销、Native系统provider与typed产品UI/冷协调已有实现及历史有限证据。**仍缺正确签名profile下真实Keychain/生物识别、冷启动与撤销联合验收**；不再把“仍未接typed UI”或旧禁用决策列为开发事实，不能用ad-hoc构建或LAContext能力判断替代真实验收。当前遵从用户不主动验证/构建要求。

### G — V1 发布门槛

- [ ] **G-01** 对照规格第 15 节逐条完成全部 P0：WIN-01、UI-01/02、VAULT-01/02、ENTRY-01/02、HIST-01/02、FILE-01/02、BACKUP-01/02、TOTP-01、RNG-01、ORG-01、MULTI-01、SEC-01、CROSS-01，并保存可复现证据。
- [x] **G-01a1** 修复锁定后的恢复状态遗漏：原生 `lockedRecovery` 在同一选中文件上重新检查加密草稿与当前密文，Flutter 在手动/系统锁定后更新恢复标记；Widget 验证锁定后的再次解锁先提供恢复选择。隔离 Release 编译通过。
- [x] **G-01a** 隔离 Release 用合成富内容 KDBX 4.1 复现批量编辑→锁定→恢复→保存：锁定后再解锁先展示“恢复修改”，重新授权同一目录后恢复未保存草稿，File 菜单保存清除 dirty。KeePassXC 独立导出核对两条目的 `shared` 均已移除、`first-only`/`second-only` 保留；源 `tagged-rich.kdbx` 未写入。原“文件状态已改变”由锁定时 UI 恢复标记丢失触发的流程遗漏已修复。
- [x] **G-02a** 发布证据索引与自动校验：`verify_release_evidence.py` 检查 9 张真实窗口截图、Foundation 全量日志和缺口清单；本轮 Foundation 修复了一个 `local-write` 特性门控编译错误（默认特性 workspace 测试未覆盖）。证据：`release-evidence.md`、`scripts/verify_release_evidence.py`。
- [x] **G-02b** 安全/性能审计切片：Release entitlements 仅 Sandbox + 用户选择文件/bookmark，无网络；源码与 `.app` 未发现测试凭据字符串或秘密日志；仅链接系统框架；欢迎页 6 s RSS 约 128.8 MiB、CPU 0%、可执行 4.46 MiB、包 29.7 MiB。证据：`security-performance-audit.md`、`target/perf.log`。
- [x] **G-02c** 发布元数据与风险披露草案：Release `dev.keeplune.desktop` 0.1.0 (15)，ad-hoc 签名、arm64、Sandbox + 用户文件/bookmark、无网络；新增 `release-notes-0.1.0.md` 明确未签名/未公证、Sandbox/ENOSPC、VoiceOver、安全审计等限制。证据：`release-notes-0.1.0.md`、`release-evidence.md`。
- [x] **G-02d** 发布验证入口：`scripts/verify_release.py` 串行执行 fmt、workspace tests、Flutter analyze/test、证据索引；`--full` 追加 clippy all-features 与 Foundation；输出 `target/release-verification.json`。快速档与 `--full` 档均通过（fmt、workspace tests、Flutter analyze/test、证据索引、clippy all-features、Foundation）。2026-10-28 再次全量通过；此前发现标签筛选改动未格式化，已 `cargo fmt --all` 修复。
- [x] **G-02e** 发布证据刷新：`verify_release_evidence.py` 增加设置保存/冷启动重开/高对比 3 张截图，当前 12 张证据全部存在；`release-evidence.md` 同步。另记录 KeePassXC CLI `db-create` 默认写出 KDBX 3.1，无法作为 4.1 来源矩阵生成器。
- [x] **G-02f** 可交付归档与清单：`build_release_artifact.py` 构建 Release、`ditto` 归档、记录版本/bundle/SHA-256/签名/Sandbox/UTC；当前 `Keeplune-0.1.0-15.zip` 13,508,438 B，ad-hoc、`codesign --verify --strict --deep` 通过、Sandbox、SHA-256 `f3dfdbfd…`。归档仅在 `target`，未提交、未安装正式应用。
- [x] **G-02g** 统一 Rust/C 与 Flutter 的 macOS 部署目标：正式/隔离构建从 Xcode 项目读取 12.0 并传给 Cargo/Flutter，构建后检查静态库和应用 Mach-O 最低版本；701 个库对象及应用通过，实际 26.5 负向对象被拒绝，Release 不再有目标版本链接警告。未做 macOS 12 真机运行，不代表最低系统兼容性或 G-02 通过。
- [x] **G-02h** TOTP UI期限回归不依赖真实30秒相位：复用锁定clock1.1.3为直接依赖，UI期限与剪贴板预检查默认仍真实时间，测试zone控时；保留period对齐/过期/Native最终期限，不用伪造不合法deadline掩盖失败。新增恰好到期拒绝复制、刷新不自动复制；TOTP+clipboard15项与当前组合全套732/analyze通过。一次旧full730/1的真实边界失败保留证据，见evidence/totp-ui-clock-2026-10-31/。
- [x] **G-02i** 修复vendor补丁重建断链：补入已提交的历史删除/图标fallback/结构逆事务，58上游文件hash精确匹配后重建patch；3显式新增源文件逐项逆向删除与重放集合/字节校验，不放行未知文件。当前vendor源码与UPSTREAM指纹未改；正向及未知/缺失/篡改三个隔离负例通过。见evidence/vendor-patch-2026-10-31/，完整G-02仍开放。
- [x] **G-02j** 旧编辑页TOTP回归固定时钟：组合清理回归触发真实周期边界失败，SyntheticCore与单项test使用同一clock，原UI校验/原生期限不变。定向1项通过，不以重跑掩盖首轮274/1失败；见evidence/v1-password-only-2026-10-31/totp-clock-green.log。完整G-02仍开放。
- [x] **G-02l** Rust三锁在线审计与安全补丁：ctutils0.4.3→0.4.7（实际产品加密链），vendor独立测试Tokio1.54.0→1.54.1；三个范围无忽略/过滤、同一公告库零漏洞/警告。审计入口七项负向/正向回归、Foundation67/392.787s和KeePass/KeePassXC24组合成保真矩阵通过。见dependency-audit.md。正式65未更新，不代表全依赖或完整安全审计通过。
- [x] **G-02 Dart托管包公开漏洞扫描（有限范围）** 当前锁全部39个公共hosted包OSV Pub在线完整响应0命中；7个SDK包未覆盖。严格来源/完整分页/锁hash及6项负向正向回归通过，无抑制/过滤、无依赖升级。见dependency-audit.md；SDK/engine/原生及完整安全审计仍缺，不关闭父项。
- [ ] **G-02** 真实 macOS 原生窗口全流程截图/操作记录、KeePassXC 双向 fixture 回归、性能与安全审计、Release Notes 风险披露；构建成功或 Widget 测试不能替代。Rust在线扫描已补做，证据索引/安全性能/发布说明草案/归档清单已建立；完整人工走查、Sandbox/ENOSPC、Instruments、Flutter/Dart SDK、系统框架与完整安全审计、签名公证仍缺。需要人工/系统授权的步骤见 [blocked-acceptance.md](blocked-acceptance.md)。
- [ ] **G-03** 完成 Release 应用验收后，确认正式应用无未保存用户内容，再交付唯一的 `~/Applications/Keelune.app`；清理隔离 `.app`，不删除密码库、密钥或应用数据。
- [x] **G-03a** 按用户明确请求更新当前可查看的正式应用：2026-10-30已安装稳定窗口策略B-06as的Release 0.1.0(16)，来源9804bc9。确认正式进程已停止，核对身份/严格签名并以同父暂存替换~/Applications/Keeplune.app；旧包/隔离包/build包均注销移入废纸篓。库、密钥和容器未动，未用真实库验收；仍为当前预览，不关闭G-03，见current-application-installation.json。

## 当前优先队列（不按阶段字母顺序）

- [x] **现有A-05/B-06编辑/附件/历史前自动保存（实现与自动化验证）** 编辑/新建先完成已提交保存再打开草稿；附件/历史确认时exact所见revision先存旧修改再唯一新操作，失败可原任务重试，浏览不写盘。相关63、Flutter全量1309/analyze通过；新增分支真实权限/键盘/VoiceOver待联合验收，父项不关闭。见entry-prerequisite-save.md。

- [x] **现有A-05/B-06内容组织前自动保存（实现与自动化验证）** 移动/回收站/批量入口自动完成既有已提交保存后再启动新任务；失败留内容，选择/来源/锁定校验保留，永久删除/清空保护不变。相关49、Flutter全量1287/analyze通过，新增分支实机/VoiceOver待补，不关闭父项。见organization-prerequisite-save.md。

- [x] **现有B-06/F-03设置前自动保存（实现与自动化验证）** 删除未保存状态下的禁用设置表单/先保存提示；已提交修改自动完成原safe-save后读取快照，失败留内容并停止打开。相关39/全量Flutter1278通过；新增分支实机故障/VoiceOver待补，不关闭父项。见automatic-save-before-vault-settings.md。

每完成并提交一个小任务，向用户报告固定总验收项的剩余数量，以及尚未通过的关键 V1 发布关卡；子项只说明推进了哪个总项，不换算成产品完成百分比。

1. **B-06 / F-03 联合验收**：按当前源码复核，§12设置入口已实现，旧“这些设置尚未实现/写命令未迁”只作历史，不再重复开发。用同一正式候选完成逐屏入口/按钮/品牌与中性色、三种布局及关键对话框截图；真实系统高对比/大文本、主窗口与两类设置的实际Tab/Shift-Tab导航及错误/锁定清除。旁白专用支持与朗读验收已按2026-11-02用户决定移出V1。
2. **F-03 有限故障验收**：当前库设置上述四类有限故障及接受前冲突三选已由F-03x/y通过，不再重复；主密码补保护点失败/已接受后保存失败/锁定撤销（复用Release32成功及独立新开旧拒）；设置冷重开与跨窗口持久化联合复核。已有独立保真与备份目录离线证据可复用，不扩成所有设置同时提交的新需求。
3. **A-05 / F-04b**：旧业务路由及活跃writer/保存证明边界已由A-05bi/bk/bl/bm/bn迁移，创建、恢复副本、显式放弃不要重复开发或重建已取消四选一流程。剩余3组9入口的完整产品故障验收以frb-gap/swift-boundary-audit及最新简化合同为准。快速解锁材料、Core登记、窄系统provider和六组新路径互操作已有限验证，继续持久配置owner/改密撤销、Native/typed与正确profile实机接入；不能因系统选址或钥匙串适配本身仍用Swift就认定业务未迁。
4. **G-01 / G-02 / G-03**：补全部P0产品验收、安全/性能与签名公证；A-04有限关已通过，避免重复其32阶段矩阵，边界见A04-write-recovery-acceptance.md。B/F不额外承担完整F2/公证父项的关闭条件。

工作树可能存在其他 Agent 的未提交改动；接手者先确认其归属，不要混入自己的任务提交。正式应用可能正在运行，不要强制退出；实机验证只用隔离 Release + 合成库。

- [x] **A-05ba** 恢复副本认证typed迁移：删除Swift认证业务入口，保留窄目录能力口；关联与脱离原件、错误密码、取消选址、另存及冷开验收通过，4独立完整比较。剩余目标流程未迁，A-05开放；见typed-recovery-copy-auth-contract.md。

- [ ] **A-05bb** 恢复副本目标执行/检查/完成typed迁移：已实现ABI19 request-bound输出和共享事务、删除旧Swift业务及产品C包装；Foundation66/local174/copy175、Flutter983/定向271/analyze、签名Release66及旧C兼容24独立配置通过；Release67关联原件单窗口/完成/冷编辑及4独立比较已补；脱离原件和完整目标故障仍待补。属于既有私有恢复副本4入口，非新增顶层需求；正式65不自动覆盖。见typed-recovery-copy-execution-contract.md。

用户优先纠正（2026-11-01）：先落实interaction-simplification.md的单次选址与自动核对，再验收A-05bb。双面板旧设计不予验收；本范围归原A-05/B-06，不增加顶层总数。

用户再次纠正：停止普通解锁“发现未保存修改”四选一验收。先按interaction-simplification.md实现Rust可证明原件未变时自动接续已确认保存，失败保留内容；只有真实外改/丢失才必要决策。A-05bb的关联原件正常copy旧场景不得为保留旧交互继续实现，内部事务验收改用真实冲突或用户主动选出的脱离来源。顶层37项不变。

- [x] **现有A-05/B-06交互纠正** 删除普通解锁恢复四选一，自动接续已提交保存；失败保留可用内容，未提交表单不自动提交，真正外改才必要选择。ABI26/Native13/Foundation66/Flutter1213/签名78及两个原件实际失败→自动成功、4完整独立比较通过。全产品同类入口仍待复核，见automatic-save-resumption.md，不新增顶层项。
- [x] **现有F-03r/B-06设置自动保存焦点修复（有限验收）** 八控件稳定FocusNode、保存后恢复原目标，主动移开不抢焦点。初始2回归失败，最终相关76/analyze与全量1274通过；89纯键盘开关及外观→密度→锁定→剪贴板、窗口关闭/重开/冷开通过。VoiceOver人工结果/实际系统高对比大文本未完成，父项不关。见settings-keyboard-focus.md。

- [x] **现有A-05/B-06备份恢复自动保存与能力顺序（有限验收）** 已提交修改先safe-save再创建备份读取/校验scope，失败原地重试；修复84实机暴露的旧witness失效，保留Rust门禁。Flutter全量1268后最终49/analyze、85实际恢复解锁与6完整独立比较通过；86清旧错误/冷开由qualification记录。完整VoiceOver/P0未全验收，父项不关。见backup-restore-automatic-save.md。

- [x] **现有A-05/B-06离开前自动保存（有限验收）** 删除正常离开的保存/放弃三选一；已提交修改自动safe-save成功才继续，失败留库，不discard，未提交草稿仍确认。最终相关287/全量1254/analyze、签名82、真实⌘O失败→修复位置→自动保存/冷开及2完整独立比较通过；其他入口GUI/VoiceOver未全验收，不关闭父项。见automatic-save-before-leave.md。

- [x] **现有A-05/B-06输出任务重试与连续生命周期修复（有限验收）** 三路删除用户“检查结果”动作，自动核对与明确重试唯一创建；修复手动备份cleanup路由不一致。Flutter1242后最终相关323/analyze、合同6回归、签名81、同会话真实双ACK丢失备份→另存及4完整独立比较通过。恢复副本完整故障/真实续权未全验收，父项不关。见output-task-retry.md。

- [x] **现有A-05/B-06任务流程简化（实现与有限验收）** 常驻授权动作实删、普通另存同request一次finish重试、备份先保存已提交exactrevision、三路核对优先原能力/自动恢复书签。Flutter1222/Foundation66/签名79、实际备份自动续存与另存冷开及6完整独立比较通过；check scope真实故障全矩阵未注入，父项不关。见product-operation-simplification.md。

- [x] **A-05bc** 单次SavePanel真实Sandbox有限probe：同卷RENAME_EXCL原子创建/0600/不覆盖/旁邻权限隔离通过；目录open EPERM，完整持久事务/冷书签/普通保存尚未实现，不关闭A-05bb或整体UX。见interaction-simplification.md。

- [x] **A-05bd** 单文件同步能力有限排除：实际Sandbox整卷fullsync与O_EVTONLY父目录open均EPERM，不允许降级持久化或冒充产品资格；采用同一系统面板内文件名+目录一次确认，继续复用原事务。见interaction-simplification.md。

- [x] **B-06ax** 统一单次目标选择与已有授权自动恢复：5个输出入口删除第二面板；关联恢复副本及手动备份单窗口/取消/冷开、两次冷编辑不再选目录、4独立完整比较通过。共享completion tuple及cold授权恢复实机缺陷已修。新建/普通另存/附件完整新UI、detached与目标故障尚缺，不关闭B-06/A-05bb；见interaction-simplification.md及evidence/single-destination-2026-11-01/。

- [x] **A-05be** 真实复制成功回执丢失后可完整重验，create-only核对只处理当前候选而拒foreign事务；Storage18/Native177/Foundation66及24独立配置通过。UI自动协调另记，完整A-05bb/G-01未关闭。见owned-copy-reconciliation.md。

- [x] **B-06ay** 三种输出首次结果不明时自动核对原request/scope一次；Created继续完成，缺失只允许明确重试，撤销/坏回执不成功。Flutter998/定向331+另4/analyze及签名68通过；真实Rust合同和24独立配置见A-05be。桌面丢回执故障未实机注入，完整验收仍开放；见output-auto-reconciliation.md。

- [x] **A-05bf** 恢复列表typed只读查询：Rust分类/pending发现/分页，删除Swift recoveryDrafts；Native192/Foundation66/Flutter1038及最终定向45/analyze/Swift6通过。隔离69实际空页、有效与损坏记录、有效选择和冷启动pending-only查询均通过，文件字节/命名空间不变且无事务锁。旧openRecovery与放弃仍待迁，完整A-05不关闭；见typed-recovery-catalog-contract.md。

- [x] **A-05bg（实现与自动化验证）** 显式放弃票据/执行迁Rust，恢复副本认证改opaque票据；删Swift prepareDiscard/discard。Core原子确认撤销、精确fingerprint归档、取消/并发/锁定/回执丢失展示门禁通过；Native201/Core80、Foundation66、Flutter1067/定向323/analyze、签名70构建通过。
- [ ] **A-05bg（原A-05产品验收子关卡）** Release70真实放弃确认/取消、当前修改变化与执行失败/锁定矩阵，以及恢复副本opaque票据关联/脱离原件组合验收。不得由上述自动化与构建替代，不新增37项总数，正式65保持。见typed-explicit-discard-contract.md。

- [x] **A-05bh** 删除openRecovery重复业务观察：Rust列表检查与恢复认证保留；Swift selectRecoveryLocation仅做locator选择/平台生命周期，Flutter负责恢复认证屏导航。旧观察/归档Swift包装移内部harness；Flutter114/analyze、四凭据local-product、3组Swift6 typecheck与签名71通过。隔离71实际选择记录到恢复认证屏前后文件/命名空间完全一致且无事务锁。构建期间改源导致首轮AOT不一致，单独重建Flutter缓存后实机通过；证据recovery-selection-contract.md。源码只余创建3入口；产品验收待办9入口，顶层仍30/37。

- [x] **G-02k（构建工具）** 源码冻结/独占构建锁、签名前后输入核对、失败后仅刷新Dart assemble缓存，11项回归通过（含runner不签名/不启动混合源产物）。实际候选构建使用另记录，不替代G-02实机验收。见progress.md与evidence/build-source-guard-2026-11-01/。

- [x] **A-05bi（实现与自动化）** 最后创建3业务路由迁typed Rust：保留原生产candidate/预算，同目标create-only完整重验，禁止generic recover+exists接纳。Swift只一次选址/借权/可信接纳；旧创建包装移内部harness，删除“检查并打开”。Native209/定向8（含真实生产KDF）、Core定向2、Foundation66、Flutter1101/定向271/analyze、严格Clippy/Swift6与签名72通过；真实typed输出经KeePass完整重存比较及XC双文件验证。
- [ ] **A-05bi（原A-05产品子关卡）** Release72用户亲自设置合成主密码后的单次目标创建/自动解锁/冷开，以及创建失败/冲突/取消/锁定完整实机；用户亲自提交、空库自动解锁、两次冷开/首次日常保存及两套独立比较已由A-05bj补；完整故障实机仍缺。源码旧业务路由清零不代表此关卡或整体A-05完成。见typed-vault-creation-contract.md。

- [x] **A-05bj（成功链路实机）** 用户提交隔离72新建库，自动解锁/空库冷开/首次标题条目保存不重复授权/再次冷开通过；空库与保存后均KeePass完整重存比较+XC双文件检查，原件保持。临时helper清理、合成库保留、正式65不变。失败矩阵与完整A-05仍开放。旧路由计数0不是全部Swift业务源码清零，活跃保存证明/库名读取/普通writer准入继续按原A-05处理，不新增37分母。

- [x] **A-05bk** 未调用的旧Swift本地业务/凭据解锁包装移内部legacy，普通产品正/负编译证明11业务名、4harness grant和附件描述类型不可用；四凭据local-product、ReadSource真实读取/撤销/协调、脚本解析及签名73/冻结proof通过。活跃保存证明与普通writer准入不在此切片，不关闭A-05。正式65不更新。

- [x] **A-05bl** 保存后位置证明/元数据rename门迁Rust，删Swift阶段/版本判断与库名业务JSON；typed名称失败仍刷新书签、不重写保存。Core4/Native3、Foundation66、Flutter1114/定向124/analyze、签名74通过；两次实际改名/冷解锁且第二次保存无授权面板，4次独立完整比较（两原件+两重存）及XC检查通过。普通unlock writer准入保留待下一步，原A-05/37项总数不变。见saved-location-proof-contract.md。
- [x] **A-05bm** 普通解锁writer统一typed授权与Rust原子claim；产品旧bind/state入口移内部harness。Foundation66/Flutter1151/签名75、两次实际保存冷开和完整独立比较通过。见typed-unlock-writer-contract.md；A-05不关闭。
- [x] **A-05bn** 首次typed unlock成功但响应丢失时，Rust attempt拥有未接纳receipt并精确回收未知token（含只读/无grant）；Native11/Flutter1162/定向100/Foundation66/签名76及实际两次保存冷开和独立完整比较通过。丢ACK为Rust/Flutter定向证据，非桌面注入；原A-05完整9入口仍待验收。见typed-unlock-attempt-contract.md。

## 2026-11-02 最新补充：主密码入口的已提交保存接续

- [x] **主密码入口前置保存（有限自动化验收）** 主密码入口复用既有前置safe-save门禁，确定Dirty才按exactrevision保存一次，随后typed同session/revision Clean核对才开空表单；未提交草稿/不确定态不提交，保存失败或外改保留内容，锁定后不续开。新增Widget7项，相关42/全量Flutter1316/analyze通过；误列不存在测试路径的初次命令及修正证据如实保留，见[交互简化记录](interaction-simplification.md)。未构建/实机验收或更新正式应用，顶层仍30/37、7未完成；后续统一候选补联合实机验收，不重复本切片单元流程，不声称全产品已复查完成。

- [x] **副本异常单一主操作（有限自动化验收）** 普通另存/恢复副本去除同时open/重试finish的工程选择，只保留稍后及一个主操作；实际平台接纳已消费请求后失败则显示明确错误与现有打开入口，不提供无效重试，修复来源切换吞错误。相关377/analyze、后续真实事件顺序19定向通过，未做新分支GUI或更新应用；归原B-06/A-05，见product-operation-simplification.md末节，顶层30/37与7项剩余不变。

- [x] **Release93联合有限实机** 删除旁白后按需设置/主密码/搜索锁定、单面板普通另存/冷开副本及1120/900/700三布局、700窄窗锁定解锁保持通过；XC简单两条目规范化比较、原cipher/参数/0600核对通过，无历史附件或GUI故障注入。归原A-05/B-06/F-03证据，不新增顶层项；见evidence/release93-product-2026-11-02/，固定30/37、7未完成。

- [x] **FRB panic故障通道脱敏：已实现，待用户验收。** 专用handler覆盖解码/worker/sync/async poll，固定错误/无回溯，共享host撤销及private marker；不代表G-02已验收。

- [x] **设置/备份位置结果自动核对：已实现，待用户验证。** 写入回执丢失时一次读取实际状态，精确同窗口/同操作才完成，无重复写或选址，旧展示结果撤销；不据此关闭F-03/B-06。

- [x] **保存前按需续权：已实现，未验证。** 普通与各类已接受修改的保存统一入口，仅确定写入尚未开始时续权一次；原revision/epoch/恢复门保留，不重写未知结果。用户自行验证，不计为A-05/B-06验收通过。

- [x] **备份位置与能力提示简化：已实现，未验证。** 默认位置不显示沙盒内部路径，自选目录保留；减少重复核对说明，Touch ID不可用不臆断硬件。无新按钮或功能，不计为B-06/F-03验收通过。

- [x] **已保存内容刷新补救：已实现，未验证。** 已确认保存后自动重读一次，仍失败才显示重新加载，不重复写入或要求重开密码库；归原A-05/B-06/F-03，父验收保持开放。

- [ ] 2026-11-02：独立“关闭密码库”已实现，待用户验证：保留窗口并返回欢迎页；复用草稿处理和自动保存，Cmd-W继续关闭窗口。未测试/构建/实机，顶层30/37、7未验收不变。

- [ ] 2026-11-02：最近打开失败交互已实现待用户验证：原位重试、直接选文件，不提示清除记录解决读取错误。未运行验证，顶层30/37保持。

- [ ] 2026-11-02：历史详情普通字段直接显示与文字选择已实现，待用户验证；密码/OTP/Protected仍默认隐藏。未验证，不改变顶层验收数30/37。

- [ ] 2026-11-02：附件窗口精简已实现待用户验证：正常无刷新/单页分页、失败原位重试读取、保存与加载失败分开、删除显示文件名。未运行验证，顶层30/37不变。

- [ ] 2026-11-02：历史窗口正常无刷新/单页分页、失败重试读取、版本时间确认与取消操作已实现，待用户验证；未运行验证，顶层30/37保持。

- [ ] 2026-11-02：历史窗口窄屏单栏列表/详情切换已实现待用户验证；宽屏双栏、返回清除显示内容，未验证，顶层30/37保持。

- [ ] 2026-11-02：备份分页变化自动重读首页、失败原位重试与旧列表禁用已实现，待用户验证；未运行验证，顶层30/37保持。

- [ ] 2026-11-02：生成器打开自动生成、选项改变后自动更新候选已实现待用户验证；仅主动使用改草稿。未运行验证，顶层30/37不变。

- [ ] 2026-11-02：编辑器窄窗标题与操作栏分行/按钮换行已实现，待用户验证；保留同一动作与草稿保护，未验证，顶层30/37保持。

- [ ] 2026-11-02：TOTP独立添加表单支持设置密钥/URI、Rust校验后加入受保护草稿，已实现待用户验证；后续已补二维码图片三入口，见current-implementation.md。未运行验证，顶层30/37保持。

- [ ] 2026-11-02：macOS TOTP系统选图/Vision二维码读取接Rust校验已实现待用户验证；后续已补拖入/粘贴，见current-implementation.md，未运行验证，顶层30/37保持。

- [ ] 2026-11-02：macOS TOTP显式粘贴二维码图片已实现待用户验证，选图/粘贴共用识别与Rust校验；无轮询/临时文件，拖入已由后续切片接入。未验证，顶层30/37保持。

- [ ] 2026-11-02：macOS TOTP单张二维码拖入已实现待用户验证，Flutter画界面/AppKit仅拖放与图像能力，复用Rust校验；未验证，顶层30/37保持。

- [ ] 2026-11-02：二维码校验后展示Rust位数/周期/算法，以及删除旧otp后重新添加的同名草稿协调已实现，待用户验证；未运行验证，顶层30/37保持。

- [ ] 2026-11-02：TOTP读取与复制失败局部反馈/对应重试、旧复制任务状态撤销已实现待用户验证；未运行验证，顶层30/37保持。

- [ ] 2026-11-02：附件纯文本内存预览Rust Application/typed API源码已实现，未验证；当时FRB绑定与Flutter窗口未接，后续9acfbaf已接入；仍未验证。256KiB仅预览预算，非附件存储上限；顶层30/37保持。

- [ ] 2026-11-02：附件文本内存预览FRB绑定/Flutter窗口已接入，已实现待用户验证；仅代码生成，无测试/分析/产品构建/GUI，不生成明文临时文件，顶层30/37保持。

- [ ] 2026-11-02：草稿附件大小标签及非阻断大附件保存影响提示已实现待用户验证；无存储硬上限/额外确认，未验证，顶层30/37保持。

- [ ] 2026-11-02：分组侧边栏拖放目标高亮/ActionRegistry移动及自动保存已实现待用户验证；会话撤销和Rust最终校验保留，未验证，顶层30/37保持。

- [ ] 2026-11-02：分组刷新保留已加载页、同版本原子展示及移动后目标祖先展开已实现待用户验证；未运行验证，顶层30/37保持。

- [ ] 2026-11-02：分组追加页同revision协调/变化自动重读一次、投影页边界处理已实现待用户验证；未运行验证，顶层30/37保持。

- [ ] 2026-11-02：条目列表统一等待、失败局部重试与空结果区分已实现待用户验证；读取不写库，未验证，顶层30/37保持。

- [ ] 2026-11-02：Inspector详情读取失败原位显示/重试已实现待用户验证，不显示空字段假象；未验证，顶层30/37保持。

- [ ] 2026-11-02：TOTP设置接既有受保护输入/稳定焦点/表单纵向滚动已实现待用户验证；未验证，顶层30/37保持。

- [ ] 2026-11-02：收藏/最近使用跨页同revision扫描与一次自动重读已实现待用户验证；适配器保留Rust分页版本，不写库，未验证，顶层30/37保持。

- [ ] 2026-11-02：条目列表/详情拖动分隔线与最小宽度保护已实现待用户验证；冷启动持久化后续8e232b5已增加，仍未验证，顶层30/37保持。

- [ ] 2026-11-02：侧边栏/列表栏宽拖动后保存、跨启动恢复及迟到读撤销已实现待用户验证；Swift仅窗口偏好IO，未验证，顶层30/37保持。

- [ ] 2026-11-02：历史上限变更从“我了解”勾选框改为保存时集中确认已实现待用户验证，Rust备份/修剪规则不变；未验证，顶层30/37保持。

- [ ] 2026-11-02：二维码系统能力从CoreBridge拆为独立平台适配器/独立队列，桥仅转发与撤销已实现待用户验证；未验证，顶层30/37保持。

- [ ] 2026-11-02：已有自定义字段保护切换及草稿/撤销/typed差异提交已实现待用户验证；未触碰字段保留原标记，OTP仍保护，未验证，顶层30/37保持。

- [ ] 2026-11-02：分组UUID派生索引与分页集合去重替代重复扫描已实现待用户验证；未基准/验证，顶层30/37保持。

- [ ] 2026-11-02：自定义字段草稿重命名、冲突校验/撤销及同一workspace旧名删除+新名写入已实现待用户验证；未验证，顶层30/37保持。

- [ ] 2026-11-02：二维码文件分段有界读取/增长超预算拒绝已实现待用户验证；未验证，顶层30/37保持。

- [x] 2026-11-02：按用户明确要求构建、打包并更新正式路径为Release94；构建/签名打包检查完成，用户验收清单已交付。未做功能/GUI验收、未公证，不关闭G-03，顶层仍30/37、7未验收。

- [ ] 2026-11-02：按用户决定，文件访问失效只提示失效并直接重新选择，已实现待用户验证；不新增复杂授权恢复，尚未重新打包，顶层30/37保持。

- [x] 2026-11-02：按用户要求，26724df修复已构建本地Release并运行供用户测试；正式应用未覆盖，运行日志单独存本地，未代做功能验收，顶层30/37保持。
