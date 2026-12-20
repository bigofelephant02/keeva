//! Keychain codec and startup orphan sweep for quick unlock.
use super::quick_unlock::PendingQuick;
use super::*;

/// 主密码的 SHA-256，即 KDBX 复合密钥中的密码元素（快速解锁因子，§2.5）。
pub(super) fn password_digest(password: &str) -> Zeroizing<[u8; 32]> {
    use sha2::{Digest, Sha256};
    Zeroizing::new(Sha256::digest(password.as_bytes()).into())
}

/// Keychain 条目格式：`KQ`、格式号、版本号（u32 LE）、32 字节摘要。
const QUICK_MAGIC: &[u8; 2] = b"KQ";
const QUICK_FORMAT: u8 = 1;
const QUICK_LEN: usize = 2 + 1 + 4 + 32;

pub(super) fn encode_quick(version: u32, digest: &[u8; 32]) -> Zeroizing<Vec<u8>> {
    let mut out = Zeroizing::new(Vec::with_capacity(QUICK_LEN));
    out.extend_from_slice(QUICK_MAGIC);
    out.push(QUICK_FORMAT);
    out.extend_from_slice(&version.to_le_bytes());
    out.extend_from_slice(digest);
    out
}

/// 格式或版本不符时返回 None（登记失效）。
pub(super) fn decode_quick(bytes: &[u8], version: u32) -> Option<Zeroizing<[u8; 32]>> {
    if bytes.len() != QUICK_LEN || &bytes[..2] != QUICK_MAGIC || bytes[2] != QUICK_FORMAT {
        return None;
    }
    if u32::from_le_bytes(bytes[3..7].try_into().ok()?) != version {
        return None;
    }
    let mut digest = Zeroizing::new([0u8; 32]);
    digest.copy_from_slice(&bytes[7..]);
    Some(digest)
}

impl Core {
    /// 启动时清理孤立的 Keychain 条目（简化一致性，§2.5）。最近列表未加载时不做任何事。
    pub(super) fn sweep_quick_unlock(&self) -> Reply {
        let mut reply = Reply::default();
        if self.recent().is_none_or(|r| !r.registrations_complete())
            || self.connections().is_none_or(|store| !store.is_complete())
        {
            return reply;
        }
        self.with(|s| {
            if s.access.stopped {
                return;
            }
            s.quick.startup_unverified.clear();
            if let Some(recent) = self.recent() {
                for vault in recent.all_entries() {
                    if let Some(quick) = vault.quick_unlock
                        && !quick.requires_password
                    {
                        s.quick.startup_unverified.insert(vault.id, quick.account);
                    }
                }
            }
            let token = s.tokens.issue(TokenOwner::KeychainSweep);
            s.quick.sweep = Some(token);
            reply.effects.push(Effect::KeychainList { token });
        });
        reply
    }

    pub(super) fn finish_sweep(
        &self,
        token: Token,
        result: Result<Vec<String>, KeychainError>,
    ) -> Reply {
        self.with(|s| {
            let mut reply = Reply::default();
            if s.quick.sweep != Some(token) || s.access.stopped {
                return reply;
            }
            s.tokens.remove(token);
            s.quick.sweep = None;
            let unverified = std::mem::take(&mut s.quick.startup_unverified);
            let Ok(accounts) = result else { return reply };
            if self
                .recent()
                .is_none_or(|recent| !recent.registrations_complete())
                || self.connections().is_none_or(|store| !store.is_complete())
            {
                return reply;
            }
            if let Some(recent) = self.recent() {
                let present: std::collections::HashSet<&str> =
                    accounts.iter().map(String::as_str).collect();
                for (vault_id, account) in unverified {
                    if !present.contains(account.as_str())
                        && !matches!(
                            &s.quick.pending,
                            Some(PendingQuick::Enable { id, .. }) if id == &vault_id
                        )
                    {
                        s.access.suspended.insert(vault_id);
                    }
                }
                let mut keep: std::collections::HashSet<String> =
                    recent.quick_unlock_accounts().into_iter().collect();
                if let Some(store) = self.connections() {
                    keep.extend(store.keychain_accounts());
                }
                if let Some(pending) = &s.connections.pending {
                    keep.insert(pending.record.keychain_account.clone());
                }
                keep.extend(
                    s.connections
                        .retired_writes
                        .values()
                        .map(|write| write.account.clone()),
                );
                if let Some(PendingQuick::Enable { quick, .. }) = &s.quick.pending {
                    keep.insert(quick.account.clone());
                }
                for account in accounts {
                    if account != crate::autofill::runtime::IDENTITY_ACCOUNT
                        && !keep.contains(&account)
                    {
                        reply.effects.push(Effect::KeychainDelete {
                            token: s.token(),
                            account,
                        });
                    }
                }
            }
            reply
        })
    }
}
