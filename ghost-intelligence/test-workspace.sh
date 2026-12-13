#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
test_dir=$(mktemp -d)
trap 'rm -rf "$test_dir"' EXIT
xcrun swiftc Sources/GhostWorkspacePolicy.swift Tests/GhostWorkspacePolicyRegression.swift -o "$test_dir/test-workspace"
"$test_dir/test-workspace"
