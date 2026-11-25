import CoreGraphics
import Foundation

public enum InboxError: LocalizedError, Equatable {
    case noItems
    case tooFewSuggestions
    case missingFile(String)
    case unsupportedFile(String)
    case notFound(String)
    case cantRenderDrawing(String)

    public var errorDescription: String? {
        switch self {
        case .noItems:
            "A review needs at least one file or text item."
        case .tooFewSuggestions:
            "Suggestions need at least two files or text items to choose from."
        case .missingFile(let path):
            "No such file: \(path)"
        case .unsupportedFile(let path):
            "Unsupported file: \(path). Send images, mp4/mov/m4v videos, svg, or text and code files."
        case .notFound(let id):
            "No review with id \(id)."
        case .cantRenderDrawing(let name):
            "Couldn't draw on \(name)."
        }
    }
}

/// The on-disk inbox shared by the CLI and the app.
///
/// Layout:
///
///     <root>/inbox/<id>/request.json   written by the CLI
///     <root>/inbox/<id>/assets/...     copies of the files under review
///     <root>/inbox/<id>/annotations/   PNGs of the reviewer's drawings, written by the app
///     <root>/inbox/<id>/response.json  written by the app when the review is done
///     <root>/staging/<id>/             requests being assembled
///
/// The CLI builds each request in `staging` and then renames it into `inbox`,
/// so the app never sees a half-written request.
public struct Inbox: Sendable {
    public static let appBundleIdentifier = "com.davidpdrsn.prove-it"

    public let root: URL

    public init(root: URL) {
        self.root = root
    }

    /// `$PROVE_IT_HOME` if set, otherwise `~/Library/Application Support/prove-it`.
    public static var `default`: Inbox {
        if let path = ProcessInfo.processInfo.environment["PROVE_IT_HOME"], !path.isEmpty {
            return Inbox(root: URL(fileURLWithPath: path, isDirectory: true))
        }
        let support = FileManager.default.homeDirectoryForCurrentUser
            .appending(path: "Library/Application Support/prove-it", directoryHint: .isDirectory)
        return Inbox(root: support)
    }

    public var inboxDirectory: URL { root.appending(path: "inbox", directoryHint: .isDirectory) }
    var stagingDirectory: URL { root.appending(path: "staging", directoryHint: .isDirectory) }

    public func directory(for id: String) -> URL {
        inboxDirectory.appending(path: id, directoryHint: .isDirectory)
    }

    public func requestURL(for id: String) -> URL {
        directory(for: id).appending(path: "request.json")
    }

    public func responseURL(for id: String) -> URL {
        directory(for: id).appending(path: "response.json")
    }

    public func fileURL(for item: ReviewItem, requestID: String) -> URL {
        directory(for: requestID).appending(path: item.file)
    }

    /// Where the app writes the PNG of item `index` with the reviewer's
    /// drawing, for example `annotations/0-screen.png` or
    /// `annotations/1-clip-frame-12.png`. `frame` is the video frame, from 1.
    func annotationURL(for item: ReviewItem, index: Int, frame: Int?, requestID: String) -> URL {
        let stem = Self.sanitize((item.name as NSString).deletingPathExtension)
        let name = frame.map { "\(index)-\(stem)-frame-\($0).png" } ?? "\(index)-\(stem).png"
        return directory(for: requestID).appending(path: "annotations/\(name)")
    }

    public func ensureDirectories() throws {
        try FileManager.default.createDirectory(at: inboxDirectory, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: stagingDirectory, withIntermediateDirectories: true)
    }

    // MARK: - Sending

    public enum Source: Sendable {
        case file(URL)
        /// Inline text. `name` is the file name shown in the app. Its extension picks the kind.
        case text(String, name: String)
    }

    /// Copies the sources into a new request and moves it into the inbox.
    @discardableResult
    public func submit(
        mode: ReviewMode = .proof,
        title: String,
        message: String? = nil,
        agent: String? = nil,
        cwd: String? = nil,
        sources: [Source],
        now: Date = Date()
    ) throws -> ReviewRequest {
        guard !sources.isEmpty else { throw InboxError.noItems }
        if mode == .suggestions, sources.count < 2 { throw InboxError.tooFewSuggestions }
        try ensureDirectories()

        let fileManager = FileManager.default
        // JSON stores whole seconds. Round now so the returned request matches the file.
        let now = Date(timeIntervalSince1970: now.timeIntervalSince1970.rounded(.down))
        let id = Self.makeID(date: now)
        let staging = stagingDirectory.appending(path: id, directoryHint: .isDirectory)
        let assets = staging.appending(path: "assets", directoryHint: .isDirectory)
        try fileManager.createDirectory(at: assets, withIntermediateDirectories: true)

        do {
            var items: [ReviewItem] = []
            for (index, source) in sources.enumerated() {
                switch source {
                case .file(let url):
                    var isDirectory: ObjCBool = false
                    guard fileManager.fileExists(atPath: url.path, isDirectory: &isDirectory),
                          !isDirectory.boolValue
                    else { throw InboxError.missingFile(url.path) }
                    guard let detected = FileKind.detect(url: url) else {
                        throw InboxError.unsupportedFile(url.path)
                    }
                    let name = url.lastPathComponent
                    let relative = "assets/\(index)-\(Self.sanitize(name))"
                    try fileManager.copyItem(at: url, to: staging.appending(path: relative))
                    items.append(ReviewItem(file: relative, name: name, kind: detected.kind, language: detected.language))

                case .text(let text, let name):
                    let detected = FileKind.detect(fileName: name) ?? FileKind.Detected(kind: .text)
                    let relative = "assets/\(index)-\(Self.sanitize(name))"
                    try Data(text.utf8).write(to: staging.appending(path: relative))
                    items.append(ReviewItem(file: relative, name: name, kind: detected.kind, language: detected.language))
                }
            }

            let request = ReviewRequest(
                id: id,
                createdAt: now,
                mode: mode,
                title: title,
                message: message,
                agent: agent,
                cwd: cwd,
                items: items
            )
            try InboxJSON.encoder().encode(request)
                .write(to: staging.appending(path: "request.json"), options: .atomic)
            try fileManager.moveItem(at: staging, to: directory(for: id))
            return request
        } catch {
            try? fileManager.removeItem(at: staging)
            throw error
        }
    }

