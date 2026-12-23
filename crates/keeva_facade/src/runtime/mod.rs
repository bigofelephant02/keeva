//! Process-wide background runtime replacing Dart `EffectHost`, `LocalIpcRelay`,
//! and `CloseCoordinator`. Owns effect dispatch, wake scheduling, local IPC,
//! background tray projection, close coordination, and UI push subscriptions.

pub(crate) mod close_driver;
pub(crate) mod labels;
pub(crate) mod ui_hub;
pub(crate) mod wake;

use std::collections::{HashMap, VecDeque};
use std::path::PathBuf;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex, OnceLock, mpsc};
use std::thread;

use keeva_core::menu::Context as MenuContext;
use keeva_core::{
    CloseCoordinationKind, CloseCoordinationStep, Core, Event, HttpTaskSpec, LocalIpcEvent,
    MenuItemAction, Reply, SystemEvent,
};
use keeva_platform::{
    Effect, EffectClass, FileError, KeychainPolicy, KeychainPromptKind, Outcome, Platform,
    PlatformFailure, SystemErrorDetail,
};

use crate::api::session_conversions::map_reply_event;
use crate::api::session_views::EventView;
use crate::http::transport;
use crate::local_ipc::LocalIpcServer;
use close_driver::{CloseHostCallbacks, CloseRuntimeDriver};
use ui_hub::{MAIN_WINDOW_ID, UiBootstrap, UiLaunchIntent, UiSink, UiSubscriptionHub};
use wake::{WakeScheduler, now_wall_ms};

pub(crate) struct CommandResult {
    pub(crate) state_seq: u64,
    pub(crate) changed: bool,
    pub(crate) events: Vec<EventView>,
}

fn map_events(events: Vec<Event>) -> (bool, bool, Vec<EventView>) {
    let mut has_lock = false;
    let mut has_unlock = false;
    let mut mapped = Vec::with_capacity(events.len());
    for event in events {
        if matches!(event, Event::Locked(_)) {
            has_lock = true;
        } else if matches!(event, Event::Unlocked) {
            has_unlock = true;
        }
        if let Some(view) = map_reply_event(event) {
            mapped.push(view);
        }
    }
    (has_lock, has_unlock, mapped)
}

enum WorkItem {
    Effect(Effect),
    Http(HttpTaskSpec),
}

enum IpcJob {
    Message(LocalIpcEvent),
}

struct IpcQueues {
    senders: HashMap<String, mpsc::Sender<IpcJob>>,
}

pub(crate) struct HostRuntime {
    core: Arc<Core>,
    platform: Arc<dyn Platform>,
    close_callbacks: Arc<dyn CloseHostCallbacks>,
    locale: Mutex<String>,
    ipc: Arc<LocalIpcServer>,
    ipc_queues: Arc<Mutex<IpcQueues>>,
    wake: WakeScheduler,
    ui_hub: UiSubscriptionHub,
    close_driver: CloseRuntimeDriver,
    stopped: AtomicBool,
    support_dir_started: AtomicBool,
    runtime_self: OnceLock<std::sync::Weak<HostRuntime>>,
}

static GLOBAL_RUNTIME: OnceLock<Arc<HostRuntime>> = OnceLock::new();

pub(crate) fn shared_core() -> Arc<Core> {
    static CORE: OnceLock<Arc<Core>> = OnceLock::new();
    Arc::clone(CORE.get_or_init(|| Arc::new(Core::new())))
}

pub(crate) fn parse_biometric_capability(raw: &str) -> Option<keeva_platform::BiometricMethod> {
    match raw {
        "touchId" => Some(keeva_platform::BiometricMethod::TouchId),
        "faceId" => Some(keeva_platform::BiometricMethod::FaceId),
        "fingerprint" => Some(keeva_platform::BiometricMethod::Fingerprint),
        "device" | "other" => Some(keeva_platform::BiometricMethod::Device),
        "windowsHello" => Some(keeva_platform::BiometricMethod::WindowsHello),
        _ => None,
    }
}

pub(crate) fn background_menu_context() -> MenuContext {
    MenuContext {
        window: "background".to_owned(),
        ..MenuContext::default()
    }
}

fn is_read_only_work(item: &WorkItem) -> bool {
    match item {
        WorkItem::Effect(effect) => {
            matches!(effect.execution_class(), EffectClass::HeadlessReadOnly)
                || matches!(
                    effect,
                    Effect::ClipboardReadImage { .. } | Effect::CaptureScreenImage { .. }
                )
        }
        WorkItem::Http(task) => !task.mutating,
    }
}

fn platform_result_to_outcome<T, E>(
    result: Result<T, PlatformFailure<E>>,
    build: impl FnOnce(Result<T, E>) -> Outcome,
) -> Outcome {
    let (res, detail) = match result {
        Ok(value) => (Ok(value), None),
        Err(PlatformFailure {
            error,
            system_error,
        }) => (Err(error), system_error),
    };
    build(res).with_system_error(detail)
}

