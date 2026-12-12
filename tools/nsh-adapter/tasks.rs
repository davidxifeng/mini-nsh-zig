//! The app's future can hold Rc and must stay on the engine thread. Only
//! its Waker crosses threads. NSH blocking() work runs on the Tokio pool.
use super::*;
use std::{
    sync::{Arc, Mutex},
    task::{Context, Poll, Wake, Waker},
};

struct Destination {
    send: WakeFn,
    userdata: usize,
    id: u64,
    queued: bool,
}

#[derive(Default)]
struct Notify(Mutex<Option<Destination>>);

impl Wake for Notify {
    fn wake(self: Arc<Self>) {
        self.wake_by_ref();
    }

    fn wake_by_ref(self: &Arc<Self>) {
        let mut slot = self.0.lock().unwrap();
        if let Some(dest) = slot.as_mut() {
            if !dest.queued {
                dest.queued = true;
                // The callback only enqueues an ID. Drop synchronizes on
                // this lock before the host can release its userdata.
                (dest.send)(dest.userdata as Ptr, dest.id);
            }
        }
    }
}

pub enum Task {
    #[cfg(feature = "module-cx")]
    Op(Option<OpCall>),
    #[cfg(feature = "module-cx")]
    Driver(Subscription, module_cx::Driver),
    Async(AsyncTask),
}

pub struct AsyncTask {
    start: Option<TaskStart>,
    future: Option<ModuleFuture>,
    notify: Subscription,
}

impl Task {
    pub fn new(start: TaskStart) -> Self {
        Self::Async(AsyncTask {
            start: Some(start),
            future: None,
            notify: Subscription::default(),
        })
    }
}

#[derive(Default)]
pub struct Subscription {
    notify: Arc<Notify>,
}

impl Subscription {
    fn arm(&self, send: WakeFn, userdata: Ptr, id: u64) -> Waker {
        *self.notify.0.lock().unwrap() = Some(Destination {
            send,
            userdata: userdata as usize,
            id,
            queued: false,
        });
        Waker::from(self.notify.clone())
    }
}

impl Drop for Subscription {
    fn drop(&mut self) {
        self.notify.0.lock().unwrap().take();
    }
}

pub extern "C" fn poll(
    host: &Call,
    ptr: Ptr,
    send: WakeFn,
    userdata: Ptr,
    id: u64,
    result: &mut JsRaw,
) -> i32 {
    static RUNTIME: OnceLock<tokio::runtime::Runtime> = OnceLock::new();
    let mut done = true;
    *result = guarded(host, || {
        let runtime = RUNTIME.get_or_init(|| {
            tokio::runtime::Builder::new_multi_thread()
                .worker_threads(1)
                .enable_time()
                .build()
                .expect("native task runtime")
        });
        let _enter = runtime.enter();
        let task = unsafe { &mut *ptr.cast::<Task>() };
        let task = match task {
            #[cfg(feature = "module-cx")]
            Task::Op(op) => {
                let context = unsafe { &*host.context };
                let op = op.take().expect("module op polled twice");
                return Ok(context.ops.run(host, op)?.to_js_value(host)?.into_raw());
            }
            #[cfg(feature = "module-cx")]
            Task::Driver(subscription, driver) => {
                let waker = subscription.arm(send, userdata, id);
                // A denied command must not disconnect other tasks in this VM.
                done = false;
                driver.poll(host, &waker)?;
                return Ok(host.undefined());
            }
            Task::Async(task) => task,
        };
        let waker = task.notify.arm(send, userdata, id);
        let mut cx = Context::from_waker(&waker);
        if let Some(start) = task.start.take() {
            task.future = Some(start());
        }
        match task.future.as_mut().unwrap().as_mut().poll(&mut cx) {
            Poll::Ready(value) => Ok(value?.to_js_value(host)?.into_raw()),
            Poll::Pending => {
                done = false;
                Ok(host.undefined())
            }
        }
    });
    i32::from(done)
}

pub extern "C" fn drop_task(ptr: Ptr) {
    let _ = catch_unwind(|| drop(unsafe { Box::from_raw(ptr.cast::<Task>()) }));
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::sync::atomic::{AtomicU64, Ordering};

    #[test]
    fn wake_once_and_disconnect_surviving_workers() {
        static COUNT: AtomicU64 = AtomicU64::new(0);
        extern "C" fn send(_: Ptr, id: u64) {
            COUNT.fetch_add(id, Ordering::SeqCst);
        }
        let task = match Task::new(Box::new(|| unreachable!())) {
            Task::Async(task) => task,
            #[cfg(feature = "module-cx")]
            _ => unreachable!(),
        };
        let waker = task.notify.arm(send, std::ptr::null_mut(), 1);
        waker.wake_by_ref();
        waker.wake_by_ref();
        assert_eq!(COUNT.load(Ordering::SeqCst), 1);
        let _ = task.notify.arm(send, std::ptr::null_mut(), 1);
        drop(task);
        std::thread::spawn(move || waker.wake()).join().unwrap();
        assert_eq!(COUNT.load(Ordering::SeqCst), 1);
    }
}
