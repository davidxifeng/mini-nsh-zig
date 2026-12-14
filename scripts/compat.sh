#!/usr/bin/env bash
# Exercise the same public contract through source loading and packaged NSHB.
# The CLI is always in headless mode for UI steps, including negative checks.
set -euo pipefail
cd "$(dirname "$0")/.."
app=${MINI_NSH_BIN:-./zig-out/bin/mini-nsh-zig}
mkdir -p .cache
tmp=$(mktemp -d .cache/compat.XXXXXX)
trap 'rm -rf "$tmp"' EXIT

run_case() {
  local file=$1
  shift
  echo "== compatibility $file =="
  "$app" --headless --tsx "$file" "$@"
  "$app" --compile "$file" -o "$tmp/app.nshbc"
  "$app" --headless --bytecode "$tmp/app.nshbc" "$@"
}

run_case tests/compat/AudioDenied/App.tsx --test-audio --expect-text 'denied 2'
run_case tests/compat/Audio/App.tsx --test-audio --await-native 3000 --expect-text 'playing/0/2' --expect-text '+-L2' \
  --advance-ms 250 --expect-text 'playing/0.25/2' --expect-text 'owned 0.25' --expect-text 'attached 1' --press-id unmount --press-id pause --advance-ms 1000 --expect-text 'paused/0.25/2' \
  --press-id seek --expect-text 'paused/1/2' --press-id play --advance-ms 250 --expect-text 'playing/1.5/2' \
  --advance-ms 250 --expect-text 'ended/2/2' --expect-text '+-L2E' --press-id loop --advance-ms 1250 \
  --expect-text 'playing/0.5/2' --expect-text '+-L2E' --press-id dispose --advance-ms 750 \
  --expect-text 'idle/0.5/2' --expect-absent leak --press-id inspect --expect-text 'owner idle' --expect-text 'owned 0.25' --expect-text 'attached 1'

echo "== static imports, no evaluation =="
mkdir "$tmp/imports"
cat >"$tmp/imports/App.js" <<'JS'
import * as all from "./index.js";
import { good as ok } from "./index.js";
import { signal } from "nsh";
throw Error("unexpected evaluation");
JS
echo 'export const good = 1, ambiguous = 2;' >"$tmp/imports/one.js"
echo 'export const ambiguous = 3;' >"$tmp/imports/two.js"
echo 'export * from "./one.js"; export * from "./two.js";' >"$tmp/imports/index.js"
"$app" --check-imports "$tmp/imports/App.js"
cat >>"$tmp/imports/App.js" <<'JS'
import { ambiguous } from "./index.js";
export { unknown as alias } from "./one.js";
import { missing } from "nsh";
JS
if "$app" --check-imports "$tmp/imports/App.js" 2>"$tmp/imports.err"; then exit 1; fi
grep -q "ambiguous export 'ambiguous' from 'index.js'" "$tmp/imports.err"
grep -q "missing export 'unknown' from 'one.js'" "$tmp/imports.err"
grep -q "missing export 'missing' from 'nsh'" "$tmp/imports.err"
grep -q '3 binding errors' "$tmp/imports.err"

run_case tests/compat/EditorSearch/App.tsx --viewport 360x260 --expect-text '3/null' \
  --editor 'code {"match":3}' --press-id next --expect-text '3/0' --editor 'code {"selection":[3,5]}' \
  --press-id ask --expect-text 'query FÉ' --press-id prev --expect-text '3/2' \
  --press-id one --editor 'code {"expect":"🍎 FÉ fé fête\nQ 12 and 34","selection":[3,5]}' \
  --expect-text '2/0' --press-id digits --expect-text '2/null' --press-id all \
  --expect-text 'replaced 2' --editor 'code {"expect":"🍎 FÉ fé fête\nQ 2-1 and 4-3"}' \
  --press-id undo --editor 'code {"expect":"🍎 FÉ fé fête\nQ 12 and 34"}' \
  --press-id bad --expect-text invalid --editor 'code {"select":[0,8]}' --press-id scope --expect-text '1/null' \
  --press-id next --editor 'code {"selection":[6,8]}' --press-id cut --await-native 2500 \
  --editor 'code {"expect":"🍎 FÉ  fête\nQ 12 and 34"}' --expect-text '0/null' \
  --press-id paste --await-native 2500 --editor 'code {"expect":"🍎 FÉ fé fête\nQ 12 and 34"}' \
  --editor 'code {"select":[0,2]}' --press-id copy --await-native 2500 \
  --editor 'code {"select":[3,5]}' --press-id paste --await-native 2500 \
  --editor 'code {"expect":"🍎 🍎 fé fête\nQ 12 and 34"}'
run_case tests/compat/Outlines.tsx --viewport 240x200 \
  --expect-frame 'field 0 0 100 36' --expect-layer 'field outlineWidth 0' \
  --focus-id field --expect-layer 'field outlineWidth 2' --expect-layer 'field outlineRed 1' \
  --expect-layer 'field outlineX 1' --expect-layer 'field outlineSize 98' --expect-layer 'field clipped 1' \
  --expect-frame 'toggle 0 36 80 32' --expect-layer 'toggle outlineWidth 2' --expect-layer 'toggle outlineX 1' \
  --expect-layer 'toggle outlineRed 1' --hover 'toggle enter' --expect-layer 'toggle outlineWidth 4' \
  --expect-layer 'toggle outlineDash 12' --hover 'toggle leave' --expect-layer 'toggle outlineWidth 2' \
  --focus-id toggle --key space --expect-layer 'toggle outlineWidth 0' --focus-id field --expect-layer 'field outlineX -3' \
  --expect-layer 'field outlineSize 146' --expect-layer 'field clipped 0' --blur-id field \
  --expect-layer 'field outlineWidth 0' --expect-layer 'field clipped 1' --expect-frame 'field 0 0 140 36'
run_case tests/compat/NativeGestures.tsx --trackpad-id "photo pinch start 0.5 20 20" \
  --expect-text 'values p1' --expect-prop 'photo pinch scale=3' --trackpad-id "raw pinch move 0.5 0 0" \
  --trackpad-id "raw pinch end 0 0 0" --expect-text 'values p1P2.25' --expect-prop 'photo pinch scale=4.5' \
  --trackpad-id "photo rotation start 0 20 20" --trackpad-id "photo rotation move 15 20 20" \
  --expect-animated 'photo rotate 60' --trackpad-id "photo rotation end 0 20 20" --expect-text 'values p1P2.25r0R15' \
  --trackpad-id 'child pinch start 0.25 10 8' --expect-text 'raw start 0.25 10,98' \
  --trackpad-id 'child pinch end 0 20 6' --expect-text 'raw end 0 20,96' \
  --trackpad-id 'photo rotation start 5 0 0' --press-id stop --expect-text 'values p1P2.25r0R15r0R5'
run_case tests/compat/NativeGestures.tsx --touch "tick start id:drag 10 20" --touch "tick move 18 20" \
  --expect-prop 'drag pan x=2 y=5' --touch "tick move 26 24" --expect-text 'pan start 0 10 5' \
  --expect-animated 'drag translateX 18' --expect-animated 'drag translateY 9' --touch "tick end 34 28" \
  --expect-text 'pan end 24 26 13 500' --expect-prop 'drag pan x=26 y=13'
run_case tests/compat/NativeGestures.tsx --touch "tick start id:drag 30 20" --touch "tick move 56 20" --touch "tick end" \
  --touch "tick start id:drag 10 20" --touch "tick move 16 36" --touch "tick end" --expect-prop 'drag pan x=2 y=5' \
  --touch "tick start id:drag 10 20" --touch "tick move 26 20" --touch "tick cancel" --expect-text 'pan cancel 16 18 5 500'
run_case tests/compat/HardwareKeys.tsx --key left --expect-text 'keys DU' \
  --focus-id target --key shift+a --expect-text 'keys DUA/KeyA+DApU' \
  --repeat-key enter --expect-text 'keys DUA/KeyA+DApUEnter/EnterR' \
  --blur-id target --focus-id field --key a --key backspace --key f4 --expect-text 'keys DUA/KeyA+DApUEnter/EnterRDU'
run_case tests/compat/HardwareKeys.tsx --focus-id capture --key enter --key tab --key mod+k --key a \
  --expect-text 'keys YDUYDUYDUNDU' --press-id all --key space --key cmd+q --expect-text 'keys YDUYDUYDUNDUYDUNDU' \
  --press-id text --key shift+b --expect-input "search B" --expect-text 'keys YDUYDUYDUNDUYDUNDUYD' \
  --key x --expect-text 'keys YDUYDUYDUNDUYDUNDUYD'
run_case tests/compat/AccessibleGroups.tsx --viewport 340x260 \
  --expect-accessibility 'details {"role":"AXGroup","label":"Choose first","element":true,"children":1}' \
  --expect-accessibility 'orb {"role":"AXButton","focusable":true,"label":"Voice assistant","children":0}' \
  --expect-accessibility 'disable {"element":false}' \
  --focus-id orb --key space --expect-text 'focused 1' --key enter --expect-text 'focused 2' \
  --expect-accessibility 'details {"label":"Choose next"}' --blur-id orb --expect-text 'blurred 2' \
  --press-id disable --expect-accessibility 'orb {"focusable":false}' \
  --expect-accessibility 'details {"element":false}' --press-id disable \
  --expect-accessibility 'details {"element":true,"children":1}' --expect-accessibility 'orb {"focusable":true}'
run_case tests/compat/RevealRef.tsx --viewport 320x400 --reduce-motion off \
  --press-id animate --expect-layer "inner offsetY 0" --advance-ms 150 --expect-layer "inner offsetY 140" \
  --advance-ms 150 --expect-offset "inner 160" --expect-offset "outer 130" --expect-hit "item 10 10" \
  --press-id center --expect-offset "inner 130" --expect-offset "outer 140" --expect-hit "item 10 60" \
  --press-id end --expect-offset "inner 250" --expect-offset "outer 210" \
  --press-id order --expect-offset "inner 160" --expect-offset "outer 160" \
  --press-id side --expect-layer "strip offsetX 100" --press-id align --expect-layer "strip offsetX 135" \
  --press-id zoomed --expect-layer "zoom offsetY 100" \
  --reduce-motion on --press-id end --press-id animate --expect-layer "outer offsetY 160" --expect-layer "inner offsetY 160"
run_case tests/compat/ListSelectionGap.tsx --viewport 480x520 --select-text 'k1 10 🌸!' \
  --scroll-id 'list 1500' --editor 'k51 {"extendTo":5}' --expect-no-id k45 \
  --expect-text 'k1/10/k51/5/"🌸!\n\nitem 46\nitem 47\nitem 48\nitem 49\nitem 50\nitem "' \
  --editor 'area {"selectionText":"🌸!\n\nitem 46\nitem 47\nitem 48\nitem 49\nitem 50\nitem "}' \
  --scroll-id 'list 2400' --expect-no-id k50 --expect-text 'k1/10/k51/5/"🌸!\n\nitem "' \
  --editor 'area {"selectionText":"🌸!\n\nitem "}' --editor 'area {"clearSelection":true}' \
  --expect-no-id k1 --expect-no-id k51
run_case tests/compat/ListSelection.tsx --viewport 300x240 --select-text 'k1 1 🌸' --expect-text 'k1/1/k1/3' \
  --editor 'k0 {"extendTo":0}' --expect-text 'k1/1/k0/0' --editor 'list {"selectionText":"A🌸\nA"}' \
  --scroll-id 'list 1500' --editor 'k51 {"extendTo":5}' --expect-text 'k1/1/k51/5' \
  --scroll-id 'list 2400' --expect-id k1 --expect-id k51 --expect-no-id k0 --expect-no-id k50 \
  --editor 'list {"clearSelection":true}' --expect-text clear --expect-no-id k1 --expect-no-id k51
run_case tests/compat/ExprFold.tsx --expect-text 1/1/true --press-id inc --expect-text 2/2/true
run_case tests/compat/DynamicHandler.tsx --press Run --expect-text "0 calls" --press Toggle --press Run --expect-text "1 calls" --press Toggle --press Run --expect-text "1 calls"
run_case tests/compat/SelectionEvents.tsx --viewport 240x240 \
  --expect-text idle --select-text $'card 1 🌸\nbe' --expect-text "1 🌸/be 1 row10@1 row11@2 true false" \
  --select-text $'card 1 🌸\nbe' --expect-text "1 🌸/be 1 row10@1 row11@2 true false" \
  --editor 'card {"dragText":[230,34,-2,10]}' --expect-text "3 A🌸/beta 0 row11@4 row10@0 true true" \
  --press-id clear --expect-text "empty 4" --select-text 'card 0 A' \
  --press-id toggle --expect-no-id card --press-id toggle --select-text 'card 0 A' \
  --expect-text "6 A 0 row10@0 row10@1 true false"
run_case tests/compat/SelectionArea.tsx --viewport 320x360 \
  --press-id all --editor 'card {"selectionText":"one🌸\n\n桜two\nalpha\tbeta"}' \
  --press-id otherClear --editor 'card {"selectionText":"one🌸\n\n桜two\nalpha\tbeta"}' \
  --press-id clear --editor 'card {"selectionText":""}' \
  --editor 'card {"selectionEnabled":true,"selectAll":true,"selectionText":"one🌸\n\n桜two\nalpha\tbeta"}' \
  --editor 'skip {"selectionEnabled":false}' --select-text $'card 3 🌸\n\n桜' \
  --editor 'card {"dragText":[-5,12,315,43],"selectionText":"one🌸\n\n桜two"}' \
  --editor 'card {"dragText":[315,43,-5,12],"selectionText":"one🌸\n\n桜two"}' \
  --press-id toggle --editor 'first {"selectionEnabled":false,"selectionText":""}' \
  --press-id toggle --editor 'card {"selectionText":""}' --select-text 'first 3 🌸' \
  --select-text 'single 4 🍎' --select-text 'other 0 Other' \
  --select-text $'blocks 6 block\n\nNext' --editor 'blocks {"selectionText":"block\n\nNext"}' \
  --select-text $'stream 4 age\ntwo' --press-id append --editor 'stream {"selectionText":"age\ntwo"}' \
  --press-id replace --editor 'stream {"selectionText":""}'
run_case tests/compat/NestedText.tsx --viewport 320x200 \
  --expect-text '声🌸桜音' --expect-text '0 （読む）!' \
  --editor 'caption {"expect":"声🌸桜音","span":{"at":2,"color":"#ff0000","fontSize":18,"alignment":"center"}}' \
  --editor 'caption {"span":{"at":3,"color":"#00ff00"}}' \
  --editor 'conditional {"expect":"声🌸桜音","span":{"at":3,"bold":false}}' \
  --editor 'note {"span":{"at":3,"fontSize":14,"letterSpacing":1,"bold":false,"italic":true,"color":"#00ff00"}}' \
  --editor 'note {"span":{"at":6,"fontSize":18,"bold":true}}' --press-id next \
  --editor 'caption {"span":{"at":3,"color":"#ff0000"}}' --editor 'caption {"span":{"at":4,"color":"#00ff00"}}' \
  --editor 'conditional {"span":{"at":3,"bold":true}}' --press-id next \
  --editor 'conditional {"expect":"声🌸桜音","span":{"at":4,"bold":true}}' --press-id next \
  --editor 'conditional {"expect":"声🌸桜音","span":{"at":4,"bold":false}}'
# Glass appeared on macOS 26. The public interactive setter arrived in 27.
mac_major=$(sw_vers -productVersion | cut -d. -f1)
glass=$((mac_major >= 26))
interactive=$((mac_major >= 27))
run_case tests/compat/Material.tsx --expect-prop 'surface macos.backdrop material=popover' \
  --expect-layer 'surface glass 0' --expect-layer 'surface blendMode 14' \
  --press-id restyle --expect-layer 'surface backdropWidth 120' --expect-layer 'surface backdropChanges 1' \
  --press-id change --expect-prop 'surface macos.backdrop material=sidebar blending=behindWindow state=inactive' \
  --expect-layer 'surface backdropChanges 1' --press-id clear --expect-no-prop 'surface macos.backdrop' \
  --expect-layer 'surface blendMode 0' --expect-layer "surface glass $glass" --expect-layer 'surface material 0' \
  --press-id reset --expect-prop 'surface macos.backdrop material=popover' --expect-layer 'surface glass 0'
run_case tests/compat/Backdrop.tsx --viewport 300x230 \
  --expect-layer "plain material 1" --expect-layer "plain backdropRadius 8" --expect-layer "plain backdropWidth 148" \
  --expect-layer "panel glass $glass" --expect-layer "panel material $((1-glass))" \
  --expect-layer "panel glassTintRed $((2*glass-1))" --expect-layer "panel glassInteractive 0" \
  --expect-layer "panel backdropWidth 180" --expect-layer "panel backdropRadius 10" \
  --expect-layer "panel backgroundRed 1" --expect-hit "child 10 10" --click "10 10" --expect-text "Presses 10" \
  --press-id next --expect-layer "panel glass $((2*glass))" --expect-layer "panel glassTintRed -1" \
  --expect-layer "panel glassInteractive $interactive" --expect-layer "panel backdropChanges 1" \
  --expect-layer "panel backdropWidth 220" --expect-layer "panel backdropRadius 16" \
  --expect-hit "panel 140 80" --click "140 80" --expect-text "Presses 11" \
  --press-id next --expect-layer "panel material 1" --expect-layer "panel glass 0" \
  --expect-layer "panel backdropChanges $((1+glass))" --expect-layer "panel backdropWidth 220" \
  --press-id next --expect-layer "plain material 0" --expect-layer "panel material 0" \
  --expect-layer "panel backdropWidth 0" --expect-layer "panel backgroundRed 1" \
  --press-id next --expect-layer "panel glass $glass" --expect-layer "panel backdropChanges 1"
run_case tests/compat/Filters.tsx --reduce-motion off --viewport 240x180 \
  --press-id back --expect-style 'panel backdropFilter blur(10)' --expect-layer 'panel blur 6' \
  --press-id front --expect-style 'panel backdropFilter blur(10)' --expect-layer 'panel filterCount 0' \
  --expect-layer 'tile filterCount 0' --press-id next --advance-ms 100 --expect-layer 'tile blur 4' \
  --press-id next --expect-layer 'tile filterCount 7' --expect-layer 'tile blur 2' \
  --expect-layer 'tile dropRadius 4' --expect-layer 'tile dropRed 0' --expect-layer 'tile dropAlpha 1' \
  --press-id color --expect-layer 'tile dropRed 1' --expect-layer 'tile dropAlpha 0.50196' \
  --press-id next --expect-layer 'tile filterCount 8' --expect-layer 'tile dropAlpha 0' \
  --press-id next --expect-layer 'tile filterCount 1' --expect-layer 'tile blur 4' \
  --press-id next --advance-ms 100 --expect-layer 'tile blur 2' --reduce-motion on --expect-layer 'tile filterCount 0'
run_case tests/compat/Gradients.tsx --viewport 200x260 \
  --expect-style 'polar backgroundColor #d5867980' --expect-style 'polar borderColor #00ff00ff' \
  --expect-layer 'stripe gradientEndX 1' --expect-layer 'stripe maskStops 2' \
  --expect-layer 'stripe gradientRed 0' --expect-layer 'override gradients 0' \
  --expect-layer 'wash gradients 1' --expect-layer 'wash gradientEndY 1' --expect-layer 'wash gradientRed 1' \
  --expect-layer 'line gradientStops 3' --expect-layer 'line gradientEndX 1' --expect-layer 'line gradientRed 0' \
  --expect-layer 'stack gradients 2' --expect-layer 'stack gradientStops 3' \
  --expect-layer 'angle gradientEndX 0.58257' --expect-layer 'angle gradientEndY 1.41743' \
  --expect-layer 'tiles gradientStops 8' --expect-layer 'tiles maskStops 2' --expect-layer 'tiles clipWidth -1' \
  --expect-layer 'current backgroundRed 0' --expect-style 'current borderColor #00ff0080' \
  --expect-style 'mixed backgroundColor #008080ff' --expect-style 'ink backgroundColor #00ff00ff' \
  --press-id next --expect-layer 'current backgroundRed 1' --expect-style 'current borderColor #ff000080' \
  --expect-layer 'stripe gradientRed 1' --expect-layer 'override radial 1' \
  --expect-style 'mixed backgroundColor #800080ff' --expect-style 'ink backgroundColor #ff0000ff' \
  --expect-layer 'line gradientWidth 100' --expect-layer 'line gradientRed 1' \
  --expect-layer 'tiles radial 1' --expect-layer 'tiles gradientEndX 0.8' --expect-layer 'tiles maskStops 2' --expect-layer 'tiles clipWidth 90' \
  --press-id next --expect-layer 'wash gradients 0' --expect-layer 'stack gradients 2' \
  --expect-layer 'stripe gradients 0' --expect-layer 'stripe maskStops 2' \
  --expect-layer 'tiles conic 1' --expect-layer 'tiles gradientEndX 0.75' --expect-layer 'tiles gradientEndY 0.75' \
  --expect-layer 'tiles maskStops 0' --expect-layer 'tiles clipWidth -1'
run_case tests/compat/ClipPath.tsx --reduce-motion off --viewport 240x180 \
  --expect-layer "panel clipWidth 20" --expect-hit "behind 1 1" --expect-hit "child 10 20" --expect-hit "behind 30 20" \
  --press-id next --advance-ms 100 --expect-layer "panel clipWidth 60" --expect-hit "child 30 20" --expect-hit "behind 70 20" \
  --press-id resize --expect-layer "panel clipWidth 96" --advance-ms 100 --expect-layer "panel clipWidth 160" \
  --press-id next --expect-layer "panel clipWidth -1" --expect-hit "child 1 1" --press-id next --expect-layer "panel clipWidth 32" \
  --press-id next --advance-ms 40 --reduce-motion on --expect-layer "panel clipWidth 160"
run_case tests/compat/Transitions.tsx --reduce-motion off \
  --expect-style "classSpring transitionTimingFunction spring(200, 15, 2)" --expect-style "classSpring transitionProperty shape" \
  --expect-layer "fade transitioning 0" --press-id change --expect-layer "fade opacity 1" \
  --expect-layer "fade width 120" --expect-layer "fade backgroundRed 1" --expect-layer "instant opacity 0.25" \
  --expect-layer "ring opacity 0.5" --advance-ms 10 --expect-layer "ring radius 0" \
  --advance-ms 40 --expect-layer "fade opacity 0.8" --expect-layer "ring backgroundRed 0.5" \
  --expect-layer "utility opacity 0.5" --expect-layer "utility radius 10" \
  --expect-layer "ring radius 8" --press-id change --expect-layer "fade opacity 0.8" \
  --advance-ms 50 --expect-layer "fade opacity 0.85" --expect-layer "ring radius 4" \
  --press-id timer --advance-ms 75 --expect-layer "late opacity 0.5" \
  --advance-ms 75 --expect-layer "fade opacity 1" --expect-layer "fade transitioning 0" \
  --advance-ms 4000 --press-id change --advance-ms 300 --expect-layer "spring radius 11.244" \
  --advance-ms 4000 --expect-layer "spring radius 10" --expect-layer "spring transitioning 0" \
  --press-id change --advance-ms 50 --reduce-motion on --expect-layer "fade opacity 1" \
  --expect-layer "ring radius 0" --expect-layer "spring transitioning 0" \
  --press-id change --expect-layer "fade opacity 0.2" --expect-layer "spring radius 10"
run_case tests/compat/Borders.tsx --viewport 220x320 \
  --expect-layer 'panel borderParts 3' --expect-layer 'panel borderTop 4' --expect-layer 'panel borderRight 6' \
  --expect-layer 'panel borderBottom 8' --expect-layer 'panel borderLeft 12' --expect-frame 'inside 12 4 122 12' \
  --expect-frame 'inner 6 0 134 12' --expect-layer 'strip borderParts 2' --expect-layer 'strip borderBottom 4' \
  --expect-layer 'plain borderLeft 0' --expect-layer 'quote contentX 12' --expect-layer 'quote contentWidth 146' \
  --expect-layer 'entry contentX 11' --expect-layer 'entry contentWidth 148' --expect-frame 'parent:row-0 6 3 152 20' \
  --expect-layer 'custom cornerFill 1' --expect-layer 'custom borderLeft 5' --expect-layer 'custom borderDash 6' \
  --expect-layer 'curve continuous 1' --expect-style 'custom borderTopLeftRadius 10' \
  --press-id change --expect-layer 'custom borderRight 5' --expect-layer 'custom borderDash 0.002' \
  --expect-layer 'curve continuous 0' --expect-style 'custom borderTopRightRadius 10' --expect-layer 'panel borderParts 2' --expect-frame 'inside 0 4 134 12' \
  --expect-layer 'quote contentX 8' --expect-layer 'quote contentWidth 150' \
  --press-id change --expect-layer 'panel borderParts 3'
run_case tests/compat/Grid.tsx --viewport 260x200 \
  --expect-frame 'span 40 0 200 30' --expect-frame 'wide 0 30 260 30' --expect-frame 'middle 80 0 80 40' \
  --press-id toggle --expect-frame 'span 60 0 180 30' --press-id toggle --expect-frame 'span 40 0 200 30'
run_case tests/compat/Direction.tsx --viewport 220x120 \
  --expect-frame 'flow 10 0 30 20' --expect-frame 'edge 10 0 20 20' --expect-frame 'pinned 4 0 30 20' \
  --press-id flip --expect-frame 'flow 160 0 30 20' --expect-frame 'edge 170 0 20 20' \
  --expect-frame 'pinned 4 0 30 20' --press-id flip --expect-frame 'flow 10 0 30 20' --expect-frame 'edge 10 0 20 20'
run_case tests/compat/BoxSizing.tsx --viewport 240x240 \
  --expect-frame 'box 0 100 100 70' --expect-frame 'second 5 23 10 10' \
  --expect-layer 'line contentX 16' --expect-layer 'line contentWidth 124' \
  --expect-layer 'field contentX 9' --expect-layer 'field contentWidth 123' \
  --press-id resize --expect-layer 'line contentX 20' --expect-layer 'line contentWidth 120' \
  --expect-layer 'field contentX 11' --expect-layer 'field contentWidth 119'
run_case tests/compat/Shadows.tsx --viewport 300x340 \
  --expect-layer 'card shadows 2' --expect-layer 'card insets 1' --expect-layer 'card shadowAttached 1' \
  --expect-layer 'card shadowBlur 6' --expect-layer 'card shadowRed 1' --expect-layer 'card shadowOpacity 0.502' \
  --expect-layer 'card shadowX 4' --expect-layer 'card shadowY -6' --expect-layer 'card shadowWidth 106' \
  --expect-layer 'card clipped 1' --expect-layer 'card insetBlur 4' --expect-layer 'card shadowMask 0' \
  --expect-layer 'static shadows 3' --expect-layer 'static shadowWidth 92' --expect-layer 'static shadowMask 1' \
  --expect-layer 'array shadowRed 0' --expect-layer 'array shadowWidth 98' --expect-layer 'array insetBlur 5' \
  --expect-layer 'plain textShadowRadius 4' --expect-layer 'plain textShadowAlpha 0.267' --expect-layer 'runs textShadowRadius 8' \
  --press-id next --expect-layer 'plain textShadowAlpha 0' --expect-layer 'runs textShadowAlpha 0' --expect-layer 'card shadowWidth 126' --expect-layer 'card shadowMask 1' \
  --expect-layer 'array shadowRed 1' --press-id next --expect-layer 'array shadows 0' --expect-layer 'array insets 0' \
  --expect-layer 'card shadows 0' --expect-layer 'card insets 0' --press-id next --expect-layer 'card shadowAttached 1'
run_case tests/compat/Stacking.tsx --viewport 240x240 \
  --expect-hit 'b 20 20' --expect-hit 'top 20 100' --click '20 20' --expect-text b \
  --focus-id a --expect-text focused --press-id raise --expect-text focused \
  --expect-hit 'a 20 20' --click '20 20' --expect-text a --press-id reset \
  --expect-hit 'b 20 20' --press-id raise --press-id lower --expect-hit 'b 20 20' \
  --expect-frame 'a 0 0 100 70' --expect-hit 'top 20 100'
run_case tests/compat/Overflow.tsx --viewport 240x240 \
  --expect-layer 'box clipped 1' --expect-frame 'child 0 0 120 40' --expect-layer 'rounded clipped 0' \
  --expect-layer 'static clipped 1' --expect-layer 'utility clipped 1' --expect-layer 'viewport clipped 1' \
  --expect-layer 'hidden hidden 1' --expect-layer 'cursor crosshair 0' --press-id toggle \
  --expect-layer 'hidden hidden 0' --expect-layer 'cursor crosshair 1' --expect-layer 'box clipped 0' --expect-layer 'utility clipped 0' \
  --expect-frame 'child 0 0 120 40' --press-id toggle --expect-layer 'box clipped 1' --expect-layer 'utility clipped 1'
run_case tests/compat/FlexLines.tsx --viewport 320x240 \
  --expect-frame 'first 0 0 48 20' --expect-frame 'second 52 0 48 20' --expect-frame 'third 0 24 48 20' \
  --expect-frame 'short 100 15 20 10' --expect-frame 'tall 80 0 20 25' --expect-frame 'top 60 0 20 10' \
  --expect-frame 'reverse 0 20 80 20' --press-id next --expect-frame 'first 0 24 48 20' \
  --expect-frame 'third 0 0 48 20' --press-id next --expect-frame 'third 104 0 48 20' \
  --press-id next --expect-frame 'third 0 24 48 20'
run_case tests/compat/ClassList.tsx --viewport 360x320 \
  --expect-frame 'toggled 0 0 40 20' --expect-style 'toggled opacity 0.5' --expect-style 'toggled backgroundColor #00000000' \
  --expect-frame 'spread 0 20 40 20' --expect-style 'spread backgroundColor #fb2c36ff' \
  --expect-style 'inline backgroundColor #123456ff' --expect-style 'inline opacity 1' --expect-style 'trigger backgroundColor #fb2c36ff' \
  --hover 'trigger enter' --expect-style 'trigger backgroundColor #2b7fffff' --hover 'trigger leave' \
  --expect-style 'field opacity 0.5' --expect-style 'toggle backgroundColor #fb2c36ff' --press-id toggle \
  --expect-style 'toggled opacity 1' --expect-no-style 'toggled opacity' --expect-style 'toggled backgroundColor #2b7fffff' \
  --expect-frame 'spread 0 20 80 20' --expect-style 'spread backgroundColor #2b7fffff' \
  --expect-style 'inline backgroundColor #123456ff' --expect-frame 'trigger 0 60 80 20' \
  --expect-style 'trigger backgroundColor #ffffffff' \
  --expect-style 'field opacity 1' --expect-style 'toggle backgroundColor #00000000' --press-id toggle \
  --expect-style 'toggled opacity 0.5'
run_case tests/compat/DescribedBy.tsx --viewport 360x320 \
  --expect-accessibility 'field {"description":"Enter amount EUR","label":"Amount"}' \
  --expect-accessibility 'advance {"description":"Enter amount EUR"}' --press-id advance \
  --expect-accessibility 'field {"description":"Use a decimal USD. Tap"}' --press-id advance \
  --expect-accessibility 'field {"description":"Updated! Tap","label":"Amount"}' \
  --expect-accessibility 'advance {"description":""}' --press-id advance \
  --expect-accessibility 'field {"description":"Range 0–2. Tap"}' --press-id advance \
  --expect-accessibility 'field {"description":"Updated! Tap"}'
run_case tests/compat/Accessibility.tsx --viewport 360x320 \
  --expect-accessibility 'heading {"role":"AXHeading","label":"Closed","element":true}' \
  --expect-accessibility 'icon {"hidden":true}' --expect-accessibility 'hint {"hidden":false}' \
  --expect-accessibility 'trigger {"role":"AXButton","selected":false,"expanded":false,"description":"Choose a model. Open panel","label":"Show"}' \
  --expect-accessibility 'tab {"role":"AXRadioButton","subrole":"AXTabButton","label":"Mode","value":false}' \
  --expect-accessibility 'field {"role":"AXTextField","invalid":true,"label":"Name","description":"Enter text"}' \
  --expect-accessibility 'box {"role":"AXCheckBox","value":2}' --press-id trigger \
  --expect-accessibility 'heading {"label":"Open"}' --expect-accessibility 'hint {"hidden":true}' \
  --expect-accessibility 'trigger {"selected":true,"expanded":true,"label":"Hide","description":"确定关闭吗？关闭面板"}' \
  --expect-accessibility 'tab {"selected":true,"value":true}' --expect-accessibility 'box {"value":true}' \
  --expect-accessibility 'row {"role":"AXButton","enabled":false,"description":"Ready… Continue"}' --expect-accessibility 'field {"invalid":false,"description":""}' \
  --press-id trigger --expect-accessibility 'hint {"hidden":false}' --expect-accessibility 'row {"enabled":true}'
run_case tests/compat/Windows/Drag.tsx --viewport 320x260 \
  --expect-drag "no 30 20" --expect-drag "no 110 20" --expect-drag "yes 210 20" --expect-drag "no 210 60" \
  --expect-prop "main-close desktop.windowControl close" --expect-prop "main-corner desktop.windowResize topLeft" \
  --expect-accessibility 'main-close {"role":"AXButton"}' --expect-drag "no 110 60" \
  --expect-drag "yes 15 90" --expect-drag "yes 80 90" --expect-drag "no 80 130" \
  --expect-drag "no 150 120" --expect-drag "no 210 95" --expect-drag "no 270 120" \
  --click "110 20" --click "270 120" --expect-text "Clicks 2" \
  --press-id launch --expect-id pet --expect-drag "id:pet no 210 20" --expect-drag "id:pet yes 15 90" \
  --expect-drag "id:pet no 80 130" --press-id inherit --expect-drag "yes 30 60" --expect-drag "id:pet yes 110 60" \
  --expect-prop "pet-close desktop.windowControl none" --expect-drag "id:pet yes 80 130" --expect-drag "yes 80 130"
run_case tests/compat/InlineBoxes.tsx --expect-frame 'chip 17~2 20~2 20 16' \
  --expect-hit 'chip 24 30' --click '24 30' --expect-text 'Count 1' \
  --expect-frame 'after 37~2 28~2 8 8' --expect-frame 'tail 22~3 6~2 6 8' \
  --expect-frame 'half 20~4 4~3 100 10' --expect-frame 'clip -100000 0 30 8' \
  --expect-frame 'static 9~2 2~2 10 12' --press-id wider \
  --expect-frame 'after 61~2 28~2 8 8' --expect-frame 'tail 82~7 6~2 6 8' \
  --press-id resize --expect-frame 'half 20~4 4~3 60 10' --press-id toggle --expect-no-id chip \
  --expect-frame 'after 17~2 28~2 8 8' --press-id toggle --expect-hit 'chip 50 30' \
  --click '50 30' --expect-text 'Count 2'
run_case tests/compat/TextBaseline.tsx --editor 'line {"span":{"at":1,"baselineShift":5}}' \
  --editor 'line {"span":{"at":2,"baselineShift":0}}' --editor 'line {"span":{"at":3,"baselineShift":-2}}' \
  --editor 'line {"span":{"at":4,"baselineShift":-3}}' --expect-style 'plain fontWeight 600' \
  --expect-style 'span:"Soft" fontWeight 600' --expect-style 'span:"Heavy" fontWeight 700' \
  --editor 'weights {"span":{"at":1,"fontWeight":600}}' --press-id reset --expect-style 'plain fontWeight 700' \
  --expect-style 'span:"Soft" fontWeight 400' --editor 'weights {"span":{"at":1,"fontWeight":400}}' \
  --editor 'line {"span":{"at":2,"baselineShift":5}}'