impl HostRuntime {
    pub(crate) fn global() -> Option<&'static Arc<HostRuntime>> {
        GLOBAL_RUNTIME.get()
    }

    pub(crate) fn init(
        platform: Arc<dyn Platform>,
        close_callbacks: Arc<dyn CloseHostCallbacks>,
        support_dir: String,
        locale: String,
    ) -> Arc<HostRuntime> {
        let mut created = false;
        let rt = Arc::clone(GLOBAL_RUNTIME.get_or_init(|| {
            created = true;
            Self::construct(shared_core(), platform, close_callbacks, locale.clone())
        }));
        if !locale.trim().is_empty() {
            rt.set_locale(locale);
        }
        if (created || !rt.support_dir_started.load(Ordering::Acquire))
            && !support_dir.is_empty()
            && !rt.support_dir_started.swap(true, Ordering::AcqRel)
        {
            let reply = rt
                .core
                .start_access_in_support_dir(PathBuf::from(support_dir));
            rt.submit_sync(reply);
            rt.refresh_background_status();
        }
        rt
    }

    #[cfg(test)]
    pub(crate) fn new_for_test(
        core: Arc<Core>,
        platform: Arc<dyn Platform>,
        close_callbacks: Arc<dyn CloseHostCallbacks>,
        locale: String,
    ) -> Arc<Self> {
        Self::construct(core, platform, close_callbacks, locale)
    }

    fn construct(
        core: Arc<Core>,
        platform: Arc<dyn Platform>,
        close_callbacks: Arc<dyn CloseHostCallbacks>,
        locale: String,
    ) -> Arc<Self> {
        let weak_holder: Arc<OnceLock<std::sync::Weak<HostRuntime>>> = Arc::new(OnceLock::new());
        let ipc_weak = Arc::clone(&weak_holder);
        let ipc = Arc::new(LocalIpcServer::new(Arc::new(move |event| {
            if let Some(weak) = ipc_weak.get()
                && let Some(rt) = weak.upgrade()
            {
                rt.handle_local_ipc_event(event);
            }
        })));
        let wake_weak = Arc::clone(&weak_holder);
        let wake = WakeScheduler::new(move |now_ms| {
            if let Some(weak) = wake_weak.get()
                && let Some(rt) = weak.upgrade()
            {
                rt.handle_wake(now_ms);
            }
        });
        let rt = Arc::new(Self {
            core,
            platform,
            close_callbacks,
            locale: Mutex::new(locale),
            ipc,
            ipc_queues: Arc::new(Mutex::new(IpcQueues {
                senders: HashMap::new(),
            })),
            wake,
            ui_hub: UiSubscriptionHub::new(),
            close_driver: CloseRuntimeDriver::new(),
            stopped: AtomicBool::new(false),
            support_dir_started: AtomicBool::new(false),
            runtime_self: OnceLock::new(),
        });
        let _ = rt.runtime_self.set(Arc::downgrade(&rt));
        let _ = weak_holder.set(Arc::downgrade(&rt));
        rt
    }

    #[allow(dead_code)]
    pub(crate) fn core(&self) -> &Core {
        &self.core
    }

    pub(crate) fn locale(&self) -> String {
        self.locale
            .lock()
            .unwrap_or_else(|e| e.into_inner())
            .clone()
    }

    pub(crate) fn set_locale(&self, locale: String) {
        if locale.trim().is_empty() {
            return;
        }
        *self.locale.lock().unwrap_or_else(|e| e.into_inner()) = locale;
        if !self.stopped.load(Ordering::Acquire) && !self.ui_hub.is_main_attached() {
            self.refresh_background_status();
        }
    }

    pub(crate) fn attach_ui(&self, window_id: String, sink: UiSink) {
        self.ui_hub.attach(window_id, sink);
    }

    pub(crate) fn take_ui_bootstrap(&self, window_id: &str) -> UiBootstrap {
        self.ui_hub.take_bootstrap(window_id)
    }

    pub(crate) fn detach_ui(&self, window_id: &str) {
        self.ui_hub.detach(window_id);
        if window_id == MAIN_WINDOW_ID && !self.stopped.load(Ordering::Acquire) {
            self.refresh_background_status();
        }
    }

    pub(crate) fn wake_now(&self) {
        if !self.stopped.load(Ordering::Acquire) {
            self.wake.wake_now();
        }
    }

    pub(crate) fn report_system_event(&self, event: SystemEvent) {
        if self.stopped.load(Ordering::Acquire) {
            return;
        }
        let reply = self.core.system_event(event);
        self.submit_sync(reply);
        if matches!(event, SystemEvent::DidWake) {
            self.wake.wake_now();
        }
    }

    #[cfg_attr(target_os = "android", allow(dead_code))]
    pub(crate) fn file_dropped(&self, handle: String) {
        if self.stopped.load(Ordering::Acquire) {
            self.platform.discard_handle(&handle);
            return;
        }
        let reply = self.core.file_dropped(handle);
        self.submit_sync(reply);
    }

    #[cfg_attr(target_os = "android", allow(dead_code))]
    pub(crate) fn execute_status_action(&self, reference: &str) {
        if self.stopped.load(Ordering::Acquire) || reference.is_empty() {
            return;
        }
        let ctx = background_menu_context();
        let exec = self.core.menu_execute(reference, &ctx);
        let command = exec.command;
        match command {
            Some(MenuItemAction::OpenMain) => {
                self.ui_hub.set_launch_intent(UiLaunchIntent::OpenMain);
            }
            Some(MenuItemAction::Generator) => {
                self.ui_hub.set_launch_intent(UiLaunchIntent::OpenGenerator);
            }
            _ => {}
        }
        let has_activate = exec
            .reply
            .effects
            .iter()
            .any(|e| matches!(e, Effect::ActivateWindow));
        let has_terminate = exec
            .reply
            .effects
            .iter()
            .any(|e| matches!(e, Effect::RequestApplicationTermination));
        self.drive_reply_sync(exec.reply);
        match command {
            Some(MenuItemAction::OpenMain | MenuItemAction::Generator) if !has_activate => {
                self.platform.activate_window();
            }
            Some(MenuItemAction::AppSettings) => {
                self.platform.open_settings_window(None);
            }
            Some(MenuItemAction::Lock) => {
                self.refresh_background_status();
            }
            Some(MenuItemAction::Quit) if !has_terminate => {
                self.platform.request_application_termination();
            }
            _ => {}
        }
    }

    #[cfg_attr(target_os = "android", allow(dead_code))]
    pub(crate) fn begin_close_coordination(
        &self,
        kind: CloseCoordinationKind,
        open_secondary_ids: Vec<String>,
    ) -> CloseCoordinationStep {
        let now_ms = now_wall_ms();
        let step = self.close_driver.begin(
            &self.core,
            &*self.close_callbacks,
            kind,
            open_secondary_ids,
            now_ms,
            || self.shutdown(),
        );
        if let CloseCoordinationStep::PromptWindow { timeout_ms, .. }
        | CloseCoordinationStep::HideAndPromptNext { timeout_ms, .. } = &step
        {
            self.wake.schedule(now_ms.saturating_add(*timeout_ms));
        }
        step
    }

    #[cfg_attr(target_os = "android", allow(dead_code))]
    pub(crate) fn report_window_close_result(
        &self,
        request_id: &str,
        approved: bool,
    ) -> CloseCoordinationStep {
        let now_ms = now_wall_ms();
        let step = self.close_driver.report_window_result(
            &self.core,
            &*self.close_callbacks,
            request_id,
            approved,
            now_ms,
            || self.shutdown(),
        );
        if let CloseCoordinationStep::PromptWindow { timeout_ms, .. }
        | CloseCoordinationStep::HideAndPromptNext { timeout_ms, .. } = &step
        {
            self.wake.schedule(now_ms.saturating_add(*timeout_ms));
        }
        step
    }

    pub(crate) fn refresh_background_status(&self) {
        if self.stopped.load(Ordering::Acquire) {
            return;
        }
        let snapshot = self.core.menu_snapshot(background_menu_context());
        self.drive_reply_sync(snapshot.reply);
    }

    pub(crate) fn submit_sync(&self, reply: Reply) -> CommandResult {
        let changed = reply.changed();
        let (has_lock, has_unlock, events) = map_events(reply.events);
        let has_work = !reply.effects.is_empty() || !reply.http_tasks.is_empty();
        let state_seq = self.ui_hub.publish(changed, events.clone());
        if has_lock {
            self.platform.close_secondary_windows();
        }
        if has_work {
            let effects = reply.effects;
            let http_tasks = reply.http_tasks;
            if let Some(weak) = self.runtime_self.get()
                && let Some(rt) = weak.upgrade()
            {
                let _ = thread::Builder::new()
                    .name("keeva-eff".to_owned())
                    .spawn(move || {
                        rt.drain_work(effects, http_tasks);
                        if (has_lock || has_unlock || changed) && !rt.ui_hub.is_main_attached() {
                            rt.refresh_background_status();
                        }
                    });
            } else {
                self.drain_work(effects, http_tasks);
            }
        } else if (has_lock || has_unlock || changed) && !self.ui_hub.is_main_attached() {
            self.refresh_background_status();
        }
        CommandResult {
            state_seq,
            changed,
            events,
        }
    }

    pub(crate) fn submit_and_wait(&self, reply: Reply) -> CommandResult {
        let (changed, events, state_seq) = self.drive_reply_sync(reply);
        CommandResult {
            state_seq,
            changed,
            events,
        }
    }

    pub(crate) fn drive_reply_sync(&self, reply: Reply) -> (bool, Vec<EventView>, u64) {
        let mut any_changed = reply.changed();
        let (has_lock, has_unlock, mut all_events) = map_events(reply.events);
        let mut last_seq = self.ui_hub.publish(any_changed, all_events.clone());
        let mut should_refresh_status = any_changed || has_lock || has_unlock;
        if has_lock {
            self.platform.close_secondary_windows();
        }

        let (more_changed, more_events, more_seq, more_lock_or_unlock) =
            self.drain_work(reply.effects, reply.http_tasks);
        if more_changed {
            any_changed = true;
            should_refresh_status = true;
        }
        if more_lock_or_unlock {
            should_refresh_status = true;
        }
        if !more_events.is_empty() {
            all_events.extend(more_events);
        }
        if more_seq > last_seq {
            last_seq = more_seq;
        }
        if should_refresh_status
            && !self.stopped.load(Ordering::Acquire)
            && !self.ui_hub.is_main_attached()
        {
            let snapshot = self.core.menu_snapshot(background_menu_context());
            self.drain_work(snapshot.reply.effects, snapshot.reply.http_tasks);
        }
        (any_changed, all_events, last_seq)
    }

    fn drain_work(
        &self,
        initial_effects: Vec<Effect>,
        initial_http: Vec<HttpTaskSpec>,
    ) -> (bool, Vec<EventView>, u64, bool) {
        let mut queue = VecDeque::new();
        for effect in initial_effects {
            queue.push_back(WorkItem::Effect(effect));
        }
        for task in initial_http {
            queue.push_back(WorkItem::Http(task));
        }

        let mut any_changed = false;
        let mut any_lock_or_unlock = false;
        let mut all_events = Vec::new();
        let mut last_seq = self.ui_hub.current_seq();

        while let Some(front) = queue.front() {
            if self.stopped.load(Ordering::Acquire) {
                let item = queue.pop_front().unwrap();
                if let WorkItem::Effect(effect) = item
                    && effect.is_cleanup()
                {
                    let (outcome, _) = self.execute_single_effect(effect, true);
                    if let Some(outcome) = outcome {
                        let r = self.core.report(outcome, now_wall_ms());
                        self.enqueue_followup(
                            r,
                            &mut queue,
                            &mut any_changed,
                            &mut any_lock_or_unlock,
                            &mut all_events,
                            &mut last_seq,
                        );
                    }
                }
                continue;
            }
            if is_read_only_work(front) {
                let mut batch = Vec::new();
                while queue.front().is_some_and(is_read_only_work) {
                    batch.push(queue.pop_front().unwrap());
                }
                let replies = self.run_read_only_batch(batch);
                for reply in replies {
                    self.enqueue_followup(
                        reply,
                        &mut queue,
                        &mut any_changed,
                        &mut any_lock_or_unlock,
                        &mut all_events,
                        &mut last_seq,
                    );
                }
                continue;
            }
            let item = queue.pop_front().unwrap();
            let reply = match item {
                WorkItem::Http(task) => {
                    if task.mutating && !self.core.claim_effect(task.token) {
                        None
                    } else {
                        Some(
                            self.core
                                .run_http_task(task.token, transport(), now_wall_ms()),
                        )
                    }
                }
                WorkItem::Effect(effect) => {
                    let (outcome, next_wake) = self.execute_single_effect(effect, false);
                    if let Some(at_ms) = next_wake {
                        self.wake.schedule(at_ms);
                    }
                    outcome.map(|out| self.core.report(out, now_wall_ms()))
                }
            };
            if let Some(reply) = reply {
                self.enqueue_followup(
                    reply,
                    &mut queue,
                    &mut any_changed,
                    &mut any_lock_or_unlock,
                    &mut all_events,
                    &mut last_seq,
                );
            }
        }
        (any_changed, all_events, last_seq, any_lock_or_unlock)
    }

    fn enqueue_followup(
        &self,
        reply: Reply,
        queue: &mut VecDeque<WorkItem>,
        any_changed: &mut bool,
        any_lock_or_unlock: &mut bool,
        all_events: &mut Vec<EventView>,
        last_seq: &mut u64,
    ) {
        let changed = reply.changed();
        if changed {
            *any_changed = true;
        }
        let (has_lock, has_unlock, events) = map_events(reply.events);
        if has_lock || has_unlock {
            *any_lock_or_unlock = true;
        }
        if has_lock {
            self.platform.close_secondary_windows();
        }
        if changed || !events.is_empty() {
            let seq = self.ui_hub.publish(changed, events.clone());
            if seq > *last_seq {
                *last_seq = seq;
            }
            all_events.extend(events);
        }
        for effect in reply.effects {
            queue.push_back(WorkItem::Effect(effect));
        }
        for task in reply.http_tasks {
            queue.push_back(WorkItem::Http(task));
        }
    }

    fn run_read_only_batch(&self, batch: Vec<WorkItem>) -> Vec<Reply> {
        if batch.len() == 1 {
            let item = batch.into_iter().next().unwrap();
            return self.exec_read_only_item(item).into_iter().collect();
        }
        let mut replies = Vec::with_capacity(batch.len());
        thread::scope(|scope| {
            let handles: Vec<_> = batch
                .into_iter()
                .map(|item| scope.spawn(move || self.exec_read_only_item(item)))
                .collect();
            for handle in handles {
                if let Ok(Some(reply)) = handle.join() {
                    replies.push(reply);
                }
            }
        });
        replies
    }

    fn exec_read_only_item(&self, item: WorkItem) -> Option<Reply> {
        match item {
            WorkItem::Http(task) => Some(self.core.run_http_task(
                task.token,
                transport(),
                now_wall_ms(),
            )),
            WorkItem::Effect(effect) => {
                let (outcome, next_wake) = self.execute_single_effect(effect, false);
                if let Some(at_ms) = next_wake {
                    self.wake.schedule(at_ms);
                }
                outcome.map(|out| self.core.report(out, now_wall_ms()))
            }
        }
    }

    fn execute_single_effect(
        &self,
        effect: Effect,
        is_cleanup_drain: bool,
    ) -> (Option<Outcome>, Option<u64>) {
        if !is_cleanup_drain && effect.requires_claim() {
            let token = effect_token(&effect);
            if let Some(tok) = token
                && !self.core.claim_effect(tok)
            {
                return (None, None);
            }
        }
        match effect {
            Effect::WakeAt { at_ms } => (None, Some(at_ms)),
            Effect::LocalIpcListen { token, endpoint } => {
                let res = self.ipc.listen(&endpoint);
                (
                    Some(Outcome::LocalIpcListening { token, result: res }),
                    None,
                )
            }
            Effect::LocalIpcStop { token, endpoint } => {
                let res = self.ipc.stop(&endpoint);
                (Some(Outcome::LocalIpcStopped { token, result: res }), None)
            }
            Effect::LocalIpcSend {
                token,
                connection_id,
                bytes,
            } => {
                let res = self.ipc.send(&connection_id, bytes);
                (Some(Outcome::LocalIpcSent { token, result: res }), None)
            }
            Effect::LocalIpcClose {
                token,
                connection_id,
            } => {
                let res = self.ipc.close(&connection_id);
                (Some(Outcome::LocalIpcClosed { token, result: res }), None)
            }
            Effect::SetStatusItem { item } => {
                let locale = self.locale();
                let formatted = item.map(|raw| labels::format_status_item(raw, &locale));
                self.platform.set_status_item(formatted.as_ref());
                (None, None)
            }
            Effect::PickSaveFile {
                token,
                suggested_name,
                extensions,
            } => {
                let locale = self.locale();
                let effective = if suggested_name.trim().is_empty() {
                    labels::fallback_save_name(&extensions, &locale).to_owned()
                } else {
                    suggested_name
                };
                let outcome = platform_result_to_outcome(
                    self.platform.pick_save_file(&effective, &extensions),
                    |result| Outcome::SaveFilePicked { token, result },
                );
                (Some(outcome), None)
            }
            Effect::KeychainPut {
                token,
                account,
                policy,
                bytes,
            } => {
                let prompt = match policy {
                    KeychainPolicy::BiometryCurrentSet | KeychainPolicy::WindowsHello => {
                        Some(KeychainPromptKind::Enroll)
                    }
                    KeychainPolicy::WhenUnlockedThisDeviceOnly => None,
                };
                let outcome = platform_result_to_outcome(
                    self.platform.keychain_put(&account, &bytes, policy, prompt),
                    |result| Outcome::KeychainStored { token, result },
                );
                (Some(outcome), None)
            }
            Effect::KeychainGet {
                token,
                account,
                interactive,
            } => {
                let prompt = interactive.then_some(KeychainPromptKind::Access);
                let outcome = platform_result_to_outcome(
                    self.platform.keychain_get(&account, interactive, prompt),
                    |result| Outcome::KeychainRead { token, result },
                );
                (Some(outcome), None)
            }
            Effect::ClipboardClearIfToken {
                token,
                clipboard_token,
            } => {
                let (result, detail) = self.platform.clipboard_clear_if_token(&clipboard_token);
                let outcome = Outcome::ClipboardCleared { token, result }.with_system_error(
                    (result == keeva_platform::ClipboardClearResult::Failed)
                        .then_some(detail)
                        .flatten(),
                );
                (Some(outcome), None)
            }
            other => keeva_platform::execute_effect(&*self.platform, other),
        }
    }

    fn handle_wake(&self, now_ms: u64) {
        if self.stopped.load(Ordering::Acquire) {
            return;
        }
        let reply = self.core.report(Outcome::Woke, now_ms);
        self.drive_reply_sync(reply);
        if let Some(deadline) =
            self.close_driver
                .check_timeout(&self.core, &*self.close_callbacks, now_ms, || {
                    self.shutdown()
                })
        {
            self.wake.schedule(deadline);
        }
    }

    fn handle_local_ipc_event(&self, event: LocalIpcEvent) {
        if self.stopped.load(Ordering::Acquire) {
            return;
        }
        match event {
            LocalIpcEvent::Connected {
                connection_id,
                peer,
            } => {
                let reply = self.core.autofill_local_event(
                    LocalIpcEvent::Connected {
                        connection_id,
                        peer,
                    },
                    now_wall_ms(),
                );
                self.drive_reply_sync(reply);
            }
            LocalIpcEvent::Disconnected { connection_id } => {
                self.ipc_queues
                    .lock()
                    .unwrap_or_else(|e| e.into_inner())
                    .senders
                    .remove(&connection_id);
                let reply = self.core.autofill_local_event(
                    LocalIpcEvent::Disconnected { connection_id },
                    now_wall_ms(),
                );
                self.drive_reply_sync(reply);
            }
            msg @ LocalIpcEvent::Message { .. } => {
                let LocalIpcEvent::Message {
                    ref connection_id, ..
                } = msg
                else {
                    unreachable!();
                };
                let conn_id = connection_id.clone();
                let tx = {
                    let mut queues = self.ipc_queues.lock().unwrap_or_else(|e| e.into_inner());
                    queues
                        .senders
                        .entry(conn_id.clone())
                        .or_insert_with(|| {
                            let (tx, rx) = mpsc::channel::<IpcJob>();
                            if let Some(weak) = self.runtime_self.get() {
                                let worker_weak = weak.clone();
                                let q_ref = Arc::clone(&self.ipc_queues);
                                let id_owned = conn_id.clone();
                                let _ = thread::Builder::new()
                                    .name(format!("keeva-ipc-disp-{id_owned}"))
                                    .spawn(move || {
                                        while let Ok(IpcJob::Message(ev)) = rx.recv() {
                                            let Some(rt) = worker_weak.upgrade() else {
                                                break;
                                            };
                                            if rt.stopped.load(Ordering::Acquire) {
                                                break;
                                            }
                                            let reply =
                                                rt.core.autofill_local_event(ev, now_wall_ms());
                                            rt.drive_reply_sync(reply);
                                        }
                                        q_ref
                                            .lock()
                                            .unwrap_or_else(|e| e.into_inner())
                                            .senders
                                            .remove(&id_owned);
                                    });
                            }
                            tx
                        })
                        .clone()
                };
                let _ = tx.send(IpcJob::Message(msg));
            }
        }
    }

    pub(crate) fn shutdown(&self) {
        if self.stopped.swap(true, Ordering::AcqRel) {
            return;
        }
        let reply = self.core.shutdown();
        self.drain_work(reply.effects, reply.http_tasks);
        self.ipc_queues
            .lock()
            .unwrap_or_else(|e| e.into_inner())
            .senders
            .clear();
        self.ipc.shutdown();
        self.wake.shutdown();
        self.platform.set_status_item(None);
    }
}

