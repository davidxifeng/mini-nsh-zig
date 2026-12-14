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

echo "== TypeScript examples and public contracts =="
python3 scripts/check_contract.py
python3 scripts/test_cli.py
python3 scripts/archive_checks.py
python3 scripts/test_app_reports.py
python3 scripts/test_upstream_cases.py

echo "== CoreText measurement parity =="
mkdir -p .cache
clang -O2 -fobjc-arc -fblocks -framework CoreText -framework CoreGraphics -framework Foundation -framework AppKit \
  tests/text_measure.m -o .cache/text-measure
.cache/text-measure

echo "== isolated macOS file promise discovery =="
clang -fobjc-arc -fblocks -framework AppKit -framework Foundation tests/file_promise.m -o .cache/file-promise
.cache/file-promise

echo "== relocated macOS development bundle =="
python3 scripts/test_bundles.py

echo "== independent AppKit host views =="
"$ZIG" build embed -Doptimize=ReleaseFast
python3 scripts/test_embed.py

echo "== offscreen AppKit component registration =="
python3 scripts/components.py
python3 scripts/gpu_mount.py

echo "== headless UI =="
app=./zig-out/bin/mini-nsh-zig
"$app" --headless --tsx examples/Counter.tsx --expect-text "Count: 0" \
  --press "Increment (+1)" --expect-text "Count: 1" --press Reset --expect-text "Count: 0"
"$app" --headless --tsx examples/Tasks.tsx --expect-text "3 remaining · 6 total" \
  --press "Implement native scroll container" --expect-text "2 remaining · 6 total"
if "$app" --headless --tsx examples/Counter.tsx --press "Decrement (-1)" 2>/dev/null; then
  echo "A disabled button accepted a press" >&2
  exit 1
fi

mkdir -p .cache
"$app" --headless --tsx tests/compat/Selectors.tsx --press-id branch --expect-absent First \
  --expect-text-contains econ --expect-text Second --press-id reset --expect-text First --expect-absent Second
reject_selector() {
  local expected="$1"
  shift
  if "$app" --headless --tsx tests/compat/Selectors.tsx "$@" 2>.cache/selector.log; then
    echo "Unexpected selector success $*" >&2
    exit 1
  fi
  grep -q "$expected" .cache/selector.log
}
reject_selector AmbiguousPress --press-id same
reject_selector NotScrollable --scroll-id "start 100"
reject_selector InvalidScroll --scroll-id "start -1"
reject_selector AmbiguousFrame --expect-frame "same 0 0 10 10"
reject_selector FrameMismatch --expect-frame "start 9999 0 10 10"
reject_selector InvalidFrame --expect-frame "start 0~-1 0 10 10"
reject_selector TestTargetPresent --expect-absent First
reject_selector TestTargetMissing --expect-text irs
reject_selector TestTargetMissing --expect-text-contains idden
reject_selector EmptyTextPattern --expect-text-contains ""
reject_selector TestTargetMissing --press-id disabled
reject_selector TestTargetMissing --press-id start --press-id branch
reject_selector TestTargetMissing --press-id start --press-id start
grep -Fq '[test] failed step=2 action=press_id' .cache/selector.log

if "$app" --headless --tsx tests/ThrowOnPress.tsx --press Try 2>.cache/throw-on-press.log; then
  echo "An exception in a press handler passed the UI test" >&2
  exit 1
fi
grep -q 'JsCallbackFailed' .cache/throw-on-press.log
grep -q "ThrowOnPress.tsx:4:13" .cache/throw-on-press.log
if "$app" --headless --tsx tests/errors/Async.tsx --press Reject 2>.cache/rejection.log; then exit 1; fi
grep -q "Async.tsx:5:13" .cache/rejection.log
grep -q "JsCallbackFailed" .cache/rejection.log
if "$app" --headless --tsx tests/errors/Entry.tsx --press Throw 2>.cache/nested.log; then exit 1; fi
grep -q "Panel.tsx:11:19" .cache/nested.log
error_shot=$(mktemp .cache/error-overlay.XXXXXX)
trap 'rm -f "$error_shot"' EXIT
if "$app" --headless --screenshot "$error_shot" --tsx tests/errors/Broken.tsx 2>.cache/syntax.log; then exit 1; fi
test -s "$error_shot"
rm -f "$error_shot"
grep -q "MismatchedClosingTag at Broken.tsx:2:31" .cache/syntax.log

