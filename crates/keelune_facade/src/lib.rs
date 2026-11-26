//! 对 UI 开放的唯一接口层（facade）。
//! 只暴露自定义的视图类型与命令；keepass-rs、存储与加密细节不出现在签名中。

pub mod api;
mod frb_generated;

/// 返回核心版本。阶段 0 用它验证 FRB 绑定可用。
pub fn core_version() -> String {
    keelune_core::version().to_owned()
}

#[cfg(test)]
mod tests {
    #[test]
    fn core_version_comes_from_core() {
        assert_eq!(super::core_version(), keelune_core::version());
    }
}
