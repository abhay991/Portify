#!/bin/bash
# Builds dist/Portify.zip for copying to another Mac (Apple silicon or Intel, macOS 14 or later).
set -euo pipefail
cd "$(dirname "$0")/.."

./scripts/build-app.sh --arch arm64 --arch x86_64 "$@"
rm -f dist/Portify.zip
ditto -c -k --keepParent dist/Portify.app dist/Portify.zip

# The README links straight to this version's download, so keep it in step.
version="$(plutil -extract CFBundleShortVersionString raw dist/Portify.app/Contents/Info.plist)"
sed -i '' -E "s|releases/download/v[0-9.]+/|releases/download/v$version/|g" README.md
echo "Built dist/Portify.zip"
