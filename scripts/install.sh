#!/bin/bash
# Builds Clippy, puts it in /Applications and starts it.
set -euo pipefail
cd "$(dirname "$0")/.."

./scripts/build-app.sh
pkill -x Clippy && sleep 1 || true
rm -rf /Applications/Clippy.app
cp -R build/Clippy.app /Applications/
open /Applications/Clippy.app
echo "Clippy is running. Look for the clipboard icon in your menu bar."
