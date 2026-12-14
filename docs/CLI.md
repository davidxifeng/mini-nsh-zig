# macOS project CLI

### Homebrew

```sh
brew install davidxifeng/tap/nz
nz --version
brew test davidxifeng/tap/nz
```

Use `nz dev` in an existing app or `nz init Demo` for a new project. Keep `nsh.json` and imports from `nsh`. The CLI name changed from `mini-nsh-zig` to `nz`. Application data and compiler caches retain their original locations. New source builds install `zig-out/bin/nz`. Update scripts pointing to an older executable.

The first prebuilt release targets Apple Silicon and macOS 14.0 or later. It was tested on macOS 27.0.1. The archive contains a locally signed executable and dependency notices. Developer ID signing and notarization are outside this release. Use `brew update` and `brew upgrade davidxifeng/tap/nz` for new versions. Use `brew uninstall nz` to remove the command. Leave the tap installed if you use its other packages.

### Source build

Build once from the repository root with Zig 0.17.1. The executable contains the TSX compiler, runtime, templates, editor declarations and Zig extension SDK. It can run outside the checkout. Use a fresh folder for the example.

```sh
mise exec -- zig build -Doptimize=ReleaseFast
app="$PWD/zig-out/bin/nz"
work=$(mktemp -d)
mise exec -- "$app" init "$work/Counter" --name Counter --template zig
mise exec -- "$app" check "$work/Counter"
mise exec -- "$app" run "$work/Counter" --headless --press Tap --expect-text 1
mise exec -- "$app" build "$work/Counter" --release
mise exec -- "$app" run "$work/Counter/.nsh/out/App.nshbc" --headless --expect-text 0
mise exec -- "$app" package "$work/Counter" --target macos -o "$work/Counter.app"
"$work/Counter.app/Contents/MacOS/mini-nsh-app" --headless --expect-text 0
```

To edit interactively, run `mise exec -- "$app" dev "$work/Counter"`. This opens a normal window. The automated examples use `--headless`. For a TSX-only project omit `--template zig`.

## Project inputs

`run`, `dev`, `check`, `build` and `package` accept a project directory or entry file. The default directory is the current one. Set `"entry": "src/Main.tsx"` in `nsh.json` for a nested entry. The default is `App.tsx`. Relative paths in the manifest, project permissions, `locales/` and `.nsh/` belong to the project root. A nested file passed directly can inherit an ancestor manifest when that manifest names the file as its entry. Absolute and parent-traversing manifest entries are rejected. External local packages require explicit `--dependency-root DIR` grants.

Use only trusted projects, native code and compatible bytecode. Project commands can execute Zig build scripts and load dynamic libraries with the privileges of the CLI, including when preparing type declarations. Application capability flags govern calls made by the JS application. They do not sandbox native code.

| Command | Behavior |
| --- | --- |
| `init [dir]` | Create a TSX counter, `nsh.json`, `.gitignore`, editor files and a missing `tsconfig.json`. Set `--name` and `--id` to override defaults. The default TS template preserves existing user files and native declarations without running a native build. The native template refuses conflicts with its three source and manifest files. |
| `dev [entry]` | Refresh declarations, start the app and watch source dependencies. A failed TSX edit keeps the previous tree and shows the error overlay. A successful edit replaces the tree and resets component state. Native edits have a separate restart path described below. |
| `run [entry]` | Launch a source project or trusted `.nshbc`. Supports `--trace`, `--fps`, `--name`, `--window-size 960x640`, `--headless` and the existing UI steps. `--release` sets source `appInfo().development` to false. Archives retain their build settings. |
| `check [entry]` | Refresh the SDK and extension declarations, then run TypeScript 7 with `--noEmit`. Supports `--format json`, `--tsc PATH` and extra compiler arguments after `--`. A directory without an entry can still be checked as a TS project. |
| `build [entry]` | Validate named imports and serialize QuickJS bytecode in one module traversal. Defaults to `.nsh/out/App.nshbc`. Use `-o DIR` or `-o FILE.nshbc`, `--release`, `--trace` or `--check-imports` for validation alone. Publish the archive atomically. |
| `package [entry]` | Create a signed macOS bundle at `.nsh/out/<name>.app` or `-o DIR` / `-o PATH.app`. Defaults to release app metadata and ad hoc signing. Use a new destination. |

The project CLI accepts `--target macos` for run, development, build and packaging. `dev --headless` runs a single test pass. The `--watch-editor` test driver exercises reload inside the nonactivating AppKit host. Interactive development uses a local watcher, with no HTTP or LAN dev server. Native window tests, screenshots and the lower-level loader flags are described in the [README](../README.md).

