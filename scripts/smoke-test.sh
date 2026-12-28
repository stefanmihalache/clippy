#!/bin/bash
# Drives the built app like a person would: copy, click the icon, pick an item.
# Meant for CI. It replaces the clipboard and needs Accessibility access for osascript.
# Screenshots go to build/screenshots.
set -euo pipefail
cd "$(dirname "$0")/.."

shots=build/screenshots
data=$(mktemp -d)
mkdir -p "$shots"
trap 'pkill -x Clippy || true; rm -rf "$data"' EXIT

# Slow machines need longer than a fixed sleep: retries a command for up to 20 seconds.
wait_for() {
  for _ in {1..40}; do
    if "$@" >/dev/null 2>&1; then return; fi
    sleep 0.5
  done
  fail "timed out waiting for: $*"
}
fail() {
  echo "FAIL: $1" >&2
  screencapture -x "$shots/failure.png" || true
  # Shows what Clippy is busy with, in case it hangs.
  sample Clippy 1 -mayDie 2>/dev/null | sed -n '/Call graph/,/^$/p' | head -80 >&2 || true
  exit 1
}
ui() { osascript -e "tell application \"System Events\" to tell process \"Clippy\" to $1"; }
key() { osascript -e "tell application \"System Events\" to $1"; }
# Menu bar 1 is the app's own (hidden) menu, menu bar 2 holds the status icon.
# Clippy only sees copies made after it started, so wait for its icon.
launch() {
  open --env CLIPPY_DATA_DIR="$data" build/Clippy.app
  wait_for ui 'get menu bar item 1 of menu bar 2'
  sleep 1
}
click_icon() { wait_for ui 'get menu bar item 1 of menu bar 2'; ui 'click menu bar item 1 of menu bar 2' >/dev/null; sleep 1; }
# Real mouse clicks take a different path than the accessibility clicks above.
mouse_click() {
  osascript -l JavaScript - "$1" "$2" <<'JXA'
ObjC.import('CoreGraphics')
function run([x, y]) {
  const point = $.CGPointMake(Number(x), Number(y))
  for (const type of [$.kCGEventMouseMoved, $.kCGEventLeftMouseDown, $.kCGEventLeftMouseUp]) {
    $.CGEventPost($.kCGHIDEventTap, $.CGEventCreateMouseEvent($(), type, point, $.kCGMouseButtonLeft))
    delay(0.1)
  }
}
JXA
  sleep 1
}
finder_is_ignored() { defaults read io.github.stefanmihalache.clippy ignoredApps | grep -q com.apple.finder; }
position() { ui "get position of $1" | tr -d ' '; }
panel_count() { ui 'count windows'; }
copy() { printf '%s' "$1" | pbcopy; sleep 1; }
expect_clipboard() { sleep 1; [ "$(pbpaste)" = "$1" ] || fail "expected '$1' on the clipboard, got '$(pbpaste)'"; }

# Something colorful behind the panel, to judge the glass by.
wallpaper=$(find '/System/Library/Desktop Pictures' -maxdepth 1 -name '*.heic' | head -1)
osascript -e "tell application \"System Events\" to set picture of every desktop to \"$wallpaper\"" || true

launch
copy 'Meet at the coffee place at 10:30'
copy 'https://github.com/p0deje/Maccy'
copy 'git commit -m "Ship it"'
screencapture -x -c -R 0,0,600,400; sleep 2
osascript -e "set the clipboard to POSIX file \"$PWD/README.md\""; sleep 1
copy 'The quick brown fox jumps over the lazy dog, then keeps going long enough to be cut off'

click_icon
screencapture -x "$shots/first-open.png"
IFS=, read -r panel_x panel_y < <(position 'window 1')
mouse_click $((panel_x + 300)) $((panel_y + 58)) # Start at Login
sudo sfltool dumpbtm | grep -A8 -i 'Name: *Clippy' | tee /dev/stderr | grep -q 'Disposition: \[enabled' || fail 'Clippy was not registered to start at login'
key 'key code 53'; sleep 1

click_icon
[ "$(panel_count)" = 1 ] || fail 'clicking the icon did not open the history'
screencapture -x "$shots/open.png"
click_icon
[ "$(panel_count)" = 0 ] || fail 'clicking the icon again did not close the history'

click_icon
key 'keystroke "coffee"'; sleep 1
screencapture -x "$shots/search.png"
key 'key code 36' # Return
expect_clipboard 'Meet at the coffee place at 10:30'
[ "$(panel_count)" = 0 ] || fail 'copying an item did not close the history'

click_icon # The coffee item is now first, the fox second.
key 'keystroke "2" using command down'
expect_clipboard 'The quick brown fox jumps over the lazy dog, then keeps going long enough to be cut off'

click_icon
key 'key code 125' # Down, to the coffee item
key 'keystroke "p" using command down'; sleep 1
screencapture -x "$shots/pinned.png"
key 'key code 53' # Escape
sleep 1
[ "$(panel_count)" = 0 ] || fail 'Escape did not close the history'

IFS=, read -r icon_x icon_y < <(position 'menu bar item 1 of menu bar 2')
icon=($((icon_x + 12)) $((icon_y + 12)))
mouse_click "${icon[@]}"
[ "$(panel_count)" = 1 ] || fail 'a mouse click on the icon did not open the history'
mouse_click "${icon[@]}"
[ "$(panel_count)" = 0 ] || fail 'a second mouse click on the icon did not close the history'
mouse_click "${icon[@]}"
mouse_click 100 400
[ "$(panel_count)" = 0 ] || fail 'clicking elsewhere did not close the history'
printf 'x' | pbcopy; sleep 1; click_icon; key 'key code 51 using command down'; key 'key code 53'; sleep 1 # Copy, then delete
mouse_click "${icon[@]}"
IFS=, read -r panel_x panel_y < <(position 'window 1')
mouse_click $((panel_x + 100)) $((panel_y + 92)) # The second row, below the pinned item.
expect_clipboard 'The quick brown fox jumps over the lazy dog, then keeps going long enough to be cut off'
[ "$(panel_count)" = 0 ] || fail 'clicking an item did not close the history'

click_icon
mouse_click $((panel_x + 338)) $((panel_y + 442)) # The gear
screencapture -x "$shots/options.png"
# One letter selects Ignored Apps. More letters can arrive too slowly to count as one word.
key 'keystroke "i"'; sleep 1; screencapture -x "$shots/options-typed.png"; key 'key code 124'; sleep 2 # Right arrow opens the submenu
screencapture -x "$shots/ignored-apps.png"
key 'key code 36' # The first entry ignores the app in front, which is Finder here.
wait_for finder_is_ignored
key 'key code 53'
copy 'copied while Finder is ignored'
osascript -e 'tell application "System Events" to tell appearance preferences to set dark mode to true'; sleep 2
click_icon
screencapture -x "$shots/dark.png"
key 'key code 53'
! grep -q 'Finder is ignored' "$data/index.json" || fail 'a copy from an ignored app was recorded'

pkill -x Clippy; sleep 1
defaults delete io.github.stefanmihalache.clippy
launch
click_icon
key 'keystroke "1" using command down' # Pinned items come first, also after a relaunch.
expect_clipboard 'Meet at the coffee place at 10:30'

ps -o rss=,%cpu= -p "$(pgrep -x Clippy)" | awk '{printf "Memory: %.0f MB, CPU: %s%%\n", $1 / 1024, $2}'
echo 'Smoke test passed'
