#!/bin/bash
# Runs a dually-lab command through LaunchServices (own TCC identity) and prints its output.
set -uo pipefail
cd "$(dirname "$0")/.."
OUT=$(mktemp -d "${TMPDIR:-/tmp}/dually-lab.XXXXXX")
open -W -n --stdout "$OUT/out.txt" --stderr "$OUT/err.txt" .build/lab/DuallyLab.app --args "$@"
cat "$OUT/out.txt"; grep -v "^$" "$OUT/err.txt" | grep -v "AddInstanceForFactory\|HALC_\|throwing -10877" || true
rm -rf "$OUT"