run_case tests/compat/TextDirection.tsx --expect-style 'logical textAlign left' --expect-text 'left aligned' \
  --expect-style 'fixed writingDirection rtl' --editor 'mixed {"span":{"at":1,"alignment":"right"}}' \
  --press-id flip --expect-style 'logical textAlign right' --expect-text 'right aligned' \
  --expect-style 'fixed textAlign left' --editor 'mixed {"span":{"at":1,"alignment":"left"}}'
run_case tests/compat/TextCase.tsx --expect-text STRASSE --expect-text 'Hello Wörld-x  Ünd' \
  --expect-text ος --expect-text SSQuietÜ --expect-text FIXED \
  --expect-style 'span:"Quiet" textTransform none' --expect-style 'span:"Ü" textTransform uppercase' \
  --expect-text INHERITEDWord --press-id replace --expect-text MASSE --press-id lower --expect-text maße \
  --expect-text inheritedWord \
  --press-id clear --expect-text InheritedWord --expect-text Maße --expect-style 'word textTransform none'
run_case tests/compat/Decorations.tsx --expect-style 'test textDecorationLine underline line-through' \
  --expect-style 'test textDecorationThickness 2' --expect-style 'test textDecorationStyle wavy' \
  --expect-style 'test textUnderlineOffset 4' --expect-style 'span:"dash" textDecorationColor #0000ffff' \
  --editor 'runs {"span":{"at":0,"underlinePattern":513}}' --editor 'runs {"span":{"at":4,"customLine":[4,5,1.5,2]}}' \
  --press-id reset --expect-style 'test textDecorationLine none' --editor 'runs {"span":{"at":4,"customLine":[4,5,1.5,1]}}'
run_case tests/compat/FontFeatures.tsx --expect-style 'numbers fontVariant small-caps, oldstyle-nums, tabular-nums' \
  --expect-style 'span:"money" fontVariant tabular-nums' --expect-style 'span:"figures" fontVariant proportional-nums' \
  --press-id check --await-shown '80 styled' --press-id reset --press-id check --await-shown '80 reset'
run_case tests/compat/FittedText.tsx --expect-style 'title fontSize 10' --expect-text 'small true' \
  --press-id wide --expect-style 'title fontSize 20' --expect-text 'small false' \
  --press-id wide --expect-style 'title fontSize 10' --press-id fit --expect-style 'title fontSize 20'
run_case tests/compat/TextLayout.tsx --expect-text 'plain 1 Fox🦊|尾' --expect-text 'styled Two|lines' \
  --expect-text 'rich AB' --press-id change --expect-text 'plain 2 桜|尾'
run_case tests/compat/Indent.tsx --expect-style 'inherited textIndent 12' --expect-text 'start 12' \
  --expect-style 'relative textIndent 24' --expect-style 'relative letterSpacing -1.5' \
  --expect-style 'absolute textIndent 16' --expect-style 'zero textIndent 0' \
  --press-id toggle --expect-text 'start 20' --expect-style 'inherited textIndent 20' \
  --expect-style 'relative textIndent 40' --expect-style 'relative letterSpacing -2.5' \
  --expect-style 'absolute textIndent 16' --expect-style 'zero textIndent 0'
run_case tests/compat/TextLines.tsx --viewport 360x310 --expect-frame 'title 0 0 112 20' \
  --expect-accessibility 'title {"role":"AXStaticText","label":"長いファイル名 😀 这是很长的文件名 with an extension.md"}' \
  --expect-frame 'plain 0 20 112 22' --expect-frame 'reset 0 42 112 48' --press-id align \
  --expect-frame 'title 0 0 112 20' --press-id toggle --expect-frame 'title 0 0 112 40' \
  --expect-frame 'reset 0 62 112 48' --press-id toggle --expect-frame 'title 0 0 112 20'
run_case tests/compat/NullableText.tsx --expect-absent null --expect-absent undefined --expect-text '[]0' \
  --press-id fail --expect-text '読み込み失敗' --expect-text '[読み込み失敗]0' --press-id clear \
  --expect-absent '読み込み失敗' --expect-absent undefined --expect-absent null --expect-text '[]0'
run_case tests/compat/DynamicChild.tsx --press-id split --press-id tick --expect-text 'split/1/1' --expect-text 'disposed/' \
  --press-id switch --expect-no-id split --expect-text 'edit/0/1' --expect-text active --expect-text 'disposed/split' \
  --press-id switch --expect-no-id edit --expect-absent active --expect-text 'disposed/splitedit' \
  --press-id switch --expect-text 'split/0/1' --expect-text tail
run_case tests/compat/HandleDispose.tsx --expect-text 'dispose passed'
run_case tests/compat/RefFocus.tsx --press first --expect-text 'events A' --press next --expect-text 'events AaB' --press release --press session --press leave --press take --press drop --expect-text 'events AaBbRrRr'
run_case tests/compat/RichRef.tsx --press go --expect-text 'ref passed' --editor 'doc {"expect":"aBc"}'
run_case tests/compat/RichMarks.tsx --expect-text "rich marks passed"
run_case tests/compat/RichDelete.tsx --expect-text "rich deletion passed"
paste_dir="$(pwd -P)/$tmp/paste"
mkdir -p "$paste_dir/folder"
printf child >"$paste_dir/folder/child"
printf outside >"$paste_dir/../outside.txt"
ln -s ../outside.txt "$paste_dir/escape"
ln -s "selected file" "$paste_dir/alias"
printf sample >"$paste_dir/selected file"
printf hidden >"$paste_dir/other"
# Probe only when the same item advertises an inline image. Keep readable
# files, folders and icon-only entries as URLs, in pasteboard order.
run_case tests/compat/RichPasteFiles.tsx --viewport 400x240 \
  --editor "doc {\"paste\":{\"items\":[{\"file\":\"file://$paste_dir/selected%20file\",\"type\":\"public.png\",\"data\":\"AQI=\"},{\"file\":\"file://$paste_dir/missing\",\"type\":\"public.jpeg\",\"data\":\"R0lGOA==\"},{\"file\":\"file://$paste_dir/icon\",\"type\":\"public.tiff\",\"data\":\"AQI=\"},{\"file\":\"file://$paste_dir/folder\",\"type\":\"public.png\",\"data\":\"AQI=\"},{\"file\":\"file://other.invalid/not-local\"}]}}" \
  --expect-text "1|||file://$paste_dir/selected%20file,file://$paste_dir/icon,file://$paste_dir/folder|1|image.gif|image/gif|0||||draft" \
  --press-id bytes --expect-text 'true:71,73,70,56' \
  --editor 'doc {"paste":{"items":[{"images":{"public.png":"","public.jpeg":"/9j/AQ=="}}]}}' \
  --expect-text '2||||1|image.jpg|image/jpeg|0||||draft'
run_case tests/compat/RichPasteAccess.tsx --viewport 400x240 \
  --editor "doc {\"paste\":{\"items\":[{\"file\":\"file://$paste_dir/other\"}]}}" \
  --press-id enable --expect-text waiting \
  --editor "doc {\"paste\":{\"text\":\"$paste_dir\",\"items\":[{\"file\":\"file://$paste_dir/selected%20file\"}]}}" \
  --await-native 5000 --expect-text 'delivered only'
run_case tests/compat/RichPasteAccess.tsx --viewport 400x240 --data-dir "$paste_dir" --press-id enable \
  --editor "doc {\"paste\":{\"text\":\"$paste_dir\",\"items\":[{\"file\":\"file://$paste_dir/alias\"},{\"file\":\"file://$paste_dir/folder\"},{\"file\":\"file://$paste_dir/escape\"},{\"file\":\"file://$paste_dir/missing\"}]}}" \
  --await-native 5000 --expect-text 'scoped paths'
run_case tests/compat/FileTransferAccess.tsx --data-dir "$paste_dir" \
  --file-drag "target {\"phase\":\"move\",\"items\":[{\"file\":\"file://$paste_dir/selected%20file\"}]}" \
  --file-drag 'target {"phase":"drop","operation":"move","rejected":true}' \
  --press-id check --await-native 5000 --expect-text 'no access' \
  --file-drag "target {\"phase\":\"drop\",\"operation\":\"generic\",\"items\":[{\"file\":\"file://$paste_dir/selected%20file\"}]}" \
  --await-native 5000 --expect-text 'drop read only'
run_case tests/compat/FileTransferAccess.tsx --data-dir "$paste_dir" \
  --editor "field {\"paste\":{\"items\":[{\"file\":\"file://$paste_dir/selected%20file\"}]}}" \
  --await-native 5000 --expect-text 'paste read only'
# Mirror nsh-core picker tests. Hover sees names only. Reading the file
# recognizes the actual image type without rewriting the supplied name.
printf '\211PNG\r\n\032\n\000\000\000\015' >"$paste_dir/shot.dat"
printf '\377\330\377\340\000\000\000\000\000\000\000\000' >"$paste_dir/a"
printf 'GIF8' >"$paste_dir/short.md"
printf '\000\000\000\030ftypavif' >"$paste_dir/new.png"
printf '\000\000\000\030ftypisom' >"$paste_dir/clip.mp4"
run_case tests/compat/FileContents.tsx \
  --file-drag "target {\"phase\":\"move\",\"items\":[{\"file\":\"file://$paste_dir/shot.dat\"},{\"file\":\"file://$paste_dir/a\"},{\"file\":\"file://$paste_dir/short.md\"},{\"file\":\"file://$paste_dir/new.png\"},{\"file\":\"file://$paste_dir/clip.mp4\"},{\"type\":\"public.jpeg\",\"data\":\"/9j/AQ==\"}]}" \
  --expect-text '|,,text/markdown,image/png,video/mp4,image/jpeg|' --file-drag 'target {"phase":"drop"}' \
  --expect-text '|image/png,image/jpeg,text/markdown,image/avif,video/mp4,image/jpeg||100|40|shot.dat,a,short.md,new.png,clip.mp4,image-6.jpg' \
  --press-id read --expect-text '12:137,80/12:255,216/4:71,73/12:0,0/12:0,0/4:255,216'
printf 'hello' >"$paste_dir/doc.txt"
python3 -c 'import sys; open(sys.argv[1], "wb").truncate(512*1024*1024+1)' "$paste_dir/large.bin"
run_case tests/compat/FileContents.tsx \
  --file-drag "target {\"phase\":\"move\",\"items\":[{\"file\":\"file://$paste_dir/doc.txt\",\"type\":\"public.png\",\"data\":\"AQID\"},{\"file\":\"file://$paste_dir/chat%20file.png\",\"type\":\"public.jpeg\",\"data\":\"/9j/AQ==\"},{\"file\":\"file://$paste_dir/folder\"},{\"file\":\"file://$paste_dir/large.bin\"}]}" \
  --expect-text '|text/plain,image/jpeg,,|' --file-drag 'target {"phase":"drop"}' \
  --expect-text 'Events ELD' --expect-text '|text/plain,image/jpeg,application/octet-stream||100|40|doc.txt,chat file.jpg,large.bin' \
  --press-id read --expect-text '5:104,101/4:255,216/large 536870913'
test "$(cat "$paste_dir/selected file")" = sample
run_case tests/compat/RichPasteFiles.tsx --viewport 400x240 \
  --editor 'doc {"paste":{"text":"draft?","html":"<b>img</b>","items":[{"type":"public.png","data":"AACA/w=="},{"type":"public.jpeg","data":"/9j/AQU="},{"file":"file:///tmp/sample.png","finder":true,"type":"public.png","data":"AQI="}]}}' \
  --expect-text '1|draft?|<b>img</b>|file:///tmp/sample.png|1|image.png|image/png|1|image.jpg|image/jpeg|5|draft' \
  --press-id bytes --expect-text 'true:0,0,128,255' --press-id zero \
  --editor 'doc {"paste":{"items":[{"type":"public.png","data":"AQI="}]}}' \
  --expect-text '2||||0|||1|image.png|image/png|2|draft' \
  --press-id lock --editor 'doc {"paste":{"text":"skip","items":[{"file":"file:///tmp/locked"}]}}' \
  --press-id lock --press-id toggle --editor 'doc {"paste":{"text":"skip","items":[{"file":"file:///tmp/off"}]}}' \
  --press-id read --expect-text '2/draft' --press-id toggle \
  --editor 'doc {"paste":{"text":"A"}}' --editor 'doc {"paste":{"text":"ignored","html":"<b>B</b>"}}' \
  --press-id read --expect-text '2/ABdraft'
run_case tests/compat/RichTyping.tsx --press Type --press Read --expect-text "typing passed" --editor 'doc {"expect":"xXy"}'
run_case tests/compat/RichFormatSteps.tsx --expect-text "format steps passed"
run_case tests/compat/RichMappedHistory.tsx --expect-text "mapped 11"
run_case tests/compat/RichHistory.tsx --expect-text "rich history passed"
run_case tests/compat/RichRanges.tsx --press Replace --press Inspect --expect-text "ranges passed" --editor 'doc {"expect":"a😀f"}'
run_case tests/compat/RichAround.tsx --expect-text "rich around passed"
run_case tests/compat/RichSlices.tsx --expect-text "rich slices passed"
run_case tests/compat/RichTransactions.tsx --expect-text "transactions passed"
run_case tests/compat/RichLists.tsx --expect-text "rich lists passed"
run_case tests/compat/RichSession.tsx --expect-text "rich 12"
run_case tests/compat/RichComposition.tsx --viewport 340x260 \
  --editor 'doc {"mark":"ri"}' --expect-text "true/0/" --editor 'doc {"insert":"日"}' \
  --expect-text "false/1/日" --press-id lock --editor 'doc {"insert":"!"}' \
  --expect-text "locked" --editor 'doc {"expect":"日"}'
run_case tests/compat/RichLimit.tsx --expect-text "limits passed"
run_case tests/compat/RichCorrections.tsx --viewport 340x260 \
  --editor 'doc {"autoCorrect":true}' --press-id code --editor 'doc {"autoCorrect":false}' \
  --press-id prose --editor 'doc {"autoCorrect":true}'
run_case tests/compat/RichRules.tsx --viewport 340x260 --editor 'doc {"insert":"!!"}' --editor 'doc {"expect":"‼"}' \
  --focus-id doc --key mod+k --expect-text 'Captured Mod-k'
run_case tests/compat/RichTableMenu.tsx --viewport 480x520 --editor 'doc {"selection":[0,0]}' \
  --press a1 --expect-frame "rich-editor-column-grip 34 11 24 12" \
  --touch "start 62 33" --touch "move 64 34" --touch end --expect-text "1/7/-/0/50/27/24/12" \
  --press a1 --touch "start 17 47" --touch end --expect-text "2/7/0/-/10/35/12/24" \
  --press a1 --touch "start 62 33" --touch "move 62 39" --touch "move 62 33" --touch end \
  --press a1 --touch "start 62 33" --touch cancel --press-id read --expect-text "2 a1 cell" \
  --press a1 --touch "start 62 33" --touch "move 152 33" --touch end --press-id read --expect-text "2 b1 cell" \
  --press b1 --touch "start 17 47" --touch "move 17 73" --touch end --press-id read --expect-text "2 b2 cell" \
  --press-id lock --expect-no-id rich-editor-column-grip --expect-no-id rich-editor-row-grip
run_case tests/compat/RichTableScroll.tsx --viewport 480x520 --editor 'doc {"selection":[0,0]}' \
  --press a1 --expect-frame "rich-editor-column-grip 44 11 24 12" --wheel-id "rich-editor-table-scroll drag 50 0" \
  --expect-frame "rich-editor-column-grip 0 11 18 12" --touch "start 25 33" --touch end \
  --expect-text "1/7/-/0/16/27/18/12" --press a1 \
  --touch "start 17 47" --editor 'doc {"scrollY":8}' --touch end --expect-text "2/7/0/-/10/27/12/24"
run_case tests/compat/RichTableScroll.tsx --viewport 480x520 --editor 'doc {"selection":[0,0]}' \
  --press a1 --touch "start 17 47" --editor 'doc {"scrollY":26}' \
  --touch "move 17 48" --expect-frame "rich-editor-table-drop 0 43 221 2" \
  --touch end --expect-no-id rich-editor-table-drop --press-id read --expect-text "0 a2,a1,a3 cell"
run_case tests/compat/RichTableScroll.tsx --viewport 480x520 --editor 'doc {"selection":[0,0]}' \
  --press a1 --touch "start 17 47" --touch "move 17 73" \
  --expect-frame "rich-editor-table-drop 0 69 221 2" --editor 'doc {"scrollY":26}' \
  --expect-frame "rich-editor-table-drop 0 43 221 2" --touch end --press-id read --expect-text "0 a2,a1,a3 cell"
run_case tests/compat/RichTableScroll.tsx --viewport 480x520 --editor 'doc {"selection":[0,0]}' \
  --press a1 --wheel-id "rich-editor-table-scroll drag 50 0" \
  --touch "start 25 33" --touch "move 111 33" --expect-frame "rich-editor-table-drop 170 17 2 79" \
  --touch cancel --expect-no-id rich-editor-table-drop --press-id read --expect-text "0 a1,a2,a3 cell" \
  --press a1 --touch "start 25 33" --touch "move 111 33" \
  --touch end --press-id read --expect-text "0 b1,b2,b3 cell"
run_case tests/compat/RichTables.tsx --expect-text "grid passed"
run_case tests/compat/RichBlocks.tsx --expect-text "blocks passed"
run_case tests/compat/RichGeometry.tsx --viewport 380x300 --press-id check --expect-text "boxes passed" \
  --editor 'doc {"expect":"B\nA"}' --press-id remove --press-id check --expect-text "detached"
run_case tests/compat/RichSchema.tsx --expect-text "schema passed"
run_case tests/compat/RichEditor.tsx --viewport 420x320 \
  --editor 'rich {"insert":"#"}' --editor 'rich {"insert":" "}' --editor 'rich {"insert":"🍎文"}' \
  --editor 'rich {"expect":"🍎文","selection":[3,3]}' --expect-text "heading 4" \
  --editor 'rich {"key":"enter"}' --editor 'rich {"insert":"正文"}' \
  --press-id select --editor 'rich {"selection":[4,6]}' --press-id bold \
  --editor 'rich {"span":{"at":4,"bold":true},"key":"undo"}' \
  --editor 'rich {"span":{"at":4,"bold":false},"key":"redo"}' \
  --editor 'rich {"span":{"at":4,"bold":true},"insert":"forbidden"}' \
  --editor 'rich {"expect":"🍎文\n正文","selection":[4,6]}' --editor 'rich {"select":[3,3]}' --expect-no-id bold
run_case tests/compat/RichHTML.tsx --expect-text "rich HTML passed"
run_case tests/compat/RichInput.tsx --viewport 400x360 --editor 'rich {"mark":"中$","marked":true}' \
  --press-id read --expect-text 'true/true/0/0' --expect-absent Money --editor 'rich {"unmark":true}' \
  --expect-text Money --editor 'rich {"expect":"中\ufffc"}' --press-id read --expect-text 'false/true/0/2' \
  --editor 'rich {"pasteText":"[link]"}' --expect-text Link --press-id read --expect-text 'false/true/1/3' \
  --editor 'rich {"key":"undo"}' --expect-absent Link --editor 'rich {"pasteText":"plain"}' \
  --editor 'rich {"expect":"中\ufffcplain"}' --press-id lock --press-id paste --press-id read --expect-text 'false/false/2/3'
run_case tests/compat/RichNodeView.tsx --viewport 400x360 --editor 'rich {"expect":"😀\n\ufffc\n"}' \
  --expect-text '1/A/0' --press-id read --expect-text '4/0' --press-id edit --press-id read --expect-text '5/1' \
  --press-id card --expect-text '1/B/2' --press-id direct --expect-text '1/C/2' --press-id undo --expect-text '1/B/2' \
  --press-id undo --expect-text '1/A/0' --press-id redo --expect-text '1/B/2' --press-id delete --expect-no-id card \
  --press-id read --expect-text 'undefined/3' --press-id undo --expect-text '2/B/2'
run_case tests/compat/RichImage.tsx --viewport 420x310 --editor 'rich {"expect":"\ufffc\ntail"}' \
  --expect-id figure --expect-text Fig/a.png --press-id measure --expect-text "at50 1" \
  --press-id resize --press-id measure --expect-text 'at50 4' \
  --editor 'rich {"select":[0,1]}' --editor 'rich {"insert":"x"}' --expect-no-id figure \
  --editor 'rich {"expect":"x\ntail","key":"undo"}' --expect-id figure --expect-text Fig/a.png
run_case tests/compat/Terminal.tsx --viewport 340x250 \
  --expect-text 'resize 1' --press-id write --await-shown '80 warning!' --expect-style 'span:"warning" color #cd3131ff' \
  --expect-text 'bytes 27,91,50,59,51,82' --press-id clear --focus-id label:VT --key up --key ctrl+c --expect-text 'bytes 27,79,65,3' \
  --press-id clear --view-event $'label:VT\tonCompositionChange\t{"composing":true,"text":"n"}' \
  --view-event $'label:VT\tonChange\t{"text":"n"}' --expect-text 'bytes ' \
  --view-event $'label:VT\tonChange\t{"text":"你"}' --view-event $'label:VT\tonCompositionChange\t{"composing":false,"text":""}' --expect-text 'bytes 20320' \
  --press-id clear --view-event $'label:VT\tonPaste\t{"text":"a\\n\\u001b[201~b"}' \
  --expect-text 'bytes 27,91,50,48,48,126,97,13,98,27,91,50,48,49,126' \
  --press-id grow --advance-ms 79 --expect-text 'resize 1' --advance-ms 1 --expect-text 'resize 2' \
  --press-id close --press-id write --await-gone '80 warning!'
run_case tests/compat/Diff.tsx --viewport 360x240 \
  --expect-text 'hidden 4996' --press-id inspect --expect-text '0,5001/2/2/0/0' \
  --press-id all --await-shown '90 row 30' --await-gone '90 row 4000' \
  --press-id to --await-shown '90 row 4000' --await-gone '90 row 30' --press-id inspect --expect-text '0,5001/2/2/80040/0' \
  --press-id collapse --await-shown '90 hidden 4996' --press-id revert --press-id keep \
  --press-id inspect --expect-text '/0/0/0/0'
run_case tests/compat/DiffPatch.tsx --viewport 380x240 \
  --press-id read --expect-text 'new:old:renamed:false:false bin::added:true:false/24' \
  --press-id close --press-id change --await-gone '90 Y' --press-id read \
  --expect-text 'new:old:renamed:false:true bin::added:true:false/24' \
  --press-id jump --await-shown '90 Y' --press-id bad --press-id read --expect-text '/undefined'
run_case tests/compat/EditorBlocks.tsx --editor 'doc {"batchRows":6}' --expect-text '0/280' \
  --expect-text 'top 1' --expect-no-id bottom --expect-frame 'parent:top 0 20 240 20' \
  --press-id prefix --expect-text '0/300' --expect-text 'top 1' --expect-frame 'parent:top 0 40 240 20' \
  --press-id move --expect-no-id top --expect-text 'bottom 2' --expect-frame 'parent:bottom 0 20 240 20' \
  --press-id unmount --expect-no-id bottom --expect-text '160/260'
run_case tests/compat/EditorLines.tsx --viewport 340x300 \
  --expect-prop 'lines multiline true' --expect-prop 'lines caret false' --await-shown '80 →' --await-shown '80 ··' \
  --editor 'lines {"lines":[1,2,3,4,5,6],"guides":[0,1,1,2,0,0],"activeLines":[1]}' \
  --editor 'wrap {"lines":[1,2],"guides":[1,0]}' --editor 'lines {"select":[3,3],"mark":"字\n"}' \
  --editor 'lines {"lines":[1,2,3,4,5,6,7],"activeLines":[3]}' --editor 'lines {"insert":"文"}' \
  --editor 'lines {"lines":[1,2,3,4,5,6],"activeLines":[2]}' --press-id toggle \
  --await-gone '80 →' --editor 'lines {"lines":[],"activeLines":[]}' --editor 'lines {"select":[0,3],"insert":""}' \
  --press-id toggle --editor 'lines {"lines":[1,2,3,4,5]}'
run_case tests/compat/EditorFolds.tsx --viewport 340x260 \
  --await-shown '50 x' --await-gone '50 if' --editor 'code {"select":[19,19]}' --press-id fold --await-gone '50     x' --expect-text 'folds 1-6 2-5' \
  --editor 'code {"lines":[1,2,8,9],"selection":[7,7]}' --press-id measure --expect-text '0/40/1-6 2-5' \
  --editor 'code {"gutterY":30}' --expect-text 'folds 2-5' --editor 'code {"lines":[1,2,3,7,8,9]}' \
  --editor 'code {"gutterY":30}' --press-id reveal --expect-text 'folds -' \
  --press-id level --expect-text 'folds 2-5' --press-id clear --press-id all --expect-text 'folds 1-6 2-5' \
  --editor 'code {"select":[0,0],"insert":"header\n"}' --expect-text 'folds 2-7 3-6' \
  --editor 'code {"lines":[1,2,3,9,10]}' --editor 'code {"select":[15,15]}' --expect-text 'folds 3-6' \
  --press-id normalize --expect-text 'folds 1-5 2-5' --press-id clear \
  --editor 'code {"select":[0,15]}' --press-id selection --expect-text 'folds 0-2' \
  --press-id disable --press-id all --expect-text 'folds -'
run_case tests/compat/EditorLarge.tsx --viewport 480x300 \
  --editor 'editor {"batchRows":9000}' --press-id all --expect-text '4096/81900' --editor 'editor {"lines":[1,5,6,10,11,15,16,20,21,25]}' \
  --press-id all --press-id clear --press-id end --editor 'editor {"selection":[90112,90112]}' \
  --editor 'editor {"insert":"tail\n  body"}' --press-id all --expect-text '4097/81900'
run_case tests/compat/EditorHover.tsx --viewport 340x200 \
  --editor 'code {"rowEvent":["alpha 🍎!","onContextMenu",1,5,0]}' --expect-text '0:menu/0/0/true/true/false' \
  --editor 'code {"hover":[1,6]}' --expect-text '1:0/0/5/true/false/first0/second0' \
  --editor 'code {"hover":[10,6]}' --expect-text '1:0/0/5/true/false/first0/second0' \
  --editor 'code {"hover":[10,6],"platform":true}' --expect-text '2:1/0/5/true/true/first0/second0' \
  --editor 'code {"hover":[200,6]}' --expect-text '2:ended' \
  --editor 'code {"hover":[72,6]}' --expect-text '3:8/6/9/true/false/end9' \
  --editor 'code {"pressAt":[18,6],"platform":true}' --expect-text '3:press/2/1/true' \
  --editor 'code {"select":[0,0],"insert":"! "}' --editor 'code {"hover":[18,6]}' \
  --expect-text '4:2/2/7/true/false/first2/second2' --editor 'code {"leave":true}' --expect-text '4:ended'
run_case tests/compat/EditorNavigation.tsx --viewport 340x180 \
  --editor 'nav {"hover":[1,6],"platform":true}' --expect-text '1/hover/0/0/3' \
  --editor 'nav {"hover":[36,6],"platform":true}' --expect-text '2/hover/4/4/7' \
  --press-id first --editor 'nav {"link":[]}' --press-id last --editor 'nav {"link":[4,7]}' \
  --editor 'nav {"pressAt":[36,6],"platform":true}' --expect-text '3/press/4/4/7' \
  --editor 'nav {"selection":[0,0],"link":[]}' --editor 'nav {"select":[3,3]}' --press-id jump --expect-text '4/key/3/0/3' \
  --editor 'nav {"hover":[1,6],"platform":true}' --editor 'nav {"leave":true}' --press-id last --editor 'nav {"link":[]}' \
  --editor 'nav {"hover":[1,6],"platform":true}' --press-id last --editor 'nav {"link":[0,3],"insert":"!"}' \
  --press-id last --editor 'nav {"link":[]}'
run_case tests/compat/EditorBatches.tsx --viewport 380x380 --editor 'batch {"batchRows":100}' \
  --press-id measure --expect-text 'matched 1' --press-id edit --press-id measure --expect-text 'matched 2' \
  --press-id fold --press-id measure --expect-text 'matched 3' --press-id end --press-id measure \
  --expect-text 'matched 4' --press-id reset --press-id measure --expect-text 'matched 5'
run_case tests/compat/EditorMetrics.tsx --viewport 380x580 \
  --editor 'code {"simpleRows":true}' --editor 'reference {"simpleRows":false}' \
  --press-id measure --expect-text 'match 8' --press-id fold --press-id measure --expect-text 'match 3' \
  --press-id resize --press-id reset --press-id measure --expect-text 'match 7' \
  --editor 'code {"select":[0,2],"mark":"漢","marked":true}' --editor 'code {"insert":"fn","marked":false}' \
  --press-id measure --expect-text 'match 7'
run_case tests/compat/EditorScroll.tsx --viewport 350x300 --editor 'code {"lines":[1,2,3,4,5]}' \
  --expect-text 'scroll 0/480' --press-id inspect --expect-text '0/0/0/4/4/0' \
  --press-id partial --press-id inspect --expect-text '0/15/0/5/4/0' \
  --press-id bottom --expect-text 'scroll 380/480' --press-id inspect --expect-text '0/380/19/19/5/340' \
  --press-id custom --expect-text 'scroll 340/440' --press-id none --expect-text 'scroll 300/400' \
  --press-id screen --press-id last --expect-text 'scroll 340/480' \
  --press-id down --expect-text 'scroll 180/480' --press-id edge --press-id reverse --expect-text 'scroll 40/480' \
  --press-id down --expect-text 'scroll 120/480' --press-id far --press-id reverse --expect-text 'scroll 0/480' \
  --press-id down --expect-text 'scroll 160/480' --press-id center --expect-text 'scroll 120/480' \
  --press-id fold --press-id center --press-id inspect --expect-text '0/40/6/10/5/340' \
  --press-id tail --press-id bottom --expect-text 'scroll 140/240' --press-id inspect --expect-text '0/140/3/3/1/340'
run_case tests/compat/EditorLayout.tsx --viewport 360x360 --expect-text '0/60/600' \
  --press-id end --editor 'code {"lines":[28,29,30]}' --expect-text '0/540/599/27/29' --expect-text '540/60/600' \
  --press-id jump --expect-text '20/20/true/20' --editor 'code {"selection":[20,20]}' \
  --expect-frame 'grow 0 121 200 20' --editor 'grow {"insert":"a\nb\nc\nd"}' --expect-frame 'grow 0 121 200 60'
run_case tests/compat/EditorCompletion.tsx --viewport 360x300 \
  --editor 'code {"select":[3,3]}' --editor 'code {"insert":"p"}' --editor 'code {"rows":["other","print","println"]}' \
  --editor 'code {"insert":"rn"}' --expect-text '1|4|1|3|p|typing|-' --editor 'code {"rows":["print","println"],"active":0}' \
  --editor 'code {"key":"up"}' --editor 'code {"active":1,"key":"enter"}' --expect-text 'accepted println' \
  --editor 'code {"expect":"🍎\nprintln","rows":[]}' --press-id undo --editor 'code {"expect":"🍎\nprn"}' \
  --editor 'code {"select":[3,6]}' --editor 'code {"insert":"/"}' --expect-text '2|4|1|4||character|/' \
  --editor 'code {"insert":"b"}' --expect-text '3|5|1|4|b|character|-' --press-id stale \
  --editor 'code {"rows":["breath"],"key":"tab"}' --editor 'code {"expect":"🍎\n[breath]","selection":[11,11]}' \
  --editor 'code {"insert":"("}' --advance-ms 49 --editor 'code {"ghost":""}' --advance-ms 1 \
  --editor 'code {"ghost":"value","key":"tab"}' --editor 'code {"expect":"🍎\n[breath](value)","ghost":""}' \
  --editor 'code {"insert":"::"}' --expect-text '4|19|1|19||character|::' --editor 'code {"rows":["breath"]}' \
  --editor 'code {"mark":"ni","marked":true}' --editor 'code {"rows":[]}' --editor 'code {"insert":"你","marked":false}' \
  --press-id invoke --expect-text '6|20|1|19|你|invoked|-' --editor 'code {"select":[0,0]}' \
  --press-id invoke --editor 'code {"rows":["other","print","println"],"key":"escape"}' --editor 'code {"rows":[]}'
run_case tests/compat/EditorPairs.tsx --viewport 400x240 \
  --editor 'pairs {"insert":"(","expect":"()","selection":[1,1]}' --editor 'pairs {"insert":")","selection":[2,2]}' \
  --editor 'pairs {"insert":"{"}' --editor 'pairs {"key":"backspace","expect":"()"}' \
  --press-id undo --editor 'pairs {"expect":"(){}","selection":[3,3]}' \
  --editor 'pairs {"key":"enter"}' --editor 'pairs {"expect":"(){\n    \n}","selection":[8,8]}' \
  --editor 'pairs {"key":"backspace","expect":"(){\n\n}"}' --press-id reset \
  --editor 'pairs {"pasteText":"(","expect":"("}' --editor 'pairs {"mark":"x","marked":true}' \
  --editor 'pairs {"insert":"[","expect":"([","marked":false}' \
  --press-id reset --editor 'pairs {"insert":"word"}' --editor 'pairs {"select":[0,0],"insert":"(","expect":"(word"}' \
  --editor 'pairs {"select":[5,5],"insert":"\"","expect":"(word\""}' \
  --editor 'pairs {"insert":" "}' --editor 'pairs {"insert":"\"","expect":"(word\" \"\"","selection":[8,8]}' \
  --editor 'pairs {"insert":"\"","selection":[9,9]}' --press-id select \
  --editor 'pairs {"insert":"[","expect":"[one]\n[日本🍎]"}' --press-id undo --editor 'pairs {"expect":"one\n日本🍎"}' \
  --editor 'pairs {"select":[8,8],"key":"backspace","expect":"one\n日本"}' \
  --press-id cursors --editor 'pairs {"insert":"{","expect":"a{}\nb{}"}' \
  --editor 'pairs {"key":"backspace","expect":"a\nb"}' --press-id undo --editor 'pairs {"expect":"a{}\nb{}"}' \
  --editor 'pairs {"insert":"桜","expect":"a{桜}\nb{桜}"}' --editor 'pairs {"insert":"}","expect":"a{桜}\nb{桜}"}' \
  --editor 'pairs {"insert":"!","expect":"a{桜}!\nb{桜}!"}' \
  --press-id nested --editor 'pairs {"select":[28,28],"insert":"}","expect":"fn f() {\n    if x {\n    }"}' \
  --press-id reset --editor 'pairs {"insert":"      "}' --editor 'pairs {"insert":")","expect":"    )"}' \
  --press-id reset --press-id md --editor 'pairs {"insert":"\u0027","expect":"\u0027"}' \
  --editor 'pairs {"insert":"\u0060","expect":"\u0027\u0060\u0060"}' --press-id disable --editor 'pairs {"insert":"[","expect":"\u0027\u0060[\u0060"}'
