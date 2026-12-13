//! Keep renderer factories, the app's handle registry and wgpu in one image.
//! No Rust object, allocator or trait crosses the optional gpu.h ABI.
use super::{Ptr, Registry};
use nsh_core::{
    Color,
    animation::{AnimatedPropValue, AnimationValue},
    geometry::{Percentage, Points, Size},
    shader::{Shader, ShaderInput, ShaderLayer, ShaderRole, UniformValue},
};
use nsh_engine::{
    gpu::GpuViews,
    shader::{Frame, PixelFormat, Renderer, ShaderView},
};
use serde_json::{Map, Value};
use std::{
    collections::HashMap,
    ptr::null,
    sync::{Arc, OnceLock, Weak, mpsc},
    time::{Duration, Instant},
};

type Ready = extern "C" fn(Ptr, bool);
type Event = extern "C" fn(Ptr, u32, *const u8, usize);
type Present = extern "C" fn(Ptr, u32, *const (), *const u8, u32, u32, u32);
#[repr(C)]
pub struct Api {
    open: extern "C" fn(bool) -> *mut Surface,
    close: unsafe extern "C" fn(*mut Surface),
    set: unsafe extern "C" fn(&mut Surface, u32, u8, *const u8, usize) -> bool,
    resize: extern "C" fn(&mut Surface, u32, f32, f32, f32, bool),
    tick: extern "C" fn(&mut Surface, Ptr, Present, Event) -> bool,
    remove: extern "C" fn(&mut Surface, u32),
    on_ready: extern "C" fn(&mut Surface, Ptr, Ready),
}

#[unsafe(no_mangle)]
pub extern "C" fn mini_nsh_gpu_v4() -> &'static Api {
    &Api {
        open,
        close,
        set,
        resize,
        tick,
        remove,
        on_ready,
    }
}

// The render thread may still hold its cloned callback after close.
// Only the last owner releases the host token. Never borrow the surface.
struct Notification {
    token: usize,
    ready: Ready,
}

impl Notification {
    fn notify(&self) {
        (self.ready)(self.token as Ptr, false);
    }
}

impl Drop for Notification {
    fn drop(&mut self) {
        (self.ready)(self.token as Ptr, true);
    }
}

extern "C" fn on_ready(s: &mut Surface, token: Ptr, ready: Ready) {
    let callback = Notification {
        token: token as usize,
        ready,
    };
    s.views.on_ready(move || callback.notify());
}

type Props = Map<String, Value>;
struct RendererProps {
    renderer: u32,
    values: Props,
    slots: Vec<(String, Option<f32>)>,
}

impl RendererProps {
    fn configure(&mut self, views: &mut GpuViews, values: Props, names: Vec<String>) {
        // Keep the two sets disjoint. A static value replacing a live
        // binding must be written even if it matches the original value.
        let mut diff = Vec::new();
        for (name, value) in &values {
            if self.values.get(name) != Some(value) {
                diff.push((Arc::from(name.as_str()), Some(value.clone())));
            }
        }
        for name in self
            .values
            .keys()
            .chain(self.slots.iter().map(|(key, _)| key))
        {
            if !values.contains_key(name) && !names.contains(name) {
                diff.push((Arc::from(name.as_str()), None));
            }
        }
        views.set_props(self.renderer, &diff);
        self.values = values;
        self.slots = names.into_iter().map(|key| (key, None)).collect();
    }

    fn sample(&mut self, views: &mut GpuViews, data: &[u8]) -> bool {
        if data.len() != self.slots.len() * 4 {
            return false;
        }
        // Only invalidate a readback layer when the worker owes it a frame.
        let mut changed = false;
        for ((name, previous), word) in self.slots.iter_mut().zip(data.chunks_exact(4)) {
            let value = f32::from_ne_bytes(word.try_into().unwrap());
            if *previous != Some(value) {
                views.set_animated(self.renderer, name, AnimatedPropValue::Number(value.into()));
                *previous = Some(value);
                changed = true;
            }
        }
        changed
    }
}

type Program = OnceLock<Option<Shader>>;
type Job = (String, Weak<Program>);

struct Surface {
    registry: Registry,
    readback: bool,
    views: GpuViews,
    // A new VM can reuse a Zig node id while the old render thread still
    // has messages in flight. Renderer ids are unique across those mounts.
    props: HashMap<u32, RendererProps>,
    nodes: HashMap<u32, u32>,
    next_renderer: u32,
    shaders: HashMap<u32, Fill>,
    device: Arc<OnceLock<Option<Renderer>>>,
    compiler: Option<mpsc::Sender<Job>>,
}

