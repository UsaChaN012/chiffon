#!/bin/bash
# Usage: ./test.sh [work dir]   (default: a new temporary folder)
set -euo pipefail
cd "$(dirname "$0")"
W=${1:-$(mktemp -d)}
mkdir -p build "$W"
swiftc -O -swift-version 5 -target arm64-apple-macosx14.0 $(ls Sources/*.swift | grep -v main.swift) Tests/*.swift -o build/tests
echo "work: $W"
build/tests "$W"
