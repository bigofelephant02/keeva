# Keeplune 轻量 UI 框架草案

状态：历史初版提案，2026-11-06。用户已将当前目标改为独立 UI 框架核心。三端的当前范围、实施顺序和性能、对齐目标以 [THREE_PLATFORM_PLAN.md](THREE_PLATFORM_PLAN.md) 为准。当前 `tools/skia_gallery` 只是 macOS 绘制实验；本文不改变正式产品的 Flutter / Rust / Swift 职责边界，也不视为迁移决定。

## 从 jojoread-native 提取什么

| 参考结构 | 采用的思想 | Keeplune 的调整 |
| --- | --- | --- |
| `JojoApp` 的页面栈，绘制自底向上、事件自顶向下 | 统一导航与浮层次序 | 路由只保存 UI 导航；库会话和保存状态仍由 Rust 决定 |
| `Layer` 的 `resize/update/draw/touch` | 页面有局部状态和生命周期 | 页面组合语义组件；布局、命中与绘制共用同一几何结果，不逐页手写坐标 |
| `Ui` 的文本、按钮、滚动助手 | 少量共用原语 | 提升为可测量、可布局、可聚焦、可滚动的组件；颜色和字号取 Keeplune Token |
| Metal / GL 渲染目标、按需帧调度 | 只在脏区或动画时请求帧 | 首选 GPU 直接呈现；允许明确的 CPU 回退，但不每帧整窗位图拷贝 |
| 原生 `TextField` 覆盖绘制层 | 保留系统输入法、选区和安全输入 | 宿主维护输入控件的布局、焦点与生命周期；密码值不进入绘制树或日志 |

参考项目的 768 高设计坐标适用于课程内容，不适合可缩放桌面窗口与文字缩放。Keeplune 以逻辑像素和父约束排版；桌面/移动共享内容结构，依据可用宽度、输入方式及安全区适配。

## 最小结构

```text
Rust Application/Domain（唯一密码库业务状态）
          │ 类型化请求、投影、结果、epoch
UI Coordinator（异步请求、局部草稿、路由；不决定保存安全）
          │
Page → Component Tree → measure/arrange → Layout Snapshot
                               ├→ Skia draw list → GPU surface
                               ├→ hit/focus/scroll dispatch
                               ├→ native input placement
                               └→ platform semantics
Platform Host（窗口、Metal/GL、IME、安全输入、文件授权、剪贴板）
```

`Layout Snapshot` 是同一帧绘制、命中和原生输入定位的唯一几何来源。窗口变化或字号变化时重新测量与排版，保留焦点、列表选择和未提交草稿。平台宿主只提供能力，不持有密码库规则或第二份业务投影。

### 核心接口候选

```cpp
struct Constraints { Size min; Size max; Insets safeArea; float textScale; };
struct LayoutNode { Rect bounds; std::vector<LayoutNode> children; };
struct Semantics { Role role; std::string label; bool enabled; bool selected; };

class Component {
 public:
  virtual Size measure(const Constraints&) = 0;
  virtual void arrange(Rect) = 0;
  virtual void paint(SkCanvas&, const Theme&) const = 0;
  virtual EventResult handle(const Event&) = 0;
  virtual Semantics semantics() const = 0;
};
```

此接口只表示方向，不应在第一版做通用声明式引擎。组件实例可直接用 C++ 组合；稳定标识用于保留焦点和滚动位置。事件派发要有指针取消、键盘导航、悬停、焦点和滚动；绘制层本身不代替平台语义。

## 第一版范围

1. **宿主与帧调度**：macOS Metal 表面、尺寸/缩放变化、脏帧请求；休止时不持续绘制。后续再做 iOS/Android 宿主，不把 macOS 假设写进核心。
2. **布局**：`Row`、`Column`、`Padding`、`Flexible`、`ScrollView`、宽度断点。文本测量参与布局，长名称、省略、中文及文字缩放不靠固定坐标修补。
3. **组件**：`Button`、`IconButton`、`ListRow`、`Text`、`Surface`、`Dialog`、`NativeTextInput`。外观复用当前设计指南的 Apple 式几何与 MD3 配对色、填充分类图形。
4. **交互底座**：统一命中树、Tab 焦点顺序、回车/空格激活、滚轮/触控滚动、选中与焦点分离；模态层拦截底层输入。
5. **平台输入与语义**：系统文本框和安全输入框覆盖在绘制位置；非文本组件由宿主暴露按钮/列表等平台语义。输入值只留在必要的表单草稿，锁定或关闭按既有撤销合同清理。
6. **业务接线**：实验阶段只用合成数据；若未来正式接入，UI 只能调用类型化 Rust 应用接口，异步结果按 session/epoch 丢弃迟到值。

不在第一版做 CSS、XML、脚本运行时、完整动画系统、通用主题编辑器、远程可执行 UI 更新或第二套业务状态机。

## 用一个完整页面检验框架

选择“条目列表＋详情＋编辑草稿”合成页面，而不是只展示静态按钮：可缩窗、滚动、长中文名称、键盘选择、输入法、安全字段、弹窗及取消/失败保留草稿。这个页面能同时暴露布局、事件、原生覆盖、状态和帧调度的问题。当前组件实验尚缺滚动、键盘焦点和语义，不能作为这一关的完成证据。

## 决策关卡

只有同一设备、同一页面和相同数据量的 Flutter Release/Profile 与 Skia GPU 原型比较后，才判断迁移收益。记录首次显示、滚动/缩窗帧时间、空闲/交互 CPU、峰值内存、输入延迟及应用包体；还要检查文字缩放、IME、焦点、平台语义和锁定撤销。若日常操作没有明确可感知收益，继续使用 Flutter 共享组件；Skia 实验仍可服务局部高频绘制需求。