run_case tests/compat/EditorIndent.tsx --viewport 360x220 \
  --editor 'code {"select":[3,3],"key":"enter"}' --editor 'code {"expect":"  {\n    \n  }","selection":[8,8]}' \
  --press-id undo --editor 'code {"expect":"  {}","selection":[3,3]}' \
  --press-id jsx --press-id below --editor 'code {"expect":"return <View>\n  "}' \
  --press-id single --editor 'code {"select":[2,5],"key":"tab"}' --editor 'code {"expect":"🍎 ","selection":[3,3]}' \
  --press-id block --editor 'code {"select":[0,5],"key":"tab"}' --editor 'code {"expect":"  a\n\n  b\nc","selection":[0,9]}' \
  --editor 'code {"key":"shiftTab"}' --editor 'code {"expect":"a\n\nb\nc","selection":[0,5]}' \
  --press-id multi --editor 'code {"key":"enter"}' --editor 'code {"expect":"a\n\n\nb\n\nc"}' --press-id undo \
  --press-id py --press-id below --editor 'code {"expect":"if name == \"#\": # note\n    "}' \
  --press-id go --press-id below --editor 'code {"expect":"func f() { // note\n\t"}' \
  --press-id above --editor 'code {"expect":"func f() { // note\n\t\n\t"}'
run_case tests/compat/EditorPalette.tsx --viewport 320x220 \
  --editor 'code {"select":[5,5],"match":1,"span":{"at":0,"color":"#2288aa"}}' --press-id theme \
  --editor 'code {"refreshedRuns":0,"selection":[5,5],"match":1,"span":{"at":1,"color":"#aa4422"}}' \
  --editor 'code {"span":{"at":5,"color":"#667788"}}' --editor 'plain {"span":{"at":0,"color":"#8899aa"}}' \
  --press-id clear --editor 'code {"span":{"at":1,"backgroundColor":"#ffeedd"}}' \
  --press-id theme --editor 'code {"refreshedRuns":0,"span":{"at":1,"color":"#2288aa","backgroundColor":"#ddeeff"}}' \
  --press-id weight --editor 'code {"refreshedRuns":1,"span":{"at":1,"color":"#8250df","bold":true}}'
run_case tests/compat/EditorDecorations.tsx --viewport 380x180 \
  --editor 'md {"refreshedRuns":4,"span":{"at":8,"bold":true}}' --press-id refresh \
  --editor 'md {"refreshedRuns":0,"select":[3,3],"insert":"!"}' \
  --editor 'md {"select":[9,9],"insert":"🍎"}' --press-id refresh \
  --editor 'md {"refreshedRuns":1,"span":{"at":3,"bold":false}}' --editor 'md {"span":{"at":11,"bold":true}}' \
  --press-id refresh --editor 'md {"refreshedRuns":0,"span":{"at":6,"color":"#bb4411"}}' \
  --press-id refresh --editor 'md {"refreshedRuns":5,"span":{"at":6,"color":"#556677"}}' \
  --press-id refresh --editor 'md {"refreshedRuns":4,"span":{"at":6,"color":"#224488"}}' \
  --editor 'md {"select":[12,13],"insert":"!"}' --press-id refresh --editor 'md {"refreshedRuns":0,"span":{"at":11,"bold":false}}' \
  --press-id undo --press-id refresh --editor 'md {"refreshedRuns":1,"span":{"at":11,"bold":true}}'
run_case tests/compat/EditorAnnotations.tsx --viewport 340x160 \
  --expect-prop 'ed scrollbarInset top=5 right=1 bottom=4' --editor 'ed {"edgePaths":[2,1,12]}' \
  --editor 'ed {"labels":["耳语","·","[breath]"],"match":9,"diagnostics":[],"span":{"at":9,"bold":true,"italic":true}}' \
  --editor 'ed {"select":[3,3]}' --editor 'ed {"labels":["·","[breath]"]}' \
  --editor 'ed {"select":[3,19]}' --editor 'ed {"labels":["[breath]"],"expect":"🍎 <tag>Hello</tag> [breath]!"}' \
  --editor 'ed {"select":[0,0]}' --press-id toggle --editor 'ed {"edgePaths":[0,0,0]}' --editor 'ed {"labels":[],"match":9,"diagnostics":["warning","error","hint"]}' \
  --press-id toggle --editor 'ed {"labels":["耳语","·","[breath]"],"diagnostics":[]}' \
  --editor 'ed {"select":[8,13]}' --editor 'ed {"insert":"world"}' --press-id undo \
  --editor 'ed {"expect":"🍎 <tag>Hello</tag> [breath]!","selection":[8,13],"match":9}'
run_case tests/compat/EditorMany.tsx --viewport 240x134 \
  --editor 'code {"insert":"/"}' --editor 'code {"key":"pageDown"}' --editor 'code {"active":9}' \
  --editor 'code {"key":"pageDown"}' --editor 'code {"active":9,"rows":["item00009","item00010","item00011","item00012","item00013","item00014","item00015","item00016","item00017","item00018"]}' \
  --editor 'code {"key":"pageUp"}' --editor 'code {"key":"pageUp"}' --editor 'code {"key":"up"}' \
  --editor 'code {"active":9,"key":"enter"}' --editor 'code {"expect":"/item17424"}' \
  --editor 'code {"insert":"/"}' --editor 'code {"insert":"i"}' --editor 'code {"insert":"t"}' \
  --editor 'code {"insert":"1"}' --editor 'code {"insert":"7"}' --editor 'code {"insert":"4"}' \
  --editor 'code {"insert":"2"}' --editor 'code {"insert":"4"}' --editor 'code {"rows":["item17424"]}' \
  --press-id shorten --editor 'code {"rows":["item17420","item17421","item17422","item17423","item17424","item01742","item10742","item11742","item12742","item13742"],"key":"tab"}' \
  --editor 'code {"expect":"/item17424/item17420"}' --editor 'code {"insert":"."}' --editor 'code {"insert":"耳"}' \
  --editor 'code {"rows":["耳语","🍎耳语"],"key":"down"}' --editor 'code {"key":"tab"}' --editor 'code {"expect":"/item17424/item17420.🍎耳语"}'
run_case tests/compat/EditorSyntax.tsx --viewport 360x200 \
  --editor 'code {"parsed":3,"span":{"at":0,"token":"keyword","color":"#8250df"}}' \
  --editor 'code {"span":{"at":12,"token":"string","color":"#116329"}}' \
  --editor 'code {"match":19,"span":{"at":19,"token":"comment","italic":true}}' \
  --editor 'probe {"parsed":0,"span":{"at":0,"token":""}}' \
  --editor 'code {"select":[29,30],"insert":"42"}' --editor 'code {"parsed":4,"span":{"at":30,"token":"number"}}' \
  --editor 'code {"span":{"at":33,"token":"keyword"}}' \
  --editor 'code {"select":[21,21],"mark":"ni","marked":true}' --editor 'code {"parsed":4}' \
  --editor 'code {"insert":"/*","marked":false}' --editor 'code {"parsed":6,"span":{"at":35,"token":"comment"}}' \
  --press-id undo --editor 'code {"parsed":8,"span":{"at":33,"token":"keyword"}}' \
  --press-id custom --editor 'code {"span":{"at":1,"color":"#990044"}}' \
  --editor 'code {"span":{"at":4,"color":"#8250df"}}' --editor 'code {"span":{"at":6,"color":"#0550ae"}}' \
  --press-id dark --editor 'code {"parsed":8,"span":{"at":4,"color":"#c4a7ff"}}' --editor 'code {"span":{"at":6,"color":"#82b8ff"}}' \
  --press-id toggle --editor 'code {"parsed":0,"span":{"at":4,"color":"#101010","token":""}}' \
  --editor 'code {"span":{"at":6,"color":"#82b8ff"}}' --press-id custom --press-id toggle \
  --editor 'code {"parsed":3,"span":{"at":0,"color":"#c4a7ff"}}' --press-id unknown \
  --editor 'code {"parsed":0,"match":19,"span":{"at":0,"color":"#101010","token":""}}'
run_case tests/compat/EditorJump.tsx --viewport 480x300 \
  --editor 'ed {"span":{"at":3,"token":"comment"}}' --editor 'ed {"span":{"at":90104,"token":""}}' \
  --editor 'ed {"holdSyntax":true}' --press-id bottom --editor 'ed {"span":{"at":90104,"token":"keyword"}}' \
  --editor 'ed {"holdSyntax":false}' --editor 'ed {"parsed":8193,"span":{"at":90104,"token":"comment"}}' \
  --press-id top --editor 'ed {"select":[11,12],"insert":"7"}' --editor 'ed {"parsed":8194,"span":{"at":11,"token":"comment"}}' \
  --press-id bottom --editor 'ed {"parsed":8194,"span":{"at":90104,"token":"comment"}}'
run_case tests/compat/Editor.tsx --viewport 360x300 --expect-label "ed Body" \
  --editor 'ed {"expect":"A🍎\n行","select":[1,3]}' --expect-text 'pos 0:3' \
  --press-id check --expect-text '🍎/1/0/4/false/false' \
  --editor 'ed {"mark":"ni","marked":true,"expect":"Ani\n行"}' --expect-text 'edits 0' \
  --editor 'ed {"mark":"你","marked":true,"expect":"A你\n行"}' --expect-text 'edits 0' \
  --editor 'ed {"insert":"你好","marked":false,"expect":"A你好\n行"}' --expect-text 'edits 1' \
  --press-id undo --editor 'ed {"expect":"A🍎\n行","selection":[1,3]}' \
  --press-id redo --editor 'ed {"expect":"A你好\n行","selection":[3,3]}' \
  --editor 'ed {"select":[5,5],"insert":"🍏","expect":"A你好\n行🍏"}' --expect-text 'pos 1:3' \
  --press-id insert --editor 'ed {"expect":"A你好\n行🍏Z"}' --expect-text 'edits 5' \
  --press-id batch --editor 'ed {"expect":"hello你好\nline🍏Z"}' \
  --press-id undo --editor 'ed {"expect":"A你好\n行🍏Z"}' --expect-text 'edits 7' \
  --press-id lock --press-id insert --editor 'ed {"insert":"Q","expect":"A你好\n行🍏Z"}' \
  --press-id external --editor 'ed {"expect":"new\nbody"}' --expect-text 'edits 7' \
  --press-id close --press-id check --expect-text released
run_case tests/compat/ImageLoad.tsx --viewport 300x300 --expect-text '[48x24]' \
  --expect-layer 'position pictureY 40' --expect-layer 'position pixelated 1' --press-id fit \
  --expect-layer 'position pictureX -84' --expect-layer 'position pictureY 0' --expect-layer 'position pixelated 0' \
  --expect-layer 'preview imageBlur 3' --expect-layer 'preview imageCentered 1' \
  --press-id broken --expect-text '[48x24][error]' --expect-layer 'preview imageWidth 48' \
  --expect-layer 'preview imageBlur 0' --press-id clear --press-id denied \
  --expect-text '[48x24][error][ERR_ACCESS_DENIED]' --press-id reload \
  --expect-text '[48x24][error][ERR_ACCESS_DENIED][48x24]' --screenshot "$tmp/image.png"
run_case tests/compat/MarkdownImages.tsx --viewport 240x160 --expect-frame "label:cover 0 0 48 24" \
  --expect-text unresolved --expect-text invalid --click "18 10" --expect-text "image cover" \
  --click "18 10" --expect-text "link #target"
run_case tests/compat/MarkdownExtensions.tsx --expect-text 'mention:李:李 topic:-:zig mention:x:x'
run_case tests/compat/MarkdownCJK.tsx --expect-text "涨幅：5%" --expect-style 'span:"涨幅：" fontWeight 600' \
  --press-id change --expect-text "https://example.com。🍎" --expect-text line --expect-text finished
run_case tests/compat/MarkdownStream.tsx --expect-text par --press-id advance --expect-text partial \
  --press-id advance --expect-text "See here" --press-id advance --expect-text "**literal" \
  --press-id advance --expect-text Final
run_case tests/compat/CodeSyntax.tsx --viewport 420x210 \
  --editor 'preview {"parsed":2,"span":{"at":0,"token":"keyword","color":"#8250df"}}' \
  --editor 'markdown {"span":{"at":0,"token":"keyword"}}' --editor 'markdown {"span":{"at":17,"token":"comment"}}' \
  --select-text 'preview 6 a' --press-id append --editor 'preview {"parsed":4,"selection":[6,7]}' \
  --editor 'preview {"span":{"at":0,"token":"keyword"}}' --editor 'preview {"span":{"at":21,"token":"number"}}' \
  --editor 'preview {"span":{"at":25,"token":"comment"}}' --press-id dark \
  --editor 'preview {"parsed":4,"span":{"at":0,"color":"#c4a7ff"}}' --press-id custom \
  --editor 'preview {"parsed":0,"span":{"at":0,"color":"#bb3366","token":""}}' \
  --press-id custom --editor 'preview {"parsed":3,"span":{"at":0,"token":"keyword"}}' \
  --press-id replace --editor 'preview {"selection":[0,0],"span":{"at":14,"token":"number"}}' \
  --press-id disable --editor 'preview {"parsed":0,"span":{"at":0,"token":"","color":"#233344"}}'
# Deliver the first worker result only after more input has reached TextKit.
run_case tests/compat/EditorSyntax.tsx --viewport 360x200 \
  --editor 'code {"holdSyntax":true}' --editor 'code {"select":[29,30],"insert":"9"}' \
  --editor 'code {"select":[21,21],"insert":"/*"}' --editor 'code {"parsed":3}' \
  --editor 'code {"holdSyntax":false}' --editor 'code {"parsed":5,"span":{"at":34,"token":"comment"}}' \
  --editor 'code {"holdSyntax":true}' --press-id undo --press-id toggle \
  --editor 'code {"parsed":0,"span":{"at":32,"token":""}}' --press-id toggle \
  --editor 'code {"parsed":3,"span":{"at":32,"token":"keyword"}}'
run_case tests/compat/CodeSyntax.tsx --viewport 420x210 \
  --editor 'preview {"holdSyntax":true}' --press-id append --press-id replace \
  --editor 'preview {"parsed":2}' --editor 'preview {"holdSyntax":false}' \
  --editor 'preview {"parsed":3,"expect":"const value = 9;","span":{"at":14,"token":"number"}}'
run_case tests/compat/RichText.tsx --viewport 360x240 --select-text "article 1 🍎 Open here bold" --expect-style 'span:"bold" fontWeight 700' --press-target 'span:"Open here"' --expect-text "#one false" \
  --click "70 14" --expect-text "#one false" \
  --press-id change --click "70 14" --expect-text "#two false" --press Execute --expect-text 'run const y = 2;'
run_case tests/compat/TextViewParts.tsx --viewport 240x300 \
  --expect-text "1. " --expect-text "2. " --expect-frame 'article 0 0 200 112' \
  --expect-frame 'parent:text:"Apple" 26 3 174 20' --expect-style 'parent:text:"Apple" backgroundColor #ffeeddff' \
  --expect-style 'parent:parent:text:"Apple" backgroundColor #eeeeeeff' \
  --expect-style 'parent:text:"Name" backgroundColor #456789ff' --expect-style 'text:"Name" backgroundColor #ffcc00ff' \
  --expect-style 'parent:text:"Orange" backgroundColor #123456ff' --expect-style 'text:"Orange" backgroundColor #ddee00ff' \
  --expect-frame 'text:"Price" 100 0 100 28' --expect-frame 'text:"42" 100 0 100 32' \
  --expect-frame 'text:"x^2" 0 4 200 24' --expect-style 'text:"x^2" backgroundColor #ddffddff' \
  --press-id change --expect-frame 'article 0 0 200 124' --expect-frame 'parent:text:"Apple" 26 6 174 20' \
  --press-id change --expect-text "• " --expect-absent Pear --expect-text Plum --expect-frame 'article 0 0 200 124' \
  --expect-style 'parent:text:"Fruit" backgroundColor #456789ff' --press-id change --expect-absent Plum \
  --expect-frame 'article 0 0 200 112'
run_case tests/compat/TextViewInline.tsx --viewport 360x200 --expect-text "Hello from maya🍎 and static next" \
  --expect-text static --expect-style 'span:"from" fontWeight 600' --expect-style 'span:"maya" color #dd0022ff' \
  --select-text 'article 0 Hello from maya🍎 and static next' \
  --press-id change --expect-text "Hello from maya! and static next" --press-target 'span:"next"' --expect-text '#go' \
  --press-id swap --expect-text "No tags" --press-id swap --expect-text "Hello from maya! and static next"
run_case tests/compat/TextViewRenderers.tsx --viewport 360x360 \
  --expect-text 'inline a' --expect-text 'inline b' --expect-text 'block x^2' --expect-text 'aside Hello' \
  --expect-text 'Logo https://example.invalid/logo' --expect-text 'Cover Open' \
  --press-id label:Logo --expect-text "image Logo" --press-id label:Cover --expect-text "link #cover" \
  --press-id swap --expect-text 'inline c' --expect-absent 'inline a' --expect-absent 'block x^2'
run_case tests/compat/TextViewTasks.tsx --viewport 300x300 \
  --press-id label:Nested --expect-text '1 true' --press-id label:End --expect-text '2 false' \
  --press-id label:One --expect-text '0 false' --expect-style 'label:"One" backgroundColor #ae0000ff' \
  --press-id swap --press-id label:Two --expect-text '0 true' --press-id label:End --expect-text '1 true' \
  --press-id swap --press-id label:End --expect-text '2 false'
run_case tests/compat/TextViewActions.tsx --viewport 300x300 \
  --expect-text "rows 1" --expect-text "action send" --expect-text "txt/item 0" \
  --expect-prop 'scroll:text:"short" horizontal true' --expect-prop 'scroll:text:"short" scrollbar false' \
  --expect-prop 'scroll:text:"print(0)" scrollbar false' --expect-style 'parent:parent:text:"short" backgroundColor #aa00aaff' \
  --press-id label:Send --expect-text "send print(0)" --press-id change --expect-text "rows 2" --expect-absent "rows 1" \
  --expect-text "txt/item 1" --expect-prop 'scroll:text:"short" scrollbar true' \
  --press-id label:Send --expect-text "send print(1)"
run_case tests/compat/TextViewHTML.tsx --viewport 300x260 \
  --editor 'html {"expect":"A green","span":{"at":3,"alignment":"right","fontWeight":600,"color":"#11aa22"}}' \
  --expect-style 'span:"green" color #11aa22ff' --expect-style 'span:"green" fontWeight 600' \
  --expect-text "hidden link fallback" --press-id change --expect-text "new body" --expect-absent "A green"
run_case tests/compat/TextViewCopy.tsx --viewport 300x260 \
  --select-text 'doc 0 repeat' --expect-text '["*repeat*","<p><em>repeat</em></p>"]' \
  --select-text 'doc 11 repeat' --expect-text '["**repeat**","<p><strong>repeat</strong></p>"]' \
  --select-text $'doc 14 eat\n\nx & y' --expect-text '["**eat**\n\nx & y","<p><strong>eat</strong></p>\n<p>x &amp; y</p>"]' \
  --press-id all --expect-text '["*repeat* and **repeat**\n\nx & y","<p><em>repeat</em> and <strong>repeat</strong></p>\n<p>x &amp; y</p>"]' \
  --press-id clear --expect-text '["",""]'
# TextKit can substitute Apple Color Emoji, which has no semibold face.
# Check the styled UTF-16 range and the actual font on the adjoining letter.
run_case tests/compat/TextViewSearch.tsx --viewport 240x200 --reduce-motion on \
  --expect-style 'span:"🌸" fontWeight 600' --editor 'doc {"span":{"at":0,"fontWeight":600}}' \
  --editor 'doc {"expect":"a🌸bc","span":{"at":1,"backgroundColor":"#ee0011"}}' \
  --editor 'doc {"span":{"at":3,"backgroundColor":"#ee0011"}}' --editor 'doc {"span":{"at":4,"backgroundColor":"#0022ee"}}' \
  --press-id find --next-frame --expect-text retained --expect-offset "pane 100" \
  --editor 'doc {"span":{"at":1,"backgroundColor":"#0022ee"}}' \
  --press-id last --next-frame --expect-offset "pane 140" --press-id top --next-frame --expect-offset "pane 0" \
  --press-id invalid --expect-text "invalid range" --press-id change \
  --editor 'doc {"expect":"a🌸bd","span":{"at":1,"backgroundColor":"#cccccc"}}'
run_case tests/compat/TextViewTracking.tsx --viewport 240x190 \
  --expect-style 'text:"ABCD EFGH" fontWeight 600' --expect-style 'span:"EFGH" letterSpacing -0.2' \
  --expect-prop 'text:"ABCD EFGH" role header' --editor 'preview {"span":{"at":0,"letterSpacing":-0.3}}' --editor 'preview {"span":{"at":5,"letterSpacing":-0.2}}' \
  --expect-frame 'preview 0 0 124 24' --press-id change --editor 'preview {"span":{"at":2,"letterSpacing":12}}' \
  --editor 'preview {"span":{"at":6,"letterSpacing":-0.2}}' --expect-frame 'preview 0 0 124 48' \
  --press-id change --expect-frame 'preview 0 0 124 24' --editor 'preview {"span":{"at":1,"letterSpacing":-0.3}}'
run_case tests/compat/TextView.tsx --expect-text "Hello Zig" --expect-text "Second block" \
  --expect-text Next --press-id next --expect-text Updated
run_case tests/compat/TextGetter.tsx --expect-text "value 0" --expect-text "read 0 and 1" \
  --press-id next --expect-text "value 1" --expect-text "read 1 and 2"
run_case tests/compat/StyleList.tsx --viewport 200x180 --expect-frame 'row 0 0 64 20' \
  --expect-frame 'bar 0 20 100 32' --expect-style 'row opacity 0.5' \
  --hover 'row enter' --expect-style 'row opacity 0.75' --hover 'row leave' \
  --press-id row --expect-frame 'row 0 0 77 20'
run_case tests/compat/DeviceEvents.tsx --expect-text 'active wakes 0' --expect-text 'no accent' \
  --expect-text 'true unknown false false unknown' --device-event '{"lifecycle":"inactive"}' \
  --device-event '{"wake":{}}' --expect-text 'inactive wakes 1' --device-event '{"lifecycle":"background"}' \
  --device-event '{"network":{"kind":"none"}}' --expect-text 'false none false false unknown' \
  --device-event '{"network":{"kind":"none"}}' --press Sample --expect-text '2 routes' \
  --device-event '{"wake":{}}' --device-event '{"lifecycle":"active"}' --expect-text 'active wakes 2' \
  --device-event '{"network":{"kind":"wifi","expensive":true,"constrained":true}}' \
  --expect-text 'true wifi true true unknown' --device-event '{"accent":{"light":11259375,"dark":255}}' \
  --press Light --expect-text '#ABCDEF' --press Dark --expect-text '#0000FF' \
  --device-event '{"accent":null}' --expect-text 'no accent'
run_case tests/compat/DeviceRegion.tsx --expect-text 'en-US en-US UTC h12 7 us fahrenheit' \
  --system-locale 'fr_CA' --expect-text 'fr-CA fr-CA UTC h23 7 metric celsius' \
  --press Japanese --system-locale 'en_GB' --expect-text 'ja-JP ja-JP UTC h23 1 uk celsius' \
  --press Reset --expect-text 'en-GB en-GB UTC h23 1 uk celsius'
run_case tests/compat/DeviceText.tsx --test-approx-text --viewport 600x400 \
  --expect-frame 'field 0 0 110 12' --expect-frame 'plain 0 12 22 14' --expect-text '1 rejected 7' \
  --press Zoom --expect-text '2 rejected 7' --expect-frame 'field 0 0 220 24' \
  --expect-frame 'plain 0 24 44 28' --expect-style 'fixed fontSize 12' --expect-style 'rich fontSize 18' \
  --expect-style 'span:"Cap" fontSize 24' --press Toggle --expect-frame 'plain 0 24 22 14' \
  --press Toggle --expect-frame 'plain 0 24 44 28' --press Reset --expect-style 'span:"Cap" fontSize 16' \
  --expect-frame 'plain 0 12 22 14'
run_case tests/compat/DeviceGeometry.tsx --viewport 599x600 --expect-text 'compact regular 1' \
  --resize 550x610 --pixel-ratio 2 --expect-text 'compact regular 2' --resize 600x599 \
  --expect-text 'regular compact 2' --press Read --expect-text '2 horizontal changes'
run_case tests/compat/PlatformModules.tsx --viewport 200x180 --expect-absent accessory --expect-frame "after 0 30 200 25"
run_case tests/compat/Pagination.tsx --expect-text 4294967295 \
  --expect-accessibility 'parent:text:"5" {"role":"AXButton","selected":true}' \
  --expect-prop 'parent:text:"5" accessibilityState.current page' --press 5 --expect-text "Visits 0 last 0" \
  --focus-id 'parent:text:"6"' --press 6 --expect-text 'Visits 1 last 6' \
  --expect-no-prop 'parent:text:"5" accessibilityState.current' --expect-prop 'parent:text:"6" accessibilityState.current page' \
  --expect-style 'parent:text:"6" opacity 0.5' --expect-accessibility 'parent:text:"5" {"selected":false}' \
  --press 4294967295 --expect-text 'Visits 2 last 4294967295' --expect-text 4294967293 --expect-absent 6 \
  --press-id one --expect-absent 4294967295 --expect-absent 1 \
  --expect-accessibility 'label:Back {"enabled":false}' --expect-accessibility 'label:Forward {"enabled":false}'
run_case tests/compat/NumberInput.tsx --press-id edit \
  --expect-accessibility 'label:Price {"role":"AXIncrementor","min":-2,"max":2}' \
  --fill-id 'label:Price ０，１０' --expect-input 'label:Price 0.10' \
  --type-id 'label:Price a' --expect-input 'label:Price 0.10' --key up --expect-input 'label:Price 0.30' \
  --key pageup --expect-input 'label:Price 0.30' --expect-text 'Sent 0.3 2.' \
  --fill-id 'label:Price −' --expect-input 'label:Price -' --key down --expect-input 'label:Price -0.2' \
  --view-event $'label:Price\tonAccessibilityAction\t{"actionName":"increment"}' --expect-input 'label:Price 0.0' \
  --fill-id 'label:Price 9' --blur-id label:Price --expect-input 'label:Price 9' \
  --press-id edit --press-id disable --key up --expect-text 'Sent 0.3 2 null -0.2 0 9 2 blur blur.'
run_case tests/compat/Otp.tsx --press-id focus --expect-text 'Focus +.' \
  --type-id 'label:Passcode ａb!' --expect-input 'label:Passcode AB' \
  --press-id echo --expect-input 'label:Passcode AB' --type-id 'label:Passcode １' --expect-input 'label:Passcode AB1' \
  --fill-id 'label:Passcode AB1xyz4' --expect-input 'label:Passcode XYZ4' --expect-text 'Reported A,AB,AB1,XYZ4 done XYZ4' \
  --press-id set --expect-input 'label:Passcode Q' --press-id block --expect-text 'Focus +-.' --press-id focus \
  --expect-text 'Focus +-.' --press-id remove --advance-ms 1000 --expect-text 'Mounted false'
run_case tests/compat/Insets.tsx --expect-text "Keyboard 0/0 reads 1" \
  --device-event '{"safe_area":{"top":10,"right":9,"bottom":8,"left":7}}' \
  --expect-text "Surface 7/10/9/8" --expect-text "Root 7/10/9/8" --expect-text "Page 7/0/9/8" --expect-text "Modal 7/10/9/8" \
  --view-event $'Page\tonInsets\t{"top":4,"right":3,"bottom":2,"left":1}' \
  --view-event $'Modal\tonInsets\t{"top":8,"right":7,"bottom":6,"left":5}' \
  --expect-text "Page 1/4/3/2" --expect-text "Root 7/10/9/8" --expect-text "Modal 5/8/7/6" \
  --press-id toggle --press-id toggle --expect-text "Modal 7/10/9/8" --expect-text "Page 1/4/3/2" \
  --device-event '{"keyboard":{"height":10,"duration":120}}' --device-event '{"keyboard":{"height":10,"duration":120}}' \
  --expect-text "Keyboard 10/120 reads 2" --device-event '{"keyboard":{"height":10,"duration":90}}' --expect-text "Keyboard 10/90 reads 3"
run_case tests/compat/Keyboard.tsx --press-id first --expect-text "Changes A." \
  --press-id second --press-id blur --expect-text "Changes AaB." \
  --press-id dismiss --press-id dismiss --expect-text "Changes AaBb." \
  --press-id first --press-id blur --expect-text "Changes AaBbAa."
run_case tests/compat/Exports.tsx --expect-text 'Exports checked' \
  --press 'Exports checked' --expect-text 'Native handler checked'
run_case tests/compat/Fetch/App.tsx --expect-text "asset fetch passed"
run_case tests/compat/Alerts/App.tsx --press-id queue --advance-ms 300 --expect-text Ready \
  --answer-alert '{"title":"First","key":"return"}' --expect-text "Ready rename/Trip" \
  --answer-alert '{"title":"Second","key":"return","expectDisabled":true}' \
  --answer-alert '{"title":"Second","key":"escape"}' --expect-text "Ready rename/Trip stop/null" \
  --answer-alert '{"title":"Third","key":"return"}' --expect-text "Ready rename/Trip stop/null keep/null" \
  --press-id prompt --answer-alert '{"key":"return","expectDisabled":true}' \
  --answer-alert '{"action":"rename","value":"大切なメモ"}' \
  --expect-text "Ready rename/Trip stop/null keep/null rename/大切なメモ" \
  --press-id prompt --answer-alert '{"key":"escape"}' --press-id discard --answer-alert '{"key":"escape"}' \
  --press-id discard --answer-alert '{"key":"return","expectDisabled":true}' --answer-alert '{"action":"discard"}' \
  --expect-text "Ready rename/Trip stop/null keep/null rename/大切なメモ cancel/ safe/null discard/null" \
  --press-id queue
run_case tests/compat/DockCommands.tsx --viewport 720x400 \
  --press Move --expect-text 'ca/1/140 removed=[]' --press-id body-b \
  --press Split --expect-text 'split 180/140 removed=[]' --expect-text 'b clicks 1' \
  --press Merge --expect-text 'bca/2 removed=[]' --press Insert --expect-text 'row 3/120,130 removed=[]'
run_case tests/compat/DockDrawer.tsx --viewport 720x420 \
  --expect-absent 'files 0' --press-id left --press-id files --expect-text 'files 1' \
  --press-id bottom --expect-text 'logs 0' --expect-absent 'files 1' --key escape --expect-absent 'logs 0' \
  --press-id width --expect-text 'files 1' --expect-text 'Edits 0' \
  --expect-frame 'parent:parent:parent:parent:body 160 24 560 216' \
  --press-id shrink --expect-frame 'parent:parent:parent:parent:body 100 24 620 216' \
  --press-id left --expect-absent 'files 1' --expect-text 'Edits 2' \
  --press-id width --press-id left --expect-text 'files 1' --expect-text 'Edits 2'
run_case tests/compat/DockLifecycle.tsx --viewport 500x300 \
  --adjust "label:Resize preview 250" --adjust "label:Resize preview increment" \
  --expect-text "1 changes, split 260" --adjust "label:Resize preview 260" \
  --touch "start 260 70" --touch "move 295 70" --expect-text "dragging" \
  --adjust "label:Resize preview 295" --expect-text "1 changes, split 260" \
  --touch "end 295 70" --expect-text "2 changes, split 295"
run_case tests/compat/Resizable.tsx --viewport 801x360 \
  --adjust "label:Adjust sidebar width 200" --adjust "label:Resize editor and preview 300" \
  --expect-frame "nav 0 0 200 309" --expect-frame "workspace 201 0 600 309" \
  --expect-frame "edit 0 0 300 309" --expect-frame "preview 301 0 299 309" \
  --adjust "label:Resize editor and preview enter" --expect-text "hovered" \
  --adjust "label:Resize editor and preview leave" --expect-text "idle" \
  --touch "start 501 80" --touch "move 561 80" --expect-frame "edit 0 0 360 309" \
  --expect-text "200 changes 0 editor none" --touch "end 561 80" --expect-text "200 changes 0 editor 360/239" \
  --press-id hide --expect-frame "workspace 0 0 801 309" --expect-absent Navigator \
  --press-id hide --expect-frame "edit 0 0 360 309" \
  --touch "start 200 80" --touch "move 480 80" --touch "move 500 80" --expect-frame "workspace 421 0 380 309" \
  --touch "end 500 80" --expect-text "420 changes 1 editor 360/239" \
  --touch "start 420 80" --touch "move 140 80" --expect-frame "nav 0 0 180 309" \
  --touch "move 420 80" --touch "end 420 80" --expect-text "420 changes 1 editor 360/239" \
  --adjust "label:Adjust sidebar width decrement" --adjust "label:Adjust sidebar width 410" \
  --press-id lock --adjust "label:Adjust sidebar width increment" --expect-text "410 changes 2 editor 360/239"
run_case tests/compat/GlobalShortcut.tsx --await-native 500 --expect-text "app +a +b -unsupported" \
  --expect-desktop '{"shortcuts":2}' --desktop-event '{"event":"shortcut","key":"mod+shift+k"}' \
  --desktop-event '{"event":"shortcut","key":"alt+f10"}' --expect-text "app +a +b -unsupported a b" \
  --press Replace --await-native 500 --expect-desktop '{"shortcuts":2}' \
  --desktop-event '{"event":"shortcut","key":"mod+shift+k"}' --expect-text "app +a +b -unsupported a b +c c" \
  --press Remove --desktop-event '{"event":"shortcut","key":"mod+shift+k","absent":true}' --expect-desktop '{"shortcuts":1}' \
  --press Clear --expect-desktop '{"shortcuts":0}' --desktop-event '{"event":"shortcut","key":"alt+f10","absent":true}'
run_case tests/compat/Tray/App.tsx \
  --expect-desktop '{"tray":true,"title":"🌸1","tooltip":"Demo 1","template":true,"left":true,"path":["Run"],"icon":true}' \
  --expect-desktop '{"tray":true,"path":["Nested","Stop"],"disabled":true}' \
  --desktop-event '{"event":"trayClick"}' --desktop-event '{"event":"trayMenu","path":["Run"]}' \
  --desktop-event '{"event":"trayMenu","path":["Nested","Check"],"checked":true}' --expect-text "app click1 run1 check1" \
  --press Update --expect-desktop '{"tray":true,"title":"🌸2","template":true,"left":false}' \
  --desktop-event '{"event":"trayClick"}' --desktop-event '{"event":"trayMenu","path":["Nested","Check"],"checked":false}' \
  --press Refresh --expect-desktop '{"tray":true,"title":"🌸3","menuBuilds":2}' \
  --desktop-event '{"event":"trayMenu","path":["Run"]}' \
  --press Remove --expect-desktop '{"tray":false}' --choose-menu '{"path":["File","Star"],"icon":true}' \
  --expect-text "app click1 run1 check1 click2 check2 run3 star"
run_case tests/compat/ModalClose.tsx --expect-desktop '{"windows":4}' \
  --desktop-event '{"event":"closePress","reason":"shortcut"}' --expect-desktop '{"pendingQuit":"none","hidden":false}' \
  --desktop-event '{"event":"closePress","window":"panel"}' --desktop-event '{"event":"escape","window":"panel"}' \
  --expect-desktop '{"windows":4}' --expect-text ready \
  --desktop-event '{"event":"closePress","window":"other"}' --expect-text 'ready other' \
  --desktop-event '{"event":"closePress","window":"confirm"}' --desktop-event '{"event":"closePress"}' \
  --expect-text 'ready other ask' --expect-desktop '{"pendingQuit":"user","windows":2}' \
  --press 'Hide child' --expect-desktop '{"window":"child","shown":false}' \
  --desktop-event '{"event":"closePress","window":"panel"}' --expect-text 'ready other ask panel' \
  --expect-desktop '{"windows":0}'

