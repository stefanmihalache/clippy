import AppKit
import ClippyCore
import SwiftUI

/// All of one item, next to the list: long text that scrolls, a large image or full file paths.
struct PreviewPane: View {
    let item: HistoryItem
    let store: HistoryStore

    private enum Content {
        case loading, missing
        case text(String)
        case image(CGImage)
    }

    @State private var content = Content.loading

    var body: some View {
        VStack(spacing: 0) {
            Group {
                switch content {
                case .loading: Color.clear
                case .missing: Text("This item can't be read").foregroundStyle(Color.muted)
                case .text(let text): ScrollingText(text: text)
                case .image(let image): Image(decorative: image, scale: 2).resizable().scaledToFit().padding(16)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            Text(details)
                .font(.caption)
                .foregroundStyle(Color.muted)
                .lineLimit(1)
                .frame(height: 36)
        }
        .task(id: item.id) { await load() }
    }

    private var details: String {
        let date = item.copiedAt.formatted(date: .abbreviated, time: .shortened)
        switch (item.kind, content) {
        case (.image, _): return "\(item.text), \(date)"
        case (.text, .text(let text)): return "\(text.count.formatted()) characters, \(date)"
        default: return date
        }
    }

    private func load() async {
        guard let payload = store.payload(for: item.id) else {
            content = .missing
            return
        }
        switch item.kind {
        case .text:
            content = .text(payload.plainText ?? item.text)
        case .files:
            content = .text(payload.fileURLs.map(\.path).joined(separator: "\n"))
        case .image:
            guard let data = payload.representations.values.first else {
                content = .missing
                return
            }
            let image = await Task.detached { ImageLoader.thumbnail(from: data, maxPixels: 1_600) }.value
            // Another item was selected while this one was being decoded.
            if Task.isCancelled { return }
            content = image.map { .image($0) } ?? .missing
        }
    }
}

/// SwiftUI's own text lays out everything at once, which takes seconds for a long log file.
private struct ScrollingText: NSViewRepresentable {
    let text: String

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSTextView.scrollableTextView()
        scrollView.drawsBackground = false
        if let textView = scrollView.documentView as? NSTextView {
            textView.isEditable = false
            // A click must not take the keyboard away from the search field.
            textView.isSelectable = false
            textView.drawsBackground = false
            textView.font = .systemFont(ofSize: NSFont.systemFontSize)
            textView.textColor = .labelColor
            textView.textContainerInset = NSSize(width: 12, height: 14)
            textView.layoutManager?.allowsNonContiguousLayout = true
        }
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        guard let textView = scrollView.documentView as? NSTextView, textView.string != text else { return }
        textView.string = text
        textView.scrollToBeginningOfDocument(nil)
    }
}
