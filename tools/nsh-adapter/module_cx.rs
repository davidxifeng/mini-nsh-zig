//! Only linked for registries containing context-taking module functions.
//! NSH keeps ModuleCx's action list private. Use its public RustOp dispatcher
//! for these calls only; the application tree and its layout stay in Zig.
use super::*;
use nsh_core::platform::{Appearance, Locale, LocaleSettings};
#[path = "dialog.rs"]
mod dialog;
use nsh_core::{ApproxTextEngine, Command, Core, MountItem, Op, main_thread::MainThreadTask};
use std::{
    cell::RefCell,
    collections::VecDeque,
    pin::Pin,
    task::{Context, Waker},
};

// One subscription per active dispatcher. The VM owns it and disconnects
// its waker before releasing the Core or any QuickJS callback handles.
#[derive(Default)]
pub struct Driver {
    connected: bool,
    timer: Option<Pin<Box<tokio::time::Sleep>>>,
}

impl Driver {
    pub fn poll(&mut self, host: &Call, wake: &Waker) -> Result<(), Thrown> {
        let context = unsafe { &*host.context };
        let mut slot = context.ops.engine.borrow_mut();
        let core = slot.as_mut().unwrap();
        if !self.connected {
            let notify = wake.clone();
            core.set_task_notify(Arc::new(move || notify.wake_by_ref()));
            self.connected = true;
        }
        context.ops.sync_environment(core, host);
        core.run_component_tasks();
        if let Some(deadline) = core.next_task_timer() {
            let deadline = deadline.into();
            let timer = self
                .timer
                .get_or_insert_with(|| Box::pin(tokio::time::sleep_until(deadline)));
            if timer.deadline() != deadline {
                timer.as_mut().reset(deadline);
            }
            if timer
                .as_mut()
                .poll(&mut Context::from_waker(wake))
                .is_ready()
            {
                wake.wake_by_ref();
            }
        } else {
            self.timer = None;
        }
        context.ops.publish(core, host)
    }
}

#[derive(Default)]
pub struct Ops {
    engine: RefCell<Option<Box<Core<ApproxTextEngine>>>>,
    writes: RefCell<Writes>,
    settings: std::cell::Cell<Option<host::Settings>>,
}

// NSH consumes write answers in submission order. In particular a quota
// failure can arrive before an earlier asynchronous pasteboard reply.
#[derive(Default)]
struct Writes {
    first: u32,
    pending: VecDeque<Option<bool>>,
}

impl Writes {
    fn submit(
        &mut self,
        core: &mut Core<ApproxTextEngine>,
        send: impl FnOnce(u32) -> bool,
    ) -> bool {
        let token = self.first.wrapping_add(self.pending.len() as u32);
        self.pending.push_back(None);
        if send(token) {
            return true;
        }
        self.finish(core, token, false);
        false
    }

    fn finish(&mut self, core: &mut Core<ApproxTextEngine>, token: u32, written: bool) {
        use nsh_core::{EventKind, EventPayload, PayloadValue, ROOT_ID};
        let Some(slot) = self
            .pending
            .get_mut(token.wrapping_sub(self.first) as usize)
        else {
            return;
        };
        *slot = Some(written);
        while let Some(Some(ok)) = self.pending.front().copied() {
            self.pending.pop_front();
            self.first = self.first.wrapping_add(1);
            let result = EventPayload::Map(vec![("written", PayloadValue::Bool(ok))]);
            core.component_event(ROOT_ID, EventKind::ClipboardWrite, &result);
        }
    }
}

extern "C" fn written(
    context: *const ModuleContext,
    token: u32,
    status: i32,
    _: *const u8,
    _: usize,
) {
    let _ = catch_unwind(AssertUnwindSafe(|| {
        let ops = &unsafe { &*context }.ops;
        if let Some(core) = ops.engine.borrow_mut().as_mut() {
            ops.writes.borrow_mut().finish(core, token, status > 0);
        }
    }));
}

extern "C" fn finish(ptr: Ptr, run: bool) {
    let _ = catch_unwind(AssertUnwindSafe(|| {
        let task = unsafe { Box::from_raw(ptr.cast::<MainThreadTask>()) };
        if run {
            task.run();
        }
    }));
}

impl Ops {
    fn sync_environment(&self, core: &mut Core<ApproxTextEngine>, host: &Call) {
        let mut settings = host::Settings::default();
        host.environment(0, &mut settings);
        if self.settings.replace(Some(settings)) == Some(settings) {
            return;
        }
        let mut env = nsh_core::element::Environment::default();
        env.os = nsh_core::platform::Os::MacOs;
        env.clipboard_write_result = true;
        env.dark = settings.system_dark;
        let tag = std::str::from_utf8(&settings.locale)
            .unwrap_or("")
            .trim_end_matches('\0');
        if let Some(locale) = Locale::parse(tag) {
            env.locale = locale;
            env.locale_settings = LocaleSettings::of(locale);
        }
        core.set_environment(env);
        core.set_appearance(match settings.appearance {
            0 => Appearance::Light,
            1 => Appearance::Dark,
            _ => Appearance::System,
        });
    }