run_case tests/compat/ClosePress.tsx --expect-desktop '{"windows":1,"hidden":false}' \
  --desktop-event '{"window":"tools","event":"closePress","reason":"shortcut"}' \
  --expect-text 'ready tools-shortcut' --expect-desktop '{"windows":1}' \
  --desktop-event '{"window":"tools","event":"closePress"}' \
  --expect-text 'ready tools-shortcut tools-closeButton closePress' --expect-desktop '{"windows":0}' \
  --press 'Open panel' --expect-desktop '{"windows":1}' --desktop-event '{"event":"closePress","reason":"menu"}' \
  --expect-text-contains 'menu-shown' --expect-desktop '{"hidden":false,"windows":1}' \
  --desktop-event '{"event":"closePress","reason":"shortcut"}' --expect-text-contains 'menu-shown shortcut-shown parentClose last' \
  --expect-desktop '{"hidden":true,"quit":false,"windows":0}' --press Restore \
  --desktop-event '{"event":"closePress"}' --expect-text-contains 'last closeButton-shown' \
  --expect-desktop '{"hidden":false}' --press Force --expect-desktop '{"hidden":true,"quit":false}' \
  --expect-text-contains 'last closeButton-shown last'
run_case tests/compat/Restart.tsx --press Restart --expect-desktop '{"quit":false,"restart":false}' \
  --expect-text "cleaning" --advance-ms 40 --expect-text "done" \
  --expect-desktop '{"quit":true,"restart":true}'
mkdir "$tmp/no-restart"
cp tests/compat/Restart.tsx "$tmp/no-restart/App.tsx"
echo '{"capabilities":{"windows":true}}' > "$tmp/no-restart/nsh.json"
run_case "$tmp/no-restart/App.tsx" --press Restart --advance-ms 300 --expect-text "ready" \
  --expect-desktop '{"quit":false,"restart":false}'
run_case tests/compat/QuitRequest.tsx --desktop-event '{"event":"closePress"}' \
  --expect-desktop '{"pendingQuit":"user","quitSerial":1,"hidden":false}' \
  --desktop-event '{"event":"quitRequest"}' --desktop-event '{"event":"quitRequest","system":true}' \
  --desktop-event '{"event":"closePress"}' --expect-text 'ready ask' \
  --expect-desktop '{"pendingQuit":"system","quitSerial":2,"quit":false}' \
  --press Cancel --expect-desktop '{"pendingQuit":"none","quit":false}' \
  --desktop-event '{"event":"quitRequest","system":true}' --desktop-event '{"event":"quitTimeout","serial":2}' \
  --expect-desktop '{"pendingQuit":"system","quitSerial":3}' --desktop-event '{"event":"quitTimeout","serial":3}' \
  --expect-desktop '{"pendingQuit":"none","quit":false}' --desktop-event '{"event":"quitRequest","system":true}' \
  --press Approve --expect-desktop '{"pendingQuit":"none","quit":true,"approvedSystemQuit":true}' \
  --expect-text 'ready ask ask ask quit'
run_case tests/compat/QuitRequest.tsx --desktop-event '{"event":"quitRequest","system":true}' --press Reset \
  --expect-desktop '{"pendingQuit":"none"}' --desktop-event '{"event":"quitRequest"}' \
  --desktop-event '{"event":"quitRequest"}' --expect-text 'ready ask ask ask' \
  --desktop-event '{"event":"quitRequest","system":true}' --expect-desktop '{"quit":true,"approvedSystemQuit":false}' \
  --expect-text 'ready ask ask ask quit'
run_case tests/compat/QuitRequest.tsx --press Guard --desktop-event '{"event":"closePress"}' \
  --expect-text 'ready guard' --expect-desktop '{"pendingQuit":"none","hidden":false}' \
  --desktop-event '{"event":"quitRequest","system":true}' --press Remove \
  --expect-desktop '{"pendingQuit":"none","quit":false}' --desktop-event '{"event":"quitRequest"}' \
  --expect-desktop '{"quit":true,"approvedSystemQuit":false}' --expect-text 'ready guard ask quit'
run_case tests/compat/QuitRequest.tsx --press Retain --desktop-event '{"event":"closePress"}' \
  --expect-desktop '{"hidden":true,"pendingQuit":"none","quit":false}' --expect-text 'ready guard'

run_case tests/compat/Quit.tsx --press Quit --expect-desktop '{"quit":false}' --expect-text 'app start next' \
  --advance-ms 40 --expect-text 'app start next fast' --expect-desktop '{"quit":false}' \
  --advance-ms 80 --expect-text 'app start next fast slow' --expect-desktop '{"quit":true}'
run_case tests/compat/Quit.tsx --press Timeout --expect-desktop '{"quit":false}' --advance-ms 199 --expect-desktop '{"quit":false}' \
  --advance-ms 1 --expect-desktop '{"quit":true}'

run_case tests/compat/WindowHandoff.tsx --press Default --expect-text First \
  --desktop-event '{"event":"closePress","window":"first"}' \
  --expect-desktop '{"hidden":true,"windows":0,"quit":false}' --expect-text "app closed" \
  --desktop-event '{"event":"reopen"}' --expect-desktop '{"hidden":false}' \
  --desktop-event '{"event":"closePress"}' --expect-text "app closed closed quit"
run_case tests/compat/WindowHandoff.tsx --press Begin --expect-text First \
  --expect-desktop '{"hidden":true,"windows":1,"quit":false}' \
  --desktop-event '{"event":"trayClick"}' --expect-text Second \
  --expect-desktop '{"hidden":true,"windows":1,"quit":false}' --expect-text app \
  --desktop-event '{"event":"closePress","window":"second"}' \
  --expect-desktop '{"windows":0,"quit":true}' --expect-text "app closed quit"
TZ=UTC run_case tests/compat/DateTime/App.tsx --expect-text "All dates passed"
run_case tests/compat/NumberFormat/App.tsx --expect-text 111111111111
run_case tests/compat/Translations/App.tsx --expect-text '2 en-US Hello Ada en/zh' \
  --expect-text 'Hello Bob' --press Chinese --expect-text '2 zh-Hant-TW 你好 Ada en/zh' \
  --press Add --expect-text 'Bonjour Bob' --press Reset --expect-text '2 en-US Hello Ada en/fr/zh'
run_case tests/compat/Updater.tsx --expect-text 'TypeError ERR_FEATURE_UNAVAILABLE_ON_PLATFORM ABORT_ERR 0 false'
run_case tests/compat/NotificationsDenied/App.tsx --expect-text 'Denied 7'
run_case tests/compat/Notifications/App.tsx --expect-text 'checked 5 false unavailable' \
  --desktop-event '{"event":"notificationPress","id":"a"}' --press Listen --expect-text "Pressed a" \
  --desktop-event '{"event":"notificationPress","id":"b"}' --expect-text "Pressed a,b" --press Stop \
  --desktop-event '{"event":"notificationPress","id":"c"}' --expect-text "Pressed a,b" \
  --press Listen --expect-text "Pressed a,b,c"
links=()
for i in {1..17}; do
  links+=(--desktop-event "{\"event\":\"openURL\",\"url\":\"studio://order/$i\"}")
done
run_case tests/compat/Links/App.tsx "${links[@]}" --press Listen \
  --expect-text 'Seen 16 studio://order/2 studio://order/17' \
  --desktop-event '{"event":"openURL","url":"other://order/42"}' \
  --desktop-event '{"event":"openURL","url":"https://shop.example/orders/1"}' \
  --desktop-event '{"event":"openURL","url":"https://e.shop.example/private"}' \
  --press Read --expect-text 'Seen 17 studio://order/2 at studio://order/17' \
  --desktop-event '{"event":"openURL","url":"https://e.shop.example/orders/1"}' \
  --expect-text 'Seen 18 studio://order/2 https://e.shop.example/orders/1' \
  --press Stop --desktop-event '{"event":"openURL","url":"studio://order/18"}' \
  --press Read --expect-text 'Seen 19 studio://order/2 at studio://order/18' \
  --press Listen --expect-text 'Seen 20 studio://order/2 studio://order/18'
run_case tests/compat/Application/Late.tsx \
  --desktop-event '{"event":"openFiles","paths":["old"]}' \
  --desktop-event "$(python3 -c 'import json; print(json.dumps(dict(event="openFiles", paths=list(map(str, range(65))))))')" \
  --expect-text pending --press Listen --await-text "1000 pending/64:1:64" \
  --press Stop --desktop-event '{"event":"openFiles","paths":["桜","two"]}' \
  --press Listen --await-text "1000 pending/64:1:64/2:桜:two" --press Listen --expect-desktop '{"quit":false}' --expect-text "pending/64:1:64/2:桜:two"
run_case tests/compat/Application/App.tsx \
  --expect-desktop '{"quitMode":"explicit","hidden":false,"quit":false}' \
  --desktop-event '{"event":"lastWindowClosed"}' --expect-desktop '{"hidden":true,"quit":false}' \
  --desktop-event '{"event":"reopen"}' --expect-desktop '{"hidden":false}' --expect-text "app closed reopen" \
  --desktop-event '{"event":"openFiles","paths":["日本語.md","two.md"]}' --expect-text "app closed reopen 日本語.md|two.md" \
  --press Hide --expect-desktop '{"hidden":true}' --press Show --expect-desktop '{"hidden":false}' \
  --desktop-event '{"event":"quitRequest"}' --expect-desktop '{"quit":false}' --press Unsubscribe \
  --desktop-event '{"event":"lastWindowClosed"}' --desktop-event '{"event":"reopen"}' \
  --expect-desktop '{"quitMode":"platform","hidden":false}' --expect-text "app closed reopen 日本語.md|two.md ask closed" \
  --desktop-event '{"event":"quitRequest"}' --expect-desktop '{"quit":true}' \
  --expect-text "app closed reopen 日本語.md|two.md ask closed quit"
run_case tests/compat/ShowMenu.tsx --viewport 400x400 \
  --expect-accessibility 'area {"showMenu":true,"element":true}' --expect-accessibility 'enable {"showMenu":false}' \
  --show-menu-id area --expect-text 0/40/20/60 --expect-accessibility 'target {"showMenu":false}' \
  --press-id enable --expect-accessibility 'target {"showMenu":true}' --show-menu-id target \
  --expect-frame 'parent:parent:parent:text:"First action" 20 84 120 80' --key enter --expect-text selected \
  --press-id modal --expect-accessibility 'area {"showMenu":false}' --expect-accessibility 'inside {"showMenu":true}' \
  --show-menu-id inside --expect-text 'Inside action' --key enter --expect-text inside --key escape \
  --expect-accessibility 'area {"showMenu":true}'
run_case tests/compat/BaseContext.tsx --viewport 400x400 --click '12 12' --touch 'context id:surface 390 20' \
  --expect-text Copy --expect-text 'bottom 301 23' --expect-text 'start primary contextMenu open' \
  --touch 'context id:second 2 2' --expect-absent Copy --expect-absent Paste \
  --expect-text 'start primary contextMenu open cancel pressOutside close' \
  --press-id open --expect-text Paste --key enter --expect-absent Paste \
  --expect-text 'start primary contextMenu open cancel pressOutside close paste' \
  --touch 'context 20 17 ctrl' --expect-text 'bottom 20 20' --key s --key right --expect-text Mail --key enter \
  --expect-absent Copy --expect-text 'start primary contextMenu open cancel pressOutside close paste contextMenu open mail select close'
run_case tests/compat/NativeBase.tsx --expect-text missing --expect-text Available
run_case tests/compat/Pan.tsx --touch 'start 15 15' --touch 'tick move 28 16' --touch 'tick move 31 21' \
  --expect-text '3/5/1' --touch end --expect-text 'end 3/5/0' \
  --touch 'start 10 5' --touch 'tick move 20 6' --touch cancel --expect-text cancel
run_case tests/compat/TextViewMenu.tsx --viewport 320x240 \
  --press-id first --expect-menu '{"popup":true,"path":["First"]}' \
  --touch "context id:doc 7 14" --expect-menu '{"popup":true,"path":["Copy Link"],"x":7,"y":14}' \
  --choose-menu '{"popup":true,"path":["Open"]}' --expect-text "start closed open#go openLink#go" \
  --touch "context id:doc 72 14" --expect-menu '{"popup":true,"path":["Quote"]}' \
  --choose-menu '{"popup":true,"path":["Quote"]}' --expect-text "start closed open#go openLink#go quote-" \
  --touch "context id:doc 7 14" --press-id remove --choose-menu '{"popup":true,"path":["Open"]}' \
  --expect-text "start closed open#go openLink#go quote-"
run_case tests/compat/ContextMenu.tsx --viewport 400x400 \
  --touch "context 230 200" --expect-text "start outer" \
  --touch "start id:inner 3 5" --touch "context id:inner 17 15 ctrl shift" \
  --expect-text "start outer down 17/15" --expect-menu '{"popup":true,"path":["Pick"],"x":47,"y":45}' \
  --choose-menu '{"popup":true,"path":["Pick"]}' --touch end --expect-text "start outer down 17/15 chosen up" \
  --press-id inner --expect-text "start outer down 17/15 chosen up press"
run_case tests/compat/MenuSheet.tsx --press Options --advance-ms 300 --expect-text Grip \
  --press Next --expect-text Previous --expect-text Second --expect-absent First \
  --press Previous --expect-absent Second --expect-text First --press Next \
  --key escape --expect-text First --expect-absent Previous --press-id change \
  --expect-text First --expect-absent Grip --press First --expect-text select --expect-absent First \
  --touch 'context id:context 3 5' --advance-ms 300 --expect-text 'Context grip' \
  --press Delete --expect-text Delete --await-gone '1000 Delete' --expect-absent 'Context grip' \
  --touch 'start text:Notes 3 5' --advance-ms 550 --touch end --expect-absent Delete \
  --touch 'tick start text:Notes 3 5' --advance-ms 250 --touch 'tick move 20 5' --advance-ms 250 \
  --touch 'tick end' --expect-absent Delete --touch 'tick start text:Notes 3 5' \
  --advance-ms 399 --expect-absent Delete --advance-ms 1 --expect-text Delete --touch 'tick end'
run_case tests/compat/MenuButton.tsx --expect-prop "button role button" \
  --press-id button --expect-menu '{"popup":true,"path":[],"count":5}' \
  --expect-menu '{"popup":true,"path":["Name"],"subtitle":"Account"}' \
  --expect-menu '{"popup":true,"path":[1],"separator":true}' \
  --expect-menu '{"popup":true,"path":["Locked"],"disabled":true}' \
  --expect-menu '{"popup":true,"path":[3],"separator":true}' \
  --expect-menu '{"popup":true,"path":["Language","中文"],"checked":true}' \
  --press-id change --choose-menu '{"popup":true,"path":["Name"]}' --expect-text one \
  --press-id button --choose-menu '{"popup":true,"path":["Name"]}' --expect-text two \
  --press-id button --press-id remove --choose-menu '{"popup":true,"path":["Language","中文"]}' --expect-text two
run_case tests/compat/DesktopPopup.tsx \
  --press First --expect-menu '{"popup":true,"path":["Open 1"],"x":20,"y":45}' \
  --expect-menu '{"popup":true,"path":["Folder","Locked"],"disabled":true}' --expect-text start \
  --choose-menu '{"popup":true,"path":["Open 1"]}' --expect-menu '{"popup":true,"absent":true}' \
  --expect-text "start open1 close1" --press First --press Second --expect-text "start open1 close1 close1" \
  --choose-menu '{"popup":true,"dismiss":true}' --expect-text "start open1 close1 close1 close2" \
  --press First --press Invalid --expect-text "start open1 close1 close1 close2 error" \
  --choose-menu '{"popup":true,"path":["Folder","Other"],"checked":true}' \
  --expect-menu '{"popup":true,"path":["Open 2"]}' --choose-menu '{"popup":true,"path":["Open 2"]}' \
  --choose-menu '{"path":["App","Open"]}' --press Copy --expect-menu '{"performed":"copy"}' \
  --expect-text "start open1 close1 close1 close2 error next close1 open2 close2 app" \
  --press Empty --await-native 500 --expect-text "start open1 close1 close1 close2 error next close1 open2 close2 app empty"
run_case tests/compat/Compression.tsx --expect-text 'compression 2'
# A small gzip expands to one byte past QuickJS's 32 MiB ceiling.
python3 - "$tmp/ceiling.tsx" <<'PYCODE'
import base64, sys, zlib
from pathlib import Path
encoder = zlib.compressobj(9, wbits=31)
data = b''.join(encoder.compress(bytes(32768)) for _ in range(1024))
data += encoder.compress(b'x') + encoder.flush()
Path(sys.argv[1]).write_text('''
import {mount,Text} from "nsh";
import {gunzipSync} from "zlib";
import {Buffer} from "buffer";
let result = "unbounded";
try {
  gunzipSync(Buffer.from("%s", "base64"), {maxOutputLength:Infinity});
} catch (error) {
  result = String(error);
}
mount(() => <Text>{result}</Text>);
''' % base64.b64encode(data).decode())
PYCODE
run_case "$tmp/ceiling.tsx" --expect-text 'RangeError: Cannot create a Buffer larger than 33554432 bytes'
run_case tests/compat/InlineCopy.tsx \
  --editor 'formula {"selectAll":true,"selectionText":"🌸 $x²$+ end"}' \
  --press Change --editor 'formula {"selectAll":true,"selectionText":"🌸 🍎+ end"}' \
  --press Remove --editor 'formula {"selectAll":true,"selectionText":"🌸 + end"}'
run_case tests/compat/UrlModule.tsx --expect-text 'URL utilities passed'
run_case tests/compat/StandardMenu.tsx \
  --expect-menu '{"standard":true,"path":[0,0],"role":"about"}' \
  --expect-menu '{"standard":true,"path":[1,0],"role":"undo","key":"z","mods":8}' \
  --expect-menu '{"standard":true,"path":[2,2],"role":"toggleFullScreen","key":"f","mods":9}' \
  --press Publish --expect-absent File --expect-absent Tools --expect-menu '{"path":[0,8],"role":"quit","key":"q","mods":8}' \
  --expect-menu '{"path":["File"],"count":1}' --expect-menu '{"path":[2,3],"role":"cut"}' \
  --expect-menu '{"path":[4,0],"role":"minimize","key":"m","mods":8}' \
  --choose-menu '{"path":[3,"Inspect"]}' --expect-text Inspect --press Custom \
  --expect-menu '{"path":["Demo",0],"role":"about"}' --choose-menu '{"path":[1,"Change"]}' \
  --expect-text Change --expect-menu '{"path":[2,"Actions","Fit"],"role":"zoom"}' \
  --expect-menu '{"path":[],"count":3}' --press Empty --expect-menu '{"path":[],"count":0}' \
  --press Remove --expect-menu '{"absent":true}' --expect-menu '{"standard":true,"path":[2,4],"role":"close","key":"w","mods":8}' \
  --expect-desktop '{"quit":false}' --desktop-event '{"event":"quitRequest"}' --expect-desktop '{"quit":true}'
run_case tests/compat/DesktopMenu.tsx \
  --expect-menu '{"path":["Demo","Quit"],"role":"quit","key":"q","mods":8}' \
  --expect-menu '{"path":["Demo","Hide others"],"role":"hideOthers","key":"h","mods":10}' \
  --expect-menu '{"path":["Edit",0],"role":"copy","key":"c","mods":8}' \
  --expect-menu '{"path":["Edit",1],"role":"redo","key":"z","mods":12}' \
  --expect-menu '{"path":["File",1],"separator":true}' --expect-menu '{"path":["File",4],"separator":true}' \
  --expect-menu '{"path":["File","Never"],"disabled":true}' --key mod+l --key mod+f --expect-text log \
  --expect-menu '{"path":["File","Visible"],"checked":false}' --key mod+shift+v \
  --expect-menu '{"path":["File","Visible"],"checked":true}' --choose-menu '{"path":["File","Visible"]}' \
  --expect-menu '{"path":["File","Visible"],"checked":false}' --key mod+n --expect-text "log v1" \
  --press-id swap --choose-menu '{"path":["File","New"]}' --expect-text "log v1 v2" \
  --press-id invalid --key mod+n --expect-text "log v1 v2 7 v2" \
  --focus-id edit --key backspace --expect-text "log v1 v2 7 v2" --blur-id edit --key backspace \
  --choose-menu '{"path":["File","Nested","Format"]}' --press-id toggle --expect-menu '{"absent":true}' \
  --key mod+n --expect-text "log v1 v2 7 v2 back format" --press-id toggle --key mod+n \
  --expect-text "log v1 v2 7 v2 back format v2"
run_case tests/compat/Press.tsx --click '33 34' --expect-text dup --expect-text '13/14/33/34/0/0/0/0/0/1' \
  --view-event $'go\tonPress\t{"clickCount":2,"position":{"x":3.5,"y":9},"modifiers":{"control":true,"platform":true}}' \
  --expect-text dupp --expect-text '3.5/9/23.5/29/1/0/0/1/0/2' \
  --focus-id go --key space --expect-text duppp --expect-text '0/0/0/0/0/0/0/0/0/0' \
  --expect-prop 'child delayLongPress 800' --expect-no-prop 'go delayLongPress' \
  --click '35 76 799' --expect-text dupppdup --click '35 76 800' --expect-text dupppdupdh10u
run_case tests/compat/HitSlop.tsx --expect-frame 'target 30 30 50 20' --expect-hit 'target 24 38' \
  --click '24 38' --expect-text Narrow --expect-hit 'parent 24 38' --expect-hit 'target 29 38'
run_case tests/compat/Link.tsx --expect-accessibility 'go {"role":"AXLink","value":"page"}' --focus-id go --key space --expect-text '/route!' \
  --press-id go --expect-text '/route!/route!' \
  --hover 'go enter' --advance-ms 600 --expect-text More --press-id disable --expect-absent 'More'
run_case tests/compat/OverlayOutside.tsx --viewport 200x160 \
  --click '145 80' --expect-text '145/80 press' \
  --touch 'start 135 110' --touch end --expect-text '135/110 touch' \
  --expect-hit 'inside 60 40' --click '60 40' --expect-text '135/110 touch inside'
run_case tests/compat/Overlay.tsx --viewport 200x150 --expect-text 'rejected 4' \
  --expect-frame 'outer 152 126 40 16' --expect-frame 'own 2 2 40 16' \
  --press-id edge --expect-frame 'outer 160 134 40 16' --press-id inset \
  --expect-frame 'outer 144 118 40 16' --expect-frame 'own 2 2 40 16' \
  --key escape --expect-no-id outer
run_case tests/compat/ToastStack.tsx --advance-ms 500 --expect-frame 'stack 0 0 200 50' \
  --expect-layer 'parent:a opacity 0' --expect-layer 'parent:b scaleX 0.9' --expect-layer 'parent:c opacity 1' \
  --hover 'stack enter' --advance-ms 500 --expect-frame 'stack 0 0 200 116' --expect-animated 'parent:a transform.0 76' \
  --expect-layer 'parent:a opacity 1' --expect-layer 'parent:b scaleX 1' --key escape --expect-text 'Log+x.' \
  --hover 'stack leave' --press Reverse --advance-ms 500 --expect-layer 'parent:c opacity 0' --expect-layer 'parent:a opacity 1' \
  --touch 'tick start id:a 10 5' --touch 'tick move 35 5' --expect-animated 'a transform.0 25' \
  --touch 'tick cancel' --advance-ms 250 --expect-animated 'a transform.0 0' --expect-text 'Log+x-+-.' \
  --touch 'tick start id:a 10 5' --touch 'tick move 35 5' --touch 'tick end' --advance-ms 250 \
  --expect-animated 'a transform.0 216' --expect-text 'Log+x-+-+!-.' --press Clear --key escape \
  --expect-frame 'stack 0 0 200 0' --expect-text 'Log+x-+-+!-.'
run_case tests/compat/ToastManager.tsx --advance-ms 99 --press Step --expect-text 'false + - removed  count 3' \
  --advance-ms 1 --press Step --expect-text 'true +abc - removed  count 3' \
  --advance-ms 500 --press Pause --advance-ms 19 --press Step --expect-text 'false + - removed  count 3' \
  --advance-ms 1 --press Step --expect-text 'true + -b removed  count 3' --press Replace --expect-text 'Limited abc old 1 order bca' \
  --advance-ms 50 --press Step --expect-text 'true + - removed b=2 count 2' --press Close --expect-text 'All ca ending 2' \
  --advance-ms 50 --press Step --expect-text 'true + - removed c=3,a=4 count 0'
run_case tests/compat/ColorRail.tsx --viewport 300x400 \
  --expect-frame 'label:Area 200 0 8 8' --expect-frame 'label:Value 200 10 8 8' \
  --expect-layer 'below:label:Area gradients 2' --focus-id label:Value --key shift+left \
  --expect-text 'Edit hsb(0 100% 90%)' --expect-frame 'label:Value 180 10 8 8' \
  --press-id mirror --expect-frame 'label:Value 20 10 8 8' --expect-frame 'label:Area 0 10 8 8' \
  --key left --expect-text 'Edit hsb(0 100% 91%)' --key home --expect-text 'Edit hsb(0 100% 0%)' \
  --key end --focus-id label:Area --key right --expect-text 'Edit hsb(0 99% 100%)' \
  --focus-id label:LCH --key end --expect-prop 'label:LCH accessibilityValue min=0 max=0.4 now=0.4 text=0.4'
run_case tests/compat/PickerColor.tsx \
  --expect-prop 'eye role button' --expect-prop 'eye accessibilityState disabled=true' \
  --expect-no-style 'chip borderWidth' --expect-drawing 'below:below:mark fillRect 4 4 4 4' --expect-input 'hex #808080' \
  --fill-id 'hue 240' --submit-id hue --expect-input 'hue 240' --expect-text Edits1-1. \
  --focus-id sat --fill-id 'sat 100' --expect-input 'hex #000080' --blur-id sat --expect-text Edits2-2. \
  --fill-id 'hex invalid' --submit-id hex --expect-input 'hex #000080' --expect-text Edits2-3. \
  --fill-id 'hex 00ff00' --submit-id hex --expect-input 'hsb hsb(120 100% 100%)' \
  --press-id chip --expect-input 'lch oklch(54.6% 0.215 262.9)' --expect-text Edits4-5. \
  --view-event $'sat\tonChange\t{"text":"100"}' --view-event $'sat\tonBlur\t{}' --expect-text Edits5-6.
run_case tests/compat/Carousel.tsx \
  --expect-layer 'track offsetX 300' --expect-animated 'a transform.0 0' --expect-animated 'c transform.0 -300' \
  --press-id prev --advance-ms 360 --expect-text Changes2. --expect-layer 'track offsetX 500' \
  --expect-animated 'a transform.0 300' --expect-animated 'c transform.0 0' \
  --focus-id deck --key right --advance-ms 360 --expect-text Changes20. --expect-layer 'track offsetX 300' \
  --press Reverse --expect-animated 'a transform.0 -300' --expect-animated 'c transform.0 0' \
  --key end --advance-ms 360 --expect-text Changes202. --expect-layer 'track offsetX 500' \
  --press Shrink --expect-layer 'track offsetX 0' --expect-animated 'c transform.0 0' \
  --key right --expect-text Changes202. --press Remove --key left --expect-text Changes202.
run_case tests/compat/Carousel.tsx --wheel-id 'track drag -80 0' --expect-layer 'track offsetX 220' \
  --wheel-id 'track release 0 0' --advance-ms 400 --expect-text Changes2. --expect-layer 'track offsetX 500' \
  --expect-animated 'c transform.0 0' --wheel-id 'track drag 80 0' --wheel-id 'track release 0 0' \
  --advance-ms 400 --expect-text Changes20. --expect-layer 'track offsetX 300'
run_case tests/compat/FocusWithin.tsx \
  --expect-listener $'box\tonFocusIn' --expect-listener $'box\tonFocusOut' \
  --focus-id one --expect-text FocusXB. --blur-id one --expect-text FocusXB. \
  --focus-id two --expect-text FocusXBxY. --next-frame --expect-text FocusXBxY. \
  --blur-id two --next-frame --expect-text FocusXBxYyb. \
  --focus-id two --press-id remove --expect-text FocusXBxYybYBb.
run_case tests/compat/HoverCard.tsx --press-id who --expect-text 'History!.' --expect-absent Preview \
  --hover 'parent:who enter' --advance-ms 599 --expect-absent Preview --hover 'parent:who leave' \
  --advance-ms 600 --expect-absent Preview --hover 'parent:who enter' --advance-ms 600 --expect-text Preview \
  --hover 'parent:who leave' --advance-ms 299 --hover 'parent:inside enter' --advance-ms 400 \
  --press-id inside --expect-text 'History!hover+?.' --hover 'parent:inside leave' --advance-ms 300 \
  --expect-absent Preview --expect-text 'History!hover+?hover-*.' \
  --hover 'parent:who enter' --advance-ms 600 --key escape --expect-text 'History!hover+?hover-*hover+cancel-*.' \
  --hover 'parent:who leave' --hover 'parent:who enter' --press-id remove --advance-ms 700 --expect-absent Preview \
  --hover 'parent:pin enter' --advance-ms 2000 --expect-absent Manual --press-id pin --expect-text Manual \
  --hover 'parent:pin leave' --advance-ms 2000 --expect-text Manual --press-id pin --expect-absent Manual
run_case tests/compat/Tooltip.tsx --viewport 400x400 \
  --hover "a enter" --advance-ms 499 --expect-absent First --advance-ms 1 --expect-text First \
  --expect-frame "bubble 0 0 80 24" --expect-text "Historyhover+" --hover "a leave" --expect-absent First \
  --advance-ms 299 --hover "b enter" --expect-text Second --hover "b leave" --expect-absent Second \
  --advance-ms 301 --hover "b enter" --advance-ms 100 --hover "b leave" --advance-ms 500 --expect-absent Second \
  --hover "b enter" --advance-ms 500 --expect-text Second --hover "b leave" --expect-absent Second \
  --hover "a enter" --expect-text First --press-id a --expect-absent First --expect-text "Historyhover+hover-hover+hover-!" \
  --focus-id c --expect-absent Third --hover "c enter" --expect-text Third --press-id disable --expect-absent Third \
  --hover "d enter" --advance-ms 1000 --expect-absent Manual --press-id pin --expect-text Manual \
  --hover "d leave" --expect-text Manual --press-id pin --expect-absent Manual \
  --hover "pending enter" --press-id remove --advance-ms 500 --expect-absent Pending --expect-text "Historyhover+hover-hover+hover-!" \
  --focus-id c --hover "model enter" --press-id update --advance-ms 499 --expect-absent "Voice model" \
  --advance-ms 1 --expect-text "Voice model" --expect-style "c opacity 0.8" --press-id update --expect-text "Voice model 2" \
  --hover "model leave" --expect-absent "Voice model 2" \
  --hover "b enter" --expect-text Second --touch "start id:b 10 5" --expect-absent Second --touch end \
  --hover "a enter" --advance-ms 499 --expect-absent First --advance-ms 1 --expect-text First \
  --click-id a --expect-absent First --expect-text "Historyhover+hover-hover+hover-!hover+hover-!" \
  --hover "b enter" --advance-ms 200 --touch "start id:b 3 4" --touch end --advance-ms 500 --expect-absent Second \
  --hover "b enter" --advance-ms 500 --expect-text Second --click "50 85" --expect-absent Second \
  --hover "outer-tip enter" --hover "inner-tip enter" --advance-ms 500 --expect-text Outer --expect-text Inner \
  --touch "start id:inner-tip 5 5" --expect-absent Outer --expect-absent Inner --expect-text "Touch down" \
  --touch "move 2 3" --touch end --expect-text "Touch down up"
run_case tests/compat/Submenu.tsx --viewport 600x400 --press-id file --key s --key right --next-frame \
  --expect-style 'mail backgroundColor #ff0000ff' --expect-accessibility 'share {"role":"AXMenuItem","expanded":true}' \
  --key down --key right --expect-text Copy --key escape --expect-absent Copy --expect-text Mail \
  --key left --expect-absent Mail --expect-accessibility 'share {"expanded":false}' \
  --key enter --expect-text Mail --key enter --expect-absent Share \
  --expect-text 'start M+triggerPress S+triggerPress D+triggerPress D-cancel S-cancel S+triggerPress mail S-select M-select'
run_case tests/compat/Submenu.tsx --viewport 600x400 --press-id file --key s --key right \
  --key down --key right --expect-text Copy --key enter --expect-absent Share \
  --expect-text 'start M+triggerPress S+triggerPress D+triggerPress copy D-select S-select M-select'
run_case tests/compat/Submenu.tsx --viewport 600x400 --press-id file \
  --hover 'share enter' --advance-ms 110 --hover 'share leave' --advance-ms 50 --expect-absent Mail \
  --hover 'share enter' --advance-ms 120 --expect-text Mail --hover 'new enter' --advance-ms 299 --expect-text Mail \
  --hover 'mail enter' --advance-ms 300 --expect-text Mail --hover 'new enter' --advance-ms 300 --expect-absent Mail \
  --hover 'share enter' --advance-ms 120 --click '135 108' --expect-absent Share \
  --expect-text 'start M+triggerPress S+hover S-hover S+hover mail S-select M-select'
run_case tests/compat/Submenu.tsx --viewport 600x400 --press-id file --hover 'share enter' --advance-ms 120 \
  --key down --expect-absent Mail --key space --expect-absent Edit --press-id allow --key right --expect-text Edit \
  --key escape --expect-absent Edit --key escape --expect-absent Share \
  --expect-text 'start M+triggerPress S+hover S-focus T+triggerPress T+triggerPress T-cancel M-cancel'
run_case tests/compat/Submenu.tsx --viewport 600x400 --press-id file --press-id share --press-id more \
  --expect-text Copy --click '570 360' --expect-absent Share \
  --expect-text 'start M+triggerPress S+triggerPress D+triggerPress D-pressOutside S-pressOutside M-pressOutside'

run_case tests/compat/MenuScroll.tsx --viewport 400x140 --press-id open \
  --expect-frame 'parent:parent:branch 5 35 120 100' --expect-frame 'parent:branch 5 5 110 90' \
  --expect-frame 'mainC 0 54 110 20' --key pagedown --expect-style 'mainC backgroundColor #ff0000ff' \
  --expect-offset 'mainA 0' --key pagedown --expect-offset 'mainA 72' --expect-style 'mainG backgroundColor #ff0000ff' \
  --key pageup --expect-style 'mainD backgroundColor #ff0000ff' --key pageup --expect-offset 'mainA 0' \
  --key end --expect-offset 'branch 204' --key pagedown --expect-offset 'branch 204' \
  --key right --next-frame --expect-style 'childA backgroundColor #ff0000ff' \
  --key end --expect-offset 'childA 162' --expect-offset 'branch 204' --key left --expect-offset 'branch 204' \
  --key a --expect-offset 'branch 0' --resize 400x220 --expect-frame 'parent:branch 5 5 110 110' \
  --scroll-id 'ancestor:branch 20' --hover 'mainC enter' --expect-offset 'branch 20' --resize 400x140 \
  --advance-ms 1000 --key l --expect-offset 'branch 182' \
  --click-id mainL --expect-text 'Picked mainL'
