//! Engine-thread-only handles. The VM detaches retained JS values before
//! shutdown, including those that survive in an instance or an unfinished job.
use super::*;
use std::cell::{Cell, RefCell};

thread_local! {
    static SYNC: Cell<bool> = const { Cell::new(false) };
}

pub fn synchronous<T>(f: impl FnOnce() -> T) -> T {
    struct Restore(bool);
    impl Drop for Restore {
        fn drop(&mut self) {
            SYNC.set(self.0);
        }
    }
    let _restore = Restore(SYNC.replace(true));
    f()
}

struct Handle {
    api: &'static Api,
    ptr: Ptr,
}

// Trace only the last Rust owner, just as nsh-js does for class instances.
// Shared callbacks are independent roots and must never be counted twice.
pub unsafe extern "C" fn trace_instance(ptr: Ptr, visit: extern "C" fn(Ptr, Ptr), state: Ptr) {
    let _ = catch_unwind(|| {
        let instance = unsafe { &*ptr.cast::<Rc<dyn ClassInstance>>() };
        if Rc::strong_count(instance) == 1 {
            instance.trace(&mut Tracer::new(&mut |handle| {
                if let Some(handle) = (handle as &dyn std::any::Any).downcast_ref::<Handle>() {
                    visit(handle.ptr, state);
                }
            }));
        }
    });
}

pub fn hold(host: &Call, value: JsRaw) -> Option<Rc<dyn CallbackHandle>> {
    let ptr = (host.api.hold)(host.set, value);
    if ptr.is_null() {
        return None;
    }
    Some(Rc::new(Handle { api: host.api, ptr }))
}

impl Drop for Handle {
    fn drop(&mut self) {
        (self.api.release)(self.ptr);
    }
}

impl Handle {
    fn host(&self) -> Option<&Call> {
        // The engine thread may detach this handle only between turns.
        unsafe { (self.api.borrow)(self.ptr).as_ref() }
    }
}

impl CallbackHandle for Handle {
    fn value(&self, _: &dyn JsHost) -> Option<JsRaw> {
        let host = self.host()?;
        Some((host.api.dup)(host.ctx, host.this))
    }
    fn call_now(&self, call: JsCall) {
        if let Some(host) = self.host() {
            assert!(
                SYNC.get(),
                "use post or call_async outside a synchronous native method"
            );
            host.dispatch(call);
        }
    }
    fn post(&self, call: JsCall) {
        let Some(host) = self.host() else { return };
        let slot = RefCell::new(Some(call));
        let job = host
            .function(move |cx| {
                let Some(call) = slot.take() else {
                    return cx.undefined();
                };
                let handle = call.callback().clone();
                let handle = (&*handle as &dyn std::any::Any)
                    .downcast_ref::<Handle>()
                    .unwrap();
                handle
                    .host()
                    .map_or_else(|| cx.undefined(), |h| h.dispatch(call))
            })
            .expect("native callback job allocation");
        let status = (host.api.enqueue)(host.ctx, job);
        host.free(job);
        assert_eq!(status, 0, "native callback enqueue");
    }
}

pub fn cleanup(host: &Call, f: Box<dyn FnOnce()>) -> Box<dyn FnOnce()> {
    // Clearing the slot immediately releases the listener even if the owner
    // lives longer. Both paths take it before calling out to user code.
    let slot = Rc::new(RefCell::new(Some(f)));
    let pending = slot.clone();
    let callback = host
        .new_function(Box::new(move || {
            let action = pending.take();
            if let Some(action) = action {
                action();
            }
        }))
        .expect("native cleanup allocation");
    let status = (host.api.cleanup)(host.ctx, callback);
    host.free(callback);
    assert_eq!(status, 0, "native cleanup registration");
    Box::new(move || {
        slot.take();
    })
}

