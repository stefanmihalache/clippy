#!/bin/bash
# Installs the latest Clippy release, or updates to it:
#   curl -fsSL https://raw.githubusercontent.com/stefanmihalache/clippy/main/scripts/install.sh | bash
set -euo pipefail

fail() { echo "$1" >&2; exit 1; }

# In a function, so a download that breaks off halfway runs nothing.
main() {
  local url=https://github.com/stefanmihalache/clippy/releases/latest/download/Clippy.zip
  local id=io.github.stefanmihalache.clippy
  local app=/Applications/Clippy.app

  [ "$(uname)" = Darwin ] || fail 'Clippy only runs on macOS.'
  [ "$(sw_vers -productVersion | cut -d. -f1)" -ge 14 ] || fail 'Clippy needs macOS 14 or later.'
  [ -w /Applications ] || fail "You can't write to /Applications. Run this from an administrator account."
  if [ -e "$app" ] && [ "$(defaults read "$app/Contents/Info" CFBundleIdentifier 2>/dev/null)" != "$id" ]; then
    fail "Another app called Clippy is already in /Applications. Move it away and try again."
  fi

  temp=$(mktemp -d)
  trap 'rm -rf "$temp"' EXIT
  echo 'Downloading Clippy…'
  curl -fsSL "$url" -o "$temp/Clippy.zip"
  ditto -x -k "$temp/Clippy.zip" "$temp"
  codesign --verify --strict "$temp/Clippy.app" || fail 'The download is damaged. Try again.'

  if pkill -f "^$app/Contents/MacOS/Clippy"; then sleep 1; fi
  rm -rf "$app"
  mv "$temp/Clippy.app" "$app"
  open "$app"
  echo 'Clippy is running. Look for the white clipboard in your menu bar.'
}

main
