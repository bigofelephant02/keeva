//! FRB 2.13 boundary: redact before codec encoding, not merely in a listener.
//! No guard crosses an await. Pool jobs and each runtime poll establish their
//! own thread-local boundary, including SDK sender/error handling around tasks.
use crate::panic_boundary::{Boundary, invalidate_hosts};
use flutter_rust_bridge::for_generated::{
    NoOpErrorListener, SimpleExecutor, SimpleHandler, TaskContext, TaskInfo, TaskRetFutTrait,
};
use flutter_rust_bridge::{BaseCodec, Handler, Rust2DartMessageTrait};
use std::{
    any::Any,
    backtrace::Backtrace,
    future::Future,
    marker::PhantomData,
    panic::{AssertUnwindSafe, catch_unwind, resume_unwind},
    pin::Pin,
    sync::OnceLock,
    task::{Context, Poll},
};
const INTERNAL: &str = "Internal error";
// Private, nonserializable evidence that this unwind already revoked its hosts.
struct SanitizedPanic;
fn discard(payload: Box<dyn Any + Send>) {
    match payload.downcast::<String>() {
        Ok(mut string) => {
            use zeroize::Zeroize;
            string.zeroize();
        }
        Err(payload) => {
            if let Err(nested) = catch_unwind(AssertUnwindSafe(|| drop(payload))) {
                std::mem::forget(nested);
            }
        }
    }
}
fn contained<R>(action: impl FnOnce() -> R) -> Result<R, ()> {
    let Some(_boundary) = Boundary::enter() else {
        return Err(());
    };
    match catch_unwind(AssertUnwindSafe(action)) {
        Ok(value) => Ok(value),
        Err(payload) => {
            // Drain before resuming a sanitized panic into FRB's own catcher.
            // Cleanup failure also stays inside the same stderr boundary.
            if !payload.is::<SanitizedPanic>()
                && let Err(cleanup) = catch_unwind(AssertUnwindSafe(invalidate_hosts))
            {
                discard(cleanup);
            }
            discard(payload);
            Err(())
        }
    }
}
fn task<R>(action: impl FnOnce() -> R) -> R {
    contained(action).unwrap_or_else(|()| resume_unwind(Box::new(SanitizedPanic)))
}
struct RedactedCodec<C>(PhantomData<C>);
impl<C> Copy for RedactedCodec<C> {}
impl<C> Clone for RedactedCodec<C> {
    fn clone(&self) -> Self {
        *self
    }
}
impl<C: BaseCodec> BaseCodec for RedactedCodec<C> {
    type Message = C::Message;
    fn encode_panic(
        payload: &Box<dyn Any + Send>,
        _backtrace: &Option<Backtrace>,
    ) -> Self::Message {
        let _boundary = Boundary::enter();
        if !payload.is::<SanitizedPanic>()
            && let Err(cleanup) = catch_unwind(AssertUnwindSafe(invalidate_hosts))
        {
            discard(cleanup);
        }
        let fixed: Box<dyn Any + Send> = Box::new(INTERNAL);
        C::encode_panic(&fixed, &None)
    }
    fn encode_close_stream() -> Self::Message {
        C::encode_close_stream()
    }
}
#[derive(Default)]
struct ScopedPool(flutter_rust_bridge::SimpleThreadPool);
impl flutter_rust_bridge::BaseThreadPool for ScopedPool {
    fn execute<F: FnOnce() + Send + 'static>(&self, job: F) {
        self.0.execute(move || {
            let _ = contained(job);
        });
    }
}
struct ScopedFuture<F: Future> {
    inner: Option<Pin<Box<F>>>,
}
impl<F: Future> ScopedFuture<F> {
    fn new(inner: F) -> Self {
        Self {
            inner: Some(Box::pin(inner)),
        }
    }
}
impl<F: Future> Future for ScopedFuture<F> {
    type Output = F::Output;
    fn poll(self: Pin<&mut Self>, context: &mut Context<'_>) -> Poll<Self::Output> {
        let this = self.get_mut();
        task(|| {
            this.inner
                .as_mut()
                .expect("future already dropped")
                .as_mut()
                .poll(context)
        })
    }
}
impl<F: Future> Drop for ScopedFuture<F> {
    fn drop(&mut self) {
        if let Some(inner) = self.inner.take() {
            let _ = contained(|| drop(inner));
        }
    }
}
#[derive(Default)]
struct ScopedRuntime(flutter_rust_bridge::SimpleAsyncRuntime);
impl flutter_rust_bridge::BaseAsyncRuntime for ScopedRuntime {
    fn spawn<F>(&self, future: F) -> flutter_rust_bridge::JoinHandle<F::Output>
    where
        F: Future + Send + 'static,
        F::Output: Send + 'static,
    {
        self.0.spawn(ScopedFuture::new(future))
    }
}
type Inner =
    SimpleHandler<SimpleExecutor<NoOpErrorListener, ScopedPool, ScopedRuntime>, NoOpErrorListener>;
