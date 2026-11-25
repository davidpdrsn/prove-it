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

/// What the reviewer is asked to do with the items.
public enum ReviewMode: String, Codable, Sendable, CaseIterable {
    /// The items are proof of a bug, a fix or a feature. The reviewer approves,
    /// requests changes or rejects.
    case proof
    /// Each item is one suggestion. The reviewer chooses one or rejects them all.
    case suggestions
}

/// Written by the CLI to `<inbox>/<id>/request.json`.
public struct ReviewRequest: Codable, Sendable, Hashable, Identifiable {
    /// Version 2 added `mode`.
    public static let currentVersion = 2

    public var version: Int
    public var id: String
    public var createdAt: Date
    public var mode: ReviewMode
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
        mode: ReviewMode = .proof,
        title: String,
        message: String?,
        agent: String?,
        cwd: String?,
        items: [ReviewItem]
    ) {
        version = Self.currentVersion
        self.id = id
        self.createdAt = createdAt
        self.mode = mode
        self.title = title
        self.message = message
        self.agent = agent
        self.cwd = cwd
        self.items = items
    }

    enum CodingKeys: String, CodingKey {
        case version, id, createdAt, mode, title, message, agent, cwd, items
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        version = try container.decode(Int.self, forKey: .version)
        id = try container.decode(String.self, forKey: .id)
        createdAt = try container.decode(Date.self, forKey: .createdAt)
        // Version 1 requests have no mode. They were all proof.
        mode = try container.decodeIfPresent(ReviewMode.self, forKey: .mode) ?? .proof
        title = try container.decode(String.self, forKey: .title)
        message = try container.decodeIfPresent(String.self, forKey: .message)
        agent = try container.decodeIfPresent(String.self, forKey: .agent)
        cwd = try container.decodeIfPresent(String.self, forKey: .cwd)
        items = try container.decode([ReviewItem].self, forKey: .items)
    }
}

public enum ReviewStatus: String, Codable, Sendable, CaseIterable {
    /// Proof only.
    case approved
    /// Proof only.
    case changesRequested = "changes_requested"
    /// Suggestions only. `ReviewResponse.choice` says which one.
    case chosen
    /// Proof: the work is rejected. Suggestions: all of them are rejected.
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
    /// PNGs of the item with the reviewer's drawings on them. One for an image
    /// or SVG, one per frame drawn on for a video. Nil when there are none.
    public var annotations: [Annotation]?

    public init(index: Int, name: String, kind: ItemKind, file: String, comment: String?, annotations: [Annotation]? = nil) {
        self.index = index
        self.name = name
        self.kind = kind
        self.file = file
        self.comment = comment
        self.annotations = annotations
    }
}

/// Written by the app to `<inbox>/<id>/response.json` when the reviewer is done.
public struct ReviewResponse: Codable, Sendable, Hashable {
    /// Version 2 added the `chosen` status and `choice`. Version 3 added
    /// `annotations` on items.
    public static let currentVersion = 3

    public var version: Int
    public var id: String
    public var status: ReviewStatus
    /// Index of the chosen item when `status` is `chosen`.
    public var choice: Int?
    public var comment: String?
    public var respondedAt: Date
    public var items: [ItemFeedback]

    public init(
        id: String,
        status: ReviewStatus,
        choice: Int? = nil,
        comment: String?,
        respondedAt: Date,
        items: [ItemFeedback]
    ) {
        version = Self.currentVersion
        self.id = id
        self.status = status
        self.choice = choice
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
