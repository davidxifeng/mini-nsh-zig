# TSX compiler comparison

On 2026-12-12 we compared the current Zig compiler at `6b8cc22` with [Native Shell](https://github.com/longbridge/nsh/tree/efc5ad3546a0b1d7dae739624cc8fd72a9daf937) at `efc5ad354` (Oxc 0.153.0). The host was an Apple M3 running macOS 27.0.1, Zig 0.17.1 and Rust 1.100.1.

## What we measured

- The same ReleaseFast Zig driver runs one compiler and one source file per process. It calls Zig's `compileLocated` with source anchors or loads a benchmark-only Rust dynamic library over the C ABI. The library calls `nsh_bundler::compile_module("App.tsx", source, &[])` with bundling disabled. Neither the library nor Oxc is linked into the app.
- Each process reads the module once, emits one sample for validation, warms up for 25 calls and times 300 calls. Times include per-call allocation and release. They exclude startup, source I/O, validation, type checking, linking JS modules, QuickJS execution and rendering.
- Both paths generate JS with source location tracking. NSH also builds scopes, checks native imports, performs broader TS transforms and constructs a full source map. The results measure these two implementations as shipped. They cannot isolate the cost of Oxc parsing, Rust or the C ABI.
- RSS comes from macOS `/usr/bin/time -l` and includes the driver, loaded libraries and allocator overhead. It is a process peak. Small timing differences and tail latencies can vary between runs.

## Results

Time columns show median / p95 in microseconds. Within each paired column the Zig value comes first. Output sizes are uncompressed JavaScript bytes.

| Module | Zig µs | NSH µs | Peak RSS MiB | JS bytes |
| --- | ---: | ---: | ---: | ---: |
| Counter | 33 / 86 | 146 / 289 | 2.17 / 5.44 | 7,181 / 6,949 |
| Tasks | 30 / 33 | 165 / 290 | 2.12 / 5.53 | 8,094 / 8,317 |
| Showcase | 26 / 29 | 156 / 217 | 2.12 / 5.47 | 7,842 / 7,922 |
| Syntax | 7 / 8 | 33 / 38 | 2.03 / 5.00 | 1,432 / 1,314 |
| Reactive | 11 / 12 | 66 / 78 | 2.05 / 5.20 | 2,389 / 3,045 |
| Refs | 6 / 6 | 30 / 35 | 2.02 / 4.98 | 1,216 / 1,346 |
| Exports | 8 / 8 | 18 / 21 | 1.95 / 4.52 | 1,287 / 1,264 |
| NSH core-reactive | 14 / 15 | 81 / 92 | 2.06 / 5.30 | 3,784 / 4,097 |
| 1,000 static Text elements | 467 / 529 | 1,583 / 1,707 | 3.84 / 7.34 | 172,615 / 60,047 |

The Zig subset compiles these examples faster. The large static tree exposes a separate tradeoff. NSH uses a static template and produces about 65% fewer bytes. Measure bytecode size and mount time before deciding on template lowering.

## Syntax coverage

The controller parses each emitted module again with Oxc in plain ES module mode. A pass requires successful lowering and syntactically valid JavaScript. An unresolved module, a missing native API or incorrect runtime behavior can still pass. The [headless compatibility suite](../scripts/compat.sh) tests runtime behavior separately.

| Valid inputs | Zig | NSH |
| --- | ---: | ---: |
| Local examples and runtime fixtures | 7/7 | 7/7 |
| All top-level TSX files in NSH tests/compat/cases/core | 24/32 | 32/32 |
| Deliberately targeted syntax probes | 7/16 | 16/16 |
| Synthetic static tree | 1/1 | 1/1 |

The first invalid output in each of the eight upstream failures points to four areas.

| Syntax left in JS | Upstream modules |
| --- | --- |
| Definite assignment `let rows!: ListRef` | core-list-initial-end, core-list-position, web-evaluate, web-load |
| Non-null assertion `kept!` | core-canvas, core-primitives |
| Typed rest parameter `...args: unknown[]` | core-error-boundary |
| Object type arguments on a generic call | core-gpu-view |

Both paths handled generic arrows, mapped type aliases, `satisfies`, fragments, template interpolations, the regex probe and type-only imports. Other Zig gaps were enums, namespaces, constructor parameter properties, ambient declarations and function overloads. Probe selection favors known edge cases. The ratio is specific to this corpus.

Two malformed inputs tested error handling. Both compilers rejected a mismatched closing tag. NSH rejected a missing initializer during parsing. Zig emitted invalid JS, caught by the independent parser here and by QuickJS in the app.

**Next decision.** Keep production lowering unchanged during this comparison. Prioritize non-null and definite assignment syntax in the next experiment, then rerun the full corpus. Six of eight upstream failures hit these first. Enums and parameter properties require runtime code generation. A full Zig AST implementation remains unmeasured because the repository has no such implementation yet.

## Reproduce on macOS

Use Python 3, a local NSH checkout and a Cargo cache populated for that checkout. The harness copies NSH's lockfile into the ignored build directory and builds the reference library offline. The checkout stays untouched. No UI launches.

```sh
NSH_ROOT=../native-shell python3 scripts/tsx/compare.py
NSH_ROOT=../native-shell ./scripts/compat.sh
```

Build the CLI with `zig build` first for the second command. The comparison writes `.cache/tsx-comparison/report.json` with per-module timings, sizes, rejection reasons and the first invalid output location. Timing is informational. The harness checks the local Zig fixtures, shared reactive case, reference probes and malformed inputs without imposing machine-specific latency thresholds.