run_case tests/compat/MenuTypeahead.tsx --press-id menu --key shift+f --key enter --expect-text 'ready File' \
  --key f --key enter --key f --key enter --expect-text 'ready File Folder Find' \
  --press-id change --key f --key enter --expect-text 'ready File Folder Find Folder' \
  --advance-ms 1000 --key n --key e --key w --key space --key f --key enter \
  --expect-text 'ready File Folder Find Folder split' --advance-ms 1000 --key z --key enter \
  --expect-absent 'File icon' --key f --press-id menu --key 2 --key enter \
  --expect-text 'ready File Folder Find Folder split label outer digit' \
  --press-id menu --key f --key i --key l --key e --advance-ms 1000 --key space \
  --expect-text 'ready File Folder Find Folder split label outer digit File'
run_case tests/compat/Menu.tsx --viewport 500x380 --press-id tools --expect-text "Check false" \
  --expect-frame "divider 0 43 180 1" --expect-style 'parent:parent:text:"Mark" backgroundColor #aaaaaaff' \
  --key down --key space --expect-text "Check true" --expect-style "check backgroundColor #ffaaccff" \
  --expect-style 'parent:parent:text:"Mark" backgroundColor #ffffffff' --key down --expect-style "red backgroundColor #ff0000ff" \
  --key end --key enter --expect-text "start triggerPress blue" --expect-text Locked \
  --key home --key up --expect-style "blue backgroundColor #ff0000ff" \
  --press-id reorder --key down --expect-style "red backgroundColor #ff0000ff" \
  --key enter --expect-absent Locked --expect-text "start triggerPress blue red select" \
  --press-id unlock --press-id tools --key down --key down --key enter \
  --expect-text "start triggerPress blue red select triggerPress disabled select"
run_case tests/compat/PopupMotion.tsx --viewport 400x300 --click "20 15" --expect-text "open 0" \
  --expect-animated "panel opacity 0" --expect-layer "panel scaleX 0.95" --expect-animated "panel translateY -4" \
  --advance-ms 150 --expect-layer "panel scaleX 1" --expect-layer "panel opacity 1" --expect-hit "panel 120 80" \
  --key escape --expect-text Body --advance-ms 50 --expect-hit "under 120 80" --click "120 80" \
  --click "20 15" --advance-ms 150 --expect-layer "panel opacity 1" --expect-text "open 1" \
  --key escape --advance-ms 149 --expect-text Body --advance-ms 1 --expect-absent Body --expect-text "openclose 1" \
  --reduce-motion on --press-id trigger --expect-text Body --key escape --expect-absent Body --expect-text "opencloseopenclose 1"
run_case tests/compat/Popover.tsx --viewport 390x500 \
  --expect-absent Body --click "30 75" --expect-text "true triggerPress" \
  --expect-text "events open" --expect-text "bottom 280 96 330 374" \
  --expect-frame "popup 280 96 80 50" --expect-frame "after 20 90 350 25" \
  --expect-hit "popup 300 140" --expect-style "popup backgroundColor #123456ff" \
  --click "300 103" --expect-text "events open inside" --key escape --expect-text Body \
  --click "30 230" --expect-text "events open inside cancel cancel outside" --expect-text Body \
  --press-id allow --click "30 230" --expect-text "false pressOutside" --expect-absent Body \
  --expect-text "events open inside cancel cancel outside cancel close outside" \
  --press PopTrigger --scroll-id "scroll 25" --expect-frame "popup 280 71 80 50" \
  --resize 500x400 --expect-frame "popup 390 71 80 50" --press-id external \
  --expect-frame "popup 125 124 80 50" --press-id right --expect-text "right 211 170 259 340" \
  --key escape --expect-text "false cancel" --expect-absent Body \
  --press-id trigger --press-id trigger --expect-text "false triggerPress" --expect-absent Body \
  --press-id dialog --click "165 130" --expect-text Menu --expect-frame "nested 150 160 100 70" \
  --expect-hit "nested 230 220" --key escape --expect-absent Menu --expect-text Nested \
  --key escape --expect-absent Nested
run_case tests/compat/Popover.tsx --press-id allow --press-id trigger --expect-text Body \
  --touch "start text:Elsewhere 4 4" --expect-absent Body --touch end \
  --expect-text "events open cancel close"
run_case tests/compat/TabRouting.tsx --key tab --expect-text 'Tab:!' \
  --key tab --key enter --expect-text 'Tab:!aA' \
  --key shift+tab --key space --expect-text 'Tab:!aA<-bB'
run_case tests/compat/ModalFocus.tsx --expect-tab "none initial first" \
  --expect-tab "first next last" --expect-tab "last previous first" --expect-tab "last next enable" \
  --expect-tab "first previous more" --expect-tab "more next first" \
  --press-id enable --expect-tab "first next optional" --expect-tab "last previous optional" \
  --press-id more --advance-ms 300 --expect-tab "none initial none" --expect-tab "none next inner" \
  --expect-tab "inner previous inner" --expect-tab "inner next inner" \
  --key escape --advance-ms 200 --expect-tab "none next first"
run_case tests/compat/KeyboardLayout.tsx --viewport 300x400 --advance-ms 400 \
  --device-event '{"safe_area":{"top":20,"bottom":10}}' --expect-frame 'sheet 0 20 300 380' \
  --device-event '{"keyboard":{"height":80,"duration":200}}' \
  --expect-frame 'sheet 0 20 300 310' --expect-frame 'body 0 0 300 80' --expect-layer 'body height 160' \
  --advance-ms 100 --expect-layer 'body height 120' --expect-layer 'derived height 80' --expect-layer 'sheet height 345' \
  --advance-ms 100 --expect-layer 'body height 80' --expect-layer 'inside height 120' \
  --device-event '{"keyboard":{"height":40,"duration":200}}' --advance-ms 50 --expect-layer 'body height 100' \
  --advance-ms 50 --expect-layer 'body height 120' --expect-frame 'sheet 0 20 300 350' \
  --reduce-motion on --press-id top --expect-frame 'sheet 0 0 300 380' --expect-layer 'inside height 80' \
  --press-id side --expect-frame 'sheet 0 0 140 370' --expect-layer 'inside height 120' \
  --device-event '{"keyboard":{"height":0,"duration":200}}' --expect-layer 'body height 160' --expect-frame 'sheet 0 0 140 400'
run_case tests/compat/Detents.tsx --viewport 400x600 --advance-ms 400 \
  --expect-frame 'panel 0 0 400 600' --expect-animated 'panel transform.1 300' \
  --expect-animated 'parent:parent:text:"Footer" transform.0 -300' \
  --expect-prop 'label:Resize role adjustable' --expect-frame 'pill 0 0 16 4' \
  --view-event $'label:Resize\tonAccessibilityAction\t{"actionName":"increment"}' \
  --expect-text "Requests 1" --advance-ms 400 --expect-animated 'panel translateY 300' \
  --press-id allow --press-id label:Resize --advance-ms 400 --expect-animated 'panel translateY 0' \
  --press-id label:Resize --advance-ms 400 --expect-animated 'panel translateY 520' \
  --view-event $'label:Resize\tonAccessibilityAction\t{"actionName":"increment"}' \
  --resize 440x800 --advance-ms 400 --expect-animated 'panel translateY 400' \
  --touch "tick start id:panel 30 430" --touch "tick move 30 330" --touch "tick end 30 310" \
  --advance-ms 400 --expect-animated 'panel translateY 0' --expect-text 'Requests 5'
run_case tests/compat/Sheet.tsx --viewport 600x400 \
  --advance-ms 280 --press-id guard --expect-text Guarded --key escape --advance-ms 200 --expect-absent Guarded \
  --expect-absent Footer --press-id open --expect-dialog '{"role":"dialog","label":"Settings"}' \
  --expect-frame "panel 360 0 240 400" --expect-animated "panel translateX 240" \
  --advance-ms 280 --expect-layer "panel x 0" --expect-text "entered none 0" \
  --expect-layer "shade opacity 0.75" --expect-style "panel backgroundColor #abcdefff" \
  --expect-hit "shade 20 30" --expect-frame "foot 0 0 240 30" --expect-hit "foot 580 397" \
  --key escape --expect-text "entered none 1" --press-id shade --expect-text "entered backdropPress 2" \
  --press-id count --press-id hide --advance-ms 80 --expect-text "Count 1" \
  --press-id open --advance-ms 300 --expect-text "Count 1" --expect-layer "panel x 0" \
  --press-id allow --press-id shade --advance-ms 199 --expect-text Footer \
  --advance-ms 1 --expect-absent Footer --expect-text "closed backdropPress 3" \
  --press-id top --press-id open --expect-animated "panel translateY -150" \
  --advance-ms 300 --expect-frame "panel 0 0 600 150" --expect-text "Count 0" \
  --key escape --advance-ms 200 --expect-text "closed cancel 4" --reduce-motion on \
  --press-id left --press-id open --expect-frame "panel 0 0 240 400" \
  --resize 700x500 --expect-frame "panel 0 0 240 500" --press-id bottom --expect-frame "panel 0 350 700 150" \
  --touch "start 200 360" --touch "move 200 435" --expect-layer "shade opacity 0.375" --touch "cancel" --expect-text Footer \
  --touch "start 200 360" --touch "move 200 442" --touch "end" --expect-absent Footer --expect-text "closed swipe 5"
run_case tests/compat/NestedDialog.tsx --expect-hit "second 10 10" \
  --key escape --expect-absent Two --expect-hit "first 10 10" --expect-text One \
  --key escape --expect-absent One --key escape --expect-text "Page 1"
run_case tests/compat/Dialog.tsx --viewport 600x400 \
  --expect-absent "Rename draft" --expect-hit "page 15 15" --press-id page --expect-text "Ready open" \
  --expect-dialog '{"role":"dialog","label":"Rename","description":"Locked"}' \
  --expect-label "popup Rename" --expect-frame "popup 90 150 420 100" --expect-frame "shade 0 0 600 400" \
  --expect-hit "shade 15 15" --expect-hit "popup 100 244" \
  --key escape --press-id shade --expect-text "Ready open attempt attempt" \
  --press-id unlock --expect-dialog '{"role":"dialog","description":""}' \
  --press-id next --expect-dialog '{"role":"alertdialog"}' --advance-ms 300 --expect-hit "shade2 15 15" --expect-text "Confirm?" \
  --key escape --expect-absent "Confirm?" --expect-dialog '{"role":"dialog","label":"Rename"}' --expect-hit "shade 15 15" --key escape \
  --expect-absent "Rename draft" --expect-dialog '{"role":"none"}' --expect-hit "page 15 15" --expect-text "Ready open attempt attempt attempt cancel close" \
  --press-id page --expect-absent "Rename draft" --press-id hide --press-id page --expect-text "Rename draft" \
  --press-id shade --expect-absent "Rename draft" --expect-text "Ready open attempt attempt attempt cancel close open attempt backdropPress close"
run_case tests/compat/Colors.tsx \
  --expect-style "shade backgroundColor #2c2a2647" --expect-style "tint backgroundColor #00ffff40" \
  --expect-style "short backgroundColor #aabbccff" --expect-style "rgb backgroundColor #ff000080" \
  --press-id shade --expect-style "shade backgroundColor #ff000088"
run_case tests/compat/Margins.tsx --viewport 800x600 \
  --expect-frame "sakura 200 60 400 80" --expect-frame "mymd 190 50 420 100" \
  --expect-frame "side 16 0 80 40" --expect-frame "end 640 40 80 40" \
  --expect-frame "reset 360 80 80 40" --expect-frame "last 360 160 80 40" \
  --press-id sakura --expect-frame "sakura 0 60 400 80" --expect-frame "reset 0 80 80 40"
run_case tests/compat/SizeLimits.tsx --viewport 800x400 \
  --expect-frame "min 0 0 160 40" --expect-frame "max 0 40 200 60" \
  --expect-frame "percent 0 100 624 32" --expect-frame "named 0 132 448 32" \
  --expect-frame "toggle 0 164 640 32" --press-id toggle --expect-frame "toggle 0 164 800 10" \
  --expect-frame "restore 0 174 96 32"
run_case tests/compat/PlotFlows.tsx --expect-id flow --expect-absent Source --press-id next --expect-text Source=1 --expect-text Middle=2 \
  --advance-ms 110 --expect-drawing 'flow strokeStyle #ff00ffff' --press-id next --expect-text Middle=4 \
  --advance-ms 50 \
  --expect-animated 'below:below:below:parent:parent:text:"Source" slot.0 31.25' \
  --advance-ms 70 --expect-drawing 'flow rect 0 37.5 8 25' --press-id next --expect-absent Source --press-id next --expect-text Middle=0
run_case tests/compat/PlotTree.tsx --expect-id tiles --expect-drawing 'tiles rect 0 12 100 68' \
  --expect-no-drawing 'tiles rect 200 12 100 68' --expect-absent Cycle --expect-absent Lost --expect-absent Zero \
  --expect-frame 'parent:parent:text:"One" 0 12 100 68' --expect-style 'text:"One" color #ffffffff' \
  --view-event $'root\tonMouseMove\t{"position":{"x":40,"y":6}}' --expect-text 'Hover 2' \
  --expect-animated 'parent:parent:text:"One" opacity 1' --expect-animated 'parent:parent:text:"Orphan" opacity 0.2' \
  --view-event $'root\tonMouseLeave\t{}' --press-id swap --expect-frame 'parent:parent:text:"One" 200 12 100 68' \
  --advance-ms 50 --expect-animated 'parent:parent:text:"One" translateX -100' \
  --advance-ms 60 --expect-drawing 'below:parent:parent:text:"Orphan" rect 200 12 100 68'
run_case tests/compat/PlotAppear.tsx --expect-drawing 'series clip' --expect-animated 'series slot.0 0' \
  --advance-ms 50 --expect-animated 'series slot.0 50' --press-id toggle --press-id toggle \
  --expect-animated 'series slot.0 0' --sample-animated 'series slot.0 100' --press-id toggle --press-id toggle \
  --expect-no-drawing 'series clip' --press-id forget --expect-animated 'series slot.0 0' \
  --reduce-motion on --expect-no-drawing 'series clip'
run_case tests/compat/PlotAxes.tsx --expect-drawing 'prices moveTo 50 86' --expect-drawing 'prices lineTo 150 18.5' \
  --expect-drawing 'grid moveTo 0 27.5' --expect-text 'price 10' --expect-text 'price 30' \
  --expect-text '−1,500' --expect-absent '−2,000' --expect-frame 'parent:parent:parent:text:"1,500" 0 -5 0 200' \
  --press-id align --expect-absent 'price 30' --expect-absent Bblue --expect-drawing 'squares fillStyle #636363ff' \
  --expect-style 'text:"Ablue" color #ffffffff' --expect-style 'text:"Ared" color #000000ff' \
  --focus-id map --key home --expect-text 'Selected 1' --key right --expect-text 'Selected 0' \
  --key down --expect-text 'Selected 0' --key left --key down --expect-text 'Selected 2' \
  --expect-animated 'parent:text:"Bred" opacity 0.2' --key escape --expect-text 'Selected null'
run_case tests/compat/PlotHost.tsx --viewport 480x520 --expect-text '200/200/200 - -1' --press Resize \
  --expect-text '240/240/240 - -1' --mouse 'move id:chart 120 60' --expect-text '240/240/240 120/60 0' \
  --mouse 'exit 350 150' --expect-text '240/240/240 out -1'
run_case tests/compat/PlotHover.tsx --expect-prop 'graph role image' --focus-id graph \
  --key home --key left --key right --key end --key escape --expect-text '0103-' \
  --view-event $'graph\tonMouseMove\t{"position":{"x":125,"y":15}}' --expect-text 'Index 0' \
  --view-event $'graph\tonMouseMove\t{"position":{"x":140,"y":80}}' --expect-text 'Index 1' \
  --expect-frame 'parent:parent:tip -46 -22 40 16' \
  --view-event $'graph\tonMouseMove\t{"position":{"x":10,"y":5},"pressedButton":"left"}' \
  --expect-text '0103-01' --blur-id graph --expect-text 'Index 1' --hover 'graph leave' --expect-text 'Index null' \
  --focus-id pie --key end --expect-text 'Index 2' \
  --view-event $'pie\tonMouseMove\t{"position":{"x":50,"y":50}}' --expect-text 'Index null' \
  --view-event $'pie\tonMouseMove\t{"position":{"x":55,"y":20}}' --expect-text 'Index 0' \
  --hover 'pie leave' --expect-text 'Index null' --expect-drawing 'rule lineTo 50 0' \
  --view-event $'overlap\tonMouseMove\t{"position":{"x":55,"y":0}}' --expect-text 'Index 1' \
  --expect-animated 'dots slot.0 0.3' --expect-animated 'rule slot.1 1' \
  --view-event $'overlap\tonMouseMove\t{"position":{"x":70,"y":0}}' --expect-text 'Index 0' \
  --expect-animated 'dots slot.0 1' --expect-animated 'rule slot.1 0.4' \
  --expect-drawing 'spokes moveTo 50 45' --expect-drawing 'smooth bezierCurveTo ...' \
  --view-event $'radar\tonMouseMove\t{"position":{"x":90,"y":50}}' --expect-text 'Index 1' \
  --press-id toggle --expect-drawing 'extra-line stroke' --view-event $'radar\tonMouseMove\t{"position":{"x":90,"y":50}}' --expect-text 'Index 0' \
  --press-id toggle --expect-no-id extra --expect-no-id extra-line --view-event $'radar\tonMouseMove\t{"position":{"x":90,"y":50}}' --expect-text 'Index 1'
run_case tests/compat/PlotSeries.tsx --expect-frame 'parent:text:"High" 50 20 0 0' --expect-frame 'text:"High" -15 0 30 10' \
  --expect-frame 'parent:text:"Stack 8" 60 20 0 0' --expect-absent zero --expect-frame 'parent:text:"two" 10 50 0 0' \
  --expect-drawing 'below:parent:text:"one" moveTo 80 50' --expect-drawing 'below:parent:text:"one" lineTo 90 50' \
  --expect-drawing 'price moveTo 0 80' --expect-drawing 'price lineTo 50 80' \
  --expect-drawing 'price strokeStyle #ff0000ff' --expect-drawing 'band lineTo 100 90' \
  --expect-drawing 'band fillStyle #123456ff' --expect-drawing 'stack rect 80 80 40 10' --expect-drawing 'across rect 0 0 25 20' \
  --press-id resize --expect-frame 'parent:text:"High" 100 20 0 0' --expect-drawing 'price lineTo 100 20' --press-id count --expect-text 'Reads 3' \
  --press-id grow --expect-drawing 'price lineTo 200 30' --press-id count --expect-text 'Reads 7'
run_case tests/compat/CanvasImage.tsx --viewport 120x100 --expect-text drawn --screenshot "$tmp/stripe.png" --press-id export --await-text '2000 image passed'
run_case tests/compat/CanvasEllipse.tsx --expect-text 'ellipse passed' --expect-drawing 'chart ellipse 120 40 30 18 0 0 3.142 true' --expect-drawing 'chart fillStyle createConicGradient(0, 40, 40)...'
run_case tests/compat/CanvasPath.tsx --press-id query --expect-text 'Checks 12' \
  --expect-drawing 'panel fill path(moveTo 0 0, lineTo 100 0, lineTo 100 100, closePath)' \
  --expect-drawing 'panel setLineDash 4 2 1' --expect-drawing 'panel roundRect 100 70 40 40 4 8 6 8' --screenshot "$tmp/path.png"
run_case tests/compat/Canvas.tsx --expect-animated 'canvas slot.0 10' --advance-ms 100 \
  --expect-animated 'canvas slot.0 40' --settled-animated 'canvas slot.0 70' --expect-text 'Draw 1 width 140' \
  --press-id slow --sample-animated 'canvas slot.0 50' --settled-animated 'canvas slot.0 30'
run_case tests/compat/Canvas.tsx --viewport 180x160 --expect-text "Draw 1 width 140" \
  --expect-drawing 'canvas fillRect animated 4 20 20' --expect-no-drawing 'canvas fillRect 10 4...' \
  --expect-drawing 'canvas fillStyle createRadialGradient(0, 0, 0, 0, 0, 22) addColorStop(0, #ffffffff) addColorStop(1, #0000ffff)' \
  --expect-drawing 'canvas arc 0 0 22 0 6.283' --expect-drawing 'canvas strokeStyle #000000ff' \
  --advance-ms 100 --expect-text "Draw 1 width 140" --press-id paint --expect-text "Draw 2 width 140" \
  --press-id resize --expect-text "Draw 3 width 160" --screenshot "$tmp/canvas.png"
run_case tests/compat/Reveal.tsx --press-id toggle --expect-layer 'box height 20' \
  --advance-ms 1200 --expect-layer 'box height 50' --press-id toggle --expect-layer 'box height 50' \
  --advance-ms 700 --expect-frame 'content 0 0 560 30' --expect-absent Content --press-id toggle \
  --advance-ms 1200 --expect-text Content --press-id toggle --advance-ms 1200 --expect-no-id content \
  --reduce-motion on --press-id toggle --expect-layer 'box height 50' --press-id toggle --expect-no-id content
run_case tests/compat/LayoutScope.tsx --press-id move --expect-frame 'content 0 0 120 20' \
  --expect-layer 'rest width 200' --expect-layer 'content width 200' --expect-layer 'independent width 90' \
  --advance-ms 50 --expect-layer 'content width 160' --press-id move --expect-layer 'independent width 20' \
  --advance-ms 50 --expect-layer 'rest width 180' --advance-ms 50 --expect-layer 'content width 200'
run_case tests/compat/LayoutAnimation.tsx \
  --press-id grow --expect-text "Layout 140 ends 0" --expect-frame "box 0 0 140 40" --expect-layer "box width 40" \
  --advance-ms 100 --expect-layer "box width 90" --press-id shrink --expect-layer "box width 90" \
  --advance-ms 50 --expect-layer "box width 65" --advance-ms 50 --expect-layer "box width 40" \
  --press-id toggle --expect-layer "new opacity 0" --advance-ms 100 --expect-layer "new opacity 0.5" \
  --advance-ms 100 --expect-text "Layout 40 ends 2" --expect-layer "new opacity 1" \
  --press-id toggle --expect-absent New --expect-layer "box exits 1" --advance-ms 200 --expect-layer "box exits 0" \
  --reduce-motion on --press-id grow --expect-layer "box width 140" --expect-text "Layout 140 ends 4"
run_case tests/compat/Modality.tsx --expect-text "Last none" --hover "button enter" --expect-text "Last none" \
  --click-id button --expect-text "Handler pointer" --focus-id button --expect-layer "button opacity 0.75" \
  --key mod+k --expect-text "Last pointer" --expect-layer "button opacity 0.75" \
  --key space --expect-text "Last keyboard" --expect-text "Handler keyboard" --expect-layer "button opacity 1" \
  --press-id pointer --expect-text "Last pointer" --expect-layer "button opacity 1" \
  --focus-id entry --expect-layer "entry opacity 1" --type-id "entry x" --expect-text "Last keyboard" \
  --press-id pointer --focus-id button --expect-layer "button opacity 0.75" --key shift+a --expect-layer "button opacity 1"
run_case tests/compat/Perf.tsx --fps --expect-text Stopped --press-id on --expect-text Stopped --expect-text "No sample" \
  --monitor attach --press-id pill --monitor off --press-id on --monitor collapsed --expect-text Measuring \
  --expect-text "No sample" --monitor click --monitor expanded --press-id hide --monitor hidden --monitor sample \
  --expect-text "FPS 60 hz 60 dropped 1 memory true" --press-id off --monitor off --expect-text Stopped --expect-text "No sample" \
  --press-id on --monitor hidden --expect-text Measuring --expect-text "No sample" --press-id expand --monitor expanded \
  --monitor click --monitor collapsed --press-id off --monitor off
run_case tests/compat/Transforms.tsx --expect-style "fixed transform translateX(5) scale(2)" \
  --expect-style "fixed transformOrigin 0% 0% 0" --expect-style "fixed backfaceVisibility hidden" \
  --expect-layer "fixed x 5" --expect-layer "fixed scaleY 2" --expect-style "mixed transformOrigin 0 0% 0" \
  --expect-layer "mixed x 26" --expect-layer "mixed y 9" --press-id move --expect-layer "mixed x 40" \
  --expect-style "tilt transform translateX(50) translateY(50) perspective(400) translateX(-50) translateY(-50) rotateY(45deg)" \
  --expect-style "groups transform translateX(8) rotate(12deg) scale(2)" --expect-style "reset transform rotateX(45deg)" \
  --press-id resize --expect-layer "mixed x 80" --expect-layer "mixed y 9" --expect-style "tilt transform rotateY(45deg)"
run_case tests/compat/Keyframes.tsx --reduce-motion off --expect-frame-rate 24 \
  --expect-layer "bounce y -10" --advance-ms 250 --expect-layer "spin scaleX 0" \
  --expect-layer "ping opacity 1" --press-id resize --advance-ms 250 --expect-layer "spin scaleX -1" \
  --expect-layer "pulse opacity 0.4" --expect-layer "bounce y 0" --advance-ms 500 \
  --expect-layer "ping scaleX 2" --expect-layer "ping opacity 0" --expect-layer "pulse opacity 0.8" \
  --expect-layer "spin scaleX 1" --expect-frame-rate 24 --advance-ms 250 --expect-frame-rate 0 \
  --expect-layer "ping scaleX 1" --expect-layer "ping opacity 1" --press-id toggle --expect-frame-rate 30 \
  --expect-layer "loop y -10" --reduce-motion on --expect-layer "loop y 0" --expect-frame-rate 0 \
  --reduce-motion off --expect-layer "loop y -10" --expect-frame-rate 30 --press-id toggle --expect-frame-rate 24
run_case tests/compat/Motion.tsx --expect-frame-rate 30 --expect-layer "card opacity 0" --advance-ms 50 --expect-layer "card y 24" \
  --advance-ms 100 --expect-layer "card opacity 0.5" --expect-layer "card y 12" --advance-ms 100 --expect-layer "card opacity 1" \
  --press-id turn --expect-frame-rate 0 --advance-ms 50 --expect-animated "card rotate 90" --expect-layer "card scaleX 0" \
  --reduce-motion on --press-id hide --expect-text Finished --expect-layer "card opacity 0" --expect-animated "card translateY 24" \
  --press-id reset --expect-layer "card opacity 1" --expect-layer "card y 0" --expect-layer "card scaleX 1"
run_case tests/compat/AnimatedStyle.tsx \
  --expect-layer "moving opacity 0" --expect-layer "moving x 3" --press-id go --advance-ms 100 \
  --expect-animated "moving transform.0 53" --expect-layer "moving opacity 0.5" --expect-layer "moving x 53" \
  --expect-layer "moving y -5" --expect-layer "scaled scaleX 1.5" --expect-frame "moving 0 0 80 20" \
  --advance-ms 100 --expect-layer "moving opacity 1" --expect-layer "scaled scaleY 3" --press-id switch \
  --expect-layer "moving x 0" --expect-layer "moving opacity 0.8" --press-id switch --expect-layer "moving x 103"
run_case tests/compat/Parallel.tsx \
  --press-id apart --advance-ms 50 --press-id switch --expect-text pending \
  --advance-ms 100 --expect-animated "dot translateX 75" --expect-animated "dot translateY 30" \
  --advance-ms 50 --expect-text "finished false" --advance-ms 200 --expect-animated "dot translateY 40" \
  --expect-animated "dot translateX 125" --press-id together --advance-ms 50 --press-id switch \
  --expect-text "finished false" --advance-ms 200 --expect-animated "dot translateY 10" \
  --press-id apart --advance-ms 50 --press-id switch --press-id stop --expect-text "finished false"
run_case tests/compat/Animated.tsx \
  --advance-ms 75 --press-id read --expect-text "20.00/0.00" \
  --press-id stop --expect-text "Stopped 20" --expect-text "callback false then false" \
  --press-id reset --press-id read --expect-text "10.00/0.00" \
  --press-id offset --press-id read --expect-text "16.00/0.00" --press-id loop \
  --advance-ms 250 --press-id read --expect-text "20.00/70.00" \
  --advance-ms 150 --press-id read --expect-text "10.00/0.00" --expect-text "done true"
run_case tests/compat/Easing.tsx --expect-text "Easing passed"
run_case tests/compat/Boundary.tsx \
  --expect-text "first binding failed" --expect-text "initial fallback" --expect-text "inner attempt 1" --press-id binding --expect-text "outer caught Error: binding" \
  --expect-absent "inner attempt 1" --expect-text "cleaned 1" --press-id retry --expect-text "inner attempt 2" \
  --press-id press --expect-text "outer caught Error: listener" --press-id retry-body --expect-text "outer caught body" \
  --expect-text "cleaned 3" --press-id retry --expect-text "inner attempt 4" --press-id effect --expect-text "outer caught 0" \
  --press-id retry --press-id escalate --press-id press --expect-text "outer caught Error: inner fallback" --expect-text "cleaned 5"
run_case tests/compat/FieldMeasure.tsx --test-approx-text --viewport 640x400 \
  --expect-frame 'plain 0 0 154 17' --expect-frame 'large 154 0 220 24' --expect-frame 'fixed 374 0 40 17' \
  --fill-id 'plain 1234567890123456789012345678901234567890' --expect-frame 'plain 0 0 154 17' --expect-frame 'large 154 0 220 24'
run_case tests/compat/InputScrollbar.tsx --viewport 320x320 --expect-frame 'label:Notes 288 0 12 100' \
  --expect-style 'label:Notes pointerEvents auto' --editor 'notes {"scroller":false}' \
  --touch 'start 294 85' --touch end --editor 'notes {"scrollEdge":"bottom"}' \
  --press-id reset --expect-no-id label:Notes --editor 'notes {"scroller":true}' \
  --press-id install --touch 'start 294 10' --touch end --editor 'notes {"scrollEdge":"top"}' \
  --press-id shrink --expect-style 'label:Notes pointerEvents none'
run_case tests/compat/InputOptions.tsx --editor 'pass {"secure":true}' --expect-prop "pass autoComplete password" \
  --editor 'email {"focusOptions":[0,4,true],"colors":[65280,16737792,8947848]}' --press-id toggle --editor 'pass {"secure":false}' \
  --editor 'pass {"expect":"a🦊b","focusOptions":[1,3,false]}' --press-id toggle --editor 'pass {"secure":true}'
run_case tests/compat/EditingEvents.tsx --editor 'notes {"insert":"a🦊"}' \
  --expect-text 'keys a🦊' --expect-text 'range 3-3' --expect-text 'caret true' \
  --editor 'notes {"return":true}' --expect-text 'keys a🦊Enter' --expect-text 'range 4-4'
run_case tests/compat/InputArea.tsx --editor 'notes {"multiline":true,"autoCorrect":false}' \
  --expect-text "single lines 1 sends 0" --editor 'notes {"insert":"A sentence that wraps in this box."}' \
  --expect-text "wrapped lines 1 sends 0" --press-id wide --expect-text "single lines 1 sends 0" \
  --editor 'notes {"return":true}' --expect-text "wrapped lines 2 sends 0" --press-id send \
  --editor 'notes {"return":true}' --expect-text "wrapped lines 2 sends 1" \
  --editor 'notes {"return":"shift"}' --editor 'notes {"return":"option"}' --expect-text "wrapped lines 4 sends 1" \
  --editor 'notes {"mark":"han"}' --editor 'notes {"insert":"漢"}' \
  --editor 'notes {"expect":"A sentence that wraps in this box.\n\n\n漢"}'
run_case tests/compat/InputPaste.tsx --editor 'paste {"paste":{"text":"桜","html":"<b>桜</b>","items":[{"type":"public.png","data":"AACA/w=="},{"type":"public.jpeg","data":"/9j/AQU="},{"file":"file:///tmp/A%20B.png","finder":true,"type":"public.png","data":"AQI="}]}}' \
  --expect-text 'Log PC' --expect-input 'paste 草稿桜' --expect-text '桜|<b>桜</b>|file:///tmp/A%20B.png|1|image.png|image/png|4|1|image.jpg|image/jpeg|5' \
  --press-id read --expect-text '0,0,128,255/0,128' --press-id report \
  --editor 'paste {"paste":{"text":"hold","items":[{"type":"public.png","data":"AQI="}]}}' \
  --expect-text 'Log PCP' --expect-input 'paste 草稿桜' --expect-text 'hold|||0||||1|image.png|image/png|2'
run_case tests/compat/InputComposition.tsx --editor 'ime {"mark":"t"}' --expect-text 'Trace +t' \
  --editor 'ime {"mark":"teng"}' --expect-text 'Trace +t+teng' \
  --press-id rewrite --editor 'ime {"marked":"teng"}' --editor 'ime {"insert":"腾"}' \
  --expect-text 'Trace +t+tengC桜腾-' --expect-input 'ime 桜腾' --editor 'ime {"return":true}' \
  --expect-text 'Trace +t+tengC桜腾-S' --editor 'ime {"mark":"な"}' --press-id commit \
  --expect-text 'Trace +t+tengC桜腾-S+なC桜腾な-' --press-id lock --editor 'ime {"insert":"x"}' \
  --editor 'ime {"expect":"桜腾な"}' --expect-input 'ime 桜腾な'
run_case tests/compat/InputComposition.tsx --focus-id ime --editor 'ime {"mark":"한글"}' \
  --editor 'ime {"return":true}' --expect-text 'Trace +한글C桜한글-' --expect-input 'ime 桜한글' \
  --editor 'ime {"return":true}' --expect-text 'Trace +한글C桜한글-S'
run_case tests/compat/InputConfirm.tsx \
  --editor 'line {"confirm":"cell","reject":true}' --focus-id line --editor 'line {"mark":"한글"}' \
  --editor 'line {"confirm":"cell"}' --editor 'line {"marked":""}' --expect-text 'Actions +-' \
  --editor 'line {"confirm":"cell","legacy":true}' --expect-text 'Actions +-[桜한글]' \
  --editor 'line {"confirm":"field"}' --editor 'line {"confirm":"editor"}' \
  --editor 'line {"return":true}' --expect-text 'Actions +-[桜한글][桜한글][桜한글]Enter[桜한글]' \
  --blur-id line --editor 'line {"confirm":"cell","reject":true}' \
  --focus-id blur --editor 'blur {"confirm":"cell"}' --editor 'blur {"confirm":"field","reject":true}' \
  --expect-text 'Actions +-[桜한글][桜한글][桜한글]Enter[桜한글]B[ok]B'
run_case tests/compat/InputConfirm.tsx \
  --focus-id quiet --editor 'quiet {"confirm":"cell","reject":true,"legacy":true}' \
  --focus-id notes --editor 'notes {"confirm":"editor","reject":true}' \
  --focus-id locked --editor 'locked {"confirm":"cell","reject":true}' \
  --focus-id send --editor 'send {"confirm":"editor"}' --expect-text 'Actions B[漢]' \
  --focus-id secret --editor 'secret {"confirm":"cell"}' --expect-text 'Actions B[漢]S'
