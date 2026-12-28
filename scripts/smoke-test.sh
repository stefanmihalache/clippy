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
set -E
trap 'fail "a command failed"' ERR

# Slow machines need longer than a fixed sleep: retries a command for up to 20 seconds.
wait_for() {
  for _ in {1..40}; do
    if "$@" >/dev/null 2>&1; then return; fi
    sleep 0.5
  done
  fail "timed out waiting for: $*"
}
fail() {
  trap - ERR
  echo "FAIL: $1 (lines ${BASH_LINENO[*]})" >&2
  screencapture -x "$shots/failure.png" || true
  /usr/bin/log show --last 60s --style compact --predicate 'subsystem == "io.github.stefanmihalache.clippy"' >&2 || true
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
    const event = $.CGEventCreateMouseEvent($(), type, point, $.kCGMouseButtonLeft)
    // A ⌘ left over from the last shortcut would make this a ⌘-click, which moves menu bar icons.
    $.CGEventSetFlags(event, 0)
    $.CGEventPost($.kCGHIDEventTap, event)
    delay(0.1)
  }
}
JXA
  sleep 1
}
finder_is_ignored() { defaults read io.github.stefanmihalache.clippy ignoredApps | grep -q com.apple.finder; }
position() { ui "get position of $1" | tr -d ' '; }
panel_count_is() { [ "$(ui 'count windows')" = "$1" ]; }
expect_open() { wait_for panel_count_is 1; }
open_history() { click_icon; expect_open; }
expect_closed() { wait_for panel_count_is 0; }
item_count() { grep -o '"fingerprint"' "$data/index.json" 2>/dev/null | wc -l || true; }
has_more_items_than() { [ "$(item_count)" -gt "$1" ]; }
# Runs a command that copies something new, and waits until Clippy recorded it.
recorded() { local before; before=$(item_count); "$@"; wait_for has_more_items_than "$before"; }
copy() { printf '%s' "$1" | pbcopy; }
clipboard_is() { [ "$(pbpaste)" = "$1" ]; }
expect_clipboard() { wait_for clipboard_is "$1"; sleep 2; } # Clippy then moves the item to the top.

# Something colorful behind the panel, to judge the glass by.
wallpaper=$(find '/System/Library/Desktop Pictures' -maxdepth 1 -name '*.heic' | head -1)
osascript -e "tell application \"System Events\" to set picture of every desktop to \"$wallpaper\"" || true

launch
recorded copy 'Meet at the coffee place at 10:30'
recorded copy 'https://github.com/p0deje/Maccy'
recorded copy 'git commit -m "Ship it"'
recorded screencapture -x -c -R 0,0,600,400
recorded osascript -e "set the clipboard to POSIX file \"$PWD/README.md\""
recorded copy 'The quick brown fox jumps over the lazy dog, then keeps going long enough to be cut off'

open_history
screencapture -x "$shots/first-open.png"
IFS=, read -r panel_x panel_y < <(position 'window 1')
mouse_click $((panel_x + 300)) $((panel_y + 58)) # Start at Login
sudo sfltool dumpbtm | grep -A8 -i 'Name: *Clippy' | tee /dev/stderr | grep -q 'Disposition: \[enabled' || fail 'Clippy was not registered to start at login'
key 'key code 53'; expect_closed

open_history
screencapture -x "$shots/open.png"
click_icon
expect_closed

open_history
key 'keystroke "coffee"'; sleep 1
screencapture -x "$shots/search.png"
key 'key code 36' # Return
expect_clipboard 'Meet at the coffee place at 10:30'
expect_closed

open_history # The coffee item is now first, the fox second.
key 'keystroke "2" using command down'
expect_clipboard 'The quick brown fox jumps over the lazy dog, then keeps going long enough to be cut off'
expect_closed

open_history
key 'key code 125' # Down, to the coffee item
key 'keystroke "p" using command down'; sleep 1
screencapture -x "$shots/pinned.png"
key 'key code 53' # Escape
expect_closed

IFS=, read -r icon_x icon_y < <(position 'menu bar item 1 of menu bar 2')
icon=($((icon_x + 12)) $((icon_y + 12)))
mouse_click "${icon[@]}"
expect_open
mouse_click "${icon[@]}"
expect_closed
mouse_click "${icon[@]}"
expect_open
mouse_click 100 400
expect_closed
mouse_click "${icon[@]}"
expect_open
open -a TextEdit # Switching apps closes it too.
expect_closed
osascript -e 'quit app "TextEdit"' -e 'tell app "Finder" to activate'; sleep 1
recorded copy x; open_history; key 'key code 51 using command down'; key 'key code 53'; expect_closed # Copy, then delete
mouse_click "${icon[@]}"
expect_open
IFS=, read -r panel_x panel_y < <(position 'window 1')
mouse_click $((panel_x + 100)) $((panel_y + 92)) # The second row, below the pinned item.
expect_clipboard 'The quick brown fox jumps over the lazy dog, then keeps going long enough to be cut off'
expect_closed

open_history
mouse_click $((panel_x + 338)) $((panel_y + 442)) # The gear
sleep 3 # Menus can't be polled, and take a while to appear on slow machines.
screencapture -x "$shots/options.png"
# One letter selects Ignored Apps. More letters can arrive too slowly to count as one word.
key 'keystroke "i"'; sleep 2; screencapture -x "$shots/options-typed.png"; key 'key code 124'; sleep 4 # Right arrow opens the submenu
screencapture -x "$shots/ignored-apps.png"
key 'key code 36' # The first entry ignores the app in front, which is Finder here.
wait_for finder_is_ignored
key 'key code 53'; expect_closed
copy 'copied while Finder is ignored'; sleep 3
osascript -e 'tell application "System Events" to tell appearance preferences to set dark mode to true'; sleep 2
open_history
screencapture -x "$shots/dark.png"
key 'key code 53'
! grep -q 'Finder is ignored' "$data/index.json" || fail 'a copy from an ignored app was recorded'

pkill -x Clippy; sleep 1
defaults delete io.github.stefanmihalache.clippy
launch
open_history
key 'keystroke "1" using command down' # Pinned items come first, also after a relaunch.
expect_clipboard 'Meet at the coffee place at 10:30'

ps -o rss=,%cpu= -p "$(pgrep -x Clippy)" | awk '{printf "Memory: %.0f MB, CPU: %s%%\n", $1 / 1024, $2}'
echo 'Smoke test passed'
/usr/bin/log show --last 120s --style compact --predicate 'subsystem == "io.github.stefanmihalache.clippy"' | grep -E 'options|validate|ignored' || true
