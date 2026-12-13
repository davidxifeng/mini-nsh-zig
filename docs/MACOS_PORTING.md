# Porting and verifying Native Shell on macOS

The [roadmap](ROADMAP.md) sets the order. Use the same application input and user action to compare an observable result with a pinned Native Shell checkout. Keep the reference checkout and the application checkouts read-only. M0 covers isolated replay and per-project checks. The full Mac behavior matrix belongs to M1.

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
python3 scripts/macos_replay.py --json .cache/mac-pilot.json
python3 scripts/macos_replay.py --case desktop/window-open --loader bytecode
python3 scripts/test_macos_replay.py --report .cache/mac-pilot.json
python3 scripts/macos_replay.py --compare .cache/mac-pilot.json --json .cache/mac-repeat.json
```

The scanner and replay share `mac_suites`. Join by `domain/case`. The report's `results` only includes requested cases and loaders. Missing rows are untested. Look at `first_line`, `reason` and individual step statuses on failure. A blocked or failed run exits nonzero. `--compare` tracks selected IDs and loaders, flagging changes to the reference revision and domain files separately from verdict changes. CI writes `.cache/macos-replay.json` when `NSH_ROOT` is set.

### M1 recommendation

Keep the six pilot cases green. Of the other 20 Mac cases, 12 currently link. Start with `home-dir-access`, then the four keymap cases and dialog and sheet focus. These six focus and keymap cases share all 23 key actions. Follow with prop and style checks, touch and layout, and tray simulation. Keep unsupported actions visible. Classify the eight link blockers separately, retaining the first diagnostic even when other dependencies are hidden. This is a plan for M1, with no further cases replayed as part of the pilot.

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

**M0 ends after the six-case pilot.** Leave broad feature work for the next goal.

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