fn effect_token(effect: &Effect) -> Option<u64> {
    match effect {
        Effect::AtomicReplace { token, .. }
        | Effect::WriteNewFile { token, .. }
        | Effect::KeychainPut { token, .. }
        | Effect::ClipboardWrite { token, .. }
        | Effect::LocalIpcSend { token, .. }
        | Effect::OpenUrl { token, .. } => Some(*token),
        _ => None,
    }
}

#[allow(dead_code)]
pub(crate) fn _check_error_types(_: FileError, _: Option<SystemErrorDetail>) {}

#[cfg(test)]
mod tests {
    use super::*;
    use keeva_core::LockReason;
    use keeva_platform::{
        BiometricMethod, ClipboardClearResult, CreatedFile, FileIdentity, FileRead, FileSelection,
        ImageReadError, KeychainError, PlatformResult, SaveGrant, StatusItem, WebAuthError,
    };
    use zeroize::Zeroizing;

    #[derive(Default)]
    struct MockState {
        status_items: Vec<Option<StatusItem>>,
        secondary_closed: usize,
        activated: usize,
        settings_opened: usize,
        termination_requested: usize,
        prompted: Vec<(String, String, keeva_core::CloseScope)>,
        hidden_sec: Vec<String>,
        restored_sec: Vec<Vec<String>>,
        committed: Vec<Vec<String>>,
    }

