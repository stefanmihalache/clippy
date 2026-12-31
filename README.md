# Clippy

A lightweight clipboard manager for macOS. Click the clipboard icon in your menu bar and your history is right there.

Inspired by [Maccy](https://github.com/p0deje/Maccy), written from scratch in Swift with no dependencies.

## Install

Paste this into Terminal. It needs macOS 14 or later.

```sh
curl -fsSL https://raw.githubusercontent.com/stefanmihalache/clippy/main/scripts/install.sh | bash
```

This downloads the [latest release](https://github.com/stefanmihalache/clippy/releases/latest), puts it in `/Applications` and starts it. Run it again to update; your history stays.

Clippy isn't notarized by Apple. If you download the zip with a browser instead, macOS blocks the first launch until you allow it under **System Settings > Privacy & Security**.

The first time you open the history, Clippy offers to start at login. You can change that later under **Start at Login** in the options menu (right-click the clipboard icon).

## Use

Copy things as usual. Click the clipboard icon to see them, then click one to put it back on the clipboard and paste it with <kbd>⌘V</kbd>.

To open the history from any app, press <kbd>⌃⌘V</kbd>. It appears in the middle of the screen. Under **Shortcut** in the options menu you can switch to <kbd>⇧⌘V</kbd> or <kbd>⇧⌘C</kbd>, or turn it off.

| Key | Action |
| --- | --- |
| Type | Search |
| <kbd>↑</kbd> <kbd>↓</kbd> | Move through the list |
| <kbd>↩</kbd> | Copy the selected item |
| <kbd>⌘1</kbd> to <kbd>⌘9</kbd> | Copy one of the first nine items |
| <kbd>⌥↩</kbd>, <kbd>⌥⌘1</kbd> to <kbd>⌥⌘9</kbd> or <kbd>⌥</kbd>-click | Copy as plain text, without formatting |
| <kbd>⌘P</kbd> | Pin or unpin, which keeps the item at the top |
| <kbd>⌘⌫</kbd> | Delete the item |
| <kbd>esc</kbd> | Clear the search, then close |

Right-click the clipboard icon, or click the gear, to pause recording, choose apps to ignore, change the shortcut, set up auto-clear, clear the history or quit.

Clippy keeps text (with its formatting), images and files. It remembers the last 200 items plus everything you pin, and skips anything over 50 MB. Search looks at the first 5,000 characters of each item.

To delete old items by themselves, choose a day, a week or a month under **Auto-Clear** in the options menu. The time counts from when you last copied, picked or unpinned an item. Pinned items stay. It is off until you turn it on.

## Privacy

- Your history never leaves your Mac. Clippy makes no network requests.
- It is stored unencrypted in `~/Library/Application Support/Clippy`, readable only by your user account.
- Copies made in Passwords, Keychain Access and other common password managers are not recorded. Change the list under **Ignored Apps** in the options menu.
- Copies that any app marks as private are not recorded either.
- macOS doesn't say which app made a copy, so Clippy goes by the app in front. A password copied from a menu bar pop-up or a browser extension counts as coming from the app behind it, and is only skipped if it is marked as private.

## Permissions

Clippy only needs to read the clipboard. It doesn't ask for Accessibility, Full Disk Access or control of other apps.

Since 15.4, macOS has been preparing to ask before apps read the clipboard in the background. If you see that alert, open **System Settings > Privacy & Security > Paste from Other Apps** and set Clippy to **Allow**. Choosing Allow in the alert itself only covers one copy. Clippy shows a reminder with a button to the right page when this needs your attention.

## Develop

```sh
swift test               # unit tests
./scripts/build-app.sh   # builds build/Clippy.app
```

CI also runs `scripts/smoke-test.sh`, which clicks through the real app and takes screenshots.

To publish a release, raise `CFBundleShortVersionString` in `Resources/Info.plist`. Once that is on `main` and the tests pass, CI publishes it.