#[derive(Default)]
struct Fill {
    view: ShaderView,
    size: Option<(Size<Points>, f32)>,
    revision: u64,
    program: Arc<Program>,
    props: Props,
    hidden: bool,
    dirty: bool,
    samples: Vec<f32>,
    samples_dirty: bool,
    start: Option<(Duration, bool)>,
    running: bool,
    transition: bool,
    // Slot order follows the WGSL layout, not JS property order.
    nodes: Vec<u32>,
}

extern "C" fn open(readback: bool) -> *mut Surface {
    Box::into_raw(Box::new(Surface {
        registry: app::__nsh_native_module(),
        readback,
        views: GpuViews::new(PixelFormat::Rgba),
        props: HashMap::new(),
        nodes: HashMap::new(),
        next_renderer: 0,
        shaders: HashMap::new(),
        device: Arc::default(),
        compiler: None,
    }))
}

unsafe extern "C" fn close(ptr: *mut Surface) {
    unsafe { drop(Box::from_raw(ptr)) }
}

fn uniform(value: &Value) -> Option<UniformValue> {
    match value {
        Value::Number(n) => Some(UniformValue::Number(n.as_f64()? as f32)),
        Value::String(s) => Color::parse(s).map(UniformValue::Color),
        Value::Array(a) => a
            .iter()
            .map(uniform)
            .collect::<Option<_>>()
            .map(UniformValue::List),
        _ => None,
    }
}

impl Fill {
    fn render_scale(&self) -> f32 {
        self.props
            .get("renderScale")
            .and_then(Value::as_f64)
            .map_or(1., |v| (v as f32).clamp(f32::MIN_POSITIVE, 1.))
    }

    fn sync_size(&mut self) {
        let Some((size, scale)) = self.size else {
            return;
        };
        // NSH 0.8 takes only the effective device scale. Newer layers
        // own the fraction and also clamp each dimension to a pixel.
        #[cfg(not(feature = "shader-events"))]
        let scale = {
            let fraction = self.render_scale();
            let small = size.width.0.min(size.height.0);
            if fraction < 1. && small > 0. && scale > 0. {
                (scale * fraction).max(1. / small).min(scale)
            } else {
                scale
            }
        };
        self.view.set_size(size, scale);
    }

    fn bind(&mut self, shader: Shader) {
        let animated = self.props.get("animated").and_then(Value::as_object);
        let values: Vec<_> = self
            .props
            .get("uniforms")
            .and_then(Value::as_object)
            .into_iter()
            .flatten()
            .filter_map(|(k, v)| {
                let Some(index) = animated.and_then(|map| map.get(k)).and_then(Value::as_u64)
                else {
                    return Some((Arc::from(k.as_str()), uniform(v)?));
                };
                let node = u32::try_from(index).ok()?.checked_add(1)?;
                Some((Arc::from(k.as_str()), UniformValue::Animated(node)))
            })
            .collect();
        let paused = self
            .props
            .get("paused")
            .and_then(Value::as_bool)
            .unwrap_or(false);
        let mut warnings = Vec::new();
        let role = match self.props.get("role").and_then(Value::as_u64) {
            Some(1) => ShaderRole::Effect,
            Some(2) => ShaderRole::Transition,
            Some(3) => ShaderRole::Screen,
            Some(4) => ShaderRole::ScreenTransition,
            _ => ShaderRole::Fill,
        };
        self.transition = matches!(role, ShaderRole::Transition | ShaderRole::ScreenTransition);
        let num = |k: &str| {
            self.props
                .get(k)
                .and_then(Value::as_f64)
                .unwrap_or_default() as f32
        };
        let animated_progress = self
            .props
            .get("progressSlot")
            .and_then(Value::as_u64)
            .and_then(|v| u32::try_from(v).ok()?.checked_add(1));
        let layer = ShaderLayer::new(shader, &values, &mut warnings)
            .with_paused(paused)
            .with_role(role)
            .with_overflow(Points(num("overflow")))
            .with_progress(Percentage(num("progress")), animated_progress);
        for msg in warnings {
            eprintln!("[shader] {msg}");
        }
        #[cfg(feature = "shader-events")]
        let layer = {
            let mut layer = layer.with_render_scale(self.render_scale());
            layer.source_revision = self.revision;
            layer
        };
        self.nodes.clone_from(&layer.nodes);
        self.samples_dirty = true;
        self.view.set_layer(Some(Arc::new(layer)));
        self.dirty = false;
    }
}

