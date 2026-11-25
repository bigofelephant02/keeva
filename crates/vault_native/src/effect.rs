//! Effect-instruction runtime (design.md phase 1).
//!
//! UI submits intents; Rust flows answer with a [`Step`]: a batch of
//! [`Effect`]s naming one atomic platform capability each, a new UI state, or
//! completion. The host executor runs each effect and returns an
//! [`EffectResult`] carrying the original opaque token. Only this module
//! decodes tokens and decides staleness (epoch/generation); a stale result
//! that still owns a system handle is answered with the matching release
//! effect so platform resources never leak and the platform never compares.

use std::collections::HashMap;

use base64::Engine as _;
use base64::engine::general_purpose::URL_SAFE_NO_PAD;
use serde::{Deserialize, Serialize};
use serde_json::Value;

/// Atomic capabilities from architecture-boundaries.md "能力清单".
/// Adding a variant requires updating that list first.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum Capability {
    PickOpenFile,
    PickSaveFile,
    PickDirectory,
    CreateReference,
    ResolveReference,
    ReleaseReference,
    BeginAccess,
    EndAccess,
    OpenFd,
    AtomicReplace,
    FileIdentity,
    KeychainPut,
    KeychainGet,
    KeychainDelete,
    AuthenticateUser,
    ClipboardWrite,
    ClipboardClearIfToken,
    ClipboardReadImage,
    DecodeQrCode,
    SecureFieldFocus,
    SecureFieldBlur,
    SecureFieldReplace,
    MenuUpdate,
    Quit,
    OpenUrl,
    LocalSocket,
    VerifyPeerSignature,
}

impl Capability {
    // TODO: effect runtime not yet wired to the bridge; remove allow when connected.
    #[allow(dead_code)]
    pub const ALL: [Capability; 27] = [
        Self::PickOpenFile,
        Self::PickSaveFile,
        Self::PickDirectory,
        Self::CreateReference,
        Self::ResolveReference,
        Self::ReleaseReference,
        Self::BeginAccess,
        Self::EndAccess,
        Self::OpenFd,
        Self::AtomicReplace,
        Self::FileIdentity,
        Self::KeychainPut,
        Self::KeychainGet,
        Self::KeychainDelete,
        Self::AuthenticateUser,
        Self::ClipboardWrite,
        Self::ClipboardClearIfToken,
        Self::ClipboardReadImage,
        Self::DecodeQrCode,
        Self::SecureFieldFocus,
        Self::SecureFieldBlur,
        Self::SecureFieldReplace,
        Self::MenuUpdate,
        Self::Quit,
        Self::OpenUrl,
        Self::LocalSocket,
        Self::VerifyPeerSignature,
    ];

    /// For a successful outcome that hands Rust a system handle, the
    /// capability that releases it (driven by Rust, executed by the platform).
    pub fn release(self) -> Option<Capability> {
        match self {
            Self::BeginAccess => Some(Self::EndAccess),
            Self::CreateReference | Self::ResolveReference => Some(Self::ReleaseReference),
            _ => None,
        }
    }
}

/// One instruction for the generic host executor.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct Effect {
    pub id: u64,
    pub capability: Capability,
    pub args: Value,
    /// Opaque to every layer except this module.
    pub token: String,
}

