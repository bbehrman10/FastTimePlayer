#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build
swiftc -target "$(uname -m)-apple-macosx15.0" -module-cache-path .build/module-cache \
    -O -parse-as-library Sources/Models.swift Sources/Capture/*.swift Sources/Editor/*.swift \
    Tests/Media.swift Tests/Example.swift Tests/Walkthrough.swift -o .build/MediaChecks
.build/MediaChecks "$@"