./scripts/compat.sh
echo "== subprocess grants, streaming and cancellation =="
python3 scripts/process_checks.py
echo "== local HTTP streaming and cancellation =="
python3 scripts/http_checks.py
python3 scripts/tcp_checks.py
echo "== local WebSocket events and pull reads =="
python3 scripts/ws_checks.py

echo "== single-row update =="
"$app" --headless --tsx tests/compat/ListUpdates.tsx --trace --press-id edit 2>.cache/list-update.log
grep -q 'trigger=press .*ops=1 .*creates=0 .*texts=1 outer_layout=false binds=0 cell_layouts=1 ' .cache/list-update.log

"$app" --headless --tsx tests/compat/ListPaced.tsx --trace --next-frame --scroll-id 'feed 800' --next-frame 2>.cache/list-pace.log
grep -q 'trigger=initial .*binds=3 .*deferred_rows=6' .cache/list-pace.log
grep -q 'trigger=scroll .*outer_layout=false binds=3 .*deferred_rows=12' .cache/list-pace.log
grep -q 'trigger=frame .*outer_layout=false binds=4 .*deferred_rows=8' .cache/list-pace.log

echo "== distant jump and repeated request =="
"$app" --headless --trace --tsx tests/compat/ListScroll.tsx --viewport 300x400 \
  --press-id center --expect-text '99997/15' --press-id center 2>.cache/list-jump.log
# Only the six intersecting rows change. Text printed by the measurement
# callback can have its own layout pass, separate from the jump itself.
grep -q 'trigger=press .*creates=0 deletes=0 .*outer_layout=false binds=6 cell_layouts=6 ' .cache/list-jump.log
grep -q 'trigger=press .*items=0 .*outer_layout=false binds=0 cell_layouts=0 ' .cache/list-jump.log

echo "== list recycling and shared subscriptions =="
python3 scripts/tsx/lists.py

echo "== static template operation count =="
python3 scripts/tsx/templates.py

echo "== slider geometry without flex layout =="
"$app" --headless --tsx tests/compat/Slider.tsx --trace --slide "fixed track 0.4 move 0.6 move 0.601" 2>.cache/slider-trace.log
test "$(grep -c 'trigger=slider .*creates=0 .*frames=2 texts=0 outer_layout=false' .cache/slider-trace.log)" -eq 2
grep -q 'trigger=slider .*items=0 .*outer_layout=false' .cache/slider-trace.log

echo "== incremental Markdown =="
"$app" --headless --tsx tests/compat/MarkdownStream.tsx --trace --press-id advance --expect-text partial \
  --press-id advance --expect-text 'See here' 2>.cache/markdown-trace.log
grep -q 'trigger=initial .*markdown_bytes=29[0-9][0-9]$' .cache/markdown-trace.log
grep -q 'trigger=press .*creates=0 deletes=0 .*texts=1 .*markdown_bytes=17$' .cache/markdown-trace.log
grep -q 'trigger=press .*markdown_bytes=29[0-9][0-9]$' .cache/markdown-trace.log

echo "== material updates =="
"$app" --headless --trace --tsx tests/compat/Material.tsx --press-id change --press-id change \
  --expect-layer 'surface backdropChanges 1' 2>.cache/material-trace.log
for items in 1 0; do
  grep -q "trigger=press .*items=$items creates=0 deletes=0 frames=0 texts=0 outer_layout=false" .cache/material-trace.log
done

echo "== performance trace =="
"$app" --headless --trace --tsx examples/Counter.tsx --press "Increment (+1)" --expect-text "Count: 1" 2>.cache/trace.log
grep -q 'commit=1 .*trigger=initial .*layout_us=' .cache/trace.log
grep -q 'commit=2 .*trigger=press .*creates=0 ' .cache/trace.log
if grep -q 'mount=' .cache/trace.log; then exit 1; fi
"$app" --bench examples/Showcase.tsx --trace 2>.cache/list-trace.log
test "$(grep -c 'trigger=scroll .*outer_layout=false' .cache/list-trace.log)" -eq 100

echo "== offscreen AppKit =="
"$ZIG" build smoke

