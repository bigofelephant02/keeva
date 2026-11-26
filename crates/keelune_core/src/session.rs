//! 会话生命周期：解锁、锁定、epoch 撤销、空闲自动锁定、剪贴板清除计划。
//! 平台操作以效果指令返回；宿主执行后经 [`Core::report`] 原样交回结果与 token。
//! 时间由调用方传入（毫秒），Rust 决定截止时间，平台不比较 token。

use std::sync::Mutex;

use keepass::Database;
use zeroize::Zeroizing;

use crate::kdbx::{self, ReadError};

/// 空闲自动锁定的默认时长。
pub const DEFAULT_IDLE_MS: u64 = 5 * 60 * 1000;
/// 剪贴板清除的默认时长。
pub const DEFAULT_CLIPBOARD_MS: u64 = 30 * 1000;

/// 不透明 token。平台与 UI 只原样带回。
pub type Token = u64;

/// Rust 请求宿主执行的单项平台操作。
#[derive(Debug, PartialEq, Eq)]
pub enum Effect {
    /// 读取文件引用的全部字节。
    ReadFile { reference: String, token: Token },
    /// 写入剪贴板；宿主返回系统的所有权标识。
    ClipboardWrite {
        text: Zeroizing<String>,
        token: Token,
    },
    /// 仅当剪贴板仍属于 `owner` 时清除。
    ClipboardClearIfOwner { owner: String },
    /// 在该时刻调用 `report(Outcome::Woke)`。
    WakeAt { at_ms: u64 },
}

/// 宿主交回的平台结果。
#[derive(Debug)]
pub enum Outcome {
    FileRead {
        token: Token,
        result: Result<Vec<u8>, FileError>,
    },
    ClipboardWritten {
        token: Token,
        owner: Option<String>,
    },
    Woke,
}

/// 平台读文件的结构化失败。
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum FileError {
    NotFound,
    PermissionDenied,
    Io,
}

/// 打开或解锁失败的分类，UI 据此选择文案。
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum OpenError {
    Read(ReadError),
    NotFound,
    PermissionDenied,
    Io,
    /// 已锁定或已切换，请求的会话不存在。
    StaleSession,
    /// 已有解锁进行中。
    Busy,
    /// 条目、分组或字段不存在。
    NoSuchItem,
}

/// 状态变化通知，UI 据此刷新。
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Event {
    Unlocked,
    UnlockFailed(OpenError),
    Locked,
    ClipboardCleared,
}

/// 一次调用的结果：要执行的效果与发生的事件。
#[derive(Debug, Default, PartialEq, Eq)]
pub struct Reply {
    pub effects: Vec<Effect>,
    pub events: Vec<Event>,
}

/// 会话状态快照，不含秘密。
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct SessionStatus {
    pub reference: String,
    pub unlocked: bool,
    pub unlocking: bool,
    pub lock_at_ms: Option<u64>,
}

struct PendingUnlock {
    token: Token,
    epoch: u64,
    password: Zeroizing<String>,
}

struct Clip {
    token: Token,
    owner: Option<String>,
    clear_at_ms: u64,
}

struct Unlocked {
    database: Database,
    lock_at_ms: u64,
}

#[derive(Default)]
struct State {
    epoch: u64,
    next_token: Token,
    reference: Option<String>,
    pending: Option<PendingUnlock>,
    unlocked: Option<Unlocked>,
    clip: Option<Clip>,
    idle_ms: u64,
    clipboard_ms: u64,
}

impl State {
    fn token(&mut self) -> Token {
        self.next_token += 1;
        self.next_token
    }

    fn wake(&self) -> Option<Effect> {
        let lock = self.unlocked.as_ref().map(|u| u.lock_at_ms);
        let clear = self
            .clip
            .as_ref()
            .filter(|c| c.owner.is_some())
            .map(|c| c.clear_at_ms);
        lock.into_iter()
            .chain(clear)
            .min()
            .map(|at_ms| Effect::WakeAt { at_ms })
    }

    fn lock(&mut self, reply: &mut Reply) {
        self.epoch += 1;
        self.pending = None;
        let was_unlocked = self.unlocked.take().is_some();
        if let Some(clip) = self.clip.take()
            && let Some(owner) = clip.owner
        {
            reply.effects.push(Effect::ClipboardClearIfOwner { owner });
        }
        if was_unlocked {
            reply.events.push(Event::Locked);
        }
    }
}

