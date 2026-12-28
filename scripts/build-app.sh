#!/bin/bash
# Builds build/Clippy.app for this Mac. Needs Xcode or the Command Line Tools (xcode-select --install).
# With --universal it runs on both Apple silicon and Intel, which needs the full Xcode.
set -euo pipefail
cd "$(dirname "$0")/.."

options=(-c release --product Clippy)
if [ "${1:-}" = --universal ]; then options+=(--arch arm64 --arch x86_64); fi
swift build "${options[@]}"
app=build/Clippy.app
rm -rf "$app"
mkdir -p "$app/Contents/MacOS"
cp "$(swift build "${options[@]}" --show-bin-path)/Clippy" "$app/Contents/MacOS/Clippy"
cp Resources/Info.plist "$app/Contents/Info.plist"
codesign --force --sign - "$app"
echo "Built $app"
