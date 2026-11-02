## 2026-11-02：正式解锁页菜单Token接入

修复库切换菜单仍继承旧粗重Material样式的问题：拆出VaultSwitchMenu，使用共享KDesign/control排版、KMenuMetrics桌面34行高/208宽度/16图标（触摸单独密度），中性背景与轻边框、12连续圆角、低阴影4。库名和箭头组成统一入口，菜单在入口下方展开；文件夹/关闭图标辅助识别，关闭非破坏性不染红。命令与保存保护不变。指南补充具体菜单规则。

已请求运行会话热重载；未操作真实密码库或做自动测试。Rust未变，交互观感待用户确认；V1仍30/37、7未验收。

## 2026-11-02：解锁页主动切换/关闭密码库

密码库名称旁新增下拉菜单，主动提供切换密码库与关闭密码库，复用AppCommand.open/closeVault和既有mayLeave保护。打开取消不替换sourceSelection，关闭走closeSelection并clearView（含密码输入）回欢迎页，不新增文件删除路径。busy/leaving时禁用，动作可用性遵从命令状态。

已向正在运行的正式源码Debug会话热重载，1个库更新成功；未操作用户密码库或执行自动测试，交互待用户确认。仅Dart界面和指南更新，Rust未改未编译。本片实现完成，V1仍30/37、7未验收。

## 2026-11-02：解锁错误局部反馈与热重载开发

截图为尚未迁移的解锁页。认证失败缩短为“无法解锁，请检查主密码。”并移到主密码框下，输入时清除，不再显示顶部横幅或混入未确认密钥文件原因。更新对应文案断言但未运行测试。

启动正式源码Flutter Debug复用既有Rust归档，首次发现Swift @_cdecl函数直接转C回调在Debug重复符号，改显式无捕获转发闭包；随后发现main重复创建Binding，保留ProtectedClipboardBinding作为唯一初始化。Debug构建、启动与热重启成功，保持开发会话；未读真实库或代替用户进行解锁验收，Rust未改未编译。新增开发运行command与run_macos.py --hot，提示Rust/FFI修改后必须先重建，原Release脚本保留。错误呈现实现完成，用户交互验收待进行，V1仍30/37、7未验收。

## 2026-11-02：正式应用欢迎页与自助运行入口

用户纠正目标为正式应用，撤回本轮工厂欢迎页改动。正式Flutter新增WelcomePage，局部采用共享靛蓝Fidelity/中性背景/平台字体/圆角，中心限宽320、品牌图标与短文案、打开主按钮/新建次按钮；调用既有AppCommand真实打开/创建，删除旧欢迎分支说明与按钮。其余认证与业务流程未重构。

新增根目录可双击“运行 Keeplune.command”，调用既有run_macos.py增量Rust+Flutter Release构建、签名及本地打开；不安装Applications。检测到Keeplune运行时等待用户正常退出，不强制关闭；日志输出到/tmp/keeplune.stdout.log与stderr.log。仅完成格式化与依赖解析，按用户自助运行要求未编译/测试/启动正式应用。实现完成，待用户运行评审；V1仍30/37、7未验收。

## 2026-11-02：合并唯一UI交互设计指南1.0

按用户要求将设计语言与Token合同整合为docs/design/KEEPLUNE_UI_GUIDE.md，删除两份旧规范，不留平行规则或转发占位文件。指南覆盖已确认靛蓝/Fidelity/中性表面、平台字体、图标与少文案、任务流、响应式、连续圆角、具体Token、状态和工厂职责；明确实际落地与待评审边界。修正Android标题字重表为500。

README、AGENT_HANDOFF、skill入口和历史路径引用同步，项目设计目录只保留一份指南；业务规格与实现证据保留独立职责。已检查旧文件名引用无残留。本轮仅文档，不构建/测试；整理任务完成，V1仍30/37、7未验收。

## 2026-11-02：设计工厂圆角调整

按用户确认调整控件圆角：桌面8、触摸12，选中行8/10，提示12、菜单12、对话框16。按钮、图标按钮、列表选中/交互边界、菜单和对话框使用RoundedSuperellipseBorder；输入保留OutlineInputBorder并同步半径。身份图标14连续圆角；桌面预览取消额外圆角，手机预览保留工厂外边界。原生窗口未修改，Token合同同步。

Release构建成功并本地打开，未运行自动测试或完整视觉验收；本轮实现完成，待用户评审。正式应用未迁入，V1仍30/37、7未验收。

## 2026-11-02：设计工厂重新定义0.9

按用户要求反思并重构工厂信息结构：从常驻章节/参数侧栏改为顶部体验、组件、反馈、规范四入口，默认完整任务体验。主色固定靛蓝，去掉换色实验；明暗/设备保留快捷操作，其余预览参数收进设置。IndexedStack与独立Navigator保留章节状态；手机预览上限390并切换字体/触摸密度，桌面按可用空间铺开，不模拟真实系统。外围仅保留一处内存样板提示。共享主题默认同步靛蓝，规范与README更新0.9。

Release构建成功并本地打开，未运行自动测试或完整视觉验收。工厂结构重构完成，具体页面质感仍待用户评审；正式应用未迁入。V1仍30/37、7未验收。

## 2026-11-02：确定靛蓝并整理UI规范0.8

用户最终选择靛蓝#4F5BD5，保留MD Fidelity动态色与中性背景。重整设计语言决策摘要、主色约束、历史候选边界及实际落地状态；Token合同同步品牌源色。排版、统一轮廓图标、少说明文字、关键动作短标签、任务流和局部反馈继续作为规范。H5默认已为靛蓝，Flutter默认源色尚未同步，正式应用未迁入，未把设计确认计为验收通过。

本轮仅文档整理，未编译或测试。规范切片完成，后续剩余Flutter默认源色同步、用户评审及产品迁移；V1仍30/37、7未验收。

## 2026-11-02：HTML主色比较

按用户要求制作靛蓝#4F5BD5、柔紫#7956A8、赭橙#A65D35三种源色比较，统一Fidelity和中性背景。compare.html切换同一内存页面的源色，支持深浅模式及独立查看链接；尚未确认品牌主色。H5 bundle构建完成并打开比较入口，未运行自动测试；Flutter及正式应用未变。V1仍30/37、7未验收。

## 2026-11-02：图标与任务流替代说明文字

Flutter样板移除内部解锁/详情/编辑跳转条、重复备注标题与工程提示，外围仅保留内存样板标识。通过列表锁定、解锁、选择、编辑、完成、返回连接任务；窄屏从列表开始。三条内存记录现在真正切换详情，支持搜索、收藏筛选与各条目编辑回写；移除无行为的导航项。条目使用网站/网络/邮箱轮廓图标，详情身份图标有独立容器，收藏空实心与复制勾选表达状态，编辑/完成保留短标签。复制仅为样板反馈，不写系统剪贴板。

同步设计规范的少文案/图标/状态约定。Release构建成功并本地打开；未运行自动测试或完整视觉验收。当前设计切片完成，待用户评审，正式产品未改；V1仍30/37、7未验收。

## 2026-11-02：设计规范0.7与Flutter Fidelity实现

按用户要求重梳设计语言，替换早期混杂候选文档，保留排版/密度合同并更新色彩角色表。Flutter共享主题切换Fidelity，背景/阅读文字/边界使用中性浅深色；源色预设对齐H5，允许任意HEX输入；动态角色使用完整配对容器，取消柔化混色。增加局部tonal按钮用于详情编辑，保留既有几何与字体。预览自定义源色缓存有界，主题复制及插值传递源色。

Flutter设计工厂Release构建成功（49.1MB），已本地打开；按用户要求未执行自动测试或完整视觉验收，正式应用未修改或安装。此规范/预览切片完成，待用户评审并决定产品迁移；V1仍30/37、7未验收。

## 2026-11-02：确认Fidelity与中性背景

用户确认忠于原色方向，H5默认策略设为Fidelity，设计语言与Token文档记录Fidelity动态强调色+中性背景的决定。Flutter仍为旧候选，尚未同步，不宣称完成迁移。此次只改默认选项和文档，未运行测试。V1仍30/37、7未验收。

## 2026-11-02：动态色背景收敛为中性

按用户反馈保留动态源色及操作/选中/焦点/辅助强调角色，将H5页面、侧栏、列表、详情、输入底色与阅读文字、边界改为固定无色相浅深中性色，避免大面积背景染色。对比度选择仍控制动态角色，中性色不随该选择变化。仅构建H5预览，视觉待用户确认，正式应用未改。V1仍30/37、7未验收。

## 2026-11-02：H5真实MD动态色彩

替换三套手工CSS色板，接入固定版本Material Color Utilities 0.4.0，本地打包、不依赖运行时CDN。源色选择器实时生成HCT语义色；支持Tonal Spot/Fidelity、浅深主题和标准/增强/高对比，明确采用2021 scheme spec。按钮、次要操作、选中态、主次文字、边界、表面和辅助强调均绑定生成角色；显示配对角色预览。原三色仅作源色快捷选项，不读取系统壁纸。

本地bundle构建完成，未执行自动测试或完整视觉验收，等待用户评审。未修改正式应用。V1仍30/37、7未验收。

## 2026-11-02：独立H5设计样稿

用户要求优先H5快速看效果，新增tools/design_web/index.html：三栏密码库样稿，以表面层级、按钮强调、局部形状、状态反馈和排版形成安静工具感；三套手工语义色板支持明暗切换，非MD算法精确生成值。支持内存搜索、收藏、简单编辑、新建及窄屏列表/详情切换，复制仅模拟反馈。字体使用宿主系统字体，此快速样稿尚未接入非Apple鸿蒙资源。无密码库连接，不接产品。已启动本地7357预览并打开，未运行测试或完整视觉验收。待用户评审质感；V1仍30/37、7未验收。

## 2026-11-02：三套MD配色候选0.6

按用户确认的安静工具感，取消蓝色预设，独立Flutter设计工作台加入石墨青、雾紫灰、暖砂褐三套候选，同一页面可切换浅深主题、平台字体与尺寸。KDesign传递色板选择，缓存按候选/明暗/对比分离，主按钮采用当前明暗主题的MD配对角色。保留字体和按钮几何，默认展示条目页面。设计规范同步已对齐原则与候选范围。

Release构建成功并本地打开；按用户要求未运行自动测试或视觉验收，等待用户比较选色，未安装或改动正式应用。此设计切片完成，剩余选色与正式接入；V1验收计数仍30/37、7未验收。

## 2026-11-02：MD语义配色候选0.5

按用户要求结合MD色彩语言：以低饱和蓝灰为seed，使用Flutter tonalSpot生成浅深/增强对比色阶，明确映射至Keeplune表面、文字、边界、操作和状态角色。主按钮保留深蓝灰/白字，选中项使用primaryContainer及配对前景；提示增加信息/错误/警告/成功容器与对应文字，取代固定透明色叠加。同步图标及列表选中文字颜色。保留既定macOS形状、排版和平台字体规则。

Token合同、主设计文档与工作台更新0.5，记录MD/Flutter依据及定制范围。原生工作台Release构建成功并打开，外观待用户评审；未执行自动测试或完整视觉验收，正式应用未迁入。V1仍30/37、7未验收。

## 2026-11-02：工作台平台预设同步切换字体

按用户纠正，预览平台选择Android时显式使用鸿蒙3500字体（含按钮、字段、标题、代码角色与规格表）；iOS使用Apple系统字体，桌面使用当前宿主字体。KDesign/KTypography提供显式预览覆盖并在copyWith/lerp传递，产品不设置覆盖时仍按实际平台选字体。工作台外围导航保留宿主字体，来源标签改为“当前预览”。规范同步。

原生工作台Release构建成功并重新打开，未运行自动测试或移动端实机验证。V1仍30/37、7未验收。

## 2026-11-02：同步重建后的鸿蒙3500字体资源

用户提供本地完整源包并要求修复字体仓库。字体仓库已重建SC/TC的3500/7000/10000六档、每档六字重，并同步其余原版家族；原繁体7K/10K只有412/571汉字的问题已修复，Thin纠正为实际250。字体任务78个输出均通过字符集合/字重/哈希核对；源下载目录未改。字体仓库已推送4c9c2ff。

Keeplune共享包同步新版SC3500 Regular/Medium与许可，包含3500汉字+1558其他字符，SOURCE记录固定版本及校验值，Token合同同步。只更新资源与文档，未构建/安装应用，未进行非Apple实机验收。V1仍30/37、7未验收。

## 2026-11-02：核对用户补充的繁体完整版字体

检查指定仓库TC原版Semibold，真实字重600，cmap14593；与已接入SC Regular的3621字符比较，TC缺1112字符，含高频简体字。该文件不能经裁剪补出简体字形，因此未以TC替换SC或混搭字重，原生简体600源仍缺。来源差异已写入Token合同。未构建或运行测试，未修改字体文件和应用。V1仍30/37、7未验收。

## 2026-11-02：非Apple宿主统一鸿蒙字体3500字版

按用户指定仓库与子集接入HarmonyOS Sans SC Regular400/Medium500，固定源提交2ec54b3577d420aba8ce9555d9d8bac1b9ed4956，保留原始TTF、许可和SHA-256。Apple宿主继续系统字体；其他宿主使用包内字体，未覆盖字符由系统回退。子集无独立600字体，非Apple主标题用真实500，不合成加粗；其code角色同样使用鸿蒙比例字体。许可注册和工作台来源/许可入口已接入，Token合同及设计决定同步。

原生macOS工作台Release构建成功并运行（48.5MB）；未执行自动测试或非Apple平台实机字体验收，正式产品尚未迁入共享包。V1仍30/37、7未验收。

## 2026-11-02：Apple HIG与Flutter结合的Token合同0.4

用户认可上一版按钮与文字方向后，整理整体Token：基础尺度、语义角色、组件规格分层；新增palette/typography/metrics独立源码，KDesign保留统一主题入口及颜色插值。显式浅深与增强对比色板代替种子色派生，区分内容/导航/输入/浮层、文字/占位/禁用、边界/分隔、主按钮填充/强调/焦点、状态与遮罩。按钮、图标操作、字段、列表、提示、菜单、对话框接入共同规则；错误边界在聚焦时保留，加载稳定尺寸延续。样板列表宽度与等宽文本统一引用Token。

新增docs/design/KEEPLUNE_UI_GUIDE.md，记录Apple Typography/Color/Buttons/Layout/Motion/Materials与Flutter Adaptive/ThemeExtension/TextScaler依据；明确精确数值是产品候选，桌面34不是通用44pt命中建议的等价实现，移动端和系统适配不冒充完成。主设计语言引用唯一Token合同，工作台0.4提供语义分组、交互状态、尺寸及减少动效预设。

本地原生Release构建成功并启动，未执行自动测试或产品/移动端视觉验收；待用户评审。正式应用未迁入或安装，固定V1进度仍30/37、7未验收。

## 2026-11-02：按钮几何与语义字号重新设计（待评审）

修正候选组件此前继承Material视觉密度、图文/加载内容尺寸不一致的问题：显式标准密度、统一控件行盒与上下留白，图标槽位和文字行盒等高，整体居中；忙碌保留原内容测量尺寸并显示中心进度，避免追加文案跳宽。新增中英文/图文/铺满/长文案以及可点击保存的加载样例。

字号不再所有内容共用bodySize：KTypography集中页面、详情、区块、正文、控件和辅助角色。桌面正文14/20、控件13/18、辅助12/16；iOS正文17/24、Android16/24。数字依次为字号/行高，普通文本400，区块500，页面600。规范同步说明目的与候选范围。

本地原生工作台Release构建成功并运行；遵照用户要求未执行自动测试或视觉验收，外观由用户评审。正式产品未迁入此候选。V1仍30/37、7未验收。

## 2026-11-02：设计候选的字体层级与按钮收敛

按用户反馈自查独立工作台：移除默认Material文字角色混用，所有字号/行高/字重显式定义，字体跟随实际宿主；桌面正文13/400，标签、列表和普通按钮400，区块13/500、详情20/500、页面24/600。取消尺寸Profile切换字体。蓝色改低饱和蓝灰，文字强调与主按钮填充分离，主按钮白字、普通动作中性色、危险动作红字，普通控件圆角6。候选规范同步，尚待用户评审，不宣称Apple原生等同或视觉通过。

原生工作台Release构建成功并重新打开；未运行自动测试、产品实机验证或安装正式应用。V1仍30/37、7未验收，本次仅设计候选调整。

## 2026-11-02：原生响应式设计工作台（待用户评审）

共享Token/组件候选接入tools/design_gallery，覆盖Token、控件状态、局部反馈、解锁/详情/编辑样板与移动端合同。按用户纠正，移除初版Web入口/固定画布/手机安全区与键盘占位，改为独立macOS Flutter原生窗口：宽窗侧栏、窄窗菜单，实际内容宽度驱动布局。desktop/iOS/Android Profile只调整命中区/字号/行高/输入策略。浅深/文字缩放/对比度可交互，样板只在内存演示，不接Rust/真实数据，复制不写剪贴板。

原生Release构建成功并已运行（本地独立开发窗口，不安装Applications、不替换Keeplune），未运行自动测试/完整产品验证或iOS/Android真机；用户直接评审外观。规范0.3/README/运行脚本及交接同步。V1验收仍30/37、7未验收，设计候选不当已批准界面。

## 2026-11-02：独立设计Token与共享组件候选

按用户确认的设计系统阶段，新增packages/keeplune_ui，统一语义颜色、文字/间距/圆角/布局/动效以及desktop/iOS/Android输入Profile。固定标签字段/局部错误、按钮、图标操作、平整列表、内容状态及确认对话框作为候选组件。正式应用未引用、不连接Rust，不运行整套密码库测试；演示运行及用户评审接续，不声称真机平台已验收。V1顶层30/37、7未验收保持。

## 2026-11-02：设计语言明确macOS风格（文档0.2）

按用户确认，明确macOS风格为产品设计依据、Flutter为实现方式。Material 3从含混的“基础”改为代码现状及待整改默认外观；同步修正跨平台策略、实现指导和讨论表，避免各平台各换视觉体系。风格方向已确认，具体组件/数值仍待讨论；只改文档，未改UI、构建或运行验证，顶层验收30/37、7未验收保持。

## 2026-11-02：跨平台设计语言0.1草案（仅文档）

按用户要求梳理当前主题/主要控件/提示方式与提供截图，新增docs/design/KEEPLUNE_UI_GUIDE.md。以现有PRD/产品决定为边界，区分现状与提案，覆盖跨平台外壳/共享内容策略、视觉Token、按钮/输入/列表/浮层、提示就地原则、布局/状态及五项讨论决定。非已批准设计、非已实施UI；不改应用、不运行测试/构建/GUI。HANDOFF指向当前设计讨论任务，37项验收仍30/37、7未验收不变。

## 2026-11-02：文件访问失效修复本地Release运行

按用户新要求构建26724df修复（Rust/Flutter Release及打包必需签名/部署/输入冻结检查完成），正式Applications版本正常退出但未覆盖；已启动项目build目录的Keeplune供用户测试，stdout/stderr单独存/tmp，本地原始运行日志不提交。未做完整测试/GUI验收，不读取真实库内容。AGENTS/HANDOFF已记住今后不安装、仅本地构建运行的流程，以及本地包测试期间保留、结束再清理。顶层30/37已验收、7未验收保持。

## 2026-11-02：按用户决定收敛文件访问失效交互，已实现待用户验证

打开/自动恢复最近库遇到可重新选择的文件访问错误，统一提示文件访问失效并在原错误横幅提供“重新选择密码库”，经ActionRegistry普通打开流程处理；不让用户管理授权/书签细节，不增加自动刷新/复杂恢复分支。平台只给canReselect固定分类，资源限制/冲突不归入访问失效。错误关闭/开始新打开/清除视图移除动作，保存/草稿离开保护保留。规格已记录本次产品决定。未运行测试/构建或更新应用，当前安装仍Release94；固定30/37、7未验收不变。

## 2026-11-02：用户请求交付Release94并自行验收

Rust local-product Release与Flutter macOS Release构建成功，无需编译修复；内层与应用ad-hoc签名、部署目标及源码冻结检查完成。正式~/Applications/Keeplune.app未运行，已替换为0.1.0(94)，旧包及本次build包注销移Trash，库/密钥/容器未动；未启动应用或运行功能测试。zip见target/release-artifacts/Keeplune-0.1.0-94.zip，构建日志见evidence/release94-delivery-2026-11-02/build.log，安装事实见current-application-installation.json。

用户验收清单release94-user-acceptance.md按日常流程及异常流程列出，Touch ID/profile/公证及完整互操作、安全性能均明确未完成。仅完成本次打包交付，不关闭G-03/V1正式发布，仍30/37已验收、7未验收。用户本次授权构建打包，不等于恢复持续自动测试/GUI。

## 2026-11-02：剩余关卡描述纠正

TASKS的A-05父项仍把已删除的创建/恢复/另存旧Swift路由列为待迁，F-04b仍围绕旧禁用决策描述；按既有迁移记录改为实际剩余产品故障路径/真实系统验收，不重复开发。当前实现表补入自定义字段保护/重命名、分组索引及二维码有界读取；没有把实现当验收，仍30/37、7未验收。未运行测试/分析/构建/GUI/审计，正式应用未更新。

## 2026-11-02：二维码文件读取预算实际约束，已实现待用户验证

二维码文件改为分段读取，最多32MiB加一个探测字节；不再依赖选图前stat后Data(contentsOf:)整文件分配。读取中增长超过预算则拒绝，文件句柄与安全scope退出释放，选图/拖入共用。仅图像输入预算，不限制KDBX附件；未新增交互或业务规则。未测试/分析/构建/实机，未更新应用；固定30/37已验收、7未验收保持。

## 2026-11-02：自定义字段草稿重命名，已实现待用户验证

自定义字段菜单可重命名，复用编辑器内字段名称表单而非新弹窗；拒绝重复/保留原名冲突、标准字段与otp目标及控制字符。记录originalName，改名参与草稿变更/撤销；typed提交同一workspace中删除旧名称并添加新名称，明确保留值/保护设置，只保存一次。改名后移除只删除原字段，不额外删除不存在的新名；新字段改名只提交最终名称。Rust仍负责原子修改/历史/兼容性，未新增Swift规则。未测试/分析/构建/实机，未更新应用；固定30/37已验收、7未验收保持。

## 2026-11-02：分组展示索引避免重复扫描，已实现待用户验证

按groups列表引用缓存只读派生UUID索引，分组动作availability、拖放祖先校验、移动目标过滤及展开祖先不再逐层扫描整表；groups替换自动重建，锁定清视图清除索引。分页重复UUID检测用集合，避免累计页反复嵌套扫描。仍支持任意合法深度并保留seen循环/不完整祖先保护，Rust最终校验不变。未运行基准/测试/分析/构建/实机，不宣称已有测得性能提升；未更新应用，固定30/37已验收、7未验收保持。

## 2026-11-02：已有自定义字段保护切换，已实现待用户验证

编辑器自定义字段操作增加保护/取消保护，OTP排除且仍强制Protected。草稿记录originalProtected，改变标记参与hasChanges/差异提交与撤销历史；原标记未改时仍传None保留KDBX原值，明确切换才提交bool。切换保护清除主动显示态，新建/移除后恢复原OTP字段的初始标记一并保留。实际写入/历史/兼容性仍由Rust处理，未新增Swift业务。未测试/分析/构建/实机，未更新应用；固定30/37已验收、7未验收保持。

## 2026-11-02：当前实现交接表收敛

新增current-implementation.md，集中列出本批已提交实现与待用户验证状态，7项顶层未验收单列；更新HANDOFF入口及TASKS已被后续实现替代的“尚缺”说明，避免重复开发TOTP/附件/栏宽。没有运行验证、没有改变30/37验收计数，也没有宣称规格已全部实现。

## 2026-11-02：二维码系统能力独立适配器，已实现待用户验证

选图/显式剪贴板/拖放/ImageIO/Vision与透明拖入平台表面从CoreBridge移至NativeQRCodeImageReader，使用独立图像队列，不与库IO排队。CoreBridge仅窄转发与generation结果撤销，Flutter保留界面及确认，Rust保留OTP解释/校验。Xcode源登记同步维护，无业务/保存规则迁Swift。未测试/分析/构建/实机，未更新应用；固定30/37已验收、7未验收保持。

## 2026-11-02：历史上限保存时集中确认，已实现待用户验证

删除当前库设置中常驻“我了解”勾选框。修改历史上限后首次保存先展示集中风险说明，用户可继续编辑或明确确认更改并保存；仅确认后构造既有confirm_history_pruning请求，不改变Rust安全备份/修剪/版本规则。重试已接受保存不再次确认，修改输入撤销原确认状态。应用设置锁屏说明去掉未保存/恢复内部过程描述，仅说明立即锁定。未测试/分析/构建/实机，正式应用未更新；固定30/37已验收、7未验收保持。

## 2026-11-02：窗口栏宽跨启动记忆，已实现待用户验证

Flutter启动读取栏宽偏好、按布局范围夹紧；拖动完成才保存，无每像素持久化。若用户先拖动，迟到读取不覆盖手动尺寸。Swift仅窄UserDefaults窗口偏好读写与输入边界检查，不包含库状态/保存规则；偏好不可用不阻断打开。无新设置项、无NSWindow自动尺寸切换。未测试/分析/构建/实机，未更新正式应用；固定30/37已验收、7未验收保持。

## 2026-11-02：条目列表与详情拖动分隔线，已实现待用户验证

列表/详情同时显示时分隔线可拖动，列表260–480逻辑像素并按可用宽度留出详情至少320；默认312，窄窗仍单栏。窗口缩窄只夹紧实际展示宽度，保留当前窗口实例用户选择，重新放宽恢复；拖动从当前有效宽度起算避免跳跃。不修改NSWindow尺寸或新增设置。未测试/分析/构建/实机，正式应用未更新；固定30/37已验收、7未验收保持。冷启动宽度持久化尚未增加。

## 2026-11-02：收藏/最近跨页同版本扫描，已实现待用户验证

列表适配器保留此前丢弃的Rust revision/offset，校验返回偏移；收藏/最近扫描固定ID/顺序快照，要求同revision/total及不重复UUID。变化时自动重新读取一次，持续变化显示既有局部重试，不混合条目版本或循环重试。无Rust/C ABI变化、无写库/新增历史。未测试/分析/构建/实机，未更新应用；固定30/37已验收、7未验收保持。

## 2026-11-02：验证码设置受保护输入与限高内容，已实现待用户验证

新TOTP设置密钥使用既有protectedTextField，在macOS隐藏时复用NSSecureTextField，显示/隐藏按钮独立且共用稳定FocusNode；输入原本有焦点才在切换后恢复。表单内容可纵向滚动，容纳二维码三入口与说明，不主动调整窗口。销毁清除控制器/焦点/拖入channel；不添加旁白专用功能。未测试/分析/构建/实机，未更新应用；固定30/37已验收、7未验收保持。

## 2026-11-02：条目详情失败原位重试，已实现待用户验证

详情读取失败在Inspector中展示局部错误和重试，不再呈现空字段面板；保留所选条目，重试沿用同一普通详情读取而非重开库/写入。选择切换/锁定清除局部错误，旧request结果撤销，保存后展示失败generation保留。未测试/分析/构建/实机，正式应用未更新；固定30/37已验收、7未验收保持。

## 2026-11-02：条目列表加载与失败区分，已实现待用户验证

普通搜索/分组/分页与收藏最近使用共用局部等待显示，搜索防抖期间不闪“没有结果”；读取失败单独显示错误和重试加载，不把失败当空列表。等待时清除旧列表多选，防止操作上一查询的条目；读取结果仍服从原request/session撤销。保留失败generation通知保存后展示协调，不新增保存/恢复行为。未测试/分析/构建/实机，正式应用未更新；固定30/37已验收、7未验收保持。

## 2026-11-02：分组追加分页版本协调，已实现待用户验证

分组展示记录Rust revision，追加页要求同版本/总数及无重复；变化时自动重读已浏览范围加一页，不把新旧树拼接。完整多页读取期间变化同样仅自动重读一次，持续变化才报错，避免循环重试。typed投影补页长度/重复UUID/非负revision等边界验证，会话清除丢弃展示revision。Rust仍是状态源，未新增Swift逻辑。按用户要求未运行验证/构建，正式应用未更新；顶层30/37已验收、7未验收保持。

## 2026-11-02：分组刷新保留范围与移动后展开，已实现待用户验证

非追加分组刷新不再只替换第一页：按用户已加载范围读取，所有分页要求同revision/total且不重复，完成后一次发布；读取失败保留旧树而非发布半新半旧。菜单/拖放移动分组成功后展开目标及已知祖先，方便定位；无额外按钮或业务状态副本。未测试/分析/构建/实机，未更新应用；固定30/37已验收、7未验收保持。

## 2026-11-02：侧边栏分组拖放移动，已实现待用户验证

分组行可拖到目标分组，目标高亮；通过同一ActionRegistry typed请求传目标，不再要求再选一遍目标。UI排除自身/后代/当前父/回收站/不完整祖先，Rust保留最终循环与事务准入。拖放携带当前operation/会话引用，锁定/换库后失效；复用离开前自动保存、编辑授权及saveConfirmedMutation，成功重读分组/列表，失败保留修改和原任务重试。菜单移动对话框保留，非重写业务。未测试/分析/构建/实机，未更新应用；固定30/37已验收、7未验收保持。

## 2026-11-02：草稿附件体积与大附件提示，已实现待用户验证

编辑器已有/新增附件标签展示文件名及大小；保留的大附件达到10MiB时，附件区提供一次打开/保存/备份与历史保留影响说明。附件浏览窗口对当前页大附件提供同类提示，预览态不重复显示。阈值只控制解释文案，不阻断添加、不增加确认、不限制保存/存储；移除项不触发草稿大附件提示。未测试/分析/构建/实机，未更新应用；固定30/37已验收、7未验收保持。

## 2026-11-02：附件文本预览Flutter接线，已实现待用户验证

生成FRB接口接线（禁用依赖检查、格式化、dart fix和build runner，未运行产品构建/验证）；Flutter仅支持白名单UTF-8文本、256KiB以内显示预览入口，Rust最终判断。附件窗口内切换只读可选择文本与返回列表，不生成临时文件、不加载HTML/执行内容；返回/销毁清除控制器。读取绑定session/epoch/revision与当前条目，失败提示导出查看，导出/存储原限制不变。源接口及生成线同时提交，未运行测试/分析/构建/GUI，未更新应用；固定30/37已验收、7未验收保持。

## 2026-11-02：附件纯文本内存预览Rust接口，未验证实现

Application新增显式只读附件文本预览，固定session/epoch/expected revision，复用query_document前后撤销门禁；仅有限扩展UTF-8文本且无NUL、256KiB单次展示预算，非存储/导出硬上限。预览值Zeroizing且不实现Debug，Native typed出口再次核对host归属/版本后才释放成功文本，无文件IO/临时明文。已写API源定义；FRB生成绑定与Flutter预览界面尚未接入，不声称用户已可预览。未运行代码生成、测试/分析/构建/实机，未更新应用；固定30/37已验收、7未验收保持。下一步生成仅接口绑定并接内存只读窗口，遵守用户停止验证要求。

## 2026-11-02：验证码读取/复制失败反馈，已实现待用户验证

保留复制时Rust实时取值与原生有效期门禁；读取失败在条目内显示局部重试加载，复制拒绝/失败显示重试复制，未过期有效码不因复制错误清除。重试仅响应用户操作，不自动复制下一周期。选择清除时清理错误与复制状态；旧条目在途复制finally不再重置新条目状态。未测试/分析/构建/实机，未更新应用；固定30/37已验收、7未验收保持。

## 2026-11-02：验证码设置核对与重新添加草稿，已实现待用户验证

二维码读取校验后显示Rust返回的位数、周期与算法，帮助确认识别结果；不在Flutter解析算法/密钥或计算验证码。已有bool校验接口保留并复用同一typed元数据读取。草稿中删除旧otp再添加时替换原字段槽位、保留original/isNew供差异提交，避免同名删除/新增两个草稿字段；保护标记设为true，草稿撤销沿用原记录。未测试/分析/构建/实机，未更新应用；顶层30/37已验收、7未验收保持。

## 2026-11-02：验证码二维码拖入，已实现待用户验证

表单新增Flutter绘制的拖入区，透明AppKit平台表面仅接收单张文件/PNG/TIFF拖放，经既有资源约束/Vision识别和Rust校验后填表；选图/粘贴/拖入共用识别规则。原始URL与图片不进入Flutter，不创建临时文件，不后台观察。平台generation与表单销毁取消迟到展示；用户仍需添加及保存条目。未测试/分析/构建/实机，未更新正式应用；30/37已验收、7未验收保持。三种图片入口均为未验证实现，不关闭完整TOTP验收。

## 2026-11-02：主动粘贴验证码二维码图片，已实现待用户验证

TOTP表单新增显式粘贴图片动作，只有点击才读取NSPasteboard PNG/TIFF；与选图共用ImageIO/Vision识别及资源约束，无后台轮询、无临时文件。结果仍经Rust校验才填表，添加前不改草稿；generation撤销及表单关闭保护保留。尚缺拖入路径。未测试/分析/构建/实机，未更新应用；固定30/37已验收、7未验收保持。

## 2026-11-02：macOS主动二维码图片导入，已实现待用户验证

TOTP表单增加主动系统选图入口；Swift仅借用选中文件、ImageIO资源约束与Vision二维码识别，不解析OTP业务、不记录/保存识别文本或文件路径。仅一个二维码且文本不超过既有URI范围才返回；generation变化撤销结果。Flutter交给Rust校验后填入表单，用户点击添加才入草稿。无后台屏幕/剪贴板扫描，无临时明文文件；尚未实现拖入/图像粘贴。未测试/分析/构建/实机，未更新应用；固定30/37已验收、7未验收保持。

## 2026-11-02：验证码设置密钥输入，已实现待用户验证

“添加验证码”从直接添加空otp字段改为独立表单：接受设置密钥或标准URI；密钥输入适配标准URI，解码/参数/有效性由现有Rust校验。成功仅加入Protected草稿字段，保存条目才持久化；取消不改草稿，锁定/来源/工作区变化拒绝迟到结果。密钥默认隐藏、禁用建议/学习，关闭清除控制器；说明同库存储独立性。二维码图片/拖入仍缺，不把本切片当完整TOTP添加验收。未测试/分析/构建/实机，未更新应用；顶层30/37已验收、7未验收保持。

## 2026-11-02：编辑工作区操作栏自适应，已实现待用户验证

独立编辑器窄窗将标题与操作分行，撤销/重做/取消/保存通过Wrap允许换行；宽窗继续标题与操作同一行，共用原动作/禁用状态，不改草稿提交或放弃确认规则。按项目Flutter UI skill落实约束布局，未测试/分析/构建/实机，未更新应用。固定30/37已验收、7未验收保持。

## 2026-11-02：生成器自动候选预览，已实现待用户验证

打开生成器后自动生成候选；模式、长度、词数、字符类型及排除选项改变后清除旧结果，250毫秒停止输入后自动生成。用户仍可主动重新生成；只有“使用此密码”改草稿，不自动写库或改历史。无候选回执展示可重试错误，生成期间显示进度；关闭/禁用/销毁取消延迟任务，既有请求撤销保护保留。Rust CSPRNG/估计与业务边界未改。未测试/分析/构建/实机，正式应用未更新；固定30/37已验收、7未验收保持。

## 2026-11-02：备份列表变化自动重读，已实现待用户验证

分页发现总数/名称重叠变化时不合并旧新列表，也不要求关窗重开，自动读取首页一次。重读失败保留窗口并提供原位重试，旧列表禁用选择直到取得新快照；普通分页失败仍可重试，不影响已有有效行。原有认证/校验/恢复前快照与Rust事务不改。未运行测试/分析/构建/GUI，未更新应用；固定30/37已验收、7未验收保持。

## 2026-11-02：历史窗口窄屏单栏，已实现待用户验证

历史内容可用宽度小于560时，版本列表/详情切换单栏，详情可返回历史版本；宽窗继续左右并排。返回时撤销在途字段读取并清除已显示内容，确认/保存/结果未确认期间不允许绕过原操作保护。窗口尺寸不主动调整，数据/修改仍由现有Rust接口负责。按项目UI skill实施，用户要求下未运行测试/分析/构建/实机，未更新正式应用；固定30/37已验收、7未验收保持。

## 2026-11-02：历史记录状态与确认精简，已实现待用户验证

正常状态不再提供常驻刷新/单页分页；列表读取失败不显示“没有历史”，异常时可重试读取。恢复/永久删除确认标明版本时间，未提交确认可直接取消操作，不必关窗。已提交保存失败的原任务重试与永久删除边界不改。遵照用户要求未运行验证/构建，未更新应用；30/37已验收、7未验收保持。

## 2026-11-02：附件窗口任务与读取状态简化，已实现待用户验证

正常附件列表删除常驻刷新动作，单页隐藏分页；读取失败显示独立错误与“重试加载”，不冒充空列表且不允许基于缺失列表再添加。添加/删除成功后刷新失败明确修改已保存，重试仅读取不重复修改；删除确认包含具体文件名。既有Rust保存/历史/冲突准入不改。按用户要求未测试/构建/静态检查/实机，未更新应用，固定30/37已验收、7未验收保持。

## 2026-11-02：历史详情字段语义，已实现待用户验证

历史详情不再默认掩码全部字段：普通标题/用户名/网址/备注及普通自定义字段选择版本后直接读取显示，保留原保护标记，不写库；Password、OTP/TOTP及受保护字段仍需主动显示。展示文本可选中，逐版本切换、关闭与既有生命周期清除控制器；普通字段不做30秒隐藏。单个普通字段读取失败不阻止其他字段显示。既有读取容量限制未改。仅Flutter修改，按用户要求未运行测试/构建/静态检查或实机，正式应用未更新，固定30/37已验收、7未验收保持。

## 2026-11-02：最近打开读取失败交互，已实现待用户验证

读取失败不再建议清除记录或重开库，紧凑菜单提供重试入口；选择对话框原位加载重试，不关闭再弹出，并可直接选择文件。读取失败不提供清除记录动作；成功列表仍保留正常清除操作。加载结果受窗口operation与对话框生命周期约束。仅Flutter改动，按用户要求未测试/构建/静态检查/实机，未更新应用；30/37已验收、7未验收保持。

## 2026-11-02：独立关闭密码库，已实现待用户验证

文件菜单及紧凑菜单加入“关闭密码库”，复用Flutter草稿离开处理与既有自动保存；保存失败保留当前库，成功释放选择并回欢迎页。Cmd-W仍关闭窗口，不主动改变窗口尺寸。Swift仅转发菜单和复用既有平台资源释放接口，未新增保存规则。按用户要求未运行测试、静态检查、构建或实机验收，未更新正式应用。固定验收进度仍30/37、7未验收。

## 2026-11-02：已保存内容的加载补救，待用户验证

已确认保存后的分组/列表/详情刷新失败，自动重读一次；仍失败才提供“重新加载”，不再重复保存或要求重开库。只接结构历史与主密码保存成功后的显示分支，不把未确认写入结果改为成功。operation/session失效撤销，正常界面无新增按钮。未运行验证或构建；验收表仍30/37、7未验收。见product-operation-simplification.md末节。

## 2026-11-02：备份设置与能力提示简化，待用户验证

默认备份位置隐藏沙盒内部路径，用户自选路径保留；不可用提示区分默认位置与外部磁盘，去掉禁用状态的重复核对说明。Touch ID提示改为“当前不可用”，避免把签名/平台状态混同硬件缺失。无新功能/按钮、无存储行为变化，未测试/构建/实机，已实现待用户验证。验收表30/37、7未验收保持。

## 2026-11-02：保存任务自动续权已实现，待用户验证

所有主窗口safeSave调用共用saveCurrentSession：固定revision，仅在尚未写入的scope获取失败时续权一次；续权前后Rust状态需同revision且无需恢复。坏回执、提交不确定等不自动重试写入，修改保留。指向旧独立授权入口的文案已移除。遵照用户要求，本修改未做任何测试/静态检查/构建/GUI，未更新应用；见product-operation-simplification.md末节。实现完成不等于验收通过，V1仍30/37已验收、7未验收。

## 2026-11-02：设置结果自动核对已实现，待用户验证

设置及备份位置写入增加同窗口/同操作回执。丢回执后自动读取一次并精确核对实际结果，确认成功就完成，不重复写或再选目录；不能确认保留输入。旧窗口回执失效。Flutter交互/核对，Swift仅平台IO回执；新要求后未再验证或构建Release94，源版本94供用户自行构建验收。见product-operation-simplification.md末节；验收30/37与7未完成不变。

## 2026-11-02：FRB panic脱敏已实现，待用户验收

类型化FRB接专用handler，解码/worker/sync/async poll统一保护，错误编码固定文案且不传原payload或回溯，复用C的host失效；private marker避免二次清理新host。生成代码已引用该handler，无DTO/C ABI变更。源代码及内部回归一起提交；遵照新要求不再追加验证或构建，尚未进入交付应用。见security-performance-audit.md末节；V1验收仍30/37、7未完成。

## 2026-11-02：切换为实现优先，由用户验证

用户明确要求停止全部主动验证，先直接修改，完成后由用户验证。已停止验证调度与并行只读复审；发送停止时Foundation进程已经结束，没有继续新测试或构建。后续保持单任务提交，所有新增行为标“已实现，待用户验证”。Release94尚未构建，正式65未更新。验收固定30/37、7项未验收不变；实现进展另行描述。

## 2026-11-02：Flutter/Dart托管依赖已知漏洞扫描

以当前锁文件枚举全部46包，39个公共hosted包完整查询OSV Pub，0命中；7个SDK包明确未覆盖。新增可重复审计入口，拒绝抑制、未覆盖源、重复键/缺项/分页不全、输入变化与旧绿色残留；6项回归通过。原始请求/响应、UTC与输入hash见evidence/dart-dependency-audit-2026-11-02/及dependency-audit.md。无依赖升级/锁变化/构建安装，SDK/引擎及原生/完整安全审计仍缺，G-02不关闭，固定30/37完成、7项未完成。

## 2026-11-02：Release93普通另存、冷开与三种窗口宽度实机

合成库主密码/按需设置窗口/独立关闭、单面板普通另存一次确认后自动切副本、解锁与冷开再解锁、⌘F搜索和⌘L锁定通过。1120/900/700实际三/二/一栏，窄窗锁定/解锁均700×812，恢复1120后正常退出。KeePassXC简单两条目规范化XML及cipher/compression/KDF一致，原cipher不变、输出0600；无附件/历史，不冒称富库或故障矩阵。旁白未启用。

92旧helper已由用户关闭面板后正常退出，93也已退出，两者进程缺席、注销移Trash；库/容器保留，正式65未更新。源码未再改动，无重复构建/单测。证据evidence/release93-product-2026-11-02/；此前remove-voiceover的待清理状态已由该复查解决。固定**30/37完成、7项未完成**；B-06逐屏视觉/系统对比文字、F设置/快速解锁、A及G完整关卡仍开。

## 2026-11-02：按用户决定移除旁白专用支持

移除VoiceOver专用支持与朗读验收，替代暂缓。删除原生输入自定义AX树/parent重定向、旁白所需设置引擎启动预热；保留密码遮蔽、原生语义、键盘焦点、缩放与对比度。SPEC/AGENTS/TASKS及发布脚本同步。Native焦点smoke与Release93编译/签名/Sandbox通过，删除后GUI未验收，正式65未更新。

92隔离实机普通解锁与另存取消通过，路径弹层工具输入未完成，无副本保存。应用菜单退出未结束进程，需人工取消；93构建app已注销移Trash，92helper待正常退出再清理，不强制退出。证据evidence/remove-voiceover-2026-11-02/。固定30/37完成、7项未完成，其余缺口保持。

## 2026-11-02：修复副本打开失败被吞掉

依据真实原生调用顺序补sourceChanging→saved_not_opened回归，修复普通/恢复副本切换来源后错误被旧selection门禁忽略。终态明确提示副本已保存但未能打开，使用现有打开入口，不再给已消费请求显示无效重试；锁定后旧错误仍撤销。19项定向/analyze通过，无Swift/Rust业务改动，无新GUI或应用更新。见product-operation-simplification.md末节及evidence/copy-open-terminal-2026-11-02/；固定30/37完成、7项未完成。

## 2026-11-02：副本异常处理移除重复主操作

普通另存/恢复副本已保存但收尾失败时，不再同时让用户选择“打开已保存副本”和“重试打开”；根据是否实际尝试打开，只提供一个打开操作及“稍后”，未创建仍需明确重试保存。显式打开不再重复finish/create，删除不可达分支。相关Flutter377/analyze通过，最终删除后copy17通过；首次文案状态回归失败及修正均保留。见product-operation-simplification.md末节。无Rust/Swift改动、未构建安装或做新分支GUI，父关卡不关闭；固定**30/37完成、7项未完成**。

## 2026-11-02：类型化快速解锁产品接入与Release91有限验收

Rust接通真实配置查询/开启/关闭/精确取消和普通attempt复用；冷记录自动协调及活动清理债务自动重试。修复撤销记录占用来源槽、同目录日志IO争锁与取消尾部配置补偿。Flutter沿用当前库一个开关和锁定页次要操作，展示代次阻止旧事件，能力延迟不移动主输入/按钮或抢焦点；Swift只提供平台能力和窗口转发。

最终Foundation70/291.093s、Native252/4 ignored、严格Clippy/Swift注入通过。Flutter全量1348在最后小修之前通过，最后125定向/analyze通过；不混淆验证范围。Release91本地签名构建及合成库普通解锁、设置重开、不可用开关禁用、锁定实机通过；真实Keychain/Touch ID未验收，F-04b仍开放。两份app已正常退出/注销/移Trash，正式65未更新；见typed-quick-unlock-contract.md与证据目录。固定**30/37完成、7项未完成**。用户另明确暂停旁白专项验收，不将暂缓记成通过。

## 2026-11-02：真实Rust/Swift平台接线、跨进程门与Release90

- 新C vtable、source私有workspace与真实Swift provider接通，ABI27/FRB2；Swift只做FD/钥匙串/LAContext取消，Rust唯一登记/验证/配置与会话源。App在primary认证前接能力，不新增业务状态或工程按钮，仍未typed UI启用。
- 真实Rust→Swift memory backend→真实KDBX联合链路通过，覆盖锁定重开、取消/不可用/framing错误、KDF期间C取消、wrong factor实际认证失败自动禁用及主密码fallback、取消后精确cleanup。新增真实双进程热缓存Disabled最终拒发，旧session/journal/OS债务保留；修复后只允许持磁盘exact-current锁进入最终门。provider弱引用host避免清理责任循环持有Core。
- 最终Native247/4 ignored（3个child由父实际运行，1个joint由Foundation显式运行）、Core36、严格Clippy、Foundation **70阶段/347.463s**通过；修复前70/357.156s绿测与静态检查失败也保留，不能冒充最终安全证明。Release90编译+本地签名/Sandbox通过，未运行GUI或系统生物/真实Keychain；见quick-unlock-platform-integration.md及evidence/quick-unlock-platform-2026-11-02/。
- Build90未启动或安装，输出app已注销并移Trash，zip保留；正式65不覆盖，库/密钥/容器未动。下一步typed状态/开启/关闭/取消及普通attempt复用，再接现设置和锁定页面；正确profile/硬件/GUI及冷协调仍待，固定 **30/37完成、7未完成**。

## 2026-11-02：配置后的Core快速认证与最终磁盘资格门

Core真实source认证复用原快照/KDF预算/epoch/session发布；只接受durable Enabled+唯一Committed journal，冷开不依赖旧进程token。Quick来源不得再次登记、readonly不升writer；只有实际认证失败撤销配置，平台取消/资源/格式不误撤，撤销落盘失败quarantine而不假称OS删除。补provider-only KDF期间取消delivery门，以及磁盘exact-current文件锁门，修复热缓存跨进程禁用后仍可认证的问题。

36项定向及严格全特性Clippy通过；异常回执精确收回本次token，旧适配器默认failclosed。见quick-unlock-source-authentication.md及evidence/quick-unlock-source-core-2026-11-02/。Native平台接线与实际联合/应用构建证据另项记录；本Core切片不启用产品UI或关闭父关卡。固定 **30/37完成、7未完成**。

## 2026-11-02：持久配置、认证见证与改密撤销（产品接线待完成）

- Core稳定source唯一owner，持久Disabled/Enabled/RevocationPending；receipt不等于Enabled，发布后同步失败不能显示配置成功。原改密接受路径直接接入：所有bound（含None/Disabled）先持久推进generation，再既有恢复密文，原门内接纳新文档，门外收尾；unbound旧产品不新增IO。
- 审阅找到并修复旧主密码会话跨host重标新版本漏洞：必须在认证前attach配置，KDF前捕获并在session发布同门复核；认证后bind不补权。prepare/在途/Committed/enable及旧generation未配置receipt精确撤销。既有高风险备份门禁不变。
- Core可写24、完整Native241（2个child入口由父真实调用）通过；实际合成KDBX六场景及独立KeePass新密开/旧密拒、失败不接受新密码通过。macOS配置三组加旧journal五组通过，包括4个配置及3个journal子进程退出边界。初版绿测未覆盖上述漏洞，不作为最终证据。
- 最终全特性严格Clippy、fmt、Foundation **67项/348.960s**通过；两轮Clippy失败和修正结果保留。合同quick-unlock-configuration.md，证据evidence/quick-unlock-configuration-2026-11-02/。
- 仍缺Native产品私有scope/preauth接纳、C原bytes系统桥与取消、typed开启/禁用/主密码回退、冷启动精确协调与外部改密识别、正确profile和实际系统/硬件验收。没有真实Keychain/生物操作或新应用安装，ABI26/FRB2不变。固定 **30/37完成、7未完成**，F-04b开放。

## 2026-11-02：主密码入口自动完成已提交保存（实机待验收）

设置快照与主密码入口之间若Rust确认存在已提交Dirty修改，Flutter复用`saveSubmittedChangesForTask`按所见exact revision完成一次原安全保存，再typed读取并核对同session/revision的Clean与savedRevision后直接显示空主密码表单，不再请用户先退出自行保存。未提交设置输入仍禁止进入改密；Uncertain及其他非确定态不自动写，写失败/外改保留原内容并停止改密，锁定/切库使等待结果失效，保存后无法读取或revision不符也不打开表单。Rust改密必须Clean的规则不变，没有新增Swift流程或权限入口。

新增7项Widget回归，相关目标42/42、全量Flutter1316/1316（92s）、analyze无问题，均用固定fvm工具链与合成数据；无旧产品断言需要修改。一次目标调用误列不存在的`credentials_test.dart`，该命令exit1且7项新例均通过；随后以实际`credential_save_test.dart`/`master_password_bridge_test.dart`重跑42项通过，原日志保留。证据：`evidence/credentials-prerequisite-save-2026-11-02/credentials-prerequisite-flutter-target.log`、`evidence/credentials-prerequisite-save-2026-11-02/credentials-prerequisite-flutter-target-final.log`（误列目标）、`evidence/credentials-prerequisite-save-2026-11-02/credentials-prerequisite-flutter-target-verified.log`、`evidence/credentials-prerequisite-save-2026-11-02/credentials-prerequisite-flutter-analyze.log`、`evidence/credentials-prerequisite-save-2026-11-02/credentials-prerequisite-flutter-full.log`。未运行Cargo/FRB/Release、未操作真实库或覆盖正式应用，新增分支尚待实际macOS联合验收；固定30/37完成、7项未完成，不据Widget测试关闭顶层验收。

## 2026-11-02：持久登记日志与 macOS 文件/受保护存储协议（产品未启用）

- Core 将 durable Intent/Committed/Retired 接入既有登记生命周期；固定152字节非秘密日志，IO在门外，发布与撤销同门。默认16、local-write16通过。冷恢复只重建归属/精确清理责任，不恢复认证或Enabled。
- Storage私有目录/文件、无跟随、有界扫描、保留被替换对象；Native窄renameatx_np适配真实macOS EXCL/SWAP。macOS五组通过，含三次独立子进程在Intent、已同步stage、Committed边界直接退出后重开；一个ignored入口是父测试实际调用的子进程helper。Linux专属测试未执行，断电/恶意同UID写入不由此证明。
- Rust负责固定payload、完整常量时间readback和所有权；Swift三个系统操作全部强制owner，删除无条件delete和可选owner路径。Native五组、严格Swift6/macOS12注入验证及verifier三项通过；没有真实Keychain读写删或生物提示。实际系统owner匹配仍未证明。
- 完整Foundation **67项/338.013s**、allworkspace/allfeatures/alltargets Clippy及fmt通过；三个锁文件在线审计通过。初次Clippy两轮失败与修正后日志保留。证据见evidence/quick-unlock-persistent-2026-11-02/，合同见quick-unlock-durable-journal.md、quick-unlock-journal-storage.md、quick-unlock-keychain-ownership.md。
- 仍缺同稳定库身份唯一Enabled的持久配置owner、改密接受前持久禁用及精确清理、Native C/typed Flutter接入、正确profile与实际系统/硬件验收。ABI26/FRB2未变，无新应用安装，正式65保持。固定 **30/37完成、7未完成**；F-04b不关闭。

## 2026-11-02：Core-owned 快速解锁登记、撤销与清理责任

- Application新quick_unlock ledger绑定source/hostgeneration/sourceepoch/token/epoch/revision/文档实例，仅主密码来源可取one-shot材料。可信熵32byte record拒全零/碰撞，provider调用前预留全局最多64所有权；固定同provider/record，typed存储结果与readback验证，finish幂等交opaque receipt但不设产品configured。跨OS不持host mutex，原scope准入默认拒绝。
- cancel/lock/close/source刷新/revision变化等撤销未交接请求，在途写入返回后才精确cleanup；成功交接不因普通lock误删，显式退休凭owned receipt。未知/取消先保留可能发布责任，失败清理进process-owned有界债务，shutdown/host销毁后可重试。首次Foreign绝不删；Uncertain后Foreign不能抹掉旧责任，清理也须per-request所有权证明、不能只比locator；新底层Swift裸delete不能直接当完整provider清理。
- 默认11/可写11生命周期/并发故障组通过，涵盖回执丢失/同请求重试/七种撤销/来源认证错误/坏熵/foreign不误删/host销毁债务。首轮Foundation在两处collapsible_if严格Clippy停止，修正后先allfeatures/alltargets Clippy通过，再完整Foundation67/336.505s通过。首次unused变量也已修；失败日志与最终证据均保留，见quick-unlock-enrollment.md。
- 无Native/FRB/ABI/UI接入、未真实Keychain/生物识别；仍缺跨进程崩溃清理日志、稳定库身份/credentialgeneration持久配置owner及改密撤销、Native请求取消/系统readback/typed开启回退和正确profile实机验收。未改Flutter，不重复1309全量，正式65不覆盖；固定 **30/37完成、7未完成**，F-04b保持开放。另纠正优先队列旧“创建/放弃仍待迁”措辞为现有9入口产品故障验收，避免重复已删除的Swift业务。

## 2026-11-02：新摘要路径六组独立互操作

- 新增仅dev-fixtures+local-write可编译的显式合成probe：普通主密码只读认证→one-shot材料→新摘要可编辑解锁→编码；检查readonly不升权、quick不再登记及错误摘要拒绝。固定合成凭据/标记工作区、create-only，不进入产品；旧probe只提取公共有界输入读取，未改KDF或cipher。
- KeePassLib2.61.1独立生成三KDF×两cipher六份富结构输入，新路径往返后完整canonical/历史附件比较、独立重存比较、KeePassXC2.7.12语义/当前附件bytes均通过，原件与已有输出不变、无标记拒绝。既有普通四凭据24组矩阵也回归通过，分开记账不冒充同一路径30组。全features严格clippy通过；原始JSON/stderr见quick-unlock-interop.md及证据目录，秘密仅内存比较不落日志。
- 不覆盖4.0、组合快速认证、系统provider、登记/撤销或GUI；这些仍归F-04b。正式65不覆盖，顶层固定 **30/37完成、7未完成**。Core登记生命周期另项验证，不用互操作证明真实钥匙串配置。

## 2026-11-02：快速解锁 Rust 认证材料与摘要适配（未接产品）

- Application新增不依赖具体codec的AuthenticationOrigin/QuickUnlockMaterial及默认无能力trait口；KDBX主密码成功后才附独立Zeroizing32bytes owner，one-shot同步借用，不Debug/Clone/serde。quick摘要走原KDF/认证/预算/解析，标QuickUnlock且不产登记材料；readonly不设session_key、不升writer资格，可编辑仍原4.1资格。stage/creation/改密显式不继承登记材料/来源，旧摘要不能解锁改密后文件。无Native/FRB/C ABI/UI新增路径，平台门禁未完成前不暴露材料。
- 默认认证1/local-write认证3最终通过；首轮2过1因现有writer不支持生成4.0而失败，修正为仅版本头入口拒绝测试，明确不算真实4.0摘要认证。Foundation全67阶段/330.509s通过，含所有feature组合、严格clippy、Rust/原生生命周期；未改Flutter，不重复1309全量。原始成功/失败日志及计时见quick-unlock-authentication.md。
- 尚缺Core-owned source/hostgeneration/sourceepoch/sessionepoch/revision与稳定库身份登记、取消/锁定/切库/改密撤销、丢回执清理，及typed产品开启/主密码回退、真实profile/生物识别/独立快速路径互操作和辅助功能。不能把原普通密码24组矩阵冒称新摘要路径证据。正式65未覆盖，F-04b继续开放，固定 **30/37完成、7未完成**。

## 2026-11-02：快速解锁 macOS 安全存储适配（未接产品）

- 新增独立BiometricKeyStore，固定service+完整opaqueaccount，仅DP Keychain/sync=false、biometryCurrentSet/WhenPasscodeSetThisDeviceOnly；add-only不覆盖，读取新LAContext/零reuse/无设备密码fallback，同步借Security CFData原bytes，精确delete。材料不经过Dart/String/SwiftData/普通偏好，未新增Swift业务编排。非交互store成功只代表存储接受，Rust尚须控制interactive读取验证和登记完成。
- 独立strict Swift6/warnings-as-errors/macOS12编译与memory-only注入harness通过，verifier三个负向/正向测试通过、receipt与当前两个源hash精确匹配。没有执行真实SecItem读写删/生物提示、签名或profile变更，没有接产品UI/ABI；实际系统能力、Security CFData物理擦除与Rust生命周期均未由此证明。见quick-unlock-provider.md。
- 只读签名预检有AppleDevelopment identity，两处标准profile目录0，不输出身份标识，也不据此断言所有Keychain不可用。F-04b后续仍须Rust来源/生命周期/登记撤销、typed UI、正确profile及真机合成库验收。正式65不覆盖；固定 **30/37完成、7未完成**，父项不关闭。

## 2026-11-02：编辑/新建/附件/历史前自动保存

- 编辑/新建入口自动完成此前已提交保存再打开工作区，编辑在保存/授权/读取后复核selectionRequest/UUID/session。附件新增/删除、历史恢复/删除在确认操作时读取Rust权威状态，要求所见revision相同，再以exactrevision完成旧保存、执行唯一新修改及其保存；浏览本身不写盘，真实版本变化仍要求刷新。删普通先保存阻断，内部clean保护改说明状态变化，不改Rust/Swift/ABI。
- 新增六类各成功、前置失败后重试、锁定迟到十八项，加四种历史/附件所见版本变化时零保存/零mutation/零暂存。两条旧dirty阻断历史测试按新决策更新。相关63、全量Flutter1309与analyze通过，已有丢回执/独立候选干扰/未知结果阻断和不重复修改测试继续通过。新锁定测试首轮两项附件等待动画超时，改以一帧推进再触发lock/释放同completer，产品未为测试改动。
- 未构建/启动新GUI候选，新增前置分支真实权限/文件面板/键盘/VoiceOver联合验收仍待补，正式65未覆盖。见entry-prerequisite-save.md及证据目录；不把这三批自动化通过声称完整产品实机验收通过。固定 **30/37完成、7未完成**，父项保持开放。

## 2026-11-02：移动/回收站/批量操作前自动保存

- 三类入口删除“请先保存”的阻断，复用现有门禁自动完成已提交修改后再启动新任务。失败留内容、停止新操作，下次原任务重试；原永久删除/清空/回收站关闭风险确认、备份及安全写入不变。单条移动补等待前后selectionRequest/UUID/session，batch保留可见UUID集合/页面请求并补sessionidentity，lock拒绝迟到任务。未提交草稿不自动提交，无Swift/Rust/ABI变更。
- 三类各新增成功/失败重试/等待锁定九项，既有回收站阻断测试改自动保存后确认。相关49及analyze通过。首轮full1286通过/1旧预期失败：confirmed_mutation_save_test仍要求batch遇到dirty不保存；该case只构造已提交模型而非未知mutation/未确认表单，按新决策改先保存旧内容再执行唯一batch。最终full1287全通过，失败不重复复制/移动和未知结果阻断保护继续通过，不以重跑掩盖旧断言。
- 未构建/启动新GUI候选，新增分支真实权限/冲突及键盘/VoiceOver联合验收仍待补，正式65未覆盖。见organization-prerequisite-save.md及证据目录；其他编辑/附件/历史入口旧阻断继续清理。固定 **30/37完成、7未完成**，不关闭父项或改变分母。

## 2026-11-02：当前密码库设置入口自动保存

- 删除设置组件unsaved参数、禁用表单及“请先保存”提示。入口复用现有mayLeave自动保存门禁：先刷新Rust权威状态、完成已提交修改的typed safe-save，成功才读取设置快照；失败保留内容、停止打开，下次命令重试。未提交草稿不自动提交，正常clean/readonly查看不写盘，Rust规则和Swift边界均未改。
- 新回归在旧代码先失败；实现后首轮四项计数断言忽略safe-save自身revision/标题读取，检查真实调用链后修正，保留实际保存/内容/弹窗时序及mutation断言。最终设置/冲突39项、全量Flutter1278及analyze通过，包含失败→重试、等待/重复打开、锁定迟到、真实冲突取消和既有只读/草稿/有限故障。
- 未构建/启动新GUI候选，新增分支实机权限故障与VoiceOver未验收，正式65未覆盖，不据Widget测试关闭B-06/F-03。详见automatic-save-before-vault-settings.md及对应证据目录。固定 **30/37完成、7未完成**，继续收敛其他入口“请先保存”的旧流程。

## 2026-11-02：加密依赖安全补丁与三个锁文件在线审计

- RustSec扫描实际发现ctutils0.4.3命中RUSTSEC-2026-0385，位于local-product加密运行时链；主工作区/vendor独立测试/fixturebridge三个锁统一升级0.4.7。vendor独立测试另有Tokio1.54.0命中RUSTSEC-2026-0384并已撤回，升级1.54.1；不把该测试锁命中误称主产品调用受影响API。无其他依赖、业务接口、KDF参数或UI变更。
- 新增显式在线verify_dependency_audit.py，三个固定锁、首轮fetch与同一干净数据库Gitcommit核验、锁摘要不变、零忽略/平台/严重程度过滤、拒绝warning/yanked；失败先删除旧绿色summary。七项回归通过。官方cargo-audit0.22.2预编译arm64资产摘要核验，仅target内安装，不编译/打包到应用。公告库1395条/2295466c4e9df26647fd67d8fa1c705ac2fc7f81，修复后三范围全部零已知漏洞/警告。
- Foundation全67阶段通过/392.787s；KeePassLib2.61.1+KeePassXC2.7.12三KDF×两cipher×四凭据24组保真矩阵通过，含独立重存、当前/历史附件bytes、错误凭据及锁定、原合成cipher未变。原始日志、前后扫描/摘要、图与计时见dependency-audit.md及对应证据目录。
- 正式65未覆盖，不能据源码修复声称安装包已更新。G-02其余安全/性能/签名公证及B/F完整辅助功能仍开放。固定 **30/37完成、7未完成**；本切片不增加顶层分母，不关闭父项。

## 2026-11-02：设置自动保存焦点修复与F-03剩余范围复审

- 原控件异步禁用导致开关/菜单保存后焦点丢失，新增两项回归先失败。现在Flutter设置拥有八个稳定FocusNode，编辑回调明确原目标；保存结束后恢复，重新启用前已主动移向其他可聚焦表单目标则不抢焦点，迟到/卸载撤销。无Swift/Rust/ABI变更。
- 最终相关76/analyze及全量1274通过。89从冷启动纯键盘依次完成通用开关、外观/密度保存，再到锁定和剪贴板菜单；⌘W保留主窗口、重开/冷开保留设置。88混合AX激活与键盘的偏移未计完整通过，87动画结束AX已完整露出外观3项，不误改菜单。
- VoiceOver实际启用reader后工具仍无法选取字幕窗口，平铺/音频导出尝试未取得可验证输出；已恢复off并确认进程消失，字幕/欢迎/AppleScript原值未变，不用剪贴板、不读真实库。人工朗读问题待答，最终无库隔离窗口保留，正式65未更新。详见settings-keyboard-focus.md。
- 并行只读审计确认§12字段、Flutter内容与相关typed写命令均已实现；TASKS删除F-03/F-03m/F-03r过期“功能/迁移缺失”口径，剩余只列当前联合验收、主密码GUI失败/冲突/锁定代表分支及真实辅助功能矩阵。父项保持开放，固定 **30/37完成、7未完成**。

## 2026-11-02：备份恢复前自动保存与读取能力顺序修正

- 删除“请先保存或放弃修改”的常规阻断，浏览备份先自动完成已提交的exactrevision安全保存；失败保留内容、原地重试/取消，成功后才创建读取/校验能力。未提交草稿不自动提交，后续出现dirty/needsRecovery不通过旧scope写入。恢复确认去工程术语，保留实际替换决策。
- 实机83暴露返回后重选认证负担，84暴露先校验后保存导致Rust正确撤销旧read witness，均不算最终通过。改为保存后再建立scope，未放松Rust撤销/指纹门、未增加Swift业务逻辑或ABI。85完整真实恢复成功后发现旧错误残留，86补清理与定向回归；旧失败证据保留。
- 顺序修正后Flutter全量1268，最后错误提示修正后相关49/analyze通过。新增mock callback断言曾误用异步expect导致guard冲突，改expectSync；早期循环的nullable赋值及旧断言也已修正，未放松产品规则。Rust/Swift未改，不重复上一完整Foundation67。
- 隔离85真实故障保留原密文→修复目录→原地重试自动保存→新备份列表/校验→实际恢复/解锁原始标题通过。两次标题各新增唯一历史；三阶段产物/独立重存共6完整Canonical与XC历史/附件bytes/KDF检查通过，原始每日备份及恢复前刚保存版本均有准确保护快照。84/85之间只对退出后的标记合成工作副本作受控重置，旧产物保留。
- 见backup-restore-automatic-save.md。正式65不更新；完整VoiceOver/P0及恢复副本等原开放矩阵未完成。固定 **30/37完成、7未完成**，不关闭A-05/B-06等父项。

## 2026-11-02：离开密码库自动保存，删除保存/放弃三选一

- mayLeave复用原typed Rust safe-save自动完成已提交修改，成功才继续打开/最近库/新建/关闭等任务；失败留库保留内容，原动作可重试。不预先申请discard票据、不静默放弃，真实外改仍必要冲突；未提交表单仍独立草稿确认。会话/来源/operation精确一致才继续，未知mutation与迟到结果拒绝。
- 最终相关287、analyze与Flutter全量1254通过，含等待/重复关闭/失败后重试/最近库阻断/锁定迟到/冲突取消旧切换。首轮新增错误文案断言使用了平台原始文本，修正为正式typed映射，未放松规则。签名82/source guard及source/helper主text/Flutter一致通过；Rust/Swift未改，不重复上一提交完整67关Foundation。
- 隔离82真实备份位置故障，已提交标题保存失败后⌘O自动保存仍失败并留当前库，原密文未变；恢复目录后再次⌘O直接安全保存→系统选择器，取消目标保持clean。冷开可见已保存标题、无恢复提示；两份完整Canonical比较/独立重存及XC历史/附件bytes/KDF参数通过，标题仅一次变更并新增唯一历史。
- 82两app正常退出注销移Trash，合成库/容器保留，正式65未更新。完整关闭/最近库/新建GUI与VoiceOver未全验收，恢复备份独立阻断仍待收敛。见automatic-save-before-leave.md。固定 **30/37完成、7未完成**，不关闭父项。

## 2026-11-02：其他输出功能统一任务重试，修复备份后另存阻塞

- 备份、普通另存、恢复副本删除“检查结果”用户动作。结果不明自动核对；明确重试仍先核对，仅typed ReadyToCreate允许唯一创建，其回执失败再自动核对一次。已保存只接续打开，不重新写入/KDF/选址；取消/锁定拒绝迟到结果。
- 实机80发现Dart endManualBackupSelection与Native旧endOutputSelection不匹配，备份结束未清平台选择对象，阻塞下一次另存。修正路由且保留精确ticket，新增四路静态合同与6负向测试并纳入Foundation。Swift未增加业务编排，ABI26/FRB2不变。
- Flutter全量1242，最后补强后相关323及analyze通过；Foundation全流程67关/499.136s通过，签名81/source guard通过。真实内部故障入口在实际写入/核对Created返回后连续丢两回执，同一解锁会话备份→另存均一次重试完成、无第二面板，各prepare1/run1/reconcile2/drop2，copy finish1且副本可解锁。首次copy试验自动锁定未计成功；80缺陷证据保留。
- 两输出/独立重存共4完整Canonical比较及XC历史/附件bytes/参数核对通过，原始合成文件未变。正常AOT排除内部probe，内部AOT不同不称完全等价。81三个app正常退出注销移Trash，合成数据/容器保留，正式65未更新。
- 见output-task-retry.md。完整恢复副本故障/真实失效续权/VoiceOver/P0仍开放，固定 **30/37完成、7未完成**；不将内部修复累计为顶层完成数。

## 2026-11-01：全产品任务流程简化——授权、备份与普通另存

- 删除宽/紧凑界面常驻“允许编辑/重新授权”，同时删Dart ActionRegistry孤立action和Native白名单key，保留实际编辑按需授权及真实只读原因。命令合同严格17项，obsolete授权key拒绝。
- 普通另存finish复用同request/scope一次幂等自动重试，onClosing仅执行一次；typed/Native生命周期错误映射core4而不重试，不重新create/KDF/选址。持续失败仍保留补救；不是无限后台重试。
- 手动备份对已提交dirty exactrevision先安全保存一次，再typed确认同revision clean后执行原备份；needsRecovery、未确认mutation、未提交表单、权限取消、锁定或源改变均停止。取消目标不会撤销已确认且完成的保存，失败留内容。
- 三条输出check scope有效时直接复用原registration；失效先自动恢复同目录bookmark并fstat/lstat核对平台目录identity，只有真实授权失败才系统panel。新scope/owner都成功后再替换，原request/basename/source/epoch及Rust最终核对门保留；Swift不分类业务成功。ABI26/FRB2不变，Rust/schema未改。
- Flutter目标304/analyze、全量1222、Foundation66/216.912s、严格17命令harness及签名79/source guard通过。首轮target误列不存在文件及旧18项断言已改，非业务门放宽。不重复未变Rust的Clippy/FRB生成。
- 未注入故障的隔离79用真实备份位置阻碍生成已提交未保存修改，原件cipher未变；恢复位置后直接点手动备份，应用先保存修改再一次选址完成备份。正常另存一次选择自动切到副本，解锁和冷启动可编辑无重复授权。原库/备份/副本及各独立重存共6完整Canonical比较、XC历史/附件bytes/KDF参数检查通过。备份按实际观察默认文件名验证；副本经AX设置名称且回读确认，不把键盘自动化未改字段的情况算作产品键盘输入通过。
- source/helper签名、主text/Flutter等价、内部probe排除通过，正常退出注销移Trash；合成数据保留，正式65不变。异常结果三条check scope的完整GUI故障/真实失效续权未注入，本片不称其全矩阵通过。见product-operation-simplification.md及evidence/product-operation-simplification-2026-11-01/。
- 原四个审计实现点均落地并补适用验证；完整异常交互、旧“检查结果”用语/重试任务收敛、VoiceOver及全P0仍归原A-05/B-06/F/G开放项。固定V1 **30/37完成、7未完成**，不增总数不关闭父项。

## 2026-11-01：按用户纠正删除普通解锁恢复四选一，自动接续已提交保存

- 用户明确要求全产品简洁有效、流程参考1Password；应用自动处理可安全判断的校验/保存/结果核对/接续/收尾，不让用户管理内部恢复记录。已更新Keelune_V1_SPEC §7.1a和interaction-simplification.md，停止旧77四选一流程验收；不为保留旧设计继续扩展正常另存恢复入口。
- 原件未变的提示触发typed restore，仍核fresh原件/凭据/候选；发布唯一恢复会话后按exact revision自动安全保存一次，无恢复/放弃/另存弹窗，无discard票据。失败保留会话及可见内容，不因IO/投影失败销毁唯一模型。未点击保存表单不自动提交，已提交设置不重复开表单。fresh变为AlreadySaved自动清理继续；真正外改才必要冲突选择，脱离来源由用户主动选取后认证/一次新位置。
- 恢复scope在返回前拥有精确token/writer receipt，新增ABI26窄claim；取消/回执丢失/平台接纳失败精确回收，scope关闭不阻塞KDF，不伤后来会话。Swift只管理opaque能力及发布资源。FRB协议/DTO不变，无无谓codegen。
- 保留同request恢复副本finish一次幂等自动重试，持续失败才必要补救。全量Flutter1213、目标292+末4边界/analyze、Native typed_recovery13、严格Clippy、Foundation66/254.884s、Swift隔离和签名78通过。首轮新增Rust测试误对未锁定Dirty模型刷新source、Clippy风格、Flutterreload误拒新selection均已修正并保留首轮日志，未放松门禁。
- 未注入故障的隔离78，两个原件都在真实备份失败时自动找回内容、无恢复modal；明确选中的原件磁文未变。修复备份位置后再次解锁直接自动保存；最终冷开正常。两份输出/独立重存件共4完整Canonical比较，XC历史/附件bytes/参数保持。原先首个验证脚本取错未选源及header字典索引已修，最终按明确文件分别验证，不拿失败oracle作绿证据。
- 两个78应用包签名/主text/Flutter等价及内部probe marker排除通过，正常退出注销移Trash；旧77三应用也已清。合成库/容器保留，正式65未变。运行后仍保留1份加密记录，不声称全部立即清空；已保存记录自动处理有定向回归，未为截图手工删除数据。见automatic-save-resumption.md及evidence/automatic-save-resumption-2026-11-01/。
- 全产品简化只完成当前保存/启动接续，普通另存finish、结果检查重复选目录、常驻授权按钮、备份前自行处理dirty仍待既有A-05/B-06/F/G任务收敛。固定V1 **30/37完成、7未完成**，A-05/B-06未关闭。

## 2026-11-01：A-05bn 首次解锁回执丢失的精确回收

- 普通prepare总先登记Rust owned attempt（只读/无grant也适用），typed unlock必须传此ID，无产品旁路。结果返回前由Rust Receipt持有，Native activate exactclaim后接纳；未接纳的响应丢失仍用client-known ticket结束scope，回收未知token。KDF期间不持attempt锁，重复请求不重复认证；取消/源变化/lock/destroy/panic拒绝迟到结果。
- 受限registry每host/source新登记撤销旧attempt；claim/close互斥，foreign tuple/staleepoch不触碰其它会话。claim后publish失败仅epoch-exact close。C ABI25/FRB2，真实codegen同步；恢复解锁保持独立范围。
- Native typed_unlock11（新增6组），严格Clippy、Swift隔离、Flutter全量1162/定向100/analyze首轮通过；Foundation66/243.299s。Release76源码冻结和签名通过。
- 隔离76实际首次解锁/保存、lock/reunlock、冷开后直接保存通过，后续不重复授权；两次保存各经完整Canonical比较、独立重存再比较及XC双文件读取。source/helper签名、主text与Flutter等价，正常退出注销移Trash，合成库/容器保留、正式65未变。故障丢ACK仅Rust/Flutter定向证据，不冒充桌面故障注入。见typed-unlock-attempt-contract.md及evidence/typed-unlock-attempt-2026-11-01/。
- A-05bn子项完成，完整创建/恢复副本/放弃矩阵仍3组9入口；下一批优先集中A-05bb关联/脱离来源恢复副本全矩阵，按原清单收口，不新增顶层项。V1固定 **30/37完成、7未完成**，A-05未关闭。

## 2026-11-01：A-05bm 普通解锁写入资格统一 typed 授权

- 普通解锁复用现有目录grant与typed authorize→平台观察器接纳→confirm→Rust claim；无grant先正常解锁，首次保存时才请求目录。已授权库冷开不增加文件面板或重复KDF。删除产品kl_local_bind constructor与通用state()读取，旧入口仅内部harness编译。
- Rust receipt从pending转confirmed仍可撤销，claim在同生命周期锁验证精确token/writer/authority/source后一次消费；scope撤销回收未接纳的新writer，保留复用/dirty状态。客户端预先持有attempt，处理prepare/authorize/confirm/activate迟到或丢响应的精确清理。ABI24/FRB2。
- Native授权10项、Core原子交接1项、严格Clippy、Foundation66（282.720s）、Swift旧接口负编译隔离通过。Flutter全量1151、最终定向89及analyze通过；首次定向发现transport错误映射遗漏并修复。签名Release75/source guard通过。
- 隔离合成库实机首次保存授权一次，两次改名保存、两次冷解锁及锁定重解锁通过；第二次保存无面板。两原件/两独立重存件完整Canonical比较与KeePassXC读取通过。helper/source签名与Flutter产物一致，正常退出注销移Trash；密码库/容器保留、正式65未变。证据evidence/typed-unlock-writer-2026-11-01/。
- 未覆盖首次unlock成功但FRB响应丢失：客户端尚无token时需要attempt拥有的解锁receipt来精确回收，不能盲重试KDF或全host lock。明确列入A-05bn，原生命周期缺口，不增加顶层总项或9入口分母。完整故障验收仍未完成，固定V1 **30/37完成、7未完成**。

## 2026-11-01：A-05bl 保存后位置资格迁Rust、typed库名与元数据发布门

- 删除Swift savedLocationState中phase/revision/saved_revision解释及最后kl_session_vault_name业务JSON读取。Core在同生命周期锁下验证token/binding/source epoch/authority、Clean/无attempt、revision=saved_revision=expected，再允许只含namespace动作的发布；C只做精确context/host身份封装，ABI23/FRB2，非新增模型查询。
- 书签序列化/hash/写入/fsync在Core锁外；Sources只在同次withDirectory能力栈内owned dup FD做IO，不跨同步借权栈或传Rust。最终rename执行Core fence→Native lease.publish，修正原Native IO锁跨Core调用的反序。metadata CAS、私有文件验证与尾检保留，拒绝发布不改旧记录且清临时文件。
- Dart保存确认后复用typed queryVaultSettings，epoch/revision精确匹配才更新标题。名称读取失败/不匹配仍尽力更新书签并保留标题，可信null可清标题；可选刷新失败不改已提交保存结果、不重复写入。普通unlock writer准入本次未改；authority身份接纳门禁保留。
- Core新增4、Native新增3 saved_location回归通过，local-product总212/copy213/probe214；严格Clippy/Foundation66（281.936s）、Swift6 workspace和旧包装隔离、Flutter1114/定向124/analyze通过（新增13）。FRB schema未变，无无谓codegen。签名74与源码冻结proof通过。
- 隔离74只打开内部已标记合成副本；首次目录授权一次后两次改名保存（Synthetic Typed Metadata→Synthetic Location Restored）、两次冷解锁及可编辑能力通过，第二次保存无授权面板，窗口标题来自typed投影。Sources无.pending残留；两份保存各经官方KeePass完整Canonical比较/重存再比较及XC双文件检查，条目/历史/附件等其它值保持。前一轮用户在Documents新建的合成原件hash未变。
- source/helper签名、主text/Flutter等价与源hash冻结核对通过，均退出注销移Trash；合成库/容器保留，正式65保持。证据evidence/saved-location-proof-2026-11-01/及saved-location-proof-contract.md。
- Swift复审两组活跃内部债务已完成保存证明/库名这一组，普通解锁writer业务准入仍需typed收敛；旧路由0不代表边界整体完成。原9入口完整产品验收及V1固定30/37完成、7未完成保持，不关闭A-05/B-06。

## 2026-11-01：A-05bk 未调用旧Swift业务包装移出产品编译

- LocalWriteBinding的11个旧方法（8个实例业务名含restoreBackup两重载、unlockSource与restore静态入口）及NativeNewAttachment描述类型移foundation/harness/legacy_local_operations.swift；ReadSourceBinding旧unlock移legacy_read_source_unlock.swift。无产品callsite，未改活跃savedLocationState或writer准入。
- private LocalHandle不外露；4个平台grant访问器只在KEEPLUNE_LEGACY_HARNESS编译条件下存在，普通产品完全不编译。无运行时开关。21个内部local脚本与Foundation file_access通过legacy_swift_sources.py统一测试source/flags，legacy不入Xcode。
- 新verify_swift_legacy_isolation.py先正向编译实际产品适配器，再负向证明11个业务成员名、4个grant访问器及NativeNewAttachment不存在，防止只移动调用点而继续暴露旧能力。四凭据local-product完整验证通过，ReadSource独立严格Swift6编译及真实bookmark/读取/撤销/跨进程NSFileCoordinator验证通过；受影响脚本AST解析通过。
- Rust未改，不重复此前Foundation66/Native209；签名Release73/minmacOS12及源码冻结proof通过。此切片未启动73，不把已验证72的GUI称为73实机通过。source73注销移Trash，正式65保持。
- 旧路由0只统计旧清单；原A-05内部活跃保存证明/typed库名与普通writer准入仍需迁移，不声称Swift业务全部清零。完整迁移验收9入口/固定V1 30/37完成、7未完成。见evidence/legacy-swift-wrappers-2026-11-01/与swift-boundary-audit.md。

## 2026-11-01：A-05bj 创建库实机成功与冷保存闭环；边界复审补证据

- 用户亲自完成Release72的新凭据输入与提交，实际用默认名称创建在Documents/我的密码库.kdbx（非预期英文名/项目目录）。已通过隔离helper唯一新location元数据确认它是本次新建合成库，没有扫描或读取其他用户库；文稿中的合成文件保留，不挪动或删除。
- 实际创建后自动解锁为空库，冷启动使用合成既有凭据可解锁并可编辑。新增仅标题SYNTHETIC_TYPED_CREATION_ENTRY，一次保存返回1条目、无重复目录授权，再次冷启动仍1条目。未设置条目密码或操作真实凭据。
- 空库及首次保存后快照分别经官方KeePass2.61.1完整Canonical重存比较、KeePassXC原件与重存件结构/历史默认验证，检查期间原文件不变。原始空库和编辑后密文快照均内部保留；不提交数据库或解密XML。
- 运行的隔离72签名/主text/Flutter匹配原qualification，所有原source hash与已提交c9955a4一致；不拿正在进行的Swift包装清理源码冒充已测试应用。helper正常退出、注销移Trash，正式65未变。证据evidence/typed-vault-creation-gui-2026-11-01/。
- 创建成功与冷日常保存链路已补，不再等待用户输入；完整创建失败/冲突/锁定实机、恢复副本/显式放弃矩阵仍开放，因此原迁移验收仍3组9入口，V1固定30/37完成、7未完成。
- 独立Swift审计纠正统计口径：旧清单MethodChannel路由0成立，但不能说Swift业务源码全清零。c9955a4仍有savedLocationState在Swift解释phase/revision/saved_revision、refreshSavedLocation业务JSON库名读取，以及普通activateUnlocked→kl_local_bind writer准入；均属于原A-05内部实现，不新增顶层或迁移入口分母。未调用但编入产品的旧业务包装另一个未提交清理切片处理。详见swift-boundary-audit.md当前复审段落。

## 2026-11-01：A-05bi 创建库业务迁Rust，旧Swift路由源码清零

- 删除createVault/recoverCreation/cancelCreate及NativeNewVaultRequest产品实现，旧类仅内部harness。平台只一次选址、真实OutputScope1借权/同目标授权恢复、Rust可信Created getter后的bookmark/来源接纳；主密码不再发Swift。
- Core PreparedNewVault保留生产密文候选与预算，prepare编码一次，run/reconcile复用。Storage recover_create_only先匹配本候选事务与完整目标，拒foreign/其他目录/其他name；outer回执失败撤销接纳资格，必须完整重验。锁定/取消/host关闭撤销，最后scope关闭释放candidate。
- Flutter准备回执丢失只查询原候选、不重复KDF；创建不明自动同目标核对一次；缺失才明确重试，真实冲突才新选位置，删除“检查并打开”。正常路径成功仍自动调用既有typed普通解锁，无二次用户输入；此自动解锁仍有既有第二次KDF，不宣称全流程只有一次KDF。无法接纳已创建文件时清空凭据、说明已写，不再次创建。
- ABI22、FRB2；Native209/copy210/probe211，定向8含真实Argon2id64MiB/3/2生产创建+ACK丢失+新scope完整核对，Core local-write定向2，严格Clippy、Foundation66（278.478s）、Flutter1101/定向271/analyze、严格Swift6 legacy包装和签名72通过。首次Core未启local-write导致0测试，已显式feature重跑2；首轮Foundation因新增测试格式停止，统一fmt后完整66通过，保留日志。
- 真正typed生产输出已由独立KeePass2.61.1检查默认参数/完整Canonical重存比较，KeePassXC检查原件与独立重存件的空库/历史10和6MiB；原件hash不变。自有oracle新增inspect-typed-creation，官方KeePass库源仍逐文件验证未改。
- Release72首次实际使用G-02k源码冻结保护，输入未变proof通过；source/helper Flutter与主程序text等价。实机新建表单/取消返回通过。新凭据必须用户亲自输入提交，隔离72已准备Synthetic Typed Creation GUI表单并请求接手，成功/失败完整GUI仍待补；未输入或读取真实凭据。源app已注销移Trash，仅当前等待接手helper保留，正式65不更新。
- 已识别旧Swift业务路由源码剩0；产品验收仍创建3/恢复副本4/放弃2共9入口。固定30/37完成、7未完成，不关闭A-05/B-06/G-01。见typed-vault-creation-contract.md及evidence/typed-vault-creation-2026-11-01/。

## 2026-11-01：G-02k 构建源码冻结与中断缓存保护

- 针对A-05bh实机发现的源码/Flutter增量产物不一致，run_macos现以独占锁串行化构建；pub get更新注册文件后冻结Git跟踪及未忽略新增的Rust/Flutter/平台源码、资源与依赖配置。签名前和成功收尾再次比较内容/身份/mtime/ctime；变更、删除、新增或改回旧字节均拒绝产物，不自动启动。
- 成功保留缓存并写输入摘要证明；失败/中断保留incomplete标记，下次仅刷新Dart assemble缓存，不删Rust缓存/SDK/依赖。拒绝缓存/状态symlink，不会清外部目录。原子proof写入残留可恢复。
- 11项针对性单测通过，包括真实runner注入源码变化后不签名/不启动、pub get生成代码在capture前完成、并发拒绝、失败后局部缓存刷新、原字节回退仍拒绝和symlink保护。当前工作树361项源清单读取通过。此切片没有重新编译或声称新应用实机验收；下一次创建库候选构建会实际使用guard。
- 证据evidence/build-source-guard-2026-11-01/。不关闭G-02，固定30/37完成、7未完成；正式65保持。创建库typed迁移另一个未提交切片并行推进，未混入此提交。

## 2026-11-01：A-05bh 删除重复恢复观察，实机选择无副作用

- openRecovery旧业务路由删除。Swift selectRecoveryLocation仅校验已接纳locator、切换平台workspace/selection，返回名称与selection；Flutter明确进入恢复认证屏，不由Swift返回恢复分类。Rust列表检查、opaque见证与真正认证仍是唯一业务校验，选择本身不修复或归档。
- 产品NativeRecoveryRetirementObservation、observeRecoveryForRetirement、retireRecovery移至foundation/harness/legacy_recovery_retirement.swift，4个依赖编译脚本同步。产品无旧Swift观察/归档包装引用。
- Flutter恢复/列表/放弃/副本114及analyze通过，四凭据local-product完整兼容harness通过，restore/save-as/mac-local三组严格Swift6 typecheck通过，签名71/minmacOS12构建通过。Rust未改，不重复上一切片Foundation66/Native201；该既有结果不替代此次GUI。
- 隔离71实际列表选择有效合成记录，正确出现恢复认证屏；选择前后全体恢复文件hash/命名空间一致且无.lock，没有输入密码或打开原库。首轮构建期间修改源码导致AOT呈现与源码/测试不一致；touch重建未解决，单独移开Flutter assemble缓存重建后通过，前后AOT hash与首次不一致观察保留。最终源冻结与source/helper代码等价核对通过。临时app正常退出注销移Trash，旧临时Dart缓存删除，合成记录/容器保留，正式65未更新。
- 源码旧业务仅1组3入口（createVault/recoverCreation/cancelCreate）；产品验收仍3组9入口（创建3、恢复副本4、放弃2）。固定30/37完成、7未完成，A-05/B-06不据此关闭。见recovery-selection-contract.md及evidence/recovery-selection-2026-11-01/。

## 2026-11-01：A-05bg 显式放弃业务移Rust，产品验收待补

- 删除Swift prepareDiscard/discard与discardChoice。Rust持有fingerprint和opaque确认，以cursor/generation原子核对并撤销，再对同记录发布归档；cancel/execute/copy取票据互斥、二次锁定撤销、替换指纹拒绝，原文件不参与归档I/O。恢复副本认证改Rust内部opaque确认，不把指纹交Swift/Dart。ABI21同步header/harness/codegen与错误/生命周期。
- Flutter所有4处调用替换，finally释放scope；准备放弃失败时仍允许普通恢复、保存和取消，detached不提前准备。结果丢失/坏元组自动尝试同owner权威撤展示一次，不重做放弃；Native仅凭C getter及原generation/session撤展示，不二次锁定后来会话。
- Native新增10项（local-product总201）、Core新增1项（总80），严格Clippy、Foundation66（325.577s）、Flutter1067/定向323/analyze通过。首轮Clippy在codegen前报告未使用接口及测试嵌套if，生成绑定并修正测试后通过；首轮Flutter analyze一个多余非空断言已修，失败日志保留。签名Release70/minmacOS12构建通过。
- 源码旧业务2组4入口：创建/创建恢复/取消3、openRecovery1。验收待办仍3组10入口：新删的放弃2和先前恢复副本4仍欠完整实机，不能据源码删除扣除。A-05bg产品子关卡明确未勾；不关闭A-05/B-06。固定30/37完成、7未完成。
- 未启动70或更新正式65；源构建仅签名验证后注销移Trash，不清库/密钥/容器。见typed-explicit-discard-contract.md与evidence/typed-explicit-discard-2026-11-01/。下一步补真实放弃/opaque恢复认证的组合验收，再推进创建/打开恢复剩余业务。

## 2026-11-01：A-05bf 恢复列表类型化查询与只读实机验收

- Rust负责恢复记录分类、加密信封/source检查、pending发现和分页；Flutter经FRB读取，删除Swift recoveryDrafts业务路由。ABI20同步header、Swift6包装、harness和生命周期清理。Swift只提供定位、只读借权及Rust成功投影ID的接纳；旧openRecovery仍需迁移。
- 浏览不创建事务锁、不修复事务、不解密模型。pending使用真实目录全局sidefile，平台空页也不会漏掉；满20候选时预留pending位置并以实际消费locator推进。损坏项保留可选以进行新鲜重验。当前页缓存最多20项，关闭/锁定撤销阻止迟到结果接纳。
- Native192、工作区严格Clippy、Foundation66（242.947s）、Swift6包装、Flutter1038及analyze通过；仅隐藏单页无效分页按钮后定向45通过。修复了真实回归发现的active缺失时backup回退失败；保留首次失败日志。Release69签名构建通过。
- 隔离69实际空页、有效/损坏并存、选中有效记录进入验证、冷启动pending-only列表通过。列表前后全部恢复文件SHA与命名空间一致、没有.lock。旧open的显式恢复不属于只读查询。未输入凭据，未读取原密码库。helper与source签名/Flutter代码/主程序text等价，源码冻结核对通过，均正常退出注销移Trash；正式65保持。
- Swift旧业务源码2组6入口；验收待迁3组10入口包含A-05bb已删但完整验收未补4入口。固定30/37完成、7未完成，不关闭A-05/B-06。见typed-recovery-catalog-contract.md及evidence/typed-recovery-catalog-2026-11-01/。

## 2026-11-01：B-06ay 结果不明时先自动核对原目标一次

- manual backup/普通另存/恢复副本三个输出循环共用无状态helper，首次create回执不明自动核对同request/scope；Rust确认已写入就继续原finish/open，确认缺失才显示重试，不自动第二写。核对失败才进入原权限/冲突流程，所有await服从operation/selection与Rust epoch门禁。
- Flutter998、定向331+另4 UI/analyze通过，旧四条UI预期由“尚未read”更新为“自动核对后ReadyToCreate或核对确实失败”，原无第二写/取消安全断言保留。签名Release68构建通过。证据见evidence/output-auto-reconciliation-2026-11-01/。
- Rust实际成功回执丢失/foreign保护及24独立配置已由4fc99a0完成。此处不是桌面丢FRB回执实机注入，原全矩阵验收不据构建/单测关闭。源68未启动/交付，已注销移Trash，正式65保持。顶层仍30/37完成、7未完成，Swift旧业务源码2组7入口。

## 2026-11-01：A-05be 同候选结果核对与成功回执丢失

- typed manual/session/recovery复制在真实成功但回执丢失后可用原request/lease重新核验Created，不能直接把缓存phase当结果。target完整读验与原source/revision/epoch/generation/权限门禁保持。
- Storage新增仅处理本次candidate的create-only recover：先验intent/intent_new scope+oldNone+hash及new/target完整字节，再借原恢复内核；foreign replace/异候选/异常残留不被清理。缺失只返回可重试，不发布第二候选。一般replace recovery未改。
- Storage18、Native copy-product177、最终Foundation66（230.782s）/严格Clippy与24配置独立完整保真通过。初次orphan测试误把own记录当foreign已修真实输入并补own正例；初轮Clippy写法要求亦修，失败日志保留。证据见evidence/owned-copy-reconciliation-2026-11-01/。
- ABI19不变；Flutter自动协调另一个小步提交。真实GUI丢回执注入及完整A-05bb/G-01不据此关闭。正式65保持，顶层30/37、7未完成。

## 2026-11-01：B-06ax 一次目标确认与自动恢复已有授权

- 新建/普通另存/恢复副本/手动备份/附件导出统一NativeDestinationPanel：一个系统目录面板内填写文件名并选位置，保存一次即取得明确目录授权；删除各自第二授权窗口。仅系统文件面板控件与路径边界防护，内容表单仍Flutter、保存业务仍Rust。ABI19不变。
- 实机先暴露共享恢复完成回执缺source/request，已按recovery purpose返回完整tuple，重验副本创建、原cipher不变、精确加密draft归档与直接切换通过。随后冷编辑暴露已有授权仍重复选址；改为自动恢复已明确授权的同目录bookmark并精确验证文件，生成独立新cap，取消不撤旧writer；缺失/失效才请求位置。
- 严格Swift6平台helper typecheck、最终签名Release67构建通过。真实67恢复副本一次确认/解锁、手动备份取消/一次确认保存、冷启动及两次真实改名保存均通过，冷编辑未再出现选择窗口。独立4产物完整Canonical/重存/KeePassXC附件、历史和参数保真通过；备份严格对照改名前原source见证，无时间归一化。初始actor编译、实际回执/冷授权缺陷及验证脚本dict切片错误均如实记录，未把首轮失败算通过。
- Rust与Dart源码hash逐项匹配66已资格版本，未改业务事务/FRB或重复全量Cargo/Flutter；本轮实际验证Swift平台接线。证据见evidence/single-destination-2026-11-01/，签名helper与source的可执行text/Flutter framework一致。
- 仅恢复副本关联原件与手动备份实际闭环通过。新建/普通另存/附件的单窗口完整实机、脱离原件恢复副本及目标故障矩阵仍待补；A-05bb/B-06不关闭。后续继续把可安全确定的结果核对/恢复收回内部，必要冲突才询问。helper/source67已正常退出、注销移Trash，合成库/容器/证据保留；正式65未更新。顶层仍30/37完成、7项未完成，Swift旧业务源码2组7入口。

## 2026-11-01：A-05bd 单文件同步路径已实际排除

- 真正Sandbox下对已授权目标FD的整卷fullsync返回EPERM；父目录O_EVTONLY open也返回EPERM。两变体仍仅一个SavePanel，创建/EEXIST不覆盖/旁文件拒绝等保持通过；不能把创建成功当完整持久化，未接产品。两helper均正常退出、注销并移Trash，数据保留。证据见evidence/single-selection-volume-2026-11-01/与single-selection-metadata-2026-11-01/。
- 改用一个系统目录面板附文件名控件，一次目标确认直接取得真实目录授权，复用已验Rust事务；单次选址的产品接线/验收单独记录。V1仍30/37、7未完成，正式65。

## 2026-11-01：A-05bc 单次选址实际Sandbox有限验证

- 内部专用probe实际仅一个SavePanel，无第二目录面板。所选文件scope→同卷replacement stage0600/fsync→RENAME_EXCL原子创建通过；已有目标EEXIST且原bytes不变，相邻文件创建EPERM。scope没有扩成父目录能力。
- 父目录open EPERM，因此未验证目录同步/断电持久性；冷书签、完整selected-item Rust事务和普通替换保存均未实现，不把有限probe冒充产品完成。见interaction-simplification.md与evidence/single-selection-probe-2026-11-01/。
- helper正常退出、注销并移Trash；源66旧双面板构建包亦注销移Trash，合成draft/证据/容器保留，正式65未更新。A-05bb及单次操作产品验收仍开放，顶层30/37、7未完成。

## 2026-11-01：用户纠正保存交互，优先简化

- 用户指出当前实机流程让人重复选保存文件、再选同目录授权，要求能自动完成的步骤不交给用户控制。该设计不予验收；暂停沿旧交互完成A-05bb，优先重构平台文件能力，让保存目标仅选择一次。不得简单把文件书签提升为父目录授权，也不得关闭Sandbox或牺牲Rust事务安全。
- 66已实际普通解锁、接受库名修改后的备份失败、原cipher保持、精确加密draft保留、错误密码拒绝与取消选址不丢draft；尚未保存任何恢复副本，source/detached完整验收未通过。仅隔离备份路径使用过可逆阻断，已恢复；helper已正常退出、注销并移Trash，合成库/加密draft/数据容器保留。
- 正式65保持。下一步验证标准单次SavePanel的文件能力与安全原子发布适配，并自动处理可确定的核验/恢复，只询问必要目标及真实冲突决策。顶层仍30/37完成、7未完成，源码Swift旧业务2组7入口；不会把新UX整改算成额外顶层需求。

## 2026-11-01：A-05bb 恢复副本执行代码接线，产品验收待补

- 已确认的Recovery/DetachedRecovery原SaveAsPlan经typed run/finish/cancel执行；ABI19新增request-bound输出scope，完成复用RecoveryMutationScope1与原事务/proof，不伪造活session。删除Swift旧save/check/openSaved/cancel/complete恢复副本业务，Native C业务包装只留内部harness。
- 代码审阅发现并修复confirm先标记后核对pending的错误授权风险；新增两个来源的真实第二候选回归。Flutter真实红测发现检查授权ACK丢失会丢请求，改为保留并允许明确再查。普通SessionCopy同类交互另行核对，本轮未扩改。
- 最终Foundation66（228.885s，含local174/copy175/acceptance176及严格Clippy）、Flutter983/定向271/analyze、FRB生成与签名Release66构建通过。内部旧C兼容24配置完整独立比较通过；首次fmt检查失败及修复过程日志如实保留。证据：evidence/typed-recovery-copy-execution-2026-11-01/。
- Release66未进行实际两来源完整GUI与独立产物比较，A-05bb保持未勾选；Release65的认证验收不冒充本轮执行验收。合成66工作区已准备，观察标志仍全false，下一步做取消/错误凭据/目标权限失败检查重试/完成冷开与独立比较。
- 源码仅剩2组7个Swift旧业务入口（创建3、恢复记录/放弃4）；刚删除的私有恢复副本4入口仍待产品验收。顶层固定30/37完成、7项未完成。正式应用保持65，本轮没有自动覆盖、启动真实库或清理数据容器。

## 2026-11-01：安装已验收Release65

- 已验收e23f2d8覆盖用户Applications/Keeplune.app，主ABI18/RecoveryCopyScope1。源与正式主二进制、Flutter框架hash及严格签名一致；正式64和helper均确认未运行，旧正式/helper/源构建应用包注销并移Trash。归档保留65/64。未启动正式应用读取真实库，未删除库/密钥/数据容器。
- Swift待迁3组11入口；V1仍30/37完成、7项未完成。

## 2026-11-01：A-05ba 恢复副本认证迁移完成

- prepare/confirm/cancel改用typed Rust，密码不再通过Swift恢复副本业务入口。删除旧产品认证包装，历史C兼容仅内部harness。ABI18/RecoveryCopyScope1；scope仅借私有目录与Rust产生的原见证。
- Native168（新增7）、严格Clippy/Foundation66、Flutter964/analyze通过。首次Flutter全量仅旧错误文案断言失败，修正为专用说明后全量通过，初始失败日志保留。
- Release65关联/脱离原件各9项实际观察通过：错误密码不选址、取消不丢恢复记录、正确认证另存、冷重开。原件缺失用可逆改名，备份故障和原件均恢复；原cipher不变，恢复记录精确加密归档。独立完整比较/重存4产物及旧合同24案例通过。证据见evidence/typed-recovery-copy-auth-2026-11-01/。
- 仍3组11个Swift旧业务入口，恢复副本目标执行/检查/完成未迁；固定30/37完成、7项未完成。正式仍64，65等待覆盖；未访问真实库。

## 2026-11-01：安装已验收Release62

## 2026-11-01：A-05az 附件平台边界与读取缓冲清理

- 实际核对stageAttachment只选址/借权读/opaque字节暂存传输；五元身份、预算/零化暂存及最终候选修改均属Rust。修正frb-gap剩余业务为创建3、私有恢复副本5、恢复记录/放弃4，共3组12入口。无产品调用的全量暂存清理Swift包装只留内部harness，singular迟到token释放保留。
- readBounded所有退出清理64KiB scratch、自身失败清理累计Data；成功Data按调用方ownership。初选explicit_bzero在真实SwiftSDK编译失败，改为memset_s后严格Swift6 typecheck与完整Foundation66（179.546s）通过。源hash/错误/共享Foundation证据见evidence/native-attachment-io-2026-11-01/；不声称allocator历史副本、外层协调尾检结果或所有物理内存已擦除，后续G-02继续核对。无新实际文件面板锁定GUI。
- 没有为去掉平台C传输而增加另一套业务或把文件bytes传Dart；未读真实库，正式仍64，固定30/37完成、7项未完成。


## 2026-11-01：A-05ay 恢复副本Core并发门禁

- 原件关联/脱离原件恢复副本拒绝其他在途认证、同源恢复退休及新会话/源/lock后的候选和目标发布。自身KDF permit覆盖认证与预算后在最终门禁前释放，不误拒自身；复用原plan和短namespace fence，ABI17及普通副本/备份保持原合同。
- 3新增Core测试组、5定向与完整Foundation66（179.546s）/strict全特性Clippy通过；源hash和日志见evidence/recovery-copy-concurrency-2026-11-01/。Foundation首轮曾被独立Swift读缓冲修复的SDK符号错误阻断，修正后全流程通过；不据此宣称物理内存审计或恢复副本GUI已完成。
- 仅迁移前的安全修复。仍有3组、12个Swift旧业务入口：创建3、私有恢复副本5、恢复记录/放弃4；附件选择/读取为平台边界，具体审计另记。固定30/37完成、7项未完成，正式仍Release64，未访问真实库。


## 2026-11-01：安装已验收Release64

- 来源65e6d09运行时代码逐项hash与验收候选一致，主二进制/App.framework匹配、严格签名通过。正式62确认未运行后，64覆盖 `~/Applications/Keeplune.app` 并重新注册；主ABI17、OutputScopePort1、RecoveryMutationScopePort1。归档仅保64和上一份62。
- 普通另存/显式核对/完成/副本切换typed迁移与交接目录grant修复随本版交付。失败63与验收64 helper均正常退出/注销移Trash，旧正式62和源构建64包亦退休；没有启动正式应用读取真实库，没有删除密码库/密钥/数据容器。固定30/37完成、7项未完成，完整V1未放行。


## 2026-11-01：A-05ax 普通另存与文件切换迁typed Rust

- prepare/confirm/run/finish/cancel复用唯一SaveAsPlan和手动备份执行内核，固定原revision/身份/目标；删除Swift普通saveAs产品入口与Native旧prepare包装，后者仅内部harness。Flutter负责检查、缺失后单独重试、完成与明确打开副本；Swift只保系统选址/授权/书签、opaque owner、展示撤销与通用文件切换。私有恢复副本旧流程明确命名并保留待迁，不做普通fallback。
- 主ABI17新增RecoveryMutationScopePort1，只借私有恢复目录；Rust缓存完成proof/fingerprint和目录身份，旧session已关闭后仍可精确幂等收尾。Core门禁拒绝新会话/源刷新/lock/cancel及真实在途unlock permit、恢复退休ticket竞争；Core锁内仅短namespace发布。Native161（新4输出+8归档组）、strict全特性Clippy、最终Foundation66（240.699s）、四凭据Swift owned租期/授权转移、Flutter938全量及最终269/analyze通过。既有普通/恢复/脱离源副本24组独立完整互操作仍通过。
- Release63实际另存/权限失败/显式缺失重试可写副本，但解锁发现output scope close顺带shutdown已交接目录grant，拒绝接受；64拆分能力注销/目录撤销并加同grant真实借用+重复close回归，重新从新合成库验证正常/取消、0500失败保原库、0700恢复/同目录核对/缺失不自动写/单独重试、两副本立即解锁与冷启动解锁通过。原working密文exact，输出0600；4完整独立Canonical/重存/XC当前与历史附件/metadata/cipher/KDF比较通过，normalizer未改。修正一次错误的测试安全scope计数假设，保留真实借权断言。所有故障恢复，隔离63/64正常退出/注销移Trash，未触及真实库/新凭据/数据容器。
- 任务清单已勾选A-05ax，固定30/37完成、7项未完成。创建/私有恢复副本/恢复列表与放弃/导入仍归A-05；完整视觉/VoiceOver/P0/安全性能/发布不冒称通过。正式仍Release62，64安装另记。合同typed-session-copy-contract.md；完整证据evidence/typed-session-copy-2026-11-01/。


## 2026-11-01：A-05aw 普通另存候选版本与锁后请求释放

- Flutter在系统面板前读取typed Rust版本并绑定原selection/session/epoch/operation，检查和重试沿用同一版本；删除Swift面板后kl_session_revision采样。Rust普通Session Copy身份严格排除备份和恢复来源，注册后复核精确请求，锁后关闭仍释放Native请求；保留锁后只查进度、不能访问候选的合同。ABI16布局不变，header补生命周期说明。
- Native149、Core开启local-write的身份矩阵1项、严格全特性Clippy和完整Foundation66（360.410s）通过；Flutter239定向/908全量/analyze、CoreBridge Swift语法检查通过。首次Core命令未启用local-write只匹配0项，已纠正且不计证据；审查发现的进度查询额外live门禁已删除并回归。证据见evidence/save-as-request-boundary-2026-11-01/，合同见save-as-request-boundary.md。
- 仅前置边界与生命周期切片，普通saveAs/check/finish/openSavedCopy完整typed迁移及真实另存故障GUI仍未完成。没有构建或交付新.app，正式仍Release62；未读真实库，未触及应用数据或无关文档删除。固定30/37完成、7项未完成，A-05父项保持开放。


- 来源3ad5cab逐项code hash、主二进制/App.framework、主ABI16与严格签名匹配；正式61确认未运行，Release62覆盖 `~/Applications/Keeplune.app` 并注册。最新归档按策略仅保当前与上一份，旧正式61及源构建包注销移Trash；隔离62已正常退出退休。
- typed手动备份执行/检查/明确重试随本版交付。没有启动正式应用读取真实库，没有删库/密钥/容器。固定30/37完成、7项未完成；普通SaveAs及其余A-05/B/F/G完整关卡仍开放。

## 2026-11-01：A-05av手动备份执行/检查迁Rust

- 删除Swift旧manualBackup业务、savingAsIsBackup/completeSaveAs备份状态与旧manual prepare分支，Flutter旧runSaveAs备份分支亦删。Rust复用同一Core ManualBackup计划/create-only/finish，ABI16与OutputScope1不变；未确认候选由scope持有，确认后精确同目标重授，发布后未知不得假报失败或成功。ReadyToCreate只显示未生成，等用户明确重试。
- Native148/7新组/strictClippy/Foundation66及Swift6四凭据opaque共享owner、Flutter905+最后空selection修订后的19专项/analyze、最终62签名/部署通过。62真实取消、无原writer正常备份、输出权限失败保原会话、恢复后同目录检查/未生成不自动写/明确重试成功、锁定冷开通过；原cipher exact/自动存储不变、4完整独立Canonical/重存/XC附件历史参数保真通过。
- 所有故障恢复，helper正常退出注销移Trash，未读真实库或更改凭据。任务清单勾选A-05av；固定30/37完成、7项未完成，普通另存/创建/恢复副本/放弃与记录列表/导入仍待迁，B/F/G完整关卡仍缺。正式安装另记，见typed-manual-backup-contract.md。

## 2026-11-01：安装已验收Release61

- 来源6ad30c5的代码hash、主二进制/App.framework、ABI16与严格签名匹配；正式60确认未运行，Release61覆盖 `~/Applications/Keeplune.app` 并注册。归档只保当前与上一份，旧正式60及源构建包注销移Trash；隔离61此前已正常退出退休。
- typed原文件恢复状态检查及失败阻解锁随本版交付；没有启动正式应用读取真实库，没有删库/密钥/容器。固定30/37完成、7项未完成，完整V1未放行。

## 2026-11-01：A-05au恢复状态检查迁Rust

- 删除Swift旧lockedRecovery、openLocation恢复业务投影及生产inspect/saved helper；ABI16/RecoveryReadScopePort1只借私有目录，Core锁外借有界原密文且前后门禁。Rust返回四种恢复状态；Flutter在原文件解锁KDF前检查，失败保锁定/输入，私有能力不可用也先刷新原文件。detached、放弃票据/记录列表与副本仍未迁，不把整个恢复组标完。
- Native141/Application115/strictClippy、最终Foundation66、Swift6 provider及SaveAs typecheck、Flutter887/analyze和Release61签名/部署通过。实机None普通解锁、备份失败保原cipher、Unsaved、有效外替Conflict、损坏记录阻解锁、恢复保存、AlreadySaved清理exact归档与冷开通过；2完整独立Canonical/重存/XC附件历史参数比较通过。初次fmt、历史helper幂等和restore脚本引用问题均修复留证。
- 所有合成故障恢复，helper正常退出注销移Trash，未读真实库或记录字段。任务清单已勾选A-05au；固定30/37完成、7项未完成，父A-05及B/F/G完整关卡仍开。正式安装另记，见typed-recovery-state-contract.md。

## 2026-11-01：安装已验收Release60

- 来源b041e3c逐项source hash、主二进制/App.framework、主ABI15和严格签名匹配；正式58确认未运行，Release60覆盖 `~/Applications/Keeplune.app` 并注册。最新归档已打包，按既有策略只保留当前与上一份。
- 隔离59/60与旧正式58、源构建包均正常退出、注销移入废纸篓；库/密钥/容器未删，正式应用未启动访问真实库。typed编辑授权和设置同候选重授权保存随本版交付。固定30/37完成、7项未完成，完整V1关卡仍开放。

## 2026-11-01：A-05at编辑授权/重新授权迁Rust

- 删除Swift旧authorizeEditing路由及生产reconcile/reauthorized多步业务，九处Flutter调用转typed authorize/confirm/abandon；Native仅目录面板/书签/能力/观察者接纳。主ABI15不变，scope持有未确认授权，Core冻结所见revision/source/旧cookie与自己的reconcile转换回执；复用writer共享owner，取消只撤销本次authority，保留候选。
- Native136、strictClippy/Foundation66、Swift6 ownership与Flutter869/49/analyze、Release60签名/部署通过。59实机发现设置authorized缓存滞后复用失效scope；60每次重试先读Rust资格后重新授权，已接受版本不重发mutation。真实首次授权/backup失败/目录权限失败/撤权/取消保留/重新授权保存/锁定冷开通过，失败cipher exact不变、每日点exact原cipher及2独立完整Canonical/重存/XC附件历史参数比较通过。所有注入恢复；隔离59/60正常退出注销移Trash，未碰真实库或数据容器。
- 历史C合同验证helper仍只在harness，不把搬文件当全部Swift删除；剩余创建/另存/私有恢复副本/丢弃/记录管理/导入继续。固定30/37完成、7项未完成。正式安装另记；合同与有限证据见typed-editing-authorization-contract.md。

## 2026-11-01：安装已验收Release58

- 来源ab0f797逐项源码hash与已验收候选一致，严格签名和主二进制/App.framework匹配；正式57确认未运行后，Release58覆盖 `~/Applications/Keeplune.app` 并重新注册，主ABI15、OutputScopePort1。
- 旧正式、隔离验证、源构建app均正常退出、注销并移入废纸篓，仅保留最新正式app；未访问真实库、未删除密码库/密钥/数据容器。typed附件导出随本版交付；固定30/37完成、7项未完成，完整V1关卡仍未通过。

## 2026-11-01：A-05as附件导出迁typed Rust

- Swift旧exportAttachment业务入口及产品导出函数删除，Native只保保存面板/目标目录能力，历史C包装移至harness。主ABI15+OutputScopePort1/有界一次性registration绑host/session/epoch/basename，readonly无需writer；Rust复用Core版本gate/Storage0600 create-only，并修正共享helper已落地后Core尾检覆盖结果的分类，outer迟到失败均uncertain。
- Native130（6组新增）、最终strictClippy/Foundation66、新Swift6四只读凭据provider、Flutter237/853/analyze与Release58签名/部署通过。首两轮分别修冗余import及harness弱引用声明后再完整通过。58真实只授权导出目录，导出成功→CmdL→正常退出冷开；独立XC附件bytes一致/0600、原cipher exact不变。无真实库、新凭据、Inspector字段记录或新写入互操作矩阵声明。
- 当前剩余A-05按真实路由重新梳理至frb-gap.md，不把历史已迁项重写；固定30/37完成、7项未完成，创建/另存/私有恢复副本/丢弃与记录管理、导入/授权边界等继续，B/F/G完整验收仍缺。正式安装另记，见typed-attachment-export-contract.md。

## 2026-11-01：安装已验收Release57

- 来源bafe661逐项源码与已验收候选hash一致，严格签名及主二进制/App.framework匹配；正式56确认未运行后，Release57覆盖 `~/Applications/Keeplune.app` 并注册。
- 旧正式、隔离验证及源构建app均正常退出、注销并移入废纸篓，只保留最新正式app；未读真实库、未删密码库/密钥/数据容器。typed已保存恢复记录清理已交付，顶层仍30/37完成、7项未完成，完整V1关卡未放行。

## 2026-11-01：A-05ar已保存恢复记录清理迁typed Rust

- 删除Swift cleanupSavedRecovery业务分支，旧retireSavedRecovery迁出产品源码至内部harness；平台只恢复既有同目录授权并借owned scope。Rust决定AlreadySaved、精确fingerprint、原文件事务/全文核对与归档；Core独占源ticket阻止普通/恢复KDF迟到接受，取消推进源epoch，耗尽保gate，缓存落后拒绝归档。Flutter无凭据清理后只在当前selection继续普通typed解锁。
- Native124（7组新增）、Application78、strictClippy/Foundation66、Flutter235定向/840全量/analyze及Release57签名通过。57实际修改保存自然产生冗余记录，正常退出冷开→自动清理→直接解锁，再冷开；活动记录无、加密归档exact、原cipher不变。2产物完整独立Canonical/重存/XC附件历史参数比较通过。没有真实库/新凭据或实际GUI故障注入，内部helper已正常退出退休。
- 固定30/37完成、7项未完成；A-05创建/另存/私有恢复副本/丢弃与记录管理等继续，B/F/G完整验收仍缺。正式安装另记，见typed-recovery-cleanup-contract.md。

## 2026-11-01：安装已验收Release56

- 来源1e79180逐项源码hash、主二进制/App.framework、严格签名与已验收候选一致；正式55确认未运行后，Release56覆盖 `~/Applications/Keeplune.app` 并注册。旧正式、隔离验证和源构建app均已正常退出、注销并移入废纸篓，仅保留最新正式app。
- 未启动正式应用读取真实库，未删除库/密钥/数据容器。typed整库备份恢复随本版交付；顶层仍30/37完成、7项未完成，未宣称完整V1放行。

## 2026-11-01：A-05aq整库备份恢复迁typed Rust

- 删除Swift backupRestore业务入口及restoreVerifiedBackup封装，恢复密码只进FRB/Rust；旧ABI14兼容harness保留。Rust同源reader/writer/原revision与票据门禁、强制高风险快照、所有scope返回后再撤销旧会话；Flutter按需授权不升级确认版本，成功通用reload，未知传输/重开失败关闭当前selection并提示核对，无旧路由回退。
- Native产品117串行、4组恢复故障/撤销、strictClippy/Foundation66、Flutter828与最终测试新增后preferences22/analyze通过；Release56实际修改保存→正常退出冷开→只解锁→备份校验/恢复授权→恢复锁定/原名/最终冷开通过。恢复cipher精确等于所选备份，保护点精确等于恢复前cipher；2完整独立Canonical/重存/XC附件历史参数保真。首次独立检查被fixture中的app符号链接拒绝，正常退出退休helper后原规则通过。
- 固定30/37完成、7项未完成；父A-05及视觉/VoiceOver/完整P0/安全性能发布仍开，创建/私有恢复副本/记录管理/另存/文件切换继续。正式安装另记，详见typed-backup-restore-contract.md。

## 2026-11-01：安装已验收Release55

- 确认正式53及隔离55未运行后，来源4ce9e76的Release55覆盖 `~/Applications/Keeplune.app`；ABI14、严格签名及主二进制/App.framework与源构建SHA逐项一致。旧正式、隔离验证与源构建应用包均注销并移入废纸篓，新正式重新注册。
- 未启动正式应用读取真实库，未操作真实库/密钥/数据容器。普通及恢复解锁typed路径均已交付；剩余创建/另存/私有恢复副本及记录管理等继续，顶层仍30/37完成、7项未完成。

## 2026-11-01：A-05ap恢复草稿解锁迁Rust

- 主密码不再经过Swift恢复解锁通道，旧restoreUnlock及file-recover/认证/writer编排删除；ABI14只增双目录owned能力注册。Rust复用旧内核、Zeroizing、源/host/session门禁及精确清理，observer失败已释放writer时仍独立关精确token；Swift仅借权/接纳。普通认证错误不再武断等同密码错误，说明V1密钥文件凭据限制。
- Native默认36/产品113（串行）、strictClippy/Foundation66、Swift6类型检查、Flutter812及最后文字修订24定向/analyze通过；54真实备份失败原cipher不变→lock→typed恢复→save/cold，2独立完整Canonical/重存/XC附件历史/参数保真；最终55同Rust归档/Native源码，认证提示及打开恢复结果通过。注入目录已恢复，未访问真实库或更改凭据。
- 固定30/37完成、7项仍开；A-05剩余创建、私有恢复副本、记录管理/另存/文件切换和备份恢复重开等，B/F/G完整验收仍缺。正式安装另记，详见typed-recovery-unlock-contract.md。

## 2026-11-01：安装已验收Release53

- 确认正式51及隔离53均未运行后，来源da26727的Release53覆盖 `~/Applications/Keeplune.app`；严格签名、主二进制/App.framework与源构建SHA逐项一致，ABI13。旧正式、隔离和源构建应用包均注销并移入废纸篓，新正式重新注册。
- 未启动正式应用读取真实库，未操作库/密钥/数据容器。普通解锁typed迁移已随本版交付；恢复解锁等A-05剩余及完整V1验收不变，仍30/37完成、7项未完成。

## 2026-11-01：A-05ao普通解锁迁Rust

- 普通解锁密码只进入FRB/Rust，Swift旧ordinary unlock分支与codec选择删除；平台只提供file-scope/ticket和epoch复核后的窗口接纳，恢复草稿仍独立旧路径。Rust共享HostRegistry/源代次，Zeroizing、仅Unsupported fallback，精确epoch close；接纳失败/迟到/首次状态读失败同步清Rust与匹配平台视图，不全host锁。
- Rust5+5/Application77、严格Clippy/Foundation66、Flutter802通过；最终仅失败平台清理细化后13定向/analyze通过。Release52真实wrong→correct→lock→correct，最终53cold解锁/lock通过，合成cipher不变，无真实库或新凭据操作。证据与精确局限见typed-unlock-contract.md。
- 固定30/37完成、7项仍开；A-05普通解锁切片已完成，恢复解锁/创建/草稿/另存/重开等继续迁移，不把平台桥接行数增加误称业务已清空。正式应用更新另记。

## 2026-11-01：安装已验收Release51

- 正式46及隔离51均确认未运行后，以来源8e66720的Release51覆盖 `~/Applications/Keeplune.app`；严格签名、主二进制及App.framework逐一SHA相等，ABI13。更新安装清单；旧正式、隔离验证及源构建应用均注销并移入废纸篓，新正式重新注册。
- 未启动正式应用验证真实库，未读取密码库、密钥或数据容器。设置接受前冲突切片随本版交付；不代表V1发布完成，顶层仍30/37、剩余7项。

## 2026-11-01：F-03y设置接受前冲突三选与完整重载

- 完成取消保输入、确认重载及另存后续编辑；草稿仅冻结改变的输入，新副本重读revision并清空历史确认。旧已保存回执按精确指纹归档，core11无记录正常继续；Swift修复已选目录重获文件读取书签，不增加平台外业务实现。
- 33定向/791全量Flutter、analyze和Release51严格签名通过；Release49另存3产物独立完整Canonical/XC附件历史保真；最终51已授权先保存/外替/重载/再解锁实测，旧回执不再误报，外部cipher不变。测试发现的47无记录错误、48旧书签及50已保存回执问题均保留有限证据，不冒称失败版本通过。
- 本项归原F-03，顶层仍30/37完成、7项未完成。VoiceOver/完整焦点与其余设置矩阵、A-05旧恢复/另存/重开编排迁移继续开放；正式应用更新另记。

## 2026-11-01：删除无调用Swift字段校验

- 实删Swift旧字段校验、失效错误映射、仅覆盖旧实现的harness、Xcode及验证脚本引用与过时说明，共110行；Flutter输入提示和Rust边界保持现有路径，无备用Swift分支。
- 全仓引用核对、Xcode工程语法与脚本语法检查、macOS Release编译通过；常规Foundation完整66阶段通过（旧校验编译/执行两阶段已删除）。未将先前仍在验收的Flutter设置改动冒称已验收，也未覆盖正式应用。
- 本项归原有A-05清理，顶层仍30/37完成、7项未完成；必需的打开/创建/保存/恢复/另存编排尚需继续迁移，不能直接删除正在使用的能力。

## 2026-11-01：F-03x当前库设置有限故障数据验收

- 隔离46以全新XC4.1富内容四分支实测：取消授权cipher不变；4/1MiB历史设置强制备份失败阻接受、表单保留，恢复后保存且原cipher保护点恰1；name-only接受后备份失败冻结，仅点重试保存成功；有效独立重存KDBX原子外替后拒覆。没有实际删历史，原fixture不变，故障目录均恢复。固定N由GUI观察与既有wire回归组合，不伪称GUI计数callback。
- 4分支8原/独立重存产物完整Canonical、XC重开及当前附件字节/全部历史保真通过；固定源/marker/权限及头配置校验，不改normalizer。内部脚本与C#比较器单独提交，不打包进用户应用。
- 实测暴露接受前core10只有普通错误、缺三选，47修复正在验收，不能把数据安全通过当UI完整通过；F-03/VoiceOver/其余V1关仍开。固定30/37完成、7/37未完成。见current-vault-settings-ui.md及evidence/vault-settings-faults-2026-11-01/。

## 2026-11-01：正式应用更新Release46

- 最终源码按01c73a5及45未变基线逐项hash匹配，正式45未运行，Release46覆盖~/Applications/Keeplune.app；main/Framework hash与严格签名验证通过，未启动正式应用读取真实库。
- 旧45、隔离46与构建46仅应用包正常退出后注销移Trash，未清库/密钥/正式数据容器；旁白恢复off及reader进程消失另有记录。固定30/37完成、7/37未完成，真实朗读/完整视觉与其余V1验收仍开放。

## 2026-11-01：B-06aw备份主密码安全输入补漏

- 本轮先按UI/UX手册检查真实辅助功能，发现备份校验密码仍走裸Flutter obscure代理。删除该遗漏路径，复用既有原生安全输入/明确名称，保Return/取消/锁定撤销，返回清controller；其余遮蔽输入已检查无同类漏用。Rust/Swift及ABI13归档不变，复用已通过68阶段基础验证。
- 新3项mac输入专项、778全量/analyze、Release46签名/部署检查通过。合成实机命名安全文本框/AX不含输入值/Return校验2条目/取消/lock释放/空表单视觉/原cipher不变及正常退出通过；未记录输入内容。交付安装另记。
- 旁白通过系统设置/Quickstart实际启动，但电脑工具未取得reader/caption可核验输出，不能冒称真实朗读通过；已恢复旁白关闭、其它偏好未改。普通字段Native命名与完整焦点/VoiceOver、逐屏视觉仍开放。固定 **30/37完成，7/37未完成**。见typed-backup-browser-contract.md、blocked-acceptance.md与evidence/accessibility-2026-11-01/。

## 2026-11-01：正式应用直接更新Release45

- 44功能实测后补列表视觉清理，由45取代且44未单独安装。最终45源码逐项匹配b3cca72，main/Framework hash和严格签名通过；正式43未运行，覆盖~/Applications/Keeplune.app。未启动正式应用读取真实库。
- 旧正式43、首44/末45 helper及构建包仅应用包退出后注销移Trash，未清库/密钥/正式数据容器。45复用44相同Rust归档的真实恢复证据，最后23项视觉定向/analyze和实际截图补齐展示变化；完整AX/VO不据此放行。见current-application-installation.json，固定30/37完成、7/37未完成。

## 2026-11-01：A-05am备份浏览移Rust并收紧恢复身份

- Swift两个备份JSON路由/helper、vaultID派生/专用错误分支已删，Flutter删JSON解码；Rust独立source-bound只读scope支持锁定浏览/校验，不需原文件writer，分页10份最新优先、SHA票据及目录代次阻断旧文件/旧目录。恢复C入口只接受verified票据+所见revision，Swift仅借权及书签重开；仍未全迁typed恢复及其余生命周期，不虚称全清Swift。
- Rust9实际fixture与严格Clippy通过；首轮fixture0700与新增参数Clippy遗漏均修正留证，Foundation68完整通过，新provider严格Swift6编译。Flutter全量775及最终视觉23/analyze通过；44真实编辑保存→每日备份→typed校验→verified恢复、精确cipher恢复/恢复前保护点/独立XC/原fixture不变，锁定浏览/校验与正常退出通过。
- 44实机发现毫秒/长文件名杂乱，最终45改日期分钟+类型+大小，截图确认；Rust归档与44实测完全相同。45冷态CUA AX未取得Flutter内容节点，视觉用截图确认，VoiceOver不冒称通过。45交付安装另记。B-06/F-03当前队列更新为有限视觉/焦点/VO及设置故障验收，不重复旧未实现说法，不新增顶层任务。
- 固定 **30/37完成，7/37未完成**。证据typed-backup-browser-contract.md及evidence/typed-backup-browser-2026-11-01/。

## 2026-11-01：正式应用更新Release43

- 已提交1459cd8的构建源码逐项hash匹配，正式42未运行，Release43覆盖~/Applications/Keeplune.app，严格签名及main/Framework hash记录通过。未启动正式应用访问真实库。
- 旧正式42、隔离43与构建43应用包均在退出后注销移Trash，仅清应用包、不清库/密钥/数据容器。固定30/37完成、7/37未完成；剩余Swift工作流及V1完整视觉/VoiceOver/发布验收保持开放。

## 2026-11-01：A-05al删除Swift备份与窗口dirty推断

- CoreBridge.hasDirtyEdits和两处备份判断已删；Rust专用manual backup用途接管Clean策略，选址前所见revision不被Swift重采样，完成不关闭原会话、不改原库。窗口标记由Flutter展示投影驱动，不能授权写。普通SaveAs及其余打开/创建/恢复/备份管理编排仍待迁移。
- Foundation首次cfg特性遗漏修正后68阶段通过；Flutter展示测试补pump后8项、最终全量770/analyze通过，Release43签名/部署检查通过。隔离43真实系统选址备份/原会话保留/lock/正常退出、独立KeePassXC重开/原cipher不变通过。窗口标记GUI和VoiceOver未另验。见manual-backup-contract.md；安装另记。
- 固定 **30/37完成，7/37未完成**，本切片未关闭A-05，不增加顶层任务。

## 2026-11-01：正式应用更新Release42

- 最终源码与667389d逐项hash匹配，正式41进程未运行，覆盖~/Applications/Keeplune.app；main/Framework hash和严格签名通过，未启动正式应用读取真实库。
- 旧41、隔离42及构建42只应用包正常退出后注销移Trash，未清库/密钥/数据容器。身份见current-application-installation.json。固定30/37完成、7/37未完成；剩余业务迁移及完整V1发布不据此放行。

## 2026-11-01：A-05ak收藏/最近规则与跨会话保护

- 删除五个Swift收藏/最近业务case及排序/去重/限额规则，移入Flutter本地展示repo；原队列动态sourceID跨库写风险改为同步Native raw CAS+确切host/selection/session/epoch绑定，前后UI操作代次阻断迟到发布。v1只读迁移种子保留，v2联合持久化，不确定回执不自动toggle重试。
- 组合Foundation68完整通过（含新的Raw Store Swift6 harness）、全量Flutter769+最终13/analyze通过；最大版本边界由review指出并修复，Bool/Float/畸形版本拒绝。CoreBridge1473→1398，新增61行仅raw平台IO；窗口/备份hasDirtyEdits旧推断仍列明，不虚称全部Swift业务已清空。
- 实机42收藏切换、旧两recent保留、正常退出进程消失后冷启动、收藏标记/恰一条筛选/lock通过，cipher不变；只存计数/布尔，不记录UUID投影/书签。helper正常退出注销移Trash；真实库不触碰。见local-entry-metadata-contract.md及evidence/local-state-2026-10-31/。
- 固定30/37完成、7/37未完成；正式安装待单独记录。

## 2026-11-01：A-05aj会话写入状态收敛至Rust

- Core同一快照投影dirty/recovery/canSave/reasons，typed读支持readonly/no writer；同revision保存完成/撤销也拒迟到结果。Flutter消费Rust资格，删除旧writeStatus/editingState产品路由及BridgeEditingState解析器；不以Native phase拼字段。
- Core1、Native6、Dart5与严格Clippy通过；先只提交本状态切片，收藏/最近元数据改动下一独立提交。组合Foundation/实机证据后续汇总；Native窗口/手动备份hasDirtyEdits旧推断仍明确待迁，不能称全部Swift业务清空。
- 固定30/37完成、7/37未完成。见session-write-state-contract.md及evidence/local-state-2026-10-31/。

## 2026-10-31：正式应用直接更新Release41

- 候选40经网址迁移实机验证后，按用户后续删除要求继续清理并由41取代，40未单独安装。最终41源码逐项匹配29ae27c、main/Framework hash和严格签名通过；正式39进程未运行，直接覆盖~/Applications/Keeplune.app。
- 旧正式39、首/末41 helper及构建包均仅应用包退出后注销移Trash；不清库/密钥/容器。未启动正式应用访问真实库。当前ABI11、产品仅主密码，六组Swift必需业务迁移未完成；固定30/37完成、7/37未完成。

## 2026-10-31：A-05ai删除V1无用产品实现

- 按用户直接删除要求，清掉所有平台产品KeyFile/复合状态、控件、参数和支持承诺；CoreBridge不再持有/读取密钥能力，四picker/clear分支、无产品调用snapshot和plural附件旧通道删除。保留有用途的设置snapshot/typed附件清理与内部4凭据ABI。CoreBridge净删56、Flutter主文件约167行，六组必需旧编排仍开放。
- 删除后全套758/analyze通过。实际创建表单发现名称/密码相贴，补12间距后9项创建/analyze通过并重建最终41；首/末身份分别记录。最终41真实主密码解锁/无密钥空创建表单/取消/lock/cipher不变通过，未提交新凭据；AX/VO完整性不冒称通过。
- Rust归档与Foundation66通过的40完全相同；不重复无关Rust全量验证。证据v1-password-only-cleanup.md及evidence/v1-password-only-2026-10-31/。固定30/37完成、7/37未完成，正式交付待最终安装记录。

## 2026-10-31：G-02j旧编辑页TOTP验证时钟固定

- V1无用入口清理的首次定向274通过/1失败，唯一旧TOTP页面用例在真实30秒边界取不到有效投影。此前时钟整改未覆盖这条遗留用例，不能单纯重跑忽略。
- SyntheticCore使用默认真实clock.now，单项测试withClock固定周期内时间，使采样和UI/clipboard使用同一时钟。产品校验/Native最终期限完全不改；定向1项通过。仅暂存这个测试修复，产品入口清理另提交。
- 证据v1-password-only-2026-10-31/flutter-targeted.log及totp-clock-green.log。固定30/37完成、7/37未完成。

## 2026-10-31：A-05ah网址权威读取移除Swift旧业务

- typed prepare返回一次性身份票据，不把URL交Dart；Rust消费时精确epoch/revision重读，借用回调后零化，不持锁跨平台调用，生命周期清理/替换/replay拒绝。删除Swift fieldJSON/旧openURL/WebsitePayload及所见版本判断，保留平台浏览器安全规则与立即revision核对。ABI11全链同步。
- Rust6/Native90、严格Clippy、Swift typecheck、Foundation66完整通过；Flutter全套757+最终17与analyze通过。wire多余session键/Clippy/fmt/vendor首轮失败分别留证后修。隔离40真实file拒绝、合法OS打开返回、lock撤销/原cipher不变通过；不宣称浏览器网络渲染或VoiceOver。
- 用户再次要求删除不需实现，后续做V1遗留入口清理，当前40为已验证候选未安装；正式仍39。六组Swift遗留明确列入swift-boundary-audit.md，不称边界迁移完成。固定30/37完成、7/37未完成。

## 2026-10-31：G-02i修复vendor补丁重建记录

- Foundation首步实际失败：旧keeplune.patch停在e66dfbf，未包含后来已提交的a8a4b4b历史删除、7550227图标fallback和f870b0c结构逆事务；不是仅新增文件清单漏一行。保留首轮失败日志于typed-website证据，不跳过校验。
- 临时树逆三项已知增量再逆旧patch，58/58上游hash全部匹配后生成完整diff；verify_vendor对显式3新增和所有旧文件验证reverse/apply后集合与字节精确一致。root正例及隔离unknown/missing/tampered三个负例、恢复基线均通过。只改补丁/验证器/说明，不改任何vendor源或上游fingerprint。
- 证据evidence/vendor-patch-2026-10-31/。固定30/37完成、7/37未完成，G-02和完整Foundation尚待后续运行结果，不据本项勾选。

## 2026-10-31：A-04有限写入兼容与故障关验收

- 完成规范§7/§15对应证据总表A04-write-recovery-acceptance.md与机器manifest。24组独立保真/重存、17类共享未知拒写、当前ABI10资格和外改拒绝、真实Sandbox32阶段及ENOSPC/备份失败/离线/pre-post GUI组合证明有限要求；实际字段/解密模型不写入新摘要。
- 当前verify_local_product与verify_conflict通过；未知结构测试运行1项通过。第一次只读筛选缺feature运行0项不计，正确local-write feature实际1项通过；旧ABI6与当前ABI10、Core探针与真实Sandbox范围分开列明，不扩大声称。源码/归档/原证据hash已冻结，原单次历史限制由后续证据补齐而非覆写。
- 关闭A-04，不新增写入路径，不扩大格式/文件系统/凭据产品支持，不声称物理掉电或完整V1发布。固定 **30/37完成、7/37未完成**：A-05、B-06、F-03、F-04b、G-01、G-02、G-03。正式应用仍39，未触真实库。

## 2026-10-31：A-04r真实Sandbox四凭据八阶段矩阵完成

- 当前正式Native/Swift内部观察器归档，新增combo/keyfile-only/empty-combo各8阶段，共24例；password原8例重新执行collector独立重开与cipher核对，总32/32。每例实际授权前EPERM→精确stage/PID/argv SIGKILL→进程消失→冷恢复；prepublish原cipher不变，postpublish认证已保存内容并退役记录不重写。
- 四模式collect-matrix重新验证每例schema/run/stage/hash、错误凭据拒绝和KeePassXC持久化结果，5项report回归通过。开发低成本AES KDF fixture，不宣称物理掉电/算法笛卡尔积或每种凭据GUI；完整范围见后续A-04证据索引。正式39未动，无真实库访问；helper最终进程不存在并注销移Trash，库/密钥/容器保留。
- 证据evidence/sandbox-stage-credentials-2026-10-31/，冻结本轮archive/harness身份。固定29/37完成、8/37未完成；父A-04待最终证据总表审计。

## 2026-10-31：正式应用更新Release39

- 5f746ce对应候选源码hash逐项一致，正式38进程未运行，直接覆盖~/Applications/Keeplune.app；main/Framework hash和严格签名通过。未启动正式应用读取真实库，未声称实际浏览器导航验收。
- 旧38与构建39仅应用包注销移入废纸篓，不清理库/密钥/容器。身份见current-application-installation.json。固定29/37完成、8/37未完成。

## 2026-10-31：A-05ag网址打开所见版本一致性

- 发现旧点击只带ID，Native可能读并打开比Inspector更新的地址。现要求detailRevision，读取权威URL后先exact匹配再解析，原打开前generation/session/epoch/revision门禁保留；不把URL值搬入Dart请求。
- 旧实现新增断言失败；修复定向8通过，再补Core变化而Inspector旧版负向。最终Flutter750/analyze、Swift6严格网址harness通过，独立只读审查无新增阻塞。只修版本一致性；没有完整typed授权、实机浏览器导航或新增写盘/独立客户端证据，不关闭A-05。
- 证据evidence/website-observed-revision-2026-10-31/及website-observed-revision.md。固定 **29/37完成、8/37未完成**。

## 2026-10-31：B-06av原生输入焦点边界回归

- 新测试验证Native focus/traverse到显隐、Flutter真实Shift down/Tab/up回原输入、两个按钮反向，以及撤销后迟到traverse不移动新焦点；11项输入测试通过。只改内部测试，不修改产品，也不重新编译或替换正式38。
- 从已安装38复制隔离bundle，空合成草稿实机Native Tab→显隐→生成→字段菜单可键盘激活；Native直接Backtab到前字段操作亦通过。Flutter按钮间注入ShiftTab反而前进，现有源代码方向和新增Widget验证正常；未判定产品bug，也未添加绕过。物理键盘/真实VoiceOver未证明，B-06仍开放。记录NOT ACCEPTED而非PASS；helper正常退出注销移Trash，原cipher不变，正式应用未动。
- 固定 **29/37完成、8/37未完成**，本项只增加B-06部分证据，不增加完成总数。证据evidence/native-focus-traversal-2026-10-31/。

## 2026-10-31：正式应用更新Release38

- 最终候选已验证且源码hash与已提交版本逐项一致；正式37进程已不在运行，覆盖~/Applications/Keeplune.app。主程序/Framework hash、严格签名通过，未启动正式应用访问真实库。
- 旧正式37、隔离38及构建38仅应用包正常退出后注销移入废纸篓，未清理库/密钥/容器。安装身份见current-application-installation.json。固定29/37完成、8/37未完成，完整V1发布未通过。

## 2026-10-31：B-07可用性与原生命令实机闭环

- 精确18键UI快照统一原生菜单/Toolbar与Flutter命令资格；右键/分组/紧凑入口共用Registry；help/recovery/授权补齐，设置显示与命令分离。Native只投影UI，不增加保存业务权威。
- 最终Flutter748/analyze、Swift6严格schema与Release38通过。实际Clean保存点亮问题由实机发现，新增红测后修复dirty资格；最终构建实机确认Clean禁用、工作区保存可用、新建禁用、设置/搜索/锁定。两个候选身份和失败日志分开保留，合成cipher不变；helper正常退出，无真实库访问。
- 见command-registry-acceptance.md。按原定有限范围关闭B-07；固定 **29/37完成、8/37未完成**（A-04、A-05、B-06、F-03、F-04b、G-01、G-02、G-03），不表示完整视觉/VoiceOver/F2/P0/发布通过。

## 2026-10-31：B-07 Registry共同结果边界

- ActionRegistry统一返回handled/completed/cancelled/disabled/failed；旧void处理仅标记handled，不伪称保存完成。异常只映射固定failure枚举，不包含异常、参数或敏感内容；窗口上下文失效不发布迟到错误。availability与结果sink异常均封闭处理。
- 新结果测试随最终全套748项通过，analyze无问题；证据evidence/command-availability-2026-10-31/。此提交仅结果合同，父项待合并availability与实机证据，固定28/37完成、9/37未完成。

# Keelune V1 实施记录

基线：`Keelune_V1_SPEC.md`、`AGENT_HANDOFF.md`。以下只记录本轮重新核对的事实；旧版验收记录可作线索，不能自动证明 V1 通过。




## 2026-10-31：按用户授权正常退出并安装Release37

- 用户明确授权“你直接关就可以”。为避免读取正式密码库界面，通过系统活动监视器仅选择Keeplune主进程，使用“退出”（非“强制退出”）；随后独立确认正式进程已消失，没有未保存内容提示被绕过。该正常退出操作的系统语义参见[Apple活动监视器说明](https://support.apple.com/guide/activity-monitor/quit-a-process-actmntr1002/10.14/mac/15.0)。未查看条目、读取真实库、解密内容或强退。
- 验证85c6772已提交源码逐文件hash与已冻结37候选相同（当前工作树后续开发不作为37来源），应用main/Framework及严格签名匹配后覆盖~/Applications/Keeplune.app。旧36、此前隔离37及构建37均注销移入废纸篓，只有正式37作为当前可运行产物；ZIP/manifest保留，库/密钥/数据容器未清理。
- current-application-installation.json与release37-identity.json已更新安装实况，待退出状态解除。固定 **28/37 完成、9/37 未完成**，完整V1/发布关卡仍未通过。

## 2026-10-31：Release37已验证，等待正式应用正常退出后安装

- 组合候选包含ceef009（TOTP受控验证时钟）、5bb17c0（独立AX动作）和85c6772（固定N保存回执），最终Flutter732/analyze、实机AX及合成备份失败/只保存重试、独立两份完整保真均通过，源码/二进制身份已冻结。
- 覆盖前发现~/Applications/Keeplune.app正式进程已重新运行；预检查在任何替换前拒绝，正式仍Release36，未读取真实库或强退。已请求用户保存并正常退出，等待后只需核对进程与已验证候选身份再覆盖，不重复编译或冒称已安装。
- 隔离37已正常退出、注销并移入废纸篓；构建37仍为即将安装的候选，ZIP/manifest保留。真实库/密钥/数据容器未清理。固定 **28/37 完成、9/37 未完成**，安装未完成与完整V1/发布未通过分别记录。

## 2026-10-31：B-07r旧mutation保存固定接受版本

- 审计旧MutationSaveCoordinator acceptedRevision仅是run局部，staged=true重试会退化为不带N的save。旧HEAD真实红测为期望[7,7]实际[7,null]，未知ack也从一次execute变成两次。不是按旧子任务机械扩张，而是现有B-07明确持久协调/安全错误合同缺口。
- 每交互持久持有既有AcceptedMutationSaveCoordinator，五个调用点不再创建临时const。onAccepted把同receipt发布到原pendingWorkspaceSave/session；对话框内重试、保留关闭后的全局保存均固定原N，不能query较新候选。未知/畸形接受结果及不确定异常阻断当前交互和当前会话的新修改/保存；明确要求关闭重开核对，不悄悄继续其它流程。Root clock改动与此独立提交。
- 保存定向36通过；首次全套730/1唯一TOTP实时边界失败，另以独立clock修复，不以重跑掩盖。当前组合全套732及analyze通过；红绿/首次全量均保留。Native/Rust未改，Release37的.a与已验证36精确相同，应用签名/沙箱/部署检查通过。
- 实机专用合成分组name+tags：仅隔离app默认Backups目录注入可逆文件阻断，首次保存提示候选已保留且备份失败；原cipher完整不变。恢复原目录后只点重试保存，窗口刷新为预期组名；官方完整Canonical/独立重存/XC全部当前附件两份通过，精确原cipher备份恰1份。实际GUI证明故障/重试工作流，单次execute和N不变由unit/Widget wire断言证明，不从文件对比推断回调次数。
- 未触真实库，未读模型或凭据内容；合成故障标记单独保留、目录已恢复；隔离应用正常退出。证据evidence/mutation-retry-receipt-2026-10-31/。固定 **28/37 完成、9/37 未完成**；B-07还剩availability/遗漏动作与共同结果错误边界两组，不新增任意文件拆分要求。

## 2026-10-31：B-06au密码工作区独立AX动作修复

- 真实Release36将“密码/密码/生成密码”合为一个button；宽/窄Mac NativeInputHost红测也找不到独立生成button。给敏感输入、显隐、生成和更多操作建立独立语义边界，去重复父label，保SDK button/tap和原adaptive图标；Native安全输入、值传输和撤销未改，普通字段命名未回退。
- 修复后20项定向验证三按钮不同node IDs、button+tap并实际dispatch动作、遮蔽值、disabled/lock及组件键盘；最终组合732全套/analyze通过。一次并行暂态const构造编译失败如实保留，不当作AX产品失败；协调源码冻结后再验证。
- 组合候选Release37实机AX直接显示三个独立按钮“显示密码/生成密码/密码操作”，分别点击可显示再隐藏、打开并取消生成器/字段菜单；生成器Escape后Return可重开，更多操作亦可键盘激活。只读合成库取消编辑无需放弃提示，完整cipher未改，未输入或提交新凭据。原生输入起点的完整Tab顺序未验证通过，VoiceOver朗读也未通过，仍留B-06。
- 证据evidence/workspace-ax-2026-10-31/，组合候选源码hash逐文件冻结，另含单独保存修复。固定 **28/37 完成、9/37 未完成**；完整视觉/辅助功能和发布验收不据此勾选。

## 2026-10-31：TOTP UI时钟回归稳定化

- 保存修复的首次完整运行730通过/1失败，唯一失败是UI合成TOTP回复落在真实30秒周期末端，随后正确拒绝过期复制。没有放宽产品period对齐、expiresIn或Native最终期限，也没有仅重跑后忽略失败。
- 将已有锁定clock1.1.3升级为直接依赖，TOTP UI和剪贴板预检查使用其默认真实时钟，合成UI测试通过withClock控制时间。Native/Rust及系统剪贴板最后写入时钟完全未改；无产品调试入口或可选隐藏开关。
- 新测试在有效fresh reply返回前把测试时钟推进到精确deadline，确认不复制旧码、刷新下一周期仍不自动复制。首轮新测试只因低估合法刷新查询次数失败，修正为显式验证第三次刷新后15项通过；最新组合全套732及analyze通过。日志evidence/totp-ui-clock-2026-10-31/与mutation-retry-receipt-2026-10-31/。
- 本项只修验证可靠性，不扩大VoiceOver/F2/P0/发布证明；固定 **28/37 完成、9/37 未完成**。

## 2026-10-31：正式应用更新Release36

- 3b38f7b候选经typed生成预览/取消及原cipher不变验收后，确认正式35与隔离36未运行，覆盖~/Applications/Keeplune.app。main/Framework hash及严格签名通过，未启动正式应用读取真实库。
- 旧正式35、验证36与构建36仅应用包注销移入废纸篓；合成密码库、密钥、数据容器未清理，身份见current-application-installation.json及release36-identity.json。
- 固定 **28/37 完成、9/37 未完成**；生成器独立AX动作仍属B-06缺口，完整V1/发布未通过。

## 2026-10-31：A-05af生成器typed迁移通过

- Random/phrase独立typed FRB入口复用Core现CSPRNG、固定词表、排除/类别及entropy floor规则，无第二套生成算法；同HostRegistry读前/后session/epoch/revision复核，内部失败值Zeroizing清理。成功传输和Dart不可变String物理擦除仍未审计，不作保证。
- Flutter绑定当前草稿base revision、instance及不可变lifecycle对象；同帧saving→editing回跳也撤销旧结果。去掉identity的反证测试明确失败，恢复后全套通过；反证日志候选文本已脱敏，后续断言使用bool防秘密进入失败日志。预览/复制/使用仅草稿与随机性提示UI不变。
- Swift产品generatePassword及5个已无Dart产品调用的page/tagPage/search/groups/groupPage分支删除，内部C ABI和测试fake保留，不构成产品fallback。Native87、代码生成、默认和all-features严格all-targets Clippy、Flutter全套721/定向30/新增19/analyze、Swift解析与四凭据归档harness通过；Release36最终归档hash与harness匹配，沙箱/签名/部署目标通过。
- 同Framework隔离36实际打开random预览、重新生成、默认六词短语及随机性提示，取消候选与未改编辑器后无需放弃确认；锁定后无生成器。未点击使用/复制候选或提交新凭据，未输出候选/拍候选截图。正常退出后原合成完整cipher相同，UI工具kernel重置。本轮无GUI使用保存、冷重开或VoiceOver证明。
- 另记录真实AX观察：生成器入口在macOS AX中和密码行合为单一按钮，坐标可正常打开；其独立辅助功能动作仍缺证据，归既有B-06继续处理，未据Widget语义勾选整体验收。证据evidence/typed-generator-2026-10-31/。
- 固定 **28/37 完成、9/37 未完成**，A-05其它业务通道及UI/安全/发布关卡继续开放。

## 2026-10-31：正式应用更新Release35

- 3e187c9候选经合成菜单/快捷键与独立四份完整保真验证后，确认正式34和隔离35均未运行，覆盖~/Applications/Keeplune.app。安装前后main/Framework hash与严格签名通过。
- 旧正式34、隔离验证35与构建35仅应用包注销移入废纸篓；合成库、密钥及数据容器均保留。未启动正式应用读取真实库，身份见current-application-installation.json及release35-identity.json。
- 固定 **28/37 完成、9/37 未完成**，完整B-07及V1/发布关卡仍开放。

## 2026-10-31：B-07q单选编辑与回收站快捷键通过

- 对照PRD§11补Return激活单选编辑、⌘⌫移入回收站；原生编辑菜单新增对应入口，仅发布UI资格bool与selectionRequest戳，执行回到同一ActionRegistry并复查当前session/选中代次。Return限列表/Inspector背景焦点，按钮默认激活与输入快捷键保持；Native主窗口key window、modal/sheet/搜索/安全输入/NSTextView及Dart最终门禁共同防落穿。
- 新快捷键只发trash候选。实际回收站关闭时typed settings拒绝并说明，确认前再次核对；并发配置变更由既有Rust Trash原子规则拒绝，不进入永久删除流程。原显式右键策略未改。批选基于可见UUID并撤销旧stamp。
- 新18项及全套701通过后，复核发现selection改变取消时finally复用过严valid会留下editing。新增真实延迟回归先失败后通过；同session独立清理与接受准入分离，最新19定向及analyze通过。701是该窄修之前的全套，不冒称最新全套702。Swift解析、ibtool、最终Release35严格签名/沙箱/部署目标通过。
- 同Framework隔离35实机：Return和原生菜单均进入编辑并可取消；⌘⌫弹可恢复确认、保存一次，⌘Z真实逆向保存。原生搜索输入的Return/⌘⌫不触条目命令，设置前台及锁定后菜单均禁用。另库关闭回收站时明确拒绝，无永久删除弹窗，cipher原样。工具曾残留原生menu tracking，按其Cancel action清理后继续，未据观察状态误判产品丢窗口。
- 官方独立引擎完整Canonical比较forward/undo及各自重存四份，XC全部当前附件字节核对通过，原input/disabled源不变；不放宽normalizer。正常退出隔离进程，未接触真实库。本轮不声称VoiceOver/冷重开/全部凭据故障矩阵。证据entry-selection-commands-2026-10-31/和entry-shortcuts-2026-10-31/。
- 固定 **28/37 完成、9/37 未完成**，B-07集中编排与全部入口复核、其它顶层关卡继续开放。

## 2026-10-31：正式应用更新Release34

- ebcfbfa候选通过合成字段读取实机与密文未改验收。确认正式33及隔离34均未运行后覆盖~/Applications/Keeplune.app；安装前后主程序/Framework hash及严格签名通过，正式应用未启动读取真实库。
- 旧正式33、验证34、构建34仅应用包注销移入废纸篓；合成库、密钥和数据容器保留。身份见current-application-installation.json和release34-identity.json。
- 固定 **28/37 完成、9/37 未完成**，完整V1/发布门槛继续开放。

## 2026-10-31：A-05ae普通字段typed读取通过

- Inspector显式显示/复制、非Protected网址显示与工作区加载直接走query_entry_field，Rust同HostRegistry精确host/session/epoch及前后revision校验。保留空字段名和8KiB值界限，失败内部零化；Swift产品field/copyField删除。openURL内部权威字段读取与最终系统launch校验本轮保留，避免移除既有URL安全门禁，不谎报Swift业务已全清。
- 复制在FRB等待前固定clipboard context+relay revision，同手势/session/选择/所见revision均有效才写；后发复制撤销旧值，booltrue才反馈，复制不延长30秒显示。独立agent只读复核无本切片阻断。
- Native83、全Flutter683、定向39/编辑生命周期230、analyze、真实代码生成、Swift解析及四凭据Release归档harness通过。严格all-targets/all-features Clippy首次暴露5处既有test clone及新增unused import，等价修复后通过；测试定位与analyze unused import失败保留日志。最终Release34的Native归档hash与已验证harness精确相同，签名/沙箱与最低部署目标检查通过。
- Release34同Framework签名隔离副本实际显示/隐藏受保护字段、复制反馈且不显示明文、编辑工作区typed字段加载/取消、lock撤销全部字段动作通过。未输出字段内容、未读取系统剪贴板秘密字节；正常退出后原合成密文hash不变。未执行写操作、冷重开或VoiceOver，不把本证据扩大成完整P0/安全审计。证据evidence/typed-entry-field-2026-10-31/。
- 固定 **28/37 完成、9/37 未完成**；A-05其余库生命周期/备份/另存/恢复与其它顶层关卡继续开放。

## 2026-10-31：正式应用更新Release33

- 9d3ade7候选通过typed历史/附件读实机分页与原密文不变验证；确认正式32和隔离33均未运行后覆盖~/Applications/Keeplune.app。安装前后严格签名、主程序及Framework hash一致；身份见current-application-installation.json。
- 旧正式32、验证33与构建33仅应用包注销移入废纸篓；密码库、密钥、数据容器均保留。未启动正式应用读取真实库。用户先前主密码实际提交的32成功证据保留，33另修复成功后旧Inspector刷新；全凭据失败矩阵仍未关闭。
- 固定 **28/37 完成、9/37 未完成**，完整V1及发布关卡仍开放。

## 2026-10-31：A-05ad typed历史与附件读取切片

- 历史分页、详情、显式单字段读取和附件列表改为typed FRB，删除Swift对应产品分支。Rust绑定session/epoch及所见revision，保留原始历史index；显式字段读取8KiB上限，内部值使用既有零化所有权。空字段名保持既有KDBX兼容性，不扩大NUL/长度界限。
- 历史恢复/删除保存使用固定已接受revision回执，未知接受不重复提交；保存确认丢失提示重试保存。编辑表单附件支持100项后追加，保留草稿。全套测试发现修改主密码成功后旧Inspector revision未更新，现成功后撤销旧投影并刷新，刷新失败明确区分密码已保存。
- Native82、Flutter全套665/analyze、真实FRB代码生成、严格Clippy、Swift解析及四凭据归档harness通过。首次Flutter全套661/1失败保留，产品修复后665通过。Release33签名/沙箱/包身份通过。
- 官方引擎构造并独立重开102历史/103附件合成库；实机历史第二页2项及详情、附件尾页3项及0/3/4字节、编辑表单加载更多的三项视觉确认通过。取消未改表单并正常退出，input与工作库完整密文仍精确相同。AX观察曾未同步新增尾项，截图确认存在；未据观察缓存认定产品故障。本轮没有执行破坏性历史操作、冷重开或VoiceOver，不能由读验收替代。
- 证据evidence/typed-history-reads-2026-10-31/及evidence/typed-history-attachments-2026-10-31/。固定 **28/37 完成、9/37 未完成**；本子项不改变顶层分母，A-05及其它未通过关卡继续开放。

## 2026-10-31：Release32主密码typed实际提交验收通过

- 用户要求重新打开后，以正式32同源隔离副本打开原标记Synthetic Typed Master Password工作库，确认原cipher未改；实际显示两个空输入框后，由用户亲自输入、确认并提交新合成主密码，代理未代输入新凭据。
- 提交后原始密文变化，官方KeePass完整Canonical比较仅允许MasterKeyChanged更新，其余字段/历史/附件/配置全部保持；独立重存再比较与XC当前附件字节通过。新密码两份均可重开，旧密码在同一已验证cipher上明确认证拒绝，probe前后hash不变。原input不变，-h-高风险备份精确匹配操作前完整密文。
- 正常退出、冷启动使用已保存的新密码成功解锁1条条目，无多余恢复提示；查看后密文hash不变。隔离副本正常退出、注销移入废纸篓，正式32二进制及库/密钥/数据容器未动。证据 evidence/typed-master-password-2026-10-31/release32-gui-state.json及release32-gui-independent.log。
- 更新F-03m主密码typed成功路径状态与正式安装receipt，不把成功路径当成完整失败/冲突GUI矩阵；F-03/A-05及完整发布验收仍开放。固定 **28/37 完成、9/37 未完成**。

## 2026-10-31：正式应用更新Release32

- 来源ee0158b候选通过当前/跨周期/锁定/冷重开TOTP实机与标题修改实际typed URI校验；独立完整Canonical/重存/XC字节核对通过。核对正式31未运行、source/helper主程序及Framework身份和严格签名后覆盖~/Applications/Keeplune.app。
- 旧正式31、隔离32、构建32均注销移入废纸篓；合成原始库/只读工作库密文仍与初始hash一致，标题验证副本保留独立产物；库/密钥/数据容器未清理。验证结束已清理UI工具临时比对状态，未记录验证码/URI或读取用户剪贴板物理字节，未启动正式应用读真实库。
- 正式32交付typed TOTP和过期/回退窗口复制保护，App包身份见current-application-installation.json。固定 **28/37 完成、9/37 未完成**；主密码实际提交、其它FRB业务迁移、全部设置/VoiceOver/F2/P0及发布关卡仍开放。

## 2026-10-31：A-05ac类型化TOTP与过期复制保护通过

- URI验证及当前验证码直接typed FRB访问同一Rust HostRegistry，Swift产品两业务case/helper删除；Rust采系统时间并给绝对deadline，Flutter不再用后台延迟的逐秒递减旧状态。Core与Native失败路径零化码；成功托管传输物理清零不作未证明承诺。
- 复制前实时读取且校验所见revision，唯一copyText平台接口带可选通用有效期；Native最终写前拒绝过期/回退窗口并按较短有效期清除。普通剪贴板原TTL不变，验证码显示去除无期限的选区复制旁路。
- Core118/Native78、两种严格Clippy/代码生成/四凭据归档harness、Flutter637及随后53定向/analyze通过；真实私有pasteboard期限/ownership/原TTL/modal-loop测试通过。两轮Native失败为stored URI分类遗漏与非法UUID测试期望，均定位修复并保留记录。
- Release32隔离实际当前与后续周期码均匹配独立公开RFC参考、倒计时合理、复制反馈成功、lock撤销、cold后再次匹配。没有记录验证码/URI或读取用户剪贴板物理字节；原只读合成库密文不变。另一副本仅改标题触发真实typed URI校验，完整官方Canonical/独立重存/XC附件字节通过，原Protected otp与其余数据不变；首次错误目录授权被拒绝，明确选中正确副本后授权成功，无放宽。
- A-05ac勾选；Release32安装/副本清理另记，正式目前31。固定 **28/37 完成、9/37 未完成**，全F2/P0/VoiceOver和发布门槛不据此通过。详见typed-totp-contract.md。

## 2026-10-31：A-05ab新建工作区与保存失败重试验收通过

- 复用正式31同源签名隔离副本，不重新编译产品；仅合成库创建安全笔记（Title/Notes）和3字节附件，不输入/更改任何凭据。首次保存前临时将专用隔离备份目录替换为受控失败标记：明确提示未保存、保留已接受候选，原库完整密文hash不变。
- 恢复目录后仅点“重试保存”，成功自动选中新笔记。官方KeePass完整Canonical确认唯一新增UUID、根组末位、空历史/标签、仅预期字段/附件与严格新时间，旧条目/未知数据/顺序/历史/附件不变；独立重存再比较与XC当前3份附件字节通过。原输入不变，恰一份daily保护点匹配原密文。新备注依原库wire默认Protected，官方重存按其既有标准字段默认转为非Protected；预期构造明确区分，未改Canonical/normalizer。
- 正常退出再冷启动，2条条目与新笔记1附件仍在，查看后密文hash不变；隔离副本正常退出、注销移入废纸篓，正式31、库/密钥/数据容器未动。无真实密码库读取；本轮不是全算法/凭据/F2/P0/VoiceOver矩阵。
- 独立agent逐需求/源码/证据复核无该子项阻断，A-05ab勾选。固定顶层 **28/37 完成、9/37 未完成**；A-05其余业务接口仍缺。证据 evidence/typed-entry-create-2026-10-31/，比较器仅新增内部gui-create-note预期。

## 2026-10-31：正式应用更新Release31

- 来源9bd6318的候选完成真实合成工作区原子编辑/附件与独立附件保存、四份GUI独立完整比较/重存/XC字节及冷启动解锁/3附件保持；空主密码表单仅读取和取消，无新凭据提交。冷复查后密文与最后验证产物一致。
- 核对正式28未运行，严格签名及source/helper Framework/main hash后覆盖~/Applications/Keeplune.app；旧正式28、隔离31与构建31均注销移入废纸篓，29此前已正常退役。仅应用包清理，合成库/密钥/数据容器保留；正式应用未对真实库启动验证。身份见current-application-installation.json及release31-identity.json。
- 已交付主密码typed候选、工作区/独立附件typed路由及Rust暂存/在途预算。A-05ab仍缺新建UI/完整失败矩阵，主密码实际提交未确认；完整设置/VoiceOver/F2/P0与发布关卡仍开放。固定 **28/37 完成、9/37 未完成**。

## 2026-10-31：Flutter typed工作区接线与Release31有限实机通过

- 工作区/新建/独立附件改调用真实typed FRB；打开时固定用户所见Clean revision，新建使用Core返回UUID；接受后清UI token所有权，保存失败仅重试同N，未知接受保留草稿且禁重复变更。删除Swift产品edit/createEntry/addAttachment分支、JSON字段编排及长期明文附件字典；文件读取在后台借Native授权，缓冲defer清零。
- Flutter完整613项通过，其后文案27及最后跨流程41项/analyze通过；删除最后清理实证[1,2,1]失败，恢复后[1,2,2,3,3]，不把定向结果冒称重跑全套。已知候选save回执丢失仍可只save N，未知候选不可重发。
- Release31构建/严格签名/部署版本/fixture扫描通过；隔离真实NSOpenPanel授权、编辑标题+一次附件同草稿保存，以及详情独立附件一次保存均成功，各自2份独立完整Canonical/重存/XC附件字节通过，原input不变。空主密码表单typed状态读取与取消后密文不变；没有输入/提交新凭据，不据此认定主密码完整实机验收。
- 正式仍28；31冷启动、退役隔离应用与正式安装后另记。A-05ab整体验收及A-05/B-07/F-03/全G仍开放，固定 **28/37 完成、9/37 未完成**。证据 evidence/typed-entry-workspace-2026-10-31/。

## 2026-10-31：typed 条目工作区 Rust/平台合同通过（UI 集成中）

- Rust 接管零化附件暂存及精确注册/session/epoch身份，窄C导入/释放不接业务JSON；全局暂存32MiB与在途工作副本独立32MiB许可，撤销后副本清零才归还。编辑/创建/独立附件走同Core原子候选，消费token后只保存accepted N；纯移动保留结构Undo，混合修改仍一次条目历史。
- 最终Native74默认并行、默认及all-features严格Clippy、真实FRB生成通过；修复首轮可见性、FRB编码与Drop冲突及两项lint，失败日志保留。零化守卫位于API入口而非手改生成绑定。
- 官方KeePass源码hash与引擎探测通过；AES-AES/password三场景共六快照完整Canonical/独立重存/再比较及XC当前附件字节通过，不放宽normalizer，原密文不变。此为明确有限矩阵，非完整F2。
- 最终Swift6四凭据严格harness覆盖新stage/幂等单个与全部discard/非法名称及旧恢复保存合同，归档hash5ce53584dae04fdffa194d24a5947f5ca101b151f73dc08068ed29b9a85cdf64。Flutter产品接线及最后跨流程回执回归仍在单独收尾，尚无本切片Release/实机证据；正式28。
- 证据 typed-entry-workspace-contract.md 与 evidence/typed-entry-workspace-2026-10-31/。A-05ab保持开放，固定 **28/37 完成、9/37 未完成**。

## 2026-10-31：新建条目权威 UUID 合同通过

- 新增 VaultDocument 的窄 stage_create_entry 与 Core create_entry_recoverable_revision；adapter 在原有同一次创建/预算/编码中捕获新 UUID，仅在同一次持久恢复候选接受后返回。默认 adapter 明确拒绝，不以分页差集或第二次修改猜身份。创建仍是结构撤销 barrier。
- Core117、KDBX129项通过，新增恢复持久化失败无候选、旧revision拒绝、接受恰+1、锁定撤销及带附件加密重开同UUID/无伪历史；默认与all-features严格Clippy通过。证据 evidence/typed-entry-workspace-2026-10-31/core-kdbx*.log。
- Native暂存/typed workspace与Flutter提交正在接线，此条仅关闭Core合同小步，不宣称产品迁移/独立互操作/实机完成。正式28、已构建候选30；固定 **28/37 完成、9/37 未完成**。

## 2026-10-31：Release30 候选构建通过（未安装）

- 529f1ee 源码加 build30 包含主密码 typed 迁移及旧结构撤销回执清理。构建退出0，Rust release归档缓存命中耗时0.23秒；严格签名、Sandbox配置、macOS12部署版本与指定开发fixture标记扫描通过。ZIP hash与manifest一致，仅保留29/30 ZIP，正式28的已安装应用保留。
- 身份见 evidence/typed-master-password-2026-10-31/release30-identity.json，日志 release30-build.log。未把Native/Widget/构建当成主密码实际提交验收；当前隔离29仍锁定，合成工作库密文与原始一致，新凭据提交未确认。正式应用保持28，下一步以30继续隔离实机验收再更新。
- 固定 **28/37 完成、9/37 未完成**，完整V1及发布门槛未通过。

## 2026-10-31：主密码接受后清理旧结构撤销保存回执

- 当结构撤销实际落盘但 Clean 回执丢失时，UI 曾保留旧 revision；随后主密码成功接受再添加附件，失败重试错误使用旧 revision。主密码候选接受时清理旧结构撤销 pending，仅保留当前凭据保存回执。Rust 已要求 Clean/精确 revision，未削弱业务校验。
- 新增完整交互回归：结构撤销回执丢失→主密码接受/保存→附件接受/保存失败→重试，精确序列应为 [1,2,3,3]。临时去掉修复实证失败为 [1,2,1,1]，恢复后单项及相关39项通过，analyze无问题；日志 evidence/typed-master-password-2026-10-31/flutter-cross-flow-*。
- 当前源码较已构建Release29多此修复，尚未重建/交付；正式28，主密码实机提交待确认。固定 **28/37 完成、9/37 未完成**。

## 2026-10-31：Release ZIP 自动保留两份

- 成功打包并校验 manifest/hash 后，仅保留当前成功包与另一份版本号最新的 Keeplune ZIP；新增 --prune-only，无须编译即可核验清理。拒绝符号链接与错误 manifest，签名/打包失败保留既有包；同 build 可经临时文件原子重打包。
- 10 项临时目录/模拟进程测试通过，实际旧 ZIP 从 3 份减为 2 份，释放 15,265,413 字节；保留正式28和候选29。Rust 缓存、应用包、库及密钥未触碰。证据 evidence/release-artifact-retention-2026-10-31.json。
- 属构建维护，不新增 V1 验收项；固定 **28/37 完成、9/37 未完成**。

## 2026-10-31：主密码修改迁移至类型化 Rust 接口（候选，未交付）

- Flutter 调用类型化状态查询、主密码候选与精确 revision 保存；Rust 同锁校验并强制操作前保护点。删除 CoreBridge 旧 changeCredentials 业务分支及其专用备份编排，保留内部兼容性 harness 的薄 ABI。
- Native 67 项、Flutter 595 项与 analyze、默认/all-features 严格 Clippy、Swift parse、归档资格通过；四种旧凭据迁移共 8 份独立原始/重存比较及既有 AES-AES 16 种转换/48 份快照通过。首次独立验证因中文 HMAC 错误分类失败，限定认证拒绝识别后复验通过，失败日志保留。
- Release29 候选已构建，隔离合成库实际打开修改表单并完成 typed 状态查询；新凭据由用户输入提交的实机验收仍待确认，正式安装保持 Release28。另发现旧结构撤销的保存回执在主密码接受后须清理，修复与回归另记；不据候选关闭 A-05/F-03。
- 证据：evidence/typed-master-password-2026-10-31/。固定 **28/37 完成、9/37 未完成**。

## 2026-10-31：正式应用更新Release28

- 来源d4f0e4d的最终候选通过签名、Native归档资格与开发fixture标记扫描；核对正式27和隔离28均正常退出后覆盖~/Applications/Keeplune.app，主程序/Framework hash与实机候选一致。
- 旧正式27、两份隔离28及构建28均注销移入废纸篓；专用合成APFS卷正常卸载，库/密钥/用户容器未删。合成密文/镜像与失败诊断保留内部target，未读取真实密码库。
- 自动备份位置选择/持久授权、无隐式fallback、显式默认恢复、同目录协调修复与更清楚的备份错误指引已交付。F-03整体及发布关卡仍开放；固定 **28/37完成、9/37未完成**。

## 2026-10-31：F-03w外部自动备份位置切片通过

- 产品内容Flutter、系统选择/书签/目录租约Swift、策略/轮换/校验/恢复Rust；所有产品备份入口使用选中cap，不依外部裸path或PrivateContainer伪授权。取消重新刷新同位置状态，退出先取消picker再flush；外部坏/离线不回退默认。
- 首harness超时定位同目录嵌套协调自等，修每outer独立purpose、仅accessor栈继承，不撤协调/不共用全局purpose；同目录/跨线程互斥/异常清理等严格Swift测试通过。578Flutter/analyze及其后43项提示定向、四凭据ABI/scoped backup/20 scoped restore通过，失败日志保留。
- 实际两合成库/专用APFS卷：冷授权、精确daily点、卸载拒写无fallback、重挂只save重试、外部列表/错误密码/恢复精确prepoint、跨库不互改、显式default恢复、auto-off普通离线保存与高风险强制点全部通过；XC计数/当前附件字节及原密文hash核对。浅深色/键盘实际查看；详见backup-location-acceptance.md。
- 最终候选28已通过，正式仍27，安装另记。F-03仍缺完整设置/当前库与VoiceOver；固定 **28/37完成、9/37未完成**。

## 2026-10-31：D-05验收通过，正式应用更新Release27

- 19场景126份独立KeePass原始/重存完整比较通过；Release27真实移动、标签增量、分组重命名各forward/Undo/Redo共18份完整比较及XC附件字节通过。原生菜单、快捷键、搜索焦点不落入结构Undo、锁定禁用及冷启动无旧撤销记录均实际观察。
- Core116、KDBX128、Native60、Domain5/Host3及Storage同原artifact83、vendor24分批通过；Flutter557/analyze、最终默认/all-features严格Clippy、四凭据ABI及最终归档hash通过。首次Storage偶发Conflict与其它失败记录保留，不宣称首次workspace全过；未放宽比较器。
- 最终来源15d2be9已覆盖~/Applications/Keeplune.app，严格签名/hash一致；旧正式26、两次隔离候选及构建副本均正常退出、注销、移入废纸篓，未动库/密钥/数据容器。独立GUI三场景在菜单名称修复前候选执行；只变receipt分类后已重建并实际复查最终名称/Undo，适用证据边界详见structural-undo-acceptance.md。
- D-05关闭。固定 **28/37完成、9/37未完成**：A-04、A-05、B-06、B-07、F-03、F-04b、G-01、G-02、G-03。V1及全部发布门槛尚未完成。

## 2026-10-31：单条结构操作撤销菜单分类修复

- 实机发现单条移动经Batch包装后显示“撤销批量操作”；adapter仅在恰好一条命令时保留具体kind，真正多操作保持Batch。128项KDBX及严格Clippy通过；最终Release27实际显示“撤销移动条目”且菜单Undo成功。
- 修复前同27候选的移动/标签/分组3类forward/Undo/Redo共18份完整独立比较均通过；只变receipt显示分类，比较语义未改。四凭据ABI与最终归档hash一致。顶层D-05整理验收中，固定27/37完成、10/37未完成。

## 2026-10-31：D-05b typed路由与保存确认切片通过

- Native选择并执行Rust逆向，Flutter单pending revision只重试save，Swift仅转发菜单；输入不能撤销时禁止回落密码库操作。补已保存但刷新失败反馈与3项故障回归，Flutter557/analyze通过。
- 补已Clean真实提交后transport失败的幂等确认，不写盘/不备份/不重复游标，真正Uncertain仍须reconcile；Native60/Core116、严格默认/all-features检查、四凭据原生ABI通过，Release27重建/签名通过。首不合格候选记录保留。
- Storage首次workspace83中1项恢复读取Conflict；同原二进制exact及完整83复测通过，尚无确定根因，不吞掉Conflict或降低见证校验。实机与独立工具集成另记；固定 **27/37完成、10/37未完成**。

## 2026-10-31：D-05a Rust逆向事务切片通过

- Rust核心/适配器及vendor以有界receipt提供结构逆向命令，不保存整库或秘密载荷；每次逆向作为新事务，落盘确认才推进记录。组合计数边界拒绝测试及Core116/KDBX127/vendor24通过，严格默认/all-features Clippy和fmt通过。
- Native/Flutter桥接、独立矩阵与实机属于随后集成验收；顶层D-05仍开放，固定 **27/37完成、10/37未完成**。

## 2026-10-31：D-05逆向事务源码与独立矩阵（未关闭）

- Flutter/Rust/薄Swift菜单已接入持久化结构撤销；19场景126份独立KeePass完整比较及重存通过，Canonical未放宽。Rust296、Flutter554/analyze与vendor23+fallback1已有通过日志。
- 测试修复批量复制恢复位置、UUID别名重复准入；复查发现复合receipt计数可超过Domain上限，正在补接受前拒绝；严格检查另发现默认feature测试调用不可见save_abandon，待修。
- Release实际原生菜单/焦点/逆向保存与正式更新尚缺，不能关D-05。详细范围见structural-undo-acceptance.md。固定 **27/37完成、10/37未完成**。

## 2026-10-31：正式应用更新至Release26

- 正式24与隔离26均已正常退出，精确进程核对无运行后，验证26身份/严格签名及与实机receipt一致的主程序/Framework hash，覆盖~/Applications/Keeplune.app。旧24、隔离26及构建26注销移入废纸篓；失败25此前已退役且从未安装，库/密钥/数据容器保留。
- 交付单历史版本删除、Rust强制保护点以及CustomIconUUID伴随Builtin fallback保真修复，来源7550227，hash见current-application-installation.json。仅合成库实际验证，无真实库读取。GitHub仍private，全部V1/发布门槛尚未完成。C-07已按证据关闭，固定 **27/37完成、10/37未完成**。

## 2026-10-31：C-07条目与历史有限闭环验收通过

- Release26同一冻结来源7550227在两份真正XC创建的合成库执行：手动删除原index0、历史3→2；数量保持-1不限、仅容量改1字节，历史3→0。真实备份目录故障时未删除且原密文不变，恢复后一次确认保存；两次高风险点分别等于操作前完整密文。冷启动分别仍2/0。
- 两份产物均经独立KeePass完整Canonical、独立重存再比较通过（无normalizer放宽），XC核对历史顺序/数量、count=-1/size=1与各3份当前附件原始字节。CustomIconUUID伴随Builtin fallback保持，25失败证据保留。ENTRY有限实机观察默认遮蔽、显式显示/复制反馈、锁定撤销；未读clipboard物理字节，修改草稿取消/失败保留复用适用既有GUI及未改协调器525回归，不冒称本轮均重做。
- 独立agent复核与root逐receipt/截图hash/候选身份检查通过；entry-history-acceptance.md明确旧证据复用与本轮范围。C-07关闭，固定顶层 **27/37完成、10/37未完成**。D-05及全部其余未完项不变，全G/VoiceOver/F2/发布门槛仍开放。当前正式仍24，26安装另记。

## 2026-10-31：CustomIconUUID与Builtin fallback共同保留修复

- vendor为Group/Entry保留可选custom_icon_fallback，parse/serialize同时带回原IconID；历史克隆、icon设置/移除、merge和资源charge同步，不对原先缺省值创造默认值。修复实际XC输入custom分组0→KeePass默认48的有损路径，独立比较器不改。
- 275项workspace Rust、20项既有vendor定向及新增独立fallback矩阵1项（Group/Entry/History×None/0/23）通过，默认/all-features严格Clippy通过；修复后重跑24种历史恢复/反向恢复48快照完整独立比较/重存与XC附件回归通过。Flutter界面源码未变化，525项既有验证保留。
- 准备Release26重做同两项已获准的合成实机验证；旧25失真产物保留且app副本退役，正式24不变。固定 **26/37完成、11/37未完成**。

## 2026-10-31：历史删除实机发现图标回退保真缺陷

- 用户明确批准两份隔离合成库的删除/容量清理验证。Release25真实备份故障返回未删除，原密文不变；恢复目录后删除原index0，历史3→2，一次安全保存并冷启动仍2。高风险快照与操作前完整密文一致。
- 独立KeePass完整比较拒绝产物：Group CustomIconUUID保持，但伴随的Builtin fallback由0变为48；XC导出默认0掩盖此差异。不是比较器误报，vendor将CustomUUID与Builtin fallback压为单一icon导致输出省略IconID。正在修复；不放宽Canonical、不安装失败25。正式仍24，25两份app正常退出注销移入废纸篓，所有合成库与失败产物保留。
- 单历史删除及C-07尚未验收通过，容量清理待修后执行；固定 **26/37完成、11/37未完成**。

## 2026-10-31：单历史版本删除源码闭环

- 按SPEC§5增加手动删除，Flutter明确二次确认后typed DeleteHistory+安全保存；失败冻结原始索引与动作，只重试save。Rust同锁revision准入且始终高风险快照，失败不接受候选；只删除指定历史，不变当前字段/时间，不新增current快照或裁剪其它历史。vendor只回收新孤儿资源，保留共享/其它历史/未知未引用池。
- 275项workspace Rust、20项vendor定向、525项Flutter、默认/all-features Clippy及analyze通过；既有24种历史恢复/反向恢复48份快照的独立比较/重存/XC附件回归通过。首轮测试fixture未先序列化产生类型预期差异，已改真实加密重开基线严格比较；失败断言值不入日志。两次vendor调用不适用于非workspace包，改既有manifest/target入口通过，失败命令保留。
- 当前正式仍24，准备25实机。历史删除、容量独立触发及XC创建输入来源证据尚缺，不能据源码关C-07；固定 **26/37完成、11/37未完成**。详情manual-history-delete.md。

## 2026-10-31：正式应用更新至Release24

- 正式23及隔离24均已正常退出，精确进程核对无运行后，验证Release24身份/严格签名/receipt主程序及Framework一致性，覆盖~/Applications/Keeplune.app。旧23、隔离24、构建目录24副本注销并移入废纸篓；库/密钥/数据容器保留。
- 已交付typed generic mutation及Rust高风险保护，来源ef2a258，安装hash见current-application-installation.json；实际合成metadata保存/标题/冷重开与独立完整比较通过。未打开真实库；批量等其余GUI/故障及全部V1门槛仍开放，固定 **26/37完成、11/37未完成**。

## 2026-10-31：typed元数据修改真实Sandbox与独立比较

- Release24隔离合成库仅改库名，一次确认并授权目录后保存返回列表，原生标题显示Rust权威名称。正常退出、冷启动自动选中相同文件，新凭据既有登录后库名保持；未变更任何凭据。
- 独立KeePass完整Canonical比较、独立重存再比较通过；KeePassXC重开确认历史仍3版、3份当前附件与原input逐字节一致。首次expected漏SettingsChanged导致失败，核对官方DatabaseSettingsForm.OnBtnOK后显式允许Name/NameChanged/SettingsChanged这一领域更改，时间限定GUI窗，Canonical未放宽；失败证据保留。附件辅助器旧默认假定2份不适用于此库，改用原input独立导出3份作精确期望，未忽略差异。
- 见typed-mutations-metadata-interop.md与evidence/typed-mutations-metadata-state.json。仅证明此AES-AES纯密码路径，不替代批量/移动/附件和高风险故障GUI、完整F2及发布关卡。固定顶层 **26/37完成、11/37未完成**。

## 2026-10-31：通用修改及高风险策略迁至Rust源码

- 五个typed修改入口取代Swift通用JSON产品路由，Rust决定备份准入和恢复候选；版本在进入Encoding同锁核对，接受回包同锁捕获，不冒领后续候选。删除Swift风险分类，旧内部CABI兼容harness不再冒称证明typed风险。
- 批量、移动及独立附件添加/删除确认后直接保存，失败只重试save；此前Dirty须先处理。标题保存后从Rust权威名称刷新，书签失败不阻断标题。完整条目/凭据/另存/恢复等旧接口仍缺；safe_save尚未绑定Flutter预期candidate，边界见typed-mutations-contract.md。
- 159项Rust、两配置严格Clippy、511项Flutter、analyze及真实Swift四凭据harness通过；真实FRB生成。Flutter首轮旧行为断言失败后修正，日志保留。当前正式仍Release23，准备24实机；尚不宣称GUI或独立客户端通过。固定顶层 **26/37完成、11/37未完成**。

## 2026-10-30：正式应用更新至Release23

- 正式22与隔离23均正常退出、精确进程确认后，严格验证签名/ID/版本及与验收receipt一致的主程序/App.framework hash，覆盖~/Applications/Keeplune.app。旧22、验证包及构建目录重复app注销并移入废纸篓；库/密钥/数据容器不变，自有备份故障注入目录已恢复。
- Release23实际包含typed Rust普通保存及每日备份，Swift产品save分支删除。来源f184dca与当前hash见current-application-installation.json，GUI隔离副本与正式源仅identifier/signature差异且framework一致另有receipt。仅合成库验收，未打开真实库。
- GitHub origin经gh实时查询isPrivate=true；完成切片分步提交推送。完整Foundation/F2/视觉/VoiceOver/安全性能/发布关卡未据此通过，固定顶层 **26/37完成、11/37未完成**。下一步高风险修改分类、typed mutation、另存为/恢复及剩余产品缺口。

## 2026-10-30：普通安全保存完整迁至Rust（A-05y）

- Flutter七处保存改用同一typed safe_save，无旧通道fallback；删除CoreBridge普通save、SavedPayload与每日保存编排，只保留授权identity和保存后书签更新。Rust决定每日备份/故障阻断/原候选保存及结果，scope ABI2按mask懒借备份目录。
- 审阅修复backup后新candidate可能混入旧save的TOCTOU：同Core锁expected revision→Encoding准入，真实第二次durable mutation回归证明拒绝旧保存、不丢新Dirty，随后可单独保存。149项Rust、471项Flutter、默认/all-features Clippy、analyze和严格Swift实际harness通过；FRB实际生成，首轮编译/CLI参数错误修正且保留日志。
- Release23真实Sandbox off保存不生成备份；on的目录故障阻断原库且保留候选，修复后只save重试，1份快照等于保存前密文，历史4→5无重复。独立KeePass完整语义/历史二进制及重存复核、XC当前附件字节通过；正常退出/冷启动自动重开正确文件，新密码解锁后显示最终条目与5版历史。
- 见typed-safe-save-contract.md和typed-safe-save-gui-evidence.json。此刻正式仍22，23安装另记；未运行完整Foundation，不宣称全F2/算法/凭据/故障或发布放行。高风险修改、另存为、恢复和其他typed接口仍缺，固定顶层 **26/37完成、11/37未完成**。

## 2026-10-30：正式应用更新至Release22

- 原正式21及隔离22均正常退出，精确进程核对后严格验证签名/ID/版本，覆盖~/Applications/Keeplune.app。旧21、验证包及构建目录重复app注销并移入废纸篓；库/密钥/数据容器保留。
- Release22包含仅主密码重设与已验证scope-port ABI1基础，尚不包含工作树中正在验证的typed安全保存ABI2。当前安装hash、构建来源和范围见current-application-installation.json；不能把未构建源码说成已交付。
- 固定顶层 **26/37完成、11/37未完成**。完整设置、保存迁移与发布关卡仍开放。

## 2026-10-30：主密码重设真实GUI与独立客户端补验

- Release22隔离包在合成库显示仅两个主密码输入及明确旧备份凭据说明；用户亲自填写、确认并提交新合成主密码。等待期间发生正常空闲锁定，重新打开表单后完成；agent未输入/提交新凭据。
- 新密码由KeePassXC独立打开，旧密码拒绝；独立KeePass完整Canonical字段/历史/二进制/元数据比较，仅允许原生MasterKeyChanged时钟变化，再独立重存复核通过。历史仍3版，3份当前附件逐字节一致。恰1份高风险快照等于修改前完整密文。实际GUI新密码重新解锁成功，重开空表单并取消后文件不变。
- 证据master-password-gui-evidence.json、evidence/master-password-only-form.png及master-password-independent.log。仅AES-AES纯密码正常路径，Native非法参数拒绝及GUI失败/冲突矩阵未证明，F-03保持开放。固定顶层 **26/37完成、11/37未完成**。

## 2026-10-30：当前库仅主密码重设范围收敛（F-03v）

- 按SPEC明确排除Key File/复合的V1范围，删除当前库修改凭据的模式开关/密钥选择，入口与反馈收敛为修改主密码。Dart仅发最小请求；Native产品路由拒绝额外参数和缺失/非字符串/空密码，内部Native四凭据能力与回归不删。保留确认一次保存、失败仅save重试和锁定清理；普通unlock/create跨平台残留不在本切片清完。
- 32项定向、全445项Flutter及完整analyze通过，700×600/2x文字可滚动至反馈/保存验证；Swift仅语法检查，不当作路由执行证明。GUI新主密码提交和Native非法参数实际拒绝未验，后续Release限定视觉另记。固定顶层 **26/37完成、11/37未完成**。

## 2026-10-30：保存平台能力端口基础（A-05x）

- Rust owned provider/cookie绑定精确writer/token/authority，生命周期与Context关闭/撤销一致；Swift只借同步目录能力，共用原Rust save_scoped事务体。注册预检没有写盘或解密投影，默认产品save不使用新端口。审核修复分配失败retain泄漏、关闭竞争及panic丢失提交不确定结果。
- 最终Native34项/严格Clippy通过；严格Swift合成7种writer注册/撤销/关闭/所有权及四凭据真实Binding恢复保存通过。见platform-save-scope-port.md与evidence/platform-save-port-*。这不是typed产品保存已完成，也不是GUI验收；后续必须接Rust备份scope后才能切换。
- 固定顶层 **26/37完成、11/37未完成**，A-05仍开放。

## 2026-10-30：交接队列与实际Release21状态对齐

- 为初始只读审计增加当前结果表，明确历史一次保存、高风险auto-off保护、Rust每日准入、凭据/回收产品及typed详情已完成的限定切片，避免后续Agent反复实施已修问题。原审计证据保留并注明时点。
- 核对AppDelegate/SettingsWindowHost及Runner已无SwiftUI/SettingsView/SettingsModel内容，修正architecture-boundaries中的过时债务描述；完整设置/辅助功能依然开放。未改变产品代码或验收计数，固定 **26/37完成、11/37未完成**。

## 2026-10-30：正式应用更新至Release21

- 正式20与隔离21均已正常退出，精确进程确认后复制/校验Release21签名、ID和版本，覆盖~/Applications/Keeplune.app。旧20、隔离包和构建目录重复app注销并移入废纸篓；所有合成库/密钥/真实数据容器保持。
- 当前版本包含Rust每日备份准入与历史恢复一次保存。安装hash/source记录见current-application-installation.json；仅合成库验收，未打开真实用户库。完整Foundation/发布验收仍开放，固定顶层 **26/37完成、11/37未完成**。

## 2026-10-30：历史恢复真实Sandbox及独立客户端补验

- Release21唯一隔离包打开独立KeePass生成的AES-AES纯密码合成库，两个历史版本中选最早版本，确认一次并经系统面板授权所在合成目录；自动完成安全保存后关闭对话框。重新浏览恰为3版，无第二次整库保存步骤。正常退出后冷启动、主密码解锁再次确认为3版。
- 独立KeePass按自身RestoreFromBackup构造期望，完整Canonical比较当前/历史字段与二进制及元数据，通过后独立重存再比较；原比较器未增加忽略项。KeePassXC独立重开确认3版并导出3份当前附件逐字节核对；原input密文不变。C#新增direct比较入口仅用于GUI无前置编辑的场景，不修改原4版/5版harness期望。
- 证据history-restore-save-gui-evidence.json及evidence/history-restore-*。中途Mac锁定后用户解锁继续，未绕过系统锁。只验成功/冷重开，GUI失败/冲突及完整HIST矩阵仍未证明；手动历史删除仍缺。固定顶层 **26/37完成、11/37未完成**。

## 2026-10-30：Rust接管每日快照准入（A-05w）

- 删除Swift查询due再决定创建的分支；Rust ensure统一同日复用/创建、高风险新点及进程内目录+库身份索引锁。复用拒绝缺失/空/超大/符号链接点；输出预检前移，时钟回退不会返回被轮换删除的新保护点。跨进程/外部篡改不作保证。
- Native27/Storage83、严格Clippy/fmt通过；private/scoped Swift真实目录验证5份快照字节等于合成原库，源码/签名Release21通过。Rust测试整命令8.97秒、增量Release4.68秒；无baseline对比，不声称固定加速倍数。初次harness忘建0700目录，纠正测试前提后通过，失败日志保留。
- 见rust-backup-admission.md。Swift仍有风险分类和保存/恢复编排，typed写入口未完成，固定顶层 **26/37完成、11/37未完成**。

## 2026-10-30：历史恢复一次安全保存实现（C-07f）

- 修复历史restore只暂存却提前报告完成的问题：复用MutationSaveCoordinator，确认后一次mutation+save，写盘确认才关闭；失败冻结历史选择/分页/刷新，重试不重复恢复或增加历史，关闭保留待保存修改。恢复开始清秘密并撤销在途读取；错误稳定code脱敏，冲突交既有流程，锁定/切库不接受迟到结果。
- 新12项及旧8项定向测试通过，全套442项Flutter通过；定向及完整analyze通过。日志evidence/keeplune-history-restore-*.log与后续原生记录。当前源码GUI/独立客户端尚待验证，不以Widget代替。历史单版本删除尚缺，固定顶层仍 **26/37完成、11/37未完成**。

## 2026-10-30：正式应用更新至Release20

- 已正常退出锁定状态的正式19，精确进程确认正式及隔离副本均退出后，复制并严格验证Release20签名、ID和版本，覆盖~/Applications/Keeplune.app。旧19、隔离验证包与构建目录重复app注销并移入废纸篓；密码库、密钥和数据容器未动。未打开真实库验收。
- 当前安装hash/source revision见current-application-installation.json。该版本包含类型化详情、回收策略及凭据一次保存；完整Foundation、GUI凭据提交和发布关卡不据此通过。固定顶层 **26/37完成、11/37未完成**；下一项优先Rust接管Swift保存/备份业务编排。

## 2026-10-30：凭据修改一次安全保存（F-03u）

- 接受新凭据候选后立即清空密码输入，保存失败只重试写盘，不重复更换密钥；保留提交前校验、取消、冲突及锁定/切库撤销。28项凭据相关Flutter测试通过，合并全套430项及analyze通过。
- AES-AES四种旧/新凭据的16转换48快照，经Native真实目录保存、锁定恢复、独立KeePass全语义/历史附件比较及重存、KeePassXC当前附件字节核对全部通过。默认96场景保留，此次未全跑。
- GUI只检查空表单并取消，未提交新凭据；不把Native矩阵当作真实Sandbox凭据操作验收。证据credentials-aes-transition-acceptance.md及evidence/keeplune-credentials-*.log。固定顶层 **26/37完成、11/37未完成**，Swift业务编排仍需移除。

## 2026-10-30：回收策略产品保存与强制高风险保护点（F-03t）

- 当前库设置增加回收站开关，禁用后不删除已有内容。单条/分组/批量回收及恢复确认后一次安全保存，失败只重试保存；永久删除必须明确确认。Rust保护根组、回收容器和84层祖先，12场景24快照独立客户端完整比较通过。
- 修复每日备份关闭时高风险保护点被一并跳过的问题。Release20隔离Sandbox实际关闭每日备份、修改回收设置；永久删除只验确认后取消且密文不变。无历史版本的合成库提高历史上限，注入备份目录失败阻断写入并显示可操作错误，解除故障后重试只生成一个保护快照，快照精确等于修改前密文，独立完整语义/附件比较通过。没有在GUI执行永久删除或提交新凭据。
- 合并工作树430项Flutter/analyze、KDBX112/Native26、严格Native harness与Release20构建通过；不声称中断的Foundation通过。证据recycle-policy-interop.md、recycle-product-gui-evidence.json。Swift保存业务编排仍待迁移，固定顶层 **26/37完成、11/37未完成**。

## 2026-10-30：类型化详情元信息产品迁移（A-05v）

- 同HostRegistry新增query_entry_detail并真实生成FRB2.13绑定，Inspector/批量标签两处读切换，Swift产品detail路由删除。保留字段保护位/空值、tags/inherited tags、location/icon与revision；不含秘密值。Dart严格绑定请求ID/epoch和窗口操作代次，无旧通道回退。
- 22项适配器及2项新Rust host/lock/shutdown撤销测试通过；合并工作树430项Flutter/analyze、KDBX112/Native26及Release20通过。真实隔离Sandbox选中合成条目显示元信息、图标、网址与继承标签，锁定/解锁后重读通过。源文件全语义比较由同批设置验证另记，未拿旧Foundation冒充当前通过。
- 这只迁移元信息读取；秘密值/解锁/修改/保存/恢复等Swift编排仍是A-05未完成项。用户再次指出Swift保存，已明确承认边界尚未收口，后续优先迁业务编排至Rust，不能只改按钮。证据frb-entry-detail-evidence.json，固定顶层 **26/37完成、11/37未完成**。

## 2026-10-30：稳定版轻量调试配置实际验证

- 新增显式config/cargo-fast-dev.toml，仅减少dev/test调试信息、非工作区依赖debug；固定Rust1.92、断言/overflow/panic/Release/LTO均不变，默认构建不自动启用。
- 已用于本轮KDBX/Native all-features库测试，固定target、Cargo -j4且RUST_TEST_THREADS=1：清理后冷构建报告25.84秒，KDBX112/Native26全部通过，fmt通过（首次发现生成器import排序与固定rustfmt差异，格式化后复核通过）。没有对比baseline或warm小修改测量，不报告加速倍数，源码新功能通过验收单独记录。
- 验证范围见evidence/parallel-2026-10-30/fast-dev-validation.json。固定顶层仍 **26/37完成、11/37未完成**；开发工具改善不增加产品完成项。

## 2026-10-30：并行复核更正两项原有完成判断

- 全部19个P0及28个既有完成勾选重新对照当前源码。确认C-07历史restore只接受候选并返回成功，未完成自动落盘，且无单版本历史手动删除；D-05只有草稿undo/redo，缺SPEC§11持久化结构操作的逆向安全事务。旧有限证据不能支持这两个顶层承诺，现重开C-07、D-05。
- 固定分母仍37，完成数 **28→26**，未完成 **9→11**。这是修正以前把有限切片误算完整的判断，用户已明确告知；不新增需求、不用新子任务粉饰完成率。D-04/C-06各自明确的Batch事务/编辑草稿切片证据保留，其余批量保存与预览缺口归已有开放B-07/G-01/G-02。
- 审计队列及代码证据见next-acceptance-queue.md；旧release-evidence通过判断只凭PASS子串/图片体积，不能证明当前源码完整通过，G项继续开放。实际回收站/凭据/FRB新实现正在统一验收，不提前勾选顶层。

## 2026-10-30：按用户要求清理target构建积累

- 用户明确要求删除target构建产物，并同意先停验证、保留代码/库/密钥/必要证据、后续复用固定构建目录。旧Foundation经精确PID/argv/process-group核对后正常SIGINT，session28399终态exit130；未记通过，也未重启。全部agent无活动验证子进程。
- 已移除10个停用Rust/Swift缓存目录、369个旧隔离Flutter build/.dart_tool/ephemeral目录、46个独立编译二进制及3份旧应用归档；保留源码、验证log/json/截图、库/密钥与ENOSPC测试镜像。实际清理两主要阶段分别记录可用空间变化27.8/85.2GiB，不把磁盘全局变化全部归因于本脚本。当前Data卷可用约246GiB/占用72%，早前为13GiB/99%。详细结果见evidence/parallel-2026-10-30/*cleanup.json。
- 遗留target/enospc-vol明确来自target/enospc-test.dmg，正常卸载、无force，镜像保留。旧验证app无运行实例且未留注册包；~/Applications/Keeplune.app保持正式19，库/密钥/数据容器未动。未使用或提交agent准备的复杂清理工具草稿，该草稿已撤回。AGENTS加入固定目录复用与用完清隔离缓存约定，普通增量不每次全clean。
- 清理前最终Flutter全套417项/analyze、typed详情22项、回收设置20项与回收相关7项通过；必要日志及验证状态已保存到evidence/parallel-2026-10-30与evidence/recycle-product-*.log。新回收产品/Rust深层保护/Native/独立engine扩展与详情FRB产品迁移仍未完成最终Rust/GUI/Release验收，源码修改保留未误报交付。
- 本轮不自动重建刚清理的产物；正式应用仍19。固定顶层 **28/37完成、9/37未完成**，缓存清理不增加产品验收完成数。

## 2026-10-30：并行实施与验证效率整改

- 用户明确授权多agent；分配回收站产品闭环、类型化详情FRB迁移、构建效率三路，root统一Cargo/生成/Release资源队列、集成验证与交付。各路文件所有权隔离，最终不以agent自报代替root验证。
- Foundation保留全部矩阵，加入阶段开始/结束/耗时、失败/超时/中断及唯一原子JSON；不保存env/完整argv/秘密。五份fixture改为一次相同feature构建后同产物执行，减少四次Cargo调度；run_macos显式pub get后--no-pub不重复解析。root重跑8项Python检查、静态编译/差异检查通过。完整新脚本/Release实跑在下一次常规运行验证，不宣称整体加速百分比。
- 实测Data卷99%/剩余约13GiB、debug缓存22GiB。一次rustdoc采样显示proc-macro dylib加载停在dyld mapSegments→fcntl，不是LLVM满载；不由此推断具体安全服务/磁盘原因，不关闭安全保护。旧Foundation控制器暂挂以给一次FRB生成独占空档，真实生成exit0后已恢复同一PID29208/会话28399，无重启；运行中结果不能视为当前冻结源码全量通过。
- Rust社区方案已查官方来源：稳定版减少debug信息可优先试验；并行前端/Cranelift仍有nightly与本项目macOS unwinding兼容限制，未改固定工具链或Release参数。计时和执行约定见build-verification-efficiency.md。固定顶层 **28/37完成、9/37未完成**；本轮效率整改不冒充新的产品验收项。

## 2026-10-30：Flutter设置最小窗口原生视觉补验（F-03r证据补充）

- 从正式19复制唯一ID隔离包，仅欢迎页/应用设置，无密码库打开。实际拖至最小内容520×440（截图整窗520×472），浅色/深色顶部和底部均检查：可滚动访问安全/备份/快速解锁状态，固定反馈区无重叠。Tab从外观→密度→空闲锁定→剪贴板→自动备份→份数移动，焦点有蓝色指示并自动滚入视口。
- ⌘W只关闭设置；重开保持尺寸。正常退出/冷启动再开，最小尺寸和深色保持。6张截图及hash见flutter-settings-window-evidence.json的native_minimum_visual_followup。辅助副本正常退出、精确进程确认不在，注销并移入废纸篓；未改系统外观/旁白及数据容器。
- 这是build19既有UI实测，不是刚提交Core回收站变更的产品验收。实际高对比/系统大文本及完整VoiceOver朗读仍缺，F-03r/F-03不勾选；没有新Release需覆盖。固定顶层 **28/37完成、9/37未完成**。Core完整Foundation仍在session28399运行，结果另记。

## 2026-10-30：回收站原生策略Core修正（F-03s）

- 对照§10/§12发现ensure_bin会将既有disabled静默改回true。现已拒绝这种trash请求，不会自动改成永久删除；单条/分组及批量失败保留原模型，既有回收内容在关闭后仍可恢复。
- Domain VaultMetadataEdit加入可选recycle_bin_enabled；Rust适配器只改原生标记及RecycleBinChanged/SettingsChanged，不新建/删除分组、不移动内容、不修剪历史。None不修改原值。现有Native输入明确传None，没有新增C ABI/用户写入口或Swift业务策略。
- 99项local-write Core测试通过，新增开关往返保留内容/历史/附件/原UUID、disabled单条/分组拒绝与批量无部分结果；既有恢复持久化失败、旧revision及lock/shutdown在途测试扩展覆盖策略字段。首次新测试tag类型写错导致编译失败，修正后全99项通过。fmt/差异检查及Python编译通过。
- KeePassXC独立导入→Rust候选→XC导出全语义和附件比较6/6：原名称/历史4项及回收站开启/关闭2项；保留既有回收组UUID、源密文完全不改。完整Foundation session28399正在运行，未将其记为通过；后续需核验最终退出与日志。证据recycle-policy-core-evidence.json。
- 产品开关/禁用删除说明与明确永久删除流程、类型化写命令、完整GUI/Sandbox仍缺，不据此关闭F-03m。没有新的应用Release，正式19保持不变。固定顶层 **28/37完成、9/37未完成**；本轮只关闭F-03范围的内部Core切片。

## 2026-10-30：覆盖正式预览0.1.0(19)

- 来源eca40c0的Release19已覆盖~/Applications/Keeplune.app。安装前确认正式及隔离进程不在，唯一同父暂存候选与最终包身份、严格深度签名通过；旧18及隔离/build源app注销并移入废纸篓，仅清理应用包，库/密钥/数据容器未动。未启动正式应用读取真实密码库。哈希见current-application-installation.json。
- 包含Flutter应用设置内容迁移和提前初始化辅助功能修复；完整朗读与V1发布仍未通过。旁白已恢复关闭，字幕面板保持测试前开启。固定顶层仍 **28/37完成、9/37未完成**。

## 2026-10-30：应用设置内容迁移至Flutter（F-03r实现，完整验收仍开放）

- 删除AppDelegate的SwiftUI SettingsView/SettingsModel。独立原生NSWindow承载命名入口settingsMain与Flutter共享PreferencesForm；Swift只处理窗口、现有偏好存储接线、系统强调色/生物识别能力与主窗口动作转交。新引擎不初始化FRB或第二个密码库Host。
- 自动保存有忙碌/失败重试、旧snapshot拒绝及退出flush等待；备份动作经现有主窗口ActionRegistry与当前资格，错误和保存重试分开。Flutter全套387项、设置/偏好30项、analyze、严格Swift6偏好smoke与Release19构建/签名/部署目标通过。一次定向测试命令误写文件名导致加载失败，修正路径后30项通过，未修改产品实现绕过失败。
- 实际隔离Sandbox验证深色/紧凑/3份自动保存与冷启动保持、主窗口主题同步、未保存合成草稿跨设置窗口保留，取消草稿后合成KDBX密文hash完全不变；浏览备份返回主窗口、手动备份打开保存面板并取消、锁定后动作禁用均通过。
- 发现懒创建第二引擎错过AppKit辅助功能激活，强制Dart SemanticsHandle不能修复，已删除；改在applicationWillFinishLaunching提前注册引擎并先挂载controller再run，VoiceOver开启时冷启动可见完整设置AX控件，运行中开关亦检查。未使用私有selector/KVC/伪造通知。
- 用户明确授权临时开启旁白与字幕面板；初始旁白关闭、字幕面板原已开启。测试后系统设置及NSWorkspace确认旁白关闭，字幕面板保持开启未改。CUA无法可靠读取VoiceOver字幕/朗读输出，不能以AX树与普通键盘操作冒充完整VoiceOver验收，F-03r仍不勾选；最小窗口完整视觉等亦待验证。证据flutter-settings-window-evidence.json。
- 固定顶层 **28/37完成、9/37未完成**；本轮完成设置内容迁移实现，不声称F-03或V1已通过。正式安装记录单独更新。

## 2026-10-30：覆盖正式预览0.1.0(18)

- 来源aa62f51的Release18已覆盖~/Applications/Keeplune.app，包含当前库设置与已保存恢复记录自动整理。正式进程确认不在，同父唯一暂存候选与最终包身份/严格深度签名均通过；旧17注销移入废纸篓。未启动正式应用读取真实密码库，未更改库/密钥/数据容器。哈希与时间见current-application-installation.json。
- 隔离18已正常退出，最终helper和build源app均确认不运行、注销并移入废纸篓。仅退休应用包，合成证据及隔离容器保留，避免Spotlight/启动台累积验证副本。
- 自动清理/冷启动实机及375项Flutter等证据见saved-recovery-auto-evidence.json。固定顶层 **28/37完成、9/37未完成**；设置内容迁移、回收站配置、完整VoiceOver/F2/发布关卡等仍保持原清单未完成状态。

## 2026-10-30：已保存恢复记录自动整理（B-06at）

- 按用户反馈删除“上次修改已保存/清理恢复记录”的手动维护弹窗，AlreadySaved进入一次解锁；Flutter发起平台文件检查/归档，Native复用Rust判定及原文件/指纹/权限fence，刷新source后继续。没有凭据进入cleanup方法，没有sessionRevoked/reload造成输入/密钥授权丢失。原未保存/冲突选择保留，旧savedOnly/PreparedDiscard哈希分支已删除。
- 操作代次及selection双重校验，防止迟到清理结果把旧密码带入新库；失败保留输入且不解锁。4项新回归替代3项旧手动流程测试，Flutter全套375项/analyze通过，13项saved定向通过。严格Swift6四凭据链路新增AlreadySaved不改KDBX字节、未保存/错误hash拒绝；完整既有Native合同也通过。
- Release18构建、签名及部署目标检查通过。实际隔离Sandbox原有活动记录1条，一次输入/Return直接进入主窗口，记录1→0、加密退休档案保留，密码库字节/hash不变；正常退出/冷启动再一次解锁成功，无重复提示，hash仍不变。截图target/saved-recovery-auto-unlocked.jpg；见saved-recovery-auto-cleanup.md与saved-recovery-auto-evidence.json。
- 本轮无Rust/C ABI改动，未重跑或冒充完整Foundation对新UI的证明；Release覆盖平台接线。实际GUI权限失效/记录竞争、VoiceOver仍缺。最终helper已正常退出，正式18安装与包清理另记。固定顶层 **28/37完成、9/37未完成**；仅关闭B-06at，V1目标保持开放。

## 2026-10-30：正式位置覆盖预览0.1.0(17)

- 已确认正式应用未运行，将来源f963073的Release17经同父唯一暂存候选、身份与严格深度签名检查后覆盖~/Applications/Keeplune.app，注册正式位置；旧16包注销并移入废纸篓。未启动正式应用读取真实用户库，未触碰密码库/密钥/数据容器。二进制哈希见current-application-installation.json。
- 设置验证helper已正常退出；最终helper与build源app均确认进程不在、注销并移入废纸篓。只清理app包，合成文件与隔离容器保留为内部证据。此前已退休的helper旧包亦未重新注册。
- 正式17包含F-03q当前库名称/历史设置和标题同步，保持B-06as稳定尺寸。已保存恢复记录提示尚未修复；该流程另行提交。固定顶层 **28/37完成、9/37未完成**，V1发布关卡仍未通过。

## 2026-10-30：Flutter当前库设置表单与实际保存（F-03q）

- File→当前密码库设置经ActionRegistry打开独立于App Settings的Flutter表单，读取真实会话绑定FRB投影。名称、HistoryMaxItems、HistoryMaxSize保留原值/缺省/不限，字节与KiB/MiB仅精确换算；历史变更需确认不可逆修剪。已有dirty模型先要求保存；只读库仅查看。保存失败保留已接受候选并冻结表单，重试只save；锁定撤销读取/保存并清空控制器。现有凭据界面入口收进库设置，仍是旧暂存流程，尚未改为一次保存；回收站只显示状态，未放配置开关。
- Flutter全套374项通过（新增12项设置交互，含原值大整数、明确确认、撤销确认、取消授权、保存失败不重复mutation、锁定在途清理、已有dirty只查看，以及700×600/深色/2倍文本），analyze通过；后续仅增加Semantics包装后12项再通过。Release17两次成功，最终包签名/部署目标通过。完整Foundation session11337已exit0；开始时工作区测试早于Native元数据增量，后续feature/Clippy/Swift已包含增量，不能视为新UI或所有源码同一冻结快照；本轮UI由Flutter/Release/实际运行覆盖。
- 实际隔离Sandbox应用先检查旧4.0合成库只读设置，再打开KeePassXC生成的4.1合成库，改名称与HistoryMaxItems=0，未确认时拒绝；目录授权后一次保存完成。KeePassXC重开证实历史3→0、当前2条和附件保留，HistoryMaxSize不变；实际高风险快照密文哈希等于修剪前完整KDBX。比较沿用既有normalizer明确排除项，没有忽略未知自定义值。
- 实机发现保存名称后原生标题缓存仍旧，修正为从Rust已接受模型读取、经generation有效发布后更新；最终Release实际再做名称单独保存，标题即时变为预期，既有历史0及字节上限保持。最终源与目标全语义比较、独立附件导出及最初4.0fixture密文未改通过。截图target/vault-settings-ui-saved.jpg，证据vault-settings-ui-evidence.json。
- 新建的helper采用唯一ID/路径；为复验曾正常退出后替换同路径同ID构建，前一包注销移入废纸篓。最终helper已正常退出，包清理/正式安装在交付记录另记。正式应用尚未更新。Cua期间焦点/应用状态变化曾导致输入未提交，激活窗口并按新AX状态后完成；不把这些中间尝试当作保存成功证据。
- VoiceOver、实际最小窗口/深色、高风险备份失败/取消授权的端到端故障、回收站配置、凭据一次保存及SwiftUI App Settings迁移仍缺。已保存恢复记录提示仍需单独修复。本项仅关闭F-03q，固定顶层 **28/37完成、9/37未完成**，F-03保持开放。

## 2026-10-30：用户确认Flutter / Rust / Swift职责边界

- 用户明确确认：Flutter承担全部内容界面/表单/导航/交互；Rust承担密码库业务状态、校验、修改、保存与恢复规则，经类型化接口提供；Swift仅保留必须依赖macOS的窗口与系统能力。AGENTS、SPEC §13.3/13.4、HANDOFF和architecture-boundaries.md已同步，后续Agent须遵循。
- 明确Native Window First不要求SwiftUI内容页面；现有AppDelegate SwiftUI设置与CoreBridge业务编排是迁移债务，不能继续扩展成第二套业务状态/流程。既有NativeMutationRisk策略也须随写入迁移回Rust，权限/事务/备份/epoch与generation撤销不能丢失。不能只换Flutter画面或把Swift整段搬进Dart就称迁移完成。
- 在原A-05/B-07/F-03范围内追踪，新增内部F-03r明确应用设置内容迁移；B-04历史证据仍只证明原生独立窗口与密度行为。固定顶层仍 **28/37完成、9/37未完成**，此文档决策不增加完成数。
- 本次只提交上述边界文档。工作树中的当前库设置表单、标题同步等实现仍在验证收尾，恢复记录自动清理尚未实现；正式安装仍是build16，build17仅供隔离验证。不能把这些进行中的变更当作已经交付。

## 2026-10-30：当前库设置Native暂存与风险门控（F-03p）

- 已合格context的kl_local_mutate增加edit_metadata，带必填revision和原始nullable i64双上限；调用现有Core元数据候选、资源预算和加密恢复链路，没有添加新的写入资格或保存捷径。header记录参数、默认确认值、错误与epoch/generation生命周期。
- CoreBridge与严格Swift harness共用NativeMutationRisk：任何实际历史上限请求（含提高、无限制、零）必须先走高风险快照；仅名称/null不触发该类快照，删除与批量风险分类保留。备份是否能完成仍取决于现有授权/存储，失败继续取消操作。
- 新Rust JSON回归和Native严格Clippy通过。verify_local_product.py严格Swift6及四种凭据链路通过：磁盘恢复后拒绝旧revision/未确认请求且原密文不变，确认名称/零历史变更暂存至revision3，安全保存后普通只读重开验证名称、当前条目与历史total0。共享风险分类8场景通过。首次新测试有unused-result警告，修正；随后已有凭据policy冷启动30s超时，单独重跑0.01s并再次完整脚本通过。未放宽超时。
- 该脚本历史JSON的main_abi字段原误报6，已改为实际harness检查的10；local extension仍1。完整Foundation仍在运行，本轮在其工作区检查后增加Native实现，不能将前半段旧源码结果冒充新代码全覆盖；新增代码由本轮定向Rust/Swift链路覆盖，完整最终结果另记。
- 产品表单、回收站设置、实际高风险备份故障/GUI/Sandbox/VoiceOver仍未完成；未更新正式app。固定顶层 **28/37完成、9/37未完成**，本轮只关闭原F-03范围的内部F-03p切片。见vault-settings-native-write-contract.md。

## 2026-10-30：当前库设置类型化只读桥接（F-03o）

- 同一HostRegistry新增显式host/handle/epoch查询，直接返回Core的revision与原始nullable历史双上限、名称和回收站信息；生成匹配Dart/Rust绑定。未增加C ABI或真实库写入入口。Dart用BigInt保留历史上限，校验完整会话与返回epoch/revision；稳定错误及未知传输异常均脱敏，无旧通道回退。
- 新增2项Rust查询生命周期测试和14项Dart边界/错误测试通过；Flutter全套362项、analyze、Native all-features/all-targets严格Clippy通过。Native all-features全套23项及doc-tests通过；完整Foundation仍在运行，结果另补；不以测试替身当作实际FRB wire或设置GUI验收。
- F-03m仍缺设置写入、高风险备份、回收站行为与完整产品表单/GUI/辅助功能。正式安装仍是稳定窗口build16。固定顶层 **28/37完成、9/37未完成**；F-03o是原任务内部切片，不增加总数。见vault-settings-frb-contract.md。

## 2026-10-30：安装稳定窗口预览0.1.0(16)（G-03a更新）

- 当前正式位置~/Applications/Keeplune.app已更新至0.1.0(16)，来源9804bc9，包含B-06as稳定尺寸策略及此前元数据Core切片；后者尚未接入产品设置界面/写入口。安装前确认正式进程不在，无需强退；同父唯一暂存候选与最终包均检查身份/严格深度签名后注册，旧正式包移入废纸篓。
- 本轮独立验证副本包含一个复用旧fixture容器的几何检查、build16新容器欢迎页检查及为绕过缓存的临时同ID复制；所有副本进程已退出，均注销并移入废纸篓，build源包也已退休。未删除任何库、密钥或数据容器。正式应用未为验收启动真实用户密码库。
- Native/AOT二进制哈希见current-application-installation.json。固定顶层 **28/37完成、9/37未完成**；只更新已有G-03a交付证据，完整V1发布仍未通过。

## 2026-10-30：取消认证小窗与解锁后扩窗（B-06as，产品决策调整）

- 用户再次明确不满“输入密码时一/二栏大小、解锁突然三栏”的突兀变化。此前把它只当作跨帧竞争，保留紧凑→宽窗口的方向不符合最新反馈。本轮按已告知的稳定窗口方案更新SPEC §1.2、页面表、WIN-01与HANDOFF：启动恢复主窗口尺寸，欢迎/认证/锁定/解锁只换内容，不随状态resize，用户手动尺寸保持，认证表单居中限宽。
- NSWindow在挂载Flutter前建立Toolbar和恢复几何，默认内容1120×760，XIB初值同步；有效窄窗不再强制扩至820以上。Toolbar始终保持占位，锁定时禁用命令。删除prepare/present通道、遮罩与frame gate、无用的对应测试；保留之前修好的同步retireToAuthentication、焦点、标题图标移除和图标垂直居中。旧B-05/B-06ao/aq证据明确仅历史，不再作为当前策略验收。
- Flutter348项、启动/Inspector定向15项、analyze、严格Swift边界smoke及Release签名/部署目标通过。相同UI代码的实际窗口截图尺寸：默认认证→解锁→锁定均1120×812；系统缩放后均1920×1050，退出/冷启动仍1920×1050；手动拖至窄窗后均760×750，冷启动仍760×750。确认不再解锁扩回三栏宽度。
- 预览构建号由15升16，便于用户识别本次修复。build16全新容器欢迎页1120×812；其额外选库检查遭Cua旧路径bundle缓存，改用新路径后曾有两个同ID副本。最后按确切PID通过系统活动监视器的普通“退出”结束残留副本，未选择强制退出；两包均注销/移入废纸篓，合成库密文基线不变。后续新helper ID应从一开始用新路径。
- 见stable-window-size-evidence.json。这是窗口尺寸行为与用户调整恢复的切片验收，不等于完整视觉/VoiceOver/多显示器/全屏或所有亚帧性质。固定顶层 **28/37完成、9/37未完成**；只关闭B-06as，B-06保持开放。

## 2026-10-30：当前密码库元数据Core切片（F-03n）

- 按§12补Domain的VaultSettings与epoch/revision投影，保留None和原始历史上限/回收站信息；新库10项/6 MiB默认值不回填旧库。Application/CoreHost通过现有query_document进行会话/模型复核，未依赖任何平台或第三方类型。
- 新增EditMetadata与预期revision，仅在既有合格模型上创建名称/历史双上限私有候选，复用预算、加密恢复、持久化接受及publication撤销。名称长度/控制字符、无效负上限、未确认历史变更均拒绝；确认后在候选中按现有规则修剪各条目最旧历史，名称单独修改不修剪。未向Native MutationInput、C ABI或FRB增加入口，也没有扩大真实库覆盖写入资格。
- 7项新增Core回归覆盖缺省/既有参数、名称/条数/字节/无限制、只读拒写、恢复端口拒绝后原历史/修订保留、旧修订拒绝、锁定/关闭撤销在途结果。完整Foundation最终exit0，包含各Rust特性、strict Clippy、Swift/C ABI及恢复矩阵。首次由新代码collapsible_if拦下，已修正并保留失败日志；没有混入无关警告清理。
- 新增marker限定、固定合成凭据、只create_new输出的内部example及scripts/verify_vault_metadata.py。KeePassXC创建→Rust候选→KeePassXC重开四项（名称/条数/字节/无限制）语义比对通过，原密文逐次不变；比较器沿用已有挥发保留键/Generator/HeaderHash等明确排除，不宣称全部未知格式放行。初次size用例由预期空History残留缩进导致比较失败，修正预期XML空容器文本后通过，未扩大忽略字段范围。
- F-03m仍缺Native/FRB、产品表单、历史修剪高风险备份与回收站配置；现有ensure_bin会重开disabled状态，已记录待修，不能直接接开关。Core in-process恢复端口测试不等于文件系统/Sandbox或完整GUI验收。见current-vault-settings-core.md与vault-settings-core-evidence.json。
- 固定顶层 **28/37完成、9/37未完成**；只关闭F-03n子任务，不把当前库设置整体或F-03标记完成。

## 2026-10-30：安装窗口确认与图标对齐预览，记录后续缺口

- 用户已授权可自行正常关闭正式应用；通过应用正常⌘Q退出并确认正式进程停止，未强退或代选丢弃。以同父唯一暂存候选核验Release身份/严格签名，再替换~/Applications/Keeplune.app并注册。来源1c3f502，含B-06aq/ar；Native/AOT哈希见current-application-installation.json。旧正式包及本轮全部验证/build包仅针对应用包注销、移入废纸篓，未动库/密钥/容器。没有为测试打开真实用户库，正式应用退出只用于已授权更新。
- 此前启动检查发现§12当前库设置仍缺metadata投影/变更和macOS菜单完整入口，未迁就旧非macOS弹出菜单。任务被用户的窗口与图标反馈打断，本轮未写Rust元数据功能；现将该既有需求明确列为F-03m，保持未完成，便于后续Agent继续。它属于F-03原范围，不增加顶层分母。
- 348项Flutter、原生窗口gate严格smoke、analyze/Release及合成实机切片通过，完整逐帧顺滑/VoiceOver/V1发布仍未证明。固定顶层 **28/37完成、9/37未完成**；本次只更新G-03a安装证据。用户提出全面Flutter属于架构讨论，Native Window First及现有规格尚未修改。

## 2026-10-30：Inspector操作图标垂直居中（B-06ar）

- 用户截图中收藏/编辑/更多不对齐可稳定复现：macOS紧凑TextButton与IconButton高度不同，Wrap默认按顶部排列，编辑图标中心高4 logical px。最初普通平台测试未复现，改为macOS variant并通过内部原生输入fixture真实解锁后，两项可写/只读用例均先失败。
- 操作Wrap明确crossAxisAlignment.center，更多动作加稳定Key；测试比较三个图标实际渲染中心（0.5 logical px容差），可写/只读均通过。测试同场验证目标帧回执及首个回执拒绝后的重试，辅助验证B-06aq。8项专项、全套348/analyze/Release及隔离实机截图对齐通过；没有改变只读资格、字段保护或数据库内容。
- 见inspector-action-alignment-evidence.json。固定顶层 **28/37完成、9/37未完成**；只关闭B-06ar，完整逐屏视觉与VoiceOver仍待验收。

## 2026-10-30：目标帧确认与锁定页面竞争（B-06aq）

- 用户明确反馈B-06ao切换体验仍不对。固定SDK的Flutter resize同步会先渲染旧页面的新尺寸，提前调用resize并不能证明视觉原子性。现在Native调整期间放置纯系统底色遮罩，不截取/保留主窗口秘密内容；Flutter目标状态经过后续frame后报告transition ID和实际逻辑viewport，Native gate核对当前ID/目标布局/实际尺寸才撤罩。错误尺寸回执允许后续帧重试；重复和过期回执不能撤掉新遮罩。
- 中间版本实机再次复现锁定回欢迎页：Native resize等待Flutter时，hostState先看见锁定，旧synchronize分支清掉name。新增回归先失败，统一retireToAuthentication后通过；手动锁定、Native事件、已知锁定HostState共用同步撤销与库名保留。真实连接故障仍明确回到重新打开错误路径，不掩盖为普通锁定。Native先通知锁定，再准备几何；在途结果继续受operation保护。
- Swift6 warnings-as-errors的既有window_geometry_smoke现同时验证回执身份、布局、旧尺寸、过程中改尺寸及单次接受，进入已有Foundation hook。Flutter348项/analyze/Release/严格签名/部署目标通过；最终合成Release三轮含快速连按保持认证库名与原生安全输入焦点，无错误欢迎页；ciphertext哈希不变，全部隔离包正常退出后注销并移入废纸篓。
- CUA连续截图的首张解锁观察已有一秒以上延迟，不能用它声称逐帧无跳变；两个Flutter frame回调也不等于GPU呈现遥测。完整视觉/VoiceOver/多屏/全屏仍未验收。见window-frame-acknowledgement-evidence.json，旧window-presentation-evidence.json标记为初步状态观察。用户提出全部Flutter属于待确认架构方向，尚未改变已批准Native Window First基线。
- 固定顶层 **28/37完成、9/37未完成**；只关闭B-06aq子任务，B-06继续开放。

## 2026-10-30：安装本轮UI修复的正式预览（G-03a更新）

- 用户确认已关闭应用，并允许后续自行正常关闭；安装时仍明确检查~/Applications/Keeplune.app进程已停止。Release身份/严格深度签名验证后复制到同父唯一暂存目录，再次验证、将旧包注销移入废纸篓、重命名新正式包并重新注册。
- 当前正式预览来源ee204b4，包含认证失败提示、启动底色/标题图标/窗口切换、网址直显与只读编辑入口修复；版本0.1.0(15)，native与AOT二进制哈希见current-application-installation.json。未为验收打开正式应用或读取真实密码库。全部本轮隔离副本及build应用包用后正常退出/确认进程不在、注销并移入废纸篓，只保留用户Applications中的当前正式包，合成fixture与用户数据容器未动。
- 固定顶层 **28/37完成、9/37未完成**；更新已有G-03a证据，不新增计数、不把本次预览安装视为V1发布完成。

## 2026-10-30：网址直显与编辑入口（B-06ap）

- Inspector对未受保护的标准URL直接读取显示为SelectableText，读取结果受operation/selectionRequest/epoch约束，换条目和锁定时清除，不套用30秒秘密揭示计时器，也不显示无效的“查看/隐藏网址”按钮。导入库明确Protected的URL继续圆点显示，未经用户操作不自动读取；打开/复制沿用独立动作。
- 编辑入口此前被editable=false整个隐藏；现在详情右上角仍显示编辑按钮，只读时禁用并通过Tooltip说明sourceNotice或只读原因。Core写入资格、文件夹授权及不支持格式的只读约束均保留，未将只读库直接转为可写。
- 新增普通URL直显/超过30秒仍显示/锁定清除，以及只读编辑入口禁用回归；原恢复元数据不可用测试改为检查禁用而非隐藏，仍验证不能自动升级为可写。Flutter345项全套通过，最后移除其他平台无效URL眼睛按钮后6项网址专项/analyze/Release通过。
- 实机原合成库点击编辑并仅授权其合成目录，可打开宽工作区；独立KeePassXC写入URL后的合成副本保持只读，其网址无需点击直接显示、编辑为灰色，锁定后网址消失、认证库名/焦点保留。未打开网址或保存库，两个fixture密文哈希与各自基线一致；验证应用全部正常退出、注销并移入废纸篓。
- 见entry-inspector-visibility-evidence.json。固定顶层 **28/37完成、9/37未完成**；只关闭B-06ap，完整视觉/VoiceOver仍开放。

## 2026-10-30：启动底色与原生窗口切换（B-06ao）

- 用户报告启动黑屏、KeePass标题图标、解锁/锁定先显示旧尺寸。NSWindow和FlutterViewController在挂载前显式使用系统windowBackgroundColor；标题不再绑定文件representedURL，库路径仍留在CoreBridge。单纯隐藏documentIconButton不足，实机切换时AppKit重新创建过，已改成移除其生成条件。
- 布局不再由0.5秒timer决定。解锁完成且epoch/operation有效后，先等待Native尺寸准备，再发布Flutter会话；其他变更由interfaceState按Native会话存在性核对。锁定同步撤销Dart内容，不等待展示回执；中间实现曾与hostState同步竞争、错误退回欢迎页，实机发现后修复。
- 最终隔离Release冷启动、三轮解锁→锁定检查通过：标准/紧凑尺寸、认证库名和安全输入焦点保留、标题图标不回弹。Flutter345项、analyze、Release/严格签名/部署目标通过，合成库哈希不变，副本正常退出并注销移入废纸篓。没有高帧率逐帧录屏，不宣称量化证明所有瞬态已消失；完整视觉/VoiceOver/多屏/全屏验收仍开放。
- 见window-presentation-evidence.json。固定顶层 **28/37完成、9/37未完成**；只关闭B-06ao，B-06保持开放。

## 2026-10-30：主密码认证失败提示（B-06an）

- Native错误码5不再显示“密码或密钥文件不正确”，改为无法用该主密码解锁、请核对主密码及库文件，并说明V1不支持密钥文件/复合凭据。认证失败本身不能可靠判断需要哪种凭据，未修改Core兼容性或放开产品写入资格。
- 恢复相关断言同步；Flutter全量345项、analyze和Release通过。隔离Release实际错误合成密码显示新提示，随后键盘重试成功；只用合成密码库。其他恢复说明中的历史文案仍需独立审计。
- 固定顶层 **28/37完成、9/37未完成**；仅新增完成子任务B-06an，不改变总数或关闭B-06。

## 2026-10-30：认证自动聚焦与原生键盘交接（B-06am）

- 默认/开启两种启动的实际焦点回归先失败（另5项通过）；单设autofocus仍失败，固定SDK焦点实现表明父域已有focusedChild会忽略自动请求。认证区域现在按sourceSelection建立独立FocusScope，包含输入与按钮，并开启密码autofocus，不在每次重建中强行requestFocus。
- Widget直接检查实际焦点，用已激活键盘client输入/提交，不通过tester.enterText或手动requestFocus绕过问题；验证Tab离开、Shift-Tab返回。7项启动、343项全套与analyze通过，当前Release构建/部署目标/严格签名通过。
- 实际手动选库及锁定后的AX焦点是安全文本框，无需点击即可输入Return解锁，错误后可键盘重试。另实机复现Tab离开后Shift-Tab失效：旧blur把NSWindow当首响应者；改为只有当前editor确实持有首响应者时交回Flutter contentView，原context/owner撤销保护保留。
- 最终同版本隔离Release冷启动定位后安全文本框已聚焦且直接Return解锁；锁定→Tab→Shift-Tab返回安全文本框→输入Return解锁通过。拟增加的三轮循环未执行，不冒称通过。合成库密文SHA-256不变；隔离正常退出/注销/移入废纸篓，build包此前已注销，再次注销报告-10814后也移入废纸篓。正式包保留供用户查看，仅读可执行hash确认与验证build相同，没有打开真实库验收。
- 安装证据current-application-installation.json，焦点证据authentication-focus-evidence.json。Rust/ABI未变，沿用已通过Foundation；Native焦点交接以实际Release另证。完整VoiceOver/视觉/时序以及错误文案（仍有密钥文件表述）继续未验收。固定顶层 **28/37完成、9/37未完成**；只勾选B-06am。

## 2026-10-30：按用户请求覆盖当前 Applications 应用（G-03a）

- 用户明确要求“下次编译完成，覆盖一下application”。当前Release编译完成后，确认~/Applications/Keeplune.app进程已停止，校验候选身份dev.keeplune.desktop、显示名Keeplune及严格深度签名；先复制到同父目录的独立暂存目录并再次验签，再替换正式包。原包先注销并移入唯一废纸篓位置，注册新正式包；没有强退、读真实库、删库/密钥或修改数据容器。
- 当前正式包0.1.0(15)，含已提交UI/恢复修复及正在收尾的B-06am焦点改动；main binary SHA-256见current-application-installation.json。未为验收启动真实用户会话。用户现在可直接打开当前界面，不能继续沿用“正式应用未随切片更新”的旧接续规则。
- 此次是用户请求的当前Release预览更新；完整V1视觉、VoiceOver、安全及发布关卡仍未通过，不将安装成功当作G-03完成。固定顶层 **28/37完成、9/37未完成**；只勾选G-03a。

## 2026-10-30：活动窗口关闭与草稿确认（B-07p）

- 原File菜单⌘W固定调用vaultWindow.performClose，实机设置在前台时关闭了背后的主窗口。改为复用modal/key/main窗口选择，并按目标是否可关闭进行菜单资格校验，设置关闭不再受主窗口业务忙碌资格错误限制。仍使用AppKit performClose，不直接绕过窗口关闭流程。
- 复验发现主窗口编辑工作区关闭原先仅被editing guard静默拒绝。Native requestClose现在先走现有closeEntryWorkspace确认，再走mayLeave的Rust已暂存修改决策；继续编辑、操作代次变化或仍在保存均拒绝关闭。未修改工作区可以正常关闭，不自动保存或无提示丢弃。
- 三项新增回归修复前全部失败、修复后通过，覆盖继续编辑保留输入/拒绝关闭、明确放弃允许关闭、未修改不弹丢弃；Flutter全套343、analyze及当前Release构建/部署目标/签名通过。原生活动窗口路由由实际Release验证，不以Widget替代。
- 实机：欢迎页上方设置⌘W只关设置；已解锁合成库输入草稿→设置→⌘W回到原草稿，主窗口⌘W弹确认，继续编辑后截图核对同一输入，再次⌘W明确放弃后应用正常退出。合成库密文SHA-256不变，所有本轮隔离/build应用已确认停止、注销并移入废纸篓；正式应用及真实库未触碰。见active-window-close-evidence.json。
- 仅AppDelegate路由与Flutter关闭协调变化，Rust/ABI未改动，沿用已通过Foundation；完整在途保存/各类modal组合与VoiceOver仍属发布验证。固定顶层 **28/37完成、9/37未完成**，只勾选B-07p；B-06am自动聚焦仍未完成。

## 2026-10-30：默认定位最近密码库（B-06al）

- 规格§3.2要求默认尝试上次文件，原Native与Flutter均默认false。改为新安装及缺项旧配置默认true；已保存false继续尊重，restoreNavigation仍默认false。没有持久化凭据、跳过认证或新增入口。
- 先增加默认启动回归：修复前7场景中默认模式失败，其余6通过；修复后启动与设置25项通过，全套Flutter340项和analyze通过。Swift6 warnings-as-errors偏好harness验证缺项迁移true、显式false及true的跨进程保留。编辑器测试fixture显式选择false，防止测试原本的手动打开流程被默认恢复干扰，不修改产品默认值。
- 当前Release构建/签名/部署目标通过；新隔离app身份无旧偏好，首次无recent显示欢迎，选择合成库后正常退出并确认进程停止；再次启动无需打开动作即到同一文件空密码认证页，原生设置选项为开。关闭该选项后结束进程再启动，停在欢迎页。合成库密文不变，隔离/build应用退出、注销并移入废纸篓；正式应用与真实库未触碰。见default-startup-evidence.json。
- 同次检查未通过的其他要求独立跟踪：冷启动后不点击输入框直接输入并Return没有提交，自动聚焦不算通过（B-06am）；设置窗口⌘W实际关闭后面的主窗口，AppDelegate.closeVault硬编码指向vaultWindow（B-07p）。前述默认定位验收不替代它们，也不等于完整§3.2/VoiceOver/Sandbox验收。
- 本次Native/Flutter偏好改动以Swift定向、Flutter全套和实际冷启动验证；Rust/ABI未变化，沿用已终态通过的F-03l Foundation，不重复运行。固定顶层 **28/37完成、9/37未完成**，只勾选B-06al。

## 2026-10-30：锁定页显示真实库名（B-06ak）

- 对照规格§1.1/§3.2，实机锁定后原界面回退文件名，而不是已认证的数据库名称。先新增回归，修复前4项中3失败；手动锁定与Native locked事件现在只保留必要的非持久化显示标签，其余投影和密码仍清空。clearView统一清理标签，切换源或撤销不能沿用旧库名。未认证或库名为空时才使用文件名回退；合法库名以.kdbx结尾不会被错误裁剪。
- 修复后4项定向、337项Flutter全套与analyze通过，当前Release构建/最低部署目标/严格签名通过。隔离实机验证首次认证前文件名回退、认证后⌘L显示真实库名、密码为空且条目内容消失、另选文件后清除旧名称。两份合成库密文SHA-256均不变，隔离与build应用正常退出、注销并移入废纸篓，正式应用未改动。见locked-vault-name-evidence.json；系统锁定事件本轮为Widget验证，没有声称实际锁屏验收。
- 上一轮F-03l Foundation（session50520，target/f03-saved-draft-foundation-final.log）已完整退出0，覆盖当前8d1ec42的Native/Core源码，含两个20场景恢复矩阵与reader/qualified符号隔离。已同步结构化证据；本次只有Flutter显示标签变化，不重复启动Rust全量验证。
- 固定顶层 **28/37完成、9/37未完成**。只关闭B-06ak，完整视觉、VoiceOver及发布门槛仍未通过。

## 2026-10-30：macOS 窗口转换渲染后端稳定性（B-06aj）

- 当前3.47.7隔离Release在恢复成功、文件已回滚后退出；新报告Keeplune-2026-10-30-072020.ips为SIGSEGV，栈顶impeller::Canvas::SetupRenderPass(canvas.cc:1615)，与既有035329报告相同。只记录必要栈信息，不保存用户环境/寄存器或完整报告；不把历史报告误当本轮证据。
- 按Flutter官方macOS部署文档设置FLTEnableImpeller=false，保留原有紧凑/标准尺寸、Toolbar及原生安全输入。当前3.47支持此配置，未来SDK升级须重新验证；这是已验证的渲染后端规避，不宣称修复上游Impeller根因。见renderer-stability.md。
- 当前Release构建、最低macOS12与严格签名检查通过，构建Info.plist确认false；隔离实机10轮锁定/解锁、冷重开以及编辑保存→校验备份→恢复→重新认证通过，未再退出。恢复前后原库密文和标题由KeePassXC独立核对；同次GUI包含正在收尾的F-03l草稿修复，业务修复另行提交。
- 隔离和build应用均已正常退出/确认进程停止，注销并移入废纸篓；仅保留合成fixture与加密恢复档案，未触碰正式应用及真实库。单机10轮不证明所有GPU/多显示器或完整视觉与VoiceOver验收。
- 固定顶层 **28/37完成、9/37未完成**；只勾选B-06aj，B-06和G关卡仍未完成。

## 2026-10-30：已保存恢复草稿随主动回滚精确退役（F-03l）

- 前一轮 F-03k 的 Foundation（session52703，target/f03-restore-foundation-final.log）已完整退出0，结果对应 cfe93be生产源码；该提交已推送私有origin。新草稿回归先在未修改的生产源码复现失败，证明问题不只是界面提示。
- 新增三目录同步借用ABI，恢复前只归档与当前已保存密文精确一致的 AlreadySaved envelope，再清对应Core marker。未知/未保存/冲突记录拒绝，档案保持加密；旧缺少恢复目录的两个ABI保留符号并拒绝执行恢复，Swift正式流程改用完整入口。见 backup-restore-saved-drafts.md。
- Core local-write98项和Native local-product严格Clippy通过；私有目录20场景通过（target/f03-saved-draft-private-final.log），包含归档后写入失败仍可重新授权编辑、恢复目录只读不替换原库、冷启动未保存/冲突草稿原字节保留。
- 授权目录20场景与reader/qualified六符号隔离、Swift6 scope检查通过。当前Release构建/签名通过；第一次实机恢复已精确回滚密文但触发已有Impeller渲染退出，未误记为GUI通过；B-06aj另行切换支持的macOS渲染配置后，冷重开、10轮锁定解锁、再次编辑保存→校验→恢复→重认证通过，无旧草稿提示。KeePassXC独立重开核对原标题，密文等于初始SHA-256，专属合成库两份加密archive均保留、活跃草稿为0。隔离/build应用正常退出、注销并移入废纸篓，正式应用未触碰。
- 当前全量Foundation已完整退出0：session50520，日志target/f03-saved-draft-foundation-final.log；终态已确认，不重复启动。产品Flutter源码未变，沿用F-03k的333项/analyze，Native桥接由当前构建及GUI另证。
- 固定顶层 **28/37完成、9/37未完成**；只勾选F-03l切片，F-03及其他顶层项保持未完成。

## 2026-10-30：备份恢复生命周期修复（F-03k）

- 旧 084072d 的合成回归证实：Core 会话锁定后调用恢复仍替换原文件。新增 Core 独占恢复 ticket，绑定会话、generation、source epoch、authority、revision 与 attempt；KDF/IO 不持 Core 锁，目录发布在 Core→Native 锁序下复核。lock/shutdown/revoke/source refresh 撤销旧 ticket，旧 worker 不得关闭后来打开的会话。
- 私有与新增 scoped restore 共用业务门禁；Swift 外层授权在 Rust 成功后失败保留 COMMIT_UNCERTAIN；Rust 不确定结果与恢复后重开失败关闭旧投影，提示重新打开核对。修复 CoreBridge 在异步任务开始前清空捕获密码 Data 的生命周期错误，当前 Release 实机已完成编辑保存→校验备份→恢复→重开认证，密码框为空；异步密码修复已实际生效，但草稿交互故障使完整恢复闭环仍未通过。
- 份数为 1 时恢复前快照暂时保留所选输入，成功替换后才轮换；失败保持可重试。禁止份数 0 绕过保护快照；索引使用 create_new 唯一临时名，不删除未知旧 .tmp。
- 当前定向证据：Core local-write 96 项、backup-store 17 项通过；私有和授权目录各 14 场景通过，成功和外层撤销后已发布的结果经 KeePassXC 重开；授权目录 harness 为合成 backend，不能替代真实 Sandbox。界面锁定撤销全部备份弹窗、迟到校验不再打开详情、恢复不确定后可重新选择文件；相关 17 项测试通过。analyze 无问题。Flutter 全套333项和 analyze 通过，当前 Release 构建/部署目标/签名检查通过；全量 Foundation 仍运行于 target/f03-restore-foundation-final.log（exec session 52703，后续先查询此进程终态，不重复启动）。
- 新识别的后续验证：已有 AlreadySaved 加密草稿在主动恢复旧版本后，是否重新表现为 Unsaved；当前 Release GUI 已复现恢复后再次提示“发现未保存的修改”；取消并保留加密草稿现场，未选择恢复或丢弃。KeePassXC 独立重开与 SHA-256 证明磁盘已恢复原版本。须加入合成回归再决定精确退役策略，不能默默删除草稿。见 backup-restore-lifecycle-evidence.json。
- 隔离与 build Release 均确认进程已停止、注销注册并移入废纸篓；合成库与恢复草稿现场保留，正式应用及真实库未触碰。
- workspace all-targets/all-features Clippy -D warnings 通过；当前 Foundation 已进入 Swift harness，尚未声称整轮通过。F-03k只关闭上述生命周期修复切片，F-03l草稿故障仍开。
- 固定顶层 **28/37 完成、9/37 未完成**。本次未关闭顶层项。

## 2026-10-30：授权目录备份存储/ABI 基础（F-03j）

- 为外部位置建立真实目录权限边界：BackupWorkspace 私有路径也固定为自有 FD，外部目录借用 Native FD/fence；openat/statat NOFOLLOW/NONBLOCK，发布与清理走 sealed syscall。路径替换不重定向，撤销不继续读写，管道/非目录拒绝。索引发布/同步不确定和发布后撤销保持 COMMIT_UNCERTAIN；已索引旧备份不提前删除。
- 增加 local-product 专属 kl_backup_scope_due/list/create/verify，不改变主 ABI10/local ABI1 布局；header 维护调用/错误/生命周期合同。create 在任何 IO 前要求 >=256 输出容量；所有失败输出清空，verify 认证后仅返回名称/数量。没有原库写入/恢复新入口，也没有将外部目录提升为普通路径权限。
- 最终 14 项存储和 3 项 C ABI 测试通过（target/f03-scoped-backup-{storage,native}-final.log），含发布后撤销不降级的回归；storage/native 两组 all-targets Clippy -D warnings 通过。Swift 6 新 harness 使用正式 withLocalDirectoryScope，fixture 后端仅内部合成目录；创建、列表、校验、跨库/错误密码拒绝、Native 撤销、源密文不变通过。重新构建默认 reader 与 qualified 产品归档，nm 分别证明四个符号缺席/存在（target/f03-scoped-backup-swift-final.log）。
- 私有路径五场景恢复脚本在 FD 重构后再次通过，正常/不同密码的恢复由 KeePassXC 独立重开，错误密码/损坏/只读拒绝且原库不变（target/f03-scoped-backup-private-restore.log）。没有 Flutter/UI 变更，不重复 Flutter/窗口构建；没有安装或交付测试应用。
- 上轮持续运行的 Foundation 原进程现已退出 0（target/f03-navigation-foundation.log）：各 Rust 特性/Clippy、归档符号、Native/Swift 正式与 fixture 合同均完成。运行跨越工作树编辑，完整日志包括前两项 scoped ABI 测试，不冒称不可变单提交；最终第三项和新版 adapter 由上述最终 14/3、严格 Clippy、新归档/Swift 单独覆盖。此前两个 evidence 文件的 pending 状态同步更新；新 verifier 已加入今后的常规 Foundation，旧运行尚不含该新 hook，本次已直接执行 verifier 并通过。既有 dead_code/未使用项及部署目标链接警告仍保留日志，没有把警告清理混入功能提交。
- scoped-backup-contract.md 与 scoped-backup-evidence.json 明确下一步：外部书签、系统选择/取消/失效、scoped 原库 restore 的 Core epoch/publication fencing、实机 Sandbox 和设置入口；当前还不能作为外部自动备份位置已完成或真实用户覆盖写入放行。
- 固定顶层 **28/37 完成、9/37 未完成**；只关闭 F-03 的存储/ABI 子任务，F-03 保持未完成。

## 2026-10-30：自动备份库隔离及份数生效（F-03i）

- 为接入外部备份位置检查现有实现，发现同一私有目录所有库共用 index.json，而 BackupIndex 仅属于一库；文件名只校验语法、不核对当前库；load_index 沿用磁盘旧份数。新增三个回归在修复前均失败（target/f03-backup-isolation-before.log，3 通过/3 失败），不是仅凭静态猜测。
- 改为 index-{vault_id}.json 及独立 .tmp；旧 index.json 只由其所属库导入、原字节不改，其他库创建自己的空索引。新专属索引中出现另一库 ID 视为损坏，拒绝快照且不覆盖。read/size/remove 与上层 verify/restore 都校验规范名称的 vault_id。当前份数重绑定到加载的索引，浏览不删除，下一次成功快照才轮换。
- 修复后九项 backup-store 回归与 all-targets Clippy -D warnings 通过（target/f03-backup-isolation-{after,clippy}.log）；Rust 公共 C ABI 的 due/list/create/跨库 verify 拒绝测试通过（target/f03-backup-isolation-native.log）。C ABI 布局/签名不变，header 行为合同同步更新。
- 新 Swift 6 正式链跨库检查通过：同目录两库分别每日判断/列表/创建，跨库校验名被拒绝，原库正常恢复并保留源文件，两个独立索引各自只含自身记录，KeePassXC 重开成功（target/f03-backup-isolation-swift-{build,run}.log）。既有 restore 脚本的正常/不同密码/错误密码/损坏/只读五场景也通过，两种成功结果均由 KeePassXC 重开（target/f03-backup-isolation-restore.log）；那轮 Swift binary 先于新增断言编译，新增跨库断言由后续单独正常场景运行，不混报覆盖范围。既有 C 对象 macOS 部署目标链接警告仍在。
- 只有 Rust 存储、header 行为合同和内部验证变化，没有 Flutter/UI 或产品可运行应用变化，不重复 Flutter/界面构建。全量 Foundation 沿用上轮同一运行进程，当前已通过多组存储测试/Clippy，仍运行于 target/f03-navigation-foundation.log；尚不声明整轮通过。没有打开真实库、增加写入准入或安装/启动新的 .app；临时合成目录仅由验证工具在自身范围创建/回收。
- 证据 backup-isolation-evidence.json 与 backup-isolation.md。外部备份位置仍需要授权、持久化、冷恢复和失效处理，不能把本次私有存储修复算作外部目录已实现。
- 固定顶层 **28/37 完成、9/37 未完成**。本次关闭 F-03 内已证实的备份可靠性缺口，F-03 保持未完成。

## 2026-10-30：VoiceOver 启动与输出取证复核（未通过验收）

- 通过系统设置开启旁白，并在独立 Quickstart 点击“使用旁白”，真实 CoreServices VoiceOver 进程已运行；不再把旧 Quickstart 阻断当作当前事实。没有新增系统隐私授权，AppleScript 控制始终关闭。
- 当前工具未取得可读字幕窗口或录制朗读，字幕面板原本开启、关闭再开启后也未取得输出。启动、开关或产品 AX 名称不能代替实际朗读证据，因此 VoiceOver、B-06/G-02 仍未通过。具体事实见 voiceover-observation-evidence.json 与 blocked-acceptance.md §2，后续不要重复把“缺新增权限”当作已证实原因。
- 已还原旁白关闭、字幕面板开启和实用工具原页面，正常退出设置/实用工具/隔离产品；本轮再次确认 reader 与隔离产品进程已停止，旧隔离产品注销并移入废纸篓。该探测没有打开密码库；没有新增已完成产品复选框。
- 固定顶层 **28/37 完成、9/37 未完成**，本次仅更正验收环境证据。

## 2026-10-30：可选恢复非敏感导航位置（F-03h）

- 补规格 §12 的设置缺口：Native 独立设置与 Flutter 后备设置增加“恢复上次浏览位置”。旧偏好迁移为关闭；开启后按当前 Native source identity 保存全部/收藏/最近使用或分组 UUID，最多 10 个库；关闭清除所有导航记录。没有保存搜索词、标签文本、条目选择/内容或草稿，也不自动打开文件或跳过认证。
- Native 通道必须匹配当前已解锁 handle/epoch，并再次向 Rust 查询会话状态；锁定、切库后的迟到请求拒绝。Flutter 解锁后先验证当前分组树（含分页），已删除分组回到全部；每个 await 后验证操作代次，迟到恢复不能重新填充已撤销界面。原生 store 严格限制栏目/UUID/源 ID/记录大小，重复位置不重复写偏好；关闭后再次开启不会找回旧位置。
- Swift 6 warnings-as-errors preferences smoke 通过，含旧设置迁移、布尔类型拒绝、分库隔离、非法内容拒绝、10 库保留及清除。新增五个 Widget 场景；首次迟到结果测试误期待认证页，既有 sessionRevoked 实际回欢迎页，修正断言后 329 项 Flutter 全套通过（target/f03-navigation-flutter-final.log），analyze 无问题（target/f03-navigation-analyze.log）。Release 构建/签名/最低部署目标检查通过（target/f03-navigation-release.log）。
- 本轮没有 Rust/C ABI/存储修改，功能适用验证为上述 Swift 偏好 smoke、全套 Flutter、Release 和实机检查。额外启动的 Foundation 全量回归仍在运行（target/f03-navigation-foundation.log），已完成的 workspace 单元测试通过，不能据此声称整轮通过；后续接续检查原进程/日志，不重复启动。
- 同一隔离正常 Release 实机验证设置开关保存和冷启动重开、锁定后认证恢复收藏、退出冷启动后认证恢复收藏、分组恢复，以及关闭/再开启清除旧位置后回到全部；恢复不打开条目详情，搜索为空。截图与 AX 在本轮对话；证据 navigation-restore-evidence.json。多库隔离与容量来自 Swift smoke，不冒称 GUI 多库矩阵或真实 VoiceOver 已通过。
- 合成库密文 SHA-256 与验证前一致，设置还原关闭；隔离 GUI 与本轮 build Release 已确认停止、注销并移入废纸篓。正式应用、真实密码库及数据容器未触碰。
- 固定顶层 **28/37 完成、9/37 未完成**。F-03 的导航缺口已关闭；自动备份位置选择和辅助功能实测仍缺，F-03 不勾选。

## 2026-10-30：原生搜索 AX 名称与输入生命周期（B-06ai）

- B-06ab 的 Flutter 语义合并无法解决实际原生文本框无名称。对照固定 3.47.7 的 FlutterTextInputSemanticsObject 源码和实机 AX，选择公开 NSSearchField 适配而不 patch/swizzle engine。Mac 主搜索复用既有 Native 输入生命周期/同步协议，其他平台保持原 TextField；详细实现与主来源见 native-search-acceptance.md。
- 新 search-input factory/channel 与默认 secure-input 分开，密码仍实际创建 NSSecureTextField。共享既有 command/revision/context 撤销；搜索 Native 与 Dart 都拒绝迟到编辑/导航，锁定清空字段/编辑器并移出公开 AX。禁止搜索历史自动保存；原生 search editor 正确处理菜单全选等，secure editor 的秘密操作限制不变。搜索字号/高度跟随 Flutter text scaler，系统圆角/焦点环可见。
- 首轮实机已显示命名搜索框，⌘F/筛选/清除/全选删除/Down/⌘L 正常；视觉检查补齐系统圆角和焦点环。随后发现异步焦点转交时立即输入可能丢失，改为 Native window/menu 同步聚焦并选中已有查询；最终 Release 重验立即输入保留、再次 ⌘F 替换已有查询、清除、锁定移除搜索 AX、重新认证查询为空，原生安全密码输入与 Return 正常。没有把初次丢字忽略为通过。
- 最终 324 项 Flutter 全套与 analyze 通过（target/b06-search-native-{flutter,analyze}-final.log）；输入生命周期 Swift 6 warnings-as-errors smoke 通过（target/b06-native-input-lifecycle.log），新增搜索迟到编辑/导航拒绝与双倍文字配置回归。最终 Release 构建/签名/最低部署目标检查通过（target/b06-search-native-release-final3.log），实际 AX 搜索文本框 Description=搜索条目、identifier=keeplune-search。证据 native-search-evidence.json，运行截图在本轮对话。
- 没有 Rust/C ABI/保存代码变更，不重复 b399821 的 Foundation 全量；本次对共享 Native 输入实施 Swift 生命周期 smoke、全套 Flutter（含既有安全输入）和实际认证/搜索/锁定检查。此范围不能替代更完整安全审计、VoiceOver 朗读、真实系统文字缩放、深色/高对比/多屏验收。
- 所有构建只在独立合成容器运行，合成库密文 SHA-256 未改；初始/中间/最终隔离 GUI 及本轮 Release build 均正常退出、确认停止、注销并移入 ~/.Trash 的 b06ai 命名应用包。正式应用/真实密码库未触碰。
- 固定顶层 **28/37 完成、9/37 未完成**。本次关闭搜索原生 AX 命名缺口；完整 B-06/G-02 仍未通过。

## 2026-10-30：欢迎页的原生最近密码库入口（B-06ah）

- 实机发现关闭“启动时打开最近库”后，欢迎页没有可访问的最近记录入口；既有 recentMenu 只在主界面布局内。按规格 §1 的紧凑首次欢迎保持创建/打开两个主要按钮，File 菜单补充“打开最近的密码库…”；不向欢迎页叠加第三组按钮。
- Native 菜单与 Flutter 通过 AppCommand.openRecent / ActionRegistry 统一资格和分发。RecentVaultPicker 仅展示已有最近记录元数据，使用现有 open(recentID) 与 Native 书签/selection 校验；没有主密码传递或自动解锁。元数据加载/选择期间使用已有 busy/interfaceState 禁用原生重复打开及其他操作；取消/在途生命周期撤销不打开文件。空列表、读取失败/重试独立呈现，名称可两行并纵向滚动，首项有键盘焦点。
- 新增四项主流程 Widget（欢迎页选择到锁定页、取消、空列表、错误重试），同时覆盖重复 Native 请求只出现一个选择器与 Return 打开；新增 520×652、双倍文字、12 个长名称滚动测试。最终 322 项 Flutter 全套通过（target/b06-recent-menu-flutter-final.log），analyze 无问题（target/b06-recent-menu-analyze-final.log）。首轮错误重试测试误用仅影响 openRecent 的失败开关，未模拟 recentVaults 读取失败；改为独立元数据故障替身后全套重跑通过，旧失败日志保留 target/b06-recent-menu-flutter.log，没有放宽产品断言。
- Release 构建/签名/最低部署目标检查通过（target/b06-recent-menu-release.log）；MainMenu.xib XML 解析通过。没有 Rust、Native 文件授权/保存或主 ABI 修改，不重复 b399821 刚通过的 Foundation 全量；新 Native selector/XIB 与资格以实际 Release 验证。
- 隔离正常 Release 使用原独立合成容器，在设置关闭启动恢复后正常退出/重启，欢迎页仍是两个主要按钮。实际 File 菜单最近入口启用；打开选择器后打开/创建/最近入口均禁用，取消恢复欢迎页；重开后 Return 选择首项进入对应 c62e26dc 合成库的认证页，密码为空，未解锁。库 SHA-256 与此前已验证输出不变。证据 recent-menu-evidence.json，实际截图在本轮对话。测试中只改变独立容器设置，正式应用未触碰。
- 隔离 GUI 与本轮 build Release 已正常退出、确认停止、注销并移入 ~/.Trash 下 b06ah 应用包；合成数据/容器保留。此切片没有完成 VoiceOver、真实放大文字/深色/高对比全屏矩阵或 B-06 总验收。
- 固定顶层 **28/37 完成、9/37 未完成**。本次关闭“欢迎页最近记录不可访问”这个 B-06 子缺口，V1 尚未完成。

## 2026-10-30：发布前中断后主界面明确恢复与保存（A-04q）

- 新 stage4（BeforePublish）真实 SIGKILL 合成案例在未修复 Release 中复现：取消恢复保留原库/事务；选择恢复并系统授权后，还未执行凭据判断即被残留事务阻断，主窗口仅提示“发现未完成的文件操作，请重新打开并恢复”。这是主界面实际失败，不能用此前 helper 主动预清理的通过代替。
- NativeLocalWriteBinding.restore 现在仅在明确恢复和已持有两个有效 scope 时先调用已有 kl_local_file_recover，成功后继续 kl_local_restore 的强制认证。普通打开、恢复对话框取消、无授权路径均不增加后台恢复。C ABI10/FRB2 不变，无新用户数据库写入准入。
- helper 发布前 restore 路径移除手工预清理；实际新 stage4 中断由正式恢复函数处理 namespace，错误凭据仍拒绝、原密文不变，并验证 intent/new 已清理，再记录 namespace_recovered_by_explicit_restore。正确认证恢复草稿/保存、独立 Native 重开/撤销重授/幂等退役与 KeePassXC 重开通过。证据 prepublish-recovery-native-evidence.json，日志 target/a04-prepublish-native-*.log。
- 修复后另造全新 stage4 中断并使用正常隔离 Release：最近记录冷启动，取消后库哈希及目录列表不变；明确恢复+系统目录授权后错误主密码拒绝、原密文不变；重试正确凭据恢复 dirty 视图，保存前原密文仍完全不变。⌘S 保存清除 dirty，KeePassXC 独立核对恢复值；再次冷启动正确识别为 AlreadySaved（不是 Unsaved），经 A-04p 明确清理记录后认证打开，最终密文仍等于此次保存结果。没有冒称首次冷启动完全不出现记录清理提示。证据 prepublish-recovery-gui-evidence.json，运行截图在本轮对话，日志 target/a04-prepublish-{gui,final}-*.log。
- 28 项 Python 回归通过（新增正式恢复阶段顺序及失败状态拒绝；target/a04-prepublish-fix-script-tests.log）。修复前后 Release 构建/签名/部署目标检查通过（target/a04-prepublish-{gui,fix}-release.log）。python3 scripts/verify_foundation.py 全量退出 0（target/a04-prepublish-fix-foundation.log），含各 Rust 特性/Clippy、产品符号排除、正式 Native/Swift 保存恢复和平台合同；既有 fixture dead_code 与默认 Foundation 归档的部署目标链接警告仍在。无 Dart 修改，不重复此前 317 项全套；主窗口以实际取消/认证/恢复/保存验证。
- 旧失败复现应用正常退出、注销并移入废纸篓；最终 GUI、helper、本轮 Release build 均确认停止后注销（helper 已提前注销），移入 ~/.Trash 下 a04q 应用包。合成库/密钥/容器保留，正式应用未触碰。
- 固定顶层 **28/37 完成、9/37 未完成**。该单密码发布前 GUI 恢复缺口已修复；其余阶段/凭据/算法和完整 F2 仍未通过。

## 2026-10-30：主界面已保存恢复记录明确清理与认证（A-04p）

- 发现 recovery=2 在旧 Flutter 解锁流程中没有专门处理。现在单独提示“上次修改已保存”，只提供取消和清理恢复记录；不会冒充未保存修改、恢复或另存。取消无磁盘操作，确认后回到清空主密码的认证页；不自动解锁。
- prepareDiscard 的 savedOnly 模式在 Native 重新检查 AlreadySaved，确认票据携带精确加密草稿观察和库 SHA-256。确认先锁定/撤销会话，再恢复原目录授权；正式 retireSavedRecovery 重新核对库哈希、草稿指纹和 disposition，显式 file_recover 后确认库密文未变、退役准确记录并再次核对。C ABI 未变，主 Native ABI10/FRB2 不变；没有增加用户库写入准入。
- Native/Swift 真实 Sandbox Published SIGKILL 新案例中，错误 expectedHash 被 KL_CONFLICT 拒绝；正确精确观察的事务恢复/草稿退役、幂等重试、密文不重写及 KeePassXC 重开通过，见 saved-recovery-native-evidence.json，target/a04-saved-native-*.log。
- 再造全新 stage5 中断，切换同独立容器的正常 Release UI：最近记录冷启动到认证页，打开已保存确认并取消，外部核对库哈希和事务目录列表不变；再次确认清理后返回认证页且主密码为空，错误密码拒绝、正确密码打开已发布条目；正常退出再冷启动认证，不再重复提示。意图文件已清除、库 SHA-256 从中断后到整个流程结束不变，KeePassXC 独立重开核对已保存值通过。证据 saved-recovery-gui-evidence.json，实际运行截图在本轮对话，日志 target/a04-saved-gui-*.log。
- Flutter analyze 无问题，317 项全套通过（新增取消、清理重载、确认失效三场景；target/a04-saved-recovery-{analyze,flutter}.log）；Release 构建/签名/部署目标检查通过（target/a04-saved-recovery-release.log）；27 项 Python 回归通过（target/a04-saved-recovery-script-tests.log）。python3 scripts/verify_foundation.py 全量退出 0（target/a04-saved-recovery-foundation.log），含各特性 Rust、all-features Clippy、产品符号排除、正式 Native 与 Swift 平台/事务/保存链；既有 fixture dead_code 与默认 Foundation 归档部署目标链接警告未消除，不代表最低系统真机通过。
- 独立 GUI、helper、本轮 Release build 已正常退出/确认停止并注销（helper 在启动 GUI 前已注销），移入 ~/.Trash 下 a04p 应用包；保留合成库/密钥/容器，未触碰正式应用。
- 固定顶层 **28/37 完成、9/37 未完成**。此切片只通过单密码发布后完整 GUI 路径；发布前草稿恢复 GUI、其他凭据/算法与全部 F2 仍未通过。

## 2026-10-30：产品最近打开修复发布后旧文件书签（A-04o）

- 新增 DirectoryWriteBookmark.currentReadSelection，仅在恢复原目录授权并持有实际 lease/FD 时为同名直接普通文件创建只读书签；拒绝空/点/子路径/NUL/过长文件名及符号链接，比较 URL/FD 的 device/inode、创建后再次核对。NativeRecoveryWorkspace.recentReadSelection 优先已有有效只读书签，否则在原目录授权内更新；同一逻辑 sourceID 与 location CAS 必须匹配，不从只读授权构造目录写权限。
- CoreBridge.openRecent 工作队列使用共享恢复函数，publish 仍服从 generation/selection 撤销；只更新应用私有书签记录，不清理磁盘保存事务、不自动解锁。没有新 UI、调试开关或密码保存路径。
- 正式 Native 函数在两个全新 Published 阶段真实 SIGKILL 合成案例中冷恢复成功；最终一轮同时拒绝 ../vault.kdbx 和实际 synthetic-link.kdbx 符号链接，重复 recentReadSelection 书签不变，错误凭据拒绝，当前已保存值认证、AlreadySaved 识别及幂等退役通过，源密文不重写；KeePassXC 独立核对通过。证据 recent-bookmark-native-evidence.json，日志 target/a04-recent-renew-final-*.log。
- 另建全新 stage5 合成案例，只终止而不运行 restore helper；隔离正常 Release 使用该独立验收容器。通过设置开启启动恢复并正常退出，冷启动真实主窗口自动打开此 UUID 合成库到主密码认证页（represented URL 匹配），没有输入密码或自动解锁；库 SHA-256 及待恢复事务文件列表与 SIGKILL 后完全一致，KeePassXC 再次核对已发布值。证据 recent-bookmark-renewal-evidence.json，运行截图在本轮对话；这是最近打开/认证页验收，不是完整显式恢复操作通过。
- Native workspace smoke 增加损坏只读书签/无目录授权时拒绝且记录版本不变、不安全文件名拒绝。27 项 Python 测试通过（target/a04-recent-renew-script-tests.log）；verify_local_product 退出 0（target/a04-recent-renew-local.log）；Release 构建、签名、最低部署目标检查通过（target/a04-recent-renew-release.log）。python3 scripts/verify_foundation.py 全量退出 0（target/a04-recent-renew-foundation.log），含共享 Swift 平台/harness、Native 静态/动态 ABI、保存/恢复、各 Rust 特性与 all-features Clippy；既有 fixture dead_code 和默认 Foundation 归档的部署目标链接警告仍在，不代表最低系统真机通过。
- 所有恢复进程正常结束，刻意终止 helper 已确认消失；独立 GUI、helper 与本轮 build Release 均已停止、注销/确认已注销，并分别移入 ~/.Trash 下 a04o 命名应用包。合成库/密钥/容器保留，正式 ~/Applications/Keeplune.app 未触碰。未修改 Dart，不重复无关 Flutter 全套；共享 Native 以 Foundation 和实际 Release 流程验证。
- 固定顶层仍 **28/37 完成、9/37 未完成**。A-04o 最近打开缺口已修复；完整主 GUI 显式异常恢复、其余凭据/算法及 F2 仍未通过。详见 recent-bookmark-renewal.md。

## 2026-10-30：真实 Sandbox 八保存阶段 SIGKILL 与冷恢复（A-04n）

- 新 verify_mac_save_stage 控制器复用正式 Native/Swift 绑定，专用构建才开启 STORAGE_STAGE_PROBE / acceptance-storage-probe。每轮新 UUID 合成目录、实际 NSOpenPanel 选目录；授权前真实 EPERM，checkpoint 绑定 run/mode/stage/PID。控制器逐字比对 ps 完整 argv 后只对该唯一 helper 发 SIGKILL，确认进程消失并核对发布边界前后的密文哈希。
- 单密码开发 AES KDF KDBX 4.1 的八阶段全部实际终止并冷重启通过：0 半候选写入；1 候选文件/目录同步；2 旧库备份同步；3 意图日志同步；4 发布前；5 发布后/目录同步前；6 发布目录同步后；7 清理同步后。0–4 原密文不变，正式 file_recover 后重新认证恢复草稿并保存，独立 Native host 重开及撤销/重授/幂等草稿退役通过。5–7 新密文保留，错误凭据拒绝，当前值认证成功，恢复观察为 AlreadySaved；lock 后显式幂等退役该草稿，最终密文与终止后逐字哈希一致，没有再保存一次。
- 首次 stage5 冷启动在旧文件书签打开处失败（只有 private_workspace_opened）；原子替换后此前文件书签不可继续当作当前文件能力。本验收改为先恢复原目录授权、正式 namespace recover，再在该目录授权内重建/持久化当前文件读取书签，记录 current_file_bookmark_renewed。新 UUID 重跑 stage5 通过；stage0 也按统一合同重跑。**这没有修复主 Flutter GUI 的 openRecent 旧书签失败路径**；该产品恢复缺口属于 A-04/G-01，不能用本 harness 替代。
- collect-matrix 重验全部八案例及当前输出，KeePassXC 再次独立重开，内存核对恢复值存在/放弃值不存在、独立读取不改密文；8/8，退出 0（target/a04-save-stage-matrix.log）。证据 sandbox-save-stage-evidence.json。阶段日志 target/a04-stage<id>-*.log，最终 0 为 final、5 为 matrix 后缀，失败早期报告保留。无 XML/字段/凭据输出或落盘。
- 27 项 Python 回归通过（target/a04-stage-save-script-tests.log），覆盖错误 checkpoint 不能授权发信号、发布后必须走已保存退役路径、失败清除旧 pass；专用 Swift 6 warnings-as-errors 每阶段实际编译，未启用观察器的既有 harness 也编译通过（target/a04-stage-no-probe-compile.log；既有归档部署目标链接警告仍在）。产品代码和主 ABI 未改，不重复刚通过的 A-04m Foundation 全量。
- 所有恢复进程正常结束，刻意终止进程均已确认退出；注销专用 app 并移入 ~/.Trash/Keeplune-Save-Stage-Harness-a04n.app，合成库/密钥/容器保留，正式应用未触碰。此证据不覆盖其余凭据/算法、物理掉电、主界面或完整 F2 发布放行。
- 固定顶层仍为 **28/37 完成、9/37 未完成**。A-04n 子项完成；A-04 本身仍未通过。下一实际产品缺口是发布中断后旧文件书签失效的冷启动/显式恢复流程。

## 2026-10-30：保存阶段观察器与产品排除验证（A-04m）

- 新增显式 acceptance-storage-probe 特性与独立内部 C ABI1，只观察正式事务既有的八个 checkpoint；主 Native ABI10/FRB2 不变。指定 vault.kdbx、指定阶段、当前 OS 线程每次 arm 最多回调一次，不增加 IO 权限、文件写入路径或产品开关。C header、Swift 6 smoke 与生命周期/错误合同见 storage-stage-probe-contract.md。
- Rust 测试通过真实 AuthorizedFileState 提交覆盖八阶段、单次触发、不同文件过滤、线程隔离与 disarm；Python 23 项回归通过，包含失败清除旧 passed 和产品 feature 泄漏阻断。日志 target/a04-stage-probe-script-tests.log、target/a04-stage-probe-tests-final.log。
- verify_acceptance_probe 实际检查 local-product/copy-product feature 图、正常 copy-product 静态归档符号缺失、专用归档全部三个符号存在，并以 Swift 6 warnings-as-errors 编译/运行参数及生命周期 smoke；证据 storage-stage-probe-evidence.json。失败先将旧证据置 incomplete，独立 target-dir 避免产品/验收归档混用。
- python3 scripts/verify_foundation.py 本轮全量退出 0，含 workspace/各特性 Rust 测试、all-features Clippy、主 ABI 静态/动态 Swift、正式 local-product 与既有事务/保存链验证；日志 target/a04-stage-probe-foundation.log。cargo fmt --all --check、git diff --check 通过。既有 fixture 构建有 checked_tags dead_code 以及默认 Foundation 归档的 macOS 部署目标链接警告；不能据此声称最低系统实机通过，正式产品部署目标已有单独验证入口。
- 本切片没有构建/交付 .app，也未读取真实库或修改正式应用。它只为下一轮真实 Sandbox 保存中途逐阶段 SIGKILL 提供精确断点，不能替代该矩阵、物理掉电或完整 F2 放行。
- 固定顶层仍为 **28/37 完成、9/37 未完成**。本次完成 A-04 的测试基础设施子项，A-04 本身保持未通过。

## 2026-10-30：Sandbox 持久草稿 SIGKILL 四凭据恢复（A-04l）

- 既有正式 Native/Swift harness 增加仅内部可用的持久草稿 checkpoint：edit 接受并确认原密文未改后、任何 lock/shutdown/deinit 之前输出脱敏事件并暂停。新 verify_mac_local_crash 控制器校验 run/mode、负向 Sandbox errno、阶段和 PID，再逐字核对 ps 的完整 argv 后对该唯一合成 helper 发送 SIGKILL；等待 LaunchServices 退出和 PID 消失，验证原密文哈希未改。没有对正式应用或其他进程发信号。
- 四个全新合成场景 password/combo/keyfile-only/empty-combo 均实际经历控制器 SIGKILL；新独立进程授权前 EPERM、恢复书签、拒绝错误凭据、正确认证恢复草稿、保存、另一 Native host 重开、撤销重授及幂等草稿退役通过。KeePassXC 对四输出再次独立重开，核对恢复保存值存在、明确放弃值不持久化，读取不改密文。证据 sandbox-draft-crash-evidence.json。
- 收集器不会用普通 passed/select 完成报告冒充 checkpoint；要求父控制器发送/退出/哈希观察与完整 restore 证据。collect/matrix 先置 incomplete 防止旧 pass 残留，矩阵重验当前文件。21 项 Python 回归通过（target/a04-sandbox-crash-script-tests.log），新增普通退出拒绝、错误 run/mode/PID/权限/阶段拒绝及失败清除旧状态。
- 四模式 Swift 6 warnings-as-errors 编译、实际系统目录授权、控制器终止/恢复/独立收集均通过（target/a04-sandbox-crash-<mode>-*.log）；collect-matrix 退出 0，四组通过（target/a04-sandbox-crash-matrix.log）。产品 Rust/C/Flutter 与写入资格未改，不重复此前未变的 Foundation/Flutter 全量。
- 被测试的第一个进程是刻意 SIGKILL，恢复进程正常结束；确认没有 helper 进程后注销应用并移入废纸篓，合成库/密钥及私有恢复数据保留，正式用户应用未触碰。断点仅在已持久化草稿后，不是临时写/fsync/rename 中途或物理断电。
- 固定顶层 **28/37 完成、9/37 未完成**；A-04 剩余真实 Sandbox 保存中途精确中断矩阵和完整 F2 放行，不再笼统声称没有任何真实崩溃恢复证据。

## 2026-10-30：真实 Sandbox APFS 卷满与恢复（A-04k）

- 新增内部 native_enospc_grant_app / verify_mac_native_enospc，复用正式 Native/Swift 绑定；新建有 marker 的 64 MiB APFS sparse image 和约 16 MiB 附件合成 KDBX。实际目录 FD 的 fstatfs 容量检查先于填充创建，拒绝超过 96 MiB 的卷；填充量上限 128 MiB，主机准备阶段要求余量。仅用户选定的本轮合成目录可进入测试，没有填满系统盘或新增产品写入路径。
- 最终新鲜镜像实际授权前 EPERM，目录内填充直接 ENOSPC（28），正式 Native save 返回 RecoveryRequired（14）；原库字节及 dirty revision 保留。删除本工具 filler、reconcile 后原密文仍不变；同一绑定 save 成功，另一 host/source 重开成功。仅记录填充 errno 和 Native 稳定状态，明确不把前者冒称为保存 syscall errno。
- KeePassXC 独立导出核对最终持久化值，并实际导出附件比对约 16 MiB 的全部字节，独立读取不改密文；候选和 filler 均已清除。最终 collect 退出 0，证据 sandbox-enospc-evidence.json。复验发现 fixture 附件由迭代器选择条目，可能不属于改名条目；最初附件导出失败后，收集器按独立 XML 实际归属定位且拒绝缺失/歧义，随后相同原生结果重新独立校验通过，没有忽略失败或放宽附件字节断言。
- 18 项 Python 回归通过（target/a04-sandbox-enospc-script-tests.log），含填充失败不能代替保存失败、容量/负向权限/状态/完整阶段合同、失败收集清除旧 pass，以及附件归属两种合法 fixture 分布。Swift 6 warnings-as-errors、正式 local-product Release/签名检查通过；最终准备/运行/独立核对/卸载日志在 target/a04-sandbox-enospc-final-*.log（成功独立日志后缀 independent2）。仅内部验收源码变化，不重复未变的产品全量。
- 初次和最终镜像均正常 detach，保留含合成库的 sparseimage；验证 app 已正常退出、确认停止、注销并移入废纸篓，未删除真实密码库/密钥/应用数据或触碰正式应用。限定为单密码开发 AES KDF KDBX 4.1，非全凭据/算法的空间故障或完整 F2 发布通过。
- 固定顶层 **28/37 完成、9/37 未完成**；A-04 剩余真实 Sandbox 崩溃/精确故障及完整 F2 放行，Sandbox ENOSPC 这一缺口已补齐。

## 2026-10-30：正式 Sandbox 四凭据冷恢复矩阵（A-04j）

- 扩展同一正式 Native/Swift 验证工具，prepare 支持 password/combo/keyfile-only/empty-combo，复用现有显式开发 fixture 生成器；XML 密钥文件在所选目录的安全作用域内读取，使用生产 unlockSource/restore/unlock 绑定。nil 密码与 Data() 空密码分别传递，未把测试凭据或低成本 KDF 加入用户应用。
- 四组各自全新 UUID 合成目录和两个独立进程均通过：授权前 EPERM、写草稿锁定后原密文不变、错误凭据拒绝且保留草稿、正确凭据冷恢复保存、独立 Native host 重开、撤销重授、幂等退役与放弃不改原库。仅密钥文件的负例使用错误密钥，其余负例用错误密码与正确 XML 密钥。schema 3 报告绑定 credential_mode/run/phase，旧报告不能混用。
- 新 collect-matrix 只读取带 marker 的本轮 UUID fixture，逐一检查 Native 完整证据、输出哈希，再用 KeePassXC 独立重开四个结果；在内存核对持久化值正确、放弃值未入当前条目，确认独立读取未修改密文，不输出/保存 XML、字段或凭据。矩阵开始即将旧状态置 incomplete，失败不能保留旧 passed；成功证据见 sandbox-credential-matrix-evidence.json。
- 12 项 Python 报告测试通过（target/a04-sandbox-credentials-tests.log），包括模式绑定与失败刷新清除旧通过状态。四模式 Swift 6 warnings-as-errors 编译/签名、实际系统目录授权与冷启动 restore/collect 全部通过（target/a04-sandbox-credentials-<mode>-*.log）；最终 collect-matrix 退出 0，报告四组通过（target/a04-sandbox-credentials-independent.log）。产品 Rust/C/Flutter 未变，不重复此前全量 Foundation/Flutter。
- 所有阶段 app 均正常退出，确认进程停止、注销并移入废纸篓；合成库、测试密钥和私有恢复数据保留，未读取真实库或修改正式应用。当前 Sandbox 矩阵是单一开发 AES KDF 的 KDBX 4.1，不代表全部格式/算法/未知元数据、真实 ENOSPC 或崩溃故障矩阵通过。
- 固定顶层仍 **28/37 完成、9/37 未完成**。A-04 剩余 Sandbox ENOSPC/精确故障与完整 F2 发布放行，四凭据正常/冷恢复这一缺口已补齐。

## 2026-10-30：正式 Native/Swift Sandbox 冷恢复通过（A-04i）

- 复用 local_product_grant_app 的生产 kl_local/NativeReadSourceBinding/NativeLocalWriteBinding/RecoveryWorkspace 路径，修复旧全部标志=passed 的报告，增加实际负向 errno、独立阶段、run/phase/schema 绑定；通过启动 stdout 收集脱敏证据，不从外部读取应用容器。选择阶段不声称冷恢复已完成，restore 必须完整通过全部阶段。
- 首轮正常授权与冷恢复通过后，补充锁定后的原密文不变及错误密码恢复拒绝断言，以全新合成目录重跑最终两阶段。第一进程编辑后锁定并退出，外部 SHA-256 仍等于初始值；第二进程授权前实际 EPERM，恢复书签后错误密码被 KL_AUTHENTICATION_FAILED 拒绝且原库不变，正确凭据恢复并保存、另一 Native host 重开、撤销重授、幂等退役未保存草稿与原文件保持通过。collect 退出 0。
- KeePassXC 在内存独立导出最终文件，核对持久化 Title 是冷恢复保存值，明确放弃的 Title 未出现在当前条目；没有输出或保存 XML/字段值。证据 sandbox-formal-native-evidence.json。范围为单密码合成 KDBX 4.1，未将其当作全部凭据/格式/未知元数据或完整 F2 放行。
- 10 项 Python 报告契约回归通过（target/a04-formal-sandbox-script-tests.log），覆盖完整阶段、旧压缩报告、部分成功、错误原生状态、真实 errno 与错 run/phase 拒绝。Swift 6 warnings-as-errors + 正式 local-product Release 编译/签名检查通过（target/a04-formal-sandbox-final-prepare.log），最终 select/restore/evidence 日志在 target/a04-formal-sandbox-final-*.log。仅内部验收源码/脚本变化，未改产品 Rust/C/Swift 合同，不重复已通过的 F-03f Foundation 或 F-03g Flutter 314 项。
- 两个阶段 app 均正常退出，确认进程停止、注销并移入废纸篓；合成库和私有恢复数据保留，正式应用未触碰。更新 blocked-acceptance/AGENT_HANDOFF，避免后续 Agent 继续沿用“没有真实 Sandbox 授权证据”的旧结论。
- A-04 仍缺 Sandbox ENOSPC/精确故障、其他凭据及完整 F2 发布放行；固定顶层 **28/37 完成、9/37 未完成**。

## 2026-10-30：Sandbox 授权观测纠正与实机通过（A-04h）

- 审查旧 core_save_grant_app.swift 发现 outside_write_denied_before_grant 与其他标志都直接等于整轮 passed；后续失败被误记成授权前可写。改为真实 directProbe errno、可空观测、独立阶段和 invariant 行号，不记录字段/凭据；版本 2 报告绑定 run_id/phase，收集器必须同时验证拒绝码与所有成功阶段，旧报告不能放行。
- 首次内部 app 已显示系统授权面板，随后退出；从外部读取容器报告的 Python 进程阻塞在 open，未将此当作工具失败后盲目重跑。采样确认等待后终止该只读观察进程，改用 open --stdout/--stderr 显式连接脱敏报告到本轮 target/reports，避免依赖额外容器读取权限；书签仍由 app 自身在容器读写。新鲜 run 重新 prepare，选择严格限制为新合成目录。
- 实际选择授权与冷启动 restore 两阶段均 passed：授权前写入实际 EPERM；bookmark scope、提交与备份校验、显式撤销、dirty 保留重授后提交、重开与锁定全部独立记录。collect 退出 0；证据 sandbox-core-grant-evidence.json。KeePassXC CLI 在内存独立导出最终 vault.kdbx 与 .vault.kdbx.bak，两者均可读取；无 XML/凭据落盘或打印。
- check_sandbox_signing.py 旧按字符串存在检查 entitlement、按 Developer ID/profile 推断 enforceable 的逻辑撤销；现在解析 plist 真布尔、检查实际签名，仅输出静态元数据，运行时状态为 not_tested。实际本轮 app 签名有效、app-sandbox=true、ad-hoc、无 profile，不能据此推断完整发布资格。
- 7 项 Python 回归通过（target/a04-observation-tests.log），覆盖旧/部分报告拒绝、真实 errno、run/phase 绑定、布尔 entitlement 解析及无效输入。Swift 6 warnings-as-errors 编译与签名检查通过（target/a04-core-save-observed-prepare.log）；select/restore/collect 记录在 target/a04-core-save-observed-*.log。未修改产品 Rust/C/Flutter，未重复产品全量，上一 F-03f Foundation 与 F-03g Flutter 314 项已通过。
- 内部 app 正常结束、确认进程停止、注销并移入废纸篓，合成库/备份/自身容器保留，正式应用未触碰。历史文档的证书阻断推断明确撤销，而非宣称旧运行实际成功。此证据仅内部 fixture ABI + 单密码 KDBX 4.1，正式 Native 路径 Sandbox/ENOSPC/完整 F2 仍缺；固定顶层 **28/37 完成、9/37 未完成**。

## 2026-10-30：File 菜单备份浏览与统一资格（F-03g）

- 核对规格 §6.3 发现 File 菜单缺“浏览密码库备份”，已有入口仅设置。新增原生菜单 selector，并将原 backupListRequested 直接调用改为 AppCommand.backupList；设置与 File 共用既有浏览/校验/恢复工作流。Native 两个备份菜单项及设置按钮同时检查 canSearch/canUseCommands，SettingsModel 执行前也复核，避免在途操作中隐藏设置后请求被忽略。
- 既有 Widget 备份浏览回归增加重复 native 请求，核对 backupList 只读一次且仅一个对话框。Flutter analyze 无问题、全套 314 项通过（/tmp/keeplune-backup-menu-analyze.log、/tmp/keeplune-backup-menu-tests.log）。仅菜单/动作资格变化，Rust/C/存储未改，不重复 Foundation；上一 F-03f Foundation 全量已通过。
- 隔离 Release 构建/签名/minimum 检查通过（target/f03-backup-menu-build.log）。CUA：欢迎页两备份项禁用；合成库解锁后两项启用；File“浏览密码库备份…”打开现有备份对话框；对话框在途时两项均禁用。关闭后正常退出，确认进程停止、注销并移入废纸篓；未修改/保存 KDBX，正式用户应用未触碰。未将此菜单切片声称为完整备份恢复、VoiceOver 或发布通过。
- 顶层仍 **28/37 完成、9/37 未完成**；F-03 余项继续为非敏感导航恢复、自动备份位置选择及辅助功能验收。

## 2026-10-30：独立手动备份（F-03f）

- 设置与 File 菜单新增规格要求的手动备份入口，共用 AppCommand.manualBackup；只在当前会话有效且无编辑/离开/在途操作时执行。读取实际 dirty 状态，未保存修改先要求保存或放弃；状态读取失败显示错误，不继续。明确成功响应才能提示备份成功，无效响应不清空当前视图。
- Native 复用 NativeSaveAsBinding/Rust SaveAsPlan 的加密候选、受控目录授权、独占创建/验证及不确定结果复核，不调用 finish/openLocation，不覆盖现有文件。创建验证完成后 close/cancel 只释放请求，源会话保留；手动文件不入自动备份索引/轮换。仅增加现有事务的 Native 调用模式，无 C ABI/header 或 Rust 产品实现变更；新增 Rust 测试验证已创建请求释放后源会话可继续分页/准备副本，原请求不能 finish。
- Flutter 六场景覆盖成功、取消、未保存修改、复核、无效响应及状态读取失败。首轮测试失败来自新 mock 回调内 expect 的异步 guard 冲突，改用 expectSync 后通过；未放宽产品预期。最终 analyze 无问题、全套 314 项通过（/tmp/keeplune-manual-backup-analyze-final4.log、/tmp/keeplune-manual-backup-tests-final4.log）。Foundation 全量退出 0（target/f03-manual-backup-foundation.log）。
- Release 构建/签名/minimum 检查通过（target/f03-manual-backup-build.log、target/f03-manual-backup-final-build.log、target/f03-manual-backup-delivery-build.log）。CUA 首版真实从设置创建 f03-manual-backup 合成备份，原库 URL 与两条列表保留、显示备份成功；File 菜单同一入口及取消正常。设置截图完整，自动备份列表仍为空。ActionRegistry 收敛后的最终入口再实测设置→面板→取消；最后仅补充状态读取失败 UI 捕获，由最终 314 项与 delivery 构建覆盖，未重复冒称触发实机传输故障。
- KeePassXC CLI 在内存独立导出源与备份，完整 XML 元素/属性/文本规范化相等，源 SHA-256 与操作前一致；没有落盘/打印解密 XML。哈希/布尔证据见 manual-backup-evidence.json，范围见 manual-backup-acceptance.md。所有验证 app 均正常退出或未启动，确认进程停止、注销后移入废纸篓；源和备份文件保留，正式用户应用未触碰。
- 此切片不替代四凭据全矩阵、真实 Sandbox/ENOSPC 或 VoiceOver。F-03 剩余非敏感导航恢复、自动备份位置选择、辅助功能验收。固定顶层仍 **28/37 完成、9/37 未完成**。

## 2026-10-30：启动恢复最近密码库（F-03e）

- 按规格 §12 在通用设置新增“启动时打开最近的密码库”，明确仍需解锁；默认关闭，旧偏好缺字段迁移为关闭。NativeAppPreferences/Dart transport 同步为 7 字段，严格布尔校验，copyWith 保留新设置；不存凭据或新增文件位置字段。
- 窗口初始化读取既有最近记录和偏好，启用后调用已有 openRecent，保持书签/来源身份检查和恢复状态流程，只到解锁页，不调用 unlock。窗口卸载、operation 改变、用户已打开库或有活动操作时拒绝迟到恢复；缺失记录、设置读取失败保留欢迎页，失效书签沿用可操作错误和手动打开。原生设置增加滚动容器，确保新增通用段不裁掉安全设置。
- 新五场景 Widget 覆盖开启、关闭、空记录、打开失败及偏好迟到于手动打开，并断言未调用 unlock。Native harness 验证旧数据迁移、非法数值冒充布尔拒绝、新开关独立冷进程读取。首轮 Flutter 两项失败源于旧 6 字段期望，已同步合同；定向 17 项及最终全套 308 项通过、analyze 无问题（/tmp/keeplune-startup-restore-targeted.log、/tmp/keeplune-startup-restore-tests-final.log、/tmp/keeplune-startup-restore-analyze-final.log）。Foundation 全量退出 0（target/f03-startup-restore-foundation.log）。
- 隔离 Release 构建/签名/minimum 检查通过（target/f03-startup-restore-build.log）。CUA 实机：通用开关从关闭设为开启，选择合成库但不解锁，退出确认进程停止再启动，截图为对应合成库的空主密码解锁页；设置重开显示开关保持开启。关闭开关、退出再启动恢复欢迎页。没有输入主密码、保存 KDBX 或修改正式应用。原生设置截图内容完整；VoiceOver 朗读/完整焦点链仍未验收。验证 app 正常退出、注销并移入废纸篓，应用数据未删除。
- F-03 原有范围还缺非敏感导航恢复、可选择备份位置、手动备份入口及辅助功能验收；快速解锁差距仍归 F-04b。固定顶层 **28/37 完成、9/37 未完成**，不将本子任务计入总验收完成数。

## 2026-10-30：设置备份浏览窗口交接（F-03d）

- SettingsView 原先直接派发 backupListRequested，设置仍为前台窗口，主窗口内的 Flutter 备份对话框可能被遮住。SettingsModel 现在弱引用其设置窗口，在点击时重新检查 canSearch，隐藏设置、激活对应主窗口后派发同一既有动作；设置窗口保留供 ⌘, 重开，没有修改偏好、备份或读取合同。
- 隔离 Release 构建、签名和 minimum 检查通过（target/f03-backup-focus-build.log）。CUA 合成库：⌘, 打开独立设置；点击“浏览备份…”后当前窗口为合成库，AX 显示“密码库备份 / 还没有自动备份 / 关闭”；关闭后 ⌘, 重开设置正常，原选项不变。没有修改/保存密码库或偏好，正常退出、确认停止、注销并将验证 app 移入废纸篓，正式应用未触碰。
- 本次仅 Swift 窗口交接，不新增与实现镜像的单元测试；实际原生交互验证覆盖行为。未重复无关 Rust/Flutter 全量：上一任务 Flutter 303 项通过，A-05u Foundation 全量通过。未声称 VoiceOver 朗读/完整焦点链已通过。
- 对照规格 §12，纠正 F-03 的笼统说明：通用启动恢复最近库/非敏感导航、可选择备份位置及手动备份入口仍缺；已有备份浏览内含校验/恢复。它们属于既有 F-03 范围，条件性快速解锁另归 F-04b。固定顶层仍 **28/37 完成、9/37 未完成**，没有增加分母。

## 2026-10-30：生成器放大文字换行（B-06ag）

- 对照规格 §8 和项目 UI/UX skill 检查 Popover。生成器已有 Rust 随机性下界提示，未重复新增；新增 360×800、TextScaler 2 回归在旧代码复现 RenderFlex 右侧溢出 9.5 px（/tmp/keeplune-generator-layout-before.log）。长度/单词数量行改为 Wrap，在空间不足时换行，不缩小字体、不裁切选项、不增加按钮。
- 新回归检查随机模式边界、短语模式无异常、生成仅预览、明确使用才调用草稿回调并关闭 Popover。Flutter analyze 无问题，全套 303 项通过（/tmp/keeplune-generator-wrap-analyze.log、/tmp/keeplune-generator-wrap-tests.log）。仅 Flutter 布局变化，Rust/C/Swift 合同未改，不重复 Foundation；上一任务 A-05u Foundation 全量通过。
- 隔离 Release 构建/签名/minimum 检查通过（target/b06-generator-wrap-build.log）。CUA 在合成库新建草稿中检查实际随机密码 Popover 截图，长度、字符类型、排除、操作按钮可见；短语模式显示单词数量与 6 个单词，Escape 关闭后取消草稿，未生成或保存实际密码。正常退出、注销并移入废纸篓，正式用户应用未触碰。
- 两倍文字与紧凑空间由 Widget 回归验证，实际 macOS 仅普通字号；未声称实机放大文字、深色/高对比或 VoiceOver 完整通过。固定进度仍为 **28/37 完成、9/37 未完成**，B-06 总关保持开放。

## 2026-10-30：类型化分组树分页（A-05u）

- query_group_page 通过同一个 HostRegistry/CoreHost.groups 读取固定最多 100 项，显式 host/session/epoch/offset；完整投影 id/parent/name/path/tags/depth/has_children/entries/recycle_bin/recycled，响应包含 epoch/revision/offset/total。固定 FRB 2.13.0 重新生成全部绑定，协议保持 2，C ABI/header 不变。
- Flutter readGroupPage 拒绝无效分页及 epoch/offset 不匹配，稳定错误与传输失败均无旧通道回退。loadGroups 使用当前类型化会话，展示边界转现有元数据 Map；operation/groupRequest 同时阻止过期成功与错误发布，并增加卸载入口检查。分组写入、详情/字段和本地状态尚未迁移，A-05 保持开放。
- Rust 新测试核对分页路由与全部投影字段，以及 lock/shutdown 在途读取撤销。Foundation 全量退出 0（target/a05-group-frb-foundation.log）；Flutter analyze 无问题、全套 302 项通过（/tmp/keeplune-group-frb-analyze-final.log、/tmp/keeplune-group-frb-tests-final.log），新增四项覆盖精确会话/offset、锁定与传输错误、旧 epoch 拒绝；测试适配器仅在 test 目录使用合成 MethodChannel fixture。生成日志 /tmp/keeplune-group-frb-codegen.log。
- 隔离 Release 构建/签名/minimum 检查通过（target/a05-group-frb-build.log）。CUA 打开 b07-runtime-check 合成库：分组树有根与子分组，子分组查询 0 条，根分组查询恢复 2 条；未修改或保存。正常退出、确认进程停止、注销后移入废纸篓；正式应用未触碰。未声称大规模分组 GUI 分页、完整视觉或 VoiceOver 验收通过。
- 顶层仍为 **28/37 完成、9/37 未完成**；此子任务不改变分母或剩余数。

## 2026-10-30：删除旧 FRB 读取入口（A-05t）

- 删除 host_state JSON、host_state_any、host_state_any_typed、entry_page All 包装和 HostRegistry.first；仅保留显式 host 的类型化 HostState 与统一 query_entry_page。Dart 旧快照模型/解析器和测试 mock 冗余入口同步删除，精确 handle/epoch/unlocked 匹配保留，并增加跨会话组合拒绝断言。
- FRB 协议版本 1→2，启动门控同步要求 2；固定 2.13.0 生成器重新生成绑定。Native C ABI 仍为 10，header、kl_host_state/kl_entry_page 及 Swift 生命周期合同不变。
- Flutter analyze 无问题，全套 298 项通过（/tmp/keeplune-host-api-clean-analyze.log、/tmp/keeplune-host-api-clean-tests.log）；最终生成器完成（/tmp/keeplune-host-api-clean-codegen-final.log）。Foundation 全量退出 0（target/a05-host-api-clean-foundation.log），包含 workspace/all-features clippy、Native 产品特性和 Swift harness。隔离 Release 构建、签名及最低系统检查通过（target/a05-host-api-clean-build.log）。
- CUA 实际启动通过版本门控，打开 b07-runtime-check 合成库并解锁，显示两条列表；未执行修改或保存。隔离应用正常退出，确认进程停止后注销并移入废纸篓；未接触正式用户应用。此证据不代表完整视觉、VoiceOver 或 A-05 全部迁移通过。
- 固定顶层进度仍为 **28/37 完成、9/37 未完成**。本次是 A-05 的子任务，分母与剩余数不变。

## 2026-10-30：Sidebar 过滤视图高亮互斥（B-06af）

- A-05r 实机截图发现最近使用与全部条目同时高亮；全部条目的 selected 条件只排除了分组和收藏，遗漏 recentOnly/tagFilter。补齐两项排除，不改变查询语义或增加按钮。
- 新 Widget 回归从全部条目依次进入最近、收藏、标签再返回全部，核对四入口各自选中/未选中状态。修改前在最近页面的全部条目 selected=true 处失败（/tmp/keeplune-sidebar-exclusive-before.log），修复后通过。
- 静态分析无问题、Flutter 全套 **298 项通过**（/tmp/keeplune-sidebar-exclusive-analyze.log、/tmp/keeplune-sidebar-exclusive-tests.log）。本次只改 UI 选中条件，沿用前一任务已通过的 Foundation 全量，不重复无关 Rust 检查；未新增修复后的 Native 截图或 VoiceOver 证据，不宣称 B-06 完整视觉通过。
- 固定顶层 **28/37 完成、9/37 未完成**；A-05 与 B-06 总关继续开放。

## 2026-10-30：统一类型化条目查询（A-05r）

- query_entry_page/BridgeEntryQuery 统一 All/Search/Group/Tag，显式 host/session/epoch/offset；读取既有 CoreHost，返回稳定错误和带 revision 的分页。CoreHost.page_by_tag 在同一次 query_document 中捕获 revision 并校验分页/标签边界，旧 entries_by_tag tuple 包装保留。FRB 2.13.0 固定工具链已重新生成 Rust/Dart/io/web 绑定，无 C ABI/header 布局变更。
- Flutter readEntryPage 接受当前 typed BridgeUnlockState；普通列表及收藏/最近的库内扫描全部经此接口，移除对应旧 page/search/groupPage/tagPage MethodChannel 读取。原全局搜索优先级、直接分组/标签继承及本地收藏/最近语义保持；发布仍检查 operation/searchRequest/epoch。新增入口 mounted 检查，避免退休的翻页回调读取已销毁 provider；新回归先失败后通过（/tmp/keeplune-query-dispose-before.log）。
- Rust 默认特性 7 项通过，覆盖四种查询×lock/shutdown 在途撤销、kind/value/offset 路由及请求边界；随后补充的 tag limit 边界由当前 Foundation 全量覆盖。最终 Flutter analyze 无问题、297 项通过（/tmp/keeplune-typed-queries-analyze-final2.log、/tmp/keeplune-typed-queries-tests-final2.log）。首轮合成适配器误把所有 kind 发到 page，导致既有搜索/分组/标签回归失败，已纠正测试适配器分发，未更改预期功能断言。
- 隔离 Release 构建/签名/minimum 检查通过（target/a05-typed-queries-build.log），CUA 实机：全部两条、搜索一条、空子分组零条、根分组两条、second-only 标签一条、收藏和最近扫描各一条。收藏只改隔离应用本地状态；未修改 KDBX，原与保存合成库哈希不变。隔离 app 正常退出、确认进程停止后注销并移入废纸篓，正式应用未触碰。实际运行版本先于随后入口 mounted 防御检查，该检查由最终 Widget 回归覆盖，不冒称实机触发了卸载竞态。
- Foundation 首轮全量退出 0（target/a05-typed-queries-foundation.log）；提交审查发现既有未提交 copy 补丁依赖与 owner 移除竞态，已改为 HostRegistry.with_current 原子登记，独立 registry 3 项通过。修复后的 Foundation 全量复验也退出 0（target/a05-typed-queries-foundation-final.log），包含 workspace/all-features clippy、Native 产品特性和 Swift copy/事务/生命周期 harness；前置修复已独立提交 eb23ef0。A-05r 据此勾选。发现最近使用时“全部条目”也高亮，属既有 Sidebar selected 条件遗漏，后由 B-06af 独立修复，不能把本轮查询实测当作完整视觉通过。
- 随后基于最终卸载防御检查与 eb23ef0 owner 修复再次构建 Release，签名/minimum 检查通过（target/a05-query-final-build.log），核对 Main/查询适配器/生成 API 与构建源完全一致；最终包未启动，确认无进程后注销并移入废纸篓。
- 分组树、详情/字段等读取、写命令与旧 API 清理仍缺，A-05 保持开放；固定顶层 **28/37 完成、9/37 未完成**。

## 2026-10-30：copy owner 原子登记前置修复（A-05s）

- 提交审查发现工作树先前保留了 copy.rs 未提交补丁：HEAD 仍调用已不再存在的 hosts().lock()，该补丁用 get 修复编译但释放了 owner 表锁，可能在 owner remove/清理后再次插入 copy 候选。审查后替换为 HostRegistry.with_current：在同一 registry 锁内核对 Arc 身份并完成 COPIES 注册；remove/drain 只能在登记结束后继续。所有 I/O/作用域回调在锁外完成，锁内仅做既有 host 生命周期/预算检查与登记。
- 新增 registry 并发移除等待、错误身份、已移除 owner 测试，共三项通过（target/host-registration-tests.log）；Native local-product/copy-product、workspace all-features clippy -D warnings 及 Swift copy/事务/生命周期 harness 随 Foundation 全量复验退出 0（target/a05-typed-queries-foundation-final.log）。该全量基于当前工作树，含随后单独提交的类型化查询迁移；本前置改动仅使用既有 CoreHost/registry 类型，不依赖新查询 API。
- 修复沿用原 C ABI 的 owner/句柄/撤销合同，未修改 header、错误码或布局，未增加真实库覆盖路径。HostRegistry 源头“尚未接入”旧注释同步为当前 Native/FRB 共享状态。此项是审查后独立完成的前置修复，不将未提交补丁默默算进查询功能。
- A-05 整体仍未验收；固定顶层 **28/37 完成、9/37 未完成**。

## 2026-10-30：默认列表移除 FRB 异常回退（A-05q）

- 默认全库、无筛选分页必须走会话绑定的 entryPage；传输异常或无效类型化投影不再进入旧 MethodChannel page，显示可操作错误。强类型 BridgeReadError 仍映射原用户提示；会话/请求/epoch 检查保留。失败时统一清空 entries、total、offset、批选集合与锚点，避免空列表仍显示旧总数或旧批选。
- 测试专用 SyntheticRustApi 直接返回 BridgeEntryPage/BridgeEntrySummary，旧 page 消息仅作为合成 fixture 数据源；默认分页 Widget 回归不再依赖生产 fallback。新增传输/锁定两项回归，从 101 条列表及单项批选状态触发下一页故障，要求只读取一次、明确提示、总数为零且无旧批选/翻页。传输回归在旧 HEAD 失败，观察到第二次读取（/tmp/keeplune-page-no-fallback-before.log），修复后通过。
- 最终静态分析无问题、Flutter 全套 **296 项通过**（/tmp/keeplune-page-no-fallback-analyze-final.log、/tmp/keeplune-page-no-fallback-tests-final.log）。Release 构建、strict/deep 签名与 macOS 12.0 minimum 检查通过（target/a05-page-no-fallback-build.log）。CUA 实际通过启动门控解锁既有 b07-runtime-check 合成库，默认列表显示两条并正常打开目标详情，⌘L 回解锁页，随后正常退出。默认分页已无生产异常回退，正常实机读取依赖真实 FRB；真实传输故障本轮未注入，错误证据来自上述回归。
- 隔离应用确认停进程后注销并移入废纸篓，原/保存合成库哈希均不变，正式应用未触碰。frb-gap 及顶层 A-05 文案同步：剩余是旧 JSON API、尚未迁移的搜索/分组/标签/收藏最近扫描与写命令，不把显式遗留路径含混称为默认分页异常回退。
- A-05 和完整跨客户端/安全/视觉验收仍开放；**28/37 完成、9/37 未完成**。

## 2026-10-30：FRB 启动失败不再静默降级（A-05p）

- main 启动 BridgeBootstrap：必须完成 RustLib.init（包含生成绑定匹配检查）及 FRB 协议版本 1 校验，才能挂载 KeepluneApp/密码库操作界面。初始化失败会 dispose FRB 初始化状态后重新抛出，由门控展示“暂时无法打开 Keeplune”及重试说明，不暴露 ABI、内部异常或调试入口；重试重新执行初始化。FRB 协议 1 与 Native C ABI 版本是不同合同，未修改 C ABI/header。
- 等待期间只显示启动进度，失败时业务界面保持未挂载；失败标题采用当前深浅色主题并使用 liveRegion。四项 Widget 测试覆盖成功前不构建业务子树、失败无内部异常且重试可恢复、卸载后忽略迟到失败、深色错误标题颜色。测试使用注入的合成初始化 Future，不打包测试入口；没有增加产品故障开关。
- 最终静态分析无问题、Flutter 全套 **294 项通过**（/tmp/keeplune-bootstrap-analyze-final.log、/tmp/keeplune-bootstrap-tests-final.log）。隔离 Release 构建、strict/deep 签名及 macOS 12.0 minimum 校验通过（target/a05-bootstrap-build.log）。CUA 实际启动后正常通过门控进入紧凑欢迎页，截图与 AX 均仅有新建/打开两项密码库入口，随后正常退出；未打开任何密码库。确认进程停止后注销并移入废纸篓，正式应用未触碰。
- 真实初始化失败/重试没有做运行时故障注入，故障展示/重试证据来自上述 Widget 测试；不冒称真实 VoiceOver 或完整启动故障矩阵通过。旧 JSON API、其他查询异常回退和业务命令迁移仍缺，A-05 保持开放；**28/37 完成、9/37 未完成**。

## 2026-10-30：HostState 同步移除异常回退（A-05o）

- synchronize 只调用 hostStateTyped(hostHandle)，类型化失败不再读 MethodChannel snapshot。invalidHandle/locked/staleEpoch 显示锁定提示，其他类型化/传输错误显示连接中断；沿用 UI 会话撤销、草稿清空与迟到结果代次检查。该错误处理撤销的是 UI 引用，不声称本轮新增了 Rust/Native 锁定协议。
- 测试目录新增 flutter_test_config.dart 的合成 RustLibApi，HostState 生成强类型响应；旧 fixture snapshot 消息仅作为测试内数据源，其他未迁移 FRB 查询仍按原有测试迁移策略处理。该文件不在产品 lib/，没有产品测试开关、第二业务状态源或真实凭据。两项新 Widget 回归注入类型化锁定/连接故障，要求一次读取、输入清空/草稿关闭及正确提示；旧 HEAD 会再读旧快照，计数断言失败（/tmp/keeplune-host-no-fallback-before.log），修复后通过。
- 最终静态分析无问题、全套 Flutter **290 项通过**（/tmp/keeplune-host-no-fallback-analyze-final.log、/tmp/keeplune-host-no-fallback-tests-final.log）。Release 构建、strict/deep 签名及 macOS 12.0 minimum 校验通过（target/a05-host-no-fallback-build.log）。真实隔离应用解锁 b07-runtime-check 合成库，跨多个一秒 HostState 轮询周期保持会话，⌘F 搜索到一条、清空后默认列表恢复两条，⌘L 原生锁定回解锁页；因产品 synchronize 已无 snapshot 调用，正常实机状态同步依赖真实 FRB，不能由测试合成适配器代替。
- 正常退出后确认进程停止，注销并将隔离 app 移入废纸篓；源与保存合成库密文哈希均与 b07-runtime-evidence 一致，正式应用未触碰。frb-gap 同步 HostState 回退已移除及当前 B-07 架构事实。
- 旧 JSON API、FRB 初始化错误吞没、其他查询异常回退和搜索/分组/标签/写命令迁移仍缺，A-05 不勾选；未新增真实 Rust 故障注入或 VoiceOver 证据。固定顶层 **28/37 完成、9/37 未完成**。

## 2026-10-30：统一可读的分组移动目标（B-06ae）

- 单项条目/分组移动与批量移动原先直接显示 name，空根是空白目标、同名嵌套组难以区分。新增 groupChoiceLabel：优先已有完整 path，否则按当前已加载父组构造根目录/名称路径；空根显示“密码库根目录”，空子组回退“未命名分组”，缺失分页祖先或循环投影用省略前缀表示路径不完整。工作区选择器复用同一 helper，移除其旧本地路径缓存，加载更多后按当前投影重新计算。
- 扩充条目移动回归为真实空名称根，要求出现可读根目录，并保持回收目标排除与实际合法 ID 提交。该测试在修改前失败（/tmp/keeplune-group-label-before.log），修复后通过。批量移动回归同样采用空根及预计算完整 path，按完整名称选择后确认整批操作仍指向正确目标 ID，不因展示文字改变事务参数。
- 最终静态分析无问题、Flutter 全套 **288 项通过**（/tmp/keeplune-group-label-analyze-final.log、/tmp/keeplune-group-label-tests.log）。没有新增实机、Release 或 VoiceOver 证据；分页缺祖先/循环防御逻辑本轮未做独立实机矩阵，完整路径布局/辅助功能仍归 B-06。只使用合成数据。
- B-06 与其他 V1 未验收项保持开放；**28/37 完成、9/37 未完成**。

## 2026-10-30：移动目标排除回收站与已回收分组（B-06ad）

- moveItem 的条目/分组共用候选过滤补上 recycle_bin/recycled 检查，避免向用户展示与正常移动语义冲突的回收站目标；其他当前分组/当前父组、自身/后代排除保持。编辑工作区/批量移动原先已有相同回收状态过滤，本次补齐独立移动对话框的一致性，Rust 最终校验继续生效。
- 新增条目移动回归：源组、回收站、已回收子组均不可见，合法目标仍能选择，并只提交一次 move_entry、不自动写盘。相同测试在修改前失败，确实发现 move-target-bin（/tmp/keeplune-move-target-before.log）。扩充分组移动原有回归，加入回收站及回收子组并核对排除，随后实际移动到合法兄弟组。
- 静态分析无问题、Flutter 全套 **288 项通过**（/tmp/keeplune-move-target-analyze.log、/tmp/keeplune-move-target-tests.log）。本轮未新增 Release、实际窗口或 VoiceOver 证据，不把 Widget 过滤验证当作完整视觉验收。仅合成投影/凭据，无真实库访问。
- B-06/B-07 和发布总关仍开放；固定顶层 **28/37 完成、9/37 未完成**。

## 2026-10-30：修复解锁后窗口越出屏幕（B-06ac）

- 上轮详情动作未完整呈现的原因已定位并实机确认：紧凑窗口初始居中，解锁后 setContentSize 扩到 1120 宽但保留左侧位置，右边缘可超出屏幕。MainFlutterWindow 在 compact/standard 布局转换和恢复后，把整个 frame 调整到当前 NSScreen.visibleFrame，覆盖菜单栏/Dock 可用区；全屏不施加该调整，平时用户拖动/缩放不触发额外纠正。
- 新 WindowGeometry 纯几何函数及 Swift 6 warnings-as-errors harness 验证扩展右侧越界、合法 frame 保持、较小外接屏上超大 frame 缩小、负坐标/低于屏幕原点窗口回归；直接编译运行通过。该 harness 接入 verify_foundation.py 的 macOS 常规验证；Python 编译检查通过，本轮未重跑无关 Rust/Foundation 全量或 Flutter 全套（上一轮 Flutter 287 项结果沿用，不冒称重跑）。
- 最终隔离 Release 构建、strict/deep 签名和 macOS 12.0 Mach-O 检查通过（target/b06-window-bounds-build-final.log），核对构建中的 helper 与最终源文件完全一致。CUA 实际打开既有 b07-runtime-check 合成库，初次解锁后选中长标题条目，截图中右侧原生 Toolbar、收藏/编辑/更多、每个字段复制按钮完整出现；⌘L 回紧凑解锁，再解锁后截图维持完整窗口。确认上轮裁切问题已经解决；截图仅在本轮工具输出，不伪称已有本地归档图。
- 没有编辑密码库；b07-runtime-check 与原 b06r-visible-icon 均按上一轮 evidence 密文哈希确认不变。隔离应用正常退出，进程已停止、已注销并移入废纸篓，正式应用未触碰。
- 多显示器接拔/真机排列、全屏与全部尺寸矩阵、真实 VoiceOver/完整焦点链仍未由本轮证明。B-06 保持开放；固定顶层 **28/37 完成、9/37 未完成**。

## 2026-10-29：重构后真实窗口与独立客户端复核（B-07 实机切片）

- 对 e73fdc1 构建唯一隔离 Release b07-runtime-check，构建、strict/deep codesign 与 macOS 12.0 minimum 校验通过（target/b07-runtime-check-build.log）。仅复制并打开 b06r-visible-icon 合成库为 b07-runtime-check.kdbx，使用 fixture 凭据与目录授权；正式应用未触碰。
- CUA 实际操作 forum：打开宽编辑工作区、修改标题、撤销回原值、重做到新值；原生文件菜单中保存可用，点击后观察“正在保存…”直至返回列表和新标题详情。随后通过根分组菜单创建子分组，保存后显示；对子分组重命名并添加直接标签，保存后显示新名称，最后正常退出。截图在本轮工具输出中可见，未保存新的本地截图文件，不以已有旧截图充当本轮证据。
- KeePassXC CLI 独立解锁原合成库与保存库，在内存导出 XML 后核对：全部 live entry UUID 一致，目标标题正确且其他 live fields 不变；附件引用一致，synthetic.bin 独立导出的实际字节相同；目标历史比原先增加一份，最新历史字段等于修改前；子分组唯一、名称与直接标签正确。原合成库 SHA-256 仍为 52c9a18d9c9d89193d4269c17c0ec3aa0657f6e7b4b2f1eb9e44dec169da20fc。没有保存/打印解密 XML 或字段投影；布尔证据和密文哈希见 b07-runtime-evidence.json。
- 确认隔离进程已停止，注销 app 注册后移入废纸篓，未删除 fixture/应用数据。此轮只做运行复核，无产品代码变化，沿用上一轮 287 项测试，不冒称新跑了测试。
- 视觉限制：长详情标题旁右侧动作在本轮截图中未完整呈现，尚不能区分窗口在屏幕边缘、捕获裁切或布局问题；需在完整可视窗口进一步核对/修复。宽编辑工作区截图维持中性色、蓝色操作、左右标签输入布局，但不代表全套视觉/VoiceOver 通过。本轮没有覆盖快速锁定、批量操作、故障恢复、深色或全屏。B-06/B-07 保持开放，**28/37 完成、9/37 未完成**。

## 2026-10-29：条目/分组共用暂存写盘协调（续 B-07o）

- application/MutationSaveCoordinator 统一候选确认、staged 重试和 dirty=false 写盘确认，调用前后与 onStaged 后检查撤销资格；不依赖 Flutter 或平台异常。条目 DraftSaveCoordinator 保留 TOTP 前置验证并委托该协调器；委托 await 返回再次检查撤销，窗口续执行检查仍保留。分组新建/重命名也委托该协调器，原 conflict=true/对话框关闭/resolveSaveConflict 交互保持在窗口。
- 分组请求在调用时编码名称/标签，未确认 mutation 不进入写盘，staged 重试跳过 mutation。原状态更新与安全清空 controller 生命周期保持不变。Rust 仍执行最终事务与 epoch/revision 校验。
- 最终静态分析无问题、全套 Flutter **287 项通过**（/tmp/keeplune-shared-save-analyze-final.log、/tmp/keeplune-shared-save-tests-final.log），包括共享逻辑的三等待点撤销、暂存重试、分组空响应/失败重试/冲突，以及条目附件/TOTP/锁定回归。隔离 Release 构建、strict/deep 签名和 macOS 12.0 minimum 检查通过（target/b07-shared-save-build.log）。未启动该隔离应用，确认无进程后注销并移入废纸篓，正式应用未触碰。
- 构建不能代替实际窗口交互/VoiceOver 复核；其他对话框/命令编排及 B-07 整体复核仍缺。更新既有 B-07o 证据，不新增顶层项；**28/37 完成、9/37 未完成**。

## 2026-10-29：分组编辑表单组件与未确认响应保护（B-07o）

- 新 GroupEditorDialog 仅负责新建/重命名分组的名称、标签、按钮及错误状态展示，沿用现有主题、440 宽约束、输入安全设置、字段 key 和保存/重试文案。controller 和 route 生命周期仍由窗口持有，锁定时既有清空/关闭路径保留；错误文字增加 liveRegion 语义，未宣称真实 VoiceOver 已验收。
- 修复原分组 mutation 返回 null 时仍标记 staged 并继续 save 的问题：现在显示“尚未确认修改，请重试”，名称保持可编辑且不调用磁盘保存。新增 Widget 回归在修改前 HEAD 上失败（/tmp/keeplune-group-dialog-before.log）、修复后通过；重试随后确认只创建一个目标分组且写盘一次。
- 最终静态分析无问题、全套 Flutter **287 项通过**（/tmp/keeplune-group-dialog-analyze-final.log、/tmp/keeplune-group-dialog-tests.log），包括分组重命名、标签、新建、保存失败重试、冲突和锁定等既有回归。本轮未新增 Release、实机视觉/焦点或 VoiceOver 验收，布局抽离不代表 B-06 视觉通过。
- 分组保存/冲突业务协调仍在窗口，其他对话框/命令编排及 B-07 整体复核继续开放；**28/37 完成、9/37 未完成**。

## 2026-10-29：批量事务请求与授权协调抽离（B-07n）

- application/BatchMutation 在授权前编码完整事务为不可变字符串，嵌套标签列表后续变化不会改变提交；统一检查 ID 非空/字符串/唯一、当前批选恰好匹配及每个目标可见。BatchMutationCoordinator 负责授权往返、修改调用前后和选择有效性检查；仍只发送一次原有 Rust batch mutation，不改变原子事务、历史或保存语义。
- 修复原 batchMutate 修改返回后仅检查 mounted 的遗漏：当前窗口续执行再次检查 operation、searchRequest 与所选集合，锁定/换库/页面或选择改变后不清理新选择、不刷新新会话或展示旧成功提示。刷新之间、异常与 finally 也按会话代次限定，防止旧回调覆盖新窗口状态。
- 新增四项测试覆盖嵌套请求冻结及重复/非可见/非完整选择拒绝、授权期间选择变化不执行、取消授权不启动、修改期间会话撤销拒绝迟到结果。最终静态分析无问题、全套 Flutter **286 项通过**（/tmp/keeplune-batch-coordinator-analyze-final2.log、/tmp/keeplune-batch-coordinator-tests-final.log），含既有批量移动/标签/复制/回收及授权取消的 Widget 测试。选择在 mutation 后改变的保护本轮按代码审查补齐，未新增该精确时序的单独测试。
- 本次无 Native/布局变更，未新增 Release/实机证据。分组/标签对话框及其他命令编排、B-07 整体验收仍缺；**28/37 完成、9/37 未完成**。

## 2026-10-29：协调器返回窗口后的撤销检查（续 B-07m）

- 复核 await 边界发现：协调器内部最后一次 fence 检查不能代替调用窗口 await 返回后的检查，因为 Future 完成至窗口 continuation 之间仍可插入平台撤销事件。saveEntryWorkspace 在解释结果、更新错误/保存成功 UI 前再次检查 mounted、operation、草稿 instance；避免窗口已卸载或已锁定时访问 provider/退休新草稿。这是代码审查补齐的防御边界，本轮未构造能精确命中该微任务间隙的独立回归，不声称已复现实际故障。
- 静态分析无问题、全部 Flutter **282 项通过**（/tmp/keeplune-save-return-fence-analyze.log、/tmp/keeplune-save-return-fence-tests.log），含各阶段撤销、锁定后迟到结果与卸载回归；未新增实机/Release 证据。TASKS 的现有架构取舍表同步已完成的 provider/提交/协调器迁移，去除“草稿仍全部集中在 main”旧描述。
- B-07 其他业务命令编排与整体复核仍缺；**28/37 完成、9/37 未完成**。

## 2026-10-29：异步草稿保存协调抽离（续 B-07m）

- application/DraftSaveCoordinator 负责一次提交的 TOTP 验证、暂存修改、真实写盘确认顺序；通过窄 transport/validate 回调访问桥接，不依赖 Flutter Widget、MethodChannel 或具体平台异常。结果枚举区分 saved/revoked/invalidTotp/editUnconfirmed/saveUnconfirmed，窗口将其映射到既有 UI 文案和生命周期处理；桥接异常仍由窗口既有冲突/错误路径处理。
- 在开始、每次异步返回后及实际 save 前检查窗口提供的 mounted/operation/草稿 instance fence；onStaged 之后再次检查，撤销不能继续写盘。staged 重试跳过验证与 mutation，只保存已暂存候选，不重复创建条目或历史。Rust 仍执行最终会话撤销、原子修改及持久化校验。
- 新增四项异步时序测试：验证期间撤销不修改、修改期间撤销不发布/保存、未确认写盘后 staged 重试只再 save、写盘完成时已撤销不报告保存成功。既有全套草稿失败、冲突、附件、TOTP、菜单保存与锁定回归一并通过；最终 **282 项 Flutter 测试通过**，静态分析无问题（/tmp/keeplune-save-coordinator-tests.log、/tmp/keeplune-save-coordinator-analyze-final.log）。
- 本次无 Native/布局变更，未新增 Release/实机/VoiceOver 证据。窗口仍负责冲突交互、生命周期响应和其他业务命令，B-07 整体复核未完成。更新既有 B-07m，不增加 V1 顶层项；**28/37 完成、9/37 未完成**。

## 2026-10-29：草稿提交请求从主窗口抽离（B-07m）

- 新 application/DraftSubmission 接收同一次提交的不可变草稿、初始标签/分组、根分组、附件 token/移除集合、目标 ID 与 revision；集中字段变化/无改动判断、UTF-8 长度/标题校验及创建、仅移动、联合编辑请求构造。附件与基线列表构造时复制为只读，根分组也在异步 TOTP 验证前捕获。
- 主窗口不再拼接上述业务请求，保留平台调用、mounted/operation/instance 撤销、staged/save 状态转换和 UI 刷新；未把第三方/平台类型引入 Domain，也未改变 Rust 的最终校验和持久化状态源。
- 静态分析无问题、既有全部 Flutter **278 项通过**（/tmp/keeplune-submission-analyze.log、/tmp/keeplune-submission-tests.log），覆盖新建/仅移动、字段与标签/附件联合修改、删除字段、失败重试不重复编辑、迟到 TOTP 输入、锁定撤销等。因这次为现有行为抽离，沿用这些集成回归，没有新增仅镜像实现的测试；未新增 Release 或实机验收证据。
- 本次仅抽离提交请求与校验，异步保存协调和其他业务命令仍在窗口，B-07 保持开放。固定顶层进度 **28/37 完成、9/37 未完成**。

## 2026-10-29：移除遗留逐字段产品路径（B-07l）

- 按规格 §4.2/4.3 的宽工作区与统一草稿要求，删除非 macOS 分支 Inspector 的逐字段编辑/删除和添加字段按钮，并删除 editField/removeField 两套弹窗及废弃控制器字段/清理引用。主窗口净移除 433 行；所有平台的字段增删、生成、修改与撤销均走既有宽编辑工作区，一次提交真实保存，失败保留草稿。
- 旧测试迁移到工作区路径，保留异步保存确认、失败重试不重复编辑、冲突处理、锁定撤销/控制器清空、输入纠错禁用、原生复制/剪切/全选上下文、敏感密码隐藏时禁止复制及 UTF-8 超长输入保留覆盖。移除字段测试改为草稿内移除/撤销/显式保存、保存失败重试和锁定拒绝迟到结果；Inspector 不再期待独立字段编辑语义按钮。未以删除测试替代功能验证。
- 全套 Flutter **278 项通过**（/tmp/keeplune-legacy-clean-tests-final.log）；随后清除无用空控制器引用，最终 analyze 无问题（/tmp/keeplune-legacy-clean-analyze-final2.log）。隔离 Release 构建、deep/strict 签名与 macOS 12.0 Mach-O 检查通过（target/b07-legacy-clean-build.log）。隔离包未启动，确认无进程后正常注销并移入废纸篓，正式应用未触碰。
- 本轮没有新增实机视觉/VoiceOver 验收；macOS 原先已使用宽工作区，清理主要移除遗留其他平台路径与重复编排。B-07 仍缺主窗口保存/业务命令编排抽离与整体复核，B-06 仍缺完整视觉和无障碍验收。**28/37 完成、9/37 未完成**。

## 2026-10-29：分组结构与回收命令统一分发（续 B-07k）

- 分组移动、移入回收站、恢复、永久删除与清空回收站携带 GroupOperation 枚举和目标 ID 经 ActionRegistry 执行；每次执行重新解析当前分组，检查窗口/会话资格和目标当前角色。根分组禁止移动/回收/删除，回收站节点仅允许清空，普通分组允许移动/回收，已回收分组允许恢复/永久删除。Rust 最终校验、授权、确认、安全保存及冲突恢复流程沿用。
- 同时补齐分组编辑入口对目标/父分组 recycled 标记的检查，防止旧菜单仍指向已回收节点。新增逐操作×四种目标角色的边界矩阵；既有分组移动循环/父子排除、回收恢复和保存故障回归随全套测试通过。
- 最终静态分析无问题、Flutter **278 项通过**；日志 /tmp/keeplune-b07-group-ops-analyze-final.log、/tmp/keeplune-b07-group-ops-tests-final.log。未新增实机、VoiceOver 或 Release 验收，不把动作分发测试当成全产品验收。旧字段动作与主窗口编排仍待清理，B-07 保持开放，更新既有 B-07k 证据；**28/37 完成、9/37 未完成**。

## 2026-10-29：分组编辑接入参数化 ActionRegistry（B-07k）

- ActionRegistry 增加类型化 ArgumentCommand/ArgumentBinding 注册、可用性查询与执行入口；执行时重新检查资格，未注册命令不执行。分组编辑请求仅携带目标 ID/父 ID，执行时解析当前分组，不保留菜单构建时的可变投影对象。
- 新建分组、子分组、菜单重命名及长按重命名均经该入口；检查 mounted、busy/editing/leaving、可编辑会话、当前回收站状态，以及目标/父分组仍存在且非回收站节点。Rust 保持最终业务校验，原编辑/授权/安全保存流程沿用。
- 新增两项参数命令测试，覆盖可用性从真变假、目标消失、重新可用、未注册命令与同类型不同键隔离。静态分析无问题，全部 Flutter **277 项通过**，包括实际菜单重命名、新建分组保存/失败重试/冲突回归。日志 /tmp/keeplune-b07-group-analyze-final.log、/tmp/keeplune-b07-group-tests.log。
- 本轮未改变视觉和 Native 合同，未新增实机或 Release 证据。分组移动/回收和旧字段动作仍待接入，主窗口编排仍有待清理，B-07 不勾选。固定顶层进度 **28/37 完成、9/37 未完成**。

## 2026-10-29：当前字段快照接入表单 provider（续 B-07j）

- DraftForm 扩展为不可变字段列表及统一 WorkspaceDraft 投影；输入变更、字段增删/排序、模板、历史记录及提交前，将 UI 控制器缓冲发布到当前表单，历史与保存读取 provider 的同一快照。撤销/重做恢复控制器时同步 provider 字段，关闭沿用 clear 一次清空字段与元数据。保留 original/protected/removed/isNew，不改变历史与保存语义。
- 新测试覆盖外部字段列表修改、后续表单更新与 clear 不污染已捕获提交快照，并确认原值保留、字段列表不可变。静态分析无问题，全套 Flutter **275 项通过**，日志 /tmp/keeplune-b07-fields-analyze.log、/tmp/keeplune-b07-fields-tests.log。既有异步验证迟到输入、撤销重做保存、草稿取消/重开、锁定/卸载测试通过。
- UI 控制器仍是平台输入缓冲，本次没有把 Widget 或控制器放进 provider，也没有把持久化业务状态迁出 Rust。未改变布局/Native，未新增实机视觉或 Release 验收。参数化动作和主窗口命令编排仍缺，B-07 不勾选；更新既有 B-07j 证据，不新增顶层项。**28/37 完成、9/37 未完成**。

## 2026-10-29：Riverpod 表单元数据迁移（B-07j）

- 新增窗口独立 DraftForm provider，持有当前分组、模板、标签、校验错误和初始分组/标签基线；移除主窗口对应可变成员。标签输入和输出均为不可变列表，增删发布新快照；退休草稿一次清空元数据与比较基线。已有撤销/重做恢复和提交快照读取该 provider；持久化业务状态仍归 Rust。
- 新增四项 provider 回归：外部输入列表修改不污染快照/基线、显式清除 nullable 分组/错误、退休整体重置、不同窗口隔离。最终静态分析无问题、Flutter 全套 274 项通过，日志 /tmp/keeplune-b07-form-analyze-final.log 与 /tmp/keeplune-b07-form-tests-final.log；全套包含既有关闭/重开、撤销/重做、失败重试、附件、迟到结果和锁定测试。
- 未改变布局、Native 接口或用户操作入口，本轮未新增 Release、实机视觉或 VoiceOver 验收证据。字段控制器仍由 UI 持有，字段当前快照与参数化动作编排仍待迁移，不能把本次 metadata provider 当成 B-07 整体完成。固定顶层进度 **28/37 完成、9/37 未完成**。

## 2026-10-29：保存期间固定已验证草稿（B-07i）

- 保存入口在首次异步调用前捕获不可变 WorkspaceDraft、附件添加/移除集合、创建状态与详情 revision；大小/标题/TOTP 校验和 create/edit/move 使用同一份提交值，避免验证期间控制器收到迟到输入后写入未经验证的新内容。原 session/operation/草稿 instance 撤销检查与 staged 重试保持有效。
- 新 Widget 回归延迟 TOTP 验证，随后直接模拟平台输入更新标题和 URI，再完成验证，确认保存的是提交时的标题与已验证 URI。相同测试在修改前 HEAD 上失败（/tmp/keeplune-b07-snapshot-before.log），修复后通过；静态分析无问题，全套 Flutter 270 项通过（/tmp/keeplune-b07-snapshot-analyze.log、/tmp/keeplune-b07-snapshot-all.log）。测试仅用合成内容。
- 此切片没有改变布局或 Native 接口，未新增实机/VoiceOver/Release 验收证据。当前表单 provider 与参数化动作迁移仍待完成，B-07 保持未勾选。固定顶层进度 **28/37 完成、9/37 未完成**；B-07i 是已有 B-07 下的实现证据，不增加 V1 总项。

## 2026-10-29：附件按整库资源包络准入，移除独立 16 MiB 限制（A-04g）

- 查实 16 MiB 检查存在于 Swift 两入口、Application 导出、KDBX 读/创建/编辑、Native 借用输入及 Storage 导出；现移除独立附件常量和逐附件政策判断。聚合二进制上界派生自既有 32 MiB 认证载荷包络，Native 借用输入受同一 codec image 上界，整库密文/载荷、模型/解析/转换/KDF 预算仍须同时满足，HistoryMaxItems/HistoryMaxSize 不改。C header 同步资源与借用生命周期合同，未改变 ABI 布局或错误码。
- Swift 暂存通过 NativeFileAccess 受控/有界读取，全部暂存附件共享快照额度，不再先无界读取再检查附件大小；读取后再次验证 generation，锁定后不能发布旧暂存。面板以“大附件会增加密码库体积和保存时间”提示影响，去除 16 MB 和 8 个附件的产品规则；描述符数量仍受已有模型 1024 资源界限。当前运行包络仍可能拒绝超预算文件，不承诺无限大小。
- Rust 新测试证明 17 MiB 附件添加/编码/重开精确，原模型不变；已有整库超预算、预付内存、撤销及原子发布检查继续通过。新 verify_large_attachments.py 使用固定 seed 的 17 MiB 不可压缩合成文件，AES-AES 四种凭据均验证：33 MiB 输入拒绝且 revision 不变、一次字段/附件编辑、Native 显式导出、权限失败原库不变、lock_all 后加密恢复/保存；KeePass 引擎比较完整规范化模型/历史/二进制并重存，KeePassXC 对写出和独立重存库均导出精确 SHA-256 字节。结果 target/a04g-large-interop.log。
- `python3 scripts/verify_foundation.py` 完整退出 0（target/a04g-foundation.log），含 Rust 各特性、vendor、workspace all-features clippy、Native/Swift 生命周期/权限/事务及互操作基础验证；新 Swift 大附件 harness 以 Swift 6 warnings-as-errors 编译通过。新 Python 验证脚本编译检查通过。Release 构建与 Mach-O/codesign 校验通过（target/a04g-desktop-build.log）；最终补充的读取后 generation 检查也经最终 Release 构建验证，见 target/a04g-desktop-final-build.log。
- 实机在 a04g-ui 合成副本打开 forum 编辑器，文件面板仅显示影响提示，成功加入 a04g-large.bin（17825792 B），明确保存后返回列表/详情；KeePassXC 独立解锁并导出该文件，哈希与合成输入逐字节一致。此 GUI 切片不是完整 App Sandbox 授权或所有算法的大附件矩阵；基础四凭据与故障恢复由专用 harness 覆盖。源 b06r-visible-icon.kdbx SHA-256 不变，已运行副本正常退出，最终仅构建副本未启动；均已注销并移入废纸篓，正式应用未触碰。
- interop-matrix 同步本轮大附件结果及 A-03f–l 的既有深树/标签/TOTP 索引，移除“尚未实现”旧描述，未把历史证据当成本轮重跑。A-04g 勾选；A-04 的真实 Sandbox、完整 F2 与发布门槛仍未通过。固定顶层进度 **28/37 完成、9/37 未完成**。

## 2026-10-29：Riverpod 附件草稿与逐 token 资源清理（B-07h）

- DraftAttachmentsController 接管已有附件摘要、暂存附件和移除集合，状态列表/集合及 UI 兼容投影只读。类型化摘要只保留 name/bytes/token，未知 data 等键不会进入投影；附件字节继续由 Native/Rust 管理。载入、添加、删除及已保存确认按精确草稿实例准入，已 staged 草稿保留失败重试数据。
- 取消/关闭/销毁改为释放本草稿持有的具体 token，避免全量 discard 波及其他暂存；保存成功解除已消费 token 的持有关系。首轮验证发现 State.dispose 不能读取 WidgetRef，已改为 provider 的 onDispose 清理独立资源持有集合，窗口销毁不再读取/写入 provider。元数据状态与资源持有关系分别负责显示/清理，不新增业务状态源。
- Flutter 静态分析无问题、完整 269 项测试通过（/tmp/keeplune-b07h-analyze.log、/tmp/keeplune-b07h-tests-final.log）；新增不可变/丢弃字节键、保存失败保留与成功确认、旧实例拒绝及 UI 卸载仅释放 owned token（无关 token 保留）。既有原子附件编辑/创建、失败重试不重复提交、迟到文件选择、取消保留原库等回归通过。
- 隔离 Release 构建、Mach-O 与 codesign 校验通过（target/b07h-attachments-build.log）。实机打开合成 forum，系统面板选择 b07h-owned.txt 后显示 44 B 草稿 chip；取消要求确认，放弃后回详情，再次编辑只剩原 synthetic.bin，没有新 chip。原合成 KDBX SHA-256 不变；此 UI 证据不单独证明 Native token 清理，精确清理由 Widget mock 与 provider 测试验证。应用正常退出、pgrep 确认、注销并移入废纸篓，正式应用未触碰。
- **新发现的旧需求缺口**：CoreBridge.swift stageAttachment/addAttachment 的面板和读取逻辑仍写死单附件 16 MiB，与规格 §4.5 不符；已明确列为未完成 A-04g，归原有 A-04/G-01 验收，不能把本轮小文件试验视为大文件要求通过。下一步优先核对全链预算并整改，不只是隐藏文案。
- B-07h 勾选，当前字段表单、参数化动作与业务编排尚未完成，B-07 保持未完成。固定顶层进度 **28/37 完成、9/37 未完成**，分母未变。

## 2026-10-29：草稿阶段模型与同会话迟到读取撤销（B-07g）

- 新增独立窗口作用域 DraftLifecycleController，以 closed/loading/editing/saving/stagedSaving/staged 阶段管理草稿，替代 main.dart 的五个可变状态布尔值及实例计数；staged 表示 Rust 已接受候选而非磁盘完成。每次打开和关闭都推进实例代次，phase 校验拒绝 loading/closed 保存和重复提交；写盘失败保留 staged 状态，重试不会重新创建/编辑候选。
- 新回归先在旧代码失败：加载第一份草稿时按 Escape 关闭、同一会话重新打开，旧 field 结果返回后把新表单标题覆盖为 Obsolete synthetic title。现所有字段/附件加载与保存返回检查精确实例；模板确认、分组确认、放弃确认和暂存附件移除也保留该检查。TOTP 异步验证返回后先验证会话/实例，再更新错误状态。
- provider 三项测试覆盖无效阶段、关闭/重开拒绝旧结果、已提交候选保存失败重试和候选失败回到编辑；Widget 明确验证旧读取不能改变新草稿，也没有 field edit/save。既有附件迟到结果、保存失败不重复提交、锁定与卸载等回归全部保留。Flutter 静态分析无问题、完整 265 项通过（/tmp/keeplune-b07g-analyze.log、/tmp/keeplune-b07g-tests-final2.log）。
- 隔离 Release 构建、Mach-O 与 codesign 校验通过（target/b07g-draft-lifecycle-build.log）；实际打开合成库 forum 编辑器，取消后返回原详情，再次编辑正常加载，Escape 关闭后 ⌘L 回解锁页。只验证普通阶段路径，旧结果竞态证据来自可控 Widget 延迟，未冒充真实文件故障/竞态验收。
- 源合成 KDBX SHA-256 不变，验证应用正常退出、pgrep 确认、注销并移入废纸篓；正式应用未触碰。B-07g 勾选，当前表单/附件暂存、参数化分组/字段动作和业务编排仍需继续迁移。固定顶层进度 **28/37 完成、9/37 未完成**。

## 2026-10-29：Riverpod 草稿历史与真实重做保存（B-07f）

- 将窗口尾部的字段/工作区快照模型与撤销/重做栈迁到 application/draft_history.dart，快照列表不可变并保留已提交 original。DraftHistoryController 管理去重、最多 60 份快照、350ms 输入合并、flush/reset/clear 与分支撤销；窗口仅负责把输入控件转换为快照和恢复控件，不再拥有历史列表/定时器。
- 作用域销毁通过 ref.onDispose 取消定时器并释放 pending 引用，不在 State.dispose 中发布 provider 状态；retireWorkspace 明确 clear 历史。新输入在合并窗口内也立即清空旧 redo 分支。三项新增回归覆盖原值基线/不可变性/上限、新分支/clear 后待记录不能复活、真实 ProviderScope 卸载无遗留计时器。
- Flutter 静态分析无问题、完整 261 项测试通过（/tmp/keeplune-b07f-analyze.log、/tmp/keeplune-b07f-tests-final.log），包含此前保存失败重试、锁定、窗口卸载和 C-06r 重做后标题/分组实际提交。隔离 Release 构建、Mach-O 与 codesign 校验通过（target/b07f-draft-history-build.log）。
- 实机仅编辑 b07f-undo-ui 合成副本的 forum 标题：实际键盘输入新标题，点撤销恢复 Synthetic forum，点重做后截图确认新标题；保存完成后列表和详情均显示新标题。重做时原生 AX 文本值曾仍显示旧值，因此以实际截图和磁盘结果为准，该 AX 缺口继续归 B-06，不能用这次操作宣称 VoiceOver 通过。
- KeePassXC CLI 独立解锁磁盘副本，恰好一个 B07 draft redo saved synthetic，新标题替换旧 forum、另一个 mail 保留；只核对本切片标题持久化，不新增全库语义/二进制完整性证明。源 fixture SHA-256 未变。验证应用正常退出、pgrep 确认、注销并移入废纸篓，正式应用未触碰。
- 此轮先单独提交 C-06r 保存基线修复 01525cb，再提交本历史迁移。当前表单/附件暂存和草稿生命周期整体仍待迁移，参数化分组/字段动作仍缺；B-07 未通过，固定顶层进度 **28/37 完成、9/37 未完成**。

## 2026-10-29：撤销/重做后仍保存字段修改（C-06r）

- 迁移草稿历史前增强既有“撤销重做文字与分组”测试，在界面恢复后真正保存。旧代码失败：只提交分组 mutation，editedFields 没有标题修改；仅检查控制器文字未能发现此遗漏。
- 原因是 _restoreWorkspaceDraft 用当前快照值重新创建 EntryDraftField，该构造器也把当前值设置为 original，导致 changed=false。历史字段状态现在同时保留已提交 original 与当前 value，恢复控制器显式传入 original；同值比较也包含该基线，未改 Rust 原子编辑与持久化合同。
- 回归现在核对 work 目标组、提交标题 Synthetic first revision 和一次磁盘 save；Flutter 静态分析与完整 258 项测试通过（/tmp/keeplune-draft-baseline-analyze.log、/tmp/keeplune-draft-baseline-tests.log）。此提交不宣称新增独立客户端/实机证据，后续草稿迁移完成后继续验证该路径。
- 固定顶层进度仍为 **28/37 完成、9/37 未完成**；这是既有 C-06 行为修复，B-07 草稿迁移继续进行。

## 2026-10-29：单条与批量菜单统一动作（B-07e）

- ActionRegistry 新增条目编辑/收藏/移动/回收/恢复/永久删除/附件/历史，以及批量移动/复制/标签/收藏/取消收藏/回收/恢复。详情按钮、macOS 更多菜单、列表右键与批量工具栏共用命令及资格判断；分组带参数操作保留专用流程。普通条目与回收站动作分开，批量资格核对当前列表成员，避免失效选择继续进入 mutation。
- 右键菜单保留原有 operation/选中 ID 检查后再分发；批量确认、一次 Rust mutation/save 与权限授权流程保持原实现。字段操作和参数化分组命令尚未迁移，草稿整体也未迁移，不能据新增命令数判定 B-07 完成。
- Flutter 静态分析无问题、完整 258 项测试通过（/tmp/keeplune-b07e-analyze.log、/tmp/keeplune-b07e-tests-final3.log）。右键回归增强为真正执行两条批量收藏、再右键未选中第三条单独收藏，分别核对集合大小 2/3；首轮测试因侧栏也有“收藏”文字产生 finder 歧义，限定 PopupMenuItem 后通过。现有批量移动/复制/标签、回收站、历史和附件回归均通过。
- 隔离 Release 构建、Mach-O 与 codesign 校验通过（target/b07e-entry-commands-build.log）。实机截图确认 forum 右键收藏后列表/详情星标及计数 1；⌘ 加选 mail 后右键保留两条批选，批量收藏计数 2；批量详情“取消收藏”使计数清零且重新只显示“收藏所选”。本轮 Flutter AX 子树没有暴露，使用实际截图定位操作；这不是 VoiceOver 验收证据，B-06 缺口保留。未执行永久删除或写 KDBX。
- 原合成 KDBX SHA-256 不变；验证应用正常退出、pgrep 确认、注销并移入废纸篓，正式应用未触碰。B-07e 勾选，固定顶层进度 **28/37 完成、9/37 未完成**。

## 2026-10-29：Riverpod 会话引用与操作代次（B-07d）

- 每个 VaultWindow 作用域新增 WindowSessionController，持有类型化 BridgeUnlockState 以及界面操作代次；移除 main.dart 的可变 token/operation 字段。桥接调用暂通过只读参数映射访问同一 Rust 会话，操作代次推进不重建该映射，真正会话替换才改变引用身份，保留现有 token==current 的撤销检查。provider 不持有主密码、字段或解密库模型，也不替代 Rust HostRegistry。
- 解锁结果发布额外要求当前操作代次一致；锁定/断连/源切换沿用既有撤销路径。组件卸载后 operation 返回失效值、token 返回 null，避免迟到回调读取已销毁的 WidgetRef。新增 provider 测试覆盖旧解锁拒发、同 handle 再解锁仍拒绝旧代次、只读映射/稳定身份及窗口作用域隔离。
- 新增编辑中卸载回归首次发现旧 dispose 未取消 350ms 草稿历史定时器，测试明确失败；现 dispose 取消并清空该定时器、撤销/重做引用并关闭 workspace 标志。修复后卸载期间迟到编辑结果不调用 save，也不访问销毁的 scope。完整 Flutter 静态分析与 258 项测试通过（/tmp/keeplune-b07d-analyze.log、/tmp/keeplune-b07d-tests-final3.log）。
- 最终源代码隔离 Release 构建、Mach-O 部署目标、codesign 校验通过（target/b07d-session-build.log）。实机打开 b06r-visible-icon 合成库：解锁两条列表、选择 forum 加载详情，⌘L 后详情与秘密动作消失，重新解锁回两条未选中列表。此实机切片不替代在途竞争的 Rust/Swift 与 Widget 测试，也不代表全部 P0 完成。
- 源 KDBX SHA-256 保持原值，隔离应用正常退出、pgrep 确认、注销并移入废纸篓；正式应用未触碰。B-07d 勾选，草稿整体与条目/批量动作尚未迁移，固定顶层进度 **28/37 完成、9/37 未完成**。

## 2026-10-29：Riverpod 独立窗口导航（B-07c）

- 固定 flutter_riverpod 3.4.3 及锁文件。每个 VaultWindow 创建独立 ProviderScope override，ConsumerState 观察 WindowNavigation；侧边栏显示、窄窗 groups/entries/detail 路由与中等窗口临时侧栏由独立 Notifier 管理，删除旧三个可变字段。导航 provider 仅含界面布尔/枚举，不持有凭据、内容或 Rust 会话。窄窗返回与侧边栏按钮直接发布 provider 状态，不再依赖 setState 强制刷新。
- 搜索、选中条目、选组使用统一内容导航；clearView 通过 resetSession 清除详情/临时侧栏，保留宽窗侧栏偏好，与迁移前行为一致。依照 Riverpod 官方 ProviderScope/Consumer/Notifier 生命周期方式接入；会话与草稿迁移尚未完成，不把 provider 接入等同于 B-07 完成。
- 静态分析无问题，Flutter 全套 254 项通过（/tmp/keeplune-b07c-analyze.log、/tmp/keeplune-b07c-tests-final.log）；新增作用域互不串状态、三宽度切换/退出临时分组及会话重置保留侧栏偏好测试。隔离 Release 构建、Mach-O 部署目标与 codesign 校验通过（target/b07c-navigation-build.log）。
- 实机打开只用于验证的 b06r-visible-icon 合成库，原生侧栏按钮隐藏后 AX 分组按钮消失，再次切换恢复；⌘F 搜索 forum 列表 2→1，选中条目后锁定回解锁页，重新解锁恢复空搜索/两条列表/未选中详情。未覆盖全部窗口尺寸或 VoiceOver，不替代 B-06 矩阵。源 KDBX SHA-256 保持原值，隔离应用正常退出，pgrep 确认停止，注销并移入废纸篓；正式应用未触碰。
- B-07c 勾选，固定顶层进度仍为 **28/37 完成、9/37 未完成**。

## 2026-10-29：窗口级命令分发收敛（B-07b）

- 在首批三个命令基础上，将打开、新建密码库、另存为、设置、Flutter 锁定和侧边栏接入同一类型化 registry。原生消息处理合并为命令映射；Flutter 快捷键、窗口按钮与菜单回调改为调用 registry。打开仍经过 mayLeave 的草稿保护，另存为冲突恢复和最近库打开保留带参数的专用流程，不改变业务事务。
- 侧边栏自适应切换抽出为单一执行函数；可用状态每次触发时读取当前会话/忙碌/编辑/离开状态。锁定仅要求组件存活，不被保存忙碌阻止；原生系统锁定继续直接撤销 Rust 会话，不绕经 Flutter。设置保留 macOS 独立窗口行为及其他平台编辑态保护。
- 扩展原生工具栏消息回归：新建条目写入草稿标题后，发送侧边栏、新建密码库、另存为消息，确认编辑器与原文字仍在、无另存调用。Flutter 静态分析和全套 251 项测试通过。本次无 Swift/ABI 或布局变化，未额外宣称 Release 实机覆盖；此前 B-07a 的实机证据仅覆盖其已记录路径。
- TASKS 取舍表及 frb-gap 同步当前实现，移除“仍只有 HostState JSON/ActionRegistry 未接入”的过期描述。Riverpod、条目/批量动作以及状态拆分仍缺，B-07 未通过；固定顶层进度 **28/37 完成、9/37 未完成**。

## 2026-10-29：统一搜索/新建/保存动作与原生草稿保存（B-07a）

- 新建 application/ActionRegistry 与类型化 AppCommand；搜索、新建条目和保存的可用状态及执行入口收敛。原生 findRequested/newEntryRequested/saveRequested、对应快捷键、条目工作区保存按钮与 Flutter 新建/保存入口走同一个 registry；业务状态仍归 Rust，不新增业务模型。
- 修复实际行为差异：原生 saveRequested 过去直接调用 save()，在 editing=true 时返回失败；现在与 ⌘S 一样提交活动条目草稿。Swift 菜单过去在编辑态统一禁用；interfaceState 新增 draftSaveAvailable，只用于宿主菜单可用状态，仍验证 selection、有效可写会话并在源切换/锁定时重置。保存进行中/加载/离开状态禁止重复发起，真正提交仍服从现有 Rust revision/epoch 合同。
- Flutter 静态分析与全套 251 项测试通过；新增原生保存消息确实提交一次字段编辑/一次磁盘保存、保存前后 draftSaveAvailable 更新，以及只读会话拒绝新建。隔离 Release 构建、部署目标检查、codesign 校验通过（target/b07-actions-build.log）。
- 实机复制 b06r-visible-icon 为 b07-actions-ui 合成副本，⌘N 进入新建工作区，填写合成标题后检查文件菜单：保存可用，其他受阻操作禁用；点击原生保存后工作区关闭、列表 2→3。KeePassXC CLI 独立解锁并列出恰好一个新增标题及两条原记录；原源库 SHA-256 不变。只证明该切片保存与独立重开，不代替完整字段语义/附件/P0 矩阵。验证应用正常退出、pgrep 确认、注销并移入废纸篓。
- Riverpod、其余动作和会话/导航/草稿状态迁移仍未完成；B-07 保持未完成。固定顶层进度 **28/37 完成、9/37 未完成**。

## 2026-10-29：Rust/C 与 Flutter 部署目标一致性（G-02g）

- 上轮 Release 中 FRB C wrapper/dart_api_dl 对象要求 macOS 26.5，而 Xcode 应用声明 12.0。新增 macos_build_environment.py 从项目中读取唯一一致的部署目标，run_macos.py 与 verify_desktop.py 将该目标显式传给 Cargo/Flutter，覆盖本机环境的不同目标值；没有改动固定 SDK 或应用最低系统声明。
- 构建增加 Mach-O 检查：otool 读取 LC_BUILD_VERSION/minos 和旧 LC_VERSION_MIN_MACOSX/version，拒绝没有最低版本证据或要求比目标更高的静态库成员/应用。当前静态库 701 个对象与最终可执行通过 <=12.0；实际用 clang 编译的 26.5 合成对象被明确拒绝。
- 隔离 Release 全部构建成功、codesign deep/strict 校验通过，target/g02-deployment-target.log 未再出现 was built for newer 警告；Python 三个脚本编译检查通过。新门禁在该产物上单独执行通过。未运行这份应用，注销后移入废纸篓；未覆盖正式应用。此检查只证明声明的构建目标一致，不证明 macOS 12 实机运行、全部依赖 API 可用或发布通过。
- 固定顶层进度仍为 **28/37 完成、9/37 未完成**。G-02g 勾选，G-02 保持未完成。

## 2026-10-29：搜索语义修复的真实 macOS 复验（B-06ab 后续证据）

- `python3 scripts/verify_desktop.py --build-only --isolation b06ab-search` Release 构建和 codesign 校验成功（target/b06ab-build.log）。仅打开 b06r-visible-icon.kdbx 合成库，⌘F 输入 forum 后列表 2→1，仅剩 Synthetic forum；清空后 ⌘L 回解锁页，原生主密码输入保留名称。
- **反证**：普通 Flutter 搜索输入在原生 AX 中仍只有“文本栏”，输入后只有 forum 值，没有“搜索条目”名称。249 项 Widget 测试证明的是 Flutter 语义节点，不证明 macOS NSTextField 代理正确。B-06ab 的实现保留，原生名称问题保持未解决，不新增完成项。
- 检查固定 SDK 3.47.7 自带 engine 源码：`FlutterTextInputSemanticsObject.mm` 的 FlutterTextField 初始化和更新路径未见将 AX node 的 kName 映射到 AppKit accessibilityLabel；这为下一步修复提供线索，不能单凭源码检查判定 VoiceOver 行为。后续需使用受支持的原生输入适配或经验证的 SDK 修复，不使用依赖私有 ivar 的运行时补丁。
- 构建还出现 C wrapper/dart_api_dl 对象 macOS 26.5 与应用部署目标 12.0 不一致的链接警告；发布兼容性仍需修正并验证。隔离应用已正常退出，pgrep 确认停止，注销后移入废纸篓；正式应用及数据未触碰。
- 固定顶层进度 **28/37 完成、9/37 未完成**。本轮完成真实反证收集，B-06 与发布门槛仍未通过。

## 2026-10-29：搜索输入名称与编辑节点合并（B-06ab）

- 搜索框外层此前同时设置 container 与 explicitChildNodes，把“搜索条目”标签与内部输入语义隔开。移除这两个边界配置，保留标签并让 Flutter 合并到编辑节点，不改视觉布局或搜索业务。
- 回归测试核对同一节点具有搜索名称、文本框标志及聚焦后的 setText 动作，避免只找到命名容器就误判输入可访问。修复前定向检查失败，修复后通过。Flutter 静态分析无问题、全套 249 项测试通过（/tmp/keeplune-b06ab-analyze.log、/tmp/keeplune-b06ab-tests.log）；未进行真实 macOS AX/VoiceOver 验收，不能据此宣称原生输入名称问题已全部解决。
- 本次是 B-06 的语义结构修复，固定顶层进度仍为 **28/37 完成、9/37 未完成**。

## 2026-10-29：编辑器空根分组标签与完整路径（B-06aa）

- 之前实机截图中编辑器分组按钮只有图标：workspaceGroup 为根 UUID 而非 null，旧逻辑直接使用 KDBX 空根名称。现在优先选非空完整路径/名称，空根回退“密码库根目录”，未加载的当前组沿用已知位置标签；嵌套同名分组不再只显示末级名称，长路径有完整提示。
- Widget 分别验证空根组与 Root/Parent/Shared 路径，Flutter 静态分析无问题、全套 248 项通过，隔离 Release 构建通过。实际打开空根合成库、进入编辑器，截图和 AX 均确认分组按钮显示“密码库根目录”；未修改草稿直接取消，源库与副本 SHA-256 均保持初始值。
- 验证应用正常退出、注销并移入废纸篓，正式应用未触碰。本次只有显示层变化；深层路径完整实机矩阵、VoiceOver 和 B-06 整体视觉验收仍未通过。固定进度 **28/37 完成、9/37 未完成**。

## 2026-10-29：模板标准字段删除与 C-06 收口（C-06q）

- 标准字段不再被模板锁定：统一字段菜单提供移除，自定义字段排序/移除合并到同一菜单；草稿可撤销/重做、全部模板字段移除后仍能创建空条目。Rust stage_entry 允许删除任意既有字段，仍拒绝带值/保护位的非法 remove、缺失字段和回收站编辑；一次历史保留原内容。C header 同步字段编辑合同，独立 remove_field 旧命令的自定义字段限制不变。
- Rust local-write 全套 88 项、Flutter 全套 246 项、静态分析、workspace clippy all-targets/all-features -D warnings、隔离 Release 构建通过。旧测试中的“Title 必须拒绝删除”断言已改为验证标准/自定义字段同时删除、原内容保留在同一历史；前次 Foundation 因该旧断言失败，新一轮 verify_foundation.py 已退出 0，日志 target/c06q-foundation.log。
- verify_atomic_edit_attachments.py --remove-standard-fields 通过 AES-AES 四凭据的拒绝旧 revision/无效附件、保存权限失败、锁定、加密草稿恢复和保存。KeePass 独立引擎逐项确认五标准字段在 KDBX 中不存在、恰好一次历史、完整剩余语义及二进制字节保持；XC 会在导出模型中补出五个空字段，验证明确区分这种归一化和实际 KDBX 字段缺失。默认原子附件四凭据回归也通过。
- 隔离 Release 真实窗口经字段菜单依次移除标题/用户名/密码/网址/备注，验证标题移除的撤销/重做后一次保存；独立 KeePass 引擎对实际 GUI 输出做相同的完整比较，合成源 SHA-256 不变。实机发现旧列表把缺失标题误标成“受保护的标题”，改用中性“条目”，最新 Release 重开后列表/详情均正确，自定义字段/TOTP 保留。两次验证应用均正常退出、注销并移入废纸篓，未触碰正式应用。
- 复核 C-06a–q 的当前代码、测试及独立客户端/实机证据，已无该实现项已知未完成条件；C-06 勾选。固定顶层总数 37，完成 **27→28**、未完成 **10→9**；完整 P0/Sandbox/VoiceOver 和发布验收仍保持未通过。

## 2026-10-29：已有条目 Flutter 原子附件保存（C-06p）

- 宽编辑器移除逐个 applyStagedAttachment，统一通过一次 edit 携带精确 revision 和 token 列表；Native 将字段/组/标签/附件增删交给同一个 Rust 候选，成功且 generation 有效时才清 token，废弃的 MethodChannel 单项应用方法已移除。候选失败保留可编辑草稿，写盘失败保留完整暂存显示并仅重试 save，空结果不能被当作编辑成功。
- 新 Widget 分别验证字段修改+移除旧附件+添加两个附件在候选失败和写盘失败后的重试；不会单独应用附件、重复编辑或丢 token。Flutter 静态分析无问题、全套 243 项通过；隔离 Release 构建通过。实际窗口一次保存上述操作，KeePassXC 重开逐项核对标题、两个当前附件字节、旧附件从当前移除且保留在新增历史、历史恰好 +1，其他字段/保护位/标签/图标保持，原合成源 SHA-256 未变。检查了实际草稿截图；隔离应用正常退出、注销并移入废纸篓。
- Foundation 新全量正在运行，日志 target/c06p-foundation.log；未把在运行命令记为通过。重新对照规格 §4.4 确认模板标准字段的删除仍同时被 UI 与 Rust 禁止，新增 C-06q 明列该缺口，C-06 不勾选。顶层总数不变，仍为 **27/37 完成、10/37 未完成**。

## 2026-10-29：已有条目原子附件编辑 Native/Swift（C-06o）

- 新增 kl_local_edit_with_attachments：有界 JSON 接收条目/精确 revision/字段/组/标签/移除列表，二进制沿用 KlNewAttachment 借用数组；所有输入只借用到同步调用结束，字段/附件在同一加密恢复候选发布。C header 与 Swift editEntry 同步维护；创建和编辑共享描述符验证，Native 单测覆盖空数组/空二进制、指针/长度边界、UTF-8 与借用无复制。
- verify_atomic_edit_attachments.py 在 AES-AES 的密码、组合凭据、密钥文件、空密码组合四种合成库通过：旧 revision/无效附件拒绝且状态不变，字段/标签/移除旧附件/添加两个附件只增加一次 revision 和一次历史；撤销保存目录权限后保存失败且磁盘仍为原字节；锁定拒绝旧命令，重新授权后从加密草稿恢复再保存。KeePassXC 独立重开核对字段/标签/三个当前附件的精确字节、原有语义与新增历史快照/顺序。只验证历史 XML/引用关系，未新增历史专属二进制字节的独立证明。
- Native local-product 12 项、Native all-targets/all-features clippy -D warnings、Swift 6 warnings-as-errors 编译通过；verify_create_attachments.py 四凭据回归也通过。未改 Flutter/MethodChannel，产品已有条目的新增附件仍走分步路径；下一步切换并验收实际保存与重试。固定进度 **27/37 完成、10/37 未完成**。

## 2026-10-29：已有条目原子附件编辑的 Rust 端口（C-06n）

- 新增 Domain 借用 EntryEdit（字段/目标组/标签/附件增删）与 Application 精确 revision 的加密恢复准备；未实现二进制编辑的适配器必须明确拒绝，不能忽略附件后返回成功。KDBX 在克隆前验证名称/重复/冲突和资源预算，字段、标签、附件替换/新增放进同一候选，预付二进制与历史引用重建的内存费用。
- 检查发现旧 C-06i 在字段历史快照之后又调用会追加历史的 change_entry_attachment，每移除一个附件多产生一条历史。现由 caller 创建一次原内容快照，vendor edit_entry_attachments_without_history 只改引用并重建当前/历史反向集合；旧二进制仍属于旧历史。同名替换必须显式移除原附件，不静默覆盖。
- Application local-write 89 项、KDBX local-write 87 项、vendor keeplune 19 项通过；新测试核对字段/标签/两个附件的一次历史、当前与历史字节/保护位、空附件、仅附件编辑、冲突时原库不变，以及错误 revision/不支持端口时不发布恢复草稿。workspace all-targets/all-features clippy -D warnings、Native local-product Release 编译和 verify_vendor.py 上游指纹还原通过。补丁保留固定 UPSTREAM.json，合并同一文件的重复 patch 段；verify_vendor.py 新增正向重应用后逐字节比较，也已通过。
- 本切片未改变 C ABI/Swift/Flutter；产品已有条目新增附件仍走旧的分步 staged 路径，需下一步接通新端口并独立客户端/实机核对。C-06 仍未通过，固定进度 **27/37 完成、10/37 未完成**。

## 2026-10-29：新建条目附件产品入口与实机保存（C-06k）

- 新建工作区启用“添加附件…”，没有选中既有条目时也可暂存；保存携带 token 列表，经 MethodChannel createEntry 交给 Native/Swift 同一 Rust 创建候选。仅在候选成功且代次仍有效时清除 Native token；候选失败保留暂存供重试，写盘失败保留完整只读草稿并仅重试 save，不再重复创建条目。没有新增独立保存按钮。
- 定向测试覆盖两个附件创建后写盘失败/重试只创建一次，以及候选失败/重试保留 token。首次测试失败是懒加载附件区和标题焦点自动滚动影响点击，修正为先结束标题输入、滚动并重新定位后通过；Flutter 静态分析无问题，全套 241 项测试通过。隔离 Release 构建与 Native all-features clippy -D warnings 通过。
- 隔离 Release 打开合成库，从未选择条目的状态经原生 Toolbar 新建、目录授权、系统文件面板添加两个合成附件并保存；实际列表 2→3。KeePassXC 独立重开确认恰好一条目标新条目、两个文件名与字节精确、无初始历史。检查了实际编辑器截图；界面自动化填写标题时以实际键盘输入和保存结果为准，未把 AX setValue 的表面值当成保存证据。验证应用正常退出、注销并移入废纸篓；正式应用未触碰。
- 上轮 Foundation 命令已退出 0，日志 `target/c06k-rust-foundation.log`；该命令不替代本次 UI 的 241 项测试与 Release 实机验证。C-06k 勾选，C-06 仍缺既有条目新增附件与字段同一候选；固定顶层进度 **27/37 完成、10/37 未完成**。

## 2026-10-29：Native/Swift 创建附件与独立重开（C-06k2）

- 新增 `KlNewAttachment` 借用描述符和 `kl_local_create_with_attachments`：只接受有界 create_entry JSON，检查数组/名称/数据长度，沿用原子加密恢复发布与 epoch/authority 撤销；C header 记录指针生命周期、错误与 lock_all 后 session 移除返回 InvalidHandle。Swift 同步借用所有 Data 缓冲区直到调用返回，二进制不经过 Flutter。
- `python3 scripts/verify_create_attachments.py` 通过 AES-AES 四种凭据：重名附件整体拒绝且 revision 不变；字段/标签/两个附件创建仅增加一次 revision；lock_all 后拒绝旧命令；从加密草稿恢复再保存，KeePassXC 重新认证并独立导出确认六字段、标签、空附件与非空附件精确字节、无初始历史，源文件未变。Swift 6 warnings-as-errors 编译通过。
- 首轮比较发现 KeePassXC XML 导出对不同二进制复用了 Ref=0，原有引用→摘要映射被新空附件覆盖；新验证先按条目/名称独立导出全部当前附件核对，再移除新增组并重新导出原有条目的比较池，避免引用冲突。该证据覆盖当前附件字节及原有 XML 语义/关系，不新增历史专属二进制字节的独立证明。
- 本次是 Native/Swift 桥接切片，尚未接通产品 MethodChannel/Flutter 新建附件，无 GUI/App Sandbox 验收；Foundation 全量另在运行。顶层仍为 **27/37 完成、10/37 未完成**。

## 2026-10-29：创建条目的 Rust 附件候选（C-06k1）

- `VaultMutation::CreateEntry` 可借用附件名称和二进制数据；KDBX 适配器在克隆前校验名称、重名、已有二进制总量与数量资源预算并预付分配，字段/标签/附件在同一候选中生成。新附件使用 Protected 内容，新条目不产生虚假旧版本历史。现有 Native JSON 创建入口仍传空附件，本次未改变 C ABI。
- KDBX local-write 全套 85 项测试通过：新增测试核对新条目与两个附件加密重开、空附件、精确字节、保护位、标签与无历史；无效名称、同名、超量和超大输入整体拒绝，原库保持不变。Native/Flutter 接入、KeePassXC 独立重开及恢复路径仍待完成，C-06k/C-06 不勾选。固定进度 **27/37 完成、10/37 未完成**。
- Native local-product Release 编译与最终创建定向测试通过，C-06k1 按切片范围勾选。Foundation 全量命令仍在运行，日志 `target/c06k-rust-foundation.log`；workspace 已通过，其余特性/Swift 与静态检查尚未全部返回，不作为本次已通过证据。接续先检查现有进程与日志，不重复启动同一验证。

## 2026-10-29：附件文件选择迟到结果撤销（C-06m）

- 关闭旧编辑器并重开后，先前文件选择返回的 token 现在立即按 token 丢弃，不会进入新草稿；macOS 宿主在打开 NSOpenPanel 前捕获 generation，面板期间会话变化后不再暂存。定向 Widget 验证关闭/重开路径，Flutter 静态分析无问题、全套 239 项测试通过，隔离 Release 构建与签名校验通过。真实系统锁定发生在文件面板期间的实机验证仍归 G-02。
- C-06 顶层仍缺新建条目附件和新增附件与字段同一个 Rust candidate，保持未完成。固定进度 **27/37 完成、10/37 未完成**。

## 2026-10-29：单个暂存附件撤销（C-06l）

- Native 新增按 token 丢弃暂存附件；Flutter 只在对应 token 成功撤销后移除草稿 chip。Widget 用两个合成附件验证移除第一个仍可保存第二个。`fvm flutter analyze` 无问题，238 项 Flutter 测试通过，隔离 Release 构建通过。
- 隔离 Release 实际打开合成库，在已有条目添加 `c06l-a.txt` 和 `c06l-b.txt`，移除前者后保存；KeePassXC CLI 独立重开保存后的 KDBX，确认只新增 `c06l-b.txt`，未新增 `c06l-a.txt`。C-06k 与新增附件未同字段进入单一 Rust candidate 仍待解决。顶层进度保持 **27/37 完成、10/37 未完成**。

## 2026-10-29：附件草稿取消保护与 C-06 重开（C-06j）

- 已有条目只暂存新附件或只勾选移除附件时，取消此前直接关闭；现纳入“放弃未保存的草稿？”判断。Widget 分别核对继续编辑保留暂存、确认放弃后 token 清空且不保存，以及仅移除附件时也提示。`fvm flutter analyze` 无问题，237 项 Flutter 测试通过；隔离 Release 合成库中真实勾选 `synthetic.bin`、取消、继续、再次取消并放弃，界面行为吻合。验证应用正常退出、注销并移入废纸篓，正式应用未触碰。
- 对照规格 §4.2/4.3/4.5 与现有实现，C-06 先前勾选过早：新建条目“添加附件…”被禁用；多个新增附件时移除一个会清除 Native 全部暂存 token，剩余 Flutter 草稿失效；新增附件与字段还不是同一 Rust candidate。C-06 已重开，并拆为 C-06k/l 后续任务。固定顶层分母仍为 37，因重开现为 27 完成、10 未完成；本次不把缺口隐藏在已完成项下。

## 2026-10-29：真实 ENOSPC 证据纠正与恢复（A-04e）

- 审核 `edit_synthetic_fixture` 发现旧版 `verify_enospc.py` 将正式 authorized-directory 保存放在卷外 `FixtureWorkspace`；空间耗尽时失败的是之后的 `rust-edited.kdbx` 验证输出，之前“正式保存路径已通过 ENOSPC”的结论无效，已从清单与阻碍文档撤销。
- 内部合成探针新增 `--authorized-enospc`：直接在满载 APFS 卷中的 `input.kdbx` 上执行正式 authorized-directory 保存，存储 fence 仅输出错误码，不输出数据库内容。脚本确认 errno 28、源库 SHA-256 不变；失败候选为 `.keeplune-transaction.new`。释放填充文件后，`--authorized-recover-enospc` 返回 `Aborted`，候选清除，只剩事务锁文件，源库仍与原哈希一致。限制仍是本地 APFS，不是 App Sandbox。
- `KEEPLUNE_CARGO_ARGS='--config config/cargo-china.toml' python3 scripts/verify_enospc.py` 通过；`python3 scripts/verify_foundation.py` 全量通过，日志 `target/a04-enospc-foundation.log`。仅内部合成探针与验证脚本改变，正式产品存储实现未变。

## 2026-10-29：单页条目列表收敛（B-06z）

- PRD 要求三栏列表保持平整、减少不必要的常驻命令。此前仅 2 条合成条目时底部仍显示两个禁用翻页箭头；现在单页只显示“2 个条目”，多页仍保留上一页/下一页。Widget 用 1 条和 101 条合成数据分别核对单页隐藏与第二页返回。
- `fvm flutter analyze` 无问题，Flutter 235 项通过。隔离 Release 打开合成双条目库，真实主窗口截图与 macOS AX 树均确认无翻页按钮、计数居中；这是 B-06 可见入口清理的一个切片，未替代完整视觉/VoiceOver 验收。
- 验证应用正常退出、注销并移入废纸篓；正式 `~/Applications/Keeplune.app` 未触碰。

## 2026-10-29：搜索入口辅助功能分组（B-06y）

- 隔离 Release 主窗口实际 AX 树原先只有无名称的搜索文本栏；`InputDecoration.labelText` 尝试不改变该事实，已撤回。为原有 `Semantics(label: '搜索条目')` 显式设置 `container` 与 `explicitChildNodes` 后，实机 AX 树出现“搜索条目”容器及其内的文本栏，搜索框视觉未改变。
- 此切片只证实搜索入口分组名称可被 macOS 辅助功能树读到；文本栏自身仍无独立名称，真实 VoiceOver 朗读和 Tab 焦点链未验收。B-06 与 V1 发布门槛保持未完成。
- `fvm flutter analyze` 无问题，234 项 Flutter 测试通过；隔离 Release 构建与合成库解锁实机通过。验证应用正常退出、注销并移入废纸篓，正式应用未触碰。

## 2026-10-29：V1 进度统计口径纠正

- 逐行核对 `TASKS.md`：顶层验收项共 37 项，已完成 28 项，未完成 9 项（A-04、A-05、B-06、B-07、F-03、F-04b、G-01、G-02、G-03）；`F-04b` 虽带字母后缀，仍是独立顶层项。10 月 29 日冻结时原有 10 个未完成顶层项，D-07 通过后剩 9 个。
- 此前报告的“142/10”“143/10”把累计子任务勾选数与顶层剩余数拼在一起，口径错误。今后只报告顶层的 `已完成/37` 与 `剩余/37`；子任务完成仅说明推进了哪个顶层项，不能被算作另一个 V1 验收项。本次仅修正文档口径，不宣称有新的产品功能通过。

## 2026-10-29：批量复制界面与 D-07 交互切片验收（D-07h）

- Flutter 批量详情工作区新增“复制所选”，右键已选条目菜单同步；回收站或空选择不显示。调用沿用已有目录授权、当前可见 UUID 校验和单次 Batch，结果提示“保存后生效”，不展示单条秘密详情。首次将入口放进列表工具行，Widget 在窄窗口发现右侧溢出 33 px；移到可换行的批量详情区后全量 234 项与静态分析通过。
- 隔离 Release 打开合成库副本，选中两条并复制，界面显示 4 个条目；通过文件菜单保存后，KeePassXC 独立导出/重开确认 4 个活动条目、4 个不同 UUID。未记录字段内容。隔离应用正常退出、注销并移入废纸篓。构建日志：`target/d07h-build.log`；Flutter 测试日志：`/tmp/keelune-d07h-flutter-final.log`。
- D-07 多选交互切片据此通过；ActionRegistry 与第 15 节完整 P0/Sandbox 验收仍属于 B-07、G-01/G-02，不能由此放行 V1。

## 2026-10-29：批量复制条目的 Rust/Native 事务底座（D-07g）

- 规格 §11 的 `copy_entry` 被限制在批量命令内；预验证 1–100 个不同的现有活动条目、上限与资源预算。每个副本在原分组获得新 UUID，复制当前字段及 Protected 属性、标签、图标、附件与当前元数据；不复制旧历史，新的创建/修改时间由数据库生成。一次 Batch 只生成一个加密 staged model，原库不变。
- 合成 Rust 测试核对两个来源变四条、Protected 字段与附件、原历史不进入副本、重复来源拒绝；Swift Native harness 及 KeePassXC 独立导出/重开 5 种批量模式通过：`target/d07g-batch.log`。Foundation 全量通过：`target/d07g-foundation.log`。
- Flutter 尚未提供批量复制按钮或操作反馈；D-07 与第 15 节 P0 总验收仍未通过。本次未访问真实用户密码库。

## 2026-10-29：密码生成随机性下界提示（B-06x）

- 随机密码在实际排除字符后的字母表上计算保守熵下界，先为每个启用的字符类预留一个字符位置，再按完整字母表估计其余位置；易记短语按固定 7,776 词表和词数计算。提示是策略估计，用户修改候选后不再适用。无效策略仍在读取熵之前拒绝。
- ABI10 将 `entropyBits` 与候选一起返回；C header、Swift 桥接及静态/动态 harness 同步。Flutter 在生成后显示下界，低于 50 位给出增加长度或可选范围的操作建议；切换模式或关闭弹层清除提示，不会自动写入草稿或密码库。
- Rust 定向测试通过；Flutter 全量 233 项与静态分析通过。Foundation 全量通过：`target/b06x-foundation.log`。隔离 Release 使用合成库实机显示六词短语“随机性下界：77 位”，关闭候选后草稿仍在，取消后库内仍为 2 个条目；未展示或记录短语内容。隔离应用已正常退出、注销并移入废纸篓。B-06 的完整视觉、真实 VoiceOver 和发布验收仍缺。

## 2026-10-29：易记密码短语（B-06w）

- 对照规格 §8，固定 EFF 2016 大词表（7,776 个唯一词），仓库副本由 SHA-256 锁定；Rust 使用系统 CSPRNG 两字节拒绝采样，每词独立、均匀选择，允许 6–12 词且默认 6。无效数量在熵读取前拒绝，采样上限、会话撤销与失败无部分输出沿用生成器合同。词表来源和验证见 `password-phrase-wordlist.md`。
- 主 ABI9 新增短语入口，C header、Swift 桥接和静态/动态 harness 同步。Flutter 字段旁弹层切换随机密码/短语，模式切换清除旧候选，短语仍先预览、明确使用后才写入草稿。合成库隔离 Release 实机确认“易记密码短语”、默认“6 个单词”和弹层完整显示；未展示或记录实际生成的短语。隔离应用已正常退出、注销并移入废纸篓。
- Rust 定向测试与 Flutter 232 项、静态分析通过。Foundation 全量验证记录：`target/b06w-foundation.log`。强度/随机性提示及 B-06 完整视觉/辅助功能验收仍缺。

## 2026-10-29：生成器排除字符的可读标题（B-06v）

- macOS 隔离 Release 实测发现 `InputDecoration.labelText`、外层 `Semantics` 和 `MergeSemantics` 均未让新输入框在 AX 树显示名称。改为位于输入框前的独立文本标题；实机 AX 树按阅读顺序显示“排除指定字符”文本、随后显示可编辑文本栏，截图确认弹层无裁切。
- Flutter 全量 231 项测试与静态分析通过，隔离 Release 构建通过；实验版与最终验证版应用均已正常退出、注销并移入废纸篓。文本栏本身仍无关联 AX 名称，真实 VoiceOver 朗读、焦点链和 B-06 总体验收仍未完成。

## 2026-10-29：生成器指定排除字符（B-06u）

- 对照规格 §8，Rust 将用户指定的可打印 ASCII 字符从选定字符类移除；排空任一选定类、超出 96 字节或非法字符时先于熵读取拒绝。C ABI8 新增带排除参数的入口，旧入口兼容；Swift 桥接和静态/动态 harness 同步，失败无部分秘密输出。生成仍只预览，明确点击使用后才填入草稿。
- Flutter 弹层增加指定排除输入和语义标签；非法输入禁用生成，Core 拒绝排空字符类时提示调整选项。隔离 Release 使用合成 KDBX，实机只选数字并排除 `0–9`，确认错误出现、无候选且“使用此密码”禁用；未记录生成结果。
- Rust 定向测试、Flutter 231 项与静态分析、Foundation 全量通过（`target/b06u-foundation.log`）。复测版隔离 Release 构建通过，但 macOS 实机 AX 树仍只显示无名称的文本栏，语义标签需要在 B-06 继续修复与 VoiceOver 验收。两个隔离应用均已正常退出、注销并移入废纸篓。易记密码短语、强度提示及 B-06 完整视觉/辅助功能矩阵仍缺。

## 2026-10-29：生成弹层 Esc 优先级（B-06t）

- 对照规格 §11，在弹层内建立独立焦点与按键处理：第一次 Esc 清除候选、撤销在途请求并将焦点返回入口；第二次 Esc 才交由工作区原有关闭动作。Widget 用延迟生成结果验证两次 Esc 的顺序、无草稿写入且无 Rust mutation。
- Flutter 静态分析和 229 项测试通过；隔离 Release 打开合成 KDBX，实机观察第一次 Esc 弹层消失但“新建条目”仍在，第二次 Esc 回到 2 条目主窗口。隔离应用正常退出、注销并移入废纸篓，正式应用未更新。Foundation 常规验证记录：`target/b06t-foundation.log`。

## 2026-10-29：密码生成器字段旁预览弹层（B-06s）

- 对照规格 §8，删除编辑工作区密码字段下方的展开式生成器，将入口放到字段旁。随机密码生成先只进入弹层候选；仅“使用此密码”更新草稿，保存仍由工作区明确触发。候选复制使用受保护剪贴板。关闭、取消、锁定或生成失败均不覆盖现有字段，在途结果由请求代次撤销。
- 弹层使用 `OverlayPortal` 锚定在字段旁，避免原 `MenuAnchor` 在滚动编辑区时自动关闭；右侧空间不足时向左展开。最小 900×640 窗口的左右边界有 Widget 断言。Flutter 全套 228 项与静态分析通过；隔离 Release 用合成 KDBX 打开新建工作区，实机确认入口位置、弹层内容和右侧无裁切，取消后条目数未变。未截图记录候选内容。隔离应用正常退出、注销并移入废纸篓，正式应用未更新。
- 当前仅随机密码策略；规格要求的易记密码短语、指定排除字符、合理强度/随机性提示、Escape 先关弹层，以及完整深浅色/辅助功能验收仍缺，B-06 和规格 §8 的总体验收不据此放行。Foundation 常规验证：`target/b06s-foundation.log`。

## 2026-10-29：可见自定义图标与详情容量（B-06r）

- 修复合成富内容 fixture：以 Python 标准库生成带有效 CRC 的 48×48 PNG。KeePassXC 将 XML 导入新的合成 KDBX 后独立导出，图标字节完全相同；源库未修改。
- 选中条目自定义 PNG 允许至 128 KiB，C ABI 详情 JSON 上限同步至 256 KiB；Swift harness 检查上限。Flutter 将 Base64 仅在选中时解码一次，损坏数据回退通用图标，切换/锁定清理字节并驱逐图像缓存。Rust 测试覆盖 48 KiB PNG 通过及超限回退，Flutter 静态分析和 228 项测试通过。
- 隔离 Release 实机打开新合成库，Inspector 显示蓝底白菱形自定义图标，锁定后 AX 树立即移除该图标与字段；截图只保留图标像素：`target/b06r-visible-icon-only.png`。两个隔离 `.app` 均已退出或未启动、注销并移入废纸篓。Foundation 全量通过：`target/b06r-foundation.log`，包含 Swift 静态/动态 ABI harness。

## 2026-10-29：Inspector 条目图标（B-06q）

- Rust KDBX 适配器向选中条目详情提供内置图标编号或不超过 24 KiB 的自定义 PNG Base64；不向列表批量复制图像。Flutter 在标题旁显示图标，详情操作排到下一行，切换条目或锁定时清除旧图标。C header 与 Swift harness 同步详情合同。超限或非 PNG 图像显示通用图标，完整自定义图标覆盖仍属 B-06。
- Rust 合成测试验证自定义 PNG、内置编号、超限回退及锁定后旧 token 拒绝；Flutter 静态分析、227 项测试通过，包含锁定清除及 150% 文本缩放无溢出。隔离 Release 打开富内容合成库，Core 确认投影类型为 custom，实机查看标题与操作布局并锁定，详情立即清除。该 fixture 自定义图像为 1×1，进一步核验发现 IDAT CRC 错误，实机因此显示通用回退图标；已修正 `verify_preservation.py` 以后生成的图像。隔离应用正常退出、注销并移入废纸篓。
- Foundation 全量验证通过：`target/b06q-foundation.log`，包括 Rust 多特性、Clippy 与 Swift 静态/动态 ABI harness。隔离 Release 构建通过；图标呈现的真实多尺寸视觉矩阵仍未验收。

## 2026-10-28：FRB 只读错误类型化（A-05n）

- `BridgeReadError` 枚举覆盖 CoreError 的稳定类别，不携带路径、字段或底层解析错误。HostState 与默认列表的 FRB API 改为结构化错误；Flutter 默认列表按错误类别给出中文操作说明，结构化业务错误不再悄悄回退旧分页。
- Rust Native 11 项、Flutter 226 项及静态分析通过。隔离 Release 构建通过；另在隔离构建副本把默认列表 host 改成无效句柄，合成库解锁后实机显示“密码库已锁定，请重新打开”与 0 条目，确认错误穿过 FRB 且没有被旧分页结果掩盖。探针仅在 `target/` 生成副本中，应用退出、注销并移入废纸篓；正式应用未修改。桥接初始化/传输异常仍有 MethodChannel 迁移期回退，其他业务路径尚未类型化。

## 2026-10-28：默认条目列表 FRB 分页（A-05m）

- `vault_native::api::entry_page` 以显式 host/session/epoch/offset 查询同一 CoreHost，返回只含条目 ID、标题、用户名的 FRB 结构体；Flutter 默认全库列表优先用此结果，查询代次、会话身份和 epoch 不匹配时不发布。搜索、分组、标签及本地收藏/最近的扫描仍沿用现有通道。
- Rust 阻塞查询测试分别在返回前执行 lock 与 shutdown，均拒绝迟到结果；Native 11 项、Flutter 225 项及静态分析通过。隔离 Release 合成库显示两条；另在隔离构建副本临时禁用默认分页回退，仍显示两条，确认真实 FRB 路径工作。隔离应用均正常退出、注销并移入废纸篓；正式应用未修改。生产代码仍保留异常回退，错误尚非强类型。

## 2026-10-28：FRB HostState 显式 host 路由（A-05l）

- macOS Swift 解锁返回实际 Rust host 句柄，Flutter 严格验证其为正值；类型化 FRB 同步改按该句柄查同一 HostRegistry，不再对已解锁会话使用“注册表首个 host”。
- Rust 双 host 测试确认查询各自成功，移除一方后该句柄报错而另一方继续可查。Native 10 项、Flutter 224 项及静态分析通过。隔离 Release 合成富内容库完成解锁、切换两条目详情和锁定；退出、注销并移入废纸篓。MethodChannel 异常回退仍在，因此实机界面本身不能证明每次查询命中 FRB；类型化错误及业务命令/在途撤销仍属 A-05。

## 2026-10-28：FRB HostState 结构化传输（A-05k）

- `vault_native` 从与 C ABI 共用的 HostRegistry 直接投影只读 `BridgeHostState`，FRB 生成 Dart 结构体。Flutter 同步路径优先按 `handle + epoch + unlocked` 比对生成类型，不再在 FRB 成功路径解析 JSON；异常时仍回退旧 MethodChannel。
- Rust Native `local-product` 9 项、Flutter 224 项、静态分析与隔离 Release 编译通过。隔离应用用合成库解锁、打开详情、锁定后恢复解锁页；应用退出、注销并移入废纸篓。此 UI 验证无法独立证明每次同步均命中 FRB，因为回退仍在。A-05 的明确错误类型、显式 host 选择、业务命令及在途撤销验收仍缺。

## 2026-10-28：批量选择空态收敛（B-06p）

- 进入批量选择但尚未勾选时，列表顶部显示“选择条目”和“取消”，隐藏移动、标签、回收站的不可用按钮；勾选后动作恢复。Inspector 仍遮蔽单条秘密详情。
- 定向 Widget、Flutter 全量 223 项与静态分析通过；隔离 Release 合成库实机复核空态和选中态，隔离应用已退出、注销并移入废纸篓。正式应用未修改。

## 2026-10-28：批量收藏按钮按状态收敛（B-06o）

- 批量详情只显示当前选择可执行的收藏动作：全未收藏仅“收藏所选”，全已收藏仅“取消收藏”，混合状态两项都可用。没有更改收藏的本地持久化合同。
- Flutter 全量 223 项测试、所改文件静态分析通过。隔离 Release 使用合成富内容库实机选择两条，确认未收藏时仅显示“收藏所选”，点击后仅显示“取消收藏”；隔离应用已退出、注销并移入废纸篓。正式应用未修改。

## 2026-10-28：Inspector 所属分组（B-06n）

- 对照 PRD §4.1，在条目标题下显示只读分组位置。详情中的 Rust `EntryLocation` 增加直接父分组名称，防止分组尚未分页时显示空白；已有完整路径优先。合成库根分组名称为空，实机首次验收发现空白后补充“密码库根目录”兜底，再次隔离 Release 实测显示正确。
- Rust 验证条目位置的分组 ID/名称与分组投影一致；Flutter 223 项测试及静态分析、Native `local-product` 测试通过。Swift Native harness 以三种合成凭据实际运行并检查位置名称，ABI/生命周期验证通过。隔离应用退出、注销并移入废纸篓。Foundation 全量结果沿用上一项 B-06m。

## 2026-10-28：Inspector 空字段收敛（B-06m）

- Rust 条目详情只读摘要新增 `empty`，不传字段内容；C header 与 Swift harness 同步。Flutter Inspector 隐藏空值行及无效按钮，编辑工作区仍保留原字段与显式读取路径。
- Rust `selected_fields_are_explicit_and_global_search_is_not_page_local` 测试通过；Flutter 全量 220 项与所改文件静态分析通过。隔离 Release 打开合成富内容库，实机确认空 URL、备注和自定义字段消失，非空用户名、密码及自定义受保护字段保留；隔离应用退出、注销并移入废纸篓。
- `python3 scripts/verify_foundation.py` 全量通过（日志：`target/b06m-foundation.log`），其中 Native Swift harness 已检查字段摘要只含空值布尔状态、不含字段内容。

## 2026-10-28：Inspector 状态提示收敛（B-06l）

- 对照 PRD 的信息密度和用户任务优先原则，移除未显示字段时常驻的“30 秒后隐藏”提示；用户主动显示字段后才呈现具体说明。
- Flutter 全量 219 项测试、所改文件静态分析、隔离 Release 构建通过。隔离应用打开合成富内容库，实机确认未显示字段时无提示、显示字段后出现；已正常退出、注销并移入废纸篓。
- 同屏发现空值 URL、备注和自定义字段仍各占一行并显示无效查看/复制按钮，记为 B-06m，下一步需要从 Rust 只读字段元数据判断空值，避免 UI 额外读取秘密。

## 2026-10-28：锁定后恢复状态修复（G-01a1）

- 复核清单后先处理 G-01a：`sessionLock` 保留原生加密草稿，而 Flutter `clearView` 清空 `recovery`，再次解锁会跳过恢复选择。新增会话锁定后的只读恢复检查，按现有 selection/generation 丢弃过期结果；无恢复工作区时返回普通解锁状态。
- 合成 Widget 验证锁定后再次解锁先出现“发现未保存的修改”，不会直接调用普通解锁。`editing_test.dart` 158 项通过，所改 Flutter 文件静态分析通过；隔离 Release 编译通过。
- 隔离 Release 打开 `tagged-rich.kdbx` 的新合成副本，选中两条、移除共同 `shared` 标签、锁定、解锁时选择“恢复修改”，重新授权同一目录后 File 菜单保存，dirty 清除。KeePassXC 独立导出当前条目：`Synthetic mail` 仅 `first-only`，`Synthetic forum` 仅 `second-only`；合成源仍分别为 `first-only,shared` / `second-only,shared`。隔离应用正常退出、注销并移入废纸篓。G-01a 验收通过。

## 2026-10-28：批量标签三态与编辑授权（D-07f）

- 标签管理对话框只读取 Rust 条目详情的直接标签，逐条计数呈现“全部拥有／部分拥有”，新输入标签显示“全部未拥有”；每次对一个标签的增减提交一笔 Batch。批量写入统一检查当前可见的已选 ID，并在首次修改前请求目录授权；取消授权的 Widget 测试确认零 mutation。
- 隔离 Release 用 KeePassXC 导入的合成富内容 KDBX 4.1 实测两条目三态。授权编辑目录后移除共同标签并从 File 菜单保存，KeePassXC 独立重开确认两条目的共同标签消失，各自独有标签保留，原合成源未变。`fvm flutter test` 217 项、所改文件静态分析通过；隔离应用正常退出、注销并移入废纸篓。
- 同轮早期复用试验副本时，锁定后再解锁并重复操作曾出现“文件状态已改变，请重新打开”，该副本未作为成功证据。全新合成副本的完整保存路径通过，但此时序仍列为 G-01a 待复现与判因。

## 2026-10-28：批量标签移除事务底座（D-07e）

- 新增 `RemoveTags` Domain/Native 命令；Rust Batch 对所选条目、唯一 ID 和标签输入先验证，再于单个克隆中移除指定直接标签、追加历史并一次加密保存。其他标签和原模型保持不变；不把受保护字段送到 Flutter。
- `vault_kdbx` 合成测试验证两条目共享标签移除、各自独有标签保留、历史与原库不变，并拒绝重复 ID；`vault_native --features local-product` 9 项通过。`scripts/verify_batch.py` 的 recycle/move/tags/remove-tags 四模式均经 Swift/Native 保存、KeePassXC 独立重开通过。此项仅是事务底座，批量标签三态界面仍未实现。

## 2026-10-28：批量收藏所选（D-07d）

- Native 新增一次性设置 1–100 个选定条目 ID 的本地收藏状态，先检查 ID 唯一性、长度及 4096 个上限，再写 UserDefaults；操作同步完成，锁定后的在途工作不会继续写入。Flutter 只提交当前可见列表中的已选条目 ID，并在批量工作区及右键菜单提供收藏/取消收藏。
- 隔离 Release 使用合成库实机选中两条，收藏后侧栏数量从 0 到 2，取消后归零；Widget 确认两条同时更新且没有 KDBX mutation。`fvm flutter test` 214 项、所改 Flutter 文件静态分析通过。隔离应用已正常退出、注销并移入废纸篓；正式应用未修改。

## 2026-10-28：列表右键选择规则（D-07c）

- 条目右键根据当前选择切换菜单：已选条目保留批量集合，未选条目退出批量态并打开该条目的单选详情。菜单复用已有单条与批量动作；菜单返回后检查操作代次和选择身份，避免过期动作落到新会话。
- Widget 覆盖两种右键路径；隔离 Release 合成库实机确认：选中两条后右键已选条目仍显示“已选 2”和批量菜单；取消其中一条后右键该未选条目显示其详情及单条菜单。`fvm flutter test` 213 项与所改文件的静态分析通过；隔离应用正常退出、注销并移入废纸篓。

## 2026-10-28：Edit 菜单与列表焦点全选（D-07b）

- macOS 原生 Edit 菜单过去只在 `NSTextView` 聚焦时启用“全选”，使 Flutter 列表上的 `⌘A` 被菜单拦截。现在已解锁时将全选命令转发 Flutter，并按实际焦点选择可见条目或调用文本框的 `SelectAllTextIntent`。
- 隔离 Release 合成库实机确认：列表焦点 `⌘A` 勾选两条可见条目，搜索框焦点 `⌘A` 仅选中搜索文字，未进入批量态。`fvm flutter analyze` 无问题，`fvm flutter test` 212 项通过。隔离应用已退出、注销并移入废纸篓。

## 2026-10-28：原生多选修饰键链（D-07a）

- CoreBridge 在现有本地鼠标事件监听中记录 `leftMouseDown` 的 Command/Shift，Flutter `Listener` 在该条目按下时读取并用于选择；保留 HardwareKeyboard 作为键盘/Widget 路径。异步结果服从 operation、搜索页请求和激活序号，锁定或换页后不发布旧选择。
- 隔离 Release 合成库实机：普通单选后 `⌘` 点击变成两条批量选择，再次 `⌘` 点击减成一条；普通点击后 `Shift` 点击选中可见范围，Inspector 只显示批量数量。AX 树也确认批量图标与操作有可读标签。`⌘A` 实机本轮未观察到变化，完整 §11 仍留 D-07。
- `fvm flutter analyze` 无问题、`fvm flutter test` 211 项通过。仅使用合成库；隔离应用已退出、注销并移入废纸篓，正式应用未修改。

## 2026-10-28：macOS 列表批量入口与遮蔽（B-06k）

- 对照规格 §11，移除 macOS 列表中常驻“批量选择”文字行，将入口放在唯一搜索框右侧；批量模式隐藏单条 Inspector 的秘密操作和字段。Widget 覆盖 `⌘` 加选、`Shift` 范围选择、列表焦点 `⌘A`，切换页时丢弃批量选择，避免隐藏项误操作。
- 隔离 Release 合成库实机确认图标入口可点击、批量工具出现、原单条秘密详情消失。实机自动化 `⌘` 点击仍是普通单选，尚无法证明原生修饰键链可靠，归 D-07。`fvm flutter analyze` 无问题、`fvm flutter test` 210 项通过；隔离应用已退出、注销并移入废纸篓。

## 2026-10-28：无显示名库的窗口切换（B-05c）

- 实机发现 `synthetic.kdbx` 无认证数据库显示名时，解锁后原生窗口仍是 520px 单栏、标题为应用名。`representedVaultName` 过去在名称为空时返回 nil，间接把“缺名称”当作“未解锁”。
- 原生窗口改以会话存在判断解锁状态；名称为空时使用文件名去扩展名，回传 Flutter 的标题也采用同一回退。隔离 Release 实测解锁后约 1120px 三栏、标题 `synthetic`，原生 Toolbar 出现；锁定后恢复紧凑解锁页。隔离应用正常退出、注销并移入废纸篓；正式应用未修改。

## 2026-10-28：收藏与最近使用跨页范围（D-06）

- 侧栏收藏与最近使用视图现在逐页查询 Rust 条目摘要（每次 100 条），以本地 UUID 元数据匹配全库结果；最近使用保持本地时间顺序，过滤后的数量和翻页按匹配结果计算。扫描期间显示加载状态，离开视图或锁定后的过期结果不发布。
- 合成 101 条目测试确认第二页收藏和最近使用不遗漏；`fvm flutter test` 206 项通过，`fvm flutter analyze lib/main.dart test/editing_test.dart` 无问题。尚未用真实 macOS GUI/Sandbox 验收，此限制保留在 G 阶段。

## 2026-10-28：跨 Agent 清单重审

- 以当前 `main`、`TASKS.md`、最新验证记录及源码复核：A-03、B-05、C/D/E 多项功能与 FRB 单静态库/HostState 传输已有新提交，旧的“未接入 FRB”“D 阶段缺标签/批量”等摘要已过时；已修正阶段表和交接快照。当前工作树另有未提交的 Native `copy.rs` 改动，本轮未触碰。
- `crates/vault_native/src/api.rs` 的 `host_state_any()` 仍返回 `Result<String, String>`，Dart `synchronize()` 再 `jsonDecode`，业务写入仍走 MethodChannel，因此 A-05 完整类型化合同保持未勾选，A-05j 仅表示 FRB 传输切片成功。`flutter_riverpod`/ActionRegistry 仍不在产品依赖和代码中，B-07 保持未勾选。
- 修正 `blocked-acceptance.md` 的过时断言：KeePassXC `db-create` 默认 3.1，但富 XML `import` 已可产生 4.1；四凭据与 XC 重存 18 组已有证据，全部 KDF/cipher 由 XC 原生生成的矩阵仍缺。
- 需求 §3.3 描述用户选择开启的快速解锁；现有 `biometric-decision.md` 明确 V1 禁用。F-04 只记录安全禁用决策，不代表 §3.3 已实现，新增 F-04b 作为未解决的产品差距。收藏/最近仅筛选已加载页，新增 D-06。当前优先队列转向 PRD 可见 UI、类型化桥/状态层和仍阻断发布的 Sandbox/P0 验收。

## 2026-10-28：HostState FRB 只读切片（A-05j）

- 之前挂起原因是 `flutter build` 未重建 native 静态库，App 仍链旧符号；`run_macos.py` 重建后 `hostStateAny()` 返回 78 B 快照。`synchronize` 优先 FRB、异常回退 MethodChannel；204 项测试、Release 构建通过。限制：首个 host、写入路径未迁移；A-05 按“一个垂直切片”勾选并保留限制说明。

## 2026-10-28：单静态库 FRB（A-05i）

- 把 FRB API 并入 `vault_native`，删除 `vault_bridge`；只保留一个 HostRegistry 与一个静态库。`bridgeAbiVersion()` 初始化/调用成功，App 正常启动。尝试 `hostState(handle)` 仍表现为启动挂起（无窗口），因此未接入 synchronize，不能声称 HostState 已迁移。A-05 不勾选。

## 2026-10-28：FRB 单静态库架构决策

- 记录 A-05i 决策：删除独立 `vault_bridge`，把 FRB API 并入 `vault_native`，只保留一个 HostRegistry；禁止双 staticlib 各带一份状态，也不再走未解析 C ABI。详见 `frb-shared-host.md`。本轮未迁移业务，A-05 不勾选。

## 2026-10-28：Native 改用共享注册表（A-05h）

- `vault_native` 删除自有 HOSTS，create/get/remove/drain 全部走 `vault_host::HostRegistry`；local creation/save-as owner 校验同步迁移。workspace tests、local-product tests、macOS Release 构建/启动通过。FRB 尚未读取该注册表，A-05 不勾选。

## 2026-10-28：共享 Host 注册表骨架（A-05g）

- 新增 `crates/vault_host::HostRegistry`，统一 create/get/remove/drain/len，测试通过；尚未替换 `vault_native` 内部注册表，也未让 FRB 依赖它。下一步必须一次只保留一个注册表，再迁移 HostState。A-05 不勾选。

## 2026-10-28：FRB HostState 直连仍不可用

- 再次生成 `hostSnapshot` 并启动探针：构建成功，但 App 启动后无窗口、无探针输出并保持存活，表现为 FRB 调用阻塞/挂起；已回退产品调用与生成 API。确认不能靠“未解析 C ABI 直连”迁移，必须把 Host 注册表抽成共享 crate，或让 FRB 只调用纯 Rust 共享服务。
- A-05 不勾选；无产品行为变更。

## 2026-10-28：FRB HostState 迁移暂缓

- 尝试让 `vault_bridge` 通过现有 `kl_host_snapshot` C ABI 读取同一 Host 注册表，避免第二状态源；启动探针无输出且进程退出，说明直接跨静态库调用尚不安全。已回退产品调用与生成 API，仅保留 header 对既有 `kl_host_snapshot` 的声明。A-05 不勾选。
- 下一步需把 Host 注册表抽到共享 crate，由 Native ABI 与 FRB 同时依赖，而不是用未解析/重复符号拼接两套状态。

## 2026-10-28：FRB 接入后全量验证

- `verify_release.py --full` 首次因生成 `frb_generated.rs` 未格式化失败；`cargo fmt --all` 后 fmt、workspace tests、Flutter 204 项、证据、clippy、Foundation 全通过。结果 `target/release-verification.json` passed=true。codegen 后必须执行 `cargo fmt --all`。

## 2026-10-28：FRB 静态库接入（A-05f）

- `libvault_bridge.a` 以 `-Wl,-force_load -Wl,-export_dynamic` 链接；`ExternalLibrary.process` 初始化成功，`bridgeAbiVersion()` 返回 1（探针日志确认后移除调试输出）。macOS Release 构建与启动通过。业务仍走 MethodChannel，HostState 未迁移；A-05 不勾选。
- 关键坑：静态库默认被 dead-strip，且主可执行文件需导出动态符号，`dlsym(RTLD_DEFAULT)` 才能找到 FRB 符号。

## 2026-10-28：FRB 代码生成通道（A-05e）

- 新增 `crates/vault_bridge`，接入 `flutter_rust_bridge 2.13`，codegen 生成 `apps/desktop/lib/src/rust/*`；`bridgeAbiVersion()` 编译通过，`target/release/libvault_bridge.a` 23 MB。Dart 依赖已写入 pubspec。
- 尚未把静态库加入 Xcode `OTHER_LDFLAGS`、未初始化 FRB、未迁移 HostState/业务路径；A-05 不勾选。

## 2026-10-28：FRB codegen 工具就绪

- 安装 `flutter_rust_bridge_codegen 2.13.0`，但尚未接入 crate/Dart 包/codegen/静态库；A-05 仍未勾选。记录 A-05e 步骤：先迁移 HostState 只读切片，双桥并存，验证 epoch 撤销后再删旧路径。
- 未改产品代码。

## 2026-10-28：类型化条目页（A-05d）

- 新增 `BridgeEntryPage`，严格校验 epoch/total/entries/id，`page()` 使用解析结果，畸形页拒绝；204 项 Flutter 测试通过。仍非 FRB，A-05 不勾选。
- 手写 JSON 边界继续收缩；Sandbox 仍受签名/provisioning 阻塞。

## 2026-10-28：Sandbox 签名诊断（A-04f）

- 新增 `check_sandbox_signing.py`：当前 harness 有 app-sandbox entitlement，但签名是 Apple Development、无 embedded provisioning profile，`sandbox_enforceable=false`。这解释了授权前仍可写目录、`outside_write_denied_before_grant=false` 的结果；需要 Developer ID 或嵌入 profile。A-04/G-02 不勾选。

## 2026-10-28：Apple Development 重签仍无法强制 Sandbox

- 用本机 `Apple Development: iamdennisme@gmail.com (BBLV984DGE)` 重签隔离 harness，`outside_write_denied_before_grant` 仍为 false，未显示面板；仅替换 ad-hoc 证书不足，需要 Developer ID/正确 provisioning 或修正 harness。期间正式 Keeplune 应用被打开过，未对其执行任何操作；含真实内容的截图已删除、未提交。A-04/G-02 不勾选。

## 2026-10-28：Sandbox harness 实测失败

- 用户选择授权实机验收；`verify_mac_core_save.py prepare` 成功，`select` 启动后隔离 harness 报告 `outside_write_denied_before_grant=false`，即授权前已能写目录，未形成真实 Sandbox 拒绝证据，随后自行退出。面板未可用。
- 根因未定；ad-hoc Sandbox 行为/签名环境可能未生效。A-04/G-02 仍不勾选，不能把该结果当作通过。

## 2026-10-28：真实 ENOSPC（A-04e）

- 在 40 MB APFS sparse image 中放 16 MB 附件合成库并填满卷；正式 authorized-directory 保存返回 `No space left on device (os error 28)`，源库 SHA-256 不变。`verify_enospc.py` 可复现。
- 限制：本地 APFS、非 App Sandbox；失败后无 `.tmp` 残留，但输出候选 `rust-edited.kdbx` 为零字节，需与产品目标路径清理核对。A-04 仍不勾选。

## 2026-10-28：类型化打开结果（A-05c）

- 新增 `BridgeOpenResult`，严格校验 name/selection/recovery/readOnlyNotice；open/openRecent 使用解析结果，畸形结果拒绝。测试 fake 补充 selection/recovery。203 项 Flutter 测试通过。仍非 FRB，A-05 不勾选。
- 手写 JSON 边界继续收缩，为 FRB 迁移准备模型。

## 2026-10-28：A-05b 后全量验证

- `verify_release.py --full` 再次通过：fmt、workspace tests、Flutter 202 项、证据索引、clippy all-features、Foundation。结果写 `target/release-verification.json`，无新的门禁失败。
- A-05 仍为 FRB 架构差距，不勾选。

## 2026-10-28：类型化解锁/编辑态（A-05b）

- 新增 `BridgeUnlockState`/`BridgeEditingState`，解锁和 `refreshEditingState` 使用严格解析；畸形结果拒绝。测试 fake 补充 selection/editable 字段。202 项 Flutter 测试通过。仍非 FRB，A-05 不勾选。
- 该切片继续缩小手写 JSON 边界，为 FRB 迁移准备可测试模型。

## 2026-10-28：全量发布验证复跑

- `verify_release.py --full` 首次在 `cargo fmt --check` 失败：标签筛选/分组标签改动未格式化；`cargo fmt --all` 后 workspace tests、clippy、Foundation、Flutter 全通过。说明发布入口确实能捕获格式问题。
- 结果写 `target/release-verification.json`，passed=true；201 项 Flutter 测试仍为基线。

## 2026-10-28：类型化只读 HostState（A-05a）

- 新增 `bridge/host_state.dart`：严格解析 generation/sessions/handle/epoch/unlocked，`synchronize` 用它判断当前会话是否仍存在；畸形/缺字段拒绝。仍为 MethodChannel，不是 FRB；`A-05` 不勾选。201 项 Flutter 测试通过。
- 该切片为后续 FRB 迁移建立可测试的 Dart 边界。

## 2026-10-28：Release 归档与清单（G-02f）

- 新增 `scripts/build_release_artifact.py`：构建 Release、`ditto` 归档、记录版本 0.1.0 (15)、bundle `dev.keeplune.desktop`、SHA-256、ad-hoc 签名、Sandbox。归档 `target/release-artifacts/Keeplune-0.1.0-15.zip` 13,508,438 B，`codesign --verify --strict --deep` 通过，SHA-256 `f3dfdbfd…`；未安装正式应用、未提交产物。
- 签名/公证、人工 GUI/Sandbox/VoiceOver 仍未完成，G-02 不勾选。

## 2026-10-28：FRB 合同差距记录（A-05）

- 核对规格：V1 指定 flutter_rust_bridge；当前实现是 Swift C ABI/MethodChannel + 手写 JSON，不是 FRB。新增 `frb-gap.md`，列出迁移门槛：bridge crate/codegen、只读垂直切片、epoch 撤销、双桥并存、回归后再删旧路径。A-05 不勾选，不能把手写通道称为类型化 FRB 合同。
- 无代码行为变更。

## 2026-10-28：XC 重存 KDF/cipher 矩阵（A-03l）

- 18 组 SDK 生成 KDF/cipher（AES/ChaCha × Argon2d/Argon2id × password/combo/keyfile）经 KeePassXC `db-edit` 重存后，产品 staged edit 与 XC 重开全部通过，源文件不变。结合 XC 4.1 四凭据，A-03 矩阵收口。
- 限制：KeePassXC CLI 不能选择 KDF/cipher，矩阵由 SDK 生成、XC 重存；empty-combo 仅默认 profile。A-04 F2 真实 Sandbox 仍开放。

## 2026-10-28：KeePassXC 4.1 四凭据矩阵（A-03k）

- 补全 empty-combo：XC `db-edit -p -k` 使用 `fixture-only\n\ny\n` 设置空密码；password/combo/keyfile/empty-combo 四种 4.1 均经产品 staged-field edit 与 XC 重开，4/4 通过、源文件不变。KDF/cipher 仍为 XC CLI 默认，完整组合仍缺。
- A-03 不勾选。

## 2026-10-28：KeePassXC 4.1 凭据矩阵（A-03j）

- 发现 `db-create` 写 3.1，但 `import` 富 XML 可生成 4.1；用该路径生成 password/combo/keyfile 三种 4.1 库，产品 staged-field edit 后 XC 重开标题正确、源文件不变。empty-combo 与 KDF/cipher 组合仍缺（CLI 无选项）。
- 新增 `scripts/verify_keepassxc_credentials.py`；3/3 通过。A-03 不勾选。

## 2026-10-28：人工授权阻塞清单

- 记录 App Sandbox 保存授权、VoiceOver Quickstart/自动化、真实 ENOSPC/竞态、KeePassXC 4.1 KDF 来源与签名公证的人工步骤和当前限制。尝试用 KeePassXC CLI import 生成 4.1 仍得到 3.1，确认 CLI 不能承担该矩阵；未提交不可用脚本。
- 这些项目仍未验收；G-02/A-03/A-04/B-06 不勾选。

## 2026-10-28：发布证据刷新（G-02e）

- 发布证据增加设置保存、冷启动重开、高对比 3 张截图，`verify_release_evidence.py` 校验 12 张图全部存在；`release-evidence.md` 同步。另确认 KeePassXC CLI `db-create` 默认写 KDBX 3.1，不能用于 4.1 来源矩阵；该矩阵仍需 GUI/其他来源。
- G-02 人工 GUI/Sandbox/VoiceOver/签名公证仍缺，不勾选。

## 2026-10-28：按标签筛选（A-03i）

- 新增 `kl_entries_by_tag`：按直接标签或任意祖先分组标签匹配，分页返回 EntrySummary；侧栏标签筛选清空分组以确保全库。Rust 测试覆盖 direct/shared/missing；Widget 覆盖输入、状态与查询。199 项 Flutter 测试、clippy、macOS Release 构建通过。
- 独立来源+产品操作同一 fixture、KeePassXC 来源完整 KDF/凭据矩阵仍缺；A-03 不勾选。

## 2026-10-27：分组标签编辑（A-03h）

- `RenameGroup` 增加可选 tags；分组对话框编辑分组标签并随重命名一次提交；GroupSummary 返回 tags。80 层库中重命名第 80 层并写入 `deep-tag/group-tag`，KeePassXC 重开确认标签，源文件不变。Widget 测试覆盖提交参数。198 项 Flutter 测试、clippy、macOS Release 构建通过。
- 按标签筛选、KeePassXC 来源完整 KDF/凭据矩阵仍缺；A-03 不勾选。

## 2026-10-27：分组标签继承呈现（A-03g）

- `EntryDetail` 增加 `inherited_tags`：Kdbx 沿父链收集分组标签，最近祖先优先去重，不写回条目；详情显示直接标签 chip 与“· 继承”chip。Rust 测试覆盖 `group-tag/shared/root-tag` 顺序与直接标签不变；Widget 覆盖两种 chip。197 项 Flutter 测试、workspace/clippy、macOS Release 构建通过。
- 分组标签编辑/按标签筛选、KeePassXC 来源完整 KDF/凭据矩阵仍缺；A-03 不勾选。

## 2026-10-27：列表方向键导航（B-06j）

- 非文本焦点下 `↑/↓` 在条目列表移动选择并加载详情；`EditableText` 聚焦时不拦截方向键。Widget 测试覆盖上/下切换。196 项 Flutter 测试、macOS Release 构建通过。
- 真实 VoiceOver/完整焦点链仍未验证。

## 2026-10-27：错误提示 live region（B-06i）

- 工作区保存错误与主窗口 MaterialBanner 加入 `Semantics(liveRegion: true)`，让读屏在错误出现时可主动播报；Widget 断言 `isLiveRegion` 标志，200 项 Flutter 测试通过。尝试启动 VoiceOver 时被 Quickstart/自动化权限阻塞，未实际验证播报，B-06 不勾选。

## 2026-10-27：设置保存/冷启动重开实机（F-03c）

- 隔离 Release 设置深色、紧凑、3 份备份，退出后重新启动；设置窗口仍显示深色/紧凑/3，容器 `KeeplunePreferences.v1` 存在。截图 `settings-saved.png`/`settings-reopened.png`。
- 设置变更由隔离自动化触发，不是人工点击；VoiceOver/焦点链辅助功能与快速解锁实际启用仍未完成，F-03 不勾选。

## 2026-10-27：发布验证入口（G-02d）

- 新增 `scripts/verify_release.py`：快速档串行执行 cargo fmt --check、workspace tests、Flutter analyze/test、发布证据索引；`--full` 追加 clippy all-features 与 Foundation；JSON 结果写 `target/release-verification.json`。快速档与 `--full` 档均通过（含 Foundation 749.5 s）。
- 该入口不替代人工 GUI/Sandbox/VoiceOver/签名公证；G-02 不勾选。

## 2026-10-27：生物识别决策（F-04）

- V1 明确不启用 Touch ID 快速解锁：没有 Keychain/Secure Enclave 主密钥包装、失败锁定/降级/撤销与安全评审；设置只显示设备能力与未启用说明，不调用 evaluatePolicy、不存生物识别密钥。新增 `biometric-decision.md`，列出启用前门槛。
- F-04 以“条件不满足、如实披露”收口；F-03 的设置保存/重开/辅助功能实机仍未完成。

## 2026-10-27：发布元数据与风险披露草案（G-02c）

- Release 元数据：bundle `dev.keeplune.desktop`、版本 0.1.0 (15)、arm64、ad-hoc 签名、Sandbox + 用户选择文件/bookmark、无网络。新增 `release-notes-0.1.0.md`，明确未签名/未公证、Sandbox/ENOSPC、VoiceOver、安全审计等发布前限制。
- 未安装正式应用到 `~/Applications`；构建产物仅用于元数据核对，用后清理。G-02 仍缺人工 GUI、Sandbox/ENOSPC、VoiceOver、签名公证与正式审计。

## 2026-10-27：高对比主题实机截图（B-06h）

- 隔离 Release 强制高对比主题打开合成库：搜索框 2 px 高对比描边、次要文字加深、三栏/TOTP 无溢出；截图 `target/b06-high-contrast.png`。该验证强制主题，不等同于 macOS 辅助功能 increase contrast 开关；真实 VoiceOver/键盘焦点链/旧入口清理仍未完成。
- 系统 entitlement 未改，隔离应用用后清理。

## 2026-10-27：安全/性能审计切片（G-02b）

- Release entitlements 仅 Sandbox、用户选择文件读写、app-scope bookmark，无网络；源码/`.app` 无测试凭据字符串，无 NSLog/os_log/debugPrint，主二进制仅链接系统框架。欢迎页 6 s RSS 131,840 KiB、CPU 0%、可执行 4.46 MiB、包 29.7 MiB。新增 `security-performance-audit.md`。
- 未安装 cargo audit、未做 Instruments/leaks、Sandbox 拒绝/ENOSPC、签名公证；G-02 不勾选。

## 2026-10-27：发布证据索引与特性门控修复（G-02a）

- 新增 `scripts/verify_release_evidence.py` 与 `release-evidence.md`：校验 9 张真实窗口截图、Foundation 日志、剩余 G-02 门槛。首次运行 Foundation 发现 `kl_local`/`VaultDocument` 的 `stage_edit_with_tags_and_removals` 实现缺少 `local-write` cfg，默认特性 workspace 测试无法编译；已加门控并 `cargo test --workspace --locked`、Foundation 全量通过。
- 证据索引校验通过（无缺图/日志）。人工 GUI、Sandbox/ENOSPC、VoiceOver、性能/安全审计、签名公证仍未完成；G-02 不勾选。

## 2026-10-27：历史撤销实机（C-07e）

- 隔离 Release 执行历史恢复→保存→再次恢复上一版本→保存；截图无可见布局变化，但 KeePassXC 导出确认最终条目全部字段值与原始库一致（Title/Notes/Password/自定义字段），历史版本计数按预期增长。C-07 的成功/失败/浏览/恢复/撤销实机证据齐备；点击由隔离自动化触发，不是人工操作。
- C 阶段实现项收口；真实人工 GUI、App Sandbox、VoiceOver 与 P0 证据仍归 G。

## 2026-10-27：历史恢复实机（C-07d）

- 隔离 Release 打开富历史库，历史对话框自动选择版本并确认恢复、保存；截图 `target/c07-history-saved.png` 显示恢复版本字段且无未保存标记。发现恢复/附件刷新后 `selectEntry({'id'})` 丢失摘要，统一改为 `selectRefreshedEntry`，Widget 历史测试新增详情标题断言。195 项 Flutter 测试、macOS Release 构建通过。
- 历史撤销实机仍未执行；C-07 暂不勾选。

## 2026-10-27：历史记录实机界面（C-07c）

- 隔离 Release 打开 SDK 富历史合成库并打开“历史记录”：2 个版本、每版 4 字段/2 附件、分页/刷新/关闭/恢复按钮正常渲染。截图 `target/c07-history.png`。历史恢复/撤销仍由 `verify_history.py` 24 组 Native/Swift + KeePassXC 覆盖，未在 GUI 点击。
- C-07 仅剩历史恢复点击/撤销实机；ENTRY 成功/失败实机已完成。

## 2026-10-27：保存失败草稿保留（C-07b）

- 隔离 Release 自动编辑标题并在保存阶段注入写入失败；工作区未关闭，标题/用户名/密码/自定义字段保留，显示“修改已保留，但尚未写入密码库…”，主按钮为“重试保存”，并提供“保留修改并关闭”。截图 `target/c07-failed2.png`。
- ENTRY-01/02 的实机成功/失败路径已覆盖；HIST-01/02 历史端到端实机仍未执行，C-07 不勾选。

## 2026-10-27：保存成功详情刷新（C-07a）

- 隔离 Release 自动打开合成库、编辑标题并保存；截图确认列表和详情标题同步为新值。过程中发现保存后 `selectEntry({'id'})` 丢失标题/用户名，详情回退“条目”；改为从刷新后的 entries 取完整摘要。Widget 测试覆盖。195 项 Flutter 测试通过。
- 保存失败不丢草稿仍由 Widget 覆盖，未做真实 GUI 故障注入；HIST 端到端实机仍未完成。

## 2026-10-27：附件新增与编辑同草稿（C-06 收口）

- Native `stageAttachment` 读取文件后只在内存暂存，不立即改动密码库；工作区显示待添加附件 chip，保存前一次 `applyStagedAttachment`，最后仍是单次 `save`。移除附件进入同一 `edit` candidate；取消/锁定时丢弃暂存。Widget 覆盖添加/应用/移除；`verify_attachments.py` 24/24 覆盖 Native 附件添加/导出/移除/历史/跨客户端。
- 新增附件不是字段 edit 的同一 Rust candidate，但保存前不落盘；该边界已记录。194 项 Flutter 测试、macOS Release 构建通过。C-07 实机验收仍未完成。
## 2026-10-27：设置窗口布局修正（F-03b）

- 设置窗口实际抓图发现 480×352 时底部安全说明被裁切；SettingsView 改为最小 520×520 顶部对齐，窗口内容 520×552，外观/备份/安全全部可见，快速解锁段可容纳。隔离 Release 抓图 `target/settings-window3.png`，macOS Release 构建通过。
- 设置保存/重开、辅助功能实测与快速解锁实际启用仍未完成；F-03/F-04 不勾选。

## 2026-10-27：附件移除与字段同草稿（C-06i）

- `edit` 新增 `removeAttachments`/`kl_local_edit_with_removals`：字段、分组、标签与附件移除在同一个克隆的 staged candidate 内完成，缺失/非法附件名整体拒绝；工作区显示附件 chip，标记后随保存提交。Rust 测试验证移除成功、原模型保持、缺失名称拒绝；Widget 测试验证 chip 选择与 `removeAttachments` 参数。
- 193 项 Flutter 测试、macOS Release 构建通过。附件**新增**同草稿、跨客户端附件移除验证仍未完成；C-06 不勾选。

## 2026-10-27：设置窗口快速解锁状态（F-03a）

- Native 设置窗口新增“快速解锁”段，使用 LocalAuthentication 的 `canEvaluatePolicy` 显示当前 Mac 是否支持生物识别，并明确 V1 仍要求主密码、尚未启用生物识别解锁。macOS Release 构建通过。
- 未调用 evaluatePolicy，未产生生物识别提示；真实 Touch ID 解锁、设置保存/重开与辅助功能实测仍未完成，F-03/F-04 不勾选。

## 2026-10-27：键盘焦点顺序切片（B-06g）

- Widget 在编辑工作区点击标题后按 Tab，EditableText 焦点进入密码字段，未跳过主登录字段；192 项 Flutter 测试通过。
- 该测试不替代 macOS 全窗口 Tab/Shift-Tab 焦点链、VoiceOver 或高对比实机。

## 2026-10-27：键盘快捷键切片（B-06f）

- 新增 Escape 关闭活动编辑工作区；Widget 验证 `Cmd+F` 聚焦搜索、`Cmd+L` 锁定回欢迎、`Escape` 关闭工作区且保留条目详情。191 项 Flutter 测试、macOS Release 构建通过。
- 真实 macOS 菜单命令、键盘焦点顺序与 VoiceOver 仍未实测。

## 2026-10-27：语义标签审计（B-06e）

- Flutter Semantics 测试在解锁后的条目详情与编辑工作区检查“收藏、附件、历史记录、锁定、撤销、重做、保存”语义标签全部存在；测试显式释放 SemanticsHandle，189 项 Flutter 测试通过。
- 该证据不替代真实 VoiceOver 朗读、焦点顺序、键盘全流程与 macOS 辅助功能实机。

## 2026-10-27：150% 文本缩放布局（B-06d）

- Flutter Widget 在 150% 文本缩放下分别以 1120×760、900×640 打开宽编辑工作区；保存按钮与标题字段可见，`tester.takeException` 为空，无 RenderFlex 溢出。188 项 Flutter 测试通过。
- 该测试是 Flutter 布局证据，不替代 macOS 系统文字大小/VoiceOver 实机；高对比实机截图、键盘全流程仍未验证。

## 2026-10-27：系统高对比主题（B-06c）

- `KeepluneApp` 从 PlatformDispatcher 读取系统 `highContrast`，在 `didChangeAccessibilityFeatures` 时刷新；高对比主题提高 `onSurfaceVariant`/`outline` 对比并把输入框描边改为 2 px。明暗两套主题单测通过。
- 187 项 Flutter 测试、macOS Release 构建通过。未修改系统辅助功能设置，因此没有高对比实机截图；文本缩放/VoiceOver/键盘全流程仍未验证。

## 2026-10-27：新建条目标签独立复核（C-06h）

- `management_smoke` 新的 create_entry 带 `synthetic-new-tag`；`verify_management.py` 在 24 个 KDF/凭据组合中让 KeePassXC 独立重开，确认新条目 `<Tags>` 含该标签，原库标准化比较、附件与源文件保持。24/24 通过。
- C-06 仍缺附件与字段同草稿；其他切片已完成。

## 2026-10-27：全屏布局实机复核（B-06b）

- 隔离 Release 使用 NSWindow 全屏（1512×897），自动打开合成富 4.1 库并选中 TOTP 条目。三栏布局、收藏/最近入口、批量选择按钮、顶部工具栏与分页均无溢出/裁切；截图存 `target/b06-fullscreen.png`。
- 该结论只覆盖全屏布局；高对比、文本缩放、VoiceOver、键盘全流程与旧入口清理仍未验证。隔离应用用后终止/注销/删除。

## 2026-10-27：草稿自定义字段排序（C-06g）

- 工作区自定义字段新增“上移/下移”，重排 `workspaceFields` 并立即记录撤销快照；标准字段顺序不动。Widget 测试验证移动后位置变化及撤销恢复。
- 186 项 Flutter 测试通过，macOS Release 构建通过。KDBX 字段为无序映射，排序是草稿/展示层行为；附件同草稿仍未实现。

## 2026-10-27：分组闭环与深层同名路径（D-02）

- `GroupSummary` 增加完整 `path`（root/…/name，≤64 KiB），分组列表 tooltip 显示路径。`deep_group_smoke.swift` 扩展为完整的重命名→同名→创建目标组→移动→移入回收站→恢复→保存闭环；KeePassXC 独立重开确认 82 个分组节点、两个 `Synthetic depth 40` 路径可区分、深层组位于 `SYNTHETIC_GROUP_CLOSURE_DEST` 下、源文件不变。
- `verify_deep_group_edit.py` 通过；`verify_recycle.py` 分组回收/恢复 24 场景仍通过；185 项 Flutter 测试、clippy all-features、macOS Release 构建通过。D 阶段实现项收口；真实 GUI 拖放/路径展示与 Sandbox 归 G-02。

## 2026-10-27：批量标签事务（D-04c）

- Batch 增加 `add_tags`：保留既有标签、逐条目校验 1–64 个唯一标签、每项 ≤128 字节，追加条目历史并执行历史上限；Flutter 批量栏“标签”对话框发送单个 batch。`verify_batch.py` recycle/move/tags 3/3，KeePassXC 重开确认两条目都含 alpha/beta；185 项 Flutter 测试、clippy all-features、macOS Release 构建通过。
- D-04 收口；批量选择仅当前页，真实 GUI/Sandbox 归 G-02。

## 2026-10-27：批量移动事务（D-04b）

- Batch 扩展 move_entry/move_group：先验证源/目标存在且目标未回收，在单克隆内移动，最后一次性 publish/save；失败丢弃克隆。Flutter 批量栏增加“移动”与目标分组对话框，发送单个 batch。`verify_batch.py` recycle/move 2/2，KeePassXC 重开确认两条目同目标；184 项 Flutter 测试、clippy all-features 通过。
- 批量标签仍未实现；批量选择仅当前页。

## 2026-10-27：批量回收站事务（D-04a）

- Domain/Structure 增加 `VaultMutation::Batch`：只允许 1–100 个唯一 entry/group 的 trash/restore/delete，先对原文档校验，再在单个克隆上应用，最后一次性 publish/save；失败不落部分结果。Native ABI 解析 `{kind:batch,operations:[...]}`；Flutter 列表提供批量选择/取消与“移入回收站/恢复”，发送单个 batch mutation。
- 验证：`verify_batch.py` 两条目一次 batch→一次 save，KeePassXC 重开确认两条目同组回收；Widget 批量选择测试通过；183 项 Flutter 测试、clippy all-features、macOS Release 构建通过。批量移动/标签与真实 GUI/Sandbox 仍未完成。

## 2026-10-27：撤销/重做与回收站边界（D-05）

- 重新运行 `scripts/verify_recycle.py`：24 个合成场景、192 份快照，覆盖回收站、恢复、缺失父级回退、永久删除、空回收站；KeePassXC 逐快照的 structure/protection/attachments 检查全部 passed。工作区撤销/重做已有 Widget 测试覆盖文本、字段增删、分组、标签、模板切换。
- 结论：D-05 的合成/跨客户端证据通过；真实 GUI 点击与 App Sandbox 仍归 G-02。D-04（多选批量事务）仍未完成。

## 2026-10-27：密码生成器安全验收（F-01）

- 生产熵源确认是 `getrandom::fill`；应用层拒绝采样与全候选拒绝，非法策略在读取熵前失败，锁定/关闭竞态不返回在途密码；Flutter 生成结果只填入当前草稿，不调用 apply/save。新增 `password-generator-acceptance.md` 记录范围、代码路径、测试命令与未覆盖项。
- `cargo test -p vault_application password` 4/4；Flutter generator 测试 4/4。未做 FIPS/统计认证，OS CSPRNG 仍是信任边界。

## 2026-10-27：最近使用本地元数据（D-03c）

- Native 按当前 vault sourceID 在 UserDefaults 保存最近 50 个条目 UUID（选择成功去重后置顶，不写 KDBX、不读字段）；Flutter 加载后侧栏“最近使用”按本地顺序过滤当前页，锁定/切换库清空。Widget 测试覆盖记录与过滤。
- `fvm flutter analyze` 无问题，182 项 Flutter 测试通过；macOS Release 构建通过。收藏/最近过滤仍是当前加载页；全库跨页过滤与批量事务另列。

## 2026-10-27：收藏本地元数据（D-03b）

- Native 按当前 vault sourceID 在 UserDefaults 保存收藏条目 UUID（不写 KDBX，上限 4096、单项 ≤64 字节）；Flutter 解锁后加载、详情星标切换、列表星标提示、侧栏“收藏”过滤本页，锁定/切换库清空。Widget 测试覆盖收藏、取消、过滤与空状态。
- `fvm flutter analyze` 无问题，181 项 Flutter 测试通过；macOS Release 构建通过。收藏过滤当前页而非全库；最近使用仍未实现。

## 2026-10-27：外部写入冲突（E-03）

- 新增 `conflict_smoke.swift` 与 `verify_conflict.py`：Native 首次创建分组并保存成功后，用外部字节直接替换当前文件；再次创建分组保存返回 `KL_CONFLICT`，外部字节原样保留、源文件不变，未静默覆盖。Flutter 既有取消/另存/重载/锁定与冲突保留测试继续覆盖用户恢复流程（FILE-01/02 的 UI 部分）。
- E 阶段实现项全部勾选；真实 GUI 中非协作外部写入、App Sandbox 权限/错误映射仍归 G-02。运行 `python3 scripts/verify_conflict.py` 通过。

## 2026-10-27：不同主密码备份恢复（E-02）

- `verify_restore.py` 新增 different-password：用 KeePassXC 将备份改为主密码 `backup-only`，当前库仍为 `fixture-only`；恢复只接受备份密码，替换后文件字节与改密后的备份一致，KeePassXC 用 `backup-only` 重开成功，恢复前高风险快照保留。矩阵 5/5（正常/不同密码/错误密码/损坏/只读目录）。
- 该切片验证“对应主密码校验 + 恢复前保护 + 恢复后可重开”，不覆盖外部客户端精确冲突注入、真实 ENOSPC、GUI 自动重开与 Sandbox。

## 2026-10-27：E-01 自动备份实现收口

- E-01 的自动化与 Native 合成验证已收口：默认开启、1/3/6/12 份、每日首次与高风险前快照、命名/索引/文件存储、浏览/大小、只读密码校验、恢复前安全快照、原子替换、自动重开、错误密码/损坏/只读失败/正常恢复矩阵与冲突 UI。
- 明确保留给 G-02 的风险：真实 ENOSPC、外部客户端在观察/提交间的精确冲突注入、真实 GUI 恢复后自动重开、App Sandbox 权限与失败重试。E-01 勾选不表示这些 P0 实机项通过。
- E 阶段仍在 E-02（历史快照恢复）与 E-03（外部修改冲突流程）；未完成。

## 2026-10-27：恢复冲突提示

- Flutter 恢复流程识别 Native `core_10`：显示“密码库文件已改变”，说明未执行替换，保留当前视图；其他失败仍显示写入失败。Native provider 的 expected-version commit 已由 authorized storage 故障测试覆盖；Widget 测试 mock Conflict 覆盖取消/提示路径。
- `fvm flutter analyze` 无问题，180 项 Flutter 测试通过。真实外部客户端在观察与提交间改写、ENOSPC、GUI 自动重开与 Sandbox 仍未实测。

## 2026-10-27：备份列表文件大小

- `BackupWorkspace::snapshot_size` 校验规范文件名/普通文件/≤32 MiB，`kl_backup_list` 返回 `bytes`；Flutter 备份列表显示“每日自动/高风险 · 2.0 KB · 文件名”。ABI 测试断言 bytes 等于实际密文长度；Widget 测试覆盖大小文本。
- `fvm flutter analyze` 无问题，179 项 Flutter 测试通过；clippy all-features 通过。外部冲突、真实 ENOSPC、GUI 自动重开与 Sandbox 仍未完成。

## 2026-10-27：恢复写失败矩阵

- 扩展 restore harness 的 `read-only-vault` 模式：解锁后把当前目录设为 0500，恢复在写入阶段被拒绝；当前文件字节不变，替换前的高风险快照仍保留，目录权限恢复。wrong-password/corrupt-backup/normal 继续通过，矩阵 4/4。
- 运行：`KEEPLUNE_CARGO_ARGS='--config config/cargo-china.toml' python3 scripts/verify_restore.py`。外部客户端在观察与提交之间改写造成的 Conflict、真实 ENOSPC、GUI 自动重开与 Sandbox 仍未覆盖。

## 2026-10-27：恢复失败矩阵（密码/损坏）

- 扩展 `restore_smoke.swift` 与 `verify_restore.py` 为三模式矩阵：正常恢复、错误密码、损坏备份。错误密码与损坏备份均在验证阶段拒绝，当前 `rust.kdbx` 字节不变、未创建恢复前高风险快照；正常模式仍完成替换、保留高风险快照并由 KeePassXC 重开。
- 运行：`KEEPLUNE_CARGO_ARGS='--config config/cargo-china.toml' python3 scripts/verify_restore.py`，3/3 通过。外部冲突、空间不足、真实 GUI 自动重开/Sandbox 仍未覆盖。

## 2026-10-27：恢复后自动重开

- 恢复成功后 Native 重新创建同一路径的读取 bookmark，调用 `openLocation` 重新注册 source；Flutter 使用返回的 name/selection 显示解锁页，而不是回到欢迎页。用户用该备份密码解锁后继续使用当前路径。Widget 测试覆盖二次确认→恢复→解锁页。
- `fvm flutter analyze` 无问题，179 项 Flutter 测试通过；macOS Release 构建与 `cargo clippy --all-features` 通过。真实 GUI 中 Atomic replace 后 bookmark 解析、自动重开与再次解锁尚未实机验证；E-01 未完成。

## 2026-10-27：Native 备份恢复实机验证

- 新增 `restore_smoke.swift` + `verify_restore.py`：两个不同合成 KDBX（当前库/待恢复备份），通过 `kl_backup_create` 建立规范备份，解锁当前库后调用 `NativeLocalWriteBinding.restoreBackup`。验证恢复后的 `rust.kdbx` 字节与备份完全一致、原 `input.kdbx` 不变、KeePassXC 独立重开成功、`backups/` 中存在恢复前 `-h-` 高风险快照、旧 session/source 已被锁定。
- 运行：`KEEPLUNE_CARGO_ARGS='--config config/cargo-china.toml' python3 scripts/verify_restore.py`，通过。该结果证明 Native/Swift 文件替换与快照路径，不覆盖 App Sandbox、外部冲突、恢复后自动重开或故障注入。
- E-01 剩余：恢复后自动重开/重新授权、冲突/损坏/空间不足故障矩阵、真实 Sandbox 与备份信息 UI；未完成。

## 2026-10-27：备份恢复闭环（实现切片）

- 新增 `kl_local_restore_backup`：定位并读取备份 → 用备份密码验证 → 为当前文件创建高风险快照 → 通过 AuthorizedFileProvider 以观测版本为 expected 原子替换 → 锁全部会话/source。密码错误、备份损坏、外部改变或备份写入失败都会在替换前中止。
- Swift `backupRestore` 在成功后 `reset()`；Flutter 恢复前要求无未保存草稿，二次确认后调用，成功清空当前视图并提示“备份已恢复，请重新打开密码库”。Widget 测试覆盖确认/恢复/回到欢迎页。
- 验证：179 项 Flutter 测试通过；macOS Release 构建与 `cargo clippy --workspace --all-targets --all-features -- -D warnings` 通过。**Native 真实文件恢复、故障注入、恢复后自动重开与 App Sandbox 尚未实测**，因此不能视为恢复已验收。
- E-01 仍缺真实恢复验收与恢复后行为；未完成。

## 2026-10-27：80 层分组的 Native 修改闭环

- 新增 `deep_group_smoke.swift`：用 Native/Swift 打开 Rust 生成的 80 层合成库，经 `kl_groups_page` 找到深度 80 的分组，执行真实 `rename_group` staged mutation、加密恢复、保存；脚本 `verify_deep_group_edit.py` 让 KeePassXC 独立重开后逐层核对 81 个节点，只有最深组名变为 `SYNTHETIC_DEEP_RENAMED`，源文件字节不变。
- 运行：`KEEPLUNE_CARGO_ARGS='--config config/cargo-china.toml' python3 scripts/verify_deep_group_edit.py`，通过。该切片验证 Native 深层分组修改与保存，不覆盖 UI 拖放/重命名、批量移动或未知扩展。
- A-03 剩余：标签编辑/继承、独立来源与产品操作同一 fixture、KeePassXC 来源多 KDF/凭据矩阵；未完成。

## 2026-10-27：深色模式实机截图与次要文字对比

- 用隔离 Release + 合成富 4.1 库（含 TOTP）实际打开并选中条目，浅色/深色各截三栏窗口：1120×812，原生交通灯/标题栏保留，单一搜索框，TOTP 面板正常。深色下发现 TOTP 倒计时与“点击查看”使用 `outline` 过低对比，已改为 `onSurfaceVariant`；复截图确认可读。
- `fvm flutter analyze` 无问题，178 项 Flutter 测试通过，macOS Release 构建通过；隔离 `.app` 用后终止/注销/删除，未触碰正式应用或用户库。深色是通过 `-AppleInterfaceStyle Dark` 启动参数在隔离应用中验证，不代表高对比/文本缩放/VoiceOver 矩阵已通过。
- B-06 仍缺高对比、文本缩放、VoiceOver、全屏/多显示器与旧入口清理；未完成。

## 2026-10-27：备份密码校验

- 新增 `kl_backup_verify`：读取私有备份文件，用提供的备份主密码经 `KdbxCodec` 解锁，只返回数据库名与条目总数；不改变当前会话、source 或选择，不输出字段/XML。Native `backupVerify` 通道与 Flutter 备份列表的“校验”流程接入；失败显示“密码不正确或备份已损坏”。
- 验证：Flutter 177→178 项测试通过（备份校验成功/关闭）；`fvm flutter analyze` 无问题；macOS Release 构建与 `cargo clippy --all-features` 通过。真实备份文件的 Native 校验和恢复替换流程尚未实机覆盖。
- E-01 剩余：恢复前当前版本安全快照、确认替换范围、写入后验证、真实 Sandbox；未完成。

## 2026-10-27：备份浏览列表

- 新增 `kl_backup_list`：从私有索引返回 `[{name,unixSeconds,kind}]`，手动备份排除、输出 ≤64 KiB。Native `backupList` 通道与 SwiftUI 设置窗口“浏览备份…”按钮接入；Flutter 对话框按时间列出每日/高风险备份，显示文件名，空状态提示。暂无解除备份密码/恢复操作。
- 验证：备份 ABI 测试覆盖 create→list 内容；Flutter 新增对话框列表/关闭测试；`fvm flutter analyze` 无问题、177 项测试通过；macOS Release 构建通过；`cargo clippy --all-features` 通过。
- E-01 仍缺备份解锁/只读检查、恢复前当前版本快照、替换范围确认与真实 Sandbox 验收。

## 2026-10-27：高风险备份与备份设置

- 高风险操作前快照：Swift 对 `delete_entry`、`delete_group`、`empty_recycle_bin` 与修改解锁凭据强制创建 high-risk 备份；备份失败取消操作并显示明确错误。每日保存 hook 与高风险 hook 共用 ABI/存储，默认开启。
- 偏好在原四字段基础上新增 `backupEnabled`（默认 true）与 `backupLimit`（1/3/6/12，默认 12）；旧 Preferences JSON 缺字段时迁移为开启/12，严格校验传输六字段与布尔类型。Native 设置窗口与 Flutter 设置对话框都提供开关与份数；保存 hook 读取偏好，关闭后不创建自动/高风险备份。
- 验证：`swiftc` preferences harness 通过（含迁移、冷启动、无效传输）；`fvm flutter analyze` 无问题、176 项 Flutter 测试通过；Native 高风险 ABI 测试通过；macOS Release 构建与 `cargo clippy --workspace --all-targets --all-features -- -D warnings` 通过。`verify_foundation.py` 正在后台复跑。
- 仍缺备份浏览/恢复 UI、备份信息展示、真实 GUI/App Sandbox 保存前备份与故障重试验收；E-01 未完成。

## 2026-10-27：Native 每日备份接线

- 新增 `kl_backup_due`/`kl_backup_create` ABI（UTF-8 私有根目录、16 位库身份、0–100 上限、≤32 MiB 密文、失败不保留句柄），`local-product` 同时启用 `backup-store`。Swift 保存前读取当前加密文件，按 `Application Support/Keeplune/Backups/<vaultID>` 检查当日是否已备份并创建；失败时抛出明确错误、取消保存。默认上限 12、尚未接设置 UI；高风险前快照未接线。
- `cargo test -p vault_native --features local-product` 新增 ABI 测试：due=1 → create → 密文文件字节匹配 → due=0。macOS Release 构建通过；`cargo clippy --workspace --all-targets --all-features -- -D warnings` 通过。隔离 App 自动保存因测试环境无目录写入授权未执行，故实际 GUI/App Sandbox 保存前备份仍需实机验收。
- E-01 剩余：高风险操作前快照、份数/关闭/目录设置、恢复浏览、备份信息 UI 与真实 Sandbox；未完成。

## 2026-10-27：自动备份文件存储

- 新增 `vault_storage::backup::BackupWorkspace`（feature `backup-store`）：私有 0700 目录、O_NOFOLLOW、0600、单文件 ≤32 MiB；自动/高风险快照写入后原子更新 `index.json`，再删除轮换项。索引损坏时拒绝静默重建；路径穿越、symlink、手动 kind 与非法名称均拒绝。重开索引与文件字节一致。
- 测试覆盖：8 天 snapshot + 高风险点保留、索引持久化/重开、symlink/路径拒绝、损坏索引阻断新增。`cargo test -p vault_storage --features backup-store` 通过，clippy 通过。
- 仍未接入 Native 保存前 hook、设置 UI 或恢复浏览；E-01 未完成。

## 2026-10-27：自动备份索引持久化

- 新增 `BackupIndex`：版本 1、库身份、上限与自动/高风险 descriptor 列表；`add` 拒绝手动、重复 sequence、错库或非法文件名；`prune` 复用 `rotation_keep` 并返回移除项；`encode`/`decode` 限制 64 KiB，解码拒绝版本/上限/条目数异常、手动/重复/错库/非法名称。测试覆盖索引往返、prune 保留高风险、重复/错库/手动/篡改拒绝。
- 仍无实际备份文件创建、索引落盘、Native 接线、设置 UI 或恢复流程；E-01 未完成。`cargo test -p vault_application` 8 个备份测试通过，clippy 通过。

## 2026-10-27：备份命名与每日首次判定

- `vault_application::backup` 增加 `BackupDescriptor` 与 `parse_backup_name`：自动/高风险备份文件名携带 16 位小写库身份、Unix 时间、kind（a/h）和 sequence；严格拒绝路径分隔符、手动 kind、大写/错误身份、额外后缀和超长名称，保证解析回原名。`daily_snapshot_due` 按 UTC 日判断当天是否尚未创建自动快照，缺失或未来时间视为需要。
- 6 个备份策略/命名测试通过；`cargo clippy -p vault_application --all-targets -- -D warnings` 通过。仍是纯策略层，未创建实际文件、索引文件或设置 UI；E-01 未完成。

## 2026-10-27：自动备份轮换策略

- 新增 `vault_application::backup` 纯策略：输入自动/高风险备份点，输出保留的 sequence。优先级为最新高风险保护点、最新点、近 7 天每日代表、较早每 7 天周代表，最后按时间补齐；手动备份永不进入轮换。上限 0–100，新库默认 12；去重且不超限。定向测试覆盖 limit=0/1、高风险不可丢、日/周分布和重复 sequence。
- 这是 E-01 的策略切片，未创建任何备份文件、索引、每日首次判定或设置 UI，也未接入 Native/Swift；不能视为自动备份已可用。`cargo test -p vault_application` 与 clippy 通过。

## 2026-10-27：TOTP 编辑的独立客户端验证

- 扩展 `edit_synthetic_fixture`/`verify_edit_move.py`：在同一次字段+分组编辑中加入 `otp` URI 并标记 `protected:true`。KeePassXC 2.7.12 独立重开确认 URI 精确值、`ProtectInMemory=True`、六个编辑字段、父组移动、历史 2→3、标签/附件/图标保持，源文件不变。
- 运行：`KEEPLUNE_CARGO_ARGS='--config config/cargo-china.toml' python3 scripts/verify_edit_move.py --totp`，通过。该切片只验证存储与保护位，不验证 KeePassXC 的验证码计算或界面展示（后者已有 RFC/领域/Widget 证据）。
- C-06 剩余：附件同草稿、字段排序、新建标签独立客户端核对；仍未完成。

## 2026-10-27：新建条目标签与标签对话框

- `create_entry` mutation 增加有界 `tags`；Native JSON 用 `#[serde(default)]` 保持旧输入兼容，结构 staging 在创建条目时写入标签。Flutter 标签编辑从内联表单改为对话框（`workspace-tags`），同时服务新建与编辑，避免标签区挤占密码生成器和备注；标签变更仍进入撤销快照并由一次 save 持久化。
- `fvm flutter analyze --no-pub` 无问题，176 项 Widget 测试通过；新增新建条目标签保存测试，标签-only 保存/无效标签/撤销测试继续通过。`cargo test --workspace --locked`、`cargo clippy --workspace --all-targets --all-features -- -D warnings` 与 macOS Release 构建通过；`verify_foundation.py` 完整通过。
- 仍缺：新建标签的独立 KeePassXC 创建/重开核对、附件、字段排序、TOTP 跨客户端实测；C-06 保持未完成。

## 2026-10-27：模板切换纳入草稿撤销

- 新建条目的模板切换不再清空撤销历史：切换前把旧模板/字段快照入栈，切换后把新状态入栈，撤销/重做可往返“登录账号 ↔ 安全笔记”等模板。历史仍受 60 步上限约束；保存/取消后清理。
- `fvm flutter analyze --no-pub` 无问题，175 项 Widget 测试通过；新增模板撤销/重做测试。该切片只改 Flutter 草稿状态，不涉及 Rust/KDBX 或 ABI。
- 仍缺附件、字段排序、新建条目标签和 TOTP 实际跨客户端操作；C-06 保持未完成。

## 2026-10-27：既有条目标签编辑与跨客户端保留

- `EntryDetail` 增加 `tags`（最多 64 个、单个 ≤128 字节、总 ≤2048）；宽编辑工作区显示标签 chip，可增删并纳入撤销快照。字段、目标分组和标签可一次 `edit` 提交，空字段+标签变更也允许；清空标签会写回空标签列表。Native 新增 `kl_local_edit_with_tags`，严格校验唯一性、分号和控制字符；旧 `kl_local_edit`/`kl_local_edit_in_group` 保持兼容。
- `fvm flutter analyze --no-pub` 无问题，174 项 Widget 测试通过；新增标签-only 保存、无效标签阻断、标签撤销测试。`cargo test --workspace --locked`、`cargo clippy --workspace --all-targets --all-features -- -D warnings`、macOS Release 构建与 `verify_foundation.py` 通过。
- `verify_edit_move.py --tags`：KeePassXC 重开确认标签替换为 `synthetic-edited`、`合成`，同时字段编辑、父组移动、单次历史和附件/图标保持，源文件不变。
- 仍缺：新建条目时设置标签、模板切换撤销、附件同草稿、字段排序，以及真实 GUI 跨客户端标签操作；C-06 保持未完成。

## 2026-10-27：编辑工作区 TOTP 输入与校验

- 宽编辑工作区可在新建/编辑时添加 `otp` 字段；该字段显示为“一次性密码 (TOTP)”，沿用 Protected 掩码/查看控件。保存前调用新的无会话 ABI `kl_totp_validate` 校验 `otpauth://totp/` URI；无效时显示“一次性密码 URI 无效”并保留草稿，有效时以 `protected:true` 写入。Native 返回 `{valid,algorithm,digits,period}`，不包含 URI/秘钥；领域 `TotpAlgorithm` 增加稳定名称。
- `fvm flutter analyze --no-pub` 无问题，172 项 Widget 测试通过；新增测试覆盖添加 TOTP 后自动保护并一次保存、无效 URI 阻断保存。`cargo test -p vault_native`（含 ABI JSON/不泄露 secret 测试）、`cargo clippy --workspace --all-targets --all-features -- -D warnings` 与 macOS Release 构建通过；`verify_foundation.py` 完整通过。
- 仍缺 TOTP 字段在真实跨客户端库中的编辑往返、二维码导入、URI 存储时区分 `otp`/`TOTP Seed` 兼容路径，以及字段排序/附件/标签同草稿；C-06 保持未完成。

## 2026-10-27：宽编辑草稿撤销/重做

- 宽编辑工作区增加草稿快照历史：字段值、Protected 标记、新增/移除状态、目标分组和当前模板；最多保留 60 步。文本输入 350 ms 合并为一步，分组切换和字段增删立即入栈；撤销/重做按钮在标题栏，保存中或已暂存时禁用。切换模板、保存成功、取消/关闭会清理历史；模板切换本身作为新的历史起点，不跨模板回退。
- `fvm flutter analyze --no-pub` 无问题，170 项 Widget 测试通过；新增测试验证文本修改的撤销/重做、分组修改与文本历史的先后顺序。macOS Release 构建通过，构建产物用后清理。
- 仍缺附件、标签、TOTP 编辑、字段排序及模板切换的撤销；未做真实 GUI 键盘 `⌘Z`/`⇧⌘Z` 验收（当前只提供按钮），也未做跨客户端验证。C-06 保持未完成。

## 2026-10-27：条目编辑与分组移动合并为单次操作

- Rust Core 增加 `stage_edit_in_group`/`edit_prepare_in_group`/`edit_prepare_recoverable_in_group`：目标组在 staging 前校验（存在、非回收站、非回收站条目移出），字段替换/删除后在同一 staged model 内 `move_to`，只追加一次历史快照；同组移动视为普通编辑。Native 增加 `kl_local_edit_in_group`，保留旧 `kl_local_edit` 的数组合同，C header 与 Swift `LocalWriteBinding` 同步。
- Flutter 宽编辑工作区对既有条目也显示分组选择器；字段有改动时一次 `edit` 带 group，只有分组变化时一次 `move_entry`，两种情况都只调用一次安全 `save`。新增 Widget 测试：一次 edit+move、仅 move、保存失败后“重试保存”不重复 edit、取消组移动恢复草稿或确认丢弃。`fvm flutter analyze --no-pub` 无问题，167 项测试通过；`cargo test`、`cargo clippy --workspace --all-targets --all-features -- -D warnings` 与 macOS Release 构建通过。
- 新增 `verify_edit_move.py`：KeePass 官方引擎创建富 4.1（条目在“Nested 合成”、回收站含另一条），Rust 产品 staged 编辑把条目移到根组并修改六个字段；KeePassXC 2.7.12 重开确认父组变化、历史 2→3、字段/标签/Password 与自定义 Protected/附件/图标保持，源文件字节不变，Core 可重开输出。
- 补充分组移动路径的冲突与锁定测试：保存冲突进入安全恢复、取消后保留未保存状态；编辑在途收到 `locked` 后迟到结果不触发保存。Flutter 全套 169 项测试通过。真实 GUI 单击“保存”后的 KeePassXC 独立核对仍归 C-07/G-02；C-05 的实现与自动化验证已完成。

## 2026-10-27：TOTP 实机验证与锁定保留当前库

- 用 KeePassXC 2.7.12 把含 `otp` URI、标签、受保护字段、附件与历史的合成富 XML 独立导入为 KDBX 4.1，放入隔离应用的私有临时目录。隔离 Release 通过同一 Native/Core 路径打开并解锁，实际窗口从 520×652 切换到 1120×812，Inspector 显示 8 位验证码与“15 秒后更新”；`otp` 不再作为普通字段出现。截图 `target/visual-otp-mail.png`。
- 修复锁定语义：此前 `lock` 调用 `reset()`/`kl_host_lock_all`，会关闭 source 并回到欢迎页。新增 Core `lock_sessions`（只清 sessions/saves，保留 source 与有界密文）和 `kl_host_lock_sessions` ABI；Native `sessionLock()` 保留读取授权、keyfile、workspace 与 selection，Flutter 保留库名、source 与密钥文件模式。真实合成库锁定后窗口回到 520×652、显示“解锁密码库 / synthetic-otp”和主密码框；再次输入主密码后无需重新选择文件即回到 1120×812，验证码刷新且出现“5 秒后更新 · 即将更新”。截图 `target/visual-v2-locked.png`、`target/visual-v2-reunlocked.png`。
- `cargo test -p vault_application`（含新增 `lock_sessions` 重解锁测试）、`cargo test -p vault_native`、`cargo clippy --workspace --all-targets --all-features -- -D warnings`、`fvm flutter analyze --no-pub`、163 项 Flutter 测试与 macOS Release 构建通过。隔离 `.app` 用后终止、注销并删除；未触碰正式应用或真实用户库。
- 仍缺全屏/多显示器、持续手动缩放、深色/高对比/文本缩放/VoiceOver 截图矩阵；B-06 与 G-02 保持未完成。

## 2026-10-27：TOTP Native 与 Inspector 切片

- `vault_application` 新增 session-bound `entry_totp`：在同一 revision 快照内读取条目 `otp` 字段并解析，响应只含 code/digits/period/expires_in/epoch/revision；URI 和秘钥不进入响应，缺失/非法字段与锁定 token 均拒绝。Native 增加 `kl_entry_totp`（JSON <=1024 字节，URI/秘钥不出 Core，`unix_seconds=0` 用系统时钟），同步更新 C header 与 Swift `CoreBridge` 的 `totp` 通道。
- Flutter Inspector 在存在 `otp` 字段且条目不在回收站时显示验证码、倒计时和“即将更新”提示；复制使用受保护剪贴板，`otp` 不再作为普通字段显示；切换条目、锁定、生命周期恢复会取消/重建计时器并清除旧码。`fvm flutter analyze --no-pub` 无问题，163 项 Widget 测试通过（含 TOTP 显示、复制、锁定清除）。`cargo test -p vault_application -p vault_domain`、`cargo test -p vault_native` 与 macOS Release 构建通过；`verify_foundation.py` 已在本轮 F-02 前后分别通过。
- 仍缺真实 KeePassXC 创建 `otp` URI 后经 Native 计算并在实机界面核对的端到端证据，未做 KeePass 引擎计算对照；F-02 保持未完成。TOTP 面板的深色、高对比、文本缩放与 VoiceOver 实机验收也未完成。

## 2026-10-27：Rust 领域层 RFC 6238 TOTP

- 新增 `vault_domain::totp`：严格解析 `otpauth://totp/` URI，支持 SHA-1/SHA-256/SHA-512、6/8 位、1–300 秒周期、百分号编码 label/参数和 Base32 秘钥（允许常见空格与 padding）；拒绝 HOTP/`counter`、HTTP、缺失或重复 secret、非法算法/位数/周期与非法 Base32。秘钥保存在 `Zeroizing` 缓冲，`Debug` 只显示 `[redacted]`，不引入日志。
- `code_at(unix_seconds)` 返回当前验证码、位数、周期和剩余整数秒（`1..=period`）；RFC 6238 的 6 组官方时间点 × 3 种算法全部精确通过，6 位取模与周期边界/倒计时另有定向测试。解析器未知查询参数忽略以保留前向兼容，但不会改写源 URI。
- 新增 `hmac 0.13`、`sha1 0.11`、`sha2 0.11` 直接依赖并更新 `Cargo.lock`。`cargo test --workspace --locked`、`cargo clippy -p vault_domain --all-targets -- -D warnings` 通过。该切片只有领域计算，尚无 Native/Flutter 暴露、KeePassXC 实际 URI 计算往返、界面倒计时/复制或锁定撤销；F-02 仍未完成。

## 2026-10-27：macOS 紧凑欢迎窗口与状态驱动布局

- 欢迎/解锁状态改用原生紧凑窗口：启动即 520×620 logical px，最小 440×520，隐藏 Toolbar；解锁后恢复标准 1120×760 与 700×600 最小尺寸并显示 Toolbar。紧凑窗口尺寸不写入 `KeepluneMainWindow` autosave，锁定不会覆盖用户偏好的三栏窗口几何；解锁时优先恢复已保存的标准 frame，异常或过窄时回退默认尺寸。判定使用 Rust 会话状态 `representedVaultName`，不新增 Flutter 状态通道。
- `fvm flutter analyze --no-pub` 无问题，全套 162 项 Widget 测试通过；macOS Release 构建与签名通过。实际启动构建产物后用 CGWindowList 测得窗口 520×652（含标题栏）；截图 `target/compact-welcome.png` 确认深蓝图标、居中欢迎内容、标准交通灯与标题栏，Toolbar 未显示。界面验证后已正常终止应用、注销并删除构建 `.app`，未接触正式应用或用户密码库。
- 另用隔离构建把 `representedVaultName` 注入合成名称，走同一 `applyWindowLayout`/timer 路径：标准状态实测 1120 宽，撤回后回到 520×620，进程全程存活。此前四次 `SetupRenderPass` 崩溃报告均来自旧的窗口切换尝试；本轮最小实现下启动、纯 resize、Toolbar 显隐和状态切换均未复现崩溃，但未改动 Flutter engine，不能据此宣称 Impeller 崩溃已从根因修复。
- 仍缺真实合成库解锁/锁定后的 Flutter 内容截图、重复缩放与全屏/多显示器、深色/高对比/文本缩放验收；B-05 保持未完成。本机无辅助功能授权，无法自动输入主密码，后续实机验收需用户在场或授予权限。

## 2026-10-27：KeePassXC 来源富内容库的产品编辑保留

- 新增 `verify_keepassxc_edit_preservation.py`：KeePassXC 2.7.12 将 Rust 合成富 XML 独立导入为 KDBX 4.1（含 `otp` URI、条目/分组标签、Protected 自定义字段、自定义图标、删除对象、共享附件与历史）；随后用 `vault_storage` 的 staged-field 产品路径修改目标条目的 Title/UserName/Password/URL/Notes/自定义字段，加密写出新文件。KeePassXC 重新认证并导出后，TOTP URI（含所属条目 UUID）、条目/分组标签、Protected 值与 `ProtectInMemory`、密码保护位、自定义图标、删除对象、当前附件字节和历史数量/顺序全部保持；六个字段为预期新值，语义比较无多余差异。Rust 有界读取再开输出、原源文件字节不变。
- 运行：`KEEPLUNE_CARGO_ARGS='--config config/cargo-china.toml' python3 scripts/verify_keepassxc_edit_preservation.py`，一次校准命中 10,344,828 AES 轮，通过。该切片只覆盖 AES-AES + 密码一种配置；TOTP 仅验证 URI 存储，不验证验证码计算、6/8 位算法或锁定撤销。未知扩展仍由独立拒写探针覆盖，不能据此放行真实用户库覆盖写入。
- 新增 `interop-matrix.md`，把深层分组、Protected 字段、附件、历史、TOTP、回收站、标签、未知扩展八类 fixture 的读取/修改/写入/独立重开状态、结论与缺口集中列明。剩余缺口：80 层分组修改、产品标签编辑与 4.1 分组标签继承、同一 fixture 上的“独立来源 + 产品操作”、KeePassXC 来源的完整 KDF/凭据矩阵，以及 F2 故障恢复门槛。

## 2026-10-27：正式 Native/Swift 合成编辑保存复验

- 复跑 `KEEPLUNE_CARGO_ARGS='--config config/cargo-china.toml' python3 scripts/verify_edited_preservation.py --local-product`：24 组 KDF/密文/凭据组合通过，Rust/Native/Swift 路径编辑六个字段（含受保护密码和自定义字段）并追加一次旧版本历史；KeePass 独立引擎精确比较、重新保存，KeePassXC 重开核对编辑语义和当前附件字节。所有独立源文件保持原样。编辑候选及恢复封套各覆盖 48 个故障点。
- 报告明确 `actual_app_sandbox_or_gui=false`；验证范围也未包含 Native 联合 fence、完整生产写入资格、资源/安全/性能门槛。故此只完成 A-04a 窄切片，A-04 和 F2 放行仍未通过；不得因此增加真实用户库覆盖写入路径。

## 2026-10-27：KeePassXC 创建的回收站往返保留

- 新增 `verify_keepassxc_recycle.py`，只在临时合成库运行 KeePassXC `rm`，确认其产生真正的回收站组、UUID 和条目的 `PreviousParentGroup`。Rust 有界读取并另存新 KDBX 后，由 KeePassXC 独立重开；回收站身份与原分组引用不变，规范化 XML 完整语义比较无差异，源文件字节不变。运行：`KEEPLUNE_CARGO_ARGS='--config config/cargo-china.toml' python3 scripts/verify_keepassxc_recycle.py`，通过。
- 本切片验证独立客户端来源的回收站保留，不证明产品 UI 回收/恢复操作或 F2 故障恢复放行。Core 分页总数包含回收站条目，因此验证期望为 2 条，不是可见列表的 1 条。

## 2026-10-27：80 层分组的独立客户端双向往返

- 扩展 `verify_deep_groups.py`：先核对 Rust 生成的 80 层合成 KDBX 可由 KeePassXC 读取，再将其 XML 加合成分组标签交给 KeePassXC 独立导入为 KDBX 4.1；Rust 有界读取、写出新文件后，KeePassXC 再次重开。逐层名称、整个分组树/标签、零条目数量一致，独立源文件字节不变。运行：`KEEPLUNE_CARGO_ARGS='--config config/cargo-china.toml' python3 scripts/verify_deep_groups.py`，最终通过；`python3 -m py_compile scripts/verify_deep_groups.py` 通过。
- 首轮未加标签的空树被 KeePassXC 导入为 KDBX 3.1，无法作为本项 4.1 fixture；脚本现在显式制造需 4.1 的合成分组标签，并检查版本。此结果不证明所有深层库或未知扩展可写，也不放行真实用户库覆盖写入。

## 2026-10-27：合成 TOTP URI 的 KDBX 往返保留

- `verify_preservation.py` 的 KeePassXC 导入 fixture 在一个条目加入合成 `otp` URI，并在独立客户端导入后确认该字段存在。Rust 对 KDBX 4.1 保存后，原有完整语义比较会检查 URI 内容；7 种保留/转换配置均由 KeePassXC 独立重开，语义比较、附件字节与 Core 重开通过。原源文件未改动。运行：`KEEPLUNE_CARGO_ARGS='--config config/cargo-china.toml' python3 scripts/verify_preservation.py`。
- 本切片只验证 URI 存储保留，不验证 RFC 向量、验证码计算、秘密遮蔽、锁定撤销或 TOTP 界面。完整 A-03 fixture 矩阵与 F2 写入放行仍未完成。

## 2026-10-27：新建条目选择目标分组

- 宽编辑工作区把目标分组与模板放在同一行；窄布局纵向显示。选择器列出根目录与可写分组，展示完整路径提示并可分页加载；回收站不列为新建目标。变更目标分组也算草稿修改，取消前需确认；Rust 现有 `create_entry` 同时接收分组和字段，保持一次暂存、一次安全写盘。
- Flutter analyze 无问题，全套 162 项 Widget 测试通过；首轮测试曾因新控件挤出密码生成器导致 5 项失败，压缩宽屏布局后复跑全过。`verify_foundation.py` 与最终 macOS Release 构建通过。隔离 Release 用 80 层合成 KDBX 在编辑器选择一级分组、填写合成标题并单击保存；KeePassXC CLI 独立重开确认标题恰好一条，位于所选分组且根目录没有误放条目。隔离应用正常退出、注销并移入废纸篓；正式应用未更新，真实用户密码库未触碰。
- 既有条目同时修改字段与分组仍缺少 Rust 原子命令；本次选择器只用于新建。完整路径提示在最后一轮代码中通过 Widget 测试和 Release 构建验证，实际 GUI 保存验收发生在加入路径提示之前，需后续视觉复查深层/重名分组。

## 2026-10-27：主窗口单一搜索入口

- macOS 主窗口移除工具栏重复的搜索按钮，保留条目列表的搜索框及“显示 → 搜索密码库…”菜单命令与 `⌘F`。菜单和快捷键仍聚焦同一个搜索框。
- macOS Release 构建与 `verify_foundation.py` 通过。隔离 Release 实机打开合成 KDBX，确认工具栏无搜索按钮；按 `⌘F` 输入 `forum` 后可见列表从 2 条变为 1 条。隔离应用正常退出、注销并移入废纸篓；正式应用和真实用户密码库未触碰。该改动未涉及 Flutter 或 Rust 业务接口。

## 2026-10-27：V1 列表密度偏好

- 原生独立设置窗口加入“标准 / 紧凑”列表密度。NativePreferencesStore 保留原有偏好键，并以缺省标准密度迁移旧版三字段数据；新的传输参数严格校验四字段。Flutter 读取偏好并在设置变更后即时调整条目列表行距，非 macOS 的现有设置对话框也能选择该项。
- Flutter analyze、161 项 Widget 测试、`verify_foundation.py`、macOS Release 构建通过；Swift harness 覆盖旧数据迁移、冷启动和无效传输。隔离 Release 用合成 KDBX 实机解锁，标准与紧凑列表截图观察条目起始行距分别约 68 px 与 58 px，主窗口未重新打开。隔离应用正常退出、注销并移入废纸篓；正式应用与真实用户密码库未触碰。
- 列表密度只应用于主条目列表；侧边栏和其他功能列表仍保持自身尺寸。文本缩放、VoiceOver、高对比度与窄窗口视觉尚未完成实机验收。

## 2026-10-27：macOS 独立设置窗口切片

- App 菜单 `⌘,` 和 Flutter 快捷键统一打开原生独立设置窗口；设置窗口可关闭和再次打开，不关闭密码库主窗口。现有外观、空闲锁定时长、剪贴板清理时长共用 CoreBridge 的同一保存路径，外观与复制策略仍即时生效。设置在锁定/欢迎界面也可打开，不再受主窗口编辑弹窗状态阻断。
- Release 构建成功，Flutter analyze 无问题，161 项 Widget 测试和 `verify_foundation.py` 全部通过。隔离 Release 实际界面确认窗口独立显示、关闭后主窗口仍可用、外观变更后重开保留；隔离应用已正常退出、注销并移入废纸篓。测试中只使用隔离应用偏好，未打开用户密码库；正式应用未更新。
- 这仍是 PRD 设置要求的部分实现：通用设置、列表密度、快速解锁状态与备份设置/入口尚未完成。完整 macOS 设置窗口视觉、VoiceOver、文本缩放及多显示器验收仍待补齐。

## 2026-10-27：macOS 分组上下文创建与单次安全保存

- macOS 侧边栏移除底部常驻“新建分组”按钮；活动分组的操作菜单提供“新建子分组…”，父分组 ID 在打开弹窗时固定，避免操作中改变目标。遵循 V1 三栏导航和 Apple Sidebar/Context Menu 的渐进呈现方向；任意合法深度仍按产品规格保留，未以 HIG 的一般层级建议人为截断 KDBX 树。
- 新建/重命名分组弹窗现在先向 Rust 暂存，再执行一次原生安全磁盘保存；成功才关闭。保存失败保留暂存修改并允许只重试写盘，不再次执行结构变更，暂存后禁用名称输入，避免重试时误认为可改名；外部文件冲突进入已有恢复流程。Flutter analyze 无问题，全套 161 项 Widget 测试通过，覆盖失败重试与冲突；`verify_foundation.py` 完整通过。既有测试中用于构造未保存状态的分组 helper 改为显式模拟保存失败。
- 隔离 Release 实际界面确认侧边栏不再出现常驻新建按钮，根分组菜单提供子分组操作。合成库创建一层分组后，KeePassXC CLI 独立重开确认该组为根组子项；操作完成没有第二次保存步骤。验证 `.app` 已正常退出、注销并移入废纸篓。更深层创建的实际 GUI 往返、菜单键盘/辅助功能完整操作、高对比度和缩放视觉仍待验收；正式应用未更新，未触碰真实用户密码库。

## 2026-10-27：V1 新建条目模板与空用户名呈现

- 宽编辑工作区加入登录账号、安全笔记、银行卡、身份信息、服务器/SSH 五种 UI 草稿模板。模板只决定初始字段与 Protected 默认值；切换已输入草稿时先确认丢弃，保存仍走原有一次 `create_entry` 与一次安全写盘，KDBX 中没有另建模板类型。银行卡模板把卡号和安全码设为 Protected，区块标题按模板显示；列表不再把空用户名误标成“受保护的用户名”。
- `fvm flutter analyze --no-pub` 无问题，全套 159 项 Widget 测试通过，含银行卡字段/保护位/一次提交和切换模板的取消与确认。`verify_foundation.py` 完整通过。隔离 Release 构建、签名与实际 macOS 操作通过：选择银行卡模板，创建合成条目；KeePassXC CLI 独立重开确认卡号、安全码的值及 `ProtectInMemory=true`，并确认普通 KDBX 字段集合。最终隔离版截图确认“基本信息 / 银行卡信息”区块和空用户名列表无伪提示。两个隔离 `.app` 用后均正常退出、注销并移入废纸篓。
- 尚未完成其余四种模板逐一实际 GUI 保存、字段排序与完整草稿撤销/重做；附件、标签、分组编辑和独立设置窗口仍待按 V1 规格实施。正式应用有用户密码库会话，本切片未退出或替换它。

## 2026-10-27：宽编辑工作区自定义字段删除切片

- Rust 编辑命令增加自定义字段 `remove` 操作，拒绝删除五个标准字段、缺失字段及回收站条目；删除和其他字段替换在同一待提交模型中完成，只产生一次历史快照。Native JSON 边界保留旧输入兼容，并更新 C header 合同与 Swift harness。
- 宽工作区可在草稿中移除或撤销移除自定义字段，只有点击保存才向 Rust 提交；保存失败沿用现有草稿保留和重试路径。定向 Widget 测试确认删除与标题修改发出一次 `edit` 和一次 `save`；Flutter analyze 无问题，全套 157 项测试通过。
- `verify_remove_field.py` 的 24 组合成库验证通过：Swift/Native 批量改字段，KeePassXC 独立重开确认被删字段、用户名、历史和附件，原源文件不变；48 个存储故障点通过。`verify_foundation.py` 完整通过。隔离 Release 构建、签名和实际 GUI 操作通过：在合成库中移除 Protected 自定义字段，KeePassXC 重开确认当前字段消失且旧版本留在历史。AX `setValue` 改标题没有触发 Flutter 输入回调，因此本次 GUI 证据不计入同批标题修改；Rust 与 Widget 定向测试覆盖了该批量语义。隔离 `.app` 正常退出、注销并移入废纸篓。
- 此切片没有完成 V1 的字段排序、完整草稿撤销/重做、附件/标签/分组编辑、独立设置窗口和全 P0 验收。准备更新正式应用时检查发现其已有用户密码库会话，故未退出或替换；正式应用仍为上一切片版本，尚未包含本次删除功能。

## 2026-10-27：按 V1 规格重做 macOS 界面外观与操作层级

- 用户指出旧版绿色主题、绿色扁平图标和密集操作区偏离 V1 规格。已将主题改为中性浅/深窗口表面及语义色层级，macOS 通过 AppKit 读取系统 Accent Color，移除绿色种子色；根据原始深蓝/银白月牙/蓝色波浪参考生成高分辨率位图母版和各尺寸 AppIcon，移除旧绿色 SVG。原参考和新图标不是同一原始母版，仍需用户视觉确认和 Retina/深色 Dock 验收。
- macOS Flutter 顶部重复工具栏已移除，原生标题栏保留搜索、新建条目、锁定及侧边栏切换。欢迎页只展示新建/打开，恢复从 File 菜单进入；解锁页不显示 V1 排除的密钥文件选项。三栏变为中性侧边栏、平整白色列表/详情，详情高频操作仅保留编辑、查看/复制字段，附件、历史、移动和回收操作归入“更多”。标题由列表投影作为可选中文本显示，用户名使用现有列表投影；旧逐字段编辑入口暂只留给非 macOS fallback，macOS 通过宽工作区编辑。
- 现有宽工作区新增自定义字段草稿及 Protected 标记，新增或编辑多个字段只进行一次 Rust 编辑和一次原生安全保存；重复字段名提交前拒绝。`verify_edited_preservation.py --staged-fields` 的 24 个合成案例通过，隔离版 GUI 新建 Protected 自定义字段后由 KeePassXC 独立重开确认值与 `ProtectInMemory`。此项先前未提交，现随 V1 界面切片记录。
- `python3 scripts/verify_foundation.py`（中国镜像参数）完成，`fvm flutter analyze --no-pub` 无问题，全套 156 项 widget 测试通过。隔离 Release 实际 GUI 验证欢迎、解锁、三栏和精简详情；合成 KDBX 解锁成功，原生标题显示认证库名，详情标题与用户名直接展示，低频操作菜单可打开。新库创建页实际截图确认只要求名称、主密码和确认密码，没有密钥文件入口；取消后未创建文件。隔离验证 `.app` 已退出、注销并移入废纸篓；正式应用和真实用户库未触碰。
- 原生窗口从紧凑尺寸切换时，Impeller/Metal 出现纹理尺寸校验错误并导致进程退出；仅切换 `NSToolbar.isVisible` 也可复现。两种动态切换均已撤回，稳定版实际解锁验收通过。因此欢迎/解锁页目前仍使用较大的固定窗口，阶段 B 的紧凑窗口验收 **未通过**。仍需独立设置窗口、系统 Accent 实机切换、暗色及文本缩放截图、页面内容与交互逐项对照 PRD，不能把这次外观收敛记为 V1 完成。
- 正式 Release 已在确认旧应用处于未打开密码库的欢迎页后正常退出，替换为本次签名并验证的构建；`~/Applications/Keeplune.app` 是唯一保留的正式应用。旧正式包及构建包均已注销并移入废纸篓；重新启动正式包，实际欢迎页显示新深蓝图标、中性背景和两个主要操作。没有访问用户密码库或应用数据容器。

### 接下来的 V1 开发任务（按验收顺序）

1. 修复 macOS 紧凑欢迎/解锁与主窗口尺寸转换的 Impeller 崩溃，在真实 Release 中反复解锁、锁定和缩放；同时完成暗色、高对比度、文本缩放、系统 Accent 截图。
2. 按 `Keelune_V1_SPEC.md` 第 1、2、4 节清理剩余旧入口：单一搜索语义、Inspector 字段显示与操作、宽工作区的分组/附件/标签与字段排序、完整草稿撤销/重做，取消旧逐字段弹窗的产品路径；逐项以实际窗口和辅助功能核对。自定义字段增删、五种模板和 macOS 分组上下文创建已实现，仍需完整验收。
3. 继续阶段 A 的跨 KeePassXC 4.1 合成库完整往返及故障恢复关卡，再推进 C 阶段的单条目 P0 矩阵；Riverpod、类型化 FRB 和独立设置窗口仍未实施。完整 V1 放行仍按规格第 15 节判定。

## 2026-10-26：阶段 A 开始

- 已盘点：`vault_kdbx` 使用固定 `keepass-rs 0.17.0` 的仓库补丁，Rust Core 与存储边界可复用；Swift `NSWindow`、菜单、文件授权与安全输入可复用。Flutter 当前为大型 `StatefulWidget` + `MethodChannel`，没有 Riverpod/FRB；主窗口标题使用文件名，编辑后还要求第二次整库保存，与 V1 不符。先保留已验证的安全 Core 和原生能力，分切片替换 UI/桥接，不以旧界面作为设计约束。
- 新建库只设置自身 KDBX `HistoryMaxItems=10`、`HistoryMaxSize=6 MiB`。Rust 解码定向测试通过；`verify_new_vault.py` 通过四种合成凭据模式、KeePassXC XML 元数据核对、独立引擎重开与 48 个既有存储故障点。现有库元数据没有在此切片修改。
- `verify_unknown_preservation.py` 通过：合成的未知 XML/属性/注释、歧义字典与引用共 17 类保持拒写，原密文不变。这证明当前拒写策略的一个范围，不证明所有未知 KDBX 扩展均覆盖。
- `verify_preservation.py` 首次未到达往返比较：此机 KeePassXC 100 ms AES-KDF 校准连续八次高于 Core 的 1000 万轮限额。加上公开 KDF 轮数诊断后复跑，第七次正好 1000 万轮，被 Core 接纳；该次 7 种算法/密文配置的 KeePassXC 往返语义与附件字节检查通过。之前六次校准为约 1034 万–1111 万轮，说明准入具有硬件/负载敏感性，不能视为一般 KeePassXC 文件均兼容。需测量解锁成本与资源界限，再决定兼容准入；不得无依据提高生产上限。
- `verify_foundation.py` 的 workspace、各 Rust 功能测试矩阵通过至 `vault_native/copy-product`；随后独立 vendor Cargo 测试等待 crates.io 索引而中止。离线复跑该单项缺少锁定的 `clap_derive 4.6.7`。完整 Foundation、后续 Swift harness 与产品构建未通过本轮门槛。
- macOS 标题切片：Rust 从解锁后认证的 `DatabaseName` 返回有界库名，ABI v7 经 epoch 校验暴露给 Swift；原生窗口与 Flutter 顶栏显示库名，锁定后清除。原生 Swift harness 验证合成库名与旧 epoch 拒绝；`vault_kdbx` 72 项、`vault_native` 3 项、Flutter 全套 133 项通过，Flutter analyze 无问题。隔离 Release 构建与实际界面检查通过：合成库解锁后窗口标题和顶栏均为 `Synthetic vault`，系统交通灯与菜单仍可见。隔离应用已正常退出、注销并移入废纸篓。此结果仅覆盖标题，不代表 B 阶段 Toolbar、设置窗口和自适应布局完成。
- AES-KDF 准入切片：KeePassXC CLI 的最短导入校准目标为 100 ms，实测生成 1111 万轮样本；将 Core 有界上限从 1000 万提高到 2000 万轮。`preflight` 边界测试、固定 vendor 补丁核验及 KDBX 72 项测试通过。新的 2000 万轮合成库在本机 3 次 Release 解锁均为 0.19 秒、最大 RSS 约 6.75 MiB（原始报告 `target/v1-aes20m-resource-profile.json`）。KeePassXC 独立导入本次校准 10344828 轮，一次命中；七种 Rust 加密往返配置、独立客户端重开、结构比较与附件字节检查均通过（`target/v1-aes20m-preservation.json`）。此上限仍可能拒绝更快机器生成的库，且单机测量不证明跨设备的解锁延迟。
- 使用 `KEEPLUNE_CARGO_ARGS='--config config/cargo-china.toml' python3 scripts/verify_foundation.py` 完整通过：固定 vendor 补丁与其 17 项测试、Rust 各功能矩阵及 Clippy、Release Native、独立桥、Swift 静态/动态 ABI v7、原生文件/事务 harness 均完成，日志 `target/v1-aes20m-foundation-china.log`。默认 crates.io 源运行至 vendor 索引更新时等待，已中止该次运行并用仓库已有的可选镜像重跑；镜像参数没有提交为默认值。Foundation 是合成验证，不代替真实 GUI、跨设备性能和全部 V1 P0 验收。
- 历史双上限切片：对当前库原有 `HistoryMaxItems`/`HistoryMaxSize` 按条目独立应用，`-1` 为无限制、`0` 禁用，未知负值拒绝编辑；快照容量按 KDBX XML 语义计入 UTF-8 字段/标签/自定义数据/Auto-Type、解码附件字节及 128 字节其他元数据估值，不用压缩文件大小。编辑后从最旧历史修剪，只回收因此成为孤儿的附件，原有共享或未引用的池成员保留。字段编辑、附件变更、历史恢复及既有标题编辑路径已接入；定向重开、禁用/无限制、无效值回滚及共享附件测试通过。`verify_history_compatibility.py` 使用 KeePassXC 创建带两条历史的 KDBX 4.1 合成库，Rust 编辑并加密写候选，KeePassXC 重开：数量上限 1 保留最新旧版，容量上限 1 字节清空历史，当前附件和库内参数均通过验证；原始报告 `target/v1-history-interop.json`。这不覆盖所有客户端的特殊值解释或历史参数变更 UI。
- 历史修剪的临时大小数组与受影响附件引用集合已在编辑前预留预算。最后一次 `RUST_TEST_THREADS=1 cargo test -p vault_kdbx --features local-write --locked` 为 75 项通过，vendor 专项 18 项通过；新增跨客户端脚本在资源预留修正后复跑通过（`target/v1-history-interop-final.json`）。`KEEPLUNE_CARGO_ARGS='--config config/cargo-china.toml' python3 scripts/verify_foundation.py` 完整通过，日志 `target/v1-history-foundation-final2.log`。首次 Foundation 运行曾由新增标题编辑路径的 Clippy 嵌套条件警告中止，修正后全流程成功。合成验证不能代表真实用户库覆盖写资格。

## 2026-10-27：阶段 B 原生工具栏切片

- macOS 主窗口接入真正的 `NSToolbar`，提供侧边栏、搜索、新建条目与锁定动作；命令经既有 Native/Core 通道转到当前 Flutter 会话。搜索聚焦现有搜索框，未创建第二个搜索输入。文件菜单将 ⌘N 用于新建条目，⇧⌘N 用于新建密码库；无可编辑密码库时禁用条目动作。Flutter 可响应侧边栏显示切换，新建条目仍进入原有草稿确认流程。
- `fvm flutter analyze --no-pub` 无问题，Flutter 全套 134 项通过。隔离 Release 构建成功，真实 macOS 辅助功能树显示四个原生工具栏按钮及文件菜单；启动页尚未打开密码库，按钮按预期禁用。隔离应用已正常退出、注销并移入废纸篓。本次没有完成已解锁状态的工具栏点击截图验收；三/二/一栏自适应、独立设置窗口与顶栏重复动作仍待处理，阶段 B 未完成。

## 2026-10-27：阶段 B 自适应主窗口切片

- 主内容按实际可用宽度在 ≥1120 三栏、820–1119 两栏、<820 单栏之间切换。单栏提供分组、列表、详情的返回路径；已选条目在中等窗口缩放后保持详情可见。侧边栏宽度可在 180–360 logical px 间拖动，本轮尚未持久化。原生最小内容宽度由 900 降至 700，高度由 640 降至 600。macOS 的 Flutter 顶栏不再重复显示库名，窄窗把非核心操作收进菜单；原生标题栏仍显示 Rust 认证库名。
- `fvm flutter analyze --no-pub` 无问题，Flutter 全套 136 项通过，含三种宽度、拖动分隔线、单栏导航和中等宽度保持详情。隔离 Release 构建成功；真实 macOS 窗口用合成 KDBX 解锁，缩到约 700 logical px 后单栏列表与详情可切换，原生侧边栏按钮可切换到分组，原生新建条目动作进入目录写入授权。取消授权后没有编辑合成库。最终窗口截图确认原生标题仅显示 `Synthetic vault`，Flutter 顶栏不再重复库名；验证副本已正常退出、注销并移入废纸篓。
- 阶段 B 仍未完成：两栏和三栏真实窗口截图、文本缩放边界、独立设置窗口、侧边栏宽度记忆与更完整的工具栏/菜单统一动作尚待验证或实现。当前分组展示仍限制缩进深度，未达到任意合法层级展开要求。

## 2026-10-27：深层分组兼容与树形侧边栏

- Rust 分组投影增加 `has_children`，解除投影与分组路径搜索自身的 64 层截断；仍保留最多 100000 个分组的资源界限。认证 XML 的预模型深度预算从 64 提至 256；80 层合成 KDBX 的解密重开和父子链测试通过。原生 C header 已注明新增 JSON 字段及不变的状态码/epoch 合同，Swift 管理 harness 检查该字段。
- Flutter 侧边栏按真实父子链折叠/展开，分页后也依据 Core 的 `has_children` 显示展开入口。视觉缩进受可用宽度约束，完整名称和层级可通过 Tooltip/辅助功能读取；深层分组先选中再显示操作菜单，以免窄栏名称被挤掉。深于五层的 UI 测试通过。
- `verify_deep_groups.py` 使用开发专用、低成本 KDF 的 80 层合成 KDBX：Rust 正式读取路径通过，KeePassXC 独立导出后逐层名称核对通过。`verify_foundation.py`（中国镜像参数）完整通过，含原生/Swift harness；Flutter analyze 无问题、137 项测试通过，隔离 Release 构建成功。真实 macOS 界面打开该合成库，折叠/展开树并滚动至第 80 层选中；隔离应用正常退出、注销并移入废纸篓。未修改该合成库，也未接触真实用户库。
- 这仍不是“任意深度”无条件放行：认证 XML 保留 256 层预算，更深或超资源限额文件会拒绝；需要对合法极深文件、长名称、文本缩放和分页边界继续评估安全预算与交互。

## 后续任务与放行条件

### 2026-10-27：阶段 C 新条目一次保存切片

- 新建条目对话框的“保存”现在连续提交草稿并持久化当前 KDBX；只有原生保存确认完成才关闭。保存失败时保留已提交的条目和对话框，重试只执行保存，不重复创建；保存尚在进行时锁定会撤销迟到结果。取消新建仍不写盘。其他编辑与分组操作尚未切到这一流程。
- Flutter analyze 无问题，141 项测试通过，覆盖一次保存、失败重试、取消、在途保存及锁定。隔离 Release 构建成功；实际 macOS 界面打开合成库并新建 `V1 direct-save synthetic`，只点击对话框“保存”即返回三条目列表。随后用 KeePassXC CLI 独立重开磁盘文件，确认总条目数为 3、该标题恰好出现 1 次。隔离应用已正常退出、注销并移入废纸篓；正式应用与真实用户库未触碰。
- 这只验证新建条目的单次保存。字段编辑、附件与其他变更仍存在分离的整库保存步骤；阶段 C 的完整闭环、FRB/Riverpod 迁移及故障注入后的跨客户端保存恢复尚待完成。

### 2026-10-27：阶段 C 字段编辑一次保存切片

- 现有字段编辑与添加字段对话框在确认后连续提交 Rust 草稿并调用原生安全保存，只有磁盘保存确认后才关闭。失败保留已提交修改与编辑器，重试不重复编辑或生成历史；外部文件冲突转入既有的保留副本/重新载入流程。未确认前取消仍不写盘。保留的分组操作仍使用手动整库保存，相关旧测试改由分组变更构造未保存状态。
- Flutter analyze 无问题，145 项测试通过，含保存失败重试、在途保存以及新建/编辑时的冲突。隔离 Release 构建成功；实际 macOS 界面打开合成 KDBX、编辑标题并单击字段编辑器“保存”后返回三条目列表。KeePassXC CLI 独立重开磁盘文件，确认当前条目为 3 个、新标题恰好一次。隔离应用已正常退出、注销并移入废纸篓；未触碰正式应用或真实用户库。
- 当前字段编辑仍是逐字段弹窗，未满足 V1 独立宽编辑工作区、完整草稿撤销/重做与多字段一次提交。附件、分组、历史恢复等操作仍有二次保存流程；阶段 C 和完整 P0 验收未完成。

### 2026-10-27：阶段 C 独立宽编辑工作区切片

- 条目详情增加“编辑条目”入口，主窗口切换至最大约 720 logical px 的独立编辑工作区；宽窗标签在左、窄窗标签在上，登录信息、自定义字段与备注分段。工作区按需读取所选条目的字段并保留草稿；多个已存在字段的修改经一次 Rust `edit` 命令与一次原生磁盘保存提交，失败保留修改并只重试写盘，外部冲突进入既有恢复流程。取消未提交草稿需确认，锁定撤销在途结果。密码生成器只改草稿，生成期间禁用保存。
- Flutter analyze 无问题，151 项测试通过，含多字段一次提交、取消、失败重试、冲突、锁定，以及缩至 700×600 logical px 时草稿不丢失。隔离 Release 的真实 macOS 窗口显示宽编辑布局；在同一草稿改标题和网址后只点一次“保存”，KeePassXC CLI 独立重开合成库确认 3 个当前条目、新标题和网址均匹配且该条目增加一个历史版本。验证副本已正常退出、注销并移入废纸篓；未触碰正式应用或真实用户库。
- 当前仍保留逐字段弹窗作为并存入口，工作区暂不支持同屏新增/删除字段、附件、标签、分组、字段顺序调整或完整撤销/重做；新建条目仍用弹窗。Riverpod/FRB 迁移、窄窗与文本缩放的实际截图验收及全 P0 矩阵仍待完成，不把本切片视为阶段 C 完成。

### 2026-10-27：新建条目统一至宽工作区

- 主窗口、⌘N 和原生工具栏的新建条目动作统一打开宽编辑工作区；五个标准字段先保留草稿，标题非空及字段字节限制在提交前检查。点击保存后仅执行一次 Rust `create_entry` 与一次原生安全写盘；失败保留草稿、重试不重复创建，外部冲突沿用恢复流。取消有未提交输入时需确认；失败后选择“保留修改并关闭”会刷新列表并保留未保存标记。旧的新建条目弹窗实现已删除，分组创建/重命名弹窗仍保留。
- Flutter analyze 无问题，152 项测试通过，覆盖生成器、字段长度、取消、失败重试、在途锁定、冲突及失败后关闭。最终隔离 Release 构建成功，未启动的验证应用已注销并移入废纸篓。当前 Mac 会话在启动 GUI 验收时处于锁定状态，实际新建工作区视觉与 KeePassXC 独立重开验证尚未完成，本切片不能据构建/单元测试判定产品验收通过。
- 仍需实际 macOS 新建并独立读取磁盘文件；工作区内的自定义字段增删、附件、模板、标签及完整撤销/重做尚未实现。阶段 C 和全 P0 矩阵未完成。

1. **A：兼容性门槛**。构造更完整的 KeePassXC 4.1 合成库，覆盖深层分组、Protected 字段、当前和历史附件、TOTP、标签、回收站与未知扩展；读、改、加密写、XC 重开后按结构和字节逐项比较。AES-KDF 已扩大有界准入并通过本机样本，仍需跨设备资源界限；历史双限已实现并完成定向独立验证，继续覆盖其他特殊取值和参数变更。未知数据始终拒绝危险写入，并完成适用的故障恢复验证。
2. **B：macOS 宿主与 Shell**。已完成 Rust 认证库名到原生窗口、原生工具栏基本路由及三/二/一栏布局骨架；深层分组树经 80 层独立客户端和实际窗口验证。继续两栏/三栏真实截图与文本缩放验收、独立设置窗口、侧边栏宽度记忆、资源预算内更深分组与分页边界，以及工具栏/菜单动作统一。
3. **C：单条目闭环**。新建与编辑均已走宽工作区；补做新建路径的实际窗口与 KeePassXC 独立保存验收，再加入字段增删、附件、标签、分组及完整草稿撤销/重做。引入 Riverpod 与类型化 FRB 边界，保持 Rust 为状态源；再完成 Protected、历史和搜索的 V1 验收。
4. **D–G**。按交接文件完成内容组织、备份/冲突、TOTP/生成器、全 P0 矩阵与真实 macOS 操作。每项只按实际独立证据标记通过。

当前 V1 状态：**未完成**。正式应用仍为上一切片版本，本切片没有读取、修改或关闭真实用户密码库会话。

## 2026-11-02：设置外观菜单人工旁白回执

用户回复此前无库设置窗口的朗读请求，确认“名称、当前值和三个选项都能读出”。只补外观菜单实际朗读证据，不将AX或该局部结果扩大为完整VoiceOver通过。详见settings-keyboard-focus.md末节；F-03/B-06仍开放，固定30/37完成、7项未完成。无应用更新或代码变更。
