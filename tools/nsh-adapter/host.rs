//! Borrow QuickJS values through the host table (src/js/native.h). The
//! extension never links a second VM into the application's JS call path.
use super::*;
use nsh_core::{JsonValue, NodeId, StylePatch};
use std::slice;
#[path = "callbacks.rs"]
pub mod callbacks;
pub type AnswerFn = extern "C" fn(*const ModuleContext, u32, i32, *const u8, usize);
type Closure = extern "C" fn(Ptr, &Call) -> JsRaw;

#[repr(C)]
#[derive(Default, Clone, Copy, PartialEq, Eq)]
pub struct Settings {
    pub appearance: u8,
    pub system_dark: bool,
    pub locale: [u8; 16],
}

#[repr(C)]
pub struct Api {
    kind: extern "C" fn(Ptr, JsRaw) -> u32,
    number: extern "C" fn(Ptr, JsRaw) -> f64,
    string: extern "C" fn(Ptr, &mut usize, JsRaw) -> *const u8,
    free_string: extern "C" fn(Ptr, *const u8),
    bytes: extern "C" fn(Ptr, &mut usize, JsRaw) -> *const u8,
    len: extern "C" fn(Ptr, JsRaw) -> i64,
    index: extern "C" fn(Ptr, JsRaw, u32) -> JsRaw,
    field: extern "C" fn(Ptr, JsRaw, *const u8, usize) -> JsRaw,
    keys: extern "C" fn(Ptr, JsRaw) -> JsRaw,
    stringify: extern "C" fn(Ptr, JsRaw) -> JsRaw,
    free: extern "C" fn(Ptr, JsRaw),
    make: extern "C" fn(Ptr, u32, f64, *const u8, usize) -> JsRaw,
    set: extern "C" fn(Ptr, JsRaw, *const u8, usize, JsRaw) -> i32,
    instance: extern "C" fn(Ptr, JsRaw) -> Ptr,
    wrap: extern "C" fn(Ptr, *const u8, usize, Ptr) -> JsRaw,
    fail: extern "C" fn(Ptr, u32, *const u8, usize) -> JsRaw,
    hold: extern "C" fn(Ptr, JsRaw) -> Ptr,
    borrow: extern "C" fn(Ptr) -> *const Call,
    release: extern "C" fn(Ptr),
    dup: extern "C" fn(Ptr, JsRaw) -> JsRaw,
    function: extern "C" fn(Ptr, Ptr, Closure, extern "C" fn(Ptr)) -> JsRaw,
    cleanup: extern "C" fn(Ptr, JsRaw) -> i32,
    enqueue: extern "C" fn(Ptr, JsRaw) -> i32,
    call: extern "C" fn(Ptr, JsRaw, JsRaw, i32, *const JsRaw) -> JsRaw,
    exception: extern "C" fn(Ptr) -> JsRaw,
    is_promise: extern "C" fn(JsRaw) -> i32,
    then: extern "C" fn(Ptr, JsRaw, JsRaw, JsRaw) -> JsRaw,
    background: extern "C" fn(Ptr, Ptr) -> i32,
    main_task: extern "C" fn(Ptr, Ptr, extern "C" fn(Ptr, bool)) -> bool,
    action: extern "C" fn(Ptr, u32, *const u8, usize, *const u8, usize) -> bool,
    request: extern "C" fn(Ptr, u32, *const u8, usize, *const u8, usize, u32, AnswerFn) -> bool,
    environment: extern "C" fn(Ptr, u32, &mut Settings),
}

#[repr(C)]
pub struct Call {
    api: &'static Api,
    ctx: Ptr,
    set: Ptr,
    this: JsRaw,
    args: *const JsRaw,
    argc: usize,
    pub context: *const ModuleContext,
}

impl Call {
    #[cfg(feature = "module-cx")]
    pub fn environment(&self, changes: u32, settings: &mut Settings) {
        (self.api.environment)(self.ctx, changes, settings)
    }

    #[cfg(feature = "module-cx")]
    pub fn request(
        &self,
        kind: u32,
        text: &str,
        extra: &str,
        token: u32,
        answer: AnswerFn,
    ) -> bool {
        (self.api.request)(
            self.set,
            kind,
            text.as_ptr(),
            text.len(),
            extra.as_ptr(),
            extra.len(),
            token,
            answer,
        )
    }

