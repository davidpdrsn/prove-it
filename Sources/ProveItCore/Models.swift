import Foundation

/// What kind of viewer the app uses for an item.
public enum ItemKind: String, Codable, Sendable, CaseIterable {
    case image
    case video
    case svg
    case text
    case code
}

/// One file in a review request.
public struct ReviewItem: Codable, Sendable, Hashable {
    /// Path relative to the request directory, for example `assets/0-screenshot.png`.
    public var file: String
    /// The original file name, shown in the app.
    public var name: String
    public var kind: ItemKind
    /// Language for `code` items, for example `swift` or `rust`.
    public var language: String?

    public init(file: String, name: String, kind: ItemKind, language: String? = nil) {
        self.file = file
        self.name = name
        self.kind = kind
        self.language = language
    }
}

/// Written by the CLI to `<inbox>/<id>/request.json`.
public struct ReviewRequest: Codable, Sendable, Hashable, Identifiable {
    public static let currentVersion = 1

    public var version: Int
    public var id: String
    public var createdAt: Date
    public var title: String
    public var message: String?
    /// Free-form name of the sender, for example `claude-code`.
    public var agent: String?
    /// Working directory of the process that sent the request.
    public var cwd: String?
    public var items: [ReviewItem]

    public init(
        id: String,
        createdAt: Date,
        title: String,
        message: String?,
        agent: String?,
        cwd: String?,
        items: [ReviewItem]
    ) {
        version = Self.currentVersion
        self.id = id
        self.createdAt = createdAt
        self.title = title
        self.message = message
        self.agent = agent
        self.cwd = cwd
        self.items = items
    }
}

public enum ReviewStatus: String, Codable, Sendable, CaseIterable {
    case approved
    case changesRequested = "changes_requested"
    case rejected
}

/// The reviewer's feedback on one item.
public struct ItemFeedback: Codable, Sendable, Hashable {
    /// Position of the item in the request, starting at 0.
    public var index: Int
    public var name: String
    public var kind: ItemKind
    /// Absolute path to the copy of the item that was reviewed.
    public var file: String
    public var comment: String?

    public init(index: Int, name: String, kind: ItemKind, file: String, comment: String?) {
        self.index = index
        self.name = name
        self.kind = kind
        self.file = file
        self.comment = comment
    }
}

/// Written by the app to `<inbox>/<id>/response.json` when the reviewer is done.
public struct ReviewResponse: Codable, Sendable, Hashable {
    public static let currentVersion = 1

    public var version: Int
    public var id: String
    public var status: ReviewStatus
    public var comment: String?
    public var respondedAt: Date
    public var items: [ItemFeedback]

    public init(
        id: String,
        status: ReviewStatus,
        comment: String?,
        respondedAt: Date,
        items: [ItemFeedback]
    ) {
        version = Self.currentVersion
        self.id = id
        self.status = status
        self.comment = comment
        self.respondedAt = respondedAt
        self.items = items
    }
}

/// JSON settings for every file in the inbox: snake_case keys and ISO 8601 dates.
public enum InboxJSON {
    public static func encoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return encoder
    }

    public static func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}
