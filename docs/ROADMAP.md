# mini-nsh-zig Roadmap

`mini-nsh-zig` is a teaching-oriented, minimal implementation of the **Native Shell (NSH)** architecture in **Zig 0.17.1**, backed by **Taffy 0.16.1**, **Apple CoreText**, and **macOS AppKit**.

## Architecture Principles

1. **Zero VDOM / Run-Once Components**: UI runs on a fine-grained reactive graph (`Signal`, `Effect`, `OwnerId` in `src/core/reactive.zig`). State changes only re-run the specific bindings that read them.
2. **Thread Separation**: The Engine thread owns reactive execution, layout (`Taffy`), and text shaping (`CoreText` `CTFrameRef`); the main thread only applies incremental `MountBatch` items and never waits for app logic or JS.
3. **Headless Base Layer**: `src/base/` provides behavior and controlled state (`Button`, `Switch`) with zero hardcoded visual styling.
4. **Zero-JSON Script Bridge**: Scripts talk to `Core` via typed C-ABI structs and direct `Op` pushes, never via JSON serialization.

---

## Phased Plan

### Phase 1 & Phase 2: QuickJS-NG + Native State Styles + Pure-Zig TSX Compiler (Implemented)
- **True Engine-Thread Isolation**: `QuickJsRuntime` is created, evaluated, dispatched, and destroyed strictly inside the Engine thread (`Engine.startThreadWithScript`), with burst `.resize` coalescing and pre-mounted main-thread sync decisions (`disabled`, `maxLength`).
- **Native State Styles**: `hoverStyle`, `activeStyle`, `focusStyle`, and `disabledStyle` resolve natively in `Core` (`base < hover < focus < active < disabled`) with zero JS round-trips and zero Taffy relayout (`layout_ran == false`).
- **QuickJS-NG + `nsh:rt`**: Native ES modules `"nsh"` and `"nsh:rt"` (`element`, `insert`, `prop`, `bindProp`, `setText`, `bindText`, `cond` with `OwnerId` disposal, `component`, `mount`) backed directly by Zig `reactive.Graph` and `Core.pushOp` with zero JSON.
- **Pure-Zig TSX Compiler (`src/tsx/compiler.zig`)**: Strips TS types (`interface`, `type`, parameter/return types, generic call args) and lowers JSX into fine-grained `nsh:rt` bindings (`--tsx <path>`, `--dump-js`), plus `types/nsh.d.ts` for IDE autocomplete.

### Phase 2.5: Bytecode & HMR (Implemented)
- **QuickJS Bytecode (`NSHB`)**: `--compile <entry.tsx|js> -o <out.nshbc>` serializes compiled bytecode via `JS_WriteObject` and `--bytecode <path>` loads via `JS_ReadObject` without runtime TSX compilation.
- **Dev Watch / Hot Reload (`--watch`)**: Polls source file mtime on the Engine thread and hot-reloads the reactive tree without restarting the AppKit window.

### Phase 3A: Tailwind Utility Parser in Zig (Implemented)
- **Native `src/core/tailwind.zig`**: Parses Tailwind-subset `class="..."` utilities (`flex-1`, `flex-row`, `items-*`, `justify-*`, `p-*`/`px-*`/`py-*`, `gap-*`, `rounded-*`, `bg-*`, `border-*`, `text-*`, `font-*`, arbitrary `[#RRGGBB]`) and state prefixes (`hover:`, `active:`, `focus:`, `disabled:`) directly into `ops.Style` + `StateStyle` in Zig Core.

### Phase 3B: Native `<Scroll>` & Keyed `<Each>` Lists (Implemented)
- **Native `<Scroll>` (`NSScrollView`)**: `Tag.scroll` with dual Taffy layout (viewport `overflow_y = Scroll` + unbounded `scroll_content_taffy_id` column) synced to `NSScrollView` + flipped `NshScrollDocView`.
- **Keyed `<Each>` Reconciliation**: `nsh:rt` `each()` + `<Each of={...} key={...}>` reuses kept row `OwnerId` subtrees, reorders moved items, and disposes removed rows cleanly.

### Phase 3C & Phase 4: Virtualized Lists, Media, Animations & iOS UIKit (Next)
- Virtualized `List` cell recycling for 10,000+ row datasets.
- `Image` decoding/caching and `Overlay` / `Popover` anchoring.
- Native animation graph (`CVDisplayLink` / `CADisplayLink`) evaluated on the main thread for 1:1 pointer tracking and spring transitions.
- **iOS UIKit Backend**: Add `src/platform/apple/ios_shim.m` + `src/platform/apple/ios.zig` (`UIView`, `UIWindow`, `UITextField`, `UITapGestureRecognizer`), reusing 100% of `src/core/`, `src/base/`, `src/js/`, `vendor/quickjs/`, `vendor/taffy_ffi/`, and `src/platform/apple/text_coretext.m`.
