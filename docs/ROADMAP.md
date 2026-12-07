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

### Phase 2.5: Bytecode & HMR (Next)
- QuickJS bytecode precompilation (`JS_WriteObject` / `JS_ReadObject`) and dev-mode file watching / HMR.

### Phase 3: Rich Primitives & Native Animations
- `Scroll` (`NSScrollView` / `UIScrollView`) and virtualized `List` cell recycling.
- `Image` decoding/caching and `Overlay` / `Popover` anchoring.
- Native animation graph (`CVDisplayLink` / `CADisplayLink`) evaluated on the main thread for 1:1 pointer tracking and spring transitions.
- Tailwind-subset utility parser lowering directly to `ops.Style`.

### Phase 4: iOS UIKit Backend
- Add `src/platform/apple/ios_shim.m` + `src/platform/apple/ios.zig` (`UIView`, `UIWindow`, `UITextField`, `UITapGestureRecognizer`).
- Reuse 100% of `src/core/`, `src/base/`, `src/js/`, `vendor/quickjs/`, `vendor/taffy_ffi/`, and `src/platform/apple/text_coretext.m`.
