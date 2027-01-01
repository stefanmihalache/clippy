import Combine
import Foundation

/// Search text and keyboard selection for the history panel.
@MainActor
public final class HistoryBrowser: ObservableObject {
    @Published public var query = "" {
        didSet { if query != oldValue { selectFirst() } }
    }
    @Published public var selectedID: HistoryItem.ID?

    /// Whether all of the selected item is shown next to the list.
    @Published public var isPreviewing = false

    public let store: HistoryStore
    private var storeChanges: AnyCancellable?

    public init(store: HistoryStore) {
        self.store = store
        storeChanges = store.objectWillChange.sink { [weak self] in self?.objectWillChange.send() }
    }

    public var visibleItems: [HistoryItem] {
        let words = query.split(whereSeparator: \.isWhitespace)
        guard !words.isEmpty else { return store.items }
        return store.items.filter { item in
            words.allSatisfy { item.text.localizedStandardContains($0) }
        }
    }

    public var selectedItem: HistoryItem? {
        visibleItems.first { $0.id == selectedID }
    }

    public func reset() {
        query = ""
        isPreviewing = false
        selectFirst()
    }

    /// Selects the newest unpinned match, so pins don't get between you and your last copy.
    public func selectFirst() {
        let visible = visibleItems
        selectedID = (visible.first { !$0.isPinned } ?? visible.first)?.id
    }

    public func moveSelection(by offset: Int) {
        let visible = visibleItems
        guard !visible.isEmpty else { return }
        guard let current = visible.firstIndex(where: { $0.id == selectedID }) else { return selectFirst() }
        selectedID = visible[min(max(current + offset, 0), visible.count - 1)].id
    }

    public func remove(_ id: HistoryItem.ID) {
        let visible = visibleItems
        if id == selectedID, let index = visible.firstIndex(where: { $0.id == id }) {
            let neighbour = index + 1 < visible.count ? index + 1 : index - 1
            selectedID = neighbour >= 0 ? visible[neighbour].id : nil
        }
        store.remove(id)
    }
}
