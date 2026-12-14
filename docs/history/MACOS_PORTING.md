# 历史记录 · macOS 移植与验证

> 这是截至 2026-12-15 的英文实验日志。版本、命令与结论对应各节当时的环境。请先读[中文指南](../MACOS_PORTING.md)，再按需查阅[历史记录目录](README.md)。

The [roadmap](../ROADMAP.md) sets the order. Use the same application input and user action to compare an observable result with a pinned Native Shell checkout. Keep the reference checkout read-only. Stage application experiments in temporary copies. Commit explicitly requested application fixes in their own repositories. M0 covers isolated replay and per-project checks. M1 accounts for every step of the two Mac scripts. M3 also runs the complete, unmodified domain applications.

## M5 initial qualification

**In progress, 2026-12-15.** One Mac15,3 running macOS 27.0.1 (26A434), arm64, Zig 0.17.1. Reference Native Shell `d9266d3fc`. CI uses real AppKit controls and Metal with hidden windows and prohibited activation. The separately authorized foreground session used dedicated test windows on this Mac. Physical input, VoiceOver speech and on-screen frames still need observation.

### Deployment and desktop follow-up

**2026-12-15, macOS 27.0.1 arm64, SDK 27, Zig 0.17.1.** We recommend keeping the macOS 14.0 build target used by `nsh-cli/src/apple.rs` for the view display link. Prioritize the two newest major releases for interactive qualification (currently 26 and 27). Keep 14 and 15 compatible where practical. No Mac running 14, 15 or 26 was used for this report. A deployment target or a weak import alone cannot establish runtime compatibility.

