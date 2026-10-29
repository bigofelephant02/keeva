//! Internal synchronous stage observation. No IO, authority or field projection.
pub use crate::transaction::Stage;
use std::cell::Cell;

type Observer = fn(&str, Stage);
thread_local! {
    static OBSERVER: Cell<Option<Observer>> = const { Cell::new(None) };
}

/// Replace this OS thread's observer. Never crosses threads or changes results.
pub fn set_observer(observer: Option<Observer>) {
    OBSERVER.with(|slot| slot.set(observer));
}

/// Called at the existing transaction checkpoints, only in acceptance builds.
pub fn notify(name: &str, stage: Stage) {
    if let Some(observer) = OBSERVER.with(Cell::get) {
        observer(name, stage);
    }
}
