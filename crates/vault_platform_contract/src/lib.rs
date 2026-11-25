//! Platform contract (architecture-boundaries.md "完成标准" gates 2 and 3).
//!
//! [`Platform`] is the only surface a new platform implements: one call per
//! atomic capability, returning facts or a structured error. [`drive`] is the
//! generic host executor: it runs every effect Rust issues and hands each
//! result back with its original token, knowing no flow and comparing no
//! token. [`FakePlatform`] implements only the capability list, so a product
//! flow that completes under it needs nothing platform-specific beyond that
//! list.

use std::collections::HashMap;

use serde_json::{Value, json};
use vault_native::effect::{
    Capability, EffectError, EffectResult, EffectRuntime, Intent, Outcome, Step,
};

/// What a platform implements. Nothing else may be required of it.
pub trait Platform {
    fn invoke(&mut self, capability: Capability, args: &Value) -> Outcome;
}

/// Generic executor. Returns the final non-effect step.
pub fn drive(
    runtime: &mut EffectRuntime,
    platform: &mut dyn Platform,
    intent: &Intent,
) -> Result<Step, EffectError> {
    let mut queue = vec![runtime.submit_intent(intent)?];
    let mut last = Step::Idle;
    while let Some(step) = queue.pop() {
        match step {
            Step::Effects { effects } => {
                for effect in effects {
                    let outcome = platform.invoke(effect.capability, &effect.args);
                    queue.push(runtime.complete_effect(&EffectResult {
                        id: effect.id,
                        token: effect.token,
                        outcome,
                    })?);
                }
            }
            other => last = other,
        }
    }
    Ok(last)
}

/// In-memory platform implementing exactly the capability list. Handles are
/// opaque integers; it keeps no business state.
#[derive(Default)]
pub struct FakePlatform {
    next_handle: u64,
    open: HashMap<u64, Capability>,
    clipboard: Option<(String, u64)>,
    /// Capabilities to report as unimplemented, simulating a partial port.
    pub missing: Vec<Capability>,
    /// Every call, in order, for assertions.
    pub calls: Vec<Capability>,
}

impl FakePlatform {
    /// A partial port: these capabilities report unimplemented.
    pub fn without(missing: Vec<Capability>) -> Self {
        Self {
            missing,
            ..Self::default()
        }
    }

    pub fn open_handles(&self) -> usize {
        self.open.len()
    }

    fn grant(&mut self, by: Capability) -> Outcome {
        self.next_handle += 1;
        self.open.insert(self.next_handle, by);
        Outcome::Ok {
            value: json!({ "handle": self.next_handle }),
        }
    }

    fn release(&mut self, args: &Value, granted_by: &[Capability]) -> Outcome {
        let Some(handle) = args.get("handle").and_then(Value::as_u64) else {
            return failed("invalidArgument");
        };
        match self.open.get(&handle) {
            Some(by) if granted_by.contains(by) => {
                self.open.remove(&handle);
                Outcome::Ok { value: Value::Null }
            }
            _ => failed("unknownHandle"),
        }
    }
}

fn failed(code: &str) -> Outcome {
    Outcome::Failed {
        code: code.to_owned(),
    }
}

impl Platform for FakePlatform {
    fn invoke(&mut self, capability: Capability, args: &Value) -> Outcome {
        use Capability as C;
        self.calls.push(capability);
        if self.missing.contains(&capability) {
            return Outcome::Unimplemented;
        }
        match capability {
            C::BeginAccess | C::CreateReference | C::ResolveReference => self.grant(capability),
            C::EndAccess => self.release(args, &[C::BeginAccess]),
            C::ReleaseReference => self.release(args, &[C::CreateReference, C::ResolveReference]),
            C::ClipboardWrite => {
                let Some(text) = args.get("text").and_then(Value::as_str) else {
                    return failed("invalidArgument");
                };
                self.next_handle += 1;
                self.clipboard = Some((text.to_owned(), self.next_handle));
                Outcome::Ok {
                    value: json!({ "token": self.next_handle }),
                }
            }
            C::ClipboardClearIfToken => {
                // Tokens arrive as opaque strings from Rust; the fake parses its own.
                let token = args.get("token").and_then(|t| {
                    t.as_u64()
                        .or_else(|| t.as_str().and_then(|s| s.parse().ok()))
                });
                let cleared =
                    matches!((&self.clipboard, token), (Some((_, t)), Some(a)) if *t == a);
                if cleared {
                    self.clipboard = None;
                }
                Outcome::Ok {
                    value: json!({ "cleared": cleared, "done": true, "wasOwned": cleared }),
                }
            }
            C::FileIdentity => match args.get("handle").and_then(Value::as_u64) {
                Some(h) if self.open.contains_key(&h) => Outcome::Ok {
                    value: json!({ "device": 1, "inode": h }),
                },
                _ => failed("unknownHandle"),
            },
            // Remaining capabilities report a neutral fact; contracts that
            // need richer behaviour extend the fake when their flow migrates.
            _ => Outcome::Ok { value: Value::Null },
        }
    }
}
