//! Only linked for registries containing context-taking module functions.
//! NSH keeps ModuleCx's action list private. Use its public RustOp dispatcher
//! for these calls only; the application tree and its layout stay in Zig.
use super::*;
#[path = "dialog.rs"]
mod dialog;
use nsh_core::{ApproxTextEngine, Command, Core, MountItem, Op, main_thread::MainThreadTask};
use std::{
    cell::RefCell,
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
        let mut slot = context.ops.0.borrow_mut();
        let core = slot.as_mut().unwrap();
        if !self.connected {
            let notify = wake.clone();
            core.set_task_notify(Arc::new(move || notify.wake_by_ref()));
            self.connected = true;
        }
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
        Ops::publish(core, host)
    }
}

#[derive(Default)]
pub struct Ops(RefCell<Option<Box<Core<ApproxTextEngine>>>>);

extern "C" fn finish(ptr: Ptr, run: bool) {
    let _ = catch_unwind(AssertUnwindSafe(|| {
        let task = unsafe { Box::from_raw(ptr.cast::<MainThreadTask>()) };
        if run {
            task.run();
        }
    }));
}

impl Ops {
    pub fn run(&self, host: &Call, op: OpCall) -> JsResult {
        let mut slot = self.0.borrow_mut();
        if slot.is_none() {
            let mut engine = Box::new(Core::new(ApproxTextEngine, Default::default()));
            let mut env = nsh_core::element::Environment::default();
            env.os = nsh_core::platform::Os::MacOs;
            engine.set_environment(env);
            engine.set_access(host.system().access);
            engine.set_task_runtime(tokio::runtime::Handle::current());
            // Ignore initial platform defaults. Only the actions produced by
            // the module call belong to this application's surface.
            let _ = engine.commit();
            if !host.background(tasks::Task::Driver(Default::default(), Driver::default())) {
                return Err(Thrown::Error("cannot schedule module executor".into()));
            }
            *slot = Some(engine);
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
        Self::publish(core, host)?;
        for event in events {
            if let JsEvent::Reply { call: 1, result } = event {
                return result;
            }
        }
        Err(Thrown::Error("missing native module reply".into()))
    }

    fn publish(core: &mut Core<ApproxTextEngine>, host: &Call) -> Result<(), Thrown> {
        let tasks = core.take_main_thread_tasks();
        let mut failure = None;
        if let Some(batch) = core.commit() {
            for item in batch.items {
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
                if failure.is_some() {
                    continue;
                }
                let accepted = match command {
                    Command::SetClipboard(text) => host.action(0, &text, ""),
                    Command::SetClipboardItem(item) => {
                        host.action(1, &item.text, item.html.as_deref().unwrap_or(""))
                    }
                    Command::SetClipboardImage(uri) => host.action(2, &uri, ""),
                    Command::Blur => host.action(3, "", ""),
                    Command::Announce(text) => host.action(4, &text, ""),
                    _ => {
                        failure = Some("unsupported ModuleCx command");
                        continue;
                    }
                };
                if !accepted {
                    failure = Some("ModuleCx command denied or unavailable");
                }
            }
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
