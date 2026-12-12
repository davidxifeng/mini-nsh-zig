# Roadmap

Build a full-featured, Zig-first UI framework inspired by [Native Shell](https://github.com/longbridge/nsh). An application should be able to share its components, state and behavior across macOS, Web and iOS, own its visual design and use platform-specific capabilities explicitly. The framework should support standalone apps and embedding in existing hosts.

**macOS is the active target.** Web and iOS backend work is deferred. The [macOS acceptance projects](MACOS_PARITY.md) are Sakura, LivLiv Studio and mymd. Check their real entry modules, assets, native extensions and interactive workflows against NSH on macOS. A successful compile alone cannot establish compatibility. The phases below describe priorities and acceptance criteria, without release dates.

## Architecture commitments

- Keep the reactive graph, component behavior, operations and application model in Zig. Isolate Taffy, QuickJS and Apple framework calls behind narrow interfaces. Keep a path to building shared logic without pthreads or a native JS VM.
- Components run once per mount. Signals update only their consumers. Owners dispose effects, handlers and resources when a subtree leaves.
- On native platforms, run application logic, layout and text preparation on the engine thread. Send one incremental mount batch per turn. Immediate input decisions use mounted state.
- Keep shared primitives in `nsh`, behavioral components in `nsh/base` and visual design in applications. Use NSH as the reference for semantics. Record intentional differences and test compatibility before promising it.
- Measure changed hot paths with repeatable workloads. Record commit counts and layout work separately from native frame timing.

## Baseline from phases 1–4

| Area | Working today |
| --- | --- |
| Runtime | Zig UI builders, signals, effects, batching, owner cleanup, typed ops and incremental mount |
| Authoring | TSX subset lowered to `nsh:rt`, QuickJS-NG, bytecode, full-tree reload, Tailwind subset and native state styles |
| Rendering | Taffy via Rust FFI, cached CoreText measurements, AppKit views and layers, image, overlay and transitions |
| Scrolling | macOS layer transforms during motion, keyed Each, fixed and measured List rows with Core-owned cell recycling and per-cell layout |
| Components | Zig Button and controlled Switch, native text input |
| iOS prototype | UIKit simulator binary with an embedded Showcase entry and shared Apple text code |

## Phase 5 · Build and debug real macOS projects (active)

- [x] Resolve static relative TSX, TS and JS imports and re-exports, including shared modules and directory indexes.
- [x] Compile a self-contained multi-module NSHB archive and continue loading single-module v1 files.
- [x] Watch transitive dependencies. Keep the mounted app on compilation failure and retry on a relevant edit.
- [x] Exercise reactive component props across files and align List accessor types with the runtime.
- [x] Run headless UI assertions and offscreen AppKit screenshots without activating the application.
- [x] Add source locations, a development error overlay and recovery from link and runtime failures.
- [x] Support TSX fragments, typed and aliased imports, generic components, common annotations and assertions, and getter-preserving prop forwarding.
- [x] Generate declarations and native registration from the Zig API table. Check the public module and replay the NSH core-reactive case on source and bytecode.
- [x] Run standalone native TypeScript checks, emit JSON diagnostics and generate project editor settings and declarations. Validate ref cleanup, event types and generic component inference.
- [x] Handle non-null and definite assignment assertions, nested generic arguments and typed rest bindings. Check emitted JavaScript for all 32 NSH core modules.
- [x] Deduplicate static View/Text subtrees and measure generated code, bytecode and mounted behavior against a pre-template build.
- [x] Batch static clones through CreateTemplate and check first-mount structure, timing and CoreText metrics.
- [x] Lower the five remaining syntax probes and enforce all 16 syntax probes in the optional comparison.
- [x] Replay the NSH context, template and ref scripts headlessly with frame checks and post-layout measurement.
- [x] Route a main desktop window through the mount batch. Support title, default and minimum size, hidden title bars, activation and reactive content size.
- [x] Support global If and Each function children, stable signal callbacks and keyed row accessors across replacement and reorder.
- [x] Check emitted JavaScript for the three macOS apps module by module. Cover default imports with type specifiers, callback returns, type guards, annotated patterns, literal unions and JSX property comments.
- [ ] Extend lexical binding resolution, control-flow props and compatibility coverage to more NSH examples.
- [x] Package project themes and track token and appearance reads. Exercise the Sakura ASIST presets and all three application palettes.
- [x] Resolve local package TSX exports and bundle LivLiv's stage and view modules. Exercise the stage director independently with virtual time.
- [x] Link the trusted native adapters, sibling extension paths and LivLiv GPU views. Verify all five renderers and the stage particle shader in the original Studio entry.
- [x] Deliver layout and captured mouse events to the stage. Verify drags and cancellation in the original Studio entry, including Pet and Scene camera angles.
- [x] Notify `Shader.onReady` on the first rendered frame for each source.
- [x] Drive opacity, transforms and layout from the native animation timeline. Replay the NSH motion and animation cases with virtual time.
- [x] Bind animated scalar uniforms and recorded Canvas arguments. Verify both rendering paths of Sakura’s original voice and ASIST orbs.
- [ ] Extend Canvas coverage to text, images, reusable paths and hit testing. Complete color animation and measure interactive frame pacing.
- [ ] Implement shader diagnostics, custom GPU renderer events and media playback.
- [x] Resolve named exports for all three applications. Run the original Sakura chat workspace and mymd notebook from source and bytecode using private data directories.
- [x] Add capability-checked HTTP and streaming responses. Verify Sakura model discovery, conversation streaming, cancellation, restart and multipart upload against a local test gateway.
- [x] Add the WebSocket constructor and websocket module with bounded queues and capability checks. Exercise ASR, duplex interruption and TTS cancellation with Sakura's original clients and synthetic audio.
- [ ] Implement streaming uploads and the remaining stream APIs. Verify long-running voice and model-management workflows with real services.
- [x] Bundle named assets alongside code and load JSON modules, image metadata and media URLs.
- [ ] Provide project commands for creation, development, tracing, testing and release builds.

**Exit check** — Create a project outside this repository, split it into typed components, recover from a broken edit and launch its release build on another Mac without the source tree.

## Phase 6 · Runtime and rendering quality

- [x] Add computed values, untracked reads and cleanup hooks for effects and owners.
- [x] Provide reactive context to descendants, including event handlers and deferred list rendering.
- [x] Provide node identity through callback and signal refs and release refs on unmount.
- [x] Run cancellable timeouts, intervals, microtasks and frame callbacks per engine. Test idle wake-up, teardown and virtual time.
- [x] Exercise paired reload rejection during native asynchronous reads and verify both windows recover.
- [x] Trace evaluation, dispatch, layout, list binding, text, mount operations and AppKit queue latency per commit.
- [x] Correlate AppKit mounts with Core Animation completion and display-link ticks. Time offscreen display, bitmap caching and PNG encoding separately.
- [ ] Validate presentation on hardware and track memory during repeated window creation, scrolling and reload.
- [x] Recycle visible cells in linear time, skip layout for position-only changes and memoize individual row accessors. Measure scroll work and shared-signal dispatch in [paired benchmarks](LIST_PERFORMANCE.md).
- [x] Support variable heights, indexed sources, initial index and end positioning, and post-layout scroll measurements on vertical lists.
- [x] Anchor prepends, deliver edge callbacks, support header/footer/empty/separator slots and pace overscan using the Apple display links.
- [x] Decode packaged images and encoded SVG data URLs on macOS, cache by content and verify tint changes offscreen.
- [ ] Add asynchronous image decoding, keyboard scrolling, richer text and interruptible motion.

**Exit check** — Trace the same workloads before and after each change. Verify steady scrolling keeps the cell pool bounded, color changes avoid outer layout and repeated reloads release resources. Measure actual display frames on macOS.

## Phase 7 · Desktop applications and distribution

- Add focus traversal, shortcuts, IME, selection, accessibility, clipboard, file dialogs, drag and drop, menus and multiple windows.
- [x] Expose Button, controlled Switch and Progress through `nsh/base`. Verify presses, disabled state and thumb position.
- [x] Support nested resizable panels with Zig sizing, drag constraints and AppKit adjustable handles. Replay the reference panel case.
- [x] Mount desktop Dialog layers and queue AlertDialog requests. Exercise the Sakura wrappers without presenting an interactive window.
- [x] Implement Command and Select with keyboard navigation, filtering and virtualized options. Exercise Sakura's command palette and picker.
- [x] Decode local audio and run Sakura’s original VoxLoom transport with a silent clock. Keep device playback and remote streaming as separate acceptance checks.
- [x] Implement edge sheets, anchored popovers, menus and pointer tooltips. Verify interrupted motion and modal Tab targets with hidden AppKit views.
- [x] Replay Sakura’s Sheet, IconButton, Popover and Menu and mymd’s Sidebar from source and detached bytecode.
- [x] Build native application menus, context menus and responder actions. Test shortcuts, reactive updates and right-click selection on recycled mymd rows.
- [x] Exercise macOS application events, tray controls and global shortcut registration through Sakura’s desktop service with an isolated offscreen registry.
- [x] Share one VM across secondary windows with independent layout roots, scoped cleanup and capability checks. Test Sakura Companion, Quick Ask and LivLiv Studio's GPU pet panel offscreen.
- [x] Scope keyboard bindings, modal focus traversal, popover dismissal and context menus to the originating window. Check independent alert queues and cancellation on panel closure.
- [x] Verify real mymd file notifications, editor reload and both save conflict outcomes with an external writer.
- [x] Connect mymd’s main and settings engines offscreen with asynchronous host replies. Verify preference changes across both windows and restart.
- [x] Deliver storage change events across engines sharing an application store, scoped to active listeners.
- [x] Launch one independent macOS child engine on demand and keep it alive across close and reopen. Test both engine threads offscreen.
- [x] Extend watch mode to the independent child and isolate native channels across reloads.
- [ ] Verify frame restoration on visible windows.
- [ ] Verify interactive Dock, tray, system shortcut conflicts, window close policies and live focus restoration. Add keyboard submenus in `nsh/base` and sheet detents.
- [x] Parse Markdown into shared TextView documents and render selectable blocks, links, local images and code actions on macOS. Check the original mymd models and Sakura MarkdownView.
- [x] Reuse stable paragraphs across streaming updates. Trace parsed bytes and verify scrolling through 2,000 blocks without further parsing.
- [ ] Extend TextView to cross-block selection, full HTML, math typesetting, table grids and Markdown extensions.
- [x] Mount native multiline Editor and verify UTF-16 edits, selection, marked text, undo, search, clipboard and geometry offscreen.
- [x] Support List jumps and visible-item reports. Run mymd’s scrollSync with two editors and a virtualized preview from source and detached bytecode.
- [x] Exercise the real Sakura script provider and editor with trigger-based completions, inline labels and diagnostics. Check mymd’s Markdown decorations, including changes to the source and palette.
- [x] Share syntax highlighting between Editor and TextView. Check incremental parsing, long jumps, deferred delivery, syntax colors and selection during code streaming.
- [x] Index visible editor lines, draw indentation guides, fold nested ranges and expose diagnostic hover, definition and code action requests on macOS.
- [x] Measure layout and peak memory for an offscreen editor with 10,241 lines, including repeated folding and long jumps.
- [x] Batch compatible editor rows in Zig, reuse folded glyphs and compare native range geometry through mixed-width edits and undo.
- [x] Support scrolling past the last line and configurable caret margins. Verify mymd scroll sync with the app's end-of-document limits.
- [x] Retain unchanged decoration runs through deferred Markdown refreshes and benchmark changes with mymd’s original provider.
- [x] Preserve TextKit layout across mymd render-mode and theme changes, and verify style removal and selection.
- [x] Share selection-aware indentation and newline commands between the macOS keyboard and Editor refs. Exercise line-number presses and replay upstream Editor props.
- [x] Pair brackets and language-specific quotes during typing. Preserve multiple carets through paired deletion, type-over and ordinary edits.
- [x] Run mymd's original writing model and Markdown block writer with a rich document session. Check Unicode, undo, GFM tasks and tables and byte-preserving source restoration.
- [x] Mount RichEditor on macOS. Replay mymd's writing mode, inline formatting, task toggles, search, fallback and read-only flows in a private workspace.
- [ ] Validate live input methods, reduce initial layout work on styled Markdown and exercise both applications’ full editor workflows.
- [ ] Complete the control behaviors, navigation, forms, dialogs, popovers and tabs.
- Provide host services for network requests, storage and extensions. Define per-surface capabilities, resource limits and signed distribution before loading remotely supplied code.
- Ship a macOS app bundle and an embeddable AppKit view with independent surface lifetimes.

**Exit check** — Package and embed a multi-window application with persistent state. Exercise keyboard-only navigation, VoiceOver, text composition and two independent surfaces.

## Phase 8 · Web

- Separate the platform-neutral scheduler from the native event queue. Prototype a browser runtime using the browser JS engine, DOM, CSS and a narrow Zig/Wasm boundary.
- Reuse TSX lowering and application-facing contracts. Check layout, text, focus, input and list behavior against macOS fixtures. Expose unsupported features explicitly.
- Produce static sites and an embeddable browser entry.

**Exit check** — Run Counter, Tasks and a virtual list in a browser from shared source. Test keyboard, accessibility, resizing and browser navigation.

## Phase 9 · iOS

- Replace the fixed simulator entry with the project packaging path. Handle safe areas, keyboard avoidance, touch gestures, dynamic type, VoiceOver and app lifecycle.
- Deliver a standalone app and an embeddable UIKit surface with Swift integration. Reuse the Apple text layer and native runtime.

**Exit check** — Exercise the shared examples and an embedded surface on simulator and device, including rotation, foreground transitions and teardown.
