import Foundation
@testable import ProveItCore
import Testing

struct FileKindTests {
    @Test(arguments: [
        ("shot.PNG", ItemKind.image, nil as String?),
        ("demo.mov", .video, nil),
        ("logo.svg", .svg, nil),
        ("notes.md", .text, nil),
        ("main.rs", .code, "rust"),
        ("Dockerfile", .code, "dockerfile"),
    ])
    func detectsByName(name: String, kind: ItemKind, language: String?) {
        #expect(FileKind.detect(fileName: name) == FileKind.Detected(kind: kind, language: language))
    }

    @Test func sniffsUnknownExtensions() throws {
        let dir = try temporaryDirectory()
        let text = dir.appending(path: "README")
        let binary = dir.appending(path: "blob.bin")
        try Data("hello\n".utf8).write(to: text)
        try Data([0x00, 0x01, 0x02]).write(to: binary)

        #expect(FileKind.detect(url: text)?.kind == .text)
        #expect(FileKind.detect(url: binary) == nil)
    }
}

struct InboxTests {
    @Test func submitThenRespond() throws {
        let root = try temporaryDirectory()
        let inbox = Inbox(root: root)
        let source = root.appending(path: "main.swift")
        try Data("print(1)\n".utf8).write(to: source)

        let request = try inbox.submit(
            title: "Check this",
            message: "Does it run?",
            agent: "test",
            cwd: "/tmp",
            sources: [.file(source), .text("hello", name: "note.txt")]
        )

        #expect(request.items.map(\.kind) == [.code, .text])
        #expect(request.items[0].language == "swift")
        #expect(try inbox.loadRequest(id: request.id) == request)
        #expect(inbox.loadRequests().map(\.id) == [request.id])
        #expect(try String(contentsOf: inbox.fileURL(for: request.items[1], requestID: request.id), encoding: .utf8) == "hello")
        #expect(try inbox.waitForResponse(id: request.id, timeout: 0) == nil)

        let response = inbox.makeResponse(
            for: request,
            status: .changesRequested,
            comment: "  ",
            itemComments: ["rename this", ""]
        )
        try inbox.writeResponse(response)

        let loaded = try #require(try inbox.waitForResponse(id: request.id, timeout: 0))
        #expect(loaded.status == .changesRequested)
        #expect(loaded.comment == nil)
        #expect(loaded.items.map(\.comment) == ["rename this", nil])
        #expect(loaded.items[0].file.hasPrefix(root.path))
    }

    @Test func rejectsMissingAndBinaryFiles() throws {
        let root = try temporaryDirectory()
        let inbox = Inbox(root: root)
        let binary = root.appending(path: "blob.bin")
        try Data([0x00]).write(to: binary)

        #expect(throws: InboxError.missingFile(root.appending(path: "nope.png").path)) {
            try inbox.submit(title: "x", sources: [.file(root.appending(path: "nope.png"))])
        }
        #expect(throws: InboxError.unsupportedFile(binary.path)) {
            try inbox.submit(title: "x", sources: [.file(binary)])
        }
        #expect(throws: InboxError.noItems) {
            try inbox.submit(title: "x", sources: [])
        }
        // Failed submissions leave nothing behind.
        #expect(inbox.loadRequests().isEmpty)
        #expect(try FileManager.default.contentsOfDirectory(atPath: inbox.stagingDirectory.path).isEmpty)
    }

    @Test func suggestionsRoundTrip() throws {
        let inbox = Inbox(root: try temporaryDirectory())
        let request = try inbox.submit(
            mode: .suggestions,
            title: "Pick a name",
            sources: [.text("Prove It", name: "a.txt"), .text("Receipts", name: "b.txt")]
        )
        #expect(try inbox.loadRequest(id: request.id).mode == .suggestions)

        let chosen = inbox.makeResponse(for: request, status: .chosen, choice: 1, comment: nil, itemComments: [])
        #expect(chosen.choice == 1)
        try inbox.writeResponse(chosen)
        #expect(inbox.loadResponse(id: request.id)?.choice == 1)

        // A choice only makes sense with the chosen status.
        let rejected = inbox.makeResponse(for: request, status: .rejected, choice: 1, comment: "Neither", itemComments: [])
        #expect(rejected.choice == nil)
    }

    @Test func suggestionsNeedTwoItems() throws {
        let inbox = Inbox(root: try temporaryDirectory())
        #expect(throws: InboxError.tooFewSuggestions) {
            try inbox.submit(mode: .suggestions, title: "x", sources: [.text("only", name: "a.txt")])
        }
    }

    @Test func readsVersion1Requests() throws {
        let json = """
        {"version": 1, "id": "x", "created_at": "2025-01-16T15:30:12Z", "title": "Old",
         "items": [{"file": "assets/0-a.png", "name": "a.png", "kind": "image"}]}
        """
        let request = try InboxJSON.decoder().decode(ReviewRequest.self, from: Data(json.utf8))
        #expect(request.mode == .proof)
        #expect(request.items.count == 1)
    }

    @Test func responseUsesSnakeCase() throws {
        let response = ReviewResponse(
            id: "x",
            status: .changesRequested,
            comment: nil,
            respondedAt: Date(timeIntervalSince1970: 0),
            items: []
        )
        let json = String(decoding: try InboxJSON.encoder().encode(response), as: UTF8.self)
        #expect(json.contains("\"responded_at\" : \"1970-01-01T00:00:00Z\""))
        #expect(json.contains("\"status\" : \"changes_requested\""))
    }
}

private func temporaryDirectory() throws -> URL {
    let url = FileManager.default.temporaryDirectory
        .appending(path: "prove-it-tests-\(UUID().uuidString)", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}
