#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build
scratch=$(mktemp -d "$PWD/.build/context.XXXXXXXX")
trap 'rm -rf "$scratch"' EXIT
xcrun swiftc -swift-version 5 -parse-as-library -module-cache-path "$PWD/.build/modules" \
  Sources/{LocalSuggestions,RecentCandidateChoices,ContextModel}.swift Tests/ContextTests.swift -o "$scratch/check"
"$scratch/check" "$scratch"
