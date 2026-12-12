# List scrolling and reactive updates

## Scope

On 2026-12-12, the same Apple M3 ran the ReleaseFast CLI at `9f40209` and `fe8a231` with Zig 0.17.1. The driver alternates process order, drops two warmups per binary and reports the median of ten per-process results. Each scroll run injects 100 vertical offsets, advancing 50 points per step. The CLI times event handling, JS, layout and submission to a discard sink. Display refresh, presentation and interactive frame rate are outside this measurement.

| Workload | Previous median | Current median | Previous p95 | Current p95 |
| --- | ---: | ---: | ---: | ---: |
| 100,000 static rows, 400 visible | 118 µs | 22 µs | 129.5 µs | 25.5 µs |
| Showcase, 10,000 data rows | 60 µs | 60 µs | 90 µs | 87.5 µs |

The static stress case deliberately uses 1 pt rows. Each scroll replaces 50 positions. Across 100 scrolls, cell layouts fell from 5,000 to 2. Both runs added four nodes when the pool first grew and emitted 5,018 mount items. In a separate 6,000 pt row case the viewport stayed within one window and emitted zero items. Showcase still required 93 cell layouts and 186 text measurements across the run. Its median was unchanged.

The shared-signal test registers 1,024 effects on one signal and checks all 21,504 visits, including the initial run. It measures dispatch on 20 writes per process using Trace. Median dispatch fell from 668.5 µs to 44 µs. The result describes a wide dependency graph. An ordinary button with a few subscribers has much less work to remove.

## What changed

- [Window and height index](../src/core/list.zig) follows the pool and sparse row-delta approach in NSH's `crates/nsh-core/src/core/list.rs`. A stationary window needs no reconciliation. On movement, returning rows claim their previous slots before spare slots are assigned to new rows. Fixed rows use arithmetic. Variable rows use a sparse Fenwick tree, with logarithmic offset lookup and updates. Unknown rows contribute their estimated size.
- [Runtime bindings](../src/js/qjs_shim.c) share one computed source and create a per-cell computed accessor on first read. A replacement source can re-read the bound items. Strict equality suppresses subsequent binding updates when the item is unchanged. [ListUpdates](../tests/compat/ListUpdates.tsx) checks three indexed reads for three rows in a 100,000-item source, one binding update after a one-row change and cleanup on disposal.
- [Reactive edges](../src/core/reactive.zig) store reciprocal indices as in NSH's `reactive.rs`. Removing an edge by swapping the last entry into its place repairs one reverse index. Each edge now carries two 32-bit indices on each side.
- [Position tests](../tests/compat/ListPosition.tsx) cover fixed and measured heights, index and end positioning, user scroll, resize and shrink. The upstream `core-list-position` and `core-list-initial-end` scripts add empty, short and oversized rows. The fixtures use absolute vertical offsets. Horizontal lists remain open.

## Prepending and prefetching

The upstream `core-list-anchor` case checks that a plain list at offset zero shows a prepend immediately. A list with top pagination keeps the previous first row in place. For a reader partway through a row, Core carries the row index and the offset inside it through measurement. Array prepends check the previous sequence, which can take linear time. Indexed sources can supply a splice tuple to avoid reading every item.

Interactive Apple backends request one display callback at a time. A jump binds visible rows first. Smaller scrolls may also bind up to two rows ahead. Background filling shares a four-row budget across lists per frame, prioritizing the scroll direction. Explicit initial positions and anchor corrections settle with the full buffer. The trace field `deferred_rows` reports the remaining work. The [paced fixture](../tests/compat/ListPaced.tsx) has three visible rows and six spare rows per side. Its first commit binds three rows and defers six. Jumping to offset 800 binds three and defers twelve. The next simulated frame binds four and leaves eight.

```sh
./zig-out/bin/mini-nsh-zig --headless --trace --tsx tests/compat/ListPaced.tsx --next-frame --scroll-id "feed 800" --next-frame
```

The paired benchmark below keeps immediate overscan for consistent workloads across revisions. It does not exercise display scheduling.

## Follow-up measurements

A second paired ReleaseFast run compared `075c709` with the list changes through `ed950f2` and native tracing disabled. The static pool median and p95 stayed at 22 µs and 25 µs. Showcase went from 58.5 to 58 µs median and 84 to 84.5 µs p95. Both workloads retained their layout, mount item and allocation counts. This run gives no evidence of a meaningful change in steady scroll latency. The simulated frame test above measures distribution of work across frames separately.

## Reproduce

Save a ReleaseFast CLI from the baseline checkout, then run these commands in the current checkout. Without the optional path the script checks the current CLI only. Assertions use work counts and observable output. Timing numbers are informational.

```sh
zig build -Doptimize=ReleaseFast
python3 scripts/tsx/lists.py /path/to/previous/mini-nsh-zig
NSH_ROOT=../native-shell ./scripts/compat.sh
```

The JSON report is written to `.cache/list-scroll.json`. All benchmarks run without an AppKit window.
