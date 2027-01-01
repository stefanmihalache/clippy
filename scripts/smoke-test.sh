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
  # Shows what Clippy is busy with, in case it hangs.
  sample Clippy 1 -mayDie 2>/dev/null | sed -n '/Call graph/,/^$/p' | head -80 >&2 || true
  exit 1
}
ui() { osascript -e "tell application \"System Events\" to tell process \"Clippy\" to $1"; }
key() { osascript -e "tell application \"System Events\" to $1"; }
# Lets go of ⌘ explicitly. On macOS 27 it can stay down, which turns the next click on the
# icon into a ⌘-click. That one moves menu bar icons and never reaches Clippy.
command_key() { osascript -e 'tell application "System Events"' -e "$1 using command down" -e 'key up command' -e 'end tell'; }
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
    $.CGEventSetFlags(event, 0)
    $.CGEventPost($.kCGHIDEventTap, event)
    delay(0.3)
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
# The index is encrypted, but every item has one file.
item_count() { find "$data/payloads" -type f 2>/dev/null | wc -l || true; }
has_more_items_than() { [ "$(item_count)" -gt "$1" ]; }
# Runs a command that copies something new, and waits until Clippy recorded it.
recorded() { local before; before=$(item_count); "$@"; wait_for has_more_items_than "$before"; }
copy() { printf '%s' "$1" | pbcopy; }
clipboard_is() { [ "$(pbpaste)" = "$1" ]; }
expect_clipboard() { wait_for clipboard_is "$1"; sleep 2; } # Clippy then moves the item to the top.

# Something colorful behind the panel, to judge the glass by.
wallpaper=$(find '/System/Library/Desktop Pictures' -maxdepth 1 -name '*.heic' | head -1)
osascript -e "tell application \"System Events\" to set picture of every desktop to \"$wallpaper\"" || true

# The offer to paste automatically would move the rows that get clicked below.
skip_offer() { defaults write io.github.stefanmihalache.clippy answeredAutoPaste -bool true; }

skip_offer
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
command_key 'keystroke "2"'
expect_clipboard 'The quick brown fox jumps over the lazy dog, then keeps going long enough to be cut off'
expect_closed

open_history
key 'key code 125' # Down, to the coffee item
command_key 'keystroke "p"'; sleep 1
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
recorded copy x; open_history; command_key 'key code 51'; key 'key code 53'; expect_closed # Copy, then delete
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
key 'keystroke "i"'; sleep 2; key 'key code 124'; sleep 4 # Right arrow opens the submenu
screencapture -x "$shots/ignored-apps.png"
key 'key code 36' # The first entry ignores the app in front, which is Finder here.
wait_for finder_is_ignored
key 'key code 53'; expect_closed
before=$(item_count)
copy 'copied while Finder is ignored'; sleep 3
osascript -e 'tell application "System Events" to tell appearance preferences to set dark mode to true'; sleep 2
open_history
screencapture -x "$shots/dark.png"
key 'key code 53'
[ "$(item_count)" = "$before" ] || fail 'a copy from an ignored app was recorded'
! grep -rq coffee "$data" || fail 'the history is not encrypted'

pkill -x Clippy; sleep 1
defaults delete io.github.stefanmihalache.clippy
skip_offer
launch
open_history
command_key 'keystroke "1"' # Pinned items come first, also after a relaunch.
expect_clipboard 'Meet at the coffee place at 10:30'

# The shortcut opens the history. ↩ copies plain text without losing the saved formatting, ⌥↩ keeps it.
shortcut() { osascript -e 'tell application "System Events"' -e 'keystroke "v" using {control down, command down}' -e 'key up command' -e 'key up control' -e 'end tell'; }
has_html() { osascript -e 'clipboard info' | grep -q HTML; }
has_no_html() { ! has_html; }
recorded osascript -e 'set the clipboard to {string:"Bold", «class HTML»:«data HTML3C623E426F6C643C2F623E»}'
has_html || fail 'the test copy has no formatting'
shortcut; expect_open
key 'keystroke " "'; sleep 2
screencapture -x "$shots/preview.png"
key 'key code 53'; expect_open # Escape only closes the preview.
shortcut; expect_closed
shortcut; expect_open
key 'key code 36'
expect_clipboard 'Bold'
expect_closed
has_no_html || fail 'the plain text copy kept its formatting'
shortcut; expect_open
key 'key code 36 using option down'; key 'key up option'
expect_closed
wait_for has_html

ps -o rss=,%cpu= -p "$(pgrep -x Clippy)" | awk '{printf "Memory: %.0f MB, CPU: %s%%\n", $1 / 1024, $2}'
echo 'Smoke test passed'
