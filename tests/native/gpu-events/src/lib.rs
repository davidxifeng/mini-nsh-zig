//! Exercise render-thread event routing through a real NSH renderer.
use nsh_core::{JsonValue, prelude::*};
use nsh_gpu::{GpuFrame, GpuRegistry, GpuRenderer};

#[native_module("gpu-probe")]
fn native(registry: &mut Registry) {
    registry
        .module::<ProbeInfo>()
        .gpu_renderer("probe/meter", Meter::default);
}

#[module]
pub struct ProbeInfo;

#[module]
impl ProbeInfo {
    pub fn version() -> u32 {
        1
    }
}

#[derive(Default)]
struct Meter {
    value: u32,
    sent: Option<u32>,
}

impl GpuRenderer for Meter {
    fn set_prop(&mut self, name: &str, value: Option<&JsonValue>) {
        if name == "value" {
            self.value = value.and_then(JsonValue::as_u64).unwrap_or(0) as u32;
        }
    }

    fn render(&mut self, frame: &mut GpuFrame<'_>) {
        if self.value != 0 && self.sent != Some(self.value) {
            self.sent = Some(self.value);
            frame.emit("ignored", serde_json::json!(null));
            frame.emit(
                "sampleReady",
                serde_json::json!({"value": self.value, "label": "桜"}),
            );
            frame.emit("done", serde_json::json!(self.value));
        }
    }
}