    #[cfg(feature = "module-cx")]
    pub fn action(&self, kind: u32, text: &str, extra: &str) -> bool {
        (self.api.action)(
            self.ctx,
            kind,
            text.as_ptr(),
            text.len(),
            extra.as_ptr(),
            extra.len(),
        )
    }

    #[cfg(feature = "module-cx")]
    pub fn main_task(&self, task: Ptr, finish: extern "C" fn(Ptr, bool)) -> bool {
        (self.api.main_task)(self.ctx, task, finish)
    }

    pub fn background(&self, task: tasks::Task) -> bool {
        let task = Box::into_raw(Box::new(task)).cast();
        if (self.api.background)(self.set, task) >= 0 {
            return true;
        }
        tasks::drop_task(task);
        false
    }

    fn checked(&self, v: JsRaw) -> Result<JsRaw, PropError> {
        if (self.api.kind)(self.ctx, v) == 9 {
            Err(PropError("JS conversion failed".into()))
        } else {
            Ok(v)
        }
    }
    fn make(&self, kind: u32, n: f64, bytes: &[u8]) -> JsRaw {
        (self.api.make)(self.ctx, kind, n, bytes.as_ptr(), bytes.len())
    }
    pub fn fail(&self, err: Thrown) -> JsRaw {
        let kind = match err {
            Thrown::Type(_) => 1,
            Thrown::Range(_) => 2,
            _ => 0,
        };
        let message = err.message();
        (self.api.fail)(self.ctx, kind, message.as_ptr(), message.len())
    }
}

impl JsHost for Call {
    fn system(&self) -> System {
        unsafe { &*self.context }.system.clone()
    }

