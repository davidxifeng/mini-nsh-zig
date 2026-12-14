# Roadmap

Build a Zig-first implementation of Native Shell for macOS. The first product milestone is the ability to **develop, debug, run and package Sakura, LivLiv Studio and mymd** from their original TSX and declared native extensions. The longer-term goal is compatibility across the macOS framework, including capabilities those three applications never use. Web and iOS backend work is deferred. A WebView hosted by macOS is in scope.

**M0 through M4.1 have passed framework acceptance.** See the [M4.1 acceptance report](MACOS_PORTING.md#m41-acceptance) for the final CI and ReleaseFast measurements. [CLI phase 1](MACOS_PORTING.md#cli-phase-1-acceptance) has also passed, including `nsh.json` `"zig"` extensions. [M5 macOS qualification](MACOS_PORTING.md#m5-initial-qualification) is in progress. The first Mac has passed offscreen checks, [active two-window and embedded interaction probes](MACOS_PORTING.md#active-window-checks) and [clean local framework builds](MACOS_PORTING.md#clean-local-builds). Actual input-method candidates, VoiceOver, physical gestures and display presentation remain open. A second Mac, Developer ID signing and notarization are deferred. The [M4 report](MACOS_PORTING.md#m4-results) covers 252 applicable scripts across nine galleries, the [shared case breakdown](SHARED_PORTING.md#acceptance-at-d9266d3fc) and [public SDK differences](PUBLIC_CONTRACTS.md). The [M3 report](MACOS_PORTING.md#m3-results) covers both original Mac galleries, isolated replay and separate native checks. See the [M0 baseline](MACOS_PORTING.md#m0-results), [M1 report](MACOS_PORTING.md#m1-results) and [M2.1 acceptance](MACOS_PORTING.md#m21-results). The [mymd fix](MACOS_PORTING.md#mymd-follow-up) protects pending edits during note switches and quit requests. The [M2.2 report](MACOS_PORTING.md#m22-results) covers windows, tray, application lifetime, audio, streaming and asynchronous resources. Sakura `ddbbf23` passes the [three product checks](MACOS_PORTING.md#sakura-follow-up). [M2.3](MACOS_PORTING.md#m23-results) covers GPU lifetime, Studio interaction and reload. Each milestone below can be assigned and reviewed independently. [Porting and verification](MACOS_PORTING.md) defines how to select an issue, compare implementations and count results. [Application evidence](MACOS_PARITY.md) has the workflows, limitations and reproduction commands. The [import audit](UPSTREAM_IMPORTS.md) measures names and linking.

## Milestones

| Order | Deliverable | Exit check |
| --- | --- | --- |
| M0 (complete) | Restore a trustworthy baseline and pilot upstream replay | Three independent application reports, six upstream cases with 43 assertions accounted for per loader, and a failing negative control. See the [first assignment](MACOS_PORTING.md#first-assignment). |
| M1 (complete) | Measure macOS behavior and protect shared contracts | Account for every step of the 26 explicit Mac cases. Run all linkable cases through both loaders, identify the first blocker for every other case, and protect passing results in CI. Reproduce every high-risk failure in isolation. |
| M2 | Make the three apps usable for daily development | Complete the [three app checks](#application-acceptance) below, including reload, fault recovery and relocated bundles. Report framework readiness and unmodified app readiness separately. |
| M3 (complete) | Close the remaining macOS-specific gaps | Pass both complete upstream `macos` and `desktop` scripts in their original domain apps, with TSX and detached NSHB. At the pinned revision this is 26 cases, including the eight initial link failures. Verify native presentation separately. |
| M4 (complete) | Extend coverage to the shared framework | Classify the 227 shared cases at the M3 baseline and the two later additions against macOS. Pass each applicable script and test uncovered public contracts from the registry, declarations, examples and app usage. Publish exclusions and remaining gaps by subsystem. |
| M4.1 (complete) | Stabilize the macOS compiler, runtime and public declarations | All [four frozen checks](#m41-frozen-exit-checks) passed in order. See [results](MACOS_PORTING.md#m41-acceptance). |
| [CLI phase 1](CLI.md) (complete) | Make `init`, `dev`, `run`, `check`, `build` and `package` a single project workflow | Exercise the commands on an original project and treat the `zig` extension in `nsh.json` as a first-class build input. |
| [M5](MACOS_PORTING.md#m5-initial-qualification) (in progress) | Qualify a macOS release | Rebuild dependencies and verify local bundles, deployment metadata and embedding on this Mac. Complete the [interactive checks](MACOS_PORTING.md#native-and-performance-checks). Publish reproducible performance comparisons and limitations. |

**Priority during every milestone.** A regression involving data loss, permission escape, crash, stalled shutdown or unexpected window activation takes precedence. Pull forward the smallest shared dependency that blocks a real workflow. Measure performance with each relevant change. A missing component used by neither a target app nor a current dependency can wait.

### Application acceptance

Use one short app smoke test for each affected integration. Reproduce failures in a framework fixture before expanding an app workflow. The table tracks product acceptance separately from framework progress. Retain real native adapters and allow private fixture data, loopback services and synthetic input. Track which external systems each test replaces.

| Order | Exercise through the original entry | Required independent observation |
| --- | --- | --- |
| M2.1 mymd | Open a vault, compose Unicode text, edit Markdown and preview, handle external edits, save conflicts and write failures, switch notes, reopen settings, close and quit during a pending edit. | Compare file bytes and the restored note in a fresh process. An error must preserve the recoverable draft. Check that each settings window and watcher is disposed. |
| M2.2 Sakura | Restore a conversation, search, stream and cancel a response, reload during pending work, open Quick Ask, hide, reopen and quit from the tray. Exercise voice clients on loopback and overlap avatar loads. | Read SQLite independently, check cancellation and listener cleanup, compare selected model to the displayed frame, and verify termination rather than only tray disappearance. |
| M2.3 LivLiv Studio | Load and replace a model, orbit, drag, pause, resume and open and close the desktop pet. Repeat after a failed load and reload. | Check paused Metal frames, camera and input state, stale completions, released surfaces and memory over repeated cycles. Reuse the model tests from Sakura. |

For each app, check strict types, compile and link its entry, edit a dependency, recover from a broken edit, and rerun its critical path from source, detached bytecode and a relocated development bundle without access to staged sources. Track clean setup and build commands as part of this milestone. No hand-editing generated code or app-specific branches in the runtime.

A framework milestone can close with an independently reproduced app defect documented against both runtimes. The affected product workflow stays open until it passes with the unmodified app.

The [mymd data-safety matrix](MACOS_PARITY.md#mymd-data-safety) now passes all 52 checks with the application fix at `c447c29`, including failed writes and close or quit requests before autosave.

M2.2 separates shared behavior from the Sakura product checks. The framework passes the seven history, stream and reload checks, the loopback voice clients and independent overlapping model loads. The application now checkpoints interrupted turns, requests termination from the tray and rejects stale avatar selections. M2.3 reuses [ModelResource.tsx](../tests/native/ModelResource.tsx) for repeated replacement and reclamation.

The existing [mymd quit](MACOS_PARITY.md#mymd-quit-requests), [Sakura tray](MACOS_PARITY.md#macos-menu-bar-tray-and-application-lifecycle) and [avatar selection](MACOS_PARITY.md#overlapping-sakura-avatar-selections) probes are starting points for attribution. Compare the original app on both runtimes before assigning a cause. Keep product fixes in the application repositories and rerun the same checks on the fixed revision.

### M4 delivery order

Preserve the [M3 gate](MACOS_PORTING.md#reproduce-m3) with both loaders. Every original domain script must pass, including case switches. Keep the native checks and avoid adding product-specific branches to the framework.

1. **Classify shared scripts.** Inventory the other 227 cases by platform, manifest and supported driver instructions. The [M3 baseline](SHARED_PORTING.md#entry-measurements) had 147 linkable and 80 blocked. The [M4 audit](UPSTREAM_IMPORTS.md) links all 229. Identify runnable scripts first and keep excluded cases visible.
2. **Exercise shared dependencies.** Start with the newly linkable navigation, dock, scrollbar, link, image and WebView cases. Verify behavior, permission denials and disposal before adding further names. Then prioritize shared module and binding failures by the number of affected runnable cases.
3. **Expand coverage.** Group forms, collections, tables, text and fonts, media, Canvas, plot, standard modules, extensions and remaining host services by common state, layout and disposal rules. Recompute dependencies after each group.
4. **Beyond the sampled cases.** Compare globals, methods, declarations, events and payloads, styles, Tailwind, assets, diagnostics, resource limits, plugin and host interfaces and CLI workflows. Keep a separate decision and test plan for upstream binary/package interchange. Source compatibility and working Zig NSHB archives alone do not establish it.

### M4.1 frozen exit checks

The following four groups are the complete exit criteria. Each group requires a focused regression and its own commit. All other work is tracked in the [backlog](BACKLOG.md). Preserve the [existing acceptance baseline](MACOS_PORTING.md#m41-promised-files-and-rich-transactions).

1. **TSX and reactive bindings.** Replace in-band locations with side tables, use a shared tokenizer and stack expression parser, repair module, ref and type erasure edge cases, and prune bindings without dependencies after a batched first run. Compare compilation, template cost, live effects and ReleaseFast peak RSS.
2. **Apple lifetime.** Make queued drains, weak fields, focus, selection, observers and timers safe at teardown. Bound autoreleased objects in the engine and native workers. Record the TextKit isolation assessment.
3. **QuickJS, plugin ABI and core lifetime.** Cover reentrant references, callbacks, JSON boundaries, plugin shutdown, failed commits, list selection holds, window reload and storage retry.
4. **Declarations and release checks.** Complete Image, Input and SVG styles, separate platform and driver exclusions in the [SDK report](PUBLIC_CONTRACTS.md), pass upstream-enabled CI and rerun comparative measurements.

M4.1 is closed. Keep deferred compatibility work in the backlog. CLI phase 1 is complete. M5 is in progress.

### M5 verification order

Keep macOS 14.0 as the build target shared with Native Shell. The [proposed test policy](MACOS_PORTING.md#deployment-and-desktop-follow-up) prioritizes macOS 26 and 27. Record which systems actually ran each test. An application can independently raise its minimum.

1. **First Mac.** Keep the [relocated two-window probe](../tests/macos/interaction/README.md) in CI. Check the Mach-O target, nested signatures, native input actions, storage across restart and rich text diagnostics. Repeat the three application runs with the same adapters for performance comparisons.
2. **Interactive session.** Tab focus, panel activation, local shortcuts, marked-text confirmation and display callbacks passed. The foreground desktop probe also passed handler discovery, cold and warm opens, native menu selection, reopen and quit cancellation on macOS 27.0.1. Manual Dock and Finder gestures remain open. Observe real IME candidate placement, VoiceOver navigation and speech, and physical presentation timing. Follow the [live service checklist](MACOS_PORTING.md#native-and-performance-checks) separately. Keep CI offscreen. Only explicitly requested interactive runs may activate a dedicated test window.
3. **Host embedding.** [Two independent views](EMBEDDING.md) passed both reload and teardown orders in an external offscreen host. Keep the host lifecycle test in CI. A visible host also passed keyboard handoff, concurrent animations and local wheel, pinch and rotation routing. Check hardware gestures and physical display timing separately.
4. **Local release.** Repeat the two clean builds from locked dependencies, verify macOS 14 deployment metadata and relocate locally signed bundles. Record hashes, machine details, performance and untested cases. A second machine, a separate macOS 14 installation, Developer ID signing, notarization and distribution through Gatekeeper are outside this round.

## Architecture commitments

- Keep the reactive graph, component behavior, operations and application model in Zig. Isolate Taffy, QuickJS and Apple framework calls behind narrow interfaces. Keep a path to building shared logic without pthreads or a native JS VM.
- Components run once per mount. Signals update only their consumers. Owners dispose effects, handlers and resources when a subtree leaves.
- On native platforms, run application logic, layout and text preparation on the engine thread. Send one incremental mount batch per turn. Immediate input decisions use mounted state.
- Keep shared primitives in `nsh`, behavioral components in `nsh/base` and visual design in applications. Use NSH as the reference for semantics. Record intentional differences and test compatibility before promising it.
- Measure changed hot paths with repeatable workloads. Record commit counts and layout work separately from native frame timing.

## Implementation inventory

The earlier phases below preserve the engineering checklist. Use M0–M5 above for scheduling. A checked task records prior work at its original scope. Consult the current evidence before assuming it still passes.

## Baseline from phases 1–4

| Area | Working today |
| --- | --- |
| Runtime | Zig UI builders, signals, effects, batching, owner cleanup, typed ops and incremental mount |
| Authoring | TSX subset lowered to `nsh:rt`, QuickJS-NG, bytecode, full-tree reload, Tailwind subset and native state styles |
| Rendering | Taffy via Rust FFI, cached CoreText measurements, AppKit views and layers, image, overlay and transitions |
| Scrolling | macOS layer transforms during motion, keyed Each, fixed and measured List rows with Core-owned cell recycling and per-cell layout |
| Components | Zig Button and controlled Switch, native text input |
| iOS prototype | UIKit simulator binary with an embedded Showcase entry and shared Apple text code |

## Phase 5 · Build and debug real macOS projects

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
- [x] Stream request bodies through a bounded pipe. Tie `resource` cancellation to the reactive owner and verify pending reads, stale completions and renderer disposal.
- [ ] Complete the remaining stream APIs and remote audio playback. Verify long-running voice and model-management workflows with real services.
- [x] Bundle named assets alongside code and load JSON modules, image metadata and media URLs.
- [x] Provide `init`, `dev`, `run`, `check`, `build` and `package` with tracing, headless steps and native Zig extensions.
- [ ] Provide a dedicated project test command.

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
- [x] Decode local audio off the engine thread, batch completions and scope listeners to their subscribing owners. Exercise Sakura’s original VoxLoom transport with a silent clock. Keep device playback and remote streaming as separate acceptance checks.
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
- [ ] Verify interactive Dock, tray, system shortcut conflicts, window close policies and live focus restoration. Verify keyboard submenus in live windows and add sheet detents.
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

## Phase 8 · Web (deferred)

- Separate the platform-neutral scheduler from the native event queue. Prototype a browser runtime using the browser JS engine, DOM, CSS and a narrow Zig/Wasm boundary.
- Reuse TSX lowering and application-facing contracts. Check layout, text, focus, input and list behavior against macOS fixtures. Expose unsupported features explicitly.
- Produce static sites and an embeddable browser entry.

**Exit check** — Run Counter, Tasks and a virtual list in a browser from shared source. Test keyboard, accessibility, resizing and browser navigation.

## Phase 9 · iOS (deferred)

- Replace the fixed simulator entry with the project packaging path. Handle safe areas, keyboard avoidance, touch gestures, dynamic type, VoiceOver and app lifecycle.
- Deliver a standalone app and an embeddable UIKit surface with Swift integration. Reuse the Apple text layer and native runtime.

**Exit check** — Exercise the shared examples and an embedded surface on simulator and device, including rotation, foreground transitions and teardown.
