#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build
scratch=$(mktemp -d "$PWD/.build/suggestions.XXXXXXXX")
trap 'rm -rf "$scratch"' EXIT
xcrun swiftc -swift-version 5 -parse-as-library -target "$(uname -m)-apple-macosx13.0" \
    -module-cache-path "$PWD/.build/modules" Sources/LocalSuggestions.swift Tests/SuggestionsTests.swift \
    -o "$scratch/test"
seed="${1:-Resources/Predictions.tsv}"
"$scratch/test" "$seed" "$scratch" learn
"$scratch/test" "$seed" "$scratch" verify