    #[derive(Default)]
    struct MockHost {
        state: Mutex<MockState>,
    }

    impl Platform for MockHost {
        fn pick_open_file(&self, _: &[String]) -> PlatformResult<Option<FileSelection>, FileError> {
            Ok(None)
        }
        fn pick_save_file(
            &self,
            _: &str,
            _: &[String],
        ) -> PlatformResult<Option<SaveGrant>, FileError> {
            Ok(None)
        }
        fn application_support_directory(&self) -> PlatformResult<String, FileError> {
            Ok("/synthetic".into())
        }
        fn create_reference(&self, _: &str) -> PlatformResult<FileSelection, FileError> {
            Err(PlatformFailure::new(FileError::InvalidReference))
        }
        fn release_reference(&self, _: &str) {}
        fn discard_handle(&self, _: &str) {}
        fn read_file(&self, _: &str, _: u64) -> PlatformResult<FileRead, FileError> {
            Err(PlatformFailure::new(FileError::NotFound))
        }
        fn atomic_replace(
            &self,
            _: &str,
            _: &[u8],
        ) -> PlatformResult<Option<FileIdentity>, FileError> {
            Err(PlatformFailure::new(FileError::NotFound))
        }
        fn write_new_file(&self, _: &str, _: &[u8]) -> PlatformResult<CreatedFile, FileError> {
            Err(PlatformFailure::new(FileError::InvalidReference))
        }
        fn discard_save_grant(&self, _: &str) {}
        fn keychain_put(
            &self,
            _: &str,
            _: &[u8],
            _: KeychainPolicy,
            _: Option<KeychainPromptKind>,
        ) -> PlatformResult<(), KeychainError> {
            Ok(())
        }
        fn keychain_get(
            &self,
            _: &str,
            _: bool,
            _: Option<KeychainPromptKind>,
        ) -> PlatformResult<Zeroizing<Vec<u8>>, KeychainError> {
            Err(PlatformFailure::new(KeychainError::NotFound))
        }
        fn keychain_delete(&self, _: &str) -> PlatformResult<(), KeychainError> {
            Ok(())
        }
        fn keychain_list(&self) -> PlatformResult<Vec<String>, KeychainError> {
            Ok(Vec::new())
        }
        fn biometric_capability(&self) -> Option<BiometricMethod> {
            None
        }
        fn clipboard_write(&self, _: &str, _: bool) -> Option<String> {
            Some("clip-1".into())
        }
        fn clipboard_clear_if_token(
            &self,
            _: &str,
        ) -> (ClipboardClearResult, Option<SystemErrorDetail>) {
            (ClipboardClearResult::Cleared, None)
        }
        fn clipboard_read_image(
            &self,
            _: u32,
            _: u64,
        ) -> PlatformResult<Zeroizing<Vec<u8>>, ImageReadError> {
            Err(PlatformFailure::new(ImageReadError::Empty))
        }
        fn capture_screen_image(
            &self,
            _: Option<u32>,
            _: bool,
            _: u32,
            _: u64,
        ) -> PlatformResult<Zeroizing<Vec<u8>>, ImageReadError> {
            Err(PlatformFailure::new(ImageReadError::Unavailable))
        }
        fn pick_photo_image(
            &self,
            _: u32,
            _: u64,
        ) -> PlatformResult<Zeroizing<Vec<u8>>, ImageReadError> {
            Err(PlatformFailure::new(ImageReadError::Cancelled))
        }
        fn capture_camera_image(
            &self,
            _: u32,
            _: u64,
        ) -> PlatformResult<Zeroizing<Vec<u8>>, ImageReadError> {
            Err(PlatformFailure::new(ImageReadError::Unavailable))
        }
        fn set_status_item(&self, item: Option<&StatusItem>) {
            self.state.lock().unwrap().status_items.push(item.cloned());
        }
        fn activate_window(&self) {
            self.state.lock().unwrap().activated += 1;
        }
        fn hide_window(&self) {}
        fn open_settings_window(&self, _: Option<&str>) {
            self.state.lock().unwrap().settings_opened += 1;
        }
        fn close_secondary_windows(&self) {
            self.state.lock().unwrap().secondary_closed += 1;
        }
        fn request_application_termination(&self) {
            self.state.lock().unwrap().termination_requested += 1;
        }
        fn open_url(&self, _: &str) -> bool {
            true
        }
        fn open_web_auth(
            &self,
            _: &str,
            _: &str,
        ) -> PlatformResult<Zeroizing<String>, WebAuthError> {
            Err(PlatformFailure::new(WebAuthError::Unsupported))
        }
        fn reveal_in_file_manager(&self, _: &str) {}
    }

