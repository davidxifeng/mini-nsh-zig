# Porting and verifying Native Shell on macOS

The [roadmap](ROADMAP.md) sets the order. Use the same application input and user action to compare an observable result with a pinned Native Shell checkout. Keep the reference checkout and the application checkouts read-only. The commands below already exist. The consolidated report and replay extensions in M0 and M1 are planned work.

## Baseline

Snapshot of 2026-12-13 with Zig project `8d6a0c4`, Native Shell `e6c09eac4`, Sakura `0bad07a`, LivLiv Studio `fe8fed4` and mymd `aca9c9f`. The [audit](UPSTREAM_IMPORTS.md) records the full upstream revision. All counts refer to these versions and the local native adapters.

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
