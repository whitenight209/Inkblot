#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
if [[ ${1:-} == --current ]]; then
  swift test
  ./regression.sh --shell-only
  for suite in code-lines insert todo tags locks links; do
    ./regression.sh --shell-only "--$suite-only"
  done
  ./regression.sh --folders-only
  ./regression.sh --ui-audit
  exit 0
fi
swift build
dir="$(mktemp -d "${TMPDIR:-/tmp}/InkblotDemo.XXXXXXXX")"
touch "$dir/.demo" "$dir/.regression"
.build/debug/Inkblot --demo "$dir" --regression "$@" 2>&1 | tee "$dir/run.log"
if grep -q "reentrant operation" "$dir/run.log"; then exit 20; fi
if [[ " $* " == *" --ui-audit "* ]]; then
  grep -q 'UI audit OK' "$dir/run.log"
  if grep -Eq 'Capture failed|Missing |Unable to simultaneously satisfy|InvalidSizes' "$dir/run.log"; then exit 21; fi
  echo "UI audit $dir"
  exit 0
fi
cp "$dir/Library.json" "$dir/restart-copy.json"
.build/debug/Inkblot --demo "$dir" --regression --check-reload "$@" 2>&1 | tee "$dir/reopened.log"
cmp "$dir/Library.json" "$dir/restart-copy.json"
if grep -q "reentrant operation" "$dir/reopened.log"; then exit 20; fi
