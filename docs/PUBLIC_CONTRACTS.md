# Public contract comparison

The case files come from Native Shell `d9266d3fc286fed2facaf1702803fdcae1a6b7c9`. The installed SDK and namespace probe use `nsh 0.9.0 (24aaed6)`. These are different references. See the [source registry and import audit](UPSTREAM_IMPORTS.md) and [M4 behavior report](MACOS_PORTING.md#m4-results) for separate results.

## Namespace and declaration names

Each fraction counts shared names over the reference set within that row. The live probe runs the same namespace imports in `nsh test` and headless Zig. Zig must return identical names from TSX and from NSHB after removing the source. The global row probes reference-declared values on `globalThis`. `If` and `Each` have compiler support in Zig even though they are absent on the global object. The test-only `nsh/test` module is included only in the declaration comparison. Extra live names belong to Zig. A matching name alone establishes neither a matching signature nor matching behavior.

| Scope | Live | Extra live | Declared values | Declared types |
| --- | ---: | ---: | ---: | ---: |
| `global` | 32/52 | 0 | 34/52 | 29/56 |
| `buffer` | 4/5 | 0 | 4/5 | 1/2 |
| `crypto` | 3/18 | 0 | 3/18 | 1/8 |
| `path` | 13/13 | 0 | 13/13 | 1/3 |
| `url` | 9/9 | 0 | 9/9 | 3/4 |
| `zlib` | 21/21 | 0 | 21/21 | 5/5 |
| `console` | 1/1 | 0 | 1/1 | — |
| `nsh` | 84/84 | 22 | 84/84 | 184/304 |
| `nsh/base` | 204/221 | 11 | 204/221 | 277/371 |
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

- **buffer** — `constants`
- **crypto** — `Crc32`, `Crc32c`, `Md5`, `Sha1`, `Sha256`, `Sha384`, `Sha512`, `createHmac`, `crypto`, `getRandomValues`, `randomBytes`, `randomFill`, `randomFillSync`, `randomInt`, `webcrypto`
- **nsh/base** — `clearNodes`, `cut`, `deleteCurrentNode`, `deleteNode`, `deleteRange`, `extendMarkRange`, `focus`, `joinItemBackward`, `joinItemForward`, `resetAttributes`, `scrollIntoView`, `setMeta`, `setNode`, `toggleList`, `toggleWrap`, `unsetAllMarks`, `updateAttributes`
- **global** — `ByteLengthQueuingStrategy`, `CountQueuingStrategy`, `Crypto`, `CryptoKey`, `Each`, `If`, `ReadableByteStreamController`, `ReadableStreamBYOBReader`, `ReadableStreamBYOBRequest`, `ReadableStreamDefaultController`, `ReadableStreamDefaultReader`, `SubtleCrypto`, `TextDecoderStream`, `TextEncoderStream`, `TransformStream`, `TransformStreamDefaultController`, `WritableStream`, `WritableStreamDefaultController`, `WritableStreamDefaultWriter`, `crypto`

## Declaration members

Count by public owner and member name, including inherited fields, aliases and platform-specific declarations. Methods include callable members of exported values, constructed instances and `*Ref` types. Component props come from the first callable signature of uppercase exports taking `props`. Events are `onX` props. Payloads are first-level object fields on the first callback argument. Styles cover `ViewStyle`, `TextStyle`, `ImageStyle` and `InputStyle`. Assets count wildcard module declarations. An index signature can permit a field without naming it. These overlapping counts are useful for finding differences, not for scoring compatibility.

| Member group | Shared | First missing examples |
| --- | ---: | --- |
| methods | 945/1187 | `buffer.Buffer.allocUnsafe`, `buffer.Buffer.allocUnsafeSlow`, `buffer.Buffer.concat` |
| props | 4116/5367 | `nsh.Canvas.android`, `nsh.Canvas.nativeID`, `nsh.Canvas.selectionMenu` |
| events | 1538/1845 | `nsh.Canvas.onWheel`, `nsh.Image.onWheel`, `nsh.List.onSelectionChange` |
| payloads | 10063/11592 | `nsh.Canvas.onWheel.delta`, `nsh.Canvas.onWheel.deltaMode`, `nsh.Canvas.onWheel.modifiers` |
| styles | 411/572 | `nsh.ImageStyle.accentColor`, `nsh.ImageStyle.alignContent`, `nsh.ImageStyle.alignItems` |
| assets | 20/20 | — |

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
