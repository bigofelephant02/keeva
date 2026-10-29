# macOS 窗口转换渲染稳定性

Flutter固定为3.47.7。合成库恢复后由主窗口切回紧凑认证窗口时，本轮Release发生SIGSEGV，栈顶为Impeller Canvas::SetupRenderPass(canvas.cc:1615)，与此前记录同类。密文已正确恢复，崩溃不等于事务未发布。

按[Flutter官方macOS部署说明](https://docs.flutter.dev/perf/impeller#macos)，在Runner Info.plist设置FLTEnableImpeller=false，指定当前版本仍支持的Skia后端。未更换SDK、减少窗口功能或暴露产品调试入口。构建产物plist与严格签名已检查；这个规避需在未来升级SDK时重新评估，不宣称修复上游引擎。

隔离Release实际完成10轮锁定/解锁、冷重开、一次完整编辑保存→校验备份→恢复→重新认证，未再退出。该构建同时包含另行提交的F-03l草稿修复；对应业务证据单独记录。合成库最终密文精确恢复原始SHA-256，KeePassXC独立重开并在内存验证原标题。旧草稿归档的原生/Core行为不以渲染后端测试代替。

本机有限回归不是所有GPU、多显示器、性能或VoiceOver验收。B-06与发布关卡继续未完成。隔离和build应用已退出、注销并移入废纸篓，正式应用未改动。