    impl CloseHostCallbacks for MockHost {
        fn prompt_window_close(
            &self,
            request_id: &str,
            window_id: &str,
            scope: keeva_core::CloseScope,
        ) {
            self.state.lock().unwrap().prompted.push((
                request_id.to_owned(),
                window_id.to_owned(),
                scope,
            ));
        }
        fn hide_secondary_window(&self, window_id: &str) {
            self.state
                .lock()
                .unwrap()
                .hidden_sec
                .push(window_id.to_owned());
        }
        fn restore_secondary_windows(&self, window_ids: &[String]) {
            self.state
                .lock()
                .unwrap()
                .restored_sec
                .push(window_ids.to_vec());
        }
        fn complete_termination(&self, close_window_ids: &[String]) {
            self.state
                .lock()
                .unwrap()
                .committed
                .push(close_window_ids.to_vec());
        }
    }

    #[test]
    fn headless_status_projection_and_actions_run_without_ui() {
        let host = Arc::new(MockHost::default());
        let rt = HostRuntime::new_for_test(
            Arc::new(Core::new()),
            host.clone(),
            host.clone(),
            "zh-CN".into(),
        );
        rt.refresh_background_status();
        let item = host
            .state
            .lock()
            .unwrap()
            .status_items
            .last()
            .cloned()
            .flatten()
            .expect("background status item");
        assert_eq!(item.header, "未选择密码库");

        let gen_ref = item
            .actions
            .iter()
            .find(|a| a.id == "generator")
            .unwrap()
            .reference
            .clone();
        rt.execute_status_action(&gen_ref);
        assert_eq!(host.state.lock().unwrap().activated, 1);

        rt.attach_ui(MAIN_WINDOW_ID.into(), Box::new(|_| true));
        let b = rt.take_ui_bootstrap(MAIN_WINDOW_ID);
        assert_eq!(b.initial_intent, Some(UiLaunchIntent::OpenGenerator));
        rt.detach_ui(MAIN_WINDOW_ID);

        let s_item = host
            .state
            .lock()
            .unwrap()
            .status_items
            .last()
            .cloned()
            .flatten()
            .unwrap();
        let settings_ref = s_item
            .actions
            .iter()
            .find(|a| a.id == "appSettings")
            .unwrap()
            .reference
            .clone();
        rt.execute_status_action(&settings_ref);
        assert_eq!(host.state.lock().unwrap().settings_opened, 1);

        rt.submit_and_wait(Reply {
            effects: Vec::new(),
            http_tasks: Vec::new(),
            events: vec![Event::Locked(LockReason::ScreenLocked)],
        });
        assert_eq!(host.state.lock().unwrap().secondary_closed, 1);

        rt.attach_ui(MAIN_WINDOW_ID.into(), Box::new(|_| true));
        let b2 = rt.take_ui_bootstrap(MAIN_WINDOW_ID);
        assert!(b2.is_reattach);
        assert_eq!(b2.pending_notices.len(), 1);
        assert!(matches!(
            b2.pending_notices[0],
            EventView::Locked {
                reason: crate::api::session_views::LockReasonView::ScreenLocked
            }
        ));

        rt.shutdown();
        assert!(
            host.state
                .lock()
                .unwrap()
                .status_items
                .last()
                .unwrap()
                .is_none()
        );
    }

