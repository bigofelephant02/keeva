//! 主密码强度评估（product.md §2.1）。规则在 Rust，换 UI 不重写。
//! 只返回分数与猜测量级，不保存、不记录密码。

/// 强度评估结果。
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct Strength {
    /// 0（极弱）到 4（很强），与 zxcvbn 分档一致。
    pub score: u8,
    /// 预计猜测次数的以 10 为底对数。
    pub guesses_log10: f64,
}

/// 参与评估的最大字符数；更长的输入只评估前缀。
const MAX_EVALUATED_CHARS: usize = 128;

/// 评估主密码强度。空密码为 0 分。
pub fn password_strength(password: &str) -> Strength {
    if password.is_empty() {
        return Strength {
            score: 0,
            guesses_log10: 0.0,
        };
    }
    // zxcvbn cost grows steeply with length and the score saturates far below
    // this bound, so evaluating a bounded prefix keeps long input fast.
    let end = password
        .char_indices()
        .nth(MAX_EVALUATED_CHARS)
        .map_or(password.len(), |(index, _)| index);
    let e = zxcvbn::zxcvbn(&password[..end], &[]);
    Strength {
        score: u8::from(e.score()),
        guesses_log10: e.guesses_log10(),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn empty_is_zero() {
        assert_eq!(password_strength("").score, 0);
    }

    #[test]
    fn common_password_is_weak_even_with_symbols() {
        assert!(password_strength("Password1!").score <= 1);
        assert!(password_strength("qwerty123").score <= 1);
    }

    #[test]
    fn long_random_passphrase_is_strong() {
        let s = password_strength("synthetic correct horse battery staple fixture");
        assert_eq!(s.score, 4);
        assert!(s.guesses_log10 > 10.0);
    }

    #[test]
    fn very_long_password_is_evaluated_on_bounded_prefix() {
        let long: String = (0..4096u32)
            .map(|i| char::from(b'a' + (i.wrapping_mul(7919) % 26) as u8))
            .collect();
        let started = std::time::Instant::now();
        let full = password_strength(&long);
        assert!(started.elapsed() < std::time::Duration::from_secs(5));
        let prefix: String = long.chars().take(MAX_EVALUATED_CHARS).collect();
        assert_eq!(full, password_strength(&prefix));
        assert_eq!(full.score, 4);
    }
}
