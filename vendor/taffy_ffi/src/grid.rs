//! Synchronous projection of core/grid.zig. Taffy owns every name and
//! vector after set_style returns. Repeat counts are never expanded here.
use taffy::{
    GridAutoFlow, GridPlacement, GridTemplateComponent as Component, GridTemplateRepetition, Line,
    MaxTrackSizingFunction as Max, MinTrackSizingFunction as Min, RepetitionCount, Style,
    TrackSizingFunction as Size, style_helpers::TaffyGridLine,
};

#[repr(C)]
struct Text {
    ptr: *const u8,
    len: usize,
}

impl Text {
    fn as_str(&self) -> &str {
        if self.len == 0 {
            return "";
        }
        // Borrowed slices point into the live declaration for this call.
        std::str::from_utf8(unsafe { std::slice::from_raw_parts(self.ptr, self.len) }).unwrap_or("")
    }
}

#[repr(C)]
struct Length {
    unit: u8,
    value: f32,
}

#[repr(C)]
struct Token {
    min: Length,
    max: Length,
    names: Text,
    children: u16,
    count: u16,
}

impl Token {
    fn track(&self) -> Size {
        let a = self.min.value;
        let b = self.max.value;
        Size {
            min: match self.min.unit {
                1 => Min::length(a),
                2 => Min::percent(a),
                3 => Min::min_content(),
                4 => Min::max_content(),
                _ => Min::auto(),
            },
            max: match self.max.unit {
                1 => Max::length(b),
                2 => Max::percent(b),
                3 => Max::min_content(),
                4 => Max::max_content(),
                5 => Max::fr(b),
                6 => Max::fit_content_px(b),
                7 => Max::fit_content_percent(b),
                _ => Max::auto(),
            },
        }
    }
}

#[repr(C)]
struct Tracks {
    ptr: *const Token,
    len: usize,
}

impl Tracks {
    fn tokens(&self) -> &[Token] {
        if self.len == 0 {
            return &[];
        }
        unsafe { std::slice::from_raw_parts(self.ptr, self.len) }
    }
}

#[repr(C)]
struct Placement {
    name: Text,
    index: i16,
    span: u8,
}

impl Placement {
    fn placement(&self) -> GridPlacement {
        match (self.name.as_str(), self.span) {
            ("", 0) if self.index == 0 => GridPlacement::Auto,
            ("", 0) => GridPlacement::from_line_index(self.index),
            ("", _) => GridPlacement::Span(self.index as u16),
            (name, 0) => GridPlacement::NamedLine(name.to_owned(), self.index),
            (name, _) => GridPlacement::NamedSpan(name.to_owned(), self.index as u16),
        }
    }
}

#[repr(C)]
pub struct Layout {
    tracks: [Tracks; 4],
    lines: [Placement; 4],
    flow: u8,
}

// Name sets are either absent or have one entry for each edge, including
// both outside edges. Consecutive bracket groups share their line.
fn names(out: &mut Vec<Vec<String>>, index: usize, text: &Text) {
    out.resize_with(index + 1, Vec::new);
    out[index].extend(text.as_str().split_ascii_whitespace().map(str::to_owned));
}

fn template(tokens: &[Token]) -> (Vec<Component<String>>, Vec<Vec<String>>) {
    let mut list = Vec::new();
    let mut edges = Vec::new();
    let mut i = 0;
    while i < tokens.len() {
        let t = &tokens[i];
        i += 1;
        if t.names.len > 0 {
            names(&mut edges, list.len(), &t.names);
        } else if t.children == 0 {
            list.push(Component::Single(t.track()));
        } else {
            let count = match t.count {
                0 => RepetitionCount::AutoFill,
                u16::MAX => RepetitionCount::AutoFit,
                n => RepetitionCount::Count(n),
            };
            let mut tracks = Vec::new();
            let mut line_names = Vec::new();
            for child in &tokens[i..i + t.children as usize] {
                if child.names.len > 0 {
                    names(&mut line_names, tracks.len(), &child.names);
                } else {
                    tracks.push(child.track());
                }
            }
            if !line_names.is_empty() {
                // Taffy's resolver visits repetition names from the outer
                // line iterator, including templates with no outer names.
                edges.resize_with(list.len() + 1, Vec::new);
                line_names.resize_with(tracks.len() + 1, Vec::new);
            }
            i += t.children as usize;
            list.push(Component::Repeat(GridTemplateRepetition {
                count,
                tracks,
                line_names,
            }));
        }
    }
    if !edges.is_empty() {
        edges.resize_with(list.len() + 1, Vec::new);
    }
    (list, edges)
}

impl Layout {
    pub fn apply(&self, style: &mut Style) {
        (
            style.grid_template_columns,
            style.grid_template_column_names,
        ) = template(self.tracks[0].tokens());
        (style.grid_template_rows, style.grid_template_row_names) =
            template(self.tracks[1].tokens());
        style.grid_auto_columns = self.tracks[2].tokens().iter().map(Token::track).collect();
        style.grid_auto_rows = self.tracks[3].tokens().iter().map(Token::track).collect();
        style.grid_auto_flow = match self.flow {
            1 => GridAutoFlow::Column,
            2 => GridAutoFlow::RowDense,
            3 => GridAutoFlow::ColumnDense,
            _ => GridAutoFlow::Row,
        };
        let axis = |i: usize| Line {
            start: self.lines[i].placement(),
            end: self.lines[i + 1].placement(),
        };
        style.grid_column = axis(0);
        style.grid_row = axis(2);
    }
}