# Each promise advertises a count. The isolated writers complete in
# reverse receiver order, including a failure and a surplus callback.
run_case tests/compat/FileContents.tsx \
  --file-drag 'target {"phase":"move","items":[{"promise":{"types":["public.png"],"writes":[["a.png","png"]]}},{"promise":{"types":["public.jpeg"],"writes":[null]}},{"promise":{"types":["public.plain-text"],"writes":[["b.txt","hello"],["extra.txt","skip"]]}}]}' \
  --expect-text '|image/png,image/jpeg,text/plain|' --file-drag 'target {"phase":"drop","defer":true}' \
  --expect-text 'Events EL' --file-drag 'target {"phase":"wait"}' --expect-text 'Events ELD' \
  --expect-text '|image/png,text/plain||100|40|a.png,b.txt' --press-id read --expect-text '3:112,110/5:104,101' \
  --file-drag 'target {"phase":"drop","items":[{"promise":{"types":["public.png"],"writes":[null]}}]}' \
  --expect-text 'Events ELD' \
  --file-drag 'target {"phase":"drop","items":[{"promise":{"types":["public.png"],"writes":[["later.png","late"]]}}],"defer":true}' \
  --press-id toggle --press-id toggle --file-drag 'toggle {"phase":"wait"}' --expect-text 'Events ELD'
run_case tests/compat/FileContents.tsx \
  --file-drag 'target {"phase":"move","items":[{"file":"file:///tmp/a.pdf"},{"type":"public.png","data":"AQID"},{"url":"https://ignored.test/","promise":{"types":["public.plain-text","public.plain-text"],"writes":[["x.txt","X"],["y.txt","Y"]]}},{"url":"https://example.org/page"}]}' \
  --expect-text 'file:///tmp/a.pdf|application/pdf,image/png,text/plain,text/plain|https://example.org/page' \
  --file-drag 'target {"phase":"drop"}' --expect-text 'Events ELD' \
  --expect-text 'file:///tmp/a.pdf|application/pdf,image/png,text/plain,text/plain|https://example.org/page|100|40|image-1.png,x.txt,y.txt' \
  --press-id read --expect-text '3:1,2/1:88/1:89' \
  --file-drag 'target {"phase":"move","items":[{"promise":{"types":["public.png"],"writes":[["cancel.png","never"]]}}]}' \
  --file-drag 'target {"phase":"leave"}' --file-drag 'target {"phase":"wait"}' --expect-text 'Events ELDEL'
run_case tests/compat/FileDrop.tsx --file-drag 'field {"phase":"move","items":[{"file":"file:///tmp/a%20b.PNG"},{"file":"file:///tmp/note","url":"https://ignored.example"},{"url":"https://example.org/page"},{"url":"javascript:ignored"}]}' \
  --expect-text 'Events B21' --file-drag 'field {"phase":"move"}' --expect-text 'Events B21' \
  --file-drag 'line {"phase":"move"}' --expect-text 'Events B21bA' --file-drag 'toggle {"phase":"move"}' \
  --expect-text 'Events B21bAa' --file-drag 'field {"phase":"drop"}' --expect-text 'Events B21bAaB21Db' \
  --expect-text 'file:///tmp/a%20b.PNG,file:///tmp/note|image/png,|https://example.org/page|0|40|20' \
  --press-id toggle --file-drag 'field {"phase":"move","items":[{"url":"mailto:skip@example.org"}]}' \
  --expect-text 'Events B21bAaB21Db' --file-drag 'field {"phase":"move","items":[{"url":"https://example.org"}]}' \
  --file-drag 'field {"phase":"leave"}' --expect-text 'Events B21bAaB21DbAa' --expect-input 'field unchanged'
run_case tests/compat/FileDrop.tsx \
  --file-drag 'field {"phase":"move","items":[{"url":"file:///tmp/a.png"},{"file":"file://remote.invalid/a.png"}]}' \
  --file-drag 'field {"phase":"move","items":[{"file":"file:///tmp/doc.md"}],"operation":"link"}' \
  --file-drag 'field {"phase":"move","operation":"generic"}' --expect-text 'Events B10' \
  --file-drag 'field {"phase":"drop","operation":"move","rejected":true}' \
  --file-drag 'field {"phase":"leave"}' --expect-text 'Events B10b' \
  --file-drag 'field {"phase":"move","items":[{"file":"file:///tmp/b.txt"}]}' \
  --press-id toggle --expect-text 'Events B10bB10b' \
  --file-drag 'field {"phase":"drop","items":[{"file":"file:///tmp/a.png"},{"url":"https://ExAmPle.org:443"}]}' \
  --expect-text 'Events B10bB10bADa' --expect-text 'file:///tmp/a.png|image/png|https://example.org/|0|40|20'
run_case tests/compat/FileContents.tsx \
  --file-drag 'target {"phase":"move","items":[{"url":"https://example.org/a"},{"file":"file:///tmp/a.pdf"},{"type":"public.png","data":"AQID","url":"https://ignored.test/"},{"images":{"public.png":"","public.jpeg":"/9j/AQ=="}},{"url":"https://example.org/b"}]}' \
  --expect-text 'Events E' --expect-text 'file:///tmp/a.pdf|application/pdf,image/png,image/png|https://example.org/a,https://example.org/b' \
  --file-drag 'target {"phase":"drop","defer":true}' --expect-text 'Events EL' \
  --file-drag 'target {"phase":"wait"}' --expect-text 'Events ELD' \
  --expect-text 'file:///tmp/a.pdf|application/pdf,image/png,image/jpeg|https://example.org/a,https://example.org/b|100|40|image-1.png,image-2.jpg' \
  --press-id read --expect-text '3:1,2/4:255,216' \
  --file-drag 'target {"phase":"drop","items":[{"type":"public.png","data":"AQID"}],"defer":true}' \
  --press-id toggle --press-id toggle --file-drag 'toggle {"phase":"wait"}' --expect-text 'Events ELD'
run_case tests/compat/Mouse.tsx --hover 'inner enter' --expect-text 'in|' \
  --hover 'inner leave' --expect-text 'in|out 0|'
run_case tests/compat/Mouse.tsx --viewport 360x280 \
  --mouse 'move id:inner 1 2 pending' --mouse 'move id:inner 2 4 pending' --expect-text 'outer in|in|' \
  --mouse 'move id:inner 4 8' --expect-text 'outer in|in|move 4,8 22,26 null 0|outer 12|' \
  --touch 'start id:inner 4 8' --mouse 'move id:inner 5 6 left pending' --mouse 'up id:inner 5 6 left' \
  --touch end --expect-text 'outer in|in|move 4,8 22,26 null 0|outer 12|start|move 5,6 23,24 left 0.5|outer 13|up|up left null|end|' \
  --mouse 'move id:inner 8 48' --mouse 'exit 10 160' \
  --expect-text 'outer in|in|move 4,8 22,26 null 0|outer 12|start|move 5,6 23,24 left 0.5|outer 13|up|up left null|end|out 48|outer 16|outer out|'
run_case tests/compat/Touch.tsx --expect-hit "child 40 30" \
  --touch "start 40 30 shift alt cmd" --expect-text "aS" --advance-ms 16 \
  --touch "move 220 140" --expect-text "aSm200,130@16" --touch "end 220 140" --expect-text "aSm200,130@16eE" \
  --touch "start 40 30" --touch "move 44 31" --touch "cancel 44 31" --expect-text "aSm200,130@16eEsSm24,21@0McC" \
  --press-id toggle --touch "start 40 30" --touch "move 42 31" --touch "end 42 31" --expect-text "aSm200,130@16eEsSm24,21@0McCsSMeE" \
  --touch "start 40 30" --press-id remove --expect-text "aSm200,130@16eEsSm24,21@0McCsSMeEsSC"
run_case tests/compat/Layout.tsx --expect-text "12,0,100,32 calls 2 measured 100 late 0" \
  --press-id opacity --press-id listen --expect-text "12,0,100,32 calls 2 measured 100 late 1" \
  --press-id resize --expect-text "12,0,132,32 calls 3 measured 132 late 1" \
  --press-id listen --resize 800x640 --press-id toggle --press-id toggle \
  --expect-text "12,0,132,32 calls 4 measured 132 late 1"
run_case tests/compat/Regions.tsx --expect-frame "a 24 0 16 16" --expect-frame "last 72 0 16 16" \
  --press-id host --expect-frame "cover 0 0 192 80" --expect-frame "b 24 0 16 16" \
  --expect-frame "c 48 0 16 16" --expect-frame "last 96 0 16 16" \
  --press-id host --expect-frame "a 24 0 16 16" --expect-frame "last 72 0 16 16"
run_case tests/compat/Pointer.tsx --expect-hit "stage 90 30" --expect-hit "badge 10 15" \
  --expect-hit "corner 190 10" --expect-hit "stage 160 30" --expect-hit "group 190 110" \
  --press-id stage --expect-hit "overlay 90 30" --press-id stage --expect-hit "stage 90 30"
run_case tests/compat/Position.tsx --expect-frame "particles 0 0 200 120" --expect-frame "flow 0 0 200 100" \
  --expect-frame "footer 0 100 200 20" --expect-frame "badge 176 12 16 16" --expect-frame "cover 50 4 146 112" \
  --expect-frame "subtitle 8 100 184 16" --press-id stage --expect-frame "particles 0 0 240 120" \
  --expect-frame "cover 60 4 176 112" --expect-frame "badge 216 12 16 16"
run_case tests/compat/GpuFallback.tsx --expect-text "No GPU 0" --press "No GPU 0" --expect-text "No GPU 1"
run_case tests/compat/BarKeys.tsx --expect-accessibility 'bar {"role":"AXToolbar"}' \
  --expect-accessibility 'mid {"role":"AXButton","value":false}' \
  --focus-id before --key right --expect-prop 'mid focusable true' --expect-text 'Calls 0 none' \
  --key down --key space --expect-text 'Calls 1 mid' --expect-accessibility 'mid {"value":true}' \
  --blur-id mid --expect-prop 'mid focusable true' --focus-id mid --press-id lock \
  --expect-prop 'after focusable true' --key enter --expect-text 'Calls 2 after' \
  --key right --key home --key enter --expect-text 'Calls 3 before' \
  --blur-id before --focus-id top --key down --key right --expect-prop 'end focusable true' \
  --key enter --expect-text 'Calls 4 end' --blur-id end --expect-prop 'top focusable true'
run_case tests/compat/Choices.tsx --expect-label "track 当前模式 a" --expect-label "b Option b" \
  --focus-id a --key down --expect-text "Selected a calls 0" \
  --key right --expect-label "track 当前模式 b" --expect-text "Selected b calls 0" --key right --expect-text "Selected a calls 0" \
  --key end --expect-frame "indicator:track 56 2 40 28" --key home --expect-text "Selected a calls 0" \
  --press-id reorder --key home --expect-text "Selected b calls 0" --key end --expect-text "Selected a calls 0" \
  --focus-id radio-a --key right --key space --expect-text "Selected a calls 0" \
  --key down --expect-text "Selected b calls 1" --key down --expect-text "Selected a calls 2" \
  --key up --expect-text "Selected b calls 3" --key enter --expect-text "Selected b calls 3"
run_case tests/compat/Choices.tsx --expect-frame 'indicator:track 4 2 40 28' --expect-frame 'a 4 0 40 28' \
  --press-id b --expect-text 'Selected b calls 0' --expect-frame 'indicator:track 56 2 40 28' \
  --expect-frame 'indicator:side 2 16 4 24' --press-id radio-b --expect-text 'Selected b calls 0' \
  --press-id radio-a --expect-text 'Selected a calls 1' --expect-frame 'indicator:side 2 0 4 16' \
  --reduce-motion on --press-id reorder --expect-frame 'indicator:track 56 2 40 28' \
  --press-id clear --expect-frame 'indicator:track 0 0 0 0'
if "$app" --headless --tsx tests/compat/Choices.tsx --press-id radio-blocked 2>/dev/null; then
  echo "Disabled radio accepted a press" >&2
  exit 1
fi
run_case tests/compat/EnvironmentSpacing.tsx --smoke-test \
  --expect-frame 'inline 16 20 176 10' --expect-frame 'utility 4 8 196 10' \
  --expect-frame 'bad 5 5 190 10' --expect-frame 'dynamic 2 68 30 10' \
  --press-id change --expect-frame 'dynamic 12 68 30 10' \
  --device-event '{"safe_area":{"left":8,"top":7,"bottom":2}}' \
  --expect-frame 'inline 24 27 168 10' --expect-frame 'utility 12 15 188 10' --expect-frame 'dynamic 20 82 30 10' \
  --device-event '{"keyboard":{"height":5}}' --expect-frame 'dynamic 20 87 30 10' \
  --device-event '{"keyboard":{}}' --device-event '{"safe_area":{}}' --expect-frame 'dynamic 12 68 30 10'
run_case tests/compat/Environment.tsx --expect-frame 'tile 0 0 16 16' --expect-text 'moving 1 quiet 1' \
  --reduce-motion on --expect-text 'still 2 quiet 1' --expect-frame 'tile 0 0 32 16' \
  --screen-reader on --reduce-motion on --expect-text 'still 2 reader 2' \
  --reduce-motion off --expect-frame 'tile 0 0 16 16' --expect-text 'moving 3 reader 2' \
  --screen-reader off --expect-text 'moving 3 quiet 3'
run_case tests/compat/SavePath/App.tsx --await-native 2500 --expect-text "save cancelled"
run_case tests/compat/SavePath/App.tsx --pick-file "$tmp/保存.md" --await-native 2500 --expect-text "save passed"
test ! -e "$tmp/保存.md"
run_case tests/compat/Picker/App.tsx --await-native 2500 --expect-text cancelled
run_case tests/compat/Picker/App.tsx --pick-file tests/compat/Picker/samples/資料.txt \
  --pick-file tests/compat/Picker/samples/image.tif --await-native 4000 --expect-text "picker passed"
run_case tests/compat/DesktopServices/App.tsx --expect-text waiting --await-native 2500 --expect-text "services passed"
run_case tests/compat/LoginItem/App.tsx --await-native 2500 --expect-text "login unavailable"
run_case tests/compat/DesktopServices/Denied/App.tsx --expect-text "permissions passed"
run_case tests/compat/Actions.tsx --expect-layer "drop opacity 1" --key ctrl+enter --expect-text idle --key mod+k --expect-text direct \
  --press-id drop --key mod+k --expect-text newest --press-id remove --key mod+k --expect-text "app::Search cmd+k 7" \
  --repeat-key mod+k --expect-text "Count 1" --key mod+1 --expect-text "app::Search cmd+1 none" \
  --key mod+k --expect-text "app::Search cmd+k 7" --key shift+mod+p --expect-text shift+cmd+p \
  --press-id change --key mod+k --expect-text shift+cmd+p --key f3 --expect-text "app::Search f3 none" --expect-text "Count 4"
run_case tests/compat/Keymap.tsx --key mod+b --key mod+x --expect-text idle \
  --key 1 --repeat-key 1 --expect-text 1 --key alt+down --repeat-key alt+down --expect-text 3 \
  --key cmd+shift+d --expect-text Mod+Shift+D --key mod+c --expect-text copy \
  --focus-id q --key 1 --key escape --expect-text 3 --expect-text copy \
  --key cmd+f --key mod+shift+d --expect-text find --key mod+c --expect-text override \
  --key return --expect-text next --key shift+enter --expect-text previous \
  --key esc --key enter --key mod+c --expect-text closed \
  --blur-id q --key esc --expect-text fallback
run_case tests/compat/Input.tsx --expect-input 'query start' --expect-input 'rename draft' \
  --focus-id query --expect-text searching --fill-id 'query a🌸bc' --expect-input 'query A🌸B' \
  --submit-id query --expect-text 'find A🌸B' --expect-text searching --blur-id query --expect-text idle \
  --focus-id rename --fill-id 'rename new note' --submit-id rename --expect-text 'rename new note' --expect-text lost \
  --fill-id 'legacy plain' --expect-text 'legacy plain' --fill-id 'query' --expect-input 'query'
run_case tests/compat/Blob.tsx --expect-text "blob passed"
run_case tests/compat/Buffer.tsx --expect-text "bytes passed"
run_case tests/compat/BufferAllocation.tsx --expect-text "Buffer allocation passed"
run_case tests/compat/Crypto.tsx --expect-text "crypto passed"
run_case tests/compat/PipeLifetime.tsx --expect-text "pipe lifetimes passed"
run_case tests/compat/ByteHandoff.tsx --expect-text "byte handoff passed"
run_case tests/compat/IteratorLifetime.tsx --expect-text "iterator lifetimes passed"
run_case tests/compat/ReadLifetime.tsx --expect-text "read lifetimes passed"
run_case tests/compat/StreamLifetime.tsx --expect-text "stream lifetimes passed"
run_case tests/compat/Streams.tsx --expect-text "streams passed"
run_case tests/compat/WebCryptoKeys.tsx --expect-text "HMAC keys passed"
run_case tests/compat/WebCrypto.tsx --expect-text "webcrypto passed"
run_case tests/compat/Hash.tsx --expect-text "hash passed"
run_case tests/compat/CryptoGlobal.tsx --expect-text "crypto global passed"
run_case tests/compat/RandomBytes.tsx --expect-text "random checks 3"
echo "== file permissions and off-thread I/O =="
data="$PWD/$tmp/files"
run_case tests/compat/Files/App.tsx --data-dir "$data" --expect-text loading --await-native 5000 --expect-text done
mkdir -p "$data/outside"
printf 'secret' >"$data/outside/secret"
ln -s ../outside "$data/notes/escape"
ln "$data/outside/secret" "$data/notes/hardlink"
touch "$data/notes/source"
ln -s source "$data/notes/alias"
ln -s ../outside/secret "$data/notes/external"
ln -s missing "$data/notes/dangling"
run_case tests/compat/Files/Desktop.tsx --data-dir "$data" --await-native 5000 --expect-text "desktop paths passed"
test -L "$data/notes/external"
test -L "$data/notes/dangling"
test "$(cat "$data/outside/secret")" = secret
"$app" --compile tests/compat/Files/Links.tsx -o "$tmp/links.nshbc"
for args in "--tsx tests/compat/Files/Links.tsx" "--bytecode $tmp/links.nshbc"; do
  ln -s ../outside/secret "$data/notes/file"
  "$app" --headless --data-dir "$data" $args --await-native 5000 --expect-text confined
  test "$(cat "$data/outside/secret")" = secret
  test -f "$data/notes/source"
  test ! -e "$data/outside/new"
  test ! -e "$data/outside/dir"
done
# Closing a VM with pending file reads must disconnect its worker before
# freeing the callbacks, even if some completion events are already queued.
mkdir -p "$tmp/close"
cp tests/compat/Files/nsh.json "$tmp/close/"
cat >"$tmp/close/App.js" <<'JS'
import fs from "fs/promises";
import { insert, createText } from "nsh";
for (let i = 0; i < 200; i++) fs.readFile("source");
insert(1, createText("closing"));
JS
"$app" --headless --data-dir "$data" --js "$tmp/close/App.js" --expect-text closing
if "$app" --headless --data-dir "$data" --js "$tmp/close/App.js" --await-native 0 2>"$tmp/files.err"; then exit 1; fi
grep -q NativeTaskTimeout "$tmp/files.err"
if grep -qiE 'leak|panic' "$tmp/files.err"; then cat "$tmp/files.err"; exit 1; fi
MINI_NSH_TEST_ENV=allowed MINI_NSH_HIDDEN=no run_case tests/compat/Directories/App.tsx --data-dir /test/data --home-dir /test/home \
  --expect-text '/test/home/Documents/さくら.md:macos'
run_case tests/compat/NoHome.tsx --home-dir /test/home --expect-text isolated
run_case tests/compat/Host/App.tsx --host-handlers '{"settings":{"reply":"received"},"files":true}' \
  --expect-text received --expect-id listen --expect-no-id missing \
  --expect-host-posts '[{"name":"ui.ready","data":{"done":true}}]' \
  --expect-host-calls '[{"name":"settings","data":{"source":"日記","ids":[1,null]}},{"name":"ui.unknown","data":null}]'
run_case tests/compat/Host/App.tsx --host-params '{"title":"launch"}' --expect-text checked \
  --expect-text launch --host-event 'title "changed"' --expect-text changed \
  --view-event $'listen\tonHost\t{"type":"event","event":"open","payload":{"name":"old"}}' \
  --host-event 'open {"name":"日記"}' --expect-text changed --press-id listen \
  --expect-text 'open 日記' --host-event 'title "ignored"' --expect-text 'open 日記'
run_case tests/compat/Storage.tsx --expect-text saved
"$app" --headless --tsx tests/compat/Storage.tsx --storage-dir "$tmp/store" --expect-text saved
"$app" --headless --bytecode "$tmp/app.nshbc" --storage-dir "$tmp/store" \
  --expect-text 'restored 夜' --press-id clear --expect-text 'cleared 0'
test "$(cat "$tmp/store/storage.json")" = '{}'
printf '{"bad":1}' > "$tmp/store/storage.json"
if "$app" --headless --bytecode "$tmp/app.nshbc" --storage-dir "$tmp/store" --expect-text saved 2>"$tmp/storage.err"; then
  echo "Invalid storage was accepted" >&2
  exit 1
fi
grep -q 'storage unavailable' "$tmp/storage.err"
test "$(cat "$tmp/store/storage.json")" = '{"bad":1}'
run_case tests/compat/Syntax.tsx --expect-text '(draft)' --expect-text ready --press Update \
  --expect-text updated --expect-text 'Count 2' --expect-absent ready
run_case tests/compat/Patterns/App.tsx --expect-text 'value 8' --press-id update --expect-text 'value 6'
run_case tests/compat/Assertions.tsx --expect-text READY --press-id assertions --expect-text ready
# A single PressEvent reaches the rest parameter. The fixture adds args.length + 1.
run_case tests/compat/Generics.tsx --expect-text ready5 --press-id generic --expect-text ready7
run_case tests/compat/Declarations.tsx --expect-text "Count 4!/5"
run_case tests/compat/RuntimeTypes.tsx --expect-text Increment --expect-text ready/Next/6/1/undefined --expect-text 1 \
  --press-id next --expect-text ready/Next/6/2/undefined --expect-text 2
run_case tests/compat/Templates.tsx --expect-text 'Static & shared' --expect-text Nested \
  --press-id inside --expect-text 'Changes 1' --press-id toggle --expect-absent 'Static & shared' \
  --expect-absent Nested --press-id toggle --press-id inside --expect-text 'Changes 2'
run_case tests/compat/Base.tsx --expect-frame 'bar 0 0 200 8' --expect-text Off --expect-text 'Save & close' \
  --expect-accessibility 'power {"role":"AXCheckBox","subrole":"AXSwitch","label":"Off","value":0,"focusable":true}' \
  --expect-accessibility 'frozen {"label":"Alerts","enabled":false,"focusable":false,"value":1,"expanded":false}' \
  --expect-frame 'parent:mark 0 0 8 8' --expect-frame 'hit 0 45 560 24' --expect-frame 'parent:dot 2 2 16 16' --press-id hit --expect-text 'Hits 1' \
  --press-id power --expect-text On --expect-frame 'hit 0 45 560 32' --expect-frame 'parent:dot 2 2 16 16' --expect-layer 'parent:dot x 16' --press-id locked \
  --expect-text 'Hits 100' --expect-accessibility 'power {"label":"On","value":1}' \
  --expect-accessibility 'frozen {"enabled":true,"value":1,"expanded":true}' --expect-frame 'parent:mark 0 0 16 16' \
  --focus-id power --key space --expect-text Off --key enter --expect-text On --press-id power --expect-text Off
if "$app" --headless --tsx tests/compat/Base.tsx --press-id locked 2>/dev/null; then
  echo "Disabled base button accepted a press" >&2
  exit 1
fi
run_case tests/compat/Utilities/App.tsx --viewport 300x280 \
  --expect-frame "a 8 8 80 40" --expect-style "a backgroundColor #804080ff" --expect-style "a borderRadius 9" \
  --expect-frame "b 8 64 180 36" --expect-style "b backgroundColor #fedcbaff" --expect-frame "c 8 116 8 8" --expect-style "type fontSize 20" \
  --expect-style "type fontFamily Georgia" --expect-style 'span:"Theme" fontFamily Georgia' --expect-style 'span:"Nested" fontFamily Menlo' \
  --expect-style "effects boxShadow inset 0 1 1 0 #0000000d, inset 0 0 0 2 #ffffffff, 0 0 0 1 #ffffffff, 0 0 0 3 #101010ff, 0 1 3 0 #ff000033, 0 1 2 -1 #ff000033" \
  --expect-style "override boxShadow 1 2 0 0 #000000ff" --press-id a --expect-frame "c 8 116 32 32" \
  --expect-style "c backgroundColor #136712ff" --expect-no-style "effects boxShadow" --expect-no-style "override boxShadow"
run_case tests/compat/Theme/App.tsx --expect-text 'dark #bbeeeedd 8' --press-id toggle \
  --expect-text 'light #330000ff 8' --press-id set --expect-text 'light #a0b1c2ff 13' \
  --expect-text '#bbeeeedd true' --press-id restore --expect-text 'light #330000ff 8'
mkdir "$tmp/inline"
cp tests/compat/Theme/App.tsx "$tmp/inline/App.tsx"
printf '{"theme":%s,"appearance":"dark"}\n' "$(cat tests/compat/Theme/colors.json)" > "$tmp/inline/nsh.json"
run_case "$tmp/inline/App.tsx" --expect-text 'dark #bbeeeedd 8' --press-id toggle \
  --expect-text 'light #330000ff 8' --press-id set --expect-text 'light #a0b1c2ff 13' \
  --expect-text '#bbeeeedd true' --press-id restore --expect-text 'light #330000ff 8'
run_case tests/compat/ControlValues.tsx --expect-text on --expect-text 'A0#1' --press swap --expect-text 'A1#1' --expect-text 'B0#2' --press toggle --expect-text off --expect-absent on --press toggle --expect-text on
run_case tests/compat/Each.tsx --expect-text 'Row 1 A 0' --press-id swap \
  --expect-text 'Row 2 Bee 0' --expect-text 'Row 1 Ay 1' --expect-text 'Slot 1 Bee 0' --expect-text 'Removed 0' \
  --expect-frame 'parent:text:"Row 2 Bee 0" 0 0 560 20' --expect-frame 'parent:text:"Row 1 Ay 1" 0 20 560 20' \
  --expect-text 'Key 6 0' --expect-text 'Key 5 1' --expect-text 'Key 4 2' --expect-text 'Key 2 3' \
  --expect-text 'Key 1 4' --expect-text 'Key 3 5' --press-id drop --expect-absent 'Row 2 Bee 0' \
  --expect-text 'Row 1 Ay 0' --expect-text 'Slot 1 Ay 0' --expect-text 'Removed 1'
run_case tests/compat/ReactiveReuse.tsx --expect-text 'value 1' --press-id cycle \
  --expect-text 'value 1001' --expect-text '257/256/259' \
  --press-id cycle --expect-text 'value 1002' --expect-text '513/512/517'
run_case tests/compat/EachReuse.tsx --press-id cycle --expect-text '259/256/262' \
  --expect-text 'row 258 at 1 instance 259' --press-id cycle --expect-text '515/512/521' \
  --expect-text 'row 0 at 0 instance 1' --expect-text 'row 514 at 1 instance 515' \
  --expect-text 'row 2 at 2 instance 3'
run_case tests/compat/Branch.tsx --expect-text 'Instance 1 A' --press-id replace --expect-text 'Instance 1 B' \
  --expect-text 'Removed 0' --press-id clear --expect-text Empty --expect-text 'Removed 1' \
  --press-id replace --expect-text 'Instance 2 B' --expect-absent Empty
run_case tests/compat/Slider.tsx --expect-frame 'end:seek 34 -4 12 12' --expect-label 'label:Seek Seek' \
  --slide 'seek track 0.3 move 0.5 move 0.51 release' --expect-text 'Seek 50 changes 2' --expect-text 'End 50 count 1' \
  --focus-id seek --key right --expect-text 'Seek 55 changes 3' --expect-text 'End 55 count 2' \
  --slide 'pair end 0.52 move 0.42 release' --expect-text 'End 40,50 count 3' --expect-frame 'fill:pair 80 0 20 4' \
  --slide 'pair key_start end' --expect-text 'End 50,50 count 4' --slide 'pair key_end right' --expect-text 'End 50,51 count 5' \
  --slide 'disabled track 0.25 release' --expect-text 'End 50,51 count 5' \
  --slide 'fixed track 0.4' --expect-frame 'fill:fixed 0 0 80 4' --slide 'fixed release' --expect-text 'End 40 count 6' \
  --expect-frame 'fill:fixed 0 0 60 4' --expect-frame 'fill:volume 0 64 4 32' \
  --slide 'volume track 0.6666666667 release' --expect-text 'End 100 count 7' --expect-frame 'fill:volume 0 32 4 64'
run_case tests/compat/Displays.tsx --expect-text offline --display 1440x900 --expect-text "corner 1216,716" \
  --resize 800x600 --display 1440x900 --expect-text "Changes 2" --display 1280x720 --expect-text "corner 1056,536" \
  --display none --expect-text offline --expect-text "Changes 4"
run_case tests/compat/Windows/Appearance.tsx --click-id open --expect-text "main dark" \
  --expect-desktop '{"appearance":"dark"}' --expect-desktop '{"window":"side","appearance":"dark"}' \
  --system-scheme light --expect-text "main dark" --expect-text "changes 1" \
  --click-id light --expect-text "main light" --expect-desktop '{"appearance":"light"}' \
  --expect-desktop '{"window":"side","appearance":"light"}' --system-scheme dark --expect-text "changes 2" \
  --click-id system --expect-text "main dark" --expect-text "panel dark" --expect-text "changes 3" \
  --expect-style 'tile backgroundColor #0a0a0aff' --expect-style 'variant backgroundColor #000000ff' \
  --hover 'variant enter' --expect-style 'variant backgroundColor #155dfcff' --hover 'variant leave' --system-scheme dark --expect-text "changes 3" \
  --system-scheme light --expect-text "panel light" --expect-text "changes 4" --expect-style 'tile backgroundColor #ffffffff' \
  --expect-style 'variant backgroundColor #ffffffff' \
  --expect-desktop '{"appearance":"system"}' --expect-desktop '{"window":"side","appearance":"system"}' \
  --system-locale 'ja_JP@calendar=japanese' --expect-text ja-JP \
  --expect-menu '{"standard":true,"path":["編集","コピー"],"role":"copy"}' \
  --system-locale zh_HK --expect-text zh-HK --expect-menu '{"standard":true,"path":["視窗","關閉"],"role":"close"}'

# A pending prompt or menu in another panel must not satisfy a main-window assertion.
if "$app" --headless --tsx tests/compat/Windows/Alerts.tsx --click-id open --click-id side-ask \
    --await-alert '50 side1' 2>"$tmp/wrong-window.err"; then exit 1; fi
grep -q AlertTimeout "$tmp/wrong-window.err"
if "$app" --headless --tsx tests/compat/Windows/Pointer.tsx --click-id launch --touch "context id:panel-target 10 5" \
    --choose-menu '{"popup":true,"path":["Choose"]}' 2>"$tmp/wrong-window.err"; then exit 1; fi
grep -q MenuMismatch "$tmp/wrong-window.err"

run_case tests/compat/Windows/Alerts.tsx --click-id open --click-id side-ask --click-id main-ask \
  --await-alert 'id:side 500 side1' --await-alert '500 main1' \
  --answer-alert '{"title":"main1","key":"return"}' --expect-text 'ready main1=ok' \
  --answer-alert 'id:side {"title":"side1","key":"escape"}' --answer-alert 'id:side {"title":"side2","key":"return"}' \
  --answer-alert '{"title":"main2","key":"escape"}' --expect-text 'ready main1=ok side1=back side2=ok main2=back' \
  --click-id side-ask --click-id close --expect-desktop '{"windows":0}' \
  --expect-text 'ready main1=ok side1=back side2=ok main2=back side1=null side2=null' \
  --click-id open --click-id side-ask --answer-alert 'id:side {"title":"side1","key":"return"}' \
  --click-id popup --click-id float-ask --answer-alert '{"title":"float1","key":"return"}' \
  --answer-alert '{"title":"float2","key":"escape"}' --answer-alert 'id:side {"title":"side2","key":"escape"}' \
  --expect-text 'ready main1=ok side1=back side2=ok main2=back side1=null side2=null side1=ok float1=ok float2=back side2=back'

run_case tests/compat/Windows/Pointer.tsx --click-id launch --expect-desktop '{"window":"panel","title":"Tools"}' \
  --click "30 30" --click "id:panel 30 30" --expect-id panel-popup --expect-id main-popup \
  --expect-hit "id:panel panel-item 35 80" --click-id panel-item --expect-text "panel selected" \
  --click "id:panel 30 160" --expect-text "panel pressed" --expect-no-id panel-popup --expect-id main-popup \
  --click-id main-item --expect-text "main selected" --click-id main-target --expect-no-id main-popup \
  --touch "start id:panel-target 10 5" --expect-text "panel start 10/5" \
  --touch "move 28 60" --expect-text "panel move 28/60" --touch end --expect-text "panel end" \
  --touch "context id:panel-target 10 5" --expect-text "panel context 30/145" \
  --expect-menu 'id:panel {"popup":true,"x":30,"y":145,"path":["Choose"]}' \
  --choose-menu 'id:panel {"popup":true,"path":["Choose"]}' --expect-text "panel menu" \
  --touch "context id:main-target 8 9" --choose-menu '{"popup":true,"x":28,"y":149,"path":["Choose"]}' --expect-text "main menu"

run_case tests/compat/Windows/Dialogs.tsx --press "Open side" --expect-desktop '{"window":"side"}' \
  --expect-dialog '{"role":"none"}' --expect-dialog 'id:side {"role":"dialog","label":"Side"}' \
  --expect-tab "id:side none initial side-field" --expect-tab "id:side side-field previous more" \
  --press "Open main" --expect-dialog '{"role":"dialog","label":"Main"}' \
  --expect-tab 'none initial first' --expect-tab 'last next first' --expect-tab 'id:side side-field next more' \
  --focus-id side-field --key "id:side mod+r" --expect-text "field command" \
  --press-id more --expect-dialog 'id:side {"role":"alertdialog","label":"Confirm"}' \
  --key "id:side mod+r" --expect-text "dialog command" \
  --expect-tab 'id:side none initial confirm' --expect-tab 'id:side confirm next confirm' --expect-tab 'first previous last' \
  --key escape --expect-dialog '{"role":"none"}' --expect-dialog 'id:side {"role":"alertdialog"}' \
  --key "id:side escape" --expect-dialog 'id:side {"role":"dialog","label":"Side"}' \
  --expect-tab "id:side more next side-field" --key "id:side escape" --expect-dialog 'id:side {"role":"none"}' \
  --press "Reopen side" --expect-tab "id:side none initial side-field" --press "Close side" --expect-desktop '{"windows":0}'

run_case tests/compat/Windows/Keys.tsx --key mod+j --expect-text "app shared" \
  --press "Open panel" --expect-desktop '{"window":"keys","shown":true}' \
  --key mod+k --expect-text "main command" --key 'id:panel mod+k' --expect-text "panel command" \
  --key mod+j --expect-text "panel shared" --key 'id:panel 1' --expect-text "panel digit" \
  --focus-id secondary-field --key 1 --expect-text "main digit" --key 'id:panel 1' --expect-text "main digit" \
  --focus-id main-field --key 'id:panel mod+k' --expect-text "panel command" --key 1 --expect-text "panel command" \
  --key 'id:panel 1' --expect-text "panel command" --blur-id secondary-field --key 'id:panel 1' --expect-text "panel digit" \
  --press "Toggle override" --repeat-key 'id:panel mod+k' --expect-text "panel override" \
  --key mod+k --expect-text "main command" --press "Toggle override" --key 'id:panel mod+k' --expect-text "panel command" \
  --press "Close panel" --expect-desktop '{"windows":0}' --key mod+j --expect-text "app shared" \
  --press "Open panel" --key 'id:panel mod+k' --expect-text "panel command" \
  --key mod+k --expect-text "main command"