/// Raw platform outcome: facts or a structured error, never user text.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(tag = "kind", rename_all = "camelCase")]
pub enum Outcome {
    Ok { value: Value },
    Cancelled,
    Failed { code: String },
    Unimplemented,
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct EffectResult {
    pub id: u64,
    pub token: String,
    pub outcome: Outcome,
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct Intent {
    pub flow: String,
    #[serde(default)]
    pub args: Value,
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(tag = "kind", rename_all = "camelCase")]
pub enum Step {
    Effects {
        effects: Vec<Effect>,
    },
    State {
        state: Value,
    },
    Done {
        value: Value,
    },
    /// Nothing for the host to do (e.g. a stale result was discarded).
    Idle,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum EffectError {
    UnknownFlow,
    InvalidToken,
    UnknownEffect,
    InvalidArgument,
}

/// What a flow asks for next.
// TODO: effect runtime not yet wired to the bridge.
#[allow(dead_code)]
pub enum FlowReply {
    Effects(Vec<(Capability, Value)>),
    State(Value),
    Done(Value),
}

/// A Rust business flow driven by intents and effect results.
pub trait Flow: Send {
    fn start(&mut self, args: &Value) -> Result<FlowReply, EffectError>;
    fn resume(
        &mut self,
        capability: Capability,
        outcome: &Outcome,
    ) -> Result<FlowReply, EffectError>;
}

type FlowFactory = fn() -> Box<dyn Flow>;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
struct TokenFields {
    instance: u64,
    epoch: u64,
    generation: u64,
    nonce: u64,
}

fn encode_token(fields: TokenFields) -> String {
    let mut raw = [0u8; 32];
    raw[0..8].copy_from_slice(&fields.instance.to_le_bytes());
    raw[8..16].copy_from_slice(&fields.epoch.to_le_bytes());
    raw[16..24].copy_from_slice(&fields.generation.to_le_bytes());
    raw[24..32].copy_from_slice(&fields.nonce.to_le_bytes());
    URL_SAFE_NO_PAD.encode(raw)
}

fn decode_token(token: &str) -> Result<TokenFields, EffectError> {
    if token.len() > 64 {
        return Err(EffectError::InvalidToken);
    }
    let raw = URL_SAFE_NO_PAD
        .decode(token)
        .map_err(|_| EffectError::InvalidToken)?;
    let raw: [u8; 32] = raw.try_into().map_err(|_| EffectError::InvalidToken)?;
    let word = |i: usize| u64::from_le_bytes(raw[i..i + 8].try_into().expect("8 bytes"));
    Ok(TokenFields {
        instance: word(0),
        epoch: word(8),
        generation: word(16),
        nonce: word(24),
    })
}

struct Pending {
    run: u64,
    capability: Capability,
    nonce: u64,
    generation: u64,
}

struct Run {
    flow: Box<dyn Flow>,
    generation: u64,
    outstanding: usize,
}

/// Owns every in-flight effect and the only staleness decision.
pub struct EffectRuntime {
    instance: u64,
    epoch: u64,
    next_id: u64,
    next_run: u64,
    next_generation: u64,
    flows: HashMap<&'static str, FlowFactory>,
    runs: HashMap<u64, Run>,
    pending: HashMap<u64, Pending>,
}

impl EffectRuntime {
    pub fn new(instance: u64) -> Self {
        Self {
            instance,
            epoch: 1,
            next_id: 1,
            next_run: 1,
            next_generation: 1,
            flows: HashMap::new(),
            runs: HashMap::new(),
            pending: HashMap::new(),
        }
    }

    pub fn register(&mut self, name: &'static str, factory: FlowFactory) {
        self.flows.insert(name, factory);
    }

    /// Lock / shutdown / vault switch: every in-flight result becomes stale.
    #[allow(dead_code)] // TODO: effect runtime not yet wired.
    pub fn revoke_all(&mut self) {
        self.epoch += 1;
        self.runs.clear();
    }

    pub fn submit_intent(&mut self, intent: &Intent) -> Result<Step, EffectError> {
        let factory = *self
            .flows
            .get(intent.flow.as_str())
            .ok_or(EffectError::UnknownFlow)?;
        let mut flow = factory();
        let reply = flow.start(&intent.args)?;
        let run = self.next_run;
        self.next_run += 1;
        let generation = self.next_generation;
        self.next_generation += 1;
        self.runs.insert(
            run,
            Run {
                flow,
                generation,
                outstanding: 0,
            },
        );
        Ok(self.apply(run, reply))
    }

    pub fn complete_effect(&mut self, result: &EffectResult) -> Result<Step, EffectError> {
        let fields = decode_token(&result.token)?;
        if fields.instance != self.instance {
            return Err(EffectError::InvalidToken);
        }
        let pending = self
            .pending
            .remove(&result.id)
            .ok_or(EffectError::UnknownEffect)?;
        if pending.nonce != fields.nonce || pending.generation != fields.generation {
            // Not ours: put it back untouched and reject.
            self.pending.insert(result.id, pending);
            return Err(EffectError::InvalidToken);
        }
        let live = fields.epoch == self.epoch
            && self
                .runs
                .get(&pending.run)
                .is_some_and(|run| run.generation == fields.generation);
        if !live {
            return Ok(self.release_stale(pending.capability, &result.outcome));
        }
        let run = self.runs.get_mut(&pending.run).expect("live run");
        run.outstanding -= 1;
        let reply = run.flow.resume(pending.capability, &result.outcome)?;
        Ok(self.apply(pending.run, reply))
    }

    fn release_stale(&mut self, capability: Capability, outcome: &Outcome) -> Step {
        let (Some(release), Outcome::Ok { value }) = (capability.release(), outcome) else {
            return Step::Idle;
        };
        let Some(handle) = value.get("handle").cloned() else {
            return Step::Idle;
        };
        // Release effects are fire-and-forget: tracked under no run.
        let effect = self.issue(0, 0, release, serde_json::json!({ "handle": handle }));
        Step::Effects {
            effects: vec![effect],
        }
    }

    fn issue(&mut self, run: u64, generation: u64, capability: Capability, args: Value) -> Effect {
        let id = self.next_id;
        self.next_id += 1;
        let nonce = id.wrapping_mul(0x9E37_79B9_7F4A_7C15) ^ self.instance;
        let token = encode_token(TokenFields {
            instance: self.instance,
            epoch: self.epoch,
            generation,
            nonce,
        });
        self.pending.insert(
            id,
            Pending {
                run,
                capability,
                nonce,
                generation,
            },
        );
        Effect {
            id,
            capability,
            args,
            token,
        }
    }

    fn apply(&mut self, run: u64, reply: FlowReply) -> Step {
        match reply {
            FlowReply::Effects(requests) => {
                let generation = self.runs[&run].generation;
                let effects: Vec<Effect> = requests
                    .into_iter()
                    .map(|(capability, args)| self.issue(run, generation, capability, args))
                    .collect();
                self.runs.get_mut(&run).expect("run").outstanding += effects.len();
                Step::Effects { effects }
            }
            FlowReply::State(state) => Step::State { state },
            FlowReply::Done(value) => {
                if self.runs.get(&run).is_some_and(|r| r.outstanding == 0) {
                    self.runs.remove(&run);
                }
                Step::Done { value }
            }
        }
    }

    #[cfg(test)]
    fn pending_len(&self) -> usize {
        self.pending.len()
    }
}

/// Input cap for one intent or one effect result.
pub const INPUT_MAX: usize = 256 * 1024;
/// Output cap for one Step. Callers must provide at least this much space up
/// front: submit/complete mutate state, so a BufferTooSmall retry would
/// replay a step.
pub const STEP_MAX: usize = 1024 * 1024;

/// Every product flow driven by effect instructions. The FFI runtime and the
/// FakePlatform contract tests register the same set.
pub fn register_product_flows(runtime: &mut EffectRuntime) {
    runtime.register(
        "clipboardExpiry",
        crate::clipboard_expiry::ExpiryFlow::boxed,
    );
    runtime.register(
        "openEntryWebsite",
        crate::typed_website::OpenWebsiteFlow::boxed,
    );
}

fn runtime() -> &'static std::sync::Mutex<EffectRuntime> {
    static RUNTIME: std::sync::OnceLock<std::sync::Mutex<EffectRuntime>> =
        std::sync::OnceLock::new();
    RUNTIME.get_or_init(|| {
        let mut seed = [0u8; 8];
        let _ = getrandom::fill(&mut seed);
        let mut runtime = EffectRuntime::new(u64::from_le_bytes(seed) | 1);
        register_product_flows(&mut runtime);
        std::sync::Mutex::new(runtime)
    })
}

impl From<EffectError> for vault_domain::CoreError {
    fn from(error: EffectError) -> Self {
        match error {
            EffectError::UnknownFlow => Self::NotFound,
            EffectError::InvalidToken | EffectError::InvalidArgument => Self::InvalidArgument,
            EffectError::UnknownEffect => Self::StaleEpoch,
        }
    }
}

/// JSON in, JSON Step out; shared by both ABI entries.
pub(crate) fn submit_json(input: &[u8]) -> Result<Vec<u8>, vault_domain::CoreError> {
    let intent: Intent =
        serde_json::from_slice(input).map_err(|_| vault_domain::CoreError::InvalidArgument)?;
    let step = runtime()
        .lock()
        .map_err(|_| vault_domain::CoreError::Internal)?
        .submit_intent(&intent)?;
    serde_json::to_vec(&step).map_err(|_| vault_domain::CoreError::Internal)
}

pub(crate) fn complete_json(input: &[u8]) -> Result<Vec<u8>, vault_domain::CoreError> {
    let result: EffectResult =
        serde_json::from_slice(input).map_err(|_| vault_domain::CoreError::InvalidArgument)?;
    let step = runtime()
        .lock()
        .map_err(|_| vault_domain::CoreError::Internal)?
        .complete_effect(&result)?;
    serde_json::to_vec(&step).map_err(|_| vault_domain::CoreError::Internal)
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    /// Test-only flow: begin access, then read identity, then end access.
    struct Probe {
        handle: Option<Value>,
    }

    impl Flow for Probe {
        fn start(&mut self, args: &Value) -> Result<FlowReply, EffectError> {
            let reference = args.get("reference").ok_or(EffectError::InvalidArgument)?;
            Ok(FlowReply::Effects(vec![(
                Capability::BeginAccess,
                json!({ "reference": reference }),
            )]))
        }

        fn resume(
            &mut self,
            capability: Capability,
            outcome: &Outcome,
        ) -> Result<FlowReply, EffectError> {
            match (capability, outcome) {
                (Capability::BeginAccess, Outcome::Ok { value }) => {
                    self.handle = value.get("handle").cloned();
                    Ok(FlowReply::Effects(vec![(
                        Capability::FileIdentity,
                        json!({ "handle": self.handle }),
                    )]))
                }
                (Capability::FileIdentity, Outcome::Ok { .. }) => Ok(FlowReply::Effects(vec![(
                    Capability::EndAccess,
                    json!({ "handle": self.handle }),
                )])),
                (Capability::EndAccess, _) => Ok(FlowReply::Done(json!({ "ok": true }))),
                (_, Outcome::Cancelled) => Ok(FlowReply::Done(json!({ "cancelled": true }))),
                _ => Ok(FlowReply::Done(json!({ "failed": true }))),
            }
        }
    }

    fn runtime() -> EffectRuntime {
        let mut runtime = EffectRuntime::new(7);
        runtime.register("probe", || Box::new(Probe { handle: None }));
        runtime
    }

    fn only(step: Step) -> Effect {
        match step {
            Step::Effects { mut effects } if effects.len() == 1 => effects.remove(0),
            other => panic!("expected one effect, got {other:?}"),
        }
    }

    fn ok(effect: &Effect, value: Value) -> EffectResult {
        EffectResult {
            id: effect.id,
            token: effect.token.clone(),
            outcome: Outcome::Ok { value },
        }
    }

    #[test]
    fn token_round_trips() {
        let fields = TokenFields {
            instance: 1,
            epoch: 2,
            generation: 3,
            nonce: u64::MAX,
        };
        assert_eq!(decode_token(&encode_token(fields)), Ok(fields));
        assert_eq!(decode_token("nope"), Err(EffectError::InvalidToken));
        assert_eq!(
            decode_token(&"A".repeat(100)),
            Err(EffectError::InvalidToken)
        );
    }

    #[test]
    fn capability_names_are_system_terms() {
        let banned = [
            "vault",
            "unlock",
            "entry",
            "recycle",
            "attachment",
            "creation",
            "recovery",
            "cleanup",
            "backup",
            "preference",
            "editing",
            "history",
            "epoch",
            "generation",
            "selection",
            "session",
        ];
        for capability in Capability::ALL {
            let name = serde_json::to_string(&capability).unwrap().to_lowercase();
            for word in banned {
                assert!(!name.contains(word), "{name} contains {word}");
            }
        }
    }

    #[test]
    fn full_round_trip_completes() {
        let mut rt = runtime();
        let begin = only(
            rt.submit_intent(&Intent {
                flow: "probe".into(),
                args: json!({ "reference": "r" }),
            })
            .unwrap(),
        );
        assert_eq!(begin.capability, Capability::BeginAccess);
        let identity = only(
            rt.complete_effect(&ok(&begin, json!({ "handle": 5 })))
                .unwrap(),
        );
        assert_eq!(identity.capability, Capability::FileIdentity);
        let end = only(
            rt.complete_effect(&ok(&identity, json!({ "dev": 1, "ino": 2 })))
                .unwrap(),
        );
        assert_eq!(end.capability, Capability::EndAccess);
        assert_eq!(end.args, json!({ "handle": 5 }));
        let done = rt.complete_effect(&ok(&end, Value::Null)).unwrap();
        assert_eq!(
            done,
            Step::Done {
                value: json!({ "ok": true })
            }
        );
        assert_eq!(rt.pending_len(), 0);
    }

    #[test]
    fn stale_handle_is_released_by_rust() {
        let mut rt = runtime();
        let begin = only(
            rt.submit_intent(&Intent {
                flow: "probe".into(),
                args: json!({ "reference": "r" }),
            })
            .unwrap(),
        );
        rt.revoke_all();
        let release = only(
            rt.complete_effect(&ok(&begin, json!({ "handle": 9 })))
                .unwrap(),
        );
        assert_eq!(release.capability, Capability::EndAccess);
        assert_eq!(release.args, json!({ "handle": 9 }));
        assert_eq!(
            rt.complete_effect(&ok(&release, Value::Null)).unwrap(),
            Step::Idle
        );
        assert_eq!(rt.pending_len(), 0);
    }

    #[test]
    fn stale_result_without_handle_is_dropped() {
        let mut rt = runtime();
        let begin = only(
            rt.submit_intent(&Intent {
                flow: "probe".into(),
                args: json!({ "reference": "r" }),
            })
            .unwrap(),
        );
        rt.revoke_all();
        let cancelled = EffectResult {
            id: begin.id,
            token: begin.token.clone(),
            outcome: Outcome::Cancelled,
        };
        assert_eq!(rt.complete_effect(&cancelled).unwrap(), Step::Idle);
    }

    #[test]
    fn forged_or_replayed_tokens_are_rejected() {
        let mut rt = runtime();
        let begin = only(
            rt.submit_intent(&Intent {
                flow: "probe".into(),
                args: json!({ "reference": "r" }),
            })
            .unwrap(),
        );
        let mut forged = ok(&begin, json!({ "handle": 1 }));
        forged.token = encode_token(TokenFields {
            instance: 7,
            epoch: 1,
            generation: 1,
            nonce: 0,
        });
        assert_eq!(rt.complete_effect(&forged), Err(EffectError::InvalidToken));
        let other = EffectRuntime::new(8);
        let _ = other;
        let genuine = ok(&begin, json!({ "handle": 1 }));
        rt.complete_effect(&genuine).unwrap();
        assert_eq!(
            rt.complete_effect(&genuine),
            Err(EffectError::UnknownEffect)
        );
    }

    #[test]
    fn unknown_flow_is_explicit_failure() {
        let mut rt = runtime();
        assert_eq!(
            rt.submit_intent(&Intent {
                flow: "nope".into(),
                args: Value::Null
            }),
            Err(EffectError::UnknownFlow)
        );
    }
}
