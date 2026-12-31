#!/bin/bash
# Usage: ./test.sh [work dir]   (default: a new temporary folder)
set -euo pipefail
cd "$(dirname "$0")"
W=${1:-$(mktemp -d)}
mkdir -p build "$W"
swiftc -O -swift-version 5 -target arm64-apple-macosx14.0 $(ls Sources/*.swift | grep -v main.swift) Tests/*.swift -o build/tests
echo "work: $W"
# Both languages at once; each has its own folder and log.
for L in th en; do mkdir -p "$W/$L"; (CHIFFON_LANG=$L build/tests "$W/$L" > "$W/$L.log" 2>&1; echo "exit $?" >> "$W/$L.log") & done
wait
for L in th en; do sed "s/^/[$L] /" "$W/$L.log"; done
[ "$(cat "$W/th.log" "$W/en.log" | grep -c '^exit 0$')" = 2 ]
