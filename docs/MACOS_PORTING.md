# Porting and verifying Native Shell on macOS

The [roadmap](ROADMAP.md) sets the order. Use the same application input and user action to compare an observable result with a pinned Native Shell checkout. Keep the reference checkout and the application checkouts read-only. M0 covers isolated replay and per-project checks. M1 accounts for every step of the two Mac scripts. Full domain application runs remain part of M3.

## M1 results

Verified on 2026-12-13 with Zig project `b4050bc`, Zig 0.17.1, Python 3.14.3 and macOS 27.0.1 on arm64. The reference remains Native Shell `e6c09eac4`. Both domain directories, application revisions and adapter hashes match M0.

**18 of 26 cases passed with both loaders. Eight are blocked at link time.** The [runner](../scripts/macos_replay.py) reads all cases from the two upstream scripts. Each linkable case mounts its original default export in an isolated main window. Every TSX execution has a corresponding NSHB run with the staged source removed. All 12 earlier pilot results stayed green. A second ReleaseFast run reproduced all 52 result rows exactly. No assertion failed in the final run.

| Increment | Cases | Steps per loader | Assertions per loader | Evidence |
| --- | ---: | ---: | ---: | --- |
| M0 pilot | 6 | 61 | 43 | Window lifecycle, grants and denial |
| M1.1 | 7 | 46 | 21 | Home directory denial, four keymaps, dialog and sheet focus |
| M1.2 | 5 | 51 | 36 | Desktop props, window parts, materials, Select and tray |
| Executed and passed | **18** | **158** | **100** | 8 headless and 10 offscreen cases per loader |
| M1.3 link blockers | **8** | **114 unreached** | **96 unreached** | Shared preflight, no VM started |
| Inventory | **26** | **272** | **196** | 16 macOS and 10 desktop cases |

Steps exclude preambles, gallery navigation and 79 `covers` claims. Of the claims, 28 belong to passing cases. Each loader ran 66 text checks, nine absence checks, 11 property checks, one absent property check, ten style checks, one absent style check and two frames. Actions comprised 26 taps, 23 keys, three virtual waits, four touches and two tray events. Unreached assertions include five log checks. The two-loader JSON reports 36 passes and 16 blocked rows, 200 passed assertions and 192 unreached. A blocked row records why that loader could not start.

**Regression evidence.** The upstream-enabled CI passed with 122 Zig tests. In private script copies the [negative controls](../scripts/test_macos_replay.py) produced the expected first failures on both loaders for the second window count (desktop line 28), a wrong close control (desktop 90), missing glass interactivity (macos 244), and a one-point error in the second Select frame (macos 269). An unsupported action at desktop line 17 blocked the plan. All five commands exited 1. CI also checks the complete domain file hashes and rejects changed blocker diagnostics or export sets.

