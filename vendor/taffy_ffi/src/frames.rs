//! Snap live nodes in logical order. Taffy 0.16 keeps a second list
//! for rounding out-of-flow children. A containing block that becomes
//! a leaf can still refer to a child that has already been removed.
use super::{NodeId, Position, TaffyLayout, TaffyTreeHandle};
use std::cell::Cell;
use taffy::tree::TraversePartialTree;

#[derive(Default)]
pub(super) struct Context {
    pub measure: Option<u64>,
    pub frame: Cell<TaffyLayout>,
    at: Cell<[f32; 2]>,
    invalidated: u64,
}

impl Context {
    pub fn new(measure: Option<u64>) -> Self {
        Self {
            measure,
            ..Self::default()
        }
    }
}

#[derive(Clone, Copy, Default)]
struct Origin {
    at: [f32; 2],
    lead: [f64; 2],
}

// Quantize sums of logical offsets before half-pixel ties. Use the
// difference in pixels for the size so moving a box by a whole pixel
// does not change its floating point width.
fn snapped(v: f32, ratio: f64) -> f64 {
    (f64::from(v) * ratio * 64.).round() / 64.
}

fn edges(start: f32, length: f32, ratio: f64) -> (f64, f64) {
    let a = snapped(start, ratio);
    let b = snapped(start + length, ratio);
    let left = (a + 0.5).floor();
    let right = (b + 0.5).floor();
    if right != left || b <= a {
        (left, right)
    } else if a + b < 2. * left {
        (left - 1., left)
    } else {
        (left, left + 1.)
    }
}

impl TaffyTreeHandle {
    // Taffy's mark_dirty stops at an empty cache. Absolute and hidden
    // nodes may have empty caches even while their parents are cached.
    // Walk past those nodes, once per changed path per layout pass.
    pub fn invalidate_ancestors(&mut self, mut node: NodeId) {
        while let Some(parent) = self.tree.parent(node) {
            let context = self.tree.get_node_context_mut(parent).unwrap();
            if context.invalidated == self.pass {
                break;
            }
            context.invalidated = self.pass;
            if !self.tree.dirty(parent).unwrap() {
                let _ = self.tree.mark_dirty(parent);
            }
            node = parent;
        }
    }

    pub fn snap(&mut self, root: NodeId, ratio: f32) {
        self.pass = self.pass.wrapping_add(1);
        self.ratio = ratio;
        self.visit(root, Origin::default(), Origin::default());
    }

    fn visit(&self, node: NodeId, parent: Origin, containing: Origin) {
        let l = self.tree.unrounded_layout(node);
        let position = self.tree.style(node).unwrap().position;
        let base = match position {
            Position::Absolute => containing,
            Position::Fixed => Origin::default(),
            _ => parent,
        };
        let ratio = f64::from(self.ratio);
        let at = [base.at[0] + l.location.x, base.at[1] + l.location.y];
        let (x, r) = edges(at[0], l.size.width, ratio);
        let (y, b) = edges(at[1], l.size.height, ratio);
        let ctx = self.tree.get_node_context(node).unwrap();
        ctx.at.set(at);
        ctx.frame.set(TaffyLayout {
            x: ((x - base.lead[0]) / ratio) as f32,
            y: ((y - base.lead[1]) / ratio) as f32,
            width: ((r - x) / ratio) as f32,
            height: ((b - y) / ratio) as f32,
        });
        let here = Origin { at, lead: [x, y] };
        let containing = if position == Position::Static {
            containing
        } else {
            here
        };
        for child in self.tree.child_ids(node) {
            self.visit(child, here, containing);
        }
    }

    pub fn padding(&self, node: NodeId) -> [f32; 4] {
        let l = self.tree.unrounded_layout(node);
        let [x, y] = self.tree.get_node_context(node).unwrap().at.get();
        let ratio = f64::from(self.ratio);
        let pixel = |v| (snapped(v, ratio) + 0.5).floor();
        let span = |a, b| ((pixel(b) - pixel(a)) / ratio) as f32;
        let left = x + l.border.left;
        let top = y + l.border.top;
        let right = x + l.size.width - l.border.right;
        let bottom = y + l.size.height - l.border.bottom;
        [
            span(top, top + l.padding.top),
            span(right - l.padding.right, right),
            span(bottom - l.padding.bottom, bottom),
            span(left, left + l.padding.left),
        ]
    }
}