    fn kind(&self, v: JsRaw) -> JsKind {
        match (self.api.kind)(self.ctx, v) {
            0 => JsKind::Undefined,
            1 => JsKind::Null,
            2 => JsKind::Bool,
            3 => JsKind::Number,
            4 => JsKind::String,
            5 => JsKind::Array,
            6 => JsKind::Function,
            7 => JsKind::Object,
            _ => JsKind::Other,
        }
    }
    fn bool(&self, v: JsRaw) -> Option<bool> {
        (self.kind(v) == JsKind::Bool).then(|| (self.api.number)(self.ctx, v) != 0.)
    }
    fn number(&self, v: JsRaw) -> Option<f64> {
        (self.kind(v) == JsKind::Number).then(|| (self.api.number)(self.ctx, v))
    }
    fn string(&self, v: JsRaw) -> Option<String> {
        if self.kind(v) != JsKind::String {
            return None;
        }
        let mut len = 0;
        let p = (self.api.string)(self.ctx, &mut len, v);
        if p.is_null() {
            return None;
        }
        let result = String::from_utf8_lossy(unsafe { slice::from_raw_parts(p, len) }).into_owned();
        (self.api.free_string)(self.ctx, p);
        Some(result)
    }
    fn bytes(&self, v: JsRaw) -> Option<Vec<u8>> {
        let mut len = 0;
        let p = (self.api.bytes)(self.ctx, &mut len, v);
        if p.is_null() {
            return None;
        }
        Some(unsafe { slice::from_raw_parts(p, len) }.to_vec())
    }
    fn len(&self, v: JsRaw) -> Result<Option<usize>, PropError> {
        match (self.api.len)(self.ctx, v) {
            -1 => Ok(None),
            n @ 0..=1048576 => Ok(Some(n as usize)),
            _ => Err(PropError("invalid or oversized array".into())),
        }
    }
    fn index(&self, v: JsRaw, i: usize) -> Result<JsRaw, PropError> {
        self.checked((self.api.index)(self.ctx, v, i as u32))
    }
    fn field(&self, v: JsRaw, name: &str) -> Result<JsRaw, PropError> {
        self.checked((self.api.field)(self.ctx, v, name.as_ptr(), name.len()))
    }
    fn keys(&self, v: JsRaw) -> Result<Vec<String>, PropError> {
        let a = self.checked((self.api.keys)(self.ctx, v))?;
        let result = (|| {
            let len = self.len(a)?.unwrap_or(0);
            let mut names = Vec::with_capacity(len);
            for i in 0..len {
                let k = self.index(a, i)?;
                let name = self.string(k);
                self.free(k);
                names.push(name.ok_or_else(|| PropError("invalid field name".into()))?);
            }
            Ok(names)
        })();
        self.free(a);
        result
    }
    fn date(&self, v: JsRaw) -> Option<f64> {
        if self.kind(v) != JsKind::Object {
            return None;
        }
        let n = (self.api.number)(self.ctx, v);
        n.is_finite().then_some(n)
    }
    fn to_json(&self, v: JsRaw) -> Result<JsonValue, PropError> {
        let raw = self.checked((self.api.stringify)(self.ctx, v))?;
        let text = self.string(raw);
        self.free(raw);
        serde_json::from_str(&text.unwrap_or_default()).map_err(|e| PropError(e.to_string()))
    }
    fn describe(&self, v: JsRaw) -> String {
        format!("{:?}", self.kind(v))
    }
    fn style(&self, _: JsRaw) -> Result<StylePatch, PropError> {
        Err(PropError("native style argument unsupported".into()))
    }
    fn node(&self, _: JsRaw) -> Option<NodeId> {
        None
    }
    fn node_value(&self, _: NodeId) -> JsRaw {
        self.undefined()
    }
    fn instance(&self, v: JsRaw) -> Option<Rc<dyn ClassInstance>> {
        let p = (self.api.instance)(self.set, v) as *const Rc<dyn ClassInstance>;
        // Only a live wrapper created by this plugin can return a handle.
        unsafe { p.as_ref() }.cloned()
    }
    fn callback(&self, v: JsRaw) -> Option<Rc<dyn CallbackHandle>> {
        if self.kind(v) != JsKind::Function {
            return None;
        }
        self.retain(v)
    }
    fn retain(&self, v: JsRaw) -> Option<Rc<dyn CallbackHandle>> {
        callbacks::hold(self, v)
    }
    fn new_function(&self, f: Box<dyn Fn()>) -> Result<JsRaw, PropError> {
        self.function(move |host| {
            f();
            host.undefined()
        })
    }
    fn on_cleanup(&self, f: Box<dyn FnOnce()>) -> Box<dyn FnOnce()> {
        callbacks::cleanup(self, f)
    }
    fn start_task(&self, start: TaskStart) {
        if !self.background(tasks::Task::new(start)) {
            panic!("could not schedule native background task");
        }
    }
    fn free(&self, v: JsRaw) {
        (self.api.free)(self.ctx, v);
    }
    fn undefined(&self) -> JsRaw {
        self.make(0, 0., &[])
    }
    fn null(&self) -> JsRaw {
        self.make(1, 0., &[])
    }
    fn new_bool(&self, b: bool) -> JsRaw {
        self.make(2, if b { 1. } else { 0. }, &[])
    }
    fn new_number(&self, n: f64) -> JsRaw {
        self.make(3, n, &[])
    }
    fn new_string(&self, s: &str) -> Result<JsRaw, PropError> {
        self.checked(self.make(4, 0., s.as_bytes()))
    }
    fn new_bytes(&self, b: &[u8]) -> Result<JsRaw, PropError> {
        self.checked(self.make(10, 0., b))
    }
    fn new_date(&self, n: f64) -> Result<JsRaw, PropError> {
        self.checked(self.make(11, n, &[]))
    }
    fn new_array(&self, items: Vec<JsRaw>) -> Result<JsRaw, PropError> {
        self.checked((self.api.make)(
            self.ctx,
            5,
            0.,
            items.as_ptr().cast(),
            items.len(),
        ))
    }
    fn new_object(&self) -> Result<JsRaw, PropError> {
        self.checked(self.make(7, 0., &[]))
    }
    fn set_field(&self, obj: JsRaw, key: &str, value: JsRaw) -> Result<(), PropError> {
        if (self.api.set)(self.ctx, obj, key.as_ptr(), key.len(), value) < 0 {
            return Err(PropError("field write failed".into()));
        }
        Ok(())
    }
    fn json(&self, v: &JsonValue) -> Result<JsRaw, PropError> {
        self.checked(self.make(12, 0., v.to_string().as_bytes()))
    }
    fn wrap(&self, instance: Rc<dyn ClassInstance>) -> Result<JsRaw, PropError> {
        let name = instance.def().name;
        let ptr = Box::into_raw(Box::new(instance)).cast();
        self.checked((self.api.wrap)(self.set, name.as_ptr(), name.len(), ptr))
    }
    fn arg(&self, i: usize) -> JsRaw {
        if i < self.argc {
            unsafe { *self.args.add(i) }
        } else {
            self.undefined()
        }
    }
    fn this(&self) -> JsRaw {
        self.this
    }
    fn construct(&self, instance: Rc<dyn ClassInstance>) -> Result<JsRaw, PropError> {
        self.wrap(instance)
    }
}
