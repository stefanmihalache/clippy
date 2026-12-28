import AppKit
import ClippyCore
import SwiftUI

struct HistoryView: View {
    @ObservedObject var browser: HistoryBrowser
    let onCopy: (HistoryItem) -> Void
    let onShowMenu: () -> Void

    @FocusState private var isSearchFocused: Bool
    @State private var lastMouseLocation = NSPoint.zero

    var body: some View {
        let items = browser.visibleItems
        VStack(spacing: 0) {
            searchField
            Divider()
            if ClipboardAccess.isDenied { accessWarning }
            if items.isEmpty { emptyState } else { list(items) }
            Divider()
            footer(count: items.count)
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { note in
            guard note.object is HistoryPanel else { return }
            lastMouseLocation = NSEvent.mouseLocation
            isSearchFocused = true
        }
    }

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField("Search history", text: $browser.query)
                .textFieldStyle(.plain)
                .focused($isSearchFocused)
        }
        .padding(.horizontal, 14)
        .frame(height: 42)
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
                            onCopy: { onCopy(item) },
                            onTogglePin: { browser.store.togglePin(item.id) },
                            onRemove: { browser.remove(item.id) }
                        )
                        .onHover { if $0 { selectUnderMouse(item) } }
                    }
                }
                .padding(6)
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
            Image(systemName: browser.query.isEmpty ? "paperclip" : "magnifyingglass")
                .font(.title)
                .foregroundStyle(.tertiary)
            Text(browser.query.isEmpty ? "Copy something and it shows up here" : "Nothing matches your search")
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var accessWarning: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("macOS is blocking Clippy from reading the clipboard, so new copies aren't recorded.")
                .fixedSize(horizontal: false, vertical: true)
            Button("Open Privacy & Security") { ClipboardAccess.openSettings() }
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
            Text("↩ copy   ⌘P pin   ⌘⌫ delete")
            Spacer()
            Button(action: onShowMenu) { Image(systemName: "gearshape") }
                .buttonStyle(.plain)
                .accessibilityLabel("Options")
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 14)
        .frame(height: 30)
    }
}

private struct HistoryRow: View {
    let item: HistoryItem
    let shortcut: String?
    let isSelected: Bool
    let store: HistoryStore
    let onCopy: () -> Void
    let onTogglePin: () -> Void
    let onRemove: () -> Void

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
                Button(action: onTogglePin) { Image(systemName: item.isPinned ? "pin.slash" : "pin") }
                    .buttonStyle(.plain)
                    .accessibilityLabel(item.isPinned ? "Unpin" : "Pin")
                Button(action: onRemove) { Image(systemName: "trash") }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Delete")
            } else if item.isPinned {
                Image(systemName: "pin.fill").font(.caption).foregroundStyle(.secondary)
            }
            if let shortcut {
                Text(shortcut)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(isSelected ? AnyShapeStyle(.white.opacity(0.8)) : AnyShapeStyle(.tertiary))
            }
        }
        .padding(.horizontal, 8)
        .frame(height: item.kind == .image ? 48 : 28)
        .foregroundStyle(isSelected ? .white : .primary)
        .background(isSelected ? Color.accentColor : .clear, in: RoundedRectangle(cornerRadius: 6))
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
                Image(systemName: "photo").foregroundStyle(.secondary)
            }
        }
        .frame(width: 60, height: 40)
        .task(id: id) {
            guard let data = store.payload(for: id)?.representations.values.first else { return }
            image = await Task.detached { ImageLoader.thumbnail(from: data, maxPixels: 120) }.value
        }
    }
}

/// Newer macOS versions let people block apps from reading the clipboard.
@MainActor
private enum ClipboardAccess {
    static var isDenied: Bool {
        if #available(macOS 15.4, *) {
            return NSPasteboard.general.accessBehavior == .alwaysDeny
        }
        return false
    }

    static func openSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy") {
            NSWorkspace.shared.open(url)
        }
    }
}
