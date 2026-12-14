# mini-nsh-zig

A Zig-first UI framework inspired by [Native Shell](https://github.com/longbridge/nsh). The goal is to build complete applications in TSX or Zig with shared behavior and platform-native rendering. **macOS is the primary development target.** Web is planned and iOS has a UIKit simulator prototype. See the [roadmap](docs/ROADMAP.md) for release criteria.

## Install nz on macOS

The Homebrew formula installs the ReleaseFast CLI on Apple Silicon with a macOS 14.0 deployment target. Keep the original `nsh` command for upstream projects. If you use IBM Netezza, check `type -a nz` for an existing executable before installation.

```sh
brew install davidxifeng/tap/nz
nz --version
nz init Counter
cd Counter
nz check
nz run --headless --press Tap --expect-text 1
nz dev
```

Only the last command opens a window. A TSX-only app needs no Zig or Rust compiler. The first `check` downloads a pinned TypeScript compiler unless you supply `--tsc`. Install Zig 0.17.1 and the macOS SDK to build Zig source extensions. See the [CLI guide](docs/CLI.md) for upgrades, native modules and packaging.

## Build the CLI from source

Follow the [build prerequisites](#run-on-macos), then try a TSX app backed by a [Zig extension](docs/CLI.md#zig-extensions). Omit `--template zig` for a TSX-only project. The last command opens a development window.

```sh
mise exec -- zig build -Doptimize=ReleaseFast
app="$PWD/zig-out/bin/nz"
work=$(mktemp -d)
mise exec -- "$app" init "$work/Counter" --template zig
mise exec -- "$app" check "$work/Counter"
mise exec -- "$app" run "$work/Counter" --headless --press Tap --expect-text 1
mise exec -- "$app" build "$work/Counter" --release
mise exec -- "$app" package "$work/Counter" -o "$work/Counter.app"
mise exec -- "$app" dev "$work/Counter"
```

The [CLI guide](docs/CLI.md) covers entry resolution, native builds, reload, archive relocation and package signing. Use trusted projects only. Project commands can build and load native code, including during type generation.

## Embed in AppKit

The optional [NSHAppView library](docs/EMBEDDING.md) mounts TSX inside an existing macOS application. The host keeps its own windows and event loop. See the [two-view client](tests/macos/embed/Host.m) for independent resize, reload, storage and shutdown.

## Run on macOS

The examples use `mise exec --` so local Zig cache routing also applies to child processes. Use Zig 0.17.1, Rust with Cargo and the macOS SDK. QuickJS-NG is vendored. The build runs Cargo offline for a static library containing Taffy 0.16.1 and, on macOS, markdown-rs 1.0.0, html5ever 0.27.0, regex 1.13.2 and the nsh-i18n 0.9.0 locale packer, so populate Cargo's cache once on a new machine.

```sh
cargo fetch --manifest-path vendor/taffy_ffi/Cargo.toml
mise exec -- zig build
mise exec -- zig build run
./zig-out/bin/nz --tsx examples/Counter.tsx --watch
```

[Counter](examples/Counter.tsx) imports a [heading component](examples/counter/Heading.tsx) and [theme](examples/counter/theme.ts). Edit the heading while the app runs. The watcher rebuilds the project, then replaces the reactive tree in the same window. Local state resets on successful reload. Failed updates keep the previous UI and its live state.

Other examples include [Tasks](examples/Tasks.tsx) for keyed rows and input, [Showcase](examples/Showcase.tsx) for a 10,000-row list, images and overlays, and [counter.js](examples/counter.js) for direct JS bindings.

```sh
./zig-out/bin/nz --tsx examples/Tasks.tsx
./zig-out/bin/nz --tsx examples/Showcase.tsx
./zig-out/bin/nz --js examples/counter.js
./zig-out/bin/nz --tsx examples/Counter.tsx --dump-js
./zig-out/bin/nz --compile examples/Counter.tsx -o zig-out/counter.nshbc
./zig-out/bin/nz --bytecode zig-out/counter.nshbc
```

## Modules and packaging

- Import the native API from `nsh`. The compiler generates calls to `nsh:rt`. Static relative imports and re-exports stay inside the project root (the entry directory for low-level source loads). Resolution tries `.tsx`, `.ts`, `.js` and then the corresponding directory index files. Explicit extensions work too.
- The Zig compiler strips a subset of TypeScript and lowers JSX. Use `import type` for type-only dependencies. Type checking is separate. Package resolution from npm, dynamic code splitting and full TypeScript syntax are outside the current implementation.
- `appInfo()` reads `id`, `name`, `version` and `build` from the entry project's `nsh.json`. Missing fields are `null`. Source runs and archives default to `development: true`. Pass `--release` with `--tsx`, `--js` or `--compile` to set it to `false`. Bytecode retains its build metadata after relocation. This flag does not sign or verify a package.
- `--dump-js` prints the lowered entry module. `--compile` includes the reachable static code graph. Code-only builds use NSHB v1 for single files and v2 for multiple files. NSHB v3 adds named binary resources in a separate section. The code limit is 16 MiB and a complete archive can occupy up to 512 MiB. Archives keep source positions for stack traces. Functions from embedded framework modules omit their source text and display `[native code]` in `toString()`. Functions in projects and local dependencies retain their compiled JavaScript source. Only load trusted bytecode built with a compatible QuickJS version.
- A local dependency in `nsh.json` may declare `"path": "ext/kit"` and publish TSX modules through its own `"exports": {"kit/views": "tsx/views.tsx"}`. Only referenced exports are bundled. Importing the same file by a relative path shares its state. For a sibling package, pass its exact directory with `--dependency-root ../livliv-nsh/ext/livliv-nsh-native`. Repeat for each external package. Relative imports and symlinks stay inside each granted directory. Only build-time source access is granted. Archives replay without source directories. Low-level `--bytecode` requires explicit native registration. Project `run` verifies and loads [companion libraries](docs/CLI.md#shipping-the-result) published by `build`.
- Import JSON by default export. Image imports carry `url`, point `size` and optional `scales`. Audio and video imports and explicit `?url` imports return project-relative `asset:/` URLs. Bytecode archives include the imported bytes once per URL, separate from the JS heap. Use `await fetch(url)` for GET or HEAD on these bundled URLs. Metadata and Blob slices stay lazy. Reading an ArrayBuffer copies only the requested range. Missing or unsafe paths reject. Use the HTTP grants below for remote content and `fs/promises` for local files.
- `--watch` rebuilds on changes to the entry, imported source files or bundled assets. A replacement VM must link, evaluate and prepare its first nonempty mount batch before the engine retires the previous VM. Failed builds and reloads can be retried by saving a watched source file.
- Source runs retain per-build source snapshots. QuickJS stacks are mapped to TSX token locations with a code excerpt when available. Generated wrappers can have approximate positions. Release NSHB files retain QuickJS locations without bundling source text or mappings.
- [ErrorBoundary](tests/compat/Boundary.tsx) replaces a failed subtree when component construction, an effect, a binding or an event handler throws. Pass an element or `fallback={(error, reset) => ...}`. Calling `reset()` creates fresh children. A failure in the fallback goes to the next outer boundary. Unhandled promise rejections remain global.
- The macOS error overlay shows build, load and callback failures. Copy the report or dismiss it to resume interaction. A successful reload clears the overlay. Callback errors leave the VM running and any changes made before the throw remain in effect.

### macOS development bundles

The built-in [`package` command](docs/CLI.md#shipping-the-result) defaults to the manifest identifier and `development: false`. The following Python workflow remains available for the development bundles used in the application checks.

On macOS, ReleaseFast and ReleaseSmall omit DWARF and local Mach-O symbols by default. Use `-Dstrip=false` to keep them. Run `mise exec -- zig build -Doptimize=ReleaseFast`, then `python3 scripts/package_macos.py path/to/App.tsx -o zig-out/MyApp.app`. The entry needs a neighboring `nsh.json` with `name` and `id`. Choose a new output path for each build. The [packager](scripts/package_macos.py) checks imports, compiles the archive, copies the Zig runtime and supplied native libraries, and signs the copies ad hoc for local use. It does not install, launch, notarize or publish the application.

The runtime resolves resources from its executable path. The Python packager's default identifier appends `.mini-nsh-dev` to the project id. It also keys the normal runtime's storage and cache so moving the bundle preserves its data. Pass only trusted libraries to `--native` and `--zig-lib`. Any additional dynamic dependencies must be available on the destination Mac. See the [three application recipes and headless checks](docs/MACOS_PARITY.md#development-bundles).

## TSX support

- Named, aliased and namespace imports from `nsh` resolve to host tags. Type-only imports and inline type specifiers are erased. Typed bindings, generic calls, generic JSX components, typed arrows, `as const` and `satisfies` cover common examples in [Syntax.tsx](tests/compat/Syntax.tsx).
- Fragments group siblings without adding a host view. Components run untracked. Read props inside bindings to follow changes. Children are constructed when their getter is read.
- `split(props, ["label"])` partitions enumerable own properties while keeping getters. Component and ordinary host spreads merge left to right. Only a spread needs property enumeration. Host bindings subscribe to individual getters. Read children explicitly with `{props.children}` when forwarding host props. Spread expressions are evaluated at construction, so use getters for changing values. Pass the special `If`, `Each` and `List` attributes explicitly.
- Global `Each` passes reactive `item()` and `index()` accessors. Its default key is the item itself. Use `key={item => item.id}` for immutable replacements or `key="index"` for positional state. Equal keys reuse rows in order. The original explicit `import { Each } from "nsh"` keeps its value-based callbacks. Use `List` for a large scrolling collection since `Each` mounts every row.
- Global `If` accepts a function child that reads the latest truthy value through an accessor. Signal setters and updaters keep their binding when passed as callbacks.
- The Zig compiler hoists constant `View` and `Text` subtrees into [module-local templates](src/tsx/static.zig). Identical descriptions share decoded styles and text. Each clone reserves node IDs and submits one CreateTemplate operation for the subtree, with ownership scoped to the current render. Literal styles, classes, disabled flags and test IDs are supported. Dynamic expressions, handlers, refs and spreads keep their normal evaluation path. See [the remount fixture](tests/compat/Templates.tsx).
- Postfix non-null assertions and definite assignment on variables and class fields are erased. [Assertions](tests/compat/Assertions.tsx) exercises them alongside prefix negation. [Generics](tests/compat/Generics.tsx) covers typed rest parameters, tuples, constrained arrows and object type arguments on calls and JSX.
- [Declarations](tests/compat/Declarations.tsx) covers ambient declarations, overload signatures and constructor parameter properties, including direct calls to `super()`. [RuntimeTypes](tests/compat/RuntimeTypes.tsx) exercises numeric and string enums, nested namespaces and live named exports.
- The compiler handles a TypeScript subset. It does not perform type checking, full lexical name resolution or arbitrary TypeScript transformations. Use PascalCase tags, import aliases before use, and avoid shadowing host names.

## Project types

Run `nz types <directory>` in a new or existing TypeScript app to prepare editor support offline. `init`, `dev` and `check` also prepare editor files. For projects with `zig` extensions, `init --template zig`, `types`, `dev` and `check` derive `.nsh/types/nsh/native.d.ts` from the registered modules. Only `check` starts the type checker.

- `.nsh/types/nsh/` contains the public module, JSX runtime types and native globals. Native refs expose a read-only node ID and asynchronous layout measurement.
- `.nsh/tsconfig.json` maps the modules, selects strict JSX inference and excludes ambient DOM and Node libraries. Add `.nsh/` to the app's ignore file. Generated files are replaced atomically only when their contents change.
- A missing `tsconfig.json` is created with the settings below. An existing file stays untouched. To opt into the native defaults, merge the `extends` setting into that file and check for local overrides such as `paths` or `files`.

```json
{
  "extends": "./.nsh/tsconfig.json",
  "include": ["**/*.ts", "**/*.tsx"]
}
```

## Public types

The [Zig API table](src/js/api.zig) feeds the QuickJS module registration on both Apple targets, host tag lowering, and [generated TypeScript declarations](types/nsh.d.ts). The [type template](src/js/types.d.ts.in) defines the shared interfaces. The generated registration contains plain C entries and requires no runtime reflection.

```sh
mise exec -- zig build types
mise exec -- zig build check-types
mise exec -- zig build
./zig-out/bin/nz check examples
./zig-out/bin/nz check tests/compat --format json -- --skipLibCheck false
```

`check [entry|directory]` runs `tsc -p . --noEmit` in the project without opening a window. It caches the incremental graph in `.nsh/tsc.tsbuildinfo` by default. The macOS CLI downloads TypeScript 7.0.2 for arm64 or x64 on first use via system curl, verifies the pinned SHA-512 before extraction and caches it under `~/Library/Caches/mini-nsh-zig` (or `$MINI_NSH_CACHE/.mini-nsh-zig` with a custom cache root). For an offline compiler use `--tsc /path/to/tsc` or `NSH_TSC`. Arguments following `--` go to tsc.

`--format json` writes one version 1 report to stdout with `ok`, error and warning counts, the project root and diagnostics. Positions are one-based and paths are relative to that root. A failed check exits nonzero. CI runs both projects and verifies the failure cases with `python3 scripts/check_contract.py`. Run `MINI_NSH_TEST_INSTALL=1 python3 scripts/check_contract.py` to also exercise concurrent downloads into an empty project-local cache and a subsequent offline check.

Regenerate after changing the table or template. `mise exec -- zig build test` verifies the checked-in file byte for byte. The strict TypeScript tests include expected failures for invalid props, callback argument types and list item accessors.

## Runtime

```text
Zig builders  ───────────────────────┐
TSX → Zig compiler → QuickJS → nsh:rt ┴→ signals and effects → typed operations
                                       ↓
Engine thread   Shadow tree → Taffy + CoreText → incremental MountBatch
                                       ↓
Main thread     AppKit views, layers and input → events to the engine
```

- [Core](src/core/core.zig) tracks dirty layout and visual state. [List](src/core/list.zig) reuses a window of fixed or measured cells and lays out dirty rows independently. [Engine](src/core/engine.zig) batches events and hands each commit to a mount sink.
- [Components](src/base/components.zig) provide unstyled Zig controls. The app supplies appearance. [Type declarations](types/nsh.d.ts) describe the current TSX subset.
- [Project compiler](src/js/project.zig) resolves source files and packages bytecode. [TSX lowering](src/tsx/compiler.zig) and [QuickJS bindings](src/js/quickjs.zig) implement the app-facing language and runtime.
- [Apple backends](src/platform/apple/) connect AppKit and UIKit through Objective-C shims. macOS renders text and images in layers and moves scroll content with a layer transform. Both use CoreText. Taffy is linked through a [Rust C ABI](vendor/taffy_ffi/).

## Reactive values

```tsx
import { signal, computed, effect, cleanup, untracked } from "nsh";

const count = signal(1);
const doubled = computed(() => count() * 2);
effect(() => {
  const value = doubled();
  console.log(value, untracked(() => count()));
  cleanup(() => console.log("Leaving", value));
});
```

Computed values are read-only accessors. The calculation receives the previous result and uses strict equality to suppress redundant notifications. A read inside `batch` sees pending changes. `untracked` reads without subscribing. `cleanup` (also `onCleanup`) runs in reverse registration order before an effect repeats or its owner is disposed.

Use `const Theme = context(defaultTheme)` and `<Theme.Provider value={theme()}><Heading /></Theme.Provider>` to share a value. Descendants call `Theme()` to read the nearest value. The [Counter heading](examples/counter/Heading.tsx) follows theme changes across module boundaries.

Native elements also accept `ref`. Pass a callback or a signal such as `const field = signal<NodeRef | null>(null)` to `<Input ref={field} />`. Simple variables, fields, keyed fields and `signal<InputRef>()` are also supported. The latter forms clear to `undefined` on unmount. Callbacks receive the mounted node once, outside dependency tracking. Signals initialized with null clear to `null`. Editor sessions retain an explicit detach callback for mymd. An old node cannot clear a newer assignment. See [Refs](tests/compat/Refs.tsx).

Use `await node.measure()` to get parent-relative `bounds.origin`, `bounds.size` and root-relative `pagePosition` after layout. A detached node returns `null`. [Measure](tests/compat/Measure.tsx) checks initial layout, a synchronous resize and removal. Page position accounts for vertical scroll offsets reported to the engine. Platform methods such as focus and selection are still pending.

## Check runtime imports

Use `zig-out/bin/nz --check-imports path/to/App.tsx` with the same `--native` arguments as a normal build. This loads trusted extension descriptors, lowers TSX and walks static imports. It skips app evaluation, bytecode serialization and window creation. After module discovery succeeds, it reports missing, ambiguous and circular named bindings across the graph, including re-exports. An unresolved module stops discovery. Namespace property lookups, dynamic imports and app behavior still require runtime tests. The [QuickJS wrapper](src/js/quickjs_engine.c) uses the vendored version's internal resolver to keep these checks consistent with runtime linking.

## macOS host messages

To run mymd interactively with its original main and settings entry points, use the path printed by `scripts/build_native.py` for the trusted extension.

```sh
zig-out/bin/nz --native "$MYMD_PLUGIN" --tsx ../mymd/App.tsx \
  --app-window '{"module":"stoatmd/native","name":"SettingsWindow","channel":"settings","flag":"settingsWindow"}'
```

The application creates the second AppKit window and engine thread on first open. Both engines share the archive and application storage. The main window owns the app menu and termination policy. Closing the settings window hides it and keeps its state for the next open. This mode supports one independent child. Add `--watch` to the TSX launch to rebuild both engines from the same archive. The parent prepares a replacement tree before asking the existing child to accept the update. A failed compile, evaluation or first mount keeps both previous trees and their channel. A successful update resets local state. The new main application must request the child again to keep it visible. Storage and external side effects from candidate code are outside the reload transaction.

`project.Archive.createOwned` takes ownership of trusted NSHB bytes, including on allocation failure. The first `QuickJsRuntime.evalArchive` builds a read-only module index and asset table. Other VMs reuse them while keeping separate JS objects and theme state. Destroy the archive after its users finish. Unapplied mounts retain asset bytes independently. The existing `evalBytecode` accepts borrowed bytes and copies the asset section for the mounted UI.

For two offscreen instances of an application, load its trusted plugin with `--native` and pass `--host-window '{"module":"stoatmd/native","name":"SettingsWindow","channel":"settings","flag":"settingsWindow"}'`. The named synchronous namespace must exist. The runner binds it before application evaluation and fails if the binding is unavailable. The main engine provides `open(title, stateJSON)`, `publish(stateJSON)`, `takeRequests()`, `reply(id, json, error)`, `isOpen()` and `close()`. The child can check visibility and close. Both surfaces stay hidden with activation prohibited.

Use `--switch-engine child` after opening the window to start a second VM from the same archive. It receives the flag and state in `host.params` and can call the configured channel. Each switch drains queued replies and events. Virtual time advances only in the selected VM. For mymd use `--switch-engine main --advance-ms 55 --await-native 5000 --switch-engine child --await-native 5000` to run its request handler and observe the result. Closing retains the child VM until the test ends. Optional numeric `width` and `height` default to 820 and 640. See [the paired settings test](scripts/native_apps.py).

For a self-driving test, combine `--app-window` with `--await-child-close 5000`. This enables offscreen mode, starts both engine threads with real timers and waits up to five seconds for the child to open and close. The main thread drains mount batches without running the application event loop. Network and audio remain isolated. See the [threaded window fixture](tests/native/window/App.tsx). With `--watch` this runner also supports [live source updates](tests/native/window/Reload.tsx) while both engines process events.

Use `--host-params '{"title":"launch"}'` to pass a JSON object to `host.params`. Each VM receives its own object. The headless step `--host-event 'open {"name":"日記"}'` delivers data to `host.on("open", listener)`. An event sent before registration waits in a queue of up to 256 events. Listeners stop on unsubscribe or owner cleanup. See the [host fixture](tests/compat/Host/App.tsx).

In headless tests, `--host-handlers '{"settings":{"ok":true,"value":null}}'` supplies fixed JSON replies by name, matching the constant form of nsh/test handlers. The manifest still controls access. Use `--expect-host-calls '[{"name":"settings","data":{"key":"theme"}}]'` and `--expect-host-posts '[]'` to check the full ordered histories independently. A permitted call with no matching handler records the call and rejects with `ERR_NSH_HOST_ERROR`. Use `--expect-id` and `--expect-no-id` to check whether a test ID is mounted and visible to the test runner.

Embedders can set `QuickJsRuntime.channel.handler` before evaluation and use `deliverHost` on the engine thread. A project requests outbound names through `capabilities.host` in `nsh.json` (boolean, exact names or trailing wildcards). The handler remains responsible for authorizing its operations. Without a handler, `host.available()` is false, authorized posts are dropped and calls reject with `ERR_FEATURE_UNAVAILABLE_ON_PLATFORM`. A synchronous handler returns JSON and `host.call` exposes it as a promise.

For deferred replies set `channel.async_handler` before evaluation. Its `send` callback receives a borrowed request on the engine thread. Copy any data needed later. Calls have an ID and posts have none. Return null to accept or a message to reject. A worker can use a captured `Engine.hostPort()` to send `.resolve` with JSON, `.reject` with a message or `.event` with a name and JSON. The port copies the bytes and queues delivery to the originating engine generation. Stop producers before destroying the engine driver. The VM ignores late and duplicate replies and invokes the optional cancellation hook on timeout or teardown. Each VM admits 1024 pending calls with a default 30 second timeout. Set `timeout: 0` for no deadline.

## macOS paths

The built-in `path` module implements POSIX path manipulation. `os.platform()` and `os.arch()` use NSH names such as `macos` and `aarch64`. The `process` module currently exposes metadata including `dataDir` and `cacheDir`. The compiler embeds only imported modules in archives. Directory values are supplied by the running host.

Interactive sessions default to per-entry data and cache directories. Headless runs have no data or home directory by default. Use absolute paths with `--data-dir` and `--home-dir` for isolated tests. The former also locates Storage unless `--storage-dir` overrides it. `os.homedir()` requires `capabilities.homeDir` in nsh.json. Returning a path confers no file access.

## Bytes, crypto and streams

The [byte conversion probe](tests/compat/Buffer.tsx) covers the global and imported `Buffer`, UTF-8, hex, Base64, Base64URL, shared ArrayBuffer slices and copied typed arrays. `TextEncoder.encodeInto` writes whole UTF-8 scalars to a caller-provided array. `TextDecoder` supports UTF-8, UTF-16LE, UTF-16BE and Windows-1252, including chunk boundaries and fatal errors. Global `btoa` and `atob` also come from `buffer`. They convert binary strings and throw `InvalidCharacterError` on malformed input. The VM loads the codecs on first use and uses QuickJS's native Base64 and hex operations.

The `crypto` module exposes [incremental hashes and HMAC](tests/compat/Hash.tsx) for MD5, SHA-1, SHA-256, SHA-384 and SHA-512, plus CRC32 and CRC32C. Each hash owns fixed-size Zig state charged to the QuickJS memory limit. Updates consume typed-array views directly. [Random data](tests/compat/RandomBytes.tsx) includes UUIDs, bytes, integer ranges and view fills. The [Web Crypto subset](tests/compat/WebCrypto.tsx) supports SHA digests and HMAC generation, raw key import and export, signing and verification.

[Streams](tests/compat/Streams.tsx) support pull-based reading, byte readers with caller-provided buffers, async iteration, branching with `tee()`, backpressure, cancellation, piping, transforms and incremental text codecs. A default readable stream can prefetch one chunk. Use `{highWaterMark: 0}` as the second constructor argument when the producer should wait for a read.

## Asynchronous files

Import `fs` from `fs/promises`. The runtime supports UTF-8 and binary reads, writes, directory creation and listing, metadata, existence checks, rename, readlink and removal. See [Files](tests/compat/Files/App.tsx). An engine starts one serial worker on demand. File promises settle on the engine thread, and `--await-native` also waits for them. Engine shutdown cancels queued work and joins any active operation.

Declare `capabilities.fs.read` and `capabilities.fs.write` separately in `nsh.json`. Each takes a list of roots such as `"${dataDir}/notes"`. The host supplies the data and cache roots. Pass `--plugin-dir` or `--home-dir` with an absolute directory to enable corresponding file roots. Only paths inside both a declared root and a supplied root are permitted. The worker walks directories with descriptors. This version rejects traversal through symbolic links, including links inside the root, and rejects writes through hard links. `lstat`, `readlink` and `unlink` can address a link itself.

The limits follow NSH at 8 MiB per write, 64 MiB per read and in flight, 1,024 outstanding calls and 10,000 names per directory. The JS heap limit may constrain large results further. Failures reject with a code and path. Run the headless [compatibility suite](scripts/compat.sh) for permission, binary, link and shutdown tests.

## Environment spacing on macOS

Padding and margin accept `env(safe-area-inset-top)` and the other three edges, `env(keyboard-inset-height)`, and addition with a length such as `calc(env(safe-area-inset-top) + 20px)`. These desktop insets are zero, matching NSH on macOS. An unknown variable can specify a fallback such as `env(custom-inset, 1rem)`. Utility classes accept forms like `pt-[calc(env(safe-area-inset-top)+8px)]`. Invalid numeric values and non-finite dimensions are ignored.

## Platform and accessibility

Import `platform` from `nsh` or `nsh/device`. On macOS, `platform.select(spec)` tries `macos`, `desktop`, `native`, then `default`. Only `undefined` continues the search. The platform version is a major.minor string.

`reduceMotion()` and `screenReaderEnabled()` from `nsh` or `nsh/accessibility` track separate signals. Interactive windows observe macOS accessibility settings. Reduced motion disables frame and visual transitions. Utility classes support `motion-safe:`, `motion-reduce:` and `dark:`. Dark variants override base utilities in either order and combine with state prefixes such as `dark:hover:bg-blue-600`. Headless and offscreen tests start with both flags off. Use `--system-scheme dark` or `--system-scheme light` and `--system-locale ja_JP` to simulate macOS preference changes. An explicit appearance or locale wins until reset. [Environment tests](tests/compat/Environment.tsx) simulate changes with `--reduce-motion on` and `--screen-reader on` without changing system preferences.

## Asynchronous resources

Import `resource` from `nsh`. A resource tracks its source and keeps the last successful value during refresh and after an error.

```tsx
import { resource, signal } from "nsh";

const path = signal<string | null>(null);
const article = resource(path, async (url, {signal}) => {
  const response = await fetch(url, {signal});
  if (!response.ok) throw Error(String(response.status));
  return response.text();
});
```

Set `path` to start a load. Read `article()`, `article.state()`, `article.loading()` and `article.error()` inside reactive bindings. `article.refetch()` repeats the load. `article.mutate(value)` publishes a local value without cancelling the current request. A source of `false`, `null` or `undefined` skips loading. Changing the source or disposing its owner aborts an outstanding request and ignores its late result. Forward the signal to cancellable APIs. For native work that cannot stop, release abandoned handles in the producer before returning.

## HTTP and streaming on macOS

Use `fetch` with `AbortController`, `Headers`, `Request` and `Response`. Read a streamed response with `response.body.getReader()` and pass `{stream:true}` to `TextDecoder.decode` across chunk boundaries. Use `FormData` with a File or Blob for multipart uploads. Requests use an ephemeral URLSession. A slow response consumer pauses the task at 1 MiB of unread data and resumes it below 512 KiB. When a response is cloned, the faster reader can continue and the slower branch can accumulate data.

For an incremental upload, pass a `ReadableStream<Uint8Array>` as the request body and set `duplex: "half"`. A 64 KiB pipe connects to URLSession. The upload pump reads the next chunk after the writer accepts the previous one. The stream can also prefetch according to its high water mark. Keep individual chunks small and produce them in `pull` to bound memory. Aborting the request cancels the producer. A streamed body cannot be replayed on a 307 or 308 redirect. Ordinary byte and multipart bodies are still buffered.

An interactive app without a capabilities section inherits NSH's unrestricted HTTP access. Declaring capabilities requires an explicit network grant. A host entry grants all HTTP and HTTPS requests to that host. A scoped rule can restrict method, scheme, port, exact paths and path prefixes. Each redirect is checked again. For example, to allow only the local model gateway endpoints used by a chat app, use this in `nsh.json`.

```json
{"capabilities":{"network":{"http":[
  {"host":"127.0.0.1","port":18080,"scheme":"http","methods":"GET","paths":["/health","/v1/models/capabilities"]},
  {"host":"127.0.0.1","port":18080,"scheme":"http","methods":"POST","paths":["/v1/chat/completions"]}
]}}}
```

A refused fetch rejects with a TypeError carrying `code` equal to `ERR_ACCESS_DENIED`, `permission` equal to `network` and the URL in `resource`. Run `python3 scripts/http_checks.py` to check grants, redirect handling, cancellation, cloning and byte delivery across UTF-8 boundaries.

## WebSockets on macOS

Use the global `WebSocket` for events. Binary messages arrive as a `Blob` by default. Set `binaryType = "arraybuffer"` before reading PCM frames. Use `connect` from `websocket` for explicit reads or handshake headers.

```ts
import {connect} from "websocket";
const socket = await connect("ws://127.0.0.1:18080/feed");
try {
  await socket.write("subscribe");
  const message = await socket.read();
  if (message !== null) console.log(message);
  await socket.close();
} finally {
  socket.dispose();
}
```

Grant the handshake path with a GET rule for the corresponding HTTP or HTTPS endpoint. The two APIs share 32 connections per VM. Each socket accepts messages up to 8 MiB and queues up to 8 MiB for sending. Only one `read()` can be outstanding. It returns a string or Uint8Array, resolves to null after clean closure and rejects on connection failure. Run `python3 scripts/ws_checks.py` for offline and loopback tests.

## Desktop file actions

Import `openPath`, `revealPath` and `moveToTrash` from `nsh/desktop`. Each accepts an absolute path. Opening uses the default application and may run programs. Revealing selects the item in Finder. Both require `fs.read` for the supplied and resolved paths. Trash requires `fs.write`, preserves the final symlink as the item to move and rejects grant roots. It returns the new path when available or `null`. Headless and offscreen runs validate paths and permissions, then reject eligible actions with `ERR_FEATURE_UNAVAILABLE_ON_PLATFORM` without calling Finder or modifying files.

## Picking files and images

Import `Picker` from `nsh` or `nsh/picker`. An app with a capabilities section must grant `"picker": true`. In interactive macOS sessions the panel returns only the selected files. Cancellation gives an empty array. Reading files and preparing images run on a serial worker. The VM receives the name and contents without a path grant.

- `pickSavePath({fileName: "note.md", filters: [{name: "Markdown", extensions: ["md"]}]})` from `nsh/desktop` returns an absolute path or `null` on cancellation. It requires the picker permission, creates no file and grants no write access. In headless tests the first `--pick-file` supplies the destination, which can be nonexistent.
- `Picker.pickFiles({multiple: true, limit: 6, maxSize: 4194304})` returns up to six files. The maximum per pick is 100. Files above the smaller of `maxSize` and 512 MiB have `status: "tooLarge"` and `file: null`. Filter groups contribute their extensions to one list in the macOS dialog.
- `Picker.pickImages({maxDimension: 1280, quality: 0.88})` returns a file and the displayed pixel size for each image. ImageIO applies orientation when resizing. Scaled PNGs remain PNG. The default compatible format converts TIFF and HEIC to JPEG. Use `format: "current"` to keep the format when no resize or re-encoding is requested.
- `File` and `Blob` support `slice()`, `bytes()`, `arrayBuffer()` and `text()`. A picked file keeps its native contents until read. A slice shares that backing and copies only its requested bytes into a new buffer. Streams, object URLs and multipart upload support remain pending.

Headless and offscreen runs never show a panel. With no samples they simulate cancellation. Repeat `--pick-file <path>` to supply explicit local test files in order. This option enables test mode. See the [picker fixture](tests/compat/Picker/App.tsx) and the [Sakura attachment probe](tests/native/Attachments.ts).

## Clipboard and external links

Import `Clipboard` and `openUrl` from `nsh`, or use `nsh/clipboard` and `nsh/device`. Clipboard supports text, text with an HTML fragment, images, presence checks and local file URL reads. Image reads snapshot the pasteboard on the main thread and return a data URI with pixel dimensions. A serial worker converts TIFF to PNG and encodes the URI. The runtime limits concurrent image reads to four per VM and encoded image input to 48 MiB. The JS heap can impose a smaller limit. External links resolve to `{ opened: boolean }`. Interactive windows send commands with the next committed mount and route replies back to the requesting engine generation.

Following NSH, a standalone app without a capabilities section can access both services. Once an app declares capabilities, it must grant each service, for example `{"capabilities":{"clipboard":true,"openUrl":{"schemes":["https","mailto"]}}}`. A boolean grant of `true` permits all external schemes except the refused set. Malformed, relative, local file and script URLs are rejected. In all [test modes](tests/compat/DesktopServices/App.tsx) clipboard writes stay in a private in-memory item and opening a permitted URL reports `opened: false`. Use `--await-native 2500` to wait for the replies.

## Application storage

`Storage` from `nsh` offers `getItem`, `setItem`, `removeItem`, `keys` and `clear` as promises. Reads observe preceding writes immediately. Keys are sorted by UTF-8 byte order. The 5 MiB limit counts both keys and values. A rejected replacement keeps the previous value. The writer coalesces changes and replaces `storage.json` atomically. A resolved write means accepted in memory. Background disk errors are logged.

Interactive macOS sessions share the store across reloads and persist under `~/Library/Application Support/mini-nsh-zig/<entry-path-hash>/`. Test runs use isolated in-memory stores. Pass `--storage-dir <directory>` to explicitly share data between a source entry and its archive across launches. A malformed file rejects operations and is left intact. Engines sharing one storage instance can subscribe with `const stop = Storage.on("change", ({key, value}) => { ... })`. A removal sends a null value and a clear sends a null key and value. The writer receives no echo, unchanged writes are silent and new listeners receive no history. Call `stop()` to unsubscribe early. Disposing the owner also stops delivery. Cross-process access to the same file is unsupported.

## Native macOS extensions

Declare `"zig": "native.zig"` in `nsh.json` to build a native module with the embedded Zig SDK. The [extension guide](docs/CLI.md#zig-extensions) also covers `build.zig` projects, prebuilt libraries and bridges.

Build a trusted NSH 0.8 or 0.9 application crate exporting `__nsh_native_module` with Python 3.11+ and Cargo. This optional adapter lets existing Rust code run alongside the Zig compiler and engine. It writes a dylib and a matching ambient TypeScript declaration under `.cache/native/<package>/`. Use `--offline` with a populated Cargo cache.

```sh
plugin=$(python3 scripts/build_native.py ../mymd)
python3 scripts/native_apps.py "$plugin"
zig-out/bin/nz --native "$plugin" --compile ../mymd/App.tsx -o .cache/mymd.nshbc
```

Pass the same `--native <path>` when loading the archive or source. Repeat for distinct specifiers. Building or loading extensions executes native code with host privileges. Only use trusted crates. Archives contain no plugin path or executable library. The host keeps loaded images mapped for the life of the process. Each VM owns its own instances and shares module identity between static imports and `nativeModule(name)`.

The [integration test](scripts/native_apps.py) checks both probes against the generated native declarations with `skipLibCheck` disabled, runs the full mymd entry offscreen, edits a temporary notebook, and verifies restoration in a fresh process. See [macOS parity](docs/MACOS_PARITY.md) for the scope of these checks.

ABI v5 supports native module functions with a `&mut ModuleCx` parameter. The builder checks the actual registry and links NSH’s action dispatcher only when it finds those functions. A void op returns `undefined` and throws an argument error synchronously. An op with a result (including `Result<(), E>`) returns a promise. Zig expands calls in desktop command order, publishes the batch, then runs promise continuations. Main-thread closures run after AppKit applies the batch. A dropped batch releases its closures. The [probe](tests/native/callbacks/ModuleOps.ts) covers return types, panic recovery, clipboard permissions, ordering and two nonactivating engine threads. Supported commands include clipboard writes, keyboard dismissal and accessibility announcements. Work spawned in the dispatcher waits on NSH timers and main-thread results using the VM’s wake queue.

ABI v6 adds replies for native desktop requests. `ModuleCx.dialog` uses the same window-specific AppKit queue as `AlertDialog.show`. The [dialog fixture](tests/native/callbacks/Dialogs.tsx) checks original button indices, input validation, action sheets, cancellation and reopening a panel. Rebuild adapters for these additions. Calling `DialogCloser.close()` dismisses the matching current or queued request. ABI v7 synchronizes the surface’s appearance and locale with `ModuleCx`. A scheme change updates reactive bindings and AppKit controls in the main window and its panels. Passing no locale restores the system tag. Automatic system preference notifications and translation dictionaries are still pending.

To check the Sakura and LivLiv adapters together, supply a trusted, previously built Sakura Zig library. The build script uses the application's locked nsh-core version when available. The host loads ABI v1 through v7. Rebuild adapters with this checkout for v3 callbacks and v4 native file reads on macOS. The v4 bridge supplies the app’s `capabilities.fs.read` declarations and the host’s directory grants separately to NSH’s `System.readable_file`. Both must allow the file. Use an explicit `--home-dir` for models under `${homeDir}`. This adds no write grants. Load only trusted native code, which can also call the OS directly. Native modules can call a typed JS function directly, post it to a later turn or await its promise. A background task started by `CallCx::start` participates in `--await-native` through the first poll. Use `--await-text` to wait for a particular event after that. A returned `Stop` unsubscribes on explicit invocation or owner disposal.

The standalone callback probe exercises typed arguments, post order, promise settlement, error details and class cycles.

```sh
probe=$(python3 scripts/build_native.py tests/native/callbacks)
python3 scripts/native_callbacks.py "$probe"
```

```sh
bridge=$(python3 scripts/build_native.py ../sakura/ext/nsh-zig)
sakura=$(python3 scripts/build_native.py ../sakura/ext/sakura-native)
livliv=$(python3 scripts/build_native.py ../livliv-nsh/ext/livliv-nsh-native)
python3 scripts/extensions.py "$bridge" "$sakura" "$livliv" ../sakura/native-zig/zig-out/lib/libsakura_native.dylib
python3 scripts/conversations.py "$bridge" ../sakura/native-zig/zig-out/lib/libsakura_native.dylib --desktop "$sakura" "$livliv"
python3 scripts/sakura_http.py "$bridge" "$sakura" "$livliv" ../sakura/native-zig/zig-out/lib/libsakura_native.dylib
python3 scripts/sakura_ws.py "$sakura"
```

## Audio on macOS

Import `Sound` and `AudioPlayer` from `nsh`. Projects declaring capabilities must grant `"audio": true`. Both APIs accept packaged `asset:/` URLs, audio data URIs and local `file:` URLs. File URLs also require an `fs.read` grant. HTTP streaming remains pending.

Use `await Sound.load(bytes)` for a short effect supplied as a Uint8Array. Equal bytes share decoded PCM. A sound can last up to five seconds and contain up to 8 MiB of encoded data. Each runtime allows 64 distinct sounds, 16 MiB of decoded samples and 32 simultaneous voices. Call `play({volume:0.5, rate:1.2})` for each trigger and `stop()` to silence the sound.

Create `new AudioPlayer(url, {loop:true})` for longer recordings. Loading starts at `preload()` or `play()`. Local files pass through the file worker with a 64 MiB read limit and stay outside the JS heap. The macOS player holds the encoded recording in memory. Use `on("progress", fn)`, `seek(seconds)`, `pause()` and `dispose()`. The creating owner also disposes its audio on unmount. Each listener belongs to its subscribing owner, so a view can stop listening without disposing a shared player. Each event allows 64 registrations. Call the returned function to remove one registration. The duration is `NaN` until the recording loads.

[Audio tests](tests/compat/Audio/App.tsx) use `--test-audio`, which implies headless mode. It decodes audio and measures duration without opening an output device. Use `--await-native 3000` to settle file reads and decoding, then `--advance-ms 250` to advance playback. Ordinary headless and offscreen tests report audio unavailable.

## Native animation and Canvas on macOS

Use `AnimatedValue` or `createAnimatedValue` for a scalar, then pass it or a derived expression directly to a style, drawing command or numeric shader uniform. The Zig timeline advances timing, spring, decay and keyframe drivers. Sequence, delay, parallel, stagger and loop groups share that clock. A group interrupted with `stopTogether: false` waits for its remaining branches before reporting `finished: false`. The [parallel example](tests/compat/Parallel.tsx) exercises replacement and cancellation.

```tsx
import { AnimatedValue, Canvas, Easing, mount } from "nsh";

mount(() => {
  const x = new AnimatedValue(0);
  void x.timing(100, {duration: 400, easing: Easing.linear});
  return <Canvas style={{width: 120, height: 20}} draw={cx => {
    cx.fillStyle = "#d94b76";
    cx.fillRect(x, 0, 20, 20);
  }}/>;
});
```

On macOS a display link updates layer opacity and ordered transforms without invoking JS or recomputing flex layout for each frame. `createMotion` combines channels and `motions` supplies 38 presets. Use `LayoutAnimation.configureNext` for the next layout commit or `ref.animateLayout()` to target one view. Interrupted updates start from the current displayed frame. Layout queries see the committed destination. [Layout tests](tests/compat/LayoutAnimation.tsx) check insertion, deletion, interruption, reduced motion and callbacks. Numeric interpolation and angle outputs are supported. Animated colors, general string interpolation, frame rate preferences and full diffClamp snapping remain open.

`Canvas.draw` runs after size measurement and again on size changes or changes to signals read by the drawing. QuickJS records a native command list. Quartz replays the drawing with the latest numeric animation arguments. Static canvases leave the timeline once installed. The [drawing tests](tests/compat/Canvas.tsx) cover paths, rectangles, clipping, transforms, paints, alpha and gradients. [Ellipses](tests/compat/CanvasEllipse.tsx) share geometry with `Path2D` hit testing. Text lines, gradients and fixed bitmap crops are prepared when a drawing is installed.

[`drawImage`](tests/compat/CanvasImage.tsx) accepts bundled raster assets, inline base64 image URLs and images resident in the image cache. For a permitted remote bitmap that fits the cache, call `await Image.prefetch(url)` before drawing. An evicted image must be prefetched again. Drawing itself performs no network or file I/O. Source rectangles use image pixels. Default destination dimensions account for asset density. `OffscreenCanvas.convertToBlob()` exports a PNG from a snapshot of the drawing.

## AppKit components

Import `nativeComponent` from `nsh` to host a native macOS control. Each instance has a separate NSView, with its frame, decoration and accessibility supplied by the host. An unregistered name leaves an empty view.

```tsx
const Badge = nativeComponent<{ title?: string }, { inspect: string }>(
  "app.badge", { props: ["title"], events: ["inspect"] }
);
const badge = signal<NativeComponentRef | null>(null);
mount(() => <Badge title="桜" ref={badge} onInspect={text => console.log(text)} />);
// From a subsequent event handler
badge()?.command("inspect", {key: "sample"});
```

Build an NSView subclass using [component.h](src/platform/apple/component.h) and export a `mini_nsh_components_v1` dictionary from the dylib. Supply it with `--native` on the CLI or to `scripts/package_macos.py`. The same library can also export a JS module. Each surface snapshots the registered classes at creation. The last registration wins and the framework reserves `nsh/` names.

On the main thread the control receives changed props, including `nil` for removal and `NSNull` for explicit null. Animated numbers use a packed float sample and an optional direct setter. Commands receive the JSON argument or `NSNull`. From any thread, the component context can emit an event or set its preferred size in points. Explicit style dimensions override the corresponding preferred dimensions. For a complete example, run `python3 scripts/components.py` with the [Badge control](tests/native/components/Badge.m) and [TSX fixture](tests/native/components/App.tsx).

## GPU rendering on macOS

The optional GPU provider ships inside the native adapter. Its single `mini_nsh_gpu_v4` entry handles presentation, renderer events and worker wakeups. Rebuild the adapter with `scripts/build_native.py` when this private interface changes. The build script enables it for crates with a direct `nsh-gpu` dependency. Use `--gpu` to include it in another compatible adapter or `--no-gpu` to omit it. The Zig compiler and engine need no Rust shader dependency. The adapter uses the compatible NSH renderer from `nsh-engine` with its JS features disabled. Its registry, model handles and wgpu objects stay inside the same dylib.

`gpuView<P, E>(name, {props, events})` produces a component for a registered renderer. Named props go to the renderer as JSON, with unchanged props skipped. The optional `events` list maps renderer messages to typed callbacks. For example, a renderer calling `frame.emit("cycle", json!({ "count": cycles }))` can update a signal like this.

```tsx
const Pulse = gpuView<{ period: number }, { cycle: { count: number } }>(
  "rust-exports.pulse", { props: ["period"], events: ["cycle"] }
);
const cycles = signal(0);
mount(() => <Pulse period={2} style={{width: 120, height: 80}}
  onCycle={event => cycles.set(event.count)} />);
```

The engine batches callbacks in emission order and ignores messages for detached nodes and previous VM generations. Numeric renderer props also accept an `AnimatedNode`. For example, pass `period={Animated.add(progress, 1)}` to vary the period. Zig samples the expression on its native timeline and sends packed floats to the adapter. Only changed values reach the renderer's `set_animated_number` method. Returning to plain numbers or removing a prop releases the binding.

Rebuild older adapters to use renderer events and animated props. Static props still use the original JSON format.

`Shader` draws a WGSL fill with a `shade(uv: vec2f) -> vec4f` function, numeric, color or array uniforms, and optional `paused`. Source changes compile on a worker. `onReady()` fires once when the current source delivers its first frame. The engine ignores late notifications after source changes or reloads. Uniform updates leave the source intact. Check `shadersAvailable()` for a linked provider and a system Metal device. With no provider or matching renderer, the view still hosts its children. Top-level numeric uniforms accept animated expressions. The adapter maps names to NSH shader slots once and receives packed float samples on changes. Rebuild existing GPU adapters for this operation. Shader effects that sample content and animated colors remain pending.

AppKit drives visible layers with the display link, uses shared IOSurface frames where available and keeps the device warm across mode switches. Snapshot tests use RGBA readback. To run the [GPU probe](scripts/gpu.py), use a Mac with Metal, Clang and Python with Pillow. These commands run with no active window.

```sh
livliv=$(python3 scripts/build_native.py ../livliv-nsh/ext/livliv-nsh-native)
python3 scripts/gpu.py "$livliv" --studio ../livliv-nsh --output .cache/studio
python3 scripts/graphics.py --sakura ../sakura --gpu "$livliv"
probe=$(python3 scripts/build_native.py tests/native/gpu-events)
python3 scripts/gpu_events.py "$probe"
```

The probe checks both frame paths, paused updates, handle release, resizing, layer order, uniform updates and the actual Studio application. Omit `--studio` for just the adapter and isolated component tests. No camera or microphone is needed.

## Multiline editing on macOS

Use `Editor` from `nsh/base` with `defaultValue` or a controlled `value` and `onChange`. [Editor.tsx](tests/compat/Editor.tsx) shows range edits, undo, selection and read-only changes. Positions use zero-based lines and UTF-16 columns. Native edits send changed ranges to the JS mirror. The public change callback receives the full current value.

[EditorSyntax.tsx](tests/compat/EditorSyntax.tsx) sets `language` to a grammar name, extension or file name. Use `highlighting={false}` for plain text or a hidden measurement editor. A decoration can supply a `token` such as `"title"` or `"keyword"` independently of the built-in parser. Explicit colors take precedence.

[EditorCompletion.tsx](tests/compat/EditorCompletion.tsx) shows how to answer a request with `presentCompletions(id, items, incomplete)`. Set `incomplete` when the provider needs another query as the user types. Tab accepts an inline suggestion. [EditorAnnotations.tsx](tests/compat/EditorAnnotations.tsx) uses decorations and diagnostics. Replacing labels keep the original text for selection, search, undo and copying. Moving the caret into a label reveals its source.

[EditorLayout.tsx](tests/compat/EditorLayout.tsx) uses a visible editor and a one-point hidden probe. The native backend answers `scrollOffset()`, `caretBounds()`, `visibleRange()` and `rangeBounds()` after applying queued layout and scroll changes. Use `minRows` and `maxRows` to grow with the text. [EditorSearch](tests/compat/EditorSearch/App.tsx) covers whole words, regular expressions, capture replacements and clipboard commands. Searches currently collect at most 10,000 hits per document.

## Markdown on macOS

Fenced code and `codeBlock` records with a language use the same macOS syntax highlighter as Editor. The [code block example](tests/compat/CodeSyntax.tsx) exercises incremental updates. Supplying matching styled inline content overrides the built-in grammar. Omit the language to show plain code.

Use `TextView` from `nsh/base` with `markdown`, `html` or a `document`. Both `TextView.parse(source)` and `TextView.parseHtml(source)` return the public block and inline model. `TextView.plainText(document)` extracts searchable text. For a long article, parse once and pass the blocks to a variable-height `List` so only visible rows and overscan need native layout.

```tsx
import { List, mount } from "nsh";
import { TextView } from "nsh/base";

const article = TextView.parse("# Notes\n\nA **formatted** paragraph.");
mount(() => <List each={article.blocks} estimatedItemSize={40} style={{height:360}}>
  {block => <TextView document={{blocks:[block()]}} selectable links="report"
    onLinkPress={event => console.log(event.url)} />}
</List>);
```

Each selectable block uses a read-only AppKit text view. To render an entire document through a list, append the children of each `document.footnotes` entry to its rows. Standalone images accept packaged `asset:/` URLs and base64 image data. Other images show their alt text. Resolve vault images in application code before supplying the document.

Use `options={{streaming:true}}` for growing Markdown. The renderer retains settled blocks across appends, checks for dependencies such as later link definitions, and falls back to a full read on incompatible edits. The `markdown_bytes` trace counter includes all parser calls per commit, including fallbacks. See [macOS compatibility](docs/MACOS_PARITY.md) for coverage and limitations.

## Virtualized lists

Use `each={rows}` or `of={rows}` with an array or an indexed object exposing `length` and `at(index)`. The render callback receives item and index accessors. Read them inside reactive bindings so recycled cells follow their new contents. Supply `itemHeight` for fixed rows. Otherwise `estimatedItemSize` defaults to 48 points and Core updates offsets with measured heights. `overscan` counts rows on each side of the viewport.

`initialScrollAtEnd` takes precedence over `initialScrollIndex`. Short content stays at the top. After layout, `await list.measureScrollPosition()` returns the first row's zero-based index and the offset into that row, or `null` for an empty list. See [the position fixture](tests/compat/ListPosition.tsx) and [performance measurements](docs/LIST_PERFORMANCE.md).

Use `contentClass` and `contentStyle` to style the scrolling area. A Scroll creates an inner view only when those props are present. Use `grow justify-center` to center short content. A vertical List applies horizontal padding to cell measurement and includes top and bottom padding and row gaps in scroll positions. Changing the gap keeps measured row heights. Explicit inline padding edges and row gaps override class values, including zero.

Both `ScrollRef` and `ListRef` accept `scrollTo({y})`. Lists also support `scrollToOffset({offset})`, `scrollToEnd()` and `scrollToIndex({index, viewPosition, viewOffset})`. Use `viewPosition: 0.5` to center a row. Restore a measured reading position with `viewOffset: -position.offset`. Pass `animated: true` for a smooth scroll. `onScroll` receives `{offset, size, contentSize, zoomScale}`. A handler declaring two parameters retains the older numeric offset and viewport-height signature.

On macOS, set `minimumZoomScale={1} maximumZoomScale={4}` on a [Scroll](tests/compat/Zoom.tsx) to zoom with a pinch or Control + wheel. `zoomScale` applies when its value changes. `ref.zoomTo({scale: 2, x: 120, y: 80, animated: true})` centers the given point in unscaled content coordinates. Omit both coordinates to preserve the current center. The scroll offset and reported content size use scaled points. Child layout sizes remain unchanged.

[Viewability](tests/compat/ListVisibility.tsx) reports `viewableItems` and `changed` only when the visible range changes. Overscan rows are excluded. Set `itemVisibleThreshold` or `viewAreaCoverageThreshold` as a fraction and `minimumViewTime` in milliseconds in `viewabilityConfig`.

Use `header`, `footer`, `empty` and `separator` with JSX or a zero-argument factory. The header and footer scroll with the rows. The empty branch mounts only when the source has no items. A separator belongs between rows and contributes to scroll height. Use a uniform separator with `itemHeight`. See [ListSlots](tests/compat/ListSlots.tsx).

`onLoadMoreAtStart` and `onLoadMore` run after layout. Their thresholds (`loadMoreAtStartThreshold` and `loadMoreThreshold`) use viewport heights and default to one. The start callback waits for user scrolling. When prepending, supply stable `keyExtractor` keys for recreated objects. Indexed sources can report a pure prepend as `spliceFrom(previous) => [0, 0, addedCount]`. See [ListAnchor](tests/compat/ListAnchor.tsx).

## Main window on macOS

`displays()` from `nsh/desktop` returns a reactive snapshot with stable display IDs, full and visible bounds, scale, refresh rate and cutouts. The primary display starts at the upper left and coordinates increase downwards in points. Interactive windows observe display changes. Offscreen tests read the initial real screens and headless runs start with an empty array. Use `--display 1440x900` or `--display none` to change the simulated screens independently of `--resize`.

Use `Window` from `nsh/desktop` around the root view or pass a component function as its child. The [window fixture](tests/compat/DesktopWindow.tsx) sets the initial size, minimum size, hidden title bar and launch activation. A plain root uses the implicit window. Read `windowSize()` from `nsh` for reactive content dimensions and `titleBar()` for the space to reserve. `currentWindow().set({ title })` updates AppKit. A window with `restoreBounds` saves its frame under the project path and window ID. Call `currentWindow()` while rendering and retain the ref for later callbacks. It throws outside a render. Use `Window.get(id)` for lookup at any time.

`Window.open(render, options)` mounts a secondary AppKit panel in the same VM. It shares signals and modules with the main window. It owns a separate layout root, viewport and reactive branch. Reopening an existing id returns the same handle. Closing a parent closes its children. A closed handle returns null from `state()` and its commands have no effect. Window state becomes available after the native host reports its first frame. Pure headless tests have no native state.

```tsx
const panel = Window.open(() => <Text>{message()}</Text>, {
  id: "preview", kind: "popup", defaultSize: {width: 420, height: 240},
  closeOnEscape: true, closeOnBlur: true
});
panel.on("close", () => previewOpen.set(false));
```

Popups default to a borderless floating window. Escape or moving focus outside the popup and its child windows dismisses it. Panels float without activating by default.

Closing the implicit main window quits the app if no other window remains at the end of that commit. Closing a declared `<Window>` or closing the last secondary window in a later commit follows the macOS default and keeps the process alive. Set `"application": {"quitMode": "explicit"}` in `nsh.json` to keep either kind running until a quit request. The other modes are `platform` and `lastWindowClosed`. A permitted `Application.setQuitMode()` overrides the launch mode. The runtime decides whether the last window closed after applying all window changes in the same commit.

When `capabilities` is present, add `"application": true` inside it to control the main window, application menu, tray, global shortcuts or quit policy from script. The host can still set the launch mode. Context menus and secondary windows have separate rules.

With a capabilities section, grant additional windows with `"windows": true` or an object. Use `kinds`, `levels` and `max` to limit them. The count includes the main window. Overlay windows and click-through pointer modes require `"overlay": true` inside the grant. The screen saver level requires explicit permission in `levels`.

Use `--resize 900x600` to change the logical viewport in a headless test and `--expect-window-title "Editor"` to assert the requested title. Offscreen runs also check the actual NSPanel title. An explicit `--viewport` overrides the scene's default size. Test surfaces stay hidden even if the scene requests activation.

## macOS application checks

For the [mymd data safety checks](docs/MACOS_PARITY.md#mymd-data-safety), use the native adapter built from the same checkout. Each test owns a temporary vault and storage directory. The checks run the application directly, including saves before closing, quitting and switching notes.

```sh
mise exec -- zig build -Doptimize=ReleaseFast
plugin=$(python3 scripts/build_native.py ../mymd)
python3 scripts/mymd_safety.py "$plugin" --json .cache/mymd-safety.json
```

Use `--project sakura`, `--project livliv-nsh` or `--project mymd` to select a single project. By default the runner exercises each project's isolated workflows and, when running all three, a shared resource fixture. Add `--no-workflows` to run just the selected static checks. `--types` takes the same four trusted paths as `scripts/app_types.py` and supplies the default entry adapters. Each project and check has a separate verdict. The command finishes the matrix before exiting nonzero on failure.

```sh
python3 scripts/macos_apps.py --syntax --entries --imports \
  --types "$plugin" "$bridge" "$sakura" "$livliv" \
  --dependency-root ../livliv-nsh/ext/livliv-nsh-native --json .cache/macos-apps.json
```

[The application probes](scripts/macos_apps.py) use sibling checkouts of `sakura`, `livliv-nsh` and `mymd`. Run `python3 scripts/macos_apps.py` with Pillow installed. The probes stage copies in a temporary directory, replay a debounced search with virtual time, compare bundled assets to disk, remove the copies and test the archive alone. Offscreen checks read the rendered logo and tint change from the screenshot. Pass `--no-workflows --syntax` to lower each entry and each non-test TS/TSX module under `src` independently and parse the output with Node. This check runs no application code and needs no native extensions. Pass `--entries` to additionally require successful compilation of all three real entry points. Supply the four trusted adapters and the sibling dependency as described in [macOS parity](docs/MACOS_PARITY.md). Use `--imports` for a separate check of missing runtime exports.

`Image` accepts imported images, project asset URLs, base64 image data URLs, UTF-8 SVG data URLs (including percent encoding), file paths and SF Symbols. Imported images have intrinsic dimensions and preserve aspect ratio when given only a point width or height. AppKit selects an available scale and uses the source alpha as a mask for `tintColor`. `objectFit` accepts `contain`, `cover` and `fill`. On macOS, [load callbacks](tests/compat/ImageLoad.tsx) report the source's pixel dimensions through `onLoad` or a failure through `onError`, between `onLoadStart` and `onLoadEnd`. Remote image URLs report `ERR_ACCESS_DENIED`.

## macOS application services

`Application.launchAtLogin()` queries a packaged app's Login Items status on macOS 13 or newer. Call `Application.setLaunchAtLogin(enabled)` only when the user changes the preference. Manifests with a capabilities section need `"application": true` to change it. Without permission, reads report false and changes reject with `ERR_ACCESS_DENIED`. Headless, offscreen and development runs never access Login Items. With permission they report false and reject changes with `ERR_FEATURE_UNAVAILABLE_ON_PLATFORM`.

The following APIs are in `nsh/desktop`. [Application](tests/compat/Application.tsx) delivers `reopen`, `openFiles`, `lastWindowClosed`, `quitRequest` and `quit`. `Application.on` returns an unsubscribe function. Use `setQuitMode("explicit")` to keep an app running when its window closes and `Application.quit()` to finish. An explicit `"platform"` mode also keeps the app running on macOS. Use a retained `WindowRef` to show, hide, center, focus or close the corresponding window.

[Menu.setApplicationMenu](tests/compat/DesktopMenu.tsx) accepts a tree of items. Use `submenu`, `checked`, `disabled`, `shortcut` and `onSelect`. Standard roles such as `copy` use the AppKit responder chain. Pass `null` to restore the original menu. [Menu.popup](tests/compat/DesktopPopup.tsx) returns a promise that resolves on dismissal or selection. Attach it to a row as follows.

```tsx
<View onContextMenu={e => Menu.popup([{label: "Open", onSelect: openNote}], e.pagePosition)}>
  <Text>Notes</Text>
</View>
```

[Tray.set](tests/compat/Tray/App.tsx) supports a project image or image data URI, an attributed title, tooltip, primary click handler and menu. Use `Tray.set(null)` to remove it. [GlobalShortcut.register](tests/compat/GlobalShortcut.tsx) resolves to a boolean. Check it before presenting the shortcut as active. Use `unregister` or `unregisterAll` to give back shortcuts. The desktop session releases these resources on reload and shutdown.

## Behavioral controls

[Command](tests/compat/Command.tsx) and [Select](tests/compat/Select.tsx) from `nsh/base` share grouping, filtering and keyboard navigation. The option list switches to recycled rows above 48 results. Command indexes labels and keywords and can highlight a distant match by ID. Select supports controlled values, filtering, clearing and a popup aligned to the trigger.

[ResizablePanelGroup](tests/compat/Resizable.tsx) accepts `axis="horizontal"` or `"vertical"`. Set `size`, `minSize`, `maxSize`, `visible` and `fixed` on its `ResizablePanel` children. Sizes are in points. Dragging computes from the original sizes in a reusable buffer. A changed size is reported at the end of the gesture through panel `onResize({size})` and group `onResize({sizes})`. Give handles a `handleAccessibilityLabel` for native adjustments.

[Dialog](tests/compat/Dialog.tsx) from `nsh/base` opens by default. Set `open` and update it from `onOpenChange({open, reason})`. The popup accepts `style` and `class`. Add `backdropStyle` or `backdropClass` for a pressable backdrop. Escape and backdrop presses call `onCancel` even when `closeOnEscape` or `closeOnBackdropPress` prevents dismissal. After dismissal, toggle `open` from false to true to show it again. The native layer uses the viewport even inside a scrolled parent.

[Sheet](tests/compat/Sheet.tsx) opens from the bottom by default. Set `side` to `left`, `right`, `top` or `bottom`. Pass `footer` for fixed actions and `closeOnSwipe` for bottom swipe dismissal. During exit the content stays mounted, so reopening can reverse the motion. Dialogs and sheets limit Tab traversal to the top modal. Set `autoFocus={false}` to skip initial focus.

[Popover](tests/compat/Popover.tsx) positions content against a `trigger` or an explicit `anchor` ref. Use `placement`, `align`, `offset` and `margin` to adjust it. Zig computes the available space, flips sides when needed and follows the anchor during scrolling. [Transition tests](tests/compat/PopupMotion.tsx) demonstrate `popupStartingStyle` and `popupEndingStyle`.

[Menu](tests/compat/Menu.tsx) uses the same positioning. Add `MenuItem` with `onSelect`, `checked` or `disabled`, and group actions with `MenuSeparator`. Set `closeOnSelect={false}` to keep it open. The arrow keys, Home and End move between available items. [Long menus](tests/compat/MenuScroll.tsx) scroll each level independently. Page Up and Page Down use the visible rows and stop at the ends. Typing a prefix reveals the match. Press Enter or Space to select. These components are in `nsh/base`. Use `nsh/desktop` for the macOS menu bar and native context menus.

[Tooltip](tests/compat/Tooltip.tsx) accepts a plain element or a configured hint through the trigger’s `tooltip` prop, for example `<Button tooltip={<Tooltip delay={250}>Save changes</Tooltip>}>Save</Button>`. On macOS the pointer waits 500 ms by default. Hovering another trigger within 300 ms of leaving a shown hint skips the wait. Pressing a trigger or its descendants cancels the hint and resets the grace period. Use `delay={Infinity}` and `open` to control display manually.

[AlertDialog.show](tests/compat/Alerts/App.tsx) queues a native confirmation or text prompt on the current window. Await `{action, value}`. Buttons use an `id`, a `label` and an optional `role` of `default`, `cancel` or `destructive`. Give Escape a cancel button. Return selects the last regular action in a row and has no default in a stack. An unanswered windowless request remains pending until teardown. Use `--await-alert '5000 File changed on disk'` before `--answer-alert` for prompts triggered by background work. It advances virtual timers while processing native completions and leaves the prompt open. Use `--await-alert 'id:side 5000 Title'` to check a specific window.

For popup layout, use `m-auto max-w-full` or `margin: "auto"` with an explicit width. [Size limits](tests/compat/SizeLimits.tsx) accept points, percentages and auto. [Margins](tests/compat/Margins.tsx) resolve per edge. Styles, theme tokens, bracketed color classes and Canvas share a Zig parser for short and long hex, RGB, HSL, alpha and a subset of named colors.

[Slider](tests/compat/Slider.tsx) from `nsh/base` takes a number or a pair of numbers. Use `value` for app-owned state or `defaultValue` for internal state. The range defaults to 0–100 and `step` to 1. A zero step permits continuous dragging. Horizontal and vertical controls support linear and logarithmic scales. Style the track, indicator, range and thumbs with the corresponding class and style props. AppKit paints a drag using the same Zig calculation as the engine before JS handles `onChange`. A completed drag reports `onChangeEnd`. Custom thumb renderers, RTL layout and dragging style variants still need work.

`--slide "gain track 0.25 move 0.75 release"` drives a slider by test ID, with positions measured from its minimum. Use `start` or `end` instead of `track` to grab a thumb at a particular offset. `--focus-id gain --key right` steps the end thumb. `--slide "gain key_start left"` steps the start thumb. Frame selectors include `fill:gain`, `start:gain` and `end:gain`.

[Tabs and radio groups](tests/compat/Choices.tsx) from `nsh/base` use controlled values. `Tab` calls `onPress`, and an unchecked `Radio` calls `onChange({checked: true})`. The app passes the new `selected` or `checked` state back. `Tabs.orientation` and `RadioGroup.axis` restrict arrow navigation to horizontal or vertical. Otherwise both pairs of arrows wrap through enabled items. Tabs also support Home and End. Supply `indicatorClass` or `indicatorStyle` on `Tabs` for a highlight that follows the selected tab using the current layout. The indicator supports axis insets, margins and cross-axis size. General absolute positioning remains incomplete.

`nsh/base` includes a single-line `Input`. It emits `onChange({value})`, `onSubmit({text})`, `onFocus()` and `onBlur()`. Use `submitBehavior="submit"` to keep focus on Return. The original `nsh.Input` still supplies a string to its change callback. See the [input fixture](tests/compat/Input.tsx).

`Button`, controlled `Switch` and `Progress` accept app-defined styling. See the [interaction fixture](tests/compat/Base.tsx). Style each part from the app. `Switch` emits `{ checked }` and the application owns the new state. `Progress` clamps its determinate percentage to 0–100. `Button` accepts literal labels, selected styles and nested components. Disabled controls suppress presses. Keyboard traversal, accessibility semantics and press down/up callbacks are still pending.

## Project themes

Place `nsh.json` beside the entry with `"theme": "theme.json"` or an inline `"theme": {"cssVars": {...}}` object and optional `"appearance": "light"`, `"dark"` or `"system"`. The archive carries the palette and appearance. See [the fixture](tests/compat/Theme) for the `cssVars.theme`, `light` and `dark` dictionaries. `token(name)` returns a reactive lowercase `#rrggbbaa` color, a number in points, a font family or `undefined`. The parser handles hex colors, transparent, px, rem, plain numbers and variable references. It includes a subset of NSH's default neutral palette. CSS functions such as `calc()` and `color-mix()` are pending.

The `types` and `check` commands generate `.nsh/types/nsh/tokens.d.ts` from the same manifest and palette as the runtime. Color and font tokens return strings. Lengths return numbers. A token available in only one color scheme can also return `undefined`. Unknown names fail type checking.

Use `bg-panel`, `text-foreground`, `border-primary/50` and `rounded-(--radius)` to read tokens from classes. Color utilities also support opacity suffixes. The engine retains class strings for themed nodes, including unresolved names. Changing the palette refreshes those nodes and preserves static template reuse.

`setTheme(theme)` validates both schemes before replacing the palette. `setTheme(null)` restores the built theme. `colorScheme()` tracks `setColorScheme()`. System appearance is sampled at startup and on switching to `"system"`. Live system changes and native window appearance are pending.

## Timers and animation frames

`setTimeout` and `setInterval` retain their callback arguments until execution or cancellation. The engine sleeps until the earliest deadline or the next input. A late interval skips missed repeats. Use `cleanup(() => clearInterval(id))` to stop work when an effect reruns or a component unmounts. A VM releases remaining callbacks on teardown. `requestAnimationFrame` uses the macOS display link. Callbacks for one frame receive the same monotonic timestamp and can cancel other callbacks.

## UI tests without taking focus

```sh
mise exec -- zig build run -- --headless --tsx examples/Counter.tsx --expect-text "Count: 0" --press "Increment (+1)" --expect-text "Count: 1"
./zig-out/bin/nz --tsx examples/Showcase.tsx --press "Open Overlay" --screenshot zig-out/overlay.png
```

- `--headless` mounts and steps the core synchronously with CoreText and no AppKit window. `--press` and `--expect-text` imply test mode and run in order. Text matches the mounted tree exactly. For dynamic values such as errors containing temporary paths, `--expect-text-contains` matches a nonempty substring within a single mounted text node using the same visibility checks. Press dispatches directly to the closest enabled handler. Missing or ambiguous targets and uncaught callback errors (including unhandled promise rejections at the end of the job queue) fail the command. These checks do not simulate pointer hit testing or keyboard focus.
- `--editor 'ed {"select":[1,3],"insert":"你好","selection":[3,3]}'` exercises the offscreen TextKit view without moving first responder. Ranges are UTF-16 start and end offsets. Use `mark`, `marked`, `unmark` and `expect` for composition and text assertions. Tests never open a system input method. Use `rows`, `active`, `choose`, `key` and `ghost` for suggestions. Check visible replacement glyphs with `labels` and underlined diagnostics with `diagnostics` and `messages`. Use `span` to inspect token, color or font at a UTF-16 offset. `parsed` counts the lines applied by the current highlighter. In tests, `holdSyntax` delays delivery until explicitly released to exercise edits during a parse.
- `--expect-accessibility 'pet {"role":"AXButton","selected":true}'` checks AppKit attributes on the hidden view. The [fixture](tests/compat/Accessibility.tsx) covers labels, roles, state changes, hidden descendants and invalid fields.
- `--expect-drag "yes 120 20"` tests a window drag region at a root point without moving the window. Use `"id:pet no 20 40"` to check a control in a secondary window. A view can opt into dragging with `desktop={{windowDrag:true}}` or exclude its subtree with `false`. More specific regions and interactive children take precedence.
- `--expect-native-props 'wifi {"name":"acme.toggle","props":{"checked":false}}'` checks the last native component props, including sampled numbers. Object key order is ignored. Use `--expect-native-props 'wifi null'` for an absent test ID. The query rejects ordinary views.
- `--native-event 'wifi change {"checked":true}'` sends a JSON payload to the component's event handler. These two steps also work without the adapter or an AppKit surface. The test driver tracks component state only when either step is requested.
- `--expect-hit "stage 90 30"` verifies the native view under a point in root coordinates against its `testID`. This selects the offscreen backend even without a screenshot. The [pointer fixture](tests/compat/Pointer.tsx) checks inherited `none`, child opt-in with `auto`, `box-only` and `box-none` without injecting a mouse event.
- `--show-menu-id note` invokes AppKit’s AXShowMenu directly on the hidden view. Use `--expect-accessibility 'note {"showMenu":true}'` to check whether the action is offered. The context event has no pointer and uses the bottom-start corner of the trigger.
- `--adjust "label:Adjust sidebar width increment"` invokes an AppKit accessibility action. Use `decrement` for the opposite direction or a number to check the current value. `--touch "start label:Adjust sidebar width 4 50"` starts a relative drag.
- `--click "20 15"` checks the AppKit hit target, dispatches an outside press when appropriate and activates the target’s press handler. `--click "id:panel 20 15"` selects the window containing test ID `panel`. Use `--click-id save` or `--click-id "label:Close Quick Ask"` to hit-test the control’s center and fail if another view intercepts the click. `--hover "tip enter"` and `--hover "tip leave"` call the hidden view’s tracking callbacks without moving the system pointer. Use `--hover 'parent:text:"SlowTrigger" enter'` to target an unlabelled parent by its child text.
- `--expect-tab "none initial first"` checks the initial target of a modal. Use `--expect-tab "first next last"` or `--expect-tab "last previous first"` to check traversal without activating the window or changing the first responder.
- `--expect-menu '{"path":["File","New"],"key":"n","mods":8}'` checks a detached AppKit menu item. Use `--choose-menu` with the same path to invoke a custom action. Native responder actions stay disabled in the test driver. Add `"popup":true` for a context menu.
- `--touch "context id:note 40 10 shift"` dispatches a secondary click relative to the mounted view. `--scroll-id "ancestor:note 800"` scrolls its nearest scrollable container. Both use the hidden panel when testing native hit targets.
- `--expect-desktop '{"window":"pop","width":300,"height":180}'` checks the attached panel and enforces hidden, nonactivating operation. `--desktop-event '{"window":"pop","event":"escape"}'` simulates dismissal. Use `--fill-id 'label:"Panel field" hello'` to edit a field with a multiword accessibility label.
- `--expect-desktop '{"shortcuts":1,"quitMode":"explicit"}'` and `--desktop-event '{"event":"reopen"}'` exercise the isolated desktop session. Tests use a detached tray button and a private shortcut registry. They never install the app menu, add an icon to the system bar or register a system-wide key.
- `--expect-dialog '{"role":"dialog","label":"Rename","description":"Locked"}'` checks the topmost native modal. Use role `alertdialog` or `none` for an urgent dialog or an empty stack.
- `--answer-alert '{"title":"Rename","action":"save","value":"Draft"}'` answers the oldest native request without presenting a sheet. Replace the action with `"key":"escape"` or `"key":"return"` to exercise button shortcuts. Add `"expectDisabled":true` to verify an unavailable action while keeping the prompt pending.
- `--expect-style "shade backgroundColor #2c2a2647"` checks the committed RGBA color. The same command accepts `opacity` with a numeric value.
- `--touch "start 40 30 shift" --touch "move 240 80" --touch "end 240 80"` exercises a single mouse drag in the hidden panel. Use `cancel` in place of `end` to interrupt it. Coordinates are in surface points. The start accepts `ctrl alt shift cmd` modifiers and captures the target. Events bubble through the original listeners even outside the target. These steps only deliver touch events. Use `--press-id` for a press.
- The engine merges consecutive mouse moves for the same pointer within each queue drain. The latest point drives the callback. Earlier samples remain in `event.coalesced` in time order. Other input and reloads end the group.
- [Layout tests](tests/compat/Layout.tsx) check that `onLayout` receives committed bounds when attached and after frame changes, including a follow-up measurement from the callback.
- Headless and offscreen scripts start with `performance.now()` at zero. `Date.now()` and the no-argument Date constructor use the same clock with a fixed UTC origin of January 1, 2024. Interactive launches keep the native wall clock. `--advance-ms 200` visits all deadlines through 200 ms from the current time, including promise jobs. `--advance-ms 0` runs pending zero-delay timers. No wall-clock sleep or OS input is needed.
- `--advance-ms 100` also samples native animations. `--expect-animated "card translateY 12"` checks an expression on the test timeline. `--expect-layer "card opacity 0.5"` selects the hidden AppKit panel and reads the mounted layer. See [animated styles](tests/compat/AnimatedStyle.tsx) and [motion presets](tests/compat/Motion.tsx).
- `--editor 'query {"mark":"teng"}' --editor 'query {"insert":"腾"}'` drives the mounted Input’s text client in an offscreen panel. Use `--editor 'query {"paste":{"text":"hi","html":"<b>hi</b>"}}'` for a private paste. See [the paste fixture](tests/compat/InputPaste.tsx) and [compatibility checks](scripts/compat.sh) for image items.
- `--file-drag 'field {"phase":"drop","items":[{"file":"file:///tmp/sample.txt"},{"url":"https://example.org"}]}'` tests the nearest file destination under a mounted view. Use `move` and `leave` to test hover transitions. The offscreen panel uses private items and reads no system clipboard.
- `--sample-gpu "stage pose live"` measures the single visible GPU view at or below test ID `stage` in an offscreen panel. The optional `live` mode waits for two fresh frames, skipping one that may already be in flight. Use `live 8` to collect eight frames (range 2–60). Use `idle` for a paused view. It waits until the surface is idle or the target layer has received no new image for 100 ms, with a three-second timeout. Omit both modes to sample the first available image. Before AppKit composition a four-pixel grid measures coverage, centroid and mean premultiplied RGB where alpha is at least 128. A second grid of up to 256 × 256 points compares consecutive samples on the same renderer, node and image size. A channel difference above eight counts as a changed point. Coverage, `changed` and centroid coordinates use ten-thousandths of the image. A value of -1 for `changed` means there is no comparable previous sample.
- `--next-frame` enables paced overscan from startup. Each step advances the script clock by 1/60 second and delivers animation frame callbacks. With an offscreen backend it also ticks GPU views and waits for first visible frames. GPU rendering uses the device clock. Without it, synchronous tests and benchmarks populate the full buffer immediately. `--expect-offset "feed 120"` checks the vertical scroll offset in points. Use `--expect-offset "feed end"` to check the measured bottom, or `--scroll-id 'text:"Feed 0" 200'` to scroll the nearest enclosing list or scroll view.
- `--key mod+f` and `--repeat-key mod+f` resolve a shortcut in the main window. Use `--key 'id:panel mod+f'` to target the window containing the specified test ID. [Window shortcuts](tests/compat/Windows/Keys.tsx) default to the enclosing Window, including bindings created later by an effect. Explicit `scope: "window"` requires a window context. Bind outside a window or use `scope: "app"` to share a shortcut. These steps never inject keys into macOS. [Keymap tests](tests/compat/Keymap.tsx) cover precedence, editing exceptions, auto-repeat, owner cleanup and explicit unbinding. Import `keymap` from `nsh` or `nsh/keymap`. The callback and record overloads of `bind` and macOS `label` are implemented. Use `keymap.onAction` to handle named actions, `keymap.load` to apply a table and `keymap.keystrokesFor` for canonical root shortcuts. Context predicates are validated. Like the current nsh JavaScript dispatcher, only root actions are sent to AppKit. Interactive macOS windows match a mounted binding table locally before AppKit dispatch. Marked text stays with the input method. An offscreen `--smoke-test` also checks the mounted table with locally constructed NSEvents without installing a monitor or posting system events.
- `--select-text "article 1 🍎 Open here bold"` selects and checks text in the first native text view under `testID="article"` using a UTF-16 offset. It verifies the first responder stays unchanged and leaves the clipboard alone. Use `--click "70 14"` to exercise a link through native glyph hit testing.
- `--focus-id a --key right` exercises group navigation in the engine. Offscreen tests also check the mounted AppKit target. `--expect-label "a Option a"` verifies the explicit accessibility label, and `--expect-frame "indicator:track 4 2 40 28"` checks the selected indicator's frame within the tab list.
- `--focus-id query --fill-id "query text" --submit-id query --expect-input "query text" --blur-id query` sends app events to single-line inputs by test ID. These steps do not target the OS keyboard or change the active window. Both headless and offscreen modes suppress native autoFocus.
- Test-mode networking is offline by default. `--test-http-port 12345` selects headless mode and permits the built-in HTTP and WebSocket transports to reach only `http://127.0.0.1:12345` and `ws://127.0.0.1:12345`, still subject to project grants. Native extensions remain trusted code.
- `--await-text "5000 Partial reply"` waits up to five seconds for mounted text while a response is still open. It services native events and advances virtual timers in 16 ms steps as real time passes, so a batched UI update can appear before the test presses Stop.
- `--await-native 3000` waits up to three seconds for native tasks and their promise continuations. It sleeps until a worker wakes the engine, leaves virtual time unchanged and fails on timeout. Use `--advance-ms` separately for JavaScript timers.
- `--zoom-id "photo 2 50 25"` multiplies the scale by two around viewport point (50, 25) on a hidden AppKit scroll view. `--zoom-id "photo pan 40 30"` moves the offset by 40 and 30 points. `--expect-layer "photo zoomScale 2"` reads the resulting native bounds.
- `--scroll-id "variable 45"` sends a vertical scroll to a mounted List or Scroll using an absolute offset in points. The test runner clamps it to the content extent. A frame selector can walk up from text, e.g. `--expect-frame 'parent:parent:text:"V0" 0 0 560 20'`.
- `--press-id start` selects a host element with `testID="start"`. `--expect-absent First` checks that no visible mounted text matches. Both imply test mode. Selector data stays in the test process and adds no native mount items.
- `--await-first-mount 5000` measures a threaded startup in an isolated, nonactivating AppKit panel. The timer starts just before the engine thread is spawned and stops at the end of the first nonempty native batch. It includes JS initialization, layout, scheduling and AppKit work. Archive reading, creation of the hidden panel, later asynchronous content and display presentation are outside this interval. Use it on its own without scripted UI steps or watch mode. Use `--trace` for a breakdown or omit it for comparisons.
- `--screenshot` and `--smoke-test` select offscreen AppKit rendering even with `--headless`. A hidden nonactivating panel provides backing scale. The process forbids activation, applies transitions immediately and exits after the last step. A build, load or press failure can produce an overlay screenshot while returning a failing exit code. No test sends system input or enters the interactive app loop.
- Interactive runs and `--watch` use a regular window. Test modes reject `--watch`.

## Performance trace

Add `--fps` or set `NSH_FPS=1` to start the macOS performance monitor. Use `NSH_FPS=collapsed` for the compact view or `NSH_FPS=hidden` to measure without a panel. Click the panel to expand or collapse it. From TSX, use `setFpsEnabled` and `setFpsMode`. The reactive `fpsEnabled()` reflects the platform's response. `perfStats()` returns `null` until the first one-second sample and again after disabling. An idle app can show zero FPS. The ordinary headless driver has no monitor.

Add `--trace` to a run for per-commit timings and work counts on stderr. Use a test flag for focus-safe runs.

```sh
./zig-out/bin/nz --headless --trace --tsx examples/Counter.tsx --press "Increment (+1)"
./zig-out/bin/nz --smoke-test --trace --tsx examples/Showcase.tsx
./zig-out/bin/nz --bench examples/Showcase.tsx --trace
```

- `build` covers source compilation or bytecode reading. `dispatch_us` covers evaluation on startup and reload, or event handling and reactive work on later turns.
- `commit_us` includes applying operations, outer layout, list updates, cell layout and diff emission. Binding time is part of list updates, measurement time falls inside layout, and text preparation falls inside diff emission. The three nested timings should not be added to the total.
- Match `commit` and `mount` by ID. macOS reports queue delay and AppKit work. Headless core runs have no native mount. `frames` counts geometry updates. For each nonempty interactive mount, `ca_complete` reports elapsed time from the beginning of the AppKit transaction to its completion handler. `display_tick` identifies the latest mount before a display-link callback, counts coalesced mounts and separates time to the tick from main queue delay. These timestamps cannot confirm physical pixel presentation.
- On macOS each nonempty mount also reports `mount_work` with the same ID. Each operation has a total in microseconds and a count. `setup_us` covers the window and animation preparation, `finish_us` covers editor and animation updates, `desktop_us` measures desktop commands, and `slowest`, `node` and `peak_us` identify the most expensive single operation. These costs are already included in `mount_us`. Per-item timing runs only with tracing enabled.
- Offscreen screenshots report `snapshot` with the last nonempty mount ID. `display_us` covers scroll bounds, layout, transaction flush and display. `bitmap_us` covers allocating and caching the bitmap. `png_us` covers encoding and excludes the file write. Offscreen tests do not start a display link.
- Use an untraced ReleaseFast benchmark for comparisons. Timing and printing every step adds overhead. With tracing disabled, the engine skips phase clocks, item counting and trace output.

## Compatibility tests

```sh
mise exec -- zig build -Doptimize=ReleaseFast
mise exec -- scripts/compat.sh
NSH_ROOT=../native-shell mise exec -- scripts/compat.sh
```

[Compatibility fixtures](tests/compat) check public exports, function arities, typed TSX and reactive behavior. The runner exercises source and detached bytecode headlessly. AppKit checks use offscreen, nonactivating surfaces. See [M4 results](docs/MACOS_PORTING.md#m4-results) for the pinned inputs, [platform differences](docs/SHARED_PORTING.md#acceptance-at-d9266d3fc) and [public SDK gaps](docs/PUBLIC_CONTRACTS.md).

With `NSH_ROOT` set to a reviewed [Native Shell](https://github.com/longbridge/nsh) checkout, the suite replays isolated cases and the original domain apps. At `d9266d3fc` both loaders must pass 27 Mac cases and 225 shared cases including gallery navigation. Separate probes cover AppKit layers, accessibility, clicks and intentionally wrong script steps. For a single case run `python3 scripts/macos_replay.py --case desktop/window-open` or `python3 scripts/shared_replay.py --case base/base-nav-page --json .cache/nav.json`.

For direct CLI probes, `--expect-frame "id x y width height"` checks parent-relative geometry. A field such as `139~1` allows one point of absolute error for CoreText rounding. The `locale()` API reads a snapshot of the Apple locale per VM.

## Verification

```sh
mise exec -- zig build test --summary all
mise exec -- zig build smoke
tsc -p examples
./zig-out/bin/nz --bench examples/Showcase.tsx
mise exec -- scripts/ci.sh
```

TypeScript is optional for native builds. The benchmark reports project compilation (including input, lowering and serialization), initial evaluation and commit, and 100 simulated scroll steps when a list is present. It discards mount batches before drawing, so timings exclude display work.

With Xcode and the Rust simulator target installed, `mise exec -- zig build ios-sim` builds an arm64 UIKit executable embedding Showcase. This checks compilation only. The simulator host has no project picker or app packaging yet.

## TSX compiler comparison

See the [comparison with NSH and Oxc](docs/TSX_COMPARISON.md) for reproducible single-module benchmarks, compiler memory use, output sizes and syntax coverage. The optional harness runs offline with a local NSH checkout and a populated Cargo cache.