run_case tests/compat/Windows/Access/App.tsx --press Attempt --await-native 2000 --expect-text denied \
  --expect-desktop '{"quitMode":"platform","hidden":false,"quit":false,"windows":1,"shortcuts":0}' \
  --expect-desktop '{"tray":false}' --expect-text Child \
  --desktop-event '{"event":"closePress"}' --expect-desktop '{"windows":0,"hidden":true,"quit":false}'

run_case tests/compat/Windows/App.tsx --viewport 800x600 --press Open \
  --expect-desktop '{"window":"pop","title":"Sample","width":300,"height":180}' \
  --expect-text "Main shown" --expect-text "Shown inactive" --expect-window-title Main --expect-text "pop 300x180 0" --expect-frame "panel-body 0 0 300 180" \
  --fill-id 'label:"Panel field" 桜 A' --expect-input 'label:"Panel field" 桜 A' \
  --press Increment --expect-text "main 800x600 1" --expect-text "pop 300x180 1" \
  --press Resize --expect-desktop '{"window":"pop","title":"Updated","width":360,"height":220,"pointerEvents":"auto"}' \
  --expect-text "pop 360x220 1" --expect-frame "body 0 0 800 600" \
  --press Hide --expect-desktop '{"window":"pop","shown":false}' --expect-absent Increment \
  --press Show --expect-desktop '{"window":"pop","shown":true}' --expect-text Increment \
  --press "Child window" --expect-desktop '{"windows":2}' --expect-text Child \
  --desktop-event '{"window":"pop","event":"blur","to":"nested"}' --expect-desktop '{"windows":2}' \
  --desktop-event '{"window":"pop","event":"escape"}' --expect-desktop '{"windows":0}' \
  --expect-absent Child --expect-text "1/1/1" --press Recover --expect-desktop '{"windows":1}' \
  --desktop-event '{"window":"pop","event":"blur"}' --expect-text "1/2/2" \
  --press Open --desktop-event '{"window":"pop","event":"closePress"}' --expect-text "1/3/3" \
  --press Open --expect-desktop '{"windows":1}' --expect-text "2/3/3"

run_case tests/compat/Avatar.tsx --test-scripted-images \
  --expect-text /loading --expect-text ZO --expect-text more --expect-absent JQ \
  --expect-prop 'decorative accessibilityElementsHidden true' \
  --advance-ms 60 --press-id swap --advance-ms 60 --expect-absent 林 \
  --view-event $'below:mark\tonLoad\t{"width":40,"height":40}' --advance-ms 100 \
  --expect-text /loading/loaded --expect-absent 林 --press-id clear --expect-text 林 \
  --press-id toggle --expect-text JQ --expect-absent more --press-id toggle \
  --expect-text /loading/loaded/idle+loading --expect-absent JQ --expect-text more
run_case tests/compat/TitleBar.tsx --viewport 320x260 \
  --expect-frame "top 0 0 320 40" --expect-frame "button 0 10 50 20" \
  --expect-drag "yes 170 60" --expect-drag "no 25 60" --click "25 60" \
  --expect-frame "top 0 0 320 24" --expect-frame "lower 0 24 320 24"
run_case tests/compat/DesktopWindow.tsx --expect-window-title Studio --expect-text 'main 1180x760 48' \
  --resize 900x600 --expect-text 'main 900x600 48' --press-id rename --expect-window-title Project \
  --press-id system --expect-text 'main 900x600 0' --expect-window-title Editor
run_case tests/compat/Timers.tsx --advance-ms 5 --expect-text 'Log ABmC' --press-id edit \
  --advance-ms 15 --expect-text 'Log ABmCii' --advance-ms 5 --expect-text 'Log ABmCiinew' \
  --next-frame --expect-text 'Log ABmCiinew1' --next-frame --expect-text 'Log ABmCiinew12'
run_case tests/compat/ListContentSize.tsx --expect-text 'sizes 200x40' --expect-text '75x30' \
  --press Shuffle --expect-text 'sizes 200x40' --press Toggle --press Resize \
  --expect-text 'sizes 200x40' --press Toggle --expect-text 'sizes 200x40 210x40' \
  --press Clear --expect-text 'sizes 200x40 210x40 210x0'
run_case tests/compat/ListSlots.tsx --expect-text Header --expect-text Empty --expect-text Footer \
  --expect-frame 'parent:tail 0 45 200 30' --press-id fill --expect-absent Empty --expect-text Line \
  --expect-frame 'parent:tail 0 150 200 30' --scroll-id 'feed 80' --press-id read --expect-text '1/15' \
  --press-id more --expect-frame 'parent:tail 0 195 200 30' --press-id one --expect-absent Line \
  --expect-frame 'parent:tail 0 60 200 30' --press-id clear --expect-text Empty --press-id grow \
  --expect-frame 'parent:tail 0 55 200 30'
run_case tests/compat/ListPaced.tsx --expect-text 'Row 2' --expect-label 'cell-2 Item 2' --expect-absent 'Row 3' \
  --next-frame --expect-text 'Row 6' --expect-absent 'Row 7' \
  --scroll-id 'feed 800' --expect-text 'Row 22' --expect-label 'cell-22 Item 22' --expect-absent 'Row 23' \
  --next-frame --expect-text 'Row 26' --expect-absent 'Row 19' \
  --scroll-id 'feed 400' --expect-text 'Row 10' --expect-label 'cell-10 Item 10' --expect-absent 'Row 9' \
  --next-frame --expect-text 'Row 6' --expect-absent 'Row 13' \
  --next-frame --next-frame --expect-text 'Row 4' --expect-text 'Row 18'
run_case tests/compat/ListViewport.tsx --viewport 300x400 --expect-frame 'feed 0 20 300 400000' \
  --expect-text 'Row 0' --expect-absent 'Row 2' --wheel-id 'page drag 0 100' --expect-hit 'item-0 230 5' \
  --expect-text 'Row 3' --press-id grow --expect-frame 'feed 0 20 300 400030' --expect-origin 'item-2 0 190' \
  --press-id jump --expect-offset 'page 6110' --expect-hit 'item-100 230 5' --expect-absent 'Row 95' \
  --press-id header --expect-offset 'page 6110' --expect-origin 'item-151 0 6110' --press-id end --expect-offset 'page 399950' \
  --expect-text 'Row 9999' --press-id down --expect-hit 'tail 230 5' --expect-absent 'Row 9999' \
  --press-id close --expect-offset 'page 60' --expect-hit 'tail 230 10'
run_case tests/compat/HorizontalList.tsx --viewport 300x400 --expect-origin 'item-1 55 35' \
  --expect-absent 'Cell 4' --wheel-id 'strip drag 90 0' --expect-text '90/0/450005' \
  --expect-text 'Cell 4' --expect-absent 'Cell 0' --press-id jump --expect-layer 'strip offsetX 9010' \
  --expect-text 'Cell 200' --press-id end --expect-layer 'strip offsetX 449885' --expect-text 'Cell 9999' \
  --press-id direct --expect-origin 'item-1 55 35' --expect-layer 'strip offsetX 55' \
  --press-id vertical --expect-layer 'strip offsetX 0' --expect-offset 'strip 55' --expect-origin 'item-1 80 40'
run_case tests/compat/ResponsiveSpace.tsx --viewport 390x240 \
  --expect-frame 'card 0 0 25 20' --expect-frame 'b 60 0 50 30' --press-id third \
  --expect-frame 'a 60 0 50 30' --expect-frame 'c 120 0 50 30' --resize 640x240 \
  --expect-frame 'c 140 0 50 30' --resize 768x240 --expect-frame 'card 0 0 45 20' \
  --resize 1100x240 --expect-frame 'card 0 0 55 20' --press-id single --expect-frame 'c 0 0 50 30' \
  --resize 390x240 --expect-frame 'card 0 0 25 20'
run_case tests/compat/FixedBox.tsx --viewport 260x200 \
  --expect-frame 'abs -20 -20 10 10' --expect-frame 'badge 210 5 40 30' --expect-hit 'badge 230 15' \
  --scroll-id 'doc 50' --expect-hit 'badge 230 15' --click '230 15' --scroll-id 'doc 0' \
  --expect-frame 'badge 90 -15 40 30' --expect-hit 'badge 145 30' --press-id clip \
  --expect-hit 'panel 145 30' --press-id restore --expect-hit 'badge 230 15'
run_case tests/compat/Sticky.tsx --viewport 300x320 \
  --expect-frame 'heading 0 0 300 30' --expect-hit 'footer 50 220' --scroll-id 'page 90' \
  --expect-hit 'heading 50 15' --click '50 15' --expect-hit 'body 50 15' --expect-hit 'heading 50 40' \
  --scroll-id 'page 160' --expect-hit 'heading 50 15' --expect-hit 'tail 50 42' \
  --press-id off --expect-hit 'body 50 15' --scroll-id 'bottom 200' --expect-hit 'footer 50 126'
run_case tests/compat/ListSticky.tsx --viewport 300x400 --scroll-id 'feed 250' \
  --expect-text 'Item 0' --expect-absent 'Item 3' --expect-hit 'row-0 210 5' --click '210 5' --expect-text 'Pressed 0' \
  --press-id move --expect-hit 'row-6 210 5' --expect-hit 'row-0 210 30' --press-id reset \
  --scroll-id 'feed 380' --expect-hit 'row-0 210 5' --expect-hit 'row-10 210 25' \
  --wheel-id 'feed drag 0 50' --expect-hit 'row-10 210 5' --scroll-id 'feed 200000' \
  --expect-absent 'Item 0' --expect-hit 'row-10 210 5' --press-id off --expect-hit 'row-5000 210 5'
run_case tests/compat/ListInverted.tsx --viewport 300x400 --expect-offset 'log 1900' \
  --expect-origin 'msg-0 0 1980' --expect-text 'Message 4' --expect-absent 'Message 5' --expect-text 'Starts 0' \
  --expect-origin 'short-0 0 180' --expect-origin 'short-1 0 160' --scroll-id 'log 1500' \
  --expect-text 'Message 20' --press-id add --expect-offset 'log 1540' --expect-text 'Message 20' \
  --press-id new --expect-offset 'log 1540' --expect-text 'Message 20' --scroll-id 'log 1950' \
  --expect-text 'Starts 1' --press-id jump --expect-offset 'log 1760' --press-id end --expect-offset 'log 0' \
  --expect-text 'Message 101'
run_case tests/compat/ListColumns.tsx --viewport 360x400 --expect-frame 'cell-1 0 0 100 60' \
  --expect-origin 'cell-1 120 0' --expect-origin 'cell-2 0 70' --expect-origin 'cell-4 0 120' \
  --press-id shrink --expect-origin 'cell-2 0 50' --expect-origin 'cell-4 0 100' \
  --expect-text 'Row 9' --expect-absent 'Row 10' --scroll-id 'feed 1040' --expect-text 'Row 104' \
  --press-id three --expect-offset 'feed 680' --expect-text 'Row 104' --press-id two --expect-offset 'feed 1040' \
  --press-id end --expect-offset 'feed 9999900' --expect-text 'Row 999999'
run_case tests/compat/WheelRouting.tsx --viewport 320x280 \
  --wheel-id 'child drag -2 40 ctrl alt shift cmd' --expect-text 'pad/points/-2/40/30/15/40/15/1/1/1/1' \
  --expect-offset 'scroll 0' --wheel-id 'scroll release 0 0' --wheel-id 'scroll coast 0 20' \
  --expect-text-contains 'pad/points/0/20' --expect-offset 'scroll 0' --wheel-id 'scroll finish 0 0' \
  --wheel-id 'scroll line 0 1' --expect-text-contains 'scroll/lines/0/1' --expect-offset 'scroll 10' \
  --wheel-id 'timeline drag 0 20' --expect-offset 'scroll 30' --wheel-id 'timeline release 0 0' \
  --wheel-id 'timeline drag 0 25 ctrl' --expect-offset 'scroll 30' --expect-text-contains 'axis/points/0/25' \
  --wheel-id 'timeline release 0 0' --wheel-id 'pad line 0 1' --wheel-id 'scroll line 0 2' \
  --expect-text-contains 'pad/lines/0/2' --expect-offset 'scroll 30' --advance-ms 220 \
  --wheel-id 'scroll line 0 2' --expect-text-contains 'scroll/lines/0/2' --expect-offset 'scroll 50'
run_case tests/compat/Wheel.tsx --reduce-motion off --wheel-id 'snap drag 0 40' --wheel-id 'snap release 0 0' \
  --expect-text 'Events DM' --advance-ms 150 --expect-offset 'snap 66.25' --advance-ms 150 \
  --expect-offset 'snap 70' --expect-text 'Events DMFE70' \
  --wheel-id 'pages line 0 1' --expect-offset 'pages 10' --advance-ms 150 --advance-ms 300 --expect-offset 'pages 100' \
  --wheel-id 'points drag 0 5' --wheel-id 'points release 0 0' --advance-ms 300 --expect-offset 'points 150' \
  --press-id update --wheel-id 'points drag 0 5' --wheel-id 'points release 0 0' --advance-ms 300 --expect-offset 'points 200' \
  --wheel-id 'glide line 0 1' --advance-ms 50 --expect-offset 'glide 9.27' --wheel-id 'glide line 0 1' \
  --advance-ms 250 --expect-offset 'glide 80' --reduce-motion on --wheel-id 'glide line 0 1' --expect-offset 'glide 120'
run_case tests/compat/ScrollPolicy.tsx --expect-layer 'top offsetY -8' --expect-layer 'top offsetX -12' \
  --expect-hit 'hot 32 17' --expect-prop 'pane scrollable false' --expect-prop 'pane bounces false' \
  --expect-prop 'pane keyboardShouldPersistTaps handled' --expect-prop 'pane keyboardDismissMode on-drag' \
  --expect-prop 'pane scrollbarInset top=4 bottom=40' --expect-prop 'pane contentInset top=8 bottom=16' \
  --wheel-id 'pane line 0 1' --expect-offset 'pane 40' --expect-layer 'pane offsetY 40' \
  --press-id move --expect-offset 'pane 160' --press-id enable --expect-offset 'pane 160' \
  --wheel-id 'pane line 0 2' --expect-text 'Y 240' --wheel-id 'pane notch 0 500' --expect-text 'Y 516' \
  --wheel-id 'pane notch 0 -900' --expect-text 'Y -8'
run_case tests/compat/ScrollThrottle.tsx --wheel-id 'pane notch 0 100' --expect-text 'Sent/100' \
  --advance-ms 1000 --wheel-id 'pane notch 0 100' --wheel-id 'pane notch 0 40' \
  --advance-ms 1999 --expect-text 'Sent/100' --expect-layer 'mirror y 240' \
  --advance-ms 1 --expect-text 'Sent/100/240' --advance-ms 5000 --expect-text 'Sent/100/240' \
  --scroll-id 'pane 275' --scroll-id 'pane 300' --press-id invalid --scroll-id 'pane 340' \
  --advance-ms 5000 --expect-text 'Sent/100/240/275/340' --press-id enable --scroll-id 'pane 380' \
  --scroll-id 'pane 400' --press-id drop --advance-ms 200 --expect-text 'Sent/100/240/275/340/380'
run_case tests/compat/Pull.tsx --expect-layer 'arrow y 3' --wheel-id 'custom drag 0 -279' \
  --wheel-id 'custom release 0 0' --expect-text 'Requests 0' --expect-layer 'arrow y 0' \
  --wheel-id 'custom drag 0 -280' --expect-layer 'arrow y 50' --expect-layer 'custom spinner 0' \
  --expect-text 'Requests 0' --wheel-id 'custom release 0 0' --expect-text 'Requests 1' \
  --expect-layer 'custom pull 50' --expect-layer 'feed pull 56' --expect-layer 'feed spinner 1' \
  --wheel-id 'custom drag 0 -600' --wheel-id 'custom release 0 0' --expect-text 'Requests 1' \
  --press-id stop --expect-layer 'custom pull 0' --expect-layer 'arrow y 0' --expect-layer 'feed spinner 0' \
  --wheel-id 'custom notch 0 90' --expect-layer 'follow y 90' \
  --wheel-id 'feed drag 0 -360' --wheel-id 'feed release 0 0' --expect-text 'Requests 2' \
  --expect-layer 'feed spinner 1' --expect-layer 'custom pull 0' --press-id hide --press-id stop
run_case tests/compat/ScrollLifecycle.tsx --reduce-motion off \
  --wheel-id 'pane drag 0 20' --wheel-id 'pane idle 0 0' --expect-text 'Events D0S20' \
  --wheel-id 'pane release 0 10' --wheel-id 'pane coast 0 20' --wheel-id 'pane finish 0 10' \
  --wheel-id 'pane idle 0 0' --expect-text 'Events D0S20S30U30M30S50S60F60E60' \
  --press-id reset --wheel-id 'pane notch 0 -60' --wheel-id 'pane idle 0 0' --expect-text 'Events S0E0' \
  --press-id reset --press-id move --advance-ms 150 --expect-text 'Events S280' \
  --advance-ms 150 --next-frame --expect-text 'Events S280S320E320' \
  --scroll-id 'feed 0' --press-id end --expect-text 'Events S280S320E320L100' \
  --wheel-id 'pane drag 0 -20' --press-id hide --advance-ms 500 --expect-text 'Events S280S320E320L100D320S300'
run_case tests/compat/ListMotion.tsx --reduce-motion off --expect-offset 'log 300' \
  --press-id one --expect-offset 'log 320' --press-id many --expect-offset 'log 320' \
  --advance-ms 150 --expect-offset 'log 390' --expect-text 'Last 390' \
  --press-id many --expect-offset 'log 390' --advance-ms 75 --expect-offset 'log 468.75' \
  --advance-ms 75 --expect-offset 'log 480' --press-id smaller --expect-offset 'log 520' \
  --press-id jump --advance-ms 150 --expect-offset 'log 117.5' --expect-offset 'pane 280' \
  --scroll-id 'pane 140' --advance-ms 150 --expect-offset 'log 60' --expect-offset 'pane 140' \
  --press-id end --next-frame --scroll-id 'log 185' --advance-ms 350 --expect-offset 'log 185' \
  --press-id end --advance-ms 300 --expect-offset 'log 520' \
  --press-id back --advance-ms 150 --expect-offset 'log 135' --press-id stop \
  --advance-ms 300 --expect-offset 'log 45' --press-id end --reduce-motion on \
  --expect-offset 'log 520' --press-id many --expect-offset 'log 600' \
  --press-id jump --expect-offset 'log 60' --expect-offset 'pane 320'
run_case tests/compat/ListFollow.tsx --viewport 400x600 --expect-offset 'log 0' \
  --expect-frame 'parent:cap 0 55 400 10' --expect-frame 'parent:short 0 65 400 20' \
  --expect-frame 'parent:foot 0 85 400 10' --expect-offset 'chat 300' \
  --press-id append --expect-offset 'log 0' --expect-offset 'chat 340' \
  --scroll-id 'log 319' --scroll-id 'chat 337' --press-id append \
  --expect-offset 'log 319' --expect-offset 'chat 337' \
  --scroll-id 'log 360' --scroll-id 'chat 378' --press-id append \
  --expect-offset 'log 420' --expect-offset 'chat 420' \
  --scroll-id 'log 125' --press-id grow --expect-offset 'log 155' --expect-offset 'chat 450' \
  --press-id shrink --expect-offset 'log 155' --expect-offset 'chat 470' \
  --scroll-id 'log 470' --press-id disable --press-id append --expect-offset 'log 470' \
  --press-id top --expect-frame 'parent:short 0 15 400 20'
run_case tests/compat/ListSplice.tsx --scroll-id 'chat 181' --expect-text 'chat 4/4' \
  --press-id insert --expect-offset 'chat 279' --expect-text 'chat 4/6' \
  --press-id remove --expect-offset 'chat 181' --expect-text 'chat 4/4' \
  --scroll-id 'log 2005' --expect-text 'log 100/100' --press-id extend \
  --expect-offset 'log 2065' --expect-text 'log 100/103' --press-id remove-log \
  --expect-offset 'log 2005' --expect-text 'log 100/100' --press-id append \
  --expect-offset 'log 2005' --press-id stats --expect-text 'edits 3 bounded true'
run_case tests/compat/ListAnchor.tsx --expect-text '0 starts 0 ends' --scroll-id 'messages 65' \
  --press-id prepend --expect-offset 'messages 150' --press-id read --expect-text '3/25' --expect-text '3 row 1' \
  --scroll-id 'messages 30' --scroll-id 'messages 10' --expect-text '1 starts 0 ends' \
  --scroll-id 'messages 500' --scroll-id 'messages 500' --expect-text '1 starts 1 ends' \
  --scroll-id 'messages 0' --expect-text '2 starts 1 ends'
run_case tests/compat/ComponentHost.tsx --viewport 480x520 --expect-text '180 ready' --press Resize --expect-text '210 ready' \
  --mouse 'move id:command 10 10' --expect-text '210 command enter' \
  --mouse 'move id:hover 6 6' --expect-text '210 hover enter' \
  --mouse 'move id:anchor 6 6' --expect-text '210 popover enter' \
  --mouse 'move id:tree 9 15 shift' --expect-text '210 9/15/true' \
  --mouse 'up id:tree 9 15 left' --expect-text '210 up left' --touch 'context id:tree 9 15' --expect-text '210 context'
run_case tests/compat/Tree.tsx --viewport 390x480 --expect-accessibility 'tree {"role":"AXList"}' \
  --expect-accessibility 'label:Root {"expanded":false,"disclosureLevel":0}' \
  --press-id reveal --expect-text '[2]+root+dir' --expect-text File9999 --expect-absent File0 \
  --expect-accessibility 'label:File9999 {"role":"AXStaticText","disclosureLevel":2}' \
  --press-id focus --key home --expect-text root --expect-text File0 --expect-absent File9999 \
  --key right --expect-text dir --key right --expect-text f0 --press-id inspect \
  --key down --expect-text f2 --key up --expect-text f0 --press-id inspect --expect-text true/true/true \
  --key enter --expect-text '[2]+root+dir!f0' \
  --view-event $'label:File2\tonPress\t{"clickCount":2}' --expect-text '[2]+root+dir!f0!f2' \
  --view-event $'label:File2\tonPress\t{"clickCount":3}' --expect-text '[2]+root+dir!f0!f2' \
  --key left --expect-text dir --key left --expect-text '[2]+root+dir!f0!f2[1]-dir' \
  --expect-absent File0 --key s --expect-text second --key down --expect-text root \
  --press-id remove --press-id reveal --press-id focus --press-id inspect --expect-text false/true/false
run_case tests/compat/Combobox.tsx --viewport 390x480 --press-id focus --expect-absent 'Item 0' \
  --expect-accessibility 'box {"role":"AXComboBox","expanded":false,"label":"Catalog"}' \
  --key down --expect-accessibility 'box {"expanded":true}' --expect-text 'Item 0' \
  --key down --key enter --expect-text 'Confirmed 2 (1)' --expect-input 'box Item 2' \
  --press-id check --expect-text 'idle/true/true' --blur-id box --press-id toggle --key end --expect-text 'Item 9999' \
  --press-id check --expect-text 'mounted/true/true' --key enter --expect-text 'Confirmed 9999 (2)' \
  --type-id 'box 8710' --expect-text 'Item 8710' --expect-absent 'Item 9999' \
  --press-id remove --press-id check --expect-text 'idle/true/true' --press-id focus --key enter --expect-text 'Confirmed 9999 (2)'
run_case tests/compat/Select.tsx --viewport 380x500 --expect-label "picker Choose" --expect-text "b/0" \
  --expect-prop 'picker accessibilityState.invalid true' --expect-prop 'picker accessibilityState busy=true expanded=false hasPopup=true' \
  --expect-accessibility 'picker {"role":"AXPopUpButton","value":"Berry","expanded":false}' \
  --focus-id picker --key down --expect-text "true triggerPress" --expect-text Apple \
  --expect-style "label:Berry backgroundColor #ff0000ff" --expect-style "label:Locked backgroundColor #888888ff" \
  --click "30 156" --expect-text "b/0" --expect-absent Apple --key down --key up --key enter --expect-text "a/1" --expect-text 'false select' \
  --key c --expect-text 'c/2' --advance-ms 1000 --key space --key down --key down --key enter --expect-text 'b/3' \
  --press-id picker --key tab --expect-absent Apple --expect-text 'false focus' \
  --blur-id picker --press-id picker --click '350 450' --expect-absent Apple --expect-text 'false pressOutside'
run_case tests/compat/Command.tsx --viewport 360x480 --expect-text 'lit 0' --focus-id search --key down \
  --expect-text 'lit 2' --key enter --expect-text 'chosen 2' --press-id jump --expect-text 'lit 8000' \
  --expect-text 'Item 8000' --press-id inspect --expect-text '10000/true' --fill-id 'search tokyo' \
  --expect-text 'Item 87' --expect-text 'lit 87' --press-id inspect --expect-text '1/true' \
  --fill-id 'search 日本語' --key enter --expect-text 'chosen 87' --fill-id 'search zzz' \
  --expect-text 'No results' --key escape --expect-input search --expect-text 'lit 0' \
  --key escape --expect-text cancelled --blur-id search --key down --expect-text 'lit 0' \
  --press-id inspect --expect-text '10000/true'
run_case tests/compat/EmojiPicker.tsx --viewport 360x480 --press-id inspect --expect-text '1923/👍🏾/賛成/true/true' \
  --focus-id picker --key home --expect-text 'lit 賛成' --key space --expect-text '👍/👍🏾/mediumDark/賛成' \
  --key right --expect-text 'lit grinning face' --key pagedown --key pageup --expect-text 'lit grinning face' \
  --key end --expect-text 'lit flag: Wales' --press-id jump --expect-text 'lit chequered flag' --expect-text 🏁 \
  --press-id search-on --focus-id label:search --fill-id 'label:search いいね' --press-id inspect \
  --expect-text '1/👍🏾/賛成/true/true' --key enter --expect-text '👍/👍🏾/mediumDark/賛成' \
  --fill-id 'label:search zzzzzz' --expect-text Empty --key escape --expect-input label:search \
  --key escape --expect-text cancelled --press-id remove --press-id inspect --expect-text '0///true/true'
run_case tests/compat/ListVisibility.tsx --expect-text '1/r0,r1/+r0,+r1' \
  --scroll-id 'view 10' --expect-text '2/r0,r1,r2/+r2' --scroll-id 'view 11' --expect-text '3/r1,r2/-r0' \
  --scroll-id 'view 18' --expect-text '3/r1,r2/-r0' --advance-ms 40 --scroll-id 'delay 15' \
  --advance-ms 49 --expect-text waiting --advance-ms 1 --expect-text 'key1/key2' \
  --scroll-id 'delay 75' --press-id remove --advance-ms 100 --expect-text 'key1/key2' \
  --scroll-id 'view 1000000' --expect-text '4/r25000,r25001/+r25000,+r25001,-r1,-r2'
run_case tests/compat/ListContent.tsx --viewport 390x480 --expect-frame 'row-0 0 0 374 30' \
  --expect-frame 'parent:head 8 10 374 10' --expect-frame 'parent:row-0 8 20 374 30' \
  --expect-frame 'parent:row-1 8 58 374 40' --expect-frame 'parent:foot 8 156 374 6' \
  --expect-frame 'plum 0 0 358 30' --expect-frame 'center 175 0 20 15' \
  --press-id jump --expect-text '58/390/174' --press-id end --expect-text '94/390/174' \
  --press-id compact --expect-frame 'parent:row-1 16 40 358 40' --expect-frame 'parent:foot 16 130 358 6' \
  --press-id jump --expect-text '40/390/144' --press-id end --expect-text '64/390/144'
run_case tests/compat/ScrollContent.tsx --viewport 390x480 --expect-frame 'inner 12 12 366 20' \
  --expect-frame 'inner2 8 8 374 20' --expect-frame 'center 8 40 374 20' --press-id toggle \
  --expect-frame 'inner2 16 16 358 20' --expect-frame 'center 4 4 382 20' --expect-frame 'tail 4 30 382 150' \
  --press-id end --expect-text '84/184' --press-id toggle --expect-no-id tail --expect-frame 'center 8 40 374 20'
run_case tests/compat/Video/App.tsx --expect-prop 'video attached true' --expect-prop 'video silent true' \
  --expect-prop 'video resizeMode stretch' --expect-prop 'video volume 1' --expect-prop 'video progressUpdateInterval 250' \
  --expect-prop 'video audioSession playback' --expect-prop 'video poster https://media.example.com/poster.png' \
  --await-text '500 starting' --press-id seek --expect-prop 'video seek 0.5' \
  --press-id controls --expect-prop 'video resizeMode cover' --expect-prop 'video attached true' \
  --expect-prop 'video silent true' --expect-prop 'video seek 0.5' --press-id controls \
  --press-id other --expect-no-prop 'video seek' --expect-prop 'video attached false' \
  --press-id deny --await-text '500 ERR_ACCESS_DENIED' --press-id local --await-text '500 starting' \
  --press-id toggle --expect-no-id video --press-id toggle --press-id old --expect-no-prop 'video seek' \
  --expect-prop 'video attached true'
run_case tests/compat/WebView/App.tsx --expect-text true/false --expect-prop 'page webview input' \
  --expect-no-prop 'page allowOrigin' --press-id verify \
  --await-text '500 RangeError/RangeError/TypeError/ERR_FEATURE_UNAVAILABLE_ON_PLATFORM/TypeError/TypeError/TypeError' \
  --press-id send --expect-text sent --press-id toggle --expect-no-id page --press-id verify \
  --await-text '500 RangeError/RangeError/TypeError/ERR_NSH_WEBVIEW_ABORTED/TypeError/TypeError/TypeError' \
  --press-id toggle --expect-prop 'page webview input'
mkdir "$tmp/web"
cp tests/compat/WebView/App.tsx "$tmp/web/"
echo '{"capabilities":{"webview":{"hosts":[]}}}' >"$tmp/web/nsh.json"
run_case "$tmp/web/App.tsx" --expect-text true/false --expect-prop 'page webview view' --press-id send --expect-text sent
echo '{"capabilities":{"webview":{"hosts":[],"runtimeOrigin":true}}}' >"$tmp/web/nsh.json"
run_case "$tmp/web/App.tsx" --expect-prop 'page allowOrigin https://pages.example.com'
echo '{"capabilities":{}}' >"$tmp/web/nsh.json"
run_case "$tmp/web/App.tsx" --expect-text false/false --expect-prop 'page webview denied' --press-id send --expect-text sent
run_case tests/compat/StatusBar/App.tsx --expect-statusbar 'foreground=light hidden=true animated=true' \
  --press-id under --expect-statusbar 'foreground=light hidden=false animated=true' \
  --press-id close --expect-statusbar 'foreground=auto hidden=false animated=false' \
  --press-id unset --expect-statusbar 'foreground=auto hidden=true animated=false'
run_case tests/compat/NavStack.tsx --viewport 900x400 --expect-text 'home:0=0' --press-id count --press-id push --press-id push \
  --expect-text 'copy:2=0' --press-id count --press-id pop --expect-text 'copy:1=0' \
  --press-id root --expect-text 'home:0=1' --expect-text 'Changed home'
run_case tests/compat/Scrollbar.tsx --viewport 320x240 --expect-text initial --expect-frame 'bar 0 90 200 10' \
  --touch 'start 100 95' --expect-text 'x=150' --touch 'move 160 95' --touch end --expect-text 'x=300' \
  --expect-layer 'strip offsetX 300'
run_case tests/compat/ScrollbarTheme.tsx --viewport 320x320 --expect-frame 'label:Rail 290 0 10 200' \
  --touch 'start 295 8' --touch 'move 295 84' --touch end --expect-layer 'pages offsetY 400' \
  --touch 'start 295 190' --touch end --expect-layer 'pages offsetY 800' \
  --press-id reset --expect-no-id label:Rail --press-id install --expect-frame 'label:Rail 290 0 10 200' \
  --touch 'start 295 100' --touch end --expect-layer 'pages offsetY 400'
run_case tests/compat/CalendarKeys.tsx --viewport 390x440 --press-id read --expect-text 'draws 35 matches 35' \
  --focus-id label:2026-10-30 --key right --expect-style 'label:2026-11-02 opacity 0.5' \
  --key left --expect-style 'label:2026-10-30 opacity 0.5' \
  --press-id label:2026-10-29 --press-id read --expect-text 'draws 105 matches 70'
run_case tests/compat/DataTableWindow.tsx --viewport 390x440 --expect-accessibility 'large {"role":"AXTable"}' \
  --press-id read --expect-text '0/5/0/3/36/true' --expect-text '0:0' \
  --view-event $'v-0-1\tonPress\t{"clickCount":2,"modifiers":{"shift":true,"platform":true}}' \
  --expect-text '0/1/1/true/true' \
  --view-event $'v-0-1\tonPress\t{"clickCount":3,"modifiers":{"shift":true,"platform":true}}' \
  --expect-text '0/1/2/true/true double 0/1' --key enter --expect-text '0/1/2/true/true double 0/1 activate 0' \
  --view-event $'h-2\tonPress\t{"clickCount":2}' --expect-text 'column 2/1' \
  --view-event $'h-2\tonPress\t{"clickCount":3}' --expect-text 'column 2/2 double -/2' \
  --expect-frame 'parent:parent:parent:text:"0:0" 0 0 100000 20' \
  --press-id end --press-id read --expect-text '9999995/10000000/997/1000/36/true' \
  --expect-frame 'parent:parent:parent:text:"end" 0 2999980 100000 20' --expect-absent '0:0' \
  --press-id home --press-id read --expect-text '0/5/0/3/36/true' \
  --press-id remove --press-id check --expect-text 'remaining 0'
run_case tests/compat/ListScrollbar.tsx --viewport 320x320 --expect-frame 'label:ListRail 290 0 10 200' \
  --expect-id row-0 --touch 'start 295 190' --touch end --expect-layer 'rows offsetY 199800' \
  --expect-id row-9999 --press-id reset --expect-no-id label:ListRail --press-id install \
  --touch 'start 295 9' --touch end --expect-layer 'rows offsetY 0' --expect-id row-0
run_case tests/compat/ScrollEnd.tsx --press grow --expect-text '310/308' --expect-layer 'row offsetX 310' --expect-layer 'col offsetY 308' --press order --expect-text '310/40'
run_case tests/compat/HorizontalScroll.tsx --viewport 320x240 --expect-text initial --press-id jump --expect-text "300/500" --expect-layer "strip offsetX 300" \
  --zoom-id "strip pan -80 0" --expect-text "220/500" --press-id shrink --expect-layer "strip offsetX 0"