Type checking stays outside startup and hot reload. The checker defaults to `.nsh/tsc.tsbuildinfo` and respects an explicit incremental setting or build-info path. `types [entry]` regenerates editor files without invoking tsc. See [project types](../README.md#project-types) for compiler installation and custom configurations. For TSX dependencies, `check`, `types` and `dev` map explicit `.ts` and `.tsx` entries from the package’s `nsh.json` exports to their source files. Pass the same `--dependency-root DIR` to each command when the package is outside the project. This only updates the generated `.nsh/tsconfig.json`.

For a release gate, run `check` first and continue only on success. `build` and `package` validate the runtime's named imports without invoking or downloading tsc. Upstream `nsh` additionally runs an advisory type check on configured projects. The `nsh/test` driver remains [deferred](BACKLOG.md), so upstream projects importing that driver may report type diagnostics.

## Zig extensions

`init --template zig` creates a mixed TSX/Zig project. `--template mixed` selects the same template. The manifest field is `"zig": "native.zig"`. Its [Zig entry](../src/cli/native.zig) exports functions directly through the existing [native ABI](../src/js/native.h).

```zig
const nsh = @import("nsh");

comptime {
    nsh.module("app/native", struct {
        pub fn increment(value: f64) f64 {
            return value + 1;
        }
    });
}
```

```tsx
import { increment } from "app/native";
import { mount, Text } from "nsh";

mount(() => <Text>{increment(41)}</Text>);
```

The [SDK](../src/cli/sdk.zig) derives a flat module and TypeScript signatures from public functions. It supports `f64`, `bool`, `[]const u8` and `void` returns. Inputs use the first three types. Calls are synchronous on the engine thread. Strings are borrowed for the duration of the call. Keep expensive work off this path. Native classes, async operations and GPU providers can still use the full ABI and `--native LIB`. `init --template zig`, `dev`, `types` and `check` write the registered module declarations to `.nsh/types/nsh/native.d.ts`.

The `zig` field accepts one path, an object, or an array. Use paths relative to the project inside its root.

| Value | How it is resolved |
| --- | --- |
| `"ext/native.zig"` | Build a dynamic library and supply `@import("nsh")`. Development uses ReleaseSafe, release uses ReleaseFast. |
| `"ext/mylib"` or `"."` | Run `zig build` in the directory with `-Dtarget`, `-Doptimize` and an isolated install prefix under the app's `.nsh/zig/`. Install one dylib in `lib/`. See the [project build fixture](../tests/native/zig/build.zig) for importing the generated SDK from a root project. |
| `{"path":"ext/mylib","library":"libsample.dylib"}` | Select a specific file relative to the project's installed `lib/` directory. |
| `"ext/module.dylib"` | Load a prebuilt local module. |
| `{"path":"native-zig","kind":"bridge","library":"libsakura_native.dylib"}` | Supply a single C-ABI bridge through `NSH_ZIG_LIB` for a separate adapter such as Sakura's `nsh-zig`. The adapter still needs to be loaded. |

To include a prebuilt adapter and its companion bridge in the same project, put both libraries inside the project and list the adapter as a module. The CLI takes TypeScript exports from the adapter descriptor, wraps them with its module name and supplies the bridge path at runtime.

```json
{
  "name": "Bridge",
  "id": "com.example.bridge",
  "zig": [
    "ext/nsh-zig.dylib",
    { "path": "ext/libsakura_native.dylib", "kind": "bridge" }
  ]
}
```

The CLI uses `zig` on PATH or `NSH_ZIG`. Self-contained source extensions importing only `nsh`, `std` and `builtin` use a content key including the SDK, target architecture and deployment version, compiler version used to build the CLI, configured Zig command, mode, path and source. A cache hit skips the compiler process. For other imports, embedded files and directory projects, Zig checks the dependency graph. `--trace` shows single-file build and cache hits. The app owns `.nsh/`. It can be regenerated after changing toolchains.

`dev` watches the configured Zig sources at startup. For a project tree it records existing Zig, ZON, C, Objective-C and header files, skipping hidden folders, `node_modules` and `zig-out`. A native edit triggers an isolated build and import check. A failed check reports the error in the terminal and leaves the old app running. On success the host shuts down the engines, watchers and native contexts, then replaces its process image with the original command. This resets in-memory state. Restart `dev` manually when adding the first native extension or changing files outside the watch set.

### Running LivLiv Studio with a Rust adapter

LivLiv Studio at `fe8fed4` exports `livliv-nsh-native/stage` and `livliv-nsh-native/views` as TSX. Rust provides the root import `livliv-nsh-native`. The `dependencies` path lets nz find the TSX exports. nz 0.1.0 does not build Cargo dependencies automatically.

With sibling checkouts, run these commands from the mini-nsh-zig root. The [adapter build](../README.md#macos-application-checks) uses the app's `camera` feature. This first check leaves the application manifest unchanged.

```sh
lib=$(mise exec -- python3 scripts/build_native.py ../livliv-nsh/ext/livliv-nsh-native --features camera)
nz run ../livliv-nsh --native "$lib" --headless
```

For plain `nz run` inside LivLiv Studio, copy the adapter into the project and add `"zig": ".nsh/livliv-nsh-native.dylib"` at the top level of its `nsh.json`. Keep the existing `dependencies`. Use one registration method per run. Keep this setting local because the library is ignored by Git.

```sh
mkdir -p ../livliv-nsh/.nsh
cp "$lib" ../livliv-nsh/.nsh/livliv-nsh-native.dylib.new
mv ../livliv-nsh/.nsh/livliv-nsh-native.dylib.new ../livliv-nsh/.nsh/livliv-nsh-native.dylib
(cd ../livliv-nsh && nz run --headless)
```

Repeat the build and copy after Rust or feature changes, or if you clear `.nsh/`. Restart nz to load the new library.

On macOS, both headless checks passed with Homebrew nz 0.1.0 and nsh-core 0.8.1 (2,393 initial items). The original manifest alone reproduced `UnsupportedModule` at `src/avatar/state.ts:15:9`. These checks cover startup only. They do not exercise camera capture or window presentation.

## Shipping the result

When `build` includes native code, move the archive **and its sibling `.nsh-libs/` directory**. The archive lists BLAKE3 digests. `run` verifies all matching libraries before loading them. A digest detects an inconsistent set of files. It does not establish authorship. Low-level `--bytecode` and embedded VM loads do not opt into this mechanism. Applications using those paths must register native code explicitly. The NSHB and upstream NSHC formats are independent.

`package` copies the current executable, bytecode, URL schemes, locales, bundled notification sounds and required native libraries into a staging directory. It signs the library copies and app, verifies the result with `codesign --verify --deep --strict` and publishes it without replacing an existing bundle. No Python or source checkout is needed to package a project with the installed CLI. Use a ReleaseFast CLI for distribution measurements. `--release` controls project metadata and native compilation, and cannot change how the CLI itself was compiled.

The default macOS build targets the host architecture with a baseline CPU and a macOS 14.0 deployment target, matching Native Shell's display link requirement. Raise it with `{"macos":{"infoPlist":{"LSMinimumSystemVersion":"15.1"}}}` in `nsh.json`. The CLI passes the target to Zig source and directory builds. Directory projects should use `b.standardTargetOptions(.{})` and supply SDK search paths for C or Apple frameworks with explicit targets, as in [build.zig](../build.zig).

Before signing, `package` checks the launcher and embedded dylibs for a matching macOS Mach-O slice. It records the highest required version in `Info.plist` and reports any increase. An explicit minimum below 14.0 or below a packaged binary's requirement fails the build. Rebuild a high-target prebuilt library to support older systems. This check does not exercise weak-linked APIs or certify a release on an older Mac.

Use `--name`, `--id`, `--app-version` and `--build` to override manifest metadata, `--sign` for a local signing identity, `--microphone` for a usage description and `--app-window` for [a paired engine](../README.md#macos-host-messages). `--development` preserves development app metadata. Packaging uses the specified bundle identifier. Choose a distinct ID for a test install. Notarization, provisioning, store submission, a remote development server and non-macOS targets are outside this phase.

## Preparing a Homebrew release

From the repository root, populate Cargo's cache as described in the [build prerequisites](../README.md#run-on-macos). On an Apple Silicon Mac with Zig 0.17.1, Python 3.11+, Rust and the macOS SDK, run the following commands.

```sh
mise exec -- python3 scripts/homebrew.py
(cd dist && shasum -a 256 -c nz-*.tar.gz.sha256)
```

The script rebuilds the CLI in a fresh workspace, checks deployment metadata and local signatures, runs a nonactivating Counter test and collects dependency notices. Several notices come from pinned upstream URLs with SHA-256 validation. The script only writes local output. Use the version in `build.zig.zon` for the GitHub release tag prefixed with `v`. Attach the tarball and checksum to that release. Copy the generated `dist/nz.rb` into `Formula/nz.rb` of [davidxifeng/homebrew-tap](https://github.com/davidxifeng/homebrew-tap) after verifying the published asset. Test the installed command with `brew test davidxifeng/tap/nz`.
