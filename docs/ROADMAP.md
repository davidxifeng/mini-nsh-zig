# mini-nsh-zig Roadmap

`mini-nsh-zig` is a teaching-oriented, minimal implementation of the **Native Shell (NSH)** architecture in **Zig 0.17.1**, backed by **Taffy 0.16.1**, **Apple CoreText**, and **macOS AppKit**.

## Architecture Principles

1. **Zero VDOM / Run-Once Components**: UI runs on a fine-grained reactive graph (`Signal`, `Effect`, `OwnerId` in `src/core/reactive.zig`). State changes only re-run the specific bindings that read them.
2. **Thread Separation**: The Engine thread owns reactive execution, layout (`Taffy`), and text shaping (`CoreText` `CTFrameRef`); the main thread only applies incremental `MountBatch` items and never waits for app logic or JS.
3. **Headless Base Layer**: `src/base/` provides behavior and controlled state (`Button`, `Switch`) with zero hardcoded visual styling.
4. **Zero-JSON Script Bridge**: Scripts talk to `Core` via typed C-ABI structs and direct `Op` pushes, never via JSON serialization.

---

## Phased Plan

### Phase 1: QuickJS-NG Integration (Current)
- Vendor **QuickJS-NG** (`vendor/quickjs/`, pure MIT C99/C11) compiled once as an isolated `.ReleaseFast` stripped static library (`mini_nsh_quickjs`).
- Expose native ES module `"nsh"` via `src/js/qjs_shim.{h,c}` and `src/js/quickjs.zig`:
  - `signal` / `effect` / `batch` backed directly by Zig `core.reactive.Graph`.
  - `createView`, `createText`, `createInput`, `insert`, `remove`, `deleteNode`, `setText`, `setStyle`, `onPress`, `onInputChange` pushing `ops.Op` directly into `Core`.
  - Flat `NshJsStyle` C struct (hex color parsing in C, zero JSON).
- Support `--js <path>` in `mini-nsh-zig` (e.g. `examples/counter.js`) with headless unit tests and macOS smoke test coverage.

### Phase 2: Minimal JSX/TS Compiler & `nsh:rt`
- Add a lightweight JSX lowering pass (or offline build step) compiling `<View>`, `<Text>`, `<If>` into `nsh:rt` calls (`element`, `text`, `insert`, `bindProp`, `cond`).
- Support QuickJS bytecode precompilation (`JS_WriteObject` / `JS_ReadObject`) and dev-mode file watching / HMR.

### Phase 3: Rich Primitives & Native Animations
- `Scroll` (`NSScrollView` / `UIScrollView`) and virtualized `List` cell recycling.
- `Image` decoding/caching and `Overlay` / `Popover` anchoring.
- Native animation graph (`CVDisplayLink` / `CADisplayLink`) evaluated on the main thread for 1:1 pointer tracking and spring transitions.
- Tailwind-subset utility parser lowering directly to `ops.Style`.

### Phase 4: iOS UIKit Backend
- Add `src/platform/apple/ios_shim.m` + `src/platform/apple/ios.zig` (`UIView`, `UIWindow`, `UITextField`, `UITapGestureRecognizer`).
- Reuse 100% of `src/core/`, `src/base/`, `src/js/`, `vendor/quickjs/`, `vendor/taffy_ffi/`, and `src/platform/apple/text_coretext.m`.
