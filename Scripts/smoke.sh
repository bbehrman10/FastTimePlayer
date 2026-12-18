#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p Tests/output
dist/FastTime.app/Contents/MacOS/FastTime --smoke "$@"
