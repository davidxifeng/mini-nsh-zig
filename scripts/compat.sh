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

run_case tests/compat/Exports.tsx --expect-text 'Exports checked' \
  --press 'Exports checked' --expect-text 'Native handler checked'
run_case tests/compat/Syntax.tsx --expect-text '(draft)' --expect-text ready --press Update \
  --expect-text updated --expect-text 'Count 2' --expect-absent ready
run_case tests/compat/Assertions.tsx --expect-text READY --press-id assertions --expect-text ready
run_case tests/compat/Generics.tsx --expect-text ready5 --press-id generic --expect-text ready6
run_case tests/compat/Declarations.tsx --expect-text "Count 4/5"
run_case tests/compat/RuntimeTypes.tsx --expect-text Increment --expect-text ready/Next/6/1/undefined --expect-text 1 \
  --press-id next --expect-text ready/Next/6/2/undefined --expect-text 2
run_case tests/compat/Templates.tsx --expect-text 'Static & shared' --expect-text Nested \
  --press-id inside --expect-text 'Changes 1' --press-id toggle --expect-absent 'Static & shared' \
  --expect-absent Nested --press-id toggle --press-id inside --expect-text 'Changes 2'
run_case tests/compat/Refs.tsx --expect-text Ready --press-id verify --expect-text Attached \
  --press-id verify --expect-text Released
run_case tests/compat/Reactive.tsx \
  --expect-text 'Total 5 snapshot 5 runs 1' --expect-text 'Mode outside' --expect-text 'Mode inside' \
  --press-id second --expect-text 'Total 6 snapshot 5 runs 2' --expect-text 'Second 4' \
  --press-id both --expect-text 'Total 30 snapshot 30 runs 3' --expect-text 'Second 20' \
  --press-id toggle --expect-text Hidden --expect-absent 'Mode inside' --expect-text 'Removed 1' \
  --press-id toggle --expect-absent Hidden --expect-text 'Mode inside' --expect-text 'Removed 1'

# Optional read-only checkout of longbridge/nsh. Mount the single exported
# case directly and replay its original steps, skipping gallery navigation.
if [[ -n "${NSH_ROOT:-}" ]]; then
  core="$NSH_ROOT/tests/compat/cases/core"
  cat "$core/core-reactive.tsx" > "$tmp/reference.tsx"
  printf '\nimport {mount} from "nsh"; mount(App);\n' >> "$tmp/reference.tsx"
  steps=()
  while IFS= read -r line; do
    case "$line" in
      'tap id:case-core-reactive'|'covers '*|'') ;;
      'tap id:'*) steps+=(--press-id "${line#tap id:}") ;;
      'expect '*) steps+=(--expect-text "${line#expect }") ;;
      'absent '*) steps+=(--expect-absent "${line#absent }") ;;
      *) echo "Unknown reference step $line" >&2; exit 1 ;;
    esac
  done < <(awk '/^# core-reactive$/ { active=1; next } /^# core-/ { active=0 } active' "$core/script.txt")
  if (( ${#steps[@]} < 46 )); then
    echo "Incomplete core-reactive case in $core/script.txt" >&2
    exit 1
  fi
  run_case "$tmp/reference.tsx" "${steps[@]}"
fi