    pub fn run(&self, host: &Call, op: OpCall) -> JsResult {
        let mut slot = self.engine.borrow_mut();
        if slot.is_none() {
            let mut engine = Box::new(Core::new(ApproxTextEngine, Default::default()));
            self.sync_environment(&mut engine, host);
            engine.set_access(host.system().access);
            engine.set_task_runtime(tokio::runtime::Handle::current());
            // Ignore initial platform defaults. Only the actions produced by
            // the module call belong to this application's surface.
            let _ = engine.commit();
            if !host.background(tasks::Task::Driver(Default::default(), Driver::default())) {
                return Err(Thrown::Error("cannot schedule module executor".into()));
            }
            *slot = Some(engine);
        } else {
            self.sync_environment(slot.as_mut().unwrap(), host);
        }
        let core = slot.as_mut().unwrap();
        // apply is synchronous. Each call drains its own reply before another
        // op can enter, so a fixed nonzero internal reply slot suffices.
        core.apply(Op::Rust(RustOp {
            call: 1,
            run: RustCall::Op(op),
        }))
        .map_err(|e| Thrown::Error(format!("module op: {e:?}")))?;
        let mut events = Vec::new();
        core.take_events(&mut events);
        self.publish(core, host)?;
        for event in events {
            if let JsEvent::Reply { call: 1, result } = event {
                return result;
            }
        }
        Err(Thrown::Error("missing native module reply".into()))
    }

    fn publish(&self, core: &mut Core<ApproxTextEngine>, host: &Call) -> Result<(), Thrown> {
        let tasks = core.take_main_thread_tasks();
        let mut failure = None;
        let initial = self.settings.get().unwrap();
        let mut settings = initial;
        let mut changes = 0;
        if let Some(locale) = core.take_locale_request() {
            settings.locale.fill(0);
            if let Some(locale) = locale {
                let tag = locale.as_str().as_bytes();
                settings.locale[..tag.len()].copy_from_slice(tag);
            }
            changes |= 2;
        }
        if let Some(batch) = core.commit() {
            for item in batch.items {
                if let MountItem::Appearance { appearance } = item {
                    settings.appearance = match appearance {
                        Appearance::Light => 0,
                        Appearance::Dark => 1,
                        Appearance::System => 2,
                    };
                    continue;
                }
                let MountItem::Command { command, .. } = item else {
                    continue;
                };
                // Even if a preceding command failed, settle all the
                // answer slots that the dispatcher has already allocated.
                if let Command::Dialog(request) = command {
                    let id = request.id;
                    if failure.is_some() || !dialog::show(host, *request) {
                        dialog::deliver(core, id, -1, None);
                        failure.get_or_insert("cannot queue module dialog");
                    }
                    continue;
                }
                if let Command::CloseDialog(id) = command {
                    if !dialog::close(host, id) {
                        failure.get_or_insert("cannot dismiss module dialog");
                    }
                    continue;
                }
                let accepted = match command {
                    Command::SetClipboard(text) => self.writes.borrow_mut().submit(core, |token| {
                        failure.is_none() && host.request(0, &text, "", token, written)
                    }),
                    Command::SetClipboardItem(item) => {
                        self.writes.borrow_mut().submit(core, |token| {
                            failure.is_none()
                                && host.request(
                                    1,
                                    &item.text,
                                    item.html.as_deref().unwrap_or(""),
                                    token,
                                    written,
                                )
                        })
                    }
                    _ if failure.is_some() => continue,
                    Command::SetClipboardImage(uri) => host.action(2, &uri, ""),
                    Command::Blur => host.action(3, "", ""),
                    Command::Announce(text) => host.action(4, &text, ""),
                    // The private dispatcher regenerates its own default
                    // menu labels on locale changes. Zig owns the app menu.
                    Command::Desktop(ref action)
                        if matches!(
                            **action,
                            nsh_core::desktop::DesktopCommand::SetMenuLabels(_)
                        ) =>
                    {
                        continue;
                    }
                    _ => {
                        failure = Some("unsupported ModuleCx command");
                        continue;
                    }
                };
                if !accepted {
                    failure.get_or_insert("ModuleCx command denied or unavailable");
                }
            }
        }
        // Synchronizing a JS change into Core can itself emit Appearance.
        // Only forward an actual change from the module back to the VM.
        if settings.appearance != initial.appearance {
            changes |= 1;
        }
        if changes != 0 {
            host.environment(changes, &mut settings);
            self.settings.set(None);
        }
        if let Some(message) = failure {
            return Err(Thrown::Error(message.into()));
        }
        for task in tasks {
            let ptr = Box::into_raw(Box::new(task)).cast();
            if !host.main_task(ptr, finish) {
                finish(ptr, false);
                return Err(Thrown::Error("cannot queue main-thread task".into()));
            }
        }
        Ok(())
    }
}
