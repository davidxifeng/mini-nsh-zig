# 历史记录 · macOS 应用兼容性

> 这是截至 2026-12-15 的英文实验日志。版本、命令与结论对应各节当时的环境。请先读[中文指南](../MACOS_PARITY.md)，再按需查阅[历史记录目录](README.md)。

The acceptance targets are the sibling checkouts of Sakura, LivLiv Studio and mymd. The goal is to develop, run, debug and package the actual applications with mini-nsh-zig on macOS. The Web and iOS backends are deferred.

Use the [roadmap](../ROADMAP.md) to choose the next milestone. These notes collect results from multiple revisions. The [M0 results](MACOS_PORTING.md#m0-results) record the independent checks after fixing the archive expectation that interrupted the combined probe at `8d6a0c4`.

With [the native adapter](../NATIVE.md) loaded, mymd’s full entry compiles. The headless probe runs its original Rust Vault against a temporary directory from source and a detached archive. Coverage includes type declarations, class identity, text and binary I/O, stale writes, errors and disposal. The async probe combines the app’s actual librarySearch.ts and Rust background full-text search with 200 ms of virtual debounce time. It checks concurrent reads, conflict-aware writes, rejection and pending-task teardown. The engine drops stale generations before looking up a task by ID. See the callback and [AppKit component](#native-appkit-components) probes below for separate coverage.

The [combined extension probe](../../scripts/extensions.py) type-checks all three generated declaration files together, switches the LivLiv NeDO mesh preset, queries idle recording state, loads Sakura’s Zig library, checks the data directory and echoes a binary slice asynchronously. It runs from source and detached bytecode. It opens no recording device or GPU surface. Each adapter has a VM-local reactive runtime. Explicit System arguments get the host data directory. NSH's separate ambient data_dir() helper still has no public setter on that runtime.

The same extension probe also runs Sakura’s original attachment service. It stages a picked Unicode text file and a JPEG converted from TIFF, verifies the bytes on disk, and checks that an oversized document only produces metadata. The test uses synthetic selections, private data directories and no network.

The [conversation probe](../../scripts/conversations.py) stages Sakura's original conversationStore.ts, sqliteConversationStore.ts and sqlite.ts. Each repository writes two identical attachments to a temporary data directory. A fresh process reads the saved chat from detached bytecode after the sources have been removed. The probe verifies deduplication by SHA-256, recovered attachment bytes, normalization of interrupted messages and FTS5 lookup. An independent SQLite read verifies the stored payload so a silent fallback to JSON fails the test.

The [callback probe](../../scripts/native_callbacks.py) loads an NSH module with a class that retains JS functions. It checks synchronous returns, ordered posts, asynchronous promise resolution and rejection with exception details, then confirms the next call succeeds. A loop creates 6,000 unreachable JS and native class cycles and checks that collection begins while a live instance stays callable. The host traces only uniquely owned class callbacks and invalidates handles at VM teardown.

The [ModuleCx fixture](../../tests/native/callbacks/ModuleOps.ts) exercises the v5 call modes with both loaders. It uses a private pasteboard to interleave JS and native commands and checks that a failed argument conversion or native panic leaves subsequent calls usable. A panic drops the actions queued by the failed function. In a second run, two hidden windows prove that the module call runs off the main thread and that closures from both engines execute on the main thread in the requested sequence. The adapter lazily creates an NSH dispatcher for these ops because NSH keeps the action list private. No app views are created in that dispatcher. Adapters without context-taking exports omit it.

ABI v6 routes desktop replies to the module context that submitted them. Only the engine retains the context pointer. The [dialog probe](../../tests/native/callbacks/Dialogs.tsx) opens a nonactivating panel and interleaves two native prompts, two action sheets and a JS dialog. Closing the panel answers both active and queued native requests with index -1. VM teardown drops unanswered requests without entering user code. Programmatic dismissal matches both the module context and its dialog token before sending the globally unique request ID to AppKit. The probe retracts an active and a queued sheet twice each while a second window keeps its own prompt.

On macOS the dispatcher waits for pasteboard acknowledgements. Text and HTML writes return `Written` or `Failed` in order. The quota fixture fills 255 of 256 desktop request slots, queues the first native write and rejects the second before the first reply arrives. It checks both results and the private pasteboard contents.

ABI v7 exchanges the selected appearance, system dark preference and locale using a fixed-size value per dispatcher turn. Unchanged values skip NSH environment updates. The fixture overrides the language, checks JS and native reads, switches back through JS and restores the system preferences. AppKit applies the requested appearance to each surface independently, including panels opened later. The Zig menu keeps its configured labels when the dispatcher regenerates its internal defaults.

Each dispatcher has a single background subscription. NSH wakes the VM when spawned work is ready. The earliest outstanding NSH timer arms a Tokio sleep. Idle subscriptions neither poll each frame nor hold up `--await-native`. The fixture awaits two AppKit main-thread results across a timer and posts the answer to JS in both engine threads.

The same probe checks the v4 macOS adapter with real files. The NSH core checks both the app's declared roots and the host's directory grants. A narrow model folder allows a Unicode filename but excludes its sibling, an outside path declared by the app alone and a symlink to that outside path. With either set of grants empty, all four checks fail closed. Both source and archived projects exercise this path.

The [subscription probe](../../tests/native/Subscriptions.tsx) in `scripts/extensions.py` loads Sakura's original SQLite wrapper, the Zig bridge and the audio extension. It subscribes to a named in-memory database and checks Unicode payloads, typed bytes, filtering, arrival order, repeated stops and teardown across a conditional remount. The audio listener is attached and stopped without recording. Both probes run from source and again after removing the staged source directory.

## Native AppKit components

The [component probe](../../scripts/components.py) builds a trusted NSView extension, checks TSX declarations and exercises the same control from source, detached bytecode and a relocated signed development bundle. It verifies native bounds, a fixed width with reported height, null versus removal, changed props, numeric bindings, ref commands, worker events and disposal. The component checks that the test process is inactive and its window stays hidden. A context is tied to its original surface and VM generation. Tests drain worker callbacks without running the application event loop. This extension interface is specific to the Zig host. Upstream Rust AppView factories require an AppKit adapter.

With `NSH_ROOT` set, the compatibility suite runs the original `queries/NativeComponent.tsx` through both loaders. The headless driver checks the toggle name and exact props, sends a change, and verifies that removing the title drops that key. The local fixture covers commands, numeric animation samples, absent nodes, ordinary views and components without listeners.

The same probe loads the unmodified upstream `examples/embedded/App.tsx` with a real NSButton registered under `embed.badge`. Its target sends a tap without synthesizing OS input. Both loaders check the callback, the `pulse` command, updated text and color, host messages and the greeting's 20-point offset from CSS environment lengths.

## Full application workflows

- [mymd](../../scripts/native_apps.py) loads a private vault through the original App.tsx. Each 64-step run checks the two-stop window gradient, the sidebar footer's top border, the three shadow layers around the clipped workspace, toolbar opacity on mouse entry and exit, edits Unicode text in TextKit, waits for autosave, checks the split Markdown preview, searches the vault and renames another note through the context menu. A name collision must preserve the proposed name and allow a second attempt in the same dialog. The test reads the files and preferences from disk and adds a newer note before restarting from bytecode to check selection recovery.
- An 18-step autosave test makes a temporary vault read-only, checks for a permission error and verifies that the disk copy is unchanged while the Unicode draft remains in the editor. It restores write access, waits for the original watcher to notice a new note and edits again to trigger a successful save. Four more steps check the saved draft after restart. Both source and bytecode runs require an unprivileged user so directory permissions take effect.
- A separate 27-step notebook run waits for mymd to persist the path of the file it read. An external writer changes the clean note and adds two more. The actual Vault watcher drives a sidebar refresh and editor reload. For each new note, the writer changes the disk copy after mymd reads it. The test edits in TextKit, waits for the conflict prompt and checks both decisions (reload, keep local) in the editor and on disk. The source and archive each get a fresh vault.
- The same script launches mymd’s original SettingsApp through `host.params.settingsWindow` with a temporary vault. Its 23 steps check preference messages, local storage isolation, typography updates on the current tab, hide and reopen events and the selected rendering mode’s bold text. The headless test uses fixed replies for the main window and never activates the external Rust settings host.
- The 47-step paired settings test also runs the two original entry points concurrently in separate VMs with independent virtual clocks. A Zig adapter owns the SettingsWindow namespace. The main app drains the actual request queue, saves two preferences, updates the menu and publishes state back to the retained child. The test verifies closing, reopening and a fresh 10-step launch from the archive. Both AppKit surfaces pass the hidden, nonactivating window checks.
- [Sakura](../../scripts/conversations.py) accepts `--desktop "$sakura" "$livliv"` with the native adapters. Its original entry restores a seeded SQLite conversation and finds an FTS5 result. The 69-step run selects さくら from the original message card, composes 桜 with the native field editor, drops a local Unicode file on the composer, checks a pasted TIFF staged as PNG, opens Sakura Companion and Quick Ask together, edits a separate prompt, closes both, reopens Quick Ask by shortcut, checks that the draft survived, collapses the sidebar, opens chat search, changes appearance, attaches a document and checks the invalid temperature field and its native accessibility help inside the settings dialog. The test verifies the copied attachment. The model gateway stays offline.
- [Sakura image lightbox](../../tests/native/SakuraLightbox.tsx) mounts the original image dialog and store. Its 16 steps check a decoded PNG, zooming to the 4× limit around a point, panning to the end, returning to 1× and dismissing with Escape. The [zoom fixture](../../tests/compat/Zoom.tsx) checks native hit targets and offsets, animated and interrupted zoomTo calls, reduced motion, controlled values and changing limits. A separate pixel test checks the enlarged bounds. The test driver shares the native gesture path after event decoding. Physical trackpad input, wheel acceleration and rubber-band overshoot remain outside this test.
- [Sakura voice timeline](../../tests/native/VoiceTimeline.tsx) runs the original VoiceDiagnostics component and voice store. The 24-step test switches local pipeline preferences without starting a session. It checks the measured end after appends, preserves a 41-point reading position through freeze and resume, filters lanes and clears the trace. It runs again after removing the staged sources.
- [Sakura direct mode](../../scripts/sakura_http.py) starts an ephemeral loopback server and runs the original workspace. The server advertises a single test model, streams the first answer and keeps the second stream open. The test waits for partial text before pressing Stop, verifies disconnection, checks SQLite message states and usage and restarts the archive. The same server independently parses the application’s multipart upload, including the Unicode file name and binary content.
- [Sakura ACP](../../scripts/sakura_acp.py) runs the original `acpClient.ts`, `fxConfig.ts` and `kikyo.ts` against a temporary local `fx-agent` stand-in. The probe verifies one initialize request, session reuse, two streamed responses with Unicode and an embedded newline, and disposal. Run `python3 scripts/sakura_acp.py --sakura ../sakura` to test source and detached NSHB. It never contacts a model or starts the installed agent.
- [Sakura voice clients](../../scripts/sakura_ws.py) run the original KikyoAsrWsClient, DuplexBrainClient and KikyoSpeechWsClient against a loopback peer. An 80 ms synthetic PCM buffer produces partial, incremental and final text. The brain queues that text before readiness, resumes its clock and reports an interruption. The speech client cancels after one chunk and ignores stale PCM from the cancelled request during the next utterance. Both the source and detached archive runs are headless. No microphone or audio output is used.
- The desktop workflows run from source and bytecode with hidden AppKit views. [LivLiv Studio](#livliv-studio-on-metal) has separate GPU checks. These workflows still leave live input, the connection between mymd’s two native windows, real model inference and distribution unverified.

The import table below describes the result without registered libraries.

## macOS inputs and file transfers

The [drop test](../../tests/compat/FileDrop.tsx) sends local file URLs and web links through AppKit hit testing, including a nested input. The [paste test](../../tests/compat/InputPaste.tsx) verifies report-only mode, HTML, file URLs, size limits, and independent File byte slices. Pasted images keep their native data alive until the JavaScript file is released. The platform can supply encoded data before reporting its size. This implementation checks the limit before conversion and delivery. Promised files and browser drags offering only raw image bytes remain open.

The [composition test](../../tests/compat/InputComposition.tsx) drives marked text through the field editor. [Multiline inputs](../../tests/compat/InputArea.tsx) use a scrollable NSTextView. Its layout manager supplies content size after wrapping. The [writing probe](../../scripts/writing.py) also checks Japanese composition in mymd’s original YAML input with automatic corrections disabled. The Apple keyboard hints for capitalization and Return labels do not change the macOS hardware keyboard.

The tests use an unordered nonactivating panel, detached pasteboard items and synthetic input. System IME candidate windows, interactive Finder drags and user-initiated paste through the system menu still need live verification.

## Reproduce the checks

Run from the repository root with the macOS toolchain described in the [README](../../README.md). The project probes also use Python with Pillow. The optional syntax check uses Node as a JavaScript parser. The application compiler is Zig.

```sh
NSH_ROOT=../native-shell mise exec -- scripts/ci.sh
python3 scripts/macos_apps.py --syntax
python3 scripts/graphics.py --sakura ../sakura
```

The [application probes](../../scripts/macos_apps.py) copy source modules into temporary projects, run assertions, build bytecode, remove the staged sources and repeat the assertions. Screenshot checks use a hidden nonactivating panel. The probes never start the three full applications or invoke their external services. Use `--apps /path/to/apps` for a different checkout directory.

| Project | Verified in isolation | First unresolved import in App.tsx graph |
| --- | --- | --- |
| Sakura | ASIST Pop theme, original SegmentedControl with label checks, Slider with pixel checks, Button, Progress, modal and anchored controls, and duplex logger with isolated file roots and virtual time | `livliv-nsh-native` in `src/services/avatar.ts` |
| LivLiv Studio | original SliderRow and SegmentedControl, SVG icon pixels in two appearances, packaged voice assets, StageDirector timed reactions and Unicode subtitles | `livliv-nsh-native` in `src/avatar/state.ts` |
| mymd | Preference writes and reads through the original prefs.ts, debounced library search with a test vault, sidebar, SVG tint and raster logo, light and dark palette | `stoatmd/native` in `src/ui/appLogo.ts` |

The first source scan covers 153 Sakura, 26 LivLiv and 46 mymd modules. It includes App.tsx and non-test TS/TSX under src, excluding declarations. All 225 outputs parsed. The check does not link imports or verify types. The separate `--entries` check passes with the four native adapters and the sibling package root. The separate checks below measure linking and execution.

## LivLiv Studio on Metal

The [GPU probe](../../scripts/gpu.py) runs the original Studio entry with the [GPU-enabled LivLiv adapter](../NATIVE.md#gpu). The source run loads Kujira from the packaged `p01.livliv`. Bytecode runs press the app's own buttons to enable the cherry blossom shader and switch to the VRM avatar, Shiba pet, café scene with four occupants and NeDO cloth simulation. Tests inspect stage pixels, frame delivery and retirement of previous renderers. The same app's telemetry runs after a GPU tick and 250 ms of virtual script time.

The same probe cancels a short drag and completes a second drag on each of the five original renderers. These use the AppKit hit target in a hidden panel. On Pet and Scene the first two-point movement stays below the app's drag threshold. After moving 40 points right and 20 down, the Pet inspector reads −52° yaw and 15° pitch. The Scene inspector reads −46° and 22°. The other renderers check delivery and frame output without asserting a specific model hit.

The [renderer event probe](../../scripts/gpu_events.py) uses a real NSH render thread and a [typed TSX consumer](../../tests/native/gpu-events/App.tsx). It checks object and scalar payloads, Unicode, emission order, changed props, callback errors and remounting with both source and detached bytecode. The engine test additionally injects stale messages after detachment, deletion and across VM generations. Rebuilding the adapter enables the v2 event path. A v1 renderer still draws without event delivery.

The [animated renderer test](../../tests/native/gpu-events/Animated.tsx) drives a numeric expression and an optional second value through the native timeline. It reads the sum back from the renderer, checks the midpoint, unbinds both slots, removes the optional prop and rebinds after the animation ends. The trace checks that the samples are eight bytes for two floats and that the binding is sent only twice. Animated colors remain open.

The [shader readiness test](../../tests/native/ShaderReady.tsx) verifies the initial frame, paused uniform updates, source replacement and self-removal from the callback. The isolated tests check the actual IOSurface and readback paths, CPU-visible pixels, binding changes and branch disposal through `Player.stats`. The app snapshots use a hidden 1180 × 760 point window. Measured on the test Mac at 2×, the 762 × 604 point puppet and particle layers each delivered 1524 × 1208 pixels. These runs do not measure sustained interactive frame rates. The Studio desktop pet check opens and closes the actual 340 × 460 panel twice per loader. It checks a GPU frame from each new renderer and confirms that closing it leaves the main stage bound. Camera, microphone, live pointer gestures and audio playback remain unverified.

## Animation and drawing

[Per-side borders](../../tests/compat/Borders.tsx) share their insets across Taffy, CoreText, native inputs and virtual rows. Uniform borders use the backing layer. Nonuniform borders group sides by color and join the rounded rings according to the neighboring widths. Changing only colors preserves text layout.

[Backdrop](../../tests/compat/Backdrop.tsx) exercises native popover material for unmasked blur and NSGlassEffectView when available. Regular and clear glass share one host across tint and style changes. The interactive flag uses the public setter when available. The offscreen test checks native properties, size, radius, hit targets, replacement and removal. It cannot validate the live compositor, press feedback or older systems. Blur uses AppKit's material strength, as in NSH's unmasked path. Other CSS filters and masked blur are outside this implementation.

[Linear backgrounds](../../tests/compat/Gradients.tsx) accept multiple CSS linear gradients, angle units, named directions, percentage stops and currentColor. AppKit retains the native layers and color arrays across frame changes. A transparent stop borrows an adjacent hue. The pixel test checks mymd-style washes, a Sakura-style three-stop divider, stacking, rounded corners and removal. Radial, conic and repeating gradients, length stops and interpolation color spaces are not implemented here.

[Box shadows](../../tests/compat/Shadows.tsx) accept CSS lists and numeric layer objects. The Zig mount batch copies changed layers, including resolved currentColor, independently of opacity updates. The AppKit implementation reuses shadow paths, masks transparent interiors and keeps outer shadows outside a clipped panel. The [pixel probes](../../scripts/graphics.py) check the direction and removal of the shadow and the child clip. AppKit bitmap caching approximates blurred spread and inset geometry. Live compositor output remains unverified.

The [graphics probe](../../scripts/graphics.py) checks Canvas pixels in sRGB and the number of JS draws after animation, signal changes and resizing. It stages the original Sakura VoiceOrb, AsistHoloOrb, WaveformView and BreathingCaret with the project manifest and theme. It checks the two orbs, playback progress and the caret at 500 ms. Passing `--gpu "$livliv"` also runs both original WGSL programs on Metal. The bytecode runs use a detached archive. No live audio input is needed.

[Paint transitions](../../tests/compat/Transitions.tsx) share a Zig sampler between AppKit display ticks and the offscreen virtual clock. Opacity, background and uniform border colors, and border shape use independent group clocks. A changed target resumes from the sampled value. Other properties update immediately. The mymd notebook probe checks the toolbar at 0, 75 and 150 ms. The fixture also checks delay, springs, interrupted transitions, timer deadlines and changing Reduce Motion mid-flight. Transform, filter, shadow and mask transitions are outside this coverage.

The [outline fixture](../../tests/compat/Outlines.tsx) checks the focus style used by mymd. A shape layer follows the control radius and size. Positive offsets extend beyond a rounded view, negative offsets move the stroke inside, and scroll containers retain their clip. A focus-only change emits one visual update without remeasuring or laying out the control.

The [accessibility fixture](../../tests/compat/AccessibleGroups.tsx) exercises Sakura-style grouped buttons. AppKit reads the current text, excludes hidden descendants and keeps nested controls reachable. The offscreen harness checks Space and Enter with logical focus while asserting that the test window stays invisible and never becomes key.

The [compatibility suite](../../scripts/compat.sh) runs NSH's 12-step motion and 27-step animation cases through both loaders. The animation fixture adjusts the y coordinates of two views by three points because fourteen preceding rows use a 17-point line height here. Their sizes and spacing remain exact. Local cases verify interruption, independent parallel branches, reduced motion, retained exit layers and completion callbacks. Offscreen timing uses the test clock. Sustained display performance still needs measurement.

## Panels, dialogs and anchored controls

- The [nested panel fixture](../../tests/compat/Resizable.tsx) models the mymd sidebar, editor and preview. It checks dragging, hiding and restoring a panel, constraints, disabled handles, native adjustment and end-of-gesture callbacks. It runs independently of mymd’s full entry. The 66-step NSH `base-resizable` replay accounts for a shallower handle subtree and checks a hidden panel with the hidden selector.
- The original Sakura `src/ui/Dialog.tsx` opens twice, dismisses by Escape and closes through its footer. The probe checks the AppKit group role, title and help text. The original `src/ui/alert.ts` returns both confirmation outcomes. The probes use disposable projects and detached archives.
- The NSH `base-dialog-backdrop` and `base-alert-dialog` replays cover the backdrop and argument validation. Local fixtures add guarded and nested dismissal, shortcut cleanup, queued responses, input validation, Unicode and destructive button behavior. AppKit creates the controls offscreen. No test presents an alert, activates the window or sends keystrokes to other apps.
- [Sheet](../../tests/compat/Sheet.tsx) exercises all four edges, swipe cancellation and reopening during exit. [ModalFocus](../../tests/compat/ModalFocus.tsx) checks the next native focus target within the top modal, including hidden and disabled controls. The test does not change the system first responder.
- [Popover](../../tests/compat/Popover.tsx) checks placement, scroll, resize, outside clicks and nesting inside a dialog. [PopupMotion](../../tests/compat/PopupMotion.tsx) checks interrupted transitions. A Zig regression test verifies that scrolling an anchor alone moves the popup with one frame update and no layout pass.
- [Menu](../../tests/compat/Menu.tsx) checks selection and keyboard order after keyed reordering. [Tooltip](../../tests/compat/Tooltip.tsx) checks the delay, grace period, controlled display, dismissal and timer cleanup. A press clears pending and visible hints along the hit path, resets the grace period and preserves ancestor touch handlers. The upstream desktop popup replay checks both tooltip lifecycle callbacks and plain JSX triggers. Sakura also passes strings directly, an extension to the upstream JSX tooltip contract. The test changes a label before and during hover and checks that the focused input retains its focus style. The application probes replay Sakura’s original popover, menu, sheet and icon button. The mymd probe mounts the original sidebar with a temporary example path and exercises the vault menu, keyboard selection and new-note tooltip. Both probes run from source and a detached archive.
- [Menu typeahead](../../tests/compat/MenuTypeahead.tsx) uses one scoped key binding for ASCII letters, digits and spaces. Zig searches the enabled items in committed order, preferring an accessibility label and otherwise comparing a prefix across text runs. A repeated letter cycles through matches. The prefix expires after one second and the enclosing shortcuts return when the menu closes.
- [Context menus](../../tests/compat/BaseContext.tsx) open at the secondary click or below the trigger when opened by the app. The latter focuses the first enabled item. A second outside secondary click dismisses the current menu and does not open another on that press. The NSH desktop popup replay checks the margin at the right edge and the offset below a real hit point. The [AppKit action probe](../../tests/compat/ShowMenu.tsx) directly invokes AXShowMenu on hidden native views. It checks the bottom-start anchor, a null pointer type, first enabled item, dynamic disabling and modal scope. A live VoiceOver session remains unverified.
- [Desktop submenus](../../tests/compat/Submenu.tsx) share one set of bindings across a cascade. The tests cover three levels, controlled opening, keyboard entry and return, expanded state on AppKit menu items, outside presses, sibling focus and the 120 ms opening and 300 ms closing delays. The sheet-style drill-down presentation is still open.
- [Long menus](../../tests/compat/MenuScroll.tsx) cap each level to the space beside its anchor. Zig walks enabled items using their committed bounds for Page Up and Page Down. Keyboard navigation and prefix matches scroll just enough to reveal the item. Hover leaves the offset alone. The tests cover unequal heights, disabled items, gaps, resizing, submenu isolation and clicking after scrolling. A moving anchor skips layout when the menu still fits.
- Open work includes live input focus restoration and VoiceOver, sheet detents and virtualized MenuList rows. Custom dialogs still unmount immediately on close. Native confirmation sheets require a parent window.

## macOS menu bar, tray and application lifecycle

- The [window handoff probe](../../tests/compat/WindowHandoff.tsx) closes the main window with a secondary window open. A tray callback replaces that window in one commit. With `lastWindowClosed` selected, the final close delivers `lastWindowClosed` once before `quit`. With no mode selected, a secondary window closed after the implicit main window leaves the process alive. Reopening and closing the implicit main window then quits. The [archive checks](../../scripts/archive_checks.py) retain the manifest's quit mode across permission configurations.
- The [application grant probe](../../tests/compat/Windows/Access/App.tsx) denies a script's main close, tray, global shortcut, mode change and quit. An allowed child panel survives the denied close. A subsequent host close still releases the child.
- The [tray probe](../../tests/compat/Tray/App.tsx) checks that two consecutive updates finish with the latest callback, reusing unchanged menu items. The counter includes only native menu builds in the test backend.
- The [window close probe](../../tests/compat/ClosePress.tsx) checks the close button, menu and shortcut routes, the state visible to handlers and owned window teardown. The main window snapshots `closeOnPress` and waits for the handler's turn, with NSH's 250 ms fallback for an unresponsive script when automatic closing is enabled. `WindowRef.close()` bypasses that policy. Inject a press with `--desktop-event '{"event":"closePress","reason":"shortcut"}'` or add `"window":"tools"` for a secondary panel.
- The [modal close probe](../../tests/compat/ModalClose.tsx) checks that a visible sheet blocks close requests on its owner, including a main window quit prompt and Escape on a secondary panel. Other windows remain independent. Hiding or closing the sheet releases its owner.
- The [quit request probe](../../tests/compat/QuitRequest.tsx) checks opt-in main window and system requests, shared confirmation, cancellation, expired requests, removal of the last listener and approval. A window with its own close guard keeps it. A retained main window hides as before. In headless mode, `--desktop-event '{"event":"quitRequest","system":true}'` injects the request and `quitTimeout` with its serial simulates the 110-second deadline. These tests never ask macOS to log out or exercise its actual termination reply. The [cleanup probe](../../tests/compat/Quit.tsx) checks parallel async listeners, rejected promises and the shared 200 ms cleanup deadline.
- The [menu catalog](../../src/platform/apple/menu/README.md) is embedded once. The default language comes from the system locale. ModuleCx locale changes update built-in menu and tray titles in place. The callback suite changes from Simplified Chinese to Japanese, Traditional Chinese and Finnish (English fallback) without publishing the menu again. Explicit titles, keyboard equivalents and action tags are preserved.
- The [standard menu probe](../../tests/compat/StandardMenu.tsx) builds the standalone application, Edit and Window menus offscreen. A custom bar gains missing groups. Moving app roles out of File preserves action tags and removes orphan separators. An explicitly empty array keeps an empty menu, while null restores the original. Existing editing roles and translated Edit titles suppress the default Edit menu. Services uses AppKit's localized title.
- [The native application probe](../../scripts/native_apps.py) loads mymd’s original `appMenu.ts` and `Sidebar.tsx`. It checks changing modes, disabled actions and keyboard shortcuts. A 200-note fixture scrolls from row 2 to row 198 and back. A secondary click on each recycled row passes the current note ID and page position to a fixture handler that opens an AppKit menu. The sidebar also opens the folder command by typing `op` and pressing Return. AppKit’s AXShowMenu action opens the context menu again on the recycled note row. These 54 steps run from source and detached bytecode without opening a user vault.
- [The desktop service probe](../../scripts/macos_apps.py) loads Sakura’s original `desktopWindows.ts`. It exercises its actual SVG and title, tray menu, shortcut replacement, closing and reopening with and without the tray, quit mode and cleanup in 30 steps. Quick Ask and pet actions use test callbacks. The separate full workspace probe exercises both real windows.
- The relocated Sakura bundle preserves a chat draft across close and reopen, uses Quick Ask while the main window is hidden and checks cleanup on quit. At `0bad07a` the tray handler removed the tray and shortcuts without requesting termination. Sakura `bed4cf0` calls `Application.quit()` and lets its existing quit listener clean up. Run `python3 scripts/sakura_quit.py "$bridge" "$sakura" "$livliv"`.
- [Compatibility tests](../../scripts/compat.sh) replay the nsh menu shortcut fixture with each loader. The AppKit test backend uses detached menus and a button. It synthesizes desktop events and keeps shortcut registration private. A Zig test injects late selections from an obsolete menu and another engine generation.
- Live checks remain for OS shortcut conflicts and layout changes, status item placement, native menu tracking and responder validation, Dock reopen, startup file events and termination. The login item API is implemented for packaged macOS apps. Headless tests check permission and availability without registering a login item. Live login behavior needs an interactive check. Restart and second-instance handling remain pending.

## Secondary windows

The [popup fixture](../../tests/compat/Windows/App.tsx) uses the kind defaults. `--desktop-event '{"window":"pop","event":"blur","to":"nested"}'` simulates a focus transfer to its child. Omitting `to` simulates leaving the popup. The test checks dismissal without making either panel key.

Four [upstream window cases](../../scripts/compat.sh) exercise shared signals, current window identity, imperative and controlled lifetimes, duplicate ids, parent refs, permissions and calls after closure. The [AppKit fixture](../../tests/compat/Windows/App.tsx) additionally exercises the actual panel, input, resizing, hide/show, child removal, render failure and reopening. It checks that the test windows remain invisible, that none is key and that application activation stays prohibited.

[Window shortcuts](../../tests/compat/Windows/Keys.tsx) use one immutable binding snapshot with a root ID on each local binding. The monitor resolves the originating window before matching keys. [Dialog focus](../../tests/compat/Windows/Dialogs.tsx) checks simultaneous dialogs, nested focus scopes, covered bindings, tab order and window-local dismissal. Prefix `--key`, `--repeat-key`, `--expect-dialog` or `--expect-tab` arguments with `id:side ` to select the window containing test ID `side`. The tests never request key status or move the AppKit first responder.

[Mouse events](../../tests/compat/Mouse.tsx) follow the AppKit hit path. Parent views receive enter before children. Leave, move and mouse up run from the child out. A display tick delivers the last move, with pending moves flushed before the path changes or a button is released. The offscreen `--mouse "move id:inner 4 8 shift"` command accepts local coordinates, modifiers, button names and an optional `pending` to defer delivery until a later sample. The original nsh events-pointer fixture checks fractional coordinates and dragging. Physical devices, pen tilt and live display timing remain unverified.

[Pointer routing](../../tests/compat/Windows/Pointer.tsx) checks two simultaneous popovers and verifies that pressing outside closes only the popover in the receiving window. `--click "id:panel 30 160"` and `--expect-hit "id:panel panel-item 35 80"` use window coordinates. A touch starting on a test ID keeps its window through drag and release. `--click-id "label:Close Quick Ask"` measures the center of Sakura’s real control and requires AppKit to hit the expected press target before delivering the action.

Native context menus use the originating window and the last pointer position there when no explicit coordinates are supplied. Menu tracking runs on the main run loop so the dispatch queue can still process mounts. Use `--choose-menu 'id:panel {"popup":true,"path":["Choose"]}'` to verify ownership.

[Native alerts](../../tests/compat/Windows/Alerts.tsx) use independent queues for titled windows. Closing a panel settles pending requests with null actions. Borderless popups use the main window for sheets. File pickers use the same parent selection in live windows. In tests, the last input panel substitutes for the key window and a modeled frame substitutes for a title bar. The backend creates detached alert controls and accepts `--answer-alert 'id:side {"title":"side1","key":"escape"}'`. The picker continues to use private samples.

These checks do not exercise live focus changes, modal sheets, cross-display positioning, saved frame restoration, full-screen transitions or pointer pass-through to other apps. The opt-in `--app-window` adapter handles mymd's settings namespace in Zig, including the native close button and `currentWindow().close()`. A [threaded smoke test](../../tests/native/window/App.tsx) runs the same launch and shutdown logic on hidden surfaces. It checks cross-thread shared storage, resolution, rejection, state delivery and close. No test launches the Rust AppKit settings host.

The [watch fixture](../../tests/native/window/Reload.tsx) reloads two live engine threads. It edits a dependency in a temporary project, rejects a syntax error, a broken main component and a broken child component with 16 pending native reads. After each failure the original windows keep exchanging sequence numbers through the channel while reading an isolated Vault. Two successful updates then replace both VMs. The fixture checks the child diagnostic against its TSX source. As with single-window reload, application code can have effects on storage and native services before a failed mount.

### Shared archive memory

Run `python3 scripts/bench_archive.py "$MYMD_PLUGIN" --baseline /path/to/older-binary` on macOS. Both binaries need the same NSHB ABI and `--host-window`. The benchmark mounts two hidden surfaces with a 28 MiB binary resource in one archive. It skips decoding and GPU upload. It alternates process order after a warmup and reports median peak RSS from `/usr/bin/time -l`. On the development Mac, seven Debug runs per build measured 133.7 MiB at `3f7e16f` and 77.6 MiB with shared indexing. These figures apply to the synthetic fixture.

For the original LivLiv Studio entry, use `python3 scripts/bench_archive.py "$LIVLIV_PLUGIN" --studio ../livliv-nsh --baseline /path/to/older-binary --runs 5`. The same machine measured 208.9 MiB before and 181.8 MiB after, including the hidden Metal surface, loading Kujira and drawing a frame. Each launch used the same compiled application archive with a separate, empty data directory. RSS includes native allocations and varies with the GPU driver and machine.

## Markdown documents and selection

The macOS build shares markdown-rs with NSH. Zig reads borrowed syntax nodes and builds QuickJS values directly. The TSX compiler stays in Zig. TextKit uses a detached layout manager for measurement and read-only text views for selection. Plain labels reuse CoreText frames or positioned lines even when selectable.

- [TextView parts](../../tests/compat/TextViewParts.tsx) uses keyed list rows and table cells when the app supplies styles or classes. The compact path keeps one text node for an unstyled list or table. Header rows inherit tableRow, and header cells inherit tableCell. The test changes list padding and replaces a document in place. Formula blocks apply mathBlock styling to centered TeX source. Mathematical typesetting and intrinsic grid column sizing remain open.
- [Nested Text](../../tests/compat/NestedText.tsx) compiles direct nested tags, conditional tags and primitive children into a single paragraph with UTF-16 ranges. Moving a color boundary through a timed subtitle updates the paragraph once without remeasurement or layout. Inline views and arbitrary components inside text remain open.
- [Selection areas](../../tests/compat/SelectionArea.tsx) join mounted labels in a selectable View or TextView. The macOS responder supports drag, word and paragraph selection, Shift extension, Select All and plain-text Copy. The selection model is built on demand. It respects inherited `userSelect`, joins columns with tabs, and keeps ranges when a stream appends to the document. The hidden panel checks the selected Unicode text and unchanged first responder without writing to the pasteboard. Auto-scroll, selection through unmounted rows, rich copy and live system shortcut dispatch remain unverified.

- The source and detached archive probes run 18 original mymd tests covering article structure, front matter, heading anchors, alerts, footnotes, image paths and statistics. The fixture redirects only the test runner import.
- A 2,000-paragraph preview uses mymd's model and fixed 52-point fixture rows. Scrolling 1,000 rows and back binds three rows in each direction with no outer layout, new nodes or Markdown parsing. The probe selects a Unicode range and checks link targets after reuse.
- Sakura's original MarkdownView receives a growing reply and a completed code block. The synthetic 103-block stream reads 2,941 bytes initially and 17 on a four-character append. A later link definition triggers a full read to update the earlier reference. CI checks these byte counts and native text updates, independent of machine speed.
- The [code block fixture](../../tests/compat/CodeSyntax.tsx) shares the Editor grammar and palette, tests explicit inline tokens, changes languages and checks selection when a block grows or is replaced. The real Sakura MarkdownView code stream reuses the completed line, reparses the partial line and adds a comment. Highlighting is cached per mounted block. Recycling a block for new content can require a new parse.
- The offscreen panel verifies selection and links with UTF-16 offsets. A detached mymd image probe also checks rendered pixels. Markdown alone grants no file access or remote image downloads.

The [image loading fixture](../../tests/compat/ImageLoad.tsx) verifies source dimensions, failure callbacks, remote URL denial, cached reloads and fitting changes. Only observed image requests enqueue results, tagged by surface and source revision. Local decoding still runs on the macOS UI thread.

Selection currently stays within a block. Task markers are read-only. Tables use tabs, math displays TeX and raw HTML remains literal. Streaming repairs common unfinished emphasis runs. Full syntax repair, header styling, remote images, MDX, plugins and selection across blocks remain open. The full editor and settings workflows still require separate work.

### Writing sessions

Build the mymd adapter with `python3 scripts/build_native.py ../mymd` after pulling its writing module. Run `python3 scripts/writing.py "$plugin"` with the resulting library. The [probe](../../scripts/writing.py) checks the actual writingModel.ts against generated types and executes its original tests through both loaders. Only the test runner import is redirected. The native module prepares document nodes and source gaps and writes modified blocks, including GFM tables. The session uses the shared Zig Markdown parser, UTF-16 document positions, immutable updates and bounded history. The [session fixture](../../tests/compat/RichSession.tsx) checks mark and heading commands, selection, undo, redo, a transaction filter and structural sharing. The [input fixture](../../tests/compat/RichInput.tsx) tests marked text, paste hooks, atomic replacement and rejected transactions. The current slice implementation supports inline edits and closed top-level blocks. [HTML interchange](../../src/js/rich_html.js) handles common blocks and marks, images, and extension atoms with declarative tag and attribute rules. The upstream paste case and mymd model tests exercise HTML strings without reading or writing the system clipboard. Native rich clipboard routing, CSS import, browser-style HTML error recovery, open slice fitting and structural edits across unrelated containers are still open.

The same probe loads the real EditorWorkspace harness with private storage, then removes its source and repeats the scenarios from a compiled archive. It types a heading and Chinese emphasis character by character, switches between source and writing, searches across documents, edits front matter in place, applies a toolbar mark, undoes and redoes it, and searches a read-only note. The [view fixture](../../tests/compat/RichEditor.tsx) also checks rejection of a native replacement. A single TextKit view holds the projected text. Mark runs become attributed ranges, while document history belongs to the session. Task checkboxes and list markers mount only for visible first lines. A task edit changes the item attribute, retains the selection, supports undo and writes back using mymd’s native writer. The upstream task fixture tests the optional mark with classes and styles. The workspace probe also uses the current selection to start a search. The [custom node fixture](../../tests/compat/RichNodeView.tsx) and the upstream node view case check block and inline atoms, draft isolation, stable component mounts and undoable attributes. The workspace probe exercises cancel and apply, footnote and link definitions, automatic equation and comment recognition and pasting a mixed Markdown document in one undo step. Visible image and custom nodes use application-provided views. TextKit reserves the measured size of each view at a single UTF-16 attachment position. The [attachment fixture](../../tests/compat/RichImage.tsx) changes that size and checks hit testing. A mymd scenario verifies that removal, undo and returning to source preserve an embedded image URL. Table cells currently appear in sequence. The view does not yet reproduce the grid or every block style.

## Multiline editing and synchronized scrolling

The macOS Editor uses NSTextView. Committed changes cross the bridge as UTF-16 range edits. The JS side mirrors the text, maintains a line index and records inverse edits. Search uses the same Rust regex dialect as NSH. TextKit resolves geometry after mount. Tests drive marked text on a hidden view without a key window, first responder changes or the system clipboard.

- The [compatibility suite](../../scripts/compat.sh) replays the original NSH base-editor selection, geometry, search, replacement, sizing and scrolling steps. The project fixtures also check undo, read-only state, composition and Unicode offsets.
- [Line numbers and guides](../../tests/compat/EditorLines.tsx) follow visible TextKit fragments and a Zig UTF-16 line index. [Folds](../../tests/compat/EditorFolds.tsx) retain nested state, remove hidden rows from layout and reveal targets on navigation. The upstream replay also checks explicit folding ranges. Folding invalidates layout for changed rows. Adjacent hidden rows in a batch share a zero-height fragment and keep their original glyphs.
- [Pointer events](../../tests/compat/EditorHover.tsx) cover the 150 ms dwell timer, root-view bounds, multiple diagnostics, modifier changes and UTF-16 edits. The [navigation fixture](../../tests/compat/EditorNavigation.tsx) covers stale definition answers and Command-click caret preservation. The upstream replay checks diagnostic metadata, definition requests and code action bounds. Tests drive local handlers without posting events. Physical key routing remains unverified.
- The original NSH base-editor-props component runs 15 steps through both loaders. These check line-number presses, Courier row height, disabled folding and indentation, soft and hard tabs and reveal margins. The [indentation fixture](../../tests/compat/EditorIndent.tsx) exercises Tab, Shift+Tab, paired newlines, multiple carets, undo and line insertion above and below. Language rules remain active when highlighting is off. The table covers common aliases and indentation rules, with more specialist language hooks still open.
- [Paired input](../../tests/compat/EditorPairs.tsx) covers wrapping selections, stepping over closers, apostrophes, indentation-aware deletion, nested braces, undo, composition and literal paste input without a system clipboard. The [Zig pairing rules](../../src/core/editor_pairs.zig) use adjacent characters and scan backwards in 512-unit chunks for an indented closer, up to 100,000 UTF-16 units. The editor retains extra carets when AppKit drops empty ranges. The 44 steps include two-caret typing, backspace, type-over and a Unicode edit. Composing text still uses the primary AppKit selection.
- The [completion fixture](../../tests/compat/EditorCompletion.tsx) checks typing, trigger sequences, explicit invocation, stale replies, custom replacement ranges and inline suggestions. The upstream editor replay also accepts rows by pointer and inline text by Tab. AppKit draws at most ten rows on the existing surface. Snippet tab stops and full documentation panels remain open.
- The [large completion fixture](../../tests/compat/EditorMany.tsx) supplies 17,425 synthetic items in one answer. It checks paging, wraparound, ranking, deletion and Unicode matching. A longer query filters the previous hits. Deleting characters restores the full candidate pool. The native list receives up to ten rows per update.
- The [scroll fixture](../../tests/compat/EditorScroll.tsx) covers screen, numeric and disabled trailing space, growing editors, partial rows, reversed selection heads, centered reveals and a fold extending to EOF. Fixed-height editors default to allowing the last line at the top. Both real mymd editors disable trailing space.
- The [native probe](../../scripts/native_apps.py) runs the unmodified mymd scrollSync.ts with the original typography module and a synthetic document. Its one-point editor measures a 720-point document. Scrolling the preview to 600 moves the visible editor to 300. Jumping to source line 10 moves the editor to 220 and the preview to 440. The probe checks both source and a detached archive.
- A million-row [indexed list](../../tests/compat/ListScroll.tsx) verifies a centered jump, same-turn measurement and event coalescing. A separate fixture checks visibility thresholds, cancellation and delayed reports. The original NSH props-list-events fixture checks initial keys and jumps.
- [Structural edits](../../tests/compat/ListSplice.tsx) preserve the visible row across insertions and deletions. Indexed sources report edits with `spliceFrom`. Their million-row append carries sparse height sums into new ancestors without reading the entire source.
- The original NSH props-list-follow case and [local scenarios](../../tests/compat/ListFollow.tsx) cover bottom alignment, following within a threshold and keeping the current row during remeasurement. [Scroll animations](../../tests/compat/ListMotion.tsx) use the macOS 300 ms cubic ease-out, including a moving end, cancellation by user input and reduced motion. Tests sample intermediate offsets with a virtual clock. These checks cover vertical scrolling.
- The [annotations fixture](../../tests/compat/EditorAnnotations.tsx) checks native glyph replacement, caret reveal, overlapping labels, diagnostics, search and undo. The [Sakura probe](../../scripts/macos_apps.py) checks the original ScriptEditor types and runs 33 steps against the unmodified component, engine catalog and Irodori lookup in source and detached archive form. It exercises slash, bracket, comma and scoped queries, checks both warning messages and selects Chinese text after an emoji.

The same probe runs mymd’s original Markdown decorations and document palette against a native editor. It inspects foreground and background colors and font traits at UTF-16 offsets before and after edits and a switch to monochrome. Numeric font weights map to regular or bold at 600.

The [syntax fixture](../../tests/compat/EditorSyntax.tsx) covers incremental highlighting, multiline comments, marked text, undo, search, palette changes, provider overrides and language fallback. The Zig parser cache uses syntect and two-face through the existing macOS Rust archive. Each foreground editor dispatches at most one background slice at a time. When edits arrive mid-parse, only the completed lines before the first change survive. The parser replays the rest, including unchanged rows whose colors have yet to reach TextKit. The hidden test panel waits for the same workers. The `holdSyntax` test action postpones delivery to check further edits, disabling the grammar and replacing a streaming block while a result is pending. For jumps at least 500 lines beyond the parsed region, a local pass starts 40 lines above the viewport. The lookbehind and the preview are each capped at 65,536 UTF-16 units. The [long scroll fixture](../../tests/compat/EditorJump.tsx) jumps over 8,000 lines inside an open comment. It checks the provisional keyword color, correction to a comment once the full parse catches up, and a subsequent edit that reparses one line.

The editor still needs live input method verification, gutter decoration marks and overview ruler lanes. TextKit stores diagnostic messages as tooltips. Applications provide language services and render their own hover cards and code action menus. The Editor ref callback uses NSH’s mount-time type and also receives null during teardown for mymd’s detach handlers. Large edits can copy the JS string and update subsequent line offsets. Full-document search has a 10,000-match limit. List jumps currently apply immediately and support vertical offsets only.

### Editor layout and fold timing

Run `python3 scripts/bench_editor.py --baseline /path/to/previous/nz` after `mise exec -- zig build -Doptimize=ReleaseFast`. The [fixture](../../tests/compat/EditorLarge.tsx) has 10,241 logical lines, 4,096 nested ranges and no syntax highlighter. Each process folds twice, expands and jumps to the end. The probe checks visible rows, the last brace’s vertical position and the final selection. The suite also edits the unfolded document and checks that the next fold finds the new block.

On this Apple Silicon Mac the median of seven alternating runs after warm-up gave the following results. The baseline is `0594e56`. Dispatch measures the press handler through its first asynchronous read. Mount measures the corresponding native update. Peak memory covers the entire process.

| Measurement | Baseline | Cached candidates |
| --- | ---: | ---: |
| Initial mount | 104.754 ms | 104.237 ms |
| Fold all dispatch | 10.250 ms | 6.334 ms |
| Fold all mount | 77.261 ms | 78.481 ms |
| Repeat dispatch | 12.754 ms | 0.023 ms |
| Expand mount | 104.557 ms | 104.433 ms |
| End jump mount | 0.196 ms | 0.199 ms |
| Peak RSS | 65.484 MiB | 64.578 MiB |

The cache avoids repeating the indentation scan and range merge. The following measurements isolate the subsequent native layout changes against `086162c`, with the cache enabled on both sides. Each column is the median of seven alternating ReleaseFast runs on the same Mac.

| Measurement | Original TextKit | Batched layout and glyph reuse |
| --- | ---: | ---: |
| Initial mount | 104.369 ms | 24.422 ms |
| Fold all dispatch | 6.253 ms | 6.354 ms |
| Fold all mount | 76.229 ms | 4.343 ms |
| Expand mount | 104.597 ms | 5.573 ms |
| End jump mount | 0.209 ms | 0.147 ms |
| Peak RSS | 64.578 MiB | 57.359 MiB |

The [typesetter](../../src/platform/apple/editor_layout.inc) batches complete, printable ASCII paragraphs in the default monospace face when each fits its line. Zig stops each batch at a wrap, tab or complex character. Other fonts, marked text and decorated documents use the standard paragraph path. [Mixed-text geometry](../../tests/compat/EditorMetrics.tsx) and [cross-batch edits](../../tests/compat/EditorBatches.tsx) compare bounds against that path. Folding preserves the original text and glyphs in both cases. The full line layout still runs on initial load. These local measurements cover a synthetic code document. They do not predict the cost of richly annotated Markdown, IME input or live drawing.

### Markdown decoration refresh

Run `python3 scripts/bench_editor.py --mymd ../mymd --baseline /path/to/previous/nz`. The [Markdown fixture](../../tests/native/EditorMarkdown.tsx) uses mymd’s original decoration and palette modules on 350 generated entries. It separates typing from the deferred refresh. The app probes check the styled characters and the number of reapplied ranges in source and detached bytecode.

On this Mac, seven alternating ReleaseFast runs compared `1e5527f` with native span reuse. Changing a heading reapplied one of 3,150 ranges. Median native refresh time went from 89.589 to 5.688 ms. Removing the heading reapplied zero ranges, clearing the old style in 5.486 ms compared with 89.633 ms. Provider dispatch still took about 7 ms. A full palette change still required 80.433 ms of native work. The [incremental fixture](../../tests/compat/EditorDecorations.tsx) checks multiple edits before a refresh, Unicode shifts, style changes, overlap and undo. Overlapping runs, inline labels and diagnostics take the full update path.

A second comparison against `73c5939` adds the alternating empty range used by mymd's EditorWorkspace and switches from Merino Light to Merino Dark. For seven alternating ReleaseFast runs, the median native switch to monochrome fell from 85.755 to 6.413 ms. Changing the theme took 10.709 ms compared with 72.893 ms. Initial mount was 108.422 ms compared with 108.146 ms. Provider dispatch stayed near 8 ms. The editor now resolves paint overrides at draw time for ordered ranges with unchanged font and color keys. The [palette fixture](../../tests/compat/EditorPalette.tsx) exercises search, a syntax token, base colors and a switch back to a font change. These timings exclude drawing.

### Completion timing

On this Apple Silicon checkout, seven alternating ReleaseFast runs per version compared the filter in `3c51024` with incremental filtering. Run `EditorMany.tsx` with `--headless --trace --viewport 240x134` and one `--editor 'code {"insert":"…"}'` per character in `/it17424`. The median sum of `dispatch_us` for the seven letters and digits was 146.7 ms before and 44.6 ms after. The initial slash took 16.2 ms and 7.9 ms respectively. This measures input dispatch only. The synthetic provider returns its entire list, whereas Sakura searches the catalog before returning suggestions.

## Networking

The [HTTP tests](../../scripts/http_checks.py) check that the server sees no forbidden requests, including denied redirects. One stream splits a UTF-8 character across writes and holds the second part until the first has reached JS. Another stays open until the client aborts. The original NSH URL, Blob and Fetch fixtures add 163 checks per loading path. URL normalization uses Foundation on macOS. Full browser stream semantics, persistent cookie handling, a live HTTPS endpoint and remote media playback remain outside these checks.

The upload test holds the next chunk until the server has received data from the first. It checks chunk order, rejection before pulling an unauthorized body, cancellation at both ends and independent clone bytes. A separate `resource` supersession cancels a response during a pending read. The server observes disconnects and the VM trace ends at 14 requests started and finished, three aborted, zero fetch listeners and zero outstanding transports per loader.

The [WebSocket tests](../../scripts/ws_checks.py) exercise both public APIs over NSURLSession. They verify shared quota enforcement, refused redirects, subprotocol negotiation, explicit handshake headers, binary slice ownership, empty frames, backpressure across 24 messages, disconnect and recovery. The native layer pauses pull reads at eight messages or 8 MiB of unread payload and resumes as JS consumes messages. Global events pause at 32 messages or 8 MiB. A single outstanding native send preserves order across text, Blob and typed array writes. The original NSH event case adds 37 assertions on EventTarget, AbortSignal and DOMException. Live WSS, long-running voice sessions and real audio hardware remain unverified.

## Command, Select and audio

The [application probes](../../scripts/macos_apps.py) exercise the original Sakura CommandPalette and Select. The [10,000-item test](../../tests/compat/Command.tsx) counts rendered items across distant jumps and filter changes. Native Shell's Command, Command parts, Select and mod-audio cases run with `NSH_ROOT`.

The [framework audio fixture](../../tests/compat/Audio/App.tsx) loads 65 equal clips, exercises the listener limit and removes a subscribing view while the shared player survives. Two simultaneous play calls both settle on disposal during loading. File reads and decoding participate in `--await-native`. Progress uses the silent test clock.

Sakura’s VoxLoom transport switches between two temporary recordings, seeks, changes rate and plays to the end. A 35,200,044-byte WAV tests loading outside the 32 MiB JS heap. The silent test clock drives progress. Real device playback, output changes and remote streams still need verification.

## Entry compilation and runtime imports

The [upstream import audit](../UPSTREAM_IMPORTS.md) lists name-level differences for the reference checkout and each failing link probe. Run [upstream_imports.py](../../scripts/upstream_imports.py) after rebuilding to refresh it. Use `--json` with an output path for a machine-readable inventory. These checks have a wider scope than the three application graphs below. Test behavior separately with the original components and offscreen workflows.

After [building the native adapters](../NATIVE.md), pass their paths explicitly. The options apply only to the full entry checks. Add `--imports` to require every named runtime binding.

```sh
python3 scripts/macos_apps.py --entries --imports --native "$plugin" --native "$bridge" \
  --native "$sakura" --native "$livliv" --dependency-root ../livliv-nsh/ext/livliv-nsh-native
```

| Entry | Modules | Missing module/export pairs | Affected imports |
| --- | ---: | ---: | ---: |
| Sakura | 168 | 0 | 0 |
| LivLiv Studio | 53 | 0 | 0 |
| mymd | 86 | 0 | 0 |

All three applications pass the named import check with the adapters loaded. Entry compilation checks graph loading and code generation. Use the runtime probes to check methods on default exports and asynchronous behavior.

### macOS child processes

The `process` module and global share a VM-local object. `run` captures up to 8 MiB per stream and defaults to 30 seconds. `spawn` exposes UTF-8 streams, optional line mode, piped stdin and exit events. One kqueue per child handles both output streams, input, cancellation and deadlines. The VM accepts 32 children at once. It terminates a process group when its owner is disposed and reaps children on shutdown.

Commands require an exact `capabilities.process.execute` entry. A bare name resolves in absolute host PATH directories. An absolute path requires its own grant. The child defaults to the app data directory. An explicit `cwd` requires an existing directory inside a granted `fs.write` root. Granting an executable allows it to operate with the host user's privileges. The workspace check only restricts the starting directory. Environment names from `capabilities.process.env` augment separate defaults for child processes and JavaScript.

Headless runs additionally require a repeatable `--test-process NAME` argument per executable. [Process checks](../../scripts/process_checks.py) exercise both loaders with temporary directories and a fixed test peer. The host has no exit request handler or packaged `asset:/` executable resolver yet.

### Type compatibility

Run [app_types.py](../../scripts/app_types.py) with the same four adapter paths for strict TypeScript diagnostics. The script stages App.tsx, non-test TS/TSX sources, imported JSON, the manifest, its theme and generated declarations in temporary directories. For Sakura and LivLiv it includes the original LivLiv stage and views package using its declared exports. It uses the Zig CLI's TypeScript configuration, leaves application checkouts untouched and exits with status 1 on type errors.

```sh
python3 scripts/app_types.py "$plugin" "$bridge" "$sakura" "$livliv"
python3 scripts/app_types.py "$plugin" "$bridge" "$sakura" "$livliv" --project livliv-nsh --details
```

The December 13 snapshot reports zero errors and zero warnings for Sakura, LivLiv and mymd. These results apply to the checked application versions and generated native declarations. The LivLiv snapshot now passes after implementing desktop drag regions, accessibility props and nullable text. The [Studio probe](../../scripts/gpu.py) checks the original title bar and observes the Desktop Pet button changing its name and selected state when the panel opens. Sakura now uses reactive `classList` on sidebar and menu triggers. [Stacking](../../tests/compat/Stacking.tsx) supports numeric zIndex and positive, negative and arbitrary z utilities. Siblings at equal levels keep their logical order. The Zig test checks that changing zIndex alone emits one native insertion with no layout or measurement. The offscreen test checks hit order and logical focus. Live field-editor focus still needs an interactive check. The mymd settings and inspector use flex wrapping and baseline alignment. `overflow: "hidden"` clips both axes in Taffy and masks the AppKit layer. Scroll viewports keep their own clip. The mymd snapshot passes with listItem, tableHead and mathBlock declarations and layout support. Run both the type check and the runtime probes when updating these app snapshots.

Sakura links `ErrorBoundary`, animation and Canvas. The original 13-step nsh case and repeated retries with nested owners check error recovery. The original mymd segmented control runs in isolation from source and a detached archive.

The [compatibility suite](../../scripts/compat.sh) covers local key bindings, clipboard and link permissions, platform selection, reactive accessibility settings, controlled tabs, radio groups, sliders, picker permissions and display changes. The [offscreen checks](../../scripts/ci.sh) exercise AppKit's mounted keyboard targets and labels. Clipboard and URL tests stay isolated. Interactive open panels, live VoiceOver announcements, the system key-view loop, spring timing and interactions with other applications still need interactive validation.

```sh
plugin=$(python3 scripts/build_native.py ../mymd)
python3 scripts/native_apps.py "$plugin"
zig-out/bin/nz --native "$plugin" --check-imports ../mymd/App.tsx
```

The search probe fills a real `nsh/base` input to drive debounced search. The import check also runs independently of application startup.

Sakura imports LivLiv's stage and views from a sibling checkout. Use the libraries built in the [extension probe](../NATIVE.md) and grant the exact package root. The import check walks the graph without launching the application.

```sh
zig-out/bin/nz --native "$bridge" --native "$sakura" --native "$livliv" \
  --dependency-root ../livliv-nsh/ext/livliv-nsh-native --check-imports ../sakura/App.tsx
```

## Development bundles

With the four previously built native adapters and the Sakura Zig library, run the following from the repository root. These are local development builds for the current Mac. Use an unused destination directory. Set `SAKURA_LIBRARY` to a rebuilt bridge for the desired deployment version. The [CLI package checks](../CLI.md#shipping-the-result) use each embedded binary's actual requirement. The older Python packaging script is still exercised separately as a development fixture.

```sh
mise exec -- zig build -Doptimize=ReleaseFast
apps=zig-out/apps
mise exec -- zig-out/bin/nz package ../sakura/App.tsx -o "$apps/Sakura.app" \
  --native "$bridge" --native "$sakura" --native "$livliv" \
  --dependency-root ../livliv-nsh/ext/livliv-nsh-native \
  --zig-lib "${SAKURA_LIBRARY:-../sakura/native-zig/zig-out/lib/libsakura_native.dylib}" \
  --microphone 'Sakura uses the microphone for voice conversations.'
mise exec -- zig-out/bin/nz package ../livliv-nsh/App.tsx -o "$apps/LivLiv Studio.app" --native "$livliv"
mise exec -- zig-out/bin/nz package ../mymd/App.tsx -o "$apps/StoatMD.app" --native "$plugin" \
  --app-window '{"module":"stoatmd/native","name":"SettingsWindow","channel":"settings","flag":"settingsWindow"}'
mise exec -- python3 scripts/test_bundles.py "$apps" --avatar-model ../livliv-nsh/assets/p01.livliv \
  --vrm-model ../livliv-nsh/assets/vrm/sendagaya_shino.vrm
```

The [bundle probe](../../scripts/test_bundles.py) moves copies to Unicode paths, checks the signatures again and starts the executables directly with `--headless --smoke-test`. Each test uses a temporary home and data directory.

- Sakura retains a draft across settings. A separate run streams replies from a loopback server, interrupts an unfinished reply, checks SQLite and restores both replies after restart.
- With `--avatar-model`, Sakura loads a private copy of the Kujira model from a Unicode path through the v4 adapter. It changes the portrait framing, checks distinct GPU frames for the sidebar and a 280×380 desktop pet, closes the pet and verifies that the sidebar renderer remains. Restarting must restore the selected crop.
- With `--vrm-model`, Sakura opens Voice Studio with a local VRM and a loopback capabilities endpoint. Seven samples of the same GPU view check the model's projected area in bust, full and face modes, a horizontal centroid shift on orbit, restoration on camera reset and a change of pose on wave. The test also checks that the stage renderer retires and the sidebar renders again. It never starts recording or camera tracking.
- LivLiv loads the model, pauses playback, changes the gaze direction, returns to automatic gaze, resumes playback, triggers a blink, opens and closes the pet panel, switches to the 3D scene and checks camera angles after a drag.
- StoatMD edits a Markdown note, verifies split preview and vault search, then changes the font size in the settings engine. The probe checks the file on disk and creates a newer note before restarting to verify that the previous selection, content and font size survive.

The stand-alone CI fixture removes its staged source tree before testing and verifies that an existing destination is refused. Finder launch, microphone access and distribution signing are outside these checks.

### Offscreen startup profile

Run `python3 scripts/bench_bundles.py zig-out/apps --runs 5` to rotate through the three trusted bundles. Each process starts in a fresh temporary home with a 1180×760 offscreen viewport. The script checks Sakura's composer, LivLiv's loaded model or StoatMD's note before collecting the process peak RSS. StoatMD opens a one-note vault without opening its settings engine.

Medians from five processes per app on Apple M3, macOS 27.0.1, ReleaseFast runtime at `2798415` with local development adapters:

| App | Archive read (ms) | Initial evaluation (ms) | Zig commit (ms) | AppKit mount (ms) | Peak RSS (MiB) |
| --- | ---: | ---: | ---: | ---: | ---: |
| Sakura | 0.83 | 14.84 | 5.71 | 30.96 | 103.27 |
| LivLiv Studio | 2.80 | 10.56 | 11.46 | 9.18 | 178.00 |
| StoatMD | 0.37 | 5.89 | 2.26 | 11.42 | 87.08 |

For untraced startup comparisons, use `python3 scripts/bench_bundles.py zig-out/apps --compare path/to/before path/to/after --runs 11`. Both CLI builds must support `--await-first-mount` and load the same NSHB and extension ABI. Each trial alternates which build runs first and checks the initial batch size. The measured interval starts before spawning the engine thread and ends with the first nonempty offscreen mount. It includes scheduling and overlap between the engine and AppKit. The main thread polls the hidden surface without dispatching OS input.

On this Apple M3, 11 alternating untraced ReleaseFast runs per build compared `ef284c4` against early preparation of the first multiline control. Both used the same original development bundle archives and adapters. Sakura's median threaded startup fell from 46.97 to 36.71 ms with 1,488 mount items. The initial input listener now lets AppKit prepare a detached text view and scroll view while the engine finishes computing the tree. A fresh empty input skips a redundant TextKit replacement. The old and new medians were 31.43 and 31.32 ms for LivLiv (2,388 items), and 21.63 and 19.01 ms for StoatMD (288 items). Neither control app mounted a multiline field on this path, so their variation is not attributed to the optimization. First keystroke latency is outside this test.

The trace matches the initial commit to offscreen mount 1. Asynchronous work such as loading the model can continue after that mount. The OS can reuse filesystem caches between runs. Use these phase timings for diagnosis only. They exclude visible presentation and include trace overhead.

## GPU frame comparisons

The [GPU checks](../../scripts/gpu.py) read five frames from one paused shader in the same VM. They verify the starting color twice, the animated midpoint, a blue replacement and the final color after rebinding. A paused shader can collect the previous readback while submitting a new one. In offscreen mode the adapter waits for the last outstanding readback before displaying a changed slot. Time-driven shaders and visible windows continue presenting frames as they arrive. A second fixture changes only the left half of an image and checks the area and location of the difference.

## Overlapping Sakura avatar selections

Run `python3 scripts/avatar_selection.py --framework "$livliv"` for the [independent framework test](../../tests/native/ModelResource.tsx). It uses the original LivLiv renderer package and model assets without loading the Sakura store. A promise delays the older result until the newer one has been published. Both directions must draw through the selected handle. An invalid replacement retains the live renderer and a retry reuses its layer. The test samples fresh frames on rebind because an old readback can already be in flight. Unmount during a pending load must leave zero GPU layers and balance all 13 Player and three VrmBody handles per loader after ten rebinds. See [M2.3 measurements](MACOS_PORTING.md#m23-results).

Run `python3 scripts/avatar_selection.py "$livliv" "$sakura" "$bridge"` with the three trusted adapters for livliv-nsh-native, sakura-native and nsh-zig. The [probe](../../tests/native/AvatarSelection.tsx) copies the real store, services and two model files into a temporary project. It checks the controller, store, selected path, revision and a nonempty GPU frame after selecting VRM while LivLiv loads and then reversing the order. It also retries a failed replacement and unloads during a pending read.

The original store at `0bad07a` checks its request number after `AvatarController.load` has installed the renderer. On this Mac a late LivLiv load replaced the VRM renderer while the store still reported VRM. The task scheduler preserves concurrent completion order. A selector outside the runtime must decide which result to keep.

Sakura `ddbbf23` stages each selection independently, disposes superseded handles and updates reactive bindings on replacement. Source and detached NSHB both passed.

## Desktop pet playback and input

With the LivLiv adapter, run `python3 scripts/gpu.py "$livliv" --studio ../livliv-nsh`. Both the original TSX and the archive open the independent desktop panel twice. The probe samples the same pet surface across play, pause and resume, waits for the paused layer to settle and requires zero changed samples across 500 ms of script time. Resume must produce new moving frames. A separate active renderer can keep the surface busy, so the idle check also accepts 100 ms without a new image on the target layer. It drags both cheeks, cancels one gesture and ends the other. The inspector must report the native player's held and release reactions. The test also checks that changing click-through removes and restores hit targets and that the switches report their values to AppKit. The character's springs can keep moving after automatic idle is disabled, so whole-image differences alone cannot localize the deformation.

## Interrupted mymd writes

The note-switch check starts an autosave and types another edit while the JS save operation is still pending. It opens a second file, lets the first save and retry timers settle, then restarts the app. Both source and bytecode must preserve the last edit in the first file and restore the untouched second file as the active note.

The [notebook probe](../../scripts/native_apps.py) limits file size to 4096 bytes in a single offscreen child. Appending a UTF-8 draft to a 4095-byte note forces the native Vault staging write to fail with EFBIG. The draft stays in the editor, the original file is intact and the failed temporary file is removed. A separate restart check supplies a simulated truncated staging file and re-enters the draft. The app must read the original note, save the edit and leave that unrelated file alone. This checks safe retry and preservation of the last saved version. It does not recover unsaved text across process termination.

## mymd data safety

Use the [app check setup](../MACOS_PARITY.md) on a Mac as a regular user. Building the trusted adapter needs Cargo and the mymd checkout. The package check uses the local Apple code signing tools. Run `python3 scripts/mymd_safety.py "$plugin"` for the original application. Add `--case reload_source`, `--case paired_settings` or `--case switch_failed` to isolate a workflow. The report records the application revision and digests of the binary, entry and adapter. A failure makes the command exit nonzero.

- Each loader uses independent private vaults and a fresh storage directory. Source runs first. The runner builds a development bundle, copies the archive outside it, moves the signed bundle to a Unicode path, removes the staged project and then tests detached bytecode. It removes that separate archive and verifies the moved signature before invoking the bundled executable directly in headless mode. No Finder, Dock or system quit is involved.
- The editor test uses the native marked-text entry points, commits Chinese and mixed Unicode including a combining accent, checks split preview and compares unnormalized file bytes. Reopening with a newer sibling checks selection independently. No physical IME or candidate panel is involved.
- The original Rust watcher sees external writes. Exercise clean reload, conflict reload and keep-local, a second edit during an outstanding save, and permission failure. A child-only file limit interrupts the staging write mid-UTF-8. Check the original bytes and cleanup, then separately simulate an orphaned temporary sibling and ensure reopening and saving leave it untouched. MacShell filters notifications for the last locally saved path for four seconds. A second local edit and a foreign write inside that interval must still raise the mtime conflict before an overwrite. The reload test checks clean watcher delivery beyond that interval. No test here certifies crash durability or immediate refresh of a clean editor inside that filter window.
- A failed write must retain the editor, current selection and old bytes. A persisted folder expansion signals when these checks have run. Restore permissions and create a sibling, wait for the live watcher, retry in that VM and reopen in a new process. This prevents a restart from concealing a lost draft.
- Settings use the retained secondary engine. Escape removes the settings subtree and reopening resets the tab. Dispose both with the child hidden and with it still open. Check pending calls, queued messages, channel closure and finalizers. `Vault` owns the optional Rust watcher. `restoreReaderWidth` also opens short-lived handles. Trace counts wrappers returned by the real adapter and completed `drop_instance` calls, not OS-level notification registrations.
- `--watch-editor` is an offscreen-only sequence for `--watch`. Each step matches a unique editable native text view by its exact `text`, the presence of an error `overlay` and whether the last observed generation was `replaced`. An optional `edit` uses the existing editor command once. The UI thread reads AppKit views while the engine thread processes real timers and native completions. Each match runs the nonactivation checks. Rejection must preserve the previous generation and a subsequent valid module must clear the overlay.

### Native Shell comparison

Run `python3 scripts/mymd_reference.py --json .cache/mymd-nsh.json`. This builds the application's own Rust test runner in a temporary project with `nsh test` and no native target. It uses the application-pinned nsh 0.9.0 dependencies. With a warm Cargo cache, `CARGO_NET_OFFLINE=true` works. The fixture copies the app's generated workspace lock when available. A successful JS observation alone does not imply safety. Python reads the files after the runner exits and reports unsafe transitions as failures.

The upstream macOS implementation in `crates/nsh-platform-macos/src/app.rs` checks the listener and system opt-in in `ask_quit`. The headless implementation in `crates/nsh-testing/src/headless/mod.rs` performs default close handling for `pressClose`. Its `quitRequest()` emits the notification without the OS default action. An unhandled notification is inconclusive for actual termination. The Zig shell uses the macOS policy for the simulated desktop event. Do not treat the two test APIs as identical or claim a verified logout.

## mymd quit requests

Run `python3 scripts/quit_save.py "$plugin"` with the mymd adapter. The probe requests quit or closes the main window 200 ms after typing, before the 700 ms autosave fires. Use `--event closePress` to isolate the window route, or `--event system` to inject a system quit without asking the OS to terminate. The headless probe reads the saved note after termination and verifies the draft again after restart. The process never touches an existing vault.

In mymd `c447c29` the quit handler uses the application's own save and conflict logic. It sets `closeOnPress: false` on the primary window. Once the note is clean, it calls `win.close()` for a window close or `Application.quit()` for a quit request. The application also opts into system quit requests and cancels a pending request on save failure. Source, detached bytecode and the moved bundle exercise all three routes before autosave, during an outstanding save with a later edit, and with a write error that must keep the draft visible. The application checks the outcome of `flushSave` before selecting another note or replacing the vault. It preserves explicit conflict reload and leaves the editor in place when the write fails. The tests cover switching, closing and quitting. Additional guards on create, rename, duplicate and trash share that check but do not yet have individual fault-injection tests. Forced termination and power loss are separate cases. The original checkout and bundles remain unchanged.

## Outstanding acceptance checks

These items feed the [milestones](../ROADMAP.md#milestones). Record the exact application revision for each run. Exercise its checked-in handlers directly.

1. **Native modules and application services.** Check live delivery of appearance and locale changes on an interactive Mac. The offscreen appearance and callback probes inject the same engine events and check that resetting overrides recovers the latest system preferences.
2. **Project capabilities.** Extend the existing filesystem tests to cover cancellation and reload. Connect the remaining ambient services used by Sakura. Verify frame restoration and focus when reloading visible windows.
3. **Desktop workflows.** Complete the base controls and text editing, focus, keyboard shortcuts, selection, IME and accessibility. Verify the settings window, menus and independent surface lifetimes. Keep automated checks offscreen.
4. **GPU and media.** Isolate model-specific cheek deformation and verify live pet gestures. Compare cold mount, scrolling, memory and frame timing with Native Shell on the same Mac.
5. **Application acceptance.** Keep the [Sakura fixes](MACOS_PORTING.md#sakura-follow-up) covered by the focused probes. Rerun the [mymd data-safety checks](#mymd-data-safety) when changing save or quit behavior.
