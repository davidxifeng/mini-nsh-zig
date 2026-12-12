//! A real native module exercising callback paths independent of app services.
use nsh_core::prelude::*;
use std::cell::Cell;
use std::sync::atomic::{AtomicU32, Ordering};
static MAIN: AtomicU32 = AtomicU32::new(0);

#[native_module("callback-probe")]
fn module(registry: &mut Registry) {
    registry
        .module::<Calls>()
        .module::<Panel>()
        .class::<Counter>();
}

#[module]
pub struct Panel;

#[module]
impl Panel {
    pub fn open(title: String, state: String) {
        let _ = (title, state);
        panic!("missing window adapter");
    }
}

unsafe extern "C" {
    fn pthread_main_np() -> i32;
}

#[module]
pub struct Calls;

#[module]
impl Calls {
    pub fn configure(mode: String, tag: String, cx: &mut ModuleCx) -> bool {
        use nsh_core::platform::{Appearance, Locale};
        cx.set_color_scheme(match mode.as_str() {
            "dark" => Appearance::Dark,
            "light" => Appearance::Light,
            _ => Appearance::System,
        });
        cx.set_locale(Locale::parse(&tag));
        true
    }

    pub fn settings(cx: &mut ModuleCx) -> String {
        let _ = cx;
        format!(
            "{} {}",
            nsh_core::element::dark(),
            nsh_core::element::locale().as_str()
        )
    }

    pub fn stage(value: u32, cx: &mut ModuleCx) -> u32 {
        let _ = cx.run_on_main_thread(move || {
            if unsafe { pthread_main_np() } == 1 {
                MAIN.store(MAIN.load(Ordering::SeqCst) * 10 + value, Ordering::SeqCst);
            }
        });
        value + 1
    }

    pub fn mark(value: u32, cx: &mut ModuleCx) {
        Self::stage(value, cx);
    }

    pub fn is_engine_thread(cx: &mut ModuleCx) -> bool {
        let _ = cx;
        unsafe { pthread_main_np() == 0 }
    }

    pub fn ask(
        title: String,
        sheet: bool,
        dismiss: bool,
        callback: Callback<String>,
        cx: &mut ModuleCx,
    ) {
        use nsh_core::{AlertDialogRequest, DialogButton, DialogButtonStyle, DialogInput};
        let answer = cx.dialog(AlertDialogRequest {
            id: 0,
            title: Some(title),
            message: Some("Choose".into()),
            cancelable: true,
            sheet,
            buttons: vec![
                DialogButton {
                    text: "Cancel".into(),
                    style: DialogButtonStyle::Cancel,
                },
                DialogButton {
                    text: "Save".into(),
                    style: DialogButtonStyle::Default,
                },
            ],
            input: (!sheet).then(|| DialogInput::new("").required(true).placeholder("Name")),
        });
        spawn(async move {
            if dismiss {
                let closer = answer.closer();
                closer.close();
                closer.close();
            }
            let result = answer.await;
            callback.post(format!(
                "{}/{}",
                result.index,
                result.value.as_deref().unwrap_or("-")
            ));
        });
    }

    pub fn deferred(callback: Callback<String>, cx: &mut ModuleCx) {
        let main = cx.run_on_main_thread(|| unsafe { pthread_main_np() == 1 });
        spawn(async move {
            let ok = main.await;
            timer(std::time::Duration::from_millis(20)).await;
            let second = run_on_main_thread(|| unsafe { pthread_main_np() == 1 }).await;
            callback.post(format!("deferred {ok:?} {second:?}"));
        });
    }

    pub fn observed() -> u32 {
        MAIN.load(Ordering::SeqCst)
    }

    pub fn copy(text: String, cx: &mut ModuleCx) -> Result<(), String> {
        let _ = cx.set_clipboard(text);
        Ok(())
    }

    pub fn writes(callback: Callback<String>, cx: &mut ModuleCx) -> Result<(), String> {
        let plain = cx.set_clipboard("one");
        let mut item = nsh_core::element::ClipboardItem::default();
        item.text = "two".into();
        item.html = Some("<b>two</b>".into());
        let rich = cx.set_clipboard_item(item);
        spawn(async move {
            callback.post(format!("{:?} {:?}", plain.await, rich.await));
        });
        Ok(())
    }

    pub fn abort_actions(cx: &mut ModuleCx) -> u32 {
        Self::stage(9, cx);
        panic!("abort module actions");
    }

    pub fn notify(cx: &mut ModuleCx) {
        cx.dismiss_keyboard();
        cx.announce_for_accessibility("桜");
    }

    pub fn reject(cx: &mut ModuleCx) -> Result<(), String> {
        let _ = cx;
        Err("native op rejected".into())
    }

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
