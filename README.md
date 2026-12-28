# Clippy

A lightweight clipboard manager for macOS. Click the paperclip in your menu bar and your history is right there.

Inspired by [Maccy](https://github.com/p0deje/Maccy), written from scratch in Swift with no dependencies.

## Install

Clippy needs macOS 14 or later, and Xcode or the Command Line Tools (`xcode-select --install`).

```sh
git clone https://github.com/stefanmihalache/clippy.git
cd clippy
./scripts/install.sh
```

This builds Clippy, copies it to `/Applications` and starts it. To start it with your Mac, right-click the paperclip and choose **Launch at Login**.

## Use

Copy things as usual. Click the paperclip to see them, then click one to put it back on the clipboard and paste it with <kbd>⌘V</kbd>.

| Key | Action |
| --- | --- |
| Type | Search |
| <kbd>↑</kbd> <kbd>↓</kbd> | Move through the list |
| <kbd>↩</kbd> | Copy the selected item |
| <kbd>⌘1</kbd> to <kbd>⌘9</kbd> | Copy one of the first nine items |
| <kbd>⌘P</kbd> | Pin or unpin, which keeps the item at the top |
| <kbd>⌘⌫</kbd> | Delete the item |
| <kbd>esc</kbd> | Clear the search, then close |

Right-click the paperclip, or click the gear, to pause recording, clear the history or quit.

Clippy keeps text (with its formatting), images and files. It remembers the last 200 items plus everything you pin, and skips anything over 50 MB. Search looks at the first 5,000 characters of each item.

## Privacy

- Your history never leaves your Mac. Clippy makes no network requests.
- It is stored unencrypted in `~/Library/Application Support/Clippy`, readable only by your user account.
- Copies that password managers mark as private are not recorded. An app that doesn't mark them will have its passwords recorded, so pause Clippy or delete the item.
- If macOS asks whether Clippy may read the clipboard, choose to always allow it. Clippy can't record anything otherwise.

## Develop

```sh
swift test               # unit tests
./scripts/build-app.sh   # builds build/Clippy.app
```

CI also runs `scripts/smoke-test.sh`, which clicks through the real app and takes screenshots.