echo "== detach editor during scroll and close with a pending wheel gesture =="
"$app" --smoke-test --tsx tests/compat/EditorDetach.tsx --wheel-id "page drag 0 60" \
  --press-id toggle --expect-text removed --press-id toggle --expect-text mounted --wheel-id "page drag 0 30"

echo "== offscreen input, including autoFocus =="
"$app" --smoke-test --tsx tests/compat/Input.tsx --focus-id query --fill-id 'query abc' \
  --expect-input 'query ABC' --submit-id query --expect-text 'find ABC' --blur-id query --expect-text idle

echo "== offscreen controls, accessibility and private desktop services =="
"$app" --smoke-test --tsx tests/compat/Slider.tsx --slide "seek track 0.3 move 0.5 move 0.51 release" \
  --expect-text "Seek 50 changes 2" --slide "pair end 0.52 move 0.42 release" --expect-text "End 40,50 count 2" \
  --slide "pair key_start end" --slide "pair key_end right" --slide "volume track 0.6666666667 release" \
  --expect-text "End 100 count 5" --slide "fixed track 0.4 move 0.9 release" --expect-frame "fill:fixed 0 0 60 4"
"$app" --smoke-test --tsx tests/compat/Choices.tsx --expect-label "track 当前模式 a" --expect-label "b Option b" \
  --focus-id a --key down --key right \
  --expect-label "track 当前模式 b" --expect-text "Selected b calls 0" --expect-frame "indicator:track 56 2 40 28" \
  --focus-id radio-b --key down --expect-text "Selected a calls 1" --key up --expect-text "Selected b calls 2"
"$app" --smoke-test --tsx tests/compat/Displays.tsx --expect-text connected \
  --display 1280x720 --expect-text "corner 1056,536" --display none --expect-text offline
"$app" --smoke-test --tsx tests/compat/Environment.tsx --reduce-motion on --screen-reader on \
  --expect-text "still 2 reader 2" --expect-frame "tile 0 0 32 16"
"$app" --smoke-test --tsx tests/compat/Picker/App.tsx --pick-file tests/compat/Picker/samples/資料.txt \
  --pick-file tests/compat/Picker/samples/image.tif --await-native 4000 --expect-text "picker passed"
"$app" --smoke-test --tsx tests/compat/DesktopServices/App.tsx --await-native 2500 --expect-text "services passed"

echo "== offscreen AppKit shortcut matching =="
"$app" --smoke-test --tsx tests/compat/Keymap.tsx \
  --key 1 --repeat-key 1 --expect-text 1 --key alt+down --repeat-key alt+down --expect-text 3 \
  --key mod+shift+d --expect-text Mod+Shift+D --focus-id q --key 1 --expect-text 3 \
  --key cmd+f --key enter --expect-text next --key shift+enter --expect-text previous \
  --key escape --key enter --expect-text closed --blur-id q --key escape --expect-text fallback

echo "== offscreen desktop scene =="
"$app" --smoke-test --tsx tests/compat/DesktopWindow.tsx --viewport 800x600 \
  --expect-text 'main 800x600 48' --expect-window-title Studio --press-id rename --expect-window-title Project

echo "== smoke (QuickJS) =="
./zig-out/bin/mini-nsh-zig --js examples/counter.js --smoke-test

echo "== smoke (TSX) =="
./zig-out/bin/mini-nsh-zig --tsx examples/Counter.tsx --dump-js >/dev/null 2>&1
./zig-out/bin/mini-nsh-zig --tsx examples/Counter.tsx --smoke-test
./zig-out/bin/mini-nsh-zig --tsx examples/Tasks.tsx --dump-js >/dev/null 2>&1
./zig-out/bin/mini-nsh-zig --tsx examples/Tasks.tsx --smoke-test
./zig-out/bin/mini-nsh-zig --tsx examples/Showcase.tsx --dump-js >/dev/null 2>&1
mkdir -p .cache
shot=$(mktemp .cache/showcase.XXXXXX)
trap 'rm -f "$shot"' EXIT
"$app" --trace --tsx examples/Showcase.tsx --press "Open Overlay" --expect-text "Close Overlay" --screenshot "$shot" 2>.cache/native-trace.log
grep -q 'mount=2 backend=offscreen queue_us=.* mount_us=' .cache/native-trace.log
grep -Eq 'mount_work=1 setup_us=[0-9]+ finish_us=[0-9]+ .*create_count=[1-9][0-9]* .*slowest=[a-z_]+ node=[0-9]+ peak_us=[0-9]+' .cache/native-trace.log
python3 - <<'PY'
import re
from pathlib import Path
lines = Path(".cache/native-trace.log").read_text().splitlines()
for index in (1, 2):
    commit, = [line for line in lines if f"[trace] commit={index} " in line]
    work, = [line for line in lines if f"[trace] mount_work={index} " in line]
    assert sum(map(int, re.findall(r"_count=(\d+)", work))) == int(re.search(r" items=(\d+)", commit)[1])