/// 单库会话主机。所有方法线程安全。
pub struct Core {
    state: Mutex<State>,
}

impl Default for Core {
    fn default() -> Self {
        Self::new()
    }
}

impl Core {
    pub fn new() -> Self {
        Self {
            state: Mutex::new(State {
                idle_ms: DEFAULT_IDLE_MS,
                clipboard_ms: DEFAULT_CLIPBOARD_MS,
                ..State::default()
            }),
        }
    }

    fn with<T>(&self, f: impl FnOnce(&mut State) -> T) -> T {
        let mut state = self.state.lock().unwrap_or_else(|e| e.into_inner());
        f(&mut state)
    }

    /// 设置自动锁定与剪贴板清除时长。
    pub fn configure(&self, idle_ms: u64, clipboard_ms: u64) {
        self.with(|s| {
            s.idle_ms = idle_ms.max(1);
            s.clipboard_ms = clipboard_ms.max(1);
        });
    }

    /// 开始解锁：锁定当前库，请求宿主读文件。
    pub fn unlock(&self, reference: &str, password: &str) -> Result<Reply, OpenError> {
        if password.len() > kdbx::MAX_PASSWORD_BYTES {
            return Err(OpenError::Read(ReadError::PasswordTooLong));
        }
        self.with(|s| {
            if s.pending.is_some() {
                return Err(OpenError::Busy);
            }
            let mut reply = Reply::default();
            s.lock(&mut reply);
            let token = s.token();
            s.reference = Some(reference.to_owned());
            s.pending = Some(PendingUnlock {
                token,
                epoch: s.epoch,
                password: Zeroizing::new(password.to_owned()),
            });
            reply.effects.push(Effect::ReadFile {
                reference: reference.to_owned(),
                token,
            });
            Ok(reply)
        })
    }

    /// 手动锁定：清空秘密，epoch 加 1，在途结果作废。
    pub fn lock(&self) -> Reply {
        self.with(|s| {
            let mut reply = Reply::default();
            s.lock(&mut reply);
            reply
        })
    }

    /// 用户活动：延后空闲截止时间。
    pub fn activity(&self, now_ms: u64) -> Reply {
        self.with(|s| {
            let idle = s.idle_ms;
            if let Some(u) = s.unlocked.as_mut() {
                u.lock_at_ms = now_ms.saturating_add(idle);
            }
            Reply {
                effects: s.wake().into_iter().collect(),
                events: vec![],
            }
        })
    }

    pub fn status(&self) -> Option<SessionStatus> {
        self.with(|s| {
            s.reference.clone().map(|reference| SessionStatus {
                reference,
                unlocked: s.unlocked.is_some(),
                unlocking: s.pending.is_some(),
                lock_at_ms: s.unlocked.as_ref().map(|u| u.lock_at_ms),
            })
        })
    }

