#!/usr/bin/env bash
# mini-nsh-zig CI gate (modeled after qwen-image-zig/scripts/ci.sh):
# 1. zig fmt --check
# 2. parallel zig ast-check
# 3. ReleaseFast build (stripped by default)
# 4. zig build test --summary all
# 5. zig build smoke (macOS AppKit + CoreText + Taffy smoke test)
# 6. git diff --exit-code (ensure build/tests leave no dirty tracked files)
set -euo pipefail
cd "$(dirname "$0")/.."

ZIG="${ZIG:-zig}"
echo "== toolchain: $($ZIG version) =="

echo "== fmt =="
"$ZIG" fmt --check build.zig
find src -name '*.zig' -print0 | xargs -0 "$ZIG" fmt --check

echo "== ast-check =="
find src -name '*.zig' -print0 | xargs -0 -n1 -P8 "$ZIG" ast-check

echo "== ReleaseFast build =="
"$ZIG" build -Doptimize=ReleaseFast

echo "== test =="
"$ZIG" build test --summary all

echo "== smoke =="
"$ZIG" build smoke

echo "== smoke (QuickJS) =="
./zig-out/bin/mini-nsh-zig --js examples/counter.js --smoke-test

echo "== smoke (TSX) =="
./zig-out/bin/mini-nsh-zig --tsx examples/Counter.tsx --dump-js >/dev/null
./zig-out/bin/mini-nsh-zig --tsx examples/Counter.tsx --smoke-test
./zig-out/bin/mini-nsh-zig --tsx examples/Tasks.tsx --dump-js >/dev/null
./zig-out/bin/mini-nsh-zig --tsx examples/Tasks.tsx --smoke-test
./zig-out/bin/mini-nsh-zig --tsx examples/Showcase.tsx --dump-js >/dev/null
./zig-out/bin/mini-nsh-zig --tsx examples/Showcase.tsx --smoke-test

echo "== smoke (Bytecode) =="
mkdir -p .cache
./zig-out/bin/mini-nsh-zig --compile examples/Counter.tsx -o .cache/counter.nshbc
./zig-out/bin/mini-nsh-zig --bytecode .cache/counter.nshbc --smoke-test

if xcrun --sdk iphonesimulator --show-sdk-path >/dev/null 2>&1; then
  echo "== iOS Simulator UIKit build =="
  "$ZIG" build ios-sim
fi

echo "== clean tree check =="
git diff --exit-code

echo "== ci OK =="
