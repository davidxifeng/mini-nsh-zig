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
    bias: u32,
    sent: Option<u32>,
}

impl GpuRenderer for Meter {
    fn set_prop(&mut self, name: &str, value: Option<&JsonValue>) {
        if name == "value" {
            self.value = value.and_then(JsonValue::as_u64).unwrap_or(0) as u32;
        } else if name == "bias" && value.is_none() {
            self.bias = 0;
        }
    }

    fn set_animated_number(&mut self, name: &str, value: f64) {
        if name == "value" {
            self.value = value.round() as u32;
        } else if name == "bias" {
            self.bias = value.round() as u32;
        }
    }

    fn render(&mut self, frame: &mut GpuFrame<'_>) {
        let total = self.value.saturating_add(self.bias);
        if self.value != 0 && self.sent != Some(total) {
            self.sent = Some(total);
            frame.emit("ignored", serde_json::json!(null));
            frame.emit(
                "sampleReady",
                serde_json::json!({"value": self.value, "label": "桜"}),
            );
            frame.emit("done", serde_json::json!(total));
        }
    }
}