    // MARK: - Reading

    /// All readable requests, newest first. Directories without a valid `request.json` are skipped.
    public func loadRequests() -> [ReviewRequest] {
        let entries = (try? FileManager.default.contentsOfDirectory(
            at: inboxDirectory,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        )) ?? []
        let decoder = InboxJSON.decoder()
        return entries
            .compactMap { dir in
                guard let data = try? Data(contentsOf: dir.appending(path: "request.json")) else { return nil }
                return try? decoder.decode(ReviewRequest.self, from: data)
            }
            .sorted { $0.createdAt > $1.createdAt }
    }

    public func loadRequest(id: String) throws -> ReviewRequest {
        guard let data = try? Data(contentsOf: requestURL(for: id)) else { throw InboxError.notFound(id) }
        return try InboxJSON.decoder().decode(ReviewRequest.self, from: data)
    }

    public func loadResponse(id: String) -> ReviewResponse? {
        guard let data = try? Data(contentsOf: responseURL(for: id)) else { return nil }
        return try? InboxJSON.decoder().decode(ReviewResponse.self, from: data)
    }

    // MARK: - Responding

    /// Draws `drawing` onto `image`, which is item `index` or the video frame
    /// `frame` of it, and writes the result as a PNG. Write every annotation
    /// before the response, because agents read the response as soon as it
    /// exists.
    public func writeAnnotation(
        _ drawing: Drawing,
        onto image: CGImage,
        item: ReviewItem,
        index: Int,
        frame: Int? = nil,
        time: Double? = nil,
        requestID: String
    ) throws -> Annotation {
        guard let rendered = drawing.render(onto: image), let data = PNG.data(of: rendered) else {
            throw InboxError.cantRenderDrawing(item.name)
        }
        let url = annotationURL(for: item, index: index, frame: frame, requestID: requestID)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
        return Annotation(file: url.path, frame: frame, time: time)
    }

    public func writeResponse(_ response: ReviewResponse) throws {
        try InboxJSON.encoder().encode(response).write(to: responseURL(for: response.id), options: .atomic)
    }

    /// Builds a response with an absolute path and comment for every item in `request`.
    /// `itemComments` lines up with `request.items`. Blank comments become nil.
    /// `choice` is the index of the chosen item for a `chosen` status.
    /// `itemAnnotations` also lines up with `request.items`.
    public func makeResponse(
        for request: ReviewRequest,
        status: ReviewStatus,
        choice: Int? = nil,
        comment: String?,
        itemComments: [String?],
        itemAnnotations: [[Annotation]] = [],
        now: Date = Date()
    ) -> ReviewResponse {
        let items = request.items.enumerated().map { index, item in
            let annotations = index < itemAnnotations.count ? itemAnnotations[index] : []
            return ItemFeedback(
                index: index,
                name: item.name,
                kind: item.kind,
                file: fileURL(for: item, requestID: request.id).path,
                comment: index < itemComments.count ? Self.nonBlank(itemComments[index]) : nil,
                annotations: annotations.isEmpty ? nil : annotations
            )
        }
        return ReviewResponse(
            id: request.id,
            status: status,
            choice: status == .chosen ? choice : nil,
            comment: Self.nonBlank(comment),
            respondedAt: now,
            items: items
        )
    }

    /// Polls for a response. Returns nil when `timeout` passes first. A nil timeout waits forever.
    public func waitForResponse(
        id: String,
        timeout: TimeInterval?,
        pollInterval: TimeInterval = 0.5
    ) throws -> ReviewResponse? {
        _ = try loadRequest(id: id)
        let deadline = timeout.map { Date().addingTimeInterval($0) }
        while true {
            if let response = loadResponse(id: id) { return response }
            if let deadline, Date() >= deadline { return nil }
            Thread.sleep(forTimeInterval: pollInterval)
        }
    }

    /// Moves a request and its response to the Trash.
    public func trash(id: String) throws {
        try FileManager.default.trashItem(at: directory(for: id), resultingItemURL: nil)
    }

    // MARK: - Helpers

    /// Sortable, readable ids such as `20250116-153012-a3f9`.
    static func makeID(date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let suffix = String(format: "%04x", UInt16.random(in: .min ... .max))
        return "\(formatter.string(from: date))-\(suffix)"
    }

    static func sanitize(_ name: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "._-"))
        let cleaned = String(name.unicodeScalars.map { allowed.contains($0) ? Character($0) : "_" })
        return cleaned.isEmpty ? "item" : cleaned
    }

    static func nonBlank(_ string: String?) -> String? {
        guard let trimmed = string?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return nil
        }
        return trimmed
    }
}