    #[test]
    fn close_driver_coordinates_secondary_and_main_termination() {
        let host = Arc::new(MockHost::default());
        let rt = HostRuntime::new_for_test(
            Arc::new(Core::new()),
            host.clone(),
            host.clone(),
            "en-US".into(),
        );
        let step1 = rt
            .begin_close_coordination(CloseCoordinationKind::Termination, vec!["settings".into()]);
        let CloseCoordinationStep::PromptWindow {
            request_id: r1,
            window_id: w1,
            ..
        } = step1
        else {
            panic!("expected PromptWindow");
        };
        assert_eq!(w1, "settings");
        let step2 = rt.report_window_close_result(&r1, true);
        let CloseCoordinationStep::HideAndPromptNext {
            request_id: r2,
            next_window_id: w2,
            ..
        } = step2
        else {
            panic!("expected HideAndPromptNext");
        };
        assert_eq!(w2, "main");
        let step3 = rt.report_window_close_result(&r2, true);
        assert!(matches!(
            step3,
            CloseCoordinationStep::CommitTerminate { .. }
        ));
        assert_eq!(host.state.lock().unwrap().hidden_sec, vec!["settings"]);
        assert_eq!(host.state.lock().unwrap().committed.len(), 1);
    }

    #[test]
    fn report_system_event_returns_without_blocking_on_biometric_capability() {
        use std::time::Duration;

        struct BlockingBioHost {
            inner: MockHost,
            started_tx: Mutex<Option<mpsc::Sender<()>>>,
            gate_rx: Mutex<mpsc::Receiver<()>>,
            done_tx: Mutex<Option<mpsc::Sender<()>>>,
        }

        impl Platform for BlockingBioHost {
            fn pick_open_file(
                &self,
                exts: &[String],
            ) -> PlatformResult<Option<FileSelection>, FileError> {
                self.inner.pick_open_file(exts)
            }
            fn pick_save_file(
                &self,
                name: &str,
                exts: &[String],
            ) -> PlatformResult<Option<SaveGrant>, FileError> {
                self.inner.pick_save_file(name, exts)
            }
            fn application_support_directory(&self) -> PlatformResult<String, FileError> {
                self.inner.application_support_directory()
            }
            fn create_reference(&self, p: &str) -> PlatformResult<FileSelection, FileError> {
                self.inner.create_reference(p)
            }
            fn release_reference(&self, r: &str) {
                self.inner.release_reference(r)
            }
            fn discard_handle(&self, h: &str) {
                self.inner.discard_handle(h)
            }
            fn read_file(&self, r: &str, m: u64) -> PlatformResult<FileRead, FileError> {
                self.inner.read_file(r, m)
            }
            fn atomic_replace(
                &self,
                r: &str,
                b: &[u8],
            ) -> PlatformResult<Option<FileIdentity>, FileError> {
                self.inner.atomic_replace(r, b)
            }
            fn write_new_file(&self, g: &str, b: &[u8]) -> PlatformResult<CreatedFile, FileError> {
                self.inner.write_new_file(g, b)
            }
            fn discard_save_grant(&self, g: &str) {
                self.inner.discard_save_grant(g)
            }
            fn keychain_put(
                &self,
                a: &str,
                b: &[u8],
                p: KeychainPolicy,
                k: Option<KeychainPromptKind>,
            ) -> PlatformResult<(), KeychainError> {
                self.inner.keychain_put(a, b, p, k)
            }
            fn keychain_get(
                &self,
                a: &str,
                i: bool,
                k: Option<KeychainPromptKind>,
            ) -> PlatformResult<Zeroizing<Vec<u8>>, KeychainError> {
                self.inner.keychain_get(a, i, k)
            }
            fn keychain_delete(&self, a: &str) -> PlatformResult<(), KeychainError> {
                self.inner.keychain_delete(a)
            }
            fn keychain_list(&self) -> PlatformResult<Vec<String>, KeychainError> {
                self.inner.keychain_list()
            }
            fn biometric_capability(&self) -> Option<BiometricMethod> {
                if let Some(tx) = self.started_tx.lock().unwrap().take() {
                    let _ = tx.send(());
                }
                let _ = self
                    .gate_rx
                    .lock()
                    .unwrap()
                    .recv_timeout(Duration::from_secs(5));
                if let Some(tx) = self.done_tx.lock().unwrap().take() {
                    let _ = tx.send(());
                }
                None
            }
            fn clipboard_write(&self, t: &str, c: bool) -> Option<String> {
                self.inner.clipboard_write(t, c)
            }
            fn clipboard_clear_if_token(
                &self,
                t: &str,
            ) -> (ClipboardClearResult, Option<SystemErrorDetail>) {
                self.inner.clipboard_clear_if_token(t)
            }
            fn clipboard_read_image(
                &self,
                e: u32,
                b: u64,
            ) -> PlatformResult<Zeroizing<Vec<u8>>, ImageReadError> {
                self.inner.clipboard_read_image(e, b)
            }
            fn capture_screen_image(
                &self,
                d: Option<u32>,
                i: bool,
                e: u32,
                b: u64,
            ) -> PlatformResult<Zeroizing<Vec<u8>>, ImageReadError> {
                self.inner.capture_screen_image(d, i, e, b)
            }
            fn pick_photo_image(
                &self,
                e: u32,
                b: u64,
            ) -> PlatformResult<Zeroizing<Vec<u8>>, ImageReadError> {
                self.inner.pick_photo_image(e, b)
            }
            fn capture_camera_image(
                &self,
                e: u32,
                b: u64,
            ) -> PlatformResult<Zeroizing<Vec<u8>>, ImageReadError> {
                self.inner.capture_camera_image(e, b)
            }
            fn set_status_item(&self, item: Option<&StatusItem>) {
                self.inner.set_status_item(item)
            }
            fn activate_window(&self) {
                self.inner.activate_window()
            }
            fn hide_window(&self) {
                self.inner.hide_window()
            }
            fn open_settings_window(&self, s: Option<&str>) {
                self.inner.open_settings_window(s)
            }
            fn close_secondary_windows(&self) {
                self.inner.close_secondary_windows()
            }
            fn request_application_termination(&self) {
                self.inner.request_application_termination()
            }
            fn open_url(&self, u: &str) -> bool {
                self.inner.open_url(u)
            }
            fn open_web_auth(
                &self,
                a: &str,
                c: &str,
            ) -> PlatformResult<Zeroizing<String>, WebAuthError> {
                self.inner.open_web_auth(a, c)
            }
            fn reveal_in_file_manager(&self, p: &str) {
                self.inner.reveal_in_file_manager(p)
            }
        }

        let (started_tx, started_rx) = mpsc::channel();
        let (gate_tx, gate_rx) = mpsc::channel();
        let (done_tx, done_rx) = mpsc::channel();
        let host = Arc::new(BlockingBioHost {
            inner: MockHost::default(),
            started_tx: Mutex::new(Some(started_tx)),
            gate_rx: Mutex::new(gate_rx),
            done_tx: Mutex::new(Some(done_tx)),
        });
        let close = Arc::new(MockHost::default());
        let rt = HostRuntime::new_for_test(Arc::new(Core::new()), host, close, "zh-CN".into());
        let _ = rt
            .core()
            .start_access_in_support_dir(PathBuf::from("/synthetic"));
        rt.report_system_event(SystemEvent::AppActivated);
        started_rx
            .recv_timeout(Duration::from_secs(2))
            .expect("biometric_capability should start on background worker");
        gate_tx.send(()).unwrap();
        done_rx
            .recv_timeout(Duration::from_secs(2))
            .expect("biometric_capability should complete after gate opens");
    }

