//! Adapter from NSH 0.8/0.9's native_module registry to mini-nsh's in-process ABI.
//! The descriptor and its call targets live as long as the loaded library.
use nsh_core::element::*;
use std::{
    ffi::{CString, c_char, c_void},
    panic::{AssertUnwindSafe, catch_unwind},
    rc::Rc,
    sync::{Arc, OnceLock},
};
#[cfg(feature = "gpu")]
mod gpu;
mod host;
#[cfg(feature = "module-cx")]
mod module_cx;
mod tasks;
use host::Call;

type Ptr = *mut c_void;
type Str = *const c_char;
type WakeFn = extern "C" fn(Ptr, u64);
fn name(s: &str) -> Str {
    CString::new(s)
        .expect("NUL in native descriptor")
        .into_raw()
}

#[repr(C)]
struct MemberDesc {
    name: Str,
    kind: u32,
    arity: u32,
    mode: u32,
    target: *const Target,
}

#[repr(C)]
struct Export {
    name: Str,
    kind: u32,
    count: usize,
    members: *const MemberDesc,
}

#[repr(C)]
pub struct Plugin {
    abi: u32,
    specifier: Str,
    declarations: Str,
    count: usize,
    exports: *const Export,
    invoke: unsafe extern "C" fn(&Call, &Target, &mut Ptr) -> JsRaw,
    drop_instance: unsafe extern "C" fn(Ptr),
    poll: Option<extern "C" fn(&Call, Ptr, WakeFn, Ptr, u64, &mut JsRaw) -> i32>,
    drop_task: Option<extern "C" fn(Ptr)>,
    open_context: extern "C" fn(Str) -> Ptr,
    close_context: unsafe extern "C" fn(Ptr),
    trace_instance: unsafe extern "C" fn(Ptr, extern "C" fn(Ptr, Ptr), Ptr),
    read_root: unsafe extern "C" fn(Ptr, bool, *const u8, usize) -> bool,
}

// All descriptor pointers refer to immutable, process-lifetime function
// tables and strings. No VM-specific instance or task is held in the table.
unsafe impl Send for Plugin {}
unsafe impl Sync for Plugin {}

enum Target {
    Call(MemberCall),
    Constant(ConstantValue),
    Dispose,
    #[cfg(feature = "module-cx")]
    Op(fn(&dyn JsHost) -> Result<OpCall, Thrown>, bool),
}

fn member(n: &str, kind: u32, arity: usize, target: Target) -> MemberDesc {
    let mode = match target {
        Target::Call(c) => u32::from(c.is_async()),
        #[cfg(feature = "module-cx")]
        Target::Op(_, promises) => 2 + u32::from(promises),
        _ => 0,
    };
    MemberDesc {
        name: name(n),
        kind,
        arity: arity as u32,
        mode,
        target: Box::into_raw(Box::new(target)),
    }
}

fn export(n: &str, kind: u32, items: Vec<MemberDesc>) -> Export {
    Export {
        name: name(n),
        kind,
        count: items.len(),
        members: items.leak().as_ptr(),
    }
}

fn describe() -> Plugin {
    let registry = app::__nsh_native_module();
    let mut exports = Vec::new();
    for m in registry.module_specs() {
        let mut items = Vec::new();
        for f in &m.functions {
            let target = match f.call {
                FunctionCall::Sync(call) => Target::Call(MemberCall::Sync(call)),
                FunctionCall::Async(call) => Target::Call(MemberCall::Async(call)),
                FunctionCall::Start(call) => Target::Call(MemberCall::Start(call)),
                #[cfg(feature = "module-cx")]
                FunctionCall::Op(make) => Target::Op(make, f.promises()),
                #[cfg(not(feature = "module-cx"))]
                FunctionCall::Op(_) => unreachable!("rebuild with module-cx"),
            };
            items.push(member(
                f.name,
                if f.getter { 5 } else { 1 },
                f.params.len(),
                target,
            ));
        }
        for c in &m.constants {
            items.push(member(c.name, 6, 0, Target::Constant(c.value)));
        }
        exports.push(export(
            m.name,
            if m.default {
                3
            } else if m.flat {
                2
            } else {
                0
            },
            items,
        ));
    }
    for class in registry.class_specs() {
        let mut items = Vec::new();
        for f in class.def.members {
            let kind = match f.kind {
                MemberKind::Constructor => 4,
                MemberKind::Method => 0,
                MemberKind::Getter => 2,
                MemberKind::Setter => 3,
                MemberKind::Static => 1,
            };
            items.push(member(f.name, kind, f.params.len(), Target::Call(f.call)));
        }
        items.push(member("dispose", 0, 0, Target::Dispose));
        exports.push(export(class.name, 1, items));
    }
    Plugin {
        abi: 5,
        specifier: name(registry.specifier().unwrap()),
        declarations: name(&declarations(&registry, &[])),
        count: exports.len(),
        exports: exports.leak().as_ptr(),
        invoke,
        drop_instance,
        poll: Some(tasks::poll),
        drop_task: Some(tasks::drop_task),
        open_context,
        close_context,
        trace_instance: host::callbacks::trace_instance,
        read_root,
    }
}

