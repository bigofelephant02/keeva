//! 对 UI 开放的唯一接口层（facade）。
//! 只暴露自定义的视图类型与命令；keepass-rs、存储与加密细节不出现在签名中。

pub mod api;
mod frb_generated;
