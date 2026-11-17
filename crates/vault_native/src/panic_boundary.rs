//! Suppress panic payloads inside the trusted ABI, retain the embedding hook
//! outside it. The app must not replace this hook after initialization.
use std::{cell::Cell, sync::Once};
thread_local! { static DEPTH: Cell<usize> = const { Cell::new(0) }; }
static INSTALL: Once = Once::new();
pub(super) struct Boundary(std::marker::PhantomData<std::rc::Rc<()>>);
impl Boundary {
    pub(super) fn enter() -> Option<Self> {
        // Hook installation is forbidden while unwinding. No input processing
        // takes place if we cannot establish the boundary first.
        if std::thread::panicking() {
            return None;
        }
        INSTALL.call_once(|| {
            let previous = std::panic::take_hook();
            std::panic::set_hook(Box::new(move |information| {
                if !DEPTH.try_with(|depth| depth.get() != 0).unwrap_or(false) {
                    previous(information);
                }
                // ABI payloads may contain codec/field data. Emit nothing here;
                // the guarded call returns INTERNAL and invalidates all hosts.
            }));
        });
        DEPTH
            .try_with(|depth| {
                let next = depth.get().checked_add(1)?;
                depth.set(next);
                Some(Self(std::marker::PhantomData))
            })
            .ok()
            .flatten()
    }
}
impl Drop for Boundary {
    fn drop(&mut self) {
        let _ = DEPTH.try_with(|depth| depth.set(depth.get().saturating_sub(1)));
    }
}

/// Shared C/FRB fail-closed policy. No payload, projection, or backtrace is used.
pub(super) fn invalidate_hosts() {
    let drained = crate::hosts().drain();
    crate::protected_keychain::registration::clear(None, None, true);
    #[cfg(any(
        all(unix, feature = "local-product"),
        all(windows, feature = "windows-local-write")
    ))]
    crate::typed_quick::clear(None, None);
    #[cfg(any(
        all(unix, feature = "local-product"),
        all(windows, feature = "windows-local-write")
    ))]
    crate::protected_keychain::workspace::clear(None, None);
    crate::typed_unlock::attempts::clear(None);
    crate::typed_website::clear_host(None);
    #[cfg(all(unix, feature = "local-product"))]
    crate::local::drain();
    for host in drained {
        host.shutdown();
    }
}

#[cfg(test)]
pub(super) fn active_depth() -> usize {
    DEPTH.try_with(Cell::get).unwrap_or(0)
}
