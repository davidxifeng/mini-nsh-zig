# TSX compiler comparison

On 2026-12-12 we compared the Zig compiler at `c26abfd` with [Native Shell](https://github.com/longbridge/nsh/tree/efc5ad3546a0b1d7dae739624cc8fd72a9daf937) at `efc5ad354` (Oxc 0.153.0). The host was an Apple M3 running macOS 27.0.1, Zig 0.17.1 and Rust 1.100.1.

## What we measured

- The same ReleaseFast Zig driver runs one compiler and one source file per process. It calls Zig's `compileLocated` with source anchors or loads a benchmark-only Rust dynamic library over the C ABI. The library calls `nsh_bundler::compile_module("App.tsx", source, &[])` with bundling disabled. Neither the library nor Oxc is linked into the app.
- Each process reads the module once, emits one sample for validation, warms up for at least 25 calls and 50 ms and times 300 calls. Times include per-call allocation and release. They exclude startup, source I/O, validation, type checking, linking JS modules, QuickJS execution and rendering.
- Both paths generate JS with source location tracking. NSH also builds scopes, checks native imports, performs broader TS transforms and constructs a full source map. The results measure these two implementations as shipped. They cannot isolate the cost of Oxc parsing, Rust or the C ABI.
- RSS comes from macOS `/usr/bin/time -l` and includes the driver, loaded libraries and allocator overhead. It is a process peak. Small timing differences and tail latencies can vary between runs.

## Results

Time columns show median / p95 in microseconds. Within each paired column the Zig value comes first. Output sizes are uncompressed JavaScript bytes.

| Module | Zig µs | NSH µs | Peak RSS MiB | JS bytes |
| --- | ---: | ---: | ---: | ---: |
| Counter | 40 / 42 | 138 / 148 | 2.20 / 5.42 | 7,117 / 6,949 |
| Tasks | 39 / 44 | 160 / 171 | 2.19 / 5.52 | 7,966 / 8,317 |
| Showcase | 32 / 34 | 153 / 166 | 2.20 / 5.58 | 7,650 / 7,922 |
| Syntax | 10 / 12 | 34 / 39 | 2.08 / 5.00 | 1,342 / 1,314 |
| Reactive | 14 / 15 | 67 / 71 | 2.11 / 5.31 | 2,359 / 3,045 |
| Refs | 13 / 13 | 44 / 48 | 2.06 / 5.12 | 2,394 / 2,046 |
| Exports | 11 / 12 | 19 / 19 | 1.97 / 4.50 | 1,378 / 1,356 |
| Assertions | 6 / 6 | 19 / 19 | 2.03 / 4.84 | 720 / 755 |
| Generics | 8 / 9 | 28 / 31 | 2.05 / 4.95 | 927 / 1,017 |
| Templates | 7 / 7 | 43 / 52 | 2.09 / 5.16 | 1,322 / 1,768 |
| Declarations | 6 / 7 | 18 / 20 | 2.03 / 4.84 | 658 / 717 |
| RuntimeTypes | 9 / 10 | Rejected | 2.05 / — | 2,234 / — |
| Measure | 10 / 11 | 36 / 40 | 2.06 / 4.98 | 1,653 / 1,586 |
| NSH core-reactive | 18 / 21 | 81 / 89 | 2.09 / 5.30 | 3,625 / 4,097 |
| 1,000 static Text elements | 301 / 326 | 1602 / 1694 | 3.62 / 6.78 | 29,041 / 60,047 |

A small module can finish 25 iterations in under a millisecond. The first module varied substantially in earlier runs, so the driver now also requires a minimum warmup time. Tail latencies fluctuate across runs. The optional Rust reference build emitted a local debug-symbol stripping warning from rust-objcopy. The library loaded and ran successfully.

## Static templates in the Zig runtime

The [compiler](../src/tsx/compiler.zig) collects literal View and Text descriptions bottom up, shares identical maximal trees per module, and emits clone calls in their original render positions. The [QuickJS bridge](../src/js/qjs_template.inc) validates the flat preorder data and decodes strings and style objects once. A clone reserves fresh node IDs and queues a single retained CreateTemplate operation. Core initializes nodes with their final styles and attaches children in postorder. Dynamic parents can still have static children. Individual bare elements use a direct call.

The synthetic tree above shrank from 172,615 to 29,041 bytes of generated JS (83% smaller). To measure the effect on a mounted app, we also ran a separate fixture with the same 1,000 styled Text elements inside a mount call. We compared ReleaseFast executables before templates (`73c53de`) and with templates (`c7f725a`). The script alternates process order, drops two warmups per binary and takes medians over 20 runs per binary.

| Mounted fixture | Before | With templates |
| --- | ---: | ---: |
| NSHB archive | 652,826 B | 36,030 B |
| Project compilation including QuickJS bytecode | 6.587 ms | 1.689 ms |
| Initial evaluation and commit | 21.370 ms | 20.903 ms |

Both archives passed the headless final-row assertion. Both runs recorded 4,002 operations, 6,006 mount items, 1,003 nodes and 1,000 text measurements. Compilation and archive size improved substantially. The initial commit improvement is small and may vary. The benchmark discards mount batches and excludes display work.

### Batched creation and single-line measurement

In a second paired run against `2c69708`, CreateTemplate and root insertion reduced the operation count from 4,002 to 2. The tree still produced 6,006 mount items, 1,003 nodes and 1,000 text measurements. Batching alone showed no clear latency improvement. After adding a CoreText single-line path for short printable ASCII runs that fit, the paired median fell from 22.270 ms to 19.801 ms (11.1%). A repeat on `c26abfd` against the same baseline measured 22.721 ms to 19.960 ms (12.2% faster). The latter run measured 1.739 ms to 1.822 ms for project compilation, including QuickJS bytecode (4.8% slower). Archive size stayed at 36,030 B. Wrapped, Unicode and trailing-space runs use the full framesetter. CI compares measurement results with the framesetter across 2,990 combinations. These timings apply to this text-heavy fixture and exclude native view presentation.

## Syntax coverage after declaration lowering

The controller parses each emitted module again with Oxc in plain ES module mode. A pass requires successful lowering and syntactically valid JavaScript. An unresolved module, a missing native API or incorrect runtime behavior can still pass. The [headless compatibility suite](../scripts/compat.sh) tests runtime behavior separately.

| Valid inputs | Zig | NSH |
| --- | ---: | ---: |
| Local examples and runtime fixtures | 13/13 | 12/13 |
| All top-level TSX files in NSH tests/compat/cases/core | 32/32 | 32/32 |
| Deliberately targeted syntax probes | 16/16 | 16/16 |
| Synthetic static tree | 1/1 | 1/1 |

The previous Zig baseline passed 24/32 upstream modules and 7/16 syntax probes. The following formerly failing modules now emit valid JS.

| Newly handled syntax | Upstream modules |
| --- | --- |
| Definite assignment `let rows!: ListRef` | core-list-initial-end, core-list-position, web-evaluate, web-load |
| Non-null assertion `kept!` | core-canvas, core-primitives |
| Typed rest parameter `...args: unknown[]` | core-error-boundary |
| Object type arguments on a generic call | core-gpu-view |

Both paths handled generic arrows, mapped type aliases, `satisfies`, fragments, template interpolations, the regex probe and type-only imports. The current Zig pass covers the five remaining probes for enums, namespaces, constructor parameter properties, ambient declarations and function overloads. The new Declarations and RuntimeTypes fixtures exercise their runtime behavior via source and NSHB. The reference rejected the namespace's mutable `export let` in RuntimeTypes. Zig uses a live accessor for this case. This pass covers simple named namespace declarations, identifier enum members and ordinary constructors with a direct super call. It does not establish general TypeScript compatibility. Probe selection favors known edge cases. The ratio is specific to this corpus.

Two malformed inputs tested error handling. Both compilers rejected a mismatched closing tag. NSH rejected a missing initializer during parsing. Zig emitted invalid JS, caught by the independent parser here and by QuickJS in the app.

## Reproduce on macOS

Use Python 3, a local NSH checkout and a Cargo cache populated for that checkout. The harness copies NSH's lockfile into the ignored build directory and builds the reference library offline. The checkout stays untouched. No UI launches.

```sh
NSH_ROOT=../native-shell python3 scripts/tsx/compare.py
zig build -Doptimize=ReleaseFast
NSH_ROOT=../native-shell ./scripts/compat.sh
python3 scripts/tsx/templates.py
```

Optionally pass a path to an older ReleaseFast CLI as the first argument to `templates.py` for a paired run. Mounted results go to `.cache/template-mount.json`. The comparison writes `.cache/tsx-comparison/report.json` with per-module timings, sizes, rejection reasons and the first invalid output location. Timing is informational. The harness checks the local Zig fixtures, all upstream core modules, supported syntax probes and malformed inputs without imposing machine-specific latency thresholds.