impl Surface {
    fn compile(&mut self, id: u32, source: &str) -> bool {
        // One serial queue per surface. Superseded or deleted jobs expire
        // without touching the replacement view, even across ID reuse.
        if self.compiler.is_none() {
            let device = self.device.clone();
            Renderer::open(PixelFormat::Rgba, move |r| {
                let _ = device.set(r);
            });
            let (tx, rx) = mpsc::channel::<Job>();
            if std::thread::Builder::new()
                .name("mini-wgsl".into())
                .spawn(move || {
                    for (source, dest) in rx {
                        if let Some(dest) = dest.upgrade() {
                            let program = Shader::compile(&source)
                                .map_err(|err| {
                                    eprintln!(
                                        "[shader] {}:{} {}",
                                        err.line, err.column, err.message
                                    )
                                })
                                .ok();
                            let _ = dest.set(program);
                        }
                    }
                })
                .is_err()
            {
                return false;
            }
            self.compiler = Some(tx);
        }
        let fill = self.shaders.entry(id).or_default();
        if fill.revision != 0 {
            // A readback submitted before replacement must not count as
            // the first frame of the next source. Retire its queue without
            // tearing down the device, the worker or other mounted views.
            fill.running = false;
            fill.start = None;
            fill.view = ShaderView::default();
            fill.sync_size();
        }
        fill.revision += 1;
        fill.program = Arc::default();
        fill.dirty = true;
        fill.view.show_on_surfaces(!self.readback);
        self.compiler
            .as_ref()
            .unwrap()
            .send((source.to_owned(), Arc::downgrade(&fill.program)))
            .is_ok()
    }
}

unsafe extern "C" fn set(s: &mut Surface, id: u32, kind: u8, bytes: *const u8, len: usize) -> bool {
    let data = unsafe { std::slice::from_raw_parts(bytes, len) };
    if (7..=10).contains(&kind) {
        let Some(fill) = s.shaders.get_mut(&id) else {
            return false;
        };
        let Some(device) = s.device.get() else {
            return false;
        };
        let Some(device) = device else { return true };
        if kind == 10 {
            let Ok(bytes) = data.try_into() else {
                return false;
            };
            let ms = f32::from_ne_bytes(bytes);
            let Ok(duration) = Duration::try_from_secs_f32(ms.abs() / 1000.) else {
                return false;
            };
            fill.start = Some((duration, ms < 0.));
            return true;
        }
        if data.is_empty() {
            if kind == 7 {
                return true;
            }
            let input = if kind == 8 {
                ShaderInput::From
            } else {
                ShaderInput::To
            };
            return fill.running && fill.view.set_input_from_frame(device, input);
        }
        if data.len() < 12 {
            return false;
        }
        let word = |i: usize| u32::from_ne_bytes(data[i..i + 4].try_into().unwrap());
        let picture = (&data[12..], word(0), word(4), word(8));
        let input = match kind {
            8 => ShaderInput::From,
            9 => ShaderInput::To,
            _ => ShaderInput::Content,
        };
        fill.view.set_input(device, input, Some(picture));
        return true;
    }
    if kind == 3 {
        if let Some(props) = s.props.get_mut(&id) {
            return props.sample(&mut s.views, data);
        }
        let Some(fill) = s.shaders.get_mut(&id) else {
            return false;
        };
        if len != fill.samples.len() * 4 {
            return false;
        }
        for (out, word) in fill.samples.iter_mut().zip(data.chunks_exact(4)) {
            *out = f32::from_ne_bytes(word.try_into().unwrap());
        }
        fill.samples_dirty = true;
        return true;
    }
    let Ok(text) = std::str::from_utf8(data) else {
        return false;
    };
    match kind {
        0 => {
            let Some(src) = s.registry.registered_gpu_renderer(text).cloned() else {
                return false;
            };
            let Some(renderer) = s.next_renderer.checked_add(1) else {
                return false;
            };
            s.next_renderer = renderer;
            remove(s, id);
            s.views.set(renderer, Some(src));
            s.views.show_on_surfaces(renderer, !s.readback);
            s.nodes.insert(renderer, id);
            s.props.insert(
                id,
                RendererProps {
                    renderer,
                    values: Props::new(),
                    slots: Vec::new(),
                },
            );
        }
        1 => return s.compile(id, text),
        2 => {
            let Ok(props) = serde_json::from_str::<Props>(text) else {
                return false;
            };
            if let Some(fill) = s.shaders.get_mut(&id) {
                let count = props
                    .get("animated")
                    .and_then(Value::as_object)
                    .map_or(0, Map::len);
                let count =
                    count + usize::from(props.get("progressSlot").is_some_and(Value::is_number));
                fill.samples.resize(count, 0.);
                fill.props = props;
                #[cfg(not(feature = "shader-events"))]
                fill.sync_size();
                fill.dirty = true;
            } else if let Some(state) = s.props.get_mut(&id) {
                state.configure(&mut s.views, props, Vec::new());
            } else {
                return false;
            }
        }
        4 => {
            let Some(state) = s.props.get_mut(&id) else {
                return false;
            };
            let Ok((values, names)) = serde_json::from_str::<(Props, Vec<String>)>(text) else {
                return false;
            };
            state.configure(&mut s.views, values, names);
        }
        _ => return false,
    }
    true
}