    /// 宿主交回平台结果。过期 token 的结果被丢弃。
    pub fn report(&self, outcome: Outcome, now_ms: u64) -> Reply {
        let mut reply = Reply::default();
        match outcome {
            Outcome::FileRead { token, result } => {
                let pending = self.with(|s| match &s.pending {
                    Some(p) if p.token == token && p.epoch == s.epoch => s.pending.take(),
                    _ => None,
                });
                let Some(pending) = pending else {
                    return reply;
                };
                // KDF 在锁外计算，lock() 不被阻塞。
                let decoded = result
                    .map_err(|e| match e {
                        FileError::NotFound => OpenError::NotFound,
                        FileError::PermissionDenied => OpenError::PermissionDenied,
                        FileError::Io => OpenError::Io,
                    })
                    .and_then(|bytes| {
                        kdbx::read(&bytes, &pending.password).map_err(OpenError::Read)
                    });
                self.with(|s| {
                    if s.epoch != pending.epoch {
                        return; // 解码期间被锁定或切换。
                    }
                    match decoded {
                        Ok(database) => {
                            let lock_at_ms = now_ms.saturating_add(s.idle_ms);
                            s.unlocked = Some(Unlocked {
                                database,
                                lock_at_ms,
                            });
                            reply.events.push(Event::Unlocked);
                        }
                        Err(e) => reply.events.push(Event::UnlockFailed(e)),
                    }
                    reply.effects.extend(s.wake());
                });
            }
            Outcome::ClipboardWritten { token, owner } => self.with(|s| {
                let clipboard_ms = s.clipboard_ms;
                let unlocked = s.unlocked.is_some();
                match s.clip.as_mut() {
                    Some(c) if c.token == token && unlocked => {
                        c.owner = owner;
                        c.clear_at_ms = now_ms.saturating_add(clipboard_ms);
                    }
                    // 锁定或被新复制替换后才回来的写入：立即清除。
                    _ => {
                        if let Some(owner) = owner {
                            reply.effects.push(Effect::ClipboardClearIfOwner { owner });
                        }
                    }
                }
                reply.effects.extend(s.wake());
            }),
            Outcome::Woke => self.with(|s| {
                if s.unlocked.as_ref().is_some_and(|u| now_ms >= u.lock_at_ms) {
                    s.lock(&mut reply);
                }
                if s.clip
                    .as_ref()
                    .is_some_and(|c| c.owner.is_some() && now_ms >= c.clear_at_ms)
                    && let Some(owner) = s.clip.take().and_then(|c| c.owner)
                {
                    reply.effects.push(Effect::ClipboardClearIfOwner { owner });
                    reply.events.push(Event::ClipboardCleared);
                }
                reply.effects.extend(s.wake());
            }),
        }
        reply
    }

    /// 已解锁时读取模型。
    pub fn with_database<T>(&self, f: impl FnOnce(&Database) -> T) -> Result<T, OpenError> {
        self.with(|s| {
            s.unlocked
                .as_ref()
                .map(|u| f(&u.database))
                .ok_or(OpenError::StaleSession)
        })
    }

    /// 请求写入敏感文本到剪贴板，替换之前的复制。
    pub fn copy_text(&self, text: Zeroizing<String>) -> Result<Reply, OpenError> {
        self.with(|s| {
            if s.unlocked.is_none() {
                return Err(OpenError::StaleSession);
            }
            let token = s.token();
            let mut effects = vec![];
            if let Some(owner) = s.clip.take().and_then(|c| c.owner) {
                effects.push(Effect::ClipboardClearIfOwner { owner });
            }
            s.clip = Some(Clip {
                token,
                owner: None,
                clear_at_ms: u64::MAX,
            });
            effects.push(Effect::ClipboardWrite { text, token });
            Ok(Reply {
                effects,
                events: vec![],
            })
        })
    }
}

#[cfg(test)]
pub(crate) mod tests {
    use super::*;
    use keepass::{DatabaseKey, config::KdfConfig};

    pub(crate) const PASSWORD: &str = "synthetic-fixture-only";

    pub(crate) fn fixture() -> Vec<u8> {
        let mut database = Database::new();
        database.config.kdf_config = KdfConfig::Aes { rounds: 10 };
        {
            let mut root = database.root_mut();
            let mut entry = root.add_entry();
            entry.set_unprotected(keepass::db::fields::TITLE, "Synthetic mail");
            entry.set_protected(keepass::db::fields::PASSWORD, "SYNTHETIC_SENTINEL");
        }
        let mut out = vec![];
        database
            .save(&mut out, DatabaseKey::new().with_password(PASSWORD))
            .unwrap();
        out
    }

    fn read_token(reply: &Reply) -> Token {
        match reply.effects.last() {
            Some(Effect::ReadFile { token, .. }) => *token,
            other => panic!("expected ReadFile, got {other:?}"),
        }
    }

    fn write_token(reply: Reply) -> Token {
        match reply.effects.into_iter().last() {
            Some(Effect::ClipboardWrite { token, .. }) => token,
            other => panic!("expected ClipboardWrite, got {other:?}"),
        }
    }

    pub(crate) fn unlocked(now: u64) -> Core {
        let core = Core::new();
        let token = read_token(&core.unlock("ref-1", PASSWORD).unwrap());
        let reply = core.report(
            Outcome::FileRead {
                token,
                result: Ok(fixture()),
            },
            now,
        );
        assert_eq!(reply.events, vec![Event::Unlocked]);
        core
    }