PY
grep -Eq 'snapshot=2 backend=offscreen display_us=[0-9]+ bitmap_us=[0-9]+ png_us=[0-9]+' .cache/native-trace.log
if grep -Eq 'display_tick=|ca_complete=' .cache/native-trace.log; then exit 1; fi
test -s "$shot"

echo "== threaded macOS startup without activation =="
"$app" --headless --trace --tsx tests/compat/InputArea.tsx --await-first-mount 5000 2>.cache/first-mount.log
grep -Eq 'threaded_first_mount_us=[1-9][0-9]* initial_items=[1-9]' .cache/first-mount.log
grep -q 'mount=1 backend=offscreen' .cache/first-mount.log
if grep -Eq 'display_tick=|ca_complete=' .cache/first-mount.log; then exit 1; fi
if "$app" --headless --tsx examples/Counter.tsx --await-first-mount 5000 --press Invalid 2>.cache/first-conflict.log; then exit 1; fi
grep -q 'ConflictingTestOptions' .cache/first-conflict.log

echo "== observe the offscreen editor on the watcher thread =="
"$app" --headless --tsx tests/compat/Editor.tsx --watch \
  --watch-editor '[{"text":"A🍎\n行","edit":{"select":[0,0],"insert":"晚安 "}},{"text":"晚安 A🍎\n行"}]' \
  2>.cache/watch-editor.log
grep -q 'watch_editor=2 generation=0 overlay=false' .cache/watch-editor.log
if "$app" --headless --tsx tests/compat/Editor.tsx --watch-editor '[{"text":"x"}]' 2>.cache/watch-conflict.log; then exit 1; fi
grep -q 'ConflictingTestOptions' .cache/watch-conflict.log

"$app" --headless --tsx tests/compat/Accessibility.tsx --watch --test-http-port 12345 \
  --watch-editor '[{"inputLabel":"Name","text":"","showing":"Closed","edit":{"insert":"桜"}},{"inputLabel":"Name","text":"桜"}]' \
  2>.cache/watch-input.log
grep -q 'watch_editor=2 generation=0 overlay=false' .cache/watch-input.log
if "$app" --headless --tsx examples/Counter.tsx --await-first-mount 5000 --test-http-port 12345 2>.cache/port-conflict.log; then exit 1; fi
grep -q 'ConflictingTestOptions' .cache/port-conflict.log

if [[ -n "${MYMD_PLUGIN:-}" ]]; then
  echo "== original mymd notebook and reload =="
  python3 scripts/mymd_safety.py "$MYMD_PLUGIN" --notebook --json .cache/mymd-notebook.json
fi

if [[ -n "${LIVLIV_PLUGIN:-}" ]]; then
  echo "== overlapping model resources and offscreen GPU release =="
  python3 scripts/avatar_selection.py --framework "$LIVLIV_PLUGIN" --studio "${LIVLIV_ROOT:-../livliv-nsh}"
  python3 scripts/studio_reload.py "$LIVLIV_PLUGIN" --studio "${LIVLIV_ROOT:-../livliv-nsh}"
fi

if [[ -n "${SAKURA_PLUGIN:-}" ]]; then
  echo "== original Sakura history, live reload and streaming =="
  python3 scripts/sakura_acceptance.py "${NSH_ZIG_PLUGIN:?set NSH_ZIG_PLUGIN}" "$SAKURA_PLUGIN" \
    "${LIVLIV_PLUGIN:?set LIVLIV_PLUGIN}" "${SAKURA_LIBRARY:-../sakura/native-zig/zig-out/lib/libsakura_native.dylib}" \
    --framework --json .cache/sakura-acceptance.json
fi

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
