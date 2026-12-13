# Shared macOS compatibility (M4)

Reference `e6c09eac4` uses an iOS phone for the seven shared scripts. Run their portable contracts at 390×844 on macOS. Keep the domain's manifest, assets and original source. Each isolated case gets a fresh main window, VM and data directory. The gallery mode instead keeps the original App.tsx and visits all applicable cases in order. The detached NSHB process runs after deleting the staged project. Both paths use headless or offscreen surfaces with a temporary home and UTC. This compares script expectations, without claiming paired execution on an iPhone.

```sh
python3 scripts/shared_replay.py --json .cache/shared.json
python3 scripts/shared_replay.py --gallery --json .cache/shared-apps.json
python3 scripts/shared_replay.py --dependency nsh.WebView --compare .cache/shared.json --json .cache/web.json
python3 scripts/shared_replay.py --case 'base/base-nav-*' --json .cache/nav.json
python3 scripts/shared_replay.py --gate --json .cache/shared-gate.json
```

A failed assertion, missing module, unsupported action or incomplete acknowledgement fails the run. Prefixes stop at the first unsupported action. A passing prefix cannot pass a case. The JSON includes per-loader outcomes, source lines, hashes, manifest, instruction gaps, import and covers reverse index, and static application dependencies when those checkouts are available. Use @focus, @input, @animation, @scroll, @layout and @reload to widen the dependency selection. Dynamic use and re-exports may require a full run. The CI gate pins reviewed passing IDs in [shared_gate.txt](../scripts/shared_gate.txt) and checks the case, covers and assertion counts. No reference expectation is generated from Zig output.

## Entry measurements

M3 release binary, both loaders independently. The 1,773 covers entries are metadata. The scripts contain 4,466 assertions per loader. Translatable means the original M3 driver could encode every command, before checking field and selector support. The four platform exclusions remain in the link totals.

| Domain | Cases | Linked | Translatable | Passed | Assertion or action failed | Blocked | Excluded |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| base | 103 | 51 | 38 | 4 | 25 | 74 | 0 |
| core | 31 | 26 | 22 | 9 | 9 | 13 | 0 |
| events | 13 | 12 | 2 | 0 | 3 | 10 | 0 |
| layout | 9 | 7 | 8 | 0 | 7 | 2 | 0 |
| modules | 27 | 9 | 26 | 6 | 1 | 16 | 4 |
| paint | 20 | 20 | 16 | 1 | 3 | 16 | 0 |
| props | 24 | 22 | 12 | 2 | 4 | 18 | 0 |
| Total | 227 | 147 | 124 | 22 | 52 | 149 | 4 |

54 assertions require incompatible host identities. In modules/script.txt, mod-desktop requires desktop availability to be false and window creation to fail, mod-device expects iOS phone identity and mobile selection, mod-ios requires iOS and mod-mobile requires native mobile tabs. Retain the exact assertions and exclusion reasons in isolated reports. Keep off-platform behavior such as BackHandler outside Android and Head outside browsers in scope. Platform-prefixed props can still be tested at the framework boundary. Native iOS presentation is outside this milestone.

## Implementation evidence

- WebView follows `nsh-js/src/protocol.rs::web_load`, `components.rs::evaluate_timeout`, `nsh-core/src/core/mod.rs::check_allow_origin` and `nsh-platform-apple/src/web_evaluation.rs::Evaluations`. Load validates headers synchronously before sending a request. Evaluation validates inside a promise before checking backend availability. The VM owns the deadline and pending map. WebKit receives one complete document configuration through the existing component diff. Main-thread completions hold a weak host and carry a token through the generation-checked queue. Navigation cancels pending requests and unmount clears both sides. WebKit's async API awaits page promises directly. The four original WebView scripts cover load, evaluation refusal, availability and applied document fields. Local tests add denied hosts, runtime origin, invalid requests, stale refs and remount. Live document navigation and evaluation still need an interactive run.
- `nsh-core/src/text.rs::ApproxTextEngine` and `ApproxPrepared::flow` measure Unicode scalar values at 0.55 em and default line heights at 1.2 em before rounding. Shared replay opts into `--test-approx-text` for this measurement. It preserves the engine cache and CoreText layout/release functions. No production or M3 measurement changed. The upstream navigation stack's y=289 and context padding now reproduce. Rich inline attachments still need separate checks.
- `nsh-js/src/navigation.rs` keeps one keyed owner for each route. An explicit height overrides the stack's default growth. The original stack case checks repeated pushes, retained state, removal below the top and cleanup on both loaders. A module-local List component also revealed a TSX shadowing bug before the transition events could run.
- Navigation mirrors the event ordering in `nsh-js/src/navigation.rs`. A page keeps the exact entry identity across index changes. The platform dismissal removes that entry before the user's callback reads routes. A virtual back press alone leaves it intact. Header children belong to their reactive owner. Named control callbacks share the sparse, scoped QuickJS listener table pattern and are removed with the node. The driver sends typed JSON payloads to the mounted listener, with separate checks for listener presence. Four negative controls alter one field, listener, event result or action in memory. This exercises the framework contract independently of native iOS transition presentation.
- Link now follows `nsh-base/src/link.rs` and the original TSX callback contract. It delivers the href in the onOpen event before onPress. Following `nsh-core/src/js/host_values.rs::hit_slop` and `nsh-platform-macos/src/input.rs::view_hit`, the bridge decodes four optional sides, sends a mount update only when declared and extends the control's own hit area without changing layout. An offscreen click verifies the region contracts after a reactive change. Accessibility also keeps false and missing checked/expanded values distinct.
- Structural and group variants use a dependency mask as in `nsh-core/src/tailwind/mod.rs`. Insertion anchors are hidden regions. Compute sibling position while flattening the existing layout child list, then consult the sparse class-source table before layout. Only a changed dependency reparses the class. Selection and disablement of Radio and Tab now update their descendants. Text widths in headless mode round up before placement, as in `nsh-core/src/core/mod.rs`. The keyed sibling fixture verifies reordering, append and collapse to one without remounting retained items.
- The eleven state parts follow `nsh-core/src/core/classes.rs::STATE_PARTS`. Store declared overrides in a compact slice indexed by a presence mask. The focus path follows logical owners through overlays and uses a reusable buffer. Editable input focus shows even for a pointer. Resolve state text color in the same pass as the other paint fields and emit changed text without measuring unaffected nodes. The seven shared state scripts cover simultaneous hover and press, disabled controls, false/mixed, group propagation, popup expansion and focus entering and leaving.
- Following `nsh-base/src/button.rs` and `nsh-platform-macos/src/input.rs`, Button projects busy and popup state without suppressing clicks. Active edges use the engine input queue and scoped callback tables. A node can observe down/up without an onPress handler. The shared driver resolves the nearest mouse listener, converting local to page coordinates with the measured viewport and dispatching the native event type. The original Button, Switch and context menu cases check coordinates, modifiers, dragging, leaving and keyboard requests.