The independent import audit stayed at 143/253 overall and 18/26 Mac cases. All 15 application probes and the shared resource probe passed. Syntax, entry, module and strict TypeScript results match the [M0 table](#m0-results). These are isolated probes. Daily use through the three original entries remains M2 work.

### Behavior and implementation

- **Keys.** The first M1.1 run failed five cases on both loaders after Tab. The test driver dispatched the binding but never advanced focus. Following `nsh-core/src/keymap.rs` and `input.rs` (`tab_order` and `tab_stop`), resolve a non-consumed Tab after the callback, within the active modal or window. Reuse the mounted AppKit traversal, retain only the current and adjacent stops and send blur before focus to the engine. [TabRouting](../tests/compat/TabRouting.tsx) also covers a consumed key, reverse traversal and a skipped view. No system key event or first responder change is requested.
- **Select and tray.** The Select script failed at macos lines 262 and 270. Its second popup overlaps the point on the named view. Like `nsh-testing/src/headless/touches.rs` (`touch_down`), a scripted text touch follows the named target with local coordinates. The native pointer path still hit-tests. The [Popover test](../tests/compat/Popover.tsx) checks outside dismissal without an extra press. Both tray events share the click emitter, following `nsh-platform-macos/src/tray.rs`. The test button has no status item. The supplied frame and missing bounds exercise different payloads.
- **Window parts.** As in `nsh-platform-macos/src/input.rs` (`window_part`) and `window.rs` (`control_window`), a nearer control or resize edge takes precedence over a draggable ancestor. Zig packs drag, control and edge in the existing 32-bit event mask. AppKit reads the mounted values on the hit path. The native event handler calls Zig to clamp geometry from the initial frame. [Drag](../tests/compat/Windows/Drag.tsx) checks the main and secondary window, accessibility role, hit regions and resetting props.
- **Materials.** Follow `nsh-core/src/effects.rs` and `nsh-platform-macos/src/{visual,decor}.rs`. The prop survives style replacement and takes precedence over glass. The outer layer owns the blend filter. Reuse the effect view when only material parameters change. [Material](../tests/compat/Material.tsx) caught an additional failure when a material had no blur. The fix preserves that view and restores glass when the prop clears. CI checks one mount item for a changed material and zero for a repeat, with no node creation, deletion, frame change or outer layout in either update.

### Performance check

Compared the M0 and M1 ReleaseFast binaries on the same Mac. Their SHA-256 prefixes were `01d75ec3f828` and `fdb63b362802`, matching the replay reports. Alternated the order, discarded two warmup pairs and measured 20 pairs of `--bench examples/Showcase.tsx`. Initial mount medians were 20.798 ms and 20.785 ms. Both used 443 operations, 539 mount items, 113 nodes and 38 text measurements.

Two runs of `python3 scripts/tsx/lists.py /path/to/m0-binary` each used ten measured pairs after two warmups, with 100 scroll steps per sample. Numbers below are medians across samples, in microseconds. Each cell shows M0 → M1.

| Headless workload | First run median | Repeat median | First run p95 | Repeat p95 |
| --- | ---: | ---: | ---: | ---: |
| Showcase | 102.5 → 103 | 102 → 102 | 171 → 168 | 167 → 170 |
| 100,000-row pool | 65 → 67.5 | 66 → 67.5 | 69.5 → 70.5 | 69.5 → 70 |

The pool was 1.5–2.5 µs slower at the median in both comparisons. Keep this difference visible in future measurements. It retained four new nodes, two cell layouts and 5,018 mount items per 100 steps. Neither workload ran an outer layout during scrolling. The steady case retained zero cell layouts, new nodes or mount items. These timings are informational. CI checks work counts.

**Limits.** Evidence comes from original script expectations and Zig regressions. No second Native Shell runtime or full gallery ran. Offscreen checks require a prohibited activation policy, inactive app and invisible non-key, non-main windows. No live tray placement, system window action, VoiceOver session, real input focus transfer, screen compositing or display frame timing was exercised.

### M1.3 dependencies

Each row below has an independent failure from a single original `import` statement in a temporary file. Every other import statement in that same case linked individually. The report preserves the full case's first diagnostic, source import lines and the separate probes. The proposed order prioritizes permission and data risks, then shared components. It applies after M2 unless an original app workflow needs a dependency sooner.

| Case | Script / TSX line | Unreached steps / assertions | First dependency and next check |
| --- | --- | ---: | --- |
| `macos/mod-access-denied` | 192 / 14 | 13 / 12 | Unsupported `nsh/mobile`. Check the macOS refusal for `AppSettings.open`, promise errors, resource names and WebSocket event order. |
| `macos/mod-standard-files` | 93 / 11 | 15 / 15 | Unsupported `net`. Implement `connect` with grants and cancellation, then check private data files and denied operations. |
| `macos/mod-standard-system` | 56 / 7 | 20 / 20 | Unsupported `console`. Check default export identity, five log events, process state, callbacks and denial. |
| `desktop/link-hover` | 4 / 3 | 8 / 4 | Missing `nsh/base.Link`. Reuse hover and hint timing. Exercise enter, leave and cleanup without opening a URL. |
| `desktop/scrollbar-hover` | 124 / 3 | 11 / 9 | Missing `nsh/base.Scrollbar`. Observe overflow on both axes, including pointer handling after content shrinks. |
| `macos/base-split-view-widths` | 308 / 4 | 5 / 5 | Missing `NavPage`, `NavStack`, `SplitView` and `createNavStack` in `nsh/base`. Establish navigation ownership before regular-width layout. |
| `macos/base-dock` | 127 / 13 | 39 / 29 | Missing `nsh/base.DockArea`. Build on selection, resize and drag state. Check tab geometry, roles, drop and cleanup. |
| `macos/web-send-input` | 216 / 6 | 3 / 2 | Missing `nsh.WebView`. Separate the macOS host and input grant from the headless unavailable-input contract. |

The 253-case audit reports each navigation export in 11 failing cases, WebView in eight and DockArea in five. These sets overlap. Recheck the affected cases after each fix. Log capture, hover event translation, quoted label selectors and nested property checks in blocked scripts still lack replay evidence. M3 requires both entire galleries and separate native observations.

### Reproduce M1

Run the [verification commands](#verification-cadence) and [application checks](../README.md#macos-application-checks) from the repository root. The full matrix is strict by default. CI explicitly accepts the eight pinned blockers only for a complete run with both loaders.

```sh
python3 scripts/macos_replay.py --allow-known-blockers --json .cache/macos-replay.json
python3 scripts/test_macos_replay.py --report .cache/macos-replay.json
python3 scripts/macos_replay.py --suite linked
python3 scripts/macos_replay.py --case macos/base-select-cover --loader bytecode
# Reproduce the isolated link blocker and exit 1.
python3 scripts/macos_replay.py --case macos/mod-standard-system --json .cache/system.json
```

Use `--compare` with a previous JSON file to separate verdict changes from input changes. Update the blocker list only after reviewing the new behavior and its tests. The acceptance matrix and the [source import audit](UPSTREAM_IMPORTS.md) measure different things.

### Next milestone

Start [M2](ROADMAP.md#application-acceptance) with a private vault opened by the original mymd entry. Verify bytes and recoverable drafts independently after a save conflict, write failure, reload or pending quit. Carry those checks into Sakura's stream cancellation, window and tray lifecycle, then LivLiv's model replacement and Metal surface disposal. Repeat each workflow with relocated bundles and detached archives. Record application and framework failures separately.

## M0 results

Verified on 2026-12-13 with Zig project `d11bf4c`, Zig 0.17.1, Python 3.14.3 and macOS 27.0.1 on arm64. Reference and app revisions match the [starting baseline](#baseline). Both reports used the same ReleaseFast binary. The application report includes hashes for the four trusted adapters.

| Project | Parsed TS/TSX | Entry compiled | Modules with zero binding errors | Strict TS errors / warnings | Isolated workflows |
| --- | ---: | --- | ---: | ---: | --- |
| Sakura | 153/153 | Yes | 168 | 0 / 0 | Pass |
| LivLiv Studio | 26/26 | Yes | 53 | 0 / 0 | Pass |
| mymd | 46/46 | Yes | 86 | 0 / 0 | Pass |

All 15 checks and the shared resource probe passed in a single invocation. The old combined probe stopped at mymd preferences. The archive verifier now compares the complete desktop grant including `application`. It rejects an archive that grants login access against a denying manifest. Separate tests force a missing import and missing declarations to verify that other projects still report. LivLiv only needs its own adapter.

**Import and behavior results.** Link coverage stayed at 143/253 overall and 18/26 for the two Mac suites. The new inventory retains 16 macOS and 10 desktop cases, 66 + 13 `covers` claims, the original script lines, domain preambles, manifests and file hashes. The pilot below uses Native Shell's original script expectations and TSX components. It does not run a second Native Shell process.

| Isolated case | TSX assertions | Detached NSHB assertions |
| --- | ---: | ---: |
| `desktop/window-open` | 12/12 | 12/12 |
| `desktop/window-element` | 12/12 | 12/12 |
| `desktop/window-ref` | 5/5 | 5/5 |
| `desktop/window-access` | 9/9 | 9/9 |
| `desktop/launch-at-login` | 3/3 | 3/3 |
| `macos/application-refused` | 2/2 | 2/2 |
| Total | 43/43 | 43/43 |

All 12 executions passed on repeat with unchanged inputs. Each loader ran 17 taps, one virtual wait, 37 positive assertions and six absence assertions. No claim counted as an assertion. Both negative controls returned exit code 1 on both loaders. Changing the second `expect Windows: main` in a temporary copy failed at `desktop/script.txt` line 28 with nine assertions passed, one failed and two unreached per loader. An unknown action at line 17 blocked the case before execution. The original input files stayed intact.

`mise exec -- zig build`, `mise exec -- zig build test` and the upstream-enabled CI passed, including 121 Zig tests, the pilot and controls. Headless runs use a fresh data directory per loader and a temporary wrapper for the original default export. `desktop` uses the existing 390×844 default and `macos` requests 1200×800. The staged domain is removed before NSHB starts. No live login item, interactive window, whole gallery or full application startup is certified by this pilot.

### Reproduce M0

Run from the repository root with a freshly built binary and Native Shell at `../native-shell`. Use the [app check command](../README.md#macos-application-checks) for all three applications. To isolate one check, for example, run `python3 scripts/macos_apps.py --no-workflows --syntax --project mymd`.

```sh
python3 scripts/upstream_imports.py --root ../native-shell --json .cache/upstream-imports.json
python3 scripts/macos_replay.py --suite pilot --json .cache/mac-pilot.json
python3 scripts/macos_replay.py --case desktop/window-open --loader bytecode
python3 scripts/macos_replay.py --suite pilot --compare .cache/mac-pilot.json --json .cache/mac-repeat.json
```

The scanner and replay share `mac_suites`. Join by `domain/case`. The report's `results` only includes requested cases and loaders. Missing rows are untested. Look at `first_line`, `reason` and individual step statuses on failure. A blocked or failed run exits nonzero by default. `--compare` tracks selected IDs and loaders, flagging changes to the reference revision and domain files separately from verdict changes. CI writes `.cache/macos-replay.json` when `NSH_ROOT` is set.

## Baseline

Pre-M0 snapshot of 2026-12-13 with Zig project `8d6a0c4`, Native Shell `e6c09eac4`, Sakura `0bad07a`, LivLiv Studio `fe8fed4` and mymd `aca9c9f`. The [audit](UPSTREAM_IMPORTS.md) records the full upstream revision. All counts refer to these versions and the local native adapters.

| Question | Observed | Limit |
| --- | --- | --- |
| Can the apps be built? | 225/225 source files parsed after lowering. Three entries compiled. Sakura 168, LivLiv 53 and mymd 86 modules with zero binding errors. Strict TS reported zero diagnostics. | Syntax and entry functions ran separately after a combined probe failure. No full workflow rerun in this snapshot. |
| Is the combined probe healthy? | `scripts/macos_apps.py` stops in `preferences` on `nsh:desktop`. The mymd archive has `application: true`. The expected dictionary omits the field. | A stale archive expectation blocks later checks. Retain the full equality assertion. |
| Does Zig expose the expected names? | `nsh/desktop` 16/16, `Application` 7/8, `nsh/base` 24/80, plot 0/17, standard modules 7/11. | Different denominators. `restart` is absent. The inspector does not invoke the methods. |
| What links? | 18/26 explicit Mac cases. Across nine sampled domains, 143/253 link. First failures comprise 91 invalid imports, 17 unsupported modules and two unresolvable font imports. | The 26 are included in the 253. The 198 distinct missing module/export pairs overlap. The two font cases reference an existing file. Check the resolver and packaging. |
| What behaves identically? | Selected behaviors have [offscreen evidence](MACOS_PARITY.md). There is no complete per-step pass count for these 26 cases yet. | Do not infer a behavioral percentage from the other rows. |

## First assignment

The following assignment records the original M0 scope and its acceptance criteria.

1. **Repair the baseline.** Reproduce the `preferences` mismatch. Update the independent NSHB expectation for `application` and check granted, denied and absent-capabilities manifests. Prove an incorrect permission still fails. Keep syntax, entry compilation, named imports, strict TS and workflow probes independently runnable. Collect failures from all projects before returning a failing status.
2. **Inventory the two Mac suites.** Extend [the existing scanner](../scripts/upstream_imports.py) or share its case discovery with the runner. Read `tests/compat/cases/{macos,desktop}/script.txt` by `tap id:case-…` boundaries. Preserve the domain preamble, viewport, manifest, theme, local assets and script line numbers. The pinned inputs contain 16 + 10 cases and 79 `covers` lines. Record those lines as claims, separate from assertions.
3. **Replay a small, varied set.** Reuse [run_reference and run_case](../scripts/compat.sh). Port the existing four checks for `desktop/window-open`, `window-element`, `window-ref` and `window-access`. Add `desktop/launch-at-login` and `macos/application-refused`. The last two exercise opposite grants, asynchronous errors and invalid arguments without using system Login Items. Preserve the original default exports. Use an isolated mount while unrelated imports block the full domain app, and label this mode. Excluding gallery navigation, the six cases contain 37 `expect` and six `absent` assertions, 17 taps and one wait per loader. Account for **43 assertions per loader** and report any unreached steps after a failure. Their ten `covers` lines add no assertions.
4. **Demonstrate detection.** Run each case from TSX and detached NSHB, with the staged source unavailable during archive execution. Record all 12 outcomes and the first mismatching step. Change one expected value in a temporary copy and confirm the correct step fails. Feed an unsupported action and confirm it is reported. A real mismatch gets a minimal reproduction. Never edit a reference expectation to make the run green.

Finish with the three independent app results, a machine-readable inventory, a concise diff against the baseline, one-command reproduction for a single failing case and the full pilot, and the upstream-enabled CI result. Require all 12 executions to reach a verdict with zero silently skipped actions. A reproducible runtime difference may remain red in the report. A broken runner cannot count as a verdict. Keep passing checks as regression tests.

## How to compare behavior

Use [Native Shell's compatibility contract](https://github.com/longbridge/nsh/blob/e6c09eac4f889563f846dc2f838abe999b7074f0/docs/dev/compatibility.md) and the original scripts as the first reference. Follow the reference's check that an assertion is sensitive to the behavior it claims. For unclear or uncovered behavior, run the same minimal case on both runtimes in an isolated environment. Label upstream expectations, paired executions, Zig-only regressions and interactive observations separately. If a safe reference runner is unavailable, record the missing comparison.

- **Select work.** Sort failures by user impact, reproducibility, shared root cause, dependencies and cost. Group cases blocked by one missing primitive. After fixing it, rerun every dependent case. A newly visible error may have been hidden behind a previous link failure.
- **Read the implementation before choosing the design.** Follow public declarations and registration through `nsh-js`, `nsh-core`, `nsh-base` and `nsh-platform-macos` as applicable. Record the upstream path and symbol, event order, state owner, thread boundary, allocation strategy and cleanup. For example, compare `runtime/desktop_files.rs` and `file_requests.rs` with the Zig file worker and Apple picker. For lists see the [paired measurements](LIST_PERFORMANCE.md).
- **Reproduce first.** Reduce the case to one failing assertion with a stable seed, clock, locale, capabilities, viewport and input sequence. Compare values, event order, focus and selection, layout, errors, filesystem results and resource lifetime. Distinguish thrown exceptions from rejected promises. Keep permission, resource and error code exact. Use narrowly justified tolerances for text metrics or image regions only.
- **Implement once at the shared layer.** Keep TSX lowering in Zig, shared behavior and layout in the engine, VM handles on the engine thread and AppKit calls in the platform layer. Reuse queues, owners, caches and component primitives. Preserve useful upstream optimizations where measurements support them. Document deviations and avoid stubs that only satisfy imports.
- **Verify and commit.** Exercise success, denial or invalid input and cleanup where applicable, then reload with work outstanding. Recheck both loaders, generated types, dependent cases and the relevant app flow. Each working increment includes its regression test and a separate commit. Review the change in results before choosing the next issue.

### Reuse tests and avoid duplicate work

Build a reverse index from declared imports, `covers` entries and actual app dependencies to case IDs. Add explicit relationships for shared code such as focus routing and reload. For a leaf change, use this index to select checks. For a shared change or an incomplete index, widen the run. Start with a single failing step, then its suite and consumers. Keep the original script and expected behavior in one place. Extend the driver instead of hand-transcribing every case into shell assertions.

Keep a pinned upstream version until the current comparison finishes. Cache discovery, reference outputs and compilation only when the source graph, manifest, compiler, native dependencies and environment used for that result match. Run stateful scenarios with clean data and a new VM. Rerun a whole domain app after its imports resolve to catch shared state or disposal failures that isolated mounting conceals.

### Evidence and counting

Use one row per reference revision, domain/case, execution mode and loader. Include the manifest and source hashes, toolchain, adapter versions, platform, command, expected/observed value, first failing line, executed/total assertions and the responsible layer. Keep native OS observations distinct from simulated results.

| Outcome | Meaning |
| --- | --- |
| Pass | All applicable steps ran and matched for this mode. Report both loaders separately and count the case once when both pass. |
| Fail | A check observed a difference. Identify compiler, framework, adapter, app or unknown as the suspected owner. |
| Blocked | A dependency, link error, unsupported driver action, missing reference or unavailable environment prevented the check. Record which assertions remain unexecuted. |
| Untested / excluded | Awaiting a run or explicitly outside macOS scope. Give the reason and retain the original denominator. |

A script-selected case, a unique export, a `covers` claim and an app workflow are different units. Report transitions by stable ID, including regressions, new coverage, changed inputs and unresolved items. Keep flaky outcomes visible. Review upstream revision changes separately from Zig fixes. Never regenerate expected behavior from Zig output.

For app failures, compare unmodified source on both engines with matching adapters and data. If both fail, preserve independent evidence of the app or shared dependency issue. If Zig alone fails, reduce it to a framework or adapter test. A temporary `--with-fix` run belongs in a separate column. Do not mark the original app as passing or change a global framework rule to hide a caller bug.

## Native and performance checks

Automated UI checks must be headless or offscreen. Never order a window onscreen, make it key or main, or activate the app. Verify those invariants on startup, secondary windows, reload and teardown. Use temporary homes, fake events, private pasteboards and loopback services. Do not modify real files, Login Items or shortcuts, launch Finder, restart a real app or access a microphone during tests.

Measure mount, list scrolling, editor typing, streaming Markdown, model switching and repeated reload/close cycles from the first affected milestone. Compare the same release workload on the same Mac. Alternate run order and separate warmup from samples. Use the previous Zig build for regression checks and Native Shell for parity when both can run equivalent work. Keep startup medians, latency distributions, peak and retained memory, layout counts, native operations and dropped frames separate. Record sample sizes and repeat noisy comparisons before making a claim.

- Use deterministic CI checks for bounded recycled cells, unchanged rows avoiding relayout, released owners and stale callbacks. A faster implementation that changes observable behavior fails.
- Use [list](LIST_PERFORMANCE.md), [editor](../scripts/bench_editor.py) and [bundle](../scripts/bench_bundles.py) workloads for profiling. Offscreen first mount excludes display presentation. Collect real frame timings, IME candidate handling, VoiceOver, Dock, Finder, menu tracking, global shortcuts, live media and login behavior in a separately scheduled interactive session. Leave these unverified until observed.

## Verification cadence

- **During a change** run the smallest failing case, then affected unit tests and dependent TSX/NSHB cases. Regenerate changed declarations with `mise exec -- zig build types`.
- **At a milestone boundary** run the following from the repository root. The upstream-enabled CI includes the normal suite. The scanner and three app probes are separate checks. Report any missing adapter or environment explicitly.

```sh
mise exec -- zig build
mise exec -- zig build test
NSH_ROOT=../native-shell mise exec -- scripts/ci.sh
python3 scripts/upstream_imports.py --root ../native-shell --json .cache/upstream-imports.json
```

See [entry commands](MACOS_PARITY.md#entry-compilation-and-runtime-imports), [type checks](MACOS_PARITY.md#type-compatibility) and [bundle checks](MACOS_PARITY.md#development-bundles). Run the affected app workflows at each increment and all three at product milestones. A change to permissions, storage, ownership, the compiler or the mount pipeline calls for all dependent workflows before declaring success.