- Both 14.0 and an experimental 26.0 target built and passed the 218 Zig tests on this host. The 26.0 build also passed CLI, embedding and relocated sample checks. The framework and Sakura bridge retain the original floor. A project can [require a newer system](../CLI.md#shipping-the-result) when essential functionality cannot fall back. Review this choice if the toolchain drops the floor or if a core feature would require two implementations.
- At the 14.0 target Clang found two unguarded uses of `NSAccessibilityHeadingRole`, a macOS 26 global. The executable contained a weak import. As in `nsh-platform-macos/src/access.rs`, both paths use the name `AXHeading` in `738f661`. The build treats unguarded availability diagnostics as errors across all six Objective-C sources. The 18-step accessibility case passed in both TSX and NSHB. This check cannot validate runtime selector strings or third-party binaries.
- Newer features stay available on capable hosts. The cursor path branches on macOS 15. Glass checks the class and interactive setter independently. An app needing a fallback should supply blur or a suitable background. The [AppKit menu change in macOS 27](https://developer.apple.com/documentation/macos-release-notes/macos-27-release-notes) required an explicit image preference. The original item had an image but used automatic visibility. `81586cc` follows `chrome.rs` and sets the preference only when supported, during menu construction.

Run the dedicated foreground probe separately from CI.

```sh
mise exec -- zig build -Doptimize=ReleaseFast
mise exec -- python3 scripts/check_macos_desktop.py --activate
```

- `48fff9d` and `99af177` fixed missing document types and lost cold opens before subscription. `0c5e465` verifies the archive document flag independently of URL schemes. The probe used a unique bundle ID and test extension without changing a default handler. A bundle in the system temporary directory received explicit opens but was absent from the system handler list. `f9370d0` uses a disposable directory inside the checkout cache and verifies the bundle appears in the results from `NSWorkspace`.
- Launch Services delivered a cold document to a listener installed 100 ms late, then two more paths in order to the same window. The active app passed a disabled shortcut, a nested shortcut, native submenu keyboard selection, hiding the last window, a Launch Services reopen, and cancelling ⌘Q. The previous foreground process was restored. Earlier trials without a key window timed out. The final probe waits for the native highlighted item before Return. These observations cover the callbacks used by Finder and the Dock. Physical clicks, drag-to-Dock and visual inspection of Finder's menu remain open.

### Three application development trials

Sakura `021759b`, LivLiv Studio `fe8fed4` and mymd `8a6f431` used staged projects with unchanged application TSX. The four trusted adapters from the [clean local builds](#clean-local-builds) remain necessary. In a temporary copy, list their local dylib paths in [the `zig` section](../CLI.md#zig-extensions) and mark Sakura's additional library as a bridge. Pass `--dependency-root ../livliv-nsh/ext/livliv-nsh-native` for Sakura. Use the settings window descriptor for mymd from the [bundle instructions](MACOS_PARITY.md#development-bundles).

| Staged project | App source diagnostics before → after | Remaining full-project diagnostics in tests |
| --- | ---: | ---: |
| Sakura | 11 → 0 | 91 |
| LivLiv Studio | 21 → 0 | 5 |
| mymd | 3 → 0 | 35 |

- `fc9ca00` matches upstream's dynamic node attributes for custom image views. `b9e067e` resolves declared TSX exports for editor commands. Compare `check --format json` with the original project configuration and a temporary configuration extending `./.nsh/tsconfig.json` that includes `App.tsx`, `src/**/*.ts` and `src/**/*.tsx` and excludes `**/*.test.*` and `**/tests/*`. Keep upstream tests on the original toolchain. Remaining issues include the deferred `nsh/test` driver, missing contextual types and Sakura request fixtures.
- All three passed `build --release` and a `dev --headless --watch-editor` cycle in temporary homes. An invalid dependency edit retained generation 0 with an error overlay and repair mounted generation 1 with the overlay cleared. Sakura used a loopback gateway, mymd a temporary notebook. No app data was migrated.
- Sakura's build now supplies SDK paths for explicit targets. Default and explicit arm64 macOS 14 ReleaseFast bridges matched (`5f226bf1193e`), passed local signature checks and the bridge suite passed 26 tests. A separate upstream `nsh check` ran out of disk space building the Cargo dependency descriptions. The full original Sakura verification loop remains unverified. The Zig packages used prebuilt native adapters.
- With `738f661`, the ReleaseFast CLI (`0686e0d1cde6`) and host library (`99db77bc5fac`) passed strict local signature checks, had no import of the heading constant and reported `minos 14.0`. The three relocated packages passed deep signature checks and all three plists and nine Mach-O images recorded 14.0. The loopback chat, VRM and avatar probes passed. LivLiv passed 34 steps and mymd passed 29 plus 11 after restart.

**Verification boundary.** Upstream-enabled CI built the runtime at `0c5e465` and passed 438 compatibility cases, 252 upstream scripts and nine galleries through both loaders. The availability fix landed during this run. At `738f661` the default build, 218/218 tests, ReleaseFast build, both loader accessibility checks, both embedding orders, signed embedded Counter, relocated interaction probe and the three app bundles passed separately. The full CI suite was not repeated at that revision.

### Active window checks

These are opt-in tests for a supervised session. They launch temporary foreground windows, post keys only to the test process, abort on loss of application activation and check the previous foreground process after exit. CI continues to use hidden windows. See the [interaction checklist](../../tests/macos/interaction/README.md) for manual checks.

```sh
mise exec -- zig build -Doptimize=ReleaseFast
mise exec -- zig build embed -Doptimize=ReleaseFast
mise exec -- python3 scripts/check_macos_live.py --activate
mise exec -- python3 scripts/check_macos_live.py --activate --embed
# Run only with Pinyin already selected. Exit 77 means the control also failed to compose.
mise exec -- python3 scripts/check_macos_live.py --activate --pinyin
```

- **Focus and confirmation, `0215791`.** After Tab, `NshFieldEditor` was first responder while JS still showed an unfocused field. AppKit can wait until the first change to send the delegate's begin-editing notification. Following `nsh-platform-macos/src/text_input.rs`, plain and secure fields now also observe responder entry and end editing. The existing per-field state suppresses duplicates. The original two-window TSX sample passed Tab, programmatically marked text, a screen-space insertion anchor inside the field, AXConfirm, Return, local ⌘K, and panel close and reopen. The first ⇧⌘P shows a nonactivating panel. The second requests focus explicitly. The hidden restart recovered just the two submissions.
- **Embedded events, `2a5e77a` and `62580e3`.** The external host's plain `NSWindow` omitted the standalone window's event routing. With the right field focused, the left view initially missed the wheel and subsequently pinch events. The responder chain now uses the same wheel and transform handlers, with no global monitor. Compare upstream `view.rs` and `input.rs`, particularly `transform_at`. The [active host](../../tests/macos/embed/Live.m) moved Tab focus from AppKit through both engines and back, including a field visit without an edit. Each visit produced one focus and one blur. Local responder events delivered one wheel, a 1.25× pinch and a 15° rotation to the left side, even with the transform updates outside the starting pad. The right side retained focus and its shortcut still worked after stopping the left engine.
- **IME control, `7d8c611`.** The selected `app.qingjian.inputmethod` produced literal `nihao` in both the framework and an ordinary `NSTextField`. The probe returned 77. One interrupted attempt stopped on deactivation. Actual input-method composition, the visible candidate panel and candidate selection remain unverified. VoiceOver and full keyboard access were off. The probes left both settings untouched. No global input was posted.

**Display instrumentation, `2ec4950`.** During the two-window interaction the runtime trace recorded 12 display ticks with a median 5.99 ms since the latest mount and 16 Core Animation completions with a median 0.48 ms since transaction start. The 120 Hz display also delivered 36 host display-link callbacks while two embedded roots each completed 30 animation updates. Intervals averaged 9.53 ms with a maximum of 28.46 ms in that run. Builds were running concurrently. These callbacks check the scheduling paths. They cannot establish frame presentation times, dropped frames or parity with upstream.

### Clean local builds

The [release check](../../scripts/check_macos_release.py) copies the tracked build inputs to empty directories, runs Cargo offline against `vendor/taffy_ffi/Cargo.lock`, then builds the CLI and AppKit library using private Zig local and global caches. It requires the locked Cargo sources to be present locally. Use the same toolchain for both runs.

```sh
RUSTUP_AUTO_INSTALL=0 RUSTUP_TOOLCHAIN=stable mise exec -- python3 scripts/check_macos_release.py --twice
```

**Framework.** The initial archives contained the generated `html5ever` source path, including the random build directory. The check normalizes that root with Rust's `--remap-path-prefix`. It also bypasses shared Cargo target wrappers and rejects reused compiler artifacts. These settings apply to the verification subprocess. Ordinary development builds keep their configured caches.

With runtime sources at `62580e3` and Cargo and rustc 1.100.1, each of two clean runs rebuilt 191 Cargo targets against lock SHA-256 `793eab6ae48c`. All four outputs matched byte for byte between directories. The CLI and library both reported `minos 14.0` and passed local `codesign --verify --strict`. The headless Counter advanced from 0 to 1. The clean-build SHA-256 prefixes were `f0cbc888c278` (Taffy archive), `4e91d824b705` (CLI), `61c8a50e7bd3` (library) and `d8c7ef407594` (header).

**Application adapters.** For each [trusted native extension](../NATIVE.md), start with its generated `.cache/native/<package>/Cargo.toml` and `Cargo.lock`. These manifests refer to the local sources by absolute path. Copy only those two files into an empty temporary workspace, set `CARGO_TARGET_DIR` and `CARGO_BUILD_BUILD_DIR` to its private target directory and set `MACOSX_DEPLOYMENT_TARGET=14.0.0`, `RUSTUP_TOOLCHAIN=stable` and `RUSTUP_AUTO_INSTALL=0`. Run `"$(rustup which cargo)" rustc --locked --offline --lib --message-format=json-render-diagnostics` under `mise exec --` with the profile options below. Reject any fresh artifact from the first pass. Use the `mini_nsh_requires_module_cx` probe from [build_native.py](../../scripts/build_native.py) to select the optional second pass, and supply the resulting libraries to the [bundle checks](MACOS_PARITY.md#development-bundles).

| Adapter | Lock SHA-256 prefix | First-pass targets | Profile | Dylib SHA-256 prefix |
| --- | --- | ---: | --- | --- |
| nsh-zig | `087a513509dc` | 187 | dev | `1c55ddbf8864` |
| sakura-native | `6d9596fb994d` | 202 | dev | `d1f042d9ce83` |
| livliv-nsh-native | `aee44f3a33a9` | 277 | dev | `fd92c898116e` |
| nsh-app-stoatmd | `fca908811cf3` | 581 | release, opt-level s | `8e17af85eae4` |

The dev builds used `-- -Cstrip=none`. Disk pressure interrupted the initial StoatMD experiments. The successful build used `--release` with `CARGO_PROFILE_RELEASE_OPT_LEVEL=s` and `CARGO_PROFILE_RELEASE_STRIP=symbols`. All four builds used private target directories and locked sources. The first StoatMD attempt triggered a Rustup auto-install of 1.85.0. That temporary installation was removed and subsequent builds pinned the existing stable toolchain.

**Sakura bridge.** The unmodified native build still produced `minos 27.0.1` with `MACOSX_DEPLOYMENT_TARGET=14.0.0`. With `-Dtarget=aarch64-macos.14.0` and `--sysroot` alone it failed to find SQLite, AudioToolbox and CoreAudio. The [temporary SDK search paths](#application-and-performance-evidence) produced `877eaf76b3ec` in a clean ReleaseFast build. This first pass used temporary changes. The [follow-up](#three-application-development-trials) verifies the committed Sakura build fix.

**Relocated bundles.** The original TSX revisions below passed again with the four rebuilt adapters and the temporary Sakura bridge. All three plists and all nine Mach-O files reported 14.0. Each relocated bundle passed deep strict local signature verification. Sakura passed desktop, loopback chat, avatar and VRM probes. LivLiv passed 34 steps and StoatMD passed 29 plus 11 after restart. These app builds were checked once. The two-build hash comparison covers the framework only.

**Regression checks, `101af22`.** The default build and Zig test step passed (cached, 218 tests in the last uncached run). `NSH_ROOT=../native-shell mise exec -- scripts/ci.sh` passed all 437 compatibility invocations. The four reports used CLI `bbe6f034b12c` against `d9266d3fc`. TSX and bytecode each passed 252 scripts and nine complete galleries with 4,651 assertions per loader. The separate import audit linked 256/256 samples. The moved, locally signed Counter also passed with embedded library `c9668928b822`. These runs used normal build caches.

One CI run had failed in [the loopback server](../../scripts/http_checks.py). The second stream pull issues `/api/seen` while URLSession is sending a chunk. The server observed the GET before the POST, even though the bytes, cancellation and cleanup checks passed. The fixture now accepts either arrival order within each pair, keeps the two phases ordered and signals only the first chunk of each upload. Normal and deliberately reversed arrival orders passed through both loaders. Production HTTP code is unchanged.

Threaded first offscreen mount, median milliseconds for five fresh pairs per app after warmup, repeating with the build order reversed. Both versions used the same earlier archives and adapters. Run the comparison commands below with `--runs 5` and `b800663` as the baseline.

| App | Items | `b800663` → `101af22` | Repeat, baseline → current |
| --- | ---: | ---: | ---: |
| Sakura | 1,514 | 49.38 → 49.50 | 57.97 → 53.20 |
| LivLiv Studio | 2,393 | 43.84 → 46.60 | 53.57 → 50.87 |
| StoatMD | 296 | 26.80 → 24.13 | 25.25 → 26.65 |

The item counts matched. Timing differences changed direction across runs. These short samples do not establish a speedup or an upstream comparison.

### Deployment and interaction

- **Deployment, `5f7e46d`.** At `3ef7027` both the launcher and the stock Sakura Zig bridge recorded `minos 27.0.1`. All three apps passed local signature verification even though their property lists omitted `LSMinimumSystemVersion`. The default launcher and source extensions now use Native Shell's macOS 14.0 floor from `nsh-cli/src/apple.rs`. The [packager](../CLI.md#shipping-the-result) inspects staged code without loading it. Regression tests cover invalid versions, cache separation, raised minima and incompatible prebuilt requirements.
- **Input, `b800663`.** Compare `nsh-platform-macos/src/text_input.rs` and `tests/accessibility/input_confirm.rs`. A Return during marked input left the text marked. The native cell also failed `AXConfirm`. [InputComposition](../../tests/compat/InputComposition.tsx) and [InputConfirm](../../tests/compat/InputConfirm.tsx) check the live text, event order, submit count, focus, legacy cell action, masked fields and rejection cases through TSX and NSHB. A confirm during composition ends the mark. The next confirm submits once without sending Enter. Logical offscreen focus comes from the corresponding window's engine state.
- **Two windows, `8b8536c`.** [NSH Interaction](../../tests/macos/interaction/README.md) passed signature verification after a move to a Unicode path and after extracting a separate archive. The first 29 steps cover distinct labels, drafts, local key bindings, confirmation, close and reopen. The script inspected the stored JSON and ran three more checks after restart. Only the aggregate count was saved. Both windows use one engine. The fixture is independent of the external host embedding check.
- **Thread diagnostics, `9d4ea33`.** [The Xcode probe](../../scripts/check_macos_text.py) ran `RichText.tsx` on the engine thread with AppKit on the main thread. Main Thread Checker and ThreadSanitizer each saw the initial generation, a failed edit with the previous content retained under the overlay, five successful replacements and shutdown without a diagnostic. This covers the selected workload. The Rust dependency was reused without sanitizer instrumentation.

Zig 0.17.1 failed to build libtsan for an explicit deployment target because the runtime build could not find SDK headers. Its native runtime reported a race reading `NshSyntaxSession._document` after a dispatch handoff. A minimal control using a write before `dispatch_group_async`, worker access and a read after `dispatch_group_wait` reproduced that report with Zig's runtime. Xcode's runtime passed the synchronized control and caught a deliberately unsynchronized write. The probe verifies the loaded Xcode library and enables no race suppressions. The production highlighter is unchanged.

### Application and performance evidence

The original TSX checkouts were Sakura `ddbbf23`, LivLiv Studio `fe8fed4` and mymd `8a6f431`. The [bundle workflow](MACOS_PARITY.md#development-bundles) used ad-hoc signatures, temporary homes and private test data. Each relocated app passed `codesign --verify --deep --strict` and reported minimum 14.0. The four cached Rust adapters had minimum 11.0. Their SHA-256 prefixes were `8765e860ee37` (nsh-zig), `9c72444a4578` (Sakura), `713eb545bbcc` (LivLiv) and `5be31be94445` (StoatMD). For Sakura, a temporary copy of `native-zig/build.zig` added macOS SDK search paths for translation, headers, libraries and frameworks with `-Dtarget=aarch64-macos.14.0 -Doptimize=ReleaseFast`. This produced bridge `bb78c5a5fbf2`. The app repositories were unchanged. See the later [clean dependency checks](#clean-local-builds) for the separate rebuilt artifacts.

- Sakura passed desktop and private tray actions, loopback chat and history, plus sampled avatar, pet and VRM framing, orbit, reset and wave checks.
- LivLiv Studio passed 34 steps with Metal. StoatMD passed 29 then 11 steps with two engines, including a temporary vault write and restart.
- The default build, 218 Zig tests and upstream-enabled CI passed. The CI run at `8b8536c` included 437 compatibility cases, 252 upstream scripts and nine complete galleries through both loaders, with 4,651 gallery assertions per loader. The import audit linked 256/256 samples. After the opt-in diagnostic switch, default builds, tests and relocated fixtures passed again. The ReleaseFast binary matched the CI executable byte for byte.

Threaded first offscreen mount medians in milliseconds, comparing `3ef7027` (`658c9dff0476`) to `b800663` (`9d5d69e6fe1a`). Both executables read the same final archives and adapters. Each series warmed up both builds and alternated 11 fresh process pairs per app. The second series reversed the initial order. Peak RSS is the median of five separate traced launches of the new bundles.

| App | Initial items | Before → after | Repeat, before → after | Peak MiB |
| --- | ---: | ---: | ---: | ---: |
| Sakura | 1,514 | 43.05 → 43.53 | 43.12 → 43.26 | 98.22 |
| LivLiv Studio | 2,393 | 41.11 → 39.06 | 37.37 → 37.31 | 174.73 |
| StoatMD | 296 | 22.21 → 21.98 | 20.79 → 20.73 | 90.17 |

Mount counts were stable. The timing differences varied across series. No sustained slowdown was evident. This measures the Zig revision change only. Native Shell parity and display-frame timings remain open.

### AppKit host embedding

**Passed offscreen on the first Mac, 2026-12-14.** Same machine and reference as above. At `fbb2397`, `mise exec -- zig build embed` failed with `no such step`. See the [host guide](../EMBEDDING.md) and the [external Objective-C client](../../tests/macos/embed/Host.m). The upstream references are `crates/nsh-platform-macos/src/app.rs`, `src/surface.rs` and `tests/native/multi_view.rs` at `d9266d3fc`. We ported the geometry and ownership assertions into a nonactivating host. The upstream test presents a window and was left unexecuted.

- `4bcf7bc` added the optional dylib and public header. Two plain roots in a 560 × 760 panel filled their respective 520 × 582 and 520 × 80 frames. The shorter view started at 260 × 300. The JS viewport tracked the change. The host ran its own loop and retained its window, content view, delegates and menu.
- `69cc4c1` checked both reload and stop orders with identical node IDs, shortcut declarations and storage keys. A failed replacement showed an overlay only in its own root. The sibling remained editable. A successful replacement disconnected old fields and buttons. A surviving view resized and accepted input after the other stopped. Reopening both stores recovered their respective final values. Weak references cleared on release. The panel stayed hidden with prohibited activation. The checks covered native responder ownership inside that panel, accessibility actions and field delegate calls. The final client also sends mouse events directly to the target control.
- At `69cc4c1`, stopping from `NSViewFrameDidChangeNotification` during a mount twice terminated the release host with `SIGSEGV`. The instrumented build passed the original reproducer. `06ae616` keeps active mount and display passes alive through their return, defers a nested drain and rejects reloads as soon as stop begins. The external test now asserts the lifetime inside and after the notification. Clang also confirmed that a combined declaration had made `pointerRoot` a strong reference. Both root references are now weak.
- `5f67233` releases the private archive index after evaluation. QuickJS reads the bytecode during load. Mounted assets retain their backing store, and paired standalone engines keep their shared archive. Main Thread Checker and Xcode ThreadSanitizer passed the external host workload. The sanitizer build targets the local system and reuses uninstrumented Rust dependencies. Neither run establishes physical keyboard, IME, VoiceOver, gesture or display timing parity.
- `86d7747` linked the [original Counter client](../../tests/macos/embed/Counter.m) with a nested `@rpath/libmini_nsh.dylib`. The library recorded `minos 14.0`. The host and library were ad hoc signed, relocated to `移动 空間.app` and passed `codesign --verify --deep --strict`. Direct launch of the moved executable loaded the unmodified multi-module example and exposed `Count: 0`.

**Two-view ReleaseFast measurements.** The same client measured from creating the first view until both roots had the expected frames, storage labels and viewport. The hidden run loop is included. Each process then ran both lifecycle orders and the reentrant stop test. Each cell below is a median of 11 fresh processes per build. Two series reversed the order of the build groups. The pre- and post-change dylib SHA-256 prefixes were `51d9fee054bb` and `924a14f2d9f6`.

| Metric | `06ae616` → `5f67233`, new build first | Repeat, old build first |
| --- | ---: | ---: |
| Both ready, ms | 16.77 → 16.50 | 16.40 → 16.63 |
| Resident at ready, MiB | 48.36 → 48.41 | 48.38 → 48.33 |
| Whole host peak, MiB | 63.11 → 62.09 | 63.34 → 61.89 |

The peak declined in both samples. Initial RSS and timing varied in both directions. This measures two Zig revisions. It excludes display presentation and provides no performance comparison with Native Shell.

```sh
mise exec -- zig build -Doptimize=ReleaseFast
mise exec -- zig build embed -Doptimize=ReleaseFast
mise exec -- python3 scripts/test_embed.py --runs 11
mise exec -- python3 scripts/test_embed_bundle.py
mise exec -- python3 scripts/test_embed.py --checker
mise exec -- zig build embed -Dtsan -Dstrip=true -Dskip-cargo=true -p .cache/m5/tsan
mise exec -- python3 scripts/test_embed.py --tsan --prefix .cache/m5/tsan
```

For the earlier library, build `embed` at `06ae616` with `-Doptimize=ReleaseFast -p <prefix>`. Pass `--prefix <prefix>` to the current test runner with the current CLI. Run each version once before collecting measurements.

**Regression checks.** The default build, 218 Zig tests and `NSH_ROOT=../native-shell mise exec -- scripts/ci.sh` passed. The external lifecycle client runs in CI. The signed Counter host ran separately. The four upstream reports at `86d7747` recorded CLI SHA-256 prefix `53e4c258663e`. All 437 compatibility invocations passed. Both source and bytecode passed 252 scripts and nine complete galleries, with 4,651 gallery assertions per loader. The separate import audit linked 256/256 samples.

The three existing [application bundles](#application-and-performance-evidence) retained their initial counts against `b800663` with the same archives and adapters. Sakura mounted 1,514 items, LivLiv Studio 2,393 and StoatMD 296. This was a startup smoke test with one warmup and three pairs during CI. Full product workflows were outside this increment.

### Reproduce the M5 checks

Use a local diagnostic prefix. The native sanitizer build below reuses the Cargo library from the default build. Run [the bundle commands](MACOS_PARITY.md#development-bundles) before the timings and set `before` to a saved ReleaseFast executable from `3ef7027`.

```sh
mise exec -- zig build
mise exec -- zig build test
NSH_ROOT=../native-shell mise exec -- scripts/ci.sh
mise exec -- zig build -Doptimize=ReleaseFast
mise exec -- python3 scripts/upstream_imports.py --root ../native-shell --json .cache/upstream-imports.json
mise exec -- python3 scripts/check_macos_text.py
mise exec -- zig build -Dtsan -Dstrip=true -Dskip-cargo=true -p .cache/m5/tsan
mise exec -- python3 scripts/check_macos_text.py --tsan --bin .cache/m5/tsan/bin/nz
after=zig-out/bin/nz
mise exec -- python3 scripts/bench_bundles.py "$apps" --compare "$before" "$after" --runs 11
mise exec -- python3 scripts/bench_bundles.py "$apps" --compare "$after" "$before" --runs 11
mise exec -- python3 scripts/bench_bundles.py "$apps" --runs 5
```

**Still open.** Schedule [manual checks](../../tests/macos/interaction/README.md) and the [live system workflows](#native-and-performance-checks). Verify actual IME candidates, VoiceOver navigation, physical gestures and display presentation. The active probes use local synthetic events. The current scope defers the second Mac, actual installation on macOS 14, Developer ID signing, notarization and Gatekeeper distribution. Local signature and deployment metadata checks remain in scope.

## CLI phase 1 acceptance

The [macOS project workflow](../CLI.md) passed on 2026-12-14. Host and reference versions match [M4.1](#m41-acceptance). Before this series, `init` and `run` failed with `InvalidArguments` and `check App.tsx` treated the file as a directory.

- **Project lifecycle.** `e65a9b0` and `e89238c` follow `nsh-cli/src/{init,entry,check}.rs` and `nsh-bundler/src/app_dir.rs` for scaffolding, manifest entry selection and the incremental TypeScript cache. The [CLI tests](../../scripts/test_cli.py) initialize outside the checkout, preserve user files, resolve a nested entry, break an imported module, observe the overlay on the old tree and recover on the next edit. Repeating plain `init` on a mixed project initially erased the 84-byte native declaration. `4f31cae` preserves it without running any existing native build.
- **Build and package.** `92933ea` and `949e0dc` take the project metadata and bundle layout from the workflows in `nsh-cli/src/{build,package}.rs`. The Zig host links and emits the same QuickJS graph, publishes NSHB atomically and signs the staged app. A missing export leaves the previous archive usable. The original `examples/keyboard-capture` in a temporary copy passed `check`, `run` (Count 0 → 1), `dev --headless`, `build --release`, archive replay and `package --target macos`. The moved app started after deletion of the source copy.
- **Native lifecycle.** `5e2fe97`, `b3de45c` and `c76137b` implement manifest-driven Zig builds, native declarations, watch recovery and detached libraries. The restart boundary follows the native-change path in `nsh-cli/src/dev.rs`. A failed preflight left the old app alive. Correcting the Zig source caused one restart. The mixed project tested a cache hit, source invalidation, a type mismatch (TS2345), number, boolean, Unicode string and void calls, a `build.zig` project and relocation. Replacing a companion library failed with `NativeLibraryChanged`. The low-level loader required manual registration.
- **Adapter declarations.** `a522367` fixes a TS2307 failure with Sakura's prebuilt `nsh-zig` adapter. A real adapter provides TypeScript exports without an ambient wrapper. The SDK and CLI now use that convention, as in [build_native.py](../../scripts/build_native.py). With only the two dylibs in a temporary project, the CLI generated declarations, checked the TSX file and loaded the bridge from the project directory, detached `.nsh-libs` and packaged `Contents/Frameworks`. All three reported dynamic mode and ABI 1. The latter two ran after deletion of the source project.

The default build, 211 Zig tests, TypeScript contracts and upstream CI passed at `a522367`, including the bridge regression. All four replay reports matched the ReleaseFast executable used for the timings below. The 434 compatibility runs and the original 252 applicable scripts across nine galleries remained green. Isolated replay and complete galleries each retained 4,651 assertions per loader. CI at `c76137b` also exercised the optional app adapters. mymd passed 22/22 and Sakura passed 7/7 framework checks. LivLiv kept one layer and released all handles over ten swaps per loader. Studio recovered from the failed edit. The upstream run at `4f31cae` passed after the initialization fix.

### CLI costs

ReleaseFast `a522367` was 15,389,008 bytes (SHA-256 prefix `2ac4829b0e48`), up 132,224 bytes from M4.1. Timings are median wall-clock milliseconds including process launch on the same machine. Each series used one warmup per case, alternating case order and separate temporary copies of `keyboard-capture` for the Zig CLI and installed `nsh 0.9.0 (24aaed6)`. Both used TypeScript 7.0.2.

| Command or workflow | `4f31cae` (21 runs) | `a522367` (21 runs) |
| --- | ---: | ---: |
| Low-level `--tsx` headless | 20.06 | 21.27 |
| `run` headless | 20.31 | 19.55 |
| `--check-imports` followed by `--compile` | 21.53 | 20.20 |
| `build` | 10.66 | 10.23 |
| Incremental `check` | 29.66 | 30.00 |
| `check` followed by `build` | 39.85 | 39.81 |
| `nsh check` | 54.46 | 52.45 |
| `nsh build` | 34.19 | 34.94 |
| Zig template, cached `run` and one press | 18.99 | 17.91 |

`build` produced byte-identical NSHB to the two-process flow in both series. The upstream build includes an advisory type check for configured projects and emits different artifacts. At `a522367`, Zig's `check` followed by `build` used two processes and took 4.87 ms longer than `nsh build`. A type error fails the explicit check. Plain `build` and `package` only validate runtime imports and compilation. Initializing the Zig template in a fresh directory, compiling its native module and generating declarations took 4.57 and 4.98 seconds. The system compiler cache was left intact. The cached case checked `[zig] hit` and the counter value. No timing is a frame-rate or physical-window measurement.

Run the [M4.1 build and CI commands](#reproduce-m41-acceptance) through the ReleaseFast build. Set the four plugin variables to include the application checks. To run only the extra bridge regression with the CLI suite, supply `NSH_ZIG_PLUGIN` and `SAKURA_LIBRARY`. For the CLI suite and [timings](../../scripts/bench_cli.py) alone, use the following from the repository root.

```sh
mise exec -- zig build -Doptimize=ReleaseFast
NSH_ROOT=../native-shell mise exec -- python3 scripts/test_cli.py
tsc="$HOME/Library/Caches/mini-nsh-zig/typescript-7.0.2-darwin-arm64/lib/tsc"
NSH_ROOT=../native-shell mise exec -- python3 scripts/bench_cli.py --reference nsh --tsc "$tsc" --runs 21
```

**Scope.** The tests use headless and nonactivating offscreen hosts with temporary project directories. Native reload replaces the host process after shutdown and resets in-memory state. The embedded SDK covers synchronous functions. Interactive focus, Developer ID signing, notarization and deployment to a second Mac remain outside these results.

## M4.1 acceptance

The [four frozen exit checks](../ROADMAP.md#m41-frozen-exit-checks) passed on 2026-12-14. The host was arm64 macOS 27.0.1 with Zig 0.17.1. The source reference was Native Shell `d9266d3fc` and the installed SDK was `nsh 0.9.0 (24aaed6)`. The [backlog](../BACKLOG.md) separates follow-up work from these results.

1. **Compiler and bindings.** `510f19e` replaced in-band markers with byte offsets, shared the lowering scanner and folded expression metadata on the stack. [ExprFold](../../tests/compat/ExprFold.tsx) originally failed on a reserved enum key. It exercises postfix arithmetic, comparisons, TS erasure, namespace exports, optional refs and mixed objects. The `for ... of` annotation is an intentional transpile-only input that TypeScript diagnoses. [Unit tests](../../src/root.zig) check embedded NUL, mapped locations, tracking through wrappers, closure boundaries, self-writes, cleanup and exceptions. QuickJS borrows the first callback, retains only a binding with dependencies, cleanup or a child owner, then flushes the batch. The first upstream replay exposed an uncaught initial binding error. `1210b65` routes it through the active scope. [Boundary](../../tests/compat/Boundary.tsx) and the original `core-error-boundary` passed 23 and 13 steps per loader.
2. **Apple lifetime.** `763fe77` revokes callbacks on the main thread before joining the engine. A queued drain retains a delegate whose surface is cleared at shutdown. Detached editors stop notifications and timers. Engine turns and native worker calls drain autoreleased objects. [EditorDetach](../../tests/compat/EditorDetach.tsx) removes and remounts the editor during scrolling and exits with a pending gesture. The run also covered threaded first mount, streaming, audio and CoreText. Each [TextKit 1 measurement](../../src/platform/apple/rich_text.inc) owns its storage, layout manager and container, disables background layout and shares only immutable strings and value geometry. This limits cross-thread access. M5 must still check AppKit thread affinity with Main Thread Checker and TSan during concurrent measure, reload and close. No CoreText migration was made.
3. **Runtime ownership.** `e925001` covers reentrant native release, JSON buffer termination, list render callbacks, handler and image cancellation, failed commits, selection holds, storage retry and paired windows. [Plugin tasks](../../src/js/plugin_tasks.zig) cancel queued payloads and wait for callbacks already running before context close. A forced main drain inside cancellation initially ran one of three pending callbacks. `d651841` reserves all three for cancellation. The [native callback](../../scripts/native_callbacks.py) and [paired window](../../scripts/native_apps.py) checks exercised reload rollback, replacement and two-engine close. A child can close its own channel without application-wide privileges.
4. **Public declarations.** `6c1d98c` fixes [SDKCalls](../../tests/compat/SDKCalls.ts) failures for `ImageStyle`, input font fields and shared SVG styles. The [macOS comparison](../PUBLIC_CONTRACTS.md#macos-application-scope) covers 572/572 style entries, 1,076/1,076 application method names and 1,844/1,844 events. The 88 missing macOS prop entries represent 24 names. The report counts 371 unmatched non-macOS props and 111 `nsh/test` methods separately. Declaration counts do not prove native rendering or overload parity.

### M4.1 final regression and cost

At `1210b65` the default build, 211/211 Zig tests, strict TypeScript checks and upstream-enabled CI passed, including 434 compatibility runs, threaded startup, offscreen AppKit and the iOS Simulator compile check. All four replay reports identify the same ReleaseFast executable (SHA-256 prefix `c3efdb361349`). Each loader passed 27 Mac and 225 shared scripts, with four platform exclusions. Each executed 4,651 assertions in 5,755 isolated steps and again in 6,007 steps across nine galleries. Mutated negative controls failed at the expected steps.

Using the local adapters, mymd passed 22/22 notebook and reload checks and Sakura passed 7/7 framework checks. LivLiv retained one layer and released all handles after ten model swaps per loader. Studio kept generation 0 through a failed reload and advanced to 1 on recovery. These runs used private data, local services and headless or nonactivating offscreen surfaces. They do not qualify physical input, permissions on a clean machine, signed distribution or the full Sakura product suite.

**Same-machine comparison.** The baseline is `1526b96` (SHA-256 prefix `bde60f65374a`), the runtime at `b93a17a`. The [compiler comparison](../../scripts/tsx/compare.py) uses 300 timed compilations per module after warmup, including source locations.

Both Zig revisions compiled 13/13 local modules, 32/32 upstream modules, 16/16 syntax probes and the 1,000-row synthetic module. The reference bundler with Oxc 0.153.0 rejected `RuntimeTypes.tsx` and passed the other positive cases. Both rejected the mismatched tag. For the malformed expression, Zig still emits invalid JS caught at the JS parsing stage while the reference rejects the TSX. Building the reference library emitted a warning from `rust-objcopy` about missing `libLLVM.dylib` during debug symbol stripping. The library built and ran.

| Module, p50 µs | Before | Final | Reference | Seven paired runs, before → final |
| --- | ---: | ---: | ---: | ---: |
| Counter | 46 | 46 | 138 | 39 → 38 |
| Tasks | 42 | 39 | 158 | 42.5 → 39 |
| Showcase | 35 | 33 | 149 | 35 → 33 |
| core-reactive | 19 | 17 | 81 | 19 → 17 |
| Synthetic Rows | 310 | 322 | 1,578.5 | 317 → 323 |

The first three columns use the two `compare.py` reports. The median across the 13 local p50 values fell from 12 to 11 µs. For the last column, save `.cache/tsx-comparison/driver` from each revision and run each driver with `<module.tsx> 300` seven times, alternating which binary runs first. Take the median of the seven per-process medians. The three examples met the 30–40 µs range in this paired comparison. Counter exceeded 40 µs in the single reports. The large synthetic module took 1.9% longer in paired runs.

| Median unless noted | `1526b96` | `1210b65` |
| --- | ---: | ---: |
| ReleaseFast executable (bytes) | 15,256,464 | 15,256,784 |
| Static forwarding, effect slots | 8,193 | 1 |
| Static forwarding, peak RSS (MiB) | 86.141 | 81.000 |
| 1,000-row project compile (ms) | 1.768 | 1.791 |
| 1,000-row first mount (ms) | 24.231 | 23.623 |
| Pool scroll median / p95 (µs) | 13 / 15 | 13 / 15 |
| Steady scroll p95 (µs) | 1 | 1 |
| EditorLarge first offscreen mount (ms) | 23.575 | 23.367 |
| Full edit TSX / NSHB peak (MiB) | 60.219 / 59.141 | 60.266 / 59.250 |
| 512 rich edits, dispatch (ms) | 19.584 | 19.011 |
| 16,384 branch / keyed row replacements, peak (MiB) | 21.625 / 22.094 | 21.594 / 22.047 |

The [static forwarding test](../../scripts/tsx/forwarding.py) alternates seven runs of 4,096 prop/text pairs and checks the last row. The slot count is the high-water mark of the QuickJS callback table. The unit test separately counts effects still attached to the owner. The 5.141 MiB peak reduction applies to this workload. Full editor peak RSS rose by up to 0.109 MiB. The template still emits two operations and a 36,030-byte archive. Steady scrolling produced no new nodes, cell layouts or mount items. The template, list, editor and reactive runs used 20, 10, 9 and 5 samples respectively. These are local comparisons, with no hard timing threshold in CI.

### Reproduce M4.1 acceptance

Set `previous` to the archived ReleaseFast executable from `1526b96`. Build the [native adapters](../NATIVE.md) first and set the four plugin paths below to those artifacts. Keep the standard `NSH_ROOT` gate for a framework-only run. The [public comparison](../PUBLIC_CONTRACTS.md#reproduce) has its own SDK and namespace probe.

```sh
mise exec -- zig build
mise exec -- zig build test
export MYMD_PLUGIN="$PWD/.cache/native/nsh-app-stoatmd/nsh-app-stoatmd.dylib"
export NSH_ZIG_PLUGIN="$PWD/.cache/native/nsh-zig/nsh-zig.dylib"
export SAKURA_PLUGIN="$PWD/.cache/native/sakura-native/sakura-native.dylib"
export LIVLIV_PLUGIN="$PWD/.cache/native/livliv-nsh-native/livliv-nsh-native.dylib"
NSH_ROOT=../native-shell mise exec -- scripts/ci.sh
mise exec -- zig build -Doptimize=ReleaseFast
mise exec -- python3 scripts/native_callbacks.py .cache/native/nsh-callback-probe-0-9-0/nsh-callback-probe-0-9-0.dylib
mise exec -- python3 scripts/native_apps.py "$MYMD_PLUGIN" --windows-only
NSH_ROOT=../native-shell mise exec -- python3 scripts/tsx/compare.py
python3 scripts/tsx/templates.py "$previous"
python3 scripts/tsx/forwarding.py "$previous"
python3 scripts/tsx/lists.py "$previous"
python3 scripts/bench_reactive.py --baseline "$previous"
python3 scripts/bench_editor.py --memory --baseline "$previous" --runs 9
python3 scripts/bench_editor.py --rich --baseline "$previous" --runs 9
```

## M4.1 progress

The [public comparison](../PUBLIC_CONTRACTS.md) tracks the current runtime. The M4 results below are the entry baseline.

- **Buffer.** [BufferAllocation.tsx](../../tests/compat/BufferAllocation.tsx) covers the four missing static methods, constants, zeroed unsafe allocations, partial pattern fills, view boundaries, truncation without padding and catchable allocation failures. Like `nsh-js/src/standard/bounds.rs`, each allocation is capped at the lower of the configured VM limit and 1 GiB, with 1 GiB for an unlimited VM. QuickJS zeroes new typed arrays. Concatenation sizes the result before copying. Standard module exports now cover 5/5 names. This does not establish prototype parity.
- **Reference differences.** LLRT declares `MAX_LENGTH` as `u32::MAX`. The installed `nsh 0.9.0` probe reports the signed value `-1`. Zig exposes the unsigned value `4294967295`. Neither is the per-VM allocation limit. Zig also retains its existing `base64url` encoding extension.
- **Random data.** [RandomBytes.tsx](../../tests/compat/RandomBytes.tsx) exercises the global, default and named imports, both integer ranges, offset views, quota, callback order and failed writes. The same fixture passes in `nsh test`. One numeric argument to callback-based `randomFill` is a byte count in LLRT, even though its SDK calls it an offset. The synchronous operation takes an offset. The new [global fixture](../../tests/compat/CryptoGlobal.tsx) checks lazy installation, invalid ranges and DOM exception names on Zig. The installed reference rejects invalid views and quota overruns with a generic initialization error. Zig uses the two DOM errors from LLRT source.
- **Cost and scope.** The VM installs crypto on demand. Native randomness fills the destination view in place. Integer sampling rejects incomplete ranges before taking the remainder. The M4 `Crypto.tsx` archive still imports `sha256` and `randomUUID` directly from `nsh:rt`. Keep these bindings to the same native functions. The first increment reached 9/18 for `crypto` and 33/52 for globals. The [next comparison](#m41-framework-contracts) covers the remaining names.

### M4.1 first comparison

Runtime `5a525b9` passed 201/201 Zig tests and [upstream-enabled CI](#reproduce-m4) on the same Native Shell checkout as M4. Each loader passed 27 Mac and 225 shared scripts in isolation and all nine domain apps. No new case file had TypeScript diagnostics unique to Zig. The M4 ReleaseFast binary produced a detached `Crypto.tsx` archive that passed on both builds.

Using the [M4 performance commands](#reproduce-m4) with the M4 ReleaseFast executable as baseline, compare `cda4d84` → `5a525b9` on the same Mac.

| Measurement | M4 | M4.1 first increment |
| --- | ---: | ---: |
| CLI bytes | 16,859,952 | 16,860,128 |
| Large editor first offscreen mount, median of nine runs in each set (ms) | 23.370 / 23.794 | 23.449 / 23.926 |
| Peak RSS on those runs (MiB) | 65.344 / 65.609 | 65.625 / 65.594 |
| Pooled list scroll median / p95 (µs) | 12 / 13 | 12 / 14 |

Both list runs created four nodes, laid out two cells and emitted 5,018 items for 100 scrolls. No outer layouts ran. The editor samples show no consistent RSS reduction. The CLI file grew by 176 bytes after alignment. `xcrun size -m` shows 1,312 additional bytes of `__TEXT,__text` and 8,676 of `__TEXT,__cstring`. For the earlier M3 → M4 growth the largest increases were code (+3,741,836 bytes), read-only constants (+1,524,016) and `__LINKEDIT` (+884,736). These file sections identify where to investigate size savings. They do not measure live allocations.

### M4.1 framework contracts

At `91f295a` all 506 reference names were present across 19 module namespaces and the global probe in both loaders. Zig also exposed 46 names outside those reference sets. The [comparison](../PUBLIC_CONTRACTS.md) counts methods on host-created prototypes even when there is no public constructor. That accounts for five existing `AbortSignal` members. Of 1,076 callable application SDK members, 1,004 match by owner and name. Of the 72 differences, 43 concern `dispose`. Inspect resource ownership and behavior before porting those methods. The separate `nsh/test` tool surface has 111 unmatched methods. These counts exclude signature mismatches and do not establish behavior.

- **Hashes and keys.** [Hash](../../tests/compat/Hash.tsx) checks incremental views, finalization, constructor aliases and CRC snapshots. Native Shell's LLRT hash provider informed the algorithm mapping. The Zig bridge stores a fixed-size state per hash in the VM allocator and clears it on finalization or collection. [WebCrypto](../../tests/compat/WebCrypto.tsx) covers SHA digests, HMAC, key usage, extraction and verification. This increment covered raw keys. [HMAC key formats](#m41-stream-ownership-reloads-and-hmac-keys) were added later. The installed `nsh` panicked on HMAC-MD5. [Crypto](../../tests/compat/Crypto.tsx) checks that case against a known result on Zig.
- **Streams.** [The replay script](../../scripts/test_standard_streams.py) takes six JS bodies and expected logs directly from `crates/nsh-js/tests/web.rs` at `d9266d3fc`. Run `python3 scripts/test_standard_streams.py --root ../native-shell` after a build. Zig passed 6/6 as TSX and 6/6 after removing the source. With `--reference` the installed `nsh 0.9.0 (24aaed6)` passed five. Its text encoder lost the pending high surrogate across empty chunks. Zig matches the pinned source on that case. [Streams](../../tests/compat/Streams.tsx) adds transferred views and sink failure. HTTP and Blob use the same reader machinery. The denied-upload fixture sets a zero high water mark to separate producer prefetch from reads initiated by the transport.
- **Control flow and editing.** [ControlValues](../../tests/compat/ControlValues.tsx) uses `If` and `Each` as component values and verifies keyed row identity after reordering. The 17 new editor commands reuse the document index, persistent tree rewrites and transaction history. [RichMarks](../../tests/compat/RichMarks.tsx), [RichDelete](../../tests/compat/RichDelete.tsx) and [RichLists](../../tests/compat/RichLists.tsx) exercise selection, marks, metadata, range movement, undo and list structure. All three passed in the installed CLI and both Zig loaders. Nested list conversions reproduce the four selection ranges in `nsh-base`'s `toggle_list_converts_every_level_of_a_nested_list`. Custom schemas, arbitrary cross-container cuts and all combinations of plugins remain unverified.
- **Regression checks.** The default build, 201/201 Zig tests and upstream-enabled CI passed. Both loaders passed all 27 Mac and 225 applicable shared scripts, in isolation and in the nine domain apps. Each mode checked 4,651 assertions per loader. The four platform exclusions are unchanged. UI checks used headless or offscreen hosts. The iOS Simulator check only built the target. Optional application adapter suites were outside this run. The SDK comparison of 256 case sources found 213 clean files, 31 with diagnostics only on the installed SDK, 12 on both and none unique to Zig. This comparison uses the default SDKs. The result can also reflect permissive declarations.

### M4.1 release measurements

The first change removes Mach-O local symbols from the installed executable, leaving the cached linker output alone. On the same input the file shrank from 16,958,976 to 15,089,808 bytes. `xcrun nm -gUj` returned the same 2,663 defined external symbols, `codesign --verify` passed and the M4 Crypto archive still ran. This change by itself showed little RSS difference. Use `-Dstrip=false` for local symbols and DWARF.

The second change follows the source-only stripping mode in `nsh-js/src/bytecode.rs`. Each embedded function previously retained a separate slice of JS source. The module resolver now marks framework modules for `JS_WRITE_OBJ_STRIP_SOURCE`. It keeps line information and leaves user and package functions untouched. Framework functions show `[native code]` in `toString()`. With that change alone the large editor archive fell from 1,451,404 to 532,203 bytes and median peak RSS from 65.328 to 62.969 MiB. Both runtimes loaded both archives and ran the fold check.

Use the [M4 commands](#reproduce-m4) with the `5a525b9` ReleaseFast binary as baseline and `91f295a` as the current build. Compile `tests/compat/EditorLarge.tsx` on each for archive size. The two editor sets below each used nine interleaved runs per build after warmup.

| Measurement | First M4.1 build | Current |
| --- | ---: | ---: |
| Installed CLI bytes | 16,860,128 | 15,089,808 |
| Large editor NSHB bytes | 1,415,876 | 532,652 |
| Peak RSS (MiB) | 65.625 / 65.625 | 63.078 / 63.047 |
| First offscreen mount (ms) | 23.814 / 23.965 | 24.279 / 23.747 |
| Pooled list median / p95 (µs) | 12 / 14 | 12.5 / 14 |

The CLI shrank 10.5% and the editor archive 62.4%. First mount varied in both directions. The 100-scroll workload again created four nodes, laid out two cells and emitted 5,018 items with no outer layout. Steady scrolling created no nodes and performed no cell layouts. Peak RSS remains above the M3 measurement.

### M4.1 application SDK methods

On 2026-12-14 the [comparison](../PUBLIC_CONTRACTS.md) found 506/506 namespace names in both loaders and 1,076/1,076 declared application methods by owner and name, up from 1,004. The reference checkout is `d9266d3fc`. The installed CLI and its generated types are `nsh 0.9.0 (24aaed6)`. The separate `nsh/test` driver still has 111 unmatched methods. Of 256 case files, 213 checked cleanly with both SDKs, 31 reported diagnostics only with the installed SDK, and 12 reported diagnostics with both. The check allows differences in signature precision. Reproduce with the command in the [comparison](../PUBLIC_CONTRACTS.md).

- [RichRef](../../tests/compat/RichRef.tsx) reads snapshots on demand, rejects an invalid document without changing the revision, replaces the document with undo support and checks selection, insertion and read-only behavior. View restrictions compose with session editability. [RefFocus](../../tests/compat/RefFocus.tsx) exercises focus and blur requests through the host, including a stale blur. The event sequence was `AaBbRrRr` in the installed CLI and both Zig loaders. Custom plugin state in `stateJson` and real foreground responder transitions remain unverified.
- Of 43 disposal differences, 36 came from built-in extension classes. The instance prototype owns disposal. Calling `configure` returns a disposable object. [HandleDispose](../../tests/compat/HandleDispose.tsx) checks idempotent disposal and continued editing with installed definitions. The seven other owners cover extension, schema, plugin, node view, toast, socket and child handles. [TCP](../../scripts/tcp_checks.py) and [process](../../scripts/process_checks.py) exercise pending operations. Releasing the public process handle leaves exit delivery and the background reader's 8 MiB line limit in force.
- [DockCommands](../../tests/compat/DockCommands.tsx) moves a panel without losing its counter or reporting removal, retains the width of an empty dock, inserts without activation and splits adjacent slots in one row. [ScrollEnd](../../tests/compat/ScrollEnd.tsx) resolves requests after layout in call order. The installed CLI returned `300/300` and `300/40`. Zig follows `scroll_end_offset` in the reference checkout including trailing insets, yielding `310/308` and `310/40`.
- [CanvasEllipse](../../tests/compat/CanvasEllipse.tsx) checks both path forms and conic gradients. Quartz reuses 360 wedge colors per drawing. [CanvasImage](../../tests/compat/CanvasImage.tsx) draws bundled, density-qualified and inline raster images and compares a cropped offscreen PNG with a reference made from solid rectangles. Resident images can also come from the image cache. The recorder copies each source once per drawing. Repaint reuses the image and fixed crops. Uncached network requests, SVG rasterization and live blob URLs remain outside the check.
- The installed `nsh test` passed RichRef, RefFocus, HandleDispose, DockCommands, CanvasEllipse and the regular drawing callback of CanvasImage. Its headless host rejected offscreen export. The PNG comparison ran on Zig only. The installed SDK lacks the `If` export used by [WebView](../../tests/compat/WebView/App.tsx), so the reference message probe used a single mounted view. Zig exercised view permissions, escaped strings and stale refs. Actual message delivery inside a live WKWebView remains unverified.

The 1,251 missing prop entries include platform-specific declarations and inherited members. Of the 307 missing component-event pairs, 290 are ten repeated event names on the same 12 base controls and 17 plot components. Another 13 are `onWheel`. The other four are `onSelectionChange`, `onPreviewPress`, `onPasteFiles` and `onTableMenu`. This makes event forwarding and actual target selection a higher priority than adding declarations individually. Check whether each control even has a host that can receive the event.

At `b00c597`, `mise exec -- zig build`, `mise exec -- zig build test` and `NSH_ROOT=../native-shell mise exec -- scripts/ci.sh` passed. The run covered 201 Zig tests, 27 Mac scripts and 225 shared scripts. Both loaders passed the individual scripts and all nine galleries with 4,651 assertions per loader in each mode. Four platform exclusions are unchanged. UI runs used headless or offscreen hosts, including the nonactivating threaded startup check. CI also built the iOS Simulator target. Optional application adapter suites were outside this framework run.

### M4.1 process memory

On macOS arm64, build ReleaseFast with Zig 0.17.1. Save the previous `91f295a` CLI as `$previous` and the M3 release as `$m3`. Run each comparison from the repository root. The [benchmark](../../scripts/bench_editor.py) reads peak resident memory from separate fresh processes. These measurements overlap and cannot be added.

```sh
mise exec -- zig build -Doptimize=ReleaseFast
python3 scripts/bench_editor.py --baseline "$previous" --memory --runs 9
python3 scripts/bench_editor.py --baseline "$m3" --memory --runs 9
python3 scripts/tsx/lists.py "$previous"
```

Two nine-run comparisons of `91f295a` and `caacca0` after warmup gave the following medians. The later process reader fix in `b00c597` keeps the same CLI size. The large editor archive remained byte-identical after that fix. The M4 Crypto archive still loaded and `codesign --verify` passed. Debug builds skip the extra Apple local symbol stripping step because the debug link layout can be incompatible with `strip -x`.

| Measurement | Previous | With application methods |
| --- | ---: | ---: |
| Installed CLI bytes | 15,089,808 | 15,106,784 |
| Large editor NSHB bytes | 532,652 | 539,531 |
| TSX full edit peak MiB | 63.219 / 63.125 | 63.406 / 63.078 |
| NSHB full edit peak MiB | 59.000 / 59.016 | 59.047 / 59.094 |
| First offscreen mount ms | 24.288 / 22.908 | 24.012 / 22.741 |
| Pooled list median / p95 µs | 12 / 12 | 12 / 13 |

The list still created four nodes and laid out two cells over 100 scrolls, with 5,018 items and no outer layout. Steady scrolling produced zero nodes, cell layouts and mount items. The editor timings do not show a consistent regression.

The M3 comparison below uses nine alternating runs after warmup. Both tiny projects mount only `<Text>ok</Text>`. One adds a side-effect import of `nsh/base`. The larger fixture is [EditorLarge](../../tests/compat/EditorLarge.tsx). The mount probe requests the initial selection to exercise the offscreen backend.

| Peak RSS (MiB) | M3 | With application methods |
| --- | ---: | ---: |
| Text only, TSX / NSHB | 17.453 / 17.234 | 18.578 / 18.281 |
| Text plus base, TSX / NSHB | 21.188 / 18.859 | 25.734 / 20.531 |
| Compile editor to NSHB | 14.234 | 18.750 |
| Editor headless, TSX / NSHB | 20.312 / 18.469 | 25.719 / 20.984 |
| First mount, TSX / NSHB | 57.531 / 56.328 | 60.234 / 55.953 |
| Full edit, TSX / NSHB | 58.672 / 56.891 | 63.312 / 59.125 |

The extra TSX peak for a single base import grew from 3.735 to 7.156 MiB. The corresponding NSHB increment grew from 1.625 to 2.250 MiB. The [following comparison](#m41-precompiled-base-module) isolates the cost of compiling the framework on each TSX launch.

### M4.1 host events and method calls

On 2026-12-14 the [SDK report](../PUBLIC_CONTRACTS.md) at runtime `398eaed` compares generated declarations from `nsh 0.9.0 (24aaed6)` and Zig, with the original case sources from `d9266d3fc`. The installed SDK passed the positive and negative [method probes](../../tests/compat/SDKCalls.ts) before the fixes. Zig initially rejected optional arguments and accepted three incomplete calls. The updated declarations pass the probes and the project checks with and without DOM types.

| Surface | Before | After |
| --- | ---: | ---: |
| Named component properties | 4,116 / 5,367 | 4,906 / 5,367 |
| Component and event pairs | 1,538 / 1,845 | 1,841 / 1,845 |
| Named event payload fields | 10,063 / 11,592 | 11,578 / 11,592 |
| Method argument counts and broad return categories | 1,057 / 1,076 | 1,065 / 1,076 |

The [call report](../PUBLIC_CONTRACTS.md#declared-method-calls) groups methods by their owner and name. The 11 differences comprise nine concrete return types where the reference says `unknown` and two `FormData` overloads. Both runtimes throw `TypeError` for a filename supplied with a string value to `append` or `set`. The Zig declarations catch this earlier. Matching a category leaves actual parameter types, return values and resource lifetimes to test. The 111 missing `nsh/test` driver methods are tracked separately.

- **Wheel routing** (`0b426d9`). The upstream `crates/nsh-testing/tests/testing/wheel/App.tsx` originally stopped at `NotScrollable`. Following `nsh-core/src/input.rs` and the macOS adapter, the first moving sample chooses the recipient through momentum. Discrete steps share a 200 ms latch. [WheelRouting](../../tests/compat/WheelRouting.tsx) checks takeover, scroll observation, direction, modifiers and local positions. The automation injects events offscreen. Physical trackpad delivery, system gesture arbitration and real window focus remain unverified.
- **Component hosts** (`46584e1`, `d6468b5`). The [shared forwarder](../../src/js/component_host.js) follows `nsh-core/src/element/component.rs` and `nsh-js/src/components.rs`. Bind the existing node and keep the handlers owned by the control. [ComponentHost](../../tests/compat/ComponentHost.tsx) and [PlotHost](../../tests/compat/PlotHost.tsx) reproduce the installed SDK's resize and hover results, including the plot's internal hover updates. Only representative interactions were exercised. Native accessibility relationships such as `accessibilityControls` and `accessibilityActiveDescendant` still need implementation and validation.
- **Event inventory at `398eaed`.** The installed SDK marks `ContextMenu.onPreviewPress` as iOS only. [Later work](#m41-macos-event-delivery-and-stream-lifetime) covers the three outstanding macOS events for List and RichEditor.
- **Transactions** (`398eaed`). The original `base-rich-editor-session` case commits inside its handler. [RichTransactions](../../tests/compat/RichTransactions.tsx) also defers, replays, drops and redispatches edits. Before the fix the handler saw the live document and resetting it lost pending edits. Following `nsh-base/src/rich_editor/js/mod.rs` and `state/editor_state.rs`, keep up to 32 pending transactions per editor, deliver detached JSON and check the original document before commit. Only intercepted transactions need this serialization. The fixture passed in the installed `nsh test` and both Zig loaders. That increment supported a closed `replace`. The [later editor comparison](#m41-rich-replacement-typing-and-history) covers open slices and `replaceAround`. Structural edits may use an equivalent block replacement. Other step kinds, exact transformation histories and timing of native typing callbacks still need comparison.

### M4.1 precompiled base module

The build now prepares `nsh/base` using the vendored QuickJS compiler on the build host. It preserves line tables and omits function source as in the strip policy in `nsh-js/src/bytecode.rs`. Each runtime resolves imports and initializes its own module. NSHB still carries the module's bytes. [Archive checks](../../scripts/archive_checks.py) cover shared identity across native and static imports, missing exports and stack positions. [NativeBase](../../tests/compat/NativeBase.tsx) loads it without a static import.

The controlled comparison uses `d6468b5` and `e522e15`, before and after precompilation with identical framework JS. Save the earlier ReleaseFast executable as `$previous`. Run the following after building the later revision on macOS 27.0.1 arm64 with Zig 0.17.1.

```sh
mise exec -- zig build -Doptimize=ReleaseFast
python3 scripts/bench_editor.py --baseline "$previous" --memory --runs 11
python3 scripts/tsx/lists.py "$previous"
python3 scripts/archive_checks.py
mise exec -- node scripts/public_contracts.cjs --json .cache/public-contracts.json --markdown docs/PUBLIC_CONTRACTS.md
mise exec -- zig build
mise exec -- zig build test
NSH_ROOT=../native-shell mise exec -- scripts/ci.sh
```

Each timing and memory entry below is a median over 11 alternating fresh process runs after warmup. Wall time includes `/usr/bin/time -l`, startup and shutdown with warm OS caches. Compile times come from the CLI trace. Peak RSS values overlap.

| Measurement | Before | Precompiled |
| --- | ---: | ---: |
| CLI bytes | 15,123,360 | 15,106,848 |
| Large editor NSHB bytes | 540,796 | 540,796 |
| Text plus base, TSX compile (ms) | 17.882 | 2.256 |
| Text plus base, TSX / NSHB wall (ms) | 34.449 / 16.748 | 18.296 / 16.412 |
| Text plus base, TSX / NSHB peak (MiB) | 25.750 / 20.469 | 21.328 / 20.516 |
| Large editor TSX compile (ms) | 17.942 | 2.382 |
| Large editor compile peak (MiB) | 18.703 | 13.438 |
| Large editor first offscreen mount (ms) | 20.573 | 20.597 |
| Full edit TSX / NSHB peak (MiB) | 63.203 / 59.062 | 60.047 / 59.031 |
| Pooled list median / p95 (µs) | 12 / 12 | 12 / 13 |

Both CLIs read each other's byte-identical editor archives and passed the fold and visible-line checks. The pooled list still created four nodes and laid out two cells per sampled move. Steady scrolling created and laid out none. The main gain is in TSX compilation. First native mount and detached archive costs changed little. The new build step adds a host tool to a cold build. Build time and physical cold-disk launches were not measured.

### M4.1 regression at 398eaed

The complete CI run passed on the same Mac, including 201 Zig tests, strict declaration checks, headless and offscreen controls, archive tests and the simulator build. All four replay reports identify the same runtime binary and pinned checkout. Each loader passed the [M4 matrix](#m4-results) again, covering 252 applicable cases, 5,755 isolated steps and 6,007 steps in the nine domain apps, with 4,651 assertions per loader in each mode. The four M4 platform exclusions remain. The intentional negative controls rejected the altered scripts. Application repositories were left unchanged. UI automation used headless and offscreen modes.

The release at `398eaed` includes the later SDK and transaction changes. Repeat `python3 scripts/bench_editor.py --baseline "$previous" --memory --runs 9` once with the M4 release and once with the preceding M4.1 release. Each pair uses the matching nine-run medians. The final binary is 16,576 bytes larger than the preceding M4.1 build and 1,736,592 bytes smaller than M4.

| Measurement | M4 | Current vs M4 | Previous M4.1 | Current vs previous |
| --- | ---: | ---: | ---: | ---: |
| CLI bytes | 16,859,952 | 15,123,360 | 15,106,784 | 15,123,360 |
| Large editor NSHB bytes | 1,415,876 | 542,690 | 539,531 | 542,690 |
| Text plus base, TSX wall (ms) | 36.959 | 18.362 | 35.378 | 18.298 |
| Text plus base, TSX peak (MiB) | 27.406 | 21.281 | 25.844 | 21.266 |
| Editor TSX compile (ms) | 18.155 | 2.380 | 18.953 | 2.376 |
| First editor mount (ms) | 20.614 | 20.676 | 20.824 | 20.881 |
| Full edit TSX / NSHB peak (MiB) | 65.641 / 61.234 | 60.312 / 59.109 | 63.250 / 59.219 | 60.250 / 59.141 |

### M4.1 macOS event delivery and stream lifetime

Verified on 2026-12-14 against the pinned Native Shell checkout `d9266d3fc`. Paired runtime and SDK probes used the installed `nsh 0.9.0 (24aaed6)`. Zig `9b2117c` ran on macOS 27.0.1 arm64 with Zig 0.17.1 and TypeScript 6.0.3. The [SDK report](../PUBLIC_CONTRACTS.md) now matches 1,844/1,845 event names and 11,592/11,592 first-level event payload field names. Only the iOS preview event is absent. [SDKCalls](../../tests/compat/SDKCalls.ts) checks five payloads against both SDKs, including negative checks for flat targets, local outside coordinates and bytes on oversized files. These counts describe declarations. They cannot establish delivery, ordering, permissions or latency.

| Change | Reference and observed behavior |
| --- | --- |
| List selection (`8c1a085`) | In the upstream `selection-items/Long.tsx` a scroll of 1,500 points used to recycle row 1. Following `nsh-core/src/selection.rs` and `Core::set_kept`, retain the two endpoint cells and their enclosing rows, releasing them on movement or clear. The original `App.tsx` and `Long.tsx` and [duplicate text, UTF-16 offsets and reversed endpoints](../../tests/compat/ListSelection.tsx) pass. Selection uses mounted text. The later [gap comparison](#m41-reactive-lifetimes-and-list-selection) checks the exact text before and after recycling. |
| Rich paste (`1746d8a`, `63bf141`, `2d574f1`) | [Conditional listeners](../../tests/compat/DynamicHandler.tsx) now follow changes in component props. [File paste](../../tests/compat/RichPasteFiles.tsx) uses isolated pasteboard items, one byte copy into a typed array, metadata for oversized images and no duplicate Finder icon. Following `nsh-engine/tests/engine/rich_editor_paste.rs` and `nsh-core/src/runtime/fs.rs`, [read access](../../tests/compat/RichPasteAccess.tsx) uses the native list after conversion and listener lookup. The VM retains up to 4,096 exact grants, resolving links on delivery. Explicit host roots still apply. No permission propagates to writes, neighboring files or a selected folder’s children. |
| Table grips (`3b08498`) | `nsh-base/src/rich_editor/view/table.rs` selects on press and reports a menu on release within the four-point drag threshold. [RichTableMenu](../../tests/compat/RichTableMenu.tsx) checks both axes, root-relative bounds, cancellation, reordering and read-only state. The installed runtime agreed on the two rectangles and column reorder. |
| Writable streams (`51f3cd3`) | Following `nsh-js/src/web/streams/writable.rs`, signal abort immediately, wait for the in-flight operation, and then finish cleanup. An in-flight close takes precedence. [StreamLifetime](../../tests/compat/StreamLifetime.tsx) gives identical traces in installed NSH and both Zig loaders for successful and failed writes and closes, concurrent aborts, and writer replacement during `size()`. |
| Double and outside presses (`fad7853`, `12735c6`, `9b2117c`) | Following `nsh-base/src/data_table/controller.rs`, [DataTable](../../tests/compat/DataTableWindow.tsx) counts consecutive clicks on one logical target and reserves row activation for Enter. [Overlay](../../tests/compat/OverlayOutside.tsx) sends `pagePosition` before the underlying press, matching the installed runtime at (145, 80). Its mounted content stays above later page children, following `first_overlay_in` in `nsh-core/src/core/overlay.rs`. |

Reproduce from the repository root with the previous ReleaseFast executable at `$previous`.

```sh
mise exec -- zig build
mise exec -- zig build test
NSH_ROOT=../native-shell mise exec -- scripts/ci.sh
mise exec -- node scripts/public_contracts.cjs --root ../native-shell --json .cache/public-contracts.json --markdown docs/PUBLIC_CONTRACTS.md
mise exec -- zig build -Doptimize=ReleaseFast
python3 scripts/bench_editor.py --baseline "$previous" --memory --runs 9
python3 scripts/tsx/lists.py "$previous"
```

The CI run passed, including the 201 Zig tests, strict types, nonactivating AppKit checks and negative controls. The four M4 reports record the same executable (`05c5c87f4520`, SHA-256 prefix) and checkout. Both loaders passed 252 applicable cases with four platform exclusions. Each loader ran 5,755 isolated steps and 6,007 steps across nine original galleries, with 4,651 assertions in each mode. The 256-file type comparison remains at 213 clean, 31 with diagnostics only in the installed SDK, 12 with diagnostics in both and none only in Zig. No application repositories changed.

The baseline is the previous CI release (`398eaed`, SHA-256 prefix `442916f53e99`). Editor and import results are medians over nine alternating runs after warmup. The list benchmark takes the median of ten measured runs per version. Timing differences of this size can vary with host load.

| Measure | `398eaed` | `9b2117c` |
| --- | ---: | ---: |
| ReleaseFast executable (bytes) | 15,123,360 | 15,139,936 |
| EditorLarge NSHB (bytes) | 542,690 | 549,107 |
| EditorLarge first offscreen mount (ms) | 24.633 | 24.068 |
| Full edit TSX / NSHB peak (MiB) | 60.234 / 59.297 | 60.312 / 59.234 |
| Text plus base TSX / NSHB wall (ms) | 21.945 / 19.670 | 21.936 / 19.834 |
| Pool scroll median / p95 (µs) | 12 / 14 | 12.5 / 14 |
| Steady scroll p95 (µs) | 1 | 1 |
| Showcase scroll median / p95 (µs) | 54 / 110 | 53.5 / 108 |

Across 100 frames the steady fixture still created no nodes, laid out no cells and emitted no mount items. The pool fixture still created four nodes and laid out two cells. Neither fixture required an outer layout. These measurements cover ordinary scrolling. The separate selection fixture verifies retention and release while dragging across windows of rows. Physical mouse and trackpad input, the system clipboard and foreground focus transitions were not exercised. The [M4.1 acceptance report](#m41-acceptance) covers the subsequent checks.

### M4.1 stream ownership, reloads and HMAC keys

On 2026-12-14 the framework at `e892a2a` used the [same toolchain and two references](#m41-macos-event-delivery-and-stream-lifetime). The six stream test bodies in `nsh-js/tests/web.rs` at `d9266d3fc` pass through both Zig loaders. Installed `nsh 0.9.0 (24aaed6)` passes five. Its `TextEncoderStream` still loses a pending high surrogate across an empty chunk. Keep this discrepancy separate from the new runtime comparisons.

| Area | Observed difference and verification |
| --- | --- |
| [Pending reads](../../tests/compat/ReadLifetime.tsx) | Cancelling after one byte of a `Uint16Array` read used to fail on an incomplete element. Following `cancel_stream` in `nsh-js/src/web/streams/readable.rs`, settle the reads before waiting for source cleanup. A requested close still allows cancellation until the queue drains. A stale or failed reader leaves the caller's buffer attached. |
| [BYOB handoff](../../tests/compat/ByteHandoff.tsx) | Reader release used to invalidate a producer's outstanding request. Keep the first in-flight buffer and offset without retaining the old promises. Check partial bytes, replacement subviews, invalidated requests, misaligned close and explicit `respond(0)`. |
| [Pipe shutdown](../../tests/compat/PipeLifetime.tsx) | With the first write blocked and a high water mark of three, Zig accepted one chunk and NSH accepted three. Following `pipe_loop` and `pipe_after_writes`, reuse one read request and let `writer.ready` limit pulls. Both drain the three accepted writes before abort and cancellation. The fixture also checks zero credit, cleanup errors, lock release, and reuse with shutdown actions disabled. |
| [Asynchronous iteration](../../tests/compat/IteratorLifetime.tsx) | A queued `return()` used to cancel two earlier `next()` calls. As in NSH's `AsyncIter`, serialize overlapping requests. Check error delivery once, `preventCancel` and a later reader. `ReadableStream.from` caches the iterator's `next` method and distinguishes promised synchronous values from promises carried as asynchronous chunks. |
| [Live HTTP reload](../../tests/compat/Http/Reload.tsx) | The existing reload implementation passed a new Zig regression. [Loopback HTTP](../../scripts/http_checks.py) holds the original pipe open through a rejected staging VM and delivers another byte. After publication the server requires the previous connection to close. Each VM reports one finished fetch, zero listeners and zero pending transports. The rejected and retired VMs each abort one fetch. The replacement reads to EOF. |
| [HMAC keys](../../tests/compat/WebCryptoKeys.tsx) | Follow `quickjs-jit-stdlib` 0.14.2 from NSH's lockfile for `raw-secret` and symmetric `jwk`. Verify view bounds, unpadded base64url, algorithms, usage order, extractability, signatures and isolated metadata for SHA-1/256/384/512. Only generation applies the 1,024-bit limit. Compare rejection on invalid inputs, since the installed CLI sometimes reports an internal initialization error and Zig reports DOM exceptions. AES, RSA and key derivation remain open. |
| [Conditional types](../../tests/compat/Syntax.tsx) | The fallback for `lib.dom` versions without `ReadableStream.from` exposed a TSX parse error. NSH strips TypeScript with Oxc. The Zig scanner now tracks nested conditional types in `as` and `satisfies` in one pass, preserving runtime ternaries. The desktop fixture reports `Count 2` after the press on both runtimes. |

The read, pipe, iterator, key and syntax fixtures were compared with the installed macOS runtime and both Zig loaders. The installed SDK types `crypto.webcrypto` as `unknown`. The key fixture exercises runtime behavior on both sides and the Zig declarations in strict mode. It does not establish dual-SDK type parity.

Run the [previous verification commands](#m41-macos-event-delivery-and-stream-lifetime) with `$previous` set to the `9b2117c` ReleaseFast binary (SHA-256 prefix `05c5c87f4520`). Also run the following from the repository root. The final reference command reproduces the known sixth-case failure.

```sh
python3 scripts/test_standard_streams.py
python3 scripts/http_checks.py
python3 scripts/bench_streams.py --baseline "$previous" --runs 9
python3 scripts/bench_upload.py --baseline "$previous" --runs 9
python3 scripts/test_standard_streams.py --reference
```

Default build, 201/201 Zig tests, strict declaration checks, nonactivating AppKit checks and upstream-enabled CI passed. All four reports used the same executable (SHA-256 prefix `63b24ffa2944`). Each loader passed the 27 Mac and 225 applicable shared scripts in isolation and across nine unmodified galleries. Each checked 4,651 assertions over 5,755 isolated or 6,007 gallery steps. The four platform exclusions remain. The 256-file SDK check again found 213 clean, 31 with diagnostics only in the installed SDK, 12 on both and none only in Zig. No product repositories changed. The optional app integrations, foreground input and non-macOS runtime behavior were outside this run.

[Pipe timings](../../scripts/bench_streams.py) include startup and verification of 16,384 ordered integer chunks and both released locks. The producer has zero high water mark and the sink writes synchronously. Pipe, upload and editor results are medians of nine alternating pairs after warmup. List results use ten measured runs per version.

| Measure | `9b2117c` | `e892a2a` |
| --- | ---: | ---: |
| Pipe, sink high water mark 1 (ms / peak MiB) | 107.49 / 19.59 | 104.92 / 19.75 |
| Pipe, sink high water mark 16 (ms / peak MiB) | 91.71 / 19.58 | 92.31 / 19.75 |
| 8 MiB loopback upload (ms / peak MiB) | 26.11 / 25.47 | 25.60 / 25.62 |
| ReleaseFast executable (bytes) | 15,139,936 | 15,139,936 |
| EditorLarge NSHB (bytes) | 549,107 | 549,107 |
| EditorLarge first offscreen mount (ms) | 22.694 | 22.817 |
| Full edit TSX / NSHB peak (MiB) | 60.328 / 59.188 | 60.250 / 59.234 |
| Text plus base TSX / NSHB wall (ms) | 20.583 / 18.898 | 20.876 / 18.493 |
| Pool scroll median / p95 (µs) | 12 / 12.5 | 12 / 13.5 |
| Steady scroll p95 (µs) | 1 | 1 |
| Showcase scroll median / p95 (µs) | 52 / 106.5 | 52 / 102.5 |

Pipe time moved in opposite directions at the two water marks. Peak process RSS rose by 0.16–0.17 MiB. These short runs do not establish a general speedup. The blocked writer fixture independently verifies backpressure. Over 100 frames the steady list still created no nodes, laid out no cells and emitted no mount items. Pool reuse still required four nodes and two cell layouts. Neither performed any outer layouts. See the [remaining M4.1 work](../ROADMAP.md#m41-frozen-exit-checks).

### M4.1 rich replacement, typing and history

On 2026-12-14, `7da3de7` ran on macOS 27.0.1 arm64 with Zig 0.17.1. The implementation reference was `d9266d3fc` under `crates/nsh-base/src/rich_editor`. The paired runtime and SDK used `nsh 0.9.0 (24aaed6)`. The CLI type check used `tsc` 7.0.2 and the [SDK comparison](../PUBLIC_CONTRACTS.md) used TypeScript 6.0.3. The five new behavior fixtures passed in the installed CLI and both Zig loaders. For the desktop comparison, place each fixture at `App.tsx` in a temporary project, open it with `nsh/test` for `platform:"macos"` and inspect the final texts. Press **Type** then **Read** for RichTyping and **Replace** then **Inspect** for RichRanges. Inspect the mounted state after the next action because ref commands need not complete in the calling JS turn.

| Probe | Reference, previous failure and implementation |
| --- | --- |
| [RichSlices](../../tests/compat/RichSlices.tsx) | `model/node.rs` tests `replace_basic`, `replace_open_slices_nested` and `replace_utf16`. Zig used to reject open slices and move an unrelated cursor. Resolve the two paths with the document index, rebuild the joined edges, validate closed content and map both endpoints. Check structural protection, reversed selections, surrogate pairs, rollback and undo. |
| [RichAround](../../tests/compat/RichAround.tsx) | `transform/replace_step.rs` and `model/slice.rs`. A previously unsupported `replaceAround` keeps a flat gap while wrapping, lifting or replacing text. Map the two ranges around the gap independently. Reject non-flat gaps, bad offsets and invalid guarded steps. |
| [RichTyping](../../tests/compat/RichTyping.tsx) | `model/resolved.rs` and `state/transaction.rs`. Inserting over a bold run used the preceding plain run. A link also extended at its outer edges. Inherit the marks of the selected content and require a non-inclusive mark to continue at the far boundary. Check stored marks, reversed ranges, UTF-16 position shifts and offscreen ref input. |
| [RichRanges](../../tests/compat/RichRanges.tsx) | `transform/replace.rs`, including `must_move_inline` and `delete_range`. Text input crossing different parents used to fail. Fit single-line input and deletion across quotes and lists, preserve following siblings and avoid empty first blocks on start-to-start deletion. Compare preview, intercepted commit, undo, redo and JSON replay in a second editor. An additional 33-case exploratory comparison of tree shapes and cursor positions agreed with the installed runtime. |
| [RichHistory](../../tests/compat/RichHistory.tsx) | `js/mod.rs` and `extensions/history.rs`. Explicit plugin lists used to retain undo snapshots without history. Install only the configured plugins or the default kit. Group adjacent edits by time, honor `closeHistory$` and composition IDs, and clear the redo branch on a new local edit. For `non_history_changes_are_mapped_over`, typing `abc`, prepending `X` outside history and undoing previously dropped `X`. Keep disjoint replacements with the exposed snapshot and remap them lazily on undo and redo. |

The [SDK calls](../../tests/compat/SDKCalls.ts) exercise both replacement forms and a missing step kind. Zig's `RichStepJSON` explicitly types the two implemented kinds. The installed interface allows additional keys. Shared `nsh/base` type names rose from 283 to 284 of 371. The 256-source comparison still reports 213 clean files, 31 with diagnostics in the installed SDK only, 12 on both and none in Zig alone.

**Scope.** Strict step application, fitting a user edit and the selection after typing are separate operations. Cross-parent fitting currently covers ordinary single-line edits. Multiline cross-parent fitting, cuts across different containers, isolating table and details boundaries, custom content grammars, other JSON steps and physical IME timing remain open. History uses persistent document snapshots with span tracking for adjacent typing and replacements. Skipped-edit replay covers disjoint single replacements on mapped events. Overlapping changes, compound mappings and collaborative rebasing remain unverified.

Reproduce with the [previous stream release](#m41-stream-ownership-reloads-and-hmac-keys) at `$previous`. Use `$before_index` for `db6711c` built with the same ReleaseFast options.

```sh
mise exec -- zig build
mise exec -- zig build test
NSH_ROOT=../native-shell mise exec -- scripts/ci.sh
mise exec -- node scripts/public_contracts.cjs --root ../native-shell --json .cache/public-contracts.json --markdown docs/PUBLIC_CONTRACTS.md
mise exec -- zig build -Doptimize=ReleaseFast
python3 scripts/bench_editor.py --rich --baseline "$previous" --runs 9
python3 scripts/bench_editor.py --rich --baseline "$before_index" --runs 9
python3 scripts/bench_editor.py --memory --baseline "$previous" --runs 9
python3 scripts/tsx/lists.py "$previous"
```

The default build, 201/201 Zig tests, strict declarations and upstream-enabled CI passed. The four replay reports identify the same executable (SHA-256 prefix `c2c97afe1c7a`) and source checkout. Both loaders passed all 27 macOS and 225 applicable shared scripts with the same four platform exclusions. Each loader verified 4,651 assertions over 5,755 isolated steps and again over 6,007 steps across nine galleries. All UI work used headless or nonactivating offscreen hosts. No product repositories changed. The optional adapter suites and physical foreground input were outside this run.

[Rich typing](../../tests/native/RichTyping.tsx) dispatches 512 successive single-character inserts into the middle of a 256-paragraph document. It checks the resulting text and cursor and reports undo depth. The installed NSH run also produced one undo event. Dispatch includes the JS checks and excludes native editor layout and painting. Process RSS includes startup. On accepted single-block edits in flat text documents the session reuses private row and container records, updates offsets and joins the full text on demand. It still walks the rows. Nested structures, atoms, command drafts and intercepted transactions keep the general index path.

Timings and RSS use nine alternating pairs after warmup. List costs use ten measured runs per version.

| Measure | `e892a2a` | `7da3de7` |
| --- | ---: | ---: |
| 512 rich edits, dispatch (ms) | 194.248 | 19.263 |
| Rich typing peak (MiB) | 28.156 | 22.125 |
| Undo events | 512 | 1 |
| ReleaseFast executable (bytes) | 15,139,936 | 15,156,448 |
| EditorLarge NSHB (bytes) | 549,107 | 564,496 |
| EditorLarge first offscreen mount (ms) | 22.716 | 22.486 |
| Full edit TSX / NSHB peak (MiB) | 60.328 / 59.203 | 60.234 / 59.188 |
| Text plus base TSX / NSHB wall (ms) | 20.943 / 18.512 | 20.362 / 18.227 |
| Pool scroll median / p95 (µs) | 12 / 13 | 12 / 13 |
| Steady scroll p95 (µs) | 1 | 1 |
| Showcase scroll median / p95 (µs) | 52 / 103.5 | 52 / 103 |

A second comparison isolates index reuse. With grouping already enabled on both sides, `db6711c` (SHA-256 prefix `9ea4d0340064`) took 189.017 ms and 23.719 MiB against 19.063 ms and 22.109 MiB. This workload measures a flat document on one Mac. It gives no frame-time guarantee for nested editors. The executable grew by 16,512 bytes and the EditorLarge archive by 15,389 bytes. The steady list still required zero new nodes, cell layouts and mount items. Pool reuse still required four nodes and two cell layouts, with no outer layout on either list. The [next checks](../ROADMAP.md#m41-frozen-exit-checks) continue M4.1.

### M4.1 reactive lifetimes and list selection

On 2026-12-14, macOS 27.0.1 arm64 and Zig 0.17.1 were used to compare `3ea365c` against the [previous rich editor build](#m41-rich-replacement-typing-and-history) at `7da3de7`. The intervening documentation commit `6f1dc37` has the same runtime. Read `crates/nsh-core/src/reactive.rs`, `chunked_slab.rs`, `selection.rs` and `core/list.rs` at `d9266d3fc`. Paired desktop probes used the installed `nsh 0.9.0 (24aaed6)` in temporary homes.

**Reactive lifetimes.** The original graph dropped the signal value, released effect contexts and unlinked dependencies. It left every disposed child in its parent, kept the inner list buffers and appended fresh slots on every mount. At 100,000 sequential subtrees the [isolated benchmark](../../scripts/bench_reactive.zig) went from 100,001 owner slots and 100,000 each for signals and effects to two owners including the root, one signal and one effect.

- `da991db` uses a 32-bit slot index and 32-bit generation. Free links live in the slots. Detaching a child takes constant time and preserves reverse creation order. Disposal drains callbacks without tracking, frees nested buffers and defers destruction of an executing effect until it returns. A root reset preserves generations. Stale queued work and handles cannot address replacements.
- `0019fda` uses graph handles for QuickJS signals. A saved setter checks the generation and a late finalizer checks object identity. The callback table reuses entries. JS retains the value, so the graph needs no per-signal revision box.
- After those two changes the shadow tree still grew with the largest public ID. `07b21c2` keeps monotonic IDs for event delivery and stores nodes in ordered pages of 64. A live bitmap skips empty slots. One empty page is retained for reuse. Dense page lookup uses the index directly, with binary search across gaps. The graph's outer arrays still retain their high-water capacity. This run did not measure recovery after one exceptionally large concurrent tree or unbounded allocations under a still-live root.

The standalone benchmark prints peak RSS (107.09 → 1.81 MiB at 100,000 cycles). To measure the earlier graph with the same driver, export `7da3de7:src/core/reactive.zig` using `git show` and point `-Mreactive` to that file. For current RSS, a temporary copy paused for 250 ms after each report while `/bin/ps -o rss= -p "$pid"` sampled that process. At 1,000 / 10,000 / 50,000 / 100,000 cycles, the medians across five pairs were 3.47 / 15.83 / 60.13 / 107.14 MiB before and 1.78 MiB at all four points after.

**Headless TSX peak RSS in MiB.** The [comparison script](../../scripts/bench_reactive.py) alternates five pairs per point. Each process starts fresh and performs 256 replacements per press. The script checks mount, cleanup and effect counts and compares the bridge table sizes with the first sample. `If` held five effect entries and `Each` ten, both with signal capacity 74.

| Replacements | If before | If after | Keyed Each before | Keyed Each after |
| ---: | ---: | ---: | ---: | ---: |
| 256 | 24.062 | 21.281 | 22.734 | 21.688 |
| 1,024 | 30.375 | 21.391 | 29.141 | 21.875 |
| 4,096 | 49.359 | 21.562 | 47.531 | 22.031 |
| 16,384 | 133.500 | 21.688 | 129.469 | 22.078 |

**Desktop comparison.** Copy each fixture to `App.tsx` in a temporary project. Open it with `nsh/test` at `platform:"macos"`, 480 × 520. The corresponding Zig actions and expected texts are in [compat.sh](../../scripts/compat.sh) for TSX and NSHB.

- Press `cycle` twice in [ReactiveReuse](../../tests/compat/ReactiveReuse.tsx) and [EachReuse](../../tests/compat/EachReuse.tsx). All three runs agree on `513/512/517` and `515/512/521` respectively. The conditional calls escaped setters and drops the old wrapper after slot reuse. The keyed case retains both neighboring rows.
- First run the reference `selection-items/Long.tsx` scroll and Shift-drag. For [ListSelectionGap](../../tests/compat/ListSelectionGap.tsx), use a selectable view around a list with `estimatedItemSize`. The installed CLI warns on Zig's direct list `selectable`, `itemHeight` and `overscan` props. Drag `id:k1` by (−100, 0), scroll `id:list` by 1,500, hold Shift and drag `id:k51` by (−36, 0). Both runtimes select from `k1@10` to `k51@5` in UTF-16. The text is `🌸!\n\nitem 46\nitem 47\nitem 48\nitem 49\nitem 50\nitem `. Releasing Shift and scrolling another 900 on the reference or setting Zig's absolute offset to 2,400 leaves `🌸!\n\nitem `. Both keep the two endpoints and omit unmounted rows. An additional offscreen run also reversed the initial selection to `k1@0` before scrolling and verified `k80` was mounted after the second scroll. Zig also checks the string used by Copy before and after recycling. No system clipboard was accessed.

Set `$previous` to the ReleaseFast binary for `7da3de7` (SHA-256 prefix `c2c97afe1c7a`).

```sh
mise exec -- zig build
mise exec -- zig build test
NSH_ROOT=../native-shell mise exec -- scripts/ci.sh
mise exec -- zig build -Doptimize=ReleaseFast
mise exec -- zig run -O ReleaseFast -lc --dep reactive -Mroot=scripts/bench_reactive.zig -Mreactive=src/core/reactive.zig
python3 scripts/bench_reactive.py --baseline "$previous"
python3 scripts/tsx/templates.py "$previous"
python3 scripts/tsx/lists.py "$previous"
python3 scripts/bench_editor.py --memory --baseline "$previous" --runs 9
python3 scripts/bench_editor.py --rich --baseline "$previous" --runs 9
```

**Regression results.** The default build, 205/205 unit tests, strict TypeScript checks and upstream-enabled CI passed. The four reports identify `3ea365c` and the same ReleaseFast binary (SHA-256 prefix `ec9aa7294dc0`). Each loader passed the 27 macOS and 225 applicable shared scripts, with four platform exclusions. Each checked 4,651 assertions over 5,755 isolated steps and again over 6,007 steps in nine galleries. UI tests used headless and nonactivating offscreen hosts. The optional product adapters and physical input were outside this run.

| Measure | `7da3de7` | `3ea365c` |
| --- | ---: | ---: |
| ReleaseFast executable (bytes) | 15,156,448 | 15,189,536 |
| 1,000-row template mount (ms) | 22.948 | 22.984 |
| Pool scroll median / p95 (µs) | 11.5 / 12 | 12 / 13 |
| Steady scroll p95 (µs) | 1 | 1 |
| Signal dispatch to 1,024 readers (µs) | 40 | 40 |
| EditorLarge first offscreen mount (ms) | 22.504 | 22.595 |
| Full edit TSX / NSHB peak (MiB) | 60.281 / 59.234 | 59.922 / 59.016 |
| 512 rich edits, dispatch (ms) | 19.250 | 19.161 |

Template times used 20 measured runs, list costs ten and editor costs nine per version. The template still used two operations. Steady scrolling created no nodes and emitted no mount items. The replacement tests show a lower peak RSS at each sample. The mixed timing changes do not establish a general speedup.

### M4.1 macOS file delivery and scrolled table gestures

Compared `3ea365c` (the runtime at `3b4d198`) with `d4c2e09` on arm64 macOS 27.0.1, Zig 0.17.1. Reference source and fixtures came from `d9266d3fc`. The separate desktop driver was `nsh 0.9.0 (24aaed6)`.

**File delivery.** The old bridge preferred a missing file over its inline image. It also treated direct URL drops as ordinary JSON events and had no content reader. The comparison follows `nsh-platform-macos/src/{system,file_drop}.rs`, the picker in `nsh-core` and the host in `nsh-js`.

- `14e5ceb` resolves local file references, skips Finder icons and probes readability only when a usable image competes with a file. The first nonempty representation wins. [RichPasteFiles](../../tests/compat/RichPasteFiles.tsx) includes a missing URL with GIF bytes advertised as JPEG. Pasted image metadata follows the bytes.
- `a100547` checks the target and operation again at drop. Copy takes precedence over generic. Move and link operations are rejected. An HTTP(S) link can accompany a file. [FileTransferAccess](../../tests/compat/FileTransferAccess.tsx) and [RichPasteAccess](../../tests/compat/RichPasteAccess.tsx) check that the VM grants read access only for exact native file paths at delivery. Hover, cancellation, neighboring paths, writes and mutations of the JS array confer no access.
- `abba430` keeps hover free of image decoding. AppKit snapshots the selected data on drop. A serial queue per surface reads regular files and converts TIFF/BMP pictures to PNG. The main thread rechecks the surface, original view, listener and enabled state before posting the event. [FileContents](../../tests/compat/FileContents.tsx) exercises retained `File` bytes, mixed drops, a sparse file one byte over 512 MiB and a target replaced while delivery is pending. With a prior enter, URL delivery runs before leave. Content delivery runs after leave. Without web links, files and pictures arrive as contents in source order. With links, local URLs stay in `uris` and images follow in `files`.

Run [upstream-enabled CI](#reproduce-m4) with `NSH_ROOT=../native-shell`. The [offscreen cases](../../scripts/compat.sh) use unattached pasteboard items and temporary files. The unchanged upstream `examples/gallery/tests/fixtures/rich-editor-file-drop.tsx` also checks parent fallback, composer text and the caret at offset 5. The deferred drop test joins only its surface's reader queue. An additional offscreen run queued 256 deferred picture drops with a target unmount and remount after each. After one wait the event log was still empty. A new drop delivered once with readable bytes (775 steps per loader). For the reference, run the following from this repository.

```sh
CARGO_PROFILE_TEST_DEBUG=0 CARGO_INCREMENTAL=0 mise exec -- cargo test \
  --manifest-path ../native-shell/Cargo.toml --locked --offline -j 3 -p nsh-platform-macos --lib -- \
  pasted_falls_back_to_inline_image_when_file_url_is_unreadable \
  an_item_drops_its_readable_file_else_its_picture unacceptable_urls_and_plain_text_offer_no_drop \
  a_drag_pasteboard_drops_files_and_pictures_in_order inline_pictures_win_over_their_web_links \
  a_picture_with_no_data_of_its_first_type_drops_its_next \
  a_drop_copies_else_makes_the_generic_operation --test-threads=1
```

All seven reference tests passed. AppKit logged `sandbox_extension_consume` permission warnings in two cases. This run does not establish signed sandbox behavior.

**Scrolled tables.** `4f12ef5` follows `nsh-base/src/rich_editor/view/table.rs`. A pointer move includes the document scroll delta in the four-point threshold. A release commits the last previewed destination. It no longer looks up a different row after intervening scroll. Movement uses binary search over cached cell frames. Only a target change updates the two-point indicator, which follows scrolling and disappears on release or cancel.

The comparison also exposed a 13-point jump on the first cell press. The native host automatically scrolled to the head of a text selection, which represents the entire table as one attachment. `d4c2e09` keeps the viewport fixed during cell selection synchronization. Explicit reveal requests still follow the session's scroll command. The cases run without resetting the scroll offset after a press.

Open [RichTableScroll](../../tests/compat/RichTableScroll.tsx) in a fresh `nsh/test` macOS host at 480 × 520 per case. Press `a1` near its top left, first scrolling the editor if specified. Find the grip by its current frame after each scroll. The installed CLI and both Zig loaders agreed on these outcomes.

| Action | Result |
| --- | --- |
| Scroll the table right by 50, press the column grip | Menu at (16, 27), 18 × 12 |
| Scroll the editor down 8 before pressing `a1`, press the row grip | Menu at (10, 27), 12 × 24 |
| Hold the row grip in place, scroll the editor down 8, release | Menu at (10, 27), 12 × 24 |
| Drag the row down 26, scroll down 26 more, release | First column reads `a2,a1,a3` |
| Scroll right by 50, drag the visible column grip right by 86 | First column reads `b1,b2,b3` |

Before the fix, dragging a row and then scrolling before release produced `a2,a3,a1`. A separate Zig replay scrolls down 26 before moving the pointer one point. This used to open a menu. It now moves the row to index 1 as predicted by the reference's document coordinates. Both Zig loaders also check preview bounds and cancellation.

**Regression and cost.** The default build, 205/205 unit tests, TypeScript contract checks and upstream-enabled CI passed. The four reports identify `d4c2e09` and the same ReleaseFast executable (SHA-256 prefix `50ae7b3f5e30`). Each loader passed all 27 macOS and 225 applicable shared scripts, with four platform exclusions. Each checked 4,651 assertions in 5,755 isolated steps and again in 6,007 steps across nine galleries. Runs used headless or nonactivating offscreen hosts.

For the [same-machine benchmarks](#m41-reactive-lifetimes-and-list-selection), set `$previous` to the ReleaseFast executable for `3ea365c` (SHA-256 prefix `ec9aa7294dc0`). Run the template, list, reactive and two editor commands above.

| Median unless noted | `3ea365c` | `d4c2e09` |
| --- | ---: | ---: |
| ReleaseFast executable (bytes) | 15,189,536 | 15,222,928 |
| 1,000-row initial mount (ms) | 23.400 | 23.185 |
| Pool scroll median / p95 (µs) | 12 / 13 | 12 / 13 |
| Steady scroll p95 (µs) | 1 | 1 |
| Signal dispatch to 1,024 readers (µs) | 46 | 46.5 |
| EditorLarge first offscreen mount (ms) | 22.612 | 22.579 |
| Full edit TSX / NSHB peak (MiB) | 60.000 / 59.016 | 60.047 / 59.094 |
| 512 rich edits, dispatch (ms) | 20.581 | 20.755 |
| 16,384 branch / keyed row replacements, peak (MiB) | 21.703 / 22.109 | 21.516 / 21.953 |

The CLI grew by 33,392 bytes. The template archive stayed at 36,030 bytes and two operations. Steady scrolling produced no new nodes or mount items. Effect slots stayed at 5 and 10 respectively and signal capacity stayed at 74 throughout both replacement tests. The small changes in both timing directions do not establish a general speedup.

The automated comparison covers framework behavior. Signed sandbox access, physical Finder or trackpad input and focus during external drags remain unverified. Promised files via `NSFilePromiseReceiver` and embedded image extraction from WebArchive or RTF remain open. Mixed regular files currently get their content type from the filename. The upstream picker uses recognized image signatures first, so mislabeled images can still differ. The optional product adapters were outside this run.

### M4.1 promised files and rich transactions

Compared `d4c2e09` (the runtime at `5957133`) and `1526b96` on arm64 macOS 27.0.1 with Zig 0.17.1. The source reference was Native Shell `d9266d3fc`. Desktop comparisons used the separately installed `nsh 0.9.0 (24aaed6)`.

**File delivery.** The earlier host had no receiver for files written on demand. [FileContents](../../tests/compat/FileContents.tsx) failed at drag enter. Dropping a regular file named `shot.dat` with a PNG header also returned a generic type.

- `2561cf4` follows `nsh-core/src/picker.rs` for picked files and mixed drops. Hover uses name metadata. The reader inspects bytes already in memory, retaining names and falling back to the content suffix list. The tests cover a PNG with the wrong suffix, an extensionless JPEG, a short header, AVIF and an MP4. The host requires a recognized still-image brand for HEIF to avoid labeling every ISO media container with an `ftyp` box as HEIC.
- `c0dc08d` follows `nsh-platform-macos/src/file_drop.rs` for offer precedence, receiver indexing and delivery order. The host checks the pasteboard version before pairing a receiver with an item. AppKit starts the write synchronously inside the drop callback. The reader serializes results, counts failures against each receiver's advertised total, ignores surplus callbacks and dispatches once in drag order. Delivery checks the original view and listener. Promised files only become contents. Each drop uses a private directory and reads direct regular children through its directory descriptor without following a final symlink. The last reader releases the folder.

[The private AppKit test](../../tests/file_promise.m) writes a real `NSFilePromiseProvider` and an unrelated link to a uniquely named board. It checks indexing and stale-version rejection without requesting bytes. A standalone attempt to request the bytes on a private board raised an AppKit exception because reception requires a system drag callback. The [offscreen replays](../../scripts/compat.sh) use controlled writers on the reader path for reverse completion, multiple files per sender, cancellation, failed and surplus callbacks, mixed links and a replaced target. An additional 64 rounds per loader queued a stale target, an error and a missing callback in each round, then one valid delivery. Both passed all 327 actions and left zero drop folders under isolated `TMPDIR` roots.

**Rich editor.** The reference sources are under `nsh-base/src/rich_editor`, in `extensions/history.rs`, `transform/{map,replace_step,mark_step,attr_step}.rs` and `js/{json,commands}.rs`. Each fixture below ran in an isolated `nsh/test` macOS host and both Zig loaders.

| Fixture | Behavior verified |
| --- | --- |
| [RichMappedHistory](../../tests/compat/RichMappedHistory.tsx) | `5d4e764` retains persistent snapshots for ordinary undo. When an edit skips history, store coordinate changes on the exposed groups. At undo, map inverse steps backwards, pairing changed ranges with their inverses to recover selections. Eleven overlap and compound cases cover partial loss, complete overwrite, coincident endpoints and multi-step changes. A separate case edits with a redo pending. |
| [RichFormatSteps](../../tests/compat/RichFormatSteps.tsx) | `478986f` applies `addMark`, `removeMark`, `addNodeMark`, `removeNodeMark`, `attr` and `docAttr` on the transaction draft. Check mark order, exclusion, code blocks, inline nodes, schema-defined attributes, rollback on an invalid final step and undo across an external insertion. [SDKCalls](../../tests/compat/SDKCalls.ts) checks the open `RichStepJSON` shape and required discriminator against both SDKs. |
| [RichRanges](../../tests/compat/RichRanges.tsx) | `07f98da` keeps literal LF and CRLF in `insertText`. Plain-text paste and `insertContent` fit multiple blocks through paragraphs, quotes and lists. Check split commands, empty lines, emitted-step replay, selection and undo. |
| [RichAround](../../tests/compat/RichAround.tsx) | `1526b96` maps both sides of a retained range in `replaceAround`. Inserting text inside a quote, removing the wrapper, editing again and restoring it preserves both edits and the reversed selection. Inline ranges and open slices follow the same path. |

For an additional differential run, start at position 3 in `abcdef`. Apply one local replacement from the set `(3,3,"XY")`, `(3,5,"XY")`, `(3,5,"")`, `(2,6,"X")`. For every subsequent valid inline range, replace with `R` or delete a nonempty range using `addToHistory:false`. Start each pair in a fresh session. At each of 171 pairs, both loaders matched all three reference states after the skipped edit, undo and redo (513 exact comparisons per loader of text, anchor, head and both stack depths).

**Reproduce.** Run the [macOS gate](#reproduce-m4) with `NSH_ROOT=../native-shell` and the [SDK comparison](../PUBLIC_CONTRACTS.md#reproduce). The seven original Rust tests below passed. The reference CLI can run each rich fixture copied to `App.tsx` in an isolated project with `open("./App.tsx",{platform:"macos",width:480,height:520})`.

```sh
export CARGO_PROFILE_TEST_DEBUG=0 CARGO_INCREMENTAL=0
mise exec -- cargo test --manifest-path ../native-shell/Cargo.toml --locked --offline -j 3 \
  -p nsh-platform-macos --lib -- promised_files_drop_in_order_once_all_are_written \
  surplus_promise_callbacks_do_not_complete_another_receivers_work_or_redeliver \
  promised_types_are_mime_types only_regular_files_are_read_and_no_more_than_drop \
  offers_drop_as_urls_only_when_all_are_files --test-threads=1
mise exec -- cargo test --manifest-path ../native-shell/Cargo.toml --locked --offline -j 3 \
  -p nsh-core --lib -- types_of_files picked_files_keep_their_names_and_bytes --test-threads=1
```

**Regression and cost.** The default build, 205/205 unit tests, strict type checks and upstream-enabled CI passed. The 433 compatibility runs used TSX and NSHB. All four upstream reports identify `1526b96` and ReleaseFast SHA-256 prefix `bde60f65374a`. Each loader passed 27 macOS and 225 applicable shared scripts with four platform exclusions. The 4,651 assertions per loader passed in 5,755 isolated steps and again in 6,007 steps across nine galleries. Tests used headless or nonactivating offscreen hosts.

Use the [same-machine measurements](#m41-reactive-lifetimes-and-list-selection) with `$previous` set to `d4c2e09` (SHA-256 prefix `50ae7b3f5e30`). The table uses 20 template samples, ten list samples, nine editor samples and five reactive samples per point.

| Median unless noted | `d4c2e09` | `1526b96` |
| --- | ---: | ---: |
| ReleaseFast executable (bytes) | 15,222,928 | 15,256,464 |
| 1,000-row initial mount (ms) | 23.293 | 23.514 |
| Pool scroll median / p95 (µs) | 12.5 / 13 | 13 / 13.5 |
| Steady scroll p95 (µs) | 1 | 1 |
| Signal dispatch to 1,024 readers (µs) | 47 | 46 |
| EditorLarge first offscreen mount (ms) | 22.632 | 23.229 |
| Full edit TSX / NSHB peak (MiB) | 60.109 / 59.062 | 60.141 / 59.156 |
| 512 rich edits, dispatch (ms) | 19.084 | 19.359 |
| 16,384 branch / keyed row replacements, peak (MiB) | 21.531 / 21.969 | 21.625 / 22.031 |

The CLI grew by 33,536 bytes. The 1,000-row template archive remained at 36,030 bytes and two operations. Steady scroll produced no new nodes or mount items. Effect slots stayed at 5 and 10 with signal capacity 74. A second comparison with `--runs 21` measured 23.282 → 23.368 ms for initial mount and 19.122 → 19.413 ms for 512 edits. Both edit samples were about 1.5% slower, with one undo event in each run. Profile the dispatch path before adding more per-keystroke bookkeeping.

**Scope.** Actual Safari or Mail writes, physical drags, focus and signed sandbox behavior were outside the offscreen run. Embedded WebArchive and RTF picture extraction remains open. On text nodes the installed CLI's `addNodeMark` probe at position 1 changed `abc` to `abcbc`. The Zig host rejects node-level marks on text and supports text ranges through `addMark` and `removeMark`. History remapping still needs coverage for structural commands without step maps and for collaborative rebasing. Complex custom mark rules, isolating table and details boundaries and physical IME timing remain open.

## M4 results

**M4 passed for the shared macOS framework at Native Shell `d9266d3fc`.** The final runtime is `cda4d84` on macOS 27.0.1 arm64 with Zig 0.17.1. The [source audit](../UPSTREAM_IMPORTS.md) links 256/256 selected cases. Of those, 252 apply to macOS and passed in isolation and through all nine original domain apps. The four remaining scripts explicitly require iOS, mobile availability or a non-desktop host. No applicable case was blocked. These are Zig executions against upstream scripts. Paired runs with the installed NSH executable are identified separately.

| Suite | Applicable / selected | Isolated steps | Steps in domain apps | Assertions per mode | TSX | Detached NSHB |
| --- | ---: | ---: | ---: | ---: | --- | --- |
| macos and desktop | 27/27 | 281 | 308 | 201 | Pass | Pass |
| Seven shared domains | 225/229 | 5,474 | 5,699 | 4,450 | Pass | Pass |
| Total per loader | 252/256 | 5,755 | 6,007 | 4,651 | Pass | Pass |

**What changed.** The [shared breakdown](SHARED_PORTING.md#acceptance-at-d9266d3fc) records the exact script adjustments, exclusions and original phone verdicts. Of the 225 shared cases, 211 retained the original actions and assertions, 13 have desktop expectations and one adds a desktop confirmation. All TSX files are unchanged. The runners verify the input hashes and delete the staged source before archive execution. In addition to the script matrix, both loaders passed 23 offscreen Mac presentation steps. Six Mac and 24 shared negative controls detected wrong assertions and unsupported actions.

**Regression baseline.** On the earlier `e6c09eac4` corpus the M3 runtime passed 22 shared scripts, failed 52 and blocked 149, with four exclusions. On exactly those inputs M4 passed all 223 applicable scripts with each loader (4,415 assertions, 5,432 isolated or 5,655 gallery steps). The original 26 Mac scripts also passed in both modes. The later inputs added two shared scripts, one Mac script and new assertions in existing scripts. Those additions are counted separately from fixes.

**Build and integration.** The default build, 201 Zig tests and upstream-enabled CI passed. The run with the four optional adapters passed all 22 mymd notebook checks, seven Sakura framework checks, Studio reload and ten model swaps per loader with one layer and all handles released. Its final simulator build exposed a missing shared dependency and platform-specific error and mount handling. After `cda4d84` the complete upstream CI passed including simulator compilation. The optional application workflows were not repeated after that build fix. The three entry checks below used the final ReleaseFast binary. UIKit explicitly ignores the new unsupported mount operations. No iOS behavior is claimed.

### Beyond the sampled scripts

The [implementation record](SHARED_PORTING.md#implementation-evidence) links the upstream state owners, event order, platform decisions and Zig tests for each group. The [public comparison](../PUBLIC_CONTRACTS.md) measures live namespaces and TypeScript declarations separately using installed `nsh 0.9.0 (24aaed6)`. Its generated types differ from the newer checkout. Name matches and broader types cannot establish runtime equivalence.

| Area | Additional evidence | Remaining gaps |
| --- | --- | --- |
| SDK and types | The same live probe finds 84/84 `nsh` and 204/221 `nsh/base` values. TypeScript 6.0.3 with default declarations reports diagnostics in 12 Zig case files, all also diagnosed by the installed SDK. The [member inventory](../PUBLIC_CONTRACTS.md#declaration-members) includes methods, props, events, payloads and style properties. | Seventeen rich document commands, named types and narrower prop and payload contracts remain. The reference-only test SDK is separate. The 12 files can fail for different reasons. |
| Reactivity, controls and collections | Conditional handler removal and reattachment, list extents after binding, date matching, keyboard navigation, masks, scrolling and disposal have independent fixtures. | Desktop drag, focus transitions, accessibility, locale-sensitive navigation and actual keyboard or IME behavior still need interactive coverage. |
| Text and editing | Native selection checks cover inline `copyText` substitutions, updates and removal. Editor, DiffView, terminal and rich documents exercise text geometry, commands, composition, history, range changes and owner cleanup. | Rich table in-place edits and resizing, starter rules, undo grouping, HTML selections, wide glyphs and visual cursor comparisons are incomplete. |
| Styling, assets, media and plots | Tailwind token dependency changes, line heights, grid, directional corners, font loading, image density, plot drawing and Metal readback are tested separately. Both SDKs declare 20 matching asset patterns. | Mixed radii, RTL logical corners, general CSS expression parity, real media and WebKit navigation, animation and pixel or frame comparisons remain. Headless scripted media events do not exercise physical devices. |
| Standard modules, globals and limits | URL and compression fixtures ran on both runtimes. Zig tests include malformed input, VM-bounded decompression, permission failures, locale packing and lazy internationalization. | `buffer.constants`, 15 crypto exports and 20 live global names differ. Globals include compiler intrinsics `If` and `Each`, Web Crypto and stream classes. Compound units, calendars and some time-zone rules need comparison. Large compression callbacks still use the VM queue. |
| Host and plugins | Verified in-memory extension activation, failure isolation, component registration, shader provider callbacks, GPU lifetime, cancellation, stale work and the updater's unavailable branch. The GPU bridge has one private `mini_nsh_gpu_v4` entry. | No extension installer, signing or rollback service, live updater transport or arbitrary upstream Rust factory loading. Trusted plugins still need a matching host adapter. |
| Tooling and apps | Local examples, generated types, invalid syntax locations, async exceptions, Error Overlay, trace, watch, resource tables, detached NSHB and relocated development bundles have independent checks. Original Sakura `ddbbf23`, LivLiv Studio `fe8fed4` and mymd `aca9c9f` passed entry compilation, named imports and strict types. | These are framework and entry checks. The [mymd save fix](#mymd-follow-up) landed after M4. Release installation, full CLI flag parity, real system integrations and a second Mac belong to later qualification. |

### Package interchange decision

M4 accepts TSX projects and Zig-produced NSHB archives. Upstream package import, export and installation remain unsupported. For a separate interoperability decision, pin both producers, inventory their manifests, archive versions, VM targets, assets, grants, signatures and plugin ABIs, and build a small corpus with both tools. Test both producer–consumer directions in isolated homes without sources. Compare observable behavior and permissions with each producer's own runner. Reject unknown versions, incompatible VM bytecode, damaged lengths, invalid signatures and unavailable adapters before evaluating code. Only document combinations that pass those checks.

### M4 performance

Compare M3 and `cda4d84` ReleaseFast on the same Mac. Both loaders ran headless or offscreen throughout automated UI testing. The timed comparisons below use Zig builds. They measure engine work and offscreen mounts, without a presentation deadline or a reference NSH frame-time baseline.

- **Lists.** For 100 scrolls over 100,000 fixed rows, the per-scroll median fell from 38.5 to 12 µs and p95 from 44 to 13.5 µs. Both builds created four nodes, laid out two cells, performed zero outer layouts and emitted 5,018 items. Only unchanged subtrees on pure fixed-row shifts can take the fast path. The unchanged-window test emitted no items. Showcase moved from 62 to 54 µs median and 114.5 to 115.5 µs p95, with 93 cell layouts and 573 → 606 items. Dispatch to 1,024 readers measured 45 → 46 µs. These are medians across ten alternating trials after dropping the first two pairs.
- **Editor.** Two sets of nine alternating trials per build after one warmup each gave 26.23 → 25.69 ms and 23.93 → 23.55 ms for the first large-document mount. Peak process RSS grew from 58.59 to 65.45 MiB and from 58.56 to 65.36 MiB. The CLI itself grew from 8.74 to 16.08 MiB. The measurements do not attribute the memory increase to a particular allocation. Decorated Markdown with the mymd provider took 93.10 → 101.81 ms on the first set and 90.43 → 90.83 ms on repeat. The larger delay did not reproduce.
- **App startup.** Keep the same M2 archives and adapters and alternate builds over nine fresh processes after one warmup each. Repeat the set once. The table gives median milliseconds through the first threaded offscreen mount. Item counts are stable within each build but differ across builds. The benchmark normally rejects this difference. `--report-counts` reports the two workloads separately and still rejects instability within one build. The small changes below include changes in mount work.

| App | First set M3 → M4 (ms) | Second set M3 → M4 (ms) | Initial items M3 → M4 |
| --- | ---: | ---: | ---: |
| Sakura | 44.62 → 46.71 | 41.08 → 43.00 | 1,488 → 1,501 |
| LivLiv Studio | 39.14 → 40.70 | 36.05 → 37.55 | 2,388 → 2,389 |
| StoatMD | 23.67 → 21.79 | 21.95 → 20.25 | 288 → 293 |

### Reproduce M4

Run the [milestone commands](#verification-cadence) with `../native-shell` at `d9266d3fc286fed2facaf1702803fdcae1a6b7c9`. The upstream CI runs both [Mac modes](#reproduce-m3), both [shared modes](SHARED_PORTING.md), negative controls and native checks. For the complete inventory including the four exclusions, run the following after building. Use the [SDK comparison](../PUBLIC_CONTRACTS.md#reproduce) separately with its stated reference CLI.

```sh
python3 scripts/shared_replay.py --json .cache/shared.json
python3 scripts/shared_replay.py --gallery --json .cache/shared-apps.json
python3 scripts/macos_apps.py --no-workflows --entries --imports \
  --types "$plugin" "$bridge" "$sakura" "$livliv" \
  --dependency-root ../livliv-nsh/ext/livliv-nsh-native --json .cache/entries.json
```

The four paths above refer to [trusted app adapters](../MACOS_PARITY.md). To include their existing framework regressions in CI, also set `MYMD_PLUGIN`, `NSH_ZIG_PLUGIN`, `SAKURA_PLUGIN` and `LIVLIV_PLUGIN` in that order. The benchmarks below require a saved M3 ReleaseFast CLI and the same staged [M2 development bundles](../MACOS_PARITY.md#development-bundles) for both builds.

```sh
mise exec -- zig build -Doptimize=ReleaseFast
python3 scripts/tsx/lists.py "$m3"
python3 scripts/bench_editor.py --baseline "$m3" --runs 9
python3 scripts/bench_editor.py --baseline "$m3" --mymd ../mymd --runs 9
python3 scripts/bench_bundles.py "$apps" --runs 9 --report-counts \
  --compare "$m3" zig-out/bin/nz
```

## M3 results

**M3 passed for Native Shell `e6c09eac4`.** The [runner](../../scripts/macos_replay.py) stages both original applications with their manifests, assets and entry files. It sends every case tap and subsequent command in order to a single VM per domain and loader. The TSX and NSHB processes have separate private data directories. The staged sources are removed before running the archive.

| Original app | Cases | Switches | Other steps | Assertions included | TSX | Detached NSHB |
| --- | ---: | ---: | ---: | ---: | --- | --- |
| `macos/App.tsx` at 1200 × 800 | 16 | 16 | 182 | 131 | 198/198 | 198/198 |
| `desktop/App.tsx` at 390 × 844 | 10 | 10 | 90 | 65 | 100/100 | 100/100 |
| Both | 26 | 26 | 272 | 196 | 298/298 | 298/298 |

CI also runs all 26 isolated cases with both loaders. The eight [M1 blockers](#m13-dependencies) now pass. There is no accepted blocker list. The [verification script](../../scripts/test_macos_replay.py) checks domain fingerprints, the actual executable lines in each script, the complete driver step count, source detachment and six negative controls. `platform` and `viewport` configure the run. The 79 `covers` annotations are metadata.

### Changes and independent observations

- **Shared state.** The first full run found a missing reactive owner for functions in fragments. Switching cases now replaces the branch at its original insertion point. The desktop app also revealed title-bar geometry leaking from one case to the next. A declarative bar reserves space immediately. A headless `WindowRef.set` cannot manufacture a platform inset.
- **Views.** `Link` shares the hover scheduler and supports keyboard activation. Horizontal `Scroll` reuses native bounds and coalesced pan reporting. Only observed targets send extra size notifications, without firing public scroll callbacks on layout. `Scrollbar` follows both axes, responds to drag and releases the hit area after content shrinks. Navigation keeps a distinct page per push. `SplitView` uses the panel sizing code. `DockArea` keeps panel ownership independent of group geometry so a counter survives a cross-group drag.
- **Native presentation.** In addition to script assertions, both loaders pass 14 macOS and nine desktop steps against offscreen AppKit views. They inspect actual layer sizes, selected tab color, native tab and link roles, material precedence and window resize handles, and exercise coordinate-based clicks. The horizontal fixture checks the native offset after pan, track click, drag and content shrink.
- **Services.** `Image.getSize` reads headers. `prefetch` shares loads with mounted images in a bounded cache. The HTTP fixture counts requests. `console` logging and the log assertions share the live sink. `net.connect` checks socket grants separately from HTTP and exercises ordered loopback I/O, shutdown and VM disposal. Mixed imports of `nsh/mobile.AppSettings` follow desktop refusal semantics.
- **Host boundary.** The lazily created WebKit host uses the existing native component lifetime. Its input grant comes from the mounted archive. Headless `inputAvailable()` resolves false, including for the granted app. Separate checks attach an empty WKWebView and inspect geometry, removal, remount and denied grants. `Application.restart()` uses the quit cleanup deadline, suppresses duplicates and hands the original arguments to a standalone relaunch helper. Tests cover authorization and restart intent without launching a replacement process.
- **Limits.** Real webpage input, actual process relaunch, foreground focus, VoiceOver output and display timing remain interactive checks. The M3 contract covers the two pinned scripts. Shared APIs such as WebView evaluation, dock regions, toolbar slots, animation variants and other controls still need independent M4 coverage.

### Measurements and scope

The upstream-enabled ReleaseFast CI passed with 124 Zig tests. Sakura, LivLiv Studio and mymd passed original entry compilation, import checking and strict types. The [import audit](../UPSTREAM_IMPORTS.md) rose from 144 to 173 of 253 linked cases with all earlier passes retained. This includes the 26 explicit Mac cases. Among the other 227 cases, 147 link and 80 fail to link. There are 72 invalid imports, six unsupported modules and two unresolved assets. These are link results only. The [mymd product issues](#mymd-follow-up) were resolved later.

On the same Mac with Zig 0.17.1, compare the M2 ReleaseFast runtime from the staged bundles against `4ebd7cc` using [bench_bundles.py](../../scripts/bench_bundles.py) with `--compare`. Hold the M2 NSHB and adapter binaries constant. After one warmup per build, alternate launch order over nine fresh processes per build and application. Median engine startup through first offscreen mount in milliseconds was 37.97 → 38.16 for Sakura, 32.97 → 32.93 for LivLiv Studio and 19.56 → 19.77 for StoatMD. Mount item counts were unchanged at 1,488, 2,388 and 288. These small differences do not establish a speedup. They exclude display latency and any cost of recompiling applications with new framework JS.

With [bench_editor.py](../../scripts/bench_editor.py), seven alternating runs per build after warmup gave 21.615 → 21.456 ms median initial mount and 58.45 → 58.69 MiB median peak RSS. The [paced list](../LIST_PERFORMANCE.md#prepending-and-prefetching) jump to offset 800 kept three binds, 12 deferred rows, zero creates or deletes and no outer layout on both builds.

### Reproduce M3

Run the [milestone commands](#verification-cadence). The following commands also work separately after building the CLI.

```sh
python3 scripts/macos_replay.py --json .cache/macos-replay.json
python3 scripts/macos_replay.py --gallery --json .cache/macos-gallery.json
python3 scripts/test_macos_replay.py --report .cache/macos-replay.json --gallery .cache/macos-gallery.json
```

## M2.3 results

**M2 passed framework acceptance.** The upstream-enabled CI passed with 122 Zig tests, 18 of 26 Mac cases on both loaders, model replacement, Studio reload and seven Sakura framework checks. The import audit linked 144 of 253 sampled cases. The [mymd product issues](#mymd-follow-up) were resolved later.

The framework checks use LivLiv Studio `fe8fed4` and the render thread from its native extension's `nsh-engine` 0.8.1. The reference for lifecycle and scheduling is Native Shell `e6c09eac4`, especially `nsh-platform-macos/src/gpu_view.rs` and `nsh-engine/src/gpu.rs`.

- **Mount and shutdown.** Cache geometry and visibility per mounted GPU view. Leave the device warm across ordinary model changes. Retire the bindings before closing the provider on reload or surface destruction. In [the provider probe](../../scripts/gpu_mount.py), the same 111 ticks on `b248e49` and the new host required 111 and 5 resize calls respectively, including collapse and restore. Both mounts now receive an explicit removal. This measures provider calls only.
- **Scheduling.** The worker can wake an idle display link. Coalesce notifications while ticking and detach the weak surface before closing. The [adapter test](../../tests/native/gpu.c) checks real worker notifications and final callback release with IOSurface and readback. Offscreen tests advance explicitly. Actual display timing and live sleep/wake are still interactive checks. The private GPU ABI has one entry. Rebuild previously generated GPU adapters.
- **Replacement.** The [model probe](../../tests/native/ModelResource.tsx) overlaps loads, retries a failed one, alternates paused and animated models ten times on one mount, and removes it with a load pending. The former 100 ms quiet heuristic could report a paused frame with zero draws on the new handle. A lone layer now waits for the driver's idle flag. Shared layers retain a local quiet interval. Animated samples advance beyond the two readback slots. Both loaders showed a bound new model, zero views on each retired one, 13/13 Players and 3/3 VrmBodies released and a peak of two handles per class.
- **Memory.** One ten-swap run sampled process `phys_footprint` just before disposing the previous handle. TSX ranged from 375.6 to 491.5 MiB and detached NSHB from 357.2 to 488.4 MiB. These short runs include GPU and allocator caches. Use the deterministic binding and handle counts as the regression check.
- **Studio.** Both loaders exercised pet opening, closing, pause, resume and drag. The original entry also passed the mode and orbit checks. [Reload](../../scripts/studio_reload.py) kept generation 0 and the live stage on a broken dependency, removed the old stage before generation 1 drew, and retired the final view on shutdown. The relocated development bundle passed 34 steps. The three app entries compiled, linked and passed strict types, and all three relocated bundles passed the standard smoke checks.

Run these from the repository root in addition to the [verification commands](#verification-cadence). Supply `LIVLIV_PLUGIN` to CI to include model replacement and reload.

```sh
livliv=$(mise exec -- python3 scripts/build_native.py ../livliv-nsh/ext/livliv-nsh-native)
probe=$(mise exec -- python3 scripts/build_native.py tests/native/gpu-events)
python3 scripts/gpu_mount.py
python3 scripts/gpu_events.py "$probe"
python3 scripts/avatar_selection.py --framework "$livliv"
python3 scripts/studio_reload.py "$livliv"
python3 scripts/gpu.py "$livliv" --studio ../livliv-nsh
```

### Sakura follow-up

The three failures at `0bad07a` also reproduced in reduced headless NSH 0.9.0 (`24aaed6`) cases using Sakura's callbacks and controlled I/O. The tray callback did not request termination, no turn was saved before completion and a late LivLiv load could replace the requested VRM. Replaying the corrected callbacks reversed each result. NSH's native runner also passed the existing avatar-loading case and the three regeneration cases. These probes do not exercise a physical tray click or a live remote service.

Sakura `bed4cf0` requests termination through `Application.quit()`. `ea86687` serializes conversation writes, saves the user turn before the request and checkpoints visible partial responses. Subsequent checkpoints are spaced by two seconds. Abrupt termination can lose unsaved deltas and storage errors can still prevent persistence. `ddbbf23` stages independent handles and rejects superseded selections. On Zig, the actual tray handler and model controller passed with both loaders. The pending-prompt and interrupted-turn probes inspected SQLite after reload.

```sh
python3 scripts/sakura_quit.py "$bridge" "$sakura" "$livliv"
python3 scripts/avatar_selection.py "$bridge" "$sakura" "$livliv"
python3 scripts/sakura_acceptance.py "$bridge" "$sakura" "$livliv" ../sakura/native-zig/zig-out/lib/libsakura_native.dylib
```

## M2.2 results

**M2.2 passed framework acceptance.** The three product failures at Sakura `0bad07a` have since been corrected upstream in the application. See [Sakura follow-up](#sakura-follow-up). The reference implementation and fixtures are from Native Shell `e6c09eac4`. Timings compare Zig builds on the same Mac.

### M2.2 desktop framework

| Area | NSH reference under `crates/` | Implementation and evidence |
| --- | --- | --- |
| Window kinds and blur | `nsh-core/src/desktop/window.rs` (`for_kind`), `nsh-platform-macos/src/window.rs` (`PendingBlur`) | Check explicit grants before applying kind defaults. Defer dismissal until AppKit has settled the next key window. A child panel keeps its popup open. Hidden panels stop their pointer polling timer. |
| Tray | `nsh-platform-macos/src/tray.rs` (`replace_menu`, `attach_menu`) | Retain the tracked menu. Replace its contents when rows change and use the latest callback tags when they do not. Zig also coalesces consecutive tray snapshots in a commit. Intervening desktop commands preserve order. |
| Lifetime | `nsh-core/src/desktop.rs` (`ApplicationOptions`), `nsh-core/src/core/mod.rs` (`flush_windows`) | Load the manifest mode once per generation, including detached archives. Respect script overrides and distinguish an implicit main window from a declared scene. A replacement window in the same commit prevents a spurious last close and quit. The implicit quit default applies only in the commit that closes the main window. |
| Permissions | `nsh-core/src/core/mod.rs` (`allows_application`), `nsh-core/src/access.rs` (`check_window`) | Keep host launch policy separate from script permissions. Denied main window operations cannot dispose an authorized child. Standalone projects keep application access. |

The [desktop probes](MACOS_PARITY.md#macos-menu-bar-tray-and-application-lifecycle) and [window probes](MACOS_PARITY.md#secondary-windows) run offscreen with both loaders. The Sakura integration check used `desktopWindows.ts` at `0bad07a`. All 30 steps passed with source and with detached bytecode. The fixture substitutes callbacks for Quick Ask and the pet. It observes the framework shutdown signal. The previously reported full-app tray quit issue remains open.

`mise exec -- zig build`, `mise exec -- zig build test` (122/122) and `NSH_ROOT=../native-shell mise exec -- scripts/ci.sh` passed. The M1 replay still passes 18 of 26 cases on both loaders. Eight remain blocked on both, giving 200 passed and 192 unreached assertions in total. All five negative controls rejected their altered input.

### Tray update cost

Create a temporary `App.tsx` outside any project with this workload.

```tsx
import { mount, Text, signal } from "nsh";
import { Tray } from "nsh/desktop";
const label = signal("Refresh");
const set = (n:number) => Tray.set({
  title:[{text:String(n)}], tooltip:"Status "+n,
  onClick:()=>label.set("click"+n),
  menu:Array.from({length:40},(_,i)=>({label:"Action "+i,onSelect:()=>label.set(n+"/"+i)}))
});
set(0);
mount(()=> <Text onPress={()=>{ for (let n=1;n<=100;n++) set(n); }}>{label()}</Text>);
```

Set `entry` to the file path. Build each revision with `mise exec -- zig build -Doptimize=ReleaseFast`. Save both binaries, then set `bin` to each executable in turn.

```sh
"$bin" --headless --trace --tsx "$entry" --press Refresh \
  --expect-desktop '{"tray":true,"title":"100"}' \
  --desktop-event '{"event":"trayMenu","path":["Action 37"]}' --expect-text '100/37'
```

Discard one warmup per binary and alternate order for 11 pairs on the same Mac. Compare median `desktop_us` at `mount_work=2` and `dispatch_us` at `trigger=press`. From `4846c2d` to `9bbc97e`, the native desktop median fell from 20,019 to 144 µs. JS dispatch took 7,822 and 7,433 µs respectively. These are 100 synchronous publications of a 40-item menu inside one event. The measurement excludes live menu tracking, display latency and updates across separate commits.

### Audio, networking and async resources

| Area | NSH reference under `crates/` | Implementation and evidence |
| --- | --- | --- |
| Playback | `nsh-core/src/runtime/audio.rs` (`settle`, `close`), `nsh-platform-apple/src/audio.rs` (`report`) | A serial audio queue reports completed handle IDs in batches. The VM no longer polls every 10 ms while decoding. File reads respect grants and bypass the JS heap. Disposal settles waiting calls immediately. Reload disconnects the old VM without joining the decoder. A shared player can outlive the owner of a listener. |
| Uploads | `nsh-platform-macos/src/net.rs` (`write_body`), `nsh-js/src/web/fetch.rs` (`send_body_chunk`) | Check grants before pulling a streamed body. Let a 64 KiB pipe and a single outstanding chunk regulate reads. The writer runs off the engine and URLSession delegate threads. [Loopback tests](MACOS_PARITY.md#networking) observe bytes before EOF, abort at the peer and check pending work and listener counts. |
| Reactive loads | `nsh-core/src/resource.rs` (`Runs`), `nsh-js/src/resource.rs`, `nsh-js/src/host.rs` (`run_jobs`) | Lazily install the JS helper over the existing Zig reactive graph. Keep the last value on failure. Detach the stale result callback and abort its signal on replacement or disposal. Drain jobs queued by effect cleanup before publishing the batch, including after the final socket closes. The original `core-resource` case passes all 51 steps on both loaders. |
| Model ownership | `nsh-core/src/resource.rs`, `nsh-engine/src/gpu.rs` | Stage each load in a separate native handle. [The framework probe](MACOS_PARITY.md#overlapping-sakura-avatar-selections) delays older results, checks renderer stats and GPU pixels after selection, failure and retry, then unmounts during a load. The producer releases its discarded handles. A native decode may still run to completion. |

### Acceptance and limits

- [Sakura framework checks](../../scripts/sakura_acceptance.py) passed 7/7 at `0bad07a` with the original SQLite and Zig adapters. History and streaming ran from TSX, detached NSHB and a relocated bundle. The source-only reload check rejected two broken edits, installed two replacements and observed the old connection close. Each streaming run finished all seven requests, including one abort, with zero registered fetch listeners and zero pending transports. The reload trace intentionally captures one pending request in the outgoing VM.
- Original ASR, duplex and speech clients used a loopback peer and 80 ms of synthetic PCM. [VoxLoom](MACOS_PARITY.md#command-select-and-audio) passed 26 steps with both loaders and a silent clock. The framework model test used the LivLiv extension and assets from `fe8fed4`. Every run released seven handles and the last GPU layer. No app checkout was changed.
- All three app entries compiled with zero binding errors and passed strict types. The [import audit](../UPSTREAM_IMPORTS.md) gained `core/core-resource`, moving from 143 to 144 of 253 linkable cases. There are 197 distinct missing module/export pairs. The Mac subset remains 18/26.
- At `0bad07a`, product failures included losing a pending or interrupted turn on successful reload, [tray quit](MACOS_PARITY.md#macos-menu-bar-tray-and-application-lifecycle) leaving the app hidden and [an older selection replacing the current renderer](MACOS_PARITY.md#overlapping-sakura-avatar-selections). Framework cancellation cannot undo writes a producer has already made to a shared renderer.
- Live audio devices, remote streams, long-running external sessions, key-window transitions, menu tracking, OS shortcut conflicts and actual application termination remain unverified. `Application.restart` stays in M3.

### Reproduce M2.2

Set `bridge`, `sakura` and `livliv` to the three [native adapters](../NATIVE.md). Run from the repository root with the sibling checkouts present. The CI invocation includes the framework model probe and the seven Sakura checks. Omitting the adapter variables skips those optional checks.

```sh
mise exec -- zig build
mise exec -- zig build test
NSH_ROOT=../native-shell NSH_ZIG_PLUGIN="$bridge" SAKURA_PLUGIN="$sakura" LIVLIV_PLUGIN="$livliv" mise exec -- scripts/ci.sh
python3 scripts/sakura_ws.py "$sakura"
python3 scripts/upstream_imports.py --root ../native-shell --json .cache/upstream-imports.json
```

For isolated checks use `python3 scripts/http_checks.py` and `python3 scripts/avatar_selection.py --framework "$livliv"`. The latter does not require the Sakura app or its adapters.

### Streaming upload cost

Save a ReleaseFast executable from `e6fe0b5` as `$before`. Build the new revision with `mise exec -- zig build -Doptimize=ReleaseFast`. Run `python3 scripts/bench_upload.py --baseline "$before" --runs 25`. The headless client generates 128 chunks of 64 KiB on demand. The loopback peer verifies the 8 MiB total. The script discards one warmup per executable and alternates run order. Peak RSS is per process from Darwin `wait4`. Elapsed time includes process launch and shutdown.

| Pairs against `041ef4b` | Median peak RSS before / after | Median elapsed before / after |
| --- | --- | --- |
| 9 | 49.50 / 23.64 MiB | 24.35 / 25.85 ms |
| 25 | 49.42 / 23.58 MiB | 25.11 / 24.36 ms |

Median peak memory fell by about 52% in both runs. The elapsed differences changed direction. These results support a memory improvement only. A producer can still enqueue a large buffer, and a slow clone may accumulate unread chunks.

## M2.1 results

**M2.1 passed framework acceptance.** The [application matrix](MACOS_PARITY.md#mymd-data-safety) runs the original entry, real Rust Vault and independent main and settings engines in private homes. The historical measurements below predate the [application fix](#mymd-follow-up).

Measured on 2026-12-13 with mymd `aca9c9f`, the entry SHA-256 prefix `8bbca13365ce` and the trusted adapter `5be31be94445`. The two Zig runs used the same ReleaseFast binary `5da841f7ea80`. The second row records the original save-guard experiment. For the committed fix see [mymd follow-up](#mymd-follow-up).

| Application | Source | Detached NSHB | Moved .app | Total |
| --- | ---: | ---: | ---: | ---: |
| Original | 8/18 | 7/17 | 7/17 | **22/52** |
| Temporary guard | 18/18 | 17/17 | 17/17 | **52/52** |

Only source can rebuild a dependency, so its denominator includes one additional check. The original notebook and reload subset passed **22/22**. The full original command correctly returned 1. For every failed case, Python checked the bytes on disk and the persisted note selection. The cases count executions, including three forms of the same app.

| Check | Independent observation |
| --- | --- |
| Composition, Markdown and preview | Commit marked text, retain combining accents, render split preview, compare UTF-8 bytes and restore the Unicode filename with a newer sibling present. |
| External edits and conflicts | Check clean reload and both answers to the conflict dialog. A competing write immediately after a local save must trigger conflict on the next local save even when mymd filters its own watcher events. |
| Failed and interrupted writes | Remove directory write permission, check the error, editor and original bytes and restore permission for same-session retry. Limit the child to 4096-byte files to interrupt a staging write inside a multibyte sequence. Check that an orphaned staging file stays separate. |
| Busy switch | While the first save awaits acknowledgement, edit again and select another note. Verify both files and reopen the selected note and the previous draft in a fresh process. |
| Settings and teardown | Four open/close cycles and a fresh process ending with settings open. The child reused its engine, reset tab state and persisted the font and palette. Its four-cycle run created and dropped 11 Vault handles with one live at peak. The main VM created and dropped two with a peak of two. No pending or queued child requests survived. |
| Source reload | Edit `src/ui/readerWidth.ts`. Observe the actual error overlay after syntax failure and confirm the edit reaches disk. Reject a throwing dependency without replacing the previous editor. Observe an external write in that editor. Accept two repaired builds, clearing the overlay, and observe another write between them. Generations 0, 2 and 3 each released both Vault handles. |

The two product defects explain ten failing cases per loader.

1. After the local write fails, `doSave` records the error but `flushSave` never communicates failure. `openNote` replaces the dirty editor and persists `other.md`. The original bytes are intact but the new draft is inaccessible.
2. No main-window close guard or quit handler flushes the pending save. Three routes (window close, ordinary quit, system quit) each cover three states. At 200 ms the note still has the old bytes. During an outstanding save only the earlier edit reaches disk. With writes denied the request proceeds instead of keeping the editor available.

The application pins nsh 0.9.0. Compare its actual test runner (`24aaed6`) with the pinned gallery checkout (`e6c09eac4`) separately. The [comparison](MACOS_PARITY.md#native-shell-comparison) checks a normal autosave first, then a close with pending changes, a close with writes denied, a failed switch and a quit notification. Pause the test clock before typing. Merely enabling a manual clock allows animation settling to advance the timer past autosave. The original passed autosave, failed both close checks and the switch, and received the quit notification without terminating. The last observation does not decide OS termination. With the experimental save guard all five outcomes passed. Busy writes and system termination were injected on Zig. The three directly matched failures and the missing guard establish the application cause. The Rust headless driver did not exercise a real system quit.

The historical experiment checked for a clean document after flushing, waited for an in-progress save and preserved explicit conflict reload. A failed quit cancels the request. Retrying after permission repair saves the exact draft without restarting. The Zig runtime leaves application save policy, conflict decisions and debounce timing with the app. Normal native wrappers retain their size. Trace adds per-class high-water marks and reports completed drops only after the VM finalizers run.

### Regression checks

`mise exec -- zig build`, `mise exec -- zig build test` (122/122) and `MYMD_PLUGIN="$plugin" NSH_ROOT=../native-shell mise exec -- scripts/ci.sh` passed. CI repeated the 22 original notebook checks and both Mac replay loaders. The Mac result was unchanged at 36 passed executions and 16 blocked executions across 26 cases. Each loader reached 100 assertions and left 96 unreached. On `e160b3b`, all 15 existing application checks plus the shared resource fixture passed. The mymd entry had 46/46 files parsed, 86 modules, zero binding errors and no strict TypeScript errors or warnings. The temporary application copy also had zero strict diagnostics. The original native callback and application suites passed, including the two-engine rejection and recovery fixture. The independent upstream import check remained 143/253 overall and 18/26 on macOS. Only existing regression checks ran for Sakura and LivLiv.

An early concurrent run reported one `OffscreenRenderFailed` during a fresh launch. The original check did not identify the predicate. The host now reports separate missing-content, GPU snapshot, panel and activation failures without relaxing any condition. Serial matrix runs did not reproduce it. Treat the cause as unknown.

### M2.1 performance

Compare M1 `fdb63b362802` to M2.1 `5da841f7ea80` on the same Mac with ReleaseFast. Alternate the order in each pair and discard one warmup per binary per series. Wall-clock results varied substantially. Keep the small median increases visible without inferring a consistent speedup or slowdown.

| Offscreen metric | First series, M1 → M2.1 | Repeat | Longer repeat |
| --- | ---: | ---: | ---: |
| Original mymd threaded startup, median ms | 70.04 → 88.14 | 69.95 → 71.89 | 68.50 → 71.12 |
| Decorated Markdown fixture, median initial mount ms | 235.84 → 187.25 | 324.21 → 379.93 | 240.24 → 239.78 |
| Heading edit, median dispatch ms | 19.11 → 14.18 | 22.47 → 21.55 | 19.41 → 18.81 |
| Heading edit, median mount ms | 12.82 → 10.78 | 14.75 → 13.87 | 13.80 → 14.19 |
| Two-engine archive fixture, median peak RSS in MiB | 78.0 → 78.2 | 77.8 → 78.1 | — |

- Use `measure` in [bench_bundles.py](../../scripts/bench_bundles.py) for `StoatMD` with a fixed archive and adapter, a new private vault per launch, and each CLI binary in turn. The 10, 10 and 30 measured pairs mounted 288 initial items every time, with tracing off. In the last series M2.1 was slower in 16/30 pairs. The nearest-rank p95 was 126.56 → 91.74 ms. This measures time to the first nonempty mount. It excludes presentation and completion of later asynchronous reads.
- Run `scripts/bench_editor.py --mymd ../mymd` with `--baseline`, `--bin` and `--runs` set to 7, 7 and 14. The fixture uses the app's original decorations and synthetic input with trace enabled. Run `scripts/bench_archive.py "$plugin"` with the same two binaries twice for seven pairs each. Peak RSS is for that synthetic two-window archive. Neither benchmark measures retained OS watcher memory or interactive frames.

### mymd follow-up

At mymd `7ea039a`, leaving a dirty note after a failed write and quitting before autosave both reproduced on TSX, detached NSHB and a relocated bundle. The application fix `c447c29` shares a pending write, saves later edits, invalidates stale reads and refuses to replace a dirty document. A close or quit now waits for a clean note. A rejected system quit is explicitly cancelled. All 52 checks passed on the fixed source and again on the local merge `8a6f431`. The same merge passed all five Native Shell save checks. The separate mymd suite on `c447c29` passed 131/132. The scroll position restore test timed out even in isolation and does not import `MacShell.tsx`. All framework runners use the applications as checked out.

### Reproduce M2.1

Run [verification](#verification-cadence), the [app matrix](../MACOS_PARITY.md) and the [reference runner](MACOS_PARITY.md#native-shell-comparison). Set `MYMD_PLUGIN` to the trusted adapter path for CI to include the original `--notebook` subset. Use `scripts/mymd_safety.py` without a case filter for all 52 checks. The normal CI gate includes a threaded editor input check and rejects `--watch-editor` without `--watch`.

Do not infer protection against an abrupt process kill, power loss, equal-millisecond external writes or replacement of a dirty editor by a successful developer reload. The test saves before accepting a replacement. A foreign write during mymd's four-second self-write filter can go unnoticed in a clean editor. The conflict check covers the next local write. Immediate refresh remains unverified in that interval. Physical IME candidate interaction, system logout and interactive presentation remain unverified.

## M1 results

Verified on 2026-12-13 with Zig project `b4050bc`, Zig 0.17.1, Python 3.14.3 and macOS 27.0.1 on arm64. The reference remains Native Shell `e6c09eac4`. Both domain directories, application revisions and adapter hashes match M0.

**18 of 26 cases passed with both loaders. Eight are blocked at link time.** The [runner](../../scripts/macos_replay.py) reads all cases from the two upstream scripts. Each linkable case mounts its original default export in an isolated main window. Every TSX execution has a corresponding NSHB run with the staged source removed. All 12 earlier pilot results stayed green. A second ReleaseFast run reproduced all 52 result rows exactly. No assertion failed in the final run.

| Increment | Cases | Steps per loader | Assertions per loader | Evidence |
| --- | ---: | ---: | ---: | --- |
| M0 pilot | 6 | 61 | 43 | Window lifecycle, grants and denial |
| M1.1 | 7 | 46 | 21 | Home directory denial, four keymaps, dialog and sheet focus |
| M1.2 | 5 | 51 | 36 | Desktop props, window parts, materials, Select and tray |
| Executed and passed | **18** | **158** | **100** | 8 headless and 10 offscreen cases per loader |
| M1.3 link blockers | **8** | **114 unreached** | **96 unreached** | Shared preflight, no VM started |
| Inventory | **26** | **272** | **196** | 16 macOS and 10 desktop cases |

Steps exclude preambles, gallery navigation and 79 `covers` claims. Of the claims, 28 belong to passing cases. Each loader ran 66 text checks, nine absence checks, 11 property checks, one absent property check, ten style checks, one absent style check and two frames. Actions comprised 26 taps, 23 keys, three virtual waits, four touches and two tray events. Unreached assertions include five log checks. The two-loader JSON reports 36 passes and 16 blocked rows, 200 passed assertions and 192 unreached. A blocked row records why that loader could not start.

**Regression evidence.** The upstream-enabled CI passed with 122 Zig tests. In private script copies the [negative controls](../../scripts/test_macos_replay.py) produced the expected first failures on both loaders for the second window count (desktop line 28), a wrong close control (desktop 90), missing glass interactivity (macos 244), and a one-point error in the second Select frame (macos 269). An unsupported action at desktop line 17 blocked the plan. All five commands exited 1. CI also checks the complete domain file hashes and rejects changed blocker diagnostics or export sets.

The independent import audit stayed at 143/253 overall and 18/26 Mac cases. All 15 application probes and the shared resource probe passed. Syntax, entry, module and strict TypeScript results match the [M0 table](#m0-results). These are isolated probes. Daily use through the three original entries remains M2 work.

### Behavior and implementation

- **Keys.** The first M1.1 run failed five cases on both loaders after Tab. The test driver dispatched the binding but never advanced focus. Following `nsh-core/src/keymap.rs` and `input.rs` (`tab_order` and `tab_stop`), resolve a non-consumed Tab after the callback, within the active modal or window. Reuse the mounted AppKit traversal, retain only the current and adjacent stops and send blur before focus to the engine. [TabRouting](../../tests/compat/TabRouting.tsx) also covers a consumed key, reverse traversal and a skipped view. No system key event or first responder change is requested.
- **Select and tray.** The Select script failed at macos lines 262 and 270. Its second popup overlaps the point on the named view. Like `nsh-testing/src/headless/touches.rs` (`touch_down`), a scripted text touch follows the named target with local coordinates. The native pointer path still hit-tests. The [Popover test](../../tests/compat/Popover.tsx) checks outside dismissal without an extra press. Both tray events share the click emitter, following `nsh-platform-macos/src/tray.rs`. The test button has no status item. The supplied frame and missing bounds exercise different payloads.
- **Window parts.** As in `nsh-platform-macos/src/input.rs` (`window_part`) and `window.rs` (`control_window`), a nearer control or resize edge takes precedence over a draggable ancestor. Zig packs drag, control and edge in the existing 32-bit event mask. AppKit reads the mounted values on the hit path. The native event handler calls Zig to clamp geometry from the initial frame. [Drag](../../tests/compat/Windows/Drag.tsx) checks the main and secondary window, accessibility role, hit regions and resetting props.
- **Materials.** Follow `nsh-core/src/effects.rs` and `nsh-platform-macos/src/{visual,decor}.rs`. The prop survives style replacement and takes precedence over glass. The outer layer owns the blend filter. Reuse the effect view when only material parameters change. [Material](../../tests/compat/Material.tsx) caught an additional failure when a material had no blur. The fix preserves that view and restores glass when the prop clears. CI checks one mount item for a changed material and zero for a repeat, with no node creation, deletion, frame change or outer layout in either update.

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

### Reproduce isolated cases

The M1 results above are historical. The [current gate](#reproduce-m3) is strict across all cases. To examine a single case, use `python3 scripts/macos_replay.py --case macos/base-select-cover --loader bytecode`. Use `--compare` with a previous JSON report to separate verdict changes from input changes.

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

Run from the repository root with a freshly built binary and Native Shell at `../native-shell`. Use the [app check command](../MACOS_PARITY.md) for all three applications. To isolate one check, for example, run `python3 scripts/macos_apps.py --no-workflows --syntax --project mymd`.

```sh
python3 scripts/upstream_imports.py --root ../native-shell --json .cache/upstream-imports.json
python3 scripts/macos_replay.py --suite pilot --json .cache/mac-pilot.json
python3 scripts/macos_replay.py --case desktop/window-open --loader bytecode
python3 scripts/macos_replay.py --suite pilot --compare .cache/mac-pilot.json --json .cache/mac-repeat.json
```

The scanner and replay share `mac_suites`. Join by `domain/case`. The report's `results` only includes requested cases and loaders. Missing rows are untested. Look at `first_line`, `reason` and individual step statuses on failure. A blocked or failed run exits nonzero by default. `--compare` tracks selected IDs and loaders, flagging changes to the reference revision and domain files separately from verdict changes. CI writes `.cache/macos-replay.json` when `NSH_ROOT` is set.

## Baseline

Pre-M0 snapshot of 2026-12-13 with Zig project `8d6a0c4`, Native Shell `e6c09eac4`, Sakura `0bad07a`, LivLiv Studio `fe8fed4` and mymd `aca9c9f`. The [audit](../UPSTREAM_IMPORTS.md) records the full upstream revision. All counts refer to these versions and the local native adapters.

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
2. **Inventory the two Mac suites.** Extend [the existing scanner](../../scripts/upstream_imports.py) or share its case discovery with the runner. Read `tests/compat/cases/{macos,desktop}/script.txt` by `tap id:case-…` boundaries. Preserve the domain preamble, viewport, manifest, theme, local assets and script line numbers. The pinned inputs contain 16 + 10 cases and 79 `covers` lines. Record those lines as claims, separate from assertions.
3. **Replay a small, varied set.** Reuse [run_reference and run_case](../../scripts/compat.sh). Port the existing four checks for `desktop/window-open`, `window-element`, `window-ref` and `window-access`. Add `desktop/launch-at-login` and `macos/application-refused`. The last two exercise opposite grants, asynchronous errors and invalid arguments without using system Login Items. Preserve the original default exports. Use an isolated mount while unrelated imports block the full domain app, and label this mode. Excluding gallery navigation, the six cases contain 37 `expect` and six `absent` assertions, 17 taps and one wait per loader. Account for **43 assertions per loader** and report any unreached steps after a failure. Their ten `covers` lines add no assertions.
4. **Demonstrate detection.** Run each case from TSX and detached NSHB, with the staged source unavailable during archive execution. Record all 12 outcomes and the first mismatching step. Change one expected value in a temporary copy and confirm the correct step fails. Feed an unsupported action and confirm it is reported. A real mismatch gets a minimal reproduction. Never edit a reference expectation to make the run green.

Finish with the three independent app results, a machine-readable inventory, a concise diff against the baseline, one-command reproduction for a single failing case and the full pilot, and the upstream-enabled CI result. Require all 12 executions to reach a verdict with zero silently skipped actions. A reproducible runtime difference may remain red in the report. A broken runner cannot count as a verdict. Keep passing checks as regression tests.

## How to compare behavior

Use [Native Shell's compatibility contract](https://github.com/longbridge/nsh/blob/e6c09eac4f889563f846dc2f838abe999b7074f0/docs/dev/compatibility.md) and the original scripts as the first reference. Follow the reference's check that an assertion is sensitive to the behavior it claims. For unclear or uncovered behavior, run the same minimal case on both runtimes in an isolated environment. Label upstream expectations, paired executions, Zig-only regressions and interactive observations separately. If a safe reference runner is unavailable, record the missing comparison.

- **Select work.** Sort failures by user impact, reproducibility, shared root cause, dependencies and cost. Group cases blocked by one missing primitive. After fixing it, rerun every dependent case. A newly visible error may have been hidden behind a previous link failure.
- **Read the implementation before choosing the design.** Follow public declarations and registration through `nsh-js`, `nsh-core`, `nsh-base` and `nsh-platform-macos` as applicable. Record the upstream path and symbol, event order, state owner, thread boundary, allocation strategy and cleanup. For example, compare `runtime/desktop_files.rs` and `file_requests.rs` with the Zig file worker and Apple picker. For lists see the [paired measurements](../LIST_PERFORMANCE.md).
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

For app failures, compare unmodified source on both engines with matching adapters and data. If both fail, preserve independent evidence of the app or shared dependency issue. If Zig alone fails, reduce it to a framework or adapter test. Report results by application revision. Do not mark the original app as passing or change a global framework rule to hide a caller bug.

## Native and performance checks

CI and default automated checks must be headless or offscreen. Never activate or order their windows onscreen. A separately authorized interactive run may activate dedicated test windows. Keep synthetic events inside that test process and yield to the user if they switch applications. Verify those invariants on startup, secondary windows, reload and teardown. Use temporary homes, fake events, private pasteboards and loopback services. Do not modify real files, Login Items or shortcuts, launch Finder, restart a real app or access a microphone during tests.

Measure mount, list scrolling, editor typing, streaming Markdown, model switching and repeated reload/close cycles from the first affected milestone. Compare the same release workload on the same Mac. Alternate run order and separate warmup from samples. Use the previous Zig build for regression checks and Native Shell for parity when both can run equivalent work. Keep startup medians, latency distributions, peak and retained memory, layout counts, native operations and dropped frames separate. Record sample sizes and repeat noisy comparisons before making a claim.

- Use deterministic CI checks for bounded recycled cells, unchanged rows avoiding relayout, released owners and stale callbacks. A faster implementation that changes observable behavior fails.
- Use [list](../LIST_PERFORMANCE.md), [editor](../../scripts/bench_editor.py) and [bundle](../../scripts/bench_bundles.py) workloads for profiling. Offscreen first mount excludes display presentation. Collect real frame timings, IME candidate handling, VoiceOver, Dock, Finder, menu tracking, global shortcuts, live media and login behavior in a separately scheduled interactive session. Leave these unverified until observed.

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