impl Call {
    pub(super) fn function<F: Fn(&Call) -> JsRaw + 'static>(
        &self,
        f: F,
    ) -> Result<JsRaw, PropError> {
        extern "C" fn run<F: Fn(&Call) -> JsRaw>(ptr: Ptr, host: &Call) -> JsRaw {
            let f = unsafe { &*ptr.cast::<F>() };
            guarded(host, || Ok(synchronous(|| f(host))))
        }
        extern "C" fn release<F>(ptr: Ptr) {
            let _ = catch_unwind(|| drop(unsafe { Box::from_raw(ptr.cast::<F>()) }));
        }
        let ptr = Box::into_raw(Box::new(f)).cast();
        self.checked((self.api.function)(self.set, ptr, run::<F>, release::<F>))
    }

    fn error_detail(&self, value: JsRaw, traced: bool) -> Exception {
        let field = |key| {
            if self.kind(value) != JsKind::Object {
                return None;
            }
            match self.field(value, key) {
                Ok(v) => {
                    let text = self.string(v);
                    self.free(v);
                    text
                }
                Err(_) => {
                    self.free((self.api.exception)(self.ctx));
                    None
                }
            }
        };
        let message = field("message").unwrap_or_else(|| {
            let mut len = 0;
            let p = (self.api.string)(self.ctx, &mut len, value);
            if p.is_null() {
                self.free((self.api.exception)(self.ctx));
                return "an exception".to_owned();
            }
            let text =
                String::from_utf8_lossy(unsafe { slice::from_raw_parts(p, len) }).into_owned();
            (self.api.free_string)(self.ctx, p);
            text
        });
        let mut detail = Exception::from(message);
        detail.stack = field("stack");
        if traced {
            detail.thrown = self.to_json(value).ok();
            if detail.thrown.is_none() {
                self.free((self.api.exception)(self.ctx));
            }
            if let Some(object) = detail.thrown.as_mut().and_then(|v| v.as_object_mut()) {
                for key in ["name", "message"] {
                    if let Some(text) = field(key) {
                        object.insert(key.into(), text.into());
                    }
                }
            }
        }
        detail
    }

    fn deliver(&self, call: JsCall, value: JsRaw, rejected: bool) {
        if rejected {
            let error = self.error_detail(value, call.traced());
            call.reply(Err(error));
        } else {
            call.reply(Ok(JsIn::new(self, value)));
        }
    }

    fn settle(&self, call: JsCall, promise: JsRaw) -> Result<(), PropError> {
        let slot = Rc::new(RefCell::new(Some(call)));
        let reply = |rejected| {
            let slot = slot.clone();
            self.function(move |host| {
                let call = slot.take();
                if let Some(call) = call {
                    host.deliver(call, host.arg(0), rejected);
                }
                host.undefined()
            })
            .map(|v| JsOwned::new(self, v))
        };
        let yes = reply(false)?;
        let no = reply(true)?;
        let chained = self.checked((self.api.then)(
            self.ctx,
            promise,
            yes.get().raw(),
            no.get().raw(),
        ))?;
        self.free(chained);
        Ok(())
    }

    fn dispatch(&self, mut call: JsCall) -> JsRaw {
        let args = match call.args(self) {
            Ok(args) => args,
            Err(error) => {
                if !call.wants_reply() {
                    return self.fail(Thrown::Type(error.0));
                }
                call.reply(Err(error.0.into()));
                return self.undefined();
            }
        };
        let values: Vec<_> = args.iter().map(|v| v.get().raw()).collect();
        let value = if call.settles() && self.kind(self.this) != JsKind::Function {
            (self.api.dup)(self.ctx, self.this)
        } else {
            (self.api.call)(
                self.ctx,
                self.this,
                self.undefined(),
                values.len() as i32,
                values.as_ptr(),
            )
        };
        if !call.wants_reply() {
            return value;
        }
        if (self.api.kind)(self.ctx, value) == 9 {
            let error = (self.api.exception)(self.ctx);
            self.deliver(call, error, true);
            self.free(error);
        } else if call.settles() && (self.api.is_promise)(value) != 0 {
            let settled = self.settle(call, value);
            self.free(value);
            if let Err(err) = settled {
                return self.fail(Thrown::Error(err.0));
            }
        } else {
            self.deliver(call, value, false);
            self.free(value);
        }
        self.undefined()
    }
}