run_case tests/compat/ZoomPolicy.tsx --viewport 320x240 --reduce-motion off \
  --expect-layer 'sheet offsetX -50' --expect-layer 'sheet offsetY -25' --expect-hit 'target 55 30' \
  --zoom-id 'sheet pinch 2 100 50' --expect-layer 'sheet zoomScale 0.5' \
  --press-id command --expect-layer 'sheet zoomScale 2' --expect-layer 'follow y 50' --expect-prop 'sheet scrollValue 7' \
  --press-id enable --zoom-id 'sheet pinch 2 100 50' --expect-layer 'sheet zoomScale 2' \
  --zoom-id 'sheet release 100 50' --press-id bounce --zoom-id 'sheet pinch 2 100 50' \
  --expect-layer 'sheet zoomScale 2.46229' --zoom-id 'sheet release 100 50' \
  --advance-ms 150 --expect-layer 'sheet zoomScale 2.05779' --advance-ms 150 \
  --expect-layer 'sheet zoomScale 2' --expect-layer 'follow y 50'
run_case tests/compat/Zoom.tsx --viewport 320x240 --reduce-motion off \
  --expect-layer "photo zoomScale 1" --expect-hit "spot 50 25" --zoom-id "photo 2 50 25" \
  --expect-layer "photo zoomScale 2" --expect-layer "photo offsetX 50" --expect-layer "photo offsetY 25" \
  --expect-text "2/50/25/400/200" --expect-hit "spot 65 30" --click "65 30" --expect-text "Taps 1" \
  --zoom-id "photo pan 50 25" --expect-text "2/100/50/400/200" --press-id target \
  --expect-text "3/200/100/600/300" --press-id pan --expect-layer "photo offsetX 400" --expect-offset "photo end" \
  --zoom-id "photo 8 200 100" --expect-text "4/600/300/800/400" --zoom-id "photo pan -300 -150" \
  --press-id out --advance-ms 150 --expect-layer "photo zoomScale 1.375" --expect-layer "photo offsetX 37.5" \
  --advance-ms 150 --expect-layer "photo zoomScale 1" --expect-frame "content 0 0 200 100" \
  --press-id controlled --expect-layer "photo zoomScale 4" --press-id limit --expect-layer "photo zoomScale 2" \
  --zoom-id "photo 0.75 100 50" --expect-layer "photo zoomScale 1.5" --press-id out --advance-ms 50 \
  --zoom-id "photo 2 100 50" --advance-ms 500 --expect-layer "photo zoomScale 2" \
  --reduce-motion on --press-id out --expect-layer "photo zoomScale 1" --press-id target \
  --expect-layer "photo zoomScale 2" --press-id disable --expect-layer "photo zoomScale 1" --expect-hit "spot 50 25"
run_case tests/compat/ListScroll.tsx --viewport 300x400 --expect-text '1/1/200/100/20000000' \
  --press-id center --expect-text '2/1999955/200/100/20000000' --expect-text '99997/15' --expect-text 'row 100000' \
  --expect-offset 'variable 100' --press-id center --expect-text '2/1999955/200/100/20000000' \
  --press-id end --expect-offset 'rows 19999900' --expect-text 'row 999999' --expect-text '350/50' \
  --scroll-id 'rows 80' --expect-text '4/80/200/100/20000000' --press-id home --expect-offset 'variable 200' \
  --expect-text '5/0/200/100/20000000'
run_case tests/compat/ListPosition.tsx --expect-text F3 --expect-absent F0 \
  --press-id read --expect-text '3/0 3/0 events 0' --scroll-id 'variable 45' --scroll-id 'fixed 2' \
  --press-id read --expect-text '1/5 0/2 events 1' --press-id resize --press-id read \
  --expect-text '0/45 0/2 events 1' --press-id shrink --press-id read --expect-text '0/0 0/2 events 1' \
  --expect-absent V1 --expect-frame 'parent:parent:text:"V0" 0 0 560 20'
run_case tests/compat/ListUpdates.tsx --expect-text 'stable 0/stable 0' --expect-absent 'stable 3/stable 3' \
  --press-id check --expect-text 1/3/3/0 --press-id edit --expect-text 'version 1/version 1' \
  --press-id check --expect-text 2/6/4/0 --press-id toggle-list --press-id edit \
  --press-id check --expect-text 2/6/4/3 --press-id toggle-list --expect-text 'version 2/version 2' \
  --press-id check --expect-text 3/9/7/3
run_case tests/compat/Measure.tsx --expect-text 5/5/80/20/15/15 --press-id update \
  --expect-text 5/5/100/20/15/15 --press-id update --expect-text removed
run_case tests/compat/Refs.tsx --expect-text Ready --press-id verify --expect-text Attached \
  --press-id verify --expect-text Released --press-id verify --expect-text Attached
run_case tests/compat/Resource.tsx --press Equivalent --expect-text "old refreshing 1 0" \
  --press Replace --expect-text "old refreshing 2 1" --press Optimistic --expect-text "local refreshing 2 1" \
  --press Retry --expect-text "local refreshing 3 2" --press Finish --expect-text "latest ready 3 2" \
  --press Retry --expect-text "latest refreshing 4 2"
run_case tests/compat/Reactive.tsx \
  --expect-text 'Total 5 snapshot 5 runs 1' --expect-text 'Mode outside' --expect-text 'Mode inside' \
  --press-id second --expect-text 'Total 6 snapshot 5 runs 2' --expect-text 'Second 4' \
  --press-id both --expect-text 'Total 30 snapshot 30 runs 3' --expect-text 'Second 20' \
  --press-id toggle --expect-text Hidden --expect-absent 'Mode inside' --expect-text 'Removed 1' \
  --press-id toggle --expect-absent Hidden --expect-text 'Mode inside' --expect-text 'Removed 1'

# Optional read-only checkout of longbridge/nsh. Mount the single exported
# case directly and replay its original steps, skipping gallery navigation.
run_reference() {
  local name=$1 entry=$2 count=$3 file="$tmp/$1.tsx"
  local steps=()
  local cases=${4:-$core}
  if [[ $name == web-events ]]; then steps+=(--advance-ms 100); fi
  cat "$cases/$name.tsx" > "$file"
  printf '\nimport {mount} from "nsh"; mount(%s);\n' "$entry" >> "$file"
  while IFS= read -r line; do
    case "$line" in
      "tap id:case-$name"|'covers '*|'# '*|'') ;;
      'tap text:'*) steps+=(--press "${line#tap text:}") ;;
      'wait '*) steps+=(--advance-ms "${line#wait }") ;;
      'tap id:'*) steps+=(--press-id "${line#tap id:}") ;;
      'expect '*) steps+=(--expect-text "${line#expect }") ;;
      'absent '*) steps+=(--expect-absent "${line#absent }") ;;
      'noprop scroll:text:'*' contentOffset')
        selector=${line#noprop scroll:}
        steps+=(--expect-offset "${selector% contentOffset} none") ;;
      'prop scroll:text:'*' contentOffset y='*)
        selector=${line#prop scroll:}
        steps+=(--expect-offset "${selector% contentOffset y=*} ${line##*y=}") ;;
      'scroll id:'*)
        read -r id x y extra <<< "${line#scroll id:}"
        [[ $x == 0 && -n $y && -z $extra ]] || exit 1
        steps+=(--scroll-id "$id $y") ;;
      'animated id:'*) steps+=(--expect-animated "${line#animated id:}") ;;
      'prop label:'*' role adjustable')
        local role=${line#prop }
        steps+=(--adjust "${role% role adjustable} check") ;;
      'event label:'*' onAccessibilityAction actionName='*)
        local event=${line#event }
        steps+=(--adjust "${event% onAccessibilityAction*} ${event##*=}") ;;
      'touch '*) steps+=(--touch "${line#touch }") ;;
      'style id:'*) steps+=(--expect-style "${line#style id:}") ;;
      'frame label:'*) steps+=(--expect-frame "${line#frame }") ;;
      'frame id:aside 0 0 0 0') steps+=(--expect-frame "hidden:aside 0 0 0 0") ;;
      'style parent:parent:parent:text:"Grip '*)
        steps+=(--expect-style "${line#style }") ;;
      'frame parent:'*) steps+=(--expect-frame "${line#frame }") ;;
      'frame id:'*)
        local frame=${line#frame id:}
        # Four rows at CoreText's integral line height place the box 1pt below
        # the reference simulator. Keep its x, width and height exact.
        if [[ $name == context && $frame == box\ * ]]; then
          read -r id x y w h <<< "$frame"
          frame="$id $x $y~1 $w $h"
        fi
        # Fourteen text rows at 17pt put both views 3pt below the
        # reference positions (64 + 14 * 17 = 302). Keep the gap exact.
        if [[ $name == core-animated && ( $frame == "faded "* || $frame == "box "* ) ]]; then
          read -r id x y w h <<< "$frame"
          frame="$id $x $((y + 3)) $w $h"
        fi
        steps+=(--expect-frame "$frame") ;;
      *) echo "Unknown reference step $line" >&2; exit 1 ;;
    esac
  done < <(awk -v name="$name" '$0=="# "name { active=1; next } /^# (core-|base-|web-|window-|mod-|asset-imports$|context$)/ { active=0 } active' "$cases/script.txt")
  if (( ${#steps[@]} < count * 2 )); then
    echo "Incomplete $name case in $core/script.txt" >&2
    exit 1
  fi
  run_case "$file" --viewport 390x844 "${steps[@]}"
}

# Replay the contiguous ref/edit/search portion of NSH's original editor case.
# TextKit owns the text, so verify it through the native test surface too.
run_editor_reference() {
  local cases="$NSH_ROOT/tests/compat/cases/base" file="$tmp/base-editor.tsx"
  local paste="$tmp/base-rich-editor-paste-hooks.tsx"
  cat "$cases/base-rich-editor-paste-hooks.tsx" > "$paste"
  printf '\nimport {mount} from "nsh"; mount(App);\n' >> "$paste"
  run_case "$paste" --expect-text 'PasteHooks true paste true' \
    --expect-text 'PasteHTML true true false <p>a <em>b c</em></p>'
  local atoms="$tmp/base-rich-editor-node-view.tsx"
  sed 's/<RichEditor editor=/<RichEditor testID="atoms" editor=/' "$cases/base-rich-editor-node-view.tsx" > "$atoms"
  printf '\nimport {mount} from "nsh"; mount(BaseRichEditorNodeView);\n' >> "$atoms"
  run_case "$atoms" --viewport 440x450 --editor 'atoms {"expect":"Buy \ufffc"}' --expect-text 'Ticker IBM' \
    --expect-text 'NodeViewFacts: true true ticker NYSE ticker true' \
    --expect-text 'NodeViewMounts: 1 tickers 1 pos none content refused' \
    --press TypeBeforeTicker --press ReadTickerPos --expect-text 'NodeViewMounts: 1 tickers 1 pos 8 content refused' \
    --press-id ticker --expect-text 'Ticker IBMX' --press SelectTicker --expect-text 'Ticker IBMX selected' \
    --expect-text 'NodeViewMounts: 1 tickers 1 pos 8 content refused' --press DeleteTicker \
    --expect-text 'NodeViewMounts: 1 tickers 0 pos 8 content refused' --expect-absent 'Ticker IBMX selected' \
    --press UndoTicker --expect-text 'Ticker IBMX selected'
  local tasks="$tmp/base-rich-editor-task-checkmark.tsx"
  sed -e 's/<RichEditor$/<RichEditor testID="tasks"/' -e 's/<View onPress=/<View testID="cycle" onPress=/' \
    "$cases/base-rich-editor-task-checkmark.tsx" > "$tasks"
  printf '\nimport {mount} from "nsh"; mount(App);\n' >> "$tasks"
  run_case "$tasks" --viewport 440x360 --editor 'tasks {"expect":"TaskDone\nTaskOpen"}' \
    --expect-label 'tasks-task-0 TaskDone' --expect-label 'tasks-task-9 TaskOpen' \
    --expect-absent ✓ --press-id cycle --expect-text ✓ --press-id cycle --expect-text ✓ \
    --press-id tasks-task-0 --expect-absent ✓ --press-id tasks-task-9 --expect-text ✓ \
    --editor 'tasks {"key":"undo"}' --expect-absent ✓ --editor 'tasks {"key":"undo"}' --expect-text ✓ \
    --focus-id tasks-task-0 --key space --expect-absent ✓ --key enter --expect-text ✓
  local steps=()
  local props="$tmp/base-editor-props.tsx"
  sed 's/<Editor defaultValue={"first/<Editor testID="numbers" defaultValue={"first/' "$cases/base-editor-props.tsx" > "$props"
  printf '\nimport {mount} from "nsh"; mount(BaseEditorProps);\n' >> "$props"
  run_case "$props" --viewport 450x900 \
    --press-id measure --expect-text 'Read: caret 24 folds 0' \
    --editor 'numbers {"numberY":30}' --expect-text 'Numbered: 1' \
    --editor 'label:Plain {"insert":"{"}' --expect-text 'Plain: "{"' \
    --editor 'label:Plain {"key":"enter"}' --expect-text 'Plain: "{\n"' \
    --editor 'label:Indent {"key":"tab"}' --expect-text 'Indented: "  "' \
    --editor 'label:Tabs {"key":"tab"}' --expect-text 'Tabbed: "\t"' \
    --press-id surround --advance-ms 60 --expect-text 'Read: scroll 160'
  # Name otherwise anonymous editors only in the temporary headless fixture.
  sed -e 's/defaultValue="unused = legacy();"/testID="tagged" defaultValue="unused = legacy();"/' \
    -e 's/defaultValue="goto target();"/testID="nav" defaultValue="goto target();"/' "$cases/base-editor.tsx" > "$file"
  printf '\nimport {mount} from "nsh"; mount(BaseEditor);\n' >> "$file"
  while IFS= read -r line; do
    case "$line" in
      'tap id:'*) steps+=(--press-id "${line#tap id:}") ;;
      'expect '*) steps+=(--expect-text "${line#expect }") ;;
      '# '*|'') ;;
      *) echo "Unknown editor reference step $line" >&2; exit 1 ;;
    esac
  done < <(awk '/^# base-editor$/ { ed=1 } ed && /^tap id:to-end$/ { p=1 }
    p && /^# The second editor/ {exit} p' "$cases/script.txt")
  (( ${#steps[@]} >= 68 )) || exit 1
  run_case "$file" --viewport 450x2000 --editor 'label:Code {"expect":"let x = 1;"}' \
    --editor 'label:Code {"hover":[1,5]}' --expect-text "Hover: 0:0 0-3 0" \
    --editor 'label:Code {"leave":true}' --expect-text "Hover: ended" \
    --editor 'tagged {"hover":[1,5]}' \
    --expect-text "Tagged: never read unnecessary https://eslint.org/docs/latest/rules/no-unused-vars declared here file:///lib.ts 2" \
    --editor 'nav {"hover":[1,5]}' --expect-text "Defined: none" \
    --editor 'nav {"hover":[1,5],"platform":true}' --expect-text "Defined: 1 hover 0 0-4" \
    --editor 'nav {"link":[0,4],"hover":[2,6],"platform":true}' --expect-text "Defined: 1 hover 0 0-4" \
    --press-id hide-link --editor 'nav {"link":[],"hover":[2,6],"platform":true}' --expect-text "Defined: 2 hover 0 0-4" \
    --press-id go-to-definition --expect-text "Defined: 3 key 7 5-11" \
    --press-id code-actions --expect-text "Acted: 5-11 5 placed" \
    --expect-text "Value: none" "${steps[@]}" --editor 'label:Code {"expect":"LET y = 1; // ok"}' \
    --press-id fold-level --expect-text "Folded: 1-2" --editor 'outline {"lines":[1,2,4,5,6]}' \
    --press-id fold-recursive --expect-text "Folded: 0-2 1-2" --editor 'outline {"lines":[1,4,5,6]}' \
    --press-id unfold --expect-text "Folded: 1-2" --press-id fold-recursive --expect-text "Folded: 0-2 1-2" \
    --press-id unfold-recursive --expect-text "Folded: -" --press-id fold-range --expect-text "Folded: 2-4" \
    --press-id set-folds --expect-text "Folded: 0-4" --expect-text "Read: folds 0-4" \
    --expect-frame "grow 0 0 300 40" --press-id grow-more --expect-frame "grow 0 0 300 60" \
    --expect-text "Scroll: 0 0 390x600 390x100" --press-id scroll-to --expect-text "Scroll: 0 470 390x600 390x100" \
    --editor 'label:Complete {"insert":"p"}' --editor 'label:Complete {"insert":"r"}' \
    --expect-text "Requested: 1 p typing" --editor 'label:Complete {"rows":["print","println","private"]}' \
    --editor 'label:Complete {"insert":"in"}' --editor 'label:Complete {"rows":["print","println"],"choose":1}' \
    --expect-text "Completed: println" --expect-text "Accepted: println" --editor 'label:Complete {"insert":"."}' \
    --expect-text "Requested: 2 - character" --editor 'label:Complete {"choose":2}' \
    --expect-text "Completed: println.private" --expect-text "Accepted: private" \
    --editor 'label:Complete {"insert":"("}' --advance-ms 50 --expect-text "Inlined: 1" \
    --editor 'label:Complete {"ghost":"value","key":"tab"}' --editor 'label:Complete {"expect":"println.private(value)"}'
}

if [[ -n "${NSH_ROOT:-}" ]]; then
  mkdir "$tmp/fonts"
  cp "$NSH_ROOT/tests/compat/cases/layout/fonts/Pacifico-Regular.woff2" "$tmp/fonts/face.woff2"
  cp tests/compat/RegisterFont.tsx "$tmp/fonts/App.tsx"
  run_case "$tmp/fonts/App.tsx" --viewport 400x180 --press-id run \
    --await-text "5000 Pacifico reflowed and denied" --press-id pending
  cat "$NSH_ROOT/tests/compat/cases/macos/desktop-props.tsx" > "$tmp/desktop-props.tsx"
  printf '\nimport {mount} from "nsh"; mount(App);\n' >> "$tmp/desktop-props.tsx"
  run_case "$tmp/desktop-props.tsx" --viewport 360x240 --expect-text 'Desktop: true desktop desktop' \
    --expect-drag 'yes 20 25' --expect-drag 'no 20 100'
  local_web="$NSH_ROOT/tests/compat/cases/web"
  mkdir "$tmp/images"
  cp "$local_web/images/flag.png" "$tmp/images/"
  cp "$NSH_ROOT/tests/compat/cases/base/base-table.tsx" "$tmp/table.tsx"
  printf '\nimport { mount } from "nsh"; mount(App);\n' >> "$tmp/table.tsx"
  run_case "$tmp/table.tsx" --expect-accessibility 'table {"role":"AXTable","label":"Invoices"}' \
    --expect-accessibility 'head {"role":"AXGroup"}' --expect-accessibility 'head-row {"role":"AXRow"}' \
    --expect-accessibility 'title {"role":"AXCell"}'
  cp "$NSH_ROOT/tests/compat/cases/props/props-media-image-inline.tsx" "$tmp/inline.tsx"
  printf '\nimport { mount } from "nsh"; mount(App);\n' >> "$tmp/inline.tsx"
  run_case "$tmp/inline.tsx" --expect-layer 'data imageWidth 1' --expect-layer 'preview imageWidth 1' \
    --press-id uploaded --expect-layer 'preview imageWidth 0'
  mkdir -p "$tmp/density/images"
  cp "$NSH_ROOT/tests/compat/cases/props/images/"flag*.png "$tmp/density/images/"
  cp "$NSH_ROOT/tests/compat/cases/props/props-media-image-variants.tsx" "$tmp/density/variant.tsx"
  printf '\nimport { mount } from "nsh"; mount(App);\n' >> "$tmp/density/variant.tsx"
  run_case "$tmp/density/variant.tsx" --expect-layer 'flag imageWidth 4' --expect-layer 'remote imageWidth 4' \
    --pixel-ratio 3 --expect-layer 'flag imageWidth 12' --expect-layer 'remote imageWidth 12' \
    --pixel-ratio 2 --expect-layer 'flag imageWidth 8' --expect-layer 'remote imageWidth 8' \
    --pixel-ratio 1 --expect-layer 'flag imageWidth 4' --expect-layer 'remote imageWidth 4'
  run_reference mod-storage App 12 "$NSH_ROOT/tests/compat/cases/modules"
  run_reference web-url App 58 "$local_web"
  run_reference web-blob App 38 "$local_web"
  run_reference web-fetch App 67 "$local_web"
  run_reference web-encoding App 41 "$local_web"
  run_reference web-events App 37 "$local_web"
  mkdir "$tmp/sounds"
  cp "$NSH_ROOT/tests/compat/cases/modules/sounds/click.wav" "$tmp/sounds/"
  cp "$NSH_ROOT/tests/compat/cases/modules/mod-audio.tsx" "$tmp/audio.tsx"
  printf '\nimport {mount} from "nsh"; mount(App);\n' >> "$tmp/audio.tsx"
  run_case "$tmp/audio.tsx" --expect-text 'Available: false' --expect-text 'Sound: not loaded' \
    --expect-text 'Imported: asset:/sounds/click.wav' --press-id play --expect-text 'Refused: threw RangeError' \
    --expect-text 'Sound: rejected ERR_FEATURE_UNAVAILABLE_ON_PLATFORM' \
    --expect-text 'Bytes: rejected ERR_FEATURE_UNAVAILABLE_ON_PLATFORM' \
    --expect-text 'Player: rejected, error unavailable, idle true 1.5'
  run_case "$tmp/audio.tsx" --test-audio --expect-text 'Available: true' --press-id play --await-native 3000 \
    --expect-text 'Sound: loaded 0.1' --expect-text 'Bytes: rejected ERR_AUDIO_DECODE'
  run_editor_reference
  for fixture in command command-parts select; do
    cat "$NSH_ROOT/tests/compat/cases/base/base-$fixture.tsx" > "$tmp/$fixture.tsx"
    printf '\nimport {mount} from "nsh"; mount(App);\n' >> "$tmp/$fixture.tsx"
  done
  run_case "$tmp/select.tsx" --viewport 390x920 --expect-text OpenAtStart --key escape --expect-absent OpenAtStart \
    --press-id fruit --expect-text 'Open: true triggerPress' --expect-text '[Fruits]' --expect-text 'Life: open' \
    --press-id label:Cherry --expect-text 'Changed: cherry 1' --expect-text 'Open: false select' \
    --expect-text 'Life: closed' --expect-text 'Fruit: Cherry' --press-id fruit --key enter \
    --expect-text 'Changed: cherry 1' --expect-absent Cherry --press ShowFruit --key escape --expect-text 'Heard: cancel' \
    --press-id pinned --press-id label:Carrot --expect-text 'Asked: carrot' --press-id own --press-id label:Apple \
    --press-id label:ClearOwn --expect-text 'Own: null' --press-id find --fill-id 'find-search AN' \
    --expect-text Banana --expect-absent Apple --fill-id 'find-search zzz' --expect-text 'Nothing found' \
    --key escape --expect-absent 'Nothing found' --press-id ask --fill-id 'label:AskField rr' \
    --expect-text 'Che_rr_y' --key escape --expect-text 'Query: none' --press-id preset --expect-text Carrot \
    --expect-absent Apple --key escape
  run_case "$tmp/command.tsx" --viewport 390x920 --expect-text "Lit: new" --expect-text "New File +key" \
    --expect-text "Remote Two" --expect-text "Server A" --expect-text "Gamma" \
    --press "Profile" --expect-text 'Chosen: profile' --focus-id label:Commands --key down \
    --expect-text 'Lit: calendar' --key down --expect-text 'Lit: profile' --fill-id 'label:Commands cal' \
    --expect-text 'Lit: calendar' --expect-absent '[Settings]' --key enter --expect-text 'Chosen: calendar' \
    --fill-id 'label:Commands zz' --expect-text 'Lit: none' --expect-text 'NoCommands' --key escape --expect-text 'Lit: new'
  run_case "$tmp/command-parts.tsx" --viewport 390x920 --expect-style "label:Alpha backgroundColor #440000ff" \
    --expect-style 'parent:text:"First" backgroundColor #550000ff' --expect-text PartSuffix --expect-absent HiddenSuffix
  cat "$NSH_ROOT/tests/compat/cases/events/events-input.tsx" > "$tmp/events-input.tsx"
  printf '\nimport {mount} from "nsh"; mount(App);\n' >> "$tmp/events-input.tsx"
  run_case "$tmp/events-input.tsx" --viewport 480x900 --expect-text 'Pasted: none' \
    --editor 'paste {"paste":{"text":"hello"}}' --expect-text 'Pasted: hello html 0 files 0 uris 0' \
    --expect-text 'Too large: no files' --expect-text 'Inserted: none' \
    --editor 'paste {"paste":{"text":"insert:hi"}}' --expect-text 'Pasted: insert:hi html 0 files 0 uris 0' \
    --expect-text 'Inserted: hi' --editor 'paste {"expect":"hi"}' \
    --expect-text 'Size: height,width numbers as tall' --editor 'notes {"insert":"The quick brown fox jumps over the lazy dog"}' \
    --expect-text 'Size: height,width numbers taller'
  cat "$NSH_ROOT/tests/compat/cases/events/events-composition.tsx" > "$tmp/events-composition.tsx"
  printf '\nimport {mount} from "nsh"; mount(App);\n' >> "$tmp/events-composition.tsx"
  run_case "$tmp/events-composition.tsx" --editor 'compose {"mark":"t"}' --expect-text 'Composition: composing [t]' \
    --editor 'compose {"mark":"teng"}' --expect-text 'Composition: composing [teng]' \
    --editor 'compose {"insert":"腾"}' --expect-text 'Committed: 腾' --expect-text 'Composition: ended []' \
    --editor 'compose {"mark":"ひ"}' --press-id commit --expect-text "Commit composition: yes" \
    --expect-text 'Committed: 腾ひ' --expect-text 'Composition: ended []'
  cat "$NSH_ROOT/tests/compat/cases/events/events-pointer.tsx" > "$tmp/events-pointer.tsx"
  printf '\nimport {mount} from "nsh"; mount(App);\n' >> "$tmp/events-pointer.tsx"
  run_case "$NSH_ROOT/examples/gallery/tests/fixtures/rich-editor-file-drop.tsx" --viewport 480x640 \
    --editor 'composer {"select":[5,5]}' \
    --file-drag 'composer {"phase":"drop","items":[{"file":"file:///tmp/shot%201.png"},{"file":"file:///tmp/notes.pdf"}]}' \
    --expect-text 'attached: file:///tmp/shot%201.png file:///tmp/notes.pdf [image/png application/pdf]' \
    --file-drag 'notes {"phase":"drop","items":[{"file":"file:///tmp/a.txt"}]}' --expect-text 'around: file:///tmp/a.txt' \
    --file-drag 'composer {"phase":"drop","items":[{"url":"https://Example.COM/cat.png"},{"file":"file:///tmp/notes.md"}]}' \
    --expect-text 'attached: file:///tmp/notes.md [text/markdown] links: https://example.com/cat.png' \
    --editor 'composer {"expect":"Drop files on the composer","selection":[5,5]}'
  run_case "$tmp/events-pointer.tsx" --viewport 480x820 \
    --mouse 'pick id:hover 0 3' --expect-text 'Hover: in 0,3' \
    --mouse 'move id:hover 5 7 shift cmd' --expect-text 'Hover: move 5,7 page 25,128 meta shift' \
    --mouse 'move id:hover 6 1 alt ctrl' --expect-text 'Hover: move 6,1 page 26,122 alt ctrl' \
    --mouse 'move id:hover 5.5 7.25 left' --expect-text 'Hover: move 5.5,7.25 page 25.5,128.25 left down' \
    --mouse 'move id:hover -2 0' --expect-text 'Hover: move 5.5,7.25 page 25.5,128.25 left down out -2,0' \
    --file-drag 'drop {"phase":"move","items":[{"file":"file:///tmp/a.txt"},{"file":"file:///tmp/b%20c.png"}]}' \
    --expect-text "Drop: enter 2: file:///tmp/a.txt file:///tmp/b%20c.png [text/plain image/png]" \
    --file-drag 'drop {"phase":"leave"}' \
    --expect-text "Drop: enter 2: file:///tmp/a.txt file:///tmp/b%20c.png [text/plain image/png] leave" \
    --file-drag 'drop {"phase":"drop","items":[{"file":"file:///tmp/c.pdf"},{"url":"https://example.org"}]}' \
    --expect-text "Drop: dropped 1: file:///tmp/c.pdf [application/pdf] links https://example.org/ leave"
  cat "$NSH_ROOT/tests/compat/cases/props/props-text-lines.tsx" > "$tmp/text-lines.tsx"
  printf '\nimport {mount} from "nsh"; mount(App);\n' >> "$tmp/text-lines.tsx"
  run_case "$tmp/text-lines.tsx" --viewport 480x900 --select-text 'selectable 0 Selectable' \
    --editor 'plain {"selectionEnabled":false}'
  cat "$NSH_ROOT/tests/compat/cases/props/props-list-follow.tsx" > "$tmp/list-follow.tsx"
  printf '\nimport {mount} from "nsh"; mount(App);\n' >> "$tmp/list-follow.tsx"
  run_case "$tmp/list-follow.tsx" --viewport 480x900 --expect-text 'Feed 0' \
    --scroll-id 'text:"Feed 0" 200' --press-id add --expect-offset 'text:"Feed 9" 240' \
    --expect-text 'Viewable: 0,1' --expect-offset 'text:"Tail 9" 300' \
    --scroll-id 'text:"Reply 0" 200' --press-id grow --advance-ms 600 --expect-offset 'text:"Reply 9" 400'
  cat "$NSH_ROOT/tests/compat/cases/props/props-list-events.tsx" > "$tmp/list-events.tsx"
  printf '\nimport {mount} from "nsh"; mount(App);\n' >> "$tmp/list-events.tsx"
  run_case "$tmp/list-events.tsx" --viewport 420x640 --expect-text "Ends: 0" \
    --expect-offset 'jump 200' --expect-text "Keys: k5,k6,k7" \
    --scroll-id 'jump 40' --expect-text "Keys: k1,k2,k3"
  run_case "$NSH_ROOT/crates/nsh-testing/tests/testing/queries/NativeComponent.tsx" \
    --expect-native-props 'wifi {"name":"acme.toggle","props":{"title":"Wi-Fi","checked":false}}' \
    --expect-native-props 'missing null' --native-event 'wifi change {"checked":true}' --expect-text on \
    --expect-native-props 'wifi {"name":"acme.toggle","props":{"checked":true,"title":"Wi-Fi"}}' \
    --press Untitle --expect-native-props 'wifi {"name":"acme.toggle","props":{"checked":true}}'
  run_case "$NSH_ROOT/crates/nsh-testing/tests/testing/selection-items/App.tsx" --viewport 420x650 \
    --select-text 'transcript 23 tests' --expect-text 'Ends: b@4 b@9 "tests"' \
    --select-text 'transcript 51 Second para.' --expect-text 'Ends: c@13 c@25 "Second para."' --expect-text 'Start: 51'
  run_case "$NSH_ROOT/crates/nsh-testing/tests/testing/selection-items/Long.tsx" --viewport 420x620 \
    --select-text 'text-r1 4 1 of' --scroll-id 'list 1500' --expect-id text-r48 --expect-id text-r1 \
    --editor 'text-r48 {"extendTo":4}' --expect-text 'Ends: r1@4 r48@4' \
    --editor 'text-r48 {"clearSelection":true}' --expect-no-id text-r1
  run_case "$NSH_ROOT/crates/nsh-testing/tests/testing/wheel/App.tsx" --viewport 400x300 \
    --wheel-id 'pad notch 0 40' --expect-text 'turned 40' --expect-text 'zoom 100' \
    --wheel-id 'pad notch 0 -120 ctrl' --expect-text 'zoom 110' --expect-text 'turned 40'
  run_case "$NSH_ROOT/crates/nsh-testing/tests/testing/menus/App.tsx" \
    --expect-menu '{"path":["File","Save"],"disabled":true}' --key mod+s --expect-text "Chosen: nothing" \
    --focus-id field --fill-id 'field a' --key mod+e --expect-text "Chosen: nothing" \
    --key mod+n --expect-text "Chosen: New" --blur-id field --key mod+e --expect-text "Chosen: Find"
  core="$NSH_ROOT/tests/compat/cases/core"
  run_reference core-reactive App 23
  run_reference core-resource App 51
  run_reference core-templates CoreTemplates 8
  run_reference context App 10
  run_reference core-ref App 6
  run_reference core-error-boundary App 13
  run_reference core-motion App 12
  run_reference core-animated App 27
  run_reference core-list-anchor App 9
  run_reference core-list-position App 6
  run_reference core-list-initial-end App 7
  # Same upstream component tree, including the anchored and pointer-opened
  # menus. Send the secondary press inside the actual trigger's frame.
  cp "$NSH_ROOT/tests/compat/cases/browser/base-popups-desktop.tsx" "$tmp/base-popups-desktop.tsx"
  printf '\nimport {mount} from "nsh"; mount(App);\n' >> "$tmp/base-popups-desktop.tsx"
  run_case "$tmp/base-popups-desktop.tsx" --viewport 390x800 --expect-text StayBody --press Elsewhere \
    --expect-text StayBody --press DeskMenu --expect-text DeskItem \
    --expect-frame 'parent:parent:parent:text:"DeskItem" 127 5 90 600' --key d --key enter \
    --expect-text 'Log: chose DeskItem' --expect-absent DeskItem --touch 'context 385 450' \
    --expect-text DeskCopy --expect-frame 'parent:parent:parent:text:"DeskCopy" 291 453 90 40' \
    --key escape --expect-absent DeskCopy --press ShowAppMenu --expect-text ShownCopy \
    --expect-frame 'parent:parent:parent:text:"ShownCopy" 200 130 90 40' --key enter --expect-absent ShownCopy \
    --hover 'parent:text:"SlowTrigger" enter' --advance-ms 1000 --expect-absent SlowTip \
    --advance-ms 1500 --expect-text SlowTip --expect-text 'Log: tooltip true hover' --expect-text 'Tip: open' \
    --hover 'parent:text:"SlowTrigger" leave' --expect-absent SlowTip --expect-text 'Log: tooltip false hover' \
    --expect-text 'Tip: closed' --hover 'prop-tip enter' --advance-ms 700 --expect-text PropTip \
    --touch 'start id:prop-tip 5 5' --touch end --expect-absent PropTip \
    --hover 'parent:text:"ElementTrigger" enter' --advance-ms 700 --expect-text ElementTip \
    --hover 'parent:text:"ElementTrigger" leave' --expect-absent ElementTip
  run_reference base-dialog-backdrop App 9 "$NSH_ROOT/tests/compat/cases/base"
  run_reference base-alert-dialog App 15 "$NSH_ROOT/tests/compat/cases/base"
  run_reference base-resizable App 66 "$NSH_ROOT/tests/compat/cases/base"
  # Replay the full Mac inventory. A known link error must reproduce in
  # isolation. Any other blocker, failed step or changed input breaks CI.
  python3 scripts/test_standard_streams.py --root "$NSH_ROOT" --bin "$app"
  python3 scripts/macos_replay.py --root "$NSH_ROOT" --bin "$app" --json .cache/macos-replay.json
  python3 scripts/macos_replay.py --gallery --root "$NSH_ROOT" --bin "$app" --json .cache/macos-gallery.json
  python3 scripts/test_macos_replay.py --root "$NSH_ROOT" --bin "$app" --report .cache/macos-replay.json --gallery .cache/macos-gallery.json
  python3 scripts/test_shared_replay.py --root "$NSH_ROOT" --bin "$app"
  python3 scripts/shared_replay.py --root "$NSH_ROOT" --bin "$app" --gate --json .cache/shared-gate.json
  python3 scripts/shared_replay.py --root "$NSH_ROOT" --bin "$app" --gallery --json .cache/shared-gallery.json
fi
