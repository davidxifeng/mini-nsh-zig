//! A real native module exercising callback paths independent of app services.
use nsh_core::prelude::*;
use std::cell::Cell;

#[native_module("callback-probe")]
fn module(registry: &mut Registry) {
    registry.module::<Calls>().class::<Counter>();
}

#[module]
pub struct Calls;

#[module]
impl Calls {
    pub fn readable(path: String, sys: System) -> bool {
        sys.readable_file(&path).is_ok()
    }

    pub fn immediate(callback: Callback<(String, f64), String>) -> Result<String, String> {
        callback.call(("桜".into(), 42.0))
    }

    pub fn post(callback: Callback<String>) {
        callback.post("first".into());
        callback.post("second".into());
    }

    pub async fn answer(callback: Callback<f64, String>) -> Result<String, String> {
        callback.call_async(23.0).await
    }

    pub async fn detail(callback: Callback<(), String>) -> String {
        match callback.call_async_traced(()).await {
            Ok(value) => value,
            Err(e) => format!(
                "{}:{}:{}",
                e.message,
                e.stack.is_some(),
                e.thrown.unwrap_or_default()
            ),
        }
    }

    pub fn dropped() -> u32 {
        DROPS.get()
    }
}

thread_local! {
    static DROPS: Cell<u32> = const { Cell::new(0) };
}

#[class]
pub struct Counter {
    callback: Callback<(), String>,
}

#[class]
impl Counter {
    pub fn new(callback: Callback<(), String>) -> Self {
        Self { callback }
    }

    pub fn read(&self) -> Result<String, String> {
        self.callback.call(())
    }
}

impl Drop for Counter {
    fn drop(&mut self) {
        DROPS.set(DROPS.get() + 1);
    }
}
