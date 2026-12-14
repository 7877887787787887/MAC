#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
if grep -REn 'import (WebKit|JavaScriptCore|SafariServices)|WKWebView|SFSafariViewController|loadHTMLString' Sources --include='*.swift'; then
  echo "Embedded web rendering is not allowed in the Ghost Intelligence iOS target." >&2
  exit 1
fi
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT
swiftc Sources/GhostReplyBlock.swift Tests/GhostReplyBlocksRegression.swift -o "$dir/regression"
"$dir/regression"
