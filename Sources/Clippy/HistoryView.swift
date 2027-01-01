import AppKit
import ClippyCore
import SwiftUI

struct HistoryView: View {
    @ObservedObject var browser: HistoryBrowser
    let onCopy: (HistoryItem, _ withOption: Bool) -> Void
    let onShowMenu: () -> Void
    let onStartAtLogin: () -> Void
    let onAutoPaste: () -> Void

    @FocusState private var isSearchFocused: Bool
    /// Asked once, in the panel. After that the setting lives in the options menu.
    @AppStorage("answeredStartAtLogin") private var answeredStartAtLogin = false
    @AppStorage(Preferences.answeredAutoPasteKey) private var answeredAutoPaste = false
    @AppStorage(Preferences.autoPasteKey) private var autoPaste = false
    @AppStorage(Preferences.plainTextKey) private var plainText = true
    @State private var lastMouseLocation = NSPoint.zero

    var body: some View {
        HStack(spacing: 0) {
            history(browser.visibleItems)
                .frame(width: HistoryPanel.size.width)
            if browser.isPreviewing {
                Divider()
                if let item = browser.selectedItem {
                    PreviewPane(item: item, store: browser.store)
                } else {
                    Color.clear
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        // Glass has almost no edge of its own on a white window.
        .overlay {
            RoundedRectangle(cornerRadius: HistoryPanel.cornerRadius)
                .strokeBorder(Color.primary.opacity(0.2))
                .allowsHitTesting(false)
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { note in
            guard note.object is HistoryPanel else { return }
            lastMouseLocation = NSEvent.mouseLocation
            isSearchFocused = true
        }
    }

    private func history(_ items: [HistoryItem]) -> some View {
        VStack(spacing: 0) {
            searchField
            if let warning = ClipboardAccess.warning { accessWarning(warning) }
            if autoPaste && !AutoPaste.isAllowed { autoPasteWarning }
            // One question at a time.
            if !answeredStartAtLogin && !StartAtLogin.isEnabled {
                startAtLoginOffer
            } else if !answeredAutoPaste && !autoPaste {
                autoPasteOffer
            }
            if items.isEmpty { emptyState } else { list(items) }
            footer(count: items.count)
        }
    }

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(Color.muted)
            TextField("Search history", text: $browser.query, prompt: Text("Search history").foregroundStyle(Color.muted))
                .textFieldStyle(.plain)
                .focused($isSearchFocused)
        }
        .font(.title3)
        .padding(.horizontal, 16)
        .frame(height: 48)
    }

    private func list(_ items: [HistoryItem]) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 1) {
                    ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                        HistoryRow(
                            item: item,
                            shortcut: index < 9 ? "⌘\(index + 1)" : nil,
                            isSelected: item.id == browser.selectedID,
                            store: browser.store,
                            onCopy: { onCopy(item, NSEvent.modifierFlags.contains(.option)) },
                            onTogglePin: { browser.store.togglePin(item.id) },
                            onRemove: { browser.remove(item.id) },
                            onPreview: { browser.isPreviewing.toggle() }
                        )
                        .onHover { if $0 { selectUnderMouse(item) } }
                    }
                }
                .padding(.horizontal, 8)
            }
            .onChange(of: browser.selectedID) { _, id in
                if let id { proxy.scrollTo(id) }
            }
        }
    }

    /// Rows sliding under a still mouse also report a hover. Only follow the mouse
    /// when it really moved, so it doesn't fight the arrow keys.
    private func selectUnderMouse(_ item: HistoryItem) {
        let location = NSEvent.mouseLocation
        guard location != lastMouseLocation else { return }
        lastMouseLocation = location
        browser.selectedID = item.id
    }

    private var emptyState: some View {
        VStack(spacing: 6) {
            Image(systemName: browser.query.isEmpty ? "clipboard" : "magnifyingglass")
                .font(.title)
                .foregroundStyle(Color.muted)
            Text(browser.query.isEmpty ? "Copy something and it shows up here" : "Nothing matches your search")
                .foregroundStyle(Color.muted)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var startAtLoginOffer: some View {
        HStack {
            Text("Start Clippy at login?")
            Spacer()
            Button("Not Now") { answeredStartAtLogin = true }
            Button("Start at Login") {
                answeredStartAtLogin = true
                onStartAtLogin()
            }
            .buttonStyle(.borderedProminent)
        }
        .controlSize(.small)
        .padding(.horizontal, 16)
        .padding(.bottom, 10)
    }

    private var autoPasteOffer: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Paste items as soon as you pick them? For this, macOS needs you to let Clippy control your Mac.")
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Not Now") { answeredAutoPaste = true }
                Button("Turn On", action: onAutoPaste)
                    .buttonStyle(.borderedProminent)
            }
        }
        .controlSize(.small)
        .padding(.horizontal, 16)
        .padding(.bottom, 10)
    }

    private var autoPasteWarning: some View {
        warning(AutoPaste.permissionHint) {
            Button("Open System Settings") { AutoPaste.openSettings() }
            Button("Reopen Clippy") { AutoPaste.reopenClippy() }
        }
    }

    private func accessWarning(_ message: String) -> some View {
        warning(message) {
            Button("Open System Settings") { ClipboardAccess.openSettings() }
        }
    }

    private func warning(_ message: String, @ViewBuilder buttons: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(message)
                .fixedSize(horizontal: false, vertical: true)
            HStack { buttons() }
        }
        .font(.callout)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(.yellow.opacity(0.2))
    }

    private func footer(count: Int) -> some View {
        HStack {
            Text(count == 1 ? "1 item" : "\(count) items")
            Spacer()
            Text("↩ \(autoPaste ? "paste" : "copy")   ⌥↩ \(plainText ? "formatted" : "plain")   space preview")
                .lineLimit(1)
            Spacer()
            Button(action: onShowMenu) { Image(systemName: "gearshape") }
                .buttonStyle(.plain)
                .accessibilityLabel("Options")
        }
        .font(.caption)
        .foregroundStyle(Color.muted)
        .padding(.horizontal, 16)
        .frame(height: 36)
    }
}

