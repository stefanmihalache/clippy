import CryptoKit
import Foundation

/// Everything needed to put a copied item back on the clipboard.
public struct ClipPayload: Codable, Equatable, Sendable {
    /// Raw data keyed by pasteboard type, e.g. `public.utf8-plain-text`.
    public var representations: [String: Data]
    public var fileURLs: [URL]

    public init(representations: [String: Data] = [:], fileURLs: [URL] = []) {
        self.representations = representations
        self.fileURLs = fileURLs
    }

    /// Without formatting. Images and files have no plain version and stay as they are.
    public var withoutFormatting: ClipPayload {
        guard let text = representations[Self.plainTextType] else { return self }
        return ClipPayload(representations: [Self.plainTextType: text])
    }

    public var plainText: String? {
        representations[Self.plainTextType].map { String(decoding: $0, as: UTF8.self) }
    }

    private static let plainTextType = "public.utf8-plain-text"

    public var byteCount: Int {
        representations.values.reduce(0) { $0 + $1.count }
    }
}

/// Something just read from the clipboard, not yet in the history.
public struct Clip: Equatable, Sendable {
    public enum Kind: String, Codable, Sendable {
        case text, image, files
    }

    public var kind: Kind
    /// Shown in the list and matched by search. Long text is truncated.
    public var text: String
    /// Identifies the content, so copying the same thing twice keeps one entry.
    public var fingerprint: String
    public var payload: ClipPayload

    static let maxIndexedCharacters = 5_000

    public static func text(_ string: String, representations: [String: Data]) -> Clip {
        Clip(
            kind: .text,
            text: String(string.prefix(maxIndexedCharacters)),
            fingerprint: fingerprint(.text, Data(string.utf8)),
            payload: ClipPayload(representations: representations)
        )
    }

    public static func image(_ data: Data, type: String, description: String) -> Clip {
        Clip(
            kind: .image,
            text: description,
            fingerprint: fingerprint(.image, data),
            payload: ClipPayload(representations: [type: data])
        )
    }

    public static func files(_ urls: [URL]) -> Clip {
        Clip(
            kind: .files,
            text: urls.map(\.lastPathComponent).joined(separator: ", "),
            fingerprint: fingerprint(.files, Data(urls.map(\.absoluteString).joined(separator: "\n").utf8)),
            payload: ClipPayload(fileURLs: urls)
        )
    }

    private static func fingerprint(_ kind: Kind, _ data: Data) -> String {
        let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        return "\(kind.rawValue):\(digest)"
    }
}

/// A history entry. The payload stays on disk until it is needed.
public struct HistoryItem: Codable, Identifiable, Equatable, Sendable {
    public let id: UUID
    public let kind: Clip.Kind
    public let text: String
    public let fingerprint: String
    public var copiedAt: Date
    public var isPinned: Bool
    /// Auto-clear counts from here, so unpinning an old item doesn't delete it right away.
    /// Missing in histories saved before 0.2.0.
    public var unpinnedAt: Date?

    /// The text on a single line, for the list.
    public var title: String {
        text.prefix(300).split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}
