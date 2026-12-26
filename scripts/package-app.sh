#!/bin/bash
# Builds dist/Portify.zip for copying to another Mac (Apple silicon or Intel, macOS 14 or later).
set -euo pipefail
cd "$(dirname "$0")/.."

./scripts/build-app.sh --arch arm64 --arch x86_64 "$@"
rm -f dist/Portify.zip
ditto -c -k --keepParent dist/Portify.app dist/Portify.zip
echo "Built dist/Portify.zip"
