# mini-nsh-zig

A minimal, teaching-oriented implementation of **Native Shell (NSH)** written in **Zig 0.17.1**, backed by **Taffy 0.16.1** (via a tiny Rust C-ABI static library), **Apple CoreText** (shared across macOS and future iOS), and **macOS AppKit**.

## Architecture

```text
[Engine Thread (Zig)]
  App / Base Components (reactive.Graph + ui.UiContext)
    ├── Fine-grained Signals & Effects (run-once components, zero VDOM diff)
    ├── Op Queue (create / insert / delete / set_style / set_text / listen)
    └── Core.commit()
          ├── Taffy 0.16.1 Flexbox/Block Layout (skipped on color/hover-only changes)
          ├── Apple CoreText Measure + Layout (CTFrameRef built off main thread)
          └── Incremental Diff -> MountBatch
                │
                ▼  1-hop dispatch_async_f(dispatch_get_main_queue())
[Main Thread (macOS AppKit)]
  MacosBackend -> NshHostView (NSView + CALayer + CTFrameDraw + NSTextField)
    └── Async input callbacks (press / hover / active / input_change / resize) ──▶ Engine Thread
```

## Directory Layout

- `vendor/taffy_ffi/`: Rust `staticlib` exposing `taffy 0.16.1` (`TaffyTree`, `compute_layout_with_measure`) over C ABI.
- `src/core/`: 100% platform-independent core:
  - `reactive.zig`: Solid-inspired `Graph`, `Signal(T)`, `createEffect`, `OwnerId` tree disposal, `batch`.
  - `ops.zig`: `NodeId`, `Tag` (`view`, `text`, `input`), `Style`, `VisualStyle`, `InteractionState`, `Op`.
  - `mount.zig`: `MountItem`, `MountBatch`, `CommitStats`, `TextEngine` & `MountSink` vtables, `MockTextEngine`.
  - `taffy.zig`: Zig wrapper over `taffy_ffi`.
  - `core.zig`: Shadow Tree, incremental diffing, native `:hover`/`:active` resolution without layout.
  - `ui.zig`: Builder API, typed reactive bindings, and `when()` conditional control flow with `OwnerId` cleanup.
  - `engine.zig`: Dedicated Engine thread + `pthread` event queue + synchronous `stepEvent()` for headless tests.
- `src/base/components.zig`: Unstyled headless components (`Button`, controlled `Switch`).
- `src/js/runtime.zig`: `ScriptRuntime` vtable boundary for wiring QuickJS (`nsh:rt` pushing `ops.Op` directly without JSON).
- `src/platform/apple/`:
  - `text_coretext.m` / `apple_text.h`: Shared macOS & iOS CoreText measurement and `CTFrameRef` layout.
  - `macos_shim.m` / `macos_shim.h` / `macos.zig`: AppKit `NSView`/`CALayer`/`NSTextField` backend. (Future iOS support only needs `ios_shim.m` + `ios.zig` reusing `src/core/`, `src/base/`, `src/js/`, and `text_coretext.m`.)

## Build, Test, and Run

```sh
# Run headless unit & integration tests (reactive graph, Taffy layout, incremental commit, hover no-relayout, when() cleanup, base components, JS hook)
zig build test --summary all

# Build the macOS app
zig build

# Run the interactive macOS demo
zig build run

# Run automated smoke test (opens window, dispatches event, prints MountBatch stats, exits cleanly)
zig build run -Dsmoke-test=true
```