#[unsafe(no_mangle)]
pub extern "C" fn mini_nsh_requires_module_cx() -> bool {
    catch_unwind(|| {
        app::__nsh_native_module().module_specs().iter().any(|m| {
            m.functions
                .iter()
                .any(|f| matches!(f.call, FunctionCall::Op(_)))
        })
    })
    .unwrap_or(true)
}

#[unsafe(no_mangle)]
pub extern "C" fn mini_nsh_plugin_v5() -> *const Plugin {
    static PLUGIN: OnceLock<Plugin> = OnceLock::new();
    catch_unwind(|| PLUGIN.get_or_init(describe) as *const Plugin).unwrap_or(std::ptr::null())
}

unsafe extern "C" fn drop_instance(ptr: Ptr) {
    let _ = catch_unwind(|| drop(unsafe { Box::from_raw(ptr.cast::<Rc<dyn ClassInstance>>()) }));
}

// NSH modules can use ambient reactive helpers even in an async method.
// Keep the registry static, but never share its runtime across QuickJS VMs.
pub struct ModuleContext {
    runtime: Runtime,
    system: System,
    #[cfg(feature = "module-cx")]
    ops: module_cx::Ops,
}

extern "C" fn open_context(dir: Str) -> Ptr {
    catch_unwind(|| {
        let mut system = System::default();
        system.os = nsh_core::platform::Os::MacOs;
        let access = Arc::make_mut(&mut system.access);
        access.declared.fs = Default::default();
        // Even when there are no host roots the grant must remain present.
        access.granted = Some(access.declared.clone());
        if !dir.is_null() {
            system.data_dir = unsafe { std::ffi::CStr::from_ptr(dir) }
                .to_str()
                .ok()
                .map(Into::into);
        }
        Box::into_raw(Box::new(ModuleContext {
            runtime: Runtime::default(),
            system,
            #[cfg(feature = "module-cx")]
            ops: Default::default(),
        }))
        .cast()
    })
    .unwrap_or(std::ptr::null_mut())
}

// Called only while the VM is constructing this private context, before
// System or its Access has been handed to any native module.
unsafe extern "C" fn read_root(ptr: Ptr, host: bool, bytes: *const u8, len: usize) -> bool {
    let Ok(root) = std::str::from_utf8(unsafe { std::slice::from_raw_parts(bytes, len) }) else {
        return false;
    };
    let context = unsafe { &mut *ptr.cast::<ModuleContext>() };
    let access = Arc::make_mut(&mut context.system.access);
    let caps = if host {
        let Some(grant) = access.granted.as_mut() else {
            return false;
        };
        grant
    } else {
        &mut access.declared
    };
    caps.fs.read.push(root.to_owned());
    true
}

unsafe extern "C" fn close_context(ptr: Ptr) {
    let _ = catch_unwind(|| {
        let context = unsafe { Box::from_raw(ptr.cast::<ModuleContext>()) };
        context.system.locals.close_all();
    });
}

fn guarded(host: &Call, call: impl FnOnce() -> Result<JsRaw, Thrown>) -> JsRaw {
    match catch_unwind(AssertUnwindSafe(|| {
        let _entered = unsafe { &*host.context }.runtime.enter();
        call()
    })) {
        Ok(Ok(v)) => v,
        Ok(Err(e)) => host.fail(e),
        Err(_) => host.fail(Thrown::Error("native call panicked".into())),
    }
}

unsafe extern "C" fn invoke(host: &Call, target: &Target, task: &mut Ptr) -> JsRaw {
    guarded(host, || match target {
        Target::Call(MemberCall::Sync(f)) => host::callbacks::synchronous(|| f(host)),
        Target::Call(MemberCall::Async(f) | MemberCall::Start(f)) => {
            *task = Box::into_raw(Box::new(tasks::Task::new(f(host)?))).cast();
            Ok(host.undefined())
        }
        Target::Constant(value) => Ok(match value {
            ConstantValue::Undefined => host.undefined(),
            ConstantValue::Bool(b) => host.new_bool(*b),
            ConstantValue::Number(n) => host.new_number(*n),
            ConstantValue::String(s) => host.new_string(s)?,
        }),
        Target::Dispose => {
            let instance = host
                .instance(host.this())
                .ok_or_else(|| Thrown::Type("invalid receiver".into()))?;
            instance.dispose().map_err(Thrown::Type)?;
            Ok(host.undefined())
        }
        #[cfg(feature = "module-cx")]
        Target::Op(make, _) => {
            *task = Box::into_raw(Box::new(tasks::Task::Op(Some(make(host)?)))).cast();
            Ok(host.undefined())
        }
    })
}