    #[test]
    fn parse_biometric_capability_maps_all_supported_variants_and_other() {
        assert_eq!(
            parse_biometric_capability("touchId"),
            Some(BiometricMethod::TouchId)
        );
        assert_eq!(
            parse_biometric_capability("faceId"),
            Some(BiometricMethod::FaceId)
        );
        assert_eq!(
            parse_biometric_capability("fingerprint"),
            Some(BiometricMethod::Fingerprint)
        );
        assert_eq!(
            parse_biometric_capability("device"),
            Some(BiometricMethod::Device)
        );
        assert_eq!(
            parse_biometric_capability("other"),
            Some(BiometricMethod::Device)
        );
        assert_eq!(
            parse_biometric_capability("windowsHello"),
            Some(BiometricMethod::WindowsHello)
        );
        assert_eq!(parse_biometric_capability("unavailable"), None);
        assert_eq!(parse_biometric_capability(""), None);
    }

    #[test]
    fn credential_key_file_pick_and_generate_return_selection_events_via_submit_and_wait() {
        use crate::api::workspace_save::{CredentialKeyFileSelectionView, SaveEventView};
        use keepass::{
            Database, DatabaseKey,
            config::{DatabaseVersion, KdfConfig},
        };
        use keeva_core::AccessIntent;
        use std::collections::HashMap;

        struct CredentialKeyHost {
            inner: MockHost,
            files: Mutex<HashMap<String, (Vec<u8>, FileIdentity)>>,
            grants: Mutex<HashMap<String, (String, FileIdentity)>>,
        }

        impl Platform for CredentialKeyHost {
            fn pick_open_file(
                &self,
                _: &[String],
            ) -> PlatformResult<Option<FileSelection>, FileError> {
                Ok(Some(FileSelection {
                    reference: "existing-key-ref".into(),
                    display_name: Some("existing.keyx".into()),
                    directory: None,
                    writable: Some(true),
                }))
            }
            fn pick_save_file(
                &self,
                suggested_name: &str,
                _: &[String],
            ) -> PlatformResult<Option<SaveGrant>, FileError> {
                let id = FileIdentity {
                    scope: "dev".into(),
                    value: "generated-key-ino".into(),
                };
                self.grants
                    .lock()
                    .unwrap()
                    .insert("save-grant-1".into(), (suggested_name.to_owned(), id));
                Ok(Some(SaveGrant {
                    token: "save-grant-1".into(),
                    display_name: Some(suggested_name.to_owned()),
                    directory: None,
                    destination_identity: None,
                }))
            }
            fn application_support_directory(&self) -> PlatformResult<String, FileError> {
                self.inner.application_support_directory()
            }
            fn create_reference(&self, p: &str) -> PlatformResult<FileSelection, FileError> {
                self.inner.create_reference(p)
            }
            fn release_reference(&self, r: &str) {
                self.inner.release_reference(r)
            }
            fn discard_handle(&self, h: &str) {
                self.inner.discard_handle(h)
            }
            fn read_file(&self, reference: &str, _: u64) -> PlatformResult<FileRead, FileError> {
                let guard = self.files.lock().unwrap();
                let (bytes, identity) = guard
                    .get(reference)
                    .ok_or_else(|| PlatformFailure::new(FileError::NotFound))?;
                Ok(FileRead {
                    bytes: Zeroizing::new(bytes.clone()),
                    identity: Some(identity.clone()),
                    writable: Some(true),
                })
            }
            fn atomic_replace(
                &self,
                r: &str,
                b: &[u8],
            ) -> PlatformResult<Option<FileIdentity>, FileError> {
                self.inner.atomic_replace(r, b)
            }
            fn write_new_file(
                &self,
                grant: &str,
                bytes: &[u8],
            ) -> PlatformResult<CreatedFile, FileError> {
                let (name, identity) = self
                    .grants
                    .lock()
                    .unwrap()
                    .remove(grant)
                    .ok_or_else(|| PlatformFailure::new(FileError::NotFound))?;
                let reference = "generated-key-ref".to_owned();
                self.files
                    .lock()
                    .unwrap()
                    .insert(reference.clone(), (bytes.to_vec(), identity.clone()));
                Ok(CreatedFile {
                    reference,
                    display_name: Some(name),
                    directory: None,
                    identity: Some(identity),
                })
            }
            fn discard_save_grant(&self, g: &str) {
                self.grants.lock().unwrap().remove(g);
            }
            fn keychain_put(
                &self,
                a: &str,
                b: &[u8],
                p: KeychainPolicy,
                k: Option<KeychainPromptKind>,
            ) -> PlatformResult<(), KeychainError> {
                self.inner.keychain_put(a, b, p, k)
            }
            fn keychain_get(
                &self,
                a: &str,
                i: bool,
                k: Option<KeychainPromptKind>,
            ) -> PlatformResult<Zeroizing<Vec<u8>>, KeychainError> {
                self.inner.keychain_get(a, i, k)
            }
            fn keychain_delete(&self, a: &str) -> PlatformResult<(), KeychainError> {
                self.inner.keychain_delete(a)
            }
            fn keychain_list(&self) -> PlatformResult<Vec<String>, KeychainError> {
                self.inner.keychain_list()
            }
            fn biometric_capability(&self) -> Option<BiometricMethod> {
                self.inner.biometric_capability()
            }
            fn clipboard_write(&self, t: &str, c: bool) -> Option<String> {
                self.inner.clipboard_write(t, c)
            }
            fn clipboard_clear_if_token(
                &self,
                t: &str,
            ) -> (ClipboardClearResult, Option<SystemErrorDetail>) {
                self.inner.clipboard_clear_if_token(t)
            }
            fn clipboard_read_image(
                &self,
                e: u32,
                b: u64,
            ) -> PlatformResult<Zeroizing<Vec<u8>>, ImageReadError> {
                self.inner.clipboard_read_image(e, b)
            }
            fn capture_screen_image(
                &self,
                d: Option<u32>,
                i: bool,
                e: u32,
                b: u64,
            ) -> PlatformResult<Zeroizing<Vec<u8>>, ImageReadError> {
                self.inner.capture_screen_image(d, i, e, b)
            }
            fn pick_photo_image(
                &self,
                e: u32,
                b: u64,
            ) -> PlatformResult<Zeroizing<Vec<u8>>, ImageReadError> {
                self.inner.pick_photo_image(e, b)
            }
            fn capture_camera_image(
                &self,
                e: u32,
                b: u64,
            ) -> PlatformResult<Zeroizing<Vec<u8>>, ImageReadError> {
                self.inner.capture_camera_image(e, b)
            }
            fn set_status_item(&self, item: Option<&StatusItem>) {
                self.inner.set_status_item(item)
            }
            fn activate_window(&self) {
                self.inner.activate_window()
            }
            fn hide_window(&self) {
                self.inner.hide_window()
            }
            fn open_settings_window(&self, s: Option<&str>) {
                self.inner.open_settings_window(s)
            }
            fn close_secondary_windows(&self) {
                self.inner.close_secondary_windows()
            }
            fn request_application_termination(&self) {
                self.inner.request_application_termination()
            }
            fn open_url(&self, u: &str) -> bool {
                self.inner.open_url(u)
            }
            fn open_web_auth(
                &self,
                a: &str,
                c: &str,
            ) -> PlatformResult<Zeroizing<String>, WebAuthError> {
                self.inner.open_web_auth(a, c)
            }
            fn reveal_in_file_manager(&self, p: &str) {
                self.inner.reveal_in_file_manager(p)
            }
        }

        let mut db = Database::new();
        db.config.version = DatabaseVersion::KDB4(0);
        db.config.kdf_config = KdfConfig::Aes { rounds: 10 };
        db.meta.database_name = Some("SyntheticVault".into());
        let mut vault_bytes = Vec::new();
        db.save(
            &mut vault_bytes,
            DatabaseKey::new().with_password("synthetic-pw"),
        )
        .unwrap();

        let mut files = HashMap::new();
        files.insert(
            "vault-ref".into(),
            (
                vault_bytes,
                FileIdentity {
                    scope: "dev".into(),
                    value: "vault-ino".into(),
                },
            ),
        );
        files.insert(
            "existing-key-ref".into(),
            (
                vec![0x42; 32],
                FileIdentity {
                    scope: "dev".into(),
                    value: "existing-key-ino".into(),
                },
            ),
        );

        let host = Arc::new(CredentialKeyHost {
            inner: MockHost::default(),
            files: Mutex::new(files),
            grants: Mutex::new(HashMap::new()),
        });
        let close = Arc::new(MockHost::default());
        let core = Arc::new(Core::new());
        let rt = HostRuntime::new_for_test(Arc::clone(&core), host, close, "zh-CN".into());

        let dir = tempfile::tempdir().unwrap();
        core.start(dir.path().to_owned());

        // Override open-file selection to point at the synthetic vault reference.
        let pick_vault = core.submit_access_at(AccessIntent::OpenFile, 1);
        let pick_token = match pick_vault.effects.as_slice() {
            [Effect::PickOpenFile { token, .. }] => *token,
            other => panic!("unexpected pick effects: {other:?}"),
        };
        let inspect_reply = core.report(
            Outcome::OpenFilePicked {
                token: pick_token,
                result: Ok(Some(FileSelection {
                    reference: "vault-ref".into(),
                    display_name: Some("SyntheticVault.kdbx".into()),
                    directory: None,
                    writable: Some(true),
                })),
            },
            2,
        );
        rt.submit_and_wait(inspect_reply);

        let vault_id = core.access_view().target.expect("selected target").id;
        let unlock_reply = core.submit_access_at(
            AccessIntent::UnlockWithPassword {
                id: vault_id,
                secret: Zeroizing::new("synthetic-pw".into()),
            },
            3,
        );
        rt.submit_and_wait(unlock_reply);

        let session = core.workspace_start(1).unwrap().session;

        let pick_res = rt.submit_and_wait(core.pick_credential_key_file(&session).unwrap());
        assert!(
            pick_res.events.iter().any(|event| matches!(
                event,
                EventView::Save {
                    event: SaveEventView::CredentialKeyFilePicked {
                        selection: CredentialKeyFileSelectionView {
                            reference,
                            display_name: Some(name),
                        },
                    },
                } if *reference > 0 && name == "existing.keyx"
            )),
            "expected CredentialKeyFilePicked for existing.keyx"
        );

        let gen_res = rt.submit_and_wait(core.generate_credential_key_file(&session).unwrap());
        assert!(
            gen_res.events.iter().any(|event| matches!(
                event,
                EventView::Save {
                    event: SaveEventView::CredentialKeyFilePicked {
                        selection: CredentialKeyFileSelectionView {
                            reference,
                            display_name: Some(name),
                        },
                    },
                } if *reference > 0 && name == "SyntheticVault.keyx"
            )),
            "expected CredentialKeyFilePicked for SyntheticVault.keyx"
        );
    }
}