extern "C" fn resize(s: &mut Surface, id: u32, w: f32, h: f32, scale: f32, hidden: bool) {
    let size = Size {
        width: Points(w),
        height: Points(h),
    };
    if let Some(fill) = s.shaders.get_mut(&id) {
        fill.hidden = hidden;
        fill.size = Some((size, scale));
        fill.sync_size();
    } else if let Some(&RendererProps { renderer, .. }) = s.props.get(&id) {
        s.views.set_size(renderer, size, scale);
        s.views.set_hidden(renderer, hidden);
    }
}

extern "C" fn tick(s: &mut Surface, ctx: Ptr, present: Present, emit: Event) -> bool {
    let pixels = |id, f: &Frame| {
        present(
            ctx,
            id,
            null(),
            if f.pixels.is_empty() {
                null()
            } else {
                f.pixels.as_ptr()
            },
            f.width,
            f.height,
            f.stride,
        );
    };
    let mut changed = Vec::new();
    s.views.tick(|id| changed.push(id));
    for renderer in changed {
        let Some(&id) = s.nodes.get(&renderer) else {
            continue;
        };
        if s.views
            .with_surface(renderer, |io| {
                present(ctx, id, std::ptr::from_ref(io).cast(), null(), 0, 0, 0)
            })
            .is_none()
        {
            s.views.with_frame(renderer, |f| pixels(id, f));
        }
    }
    for (renderer, name, data) in s.views.take_events() {
        if let Some(&id) = s.nodes.get(&renderer)
            && let Ok(bytes) = serde_json::to_vec(&(name.as_ref(), data))
        {
            emit(ctx, id, bytes.as_ptr(), bytes.len());
        }
    }
    let mut more = s.views.wants_frame();
    let now = Instant::now();
    for (&id, fill) in &mut s.shaders {
        if fill.hidden {
            continue;
        }
        let (Some(program), Some(device)) = (fill.program.get(), s.device.get()) else {
            more = true;
            continue;
        };
        let (Some(shader), Some(device)) = (program, device) else {
            if fill.dirty {
                present(ctx, id, null(), null(), 0, 0, 0);
                fill.dirty = false;
            }
            continue;
        };
        // Source or props changes already clear the host image in set().
        // Samples only need a clear when a slot actually schedules a draw.
        let sampled = !fill.dirty && fill.samples_dirty;
        if fill.dirty {
            fill.bind(shader.clone());
        }
        if fill.samples_dirty {
            for (slot, node) in fill.nodes.iter().copied().enumerate() {
                if let Some(value) = fill.samples.get(node.wrapping_sub(1) as usize) {
                    fill.view
                        .set_slot(slot as u16, AnimationValue::Number(*value));
                }
            }
            fill.samples_dirty = false;
        }
        if fill.transition {
            if let Some((duration, reverse)) = fill.start.take() {
                if reverse {
                    fill.view.start_transition_backwards(duration, now);
                } else {
                    fill.view.start_transition(duration, now);
                }
                fill.running = true;
            }
            if !fill.running {
                continue;
            }
            if !fill.view.transitioning(now) {
                fill.running = false;
                fill.view.set_input(device, ShaderInput::To, None);
                present(ctx, id, null(), null(), 0, 0, 0);
                continue;
            }
        }
        if !fill.view.wants_frame() {
            continue;
        }
        #[cfg(feature = "shader-events")]
        let produced = fill.view.render_with_refusal(device, now, &mut |revision| {
            if revision == fill.revision {
                emit(ctx, id, null(), 0);
            }
        });
        #[cfg(not(feature = "shader-events"))]
        let produced = fill.view.render(device, now);
        let pending = fill.view.wants_frame();
        // render() may collect the previous readback while submitting the
        // changed uniforms. Paused layers have a finite queue. In tests
        // invalidate their old image and only expose the final result.
        // A no-op slot write above leaves the existing image intact.
        if s.readback && pending && !fill.view.animates() {
            if sampled {
                present(ctx, id, null(), null(), 0, 0, 0);
            }
        } else if produced {
            if let Some(io) = fill.view.surface() {
                present(ctx, id, std::ptr::from_ref(io).cast(), null(), 0, 0, 0);
            } else {
                pixels(id, fill.view.frame());
            }
        }
        more |= pending;
    }
    more
}

extern "C" fn remove(s: &mut Surface, id: u32) {
    if let Some(RendererProps { renderer, .. }) = s.props.remove(&id) {
        s.nodes.remove(&renderer);
        s.views.remove(renderer);
    }
    s.shaders.remove(&id);
}