extension Color {
    /// For less important text. The system's secondary and tertiary styles get too faint on glass.
    static let muted = Color.primary.opacity(0.7)
}

private struct HistoryRow: View {
    let item: HistoryItem
    let shortcut: String?
    let isSelected: Bool
    let store: HistoryStore
    let onCopy: () -> Void
    let onTogglePin: () -> Void
    let onRemove: () -> Void
    let onPreview: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Button(action: onCopy) {
                HStack(spacing: 8) {
                    icon
                    Text(item.title).lineLimit(1).truncationMode(.tail)
                    Spacer(minLength: 0)
                }
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(String(item.text.prefix(1_000)))

            if isSelected {
                Button(action: onPreview) { Image(systemName: "eye") }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Preview")
                Button(action: onTogglePin) { Image(systemName: item.isPinned ? "pin.slash" : "pin") }
                    .buttonStyle(.plain)
                    .accessibilityLabel(item.isPinned ? "Unpin" : "Pin")
                Button(action: onRemove) { Image(systemName: "trash") }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Delete")
            } else if item.isPinned {
                Image(systemName: "pin.fill").font(.caption).foregroundStyle(Color.muted)
            }
            if let shortcut {
                Text(shortcut)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(Color.muted)
            }
        }
        .padding(.horizontal, 8)
        .frame(height: item.kind == .image ? 48 : 28)
        // See-through, so the selection looks like part of the glass.
        .background(Color.accentColor.opacity(isSelected ? 0.35 : 0), in: RoundedRectangle(cornerRadius: 10))
    }

    @ViewBuilder private var icon: some View {
        switch item.kind {
        case .image: Thumbnail(id: item.id, store: store)
        case .files: Image(systemName: "doc").frame(width: 16)
        case .text: EmptyView()
        }
    }
}

private struct Thumbnail: View {
    let id: HistoryItem.ID
    let store: HistoryStore
    @State private var image: CGImage?

    var body: some View {
        Group {
            if let image {
                Image(decorative: image, scale: 2).resizable().scaledToFit()
            } else {
                Image(systemName: "photo").foregroundStyle(Color.muted)
            }
        }
        .frame(width: 60, height: 40)
        .task(id: id) {
            guard let data = store.payload(for: id)?.representations.values.first else { return }
            image = await Task.detached { ImageLoader.thumbnail(from: data, maxPixels: 120) }.value
        }
    }
}

/// macOS can restrict which apps read the clipboard in the background. Apple has built this
/// but not switched it on everywhere. "Allow" in its alert covers a single read, so a
/// clipboard manager needs the permanent setting, which people have to find in System Settings.
/// Clippy needs no other permission.
@MainActor
private enum ClipboardAccess {
    static var warning: String? {
        guard #available(macOS 15.4, *) else { return nil }
        switch NSPasteboard.general.accessBehavior {
        case .ask:
            return "macOS asks every time Clippy reads the clipboard. To stop that, set Clippy to Allow under Paste from Other Apps."
        case .alwaysDeny:
            return "macOS is blocking Clippy, so new copies aren't recorded. Set Clippy to Allow under Paste from Other Apps."
        default:
            return nil
        }
    }

    static func openSettings() {
        let pane = "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_Pasteboard"
        if let url = URL(string: pane) { NSWorkspace.shared.open(url) }
    }
}
