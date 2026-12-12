//! Keep the original button index as the action id. AppKit reorders
//! cancel/default buttons for presentation and returns the id unchanged.
use super::*;
use nsh_core::{
    AlertDialogRequest, DialogButtonStyle, EventKind, EventPayload, PayloadValue, ROOT_ID,
};
use serde_json::{Value, json};

pub fn show(host: &Call, request: AlertDialogRequest) -> bool {
    let actions: Vec<_> = request
        .buttons
        .iter()
        .enumerate()
        .map(|(i, b)| {
            let role = match b.style {
                DialogButtonStyle::Default => "default",
                DialogButtonStyle::Cancel => "cancel",
                DialogButtonStyle::Destructive => "destructive",
            };
            json!({"id":i.to_string(), "label":b.text, "role":role})
        })
        .collect();
    let mut options = json!({"sheet":request.sheet, "actions":actions});
    if let Some(text) = request.title {
        options["title"] = text.into();
    }
    if let Some(text) = request.message {
        options["description"] = text.into();
    }
    if !request.sheet
        && let Some(input) = request.input
    {
        let mut field = json!({"defaultValue":input.text, "required":input.required,
                               "selectTextOnFocus":input.select_all});
        if let Some(text) = input.placeholder {
            field["placeholder"] = text.into();
        }
        options["input"] = field;
    }
    host.request(5, &options.to_string(), "", request.id, answer)
}

pub fn close(host: &Call, id: u32) -> bool {
    host.request(6, "", "", id, answer)
}

extern "C" fn answer(
    context: *const ModuleContext,
    id: u32,
    status: i32,
    data: *const u8,
    len: usize,
) {
    let _ = catch_unwind(AssertUnwindSafe(|| {
        let result = if status > 0 && len > 0 {
            let bytes = unsafe { std::slice::from_raw_parts(data, len) };
            serde_json::from_slice(bytes).unwrap_or(Value::Null)
        } else {
            Value::Null
        };
        let index = result["action"]
            .as_str()
            .and_then(|s| s.parse::<i32>().ok())
            .unwrap_or(-1);
        let text = result["value"].as_str();
        let context = unsafe { &*context };
        if let Some(core) = context.ops.engine.borrow_mut().as_mut() {
            deliver(core, id, index, text);
        }
    }));
}

pub fn deliver(core: &mut Core<ApproxTextEngine>, id: u32, index: i32, text: Option<&str>) {
    let mut fields = vec![
        ("id", PayloadValue::Number(id.into())),
        ("index", PayloadValue::Number(index.into())),
    ];
    if let Some(text) = text {
        fields.push(("value", PayloadValue::Str(text.into())));
    }
    core.component_event(ROOT_ID, EventKind::Dialog, &EventPayload::Map(fields));
}