pub struct RedactedHandler {
    inner: OnceLock<Inner>,
}
impl RedactedHandler {
    pub const fn new() -> Self {
        Self {
            inner: OnceLock::new(),
        }
    }
    fn inner(&self) -> &Inner {
        self.inner.get_or_init(|| {
            SimpleHandler::new(
                SimpleExecutor::new(
                    NoOpErrorListener,
                    ScopedPool::default(),
                    ScopedRuntime::default(),
                ),
                NoOpErrorListener,
            )
        })
    }
}
impl Default for RedactedHandler {
    fn default() -> Self {
        Self::new()
    }
}
impl Handler for RedactedHandler {
    fn wrap_normal<C, P, T>(&self, info: TaskInfo, prepare: P)
    where
        C: BaseCodec,
        P: FnOnce() -> T,
        T: FnOnce(TaskContext) -> Result<C::Message, C::Message> + Send + 'static,
    {
        let _ = contained(|| {
            self.inner()
                .wrap_normal::<RedactedCodec<C>, _, _>(info, || {
                    let work = task(prepare);
                    move |context| task(|| work(context))
                })
        });
    }
    fn wrap_sync<C, T>(
        &self,
        info: TaskInfo,
        work: T,
    ) -> <C::Message as Rust2DartMessageTrait>::WireSyncRust2DartType
    where
        C: BaseCodec,
        T: FnOnce() -> Result<C::Message, C::Message>,
    {
        contained(|| {
            self.inner()
                .wrap_sync::<RedactedCodec<C>, _>(info, || task(work))
        })
        .unwrap_or_else(|()| C::Message::simplest().into_raw_wire_sync())
    }
    fn wrap_async<C, P, T, F>(&self, info: TaskInfo, prepare: P)
    where
        C: BaseCodec,
        P: FnOnce() -> T,
        T: FnOnce(TaskContext) -> F + Send + 'static,
        F: Future<Output = Result<C::Message, C::Message>> + TaskRetFutTrait,
    {
        let _ = contained(|| {
            self.inner()
                .wrap_async::<RedactedCodec<C>, _, _, _>(info, || {
                    let work = task(prepare);
                    move |context| ScopedFuture::new(task(|| work(context)))
                })
        });
    }
    fn dart_fn_invoke(
        &self,
        function: flutter_rust_bridge::DartOpaque,
        args: Vec<flutter_rust_bridge::DartAbi>,
    ) -> flutter_rust_bridge::DartFnFuture<flutter_rust_bridge::Dart2RustMessageSse> {
        let future = task(|| self.inner().dart_fn_invoke(function, args));
        Box::pin(ScopedFuture::new(future))
    }
    fn dart_fn_handle_output(&self, id: i32, message: flutter_rust_bridge::Dart2RustMessageSse) {
        let _ = contained(|| self.inner().dart_fn_handle_output(id, message));
    }
}