    #[test]
    fn unlock_reads_file_then_unlocks_and_schedules_idle_lock() {
        let core = Core::new();
        let token = read_token(&core.unlock("ref-1", PASSWORD).unwrap());
        assert!(core.status().unwrap().unlocking);
        let reply = core.report(
            Outcome::FileRead {
                token,
                result: Ok(fixture()),
            },
            1000,
        );
        assert_eq!(reply.events, vec![Event::Unlocked]);
        assert_eq!(
            reply.effects,
            vec![Effect::WakeAt {
                at_ms: 1000 + DEFAULT_IDLE_MS
            }]
        );
        assert!(core.status().unwrap().unlocked);
    }

    #[test]
    fn wrong_password_and_file_errors_are_classified() {
        let core = Core::new();
        let token = read_token(&core.unlock("ref-1", "wrong").unwrap());
        let reply = core.report(
            Outcome::FileRead {
                token,
                result: Ok(fixture()),
            },
            0,
        );
        assert_eq!(
            reply.events,
            vec![Event::UnlockFailed(OpenError::Read(
                ReadError::WrongPassword
            ))]
        );
        let token = read_token(&core.unlock("ref-1", PASSWORD).unwrap());
        let reply = core.report(
            Outcome::FileRead {
                token,
                result: Err(FileError::PermissionDenied),
            },
            0,
        );
        assert_eq!(
            reply.events,
            vec![Event::UnlockFailed(OpenError::PermissionDenied)]
        );
    }

    #[test]
    fn lock_revokes_in_flight_read() {
        let core = Core::new();
        let token = read_token(&core.unlock("ref-1", PASSWORD).unwrap());
        core.lock();
        let reply = core.report(
            Outcome::FileRead {
                token,
                result: Ok(fixture()),
            },
            0,
        );
        assert_eq!(reply, Reply::default());
        assert!(!core.status().unwrap().unlocked);
    }

    #[test]
    fn concurrent_unlock_is_busy() {
        let core = Core::new();
        core.unlock("ref-1", PASSWORD).unwrap();
        assert_eq!(core.unlock("ref-1", PASSWORD).err(), Some(OpenError::Busy));
    }

    #[test]
    fn idle_deadline_locks_and_activity_extends_it() {
        let core = unlocked(0);
        core.activity(1000);
        let r = core.report(Outcome::Woke, DEFAULT_IDLE_MS);
        assert!(r.events.is_empty());
        let r = core.report(Outcome::Woke, 1000 + DEFAULT_IDLE_MS);
        assert_eq!(r.events, vec![Event::Locked]);
        assert_eq!(
            core.with_database(|_| ()).err(),
            Some(OpenError::StaleSession)
        );
    }

    #[test]
    fn clipboard_clears_only_own_copy_on_deadline_and_on_lock() {
        let core = unlocked(0);
        let token = write_token(core.copy_text(Zeroizing::new("s".into())).unwrap());
        core.report(
            Outcome::ClipboardWritten {
                token,
                owner: Some("c1".into()),
            },
            0,
        );
        let r = core.report(Outcome::Woke, DEFAULT_CLIPBOARD_MS);
        assert!(
            r.effects
                .contains(&Effect::ClipboardClearIfOwner { owner: "c1".into() })
        );
        assert_eq!(r.events, vec![Event::ClipboardCleared]);

        let token = write_token(core.copy_text(Zeroizing::new("s".into())).unwrap());
        core.report(
            Outcome::ClipboardWritten {
                token,
                owner: Some("c2".into()),
            },
            0,
        );
        let r = core.lock();
        assert_eq!(
            r.effects,
            vec![Effect::ClipboardClearIfOwner { owner: "c2".into() }]
        );
    }

    #[test]
    fn clipboard_write_returning_after_lock_is_cleared_immediately() {
        let core = unlocked(0);
        let token = write_token(core.copy_text(Zeroizing::new("s".into())).unwrap());
        core.lock();
        let r = core.report(
            Outcome::ClipboardWritten {
                token,
                owner: Some("c3".into()),
            },
            0,
        );
        assert_eq!(
            r.effects,
            vec![Effect::ClipboardClearIfOwner { owner: "c3".into() }]
        );
        assert!(core.copy_text(Zeroizing::new("s".into())).is_err());
    }
}
