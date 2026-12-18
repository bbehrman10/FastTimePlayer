#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build
swiftc -target "$(uname -m)-apple-macosx15.0" -module-cache-path .build/module-cache \
    -parse-as-library -typecheck $(find Sources -name '*.swift' | sort) "$@"