#[cfg(all(test, not(target_family = "wasm")))]
mod tests {
    use super::*;
    use flutter_rust_bridge::{IntoDart, for_generated::FfiCallMode};
    use std::sync::atomic::{AtomicUsize, Ordering};
    const SENTINEL: &str = "SYNTHETIC_FRB_PANIC_SENTINEL_NEVER_LOG";
    static ENCODED: AtomicUsize = AtomicUsize::new(0);
    #[derive(Clone, Copy)]
    struct ProbeCodec;
    struct Message;
    impl Rust2DartMessageTrait for Message {
        type WireSyncRust2DartType = ();
        fn simplest() -> Self {
            Self
        }
        fn into_dart_abi(self) -> flutter_rust_bridge::DartAbi {
            ().into_dart()
        }
        unsafe fn from_raw_wire_sync(_: ()) -> Self {
            Self
        }
        fn into_raw_wire_sync(self) {}
    }
    impl BaseCodec for ProbeCodec {
        type Message = Message;
        fn encode_panic(payload: &Box<dyn Any + Send>, trace: &Option<Backtrace>) -> Message {
            assert!(
                payload
                    .downcast_ref::<&'static str>()
                    .is_some_and(|s| *s == INTERNAL),
                "panic payload was not replaced"
            );
            assert!(trace.is_none(), "panic backtrace escaped redaction");
            ENCODED.fetch_add(1, Ordering::SeqCst);
            Message
        }
        fn encode_close_stream() -> Message {
            Message
        }
    }
    fn info(mode: FfiCallMode) -> TaskInfo {
        TaskInfo {
            port: (mode == FfiCallMode::Normal).then_some(1),
            debug_name: "internal_panic_boundary_test",
            mode,
        }
    }
    fn secret_panic() -> ! {
        std::panic::panic_any(SENTINEL.to_owned())
    }
    fn panic_result() -> Result<Message, Message> {
        secret_panic()
    }
    fn wait(expected: usize) {
        let deadline = std::time::Instant::now() + std::time::Duration::from_secs(5);
        while ENCODED.load(Ordering::SeqCst) < expected {
            assert!(
                std::time::Instant::now() < deadline,
                "FRB panic response was not encoded"
            );
            std::thread::sleep(std::time::Duration::from_millis(1));
        }
    }
    fn new_host() -> u64 {
        crate::hosts().create().unwrap()
    }
    fn assert_revoked(host: u64) {
        assert!(
            crate::hosts().get(host).is_err(),
            "panic did not invalidate host registry"
        );
    }
    #[test]
    #[ignore = "subprocess sentinel only; parent invokes this exact test"]
    fn panic_sentinel_child() {
        assert_eq!(
            std::env::var("KEEPLUNE_FRB_PANIC_CHILD").ok().as_deref(),
            Some("1")
        );
        let _gate = crate::ABI_TEST_GATE.lock().unwrap();
        // Install only in this fresh subprocess. The boundary must preserve it
        // outside protected calls without emitting any protected payload.
        std::panic::set_hook(Box::new(|_| eprintln!("OUTSIDE_SAFE_HOOK_MARKER")));
        let handler = &crate::api::FLUTTER_RUST_BRIDGE_HANDLER;
        let host = new_host();
        handler
            .wrap_sync::<ProbeCodec, _>(info(FfiCallMode::Sync), || -> Result<Message, Message> {
                secret_panic()
            });
        assert_revoked(host);
        wait(1);
        let host = new_host();
        handler.wrap_normal::<ProbeCodec, _, _>(
            info(FfiCallMode::Normal),
            || -> fn(TaskContext) -> Result<Message, Message> { secret_panic() },
        );
        assert_revoked(host);
        wait(2);
        let host = new_host();
        handler.wrap_normal::<ProbeCodec, _, _>(info(FfiCallMode::Normal), || {
            move |_| -> Result<Message, Message> { secret_panic() }
        });
        wait(3);
        assert_revoked(host);
        let host = new_host();
        handler.wrap_async::<ProbeCodec, _, _, _>(info(FfiCallMode::Normal), || {
            move |_| async { panic_result() }
        });
        wait(4);
        assert_revoked(host);
        // The actual SSE wire payload must contain only the fixed panic text,
        // even if an incoming backtrace is force-captured.
        let payload: Box<dyn Any + Send> = Box::new(SENTINEL.to_owned());
        let wire = RedactedCodec::<flutter_rust_bridge::SseCodec>::encode_panic(
            &payload,
            &Some(Backtrace::force_capture()),
        )
        .into_raw_wire_sync();
        // SAFETY: this test consumes exactly the owned wire allocation once.
        let message = unsafe {
            <flutter_rust_bridge::for_generated::Rust2DartMessageSse as Rust2DartMessageTrait>::from_raw_wire_sync(wire)
        };
        let wire = message.into_raw_wire_sync();
        let bytes = unsafe { std::slice::from_raw_parts(wire.ptr, wire.len as usize) };
        assert!(
            !bytes
                .windows(SENTINEL.len())
                .any(|v| v == SENTINEL.as_bytes()),
            "sentinel present in wire response"
        );
        assert!(
            bytes
                .windows(INTERNAL.len())
                .any(|v| v == INTERNAL.as_bytes()),
            "fixed panic response missing"
        );
        drop(unsafe {
            <flutter_rust_bridge::for_generated::Rust2DartMessageSse as Rust2DartMessageTrait>::from_raw_wire_sync(wire)
        });
        let _ = catch_unwind(|| panic!("outside boundary"));
    }
    #[test]
    fn panic_sentinel_subprocess_redacts_stderr_and_wire_and_invalidates_hosts() {
        let output = std::process::Command::new(std::env::current_exe().unwrap())
            .args([
                "--exact",
                "frb_handler::tests::panic_sentinel_child",
                "--ignored",
                "--nocapture",
            ])
            .env("KEEPLUNE_FRB_PANIC_CHILD", "1")
            .env("RUST_BACKTRACE", "full")
            .output()
            .unwrap();
        assert!(
            output.status.success(),
            "FRB panic child failed; inspect local test diagnostics without exposing payloads"
        );
        for bytes in [&output.stdout, &output.stderr] {
            assert!(
                !bytes
                    .windows(SENTINEL.len())
                    .any(|v| v == SENTINEL.as_bytes()),
                "sensitive sentinel leaked"
            );
        }
        let stderr = String::from_utf8_lossy(&output.stderr);
        assert_eq!(
            stderr.matches("OUTSIDE_SAFE_HOOK_MARKER").count(),
            1,
            "protected panic invoked embedding hook"
        );
    }
    #[test]
    fn future_poll_boundary_is_not_kept_between_polls() {
        struct PendingOnce(bool);
        impl Future for PendingOnce {
            type Output = ();
            fn poll(mut self: Pin<&mut Self>, _: &mut Context<'_>) -> Poll<()> {
                if self.0 {
                    secret_panic()
                } else {
                    self.0 = true;
                    Poll::Pending
                }
            }
        }
        struct Wake;
        impl std::task::Wake for Wake {
            fn wake(self: std::sync::Arc<Self>) {}
        }
        let _gate = crate::ABI_TEST_GATE.lock().unwrap();
        let future = ScopedFuture::new(PendingOnce(false));
        let mut future = Box::pin(future);
        let waker = std::task::Waker::from(std::sync::Arc::new(Wake));
        let mut cx = Context::from_waker(&waker);
        assert!(future.as_mut().poll(&mut cx).is_pending());
        assert_eq!(crate::panic_boundary::active_depth(), 0);
        let host = new_host();
        assert!(catch_unwind(AssertUnwindSafe(|| future.as_mut().poll(&mut cx))).is_err());
        assert_revoked(host);
        assert_eq!(crate::panic_boundary::active_depth(), 0);
    }
    #[test]
    fn private_sanitized_marker_prevents_a_second_drain_but_text_does_not() {
        let _gate = crate::ABI_TEST_GATE.lock().unwrap();
        let original = new_host();
        let marker = catch_unwind(|| -> () { task(|| secret_panic()) })
            .expect_err("synthetic panic expected");
        assert_revoked(original);
        let fresh = new_host();
        let _ =
            RedactedCodec::<ProbeCodec>::encode_panic(&marker, &Some(Backtrace::force_capture()));
        assert!(
            crate::hosts().get(fresh).is_ok(),
            "same panic invalidated a later host twice"
        );
        let text: Box<dyn Any + Send> = Box::new(INTERNAL);
        let _ = RedactedCodec::<ProbeCodec>::encode_panic(&text, &None);
        assert_revoked(fresh);
    }
}
