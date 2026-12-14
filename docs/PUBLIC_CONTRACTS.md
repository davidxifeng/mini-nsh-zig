# Public contract comparison

The case files come from Native Shell `d9266d3fc286fed2facaf1702803fdcae1a6b7c9`. The installed SDK and namespace probe use `nsh 0.9.0 (24aaed6)`. These are different references. See the [source registry and import audit](UPSTREAM_IMPORTS.md) and [M4 behavior report](MACOS_PORTING.md#m4-results) for separate results.

## Namespace and declaration names

Each fraction counts shared names over the reference set within that row. The live probe runs the same namespace imports in `nsh test` and headless Zig. Zig must return identical names from TSX and from NSHB after removing the source. The global row probes reference-declared values on `globalThis`. The probe counts `If` and `Each` as values, independently of compiler support for their JSX forms. The test-only `nsh/test` module is included only in the declaration comparison. Extra live names belong to Zig. A matching name alone establishes neither a matching signature nor matching behavior.

| Scope | Live | Extra live | Declared values | Declared types |
| --- | ---: | ---: | ---: | ---: |
| `global` | 52/52 | 0 | 52/52 | 42/56 |
| `buffer` | 5/5 | 0 | 5/5 | 2/2 |
| `crypto` | 18/18 | 0 | 18/18 | 8/8 |
| `path` | 13/13 | 0 | 13/13 | 1/3 |
| `url` | 9/9 | 0 | 9/9 | 3/4 |
| `zlib` | 21/21 | 0 | 21/21 | 5/5 |
| `console` | 1/1 | 0 | 1/1 | — |
| `nsh` | 84/84 | 22 | 84/84 | 187/304 |
| `nsh/base` | 221/221 | 11 | 221/221 | 284/371 |
| `nsh/base/plot` | 17/17 | 0 | 17/17 | 33/37 |
| `nsh/desktop` | 12/12 | 4 | 12/12 | 27/44 |
| `nsh/mobile` | 7/7 | 0 | 7/7 | 11/12 |
| `nsh/web` | 1/1 | 0 | 1/1 | 2/2 |
| `nsh/updater` | 10/10 | 3 | 10/10 | 9/9 |
| `nsh/i18n` | 4/4 | 0 | 4/4 | 4/4 |
| `nsh/test` | — | — | 0/16 | 0/51 |
| `net` | 3/3 | 0 | 3/3 | 2/2 |
| `os` | 5/5 | 0 | 5/5 | — |
| `fs/promises` | 12/12 | 2 | 12/12 | 2/4 |
| `websocket` | 3/3 | 0 | 3/3 | 2/2 |
| `process` | 8/8 | 4 | 8/8 | 9/9 |

### Absent live names

All probed names are present. Member coverage and behavior still need separate checks.

## macOS application scope

The M4.1 application comparison excludes 371 unmatched non-macOS prop entries and 111 `nsh/test` driver methods. The platform filter covers `android`, `ios`, `web`, `windows`, `ContextMenu.preview` and `NavPage.hidesBottomBarWhenPushed`. It also excludes the iOS preview event `ContextMenu.onPreviewPress`. Desktop and macOS fields remain in scope.

| Member group | Shared on macOS | Missing on macOS | Excluded, already shared | Excluded, missing |
| --- | ---: | ---: | ---: | ---: |
| methods | 1076/1076 | 0 | 0 | 111 |
| props | 4829/4917 | 88 | 79 | 371 |
| events | 1844/1844 | 0 | 0 | 1 |

The 88 remaining component/prop pairs represent 24 distinct names in the [backlog](BACKLOG.md). `allowNavigation`, `aspectRatio`, `children`, `codeBlockLanguageLabel`, `contentBackground`, `copyText`, `desktop`, `display`, `focusMode`, `includeChildren`, `language`, `macos`, `nativeID`, `placeholder`, `placeholders`, `renderDock`, `renderEmpty`, `rulers`, `selectionMenu`, `sharedBounds`, `sharedElement`, `sharedTransition`, `showOnlyCurrent`, `showOnlyWhenEditable`.

## Declaration members

Count by public owner and member name, including inherited fields, aliases and platform-specific declarations. Methods include callable members of exported values, instances, explicit prototypes and `*Ref` types. Component props come from the first callable signature of uppercase exports taking `props`. Events are `onX` props. Payloads are first-level object fields on the first callback argument. Styles cover `ViewStyle`, `TextStyle`, `ImageStyle` and `InputStyle`. Assets count wildcard module declarations. An index signature can permit a field without naming it. This inventory includes all platforms and the test driver.

| Member group | Shared | First missing examples |
| --- | ---: | --- |
| methods | 1076/1187 | `nsh/test.App#accessibility`, `nsh/test.App#audio`, `nsh/test.App#back` |
| ↳ excluding `nsh/test` | 1076/1076 | — |
| ↳ `nsh/test` | 0/111 | `nsh/test.App#accessibility`, `nsh/test.App#audio`, `nsh/test.App#back` |
| props | 4908/5367 | `nsh.Canvas.android`, `nsh.Canvas.nativeID`, `nsh.Canvas.selectionMenu` |
| events | 1844/1845 | `nsh/base.ContextMenu.onPreviewPress` |
| payloads | 11592/11592 | — |
| styles | 572/572 | — |
| assets | 20/20 | — |

## Declared method calls

For 1076 shared application methods, 1065 have the same set of declared argument counts and broad return categories. The comparison keeps distinct overload shapes. `*` means an unbounded rest parameter. Return categories distinguish `any`, `unknown`, `never`, `void`, booleans, strings, numbers and named promises. Other results share one category. Parameter types, generic constraints, callback parameters, promise contents and runtime behavior need separate checks. Different overload groupings can accept the same calls.

| Method | Installed SDK | Zig |
| --- | --- | --- |
| `global.FormData#append` | `2..3 void` | `2 void`, `2..3 void` |
| `global.FormData#set` | `2..3 void` | `2 void`, `2..3 void` |
| `nsh/base.RichEditorSession#coordsAtPos` | `1 unknown` | `1 other` |
| `nsh/base.RichEditorSession#findParentNode` | `1..2 unknown` | `1..2 other` |
| `nsh/base.RichEditorSession#getAttributes` | `1 unknown` | `1 other` |
| `nsh/base.RichEditorSession#getMarkRange` | `2..3 unknown` | `2..3 other` |
| `nsh/base.RichEditorSession#nodeRect` | `1 unknown` | `1 other` |
| `nsh/base.RichEditorSession#pageCoordsAtPos` | `1 unknown` | `1 other` |
| `nsh/base.RichEditorSession#pageNodeRect` | `1 unknown` | `1 other` |
| `nsh/base.RichEditorSession#resolve` | `1 unknown` | `1 other` |
| `nsh/base.RichEditorSession#selectionRect` | `0 unknown` | `0 other` |

Both SDKs pass the [positive and negative call checks](../tests/compat/SDKCalls.ts) for image and input styles, SVG paint fields, editor methods, selections, scrollbar themes, stream enqueue and component event payloads.

## Case diagnostics

TypeScript 6.0.3 checks 256 original case files with strict checking, bundler resolution and `skipLibCheck`, using each SDK’s freshly generated default types. Project-specific tokens and translations are not generated. Counts include intentionally invalid inputs and platform cases. The installed SDK reports 114 diagnostics and Zig reports 36. A file with diagnostics on both sides can have different errors. Fewer errors can also mean looser declarations.

| Diagnostics in | Files |
| --- | ---: |
| Neither | 213 |
| Both | 12 |
| Installed SDK only | 31 |
| Zig only | 0 |

Files with Zig diagnostics — `base/base-field-described-by`, `base/base-plot-paint`, `base/base-popups`, `base/base-rich-editor-extensions`, `base/base-safe-area-keyboard`, `base/base-scrollbar`, `base/base-set-theme`, `base/base-token`, `desktop/scrollbar-hover`, `paint/paint-misc`, `props/props-scroll-edge-element`, `props/props-view-styling`.

## Reproduce

Run from the repository root with the reference checkout at `../native-shell` and the reference CLI on PATH. The optional TypeScript compiler API is used only by this comparison. JSON contains individual diagnostics, missing and extra names and both inventories.

```sh
mise exec -- zig build
mise exec -- npm install --prefix .cache/m4/ts --ignore-scripts --no-audit --no-fund typescript@6.0.3
mise exec -- node scripts/public_contracts.cjs --json .cache/m4/public.json --markdown docs/PUBLIC_CONTRACTS.md
```
