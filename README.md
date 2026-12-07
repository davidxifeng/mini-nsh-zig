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
  - `ops.zig`: `NodeId`, `Tag` (`view`, `text`, `input`, `scroll`, `image`, `overlay`), `Style`, `VisualStyle`, `InteractionState`, `Op`.
  - `tailwind.zig`: Native Tailwind-subset `class="..."` parser with `hover:`/`active:`/`focus:`/`disabled:` prefixes.
  - `mount.zig`: `MountItem`, `MountBatch`, `CommitStats`, `TextEngine` & `MountSink` vtables, `MockTextEngine`.
  - `taffy.zig`: Zig wrapper over `taffy_ffi`.
  - `core.zig`: Shadow Tree, incremental diffing, native `:hover`/`:active` resolution without layout.
  - `ui.zig`: Builder API, typed reactive bindings, and `when()` conditional control flow with `OwnerId` cleanup.
  - `engine.zig`: Dedicated Engine thread + `pthread` event queue + synchronous `stepEvent()` for headless tests.
- `src/base/components.zig`: Unstyled headless components (`Button`, controlled `Switch`).
- `src/js/runtime.zig`: `ScriptRuntime` vtable boundary for wiring QuickJS (`nsh:rt` pushing `ops.Op` directly without JSON).
- `src/platform/apple/`:
  - `text_coretext.m` / `apple_text.h` / `apple_text.zig`: Shared macOS & iOS CoreText measurement and `CTFrameRef` layout.
  - `macos_shim.m` / `macos_shim.h` / `macos.zig`: AppKit `NSView`/`CALayer`/`NSTextField`/`NSScrollView`/`CVDisplayLink` backend.
  - `ios_shim.m` / `ios_shim.h` / `ios.zig` / `ios_main.zig`: UIKit `UIView`/`UIWindow`/`UITextField`/`UIScrollView`/`UIImageView`/`CADisplayLink` backend (`zig build ios-sim`).

## Build, Test, and Run

```sh
# Run headless unit & integration tests (reactive graph, Taffy layout, incremental commit, hover no-relayout, when() cleanup, base components, JS hook)
zig build test --summary all

# Build the macOS app
zig build

# Run the interactive macOS demo (Zig UI)
zig build run

# Run the interactive macOS demo (TSX compiled in pure Zig -> nsh:rt -> QuickJS-NG)
zig build && ./zig-out/bin/mini-nsh-zig --tsx examples/Counter.tsx
./zig-out/bin/mini-nsh-zig --tsx examples/Tasks.tsx
./zig-out/bin/mini-nsh-zig --tsx examples/Showcase.tsx

# Build the iOS Simulator (aarch64-apple-ios-sim) UIKit binary
zig build ios-sim

# Dev watch / hot reload
./zig-out/bin/mini-nsh-zig --tsx examples/Tasks.tsx
./zig-out/bin/mini-nsh-zig --tsx examples/Showcase.tsx

# Build the iOS Simulator (aarch64-apple-ios-sim) UIKit binary
zig build ios-sim --watch

# Precompile TSX to NSHB QuickJS bytecode and run
./zig-out/bin/mini-nsh-zig --compile examples/Counter.tsx -o .cache/counter.nshbc
./zig-out/bin/mini-nsh-zig --bytecode .cache/counter.nshbc

# Inspect the compiled nsh:rt JS output for any .tsx file
./zig-out/bin/mini-nsh-zig --tsx examples/Counter.tsx --dump-js

# Run the interactive macOS demo (QuickJS-NG ES module)
./zig-out/bin/mini-nsh-zig --js examples/counter.js

# Run automated smoke test
zig build smoke

# Run full CI gate (fmt, ast-check, ReleaseFast build, tests, native + JS smoke tests)
./scripts/ci.sh
```

See [docs/ROADMAP.md](docs/ROADMAP.md) for the phased architecture & roadmap (Phase 1 QuickJS-NG -> Phase 2 JSX compiler -> Phase 3 Scroll/List/Animations -> Phase 4 iOS UIKit).
