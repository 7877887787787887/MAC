#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
test_dir=$(mktemp -d)
trap 'rm -rf "$test_dir"' EXIT
xcrun swiftc Sources/GhostMessageInput.swift Tests/GhostMessageInputRegression.swift -o "$test_dir/test-messages"
"$test_dir/test-messages"
